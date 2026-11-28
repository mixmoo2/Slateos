-- Poker : online 5-card draw and 7-card stud over the in-game Slate Web.
--
-- The host runs the table. Other computers join through the modem catalogue,
-- so this never touches the real internet.
local M = {
  name = "Poker",
  description = "online 5-card draw and 7-card stud over Slate Web",
  guiWidth = 56,
  guiHeight = 19,
}

local C = colors or {}
local RANKS = { "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A" }
local SUITS = { "S", "H", "D", "C" }
local VALUE = {}
for index, rank in ipairs(RANKS) do VALUE[rank] = index + 1 end
local RAISE = 5
local ANTE = 1
local START_CHIPS = 100

local function shuffle(deck)
  for index = #deck, 2, -1 do
    local other = math.random(index)
    deck[index], deck[other] = deck[other], deck[index]
  end
end

local function newDeck()
  local deck = {}
  for _ = 1, 6 do
    for _, suit in ipairs(SUITS) do
      for _, rank in ipairs(RANKS) do
        deck[#deck + 1] = { rank = rank, suit = suit }
      end
    end
  end
  shuffle(deck)
  return deck
end

local function draw(game, down)
  if #game.deck < 1 then game.deck = newDeck() end
  local card = table.remove(game.deck)
  card.down = down and true or false
  return card
end

local function cardLabel(card)
  if not card then return "??" end
  return tostring(card.rank) .. tostring(card.suit)
end

local function sortedRanks(cards)
  local ranks = {}
  for _, card in ipairs(cards) do ranks[#ranks + 1] = VALUE[card.rank] end
  table.sort(ranks, function(a, b) return a > b end)
  return ranks
end

-- A comparable five-card hand: category first, then kickers.
local function evaluate5(cards)
  local ranks = sortedRanks(cards)
  local counts = {}
  for _, value in ipairs(ranks) do counts[value] = (counts[value] or 0) + 1 end
  local groups = {}
  for value, count in pairs(counts) do groups[#groups + 1] = { value = value, count = count } end
  table.sort(groups, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.value > b.value
  end)

  local flush = true
  for index = 2, #cards do
    if cards[index].suit ~= cards[1].suit then flush = false end
  end

  local straight = false
  local high = ranks[1]
  local unique = {}
  for _, value in ipairs(ranks) do
    if #unique == 0 or unique[#unique] ~= value then unique[#unique + 1] = value end
  end
  if #unique == 5 then
    if unique[1] - unique[5] == 4 then
      straight = true
      high = unique[1]
    elseif unique[1] == 14 and unique[2] == 5 then
      straight = true
      high = 5
    end
  end

  local category, name
  if straight and flush then
    category, name = 8, "straight flush"
    return { category = category, ranks = { high }, name = name }
  elseif groups[1].count == 4 then
    category, name = 7, "four of a kind"
    return { category = category, ranks = { groups[1].value, groups[2].value }, name = name }
  elseif groups[1].count == 3 and groups[2] and groups[2].count == 2 then
    category, name = 6, "full house"
    return { category = category, ranks = { groups[1].value, groups[2].value }, name = name }
  elseif flush then
    category, name = 5, "flush"
    return { category = category, ranks = ranks, name = name }
  elseif straight then
    category, name = 4, "straight"
    return { category = category, ranks = { high }, name = name }
  elseif groups[1].count == 3 then
    category, name = 3, "three of a kind"
    local kickers = {}
    for _, value in ipairs(ranks) do
      if value ~= groups[1].value then kickers[#kickers + 1] = value end
    end
    return { category = category, ranks = { groups[1].value, kickers[1], kickers[2] }, name = name }
  elseif groups[1].count == 2 and groups[2] and groups[2].count == 2 then
    category, name = 2, "two pair"
    local kicker
    for _, value in ipairs(ranks) do
      if value ~= groups[1].value and value ~= groups[2].value then kicker = value; break end
    end
    return { category = category,
      ranks = { math.max(groups[1].value, groups[2].value),
        math.min(groups[1].value, groups[2].value), kicker }, name = name }
  elseif groups[1].count == 2 then
    category, name = 1, "pair"
    local kickers = {}
    for _, value in ipairs(ranks) do
      if value ~= groups[1].value then kickers[#kickers + 1] = value end
    end
    return { category = category,
      ranks = { groups[1].value, kickers[1], kickers[2], kickers[3] }, name = name }
  end
  return { category = 0, ranks = ranks, name = "high card" }
end

local function compareHands(left, right)
  if left.category ~= right.category then
    return left.category > right.category and 1 or -1
  end
  for index = 1, math.max(#left.ranks, #right.ranks) do
    local a, b = left.ranks[index] or 0, right.ranks[index] or 0
    if a ~= b then return a > b and 1 or -1 end
  end
  return 0
end

local function bestHand(cards)
  if #cards == 5 then return evaluate5(cards) end
  local best
  local combo = {}
  local function choose(start, left)
    if left == 0 then
      local hand = evaluate5(combo)
      if not best or compareHands(hand, best) > 0 then best = hand end
      return
    end
    for index = start, #cards - left + 1 do
      combo[#combo + 1] = cards[index]
      choose(index + 1, left - 1)
      combo[#combo] = nil
    end
  end
  choose(1, 5)
  return best
end

local function active(game, player)
  return player and not player.folded and not player.out
end

local function activeCount(game)
  local count = 0
  for _, player in ipairs(game.players) do
    if active(game, player) then count = count + 1 end
  end
  return count
end

local function firstActive(game, after, skipBroke)
  local count = #game.players
  for offset = 1, count do
    local index = ((after + offset - 1) % count) + 1
    local player = game.players[index]
    if active(game, player) and not (skipBroke and player.chips <= 0) then return index end
  end
end

local function needsAction(game, player)
  if not active(game, player) then return false end
  -- A player who put in every last chip is all-in; without side pots there is
  -- nothing more for them to answer.
  if player.chips <= 0 then return false end
  return not player.acted or player.bet < game.bet
end

local function nextActive(game)
  local count = #game.players
  for offset = 1, count do
    local index = ((game.current + offset - 1) % count) + 1
    if needsAction(game, game.players[index]) then
      game.current = index
      return true
    end
  end
  return false
end

local function addPot(game)
  for _, player in ipairs(game.players) do
    game.pot = game.pot + (player.bet or 0)
    player.bet = 0
  end
end

local function showdown(game)
  local winners, best = {}, nil
  for _, player in ipairs(game.players) do
    if active(game, player) then
      local hand = bestHand(player.cards)
      player.hand = hand
      if not best or compareHands(hand, best) > 0 then
        best = hand
        winners = { player }
      elseif compareHands(hand, best) == 0 then
        winners[#winners + 1] = player
      end
    end
  end
  game.phase = "result"
  if not best then
    game.message = "No hand was left."
    return
  end
  local share = math.floor(game.pot / #winners)
  local extra = game.pot % #winners
  for index, player in ipairs(winners) do
    player.chips = player.chips + share + (index <= extra and 1 or 0)
    player.winner = true
  end
  game.winner = {}
  for _, player in ipairs(winners) do game.winner[#game.winner + 1] = player.name end
  game.winningHand = best.name
  game.message = table.concat(game.winner, ", ") .. " win with " .. best.name
    .. " - pot D" .. tostring(game.pot)
  game.pot = 0
  game.current = nil
end

local function endStreet(game)
  addPot(game)
  if activeCount(game) <= 1 then
    local survivor = nil
    for _, player in ipairs(game.players) do
      if active(game, player) then survivor = player end
    end
    if survivor then
      survivor.chips = survivor.chips + game.pot
      game.message = survivor.name .. " takes the pot"
      game.winner = { survivor.name }
      game.phase = "result"
      game.current = nil
      game.pot = 0
    else
      showdown(game)
    end
    return
  end

  if game.mode == "draw" then
    if game.stage == 1 then
      game.phase = "draw"
      game.stage = 2
      game.current = firstActive(game, game.dealer)
      game.message = game.players[game.current].name .. " may draw"
    else
      showdown(game)
    end
    return
  end

  if game.stage < 5 then
    for _, player in ipairs(game.players) do
      if active(game, player) then player.cards[#player.cards + 1] = draw(game, false) end
    end
    game.stage = game.stage + 1
    game.phase = "bet"
    game.bet = 0
    for _, player in ipairs(game.players) do
      player.bet = 0
      player.acted = false
    end
    game.current = firstActive(game, game.dealer, true)
    if not game.current then
      showdown(game)
      return
    end
    game.message = "Street " .. tostring(game.stage) .. " - " .. game.players[game.current].name .. " to act"
  else
    showdown(game)
  end
end

local function advanceBet(game)
  if activeCount(game) <= 1 then endStreet(game); return end
  if not nextActive(game) then endStreet(game) end
end

local function startStreet(game)
  game.phase = "bet"
  game.bet = 0
  for _, player in ipairs(game.players) do
    player.bet = 0
    player.acted = false
  end
  game.current = firstActive(game, game.dealer, true)
  if not game.current then
    showdown(game)
    return
  end
  game.message = game.players[game.current].name .. " to act"
end

local function startRound(game)
  game.round = game.round + 1
  game.pot = 0
  game.stage = 1
  game.winner = nil
  game.winningHand = nil
  game.message = "Dealing..."
  game.dealer = (game.dealer % #game.players) + 1
  for _, player in ipairs(game.players) do
    player.cards = {}
    player.bet = 0
    player.acted = false
    player.drawn = false
    player.folded = false
    player.winner = false
    player.hand = nil
    if player.chips >= ANTE then
      player.chips = player.chips - ANTE
      game.pot = game.pot + ANTE
      player.out = false
    else
      player.out = true
    end
  end
  if activeCount(game) < 2 then
    game.phase = "over"
    game.message = "Not enough players with diamonds."
    return
  end
  game.deck = newDeck()
  local cards = game.mode == "draw" and 5 or 3
  for _ = 1, cards do
    for _, player in ipairs(game.players) do
      if not player.out then
        local down = game.mode == "draw" or _ <= 2
        player.cards[#player.cards + 1] = draw(game, down)
      end
    end
  end
  startStreet(game)
end

function M.newGame(mode, maxPlayers)
  mode = mode == "stud" and "stud" or "draw"
  return {
    mode = mode,
    maxPlayers = math.max(2, math.min(4, tonumber(maxPlayers) or 4)),
    players = {},
    phase = "lobby",
    deck = {},
    pot = 0,
    round = 0,
    dealer = 0,
    stage = 1,
    bet = 0,
    current = nil,
    winner = nil,
    winningHand = nil,
    message = "Waiting for players...",
  }
end

function M.addPlayer(game, name, token)
  if game.phase ~= "lobby" then return nil, "the game has already started" end
  if #game.players >= game.maxPlayers then return nil, "the table is full" end
  for _, player in ipairs(game.players) do
    if player.token == token then return nil, "already at the table" end
  end
  local player = {
    name = tostring(name or ("P" .. (#game.players + 1))):sub(1, 16),
    token = token,
    chips = START_CHIPS,
    cards = {},
    bet = 0,
    acted = false,
    folded = false,
    out = false,
  }
  game.players[#game.players + 1] = player
  game.message = player.name .. " joined"
  return player
end

function M.start(game)
  if #game.players < 2 then return nil, "at least two players are needed" end
  game.phase = "play"
  startRound(game)
  return true
end

function M.nextRound(game)
  if game.phase == "result" or game.phase == "over" then
    if game.phase == "over" then return nil, "the game is over" end
    startRound(game)
    return true
  end
end

function M.betAction(game, token, kind)
  if game.phase ~= "bet" or not game.current then return nil, "not a betting turn" end
  local player = game.players[game.current]
  if player.token ~= token then return nil, "not your turn" end
  local toCall = game.bet - player.bet
  if kind == "fold" then
    player.folded = true
    game.message = player.name .. " folds"
  elseif kind == "check" then
    if toCall > 0 then return nil, "there is a bet to call" end
    game.message = player.name .. " checks"
  elseif kind == "call" then
    local pay = math.min(toCall, player.chips)
    player.chips = player.chips - pay
    player.bet = player.bet + pay
    game.message = player.name .. " calls " .. tostring(pay)
  elseif kind == "raise" then
    local needed = toCall + RAISE
    if player.chips < needed then return nil, "not enough diamonds to raise" end
    player.chips = player.chips - needed
    player.bet = player.bet + needed
    game.bet = game.bet + RAISE
    for _, other in ipairs(game.players) do
      if other ~= player and active(game, other) then other.acted = false end
    end
    game.message = player.name .. " raises to " .. tostring(game.bet)
  else
    return nil, "unknown bet"
  end
  player.acted = true
  advanceBet(game)
  return true
end

function M.drawAction(game, token, discard)
  if game.phase ~= "draw" or not game.current then return nil, "not a draw turn" end
  local player = game.players[game.current]
  if player.token ~= token then return nil, "not your turn" end
  local remove = {}
  for _, index in ipairs(discard or {}) do
    index = tonumber(index)
    if index and index >= 1 and index <= #player.cards and not remove[index] then
      remove[index] = true
    end
  end
  local kept = {}
  for index, card in ipairs(player.cards) do
    if not remove[index] then kept[#kept + 1] = card end
  end
  player.cards = kept
  while #player.cards < 5 do player.cards[#player.cards + 1] = draw(game, false) end
  player.drawn = true
  game.message = player.name .. " draws " .. tostring(#(discard or {}))
  local count = #game.players
  for offset = 1, count do
    local index = ((game.current + offset - 1) % count) + 1
    local nextPlayer = game.players[index]
    if active(game, nextPlayer) and not nextPlayer.drawn then
      game.current = index
      game.message = nextPlayer.name .. " may draw"
      return true
    end
  end
  startStreet(game)
  return true
end

function M.view(game, token)
  local viewerIndex
  local players = {}
  for index, player in ipairs(game.players) do
    if player.token == token then viewerIndex = index end
    local shown = {}
    if player.token == token or game.phase == "result" then
      for _, card in ipairs(player.cards) do shown[#shown + 1] = { rank = card.rank, suit = card.suit } end
    elseif game.mode == "stud" then
      for _, card in ipairs(player.cards) do
        if not card.down then shown[#shown + 1] = { rank = card.rank, suit = card.suit } end
      end
    end
    players[index] = {
      name = player.name,
      chips = player.chips,
      bet = player.bet,
      folded = player.folded,
      out = player.out,
      cards = shown,
      cardCount = #player.cards,
      winner = player.winner,
    }
  end
  local own = {}
  if viewerIndex then
    for _, card in ipairs(game.players[viewerIndex].cards) do
      own[#own + 1] = { rank = card.rank, suit = card.suit, down = card.down }
    end
  end
  return {
    mode = game.mode,
    phase = game.phase,
    maxPlayers = game.maxPlayers,
    players = players,
    pot = game.pot,
    current = game.current,
    yourIndex = viewerIndex,
    yourCards = own,
    message = game.message,
    round = game.round,
    stage = game.stage,
    bet = game.bet,
    winner = game.winner,
    winningHand = game.winningHand,
  }
end

M.evaluate5 = evaluate5
M.bestHand = bestHand
M.compareHands = compareHands
M.cardLabel = cardLabel

-- ---------------------------------------------------------------- drawing

local function put(surface, x, y, text, foreground, background)
  local ok, width, height = pcall(function() return surface.getSize() end)
  width, height = tonumber(width), tonumber(height)
  if not ok or not width or not height or y < 1 or y > height then return end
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

local function cardColour(card)
  if card and (card.suit == "H" or card.suit == "D") then return C.red end
  return C.black
end

local function drawToken(surface, x, y, card, selected)
  local text = selected and ("[" .. cardLabel(card) .. "*]") or ("[" .. cardLabel(card) .. "]")
  put(surface, x, y, text, cardColour(card), selected and C.yellow or C.white)
end

local function drawHandLine(surface, x, y, cards, selected)
  selected = selected or {}
  for index, card in ipairs(cards or {}) do
    drawToken(surface, x + (index - 1) * 5, y, card, selected[index])
  end
end

local function drawGame(ui, view, token, selection, localMode)
  local width, height = term.getSize()
  width, height = tonumber(width) or 1, tonumber(height) or 1
  ui.clear(C.green or C.black)
  ui.bar(1, " POKER   " .. (view.mode == "stud" and "7-CARD STUD" or "5-CARD DRAW"),
    C.yellow, C.black)
  ui.text(2, 2, "Pot D" .. tostring(view.pot) .. "   Round " .. tostring(view.round)
    .. "   " .. tostring(view.message or ""), C.white, C.green)
  local row = 4
  for index, player in ipairs(view.players or {}) do
    local active = view.current == index
    local line = string.format("%s %-14s  D%-4d %s", active and ">" or " ",
      player.name, player.chips, player.folded and "folded" or "")
    ui.fill(1, row, width, " " .. line, active and C.black or C.white,
      active and C.yellow or C.green)
    row = row + 1
  end
  row = row + 1
  ui.text(2, row, "Your hand:", C.lightGray, C.green)
  drawHandLine(term, 2, row + 1, view.yourCards or {}, selection)
  row = row + 3
  if view.phase == "draw" then
    if view.yourIndex == view.current then
      ui.text(2, row, "Tap 1-5 to mark discards, then Enter to draw.", C.white, C.green)
    else
      ui.text(2, row, "Waiting for " .. tostring(view.players[view.current] and view.players[view.current].name or "?"), C.lightGray, C.green)
    end
  elseif view.phase == "bet" then
    if view.yourIndex == view.current then
      ui.text(2, row, "F fold   C check/call   R raise 5", C.white, C.green)
    else
      ui.text(2, row, "Waiting for " .. tostring(view.players[view.current] and view.players[view.current].name or "?"), C.lightGray, C.green)
    end
  elseif view.phase == "result" then
    ui.text(2, row, "Winner: " .. table.concat(view.winner or {}, ", ")
      .. "  " .. tostring(view.winningHand or ""), C.yellow, C.green)
  elseif view.phase == "lobby" then
    ui.text(2, row, "Waiting for players. Host presses S to start.", C.white, C.green)
  end
  local footer
  if view.phase == "result" then
    footer = localMode and "SPACE NEXT ROUND   Q QUIT" or "WAITING FOR HOST   Q QUIT"
  elseif view.phase == "lobby" then
    footer = localMode and "S START   Q QUIT" or "WAITING FOR HOST   Q QUIT"
  else
    footer = "Q QUIT"
  end
  ui.footer(footer)
end

local function chooseFrom(ui, title, items, footer)
  return ui.menu(title, items, footer or "enter choose   q back")
end

local function hostLobby(ui, web, game, ctx)
  web.offers = { { key = "poker", name = "Poker - " ..
    (game.mode == "stud" and "7-card stud" or "5-card draw") } }
  web.showPage = false
  web.handlers = {
    poker = function(action, args, from)
      if action == "join" then
        local player, err = M.addPlayer(game, args.name, args.token)
        if not player then return { error = err } end
        return { ok = true, state = M.view(game, args.token) }
      elseif action == "state" then
        local player
        for _, one in ipairs(game.players) do
          if one.token == args.token then player = one end
        end
        if not player then return { error = "you are not at this table" } end
        return { state = M.view(game, args.token) }
      elseif action == "act" then
        local ok, err
        if args.kind == "draw" then
          ok, err = M.drawAction(game, args.token, args.discard)
        else
          ok, err = M.betAction(game, args.token, args.kind)
        end
        if not ok then return { error = err } end
        return { state = M.view(game, args.token) }
      end
      return { error = "unknown poker request" }
    end,
  }
  web.open()

  while game.phase == "lobby" do
    ui.clear(C.green)
    ui.bar(1, " POKER LOBBY   " .. (game.mode == "stud" and "7-CARD STUD" or "5-CARD DRAW"),
      C.yellow, C.black)
    ui.text(2, 3, "Host: " .. tostring(ctx.account and ctx.account.name or "?"), C.white, C.green)
    ui.text(2, 4, "Players " .. tostring(#game.players) .. "/" .. tostring(game.maxPlayers)
      .. "   100 diamonds each", C.lightGray, C.green)
    for index, player in ipairs(game.players) do
      ui.text(2, 5 + index, index .. ". " .. player.name, C.white, C.green)
    end
    ui.footer("S start   Q close table")
    local event, a, b, c, message = os.pullEventRaw()
    if event == "terminate" then return nil end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then
        web.offers, web.handlers = nil, nil
        return nil
      end
      if a == ui.keys.s then
        local ok, err = M.start(game)
        if not ok then game.message = tostring(err) end
      end
    elseif event == "modem_message" and type(message) == "table" then
      local reply = web.serve(nil, nil, message)
      if reply then web.sendReplies(reply) end
    end
  end
  -- The handler must stay installed while the client tables are playing. Only
  -- stop advertising new seats once the cards are dealt.
  web.offers = nil
  return true
end

local function hostGame(ui, web, game, ctx)
  local selection = {}
  while true do
    local hostTurn = game.current ~= nil
      and game.players[game.current]
      and game.players[game.current].token == "host"
    drawGame(ui, M.view(game, "host"), "host", selection, true)
    local event, a, b, c, message = os.pullEventRaw()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then break end
      if game.phase == "result" and (a == ui.keys.space or a == ui.keys.enter) then
        local ok, err = M.nextRound(game)
        if not ok then game.message = tostring(err) end
        selection = {}
      elseif game.phase == "bet" and hostTurn then
        if a == ui.keys.f then M.betAction(game, "host", "fold")
        elseif a == ui.keys.c then
          M.betAction(game, "host", game.bet > 0 and "call" or "check")
        elseif a == ui.keys.r then M.betAction(game, "host", "raise") end
      elseif game.phase == "draw" and hostTurn then
        local key = a
        local number = key >= 49 and key <= 57 and key - 48 or nil
        local hostPlayer = game.players[game.current]
        if number and number <= #hostPlayer.cards then
          selection[number] = not selection[number]
        elseif key == ui.keys.enter then
          local discard = {}
          for index in pairs(selection) do if selection[index] then discard[#discard + 1] = index end end
          M.drawAction(game, "host", discard)
          selection = {}
        end
      end
    elseif event == "modem_message" and type(message) == "table" then
      local reply = web.serve(nil, nil, message)
      if reply then web.sendReplies(reply) end
    end
    if game.phase == "over" then
      ui.message({ "The table is over.", "", game.message }, "Poker")
      break
    end
  end
  web.offers = nil
  web.handlers = nil
  return true
end

local function clientGame(ui, web, hostSite, token)
  local selection = {}
  local view
  local err
  local function refresh()
    local result, why = web.ask(hostSite.server, "poker", "state", { token = token }, 3)
    if result and result.state then
      view, err = result.state, nil
    else
      err = why or (result and result.error) or "the host did not answer"
    end
  end
  refresh()
  -- One poll timer for the whole loop. Starting a fresh timer on every key
  -- press left older timers queued, so the matching one was never reached.
  local timer = os.startTimer(1)
  while true do
    if view then
      drawGame(ui, view, token, selection, false)
      if err then ui.text(2, 3, tostring(err), C.red, C.green) end
    else
      ui.clear(C.green)
      ui.bar(1, " POKER", C.yellow, C.black)
      ui.text(2, 3, "Waiting for the host...", C.white, C.green)
      ui.text(2, 4, tostring(err or ""), C.red, C.green)
      ui.footer("Q leave")
    end
    local event, a = os.pullEvent()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then
        web.ask(hostSite.server, "poker", "act", { token = token, kind = "leave" }, 1)
        break
      end
      if view and view.phase == "bet" and view.yourIndex == view.current then
        local kind
        if a == ui.keys.f then kind = "fold"
        elseif a == ui.keys.c then kind = view.bet > 0 and "call" or "check"
        elseif a == ui.keys.r then kind = "raise" end
        if kind then
          -- Keep the poll timer alive even when this request consumes it.
          timer = nil
          local result, why = web.ask(hostSite.server, "poker", "act",
            { token = token, kind = kind }, 3)
          timer = os.startTimer(1)
          if result and result.state then view = result.state else err = why end
        end
      elseif view and view.phase == "draw" and view.yourIndex == view.current then
        local number = a >= 49 and a <= 57 and a - 48 or nil
        if number and number <= #(view.yourCards or {}) then
          selection[number] = not selection[number]
        elseif a == ui.keys.enter then
          local discard = {}
          for index in pairs(selection) do if selection[index] then discard[#discard + 1] = index end end
          timer = nil
          local result, why = web.ask(hostSite.server, "poker", "act",
            { token = token, kind = "draw", discard = discard }, 3)
          timer = os.startTimer(1)
          if result and result.state then view = result.state else err = why end
          selection = {}
        end
      end
    elseif event == "timer" and a == timer then
      refresh()
      timer = os.startTimer(1)
    end
  end
end

local function findPokerHosts(web)
  local hosts = {}
  for _, site in ipairs(web.catalog(2.5)) do
    if site.service == "poker" then hosts[#hosts + 1] = site end
  end
  return hosts
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  -- available() only counts modems after open() has scanned for them. Opening
  -- first is what actually detects an attached modem.
  if web.open() == 0 then
    ui.message({ "Poker is online-only.", "", "Attach a modem to use the in-game Slate Web." }, "Poker")
    return
  end

  local choice = ui.menu("Poker", { "Host a table", "Join a table", "Quit" },
    "enter choose   q back")
  if choice == 1 then
    local modePick = chooseFrom(ui, "Poker variant", { "5-card draw", "7-card stud", "Back" })
    if not modePick or modePick == 3 then return end
    local mode = modePick == 2 and "stud" or "draw"
    local maxPick = chooseFrom(ui, "Table size", { "2 players", "3 players", "4 players", "Back" })
    if not maxPick or maxPick == 4 then return end
    local maxPlayers = maxPick + 1
    local game = M.newGame(mode, maxPlayers)
    M.addPlayer(game, ctx.account and ctx.account.name or "host", "host")
    if not hostLobby(ui, web, game, ctx) then return end
    if not hostGame(ui, web, game, ctx) then return end
    web.close()
    return
  elseif choice == 2 then
    local hosts = findPokerHosts(web)
    if #hosts == 0 then
      ui.message({ "No Poker tables found on the Slate Web.", "",
        "The host must open Poker and choose Host a table." }, "Poker")
      return
    end
    local labels = {}
    for index, site in ipairs(hosts) do
      labels[index] = string.format("%s   %s", tostring(site.serverName or site.server),
        tostring(site.name or "Poker"))
    end
    local pick = ui.menu("Join a Poker table", labels, "enter join   q back")
    if not pick then return end
    local hostSite = hosts[pick]
    local name = ctx.account and ctx.account.name or ("P" .. tostring(web.computerId()))
    local token = tostring(web.computerId()) .. "-" .. tostring(math.random(100000, 999999))
    local result, why = web.ask(hostSite.server, "poker", "join",
      { name = name, token = token, pin = "" }, 4)
    if not result or result.error or not result.ok then
      ui.message({ "Could not join the table.", "", tostring(why or (result and result.error) or "") }, "Poker")
      return
    end
    clientGame(ui, web, hostSite, token)
    web.close()
  end
end

return M
