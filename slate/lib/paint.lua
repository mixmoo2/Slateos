-- slate/lib/paint.lua : the Paint app's canvas, its file format and printing.
--
-- One painting is 25x21 characters, exactly one printer page. Every cell has
-- a character and one of the sixteen colours. The printer prints in black ink
-- only, so a page is printed with the characters as drawn, or with a shade
-- picked from each cell's colour.
--
--   local paint = dofile(ctx.root .. "/lib/paint.lua")
--   local canvas = paint.new()
--   paint.line(canvas, 1, 1, 25, 21, "#", paint.colour("white"))
--   local pages, err = paint.print(printer, canvas, { title = "poster" })
local M = {}

local C = colors or {}

M.WIDTH, M.HEIGHT = 25, 21

-- Canvas sizes Paint offers. "screen" is filled in by the app with the
-- current window size; "compact" is for signs, "poster" tiles four pages.
M.PRESETS = {
  { key = "compact", name = "Compact  13x6", width = 13, height = 6 },
  { key = "paper", name = "Paper  25x21 (one page)", width = 25, height = 21 },
  { key = "poster", name = "Poster  50x42 (four pages)", width = 50, height = 42 },
  { key = "screen", name = "Screen (this window)" },
}

-- Fills for the bucket and the filled rectangle. "solid" uses the brush; the
-- others replace some cells with a space or a pattern character.
M.PATTERNS = {
  { key = "solid", name = "Solid" },
  { key = "checker", name = "Checkerboard" },
  { key = "bricks", name = "Bricks" },
  { key = "dots", name = "Dots" },
  { key = "stripes", name = "Stripes" },
}

-- Characters a brush can paint, in file order. The blank comes first, so an
-- untouched cell is a space. The last four are ComputerCraft's block glyphs:
-- a solid cell and three shade patterns. They are not ASCII, so the brush
-- bar labels them B/D/M/L, but they paint and print as the real block.
M.brushes = {
  " ", ".", ":", "-", "=", "+", "*", "#", "%", "@", "o", "x", "/", "\\", "|", "_",
  string.char(167),   -- full block
  string.char(160),   -- dark shade
  string.char(127),   -- medium shade
  string.char(21),    -- light shade
}

M.brushNames = {
  "blank (space)", "dot .", "colon :", "dash -", "double =", "plus +", "star *",
  "hash #", "percent %", "at @", "ring o", "cross x", "slash /", "backslash \\",
  "bar |", "underscore _", "full block", "dark shade", "medium shade", "light shade",
}

-- The sixteen ComputerCraft colours in terminal order, with a rough lightness
-- used when a colour has to become a paper shade.
M.palette = {
  { name = "white", value = C.white or 1, light = 15 },
  { name = "orange", value = C.orange or 2, light = 9 },
  { name = "magenta", value = C.magenta or 4, light = 6 },
  { name = "light blue", value = C.lightBlue or 8, light = 8 },
  { name = "yellow", value = C.yellow or 16, light = 14 },
  { name = "lime", value = C.lime or 32, light = 11 },
  { name = "pink", value = C.pink or 64, light = 10 },
  { name = "gray", value = C.gray or 128, light = 5 },
  { name = "light gray", value = C.lightGray or 256, light = 12 },
  { name = "cyan", value = C.cyan or 512, light = 9 },
  { name = "purple", value = C.purple or 1024, light = 3 },
  { name = "blue", value = C.blue or 2048, light = 2 },
  { name = "brown", value = C.brown or 4096, light = 4 },
  { name = "green", value = C.green or 8192, light = 4 },
  { name = "red", value = C.red or 16384, light = 5 },
  { name = "black", value = C.black or 32768, light = 0 },
}

-- Lightest first: a bright cell prints as @, a black one as a space.
M.shades = " .:-=+*#%@"

local HEX = "0123456789abcdef"

local function findPalette(value)
  for index, entry in ipairs(M.palette) do
    if entry.value == value then return index, entry end
  end
  return 1, M.palette[1]
end

function M.colour(name)
  for _, entry in ipairs(M.palette) do
    if entry.name == name then return entry.value end
  end
  return M.palette[1].value
end

function M.colourName(value)
  local _, entry = findPalette(value)
  return entry.name
end

function M.light(value)
  local _, entry = findPalette(value)
  return entry.light
