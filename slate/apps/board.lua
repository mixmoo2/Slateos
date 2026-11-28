-- slate/apps/board.lua : Slate Board, message board rooms on the Slate Web.
--
-- One computer hosts the board: its rooms and posts live in the hosting
-- account's RAID folder (users/<key>/board/). Everyone else connects over a
-- modem, makes rooms, writes posts, and locks a room with a password. The
-- host sets an admin password with K, which is what deletes rooms or posts.
local M = {
  name = "Slate Board",
  description = "message board rooms",
  guiWidth = 52,
  guiHeight = 18,
}

function M.run(ctx, arg)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to use Slate Board." })
    return
  end

  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  local services = dofile(ctx.root .. "/lib/services.lua")(ctx, util)
  local paint = dofile(ctx.root .. "/lib/paint.lua")
  local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)

  local function disk()
    return select(1, ctx.pool.open(ctx.config.poolName)) or ctx.disk
  end

  local pool = disk()
  if not pool then
    ui.message({ "Slate Board keeps its rooms in the RAID.", "There is no storage pool." })
    return
  end
  local key = ctx.account.key
  web.open()

  local function pickPainting()
    local instance = disk()
    if not instance then return nil end
    local prefix = "users/" .. tostring(key) .. "/paintings/"
    local labels, paths = {}, {}
    for _, entry in ipairs(instance:list()) do
      if entry.path:sub(1, #prefix) == prefix and entry.path:lower():match("%.paint$") then
        labels[#labels + 1] = entry.path:sub(#prefix + 1)
        paths[#paths + 1] = entry.path
      end
    end
    if #labels == 0 then
      ui.message({ "No paintings to attach.", "", "Draw one in Paint first." })
      return nil
    end
    local pick = ui.menu("Attach which painting?", labels)
    if not pick then return nil end
    local body = instance:read(paths[pick])
    if not body then return nil end
    return body, paths[pick]:match("([^/]+)$")
  end

  -- A password remembered for this visit, so a room is only asked once.
  local unlocked = {}
  local pins = {}

  local function cacheKey(server, room)
    return tostring(server.server) .. "|" .. tostring(room.id)
  end

  local function ask(server, action, args)
    args = args or {}
    if server.here or tonumber(server.server) == web.computerId() then
      return services.dispatch("board", disk(), key, action, args)
    end
    local function needsPin(text)
      return text ~= nil and tostring(text):lower():find("pin", 1, true) ~= nil
    end

    local result, err = web.ask(server.server, "board", action, args, 5)
    if type(result) ~= "table" then
      if not needsPin(err) then
        return { error = tostring(err or "the board did not answer") }
      end
    elseif not (result.error and needsPin(result.error)) then
      return result
    end
    local id = tostring(server.server)
    local pin = pins[id]
    if not pin then
      pin = ui.password(tostring(server.serverName) .. " PIN")
      if pin == nil then return { error = "cancelled" } end
    end
    local retryArgs = {}
    for name, value in pairs(args) do retryArgs[name] = value end
    retryArgs.pin = pin
    local again, retryErr = web.ask(server.server, "board", action, retryArgs, 5)
    if type(again) ~= "table" then
      if needsPin(retryErr) then pins[id] = nil end
      return { error = tostring(retryErr or "the board did not answer") }
    end
    if again.error and needsPin(again.error) then
      pins[id] = nil
    else
      pins[id] = pin
    end
    return again
  end

  -- Run one room request, asking for the room password if it is locked.
  -- Returns nil when the player escapes the password prompt.
  local function roomAsk(server, room, action, extra)
    local args = extra or {}
    args.room = room.id
    if room.locked then
      local remembered = unlocked[cacheKey(server, room)]
      if remembered then
        args.password = remembered
      else
        local password = ui.password(room.name .. " password")
        if password == nil then return nil end
        args.password = password
      end
    else
      args.password = ""
    end

    local result = ask(server, action, args)
    if result and not result.error and room.locked then
      unlocked[cacheKey(server, room)] = args.password
    elseif result and result.error and tostring(result.error):find("password", 1, true) then
      unlocked[cacheKey(server, room)] = nil
    end
    return result
  end

  local function findServers()
    local servers = {}
    if web.available() > 0 then
      for _, site in ipairs(web.catalog(2.5)) do
        if site.service == "board" then servers[#servers + 1] = site end
      end
    end
    return servers
  end

  local function readRoom(server, room)
    local result = roomAsk(server, room, "read", {})
    if not result then return end
    if result.error then
      ui.message({ "Could not read the room:", tostring(result.error) })
      return
    end

    local lines = { result.name .. "  on " .. tostring(server.serverName), "" }
    if #(result.posts or {}) == 0 then
      lines[#lines + 1] = "(no posts yet - write the first one)"
    end
    local withArt = {}
    for _, post in ipairs(result.posts or {}) do
      lines[#lines + 1] = "#" .. tostring(post.index) .. "   " .. tostring(post.from)
      for _, piece in ipairs(ui.wrap(tostring(post.text), 44)) do
        lines[#lines + 1] = "    " .. piece
      end
      if post.hasArt then
        lines[#lines + 1] = "    [painting: " .. tostring(post.artName or "painting") .. "]"
        withArt[#withArt + 1] = post
      end
      lines[#lines + 1] = ""
    end
    ui.pager(room.name, table.concat(lines, "\n"))

    if #withArt > 0 then
      local labels = {}
      for _, post in ipairs(withArt) do
        labels[#labels + 1] = string.format("#%d  %-10s %s", post.index,
          tostring(post.from), tostring(post.artName or "painting"))
      end
      labels[#labels + 1] = "Back"
      local pick = ui.menu("Paintings in this room", labels)
      if pick and pick <= #withArt then
        local post = withArt[pick]
        local result2 = roomAsk(server, room, "art", { post = post.index })
        if result2 and result2.art then
          local canvas = paint.parse(result2.art)
          if canvas then ui.painting(canvas, result2.artName or "painting", "q back") end
        elseif result2 then
          ui.message({ tostring(result2.error or "could not load the painting") })
        end
      end
    end
  end

  local function writePost(server, room)
    local text = ui.prompt("Your message (" .. services.BOARD_POST_MAX .. " characters)")
    if not text then return end
    local args = { text = text, from = ctx.account.name }
    if ui.confirm("Attach a painting?") then
      local art, artName = pickPainting()
      if art then args.art, args.artName = art, artName end
    end
    local result = roomAsk(server, room, "post", args)
    if not result then return end
    if result.error then
      ui.message({ "The post did not go through:", tostring(result.error) })
    else
      ui.message({ "Posted to " .. room.name .. "." })
    end
  end

  local function deletePost(server, room)
    local admin = ui.password("Admin password")
    if admin == nil then return end

    local result = roomAsk(server, room, "read", {})
    if not result then return end
    if result.error then
      ui.message({ tostring(result.error) })
      return
    end
    local posts = result.posts or {}
    if #posts == 0 then
      ui.message({ "This room has no posts to delete." })
      return
    end

    local labels = {}
    for _, post in ipairs(posts) do
      labels[#labels + 1] = string.format("#%-3d %-10s %s",
        post.index, tostring(post.from), tostring(post.text):sub(1, 24))
    end
    labels[#labels + 1] = "Cancel"

    local choice = ui.menu("Delete which post?", labels, "q cancels")
    if not choice or choice == #labels then return end
    local post = posts[choice]
    local done = ask(server, "deletePost", { room = room.id, post = post.index, admin = admin })
    if done.error then
      ui.message({ tostring(done.error) })
    else
      ui.message({ "Post #" .. tostring(post.index) .. " deleted." })
    end
  end

  local function deleteRoom(server, room)
    local admin = ui.password("Admin password")
    if admin == nil then return end
    if not ui.confirm("Delete " .. room.name .. " and every post in it?") then return end
    local done = ask(server, "deleteRoom", { room = room.id, admin = admin })
    if done.error then
      ui.message({ tostring(done.error) })
    else
      ui.message({ "Room deleted." })
    end
  end

  local function roomMenu(server, room, adminSet)
    while true do
      local labels = { "Read the posts", "Write a post" }
      if adminSet then
        labels[#labels + 1] = "Admin: delete a post"
        labels[#labels + 1] = "Admin: delete this room"
      end
      labels[#labels + 1] = "Back"
      local back = #labels

      local hint = adminSet and tostring(server.serverName)
        or (tostring(server.serverName) .. "   no admin password set")
      local choice = ui.menu(room.name .. (room.locked and "  [locked]" or ""),
        labels, hint .. "   q back")
      if not choice or choice == back then return end

      if choice == 1 then
        readRoom(server, room)
      elseif choice == 2 then
        writePost(server, room)
      elseif choice == 3 and adminSet then
        deletePost(server, room)
      elseif choice == 4 and adminSet then
        deleteRoom(server, room)
      end
    end
  end

  local function newRoom(server)
    local name = ui.prompt("Room name")
    if not name then return end
    local password = ui.password("Room password (blank keeps it open)")
    if password == nil then return end

    local result = ask(server, "new", {
      name = name, password = password, owner = ctx.account.name,
    })
    if result.error then
      ui.message({ tostring(result.error) })
    else
      ui.message({
        "Room " .. tostring(result.name) .. " is ready.",
        result.locked and "It is locked with your password." or "Anyone can post in it.",
      })
    end
  end

  local function rooms(server)
    while true do
      local result = ask(server, "list", {})
      if result.error then
        ui.message({ "Could not read the board:", tostring(result.error) })
        return
      end

      local labels = {}
      for _, room in ipairs(result.rooms or {}) do
        labels[#labels + 1] = string.format("%-20s %3d post%s  %s",
          tostring(room.name), room.posts, room.posts == 1 and "" or "s",
          room.locked and "[locked]" or "")
      end
      local count = #labels
      if count == 0 then labels[1] = "(no rooms yet - make the first one)" end
      labels[#labels + 1] = "New room"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Slate Board   " .. tostring(server.serverName), labels,
        "enter opens   q back")
      if not choice or choice == #labels then return end
      if choice == count + 1 then
        newRoom(server)
      else
        local room = result.rooms and result.rooms[choice]
        if room then roomMenu(server, room, result.admin) end
      end
    end
  end

  local function hostBoard()
    local pin = services.ensureServicePin(pool, key, web.available() > 0)
    web.pin = pin
    web.offers = { { key = "board", name = "Slate Board" } }
    web.showPage = false
    web.handler = services.handler("board", pool, key)

    local log = {}
    local function addLog(text)
      log[#log + 1] = text
      while #log > 3 do table.remove(log, 1) end
    end

    local function draw()
      local width, height = term.getSize()
      local result = services.boardList(pool, key)
      local roomCount, postCount = 0, 0
      for _, room in ipairs(result.rooms or {}) do
        roomCount = roomCount + 1
        postCount = postCount + room.posts
      end

      ui.clear(colors.black)
      ui.bar(1, " SLATE BOARD HOST", colors.white, colors.blue)
      ui.text(1, 3, ctx.account.name .. "'s board", colors.yellow, colors.black)
      ui.text(1, 4, "serving from users/" .. key .. "/board/", colors.lightGray, colors.black)
      if web.available() > 0 then
        ui.text(1, 5, "online as " .. web.serverName(), colors.lime, colors.black)
      else
        ui.text(1, 5, "no modem: only this computer can read it", colors.red, colors.black)
      end
      ui.text(1, 7, string.format("%d room%s, %d post%s", roomCount,
        roomCount == 1 and "" or "s", postCount, postCount == 1 and "" or "s"),
        colors.white, colors.black)
      ui.text(1, 8, services.boardHasAdmin(pool, key)
        and "admin password: set" or "admin password: not set",
        colors.lightGray, colors.black)
      ui.text(1, 9, pin ~= "" and ("service PIN: " .. pin) or "service PIN: open",
        pin ~= "" and colors.lime or colors.yellow, colors.black)

      local row = 10
      for _, room in ipairs(result.rooms or {}) do
        if row > height - 3 then break end
        ui.fill(1, row, width, string.format("  %-24s %3d posts %s",
          tostring(room.name), room.posts, room.locked and "[locked]" or ""),
          colors.white, colors.black)
        row = row + 1
      end
      if roomCount == 0 then
        ui.text(1, row, "  visiting players can make the first room", colors.gray, colors.black)
      end

      local last = log[#log]
      if last then
        ui.fill(1, height - 1, width, " " .. last, colors.gray, colors.black)
      end
      ui.footer("K admin password   L service PIN   Q stop hosting   " .. web.CHANNEL .. " channel")
    end

    local timer = os.startTimer(1)
    while true do
      draw()
      local event, a, b, c, message = os.pullEventRaw()
      if event == "timer" and a == timer then
        timer = os.startTimer(1)
      elseif event == "key" then
        if a == ui.keys.q or a == ui.keys.escape then
          break
        elseif a == ui.keys.k then
          local password = ui.password("New admin password (blank removes it)")
          if password ~= nil then
            local result = services.boardSetAdmin(pool, key, password)
            addLog(result.error and tostring(result.error)
              or (password == "" and "admin password removed" or "admin password set"))
          end
        elseif a == ui.keys.l then
          local value = ui.password("New service PIN (blank opens the board)")
          if value ~= nil then
            services.setServicePin(pool, key, value)
            pin = value
            addLog(value == "" and "board is open to the channel" or "service PIN set")
          end
        end
      elseif event == "modem_message" and type(message) == "table" then
        local reply = web.serve(pool, ctx.account, message)
        if reply then
          web.sendReplies(reply)
          if message.kind == "ask" then
            addLog("computer " .. tostring(message.from or "?") .. " asked to " .. tostring(message.action))
          end
        end
      end
    end

    web.handler = nil
    web.offers = nil
    web.showPage = nil
    web.pin = nil
    web.close()
  end

  local server = arg and arg.server and arg or nil
  if not server then
    local choice = ui.menu("Slate Board",
      { "Find a board on the web", "Host a board on this computer", "Back" },
      "enter opens   q back")
    if choice == 2 then
      hostBoard()
      return
    end
    if choice ~= 1 then return end

    local servers = findServers()
    local hosted = hosting.load(disk(), ctx.account)
    if hosted and hosted.services.board then
      table.insert(servers, 1, {
        name = "This computer", server = hosted.server,
        serverName = web.serverName() .. " (here)", here = true,
      })
    end
    if #servers == 0 then
      ui.message({
        "No board answered on the web.",
        "",
        "Start Slate Board on another computer and choose",
        "\"Host a board on this computer\", then connect from here.",
      })
      return
    end
    local labels = {}
    for _, site in ipairs(servers) do
      labels[#labels + 1] = string.format("%-20s %s", tostring(site.name), tostring(site.serverName))
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Boards on the web", labels, "enter connects   q back")
    if not pick or pick == #labels then return end
    server = servers[pick]
  end

  rooms(server)
  web.close()
end

return M
