-- Battleship : two Slate computers over the in-game modem network.
--
-- The host owns the fleets and resolves every shot. The challenger joins from
-- the Slate Web catalogue; neither computer uses the real internet.
local M = {
  name = "Battleship",
  description = "online two-player Battleship over Slate Web",
  guiWidth = 54,
  guiHeight = 19,
}

local C = colors or {}
local SIZE = 8
local SHIPS = {
  { name = "Carrier", size = 5 },
  { name = "Battleship", size = 4 },
  { name = "Cruiser", size = 3 },
  { name = "Submarine", size = 3 },
  { name = "Destroyer", size = 2 },
}

local function blankGrid(value)
  local grid = {}
  for y = 1, SIZE do
    grid[y] = {}
    for x = 1, SIZE do grid[y][x] = value end
  end
  return grid
end

local function placeFleet()
  local grid = blankGrid(nil)
  local ships = {}
  for _, spec in ipairs(SHIPS) do
    local placed = false
    for _ = 1, 400 do
      local horizontal = math.random(2) == 1
      local x = math.random(SIZE)
      local y = math.random(SIZE)
      local cells = {}
      local fits = true
      for step = 0, spec.size - 1 do
        local cx = x + (horizontal and step or 0)
        local cy = y + (horizontal and 0 or step)
        if cx < 1 or cx > SIZE or cy < 1 or cy > SIZE or grid[cy][cx] then
          fits = false
          break
        end
        cells[#cells + 1] = { x = cx, y = cy }
      end
      if fits then
        for _, cell in ipairs(cells) do grid[cell.y][cell.x] = #ships + 1 end
        ships[#ships + 1] = { name = spec.name, size = spec.size, cells = cells, hits = 0 }
        placed = true
        break
      end
    end
    if not placed then return placeFleet() end
  end
  return ships, grid
end

local function newBoard()
  local ships, grid = placeFleet()
  return {
    ships = ships,
    grid = grid,
    incoming = blankGrid(nil),
    shots = blankGrid(nil),
  }
end

local function otherIndex(game, index)
  for i, player in ipairs(game.players) do
    if i ~= index and player.token then return i end
  end
end

local function allSunk(player)
  for _, ship in ipairs(player.board.ships) do
    if ship.hits < ship.size then return false end
  end
  return true
end

function M.newGame()
  return {
    phase = "lobby",
    players = {},
    current = 1,
    winner = nil,
    message = "Waiting for a challenger...",
    round = 0,
  }
end

function M.addPlayer(game, name, token)
  if game.phase ~= "lobby" then return nil, "this battle has already started" end
  if #game.players >= 2 then return nil, "this battle is full" end
  for _, player in ipairs(game.players) do
    if player.token == token then return nil, "already in this battle" end
  end
  local player = {
    name = tostring(name or ("P" .. (#game.players + 1))):sub(1, 16),
    token = token,
    board = newBoard(),
  }
  game.players[#game.players + 1] = player
  game.message = player.name .. " joined"
  return player
end

function M.start(game)
  if #game.players < 2 then return nil, "a challenger is needed" end
  game.phase = "play"
  game.round = game.round + 1
  game.winner = nil
  game.current = math.random(2)
  game.message = game.players[game.current].name .. " fires first"
  return true
end

local function coordName(x, y)
  return string.char(64 + x) .. tostring(y)
end

function M.fire(game, token, x, y)
  if game.phase ~= "play" then return nil, "the battle is not running" end
  x, y = tonumber(x), tonumber(y)
  if not x or not y or x < 1 or x > SIZE or y < 1 or y > SIZE then
    return nil, "that square is off the board"
  end
  local attackerIndex = game.current
  local attacker = game.players[attackerIndex]
  if not attacker or attacker.token ~= token then return nil, "not your turn" end
  if attacker.board.shots[y][x] then return nil, "you already fired there" end
  local defenderIndex = otherIndex(game, attackerIndex)
  local defender = game.players[defenderIndex]
  if not defender then return nil, "there is no opponent" end
  local shipIndex = defender.board.grid[y][x]
  local hit = shipIndex ~= nil
  attacker.board.shots[y][x] = hit and "hit" or "miss"
  defender.board.incoming[y][x] = hit and "hit" or "miss"
  if hit then
    local ship = defender.board.ships[shipIndex]
    ship.hits = ship.hits + 1
    game.message = attacker.name .. " hits " .. coordName(x, y)
  else
    game.message = attacker.name .. " misses " .. coordName(x, y)
  end
  if allSunk(defender) then
    game.phase = "result"
    game.winner = attacker.name
    game.message = attacker.name .. " sinks the fleet and wins!"
    game.current = nil
    return true
  end
  game.current = defenderIndex
  return true
end

function M.rematch(game)
  if game.phase ~= "result" then return nil, "the battle is still running" end
  for _, player in ipairs(game.players) do player.board = newBoard() end
  game.phase = "play"
  game.round = game.round + 1
  game.winner = nil
  game.current = math.random(2)
  game.message = game.players[game.current].name .. " fires first"
  return true
end

function M.view(game, token)
  local viewerIndex
  for index, player in ipairs(game.players) do
    if player.token == token then viewerIndex = index end
  end
  local players = {}
  for index, player in ipairs(game.players) do
    players[index] = { name = player.name, sunk = allSunk(player) }
  end
  local own = blankGrid(nil)
  local enemy = blankGrid(nil)
  if viewerIndex then
    local player = game.players[viewerIndex]
    for y = 1, SIZE do
      for x = 1, SIZE do
        if player.board.grid[y][x] then own[y][x] = "ship" end
        if player.board.incoming[y][x] then own[y][x] = player.board.incoming[y][x] end
        if player.board.shots[y][x] then enemy[y][x] = player.board.shots[y][x] end
      end
    end
  end
  return {
    phase = game.phase,
    players = players,
    current = game.current,
    yourIndex = viewerIndex,
    own = own,
    enemy = enemy,
    winner = game.winner,
    message = game.message,
    round = game.round,
  }
end

M.SIZE = SIZE
M.blankGrid = blankGrid
M.placeFleet = placeFleet
M.allSunk = allSunk
M.coordName = coordName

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

local GLYPH = { ["ship"] = "##", hit = "XX", miss = "oo", unknown = "~~" }

local function drawGrid(surface, x, y, title, grid, enemy, cursor, active)
  put(surface, x, y, title, C.yellow, C.black)
  for column = 1, SIZE do
    put(surface, x + 2 + (column - 1) * 2, y + 1,
      string.char(64 + column), C.lightGray, C.black)
  end
  for row = 1, SIZE do
    put(surface, x, y + 1 + row, tostring(row), C.lightGray, C.black)
    for column = 1, SIZE do
      local value = grid[row][column] or (enemy and "unknown" or "water")
      local mark = GLYPH[value] or "~~"
      local background = value == "hit" and C.red or (value == "miss" and C.blue or C.blue)
      local foreground = value == "hit" and C.white or (value == "miss" and C.lightGray or C.gray)
      if enemy and cursor and cursor.x == column and cursor.y == row then
        background = active and C.yellow or C.gray
        foreground = C.black
      end
      put(surface, x + 2 + (column - 1) * 2, y + 1 + row, mark, foreground, background)
    end
  end
end

local function drawGame(ui, view, cursor, active)
  local width = term.getSize()
  width = tonumber(width) or 1
  ui.clear(C.blue or C.black)
  ui.bar(1, " BATTLESHIP   " .. tostring(view.message or ""), C.yellow, C.black)
  local left = "Your fleet"
  local right = "Enemy waters"
  if view.phase == "result" then right = "Battle over" end
  drawGrid(term, 1, 3, left, view.own, false, nil, false)
  drawGrid(term, 23, 3, right, view.enemy, true, cursor, active)
  ui.text(1, 13, "You: " .. tostring(view.players[view.yourIndex] and view.players[view.yourIndex].name or "?"),
    C.white, C.blue)
  ui.text(1, 14, "Turn: " .. tostring(view.current and view.players[view.current]
    and view.players[view.current].name or "nobody"), C.lightGray, C.blue)
  for index, player in ipairs(view.players or {}) do
    ui.text(1, 14 + index, player.name .. (player.sunk and "  SUNK" or ""),
      player.sunk and C.red or C.white, C.blue)
  end
  if view.phase == "result" then
    ui.text(1, 17, "R rematch   Q quit", C.white, C.blue)
  else
    ui.text(1, 17, "Arrows aim   Enter fire   Q quit", C.white, C.blue)
  end
  ui.footer(view.phase == "result" and "R REMATCH   Q QUIT" or "ENTER FIRE   Q QUIT")
end

local function handlerFor(game)
  return {
    battleship = function(action, args)
      if action == "join" then
        local player, err = M.addPlayer(game, args.name, args.token)
        if not player then return { error = err } end
        return { ok = true, state = M.view(game, args.token) }
      elseif action == "state" then
        local found = false
        for _, player in ipairs(game.players) do
          if player.token == args.token then found = true end
        end
        if not found then return { error = "you are not in this battle" } end
        return { state = M.view(game, args.token) }
      elseif action == "act" then
        local ok, err = M.fire(game, args.token, args.x, args.y)
        if not ok then return { error = err } end
        return { state = M.view(game, args.token) }
      end
      return { error = "unknown battleship request" }
    end,
  }
end

local function hostLobby(ui, web, game, ctx)
  web.offers = { { key = "battleship", name = "Battleship" } }
  web.showPage = false
  web.handlers = handlerFor(game)
  web.open()
  while game.phase == "lobby" do
    ui.clear(C.blue or C.black)
    ui.bar(1, " BATTLESHIP LOBBY", C.yellow, C.black)
    ui.text(2, 3, "Host: " .. tostring(ctx.account and ctx.account.name or "?"), C.white, C.blue)
    for index, player in ipairs(game.players) do
      ui.text(2, 4 + index, index .. ". " .. player.name, C.white, C.blue)
    end
    ui.text(2, 9, "A challenger joins from the in-game Slate Web.", C.lightGray, C.blue)
    ui.footer("S start   Q close")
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
  web.offers = nil
  return true
end

local function hostGame(ui, web, game)
  local cursor = { x = 1, y = 1 }
  while true do
    local ownTurn = game.phase == "play" and game.current == 1
    drawGame(ui, M.view(game, "host"), cursor, ownTurn)
    local event, a, b, c, message = os.pullEventRaw()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then break end
      if game.phase == "result" and a == ui.keys.r then M.rematch(game)
      elseif ownTurn then
        if a == ui.keys.left then cursor.x = math.max(1, cursor.x - 1)
        elseif a == ui.keys.right then cursor.x = math.min(SIZE, cursor.x + 1)
        elseif a == ui.keys.up then cursor.y = math.max(1, cursor.y - 1)
        elseif a == ui.keys.down then cursor.y = math.min(SIZE, cursor.y + 1)
        elseif a == ui.keys.enter then
          M.fire(game, "host", cursor.x, cursor.y)
        end
      end
    elseif event == "modem_message" and type(message) == "table" then
      local reply = web.serve(nil, nil, message)
      if reply then web.sendReplies(reply) end
    end
  end
  web.offers, web.handlers = nil, nil
  return true
end

local function clientGame(ui, web, hostSite, token)
  local view, err
  local cursor = { x = 1, y = 1 }
  local function refresh()
    local result, why = web.ask(hostSite.server, "battleship", "state", { token = token }, 3)
    if result and result.state then view, err = result.state, nil
    else err = why or (result and result.error) or "the host did not answer" end
  end
  refresh()
  -- Keep one poll timer alive. Starting it inside the loop on every key/drag
  -- left stale timers ahead of the current one, so state stopped refreshing.
  local timer = os.startTimer(1)
  while true do
    if view then
      local active = view.phase == "play" and view.yourIndex == view.current
      drawGame(ui, view, cursor, active)
      if err then ui.text(1, 16, tostring(err), C.red, C.blue) end
    else
      ui.clear(C.blue or C.black)
      ui.bar(1, " BATTLESHIP", C.yellow, C.black)
      ui.text(2, 3, "Waiting for the host...", C.white, C.blue)
      ui.text(2, 4, tostring(err or ""), C.red, C.blue)
      ui.footer("Q leave")
    end
    local event, a = os.pullEvent()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then break end
      if view and view.phase == "play" and view.yourIndex == view.current then
        if a == ui.keys.left then cursor.x = math.max(1, cursor.x - 1)
        elseif a == ui.keys.right then cursor.x = math.min(SIZE, cursor.x + 1)
        elseif a == ui.keys.up then cursor.y = math.max(1, cursor.y - 1)
        elseif a == ui.keys.down then cursor.y = math.min(SIZE, cursor.y + 1)
        elseif a == ui.keys.enter then
          -- The ask may consume the pending poll timer; start a fresh one.
          timer = nil
          local result, why = web.ask(hostSite.server, "battleship", "act",
            { token = token, x = cursor.x, y = cursor.y }, 3)
          timer = os.startTimer(1)
          if result and result.state then view = result.state else err = why end
        end
      end
    elseif event == "timer" and a == timer then
      refresh()
      timer = os.startTimer(1)
    end
  end
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  if web.open() == 0 then
    ui.message({ "Battleship is online-only.", "", "Attach a modem to use the in-game Slate Web." }, "Battleship")
    return
  end
  local choice = ui.menu("Battleship", { "Host a battle", "Join a battle", "Quit" },
    "enter choose   q back")
  if choice == 1 then
    local game = M.newGame()
    M.addPlayer(game, ctx.account and ctx.account.name or "host", "host")
    if not hostLobby(ui, web, game, ctx) then return end
    hostGame(ui, web, game)
    web.close()
  elseif choice == 2 then
    local hosts = {}
    for _, site in ipairs(web.catalog(2.5)) do
      if site.service == "battleship" then hosts[#hosts + 1] = site end
    end
    if #hosts == 0 then
      ui.message({ "No Battleship battles found on the Slate Web.", "",
        "The host must choose Host a battle first." }, "Battleship")
      return
    end
    local labels = {}
    for index, site in ipairs(hosts) do
      labels[index] = string.format("%s   %s", tostring(site.serverName or site.server),
        tostring(site.name or "Battleship"))
    end
    local pick = ui.menu("Join a battle", labels, "enter join   q back")
    if not pick then return end
    local hostSite = hosts[pick]
    local name = ctx.account and ctx.account.name or ("P" .. tostring(web.computerId()))
    local token = tostring(web.computerId()) .. "-" .. tostring(math.random(100000, 999999))
    local result, why = web.ask(hostSite.server, "battleship", "join",
      { name = name, token = token, pin = "" }, 4)
    if not result or result.error or not result.ok then
      ui.message({ "Could not join the battle.", "", tostring(why or (result and result.error) or "") }, "Battleship")
      return
    end
    clientGame(ui, web, hostSite, token)
    web.close()
  end
end

return M
