--!nonstrict
-- AI lyric translation through an OpenAI-compatible /chat/completions endpoint.
--
-- The service calls prepare(lyricKey, texts, offline) on every publish:
--   * cached translation  -> returns the translated line array, "ready", cacheKey
--   * missing / failed   -> starts one HTTP request (or returns "loading"/"error")
--   * disabled / offline  -> returns nil and a status string
--
-- Settings are plugin-level (see [[setting]] in plugin.toml):
--   translate_language, ai_base_url, ai_api_key, ai_model, ai_prompt, ai_romanization

local romanization = require("./romanization.luau")

local M = {}

local CACHE_FILE = "/translations.json"
local MAX_ENTRIES = 200
local RETRY_MS = 30000
local MAX_LINES = 500

local cachePath = nil
local cache = {} -- cacheKey -> { savedAt, language, model, lines = { ... }, romanizations = { ... } }
local cacheCount = 0
local cacheDirty = false
local inFlight = {} -- cacheKey -> true
local pendingResponses = {} -- cacheKey -> { cfg, texts, body }
local failedUntil = {} -- cacheKey -> nowMs
local workTick = 0
local loaded = false

local function trimSlash(url)
  return (string.gsub(url or "", "/+$", ""))
end

local DEFAULT_ROMANIZATION_LANGUAGES = {
  "Japanese",
  "Korean",
  "Chinese",
  "Arabic",
  "Hindi",
  "Punjabi",
  "Thai",
  "Russian",
  "Ukrainian",
  "Serbian",
  "Bulgarian",
  "Belarusian",
  "Kyrgyz",
  "Macedonian",
}

local function romanizationLanguageList()
  local configured = noctalia.getConfig("romanization_languages")
  local parts = {}
  if type(configured) == "table" then
    for _, value in ipairs(configured) do
      if type(value) == "string" and value ~= "" then
        table.insert(parts, value)
      end
    end
  end
  if #parts == 0 then
    return table.concat(DEFAULT_ROMANIZATION_LANGUAGES, ", ")
  end
  return table.concat(parts, ", ")
end

local function readConfig()
  local language = tostring(noctalia.getConfig("translate_language") or "id")
  local baseUrl = trimSlash(noctalia.getConfig("ai_base_url") or "")
  local model = tostring(noctalia.getConfig("ai_model") or "")
  if language == "" then
    language = "id"
  end
  if baseUrl == "" then
    baseUrl = "https://api.openai.com/v1"
  end
  if model == "" then
    model = "gpt-4o-mini"
  end

  -- Runtime language override written by the control panel. When absent or
  -- empty, the plugin-level setting in plugin.toml / Noctalia settings wins.
  local languageOverride = noctalia.state.get("translate_language_override")
  if type(languageOverride) == "string" and languageOverride ~= "" then
    language = languageOverride
  end

  return {
    language = language,
    baseUrl = baseUrl,
    apiKey = tostring(noctalia.getConfig("ai_api_key") or ""),
    model = model,
    prompt = tostring(noctalia.getConfig("ai_prompt") or ""),
    romanize = noctalia.getConfig("ai_romanization") == true,
    romanizationLanguages = romanizationLanguageList(),
  }
end

local function hashString(value)
  local hash = 5381
  for i = 1, #value do
    hash = (hash * 33 + string.byte(value, i)) % 2147483647
  end
  return tostring(hash)
end

local function cachedRomanizationsUsable(record, texts, cfg)
  if not cfg.romanize then
    return true
  end
  if type(record.romanizations) ~= "table" or #record.romanizations ~= #texts then
    return false
  end
  local anyRomanization = false
  local anyNonLatin = false
  for i = 1, #texts do
    if (record.romanizations[i] or "") ~= "" then
      anyRomanization = true
    end
    if not anyNonLatin and romanization.hasNonLatinLetter(texts[i]) then
      anyNonLatin = true
    end
  end
  -- A cached record that has non-Latin lyrics but no romanization at all was
  -- produced by an older/broken parse; ask the AI again on the next request.
  return not (anyNonLatin and not anyRomanization)
