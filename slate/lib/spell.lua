-- slate/lib/spell.lua : a small spellchecker with a word bank and suggestions.
--
-- The bank is one word per line, lower case. A line starting with # is a
-- comment. Checking is done only when the editor asks for it, so typing stays
-- as fast as before.
--
--   local spell = dofile(root .. "/lib/spell.lua")
--   local checker, err = spell.load(vfs, "/slate/data/words.txt",
--                                   "/slate/data/spell-ignore.txt")
--   local issues, stats = spell.check(checker, lines)
--   local choices = spell.suggest(checker, "teh", 3)
--
-- `lines` is the editor's list of lines. Each issue has line, col, length,
-- word and count. camelCase and snake_case identifiers are split into words,
-- so Lua code is checked as words rather than as one long identifier.

local M = {}

local function trim(value)
  return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function readAll(vfs, path)
  local handle, err = vfs.open(path, "r")
  if not handle then return nil, err end
  local ok, text = pcall(handle.readAll, handle)
  handle.close()
  if not ok or type(text) ~= "string" then return nil, "the file could not be read" end
  return text
end

local function normalise(value)
  local word = tostring(value or ""):lower()
  word = word:gsub("[^a-z]", "")
  return word
end

M.normalise = normalise

local function eachWord(text, add)
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
    line = trim(line)
    if line ~= "" and line:sub(1, 1) ~= "#" then
      for raw in line:gmatch("[%a']+") do
        local word = normalise(raw)
        if #word > 1 then add(word) end
      end
    end
  end
end

function M.load(vfs, wordsPath, ignorePath)
  local text, err = readAll(vfs, wordsPath)
  if not text then
    return nil, "the word bank is missing: " .. tostring(wordsPath) .. " (" .. tostring(err) .. ")"
  end

  local checker = {
    vfs = vfs,
    wordsPath = wordsPath,
    ignorePath = ignorePath,
    words = {},
    ignore = {},
    list = {},
  }

  local function add(word)
    word = normalise(word)
    if #word < 2 or checker.words[word] then return end
    checker.words[word] = true
    checker.list[#checker.list + 1] = word
  end

  eachWord(text, add)

  local ignored = ignorePath and readAll(vfs, ignorePath) or nil
  if ignored then
    eachWord(ignored, function(word)
      checker.ignore[word] = true
    end)
  end

  return checker
end

-- Split `getItemCount`, `get_item_count` and `GET_ITEM_COUNT` into words while
-- keeping where each word starts, so the editor can jump to it.
local function partsOf(token)
  local base = token
  if base:match("'s$") then
    base = base:gsub("'s$", "")
  else
    base = base:gsub("'", "")
  end

  local parts = {}
  local index = 1
  while index <= #base do
    local char = base:sub(index, index)
    if char:match("%a") then
      local from = index
      index = index + 1
      while index <= #base do
        local current = base:sub(index, index)
        if not current:match("%a") then break end
        local previous = base:sub(index - 1, index - 1)
        local following = base:sub(index + 1, index + 1)
        local boundary = previous:match("%l") and current:match("%u")
        if not boundary then
          boundary = previous:match("%u") and current:match("%u")
            and following:match("%l")
        end
        if boundary then break end
        index = index + 1
      end
      local word = base:sub(from, index - 1):lower()
      if #word > 2 then
        parts[#parts + 1] = { word = word, from = from, to = index - 1 }
      end
    else
      index = index + 1
    end
  end
  return parts
end

-- Hide URLs, e-mail addresses and web addresses without changing column
-- positions: replace their characters with spaces before checking.
local function maskWeb(text)
  local function blank(value)
    return string.rep(" ", #value)
  end
  text = text:gsub("https?://[%w%p]+", blank)
  text = text:gsub("www%.[%w%p]+", blank)
  text = text:gsub("[%w%.%-_]+@[%w%.%-]+%.[%a]+", blank)
  return text
end

function M.check(checker, lines)
  local issues, seen = {}, {}
  local stats = { words = 0, unknown = 0 }

  for lineIndex, raw in ipairs(lines or {}) do
    local text = maskWeb(tostring(raw or ""))
    local index = 1
    while index <= #text do
      local char = text:sub(index, index)
      if char:match("%a") then
        local from = index
        index = index + 1
        while index <= #text do
          local current = text:sub(index, index)
          if not current:match("[%a']") then break end
          index = index + 1
        end
        local token = text:sub(from, index - 1)
        for _, part in ipairs(partsOf(token)) do
          stats.words = stats.words + 1
          local word = part.word
          if not checker.words[word] and not checker.ignore[word] then
            stats.unknown = stats.unknown + 1
            local existing = seen[word]
            if existing then
              existing.count = existing.count + 1
            else
              local issue = {
                word = word,
                line = lineIndex,
                col = from + part.from - 1,
                length = part.to - part.from + 1,
                token = token,
                count = 1,
              }
              seen[word] = issue
              issues[#issues + 1] = issue
            end
          end
        end
      else
        index = index + 1
      end
    end
  end

  return issues, stats
end

local function distance(a, b)
  if a == b then return 0 end
  local la, lb = #a, #b
  if math.abs(la - lb) > 2 then return 3 end

  local twoBack = {}
  local previous = {}
  for column = 0, lb do previous[column] = column end

  for row = 1, la do
    local current = { [0] = row }
    for column = 1, lb do
      local cost = a:sub(row, row) == b:sub(column, column) and 0 or 1
      local value = math.min(previous[column] + 1, current[column - 1] + 1,
        previous[column - 1] + cost)
      if row > 1 and column > 1
        and a:sub(row, row) == b:sub(column - 1, column - 1)
        and a:sub(row - 1, row - 1) == b:sub(column, column) then
        value = math.min(value, (twoBack[column - 2] or 3) + 1)
      end
      current[column] = value
    end
    twoBack, previous = previous, current
  end

  return previous[lb] or 3
end

-- The closest words, in bank order (common words come first). Two or three
-- choices are enough for the small menu, so keep only those.
function M.suggest(checker, word, limit)
  word = normalise(word)
  limit = limit or 3
  local best = {}

  for order, candidate in ipairs(checker.list) do
    if math.abs(#candidate - #word) <= 2 and not checker.ignore[candidate] then
      local score = distance(word, candidate)
      if score <= 2 then
        local place = #best + 1
        while place > 1 do
          local before = best[place - 1]
          if score < before.score or (score == before.score and order < before.order) then
            place = place - 1
          else
            break
          end
        end
        if place <= limit then
          table.insert(best, place, { word = candidate, score = score, order = order })
          if #best > limit then table.remove(best) end
        end
      end
    end
  end

  local words = {}
  for _, entry in ipairs(best) do words[#words + 1] = entry.word end
  return words
end

function M.addIgnore(checker, word)
  word = normalise(word)
  if word == "" then return nil, "no word was given" end
  if checker.ignore[word] then return true end

  local path = checker.ignorePath
  if not path then return nil, "there is nowhere to save ignored words" end

  local handle, err = checker.vfs.open(path, "a")
  if not handle then return nil, err or "the ignore file could not be opened" end
  handle.write(word .. "\n")
  handle.close()
  if checker.vfs.lastWriteError then
    local why = checker.vfs.lastWriteError
    checker.vfs.lastWriteError = nil
    return nil, why
  end

  checker.ignore[word] = true
  return true
end

return M
