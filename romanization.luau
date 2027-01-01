--!nonstrict
-- Shared romanization guard and Japanese kana-to-Hepburn helper.
-- The AI is asked to romanize only the configured non-Latin languages, but
-- models sometimes echo Latin-script lines back as their own "romanization".
-- Drop those duplicates defensively.
--
-- For Japanese, the prompt asks the model for a kana reading (hiragana) instead
-- of raw romaji. This module converts that kana to Hepburn deterministically so
-- a mora like せ is not dropped or split into a separate word.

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

local KANA = {
  [0x3041] = "a", [0x3042] = "a", [0x3043] = "i", [0x3044] = "i", [0x3045] = "u",
  [0x3046] = "u", [0x3047] = "e", [0x3048] = "e", [0x3049] = "o", [0x304A] = "o",
  [0x304B] = "ka", [0x304C] = "ga", [0x304D] = "ki", [0x304E] = "gi", [0x304F] = "ku",
  [0x3050] = "gu", [0x3051] = "ke", [0x3052] = "ge", [0x3053] = "ko", [0x3054] = "go",
  [0x3055] = "sa", [0x3056] = "za", [0x3057] = "shi", [0x3058] = "ji", [0x3059] = "su",
  [0x305A] = "zu", [0x305B] = "se", [0x305C] = "ze", [0x305D] = "so", [0x305E] = "zo",
  [0x305F] = "ta", [0x3060] = "da", [0x3061] = "chi", [0x3062] = "ji", [0x3063] = "tsu",
  [0x3064] = "tsu", [0x3065] = "zu", [0x3066] = "te", [0x3067] = "de", [0x3068] = "to",
  [0x3069] = "do", [0x306A] = "na", [0x306B] = "ni", [0x306C] = "nu", [0x306D] = "ne",
  [0x306E] = "no", [0x306F] = "ha", [0x3070] = "ba", [0x3071] = "pa", [0x3072] = "hi",
  [0x3073] = "bi", [0x3074] = "pi", [0x3075] = "fu", [0x3076] = "bu", [0x3077] = "pu",
  [0x3078] = "he", [0x3079] = "be", [0x307A] = "pe", [0x307B] = "ho", [0x307C] = "bo",
  [0x307D] = "po", [0x307E] = "ma", [0x307F] = "mi", [0x3080] = "mu", [0x3081] = "me",
  [0x3082] = "mo", [0x3083] = "ya", [0x3084] = "ya", [0x3085] = "yu", [0x3086] = "yu",
  [0x3087] = "yo", [0x3088] = "yo", [0x3089] = "ra", [0x308A] = "ri", [0x308B] = "ru",
  [0x308C] = "re", [0x308D] = "ro", [0x308E] = "wa", [0x308F] = "wa", [0x3090] = "wi",
  [0x3091] = "we", [0x3092] = "o", [0x3093] = "n", [0x3094] = "vu",
}

local DIGRAPHS = {
  ["きゃ"] = "kya", ["きゅ"] = "kyu", ["きょ"] = "kyo",
  ["しゃ"] = "sha", ["しゅ"] = "shu", ["しょ"] = "sho",
  ["ちゃ"] = "cha", ["ちゅ"] = "chu", ["ちょ"] = "cho",
  ["にゃ"] = "nya", ["にゅ"] = "nyu", ["にょ"] = "nyo",
  ["ひゃ"] = "hya", ["ひゅ"] = "hyu", ["ひょ"] = "hyo",
  ["みゃ"] = "mya", ["みゅ"] = "myu", ["みょ"] = "myo",
  ["りゃ"] = "rya", ["りゅ"] = "ryu", ["りょ"] = "ryo",
  ["ぎゃ"] = "gya", ["ぎゅ"] = "gyu", ["ぎょ"] = "gyo",
  ["じゃ"] = "ja", ["じゅ"] = "ju", ["じょ"] = "jo",
  ["びゃ"] = "bya", ["びゅ"] = "byu", ["びょ"] = "byo",
  ["ぴゃ"] = "pya", ["ぴゅ"] = "pyu", ["ぴょ"] = "pyo",
  ["ふぁ"] = "fa", ["ふぃ"] = "fi", ["ふぇ"] = "fe", ["ふぉ"] = "fo",
  ["しぇ"] = "she", ["じぇ"] = "je", ["ちぇ"] = "che",
  ["うぃ"] = "wi", ["うぇ"] = "we", ["うぉ"] = "wo",
  ["てぃ"] = "ti", ["でぃ"] = "di", ["とぅ"] = "tu", ["どぅ"] = "du",
}

