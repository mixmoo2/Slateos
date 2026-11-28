-- Chess : two Slate computers over the in-game modem network.
--
-- The host owns the board and validates every move. The challenger joins from
-- the Slate Web catalogue; the real internet is never used.
local M = {
  name = "Chess",
  description = "online two-player Chess over Slate Web",
  guiWidth = 54,
  guiHeight = 19,
}

local C = colors or {}
local FILES = "abcdefgh"

local function piece(color, kind)
  return { color = color, kind = kind }
end

local function inside(x, y)
  return x >= 1 and x <= 8 and y >= 1 and y <= 8
end

local function cloneBoard(board)
  local copy = {}
  for y = 1, 8 do
    copy[y] = {}
    for x = 1, 8 do
      local p = board[y][x]
      if p then copy[y][x] = { color = p.color, kind = p.kind } end
    end
  end
  return copy
end

local function initialState()
  local board = {}
  for y = 1, 8 do board[y] = {} end
  local back = { "r", "n", "b", "q", "k", "b", "n", "r" }
  for x = 1, 8 do
    board[1][x] = piece("w", back[x])
    board[2][x] = piece("w", "p")
    board[7][x] = piece("b", "p")
    board[8][x] = piece("b", back[x])
  end
  return {
    board = board,
    turn = "w",
    castle = { wK = true, wQ = true, bK = true, bQ = true },
    ep = nil,
    status = "playing",
    winner = nil,
    message = "White to move",
    last = nil,
  }
end

local function cloneState(state)
  return {
    board = cloneBoard(state.board),
    turn = state.turn,
    castle = {
      wK = state.castle.wK, wQ = state.castle.wQ,
      bK = state.castle.bK, bQ = state.castle.bQ,
    },
    ep = state.ep and { x = state.ep.x, y = state.ep.y } or nil,
    status = state.status,
    winner = state.winner,
    message = state.message,
    last = state.last and { fx = state.last.fx, fy = state.last.fy,
      tx = state.last.tx, ty = state.last.ty } or nil,
  }
end

local function findKing(board, color)
  for y = 1, 8 do
    for x = 1, 8 do
      local p = board[y][x]
      if p and p.color == color and p.kind == "k" then return x, y end
    end
  end
end

local function attacked(board, x, y, by)
  local function enemy(cx, cy)
    local p = board[cy] and board[cy][cx]
    return p and p.color == by
  end
  -- Pawns
  local dir = by == "w" and 1 or -1
  for dx = -1, 1, 2 do
    if enemy(x + dx, y - dir) then
      local p = board[y - dir][x + dx]
      if p.kind == "p" then return true end
    end
  end
  -- Knights
  for _, offset in ipairs({ { 1, 2 }, { 2, 1 }, { 2, -1 }, { 1, -2 },
    { -1, -2 }, { -2, -1 }, { -2, 1 }, { -1, 2 } }) do
    if enemy(x + offset[1], y + offset[2]) then
      local p = board[y + offset[2]][x + offset[1]]
      if p.kind == "n" then return true end
    end
  end
  -- King
  for dy = -1, 1 do
    for dx = -1, 1 do
      if not (dx == 0 and dy == 0) and enemy(x + dx, y + dy) then
        local p = board[y + dy][x + dx]
        if p.kind == "k" then return true end
      end
    end
  end
  -- Sliding pieces
  local directions = {
    { 1, 0, "r" }, { -1, 0, "r" }, { 0, 1, "r" }, { 0, -1, "r" },
    { 1, 1, "b" }, { 1, -1, "b" }, { -1, 1, "b" }, { -1, -1, "b" },
  }
  for _, direction in ipairs(directions) do
    local dx, dy, kind = direction[1], direction[2], direction[3]
    local cx, cy = x + dx, y + dy
    while inside(cx, cy) do
      local p = board[cy] and board[cy][cx]
      if p then
        if p.color == by and (p.kind == kind or p.kind == "q") then return true end
        break
      end
      cx, cy = cx + dx, cy + dy
    end
  end
  return false
end

local function inCheck(board, color)
  local x, y = findKing(board, color)
  if not x then return true end
  return attacked(board, x, y, color == "w" and "b" or "w")
