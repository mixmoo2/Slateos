-- slate/apps/calc.lua : the Slate calculator.
--
-- Works in base 10, 16, 2 and 64, so the same number can be read as a
-- redstone value, a hex address or a count of stacks. Below the display it
-- turns the number into stacks, shulker boxes and double chests, and P draws
-- a block circle for building.
local M = {
  name = "Calculator",
  description = "bases, stacks and circles",
  guiWidth = 52,
  guiHeight = 19,
}

local BASES = {
  { name = "DEC", value = 10 },
  { name = "HEX", value = 16 },
  { name = "BIN", value = 2 },
  { name = "B64", value = 64 },
}

local PAD = {
  { "7", "digit" }, { "8", "digit" }, { "9", "digit" }, { "/", "op" }, { "C", "clear" },
  { "4", "digit" }, { "5", "digit" }, { "6", "digit" }, { "*", "op" }, { "B", "base" },
  { "1", "digit" }, { "2", "digit" }, { "3", "digit" }, { "-", "op" }, { "P", "plot" },
  { "0", "digit" }, { "<", "back" }, { "=", "equals" }, { "+", "op" }, { "Q", "quit" },
}

function M.run(ctx)
  local ui = ctx.ui
  local bases = dofile(ctx.root .. "/lib/bases.lua")
  local circle = dofile(ctx.root .. "/lib/circle.lua")

  local baseIndex = 1
  local entry = "0"
  local accumulator = 0
  local pending = nil
  local fresh = true
  local notice = nil
  local buttonRects = {}

  local function currentBase() return BASES[baseIndex] end

  local function value()
    local number = bases.decode(entry, currentBase().value)
    if number == nil then number = 0 end
    return number
  end

  local function show(number)
    entry = bases.encode(number, currentBase().value)
    fresh = true
  end

  local function apply(left, right, op)
    if op == "+" then return left + right end
    if op == "-" then return left - right end
    if op == "*" then return left * right end
    if op == "/" then
      if right == 0 then return nil end
      return math.floor(left / right)
    end
    if op == "%" then
      if right == 0 then return nil end
      return left % right
    end
    return right
  end

  local function typeDigit(char)
    local base = currentBase().value
    local digit = char
    if base <= 16 then digit = digit:upper() end
    local index = bases.DIGITS:find(digit, 1, true)
    if not index or index - 1 >= base then return end

    notice = nil
    if fresh then
      entry = digit
      fresh = false
    else
      entry = entry .. digit
      if #entry > 20 then entry = entry:sub(#entry - 19) end
    end
  end

  local function clear()
    entry = "0"
    accumulator = 0
    pending = nil
    fresh = true
    notice = nil
  end

  local function backspace()
    notice = nil
    if fresh then
      entry = "0"
      return
    end
    entry = entry:sub(1, #entry - 1)
    if entry == "" or entry == "-" then
      entry = "0"
      fresh = true
    end
  end

  local function operate(op)
    if pending and not fresh then
      local result = apply(accumulator, value(), pending)
      if result == nil then
        notice = "cannot divide by zero"
        pending = nil
        return
      end
      accumulator = result
    else
      accumulator = value()
    end
    pending = op
    show(accumulator)
    notice = nil
  end

  local function equals()
    if not pending then
      show(value())
      return
    end
    local result = apply(accumulator, value(), pending)
    pending = nil
    if result == nil then
      notice = "cannot divide by zero"
      fresh = true
      return
    end
    show(result)
    notice = nil
  end

  local function cycleBase()
    local number = value()
    baseIndex = (baseIndex % #BASES) + 1
    show(number)
    notice = "base " .. currentBase().name
  end

  -- A circle is a picture, not prose: it is drawn row by row at its true
  -- width. The old version went through the text pager, which re-wrapped the
  -- rows and turned the plot into a mess.
  local function circleView(start)
    local diameter = math.max(1, math.min(64, math.floor(tonumber(start) or 15)))

    while true do
      local width, height = term.getSize()
      local rows, stats = circle.plot(diameter)

      ui.clear(colors.black)
      ui.header("Circle " .. diameter,
        "left/right size   up/down by 2   enter type a size   esc back")

      local top = 3
      local room = math.max(1, height - top)
      local first = 1
      if #rows > room then first = math.floor((#rows - room) / 2) + 1 end
      local pad = math.max(0, math.floor((width - #rows[1]) / 2))

      for offset = 0, math.min(#rows, room) - 1 do
        local row = rows[first + offset] or ""
        if #row > width then row = row:sub(1, width) end
        ui.text(1, top + offset, string.rep(" ", pad) .. row, colors.white, colors.black)
      end

      local footer = string.format("%d across, %d outline, %d filled",
        stats.diameter, stats.edge, stats.filled)
      if #rows > room or #rows[1] > width then
        footer = footer .. "   (maximise for all of it)"
      end
      ui.footer(footer .. "   esc back")

      local event, a = os.pullEvent()
      if event == "terminate" then return end
      if event == "key" then
        if a == ui.keys.escape or a == ui.keys.q then
          return
        elseif a == ui.keys.left then
          diameter = math.max(1, diameter - 1)
        elseif a == ui.keys.right then
          diameter = math.min(64, diameter + 1)
        elseif a == ui.keys.up then
          diameter = math.min(64, diameter + 2)
        elseif a == ui.keys.down then
          diameter = math.max(1, diameter - 2)
        elseif a == ui.keys.enter then
          local answer = ui.prompt("Circle diameter in blocks (" .. diameter .. ")")
          local typed = tonumber(answer or "")
          if typed then
            diameter = math.max(1, math.min(64, math.floor(typed)))
          end
        end
      end
    end
  end

  local function plot()
    -- The number on the display is a starting size only when it is a sensible
    -- one; a huge result must not make a 64-block monster by surprise.
    local start = value()
    if start < 3 or start > 64 then start = 15 end
    circleView(start)
  end

  local function press(button)
    local action = button[2]
    local label = button[1]
    if action == "digit" then
      typeDigit(label)
    elseif action == "op" then
      operate(label)
    elseif action == "clear" then
      clear()
    elseif action == "base" then
      cycleBase()
    elseif action == "plot" then
      plot()
    elseif action == "back" then
      backspace()
    elseif action == "equals" then
      equals()
    elseif action == "quit" then
      return "quit"
    end
    return nil
  end

  local function draw()
    local width, height = term.getSize()
    local base = currentBase()
    local number = value()

    ui.clear(colors.black)
    ui.header("Calculator", "F2 changes base   F3 plots a circle   Esc quits")

    local shown = entry .. (pending and (" " .. pending) or "")
    if #shown > width - 6 then shown = shown:sub(#shown - (width - 7)) end
    ui.fill(1, 3, width - 5, " " .. shown, colors.white, colors.black)
    ui.fill(width - 4, 3, 4, base.name, colors.yellow, colors.black)

    ui.text(1, 4, string.format(" = %d", number), colors.lightGray, colors.black)

    local stacks = bases.stacks(number)
    ui.text(1, 5, string.format(" %d stacks + %d    %d shulker boxes + %d stacks",
      stacks.stacks, stacks.leftover, stacks.boxes, stacks.boxStacks),
      colors.lightGray, colors.black)
    ui.text(1, 6, string.format(" %d double chests + %d stacks    signal %d (0-15)",
      stacks.chests, stacks.chestStacks, bases.signal(number)),
      colors.lightGray, colors.black)

    buttonRects = {}
    local startY = 8
    local cellWidth = math.max(6, math.floor((width - 1) / 5))
    for index, button in ipairs(PAD) do
      local column = (index - 1) % 5
      local row = math.floor((index - 1) / 5)
      local x = 1 + column * (cellWidth + 1)
      local y = startY + row * 2
      if y <= height - 1 then
        local label = "[ " .. button[1] .. " ]"
        local colour = (button[2] == "op" or button[2] == "equals")
          and colors.yellow or colors.white
        ui.fill(x, y, math.min(cellWidth, #label), label, colour, colors.black)
        buttonRects[#buttonRects + 1] = {
          x1 = x, x2 = x + cellWidth - 1, y = y, button = button,
        }
      end
    end

    if notice then
      ui.fill(1, height - 2, width, " " .. notice, colors.black, colors.gray)
    end
    ui.footer("click the keys or type   F2 base   F3 circle   Esc quit")
  end

  while true do
    draw()
    local event, a, b, c = os.pullEvent()
    if event == "terminate" then return end

    if event == "mouse_click" and a == 1 then
      for _, rect in ipairs(buttonRects) do
        if b >= rect.x1 and b <= rect.x2 and c == rect.y then
          if press(rect.button) == "quit" then return end
        end
      end
    elseif event == "char" then
      if a == "+" or a == "-" or a == "*" or a == "/" or a == "%" then
        operate(a)
      elseif a == "=" then
        equals()
      else
        typeDigit(a)
      end
    elseif event == "key" then
      -- Letters are digits in hex and base 64, so the shortcuts use F2 and F3
      -- instead of B and P. Escape leaves from every base.
      if a == ui.keys.enter then
        equals()
      elseif a == ui.keys.backspace then
        backspace()
      elseif a == ui.keys.f2 then
        cycleBase()
      elseif a == ui.keys.f3 then
        plot()
      elseif a == ui.keys.escape then
        return
      end
    end
  end
end

return M
