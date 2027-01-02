--!nonstrict
-- Desk LRC desktop widget: a [[desktop_widget]] client of the lyrics service.
--
-- The service publishes the lyrics for the active player in noctalia.state
-- ("lyrics"); this widget follows playback and draws a clipped block of
-- centred lines. The active line is full size and bright, the surrounding
-- lines are smaller and dimmer, like wyt4r's LyricsWidget.qml.
--
-- The same desktop_widget entry works on the lockscreen by adding it to
-- [lockscreen_widgets] in the Noctalia config.

local playback = require("./playback.luau")
local language = require("./language.luau")
local romanizationHelper = require("./romanization.luau")

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function charWidthFactor(cp)
  if cp == 32 then
    return 0.32
  end
  if cp >= 0x2E80 or (cp >= 0xAC00 and cp <= 0xD7AF) then
    return 1.0
  end
  if (cp >= 0x0370 and cp <= 0x06FF) or (cp >= 0x0900 and cp <= 0x0E7F) then
    return 0.68
  end
  if cp >= 65 and cp <= 90 then
    if cp == 77 or cp == 87 then -- M, W
      return 0.95
    end
    return 0.68
  end
  if cp >= 97 and cp <= 122 then
    if cp == 109 or cp == 119 then -- m, w
      return 0.9
    end
    return 0.55
  end
  if cp >= 48 and cp <= 57 then
    return 0.58
  end
  return 0.45
end

-- Estimate how many visual lines a label needs at the configured width.
-- Only used to reserve enough row height; the actual wrapping is done by
-- Noctalia's label (the lyric itself stays one logical line).
local function estimateLineCount(text, fontSize, availableWidth)
  if type(text) ~= "string" or text == "" then
    return 1
  end
  local newlineCount = 0
  for _ in string.gmatch(text, "\n") do
    newlineCount += 1
  end
  local units = 0
  local i = 1
  local length = #text
  while i <= length do
    local byte = string.byte(text, i)
    local cp = byte
    local step = 1
    if byte >= 0xF0 then
      local b2 = string.byte(text, i + 1) or 0
      local b3 = string.byte(text, i + 2) or 0
      local b4 = string.byte(text, i + 3) or 0
      cp = (byte - 0xF0) * 0x40000 + (b2 % 64) * 0x1000 + (b3 % 64) * 64 + (b4 % 64)
      step = 4
    elseif byte >= 0xE0 then
      local b2 = string.byte(text, i + 1) or 0
      local b3 = string.byte(text, i + 2) or 0
      cp = (byte - 0xE0) * 0x1000 + (b2 % 64) * 64 + (b3 % 64)
      step = 3
    elseif byte >= 0xC0 then
      local b2 = string.byte(text, i + 1) or 0
      cp = (byte - 0xC0) * 64 + (b2 % 64)
      step = 2
    end
    units += charWidthFactor(cp)
    i += step
  end
  local available = math.max(1, (availableWidth or 1) - 8)
  -- Keep a small safety margin, but not so much that a line which fits on one
  -- row reserves an empty second row (that showed up as a blank gap between the
  -- original lyric and its romanization/translation).
  local lines = math.ceil((units * fontSize * 1.02) / available)
  return math.max(1, lines + newlineCount)
end

-- ── Settings ────────────────────────────────────────────────────────────────

local FONT_SIZE = math.floor(clamp(tonumber(noctalia.getConfig("font_size")) or 22, 8, 96))
local INACTIVE_FONT_SIZE = math.floor(clamp(tonumber(noctalia.getConfig("inactive_font_size")) or 16, 6, 96))
local WIDTH = math.floor(clamp(tonumber(noctalia.getConfig("width")) or 640, 100, 4000))
local VISIBLE_LINES = math.floor(clamp(tonumber(noctalia.getConfig("visible_lines")) or 5, 1, 15))
local ACTIVE_COLOR = noctalia.getConfig("active_color") or "#ffffff"
local INACTIVE_COLOR = noctalia.getConfig("inactive_color") or "#d5d5d5"
local TEXT_OUTLINE = noctalia.getConfig("text_outline") ~= false
local TEXT_OUTLINE_WIDTH = math.floor(clamp(tonumber(noctalia.getConfig("text_outline_width")) or 2, 0, 8))
local TEXT_OUTLINE_COLOR = noctalia.getConfig("text_outline_color") or "#000000"
local ANIMATE = noctalia.getConfig("animate") ~= false
local HIDE_WHEN_NO_MEDIA = noctalia.getConfig("hide_when_no_media") ~= false
local HIDE_WHEN_IDLE = noctalia.getConfig("hide_when_idle") == true
local HIDE_WHEN_LOADING = noctalia.getConfig("hide_when_loading") ~= false
local HIDE_WHEN_NO_LYRICS = noctalia.getConfig("hide_when_no_lyrics") ~= false
local TRANSLATION_MODE = noctalia.getConfig("translation_mode") or "below"
if TRANSLATION_MODE ~= "replace" then
  TRANSLATION_MODE = "below"
