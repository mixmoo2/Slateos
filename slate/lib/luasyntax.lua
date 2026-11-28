-- slate/lib/luasyntax.lua : Lua highlighting for the editor.
--
--   local spans, state = luasyntax.scan(line, state)
--
-- Each span is { from = firstColumn, to = lastColumn, kind = "keyword" |
-- "string" | "comment" | "number" | "operator" }. Pass the returned state back
-- in for the next line so long strings and --[[ comments carry over.
local luasyntax = {}

local KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

-- [==[ at the given column: returns the equals count and the first column past
-- the opening bracket, or nil when this is not a long bracket.
local function longOpen(line, index)
  local equals = line:sub(index):match("^%[(=*)%[")
  if not equals then return nil end
  return #equals, index + 2 + #equals
end

function luasyntax.scan(line, state)
  line = tostring(line or "")
  state = state or {}
  local spans = {}
  local length = #line
  local index = 1

  local function add(from, to, kind)
    if to >= from then spans[#spans + 1] = { from = from, to = to, kind = kind } end
  end

  while index <= length do
    if state.long then
      local close = "]" .. string.rep("=", state.equals or 0) .. "]"
      local found = line:find(close, index, true)
      if found then
        add(index, found + #close - 1, state.long)
        index = found + #close
        state.long, state.equals = nil, nil
      else
        add(index, length, state.long)
        index = length + 1
      end

    else
      local char = line:sub(index, index)

      if char == "-" and line:sub(index + 1, index + 1) == "-" then
        local equals, after = longOpen(line, index + 2)
        if equals then
          local close = "]" .. string.rep("=", equals) .. "]"
          local found = line:find(close, after, true)
          if found then
            add(index, found + #close - 1, "comment")
            index = found + #close
          else
            add(index, length, "comment")
            state.long, state.equals = "comment", equals
            index = length + 1
          end
        else
          add(index, length, "comment")
          index = length + 1
        end

      elseif char == "[" and longOpen(line, index) then
        local equals, after = longOpen(line, index)
        local close = "]" .. string.rep("=", equals) .. "]"
        local found = line:find(close, after, true)
        if found then
          add(index, found + #close - 1, "string")
          index = found + #close
        else
          add(index, length, "string")
          state.long, state.equals = "string", equals
          index = length + 1
        end

      elseif char == '"' or char == "'" then
        local quote = char
        local walk = index + 1
        local escaped = false
        while walk <= length do
          local current = line:sub(walk, walk)
          if escaped then
            escaped = false
          elseif current == "\\" then
            escaped = true
          elseif current == quote then
            break
          end
          walk = walk + 1
        end
        if walk <= length then
          add(index, walk, "string")
          index = walk + 1
        else
          add(index, length, "string")
          index = length + 1
        end

      elseif char:match("%d") then
        local rest = line:sub(index)
        local number = rest:match("^0[xX]%x+") or rest:match("^%d+%.?%d*[eE]?[%+%-]?%d*") or ""
        if number == "" then number = char end
        add(index, index + #number - 1, "number")
        index = index + #number

      elseif char:match("[%a_]") then
        local word = line:sub(index):match("^[%a_][%w_]*") or char
        if KEYWORDS[word] then add(index, index + #word - 1, "keyword") end
        index = index + #word

      elseif char:match("[%+%-%*/%%%^#=<>~%%%,;:%.%(%)%{%}%[%]]") then
        add(index, index, "operator")
        index = index + 1

      else
        index = index + 1
      end
    end
  end

  return spans, state
end

return luasyntax