end

local function cacheKeyFor(lyricKey, cfg)
  return lyricKey
    .. "\n"
    .. cfg.language
    .. "\n"
    .. cfg.model
    .. "\n"
    .. hashString(cfg.prompt)
    .. "\n"
    .. tostring(cfg.romanize)
    .. "\n"
    .. hashString(cfg.romanizationLanguages)
end

local function load()
  if loaded then
    return
  end
  loaded = true
  local dir = noctalia.pluginDataDir()
  if dir == nil then
    return
  end
  cachePath = dir .. CACHE_FILE
  local body = noctalia.readFile(cachePath)
  if body == nil then
    return
  end
  local decoded = noctalia.json.decode(body)
  if type(decoded) ~= "table" then
    return
  end
  for key, record in pairs(decoded) do
    if type(key) == "string" and type(record) == "table" and type(record.lines) == "table" then
      cache[key] = record
      cacheCount += 1
    end
  end
end

local function save()
  if cachePath == nil then
    return
  end
  local temporary = cachePath .. ".tmp"
  local written, err = noctalia.writeFile(temporary, noctalia.json.encode(cache))
  if written then
    written, err = noctalia.renameFile(temporary, cachePath)
  end
  if not written then
    noctalia.log(`desk-lrc: cannot save translations: {err}`)
  end
end

local function store(key, record)
  if cache[key] == nil then
    cacheCount += 1
  end
  cache[key] = record
  while cacheCount > MAX_ENTRIES do
    local oldestKey, oldest = nil, nil
    for candidateKey, candidate in pairs(cache) do
      local savedAt = tonumber(candidate.savedAt) or 0
      if oldest == nil or savedAt < oldest then
        oldestKey, oldest = candidateKey, savedAt
      end
    end
    if oldestKey == nil then
      break
    end
    cache[oldestKey] = nil
    cacheCount -= 1
  end
  -- Saving rewrites the whole translations.json; defer it to the service poll
  -- so the async HTTP callback stays well inside Noctalia's 25 ms CPU budget.
  cacheDirty = true
end

-- ── Response parsing ────────────────────────────────────────────────────────

local function stringsFrom(source, count)
  if type(source) ~= "table" then
    return nil
  end
  local result = {}
  for i = 1, count do
    local value = source[i]
    -- JSON null (commonly sent for lines that need no romanization) decodes
    -- to nil in Luau; treat missing/null entries as empty strings instead of
    -- discarding the whole array.
    if value == nil then
      result[i] = ""
    elseif type(value) == "string" then
      result[i] = value
    else
      return nil
    end
  end
  return result
end

local function payloadFromParsed(parsed, count, wantRomanize)
  if type(parsed) ~= "table" then
    return nil, nil
  end
  if wantRomanize then
    local translations = stringsFrom(parsed.translations, count)
    local romanizations = stringsFrom(parsed.romanizations, count)
    if translations ~= nil and romanizations ~= nil then
      return translations, romanizations
    end
  end
  local source = nil
  if type(parsed.translations) == "table" then
    source = parsed.translations
  elseif type(parsed.lines) == "table" then
    source = parsed.lines
  elseif #parsed > 0 then
    source = parsed
  end
  local translations = stringsFrom(source, count)
  if translations ~= nil then
    return translations, nil
  end
  return nil, nil
end

