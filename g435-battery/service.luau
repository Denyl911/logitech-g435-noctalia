--!nonstrict
-- Headless [[service]] for the G435 battery widget.
--
-- It polls `g435d read`, keeps the hardware volume at max - 1 so the headset's
-- Volume+ key is not dropped, and publishes a `g435` snapshot for the widget.
--
-- The service wakes every 2 s. Battery reads are throttled by `poll_seconds`
-- and wait while audio is playing. Clicking the widget forces a read with
-- `g435d read --force` (brief audio/mic interruption).

local STATE_KEY = "g435"
local REFRESH_KEY = "g435_refresh"
local FORCE_REFRESH_KEY = "g435_force_refresh"
local SELFTEST_FILE = "g435-selftest.json"

local VOLUME_GUARD_INTERVAL_MS = 20000
local BUSY_RETRY_MS = 30000
local ERROR_RETRY_MS = 60000
local READ_WATCHDOG_MS = 10000
-- Battery reads enter the dongle bootloader, which stops SET_INTERFACE
-- while active; racing PipeWire/WirePlumber device enumeration at boot
-- wedges audio discovery. Defer the first read after load/enable/resume
-- until enumeration had time to finish. The volume guard is control-only
-- and safe to run immediately.
local FIRST_READ_DELAY_MS = 30000

local state = {
  state = "reading",
  percent = nil,
  millivolts = nil,
  updated_at = nil,
  last_error = nil,
  audio_busy = false,
  volume_guard = "disabled",
  volume_value = nil,
  volume_max = nil,
  helper_available = false,
  poll_seconds = 900,
  reading = false,
  busy_since = nil,
  low_notified = false,
  last_error_notified = nil,
}

local poll_seconds = 900
local next_read_at = 0
local last_volume_guard_at = nil
local volume_guard_pending = false
local reading = false
local read_started_at = nil
local read_generation = 0
local suspended = false
local busy_since = nil
local low_notified = false
local last_error_notified = nil
local previous = noctalia.state.get(STATE_KEY)
if type(previous) == "table" then
  low_notified = previous.low_notified == true
  last_error_notified = previous.last_error_notified
  state.low_notified = low_notified
  state.last_error_notified = last_error_notified
end
local refresh_queued = false
local refresh_force_queued = false
local last_json = nil

local function setting_int(key, fallback, min, max)
  local value = tonumber(noctalia.getConfig(key))
  if value == nil then return fallback end
  value = math.floor(value)
  if value < min then value = min end
  if value > max then value = max end
  return value
end

local function setting_bool(key, fallback)
  local value = noctalia.getConfig(key)
  if type(value) == "boolean" then return value end
  return fallback
end

local function helper_argv()
  if noctalia.commandExists("g435d") then
    return { "g435d" }
  end
  local home = noctalia.getenv("HOME") or ""
  local candidate = home .. "/.local/bin/g435d"
  if noctalia.fileExists(candidate) then
    return { candidate }
  end
  return nil
end

local function decode(result)
  if result == nil or type(result.stdout) ~= "string" then return nil end
  local ok, value = pcall(noctalia.json.decode, result.stdout)
  if ok and type(value) == "table" then return value end
  return nil
end

local function message_for(result, payload, fallback)
  if payload ~= nil and type(payload.message) == "string" then return payload.message end
  if payload ~= nil and type(payload.error) == "string" then return payload.error end
  if result ~= nil and type(result.stderr) == "string" and result.stderr ~= "" then return result.stderr end
  return fallback or "g435d failed"
end

local function publish(patch, clear)
  local next_state = {}
  for key, value in pairs(state) do next_state[key] = value end
  for key, value in pairs(patch) do next_state[key] = value end
  if clear then
    for _, key in ipairs(clear) do next_state[key] = nil end
  end
  state = next_state

  local ok, encoded = pcall(function() return noctalia.json.encode(state) end)
  if not ok or type(encoded) ~= "string" then
    noctalia.state.set(STATE_KEY, state)
    last_json = nil
    return
  end
  if encoded ~= last_json then
    last_json = encoded
    noctalia.state.set(STATE_KEY, state)
  end
end

local function set_low_notified(value)
  if low_notified == value then return end
  low_notified = value
  publish({ low_notified = value })
end

