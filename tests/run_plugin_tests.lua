-- Plain-Lua harness for the G435 plugin service and widget.
-- It stubs the small Noctalia surface the plugin uses and drives the real
-- service.luau / g435.luau files, so the tests do not need a running shell.
--
--   lua tests/run_plugin_tests.lua .

local root = arg[1] or "."
local plugin_dir = root .. "/g435-battery/"

_G.require = function(name)
  if name == "format.luau" or name == "./format.luau" then
    return dofile(plugin_dir .. "/format.luau")
  end
  error("unknown module: " .. tostring(name))
end

local checks = 0
local failures = 0

local function check(condition, message)
  checks = checks + 1
  if not condition then
    failures = failures + 1
    print("FAIL: " .. message)
  end
end

local function eq(actual, expected, message)
  check(actual == expected, message .. " (got " .. tostring(actual) .. ", want " .. tostring(expected) .. ")")
end

local function contains(haystack, needle, message)
  check(type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil,
    message .. " (" .. tostring(haystack) .. " does not contain " .. tostring(needle) .. ")")
end

--------------------------------------------------------------------- JSON stub --

local function is_array(value)
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then return false end
    count = count + 1
  end
  return count == #value and count > 0
end

local function json_encode(value)
  local kind = type(value)
  if value == nil then return "null" end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then
    if value == math.floor(value) then return string.format("%d", value) end
    return tostring(value)
  end
  if kind == "string" then return string.format("%q", value) end
  if kind ~= "table" then return "null" end

  if is_array(value) then
    local parts = {}
    for index = 1, #value do
      parts[index] = json_encode(value[index])
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end

  local entries = {}
  for key, entry in pairs(value) do
    entries[#entries + 1] = { key = tostring(key), value = entry }
  end
  table.sort(entries, function(left, right) return left.key < right.key end)
  local parts = {}
  for _, entry in ipairs(entries) do
    parts[#parts + 1] = string.format("%q:%s", entry.key, json_encode(entry.value))
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--------------------------------------------------------------------- env stub --

local function make_env()
  local env = {
    NOW = 0,
    helper_on_path = true,
    helper_path = "/home/tester/.local/bin/g435d",
    helper_exists = true,
    queue = {},
    pending_reads = {},
    decode = {},
    state_store = {},
    watchers = {},
    unexpected = false,
    translations = {
      ["ui.low_battery_title"] = "G435 low battery",
      ["ui.low_battery_message"] = "The G435 battery is low",
      ["panel.title"] = "G435",
      ["panel.refresh"] = "Refresh",
      ["panel.settings"] = "Settings",
      ["panel.force_refresh"] = "Force refresh",
      ["panel.confirm_force"] = "Confirm force refresh",
      ["panel.cancel"] = "Cancel",
      ["panel.force_warning"] = "Forced read can interrupt audio/microphone for ~0.6 s.",
      ["panel.battery"] = "Battery",
      ["panel.voltage"] = "Voltage",
      ["panel.last_update"] = "Last update",
      ["panel.ago"] = "ago",
      ["panel.no_data"] = "No battery data yet",
      ["panel.audio"] = "Audio",
      ["panel.audio_playing"] = "playing",
      ["panel.audio_idle"] = "idle",
      ["panel.volume"] = "Volume guard",
      ["panel.volume_ok"] = "OK",
      ["panel.volume_fixed"] = "Fixed",
      ["panel.volume_disabled"] = "Disabled",
      ["panel.volume_no_device"] = "No headset",
      ["panel.volume_unavailable"] = "Unavailable",
      ["panel.volume_unknown"] = "Unknown",
      ["panel.helper"] = "Helper",
      ["panel.helper_ok"] = "Available",
      ["panel.helper_missing"] = "Not installed",
      ["panel.poll"] = "Poll interval",
      ["panel.low_threshold"] = "Low battery",
      ["panel.busy_hint"] = "Audio is playing; a normal read will wait.",
      ["panel.reading"] = "Reading…",
      ["panel.error"] = "Error",
      ["panel.helper_install"] = "Install g435d and the udev rule, then reload the plugin.",
      ["panel.waiting"] = "Waiting for service…",
      ["panel.state_ok"] = "OK",
      ["panel.state_reading"] = "Reading…",
      ["panel.state_busy"] = "Busy — audio playing",
      ["panel.state_no_device"] = "No headset",
      ["panel.state_headset_off"] = "Headset off",
      ["ui.state_headset_off"] = "Headset off",
      ["panel.state_error"] = "Error",
      ["panel.state_missing_helper"] = "Helper missing",
    },
    calls = {
      run = {},
      writes = {},
      notifications = {},
      logs = {},
      intervals = {},
      toggles = {},
    },
    config = {
      poll_seconds = 900,
      volume_guard = false,
      low_battery = 15,
      notify_low = true,
      notify_errors = false,
      show_percentage = true,
      glyph = "battery",
      show_voltage = true,
    },
  }

  function env.push(value, exit_code)
    local stdout = json_encode(value)
    env.decode[stdout] = value
    local code = exit_code
    if code == nil then
      code = value.ok == true and 0 or 2
    end
    env.queue[#env.queue + 1] = {
      exitCode = code,
      stdout = stdout,
      stderr = "",
    }
  end

  function env.read_ok(percent, millivolts)
    env.push({ ok = true, percent = percent, millivolts = millivolts })
  end

  function env.json(value)
    local stdout = json_encode(value)
    env.decode[stdout] = value
    return stdout
  end

  function env.read_busy()
    env.push({ ok = false, busy = true, error = "audio_busy" }, 3)
  end

  function env.guard(changed, value, maximum)
    env.push({
      ok = true,
      device = true,
      changed = changed,
      controls = { { card = "0", value = value, max = maximum, changed = changed } },
    })
  end

  env.noctalia = {
    getenv = function(key)
      if key == "HOME" then return "/home/tester" end
      return nil
    end,
    expandPath = function(path)
      if path:sub(1, 2) == "~/" then return "/home/tester" .. path:sub(2) end
      return path
    end,
    getConfig = function(key) return env.config[key] end,
    commandExists = function(name)
      return name == "g435d" and env.helper_on_path
    end,
    fileExists = function(path)
      return env.helper_exists and path == env.helper_path
    end,
    nowMs = function() return env.NOW end,
    setUpdateInterval = function(ms)
      env.calls.intervals[#env.calls.intervals + 1] = ms
    end,
    json = {
      encode = json_encode,
      decode = function(text) return env.decode[text] end,
    },
    state = {
      get = function(key) return env.state_store[key] end,
      set = function(key, value)
        env.state_store[key] = value
        local list = env.watchers[key]
        if list then
          for _, fn in ipairs(list) do fn(value) end
        end
      end,
      watch = function(key, fn)
        env.watchers[key] = env.watchers[key] or {}
        table.insert(env.watchers[key], fn)
      end,
    },
    runAsync = function(argv, cb)
      env.calls.run[#env.calls.run + 1] = argv
      if env.defer_reads then
        env.pending_reads[#env.pending_reads + 1] = { argv = argv, cb = cb }
        return true
      end
      local result = table.remove(env.queue, 1)
      if result == nil then
        env.unexpected = true
        result = { exitCode = 2, stdout = "", stderr = "unexpected helper call" }
      end
      if cb then cb(result) end
      return true
    end,
    notify = function(title, body)
      env.calls.notifications[#env.calls.notifications + 1] = { title = title, body = body }
    end,
    log = function(message)
      env.calls.logs[#env.calls.logs + 1] = message
    end,
    pluginDataDir = function() return "/tmp/g435-plugin-data" end,
    pluginDir = function() return plugin_dir end,
    togglePanel = function(id)
      env.calls.toggles[#env.calls.toggles + 1] = id
    end,
    openSettings = function()
      env.calls.open_settings = (env.calls.open_settings or 0) + 1
    end,
    writeFile = function(path, content)
      env.calls.writes[#env.calls.writes + 1] = { path = path, content = content }
      return true
    end,
    tr = function(key) return env.translations[key] or key end,
    trp = function(key) return env.translations[key] or key end,
  }

  env.barWidget = {
    calls = {},
    setGlyph = function(value) env.barWidget.calls[#env.barWidget.calls + 1] = { kind = "glyph", value = value } end,
    setText = function(value) env.barWidget.calls[#env.barWidget.calls + 1] = { kind = "text", value = value } end,
    setGlyphColor = function(value) env.barWidget.calls[#env.barWidget.calls + 1] = { kind = "glyph_color", value = value } end,
    setTooltip = function(value) env.barWidget.calls[#env.barWidget.calls + 1] = { kind = "tooltip", value = value } end,
    setVisible = function(value) env.barWidget.calls[#env.barWidget.calls + 1] = { kind = "visible", value = value } end,
  }

  env.panel = { renders = {}, current = nil }
  env.panel.render = function(content)
    env.panel.current = content
    env.panel.renders[#env.panel.renders + 1] = content
  end

  env.ui = {
    column = function(props, children) return { kind = "column", props = props, children = children } end,
    row = function(props, children) return { kind = "row", props = props, children = children } end,
    label = function(props) return { kind = "label", props = props } end,
    button = function(props) return { kind = "button", props = props } end,
    spacer = function(props) return { kind = "spacer", props = props } end,
    glyph = function(props) return { kind = "glyph", props = props } end,
  }

  _G.noctalia = env.noctalia
  _G.barWidget = env.barWidget
  return env
end

local function last_call(env, kind)
  for index = #env.barWidget.calls, 1, -1 do
    local call = env.barWidget.calls[index]
    if call.kind == kind then return call end
  end
  return nil
end

local function load_service(env)
  _G.noctalia = env.noctalia
  -- The service defers its first battery read by 30 s after load so
  -- PipeWire/WirePlumber can enumerate the dongle first; start the fake
  -- clock before that window and tick to its end so startup reads still
  -- happen at NOW=0 as the tests expect.
  if env.NOW == 0 then env.NOW = -30000 end
  local ok, err = pcall(dofile, plugin_dir .. "service.luau")
  if not ok then error("service load failed: " .. tostring(err)) end
  env.NOW = env.NOW + 30000
  _G.update()
end

local function load_widget(env)
  _G.noctalia = env.noctalia
  _G.barWidget = env.barWidget
  local ok, err = pcall(dofile, plugin_dir .. "g435.luau")
  if not ok then error("widget load failed: " .. tostring(err)) end
end

local function load_panel(env)
  _G.noctalia = env.noctalia
  _G.panel = env.panel
  _G.ui = env.ui
  local ok, err = pcall(dofile, plugin_dir .. "panel.luau")
  if not ok then error("panel load failed: " .. tostring(err)) end
end

local function state_of(env)
  return env.state_store.g435
end

-- 1. First read, poll throttle, no duplicate publishes.
do
  local env = make_env()
  env.config.volume_guard = false
  env.read_ok(31, 3675)
  load_service(env)

  local state = state_of(env)
  check(state ~= nil, "service publishes g435 state")
  eq(state.state, "ok", "startup reads ok")
  eq(state.percent, 31, "startup percentage")
  eq(state.millivolts, 3675, "startup voltage")
  eq(state.helper_available, true, "helper available")
  eq(state.reading, false, "not reading after startup")
  eq(state.volume_guard, "disabled", "volume guard disabled in this test")
  eq(#env.calls.run, 1, "one helper read at startup")
  eq(env.calls.run[1][1], "g435d", "helper argv uses PATH command")
  eq(env.calls.run[1][2], "read", "startup action is read")
  eq(env.calls.intervals[1], 2000, "service tick interval")

  local runs_before = #env.calls.run
  env.NOW = 1000
  _G.update()
  eq(#env.calls.run, runs_before, "no read before poll interval")

  env.NOW = 900001
  env.read_ok(40, 4000)
  _G.update()
  eq(state_of(env).percent, 40, "poll reads new percentage")
  eq(state_of(env).updated_at, 900001, "poll updates timestamp")
  eq(#env.calls.run, 2, "one helper read after poll interval")
end

-- 2. Audio busy: defer, keep last value, recover when idle.
do
  local env = make_env()
  env.config.volume_guard = false
  env.read_busy()
  load_service(env)

  local state = state_of(env)
  eq(state.state, "busy", "busy state reported")
  eq(state.audio_busy, true, "audio_busy flag")
  eq(state.reading, false, "busy read finished")
  eq(state.busy_since, 0, "busy_since recorded")
  eq(#env.calls.run, 1, "one busy read")

  env.NOW = 20000
  _G.update()
  eq(#env.calls.run, 1, "no read before busy retry")

  env.NOW = 35000
  env.read_ok(55, 4200)
  _G.update()
  state = state_of(env)
  eq(state.state, "ok", "recovers to ok")
  eq(state.percent, 55, "recovered percentage")
  eq(state.busy_since, nil, "busy_since cleared")
  eq(#env.calls.run, 2, "one retry read")
end

-- 3. Volume guard: ok/fixed, disabled by config.
do
  local env = make_env()
  env.config.volume_guard = true
  env.read_ok(50, 4000)
  env.guard(false, 174, 175)
  load_service(env)

  local state = state_of(env)
  eq(state.state, "ok", "volume guard test battery ok")
  eq(state.volume_guard, "ok", "guard already at max - 1")
  eq(state.volume_value, 174, "guard value")
  eq(state.volume_max, 175, "guard max")
  eq(#env.calls.run, 2, "read + volume guard")

  env.NOW = 20001
  env.guard(true, 174, 175)
  _G.update()
  eq(state_of(env).volume_guard, "fixed", "guard reports a fix")
  eq(#env.calls.run, 3, "second volume guard")

  env.NOW = 40001
  env.guard(false, 174, 175)
  _G.update()
  eq(state_of(env).volume_guard, "ok", "guard returns to ok")
  eq(#env.calls.run, 4, "third volume guard")

  env.read_ok(50, 4000)
  env.config.volume_guard = false
  _G.onConfigChanged()
  eq(state_of(env).volume_guard, "disabled", "guard disabled by config")
  eq(state_of(env).volume_value, nil, "guard value cleared")
  eq(#env.calls.run, 5, "config change starts one read")
  eq(env.calls.run[5][2], "read", "config change read is normal")
end

-- 3b. Volume guard with no device reports no_device, not ok.
do
  local env = make_env()
  env.config.volume_guard = true
  env.read_ok(50, 4000)
  env.push({ ok = true, device = false, changed = false, controls = {} })
  load_service(env)
  eq(state_of(env).volume_guard, "no_device", "guard reports no device")
  eq(state_of(env).volume_value, nil, "guard value cleared")
end

-- 4. Low battery notification with recovery hysteresis.
do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_low = true
  env.config.low_battery = 15
  env.read_ok(12, 3600)
  load_service(env)
  eq(#env.calls.notifications, 1, "low battery notified once")
  eq(env.calls.notifications[1].title, "G435 low battery", "low battery title")

  env.NOW = 900001
  env.read_ok(14, 3600)
  _G.update()
  eq(#env.calls.notifications, 1, "no repeat while still low")

  env.NOW = 1800001
  env.read_ok(20, 3600)
  _G.update()
  eq(#env.calls.notifications, 1, "recovery resets the notification latch")

  env.NOW = 2700001
  env.read_ok(10, 3600)
  _G.update()
  eq(#env.calls.notifications, 2, "notifies again after recovery")
end

-- 4b. Changing settings starts an immediate read instead of waiting for the poll.
do
  local env = make_env()
  env.config.volume_guard = false
  env.config.poll_seconds = 3600
  env.config.low_battery = 15
  env.read_ok(50, 4000)
  load_service(env)
  eq(#env.calls.run, 1, "startup read")

  env.NOW = 3599000
  env.read_ok(60, 4000)
  env.config.low_battery = 80
  _G.onConfigChanged()
  eq(#env.calls.run, 2, "config change starts an immediate read")
  eq(state_of(env).percent, 60, "immediate read completes")
end

-- 4c. A low threshold above 99 is clamped; 100 is not an unreachable latch.
do
  local env = make_env()
  env.config.volume_guard = false
  env.config.low_battery = 100
  env.read_ok(100, 4200)
  load_service(env)
  eq(#env.calls.notifications, 0, "threshold 100 clamped, no low notification")
  eq(state_of(env).low_notified, false, "no low latch at 100")
end

-- 5. Missing helper and ~/.local/bin fallback.
do
  local env = make_env()
  env.config.volume_guard = false
  env.helper_on_path = false
  env.helper_path = nil
  env.helper_exists = false
  load_service(env)
  local state = state_of(env)
  eq(state.helper_available, false, "helper unavailable")
  eq(state.state, "missing_helper", "missing helper state")
  contains(state.last_error, "not found", "missing helper message")
  eq(#env.calls.run, 0, "no helper call when missing")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.helper_on_path = false
  env.helper_path = "/home/tester/.local/bin/g435d"
  env.helper_exists = true
  env.read_ok(33, 3700)
  load_service(env)
  eq(state_of(env).percent, 33, "fallback helper reads battery")
  eq(env.calls.run[1][1], "/home/tester/.local/bin/g435d", "fallback helper path")
end

-- 5b. Missing helper notifications follow notify_errors and dedupe across restart.
do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_errors = true
  env.helper_on_path = false
  env.helper_path = nil
  env.helper_exists = false
  load_service(env)
  eq(state_of(env).state, "missing_helper", "missing helper state with notifications")
  eq(#env.calls.notifications, 1, "missing helper notified when enabled")
  contains(env.calls.notifications[1].body, "not found", "missing helper notification body")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_errors = false
  env.helper_on_path = false
  env.helper_path = nil
  env.helper_exists = false
  load_service(env)
  eq(#env.calls.notifications, 0, "missing helper not notified when disabled")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_low = true
  env.config.low_battery = 15
  env.state_store.g435 = { low_notified = true }
  env.read_ok(10, 3600)
  load_service(env)
  eq(#env.calls.notifications, 0, "low latch restored from state")
  eq(state_of(env).low_notified, true, "low latch persisted in state")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_errors = true
  env.state_store.g435 = { last_error_notified = "boom" }
  env.push({ ok = false, error = "boom" }, 2)
  load_service(env)
  eq(#env.calls.notifications, 0, "error dedupe restored from state")
  eq(state_of(env).last_error_notified, "boom", "error dedupe persisted in state")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.config.notify_errors = true
  env.read_ok(31, 3675)
  load_service(env)
  env.NOW = 900001
  env.push({ ok = false, error = "boom" }, 2)
  _G.update()
  eq(#env.calls.notifications, 1, "first error notified")
  env.NOW = 1800001
  env.push({ ok = false, error = "boom" }, 2)
  _G.update()
  eq(#env.calls.notifications, 1, "same error not repeated")
  env.NOW = 2700001
  env.push({ ok = false, error = "boom2" }, 2)
  _G.update()
  eq(#env.calls.notifications, 2, "new error notified")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.read_ok(31, 3675)
  load_service(env)
  eq(state_of(env).percent, 31, "lifecycle startup reads battery")

  env.NOW = 900001
  _G.onSuspend()
  env.read_ok(40, 4000)
  _G.update()
  eq(#env.calls.run, 1, "suspend blocks new reads")

  _G.onResume()
  eq(#env.calls.run, 1, "resume defers the read while devices re-enumerate")
  env.NOW = 930001
  _G.update()
  eq(#env.calls.run, 2, "resume read starts after the delay")
  eq(env.calls.run[2][2], "read", "resume uses a normal read")
  eq(#env.calls.run[2], 2, "resume read is not forced")
  eq(state_of(env).percent, 40, "resumed read updates state")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.push({ ok = false, error = "headset_off", message = "the dongle reports the headset as off or not connected" }, 2)
  load_service(env)
  eq(state_of(env).state, "headset_off", "headset_off reports its own state")
  eq(state_of(env).last_error, nil, "headset_off is not stored as an error")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.read_ok(31, 3675)
  _G.noctalia = env.noctalia
  local ok, err = pcall(dofile, plugin_dir .. "service.luau")
  check(ok, "deferral service loads: " .. tostring(err))
  eq(#env.calls.run, 0, "first read is deferred after load")
  env.NOW = 29999
  _G.update()
  eq(#env.calls.run, 0, "first read still deferred before the delay")
  env.NOW = 30000
  _G.update()
  eq(#env.calls.run, 1, "first read runs after the delay")
  eq(state_of(env).percent, 31, "deferred first read completes")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.defer_reads = true
  env.read_ok(31, 3675)
  load_service(env)
  eq(state_of(env).reading, true, "watchdog starts with read in flight")

  env.NOW = 11000
  _G.update()
  eq(#env.calls.run, 1, "watchdog does not start a concurrent retry")
  eq(state_of(env).reading, false, "watchdog abandons the timed-out read")

  local stale = env.pending_reads[1]
  stale.cb({
    exitCode = 0,
    stdout = env.json({ ok = true, percent = 99, millivolts = 4000 }),
    stderr = "",
  })
  eq(state_of(env).percent, nil, "stale read callback ignored")

  env.NOW = 70999
  _G.update()
  eq(#env.calls.run, 1, "watchdog retry waits for backoff")
  env.NOW = 71000
  _G.update()
  eq(#env.calls.run, 2, "watchdog retry starts after backoff")
  eq(state_of(env).reading, true, "watchdog retry is in flight")

  local retry = env.pending_reads[2]
  retry.cb({
    exitCode = 0,
    stdout = env.json({ ok = true, percent = 55, millivolts = 4200 }),
    stderr = "",
  })
  eq(state_of(env).percent, 55, "retry read completes")
  eq(state_of(env).state, "ok", "retry returns to ok")
end

do
  local env = make_env()
  env.config.volume_guard = false
  env.read_ok(31, 3675)
  env.state_store["g435_refresh"] = 0
  env.state_store["g435_force_refresh"] = 0
  load_service(env)
  eq(state_of(env).percent, 31, "refresh keys startup reads battery")

  env.NOW = 900001
  env.noctalia.state.set("g435_refresh", 1)
  eq(#env.calls.run, 2, "normal refresh starts read")
  eq(env.calls.run[2][2], "read", "normal refresh uses read")
  eq(#env.calls.run[2], 2, "normal refresh is not forced")

  env.NOW = 900002
  env.noctalia.state.set("g435_force_refresh", 1)
  eq(#env.calls.run, 3, "force refresh starts read")
  eq(env.calls.run[3][3], "--force", "force refresh uses force")
end

-- 6. selftest IPC writes the current snapshot.
do
  local env = make_env()
  env.config.volume_guard = false
  env.read_ok(31, 3675)
  load_service(env)
  _G.onIpc("selftest")
  eq(#env.calls.writes, 1, "selftest writes one file")
  check(env.calls.writes[1].path:find("g435-selftest.json", 1, true) ~= nil, "selftest filename")
  contains(env.calls.writes[1].content, '"state":"ok"', "selftest contains state")
  contains(env.calls.writes[1].content, '"percent":31', "selftest contains percentage")
end

-- 7. Widget rendering and click refresh.
do
  local env = make_env()
  env.config.show_percentage = true
  env.config.glyph = "battery"
  env.config.show_voltage = true
  env.config.low_battery = 15
  env.state_store.g435 = {
    state = "ok",
    percent = 31,
    millivolts = 3675,
    updated_at = env.NOW - 120000,
    last_error = nil,
    audio_busy = false,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = nil,
  }
  load_widget(env)

  eq(last_call(env, "glyph").value, "battery-1", "widget glyph follows percentage")
  eq(last_call(env, "text").value, "31%", "widget percentage")
  eq(last_call(env, "glyph_color").value, "primary", "widget ok color")

  local tooltip = last_call(env, "tooltip").value
  local battery_row
  for _, row in ipairs(tooltip) do
    if row.key == "ui.battery" then battery_row = row end
  end
  check(battery_row ~= nil and battery_row.value == "31%", "tooltip has battery percentage")

  _G.onClick()
  eq(#env.calls.toggles, 1, "click opens panel")
  eq(env.calls.toggles[1], "Denyl911/g435-battery:g435-panel", "click opens panel id")

  local busy = {
    state = "busy",
    percent = 44,
    millivolts = 3900,
    updated_at = env.NOW,
    last_error = nil,
    audio_busy = true,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = env.NOW,
  }
  env.state_store.g435 = busy
  env.watchers.g435[1](busy)
  eq(last_call(env, "text").value, "44%", "busy keeps last percentage")
  eq(last_call(env, "glyph_color").value, "warning", "busy warning color")

  local none = {
    state = "no_device",
    percent = 31,
    millivolts = 3675,
    updated_at = env.NOW,
    last_error = nil,
    audio_busy = false,
    volume_guard = "no_device",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = nil,
  }
  env.state_store.g435 = none
  env.watchers.g435[1](none)
  eq(last_call(env, "text").value, "–", "no device dash")
  eq(last_call(env, "glyph_color").value, "on_surface_variant", "no device muted color")
  eq(last_call(env, "visible").value, true, "widget visible by default without device")

  local failed = {
    state = "error",
    percent = nil,
    millivolts = nil,
    updated_at = nil,
    last_error = "boom",
    audio_busy = false,
    volume_guard = "unavailable",
    volume_value = nil,
    volume_max = nil,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = nil,
  }
  env.state_store.g435 = failed
  env.watchers.g435[1](failed)
  eq(last_call(env, "text").value, "!", "error exclamation")
  eq(last_call(env, "glyph_color").value, "error", "error color")

  local reading = {
    state = "reading",
    percent = nil,
    millivolts = nil,
    updated_at = nil,
    last_error = nil,
    audio_busy = false,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = true,
    busy_since = nil,
  }
  env.state_store.g435 = reading
  env.watchers.g435[1](reading)
  eq(last_call(env, "text").value, "…", "reading ellipsis")
end

do
  local env = make_env()
  env.config.hide_when_no_headset = true
  env.config.low_battery = 15
  local function st(name, percent)
    return {
      state = name, percent = percent, millivolts = 3800, updated_at = env.NOW,
      last_error = nil, audio_busy = false, volume_guard = "ok", volume_value = 174,
      volume_max = 175, helper_available = true, poll_seconds = 900, reading = false,
      busy_since = nil,
    }
  end
  env.state_store.g435 = st("ok", 50)
  load_widget(env)
  eq(last_call(env, "visible").value, true, "hide option keeps widget with headset")
  env.watchers.g435[1](st("no_device", nil))
  eq(last_call(env, "visible").value, false, "hide option hides widget without dongle")
  env.watchers.g435[1](st("headset_off", nil))
  eq(last_call(env, "visible").value, false, "hide option hides widget when headset off")
  env.watchers.g435[1](st("error", nil))
  eq(last_call(env, "visible").value, true, "hide option keeps widget on error")
  env.watchers.g435[1](st("ok", 50))
  eq(last_call(env, "visible").value, true, "hide option restores widget with headset")
end

do
  local env = make_env()
  env.config.low_battery = 100
  env.state_store.g435 = {
    state = "ok",
    percent = 100,
    millivolts = 4200,
    updated_at = env.NOW,
    last_error = nil,
    audio_busy = false,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = nil,
  }
  load_widget(env)
  eq(last_call(env, "text").value, "100%", "widget shows 100%")
  eq(last_call(env, "glyph_color").value, "primary", "widget clamps threshold to 99")
end

do
  local env = make_env()
  env.config.show_percentage = true
  env.config.glyph = "battery"
  env.config.show_voltage = false
  env.config.low_battery = 15
  local function check(percent, expected)
    env.state_store.g435 = {
      state = "ok",
      percent = percent,
      millivolts = 3675,
      updated_at = env.NOW,
      last_error = nil,
      audio_busy = false,
      volume_guard = "ok",
      volume_value = 174,
      volume_max = 175,
      helper_available = true,
      poll_seconds = 900,
      reading = false,
      busy_since = nil,
    }
    load_widget(env)
    eq(last_call(env, "glyph").value, expected, "battery glyph at " .. percent .. "%")
  end
  check(100, "battery-3")
  check(80, "battery-3")
  check(66, "battery-3")
  check(65, "battery-2")
  check(50, "battery-2")
  check(33, "battery-2")
  check(32, "battery-1")
  check(10, "battery-1")
  check(9, "battery-off")
  check(0, "battery-off")

  env.config.glyph = "bluetooth"
  env.state_store.g435 = {
    state = "ok",
    percent = 80,
    millivolts = 3675,
    updated_at = env.NOW,
    last_error = nil,
    audio_busy = false,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
    poll_seconds = 900,
    reading = false,
    busy_since = nil,
  }
  load_widget(env)
  eq(last_call(env, "glyph").value, "bluetooth", "custom glyph respected")

  if _G.onMiddleClick then
    _G.onMiddleClick()
    eq(env.calls.open_settings, 1, "middle click opens plugin settings")
  else
    check(false, "widget defines onMiddleClick")
  end
end

local function walk_tree(node, fn)
  if type(node) ~= "table" then return end
  fn(node)
  if node.children then
    for _, child in ipairs(node.children) do walk_tree(child, fn) end
  end
end

local function find_glyph(root)
  local found
  walk_tree(root, function(node)
    if node.kind == "glyph" then found = node end
  end)
  return found
end

local function find_button(root, text)
  local found
  walk_tree(root, function(node)
    if node.kind == "button" and node.props.text == text then found = node end
  end)
  return found
end

local function find_label(root, needle)
  local found
  walk_tree(root, function(node)
    if node.kind == "label" and type(node.props.text) == "string" and node.props.text:find(needle, 1, true) then
      found = node
    end
  end)
  return found
end

do
  local env = make_env()
  env.config.low_battery = 100
  env.state_store.g435 = {
    state = "ok",
    percent = 31,
    millivolts = 3675,
    updated_at = env.NOW - 60000,
    last_error = nil,
    audio_busy = false,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
  }
  env.state_store["g435_refresh"] = 0
  env.state_store["g435_force_refresh"] = 0
  load_panel(env)

  local root = env.panel.current
  local glyph = find_glyph(root)
  check(glyph ~= nil and glyph.props.name == "battery-1", "panel glyph follows percentage")
  check(find_label(root, "31%") ~= nil, "panel shows battery percentage")
  check(find_label(root, "3675 mV") ~= nil, "panel shows voltage")
  check(find_label(root, "99%") ~= nil, "panel clamps low threshold to 99")
  check(find_label(root, "100%") == nil, "panel does not show 100% threshold")
  check(find_button(root, "Refresh") ~= nil, "panel has refresh button")
  check(find_button(root, "Force refresh") ~= nil, "panel has force refresh button")

  find_button(root, "Refresh").props.onClick()
  eq(env.state_store["g435_refresh"], 1, "panel refresh requests normal refresh")
  eq(env.state_store["g435_force_refresh"], 0, "panel refresh is not forced")

  local settings_button = find_button(root, "Settings")
  check(settings_button ~= nil, "panel has settings button")
  settings_button.props.onClick()
  eq(env.calls.open_settings, 1, "settings button opens plugin settings")

  find_button(env.panel.current, "Force refresh").props.onClick()
  eq(env.state_store["g435_force_refresh"], 0, "force refresh needs confirmation")
  check(find_button(env.panel.current, "Confirm force refresh") ~= nil, "force confirmation button")
  find_button(env.panel.current, "Confirm force refresh").props.onClick()
  eq(env.state_store["g435_force_refresh"], 1, "confirmed force requests force refresh")

  local busy = {
    state = "busy",
    percent = 44,
    millivolts = 3900,
    updated_at = env.NOW,
    last_error = nil,
    audio_busy = true,
    volume_guard = "ok",
    volume_value = 174,
    volume_max = 175,
    helper_available = true,
  }
  env.state_store.g435 = busy
  env.watchers.g435[1](busy)
  check(find_label(env.panel.current, "Audio is playing; a normal read will wait.") ~= nil,
    "panel shows busy hint")
end

print(string.format("%d checks, %d failures", checks, failures))
if failures > 0 then os.exit(1) end
print("plugin tests: OK")
