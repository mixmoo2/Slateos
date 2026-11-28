-- Roulette : a European wheel for one computer player or a 1-4 seat touch table.
local M = {
  name = "Roulette",
  description = "spin the wheel with one player or a 1-4 seat touch table",
  guiWidth = 52,
  guiHeight = 19,
}

local C = colors or {}
local surfaceSizes = {}
local WHEEL = {
  0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10,
  5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26,
}
local RED = {
  [1] = true, [3] = true, [5] = true, [7] = true, [9] = true,
  [12] = true, [14] = true, [16] = true, [18] = true, [19] = true,
  [21] = true, [23] = true, [25] = true, [27] = true, [30] = true,
  [32] = true, [34] = true, [36] = true,
}
local BETS = {
  { key = "red", label = "RED" },
  { key = "black", label = "BLK" },
  { key = "odd", label = "ODD" },
  { key = "even", label = "EVN" },
  { key = "low", label = "LOW" },
  { key = "high", label = "HI" },
}
local BET_NAMES = {}
for _, bet in ipairs(BETS) do BET_NAMES[bet.key] = bet.label end
local STAKE = 10
local START_BANK = 100
local DIRECTIONS = { "N", "E", "S", "W" }

local function colour(number)
  if number == 0 then return "GREEN" end
  if RED[number] then return "RED" end
  return "BLACK"
end

local function betWins(number, bet)
  if number == 0 then return false end
  if bet == "red" then return colour(number) == "RED" end
  if bet == "black" then return colour(number) == "BLACK" end
  if bet == "odd" then return number % 2 == 1 end
  if bet == "even" then return number % 2 == 0 end
  if bet == "low" then return number >= 1 and number <= 18 end
  if bet == "high" then return number >= 19 and number <= 36 end
  return false
end

local function indexOf(number)
  for index, value in ipairs(WHEEL) do
    if value == number then return index end
  end
  return 1
end

local function advanceBet(game, from)
  for index = from or 1, #game.players do
    local player = game.players[index]
    if not player.out and not player.bet then
      game.current = index
      game.message = player.name .. ": pick a bet"
      return
    end
  end
  game.current = nil
  if game.phase == "bet" then M.spin(game) end
end

local function startBetting(game)
  game.round = game.round + 1
  game.phase = "bet"
  game.current = nil
  game.resultNumber = nil
  game.spinNumber = nil
  game.spinTimer = nil
  game.message = "Place your bets"
  local someone = false
  for _, player in ipairs(game.players) do
    player.bet = nil
    player.result = nil
    player.out = player.bankroll < STAKE
    if not player.out then someone = true end
  end
  if not someone then
    game.phase = "empty"
    game.message = "Everyone is out - buy in for a new game"
    return
  end
  advanceBet(game, 1)
end

function M.newGame(count)
  count = math.max(1, math.min(4, tonumber(count) or 1))
  math.randomseed((os.time() or 0) + math.floor((os.clock() or 0) * 1000))
  local game = {
    players = {},
    phase = "bet",
    round = 0,
    current = nil,
    resultNumber = nil,
    spinNumber = nil,
    spinFrame = 0,
    spinIndex = 1,
    message = "",
  }
  for index = 1, count do
    game.players[index] = {
      name = index == 1 and "YOU" or ("P" .. index),
      bankroll = START_BANK,
      wins = 0,
      losses = 0,
      bet = nil,
      result = nil,
      out = false,
    }
  end
  startBetting(game)
  return game
end