end
local TRANSLATION_FONT_SIZE = math.floor(clamp(tonumber(noctalia.getConfig("translation_font_size")) or 12, 6, 96))
local TRANSLATION_COLOR = noctalia.getConfig("translation_color") or "#a8a8a8"
local ROMANIZATION_FONT_SIZE = math.floor(clamp(tonumber(noctalia.getConfig("romanization_font_size")) or 12, 6, 96))
local ROMANIZATION_COLOR = noctalia.getConfig("romanization_color") or "#c0c0c0"
local AI_ROMANIZATION = noctalia.getConfig("ai_romanization") == true
local SHOW_ROMANIZATION = noctalia.getConfig("show_romanization") ~= false
local SHOW_TRANSLATION = noctalia.getConfig("show_translation") ~= false
local LYRIC_GAP = math.floor(clamp(tonumber(noctalia.getConfig("lyric_gap")) or 6, 0, 64))
local ELEMENT_GAP = math.floor(clamp(tonumber(noctalia.getConfig("element_gap")) or 0, 0, 64))
local TRANSLATION_GAP = math.floor(clamp(tonumber(noctalia.getConfig("translation_gap")) or 0, 0, 64))
local MAX_LINES = math.floor(clamp(tonumber(noctalia.getConfig("max_lines")) or 3, 1, 6))

-- The font ships with the plugin (Monocraft, SIL OFL 1.1). If loadFont fails,
-- an installed system font with the same family name can still be used.
local FONT_SETTING = noctalia.getConfig("font_family") or "Monocraft"
local loadedFamily = noctalia.loadFont("fonts/Monocraft.ttf")
local FONT_FAMILY = FONT_SETTING
if (FONT_SETTING == "" or FONT_SETTING == "Monocraft") and loadedFamily then
  FONT_FAMILY = loadedFamily
end
if FONT_FAMILY == "" then
  FONT_FAMILY = nil
end

-- ── Layout ──────────────────────────────────────────────────────────────────

local INACTIVE_SCALE = clamp(INACTIVE_FONT_SIZE / FONT_SIZE, 0.1, 2)
-- Leave 1.5x the font size for every text row: font ascenders/descenders can
-- exceed a bare fontSize+4 box and the viewport clip would cut the bottom off.
local PRIMARY_HEIGHT = math.max(FONT_SIZE + 6, math.floor(FONT_SIZE * 1.5 + 0.5))
local ROMANIZATION_HEIGHT = if TRANSLATION_MODE == "below" and AI_ROMANIZATION
  then math.max(ROMANIZATION_FONT_SIZE + 4, math.floor(ROMANIZATION_FONT_SIZE * 1.5 + 0.5))
  else 0
local TRANSLATION_HEIGHT = if TRANSLATION_MODE == "below"
  then math.max(TRANSLATION_FONT_SIZE + 4, math.floor(TRANSLATION_FONT_SIZE * 1.5 + 0.5))
  else 0
local TEXT_WIDTH = math.max(1, WIDTH - 8)


-- Which visible row (1-based) shows the active line. Default 2 leaves room
-- above it, matching the QML ListView's preferredHighlightBegin at 36 px.
local ACTIVE_LINE = math.floor(clamp(tonumber(noctalia.getConfig("active_line")) or 2, 1, VISIBLE_LINES))

