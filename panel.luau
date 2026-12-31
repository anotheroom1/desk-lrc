--!nonstrict
-- Desk LRC control panel, opened from the bar widget. Runtime controls are
-- written to plugin state and picked up by the service and desktop widget:
--   ui_visible                 -> show/hide the lyrics block
--   translate_language_override -> override plugin translate_language
--   text_outline_override     -> override desktop text_outline
--   control_request           -> one-shot translate / offset / retranslate requests

local playback = require("./playback.luau")
local language = require("./language.luau")

local languageDraft = nil
local offsetDraft = nil
local offsetDraftAt = 0
local searchDraft = nil
local requestSeq = 0
local searchSeq = 0
local selectSeq = 0
local OFFSET_LIMIT_MS = 3000
local OFFSET_STEP_MS = 50

local STATUS_KEYS = {
  idle = "panel.status.idle",
  loading = "panel.status.loading",
  ready = "panel.status.ready",
  not_found = "panel.status.not_found",
  offline = "panel.status.offline",
  error = "panel.status.error",
}

local function effectiveLanguage()
  local override = noctalia.state.get("translate_language_override")
  if type(override) == "string" and override ~= "" then
    return override
  end
  return tostring(noctalia.getConfig("translate_language") or "id")
end

local function effectiveOutlineEnabled()
  local override = noctalia.state.get("text_outline_override")
  if type(override) == "boolean" then
    return override
  end
  return noctalia.state.get("text_outline_effective") ~= false
end

local function effectiveOutlineWidth()
  local override = noctalia.state.get("text_outline_width_override")
  if type(override) == "number" then
    return math.max(0, math.min(8, math.floor(override)))
  end
  local effective = noctalia.state.get("text_outline_width_effective")
  if type(effective) == "number" then
    return math.max(0, math.min(8, math.floor(effective)))
  end
  return 2
end

local function effectiveOutlineColor()
  local override = noctalia.state.get("text_outline_color_override")
  if type(override) == "string" and override ~= "" then
    return override
  end
  local effective = noctalia.state.get("text_outline_color_effective")
  if type(effective) == "string" and effective ~= "" then
    return effective
  end
  return "#000000"
end

local function effectiveShowRomanization()
  local override = noctalia.state.get("show_romanization_override")
  if type(override) == "boolean" then
    return override
  end
  local effective = noctalia.state.get("show_romanization_effective")
  if type(effective) == "boolean" then
    return effective
  end
  return true
end

local function effectiveShowTranslation()
  local override = noctalia.state.get("show_translation_override")
  if type(override) == "boolean" then
    return override
  end
  local effective = noctalia.state.get("show_translation_effective")
  if type(effective) == "boolean" then
    return effective
  end
  return true
end

local function effectiveAutoTranslate()
  local override = noctalia.state.get("auto_translate_override")
  if type(override) == "boolean" then
    return override
  end
  return noctalia.getConfig("auto_translate") == true
end

local function effectiveActiveLine()
  local override = noctalia.state.get("active_line_override")
  if type(override) == "number" then
    return math.max(1, math.min(15, math.floor(override)))
  end
  local effective = noctalia.state.get("active_line_effective")
  if type(effective) == "number" then
    return math.max(1, math.min(15, math.floor(effective)))
  end
  return 2
end

local render

local function effectiveGap(overrideKey, effectiveKey, fallback)
  local override = noctalia.state.get(overrideKey)
  if type(override) == "number" then
    return math.max(0, math.min(64, math.floor(override)))
  end
  local effective = noctalia.state.get(effectiveKey)
  if type(effective) == "number" then
    return math.max(0, math.min(64, math.floor(effective)))
  end
  return fallback
end

local function setGapOverride(overrideKey, value)
  noctalia.state.set(overrideKey, math.max(0, math.min(64, math.floor(tonumber(value) or 0))))
  render()
end

