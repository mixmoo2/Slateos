-- slate/lib/ui.lua : shared terminal drawing helpers for the Slate OS apps.
local ui = {}

local C = colors or {}
ui.colors = C

ui.keys = {
  escape = (keys and keys.escape) or 1,
  backspace = (keys and keys.backspace) or 14,
  enter = (keys and keys.enter) or 28,
  tab = (keys and keys.tab) or 15,
  e = (keys and keys.e) or 18,
  d = (keys and keys.d) or 32,
  r = (keys and keys.r) or 19,
  x = (keys and keys.x) or 45,
  c = (keys and keys.c) or 46,
  m = (keys and keys.m) or 50,
  k = (keys and keys.k) or 37,
  p = (keys and keys.p) or 25,
  h = (keys and keys.h) or 35,
  f1 = (keys and keys.f1) or 282,
  f2 = (keys and keys.f2) or 283,
  f3 = (keys and keys.f3) or 284,
  f4 = (keys and keys.f4) or 285,
  f5 = (keys and keys.f5) or 286,
  f6 = (keys and keys.f6) or 287,
  f7 = (keys and keys.f7) or 288,
  f8 = (keys and keys.f8) or 289,
  left = (keys and keys.left) or 261,
  right = (keys and keys.right) or 262,
  home = (keys and keys.home) or 268,
  ["end"] = (keys and keys["end"]) or 269,
  delete = (keys and keys.delete) or 211,
  f9 = (keys and keys.f9) or 290,
  f10 = (keys and keys.f10) or 291,
  f11 = (keys and keys.f11) or 292,
  f12 = (keys and keys.f12) or 293,
  up = (keys and keys.up) or 256,
  down = (keys and keys.down) or 264,
  pageUp = (keys and keys.pageUp) or 280,
  pageDown = (keys and keys.pageDown) or 281,
  q = (keys and keys.q) or 16,
  w = (keys and keys.w) or 17,
  s = (keys and keys.s) or 31,
  a = (keys and keys.a) or 30,
  b = (keys and keys.b) or 48,
  f = (keys and keys.f) or 33,
  l = (keys and keys.l) or 38,
  v = (keys and keys.v) or 47,
  y = (keys and keys.y) or 21,
  n = (keys and keys.n) or 49,
  slash = (keys and keys.slash) or 53,
  t = (keys and keys.t) or 20,
  u = (keys and keys.u) or 22,
  o = (keys and keys.o) or 24,
  g = (keys and keys.g) or 34,
  space = (keys and keys.space) or 57,
}

-- Wait for a key press, treating a mouse wheel notch as up/down so every
-- full screen text view scrolls from the wheel too. Returns the key and how
-- many lines one notch should move (pages of text use more than a list).
function ui.pullKey(step)
  step = math.max(1, tonumber(step) or 1)
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then return nil, 1 end
    if event == "key" then return value, 1 end
    if event == "mouse_scroll" and value ~= nil and value ~= 0 then
      return (value == 1) and ui.keys.up or ui.keys.down, step
    end
  end
end

-- True while apps draw inside a desktop window: the window's own title bar
-- already shows the program name, so ui.header does not draw a second one.
ui.inWindow = false

-- Where each menu was left, keyed by its title, so choosing something and
-- coming back does not jump to the top of the list again.
ui.menuMemory = {}

function ui.clear(background)
  term.setBackgroundColor(background or C.black or 1)
  if term.setTextColor then term.setTextColor(C.white or 1) end
  term.clear()
  term.setCursorPos(1, 1)
end

function ui.text(x, y, value, foreground, background)
  term.setCursorPos(x, y)
  if foreground then term.setTextColor(foreground) end
  if background then term.setBackgroundColor(background) end
  term.write(tostring(value or ""))
end

