--!nonstrict
-- Desk LRC bar button: microphone glyph only. Clicking toggles the control
-- panel; lyrics themselves are shown by the desktop widget.

local PANEL_ID = "anotheroom/desk-lrc:panel"

local lastRenderKey = nil

local function refresh()
  local open = noctalia.state.get("panel_open") == true
  local key = if open then "open" else "closed"
  if key == lastRenderKey then
    return
  end
  lastRenderKey = key

  barWidget.setTooltip(noctalia.tr("bar.tooltip"))
  -- The row's padding gives the button a comfortable 34px click target even
  -- when the bar has no capsule padding around widgets.
  barWidget.render(ui.row({
    key = "bar",
    gap = 0,
    paddingH = 10,
    paddingV = 4,
    align = "center",
    justify = "center",
  }, {
    ui.glyph({
      key = "glyph",
      name = "microphone-2",
      size = 14,
      color = if open then "primary" else nil,
    }),
  }))
end

local function togglePanel()
  noctalia.togglePanel(PANEL_ID)
end

function onClick()
  togglePanel()
end

-- The manifest binds left click to `panel-toggle`, which the bar dispatches
-- directly on the outer gesture area (covering the whole button). This handler
-- remains for deliberate IPC toggles and for setups without an action binding.
function onIpc(event)
  if event == "toggle" then
    togglePanel()
  end
end

-- Update the active color as soon as the panel opens/closes instead of waiting
-- for a polling tick.
noctalia.state.watch("panel_open", function()
  refresh()
end)

refresh()