local function currentLineInfo()
  local lyrics = noctalia.state.get("lyrics")
  local player = noctalia.mediaPlayer()
  local applies = player ~= nil and playback.appliesTo(lyrics, player)
  local lines = (lyrics and lyrics.lines) or {}
  local plain = (lyrics and lyrics.plain) or {}
  local positionMs = 0
  if player ~= nil then
    positionMs = (player.positionMs or 0) + ((lyrics and lyrics.offsetMs) or 0)
  end
  local index = if applies and #lines > 0 then playback.dueLine(lines, positionMs) else nil
  local line = index and lines[index] or nil
  local count = #lines
  if applies and #lines == 0 and #plain > 0 then
    line = { text = plain[1] or "", translation = "", romanization = "" }
    count = #plain
    index = 1
  elseif line == nil and applies and #lines > 0 then
    if (lines[1].timeMs or 0) > 1000 then
      line = { text = "♪", translation = "" }
    else
      line = lines[1]
    end
  end
  local translation = if line ~= nil then line.translation or "" else ""
  local targetLanguage = if lyrics ~= nil and type(lyrics.translationLanguage) == "string"
    then lyrics.translationLanguage
    else "id"
  if translation ~= "" and line ~= nil and language.isTargetLanguage(line.text or "", targetLanguage) then
    translation = ""
  end
  return {
    applies = applies,
    index = index or 0,
    count = count,
    line = line,
    text = if line ~= nil then line.text or "" else "",
    translation = translation,
    romanization = if line ~= nil then line.romanization or "" else "",
    lyrics = lyrics,
    player = player,
  }
end

local function currentTrackQuery(info)
  local title = ""
  if info.lyrics ~= nil and type(info.lyrics.title) == "string" then
    title = info.lyrics.title
  elseif info.player ~= nil and type(info.player.title) == "string" then
    title = info.player.title
  end
  local artists = ""
  if info.player ~= nil and type(info.player.artists) == "table" then
    artists = table.concat(info.player.artists, " ")
  end
  local query = title
  if artists ~= "" then
    query = if query ~= "" then query .. " " .. artists else artists
  end
  return noctalia.string.trim(query)
end

