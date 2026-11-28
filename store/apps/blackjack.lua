-- Blackjack : one player on the computer, or a table of up to four on a monitor.
local M = {
  name = "Blackjack",
  description = "single player or a 1-4 player table on a monitor",
  guiWidth = 52,
  guiHeight = 19,
}

local C = colors or {}
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = {
  { key = "S", red = false },
  { key = "H", red = true },
  { key = "D", red = true },
  { key = "C", red = false },
}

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
    if not player.done and not isBlackjack(player.hand) then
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
  for _, player in ipairs(game.players) do
    player.hand = {}
    player.done = false
    player.result = nil
  end
  game.dealer = { hand = {}, hidden = true }
  for _ = 1, 2 do
    for _, player in ipairs(game.players) do
      addCard(player.hand, drawCard(game))
    end
    addCard(game.dealer.hand, drawCard(game))
  end
  game.round = game.round + 1
  game.phase = "play"
  game.message = "Dealing..."
  for _, player in ipairs(game.players) do
    if isBlackjack(player.hand) then player.done = true end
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

local function put(surface, x, y, text, foreground, background)
  local ok, width, height = pcall(function() return surface.getSize() end)
  width, height = tonumber(width), tonumber(height)
  if not ok or not width or not height or y < 1 or y > height then return end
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
  local small = height < 18
  local cardHeight = small and 3 or 5
  local tableLabel = monitorName and ("TABLE: " .. tostring(monitorName)) or "COMPUTER TABLE"

  term.setBackgroundColor(C.green or C.black)
  term.clear()
  bar(term, 1, width, " BLACKJACK", C.yellow, C.black)
  fill(term, 1, 2, width, " DEALER STANDS ON 17   ROUND " .. tostring(game.round)
    .. "   " .. tableLabel, C.lightGray, C.green)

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
  put(term, math.max(1, width - 11), playerY, "TOTAL " .. tostring(total(player.hand)),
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
      " WINS %d   LOSSES %d   PUSHES %d",
      player.wins, player.losses, player.pushes), C.lightGray, C.green)
  end

  local footer = game.phase == "result"
    and "SPACE/ENTER NEXT ROUND   Q QUIT"
    or "H HIT   S STAND   Q QUIT"
  bar(term, height, width, " " .. footer, C.black, C.lightGray)
end

local function drawMonitorLines(game, monitor, width, height)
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
    local line = string.format(" %sP%d %-4s %3d", active and ">" or " ", index,
      displayName, total(player.hand))
    if player.result then line = line .. " " .. player.result end
    fill(monitor, 1, row, math.max(1, tokenX - 1), line,
      active and C.black or C.white, active and C.yellow or C.green)
    drawTokens(monitor, tokenX, row, player.hand, false, width - tokenX + 1)
  end
  local footer = game.phase == "result"
    and "SPACE NEXT ROUND   Q QUIT"
    or (width < 34 and "H HIT  S STAND  Q QUIT" or "H HIT   S STAND   Q QUIT   PASS THE KEYBOARD")
  bar(monitor, height, width, " " .. footer, C.black, C.lightGray)
end

local function drawMonitor(game, monitor)
  local ok, width, height = pcall(function() return monitor.getSize() end)
  width, height = tonumber(width), tonumber(height)
  if not ok or not width or not height then return false end

  monitor.setBackgroundColor(C.green or C.black)
  monitor.clear()
  bar(monitor, 1, width, " BLACKJACK", C.yellow, C.black)
  put(monitor, 2, 2, "DEALER", C.yellow, C.green)
  put(monitor, math.max(1, width - 13), 2, "TOTAL " .. dealerTotalText(game),
    C.lightGray, C.green)
  drawHand(monitor, 2, 3, game.dealer.hand, game.dealer.hidden, true, width - 3)

  local count = #game.players
  local columns = count <= 2 and count or 2
  local rows = math.ceil(count / columns)
  local areaTop = 7
  local areaHeight = height - areaTop - 1
  local panelHeight = math.floor((areaHeight - (rows - 1)) / rows)
  local panelWidth = math.floor((width - 2 - (columns - 1)) / columns)
  if panelHeight < 4 or panelWidth < 18 then
    drawMonitorLines(game, monitor, width, height)
    return true
  end

  for index, player in ipairs(game.players) do
    local column = (index - 1) % columns
    local row = math.floor((index - 1) / columns)
    local x = 1 + column * (panelWidth + 1)
    local y = areaTop + row * (panelHeight + 1)
    local active = game.phase == "play" and game.current == index
    drawBox(monitor, x, y, panelWidth, panelHeight,
      active and C.yellow or C.gray, C.green)
    fill(monitor, x + 1, y + 1, panelWidth - 2,
      (active and " > " or "   ") .. (player.name or ("P" .. index)),
      active and C.yellow or C.white, C.green)
    put(monitor, x + math.max(1, panelWidth - 9), y + 1,
      "TOTAL " .. tostring(total(player.hand)), C.lightGray, C.green)
    if panelHeight >= 7 then
      drawHand(monitor, x + 1, y + 2, player.hand, false, true, panelWidth - 2)
    else
      drawTokens(monitor, x + 1, y + 2, player.hand, false, panelWidth - 2)
    end
    if player.result then
      local resultY = panelHeight >= 7 and y + 5 or y + 3
      put(monitor, x + 1, resultY, player.result, resultColour(player.result), C.green)
    end
  end

  local footer = game.phase == "result"
    and "SPACE NEXT ROUND   Q QUIT"
    or (width < 34 and "H HIT  S STAND  Q QUIT" or "H HIT   S STAND   Q QUIT   PASS THE KEYBOARD")
  bar(monitor, height, width, " " .. footer, C.black, C.lightGray)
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

local function configureMonitor(monitor)
  if not monitor then return false end
  pcall(monitor.setTextScale, 0.5)
  local ok, width, height = pcall(function() return monitor.getSize() end)
  return ok and tonumber(width) and tonumber(height)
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
    ui.text(2, 5, "One player works on the computer alone.", C.lightGray, C.green)
    local names = { "1 PLAYER  - computer", "2 PLAYERS - monitor table",
      "3 PLAYERS - monitor table", "4 PLAYERS - monitor table" }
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
  local function refresh()
    if monitor then
      local ok, alive = pcall(drawMonitor, game, monitor)
      if not ok or not alive then
        monitor, monitorName = nil, nil
        if count > 1 then
          ui.message({ "The monitor stopped responding.", "",
            "Reconnect it and restart Blackjack for a multiplayer table." }, "Blackjack")
          return false
        end
      end
    end
    drawComputer(game, monitorName)
    return true
  end

  if not refresh() then return end
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "key" then
      if value == keys.q or value == keys.escape then return end
      if game.phase == "result" then
        if value == keys.space or value == keys.enter then M.nextRound(game) end
      elseif game.phase == "play" then
        if value == keys.h then M.hit(game)
        elseif value == keys.s then M.stand(game) end
      end
      if not refresh() then return end
    elseif event == "monitor_resize" or event == "peripheral" or event == "peripheral_detach" then
      if value == monitorName then monitor, monitorName = nil, nil end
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
