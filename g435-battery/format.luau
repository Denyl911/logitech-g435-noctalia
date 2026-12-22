--!nonstrict
-- Shared display formatting for the G435 bar widget and panel.

local M = {}

function M.format_age(ms)
  if ms == nil then return "—" end
  local seconds = math.floor(math.max(0, ms) / 1000)
  if seconds < 60 then return seconds .. "s" end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then return minutes .. " min" end
  local hours = math.floor(minutes / 60)
  if hours < 24 then return hours .. " h" end
  return math.floor(hours / 24) .. " d"
end

function M.volume_text(state, tr, prefix)
  if state.volume_guard == "disabled" then return tr(prefix .. ".volume_disabled") end
  if state.volume_guard == "no_device" then return tr(prefix .. ".volume_no_device") end
  if state.volume_guard == "unavailable" then return tr(prefix .. ".volume_unavailable") end
  if state.volume_value ~= nil and state.volume_max ~= nil then
    local label = state.volume_guard == "fixed" and tr(prefix .. ".volume_fixed") or tr(prefix .. ".volume_ok")
    return label .. " (" .. math.floor(state.volume_value) .. "/" .. math.floor(state.volume_max) .. ")"
  end
  return tr(prefix .. ".volume_unknown")
end

return M