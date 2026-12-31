--!nonstrict
-- Lightweight target-language detection for lyric lines. It is used to avoid
-- sending a line that is already in the target language through translation
-- again and to suppress a redundant translation row for those lines.
--
-- This is deliberately a small heuristic, not a full language detector:
-- Indonesian and English use stopword/affix lists; other common languages use
-- their script. Unknown Latin-script languages return false (translate).

local M = {}

-- Function words and common lyric vocabulary. The affix check below covers
-- inflected forms that are not listed explicitly.
local INDONESIAN_WORDS = {
  "ada", "adalah", "adapun", "agar", "akan", "aku", "akulah", "akhir", "akhinya",
  "anda", "andalah", "antara", "apa", "apakah", "apalagi", "atas", "atau", "ayah",
  "bagai", "bagaikan", "bagaimana", "bagaimanakah", "baik", "bajak", "bakal", "banyak",
  "bapak", "barangkali", "baru", "beberapa", "begini", "begitu", "beliau", "belum",
  "benar", "benci", "bentar", "berapa", "berani", "berakhir", "berada", "berangkat",
  "berat", "berapa", "berbagai", "berhenti", "berjalan", "berkata", "bermain", "bernyanyi",
  "bersama", "bersinar", "bertemu", "berhenti", "besar", "biasa", "bila", "bilamana",
  "bintang", "bisa", "boleh", "bintang", "bodoh", "buah", "buat", "bukan", "bukannya",
  "bulan", "bunga", "bunuh", "buruk", "cahaya", "campur", "cara", "cepat", "cinta",
  "cukup", "cuma", "dahulu", "dalam", "dan", "dapat", "dari", "daripada", "datang",
  "dekat", "dengan", "dengar", "dengannya", "depan", "di", "dia", "diam", "diri",
  "diriku", "dirimu", "dirinya", "disana", "disini", "disitu", "dong", "dulu", "dunia",
  "duri", "empat", "enak", "enggan", "engkau", "engkaulah", "gak", "ga", "gadis",
  "gila", "gula", "gunung", "hal", "hampa", "hampir", "hancur", "hanya", "harapan",
  "harus", "hasil", "hati", "hebat", "hendak", "henti", "hujan", "hidup", "hilang",
  "hitung", "hu", "hujan", "ia", "ikan", "ikut", "ikuti", "indah", "ingat", "ingin",
  "ini", "inilah", "itu", "itulah", "jadi", "jalan", "jam", "jangan", "jarak", "jauh",
  "jawab", "jelas", "jika", "jiwa", "juga", "jujur", "jumpa", "justru", "kala", "kalah",
  "kalau", "kalian", "kali", "kamar", "kami", "kamu", "kan", "kapan", "kapankah",
  "karena", "karna", "kasih", "kata", "kau", "ke", "kecil", "kehilangan", "keluar",
  "kembali", "kemudian", "kenangan", "kenapa", "kepada", "kepalaku", "kita", "kini",
  "kota", "ku", "kuat", "kucing", "kuharap", "kulihat", "kumohon", "lagi", "lahir",
  "lain", "lainnya", "lalu", "lama", "langit", "langsung", "lari", "laut", "lebih",
  "lelah", "lemah", "lepaskan", "lekas", "lewat", "lihat", "lupa", "maaf", "maka",
  "makin", "malam", "malu", "mana", "manakah", "manis", "masih", "masa", "masalah",
  "mata", "matahari", "mati", "mau", "mawar", "maybe", "melainkan", "melalui", "melihat",
  "melompat", "memang", "membawa", "memberi", "membuat", "memiliki", "menangis", "menari",
  "mencari", "mendengar", "menerima", "mengapa", "mengerti", "menjadi", "menuju", "menunggu",
  "mereka", "merasa", "mesin", "meski", "meskipun", "minum", "mimpi", "mirip", "mu",
  "muda", "mulia", "mungkin", "musik", "musim", "naik", "nama", "namun", "nanti", "nyata",
  "nya", "nyanyi", "obrol", "oh", "oleh", "otak", "pada", "padahal", "pagi", "paham",
  "paling", "panas", "pandai", "pantai", "para", "pasti", "pegang", "pelan", "pengen",
  "penuh", "pergi", "perlu", "pernah", "pesan", "pilihan", "pikir", "pintar", "pojok",
  "pukul", "pulang", "pun", "punya", "putih", "raja", "rasa", "rasanya", "rindu", "roh",
  "rumah", "rusak", "saat", "sabar", "sadar", "saja", "sajalah", "sakit", "salah",
  "saling", "sama", "sambil", "sampai", "sana", "sang", "sangat", "satu", "saya",
  "sebab", "sebagai", "sebagaimana", "sebaliknya", "sebelum", "sebelumnya", "seberang",
  "secara", "sedang", "sedangkan", "sedih", "sedikit", "segalanya", "segera", "sejak",
  "sekali", "sekarang", "seketika", "selain", "selalu", "selama", "selamat", "selamanya",
  "selesai", "semakin", "semalam", "semua", "semuanya", "sementara", "semoga", "sendiri",
  "sendirian", "sengaja", "senang", "seperti", "seraya", "sesuatu", "sesudah", "setelah",
  "setiap", "si", "sialan", "siapa", "siapakah", "silahkan", "sini", "situ", "sore",
  "sosok", "suka", "sukar", "suara", "sudah", "sungguh", "supaya", "surga", "tadi",
  "tahu", "tahun", "takut", "taman", "tangan", "tanpa", "tapi", "tawa", "tebak", "telah",
  "teman", "tempat", "tenang", "tengah", "tentang", "tepat", "terasa", "terbang",
  "terakhir", "terang", "terasa", "terbaik", "terbang", "terima", "terjadi", "terlalu",
  "terkurung", "termasuk", "terus", "tetap", "tetapi", "tiada", "tiba", "tidur", "tidak",
  "tidaklah", "tiga", "tinggal", "tinggi", "toh", "tok", "tolong", "tua", "tubuh", "tujuan",
  "tumbuh", "tunggu", "turun", "untuk", "untukmu", "walau", "walaupun", "wah", "wajah",
  "waktu", "wanita", "warna", "wajar", "ya", "yah", "yang", "yakin", "tinggal",
  "ingin", "bisa", "harus", "perlu", "suka", "sayang", "kuat", "lemah", "jauh", "dekat",
  "besar", "kecil", "baru", "lama", "cepat", "lambat", "gila", "cahaya", "bintang",
  "hujan", "angin", "matahari", "bintang", "langit", "laut", "bunga", "cinta", "rindu",
  "benci", "hati", "mimpi", "hidup", "mati", "orang", "dunia", "waktu", "hari", "malam",
  "pagi", "siang", "sore", "bulan", "tahun", "jalan", "rumah", "kota", "suara", "lagu",
  "kata", "nama", "mata", "tangan", "otak", "kepala", "jantung", "tubuh", "jiwa",
}