local MACRONS = { a = "ā", i = "ī", u = "ū", e = "ē", o = "ō" }

local function toHiragana(cp)
  if cp >= 0x30A1 and cp <= 0x30F6 then
    return cp - 0x60
  end
  return cp
end

local function isKanaCode(cp)
  local hira = toHiragana(cp)
  return hira >= 0x3041 and hira <= 0x3096
end

local function isAllowedPunctuation(cp)
  return cp < 0x0370
    or (cp >= 0x3000 and cp <= 0x303F) -- CJK symbols and punctuation
    or cp == 0x30FB -- katakana middle dot
    or (cp >= 0x2000 and cp <= 0x206F) -- general punctuation
    or (cp >= 0xFF01 and cp <= 0xFF60) -- fullwidth forms
end

local function punctuationFor(cp)
  if cp >= 0xFF01 and cp <= 0xFF5E then
    return string.char(cp - 0xFEE0)
  end
  if cp == 0x3001 then
    return ", "
  elseif cp == 0x3002 then
    return "."
  elseif cp == 0x3000 or cp == 0x30FB then
    return " "
  elseif cp == 0x300C or cp == 0x300E then
    return '"'
  elseif cp == 0x300D or cp == 0x300F then
    return '"'
  end
  return utf8.char(cp)
end

-- Model readings sometimes put a space inside a word (うかん で, きえ る, あぶ く).
-- Join those single-kana fragments back; real particles are left alone.
local SINGLE_JOIN_KANA = {
  ["い"] = true,
  ["う"] = true,
  ["く"] = true,
  ["ぐ"] = true,
  ["す"] = true,
  ["つ"] = true,
  ["て"] = true,
  ["で"] = true,
  ["た"] = true,
  ["だ"] = true,
  ["ぬ"] = true,
  ["ぶ"] = true,
  ["む"] = true,
  ["れ"] = true,
  ["ろ"] = true,
  ["る"] = true,
}