end

-- The paper character a colour becomes when a painting is printed shaded.
function M.shade(value)
  local light = M.light(value)
  local index = 1 + math.floor(light * (#M.shades - 1) / 15 + 0.5)
  if index < 1 then index = 1 end
  if index > #M.shades then index = #M.shades end
  return M.shades:sub(index, index)
end

function M.new(width, height)
  width = math.max(1, math.floor(tonumber(width) or M.WIDTH))
  height = math.max(1, math.floor(tonumber(height) or M.HEIGHT))
  local canvas = { width = width, height = height, chars = {}, colours = {} }
  for y = 1, height do
    canvas.chars[y], canvas.colours[y] = {}, {}
    for x = 1, width do
      canvas.chars[y][x] = " "
      canvas.colours[y][x] = C.black or 32768
    end
  end
  return canvas
end

function M.get(canvas, x, y)
  local row = canvas.chars[y]
  if not row then return nil end
  return row[x], (canvas.colours[y] or {})[x]
end

function M.set(canvas, x, y, char, colour)
  if not canvas.chars[y] or canvas.chars[y][x] == nil then return false end
  char = tostring(char or " ")
  if char == "" then char = " " end
  canvas.chars[y][x] = char:sub(1, 1)
  canvas.colours[y][x] = colour or (C.black or 32768)
  return true
end

function M.clone(canvas)
  local copy = M.new(canvas.width, canvas.height)
  for y = 1, canvas.height do
    for x = 1, canvas.width do
      copy.chars[y][x] = canvas.chars[y][x]
      copy.colours[y][x] = canvas.colours[y][x]
    end
  end
  return copy
end

-- A straight line between two cells, with both ends included.
function M.line(canvas, x1, y1, x2, y2, char, colour)
  x1, y1, x2, y2 = math.floor(x1), math.floor(y1), math.floor(x2), math.floor(y2)
  local dx = math.abs(x2 - x1)
  local dy = -math.abs(y2 - y1)
  local stepX = x1 < x2 and 1 or -1
  local stepY = y1 < y2 and 1 or -1
  local err = dx + dy
  while true do
    M.set(canvas, x1, y1, char, colour)
    if x1 == x2 and y1 == y2 then break end
    local twice = 2 * err
    if twice >= dy then
      err = err + dy
      x1 = x1 + stepX
    end
    if twice <= dx then
      err = err + dx
      y1 = y1 + stepY
    end
  end
end

-- A solid rectangle, either corner accepted first.
function M.box(canvas, x1, y1, x2, y2, char, colour)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  for y = y1, y2 do
    for x = x1, x2 do M.set(canvas, x, y, char, colour) end
  end
end

-- The outline of a rectangle, either corner accepted first.
function M.rect(canvas, x1, y1, x2, y2, char, colour)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  M.line(canvas, x1, y1, x2, y1, char, colour)
  M.line(canvas, x2, y1, x2, y2, char, colour)
  M.line(canvas, x2, y2, x1, y2, char, colour)
  M.line(canvas, x1, y2, x1, y1, char, colour)
end

-- A bucket fill: every cell joined to (x, y) with the same character and
-- colour changes. Matching both means an outline keeps the fill inside it,
-- even when the inside and the outline are the same colour.
function M.fill(canvas, x, y, char, colour)
  char = tostring(char or "#"):sub(1, 1)
  local targetRow = canvas.chars[y]
  if not targetRow or targetRow[x] == nil then return 0 end

  local target = targetRow[x]
  local targetColour = canvas.colours[y][x]
  if target == char and targetColour == colour then return 0 end

  local stack = { { x, y } }
  local painted = 0
  while #stack > 0 do
    local point = table.remove(stack)
    local px, py = point[1], point[2]
    if canvas.chars[py] and canvas.chars[py][px] == target
      and canvas.colours[py][px] == targetColour then
      canvas.chars[py][px] = char
      canvas.colours[py][px] = colour
      painted = painted + 1
      stack[#stack + 1] = { px + 1, py }
      stack[#stack + 1] = { px - 1, py }
      stack[#stack + 1] = { px, py + 1 }
      stack[#stack + 1] = { px, py - 1 }
    end
  end
  return painted
end

-- The character a fill pattern puts at (x, y). Patterns that leave a space
-- deliberately punch holes, so a wall or a floor gets texture instead of a
-- flat block of colour.
function M.patternChar(pattern, x, y, base)
  base = tostring(base or "#"):sub(1, 1)
  if pattern == "checker" then
    return ((x + y) % 2 == 0) and base or " "
  elseif pattern == "bricks" then
    if y % 4 == 0 then return "_" end
    local offset = (math.floor(y / 4) % 2 == 0) and 0 or 3
    if (x + offset) % 6 == 0 then return "|" end
    return base
  elseif pattern == "dots" then
    return (x % 3 == 1 and y % 3 == 1) and base or " "
  elseif pattern == "stripes" then
    return (x % 3 == 0) and base or " "
  end
  return base
end

-- A rectangle filled with a pattern. Returns how many cells were touched.
function M.boxPattern(canvas, x1, y1, x2, y2, pattern, colour, base)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  local painted = 0
  for y = y1, y2 do
    for x = x1, x2 do
      if M.set(canvas, x, y, M.patternChar(pattern, x, y, base), colour) then
        painted = painted + 1
      end
    end
  end
  return painted
end

-- A bucket fill with a pattern: the spread rule is the same as M.fill, but
-- each cell gets the pattern's character instead of one brush character.
function M.fillPattern(canvas, x, y, pattern, colour, base)
  base = tostring(base or "#"):sub(1, 1)
  local targetRow = canvas.chars[y]
  if not targetRow or targetRow[x] == nil then return 0 end
  local target = targetRow[x]
  local targetColour = canvas.colours[y][x]

  local stack = { { x, y } }
  local painted = 0
  while #stack > 0 do
    local point = table.remove(stack)
    local px, py = point[1], point[2]
    if canvas.chars[py] and canvas.chars[py][px] == target
      and canvas.colours[py][px] == targetColour then
      canvas.chars[py][px] = M.patternChar(pattern, px, py, base)
      canvas.colours[py][px] = colour
      painted = painted + 1
      stack[#stack + 1] = { px + 1, py }
      stack[#stack + 1] = { px - 1, py }
      stack[#stack + 1] = { px, py + 1 }
      stack[#stack + 1] = { px, py - 1 }
    end
  end
  return painted
end

-- Copy a rectangle into a small canvas-like table for the clipboard or a
-- saved stamp.
function M.copy(canvas, x1, y1, x2, y2)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  x1 = math.max(1, math.floor(x1))
  y1 = math.max(1, math.floor(y1))
  x2 = math.min(canvas.width, math.floor(x2))
  y2 = math.min(canvas.height, math.floor(y2))
  if x2 < x1 or y2 < y1 then return nil end

  local clip = { width = x2 - x1 + 1, height = y2 - y1 + 1, chars = {}, colours = {} }
  for y = 1, clip.height do
    clip.chars[y], clip.colours[y] = {}, {}
    for x = 1, clip.width do
      clip.chars[y][x] = canvas.chars[y1 + y - 1][x1 + x - 1]
      clip.colours[y][x] = canvas.colours[y1 + y - 1][x1 + x - 1]
    end
  end
  return clip
end

-- Paste a copied rectangle with its top-left corner at (x, y). Anything off
-- the canvas is clipped, never wrapped.
function M.paste(canvas, clip, x, y)
  if not clip then return 0 end
  local painted = 0
  for row = 1, clip.height do
    for column = 1, clip.width do
      if M.set(canvas, x + column - 1, y + row - 1,
        clip.chars[row][column], clip.colours[row][column]) then
        painted = painted + 1
      end
    end
  end
  return painted
end

-- A resize keeps the drawing: cells that still fit are copied, new cells are
-- blank. Shrinking crops from the right and bottom.
function M.resize(canvas, width, height)
  local out = M.new(width, height)
  for y = 1, math.min(canvas.height, out.height) do
    for x = 1, math.min(canvas.width, out.width) do
      out.chars[y][x] = canvas.chars[y][x]
      out.colours[y][x] = canvas.colours[y][x]
    end
  end
  return out
end

-- Plain text export: the characters as drawn, one line per row.
function M.toText(canvas)
  local rows = {}
  for y = 1, canvas.height do
    local row = {}
    for x = 1, canvas.width do row[x] = canvas.chars[y][x] end
    rows[#rows + 1] = table.concat(row)
  end
  return table.concat(rows, "\n") .. "\n"
end

-- Lua export for other programs: each row keeps its characters and one
-- palette digit per cell.
function M.toLua(canvas, name)
  local out = {
    "-- A Slate painting exported from Paint.",
    "-- Draw a row with colours.rows[y]:sub(x, x), a palette index 1-16.",
    "return {",
    string.format("  name = %q,", tostring(name or "painting")),
    string.format("  width = %d, height = %d,", canvas.width, canvas.height),
    "  rows = {",
  }
  for y = 1, canvas.height do
    local text, colours = {}, {}
    for x = 1, canvas.width do
      text[x] = canvas.chars[y][x]
      local index = findPalette(canvas.colours[y][x])
      colours[x] = HEX:sub(index, index)
    end
    out[#out + 1] = string.format("    { text = %q, colours = %q },",
      table.concat(text), table.concat(colours))
  end
  out[#out + 1] = "  },"
  out[#out + 1] = "}"
  return table.concat(out, "\n") .. "\n"
end

local function hexDigit(index)
  return HEX:sub(index + 1, index + 1)
end

-- A painting is plain text, so the editor and the pool can carry it:
--
--   slate-paint 2
--   size 25 21
--   <one line per row: per cell, one colour hex digit and two hex digits of
--    the cell's character byte>
--
-- Version 1 used one hex digit for one of the sixteen brushes; those files
-- still open, but every save is version 2 so typed text keeps its letters.
function M.serialize(canvas)
  local out = {
    "slate-paint 2",
    string.format("size %d %d", canvas.width, canvas.height),
  }
  for y = 1, canvas.height do
    local row = {}
    for x = 1, canvas.width do
      local colourIndex = findPalette(canvas.colours[y][x])
      local byte = string.byte(canvas.chars[y][x]) or 32
      row[#row + 1] = hexDigit(colourIndex - 1)
      row[#row + 1] = string.format("%02x", byte)
    end
    out[#out + 1] = table.concat(row)
  end
  return table.concat(out, "\n") .. "\n"
end

function M.parse(text)
  if type(text) ~= "string" or text == "" then return nil, "the painting is empty" end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")

  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end

  local version = 2
  if lines[1] == "slate-paint 1" then
    version = 1
  elseif lines[1] ~= "slate-paint 2" then
    return nil, "this is not a Slate painting"
  end

  local width, height = tostring(lines[2] or ""):match("^size (%d+) (%d+)$")
  width, height = tonumber(width), tonumber(height)
  if not width or not height or width < 1 or height < 1
    or width > 200 or height > 200 then
    return nil, "the painting has no usable size"
  end
  if #lines - 2 < height then
    return nil, "the painting is shorter than its size says"
  end

  local perCell = version == 2 and 3 or 2
  local canvas = M.new(width, height)
  for y = 1, height do
    local row = lines[y + 2] or ""
    if #row < width * perCell then return nil, "row " .. y .. " is cut short" end
    for x = 1, width do
      local at = (x - 1) * perCell + 1
      local colourDigit = tonumber(row:sub(at, at), 16)
      if not colourDigit then return nil, "row " .. y .. " has a bad cell" end
      canvas.colours[y][x] = M.palette[colourDigit + 1].value
      if version == 2 then
        local byte = tonumber(row:sub(at + 1, at + 2), 16)
        if not byte then return nil, "row " .. y .. " has a bad cell" end
        canvas.chars[y][x] = string.char(byte)
      else
        local brushDigit = tonumber(row:sub(at + 1, at + 1), 16)
        if not brushDigit then return nil, "row " .. y .. " has a bad cell" end
        canvas.chars[y][x] = M.brushes[brushDigit + 1] or " "
      end
    end
  end
  return canvas
end

-- How big a sheet of paper is. A printer reports its own page; without one,
-- and with a printer too old to answer, 25x21 is the size Slate draws for.
function M.pageSize(printer)
  if printer then
    local ok, width, height = pcall(function() return printer.getPageSize() end)
    if ok and type(width) == "number" and type(height) == "number"
      and width >= 1 and height >= 1 then
      return math.floor(width), math.floor(height)
    end
  end
  return M.WIDTH, M.HEIGHT
end

-- Split a painting into pages of the paper's size. A 25x21 painting is one
-- page; anything larger is tiled, left to right and top to bottom.
function M.toPages(canvas, opts)
  opts = opts or {}
  local pageWidth = math.max(1, math.floor(tonumber(opts.pageWidth) or M.WIDTH))
  local pageHeight = math.max(1, math.floor(tonumber(opts.pageHeight) or M.HEIGHT))
  local columns = math.ceil(canvas.width / pageWidth)
  local rows = math.ceil(canvas.height / pageHeight)
  local pages = {}
  local number = 0

  for pageY = 1, rows do
    for pageX = 1, columns do
      number = number + 1
      local page = {
        rows = {}, number = number, total = columns * rows,
        pageWidth = pageWidth, pageHeight = pageHeight,
        column = pageX, row = pageY,
      }
      for row = 1, pageHeight do
        local y = (pageY - 1) * pageHeight + row
        local out = {}
        for column = 1, pageWidth do
          local x = (pageX - 1) * pageWidth + column
          local char, colour = M.get(canvas, x, y)
          if not char then char = " " end
          if opts.shaded then char = M.shade(colour) end
          out[#out + 1] = char
        end
        page.rows[row] = table.concat(out)
      end
      pages[#pages + 1] = page
    end
  end
  return pages
end

-- Split a painting into one pass per ink colour. Used for colour printing:
-- each pass prints only the cells of that colour, so the same sheet can be
-- put through the printer once per colour. Cells drawn as a space are left
-- out, otherwise the blank background would print as a solid colour.
--   opts.solid = true  print a full block for every cell of the colour
--   opts.solid = false print the characters as drawn
function M.colourPasses(canvas, opts)
  opts = opts or {}
  local used, counts = {}, {}
  for y = 1, canvas.height do
    for x = 1, canvas.width do
      local char, colour = M.get(canvas, x, y)
      if char and char ~= " " then
        used[colour] = true
        counts[colour] = (counts[colour] or 0) + 1
      end
    end
  end

  local passes = {}
  for _, entry in ipairs(M.palette) do
    if used[entry.value] then
      passes[#passes + 1] = {
        name = entry.name, colour = entry.value, light = entry.light,
        cells = counts[entry.value],
      }
    end
  end
  -- Light ink first, dark ink last: if two passes ever touch, the darker
  -- colour is the one printed on top.
  table.sort(passes, function(a, b)
    if a.light ~= b.light then return a.light > b.light end
    return a.name < b.name
  end)

  -- Printed pages are text, not screens: the full-block glyph is a terminal
  -- character and shows up as formatting junk on paper, so solid cells use a
  -- plain ASCII block instead.
  local function paperChar(char, solid)
    if solid then return "#" end
    local byte = char and char:byte(1)
    if not byte or byte < 32 or char == string.char(167) then return "#" end
    return char
  end

  for _, pass in ipairs(passes) do
    pass.rows = {}
    pass.runs = {}
    for y = 1, canvas.height do
      local row = {}
      for x = 1, canvas.width do
        local char, colour = M.get(canvas, x, y)
        local mine = char and char ~= " " and colour == pass.colour
        row[x] = mine and paperChar(char, opts.solid) or " "
      end
      pass.rows[y] = table.concat(row)

      -- Only the cells of this colour are written. Everything else is left
      -- alone: on a reprinted sheet those cells already hold earlier passes,
      -- and writing spaces over them was erasing every colour but the last.
      local x = 1
      while x <= canvas.width do
        local char, colour = M.get(canvas, x, y)
        if char and char ~= " " and colour == pass.colour then
          local start, run = x, {}
          while x <= canvas.width do
            local nextChar, nextColour = M.get(canvas, x, y)
            if not (nextChar and nextChar ~= " " and nextColour == pass.colour) then break end
            run[#run + 1] = paperChar(nextChar, opts.solid)
            x = x + 1
          end
          pass.runs[#pass.runs + 1] = { y = y, x = start, text = table.concat(run) }
        else
          x = x + 1
        end
      end
    end
  end
  return passes
end

-- Split a painting into printer sheets, and each sheet into colour passes.
-- A poster is printed one sheet at a time: every tile gets its own fresh
-- sheet, then that sheet goes through once per colour used on it. This is
-- what makes colour posters possible without passing one huge sheet through.
function M.colourPages(canvas, opts)
  opts = opts or {}
  local pageWidth = math.max(1, math.floor(tonumber(opts.pageWidth) or M.WIDTH))
  local pageHeight = math.max(1, math.floor(tonumber(opts.pageHeight) or M.HEIGHT))
  local columns = math.ceil(canvas.width / pageWidth)
  local rows = math.ceil(canvas.height / pageHeight)
  local pages = {}
  local number = 0

  for pageY = 1, rows do
    for pageX = 1, columns do
      number = number + 1
      local tile = M.new(pageWidth, pageHeight)
      local cells = 0
      for row = 1, pageHeight do
        for column = 1, pageWidth do
          local x = (pageX - 1) * pageWidth + column
          local y = (pageY - 1) * pageHeight + row
          local char, colour = M.get(canvas, x, y)
          if char then
            M.set(tile, column, row, char, colour)
            if char ~= " " then cells = cells + 1 end
          end
        end
      end
      pages[#pages + 1] = {
        number = number, total = columns * rows,
        column = pageX, row = pageY,
        width = pageWidth, height = pageHeight,
        cells = cells,
        passes = M.colourPasses(tile, { solid = opts.solid }),
      }
    end
  end
  return pages
end

-- Print one colour pass. Returns 1 when the page was printed, or 0 and why.
function M.printPass(printer, pass, opts)
  opts = opts or {}
  if not printer then return 0, "there is no printer" end
  if not pass or not pass.rows then return 0, "that colour pass is empty" end

  local function call(name, ...)
    local method = printer[name]
    if type(method) ~= "function" then return nil, "the printer does not support " .. name end
    local ok, value = pcall(method, ...)
    if not ok then return nil, tostring(value) end
    if value == nil then return true end
    return value
  end

  local started, startErr = call("newPage")
  if started == nil then return 0, startErr end
  if started == false then return 0, "out of paper or ink" end

  if opts.title and type(printer.setPageTitle) == "function" then
    pcall(printer.setPageTitle, opts.title)
  end
  if pass.runs then
    for _, run in ipairs(pass.runs) do
      local moved, moveErr = call("setCursorPos", run.x, run.y)
      if not moved then return 0, moveErr end
      local wrote, writeErr = call("write", run.text)
      if not wrote then return 0, writeErr end
    end
  else
    for row = 1, #pass.rows do
      local moved, moveErr = call("setCursorPos", 1, row)
      if not moved then return 0, moveErr end
      local wrote, writeErr = call("write", pass.rows[row])
      if not wrote then return 0, writeErr end
    end
  end
  local ended, endErr = call("endPage")
  if not ended then return 0, endErr end
  return 1
end

-- Print the painting on `printer`. Returns the number of pages printed and,
-- when something stopped it, a reason such as "out of paper or ink".
function M.print(printer, canvas, opts)
  opts = opts or {}
  if not printer then return 0, "there is no printer" end

  local pageWidth, pageHeight = opts.pageWidth, opts.pageHeight
  if not pageWidth or not pageHeight then
    pageWidth, pageHeight = M.pageSize(printer)
  end

  local pages = M.toPages(canvas, {
    shaded = opts.shaded, pageWidth = pageWidth, pageHeight = pageHeight,
  })

  local function call(name, ...)
    local method = printer[name]
    if type(method) ~= "function" then
      return nil, "the printer does not support " .. name
    end
    local ok, value = pcall(method, ...)
    if not ok then return nil, tostring(value) end
    if value == nil then return true end
    return value
  end

  local printed = 0
  for _, page in ipairs(pages) do
    local started, newErr = call("newPage")
    if started == nil then return printed, newErr end
    if started == false then return printed, "out of paper or ink" end

    local title = opts.title
    if title and opts.numberPages and #pages > 1 then
      title = title .. string.format("  %d/%d", page.number, page.total)
    end
    if title and type(printer.setPageTitle) == "function" then
      pcall(printer.setPageTitle, title)
    end
    for row = 1, #page.rows do
      local moved, moveErr = call("setCursorPos", 1, row)
      if not moved then return printed, moveErr end
      local wrote, writeErr = call("write", page.rows[row])
      if not wrote then return printed, writeErr end
    end
    local ended, endErr = call("endPage")
    if not ended then return printed, endErr end
    printed = printed + 1
  end
  return printed
end

return M