end

local function addMove(moves, fx, fy, tx, ty, extra)
  if not inside(tx, ty) then return end
  local move = { fx = fx, fy = fy, tx = tx, ty = ty }
  if extra then for key, value in pairs(extra) do move[key] = value end end
  moves[#moves + 1] = move
end

local function pseudoMoves(state, x, y)
  local p = state.board[y] and state.board[y][x]
  if not p or p.color ~= state.turn then return {} end
  local moves = {}
  local board = state.board
  local color = p.color
  local function free(cx, cy)
    return not (board[cy] and board[cy][cx])
  end
  local function enemy(cx, cy)
    local other = board[cy] and board[cy][cx]
    return other and other.color ~= color
  end
  if p.kind == "p" then
    local dir = color == "w" and 1 or -1
    local startY = color == "w" and 2 or 7
    local promoY = color == "w" and 8 or 1
    if inside(x, y + dir) and free(x, y + dir) then
      if y + dir == promoY then
        addMove(moves, x, y, x, y + dir, { promotion = "q" })
      else
        addMove(moves, x, y, x, y + dir)
        if y == startY and free(x, y + 2 * dir) then addMove(moves, x, y, x, y + 2 * dir) end
      end
    end
    for dx = -1, 1, 2 do
      local tx, ty = x + dx, y + dir
      if inside(tx, ty) and enemy(tx, ty) then
        if ty == promoY then addMove(moves, x, y, tx, ty, { promotion = "q" })
        else addMove(moves, x, y, tx, ty) end
      elseif state.ep and state.ep.x == tx and state.ep.y == ty then
        addMove(moves, x, y, tx, ty, { ep = true })
      end
    end
  elseif p.kind == "n" then
    for _, offset in ipairs({ { 1, 2 }, { 2, 1 }, { 2, -1 }, { 1, -2 },
      { -1, -2 }, { -2, -1 }, { -2, 1 }, { -1, 2 } }) do
      local tx, ty = x + offset[1], y + offset[2]
      if inside(tx, ty) and (free(tx, ty) or enemy(tx, ty)) then addMove(moves, x, y, tx, ty) end
    end
  elseif p.kind == "k" then
    for dy = -1, 1 do
      for dx = -1, 1 do
        if not (dx == 0 and dy == 0) then
          local tx, ty = x + dx, y + dy
          if inside(tx, ty) and (free(tx, ty) or enemy(tx, ty)) then addMove(moves, x, y, tx, ty) end
        end
      end
    end
    if not inCheck(board, color) then
      local enemyColor = color == "w" and "b" or "w"
      if color == "w" and x == 5 and y == 1 then
        if state.castle.wK and not board[1][6] and not board[1][7]
          and board[1][8] and board[1][8].kind == "r" and board[1][8].color == "w"
          and not attacked(board, 6, 1, enemyColor) and not attacked(board, 7, 1, enemyColor) then
          addMove(moves, 5, 1, 7, 1, { castle = "K" })
        end
        if state.castle.wQ and not board[1][4] and not board[1][3] and not board[1][2]
          and board[1][1] and board[1][1].kind == "r" and board[1][1].color == "w"
          and not attacked(board, 4, 1, enemyColor) and not attacked(board, 3, 1, enemyColor) then
          addMove(moves, 5, 1, 3, 1, { castle = "Q" })
        end
      elseif color == "b" and x == 5 and y == 8 then
        if state.castle.bK and not board[8][6] and not board[8][7]
          and board[8][8] and board[8][8].kind == "r" and board[8][8].color == "b"
          and not attacked(board, 6, 8, enemyColor) and not attacked(board, 7, 8, enemyColor) then
          addMove(moves, 5, 8, 7, 8, { castle = "K" })
        end
        if state.castle.bQ and not board[8][4] and not board[8][3] and not board[8][2]
          and board[8][1] and board[8][1].kind == "r" and board[8][1].color == "b"
          and not attacked(board, 4, 8, enemyColor) and not attacked(board, 3, 8, enemyColor) then
          addMove(moves, 5, 8, 3, 8, { castle = "Q" })
        end
      end
    end
  else
    local rays
    if p.kind == "r" then rays = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
    elseif p.kind == "b" then rays = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }
    else rays = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
      { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } end
    for _, ray in ipairs(rays) do
      local tx, ty = x + ray[1], y + ray[2]
      while inside(tx, ty) do
        local other = board[ty] and board[ty][tx]
        if not other then addMove(moves, x, y, tx, ty)
        else
          if other.color ~= color then addMove(moves, x, y, tx, ty) end
          break
        end
        tx, ty = tx + ray[1], ty + ray[2]
      end
    end
  end
  return moves