local function formatDuration(ms)
  local total = math.max(0, math.floor((tonumber(ms) or 0) / 1000))
  return string.format("%d:%02d", total // 60, total % 60)
end

local function sendRequest(request)
  requestSeq += 1
  request.id = tostring(noctalia.nowMs()) .. ":" .. tostring(requestSeq)
  noctalia.state.set("control_request", request)
  render()
end

local function applyLanguage(value)
  local trimmed = noctalia.string.trim(value or "")
  noctalia.state.set("translate_language_override", trimmed)
  languageDraft = trimmed
  render()
end

render = function()
  local info = currentLineInfo()
  local lyrics = info.lyrics
  local player = info.player
  local translationStatus = if lyrics ~= nil and lyrics.translationStatus ~= nil
    then tostring(lyrics.translationStatus)
    else "idle"
  local translating = translationStatus == "loading"
  local language = effectiveLanguage()
  local outlineEnabled = effectiveOutlineEnabled()
  local outlineWidth = effectiveOutlineWidth()
  local outlineColor = effectiveOutlineColor()
  local activeLine = effectiveActiveLine()
  local showRomanization = effectiveShowRomanization()
  local showTranslation = effectiveShowTranslation()
  local autoTranslate = effectiveAutoTranslate()
  local lyricGap = effectiveGap("lyric_gap_override", "lyric_gap_effective", 6)
  local elementGap = effectiveGap("element_gap_override", "element_gap_effective", 0)
  local translationGap = effectiveGap("translation_gap_override", "translation_gap_effective", 0)
  local visible = noctalia.state.get("ui_visible") ~= false
  local offsetMs = if info.applies and lyrics ~= nil then (lyrics.offsetMs or 0) else 0
  if offsetDraft ~= nil then
    local settled = info.applies
      and math.abs(offsetMs - offsetDraft) <= 0.5
      and noctalia.nowMs() - offsetDraftAt >= 250
    if settled then
      offsetDraft = nil
    end
  end
  local shownOffset = if offsetDraft ~= nil then offsetDraft else offsetMs

  local title = if info.applies and lyrics ~= nil then (lyrics.title or "") else ""
  if title == "" and player ~= nil then
    title = player.title or ""
  end
  local artist = if player ~= nil then table.concat(player.artists or {}, ", ") else ""
  local header = title
  if artist ~= "" then
    header = if title ~= "" then (title .. " — " .. artist) else artist
  end
  if header == "" then
    header = noctalia.tr("panel.no_track")
  end

  local status = if info.applies and lyrics ~= nil then lyrics.status else "idle"
  local statusText = noctalia.tr(STATUS_KEYS[status] or "panel.status.idle")
  if info.count > 0 and info.index > 0 then
    statusText = statusText .. " · " .. tostring(info.index) .. " / " .. tostring(info.count)
  end
  if lyrics ~= nil and lyrics.translationStatus ~= nil then
    statusText = statusText .. " · " .. noctalia.tr("panel.translation." .. tostring(lyrics.translationStatus))
  end
  if lyrics ~= nil and type(lyrics.source) == "string" and lyrics.source ~= "" then
    statusText = statusText .. " · " .. lyrics.source
  end

  local rows = {}

  -- Header
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.glyph({ key = "glyph", name = "music", size = 18, color = "primary" }),
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.label({
        key = "title",
        text = header,
        fontSize = 14,
        fontWeight = "semibold",
        color = "on_surface",
        maxLines = 1,
      }),
      ui.label({
        key = "status",
        text = statusText,
        fontSize = 11,
        color = "on_surface/0.55",
        maxLines = 1,
      }),
    }),
    ui.button({
      key = "close",
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      onClick = "closePanel",
    }),
  }))

  -- Current line preview
  local preview = {}
  if info.text ~= "" then
    table.insert(preview, ui.label({
      key = "current",
      text = info.text,
      fontSize = 18,
      fontWeight = "bold",
      color = "on_surface",
      maxLines = 2,
      textAlign = "center",
    }))
  end
  if info.romanization ~= "" and showRomanization then
    table.insert(preview, ui.label({
      key = "romanization",
      text = info.romanization,
      fontSize = 13,
      color = "on_surface/0.65",
      maxLines = 2,
      textAlign = "center",
    }))
  end
  if info.translation ~= "" and showTranslation then
    table.insert(preview, ui.label({
      key = "translation",
      text = info.translation,
      fontSize = 13,
      color = noctalia.getColor("primary") or "primary",
      maxLines = 2,
      textAlign = "center",
    }))
  end
  if #preview == 0 then
    table.insert(preview, ui.label({
      key = "empty",
      text = noctalia.tr("panel.no_lyrics"),
      fontSize = 13,
      color = "on_surface/0.4",
      textAlign = "center",
    }))
  end
  table.insert(rows, ui.column({
    key = "preview",
    gap = 6,
    padding = 12,
    fill = "surface_container",
    radius = 10,
    align = "center",
  }, preview))

  -- Manual lyrics search (collapsible)
  local searchState = noctalia.state.get("lyrics_search")
  local searchCollapsed = noctalia.state.get("search_collapsed") == true
  local searchBox = {
    ui.row({ key = "search-header", gap = 8, align = "center" }, {
      ui.label({
        key = "search-label",
        text = noctalia.tr("panel.search"),
        fontSize = 13,
        fontWeight = "semibold",
        color = "on_surface",
        flexGrow = 1,
      }),
      ui.button({
        key = "search-collapse",
        glyph = if searchCollapsed then "chevron-down" else "chevron-up",
        tooltip = noctalia.tr(if searchCollapsed then "panel.expand" else "panel.minimize"),
        variant = "ghost",
        controlSize = "sm",
        onClick = "toggleSearchCollapsed",
      }),
    }),
  }
  if not searchCollapsed then
    table.insert(searchBox, ui.row({ gap = 6, align = "center" }, {
      ui.input({
        key = "search-input",
        value = if searchDraft ~= nil then searchDraft else currentTrackQuery(info),
        placeholder = noctalia.tr("panel.search_placeholder"),
        controlSize = "sm",
        flexGrow = 1,
        onChange = "onSearchChange",
        onSubmit = "onSearchSubmit",
      }),
      ui.button({
        key = "search-button",
        text = noctalia.tr("panel.search_button"),
        glyph = "search",
        variant = "secondary",
        controlSize = "sm",
        enabled = not (type(searchState) == "table" and searchState.status == "loading"),
        onClick = "doSearch",
      }),
    }))
  end
  table.insert(rows, ui.column({ key = "search-box", gap = 6 }, searchBox))

  if not searchCollapsed and type(searchState) == "table" then
    local searchStatus = searchState.status
    if searchStatus == "loading" then
      table.insert(rows, ui.label({
        key = "search-loading",
        text = noctalia.tr("panel.searching"),
        fontSize = 12,
        color = "on_surface/0.6",
      }))
    elseif searchStatus == "offline" then
      table.insert(rows, ui.label({
        key = "search-offline",
        text = noctalia.tr("panel.search_offline"),
        fontSize = 12,
        color = "on_surface/0.6",
      }))
    elseif searchStatus == "error" then
      table.insert(rows, ui.label({
        key = "search-error",
        text = noctalia.tr("panel.search_error"),
        fontSize = 12,
        color = "error",
      }))
    elseif searchStatus == "ready" then
      local results = searchState.results or {}
      if #results == 0 then
        table.insert(rows, ui.label({
          key = "search-empty",
          text = noctalia.tr("panel.no_results"),
          fontSize = 12,
          color = "on_surface/0.6",
        }))
      else
        table.insert(rows, ui.label({
          key = "search-hint",
          text = noctalia.tr("panel.select_hint"),
          fontSize = 11,
          color = "on_surface/0.45",
        }))
        for _, item in ipairs(results) do
          local meta = {}
          if item.artist ~= "" then
            table.insert(meta, item.artist)
          end
          if item.album ~= "" then
            table.insert(meta, item.album)
          end
          if (item.durationMs or 0) > 0 then
            table.insert(meta, formatDuration(item.durationMs))
          end
          local badges = {}
          if item.sourceLabel ~= nil and item.sourceLabel ~= "" then
            table.insert(badges, item.sourceLabel)
          end
          table.insert(badges, if item.synced then "LRC" else "TEXT")
          table.insert(rows, ui.column({
            key = "result-" .. tostring(item.id),
            gap = 2,
            paddingH = 10,
            paddingV = 8,
            fill = "surface_container",
            radius = 8,
            onClick = function()
              selectSearchResult(item.id)
            end,
          }, {
            ui.row({ gap = 6, align = "center" }, {
              ui.label({
                key = "title",
                text = if item.title ~= "" then item.title else "(untitled)",
                fontSize = 13,
                fontWeight = "medium",
                color = "on_surface",
                maxLines = 1,
                flexGrow = 1,
              }),
              ui.label({
                key = "badge",
                text = table.concat(badges, " · "),
                fontSize = 10,
                color = "primary",
                maxLines = 1,
              }),
            }),
            ui.label({
              key = "meta",
              text = table.concat(meta, " · "),
              fontSize = 11,
              color = "on_surface/0.55",
              maxLines = 1,
              visible = #meta > 0,
            }),
          }))
        end
      end
    end
  end

  table.insert(rows, ui.separator({ key = "sep-1", color = "on_surface/0.1" }))

  -- Runtime toggles
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({ key = "show-label", text = noctalia.tr("panel.show_lyrics"), fontSize = 13, color = "on_surface", flexGrow = 1 }),
    ui.toggle({ key = "show-toggle", checked = visible, onChange = "onToggleVisible" }),
  }))
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({
      key = "show-romanization-label",
      text = noctalia.tr("panel.show_romanization"),
      fontSize = 13,
      color = "on_surface",
      flexGrow = 1,
    }),
    ui.toggle({
      key = "show-romanization-toggle",
      checked = showRomanization,
      onChange = "onToggleShowRomanization",
    }),
  }))
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({
      key = "show-translation-label",
      text = noctalia.tr("panel.show_translation"),
      fontSize = 13,
      color = "on_surface",
      flexGrow = 1,
    }),
    ui.toggle({
      key = "show-translation-toggle",
      checked = showTranslation,
      onChange = "onToggleShowTranslation",
    }),
  }))
  table.insert(rows, ui.column({ gap = 4 }, {
    ui.label({
      key = "active-line-label",
      text = noctalia.tr("panel.active_line") .. ": " .. tostring(activeLine),
      fontSize = 12,
      color = "on_surface/0.7",
    }),
    ui.slider({
      key = "active-line-slider",
      min = 1,
      max = 15,
      step = 1,
      value = activeLine,
      controlSize = "sm",
      onChange = "onActiveLineChange",
    }),
  }))

  -- Spacing controls
  table.insert(rows, ui.column({ gap = 4 }, {
    ui.label({
      key = "lyric-gap-label",
      text = noctalia.tr("panel.lyric_gap") .. ": " .. tostring(lyricGap) .. " px",
      fontSize = 12,
      color = "on_surface/0.7",
    }),
    ui.slider({
      key = "lyric-gap-slider",
      min = 0,
      max = 64,
      step = 1,
      value = lyricGap,
      controlSize = "sm",
      onChange = "onLyricGapChange",
    }),
    ui.label({
      key = "element-gap-label",
      text = noctalia.tr("panel.element_gap") .. ": " .. tostring(elementGap) .. " px",
      fontSize = 12,
      color = "on_surface/0.7",
    }),
    ui.slider({
      key = "element-gap-slider",
      min = 0,
      max = 64,
      step = 1,
      value = elementGap,
      controlSize = "sm",
      onChange = "onElementGapChange",
    }),
    ui.label({
      key = "translation-gap-label",
      text = noctalia.tr("panel.translation_gap") .. ": " .. tostring(translationGap) .. " px",
      fontSize = 12,
      color = "on_surface/0.7",
    }),
    ui.slider({
      key = "translation-gap-slider",
      min = 0,
      max = 64,
      step = 1,
      value = translationGap,
      controlSize = "sm",
      onChange = "onTranslationGapChange",
    }),
  }))
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({
      key = "translate-label",
      text = noctalia.tr("panel.ai_translation"),
      fontSize = 13,
      color = "on_surface",
      flexGrow = 1,
    }),
    ui.button({
      key = "translate-button",
      text = noctalia.tr(if translating then "panel.translation.loading" else "panel.ai_enable"),
      glyph = "language",
      variant = "primary",
      controlSize = "sm",
      enabled = not translating and info.count > 0,
      onClick = function()
        requestTranslation()
      end,
    }),
  }))
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({
      key = "auto-translate-label",
      text = noctalia.tr("panel.auto_translate"),
      fontSize = 13,
      color = "on_surface",
      flexGrow = 1,
    }),
    ui.toggle({ key = "auto-translate-toggle", checked = autoTranslate, onChange = "onToggleAutoTranslate" }),
  }))
  table.insert(rows, ui.row({ gap = 10, align = "center" }, {
    ui.label({
      key = "outline-label",
      text = noctalia.tr("panel.text_outline"),
      fontSize = 13,
      color = "on_surface",
      flexGrow = 1,
    }),
    ui.toggle({ key = "outline-toggle", checked = outlineEnabled, onChange = "onToggleOutline" }),
  }))

  table.insert(rows, ui.column({ gap = 4 }, {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({
        key = "outline-width-label",
        text = noctalia.tr("panel.outline_width") .. ": " .. tostring(outlineWidth) .. " px",
        fontSize = 12,
        color = "on_surface/0.7",
        flexGrow = 1,
      }),
      ui.button({
        key = "outline-color",
        text = outlineColor,
        glyph = "palette",
        variant = "ghost",
        controlSize = "sm",
        onClick = "pickOutlineColor",
      }),
    }),
    ui.slider({
      key = "outline-width-slider",
      min = 0,
      max = 8,
      step = 1,
      value = outlineWidth,
      controlSize = "sm",
      enabled = outlineEnabled,
      onChange = "onOutlineWidthChange",
    }),
  }))

  -- Language input
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.label({ key = "lang-label", text = noctalia.tr("panel.language"), fontSize = 13, color = "on_surface" }),
    ui.input({
      key = "language-input",
      value = if languageDraft ~= nil then languageDraft else language,
      placeholder = noctalia.tr("panel.language_placeholder"),
      controlSize = "sm",
      flexGrow = 1,
      onChange = "onLanguageChange",
      onSubmit = "onLanguageSubmit",
    }),
    ui.button({
      key = "lang-apply",
      text = noctalia.tr("panel.apply"),
      variant = "secondary",
      controlSize = "sm",
      onClick = "onLanguageApply",
    }),
  }))

  table.insert(rows, ui.separator({ key = "sep-2", color = "on_surface/0.1" }))

  -- Offset slider + reset
  table.insert(rows, ui.column({ gap = 4 }, {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({
        key = "offset-label",
        text = noctalia.tr("panel.offset") .. ": " .. string.format("%+d ms", shownOffset),
        fontSize = 13,
        color = "on_surface",
        flexGrow = 1,
      }),
      ui.button({
        key = "offset-reset",
        text = noctalia.tr("panel.reset"),
        variant = "ghost",
        controlSize = "sm",
        enabled = shownOffset ~= 0,
        onClick = "resetOffset",
      }),
    }),
    ui.slider({
      key = "offset-slider",
      min = -OFFSET_LIMIT_MS,
      max = OFFSET_LIMIT_MS,
      step = OFFSET_STEP_MS,
      value = shownOffset,
      controlSize = "sm",
      onChange = "onOffsetChange",
    }),
  }))

  table.insert(rows, ui.separator({ key = "sep-3", color = "on_surface/0.1" }))

  -- Actions
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.button({
      key = "copy",
      text = noctalia.tr("panel.copy"),
      glyph = "copy",
      variant = "secondary",
      controlSize = "sm",
      enabled = info.text ~= "",
      onClick = "copyCurrent",
    }),
    ui.button({
      key = "retranslate",
      text = noctalia.tr("panel.retranslate"),
      glyph = "refresh",
      variant = "secondary",
      controlSize = "sm",
      enabled = not translating and info.count > 0,
      onClick = "retranslate",
    }),
    ui.button({
      key = "settings",
      text = noctalia.tr("panel.settings"),
      glyph = "settings",
      variant = "primary",
      controlSize = "sm",
      onClick = "openSettings",
    }),
  }))

  panel.render(ui.scroll({ gap = 12, padding = 16, flexGrow = 1 }, rows))
