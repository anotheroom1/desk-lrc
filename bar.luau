--!nonstrict
-- Desk LRC bar button: microphone glyph only. Clicking toggles the control
-- panel; lyrics themselves are shown by the desktop widget.

local PANEL_ID = "anotheroom/desk-lrc:panel"

local IDLE_INTERVAL_MS = 250
local lastRenderKey = nil

local function refresh()
  local open = noctalia.state.get("panel_open") == true
  local key = if open then "open" else "closed"
  if key == lastRenderKey then
    return
  end
  lastRenderKey = key

  barWidget.setTooltip(noctalia.tr("bar.tooltip"))
  barWidget.render(ui.row({ key = "bar", gap = 0, align = "center", justify = "center" }, {
    ui.glyph({
      key = "glyph",
      name = "microphone-2",
      size = 14,
      color = if open then "primary" else nil,
    }),
  }))
end

function onClick()
  noctalia.togglePanel(PANEL_ID)
end

function update()
  refresh()
end

noctalia.setUpdateInterval(IDLE_INTERVAL_MS)
refresh()