local function normalizeKanaReading(value)
  local tokens = {}
  for token in string.gmatch(value, "%S+") do
    table.insert(tokens, token)
  end
  local merged = {}
  for _, token in ipairs(tokens) do
    local previous = merged[#merged]
    if previous ~= nil and utf8.len(token) == 1 and SINGLE_JOIN_KANA[token] then
      merged[#merged] = previous .. token
    else
      table.insert(merged, token)
    end
  end
  return table.concat(merged, " ")
end

-- A few kanji compounds have a valid but less common reading that models often
-- pick. Keep the standard reading used by official lyric sources.
local KANJI_READING_FIXES = {
  ["水面"] = { ["minamo"] = "suimen" },
}

local function applyKanjiReadingFixes(original, romaji)
  if type(original) ~= "string" or type(romaji) ~= "string" then
    return romaji
  end
  for kanji, fixes in pairs(KANJI_READING_FIXES) do
    if string.find(original, kanji, 1, true) ~= nil then
      romaji = string.gsub(romaji, "%a+", function(word)
        local replacement = fixes[string.lower(word)]
        if replacement == nil then
          return word
        end
        if string.match(word, "^%u") ~= nil then
          return string.gsub(replacement, "^%l", string.upper)
        end
        return replacement
      end)
    end
  end
  return romaji
end

-- Convert a kana reading to Hepburn romaji. Returns nil when `value` contains
-- no kana or contains kanji / other non-kana scripts (so callers keep the
-- original value instead).
function M.kanaReadingToRomaji(value)
  if type(value) ~= "string" or value == "" then
    return nil
  end
  -- Kana live in the U+3000 block (UTF-8 lead byte 0xE3); Latin romaji and
  -- ordinary punctuation never contain that byte, so skip the scan for them.
  if string.find(value, "\227") == nil then
    return nil
  end
  if utf8.len(value) == nil then
    return nil
  end
  value = normalizeKanaReading(value)
  local codes = {}
  for _, cp in utf8.codes(value) do
    table.insert(codes, toHiragana(cp))
  end
  local out = {}
  local converted = false
  local geminate = false
  local index = 1
  while index <= #codes do
    local cp = codes[index]
    local ch = utf8.char(cp)
    if cp == 0x3063 then -- small tsu: double the next consonant
      geminate = true
      converted = true
      index += 1
    elseif cp == 0x30FC then -- prolonged sound mark
      if #out > 0 then
        local piece = out[#out]
        local macron = MACRONS[string.sub(piece, -1)]
        if macron ~= nil then
          out[#out] = string.sub(piece, 1, -2) .. macron
        end
      end
      converted = true
      index += 1
    else
      local nextCp = codes[index + 1]
      local previousCp = codes[index - 1]
      local particle = nil
      if cp == 0x306F and (nextCp == nil or not isKanaCode(nextCp)) then
        -- は at the end of a word is the topic particle "wa". After て/で
        -- (浮かんでは -> ukande wa) keep a space before the particle.
        if previousCp == 0x3066 or previousCp == 0x3067 then
          particle = " wa"
        else
          particle = "wa"
        end
      elseif cp == 0x3078 and (nextCp == nil or not isKanaCode(nextCp)) then
        -- へ at the end of a word is the direction particle "e".
        particle = "e"
      end
      local pair = if nextCp ~= nil then ch .. utf8.char(nextCp) else nil
      local romaji = particle
      local step = 1
      if romaji == nil and pair ~= nil and DIGRAPHS[pair] ~= nil then
        romaji = DIGRAPHS[pair]
        step = 2
      elseif romaji == nil and KANA[cp] ~= nil and cp ~= 0x3063 then
        romaji = KANA[cp]
      end
      if romaji ~= nil then
        converted = true
        if geminate then
          geminate = false
          romaji = (if string.sub(romaji, 1, 2) == "ch" then "t" else string.sub(romaji, 1, 1)) .. romaji
        end
        out[#out + 1] = romaji
        index += step
      elseif isAllowedPunctuation(cp) then
        out[#out + 1] = punctuationFor(cp)
        index += 1
      else
        return nil
      end
    end
  end
  if not converted then
    return nil
  end
  return table.concat(out)
end

local function normalize(text)
  return (string.gsub(string.lower(text or ""), "[^%w]+", ""))
end

-- Returns "" when the line is Latin-script only or the romanization is just
-- a copy of the original line; otherwise returns the trimmed romanization.
-- If the model returned a kana reading for Japanese, it is converted to
-- Hepburn first.
function M.clean(original, romanization, knownNonLatin)
  if type(romanization) ~= "string" then
    return ""
  end
  local fromKana = M.kanaReadingToRomaji(romanization)
  if fromKana ~= nil then
    romanization = fromKana
  end
  local trimmed = noctalia.string.trim(romanization)
  if trimmed == "" then
    -- Kana-only lines can still be romanized deterministically when the model
    -- returned nothing.
    local fallback = M.kanaReadingToRomaji(original)
    if fallback ~= nil then
      return applyKanjiReadingFixes(original, noctalia.string.trim(fallback))
    end
    return ""
  end
  trimmed = applyKanjiReadingFixes(original, trimmed)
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