end

function onOpen(_context)
  languageDraft = nil
  searchDraft = nil
  noctalia.state.set("panel_open", true)
  panel.setWantsSecondTicks(true)
  render()
end

function toggleSearchCollapsed()
  noctalia.state.set("search_collapsed", not (noctalia.state.get("search_collapsed") == true))
  render()
end

function onSearchChange(value)
  searchDraft = value
end

function onSearchSubmit(value)
  searchDraft = value
  doSearch()
end

function doSearch()
  local info = currentLineInfo()
  local query = noctalia.string.trim(if searchDraft ~= nil then searchDraft else currentTrackQuery(info))
  if query == "" then
    return
  end
  searchSeq += 1
  noctalia.state.set("search_request", {
    id = tostring(noctalia.nowMs()) .. ":" .. tostring(searchSeq),
    query = query,
  })
  render()
end

function selectSearchResult(resultId)
  selectSeq += 1
  noctalia.state.set("lyric_select_request", {
    id = tostring(noctalia.nowMs()) .. ":" .. tostring(selectSeq),
    resultId = resultId,
  })
  panel.close()
end

function onClose()
  noctalia.state.set("panel_open", false)
end

function update()
  render()
end

function closePanel()
  panel.close()
end

function onToggleVisible(value)
  noctalia.state.set("ui_visible", value == "true")
  render()
