-- slate/lib/screen.lua : an in-memory terminal.
-- GUI windows render into one of these, then the window manager copies the
-- buffer onto the real screen each frame.
local screen = {}

local Screen = {}
Screen.__index = Screen

local function blankRow(width, fg, bg)
  local text, colours, backgrounds = {}, {}, {}
  for x = 1, width do
    text[x] = " "
    colours[x] = fg
    backgrounds[x] = bg
  end
  return { text = text, fg = colours, bg = backgrounds }
end

function screen.new(width, height)
  width = math.max(1, math.floor(width or 1))
  height = math.max(1, math.floor(height or 1))
  local self = setmetatable({
    width = width,
    height = height,
    x = 1,
    y = 1,
    fgColor = (colors and colors.white) or 1,
    bgColor = (colors and colors.black) or 32768,
    text = {},
    fg = {},
    bg = {},
  }, Screen)
  for y = 1, height do
    local row = blankRow(width, self.fgColor, self.bgColor)
    self.text[y], self.fg[y], self.bg[y] = row.text, row.fg, row.bg
  end
  return self
end

function Screen:getSize()
  return self.width, self.height
end

function Screen:setTextColor(colour)
  self.fgColor = colour
end

function Screen:getTextColor()
  return self.fgColor
end

function Screen:setBackgroundColor(colour)
  self.bgColor = colour
end

function Screen:getBackgroundColor()
  return self.bgColor
end

function Screen:isColor()
  return true
end

function Screen:setCursorBlink()
end

function Screen:setCursorPos(x, y)
  self.x = math.max(1, math.min(math.floor(x or 1), self.width))
  self.y = math.max(1, math.min(math.floor(y or 1), self.height))
end

function Screen:getCursorPos()
  return self.x, self.y
end

function Screen:cell(x, y)
  if x < 1 or y < 1 or x > self.width or y > self.height then
    return " ", (colors and colors.white) or 1, (colors and colors.black) or 32768
  end
  return self.text[y][x], self.fg[y][x], self.bg[y][x]
end

function Screen:setCell(x, y, text, fg, bg)
  if x < 1 or y < 1 or x > self.width or y > self.height then return end
  self.text[y][x] = text or " "
  self.fg[y][x] = fg or self.fgColor
  self.bg[y][x] = bg or self.bgColor
end

function Screen:clear()
  for y = 1, self.height do
    for x = 1, self.width do
      self.text[y][x] = " "
      self.fg[y][x] = self.fgColor
      self.bg[y][x] = self.bgColor
    end
  end
  self.x, self.y = 1, 1
end

function Screen:clearLine()
  for x = 1, self.width do
    self.text[self.y][x] = " "
    self.fg[self.y][x] = self.fgColor
    self.bg[self.y][x] = self.bgColor
  end
end

function Screen:scroll(count)
  count = math.max(1, math.floor(count or 1))
  for y = 1, self.height - count do
    self.text[y] = self.text[y + count]
    self.fg[y] = self.fg[y + count]
    self.bg[y] = self.bg[y + count]
  end
  for y = self.height - count + 1, self.height do
    local row = blankRow(self.width, self.fgColor, self.bgColor)
    self.text[y], self.fg[y], self.bg[y] = row.text, row.fg, row.bg
  end
end

function Screen:write(value)
  local text = tostring(value or "")
  for index = 1, #text do
    local char = text:sub(index, index)
    if char == "\n" then
      self.x = 1
      self.y = self.y + 1
      if self.y > self.height then
        self:scroll(1)
        self.y = self.height
      end
    else
      if self.x > self.width then
        self.x = 1
        self.y = self.y + 1
        if self.y > self.height then
          self:scroll(1)
          self.y = self.height
        end
      end
      self.text[self.y][self.x] = char
      self.fg[self.y][self.x] = self.fgColor
      self.bg[self.y][self.x] = self.bgColor
      self.x = self.x + 1
    end
  end
end

function Screen:getLine(y)
  local row = self.text[y]
  if not row then return "" end
  return table.concat(row)
end

function Screen:resize(width, height)
  width = math.max(1, math.floor(width or self.width))
  height = math.max(1, math.floor(height or self.height))
  local replacement = screen.new(width, height)
  replacement.fgColor = self.fgColor
  replacement.bgColor = self.bgColor
  for y = 1, math.min(height, self.height) do
    for x = 1, math.min(width, self.width) do
      replacement.text[y][x] = self.text[y][x]
      replacement.fg[y][x] = self.fg[y][x]
      replacement.bg[y][x] = self.bg[y][x]
    end
  end
  self.width, self.height = width, height
  self.text, self.fg, self.bg = replacement.text, replacement.fg, replacement.bg
  self.x = math.min(self.x, width)
  self.y = math.min(self.y, height)
  return self
end

return screen
