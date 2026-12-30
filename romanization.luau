--!nonstrict
-- Shared romanization guard: the AI is asked to romanize only the configured
-- non-Latin languages, but models sometimes echo Latin-script lines back as
-- their own "romanization". Drop those duplicates defensively.

local M = {}

local function isNonLatinCodepoint(cp)
  return (cp >= 0x0370 and cp <= 0x052F) -- Greek, Cyrillic
    or (cp >= 0x0590 and cp <= 0x06FF) -- Hebrew, Arabic
    or (cp >= 0x0900 and cp <= 0x0E7F) -- Indic scripts, Thai
    or (cp >= 0x1100 and cp <= 0x11FF) -- Hangul Jamo
    or (cp >= 0x2E80 and cp <= 0x9FFF) -- CJK radicals, kana, CJK ideographs
    or (cp >= 0xAC00 and cp <= 0xD7AF) -- Hangul syllables
    or (cp >= 0xF900 and cp <= 0xFAFF) -- CJK compatibility ideographs
end

-- True when `text` contains at least one letter from a non-Latin script that
-- the romanization language list targets.
function M.hasNonLatinLetter(text)
  if type(text) ~= "string" or text == "" then
    return false
  end
  -- Fast path: pure ASCII cannot contain a non-Latin letter, and string.find
  -- scans it in native code instead of walking every byte in Lua.
  if string.find(text, "[\128-\255]") == nil then
    return false
  end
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
    if isNonLatinCodepoint(cp) then
      return true
    end
    i += step
  end
  return false
end

local function normalize(text)
  return (string.gsub(string.lower(text or ""), "[^%w]+", ""))
end

-- Returns "" when the line is Latin-script only or the romanization is just
-- a copy of the original line; otherwise returns the trimmed romanization.
function M.clean(original, romanization, knownNonLatin)
  if type(romanization) ~= "string" then
    return ""
  end
  local trimmed = noctalia.string.trim(romanization)
  if trimmed == "" then
    return ""
  end
  if knownNonLatin ~= true and not M.hasNonLatinLetter(original) then
    return ""
  end
  if original == trimmed then
    return ""
  end
  local normalizedOriginal = normalize(original)
  if normalizedOriginal ~= "" and normalizedOriginal == normalize(trimmed) then
    return ""
  end
  return trimmed
end

return M