-- A change to any widget setting wins over panel runtime overrides. Noctalia
-- recreates the widget (rerunning this script) when settings change, so a
-- changed signature clears the overrides that would otherwise shadow the new
-- values. Unrelated script hot reloads keep the overrides.
local SETTINGS_SIGNATURE = table.concat({
  tostring(FONT_SIZE),
  tostring(INACTIVE_FONT_SIZE),
  tostring(WIDTH),
  tostring(VISIBLE_LINES),
  tostring(ACTIVE_LINE),
  ACTIVE_COLOR,
  INACTIVE_COLOR,
  tostring(TEXT_OUTLINE),
  tostring(TEXT_OUTLINE_WIDTH),
  TEXT_OUTLINE_COLOR,
  tostring(ANIMATE),
  tostring(HIDE_WHEN_NO_MEDIA),
  tostring(HIDE_WHEN_IDLE),
  tostring(HIDE_WHEN_LOADING),
  tostring(HIDE_WHEN_NO_LYRICS),
  TRANSLATION_MODE,
  tostring(TRANSLATION_FONT_SIZE),
  TRANSLATION_COLOR,
  tostring(ROMANIZATION_FONT_SIZE),
  ROMANIZATION_COLOR,
  tostring(AI_ROMANIZATION),
  tostring(SHOW_ROMANIZATION),
  tostring(SHOW_TRANSLATION),
  tostring(LYRIC_GAP),
  tostring(ELEMENT_GAP),
  tostring(TRANSLATION_GAP),
  tostring(MAX_LINES),
  tostring(FONT_FAMILY),
}, "|")
if noctalia.state.get("desktop_settings_signature") ~= SETTINGS_SIGNATURE then
  for _, key in ipairs({
    "ui_visible",
    "active_line_override",
    "text_outline_override",
    "text_outline_width_override",
    "text_outline_color_override",
    "show_romanization_override",
    "show_translation_override",
    "lyric_gap_override",
    "element_gap_override",
    "translation_gap_override",
  }) do
    if noctalia.state.get(key) ~= nil then
      noctalia.state.set(key, nil)
    end
  end
  noctalia.state.set("desktop_settings_signature", SETTINGS_SIGNATURE)
end

local IDLE_INTERVAL_MS = 250
local SLIDE_MS = 350
local SHOW_MS = 400
local HIDE_MS = 200
local SHOW_OFFSET_Y = 24

-- ── Easing (mirrors the QML transitions) ────────────────────────────────────

local function inCubic(t)
  return t * t * t
end

local function outCubic(t)
  local u = 1 - t
  return 1 - u * u * u
end

local function outBack(t)
  local c1 = 1.70158
  local c3 = c1 + 1
  local u = t - 1
  return 1 + c3 * u * u * u + c1 * u * u
end

-- ── State ───────────────────────────────────────────────────────────────────

local lyrics = nil
local translationLanguage = "id"
local generation = 0
local linesGeneration = 0
local displayLines = {} -- { { timeMs, text } }, includes the synthetic "♪" intro
local plainMode = false -- unsynced lyrics (no timestamps) shown as a static list

local shownLine = nil
local shownGeneration = 0

local slideActive = false
local slideStartMs = 0
local slideDurationMs = 0
local slidePitch = 0
local lastSlotHeights = nil

local visible = false
local presence = 0 -- 0 hidden, 1 shown; may overshoot slightly on OutBack
local presenceFrom = 0
local presenceTarget = 0
local presenceStartMs = 0
local presenceDurationMs = 0

local tickingFrames = false
local lastRenderKey = nil
local slotCache = {} -- slot -> { signature, node }
local outlineEffective = TEXT_OUTLINE
local outlineWidthEffective = TEXT_OUTLINE and TEXT_OUTLINE_WIDTH or 0
local outlineColorEffective = TEXT_OUTLINE_COLOR
local lastPublishedOutline = nil
local lastPublishedOutlineWidth = nil
local lastPublishedOutlineColor = nil
local lastPublishedActiveLine = nil
local lastPublishedShowRomanization = nil
local lastPublishedShowTranslation = nil
local lastPublishedLyricGap = nil
local lastPublishedElementGap = nil
local lastPublishedTranslationGap = nil

local OUTLINE_DIRECTIONS = {
  { -1, -1 },
  { 0, -1 },
  { 1, -1 },
  { -1, 0 },
  { 1, 0 },
  { -1, 1 },
  { 0, 1 },
  { 1, 1 },
}

