-- Blackjack : one player on the computer, or a table of up to four on a monitor.
local M = {
  name = "Blackjack",
  description = "single player or a 1-4 player table on a monitor",
  guiWidth = 52,
  guiHeight = 19,
}

local C = colors or {}
local surfaceSizes = {}
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = {
  { key = "S", red = false },
  { key = "H", red = true },
  { key = "D", red = true },
  { key = "C", red = false },
}
local STAKE = 10
local START_DIAMONDS = 100
local DIRECTIONS = { "N", "E", "S", "W" }

local function addCard(hand, card)
  hand[#hand + 1] = card
  return card
end

local function newDeck()
  local deck = {}
  for _ = 1, 6 do
    for _, suit in ipairs(SUITS) do
      for _, rank in ipairs(RANKS) do
        deck[#deck + 1] = { rank = rank, suit = suit.key, red = suit.red }
      end
    end
  end
  return deck
end

local function shuffle(deck)
  for index = #deck, 2, -1 do
    local other = math.random(index)
    deck[index], deck[other] = deck[other], deck[index]
  end
  return deck
end

local function total(hand)
  local sum, aces = 0, 0
  for _, card in ipairs(hand or {}) do
    if card.rank == "A" then
      sum = sum + 11
      aces = aces + 1
    elseif card.rank == "K" or card.rank == "Q" or card.rank == "J" then
      sum = sum + 10
    else
      sum = sum + (tonumber(card.rank) or 0)
    end
  end
  while sum > 21 and aces > 0 do
    sum = sum - 10
    aces = aces - 1
  end
  return sum
end

local function isBlackjack(hand)
  return #(hand or {}) == 2 and total(hand) == 21
end

local function drawCard(game)
  if #game.deck < 1 then game.deck = shuffle(newDeck()) end
  return table.remove(game.deck)
end

local function resolve(game)
  local dealerTotal = total(game.dealer.hand)
  local dealerBlackjack = isBlackjack(game.dealer.hand)
  for _, player in ipairs(game.players) do
    if not player.out then
      local playerTotal = total(player.hand)
      local playerBlackjack = isBlackjack(player.hand)
      local result
      if playerTotal > 21 then
        result = "BUST"
        player.losses = player.losses + 1
      elseif playerBlackjack and dealerBlackjack then
        result = "PUSH"
        player.pushes = player.pushes + 1
      elseif playerBlackjack then
        result = "BLACKJACK"
        player.wins = player.wins + 1
      elseif dealerBlackjack then
        result = "LOSS"
        player.losses = player.losses + 1
      elseif dealerTotal > 21 or playerTotal > dealerTotal then
        result = "WIN"
        player.wins = player.wins + 1
      elseif playerTotal == dealerTotal then
        result = "PUSH"
        player.pushes = player.pushes + 1
      else
        result = "LOSS"
        player.losses = player.losses + 1
      end
      player.result = result
      if result == "PUSH" then
        player.bankroll = player.bankroll + STAKE
      elseif result == "WIN" then
        player.bankroll = player.bankroll + STAKE * 2
      elseif result == "BLACKJACK" then
        player.bankroll = player.bankroll + math.floor(STAKE * 2.5)
      end
    end
  end
  game.phase = "result"
  game.current = nil
  game.message = "Dealer " .. tostring(dealerTotal)
    .. (dealerTotal > 21 and " - bust" or "") .. ". Space/Enter for next round."
end

local function dealerPlay(game)
  while total(game.dealer.hand) < 17 do
    addCard(game.dealer.hand, drawCard(game))
  end
  game.dealer.hidden = false
  resolve(game)
end

local function advance(game, from)
  if game.phase ~= "play" then return end
  for index = from or 1, #game.players do
    local player = game.players[index]
    if not player.out and not player.done and not isBlackjack(player.hand) then
      game.current = index
      game.message = player.name .. "'s turn - H hit, S stand"
      return
    end
  end
  game.current = nil
  game.dealer.hidden = false
  dealerPlay(game)
end

local function newRound(game)
  if #game.deck < 20 then game.deck = shuffle(newDeck()) end
  local any = false
  for _, player in ipairs(game.players) do
    player.hand = {}
    player.done = false
    player.result = nil
    player.out = (player.bankroll or 0) < STAKE
    if not player.out then
      player.bankroll = player.bankroll - STAKE
      any = true
    end
  end
  -- A table with no diamonds left gets a fresh 100-diamond buy-in, so nobody
  -- is stuck staring at an empty table.
  if not any then
    for _, player in ipairs(game.players) do
      player.bankroll = START_DIAMONDS - STAKE
      player.out = false
    end
  end
  game.dealer = { hand = {}, hidden = true }
  for _ = 1, 2 do
    for _, player in ipairs(game.players) do
      if not player.out then addCard(player.hand, drawCard(game)) end
    end
    addCard(game.dealer.hand, drawCard(game))
  end
  game.round = game.round + 1
  game.phase = "play"
  game.message = "Dealing - each seat has " .. tostring(STAKE) .. " diamonds in the pot."
  for _, player in ipairs(game.players) do
    if not player.out and isBlackjack(player.hand) then player.done = true end
  end
  advance(game, 1)
end

function M.newGame(count)
  count = math.max(1, math.min(4, tonumber(count) or 1))
  math.randomseed((os.time() or 0) + math.floor((os.clock() or 0) * 1000))
  local game = {
    deck = shuffle(newDeck()),
    players = {},
    dealer = { hand = {}, hidden = true },
    round = 0,
    phase = "play",
    current = 1,
    message = "",
  }
  for index = 1, count do
    game.players[index] = {
      name = index == 1 and "YOU" or ("P" .. index),
      hand = {},
      wins = 0,
      losses = 0,
      pushes = 0,
      bankroll = START_DIAMONDS,
      out = false,
      done = false,
      result = nil,
    }
  end
  newRound(game)
  return game
end

function M.nextRound(game)
  if game.phase == "result" then newRound(game) end
end

function M.hit(game)
  if game.phase ~= "play" or not game.current then return end
  local index = game.current
  local player = game.players[index]
  addCard(player.hand, drawCard(game))
  local value = total(player.hand)
  if value > 21 then
    player.done = true
    game.message = player.name .. " busts with " .. value .. "."
    advance(game, index + 1)
  elseif value == 21 then
    player.done = true
    game.message = player.name .. " has 21."
    advance(game, index + 1)
  else
    game.message = player.name .. " hits: " .. value .. "."
  end
end

function M.stand(game)
  if game.phase ~= "play" or not game.current then return end
  local index = game.current
  local player = game.players[index]
  player.done = true
  game.message = player.name .. " stands on " .. total(player.hand) .. "."
  advance(game, index + 1)
end

M.total = total
M.isBlackjack = isBlackjack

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
  if x < 1 then
    text = text:sub(2 - x)
    x = 1
  end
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

local function cardColour(card)
  if card and (card.suit == "H" or card.suit == "D") then return C.red end
  return C.black
end

local function displayHand(hand, hidden)
  local shown = {}
  for index, card in ipairs(hand or {}) do
    if hidden and index > 1 then
      shown[#shown + 1] = { hidden = true }
    else
      shown[#shown + 1] = card
    end
  end
  return shown
end

local function drawCard(surface, x, y, card, hidden, small)
  local width = small and 5 or 7
  local height = small and 3 or 5
  local background = hidden and C.blue or C.white
  local foreground = hidden and C.white or cardColour(card)
  local border = hidden and C.lightBlue or C.gray
  local rank = hidden and "?" or tostring(card.rank or "?")
  local suit = hidden and "?" or tostring(card.suit or "?")
  if small then
    fill(surface, x, y, width, "+---+", border, background)
    fill(surface, x, y + 1, width, "|" .. pad(rank .. suit, 3) .. "|", foreground, background)
    fill(surface, x, y + 2, width, "+---+", border, background)
  else
    fill(surface, x, y, width, "+-----+", border, background)
    fill(surface, x, y + 1, width, "|" .. pad(rank, 5) .. "|", foreground, background)
    fill(surface, x, y + 2, width, "|" .. pad("  " .. suit .. "  ", 5) .. "|", foreground, background)
    fill(surface, x, y + 3, width, "|" .. pad(rank, 5) .. "|", foreground, background)
    fill(surface, x, y + 4, width, "+-----+", border, background)
  end
  return height
end

local function drawHand(surface, x, y, hand, hidden, small, maxWidth)
  local cards = displayHand(hand, hidden)
  local width = small and 5 or 7
  local step = width + 1
  local limit = math.max(1, math.floor((maxWidth + 1) / step))
  local start = 1
  if #cards > limit then
    start = #cards - limit + 1
    local extra = start - 1
    put(surface, x, y, "+" .. tostring(extra), C.lightGray, C.green)
    x = x + 3
  end
  for index = start, #cards do
    drawCard(surface, x, y, cards[index], cards[index].hidden, small)
    x = x + step
  end
end

local function drawTokens(surface, x, y, hand, hidden, maxWidth)
  local cards = displayHand(hand, hidden)
  local step = 6
  local limit = math.max(1, math.floor((maxWidth + 1) / step))
  local start = 1
  if #cards > limit then
    start = #cards - limit + 1
    put(surface, x, y, "+" .. tostring(start - 1), C.lightGray, C.green)
    x = x + 3
  end
  for index = start, #cards do
    local card = cards[index]
    local label = card.hidden and "??" or (tostring(card.rank) .. tostring(card.suit))
    put(surface, x, y, "[" .. label .. "]",
      card.hidden and C.white or cardColour(card),
      card.hidden and C.blue or C.white)
    x = x + step
  end
end

local function dealerTotalText(game)
  if game.dealer.hidden then
    return tostring(total({ game.dealer.hand[1] })) .. " + ?"
  end
  return tostring(total(game.dealer.hand))
end

local function resultColour(result)
  if result == "WIN" or result == "BLACKJACK" then return C.yellow end
  if result == "BUST" or result == "LOSS" then return C.red end
  return C.lightGray
end

local function drawComputer(game, monitorName)
  local width, height = term.getSize()
  width, height = tonumber(width) or 1, tonumber(height) or 1
  surfaceSizes[term] = { width, height }
  local small = height < 18
  local cardHeight = small and 3 or 5
  local tableLabel = monitorName and ("TABLE: " .. tostring(monitorName)) or "COMPUTER TABLE"

  term.setBackgroundColor(C.green or C.black)
  term.clear()
  bar(term, 1, width, " BLACKJACK", C.yellow, C.black)
  fill(term, 1, 2, width, " DEALER STANDS ON 17   BET " .. tostring(STAKE)
    .. " DIAMONDS   ROUND " .. tostring(game.round) .. "   " .. tableLabel,
    C.lightGray, C.green)

  put(term, 2, 3, "DEALER", C.yellow, C.green)
  put(term, math.max(1, width - 11), 3, "TOTAL " .. dealerTotalText(game), C.lightGray, C.green)
  drawHand(term, 2, 4, game.dealer.hand, game.dealer.hidden, small, width - 3)

  local messageY = 4 + cardHeight + 1
  fill(term, 1, messageY, width, " " .. tostring(game.message), C.white, C.green)

  local player
  if #game.players == 1 then
    player = game.players[1]
  elseif game.current then
    player = game.players[game.current]
  else
    player = game.players[1]
  end
  local playerY = messageY + 1
  local label = #game.players == 1 and "YOU"
    or (player.name .. " OF " .. tostring(#game.players) .. " PLAYERS")
  put(term, 2, playerY, label, C.yellow, C.green)
  put(term, math.max(1, width - 18), playerY,
    "TOTAL " .. tostring(total(player.hand)) .. "  D" .. tostring(player.bankroll),
    C.lightGray, C.green)
  drawHand(term, 2, playerY + 1, player.hand, false, small, width - 3)

  local infoY = playerY + cardHeight + 1
  if game.phase == "result" then
    local results = {}
    for _, entry in ipairs(game.players) do
      results[#results + 1] = entry.name .. " " .. tostring(entry.result or "")
    end
    fill(term, 1, infoY, width, " " .. table.concat(results, "   "),
      C.lightGray, C.green)
  else
    fill(term, 1, infoY, width, string.format(
      " DIAMONDS %d   WINS %d   LOSSES %d   PUSHES %d",
      player.bankroll, player.wins, player.losses, player.pushes), C.lightGray, C.green)
  end

  local footer
  if monitorName then
    footer = game.phase == "result"
      and "TOUCH MONITOR: NEXT/QUIT OR SPACE/Q"
      or "TOUCH MONITOR OR H HIT / S STAND"
  else
    footer = game.phase == "result"
      and "SPACE/ENTER NEXT ROUND   Q QUIT"
      or "H HIT   S STAND   Q QUIT"
  end
  bar(term, height, width, " " .. footer, C.black, C.lightGray)
end

local function drawMonitorLines(game, monitor, width, height, targets)
  monitor.setBackgroundColor(C.green or C.black)
  monitor.clear()
  bar(monitor, 1, width, " BLACKJACK", C.yellow, C.black)
  local dealerX = math.max(16, math.floor(width / 2))
  put(monitor, 2, 2, "DEALER " .. dealerTotalText(game), C.yellow, C.green)
  drawTokens(monitor, dealerX, 2, game.dealer.hand, game.dealer.hidden, width - dealerX + 1)
  local tokenX = math.max(15, width - 18)
  for index, player in ipairs(game.players) do
    local row = 3 + index
    if row >= height then break end
    local active = game.phase == "play" and game.current == index
    local displayName = player.name == ("P" .. index) and "" or player.name
    local line = string.format(" %sP%d %-4s %3d D%d", active and ">" or " ", index,
      displayName, total(player.hand), player.bankroll or 0)
    if player.result then line = line .. " " .. player.result end
    fill(monitor, 1, row, math.max(1, tokenX - 1), line,
      active and C.black or C.white, active and C.yellow or C.green)
    drawTokens(monitor, tokenX, row, player.hand, false, width - tokenX + 1)
  end

  local actionY = height - 2
  if actionY > 3 + #game.players then
    if game.phase == "result" then
      drawButton(monitor, 2, actionY, "NEXT", "next", nil, targets)
      drawButton(monitor, 9, actionY, "QUIT", "quit", nil, targets)
    elseif game.current then
      drawButton(monitor, 2, actionY, "HIT", "hit", game.current, targets)
      drawButton(monitor, 8, actionY, "STAND", "stand", game.current, targets)
    end
  end
  local footer = game.phase == "result"
    and "SPACE NEXT   Q QUIT"
    or (width < 34 and "TAP HIT/STAND OR H/S" or "TAP HIT/STAND OR H/S   Q QUIT")
  bar(monitor, height, width, " " .. footer, C.black, C.lightGray)
end

local function drawSeatPanel(monitor, x, y, width, height, player, index, active, targets)
  drawBox(monitor, x, y, width, height, active and C.yellow or C.gray, C.green)
  local displayName = player.name == ("P" .. index) and "" or (" " .. player.name)
  local direction = (#game.players == 1) and "S" or (DIRECTIONS[index] or "?")
  local label = (active and "> " or "  ") .. "P" .. index .. " "
    .. direction .. displayName
  fill(monitor, x + 1, y + 1, width - 2, label,
    active and C.yellow or C.white, C.green)
  local totalLabel = width >= 24
    and ("T" .. tostring(total(player.hand)) .. "  D" .. tostring(player.bankroll or 0))
    or ("T" .. tostring(total(player.hand)) .. " D" .. tostring(player.bankroll or 0))
  put(monitor, x + math.max(1, width - #totalLabel - 1), y + 1,
    totalLabel, C.lightGray, C.green)
  drawTokens(monitor, x + 1, y + 2, player.hand, false, width - 2)

  local buttonY = y + height - 2
  if active then
    drawButton(monitor, x + 1, buttonY, "HIT", "hit", index, targets)
    drawButton(monitor, x + 7, buttonY, "STAND", "stand", index, targets)
  elseif player.out then
    put(monitor, x + 1, buttonY, "OUT OF DIAMONDS", C.red, C.green)
  elseif player.result then
    put(monitor, x + 1, buttonY, player.result, resultColour(player.result), C.green)
  else
    put(monitor, x + 1, buttonY, "WAITING", C.gray, C.green)
  end
end

local function drawMonitorTable(game, monitor, width, height, targets)
  monitor.setBackgroundColor(C.green or C.black)
  monitor.clear()
  bar(monitor, 1, width, " BLACKJACK   TOUCH MONITOR", C.yellow, C.black)

  local topWidth = math.min(30, width - 2)
  local topX = math.floor((width - topWidth) / 2) + 1
  local sideWidth = math.min(18, math.floor((width - 16) / 2))
  local sideHeight = height - 12
  local top = { x = topX, y = 2, w = topWidth, h = 5 }
  local bottom = { x = topX, y = height - 4, w = topWidth, h = 5 }
  local left = { x = 1, y = 7, w = sideWidth, h = sideHeight }
  local right = { x = width - sideWidth + 1, y = 7, w = sideWidth, h = sideHeight }
  local count = #game.players
  -- Every seat is a Minecraft direction around the monitor: north, east,
  -- south and west. The cards sit on the side nearest that player.
  local positions = { top, right, bottom, left }
  if count == 1 then positions = { bottom } end

  for index, player in ipairs(game.players) do
    local seat = positions[index]
    local active = game.phase == "play" and game.current == index
    drawSeatPanel(monitor, seat.x, seat.y, seat.w, seat.h, player, index, active, targets)
  end

  local centerX = sideWidth + 2
  local centerWidth = width - 2 * sideWidth - 2
  local centerY = 7
  local centerHeight = height - 12
  drawBox(monitor, centerX, centerY, centerWidth, centerHeight, C.gray, C.green)
  local dealerLabel = centerWidth >= 16 and ("DEALER " .. dealerTotalText(game))
    or ("D" .. dealerTotalText(game))
  put(monitor, centerX + 1, centerY + 1, dealerLabel, C.yellow, C.green)
  if centerWidth >= 18 then
    drawHand(monitor, centerX + 1, centerY + 2, game.dealer.hand, game.dealer.hidden,
      true, centerWidth - 2)
  else
    drawTokens(monitor, centerX + 1, centerY + 2, game.dealer.hand, game.dealer.hidden,
      centerWidth - 2)
  end

  local buttonY = centerY + centerHeight - 2
  if game.phase == "result" then
    if centerWidth >= 16 then
      drawButton(monitor, centerX + 1, buttonY, "NEXT", "next", nil, targets, 6)
      drawButton(monitor, centerX + 8, buttonY, "QUIT", "quit", nil, targets, 6)
    else
      drawButton(monitor, centerX + 1, buttonY, "N", "next", nil, targets, 3)
      drawButton(monitor, centerX + 5, buttonY, "Q", "quit", nil, targets, 3)
    end
  else
    fill(monitor, centerX + 1, buttonY, centerWidth - 2, "TAP YOUR SEAT", C.gray, C.green)
  end
  return true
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

  -- Do not keep changing the scale when the monitor is already large enough:
  -- every setTextScale can emit another monitor_resize, which used to feed the
  -- event loop forever and make the screen lock up.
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
    local width, height = term.getSize()
    width, height = tonumber(width) or 1, tonumber(height) or 1
    ui.clear(C.green)
    ui.bar(1, " BLACKJACK", C.yellow, C.black)
    ui.text(2, 3, "A table for one, or up to four.", C.white, C.green)
    ui.text(2, 4, "Monitor: " .. tostring(monitorName or "attached"), C.lightGray, C.green)
    ui.text(2, 5, "Each seat bets 10 diamonds from a 100-diamond stack.", C.lightGray, C.green)
    local names = { "1 PLAYER  - computer", "2 PLAYERS - north/east",
      "3 PLAYERS - north/east/south", "4 PLAYERS - all four sides" }
    for index = 1, 4 do
      local y = 7 + index
      local active = index == count
      if active then
        ui.fill(2, y, math.max(1, width - 3), " > " .. names[index], C.black, C.yellow)
      else
        ui.text(2, y, "   " .. names[index], C.white, C.green)
      end
    end
    ui.footer("left/right choose   enter deal   q back")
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
  if monitor and not configureMonitor(monitor) then
    monitor, monitorName = nil, nil
  end

  local count = 1
  if monitor then
    count = choosePlayers(ui, monitorName)
    if not count then return end
  end

  local game = M.newGame(count)
  local touchTargets = {}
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
            "Reconnect it and restart Blackjack for a multiplayer table." }, "Blackjack")
          return false
        end
      end
    else
      for index = #touchTargets, 1, -1 do touchTargets[index] = nil end
    end
    drawComputer(game, monitorName)
    return true
  end

  if not refresh() then return end
  while true do
    local event, one, two, three = os.pullEvent()
    if event == "terminate" then return end
    if event == "key" then
      if one == keys.q or one == keys.escape then return end
      if game.phase == "result" then
        if one == keys.space or one == keys.enter then M.nextRound(game) end
      elseif game.phase == "play" then
        if one == keys.h then M.hit(game)
        elseif one == keys.s then M.stand(game) end
      end
      if not refresh() then return end
    elseif event == "monitor_touch" then
      -- The event's side is the side of the computer, not the peripheral name
      -- returned by peripheral.find. Matching them silently dropped every
      -- touch on directly attached monitors.
      if monitor and two and three then
        local target = targetAt(touchTargets, two, three)
        if target then
          if target.action == "quit" then return end
          if target.action == "next" then
            if game.phase == "result" then M.nextRound(game) end
          elseif target.action == "hit" or target.action == "stand" then
            if game.phase == "play" and game.current == target.player then
              if target.action == "hit" then M.hit(game) else M.stand(game) end
            else
              game.message = "Wait for your turn."
            end
          end
          if not refresh() then return end
        end
      end
    elseif event == "monitor_resize" then
      -- The monitor changed size or scale. Keep using it; only a detach needs
      -- another scan. Reconfiguring here generated more resize events.
      if not refresh() then return end
    elseif event == "peripheral" or event == "peripheral_detach" then
      monitor, monitorName = nil, nil
      local found, name = findMonitor(ctx)
      if found and configureMonitor(found) then
        monitor, monitorName = found, name
      end
      if not monitor and count > 1 then
        ui.message({ "The monitor is disconnected.", "",
          "Reconnect it and restart Blackjack for a multiplayer table." }, "Blackjack")
        return
      end
      if not refresh() then return end
    end
  end
end

return M