local ENGLISH_WORDS = {
  "a", "about", "above", "after", "again", "against", "all", "am", "an", "and", "any",
  "are", "aren", "around", "as", "at", "away", "back", "be", "because", "been", "before",
  "being", "below", "between", "both", "but", "by", "can", "cannot", "could", "daddy",
  "did", "didn", "do", "does", "doesn", "doing", "don", "down", "during", "each", "even",
  "ever", "every", "few", "for", "from", "get", "go", "going", "gone", "got", "had",
  "has", "have", "he", "help", "her", "here", "hers", "herself", "him", "himself", "his",
  "how", "i", "if", "in", "into", "is", "isn", "it", "its", "itself", "just", "keep",
  "know", "late", "let", "like", "love", "make", "may", "me", "might", "more", "most",
  "mummy", "must", "my", "myself", "need", "never", "no", "nope", "nor", "not", "nothing",
  "now", "of", "off", "on", "once", "one", "only", "or", "other", "ought", "our", "ours",
  "ourselves", "out", "over", "own", "please", "put", "same", "say", "see", "she",
  "should", "shouldn", "so", "some", "something", "still", "such", "take", "than", "that",
  "the", "their", "theirs", "them", "themselves", "then", "there", "these", "they", "this",
  "those", "through", "time", "to", "too", "try", "under", "until", "up", "us", "very",
  "wait", "want", "was", "wasn", "way", "we", "well", "were", "weren", "what", "when",
  "where", "which", "while", "who", "whom", "why", "will", "with", "without", "won",
  "would", "wouldn", "yes", "yet", "you", "your", "yours", "yourself", "yourselves",
}