local function onLyrics(value)
  lyrics = value
  translationLanguage = if value ~= nil and type(value.translationLanguage) == "string"
    then value.translationLanguage
    else "id"
  generation += 1

  local hasSynced = value ~= nil and type(value.lines) == "table" and #value.lines > 0
  local hasPlain = value ~= nil and type(value.plain) == "table" and #value.plain > 0
  local ready = value ~= nil
    and value.status == "ready"
    and not value.instrumental
    and (hasSynced or hasPlain)
  if not ready then
    return
  end

  local list = {}
  if hasSynced then
    plainMode = false
    -- The QML widget adds a "♪" line when the first lyric starts after 1 s.
    if (value.lines[1].timeMs or 0) > 1000 then
      table.insert(list, { timeMs = 0, text = "♪", translation = "", romanization = "" })
    end
    for _, line in ipairs(value.lines) do
      local text = line.text or ""
      table.insert(list, {
        timeMs = line.timeMs or 0,
        text = text,
        translation = line.translation or "",
        romanization = romanizationHelper.clean(text, line.romanization or ""),
      })
    end
  else
    plainMode = true
    for _, text in ipairs(value.plain) do
      table.insert(list, {
        timeMs = 0,
        text = if type(text) == "string" then text else "",
        translation = "",
        romanization = "",
      })
    end
  end
  -- A provider or manual selection could return lines out of order; playback.dueLine
  -- uses binary search and would stick on the wrong line. Sort defensively.
  local sorted = true
  for i = 2, #list do
    if (list[i].timeMs or 0) < (list[i - 1].timeMs or 0) then
      sorted = false
      break
    end
  end
  if not sorted then
    table.sort(list, function(a, b)
      return (a.timeMs or 0) < (b.timeMs or 0)
    end)
  end
  displayLines = list
  linesGeneration += 1
end

local function advancePresence(nowMs)
  if presenceDurationMs <= 0 then
    return
  end
  local t = clamp((nowMs - presenceStartMs) / presenceDurationMs, 0, 1)
  if presenceTarget == 1 then
    presence = presenceFrom + (1 - presenceFrom) * outBack(t)
  else
    presence = presenceFrom + (0 - presenceFrom) * inCubic(t)
  end
  if t >= 1 then
    presence = presenceTarget
    presenceDurationMs = 0
    if presenceTarget == 0 and visible then
      visible = false
      desktopWidget.setVisible(false)
    end
  end
end

local function setShown(show, nowMs)
  if show then
    if not visible then
      visible = true
      desktopWidget.setVisible(true)
      if ANIMATE then
        presence = 0
        presenceFrom = 0
        presenceTarget = 1
        presenceStartMs = nowMs
        presenceDurationMs = SHOW_MS
      else
        presence = 1
        presenceFrom = 1
        presenceTarget = 1
        presenceDurationMs = 0
      end
    elseif presenceTarget ~= 1 then
      presenceFrom = presence
      presenceTarget = 1
      if ANIMATE then
        presenceStartMs = nowMs
        presenceDurationMs = SHOW_MS
      else
        presence = 1
        presenceDurationMs = 0
      end
    end
  elseif visible and presenceTarget ~= 0 then
    if ANIMATE then
      presenceFrom = presence
      presenceTarget = 0
      presenceStartMs = nowMs
      presenceDurationMs = HIDE_MS
    else
      presence = 0
      presenceFrom = 0
      presenceTarget = 0
      presenceDurationMs = 0
      visible = false
      desktopWidget.setVisible(false)
    end
  end
end

local function setFrameTicks(needed)
  if needed ~= tickingFrames then
    tickingFrames = needed
    desktopWidget.setNeedsFrameTick(needed)
  end
end

local function makeLabel(text, fontSize, color, maxLines)
  local props = {
    key = "text",
    text = if text ~= "" then text else " ",
    fontSize = fontSize,
    color = color,
    maxWidth = TEXT_WIDTH,
    maxLines = maxLines or 1,
    textAlign = "center",
    baseline = "textFixedHeight",
    shadow = false,
  }
  if FONT_FAMILY ~= nil then
    props.fontFamily = FONT_FAMILY
  end
  return ui.label(props)
end

-- One lyric row: a layer per outline offset followed by the main label. All
-- layers sit in the same fixed-width cell using a negative flex gap
-- (-WIDTH), so they overlap exactly; translateX/translateY shifts the outline
-- copies around the main text without affecting layout.
local function makeLine(text, color, fontSize, lineHeight, scale, maxLines)
  local lines = maxLines or 1
  local layers = {}
  if text ~= "" and outlineWidthEffective > 0 then
    for index, direction in ipairs(OUTLINE_DIRECTIONS) do
      table.insert(layers, ui.column({
        key = "outline-" .. index,
        width = WIDTH,
        height = lineHeight,
        align = "center",
        justify = "center",
        translateX = direction[1] * outlineWidthEffective,
        translateY = direction[2] * outlineWidthEffective,
      }, {
        makeLabel(text, fontSize, outlineColorEffective, lines),
      }))
    end
  end
  table.insert(layers, ui.column({
    key = "main",
    width = WIDTH,
    height = lineHeight,
    align = "center",
    justify = "center",
  }, {
    makeLabel(text, fontSize, color, lines),
  }))
  return ui.row({
    key = "line-stack",
    width = WIDTH,
    height = lineHeight,
    gap = -WIDTH,
    align = "center",
    justify = "start",
    scale = scale,
  }, layers)