function ui.fill(x, y, width, value, foreground, background)
  local text = tostring(value or "")
  if #text > width then text = text:sub(1, width) end
  ui.text(x, y, text .. string.rep(" ", math.max(0, width - #text)), foreground, background)
end

function ui.bar(y, value, foreground, background)
  local width = term.getSize()
  ui.fill(1, y, width, value, foreground, background)
end

function ui.footer(value)
  local width, height = term.getSize()
  ui.fill(1, height, width, value, C.lightGray or C.white, C.gray or C.black)
end

function ui.header(title, subtitle)
  ui.clear(C.black)
  -- In a window the title bar already shows the program name; drawing it again
  -- here would show the name twice in two different colours.
  if not ui.inWindow then
    ui.bar(1, " " .. tostring(title or ""), C.white, C.blue)
  end
  if subtitle then ui.bar(2, " " .. tostring(subtitle), C.lightGray, C.gray) end
end

-- Break text into lines no wider than `width`, preferring spaces.
function ui.wrap(text, width)
  width = math.max(1, tonumber(width) or 25)
  local lines = {}
  local function addLine(line)
    line = line:gsub("%s+$", "")
    if line == "" then
      lines[#lines + 1] = ""
      return
    end
    while #line > width do
      local candidate = line:sub(1, width)
      local split = candidate:match("^(.*)%s")
      if split and #split > 0 then candidate = split end
      lines[#lines + 1] = candidate
      line = line:sub(#candidate + 1):gsub("^%s+", "")
    end
    lines[#lines + 1] = line
  end
  for raw in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
    addLine(raw)
  end
  return lines
end

function ui.message(lines, title)
  local entries = {}
  for _, line in ipairs(lines or {}) do
    entries[#entries + 1] = { text = tostring(line), tone = "plain" }
  end
  ui.report(title or "Slate OS", entries, "up/down scroll   enter to continue")
end

-- A scrollable page of coloured lines. `entries` is a list of tables with
-- { text = "...", tone = "bad" | "good" | "header" | "muted" | "plain" }.
function ui.report(title, entries, footer)
  local top = 1
  while true do
    local width, height = term.getSize()
    local rows = math.max(1, height - 2)

    local display = {}
    for _, entry in ipairs(entries or {}) do
      for _, piece in ipairs(ui.wrap(entry.text or "", math.max(10, width - 2))) do
        display[#display + 1] = { text = piece, tone = entry.tone }
      end
    end

    local maxTop = math.max(1, #display - rows + 1)
    if top > maxTop then top = maxTop end
    if top < 1 then top = 1 end

    ui.clear(C.black)
    if not ui.inWindow then
      ui.bar(1, " " .. tostring(title or ""), C.white, C.blue)
    end
    for offset = 0, rows - 1 do
      local item = display[top + offset]
      local text = item and item.text or ""
      local tone = item and item.tone or nil
      local foreground = C.white
      if tone == "bad" then
        foreground = C.red
      elseif tone == "good" then
        foreground = C.yellow
      elseif tone == "header" then
        foreground = C.lightBlue
      elseif tone == "muted" then
        foreground = C.gray
      end
      ui.fill(1, 2 + offset, width, " " .. text, foreground, C.black)
    end
    ui.footer((footer or "up/down scroll   enter to continue")
      .. string.format("   %d-%d/%d", top, math.min(#display, top + rows - 1), #display))

    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "mouse_click" then
      -- A left click means "yes, carry on", like Enter.
      if value == 1 then return end
    elseif event == "mouse_scroll" then
      top = top + (value == 1 and -3 or 3)
    elseif event == "key" then
      local key = value
      if key == ui.keys.enter then
        return
      elseif key == ui.keys.up or key == ui.keys.w then
        top = top - 3
      elseif key == ui.keys.down or key == ui.keys.s then
        top = top + 3
      elseif key == ui.keys.pageUp then
        top = top - rows
      elseif key == ui.keys.pageDown then
        top = top + rows
      elseif key == ui.keys.q or key == ui.keys.escape then
        return
      end
    end
  end
end

function ui.confirm(question)
  local width, height = term.getSize()
  local lines = ui.wrap(tostring(question), math.max(10, width - 1))
  while #lines > height - 1 do table.remove(lines, 1) end
  local first = math.max(1, height - #lines)
  for index, line in ipairs(lines) do
    ui.fill(1, first + index - 1, width, " " .. line, C.yellow, C.gray)
  end

  -- Clickable answers, so a mouse-only user can format a disk too.
  local yes, no = "  yes  ", "  no  "
  local total = #yes + 2 + #no
  local x = math.max(1, width - total + 1)
  local y = height
  ui.fill(x, y, #yes, yes, C.black, C.lime)
  ui.fill(x + #yes + 2, y, #no, no, C.white, C.red)

  while true do
    local event, a, b, c = os.pullEvent()
    if event == "terminate" then return false end
    if event == "key" then
      if a == ui.keys.y then return true end
      if a == ui.keys.n or a == ui.keys.escape then return false end
    elseif event == "mouse_click" and a == 1 and c == y then
      if b >= x and b <= x + #yes - 1 then return true end
      if b >= x + #yes + 2 and b <= x + #yes + 2 + #no - 1 then return false end
    end
  end
end

function ui.prompt(label, initial, allowEmpty)
  local width, height = term.getSize()
  label = tostring(label or "")
  local text = tostring(initial or "")
  local function visible()
    if #text <= width - 2 then return text end
    return text:sub(#text - (width - 3))
  end
  local function draw()
    ui.fill(1, height - 1, width, " " .. label:sub(1, width - 2), C.lightGray, C.gray)
    ui.fill(1, height, width, " " .. visible(), C.white, C.black)
    term.setCursorPos(math.min(width, #visible() + 2), height)
  end
  draw()
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then return nil end
    if event == "char" then
      text = text .. value
      draw()
    elseif event == "key" then
      if value == ui.keys.enter then
        if text ~= "" or allowEmpty then return text end
      elseif value == ui.keys.backspace then
        text = text:sub(1, math.max(0, #text - 1))
        draw()
      elseif value == ui.keys.escape then
        return nil
      end
    end
  end
end

-- Masked text entry for passwords. Returns "" for an empty password, or nil
-- when the player presses escape.
function ui.password(label)
  local width, height = term.getSize()
  label = tostring(label or "")
  local text = ""
  local function draw()
    local mask = string.rep("*", #text)
    if #mask > width - 2 then mask = mask:sub(#mask - (width - 3)) end
    ui.fill(1, height - 1, width, " " .. label:sub(1, width - 2), C.lightGray, C.gray)
    ui.fill(1, height, width, " " .. mask, C.white, C.black)
    term.setCursorPos(math.min(width, #mask + 2), height)
  end
  draw()
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then return nil end
    if event == "char" then
      text = text .. value
      draw()
    elseif event == "key" then
      if value == ui.keys.enter then
        return text
      elseif value == ui.keys.backspace then
        text = text:sub(1, math.max(0, #text - 1))
        draw()
      elseif value == ui.keys.escape then
        return nil
      end
    end
  end
end

function ui.pager(title, text)
  local width, height = term.getSize()
  local lines = ui.wrap(text, math.max(10, width - 1))
  local pageSize = math.max(1, height - 3)
  local top = 1

  while true do
    local maxTop = math.max(1, #lines - pageSize + 1)
    if top > maxTop then top = maxTop end
    if top < 1 then top = 1 end

    ui.header(title or "viewer",
      string.format("lines %d-%d of %d", top, math.min(#lines, top + pageSize - 1), #lines))
    for offset = 0, pageSize - 1 do
      local line = lines[top + offset]
      if line then ui.text(1, 3 + offset, line, C.white, C.black) end
    end
    ui.footer("up/down  pgup/pgdn   q back")

    local event, a, b, c = os.pullEvent()
    if event == "terminate" then return end
    if event == "mouse_scroll" then
      top = top + (a == 1 and -3 or 3)
    elseif event == "mouse_click" then
      -- Below the middle pages on, above it pages back.
      if a == 1 then
        local middle = math.floor(height / 2)
        top = top + ((c >= middle) and pageSize or -pageSize)
      end
    elseif event == "key" then
      local key = a
      if key == ui.keys.q or key == ui.keys.escape then
        return
      elseif key == ui.keys.down or key == ui.keys.s then
        top = top + 3
      elseif key == ui.keys.up or key == ui.keys.w then
        top = top - 3
      elseif key == ui.keys.pageDown then
        top = top + pageSize
      elseif key == ui.keys.pageUp then
        top = top - pageSize
      end
    end
  end
end

function ui.menu(title, items, footer)
  items = items or {}
  if #items == 0 then
    ui.message({ "Nothing to choose from." }, title)
    return nil
  end

  -- Remember the row this menu was left on, so a program that opens its menu
  -- again (Settings, Accounts, Disks...) starts where you were.
  local selected = ui.menuMemory[title] or 1
  if selected < 1 or selected > #items then selected = 1 end

  while true do
    local width, height = term.getSize()
    local rows = math.max(1, height - 3)
    local top = 1
    if selected > rows then top = selected - rows + 1 end
    ui.menuMemory[title] = selected

    ui.header(title, footer or "up/down  enter  q back")
    for offset = 0, rows - 1 do
      local index = top + offset
      local item = items[index]
      if item then
        local active = index == selected
        ui.fill(1, 3 + offset, width, (active and " > " or "   ") .. tostring(item),
          active and (C.yellow or C.white) or (C.white or C.black),
          active and (C.gray or C.black) or (C.black or C.white))
      end
    end
    ui.footer((footer or "up/down  enter  q back") .. "   " .. selected .. "/" .. #items)

    local event, a, b, c = os.pullEvent()
    if event == "terminate" then return nil end
    if event == "mouse_scroll" then
      if a == 1 then
        selected = ((selected - 2) % #items) + 1
      elseif a == -1 then
        selected = (selected % #items) + 1
      end
    elseif event == "mouse_click" then
      if a == 1 then
        local index = top + (c - 3)
        if c >= 3 and c <= 2 + rows and items[index] then
          ui.menuMemory[title] = index
          return index
        end
      end
    elseif event == "key" then
      local key = a
      if key == ui.keys.up or key == ui.keys.w then
        selected = ((selected - 2) % #items) + 1
      elseif key == ui.keys.down or key == ui.keys.s then
        selected = (selected % #items) + 1
      elseif key == ui.keys.enter then
        ui.menuMemory[title] = selected
        return selected
      elseif key == ui.keys.q or key == ui.keys.escape then
        return nil
      end
    end
  end
end

-- Show a painting (the canvas table from lib/paint.lua) full screen, scaled
-- down to fit. Used for paintings in mail, the board and the Webviewer.
function ui.painting(canvas, title, footerText)
  if not canvas or not canvas.chars then return end
  local width, height = term.getSize()
  if height < 6 then return end
  local areaHeight = height - 3
  local scale = math.min((width - 2) / canvas.width, areaHeight / canvas.height, 1)
  local shownWidth = math.max(1, math.floor(canvas.width * scale))
  local shownHeight = math.max(1, math.floor(canvas.height * scale))
  local left = math.floor((width - shownWidth) / 2) + 1
  local top = 2 + math.floor((areaHeight - shownHeight) / 2)

  ui.clear(C.black or 1)
  ui.bar(1, " " .. tostring(title or "painting"), C.white or 1, C.blue or 2048)
  for row = 1, shownHeight do
    local sourceY = math.min(canvas.height, math.floor((row - 1) / scale) + 1)
    for column = 1, shownWidth do
      local sourceX = math.min(canvas.width, math.floor((column - 1) / scale) + 1)
      local char = canvas.chars[sourceY] and canvas.chars[sourceY][sourceX] or " "
      local colour = canvas.colours[sourceY] and canvas.colours[sourceY][sourceX]
      term.setCursorPos(left + column - 1, top + row - 1)
      term.setTextColor(colour or C.white or 1)
      term.setBackgroundColor(C.black or 1)
      term.write(char)
    end
  end
  ui.footer(footerText or "q back")
  while true do
    local event, a = os.pullEvent()
    if event == "terminate" then return end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape or a == ui.keys.enter or a == ui.keys.space then
        return
      end
    elseif event == "mouse_click" then
      return
    end
  end
end

return ui