-- Read choices[0].message.content without decoding the whole OpenAI envelope.
-- Reasoning models can return very large `reasoning`/`usage` fields; decoding
-- all of that would burn the 25 ms script callback budget even when the lyric
-- JSON itself is small. Falls back to a full decode if extraction fails.
local function extractContent(responseBody)
  local choicesPos = string.find(responseBody, '"choices"', 1, true)
  local pos = string.find(responseBody, '"content"', choicesPos or 1, true)
  if pos ~= nil then
    local i = pos + 9
    while i <= #responseBody and string.match(string.sub(responseBody, i, i), "%s") do
      i += 1
    end
    if string.sub(responseBody, i, i) == ":" then
      i += 1
      while i <= #responseBody and string.match(string.sub(responseBody, i, i), "%s") do
        i += 1
      end
      if string.sub(responseBody, i, i) == '"' then
        local quoteStart = i
        local j = i + 1
        local escaped = false
        while j <= #responseBody do
          local b = string.byte(responseBody, j)
          if escaped then
            escaped = false
          elseif b == 92 then
            escaped = true
          elseif b == 34 then
            local decoded = noctalia.json.decode(string.sub(responseBody, quoteStart, j))
            if type(decoded) == "string" then
              return decoded
            end
            break
          end
          j += 1
        end
      end
    end
  end
  local body = noctalia.json.decode(responseBody)
  if type(body) ~= "table" or type(body.choices) ~= "table" then
    return nil
  end
  local choice = body.choices[1]
  local message = type(choice) == "table" and choice.message or nil
  local content = type(message) == "table" and message.content or nil
  return if type(content) == "string" then content else nil
end

-- Collect complete JSON string literals from an array starting at `bracket`.
-- Used to salvage a response that was cut off mid-JSON (e.g. content filter).
local function stringsFromBracket(text, bracket)
  local result = {}
  local i = bracket + 1
  local length = #text
  while i <= length do
    local b = string.byte(text, i)
    if b == 34 then -- "
      local quoteStart = i
      local j = i + 1
      local escaped = false
      local closed = false
      while j <= length do
        local c = string.byte(text, j)
        if escaped then
          escaped = false
        elseif c == 92 then
          escaped = true
        elseif c == 34 then
          local decoded = noctalia.json.decode(string.sub(text, quoteStart, j))
          if type(decoded) == "string" then
            table.insert(result, decoded)
          end
          i = j + 1
          closed = true
          break
        end
        j += 1
      end
      if not closed then
        break
      end
    elseif b == 93 then -- ]
      break
    else
      i += 1
    end
  end
  return result
end

local function stringsForField(content, fieldName)
  local keyPos = string.find(content, '"' .. fieldName .. '"', 1, true)
  if keyPos == nil then
    return nil
  end
  local bracket = string.find(content, "[", keyPos, true)
  if bracket == nil then
    return nil
  end
  return stringsFromBracket(content, bracket)
end

local function salvageTranslations(content, count, wantRomanize)
  local source = stringsForField(content, "translations")
  if source == nil then
    local bracket = string.find(content, "[", 1, true)
    if bracket ~= nil then
      source = stringsFromBracket(content, bracket)
    end
  end
  if source == nil or #source == 0 then
    return nil, nil
  end
  local translations = {}
  for i = 1, count do
    translations[i] = source[i] or ""
  end
  local romanizations = nil
  if wantRomanize then
    local romanSource = stringsForField(content, "romanizations")
    romanizations = {}
    for i = 1, count do
      romanizations[i] = (romanSource ~= nil and romanSource[i]) or ""
    end
  end
  return translations, romanizations
end

local function parseTranslations(responseBody, count, wantRomanize)
  local content = extractContent(responseBody)
  if type(content) ~= "string" then
    return nil, nil, false
  end

  -- Fast path: most models return a bare JSON array/object.
  local parsed = noctalia.json.decode(content)
  local translations, romanizations = payloadFromParsed(parsed, count, wantRomanize)
  if translations ~= nil then
    return translations, romanizations, false
  end

  -- Slow path: tolerate markdown fences and surrounding prose.
  local withoutFences = string.gsub(content, "```[%w_%-]*", "")
  withoutFences = string.gsub(withoutFences, "```", "")
  withoutFences = string.match(withoutFences, "^%s*(.-)%s*$") or withoutFences
  if withoutFences ~= content then
    parsed = noctalia.json.decode(withoutFences)
    translations, romanizations = payloadFromParsed(parsed, count, wantRomanize)
    if translations ~= nil then
      return translations, romanizations, false
    end
  end

  -- The response was cut off (truncated JSON, content filter, etc.) or has
  -- prose around the JSON: keep every complete string that did arrive and fill
  -- the rest with empty strings.
  translations, romanizations = salvageTranslations(withoutFences, count, wantRomanize)
  if translations ~= nil then
    return translations, romanizations, true
  end
  return nil, nil, false