-- Longest first so e.g. "meny-" is matched before "me-".
local INDONESIAN_PREFIXES = {
  "memper",
  "diper",
  "meng",
  "meny",
  "mem",
  "men",
  "ber",
  "ter",
  "per",
  "pe",
  "me",
  "di",
  "ke",
  "se",
}

local INDONESIAN_SUFFIXES = { "nya", "kan", "lah", "kah", "pun", "ku", "mu" }

local function languageCode(language)
  local lower = string.lower(tostring(language or "id"))
  if lower == "indonesian" or lower == "bahasa indonesia" then
    return "id"
  elseif lower == "english" then
    return "en"
  elseif lower == "japanese" then
    return "ja"
  elseif lower == "korean" then
    return "ko"
  elseif lower == "chinese" or lower == "mandarin" then
    return "zh"
  elseif lower == "russian" then
    return "ru"
  elseif lower == "arabic" then
    return "ar"
  elseif lower == "hindi" then
    return "hi"
  elseif lower == "thai" then
    return "th"
  elseif lower == "punjabi" then
    return "pa"
  end
  return (string.match(lower, "^[%a]+") or lower)
end

local function anyCodepoint(text, test)
  for _, cp in utf8.codes(text) do
    if test(cp) then
      return true
    end
  end
  return false
end

local function isKana(cp)
  return cp >= 0x3040 and cp <= 0x30FF
end

local function isHan(cp)
  return (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0x3400 and cp <= 0x4DBF)
end

local function isHangul(cp)
  return (cp >= 0xAC00 and cp <= 0xD7AF) or (cp >= 0x1100 and cp <= 0x11FF) or (cp >= 0x3130 and cp <= 0x318F)
end

local function isCyrillic(cp)
  return cp >= 0x0400 and cp <= 0x052F
end

local function isArabic(cp)
  return cp >= 0x0600 and cp <= 0x06FF
end

local function isDevanagari(cp)
  return cp >= 0x0900 and cp <= 0x097F
end

local function isGurmukhi(cp)
  return cp >= 0x0A00 and cp <= 0x0A7F
end

local function isThai(cp)
  return cp >= 0x0E00 and cp <= 0x0E7F
end

-- Scripts that are definitely not Latin-script text. Latin Extended letters
-- and common typographic punctuation (curly quotes, ellipsis, em dash) are
-- deliberately not included.
local function isNonLatinScript(cp)
  return (cp >= 0x0370 and cp <= 0x03FF) -- Greek
    or (cp >= 0x0400 and cp <= 0x052F) -- Cyrillic
    or (cp >= 0x0530 and cp <= 0x058F) -- Armenian
    or (cp >= 0x0590 and cp <= 0x05FF) -- Hebrew
    or (cp >= 0x0600 and cp <= 0x06FF) -- Arabic
    or (cp >= 0x0700 and cp <= 0x074F) -- Syriac
    or (cp >= 0x0750 and cp <= 0x077F) -- Arabic Supplement
    or (cp >= 0x08A0 and cp <= 0x08FF) -- Arabic Extended-A
    or (cp >= 0x0900 and cp <= 0x0DFF) -- Indic scripts
    or (cp >= 0x0E00 and cp <= 0x0E7F) -- Thai
    or (cp >= 0x0E80 and cp <= 0x0EFF) -- Lao
    or (cp >= 0x0F00 and cp <= 0x0FFF) -- Tibetan
    or (cp >= 0x1000 and cp <= 0x109F) -- Myanmar
    or (cp >= 0x10A0 and cp <= 0x10FF) -- Georgian
    or (cp >= 0x1100 and cp <= 0x11FF) -- Hangul Jamo
    or (cp >= 0x1200 and cp <= 0x139F) -- Ethiopic
    or (cp >= 0x1780 and cp <= 0x17FF) -- Khmer
    or (cp >= 0x2E80 and cp <= 0xA4CF) -- CJK, kana, CJK punctuation
    or (cp >= 0xAC00 and cp <= 0xD7AF) -- Hangul syllables
    or (cp >= 0xF900 and cp <= 0xFAFF) -- CJK compatibility
    or (cp >= 0xFB50 and cp <= 0xFDFF) -- Arabic presentation forms A
    or (cp >= 0xFE70 and cp <= 0xFEFF) -- Arabic presentation forms B
    or (cp >= 0xFF00 and cp <= 0xFFEF) -- Fullwidth / halfwidth forms