end

local function applyMove(state, move)
  local nextState = cloneState(state)
  local board = nextState.board
  local p = board[move.fy][move.fx]
  if not p then return nextState end
  local captured = board[move.ty][move.tx]
  if move.ep then
    captured = board[move.fy][move.tx]
    board[move.fy][move.tx] = nil
  end
  board[move.fy][move.fx] = nil
  board[move.ty][move.tx] = p
  if move.promotion and p.kind == "p" then p.kind = move.promotion end
  if move.castle == "K" then
    if p.color == "w" then board[1][6], board[1][8] = board[1][8], nil
    else board[8][6], board[8][8] = board[8][8], nil end
  elseif move.castle == "Q" then
    if p.color == "w" then board[1][4], board[1][1] = board[1][1], nil
    else board[8][4], board[8][1] = board[8][1], nil end
  end
  if p.kind == "k" then
    if p.color == "w" then nextState.castle.wK, nextState.castle.wQ = false, false
    else nextState.castle.bK, nextState.castle.bQ = false, false end
  end
  if p.kind == "r" then
    if move.fx == 1 and move.fy == 1 then nextState.castle.wQ = false end
    if move.fx == 8 and move.fy == 1 then nextState.castle.wK = false end
    if move.fx == 1 and move.fy == 8 then nextState.castle.bQ = false end
    if move.fx == 8 and move.fy == 8 then nextState.castle.bK = false end
  end
  if captured and captured.kind == "r" then
    if move.tx == 1 and move.ty == 1 then nextState.castle.wQ = false end
    if move.tx == 8 and move.ty == 1 then nextState.castle.wK = false end
    if move.tx == 1 and move.ty == 8 then nextState.castle.bQ = false end
    if move.tx == 8 and move.ty == 8 then nextState.castle.bK = false end
  end
  nextState.ep = nil
  if p.kind == "p" and math.abs(move.ty - move.fy) == 2 then
    nextState.ep = { x = move.fx, y = (move.fy + move.ty) / 2 }
  end
  nextState.turn = state.turn == "w" and "b" or "w"
  nextState.last = { fx = move.fx, fy = move.fy, tx = move.tx, ty = move.ty }
  return nextState
end