end

-- Parse and store a completed HTTP response. Runs from the service poll loop
-- (see M.pump) rather than inside the async HTTP callback so decoding the AI
-- response has its own full CPU budget.
local function processResponse(key, cfg, texts, responseBody)
  local lines, romanizations, salvaged = parseTranslations(responseBody, #texts, cfg.romanize)
  if lines == nil then
    failedUntil[key] = noctalia.nowMs() + RETRY_MS
    local body = noctalia.json.decode(responseBody)
    local errorValue = type(body) == "table" and body.error or nil
    local message = nil
    if type(errorValue) == "table" then
      message = errorValue.message or errorValue.code
    elseif type(errorValue) == "string" then
      message = errorValue
    end
    if type(message) == "string" and message ~= "" then
      noctalia.log("desk-lrc: translation failed: " .. string.sub(message, 1, 240))
    else
      noctalia.log("desk-lrc: translation response could not be parsed")
    end
    return
  end
  if cfg.romanize then
    if romanizations == nil then
      -- Preserve the original text (no romanization row) instead of retrying
      -- the same response forever.
      romanizations = table.create(#texts)
      for i = 1, #texts do
        romanizations[i] = ""
      end
    end
    -- Drop romanizations for Latin-script lines and echoed duplicates even if
    -- the model ignored the language restriction in the prompt.
    for i = 1, #texts do
      romanizations[i] = romanization.clean(texts[i], romanizations[i])
    end
  end
  failedUntil[key] = nil
  store(key, {
    savedAt = noctalia.nowMs(),
    language = cfg.language,
    model = cfg.model,
    lines = lines,
    romanizations = romanizations,
    partial = salvaged,
  })
  if salvaged then
    noctalia.log(`desk-lrc: translation response was truncated; kept {#texts} lines`)
  else
    noctalia.log(`desk-lrc: translated {#texts} lines to {cfg.language}`)
  end
end

-- ── Public API ─────────────────────────────────────────────────────────────

-- Returns (translations or nil, status, cacheKey, romanizations or nil).
-- status: "idle" | "offline" | "loading" | "error" | "ready"
-- Cached translations are returned even when allowRequest is false; only
-- allowRequest = true starts a new HTTP request to the AI endpoint.
function M.prepare(lyricKey, texts, offline, allowRequest)
  load()
  local cfg = readConfig()
  if type(lyricKey) ~= "string" or lyricKey == "" or type(texts) ~= "table" or #texts == 0 or #texts > MAX_LINES then
    return nil, "idle", "", nil
  end

  local key = cacheKeyFor(lyricKey, cfg)
  local record = cache[key]
  if record ~= nil
    and type(record.lines) == "table"
    and #record.lines == #texts
    and cachedRomanizationsUsable(record, texts, cfg)
    and not (allowRequest == true and record.partial == true)
  then
    return record.lines, "ready", key, record.romanizations
  end
  if offline then
    return nil, "offline", key, nil
  end

  local now = noctalia.nowMs()
  if inFlight[key] then
    return nil, "loading", key, nil
  end
  if failedUntil[key] ~= nil and now < failedUntil[key] then
    return nil, "error", key, nil
  end
  if allowRequest ~= true then
    return nil, "idle", key, nil
  end

  local formatInstruction
  if cfg.romanize then
    formatInstruction = ' Return ONLY a JSON object with keys "translations" and "romanizations"; each value must be an array of strings with exactly '
      .. #texts
      .. " items."
  else
    formatInstruction = " Return ONLY a JSON array of strings with exactly " .. #texts .. " items."
  end

  local romanizeInstruction = if cfg.romanize
    then " Also romanize lyric lines into Latin script without translating them, but ONLY for these languages: "
      .. cfg.romanizationLanguages
      .. ". For any other language or script (including Latin-script lyrics), put an empty string in the romanizations array."
    else ""

  local prompt
  if cfg.prompt ~= "" then
    prompt = string.gsub(cfg.prompt, "{language}", function()
      return cfg.language
    end)
    prompt = string.gsub(prompt, "{count}", function()
      return tostring(#texts)
    end)
    prompt = prompt .. romanizeInstruction .. formatInstruction
  else
    prompt = table.concat({
      "You translate song lyrics.",
      "Translate every lyric line into " .. cfg.language .. ".",
      romanizeInstruction ~= "" and string.gsub(romanizeInstruction, "^ ", "") or "",
      "Keep the same number of lines and the same order; do not merge or split lines.",
      "Do not add explanations, notes, timestamps or speaker labels.",
    }, " ") .. formatInstruction
  end

  local requestBody = noctalia.json.encode({
    model = cfg.model,
    messages = {
      { role = "system", content = prompt },
      { role = "user", content = noctalia.json.encode(texts) },
    },
    temperature = 0.2,
  })
  if requestBody == nil then
    failedUntil[key] = now + RETRY_MS
    return nil, "error", key, nil
  end

  local headers = { "Content-Type: application/json" }
  if cfg.apiKey ~= "" then
    table.insert(headers, "Authorization: Bearer " .. cfg.apiKey)
  end

  inFlight[key] = true
  local accepted = noctalia.http({
    url = cfg.baseUrl .. "/chat/completions",
    method = "POST",
    body = requestBody,
    headers = headers,
  }, function(response)
    if not response.ok or response.status ~= 200 then
      inFlight[key] = nil
      failedUntil[key] = noctalia.nowMs() + RETRY_MS
      if response.status == 429 then
        noctalia.log("desk-lrc: translation rate limited (HTTP 429)")
      else
        noctalia.log(`desk-lrc: translation request failed (status {response.status})`)
      end
      return
    end
    -- Keep inFlight[key] set until M.pump parses and stores the response.
    pendingResponses[key] = { cfg = cfg, texts = texts, body = response.body }
    -- Wake the service's translate_work watcher so parsing runs in its own
    -- callback with a full CPU budget.
    workTick += 1
    noctalia.state.set("translate_work", workTick)
  end)

  if not accepted then
    inFlight[key] = nil
    failedUntil[key] = now + RETRY_MS
    noctalia.log("desk-lrc: translation request was rejected")
    return nil, "error", key, nil
  end
  return nil, "loading", key, nil
end

-- Forget failure backoff (for example after the user fixes the API key).
function M.resetFailures()
  table.clear(failedUntil)
end

-- Drop the cached translation for this track in the current configuration so
-- the next prepare() asks the AI again.
function M.invalidate(lyricKey, texts)
  load()
  local cfg = readConfig()
  if type(lyricKey) ~= "string" or lyricKey == "" or type(texts) ~= "table" then
    return
  end
  local key = cacheKeyFor(lyricKey, cfg)
  if cache[key] ~= nil then
    cache[key] = nil
    cacheCount = math.max(0, cacheCount - 1)
    cacheDirty = true
  end
  failedUntil[key] = nil
end

-- Parse at most one completed AI response per call. Called from the service
-- poll loop so parsing runs in its own callback with a fresh CPU budget.
function M.pump()
  for key, pending in pairs(pendingResponses) do
    pendingResponses[key] = nil
    inFlight[key] = nil
    processResponse(key, pending.cfg, pending.texts, pending.body)
    return next(pendingResponses) ~= nil
  end
  return false
end

-- Persist pending cache changes. Called from the service poll loop so the
-- encode/write work runs in its own callback with a fresh CPU budget.
function M.flush()
  if not cacheDirty then
    return
  end
  cacheDirty = false
  save()
end

return M
