--!nonstrict
-- Panel: G435 battery details, refresh actions and settings.
--
-- The panel only reads the service snapshot and asks the service to refresh.
-- Normal refresh waits while audio is playing; forced refresh is explicit and
-- can interrupt audio/microphone for about 0.6 s.

local REFRESH_KEY = "g435_refresh"
local FORCE_REFRESH_KEY = "g435_force_refresh"

local confirm_force = false
local render
local fmt = require("./format.luau")

local function tr(key)
  return noctalia.tr(key)
end

local function state_text(state)
  if state == nil then return tr("panel.waiting") end
  local key = "panel.state_" .. tostring(state.state)
  local label = tr(key)
  if label == key then return tostring(state.state) end
  return label
end

local function request(force)
  if force then
    if not confirm_force then
      confirm_force = true
      render()
      return
    end
    local current = tonumber(noctalia.state.get(FORCE_REFRESH_KEY)) or 0
    noctalia.state.set(FORCE_REFRESH_KEY, current + 1)
    confirm_force = false
  else
    local current = tonumber(noctalia.state.get(REFRESH_KEY)) or 0
    noctalia.state.set(REFRESH_KEY, current + 1)
  end
  render()
end

function render()
  local raw = noctalia.state.get("g435")
  local state = raw or {}
  local status_color = "primary"
  if state.state == "busy" then
    status_color = "primary"
  elseif state.state == "error" or state.state == "missing_helper" then
    status_color = "error"
  elseif state.state == "no_device" or state.state == "headset_off" then
    status_color = "on_surface_variant"
  end
  local icon = fmt.battery_glyph(state.percent, "battery")

  local children = {}
  -- Title alone on its row: with the action buttons a long state text
  -- ("Busy - audio playing") pushed them out of the panel.
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.glyph({ name = icon, size = 18, color = status_color }),
    ui.label({
      text = tr("panel.title") .. " · " .. state_text(raw),
      fontSize = 16,
      fontWeight = "bold",
      color = status_color,
    }),
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.spacer({ flexGrow = 1 }),
    ui.button({
      text = tr("panel.refresh"),
      variant = "secondary",
      controlSize = "sm",
      onClick = function() request(false) end,
    }),
    ui.button({
      text = tr("panel.settings"),
      variant = "ghost",
      controlSize = "sm",
      onClick = function() noctalia.openSettings() end,
    }),
  })

  if confirm_force then
    children[#children + 1] = ui.label({
      text = tr("panel.force_warning"),
      color = "error",
      fontSize = 11,
    })
    children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
      ui.button({
        text = tr("panel.confirm_force"),
        variant = "secondary",
        controlSize = "sm",
        onClick = function() request(true) end,
      }),
      ui.button({
        text = tr("panel.cancel"),
        variant = "ghost",
        controlSize = "sm",
        onClick = function()
          confirm_force = false
          render()
        end,
      }),
    })
  else
    children[#children + 1] = ui.button({
      text = tr("panel.force_refresh"),
      variant = "secondary",
      controlSize = "sm",
      onClick = function() request(true) end,
    })
  end

  if state.percent ~= nil then
    children[#children + 1] = ui.label({
      text = tr("panel.battery") .. ": " .. math.floor(state.percent) .. "%",
      fontSize = 13,
    })
    if state.millivolts ~= nil then
      children[#children + 1] = ui.label({
        text = tr("panel.voltage") .. ": " .. math.floor(state.millivolts) .. " mV",
        color = "on_surface_variant",
      })
    end
    if state.updated_at ~= nil then
      children[#children + 1] = ui.label({
        text = tr("panel.last_update") .. ": " .. fmt.format_age(noctalia.nowMs() - state.updated_at) .. " " .. tr("panel.ago"),
        color = "on_surface_variant",
      })
    end
  else
    children[#children + 1] = ui.label({
      text = tr("panel.no_data"),
      color = "on_surface_variant",
    })
  end

  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.audio"), width = 90, color = "on_surface_variant" }),
    ui.label({ text = state.audio_busy and tr("panel.audio_playing") or tr("panel.audio_idle") }),
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.volume"), width = 90, color = "on_surface_variant" }),
    ui.label({ text = fmt.volume_text(state, tr, "panel") }),
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.helper"), width = 90, color = "on_surface_variant" }),
    ui.label({ text = state.helper_available == false and tr("panel.helper_missing") or tr("panel.helper_ok") }),
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.poll"), width = 90, color = "on_surface_variant" }),
    ui.label({ text = tostring(math.floor(tonumber(noctalia.getConfig("poll_seconds")) or 900)) .. "s" }),
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.low_threshold"), width = 90, color = "on_surface_variant" }),
    ui.label({ text = math.floor(math.min(99, tonumber(noctalia.getConfig("low_battery")) or 15)) .. "%" }),
  })

  if state.state == "busy" then
    children[#children + 1] = ui.label({
      text = tr("panel.busy_hint"),
      color = "primary",
      fontSize = 11,
    })
  elseif state.state == "reading" then
    children[#children + 1] = ui.label({
      text = tr("panel.reading"),
      color = "primary",
      fontSize = 11,
    })
  end

  if state.last_error ~= nil then
    children[#children + 1] = ui.label({
      text = tr("panel.error") .. ": " .. state.last_error,
      color = "error",
      fontSize = 11,
      maxLines = 3,
    })
  end
  if state.helper_available == false then
    children[#children + 1] = ui.label({
      text = tr("panel.helper_install"),
      color = "error",
      fontSize = 11,
    })
  end

  panel.render(ui.column({ gap = 8, padding = 12 }, children))
end

noctalia.state.watch("g435", function(_value)
  render()
end)

render()