function M.spin(game)
  if game.phase ~= "bet" then return end
  game.phase = "spin"
  game.resultNumber = math.random(0, 36)
  game.spinIndex = math.random(#WHEEL)
  game.spinNumber = WHEEL[game.spinIndex]
  game.spinFrame = 0
  game.message = "Wheel spinning..."
end

function M.spinTick(game)
  if game.phase ~= "spin" then return end
  game.spinFrame = game.spinFrame + 1
  if game.spinFrame >= 24 then
    game.spinNumber = game.resultNumber
    game.spinIndex = indexOf(game.resultNumber)
    game.phase = "result"
    local line = {}
    for _, player in ipairs(game.players) do
      if player.bet then
        if betWins(game.resultNumber, player.bet) then
          player.bankroll = player.bankroll + STAKE * 2
          player.result = "WIN"
          player.wins = player.wins + 1
          line[#line + 1] = player.name .. " wins"
        else
          player.result = "LOSS"
          player.losses = player.losses + 1
          line[#line + 1] = player.name .. " loses"
        end
      end
    end
    game.message = tostring(game.resultNumber) .. " " .. colour(game.resultNumber)
      .. " - " .. table.concat(line, "  ")
  else
    game.spinIndex = (game.spinIndex % #WHEEL) + 1
    game.spinNumber = WHEEL[game.spinIndex]
    game.message = "Wheel spinning..."
  end
end

function M.placeBet(game, bet)
  if game.phase ~= "bet" or not game.current then return end
  if not BET_NAMES[bet] then return end
  local index = game.current
  local player = game.players[index]
  if player.out or player.bankroll < STAKE then return end
  player.bankroll = player.bankroll - STAKE
  player.bet = bet
  game.message = player.name .. " bets " .. tostring(STAKE) .. " diamonds on " .. BET_NAMES[bet]
  advanceBet(game, index + 1)
end

function M.nextRound(game)
  if game.phase ~= "result" and game.phase ~= "empty" then return end
  local someone = false
  for _, player in ipairs(game.players) do
    if player.bankroll >= STAKE then someone = true end
  end
  if not someone then
    for _, player in ipairs(game.players) do player.bankroll = START_BANK end
  end
  startBetting(game)
end

M.colour = colour
M.betWins = betWins
M.WHEEL = WHEEL
M.STAKE = STAKE
M.START_BANK = START_BANK

-- ---------------------------------------------------------------- drawing

local function pad(value, width)
  value = tostring(value or "")
  if #value > width then return value:sub(1, width) end
  return value .. string.rep(" ", width - #value)
end

local function surfaceSize(surface)
  local cached = surfaceSizes[surface]
  if cached then return cached[1], cached[2] end
  local ok, width, height = pcall(function() return surface.getSize() end)
  width, height = tonumber(width), tonumber(height)
  if not ok or not width or not height then return nil end
  surfaceSizes[surface] = { width, height }
  return width, height
end

local function put(surface, x, y, text, foreground, background)
  local width, height = surfaceSize(surface)
  if not width or not height or y < 1 or y > height then return end
  text = tostring(text or "")
  if x < 1 then text = text:sub(2 - x); x = 1 end
  if x > width or text == "" then return end
  if #text > width - x + 1 then text = text:sub(1, width - x + 1) end
  surface.setCursorPos(x, y)
  if foreground then surface.setTextColor(foreground) end
  if background then surface.setBackgroundColor(background) end
  surface.write(text)
end

local function fill(surface, x, y, width, text, foreground, background)
  width = math.max(0, math.floor(tonumber(width) or 0))
  if width < 1 then return end
  text = tostring(text or "")
  if #text > width then text = text:sub(1, width) end
  put(surface, x, y, text .. string.rep(" ", width - #text), foreground, background)
end

local function bar(surface, y, width, text, foreground, background)
  fill(surface, 1, y, width, text, foreground, background)
end

local function drawBox(surface, x, y, width, height, foreground, background)
  if width < 2 or height < 2 then return end
  fill(surface, x, y, width, "+" .. string.rep("-", width - 2) .. "+", foreground, background)
  for row = 1, height - 2 do
    fill(surface, x, y + row, width, "|" .. string.rep(" ", width - 2) .. "|", foreground, background)
  end
  fill(surface, x, y + height - 1, width, "+" .. string.rep("-", width - 2) .. "+", foreground, background)
end

local function drawButton(surface, x, y, label, action, player, targets, width)
  local text = "[" .. tostring(label) .. "]"
  width = math.max(#text, math.floor(tonumber(width) or #text))
  fill(surface, x, y, width, text, C.black, C.yellow)
  if targets then
    targets[#targets + 1] = {
      x1 = x, y1 = y, x2 = x + width - 1, y2 = y,
      action = action, player = player,
    }
  end
end

local function targetAt(targets, x, y)
  for _, target in ipairs(targets or {}) do
    if x >= target.x1 and x <= target.x2 and y >= target.y1 and y <= target.y2 then
      return target
    end
  end
end

local function wheelBackground(number)
  local kind = colour(number)
  if kind == "RED" then return C.red end
  if kind == "GREEN" then return C.green end
  return C.black
end

local function wheelStrip(game, width)
  local center = game.spinIndex
    or (game.spinNumber and indexOf(game.spinNumber))
    or (game.resultNumber and indexOf(game.resultNumber))
    or 1
  local count = width >= 18 and 5 or 3
  local half = math.floor(count / 2)
  local parts = {}
  for offset = -half, half do
    local index = ((center + offset - 1) % #WHEEL) + 1
    local number = WHEEL[index]
    if offset == 0 then
      parts[#parts + 1] = "[" .. pad(number, 2) .. "]"
    else
      parts[#parts + 1] = pad(number, 2)
    end
  end
  return table.concat(parts, " ")
end

local function drawWheel(surface, x, y, width, height, game, targets)
  drawBox(surface, x, y, width, height, C.gray, C.green)
  local label = "ROULETTE"
  if game.phase == "spin" then label = "SPINNING  " .. string.rep(".", (game.spinFrame or 0) % 4) end
  if game.phase == "result" then label = "RESULT" end
  put(surface, x + 1, y + 1, label, C.yellow, C.green)
  -- The numbers move sideways on every tick, so the wheel visibly turns and
  -- comes to rest on the result instead of just changing one static number.
  local strip = wheelStrip(game, width - 2)
  local stripX = x + math.max(1, math.floor((width - #strip) / 2))
  put(surface, stripX, y + 2, strip, C.yellow, C.green)
  local message = game.message or ""
  fill(surface, x + 1, y + 3, width - 2, " " .. message, C.lightGray, C.green)
  if game.phase == "result" or game.phase == "empty" then
    local nextLabel = game.phase == "empty" and "BUY IN" or "NEXT"
    local buttonX = x + 1
    local buttonW = math.min(7, math.max(6, width - 8))
    if width >= 16 then
      drawButton(surface, buttonX, y + height - 2, nextLabel, "next", nil, targets, buttonW)
      drawButton(surface, buttonX + buttonW + 1, y + height - 2, "QUIT", "quit", nil, targets, 6)
    else
      drawButton(surface, buttonX, y + height - 2, "N", "next", nil, targets, 3)
      drawButton(surface, buttonX + 5, y + height - 2, "Q", "quit", nil, targets, 3)
    end
  end
end

local function drawSeatPanel(monitor, x, y, width, height, player, index, active, targets)
  drawBox(monitor, x, y, width, height, active and C.yellow or C.gray, C.green)
  local displayName = player.name == ("P" .. index) and "" or (" " .. player.name)
  local direction = (#game.players == 1) and "S" or (DIRECTIONS[index] or "?")
  local label = (active and "> " or "  ") .. "P" .. index .. " "
    .. direction .. displayName
  fill(monitor, x + 1, y + 1, width - 2, label,
    active and C.yellow or C.white, C.green)
  local bank = "D" .. tostring(player.bankroll)
  put(monitor, x + math.max(1, width - #bank - 1), y + 1, bank, C.lightGray, C.green)
  local status
  if player.out then
    status = "OUT"
  elseif player.bet then
    status = "BET " .. tostring(player.bet):upper()
  elseif player.result then
    status = player.result
  elseif active then
    status = "CHOOSE A BET"
  else
    status = "WAITING"
  end
  put(monitor, x + 1, y + 2, status, player.result == "WIN" and C.yellow or C.lightGray, C.green)

  if active then
    local step = width >= 24 and 6 or 5
    for row = 1, 2 do
      for column = 1, 3 do
        local bet = BETS[(row - 1) * 3 + column]
        drawButton(monitor, x + 1 + (column - 1) * step, y + 2 + row,
          bet.label, "bet:" .. bet.key, index, targets, 5)
      end
    end
  end
end

local function drawMonitorTable(game, monitor, width, height, targets)
  monitor.setBackgroundColor(C.green or C.black)
  monitor.clear()
  bar(monitor, 1, width, " ROULETTE   TOUCH MONITOR", C.yellow, C.black)

  local topWidth = math.min(30, width - 2)
  local topX = math.floor((width - topWidth) / 2) + 1
  local sideWidth = math.min(18, math.floor((width - 16) / 2))
  local top = { x = topX, y = 2, w = topWidth, h = 6 }
  local bottom = { x = topX, y = height - 5, w = topWidth, h = 6 }
  local left = { x = 1, y = 8, w = sideWidth, h = 6 }
  local right = { x = width - sideWidth + 1, y = 8, w = sideWidth, h = 6 }
  local count = #game.players
  local positions = { top, right, bottom, left }
  if count == 1 then positions = { bottom } end

  for index, player in ipairs(game.players) do
    local seat = positions[index]
    local active = game.phase == "bet" and game.current == index
    drawSeatPanel(monitor, seat.x, seat.y, seat.w, seat.h, player, index, active, targets)
  end

  local centerX = sideWidth + 2
  local centerWidth = width - 2 * sideWidth - 2
  drawWheel(monitor, centerX, 8, centerWidth, 6, game, targets)
  return true
end

local function drawMonitorLines(game, monitor, width, height, targets)
  monitor.setBackgroundColor(C.green or C.black)
  monitor.clear()
  bar(monitor, 1, width, " ROULETTE", C.yellow, C.black)
  put(monitor, 2, 2, "WHEEL " .. tostring(game.spinNumber or game.resultNumber or "?"),
    C.yellow, C.green)
  put(monitor, math.max(1, width - 12), 2, tostring(game.message or ""), C.lightGray, C.green)
  local tokenX = 15
  for index, player in ipairs(game.players) do
    local row = 3 + index
    if row >= height - 2 then break end
    local active = game.phase == "bet" and game.current == index
    local line = string.format(" %sP%d %-4s D%-3d %s", active and ">" or " ", index,
      player.name == ("P" .. index) and "" or player.name, player.bankroll,
      player.bet and ("BET " .. tostring(player.bet):upper()) or (player.result or ""))
    fill(monitor, 1, row, width, line,
      active and C.black or C.white, active and C.yellow or C.green)
    if active and height >= 10 then
      for rowIndex = 1, 2 do
        for column = 1, 3 do
          local bet = BETS[(rowIndex - 1) * 3 + column]
          drawButton(monitor, 2 + (column - 1) * 6, height - 3 + rowIndex,
            bet.label, "bet:" .. bet.key, index, targets, 5)
        end
      end
      break
    end
  end
  local actionY = height - 2
  if game.phase == "result" or game.phase == "empty" then
    drawButton(monitor, 2, actionY, game.phase == "empty" and "BUY IN" or "NEXT",
      "next", nil, targets, 7)
    drawButton(monitor, 10, actionY, "QUIT", "quit", nil, targets, 6)
  end
  bar(monitor, height, width, " TOUCH MONITOR OR USE R/B/O/E/L/H   Q QUIT",
    C.black, C.lightGray)
end

local function drawComputer(game, monitorName)
  local width, height = term.getSize()
  width, height = tonumber(width) or 1, tonumber(height) or 1
  surfaceSizes[term] = { width, height }
  term.setBackgroundColor(C.green or C.black)
  term.clear()
  bar(term, 1, width, " ROULETTE", C.yellow, C.black)
  fill(term, 1, 2, width, " EUROPEAN WHEEL   " .. tostring(START_BANK)
    .. " DIAMONDS START"
    .. (monitorName and ("   TABLE: " .. tostring(monitorName)) or "   COMPUTER TABLE"),
    C.lightGray, C.green)
  drawWheel(term, 2, 3, width - 3, math.min(7, math.max(6, height - 8)), game, nil)
  local current = game.players[game.current or 1]
  local infoY = 10
  fill(term, 1, infoY, width, string.format(
    " %s   BANK D%d   BET %s   SPINS %d",
    current.name, current.bankroll, current.bet and tostring(current.bet):upper() or "-",
    game.round), C.lightGray, C.green)
  if game.phase == "bet" then
    fill(term, 1, infoY + 1, width,
      " R RED   B BLACK   O ODD   E EVEN   L LOW   H HIGH", C.white, C.green)
  elseif game.phase == "result" then
    fill(term, 1, infoY + 1, width, " SPACE/ENTER NEXT SPIN   Q QUIT", C.white, C.green)
  elseif game.phase == "empty" then
    fill(term, 1, infoY + 1, width, " SPACE/ENTER BUY IN   Q QUIT", C.white, C.green)
  end
  local footer = game.phase == "bet"
    and (monitorName and "TOUCH MONITOR OR R/B/O/E/L/H" or "R/B/O/E/L/H BET   Q QUIT")
    or (monitorName and "TOUCH CENTRE NEXT/QUIT" or "SPACE NEXT   Q QUIT")
  bar(term, height, width, " " .. footer, C.black, C.lightGray)
end

local function drawMonitor(game, monitor, targets)
  targets = targets or {}
  for index = #targets, 1, -1 do targets[index] = nil end
  local ok, width, height = pcall(function() return monitor.getSize() end)
  width, height = tonumber(width), tonumber(height)
  if not ok or not width or not height then return false end
  surfaceSizes[monitor] = { width, height }
  if width >= 50 and height >= 19 then
    return drawMonitorTable(game, monitor, width, height, targets)
  end
  drawMonitorLines(game, monitor, width, height, targets)
  return true
end

local function findMonitor(ctx)
  if peripheral and peripheral.find then
    local ok, monitor, name = pcall(peripheral.find, "monitor")
    if ok and monitor then return monitor, name end
  end
  if ctx.util and ctx.util.findPeripherals and peripheral and peripheral.wrap then
    local names = ctx.util.findPeripherals("monitor")
    if names and names[1] then
      local monitor = peripheral.wrap(names[1])
      if monitor then return monitor, names[1] end
    end
  end
end

local MONITOR_SCALES = { 0.5, 0.75, 1, 1.25, 1.5, 2 }

local function configureMonitor(monitor)
  if not monitor then return false end
  local function size()
    local ok, width, height = pcall(function() return monitor.getSize() end)
    width, height = tonumber(width), tonumber(height)
    if ok and width and height then return width, height end
  end

  -- If it is already large enough, leave the scale alone. Each setTextScale
  -- can produce another monitor_resize; changing it on every event locked up
  -- the table games.
  local width, height = size()
  if width and height and width >= 50 and height >= 19 then return true end

  for _, scale in ipairs(MONITOR_SCALES) do
    pcall(monitor.setTextScale, scale)
    width, height = size()
    if width and height and width >= 50 and height >= 19 then return true end
  end
  pcall(monitor.setTextScale, 0.5)
  return size() ~= nil
end

local function choosePlayers(ui, monitorName)
  local count = 1
  while true do
    local width = term.getSize()
    ui.clear(C.green)
    ui.bar(1, " ROULETTE", C.yellow, C.black)
    ui.text(2, 3, "One player on the computer, or up to four around the wheel.", C.white, C.green)
    ui.text(2, 4, "Monitor: " .. tostring(monitorName or "attached"), C.lightGray, C.green)
    ui.text(2, 5, "Each seat bets 10 diamonds from a 100-diamond bank.", C.lightGray, C.green)
    local names = { "1 PLAYER  - computer", "2 PLAYERS - monitor table",
      "3 PLAYERS - monitor table", "4 PLAYERS - monitor table" }
    for index = 1, 4 do
      local y = 7 + index
      if index == count then
        ui.fill(2, y, math.max(1, width - 3), " > " .. names[index], C.black, C.yellow)
      else
        ui.text(2, y, "   " .. names[index], C.white, C.green)
      end
    end
    ui.footer("left/right choose   enter spin   q back")
    local event, value = os.pullEvent()
    if event == "terminate" then return nil end
    if event == "key" then
      if value == ui.keys.q or value == ui.keys.escape then return nil end
      if value == ui.keys.left or value == ui.keys.up then
        count = ((count - 2) % 4) + 1
      elseif value == ui.keys.right or value == ui.keys.down then
        count = (count % 4) + 1
      elseif value == ui.keys.enter or value == ui.keys.space then
        return count
      end
    end
  end
end

function M.run(ctx)
  local ui = ctx.ui
  local keys = ui.keys
  local monitor, monitorName = findMonitor(ctx)
  if monitor and not configureMonitor(monitor) then monitor, monitorName = nil, nil end

  local count = 1
  if monitor then
    count = choosePlayers(ui, monitorName)
    if not count then return end
  end

  local game = M.newGame(count)
  local touchTargets = {}
  local spinTimer = nil
  local function drawCurrent()
    local ok, alive = pcall(drawMonitor, game, monitor, touchTargets)
    return ok and alive, (not ok and tostring(alive) or nil)
  end
  local function refresh()
    if monitor then
      local drawn, why = drawCurrent()
      if not drawn then
        -- A monitor that was just scaled, or one on a wired network that is
        -- reconnecting, can miss the first draw. Give it one more chance
        -- before dropping the table back to the computer.
        os.sleep(0.5)
        drawn, why = drawCurrent()
      end
      if not drawn then
        local found, name = findMonitor(ctx)
        if found and configureMonitor(found) then
          monitor, monitorName = found, name
          drawn, why = drawCurrent()
        end
      end
      if not drawn then
        monitor, monitorName = nil, nil
        if count > 1 then
          ui.message({ "The monitor stopped responding.", "",
            why and ("Monitor error: " .. why) or "The monitor did not return its size.",
            "Use an Advanced Monitor for the touch table.",
            "Reconnect it and restart Roulette for a multiplayer table." }, "Roulette")
          return false
        end
      end
    else
      for index = #touchTargets, 1, -1 do touchTargets[index] = nil end
    end
    drawComputer(game, monitorName)
    return true
  end

  local function scheduleSpin()
    if game.phase == "spin" and not spinTimer then
      -- Eight frames a second is still lively on a monitor and leaves the
      -- computer enough time to answer touches and key presses.
      spinTimer = os.startTimer(0.12)
    end
  end

  if not refresh() then return end
  scheduleSpin()
  while true do
    local event, one, two, three = os.pullEvent()
    if event == "terminate" then return end
    if event == "timer" and one == spinTimer then
      spinTimer = nil
      M.spinTick(game)
      if not refresh() then return end
      scheduleSpin()
    elseif event == "key" then
      if one == keys.q or one == keys.escape then return end
      if game.phase == "bet" then
        local bet
        if one == keys.r then bet = "red"
        elseif one == keys.b then bet = "black"
        elseif one == keys.o then bet = "odd"
        elseif one == keys.e then bet = "even"
        elseif one == keys.l then bet = "low"
        elseif one == keys.h then bet = "high" end
        if bet then M.placeBet(game, bet) end
      elseif game.phase == "result" or game.phase == "empty" then
        if one == keys.space or one == keys.enter then M.nextRound(game) end
      end
      if not refresh() then return end
      scheduleSpin()
    elseif event == "monitor_touch" then
      -- Use the coordinates only. The event side can be the computer side, not
      -- the peripheral name returned by peripheral.find.
      if monitor and two and three then
        local target = targetAt(touchTargets, two, three)
        if target then
          if target.action == "quit" then return end
          if target.action == "next" then
            M.nextRound(game)
          elseif target.action and target.action:sub(1, 4) == "bet:" then
            if game.phase == "bet" and game.current == target.player then
              M.placeBet(game, target.action:sub(5))
            else
              game.message = "Wait for your turn."
            end
          end
          if not refresh() then return end
          scheduleSpin()
        end
      end
    elseif event == "monitor_resize" then
      -- Keep the same monitor; reconfiguring here emitted more resize events.
      if not refresh() then return end
    elseif event == "peripheral" or event == "peripheral_detach" then
      monitor, monitorName = nil, nil
      local found, name = findMonitor(ctx)
      if found and configureMonitor(found) then monitor, monitorName = found, name end
      if not monitor and count > 1 then
        ui.message({ "The monitor is disconnected.", "",
          "Reconnect it and restart Roulette for a multiplayer table." }, "Roulette")
        return
      end
      if not refresh() then return end
    end
  end
end

return M