end

function onToggleShowRomanization(value)
  noctalia.state.set("show_romanization_override", value == "true")
  render()
end

function onToggleShowTranslation(value)
  noctalia.state.set("show_translation_override", value == "true")
  render()
end

function onToggleAutoTranslate(value)
  noctalia.state.set("auto_translate_override", value == "true")
  render()
end

function requestTranslation()
  sendRequest({ action = "translate" })
end

function onToggleOutline(value)
  noctalia.state.set("text_outline_override", value == "true")
  render()
end

function onOutlineWidthChange(value)
  local width = math.max(0, math.min(8, math.floor(tonumber(value) or 0)))
  noctalia.state.set("text_outline_width_override", width)
  render()
end

function onActiveLineChange(value)
  local line = math.max(1, math.min(15, math.floor(tonumber(value) or 1)))
  noctalia.state.set("active_line_override", line)
  render()
end

function onLyricGapChange(value)
  setGapOverride("lyric_gap_override", value)
end

function onElementGapChange(value)
  setGapOverride("element_gap_override", value)
end

function onTranslationGapChange(value)
  setGapOverride("translation_gap_override", value)
end

function pickOutlineColor()
  noctalia.openColorPicker(effectiveOutlineColor(), function(color)
    if color ~= nil then
      noctalia.state.set("text_outline_color_override", color)
      render()
    end
  end)
end

function onOffsetChange(value)
  local offset = math.max(-OFFSET_LIMIT_MS, math.min(OFFSET_LIMIT_MS, math.floor((tonumber(value) or 0) + 0.5)))
  offsetDraft = offset
  offsetDraftAt = noctalia.nowMs()
  sendRequest({ action = "offset", mode = "set", value = offset })
end

function resetOffset()
  offsetDraft = 0
  offsetDraftAt = noctalia.nowMs()
  sendRequest({ action = "offset", mode = "reset" })
end

function onLanguageChange(value)
  languageDraft = value
end

function onLanguageApply()
  applyLanguage(if languageDraft ~= nil then languageDraft else effectiveLanguage())
end

function onLanguageSubmit(value)
  applyLanguage(value)
end

function copyCurrent()
  local info = currentLineInfo()
  local text = if info.translation ~= "" then info.translation else info.text
  if text ~= "" then
    noctalia.copyToClipboard(text, "text/plain")
    noctalia.notify(noctalia.tr("panel.copied"), text)
  end
  render()
end

function retranslate()
  sendRequest({ action = "retranslate" })
end

function openSettings()
  noctalia.openSettings()
end