local function set_last_error_notified(value)
  if last_error_notified == value then return end
  last_error_notified = value
  publish({ last_error_notified = value })
end

local function maybe_low_battery(percent)
  if not setting_bool("notify_low", true) then return end
  local threshold = math.min(99, tonumber(noctalia.getConfig("low_battery")) or 15)
  local recovery = math.min(100, threshold + 5)
  if percent <= threshold then
    if not low_notified then
      set_low_notified(true)
      noctalia.notify(
        noctalia.tr("ui.low_battery_title"),
        noctalia.tr("ui.low_battery_message") .. " (" .. math.floor(percent) .. "%)"
      )
    end
  elseif percent >= recovery then
    set_low_notified(false)
  end
end

local function handle_read(result)
  local now = noctalia.nowMs()
  local payload = decode(result)

  if payload ~= nil and payload.ok == true then
    local percent = tonumber(payload.percent)
    local millivolts = tonumber(payload.millivolts)
    if percent ~= nil and millivolts ~= nil then
      busy_since = nil
      next_read_at = now + poll_seconds * 1000
      publish({
        reading = false,
        state = "ok",
        percent = percent,
        millivolts = millivolts,
        updated_at = now,
        last_error = nil,
        last_error_notified = nil,
        audio_busy = false,
        busy_since = nil,
      }, { "busy_since" })
      maybe_low_battery(percent)
      last_error_notified = nil
      return
    end
  end

  if payload ~= nil and payload.busy == true then
    reading = false
    if busy_since == nil then busy_since = now end
    next_read_at = now + BUSY_RETRY_MS
    publish({
      reading = false,
      state = "busy",
      audio_busy = true,
      busy_since = busy_since,
      last_error = nil,
    })
    return
  end

  reading = false

  if payload ~= nil and payload.error == "not_found" then
    next_read_at = now + ERROR_RETRY_MS
    publish({
      reading = false,
      state = "no_device",
      audio_busy = false,
      busy_since = nil,
      last_error = nil,
    }, { "busy_since" })
    return
  end

  if payload ~= nil and payload.error == "headset_off" then
    next_read_at = now + ERROR_RETRY_MS
    publish({
      reading = false,
      state = "headset_off",
      audio_busy = false,
      busy_since = nil,
      last_error = nil,
    }, { "busy_since" })
    return
  end

  local message = message_for(result, payload, "g435d read failed")
  next_read_at = now + ERROR_RETRY_MS
  publish({
    reading = false,
    state = "error",
    audio_busy = false,
    busy_since = nil,
    last_error = message,
  }, { "busy_since" })
  if setting_bool("notify_errors", false) and last_error_notified ~= message then
    set_last_error_notified(message)
    noctalia.notify(noctalia.tr("ui.error_title"), message)
  end
  noctalia.log("g435: " .. message)
end

