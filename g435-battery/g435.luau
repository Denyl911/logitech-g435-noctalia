--!nonstrict
-- Bar widget: G435 battery percentage, state and diagnostics.
--
-- Click forces a battery read (g435d read --force). The background service
-- publishes the `g435` snapshot; this entry only renders it.

local REFRESH_KEY = "g435_refresh"
local state = noctalia.state.get("g435") or {}
local last_text = ""
local last_glyph = "battery"
local last_color = "primary"

local function tr(key)
  return noctalia.tr(key)
end

local function state_label()
  if state == nil then return tr("ui.state_reading") end
  local key = "ui.state_" .. tostring(state.state)
  if state.state == "missing_helper" then key = "ui.state_missing_helper" end
  local label = noctalia.tr(key)
  if label == key then return tostring(state.state) end
  return label
end

local function format_age(ms)
  if ms == nil then return "—" end
  local seconds = math.floor(math.max(0, ms) / 1000)
  if seconds < 60 then return seconds .. "s" end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then return minutes .. " min" end
  local hours = math.floor(minutes / 60)
  if hours < 24 then return hours .. " h" end
  return math.floor(hours / 24) .. " d"
end

local function volume_text(value)
  if value.volume_guard == "disabled" then return tr("ui.volume_disabled") end
  if value.volume_guard == "no_device" then return tr("ui.volume_no_device") end
  if value.volume_guard == "unavailable" then return tr("ui.volume_unavailable") end
  if value.volume_value ~= nil and value.volume_max ~= nil then
    local label = value.volume_guard == "fixed" and tr("ui.volume_fixed") or tr("ui.volume_ok")
    return label .. " (" .. math.floor(value.volume_value) .. "/" .. math.floor(value.volume_max) .. ")"
  end
  return tr("ui.volume_unknown")
end

local function render()
  local show_percentage = noctalia.getConfig("show_percentage") ~= false
  local glyph = noctalia.getConfig("glyph") or "battery"
  local show_voltage = noctalia.getConfig("show_voltage") ~= false
  local threshold = tonumber(noctalia.getConfig("low_battery")) or 15

  barWidget.setGlyph(glyph)

  local text = ""
  local color = "primary"

  if state == nil then
    text = "…"
    color = "on_surface_variant"
  elseif state.reading == true and state.percent == nil then
    text = "…"
    color = "primary"
  elseif state.state == "reading" then
    if state.percent ~= nil then
      text = show_percentage and (math.floor(state.percent) .. "%") or ""
      color = "primary"
    else
      text = "…"
      color = "primary"
    end
  elseif state.state == "busy" then
    if state.percent ~= nil then
      text = show_percentage and (math.floor(state.percent) .. "%") or ""
    else
      text = "…"
    end
    color = "warning"
  elseif state.state == "no_device" then
    text = "–"
    color = "on_surface_variant"
  elseif state.state == "error" or state.state == "missing_helper" then
    text = "!"
    color = "error"
  elseif state.state == "ok" and state.percent ~= nil then
    text = show_percentage and (math.floor(state.percent) .. "%") or ""
    color = state.percent <= threshold and "warning" or "primary"
  else
    if state.percent ~= nil then
      text = show_percentage and (math.floor(state.percent) .. "%") or ""
      color = "on_surface_variant"
    else
      text = "–"
      color = "on_surface_variant"
    end
  end

  last_text = text
  last_color = color
  last_glyph = glyph

  local dir = noctalia.pluginDataDir()
  if dir ~= nil then
    noctalia.writeFile(dir .. "/g435-widget-status.json", noctalia.json.encode({
      text = last_text,
      glyph = last_glyph,
      color = last_color,
      state = state ~= nil and state.state or nil,
      percent = state ~= nil and state.percent or nil,
      millivolts = state ~= nil and state.millivolts or nil,
      helper_available = state ~= nil and state.helper_available or nil,
      volume_guard = state ~= nil and state.volume_guard or nil,
    }))
  end

  barWidget.setText(text)
  barWidget.setGlyphColor(color)

  local rows = {
    { key = tr("ui.title"), value = state == nil and "…" or state_label() },
  }

  if state ~= nil then
    if state.percent ~= nil then
      table.insert(rows, { key = tr("ui.battery"), value = math.floor(state.percent) .. "%" })
      if show_voltage and state.millivolts ~= nil then
        table.insert(rows, { key = tr("ui.voltage"), value = math.floor(state.millivolts) .. " mV" })
      end
      if state.updated_at ~= nil then
        table.insert(rows, {
          key = tr("ui.last_update"),
          value = format_age(noctalia.nowMs() - state.updated_at) .. " " .. tr("ui.ago"),
        })
      end
    end

    table.insert(rows, {
      key = tr("ui.audio"),
      value = state.audio_busy and tr("ui.audio_playing") or tr("ui.audio_idle"),
    })
    table.insert(rows, { key = tr("ui.volume"), value = volume_text(state) })

    if state.state == "busy" then
      table.insert(rows, { key = tr("ui.state_busy"), value = tr("ui.busy_hint") })
    end
    if state.state == "reading" or state.reading == true then
      table.insert(rows, { key = tr("ui.state_reading"), value = tr("ui.refreshing") })
    end
    if state.last_error ~= nil then
      table.insert(rows, { key = tr("ui.error"), value = state.last_error })
    end
    if state.helper_available == false then
      table.insert(rows, { key = tr("ui.helper"), value = tr("ui.helper_missing_message") })
    end
  end

  barWidget.setTooltip(rows)
end

noctalia.state.watch("g435", function(value)
  state = value
  render()
end)

function update()
  noctalia.setUpdateInterval(2000)
  render()
end

function onClick()
  local current = tonumber(noctalia.state.get(REFRESH_KEY)) or 0
  noctalia.state.set(REFRESH_KEY, current + 1)
end

render()

function onIpc(event, _payload)
  if event == "status" then
    local dir = noctalia.pluginDataDir()
    if dir ~= nil then
      noctalia.writeFile(dir .. "/g435-widget-status.json", noctalia.json.encode({
        text = last_text,
        glyph = last_glyph,
        color = last_color,
        state = state ~= nil and state.state or nil,
        percent = state ~= nil and state.percent or nil,
        millivolts = state ~= nil and state.millivolts or nil,
        helper_available = state ~= nil and state.helper_available or nil,
        volume_guard = state ~= nil and state.volume_guard or nil,
      }))
    end
  end
end