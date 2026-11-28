-- slate/lib/textedit.lua : the text buffer behind the editor.
-- Lines are plain strings in an array; the cursor is a row and a 1-based
-- column where col = #line + 1 means "after the last character".
local textedit = {}

function textedit.split(text)
  text = tostring(text or "")
  local lines = {}
  if text == "" then
    lines[1] = ""
    return lines
  end
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  return lines
end

function textedit.join(lines)
  return table.concat(lines, "\n")
end

-- Insert text (which may contain newlines) at the cursor.
function textedit.insert(lines, row, col, text)
  local line = lines[row] or ""
  local before = line:sub(1, col - 1)
  local after = line:sub(col)
  local pieces = textedit.split(text)

  if #pieces == 1 then
    lines[row] = before .. pieces[1] .. after
    return row, col + #pieces[1]
  end

  lines[row] = before .. pieces[1]
  local at = row + 1
  for index = 2, #pieces - 1 do
    table.insert(lines, at, pieces[index])
    at = at + 1
  end
  table.insert(lines, at, pieces[#pieces] .. after)
  return at, #pieces[#pieces] + 1
end

function textedit.newline(lines, row, col, indent)
  return textedit.insert(lines, row, col, "\n" .. (indent or ""))
end

function textedit.backspace(lines, row, col)
  local line = lines[row] or ""
  if col > 1 then
    lines[row] = line:sub(1, col - 2) .. line:sub(col)
    return row, col - 1
  end
  if row > 1 then
    local previous = lines[row - 1] or ""
    lines[row - 1] = previous .. line
    table.remove(lines, row)
    return row - 1, #previous + 1
  end
  return row, col
end

function textedit.delete(lines, row, col)
  local line = lines[row] or ""
  if col <= #line then
    lines[row] = line:sub(1, col - 1) .. line:sub(col + 1)
    return row, col
  end
  if row < #lines then
    lines[row] = line .. (lines[row + 1] or "")
    table.remove(lines, row + 1)
  end
  return row, col
end

function textedit.indentOf(line)
  return tostring(line or ""):match("^(%s*)") or ""
end

-- The indentation a new line should start with, given the line the cursor was
-- on. Closing keywords and diagram closers step out one level; block openers
-- step in one level. Only two spaces are ever added or removed.
function textedit.autoIndent(line)
  local indent = textedit.indentOf(line)
  local code = tostring(line or "")
  code = code:gsub("%-%-.*$", ""):gsub("%s+$", "")
  local trimmed = code:gsub("^%s+", "")

  local closes = trimmed:match("^%)") or trimmed:match("^%]") or trimmed:match("^%}")
    or trimmed:match("^end%f[%A]") or trimmed:match("^until%f[%A]")
  local branch = trimmed:match("^else")
  if (closes or branch) and #indent >= 2 then
    indent = indent:sub(3)
  end

  local opens = branch or trimmed:match("{$") or trimmed:match("then$")
    or trimmed:match("do$") or trimmed:match("^repeat%f[%A]")
    or trimmed:match("^function%f[%A]")
  if opens then
    indent = indent .. "  "
  end

  return indent
end

return textedit