local function start_read(force)
  local now = noctalia.nowMs()
  local argv = helper_argv()
  if argv == nil then
    reading = false
    busy_since = nil
    next_read_at = now + ERROR_RETRY_MS
    local message = "g435d not found; install the helper"
    publish({
      reading = false,
      helper_available = false,
      state = "missing_helper",
      last_error = message,
    }, { "busy_since" })
    if setting_bool("notify_errors", false) and last_error_notified ~= message then
      set_last_error_notified(message)
      noctalia.notify(noctalia.tr("ui.error_title"), message)
    end
    return
  end

  reading = true
  read_started_at = now
  read_generation = read_generation + 1
  local generation = read_generation
  publish({
    reading = true,
    helper_available = true,
    state = "reading",
  })

  local args = { argv[1], "read" }
  if force then
    args[#args + 1] = "--force"
  end
  local accepted = noctalia.runAsync(args, function(result)
    if generation ~= read_generation then return end
    reading = false
    read_started_at = nil
    handle_read(result)
    if refresh_queued then
      refresh_queued = false
      local force_queued = refresh_force_queued
      refresh_force_queued = false
      start_read(force_queued)
    end
  end)

  if accepted == false then
    read_generation = read_generation + 1
    reading = false
    read_started_at = nil
    publish({
      reading = false,
      state = "error",
      last_error = "could not start g435d",
    }, { "busy_since" })
  end
end

local function request_refresh(force)
  if reading then
    refresh_queued = true
    refresh_force_queued = force
  else
    start_read(force)
  end
end

local function maybe_volume_guard(now)
  if not setting_bool("volume_guard", true) then
    if state.volume_guard ~= "disabled" then
      publish({
        volume_guard = "disabled",
        volume_value = nil,
        volume_max = nil,
      }, { "volume_value", "volume_max" })
    end
    return
  end

  if volume_guard_pending then return end
  if last_volume_guard_at ~= nil and now - last_volume_guard_at < VOLUME_GUARD_INTERVAL_MS then return end

  local argv = helper_argv()
  if argv == nil then
    last_volume_guard_at = now
    publish({ volume_guard = "unavailable", helper_available = false })
    return
  end

  last_volume_guard_at = now
  volume_guard_pending = true
  local accepted = noctalia.runAsync({ argv[1], "volume-guard" }, function(result)
    volume_guard_pending = false
    local payload = decode(result)
    if payload ~= nil and payload.device == false then
      publish({ volume_guard = "no_device" })
    elseif payload ~= nil and payload.ok == true then
      local control = payload.controls and payload.controls[1]
      publish({
        volume_guard = payload.changed == true and "fixed" or "ok",
        volume_value = control and tonumber(control.value) or nil,
        volume_max = control and tonumber(control.max) or nil,
      })
    else
      publish({
        volume_guard = "unavailable",
        last_error = message_for(result, payload, "volume guard failed"),
      })
    end
  end)

  if accepted == false then
    volume_guard_pending = false
    publish({
      volume_guard = "unavailable",
      last_error = "could not start g435d",
    })
  end
end

function update()
  local now = noctalia.nowMs()
  if suspended then return end
  if reading and read_started_at ~= nil and now - read_started_at > READ_WATCHDOG_MS then
    read_generation = read_generation + 1
    reading = false
    read_started_at = nil
    publish({
      reading = false,
      state = "error",
      last_error = "g435d read timed out; retrying",
    }, { "busy_since" })
    -- Do not start another read now: the old helper may still be blocked in
    -- a HID ioctl with the dongle in the bootloader. Its late callback is
    -- ignored (generation bump above); the next attempt runs after backoff.
    next_read_at = now + ERROR_RETRY_MS
    return
  end
  if reading then return end
  if now >= next_read_at then
    start_read(false)
  end
  maybe_volume_guard(now)
end

function onConfigChanged()
  poll_seconds = setting_int("poll_seconds", 900, 60, 3600)
  last_volume_guard_at = nil
  low_notified = false
  last_error_notified = nil
  publish({
    poll_seconds = poll_seconds,
    low_notified = false,
    last_error_notified = nil,
  })
  next_read_at = 0
  update()
end

function onIpc(event, _payload)
  if event == "refresh" then
    request_refresh(false)
  elseif event == "refresh_force" then
    request_refresh(true)
  elseif event == "selftest" then
    local dir = noctalia.pluginDataDir()
    if dir ~= nil then
      local ok = noctalia.writeFile(dir .. "/" .. SELFTEST_FILE, noctalia.json.encode(state))
      if ok then
        noctalia.log("g435: selftest written")
      end
    end
  end
end

function onSuspend()
  suspended = true
end

function onResume()
  suspended = false
  local now = noctalia.nowMs()
  if reading and read_started_at ~= nil and now - read_started_at > READ_WATCHDOG_MS then
    read_generation = read_generation + 1
    reading = false
    read_started_at = nil
  end
  next_read_at = now + FIRST_READ_DELAY_MS
  last_volume_guard_at = nil
  update()
end

function onEnable()
  suspended = false
  next_read_at = noctalia.nowMs() + FIRST_READ_DELAY_MS
  last_volume_guard_at = nil
  update()
end

local argv = helper_argv()
publish({
  poll_seconds = poll_seconds,
  helper_available = argv ~= nil,
  state = argv ~= nil and "reading" or "missing_helper",
  reading = false,
})

noctalia.setUpdateInterval(2000)
next_read_at = noctalia.nowMs() + FIRST_READ_DELAY_MS
last_volume_guard_at = noctalia.nowMs()
update()

noctalia.state.watch(REFRESH_KEY, function(_value)
  request_refresh(false)
end)

noctalia.state.watch(FORCE_REFRESH_KEY, function(_value)
  request_refresh(true)
end)