end

local INDONESIAN_SET = {}
for _, word in ipairs(INDONESIAN_WORDS) do
  INDONESIAN_SET[word] = true
end
local ENGLISH_SET = {}
for _, word in ipairs(ENGLISH_WORDS) do
  ENGLISH_SET[word] = true
end

local function isIndonesianMarker(word)
  if INDONESIAN_SET[word] then
    return true
  end
  for _, prefix in ipairs(INDONESIAN_PREFIXES) do
    if #word >= #prefix + 3 and string.sub(word, 1, #prefix) == prefix then
      return true
    end
  end
  for _, suffix in ipairs(INDONESIAN_SUFFIXES) do
    if #word >= #suffix + 3 and string.sub(word, -#suffix) == suffix then
      return true
    end
  end
  return false
end

local function hasMarker(text, words, useIndonesianAffixes)
  local total = 0
  local hits = 0
  for word in string.gmatch(string.lower(text), "%a+") do
    total += 1
    if words[word] or (useIndonesianAffixes and isIndonesianMarker(word)) then
      hits += 1
    end
  end
  if total == 0 or hits == 0 then
    return false
  end
  return hits * 3 >= total
end

local targetCache = {}
local targetCacheCount = 0

function M.isTargetLanguage(text, language)
  if type(text) ~= "string" then
    return false
  end
  local trimmed = noctalia.string.trim(text)
  if trimmed == "" then
    return false
  end
  local code = languageCode(language)
  local cacheKey = code .. "\0" .. trimmed
  local cached = targetCache[cacheKey]
  if cached ~= nil then
    return cached
  end
  local result = false
  local hasHighByte = string.find(trimmed, "[\128-\255]") ~= nil
  if code == "ja" then
    result = hasHighByte and anyCodepoint(trimmed, function(cp)
      return isKana(cp) or isHan(cp)
    end)
  elseif code == "zh" then
    result = hasHighByte and anyCodepoint(trimmed, isHan) and not anyCodepoint(trimmed, isKana)
  elseif code == "ko" then
    result = hasHighByte and anyCodepoint(trimmed, isHangul)
  elseif code == "ru" or code == "uk" or code == "be" or code == "bg" or code == "sr" or code == "mk" or code == "ky" then
    result = hasHighByte and anyCodepoint(trimmed, isCyrillic)
  elseif code == "ar" then
    result = hasHighByte and anyCodepoint(trimmed, isArabic)
  elseif code == "hi" then
    result = hasHighByte and anyCodepoint(trimmed, isDevanagari)
  elseif code == "pa" then
    result = hasHighByte and anyCodepoint(trimmed, isGurmukhi)
  elseif code == "th" then
    result = hasHighByte and anyCodepoint(trimmed, isThai)
  elseif code == "id" or code == "en" then
    -- Latin-script targets: do not treat a line containing another script as
    -- already translated. Pure ASCII skips UTF-8 scanning entirely.
    if not hasHighByte or not anyCodepoint(trimmed, isNonLatinScript) then
      if code == "id" then
        result = hasMarker(trimmed, INDONESIAN_SET, true)
      else
        result = hasMarker(trimmed, ENGLISH_SET, false)
      end
    end
  end
  if targetCacheCount >= 4096 then
    table.clear(targetCache)
    targetCacheCount = 0
  end
  targetCache[cacheKey] = result
  targetCacheCount += 1
  return result
end

return M