end

local function refresh()
  local nowMs = noctalia.nowMs()
  advancePresence(nowMs)

  local outlineOverride = noctalia.state.get("text_outline_override")
  outlineEffective = if type(outlineOverride) == "boolean" then outlineOverride else TEXT_OUTLINE
  local widthOverride = noctalia.state.get("text_outline_width_override")
  outlineWidthEffective = if outlineEffective then
    (if type(widthOverride) == "number" then math.floor(clamp(widthOverride, 0, 8)) else TEXT_OUTLINE_WIDTH)
  else
    0
  local colorOverride = noctalia.state.get("text_outline_color_override")
  outlineColorEffective = if type(colorOverride) == "string" and colorOverride ~= ""
    then colorOverride
    else TEXT_OUTLINE_COLOR
  if lastPublishedOutline ~= outlineEffective then
    lastPublishedOutline = outlineEffective
    noctalia.state.set("text_outline_effective", outlineEffective)
  end
  if lastPublishedOutlineWidth ~= outlineWidthEffective then
    lastPublishedOutlineWidth = outlineWidthEffective
    noctalia.state.set("text_outline_width_effective", outlineWidthEffective)
  end
  if lastPublishedOutlineColor ~= outlineColorEffective then
    lastPublishedOutlineColor = outlineColorEffective
    noctalia.state.set("text_outline_color_effective", outlineColorEffective)
  end

  local activeLineOverride = noctalia.state.get("active_line_override")
  local activeSlot = if type(activeLineOverride) == "number"
    then math.floor(clamp(activeLineOverride, 1, VISIBLE_LINES))
    else ACTIVE_LINE
  if lastPublishedActiveLine ~= activeSlot then
    lastPublishedActiveLine = activeSlot
    noctalia.state.set("active_line_effective", activeSlot)
  end

  local showRomanizationOverride = noctalia.state.get("show_romanization_override")
  local showRomanizationEffective = if type(showRomanizationOverride) == "boolean"
    then showRomanizationOverride
    else SHOW_ROMANIZATION
  if lastPublishedShowRomanization ~= showRomanizationEffective then
    lastPublishedShowRomanization = showRomanizationEffective
    noctalia.state.set("show_romanization_effective", showRomanizationEffective)
  end

  local showTranslationOverride = noctalia.state.get("show_translation_override")
  local showTranslationEffective = if type(showTranslationOverride) == "boolean"
    then showTranslationOverride
    else SHOW_TRANSLATION
  if lastPublishedShowTranslation ~= showTranslationEffective then
    lastPublishedShowTranslation = showTranslationEffective
    noctalia.state.set("show_translation_effective", showTranslationEffective)
  end

  local lyricGapOverride = noctalia.state.get("lyric_gap_override")
  local lyricGap = if type(lyricGapOverride) == "number"
    then math.floor(clamp(lyricGapOverride, 0, 64))
    else LYRIC_GAP
  local elementGapOverride = noctalia.state.get("element_gap_override")
  local elementGap = if type(elementGapOverride) == "number"
    then math.floor(clamp(elementGapOverride, 0, 64))
    else ELEMENT_GAP
  local translationGapOverride = noctalia.state.get("translation_gap_override")
  local translationGap = if type(translationGapOverride) == "number"
    then math.floor(clamp(translationGapOverride, 0, 64))
    else TRANSLATION_GAP
  if lastPublishedLyricGap ~= lyricGap then
    lastPublishedLyricGap = lyricGap
    noctalia.state.set("lyric_gap_effective", lyricGap)
  end
  if lastPublishedElementGap ~= elementGap then
    lastPublishedElementGap = elementGap
    noctalia.state.set("element_gap_effective", elementGap)
  end
  if lastPublishedTranslationGap ~= translationGap then
    lastPublishedTranslationGap = translationGap
    noctalia.state.set("translation_gap_effective", translationGap)
  end

  local player = noctalia.mediaPlayer()
  local hasTrack = player ~= nil
    and player.status ~= "Stopped"
    and ((player.title or "") ~= "" or string.sub(player.url or "", 1, 7) == "file://")
  local applies = hasTrack and playback.appliesTo(lyrics, player)
  local status = if applies then lyrics.status else nil
  local ready = applies and status == "ready" and not lyrics.instrumental and #displayLines > 0
  local loading = hasTrack and (status == nil or status == "idle" or status == "loading")
  local noLyrics = applies
    and (
      status == "not_found"
      or status == "offline"
      or status == "error"
      or (status == "ready" and (lyrics.instrumental or #displayLines == 0))
    )

  local shouldShow = noctalia.state.get("ui_visible") ~= false
    and (not HIDE_WHEN_NO_MEDIA or hasTrack)
    and (not HIDE_WHEN_IDLE or (player ~= nil and player.status == "Playing"))
    and (not HIDE_WHEN_LOADING or not loading)
    and (not HIDE_WHEN_NO_LYRICS or not noLyrics)

  setShown(shouldShow, nowMs)

  if not visible then
    setFrameTicks(false)
    return
  end

  local currentIndex = nil
  if ready and not plainMode then
    local positionMs = (player.positionMs or 0) + (lyrics.offsetMs or 0)
    currentIndex = playback.dueLine(displayLines, positionMs)
  end

  -- Slide rows up by one row when playback advances to the next line of the
  -- same lyrics; any jump (seek, track change) snaps instead.
  local slideJustStarted = false
  if currentIndex ~= nil
    and shownLine ~= nil
    and shownGeneration == linesGeneration
    and currentIndex == shownLine + 1
    and ANIMATE
    and activeSlot > 1
  then
    if not slideActive then
      slideJustStarted = true
    end
    slideActive = true
    slideStartMs = nowMs
    slideDurationMs = SLIDE_MS
  elseif currentIndex ~= shownLine then
    slideActive = false
    slideDurationMs = 0
  end
  shownLine = currentIndex
  shownGeneration = linesGeneration

  if slideActive and nowMs - slideStartMs >= slideDurationMs then
    slideActive = false
  end
  local slideT = 1
  if slideActive then
    slideT = clamp((nowMs - slideStartMs) / slideDurationMs, 0, 1)
  end
  local slideEased = outCubic(slideT)

  local statusText = ""
  if not ready then
    if not hasTrack then
      statusText = noctalia.tr("status.nothing-playing")
    elseif loading then
      statusText = noctalia.tr("status.loading")
    elseif status == "offline" then
      statusText = noctalia.tr("status.offline")
    elseif status == "error" then
      statusText = noctalia.tr("status.error")
    elseif lyrics ~= nil and lyrics.instrumental then
      statusText = noctalia.tr("status.instrumental")
    else
      statusText = noctalia.tr("status.not_found")
    end
  end

  local base = currentIndex or shownLine or 1
  local children = {}
  local contentKey = {}
  local clampedPresence = clamp(presence, 0, 1)

  -- Estimate how many visual lines the visible window needs so long lyrics
  -- wrap onto new rows instead of being clipped. This is purely visual: the
  -- service and AI still see the original single lyric line.
  local maxPrimaryLines = 1
  local maxRomanizationLines = 1
  local maxTranslationLines = 1
  local hasRomanization = false
  local hasTranslation = false
  local function activityForSlot(slot)
    if not ready then
      return 0
    end
    if slideActive then
      if slot == activeSlot then
        return slideEased
      elseif slot == activeSlot - 1 then
        return 1 - slideEased
      end
    elseif currentIndex ~= nil and slot == activeSlot then
      return 1
    end
    return 0
  end
  if ready then
    for slot = 1, VISIBLE_LINES do
      local lineIndex = if plainMode then slot else base + slot - activeSlot
      local line = displayLines[lineIndex]
      if line ~= nil then
        local text = line.text or ""
        local translation = line.translation or ""
        if translation ~= "" and language.isTargetLanguage(text, translationLanguage) then
          translation = ""
        end
        local romanization = line.romanization or ""
        local slotScale = INACTIVE_SCALE + (1 - INACTIVE_SCALE) * activityForSlot(slot)
        local primaryText = if TRANSLATION_MODE == "replace"
            and showTranslationEffective
            and translation ~= ""
          then translation
          else text
        maxPrimaryLines =
          math.max(maxPrimaryLines, estimateLineCount(primaryText, FONT_SIZE * slotScale, TEXT_WIDTH))
        if AI_ROMANIZATION and showRomanizationEffective and romanization ~= "" then
          hasRomanization = true
          maxRomanizationLines = math.max(
            maxRomanizationLines,
            estimateLineCount(romanization, ROMANIZATION_FONT_SIZE * slotScale, TEXT_WIDTH)
          )
        end
        if TRANSLATION_MODE == "below" and showTranslationEffective and translation ~= "" then
          hasTranslation = true
          maxTranslationLines = math.max(
            maxTranslationLines,
            estimateLineCount(translation, TRANSLATION_FONT_SIZE * slotScale, TEXT_WIDTH)
          )
        end
      end
    end
  elseif shouldShow then
    maxPrimaryLines = estimateLineCount(statusText, FONT_SIZE, TEXT_WIDTH)
  end
  maxPrimaryLines = math.min(MAX_LINES, maxPrimaryLines)
  maxRomanizationLines = math.min(MAX_LINES, maxRomanizationLines)
  maxTranslationLines = math.min(MAX_LINES, maxTranslationLines)
  local primaryRowHeight = PRIMARY_HEIGHT * maxPrimaryLines
  local romanizationRowHeight = ROMANIZATION_HEIGHT * maxRomanizationLines
  local translationRowHeight = if TRANSLATION_MODE == "below" and showTranslationEffective and hasTranslation
    then TRANSLATION_HEIGHT * maxTranslationLines
    else 0
  local elementCount = 1
  if hasRomanization then
    elementCount += 1
  end
  if translationRowHeight > 0 then
    elementCount += 1
  end
  local extraGap = math.max(0, elementCount - 1) * elementGap
  if hasRomanization and translationRowHeight > 0 then
    extraGap += translationGap
    if translationGap > 0 then
      -- An explicit spacer is inserted between romanization and translation,
      -- which adds one more column gap.
      extraGap += elementGap
    end
  end
  local rowHeight = primaryRowHeight
    + (if hasRomanization then romanizationRowHeight else 0)
    + translationRowHeight
    + extraGap
  local viewportHeight = VISIBLE_LINES * rowHeight + (VISIBLE_LINES - 1) * lyricGap
  if slideJustStarted then
    slidePitch = ((lastSlotHeights and lastSlotHeights[1]) or rowHeight) + lyricGap
  end
  local slotHeights = {}

  for slot = 1, VISIBLE_LINES do
    local text = ""
    local translation = ""
    local romanization = ""
    local slotHasRomanization = false
    local activity = 0
    if ready then
      local lineIndex = if plainMode then slot else base + slot - activeSlot
      local line = displayLines[lineIndex]
      if line ~= nil then
        text = line.text or ""
        translation = line.translation or ""
        if translation ~= "" and language.isTargetLanguage(text, translationLanguage) then
          translation = ""
        end
        romanization = line.romanization or ""
        slotHasRomanization = romanization ~= ""
      end
      activity = activityForSlot(slot)
    elseif slot == activeSlot and shouldShow then
      text = statusText
    end

    local activeScale = INACTIVE_SCALE + (1 - INACTIVE_SCALE) * activity
    local layoutScale = math.min(activeScale, 1)
    local primarySlotHeight = math.max(1, math.floor(primaryRowHeight * layoutScale + 0.5))
    local romanizationSlotHeight = math.max(1, math.floor(romanizationRowHeight * layoutScale + 0.5))
    local translationSlotHeight = math.max(1, math.floor(translationRowHeight * layoutScale + 0.5))
    local slotElementGap = math.max(0, math.floor(elementGap * layoutScale + 0.5))
    local slotTranslationGap = math.max(0, math.floor(translationGap * layoutScale + 0.5))
    local hasSlotRomanization = AI_ROMANIZATION and showRomanizationEffective and slotHasRomanization
    local showSlotTranslation = TRANSLATION_MODE == "below" and showTranslationEffective and translation ~= ""
    local slotHeight = primarySlotHeight
    if hasSlotRomanization then
      slotHeight += romanizationSlotHeight + slotElementGap
    end
    if showSlotTranslation then
      if hasSlotRomanization then
        slotHeight += translationSlotHeight + 2 * slotElementGap + slotTranslationGap
      else
        slotHeight += translationSlotHeight + slotElementGap
      end
    end
    slotHeights[slot] = slotHeight
    local primaryColor = if activity > 0.5 then ACTIVE_COLOR else INACTIVE_COLOR
    table.insert(contentKey, text .. "\0" .. romanization .. "\0" .. translation)

    -- Reuse unchanged slots across frame-tick animation frames: only the
    -- active and outgoing rows change their scale while sliding.
    local signature = table.concat({
      text,
      romanization,
      translation,
      primaryColor,
      string.format("%.4f", activity),
      tostring(outlineEffective),
      tostring(outlineWidthEffective),
      outlineColorEffective,
      tostring(rowHeight),
      tostring(showRomanizationEffective),
      tostring(showTranslationEffective),
      tostring(elementGap),
      tostring(translationGap),
      tostring(slotHeight),
      tostring(maxPrimaryLines),
      tostring(maxRomanizationLines),
      tostring(maxTranslationLines),
    }, "\0")
    local cached = slotCache[slot]
    if cached == nil or cached.signature ~= signature then
      local cellChildren = {}
      if TRANSLATION_MODE == "below" then
        table.insert(
          cellChildren,
          makeLine(text, primaryColor, FONT_SIZE, primarySlotHeight, activeScale, maxPrimaryLines)
        )
        if hasSlotRomanization then
          table.insert(
            cellChildren,
            makeLine(
              romanization,
              ROMANIZATION_COLOR,
              ROMANIZATION_FONT_SIZE,
              romanizationSlotHeight,
              activeScale,
              maxRomanizationLines
            )
          )
        end
        if showSlotTranslation then
          if hasSlotRomanization and slotTranslationGap > 0 then
            table.insert(cellChildren, ui.column({
              key = "translation-gap",
              width = WIDTH,
              height = slotTranslationGap,
            }))
          end
          table.insert(
            cellChildren,
            makeLine(
              translation,
              TRANSLATION_COLOR,
              TRANSLATION_FONT_SIZE,
              translationSlotHeight,
              activeScale,
              maxTranslationLines
            )
          )
        end
      elseif showTranslationEffective and translation ~= "" then
        table.insert(
          cellChildren,
          makeLine(translation, primaryColor, FONT_SIZE, primarySlotHeight, activeScale, maxPrimaryLines)
        )
      else
        table.insert(
          cellChildren,
          makeLine(text, primaryColor, FONT_SIZE, primarySlotHeight, activeScale, maxPrimaryLines)
        )
      end
      cached = {
        signature = signature,
        node = ui.column({
          key = "slot-" .. slot,
          width = WIDTH,
          height = slotHeight,
          align = "center",
          justify = "center",
          gap = slotElementGap,
        }, cellChildren),
      }
      slotCache[slot] = cached
    end
    table.insert(children, cached.node)
  end

  lastSlotHeights = slotHeights
  local slideOffsetY = if slideActive then (1 - slideEased) * slidePitch else 0
  local tree = ui.column({
    key = "viewport",
    width = WIDTH,
    height = viewportHeight,
    clip = true,
    align = "center",
    justify = "center",
    opacity = clampedPresence,
    scale = 0.6 + 0.4 * presence,
    translateY = (1 - clampedPresence) * SHOW_OFFSET_Y,
  }, {
    ui.column({
      key = "lines",
      width = WIDTH,
      align = "center",
      gap = lyricGap,
      translateY = slideOffsetY,
    }, children),
  })

  local renderKey = string.format(
    "%.3f|%.3f|%s|%d|%s|%d|%s|%d|%s|%s|%s|%d|%d|%d|%d|%s",
    presence,
    slideOffsetY,
    ready and "ready" or statusText,
    base,
    tostring(currentIndex),
    linesGeneration,
    tostring(outlineEffective),
    outlineWidthEffective,
    outlineColorEffective,
    tostring(showRomanizationEffective),
    tostring(showTranslationEffective),
    rowHeight,
    lyricGap,
    elementGap,
    translationGap,
    table.concat(contentKey, "|")
  )
  if renderKey ~= lastRenderKey then
    lastRenderKey = renderKey
    desktopWidget.render(tree)
  end

  setFrameTicks(visible and (presenceDurationMs > 0 or slideActive))
end

function update()
  refresh()
end

function onFrameTick(_deltaMs)
  refresh()
end

noctalia.state.watch("lyrics", function(value)
  onLyrics(value)
  refresh()
end)

-- React to control-panel changes instead of waiting for the next 250 ms poll.
-- Throttled to 50 ms so a fast slider drag does not rebuild the whole lyric tree
-- on every pointer event.
local lastOverrideRefreshAt = 0
local function onOverrideChanged(_value)
  local nowMs = noctalia.nowMs()
  if nowMs - lastOverrideRefreshAt < 50 then
    return
  end
  lastOverrideRefreshAt = nowMs
  refresh()
end
for _, key in ipairs({
  "ui_visible",
  "active_line_override",
  "text_outline_override",
  "text_outline_width_override",
  "text_outline_color_override",
  "show_romanization_override",
  "show_translation_override",
  "lyric_gap_override",
  "element_gap_override",
  "translation_gap_override",
}) do
  noctalia.state.watch(key, onOverrideChanged)
end

desktopWidget.setVisible(false)
onLyrics(noctalia.state.get("lyrics"))
noctalia.setUpdateInterval(IDLE_INTERVAL_MS)
refresh()