local function legalMoves(state, color)
  color = color or state.turn
  local oldTurn = state.turn
  state.turn = color
  local moves = {}
  for y = 1, 8 do
    for x = 1, 8 do
      local p = state.board[y][x]
      if p and p.color == color then
        for _, move in ipairs(pseudoMoves(state, x, y)) do
          local after = applyMove(state, move)
          if not inCheck(after.board, color) then moves[#moves + 1] = move end
        end
      end
    end
  end
  state.turn = oldTurn
  return moves
end

local function finishStatus(state)
  local moves = legalMoves(state, state.turn)
  if #moves > 0 then
    state.message = (state.turn == "w" and "White" or "Black") .. " to move"
    if inCheck(state.board, state.turn) then state.message = state.message .. " - check" end
    return
  end
  if inCheck(state.board, state.turn) then
    state.status = "checkmate"
    state.winner = state.turn == "w" and "Black" or "White"
    state.message = state.winner .. " wins by checkmate"
  else
    state.status = "stalemate"
    state.winner = nil
    state.message = "Stalemate"
  end
end

function M.initialState()
  return initialState()
end

function M.legalMoves(state, color)
  return legalMoves(state, color)
end

function M.inCheck(state, color)
  return inCheck(state.board, color)
end

function M.makeMove(state, fx, fy, tx, ty, promotion)
  if state.status ~= "playing" then return nil, "the game is over" end
  local chosen
  for _, move in ipairs(legalMoves(state, state.turn)) do
    if move.fx == fx and move.fy == fy and move.tx == tx and move.ty == ty then
      if not chosen or (move.promotion and move.promotion == promotion) then chosen = move end
    end
  end
  if not chosen then return nil, "that move is not legal" end
  local after = applyMove(state, chosen)
  state.board = after.board
  state.turn = after.turn
  state.castle = after.castle
  state.ep = after.ep
  state.last = after.last
  finishStatus(state)
  return true
end

function M.rematch(state)
  local fresh = initialState()
  for key, value in pairs(fresh) do state[key] = value end
  return true
end

function M.view(state, color)
  local board = {}
  for y = 1, 8 do
    board[y] = {}
    for x = 1, 8 do
      local p = state.board[y][x]
      if p then board[y][x] = { color = p.color, kind = p.kind } end
    end
  end
  return {
    board = board,
    turn = state.turn,
    yourColor = color,
    status = state.status,
    winner = state.winner,
    message = state.message,
    last = state.last,
  }
end

M.FILES = FILES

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

local LETTER = { k = "K", q = "Q", r = "R", b = "B", n = "N", p = "P" }

local function drawBoard(ui, view, cursor, selected, targets)
  local width = term.getSize()
  width = tonumber(width) or 1
  ui.clear(C.black)
  ui.bar(1, " CHESS   " .. tostring(view.message or ""), C.yellow, C.black)
  local x0, y0 = 2, 3
  for rank = 8, 1, -1 do
    local screenY = y0 + (8 - rank)
    put(term, x0 - 1, screenY, tostring(rank), C.lightGray, C.black)
    for file = 1, 8 do
      local p = view.board[rank][file]
      local square = ((file + rank) % 2 == 0) and C.gray or C.white
      local foreground = C.black
      if p then
        foreground = p.color == "w" and C.white or C.black
        if p.color == "w" and square == C.white then foreground = C.black end
      end
      local text = p and (" " .. LETTER[p.kind] .. " ") or "   "
      if p and p.color == "b" then text = " " .. LETTER[p.kind]:lower() .. " " end
      if selected and selected.x == file and selected.y == rank then
        square = C.yellow
      elseif targets and targets[rank] and targets[rank][file] then
        square = C.lime or C.green
        text = " * "
      end
      if cursor.x == file and cursor.y == rank then square = C.yellow end
      put(term, x0 + (file - 1) * 3, screenY, text, foreground, square)
    end
  end
  for file = 1, 8 do
    put(term, x0 + (file - 1) * 3 + 1, y0 + 8, FILES:sub(file, file), C.lightGray, C.black)
  end
  local side = 29
  put(term, side, 4, "You: " .. (view.yourColor == "w" and "White" or "Black"),
    C.white, C.black)
  put(term, side, 5, "Turn: " .. (view.turn == "w" and "White" or "Black"),
    C.lightGray, C.black)
  if view.status == "checkmate" then
    put(term, side, 7, tostring(view.winner) .. " wins", C.yellow, C.black)
  elseif view.status == "stalemate" then
    put(term, side, 7, "Stalemate", C.lightGray, C.black)
  else
    put(term, side, 7, "Arrows move", C.lightGray, C.black)
    put(term, side, 8, "Enter select/move", C.lightGray, C.black)
    put(term, side, 9, "Q quit", C.lightGray, C.black)
  end
  if view.status == "playing" then
    ui.footer("ENTER SELECT / MOVE   Q QUIT")
  else
    ui.footer("R REMATCH   Q QUIT")
  end
end

local function moveTargets(state, x, y)
  local targets = {}
  for _, move in ipairs(legalMoves(state, state.turn)) do
    if move.fx == x and move.fy == y then
      targets[move.ty] = targets[move.ty] or {}
      targets[move.ty][move.tx] = true
    end
  end
  return targets
end

local function handlerFor(state)
  return {
    chess = function(action, args)
      if action == "join" then
        if #state.players >= 2 then return { error = "this game is full" } end
        if state.status ~= "lobby" then return { error = "this game has already started" } end
        if state.players[1] and state.players[1].token == args.token then
          return { error = "already in this game" }
        end
        state.players[#state.players + 1] = {
          name = tostring(args.name or "challenger"):sub(1, 16),
          token = args.token,
        }
        state.message = state.players[#state.players].name .. " joined"
        return { ok = true, state = M.view(state.game, "b") }
      elseif action == "state" then
        local found, color
        for index, player in ipairs(state.players) do
          if player.token == args.token then found = player; color = index == 1 and "w" or "b" end
        end
        if not found then return { error = "you are not in this game" } end
        return { state = M.view(state.game, color) }
      elseif action == "act" then
        local found, color
        for index, player in ipairs(state.players) do
          if player.token == args.token then found = player; color = index == 1 and "w" or "b" end
        end
        if not found then return { error = "you are not in this game" } end
        if state.status ~= "playing" then return { error = "the game has not started" } end
        if state.game.status ~= "playing" or state.game.turn ~= color then
          return { error = "not your turn" }
        end
        local ok, err = M.makeMove(state.game, args.fx, args.fy, args.tx, args.ty, args.promotion)
        if not ok then return { error = err } end
        return { state = M.view(state.game, color) }
      end
      return { error = "unknown chess request" }
    end,
  }
end

local function startGame(state)
  state.game = initialState()
  state.game.players = state.players
  state.status = "playing"
  state.message = "White to move"
end

local function hostLobby(ui, web, state, ctx)
  web.offers = { { key = "chess", name = "Chess" } }
  web.showPage = false
  web.handlers = handlerFor(state)
  web.open()
  while state.status == "lobby" do
    ui.clear(C.black)
    ui.bar(1, " CHESS LOBBY", C.yellow, C.black)
    ui.text(2, 3, "Host: " .. tostring(ctx.account and ctx.account.name or "?"), C.white, C.black)
    for index, player in ipairs(state.players) do
      ui.text(2, 4 + index, index .. ". " .. player.name, C.white, C.black)
    end
    ui.text(2, 9, "A challenger joins from the in-game Slate Web.", C.lightGray, C.black)
    ui.footer("S start   Q close")
    local event, a, b, c, message = os.pullEventRaw()
    if event == "terminate" then return nil end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then
        web.offers, web.handlers = nil, nil
        return nil
      end
      if a == ui.keys.s then
        if #state.players < 2 then
          state.message = "A challenger is needed."
        else
          startGame(state)
          state.status = "playing"
        end
      end
    elseif event == "modem_message" and type(message) == "table" then
      local reply = web.serve(nil, nil, message)
      if reply then web.sendReplies(reply) end
    end
  end
  web.offers = nil
  return true
end

local function hostGame(ui, web, state)
  local cursor = { x = 5, y = 2 }
  local selected
  while true do
    local hostTurn = state.game.status == "playing" and state.game.turn == "w"
    local targets = selected and moveTargets(state.game, selected.x, selected.y) or nil
    drawBoard(ui, M.view(state.game, "w"), cursor, selected, targets)
    local event, a, b, c, message = os.pullEventRaw()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then break end
      if state.game.status ~= "playing" and a == ui.keys.r then
        startGame(state)
        selected = nil
        cursor = { x = 5, y = 2 }
      elseif hostTurn then
        if a == ui.keys.left then cursor.x = math.max(1, cursor.x - 1)
        elseif a == ui.keys.right then cursor.x = math.min(8, cursor.x + 1)
        elseif a == ui.keys.up then cursor.y = math.min(8, cursor.y + 1)
        elseif a == ui.keys.down then cursor.y = math.max(1, cursor.y - 1)
        elseif a == ui.keys.enter then
          local p = state.game.board[cursor.y][cursor.x]
          if not selected then
            if p and p.color == "w" then selected = { x = cursor.x, y = cursor.y } end
          elseif selected.x == cursor.x and selected.y == cursor.y then
            selected = nil
          elseif p and p.color == "w" then
            selected = { x = cursor.x, y = cursor.y }
          else
            M.makeMove(state.game, selected.x, selected.y, cursor.x, cursor.y, "q")
            selected = nil
          end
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
  local cursor = { x = 5, y = 7 }
  local selected
  local function refresh()
    local result, why = web.ask(hostSite.server, "chess", "state", { token = token }, 3)
    if result and result.state then view, err = result.state, nil
    else err = why or (result and result.error) or "the host did not answer" end
  end
  refresh()
  -- A single persistent poll timer: recreating it after every arrow key made
  -- the old timers queue up and the state stopped updating.
  local timer = os.startTimer(1)
  while true do
    if view then
      local targets = selected and view.board and nil
      drawBoard(ui, view, cursor, selected, nil)
      if err then put(term, 29, 11, tostring(err), C.red, C.black) end
    else
      ui.clear(C.black)
      ui.bar(1, " CHESS", C.yellow, C.black)
      ui.text(2, 3, "Waiting for the host...", C.white, C.black)
      ui.text(2, 4, tostring(err or ""), C.red, C.black)
      ui.footer("Q leave")
    end
    local event, a = os.pullEvent()
    if event == "terminate" then break end
    if event == "key" then
      if a == ui.keys.q or a == ui.keys.escape then break end
      if view and view.status == "playing" and view.turn == view.yourColor then
        if a == ui.keys.left then cursor.x = math.max(1, cursor.x - 1)
        elseif a == ui.keys.right then cursor.x = math.min(8, cursor.x + 1)
        elseif a == ui.keys.up then cursor.y = math.min(8, cursor.y + 1)
        elseif a == ui.keys.down then cursor.y = math.max(1, cursor.y - 1)
        elseif a == ui.keys.enter then
          local p = view.board[cursor.y][cursor.x]
          if not selected then
            if p and p.color == view.yourColor then selected = { x = cursor.x, y = cursor.y } end
          elseif selected.x == cursor.x and selected.y == cursor.y then
            selected = nil
          elseif p and p.color == view.yourColor then
            selected = { x = cursor.x, y = cursor.y }
          else
            -- The ask can consume the pending timer; keep polling afterwards.
            timer = nil
            local result, why = web.ask(hostSite.server, "chess", "act", {
              token = token, fx = selected.x, fy = selected.y,
              tx = cursor.x, ty = cursor.y, promotion = "q",
            }, 3)
            timer = os.startTimer(1)
            if result and result.state then view = result.state else err = why end
            selected = nil
          end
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
    ui.message({ "Chess is online-only.", "", "Attach a modem to use the in-game Slate Web." }, "Chess")
    return
  end
  local choice = ui.menu("Chess", { "Host a game", "Join a game", "Quit" }, "enter choose   q back")
  if choice == 1 then
    local initial = initialState()
    initial.status = "lobby"
    local state = {
      status = "lobby",
      players = { {
        name = ctx.account and ctx.account.name or "host",
        token = "host",
      } },
      game = initial,
      message = "Waiting for a challenger...",
    }
    if not hostLobby(ui, web, state, ctx) then return end
    hostGame(ui, web, state)
    web.close()
  elseif choice == 2 then
    local hosts = {}
    for _, site in ipairs(web.catalog(2.5)) do
      if site.service == "chess" then hosts[#hosts + 1] = site end
    end
    if #hosts == 0 then
      ui.message({ "No Chess games found on the Slate Web.", "",
        "The host must choose Host a game first." }, "Chess")
      return
    end
    local labels = {}
    for index, site in ipairs(hosts) do
      labels[index] = string.format("%s   %s", tostring(site.serverName or site.server),
        tostring(site.name or "Chess"))
    end
    local pick = ui.menu("Join a Chess game", labels, "enter join   q back")
    if not pick then return end
    local hostSite = hosts[pick]
    local name = ctx.account and ctx.account.name or ("P" .. tostring(web.computerId()))
    local token = tostring(web.computerId()) .. "-" .. tostring(math.random(100000, 999999))
    local result, why = web.ask(hostSite.server, "chess", "join",
      { name = name, token = token, pin = "" }, 4)
    if not result or result.error or not result.ok then
      ui.message({ "Could not join the game.", "", tostring(why or (result and result.error) or "") }, "Chess")
      return
    end
    clientGame(ui, web, hostSite, token)
    web.close()
  end
end

return M
