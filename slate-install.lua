-- Slate OS 1.19 single-file installer.
-- Put this file on a ComputerCraft advanced computer and run:  slate-install
-- It writes /startup.lua and the whole /slate tree, then you reboot.

local VERSION = "1.20"

local FILES = {
  ["slate/apps/accounts.lua"] = [==[
-- slate/apps/accounts.lua : create and manage Slate OS accounts (admin only).
local M = { name = "Accounts", description = "add and manage user accounts" }

function M.run(ctx)
  local ui, accounts = ctx.ui, ctx.accounts
  if not ctx.account or not ctx.account.admin then
    ui.message({ "Only an administrator can manage accounts." })
    return
  end

  local function newAccount()
    ui.header("New account", nil)
    local name = ui.prompt("username: ")
    if not name then return end
    local password = ui.password("password: ")
    if password == nil then return end
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return end
      if again ~= password then
        ui.message({ "The passwords did not match.", "", "Press enter to try again." })
        return
      end
    end
    local record, err = accounts.create(ctx.disk, name, password, false)
    if record then
      ui.message({ "Account '" .. record.name .. "' created." })
    else
      ui.message({ "Could not create the account:", tostring(err) })
    end
  end

  local function resetPassword(user)
    local password = ui.password("new password for " .. user.name .. ": ")
    if password == nil then return end
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return end
      if again ~= password then
        ui.message({ "The passwords did not match." })
        return
      end
    end
    local ok, err = accounts.setPassword(ctx.disk, user.key, password)
    if ok then
      ui.message({ "Password updated.", "", password == "" and "This account now has no password." or "" })
    else
      ui.message({ "Could not update the password:", tostring(err) })
    end
  end

  local function toggleAdmin(user)
    local ok, err = accounts.setAdmin(ctx.disk, user.key, not user.admin)
    if ok then
      ui.message({ user.name .. (user.admin and " is no longer an administrator." or " is now an administrator.") })
    else
      ui.message({ "Could not change the account:", tostring(err) })
    end
  end

  local function removeAccount(user)
    if not ui.confirm("Remove " .. user.name .. "?") then return end
    local ok, err = accounts.remove(ctx.disk, user.key)
    if ok then
      ui.message({ "Account '" .. user.name .. "' removed." })
    else
      ui.message({ "Could not remove the account:", tostring(err) })
    end
  end

  while true do
    local users = accounts.list(ctx.disk)
    local labels = { "New account" }
    for _, user in ipairs(users) do
      labels[#labels + 1] = string.format("%-16s %s", user.name, user.admin and "administrator" or "user")
    end

    local choice = ui.menu("Accounts (" .. #users .. ")", labels, "enter to manage   q back")
    if not choice then return end
    if choice == 1 then
      newAccount()
    else
      local user = users[choice - 1]
      local action = ui.menu(user.name, { "Reset password", "Make administrator", "Remove account", "Back" })
      if action == 1 then
        resetPassword(user)
      elseif action == 2 then
        toggleAdmin(user)
      elseif action == 3 then
        removeAccount(user)
      end
    end
  end
end

return M
]==],
  ["slate/apps/animator.lua"] = [==[
-- slate/apps/animator.lua : play and build animations out of Paint pictures.
--
-- An animation is a list of ordinary .paint frames stored in one .paintanim
-- file. The Animator makes films out of paintings, plays them on the computer
-- or on a monitor, and shares them the same way Paint shares pictures.
local M = {
  name = "Animator",
  description = "play and build painting animations",
  guiWidth = 50,
  guiHeight = 16,
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local root = ctx.root or "/slate"
  local paint = dofile(root .. "/lib/paint.lua")
  local paintanim = dofile(root .. "/lib/paintanim.lua")(paint)
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)

  local key = ctx.account and ctx.account.key or "guest"
  local folder = "/raid/users/" .. tostring(key) .. "/animations"
  local shared = "/raid/shared/animations"
  local paintingFolders = {
    { path = "/raid/users/" .. tostring(key) .. "/paintings", source = "yours" },
    { path = "/raid/shared/paintings", source = "shared" },
  }

  local animation = nil
  local path = nil

  local function resolve(value, base, suffix)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = base .. "/" .. value end
    if value:sub(-#suffix):lower() ~= suffix then value = value .. suffix end
    return value
  end

  local function writeFile(target, body)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write:", target, "", tostring(err or "") })
      return false
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The file was not written:", why })
      return false
    end
    return true
  end

  local function readAll(target)
    local handle = vfs.open(target, "r")
    if not handle then return nil end
    local body = handle.readAll()
    handle.close()
    return body
  end

  local function listPaintings()
    local labels, paths = {}, {}
    for _, entry in ipairs(paintingFolders) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.paint$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function choosePainting()
    local labels, paths = listPaintings()
    if #labels == 0 then
      ui.message({ "No paintings yet.", "", "Draw one in Paint, then come back." })
      return nil
    end
    local pick = ui.menu("Pick a frame", labels)
    if not pick then return nil end
    local body = readAll(paths[pick])
    local canvas, err = paint.parse(body or "")
    if not canvas then
      ui.message({ "That painting is damaged:", tostring(err or "") })
      return nil
    end
    return canvas, paths[pick]
  end

  local function listAnimations()
    local labels, paths = {}, {}
    for _, entry in ipairs({
      { path = folder, source = "yours" },
      { path = shared, source = "shared" },
    }) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.paintanim$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function save()
    local target = path
    if not target then
      if not vfs.isDir(folder) then vfs.makeDir(folder) end
      local entered = ui.prompt("animation name (" .. folder .. "/film.paintanim): ", "", true)
      if entered == nil then return false end
      entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
      target = entered == "" and (folder .. "/film.paintanim")
        or resolve(entered, folder, ".paintanim")
      if not target then return false end
    end
    local body = paintanim.serialize(animation)
    if not body then
      ui.message({ "This animation has no frames." })
      return false
    end
    if writeFile(target, body) then
      path = target
      return true
    end
    return false
  end

  local function newAnimation()
    local frames = {}
    while true do
      local labels, paths = listPaintings()
      if #labels == 0 then
        ui.message({ "No paintings to use as frames.", "", "Draw some in Paint first." })
        return
      end
      labels[#labels + 1] = "Done (" .. #frames .. " frame(s))"
      local pick = ui.menu("Add frames   " .. #frames .. " chosen", labels)
      if not pick or pick == #labels then break end
      local body = readAll(paths[pick])
      local canvas, err = paint.parse(body or "")
      if not canvas then
        ui.message({ "That painting is damaged:", tostring(err or "") })
      elseif #frames > 0 and (canvas.width ~= frames[1].width
        or canvas.height ~= frames[1].height) then
        ui.message({
          "Every frame must be the same size.",
          "",
          string.format("This one is %dx%d; the animation is %dx%d.",
            canvas.width, canvas.height, frames[1].width, frames[1].height),
        })
      else
        frames[#frames + 1] = canvas
      end
    end
    if #frames == 0 then return end

    local fpsText = ui.prompt("frames per second (1-20): ", "4")
    if fpsText == nil then return end
    animation = paintanim.new(frames, tonumber(fpsText) or 4)
    path = nil
    if save() then
      ui.message({ string.format("Animation saved: %d frames at %d fps.", #frames, animation.fps), "",
        path })
    end
  end

  local function addFrame()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local canvas = choosePainting()
    if not canvas then return end
    local first = animation.frames[1]
    if canvas.width ~= first.width or canvas.height ~= first.height then
      ui.message({ "That painting is the wrong size.", "",
        string.format("Frames are %dx%d.", first.width, first.height) })
      return
    end
    animation.frames[#animation.frames + 1] = canvas
    if save() then
      ui.message({ "Frame added: " .. #animation.frames .. " frames." })
    end
  end

  local function openAnimation()
    local labels, paths = listAnimations()
    if #labels == 0 then
      ui.message({ "No animations yet.", "", "Make one from paintings first." })
      return
    end
    local pick = ui.menu("Open an animation", labels)
    if not pick then return end
    local body = readAll(paths[pick])
    local loaded, err = paintanim.parse(body or "")
    if not loaded then
      ui.message({ "That animation is damaged:", tostring(err or "") })
      return
    end
    animation = loaded
    path = paths[pick]
    ui.message({ string.format("%s: %d frames, %dx%d, %d fps.", vfs.getName(path),
      #animation.frames, animation.frames[1].width, animation.frames[1].height,
      animation.fps) })
  end

  local function setSpeed()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local entered = ui.prompt("frames per second (1-20): ", tostring(animation.fps))
    if entered == nil then return end
    animation.fps = math.max(1, math.min(20, math.floor(tonumber(entered) or animation.fps)))
    if save() then ui.message({ "Speed: " .. animation.fps .. " fps." }) end
  end

  local function share()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local name = path and vfs.getName(path) or "film.paintanim"
    local entered = ui.prompt("share as (" .. shared .. "/" .. name .. "): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target = entered == "" and (shared .. "/" .. name)
      or resolve(entered, shared, ".paintanim")
    if not target then return end
    if not vfs.isDir(shared) then vfs.makeDir(shared) end
    local body = paintanim.serialize(animation)
    if body and writeFile(target, body) then
      ui.message({ "Shared on this server:", target, "",
        "Open it from Animator on any computer." })
    end
  end

  -- Draw a frame into a terminal or monitor, centred, scaled to fit when it
  -- is bigger than the screen.
  local function render(target, canvas, maxWidth, maxHeight, x, y, upscale)
    local scale = math.min(maxWidth / canvas.width, maxHeight / canvas.height)
    if not upscale and scale > 1 then scale = 1 end
    local width = math.max(1, math.floor(canvas.width * scale))
    local height = math.max(1, math.floor(canvas.height * scale))
    local left = x + math.floor((maxWidth - width) / 2)
    local top = y + math.floor((maxHeight - height) / 2)
    for row = 1, height do
      local sourceY = math.min(canvas.height, math.floor((row - 1) / scale) + 1)
      for column = 1, width do
        local sourceX = math.min(canvas.width, math.floor((column - 1) / scale) + 1)
        local char, colour = paint.get(canvas, sourceX, sourceY)
        target.setCursorPos(left + column - 1, top + row - 1)
        target.setTextColor(colour or colors.white)
        target.setBackgroundColor(colors.black)
        target.write(char or " ")
      end
    end
  end

  local function playHere()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local frame = 1
    local interval = 1 / animation.fps
    local timer = os.startTimer(interval)
    while true do
      local width, height = term.getSize()
      term.setBackgroundColor(colors.black)
      term.clear()
      render(term, animation.frames[frame], width, height - 1, 1, 1, false)
      ui.footer(string.format("frame %d/%d   %d fps   q stops", frame,
        #animation.frames, animation.fps))
      local event, a = os.pullEvent()
      if event == "terminate" then return end
      if event == "timer" and a == timer then
        frame = (frame % #animation.frames) + 1
        timer = os.startTimer(interval)
      elseif event == "key" then
        if a == ui.keys.q or a == ui.keys.escape or a == ui.keys.space then return end
        if a == ui.keys.left then
          frame = ((frame - 2) % #animation.frames) + 1
          timer = os.startTimer(interval)
        elseif a == ui.keys.right then
          frame = (frame % #animation.frames) + 1
          timer = os.startTimer(interval)
        end
      elseif event == "mouse_click" then
        return
      end
    end
  end

  local function playOnMonitor()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local names = util.findPeripherals("monitor")
    if #names == 0 then
      ui.message({ "No monitor attached.", "", "Place a monitor next to the computer." })
      return
    end
    local monitor = peripheral.wrap(names[1])
    if not monitor then
      ui.message({ "The monitor could not be reached." })
      return
    end
    ui.message({ "Playing on " .. names[1] .. ".", "", "Press any key or click here to stop." })

    local frame = 1
    local timer = os.startTimer(1 / animation.fps)
    while true do
      local width, height = monitor.getSize()
      width, height = tonumber(width) or 1, tonumber(height) or 1
      monitor.setBackgroundColor(colors.black)
      monitor.clear()
      render(monitor, animation.frames[frame], width, height, 1, 1, true)
      local event, a = os.pullEvent()
      if event == "terminate" then return end
      if event == "timer" and a == timer then
        frame = (frame % #animation.frames) + 1
        timer = os.startTimer(1 / animation.fps)
      elseif event == "key" or event == "mouse_click" or event == "peripheral_detach" then
        return
      end
    end
  end

  while true do
    local name = path and vfs.getName(path) or "no animation open"
    local footer = animation
      and string.format("%d frames   %dx%d   %d fps   q back",
        #animation.frames, animation.frames[1].width, animation.frames[1].height, animation.fps)
      or "build one from paintings   q back"
    local choice = ui.menu("Animator   " .. name, {
      "Play here",
      "Play on a monitor",
      "New animation from paintings",
      "Add a painting as a frame",
      "Open an animation",
      string.format("Speed: %d fps", animation and animation.fps or 4),
      "Share a copy",
      "Back",
    }, footer)
    if not choice or choice == 8 then return end
    if choice == 1 then playHere()
    elseif choice == 2 then playOnMonitor()
    elseif choice == 3 then newAnimation()
    elseif choice == 4 then addFrame()
    elseif choice == 5 then openAnimation()
    elseif choice == 6 then setSpeed()
    elseif choice == 7 then share()
    end
  end
end

return M
]==],
  ["slate/apps/board.lua"] = [==[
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
]==],
  ["slate/apps/browser.lua"] = [==[
-- slate/apps/browser.lua : the Webviewer, a browser for the Slate Web.
--
-- The home page is the Slate Web Directory: every page that answered on the
-- modem channel, with the server holding it and how many files it offers.
-- One page is always listed: this computer's own public folder, so the
-- browser is useful on a single computer too.
local M = {
  name = "Webviewer",
  description = "browse the Slate Web",
  guiWidth = 48,
  guiHeight = 17,
}

local function safeName(name)
  return tostring(name or "file"):gsub("[^%w%._%-]", "_")
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to browse the Slate Web." })
    return
  end

  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local paint = dofile(ctx.root .. "/lib/paint.lua")
  local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)

  local SERVICE_NAMES = { board = "Slate Board", mail = "Slate Mail", drop = "Slate Drop" }

  web.open()
  local online = web.available() > 0

  local function disk()
    return select(1, ctx.pool.open(ctx.config.poolName)) or ctx.disk
  end

  local function localSite(record)
    local pool = disk()
    if not pool then return nil end
    local site = web.site(pool, ctx.account)
    -- While the server is running it publishes only the ticked files; show
    -- the same list here, so this computer and the network agree.
    if record and type(record.pages) == "table" then
      local allowed = {}
      for _, name in ipairs(record.pages) do allowed[name] = true end
      local shown = {}
      for _, file in ipairs(site.files) do
        if allowed[file.name] then shown[#shown + 1] = file end
      end
      site.files = shown
    end
    site.here = true
    site.name = site.name .. " (here)"
    return site
  end

  -- Services this computer is hosting, read from the Slate Server's marker
  -- file. A computer cannot hear its own modem, so these are reached locally.
  local function localServices(record)
    if not record then return {} end
    local sites = {}
    for _, key in ipairs({ "board", "mail", "drop" }) do
      if record.services[key] then
        sites[#sites + 1] = {
          name = SERVICE_NAMES[key] or key,
          owner = ctx.account.name,
          server = record.server,
          serverName = web.serverName() .. " (here)",
          files = {},
          service = key,
          serviceName = SERVICE_NAMES[key] or key,
          here = true,
        }
      end
    end
    return sites
  end

  -- The directory: this computer's page plus every page that answered, and
  -- the services the Slate Server is running here.
  local function gather()
    local record = hosting.load(disk(), ctx.account)
    local sites = {}
    local here = localSite(record)
    if here then sites[#sites + 1] = here end
    for _, site in ipairs(localServices(record)) do
      sites[#sites + 1] = site
    end
    if online then
      for _, site in ipairs(web.catalog(2.5)) do
        sites[#sites + 1] = site
      end
    end
    table.sort(sites, function(a, b)
      return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return sites
  end

  -- Everything the web keeps for this account lives in the RAID, next to the
  -- user's own files: users/<key>/cookies/ and users/<key>/downloads/.
  local cookiesRoot = "/raid/" .. web.cookies(ctx.account)
  local downloadsRoot = "/raid/" .. web.downloads(ctx.account)

  local function ensureFolder(path)
    if not vfs.isDir(path) then vfs.makeDir(path) end
    return vfs.isDir(path)
  end

  ensureFolder(cookiesRoot)
  ensureFolder(downloadsRoot)

  local function setCookie(site, file)
    ensureFolder(cookiesRoot)
    local path = cookiesRoot .. "/" .. tostring(site.server) .. ".cookie"
    local visits = 1
    local handle = vfs.open(path, "r")
    if handle then
      local old = util.unserialize(handle.readAll() or "")
      handle.close()
      if type(old) == "table" then visits = (tonumber(old.visits) or 0) + 1 end
    end
    local out = vfs.open(path, "w")
    if not out then return end
    out.write(util.serialize({
      site = site.name,
      server = site.server,
      serverName = site.serverName,
      last = file and file.name or "",
      visits = visits,
      updated = os.epoch and os.epoch("utc") or os.time(),
    }))
    out.close()
  end

  local function cookieMenu()
    while true do
      ensureFolder(cookiesRoot)
      local names = vfs.list(cookiesRoot) or {}
      table.sort(names)
      local labels, cookies = {}, {}
      for _, name in ipairs(names) do
        if name:match("%.cookie$") then
          local handle = vfs.open(cookiesRoot .. "/" .. name, "r")
          local data
          if handle then
            data = util.unserialize(handle.readAll() or "")
            handle.close()
          end
          if type(data) == "table" then
            local visits = tonumber(data.visits) or 0
            cookies[#cookies + 1] = { name = name, data = data }
            labels[#labels + 1] = string.format("%-14s %-12s %d visit%s",
              tostring(data.site or name), tostring(data.serverName or data.server or "?"),
              visits, visits == 1 and "" or "s")
          end
        end
      end
      local count = #cookies
      if count == 0 then labels[1] = "(no cookies yet)" end
      labels[#labels + 1] = "Clear all cookies"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Cookies", labels,
        "in /raid/" .. web.cookies(ctx.account) .. "  q back")
      if not choice or choice == #labels then return end

      if choice == count + 1 then
        if count > 0 and ui.confirm("Forget every cookie?") then
          for _, cookie in ipairs(cookies) do
            vfs.delete(cookiesRoot .. "/" .. cookie.name)
          end
        end
      else
        local cookie = cookies[choice]
        if cookie then
          local action = ui.menu(tostring(cookie.data.site or cookie.name),
            { "Forget this cookie", "Back" },
            tostring(cookie.data.serverName or ""))
          if action == 1 then
            vfs.delete(cookiesRoot .. "/" .. cookie.name)
          end
        end
      end
    end
  end

  local function download(site, file)
    local body, err = web.fetch(site, file.path)
    if not body then
      ui.message({ "Could not download that file:", tostring(err) })
      return
    end
    local folder = downloadsRoot .. "/" .. tostring(site.server)
    if not ensureFolder(folder) then
      ui.message({ "Could not make the downloads folder:", folder })
      return
    end
    local target = folder .. "/" .. safeName(file.name)
    local handle, openErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Could not save the download:", tostring(openErr or target) })
      return
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      ui.message({ "Could not save the download:", vfs.lastWriteError })
      return
    end
    ui.message({
      "Saved " .. target,
      "",
      file.kind == "program"
        and "Run it from the console with " .. target
        or "Open it with the Files app or the Editor.",
    })
  end

  local function fileMenu(site)
    while true do
      local labels = {}
      for _, file in ipairs(site.files or {}) do
        labels[#labels + 1] = string.format("%-22s %6s  %s",
          file.name, util.formatBytes(file.size or 0), file.kind)
      end
      local files = #labels
      if files == 0 then labels[1] = "(this page has no files yet)" end
      labels[#labels + 1] = "Back"

      local choice = ui.menu(site.name,
        labels,
        tostring(site.serverName) .. "   enter opens   q back")
      if not choice or choice == #labels then return end
      local file = site.files and site.files[choice]
      if not file then
        ui.message({
          "This page has no files yet.",
          "",
          "Put files in users/<you>/public/ and open the Webhost app.",
        })
      else
        local view = file.kind == "painting" and ("View art " .. file.name)
          or ("View " .. file.name)
        local action = ui.menu(file.name,
          { view, "Download " .. file.name, "Back" },
          file.kind .. "   " .. tostring(site.serverName))
        if action == 1 then
          setCookie(site, file)
          local body, err = web.fetch(site, file.path)
          if not body then
            ui.message({ "Could not load that page:", tostring(err) })
          else
            local canvas = file.kind == "painting" and paint.parse(body) or nil
            if canvas then
              ui.painting(canvas, file.name .. "  -  " .. tostring(site.serverName),
                "q back   " .. util.formatBytes(file.size or 0))
            else
              ui.pager(file.name .. "  -  " .. tostring(site.serverName), body)
            end
          end
        elseif action == 2 then
          setCookie(site, file)
          download(site, file)
        end
      end
    end
  end

  -- A service page runs an app on the visitor's own computer, pointed at the
  -- server that answered: Slate Board, Slate Mail or Slate Drop.
  local function openService(site)
    local serviceArg = {
      server = site.server,
      serverName = site.serverName,
      here = site.here or false,
    }
    if ctx.openWindow then
      ctx.openWindow(site.service, serviceArg)
      return
    end
    local path = ctx.root .. "/apps/" .. tostring(site.service) .. ".lua"
    if fs.exists(path) then
      local ok, app = pcall(dofile, path)
      if ok and type(app) == "table" and type(app.run) == "function" then
        app.run(ctx, serviceArg)
        return
      end
    end
    ui.message({
      "That page runs " .. tostring(site.serviceName or site.service) .. ",",
      "but this computer has no " .. tostring(site.service) .. " app.",
    })
  end

  while true do
    local sites = gather()
    local labels = {}
    for _, site in ipairs(sites) do
      if site.service then
        local tag = tostring(site.service or "")
        tag = tag:gsub("^%l", string.upper):sub(1, 5)
        labels[#labels + 1] = string.format("[%s] %-14s %s", tag,
          tostring(site.name), tostring(site.serverName))
      else
        local count = #(site.files or {})
        labels[#labels + 1] = string.format("%-20s %-10s %2d file%s",
          tostring(site.name), tostring(site.serverName),
          count, count == 1 and "" or "s")
      end
    end
    if #labels == 0 then labels[1] = "(no pages online yet)" end
    labels[#labels + 1] = "Refresh the directory"
    labels[#labels + 1] = "Cookies"
    labels[#labels + 1] = "How the web works"
    labels[#labels + 1] = "Close"

    local footer = (online and "online" or "no modem - local only")
      .. "   enter opens   q back"
    local choice = ui.menu("Slate Web Directory (" .. #sites .. ")", labels, footer)
    if not choice then break end

    if choice == #labels then
      break
    elseif choice == #labels - 1 then
      ui.message({
        "Slate Web",
        "",
        "Any computer with a modem can host a page. The page is the public",
        "folder of the signed in account: users/<you>/public/ in the RAID.",
        "",
        "Open the Webhost app to put this computer's page online. The",
        "Webviewer lists every page that answers, with the server holding",
        "it, and lets you view or download each file.",
        "",
        "Downloads go to /raid/users/<you>/downloads/<server>/, and",
        "every page you open keeps a cookie in /raid/users/<you>/cookies/.",
        "The Cookies entry here lists them and can forget them.",
        "",
        "Pages marked [Slate Board], [Slate Mail] or [Slate Drop] are services:",
        "they open that app here, pointed at the server that answered.",
      })
    elseif choice == #labels - 3 then
      -- Refresh: the next pass of the loop asks the network again.
    elseif choice == #labels - 2 then
      cookieMenu()
    else
      local site = sites[choice]
      if site and site.service then
        openService(site)
      elseif site then
        fileMenu(site)
      end
    end
  end

  web.close()
end

return M
]==],
  ["slate/apps/calc.lua"] = [==[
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
]==],
  ["slate/apps/console.lua"] = [==[
-- slate/apps/console.lua : the Slate OS command console.
-- Runs fullscreen in shell mode and inside a window in GUI mode.
local M = {
  name = "Console",
  description = "command line for Slate OS",
  guiWidth = 44,
  guiHeight = 17,
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local K = ui.keys
  local raidaccess = dofile(ctx.root .. "/lib/raidaccess.lua")
  local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
  -- One filesystem, like the Files app: the RAID is mounted at /raid, so
  -- /raid/users/bob/notes.md works in every console command.
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local account = ctx.account
  local who = account and account.name or "guest"

  local cwd = "/"
  local input = ""
  local pos = 1
  local lines = {}
  local history = {}
  local historyIndex = nil
  local draft = ""
  local scroll = 0
  local running = true

  local function screenWidth()
    local width = term.getSize()
    return width
  end

  -- Lines are stored unwrapped and wrapped again on every draw, so text is
  -- never cut off when the window is maximised or the terminal is resized.
  local function add(text, colour)
    for raw in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
      lines[#lines + 1] = { text = raw, colour = colour or colors.white }
    end
    if #lines > 600 then
      local trimmed = {}
      for index = #lines - 599, #lines do trimmed[#trimmed + 1] = lines[index] end
      lines = trimmed
    end
  end

  -- A line built from coloured pieces, e.g. a command name and its summary.
  local function addParts(parts)
    lines[#lines + 1] = { parts = parts }
  end

  local function wrapParts(parts, width)
    local out = {}
    local line, colour, length = {}, nil, 0
    local function flush()
      if #line > 0 then out[#out + 1] = { text = table.concat(line), colour = colour } end
      line, colour, length = {}, nil, 0
    end
    for _, part in ipairs(parts) do
      local text = tostring(part.text or "")
      local at = 1
      while at <= #text do
        local room = width - length
        if room <= 0 then
          flush()
          room = width
        end
        local piece = text:sub(at, at + room - 1)
        line[#line + 1] = piece
        colour = colour or part.colour
        length = length + #piece
        at = at + #piece
      end
    end
    flush()
    return out
  end

  local function viewport()
    local width, height = term.getSize()
    local wrapWidth = math.max(8, width - 1)
    local view = {}
    for _, entry in ipairs(lines) do
      if entry.parts then
        for _, piece in ipairs(wrapParts(entry.parts, wrapWidth)) do
          view[#view + 1] = piece
        end
      else
        for _, piece in ipairs(ui.wrap(entry.text, wrapWidth)) do
          view[#view + 1] = { text = piece, colour = entry.colour }
        end
      end
    end
    return view, width, height, math.max(0, #view - math.max(1, height - 1))
  end

  local function prompt()
    local text = who .. "@slate:" .. cwd .. "$ "
    if #text > screenWidth() - 4 then return "$ " end
    return text
  end

  local function resolve(path)
    path = tostring(path or "")
    if path == "" or path == "." then return cwd end
    if path == "~" then return "/" end
    if path:sub(1, 1) ~= "/" then
      path = (cwd == "/" and "" or cwd) .. "/" .. path
    end
    local parts = {}
    for piece in path:gmatch("[^/]+") do
      if piece == ".." then
        table.remove(parts)
      elseif piece ~= "." then
        parts[#parts + 1] = piece
      end
    end
    return "/" .. table.concat(parts, "/")
  end

  local function removeTree(path)
    local entries = vfs.list(path)
    if entries then
      for _, entry in ipairs(entries) do
        local child = vfs.combine(path, entry)
        if vfs.isDir(child) then removeTree(child) else vfs.delete(child) end
      end
    end
    vfs.delete(path)
  end

  local function render()
    local view, width, height, maxScroll = viewport()
    if height < 2 then return end
    if scroll > maxScroll then scroll = maxScroll end
    if scroll < 0 then scroll = 0 end
    term.setBackgroundColor(colors.black)
    term.clear()

    local rows = height - 1
    local last = math.max(0, #view - scroll)
    local first = math.max(1, last - rows + 1)
    for index = first, last do
      local entry = view[index]
      term.setCursorPos(1, index - first + 1)
      term.setTextColor(entry.colour or colors.white)
      term.write(entry.text:sub(1, width))
    end

    local label = prompt()
    term.setCursorPos(1, height)
    term.setBackgroundColor(colors.gray)
    term.setTextColor(colors.white)
    term.clearLine()
    term.setTextColor(colors.lime)
    term.write(label)

    local available = math.max(1, width - #label)
    local start = math.max(1, pos - available + 1)
    local shown = input:sub(start, start + available - 1)
    term.setTextColor(colors.white)
    term.setBackgroundColor(colors.black)
    term.write(shown)
    term.setCursorPos(math.min(width, #label + (pos - start) + 1), height)

    if scroll > 0 then
      local marker = " ^" .. scroll .. " "
      if #marker <= width then
        term.setCursorPos(width - #marker + 1, height)
        term.setBackgroundColor(colors.gray)
        term.setTextColor(colors.yellow)
        term.write(marker)
        term.setBackgroundColor(colors.black)
        term.setCursorPos(math.min(width - #marker, #label + (pos - start) + 1), height)
      end
    end
  end

  local commands = {}

  local function command(name, summary, handler)
    commands[name] = { summary = summary, run = handler }
  end

  -- ------------------------------------------------------------ commands

  command("help", "list commands, or explain one", function(args)
    if args[1] then
      local entry = commands[args[1]]
      if not entry then return add("help: no command called " .. args[1], colors.red) end
      return add(args[1] .. "  -  " .. entry.summary, colors.yellow)
    end
    add("Slate OS console commands", colors.yellow)
    local names = {}
    for name in pairs(commands) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      -- The command name in yellow, the summary in grey, so the list scans.
      addParts({
        { text = string.format("  %-9s ", name), colour = colors.yellow },
        { text = commands[name].summary, colour = colors.lightGray },
      })
    end
  end)

  command("ls", "list a directory", function(args)
    local path = resolve(args[1])
    if not vfs.exists(path) then return add("ls: no such path: " .. path, colors.red) end
    if not vfs.isDir(path) then
      return add(string.format("%8d  %s", vfs.getSize(path), path))
    end
    local entries = vfs.list(path) or {}
    table.sort(entries)
    if #entries == 0 then return add("(empty)", colors.gray) end
    for _, entry in ipairs(entries) do
      local child = vfs.combine(path, entry)
      if vfs.isDir(child) then
        add("  " .. entry .. "/", colors.lightBlue)
      else
        add(string.format("  %-22s %s", entry, util.formatBytes(vfs.getSize(child))))
      end
    end
  end)

  command("cd", "change directory", function(args)
    local path = resolve(args[1] or "/")
    if not vfs.isDir(path) then return add("cd: not a directory: " .. path, colors.red) end
    cwd = path
  end)

  command("pwd", "print the working directory", function()
    add(cwd)
  end)

  command("cat", "print a file", function(args)
    if not args[1] then return add("cat <file>", colors.yellow) end
    local path = resolve(args[1])
    if vfs.isDir(path) then return add("cat: " .. path .. " is a directory", colors.red) end
    local handle = vfs.open(path, "r")
    if not handle then return add("cat: cannot read " .. path, colors.red) end
    local data = handle.readAll()
    handle.close()
    add(data)
  end)

  command("echo", "print text, or write it to a file", function(args)
    local redirect, append
    for index, word in ipairs(args) do
      if word == ">" or word == ">>" then
        append = word == ">>"
        redirect = args[index + 1]
        for remove = #args, index, -1 do table.remove(args, remove) end
        break
      end
    end
    local text = table.concat(args, " ")
    if redirect then
      local path = resolve(redirect)
      local handle = vfs.open(path, append and "a" or "w")
      if not handle then return add("echo: cannot write " .. path, colors.red) end
      handle.write(text .. (append and "\n" or ""))
      handle.close()
      return add("wrote " .. path, colors.lime)
    end
    add(text)
  end)

  command("touch", "create an empty file", function(args)
    if not args[1] then return add("touch <file>", colors.yellow) end
    local path = resolve(args[1])
    local handle = vfs.open(path, "a")
    if not handle then return add("touch: cannot write " .. path, colors.red) end
    handle.close()
  end)

  command("mkdir", "create a directory", function(args)
    if not args[1] then return add("mkdir <dir>", colors.yellow) end
    local path = resolve(args[1])
    if vfs.exists(path) then return add("mkdir: already exists: " .. path, colors.red) end
    vfs.makeDir(path)
  end)

  command("rm", "delete a file, or -r a directory", function(args)
    local recursive = false
    local target
    for _, word in ipairs(args) do
      if word == "-r" then recursive = true else target = target or word end
    end
    if not target then return add("rm [-r] <path>", colors.yellow) end
    local path = resolve(target)
    if not vfs.exists(path) then return add("rm: no such path: " .. path, colors.red) end
    if vfs.isDir(path) then
      if not recursive then return add("rm: " .. path .. " is a directory (use -r)", colors.red) end
      removeTree(path)
    else
      vfs.delete(path)
    end
  end)

  command("cp", "copy a file", function(args)
    if not args[1] or not args[2] then return add("cp <source> <dest>", colors.yellow) end
    vfs.copy(resolve(args[1]), resolve(args[2]))
  end)

  command("mv", "move or rename a file", function(args)
    if not args[1] or not args[2] then return add("mv <source> <dest>", colors.yellow) end
    vfs.move(resolve(args[1]), resolve(args[2]))
  end)

  command("tree", "show a directory tree", function(args)
    local path = resolve(args[1])
    if not vfs.isDir(path) then return add("tree: not a directory: " .. path, colors.red) end
    add(path, colors.yellow)
    local function walk(directory, prefix, depth)
      if depth > 4 then return end
      local entries = vfs.list(directory) or {}
      table.sort(entries)
      for index, entry in ipairs(entries) do
        local child = vfs.combine(directory, entry)
        local last = index == #entries
        add(prefix .. (last and "\\-- " or "|-- ") .. entry, vfs.isDir(child) and colors.lightBlue or colors.white)
        if vfs.isDir(child) then
          walk(child, prefix .. (last and "    " or "|   "), depth + 1)
        end
      end
    end
    walk(path, "", 1)
  end)

  command("df", "show free space on the computer and the RAID", function()
    local capacity = (vfs.getCapacity and vfs.getCapacity("/")) or 0
    add(string.format("computer   %s free of %s", util.formatBytes(vfs.getFreeSpace("/")), util.formatBytes(capacity)))
    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if not disk then return add("RAID       no pool - open Disks and press F", colors.yellow) end
    local usage = disk:usage()
    add(string.format("RAID %-6s %s free, %s usable, %d files, mirror %d",
      disk.name, util.formatBytes(usage.free), util.formatBytes(usage.usable), usage.files, disk.mirror))
  end)

  command("raid", "RAID files: raid ls | cat <f> | put <f> <text> | rm <f>", function(args)
    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if not disk then return add("raid: no pool - open Disks and press F", colors.red) end
    local sub = args[1]
    -- /raid/users/bob/notes.md and users/bob/notes.md both work here.
    if sub ~= "ls" and args[2] then
      local given = raidpath.pool(args[2])
      if given then args[2] = given end
    end
    local function permitted(name)
      if raidaccess.allowed(account, name) then return true end
      add("raid: " .. raidaccess.reason(account, name), colors.red)
      return false
    end
    if sub == "ls" then
      local entries = {}
      for _, entry in ipairs(disk:list()) do
        if raidaccess.allowed(account, entry.path) then entries[#entries + 1] = entry end
      end
      if #entries == 0 then return add("(empty)", colors.gray) end
      for _, entry in ipairs(entries) do
        add(string.format("  %-24s %s", entry.path, util.formatBytes(entry.size)))
      end
    elseif sub == "cat" then
      if not args[2] then return add("raid cat <file>", colors.yellow) end
      if not permitted(args[2]) then return end
      local data, err = disk:read(args[2])
      if not data then return add("raid: " .. tostring(err), colors.red) end
      add(data)
    elseif sub == "put" then
      local name = args[2]
      table.remove(args, 1)
      table.remove(args, 1)
      if not name then return add("raid put <file> <text>", colors.yellow) end
      if not permitted(name) then return end
      local ok, err = disk:write(name, table.concat(args, " "))
      add(ok and ("wrote " .. name) or ("raid: " .. tostring(err)), ok and colors.lime or colors.red)
    elseif sub == "rm" then
      if not args[2] then return add("raid rm <file>", colors.yellow) end
      if not permitted(args[2]) then return end
      local ok, err = disk:delete(args[2])
      add(ok and ("removed " .. args[2]) or ("raid: " .. tostring(err)), ok and colors.lime or colors.red)
    else
      add("usage: raid ls | cat <file> | put <file> <text> | rm <file>", colors.yellow)
    end
  end)

  command("date", "show the in-game date and time", function()
    add(os.date("%Y-%m-%d %H:%M"))
  end)

  command("whoami", "show the signed in account", function()
    add(who .. (account and account.admin and "  (administrator)" or ""))
  end)

  command("users", "list the Slate accounts", function()
    if not ctx.disk then return add("no storage pool", colors.red) end
    for _, user in ipairs(ctx.accounts.list(ctx.disk)) do
      add(string.format("  %-16s %s", user.name, user.admin and "administrator" or "user"))
    end
  end)

  command("mode", "show the session mode", function()
    add("session mode: " .. tostring(ctx.sessionMode or "shell"))
  end)

  command("history", "show the command history", function()
    for index, line in ipairs(history) do
      add(string.format("%4d  %s", index, line), colors.gray)
    end
  end)

  command("clear", "clear the screen", function()
    lines = {}
    scroll = 0
  end)

  command("exit", "leave the console", function()
    running = false
  end)

  -- ---------------------------------------------------------- completion

  local function complete()
    local before = input:sub(1, pos - 1)
    if not before:find("%s") then
      local matches = {}
      for name in pairs(commands) do
        if name:sub(1, #before) == before then matches[#matches + 1] = name end
      end
      table.sort(matches)
      if #matches == 0 then return end
      if #matches == 1 then
        input = matches[1] .. " " .. input:sub(pos)
        pos = #matches[1] + 2
      else
        add(table.concat(matches, "   "), colors.gray)
      end
      return
    end

    local prefix = before:match("([^%s]*)$") or ""
    local head = before:sub(1, #before - #prefix)
    local directory, partial = prefix:match("^(.*/)([^/]*)$")
    if not directory then directory, partial = "", prefix end
    local path = resolve(directory == "" and "." or directory)
    local entries = vfs.list(path)
    if not entries then return end

    local matches = {}
    for _, entry in ipairs(entries) do
      if entry:sub(1, #partial) == partial then
        local candidate = directory .. entry
        if vfs.isDir(vfs.combine(path, entry)) then candidate = candidate .. "/" end
        matches[#matches + 1] = candidate
      end
    end
    table.sort(matches)
    if #matches == 0 then return end
    if #matches == 1 then
      input = head .. matches[1] .. input:sub(pos)
      pos = #head + #matches[1] + 1
    else
      local common = matches[1]
      for index = 2, #matches do
        while #common > 0 and matches[index]:sub(1, #common) ~= common do
          common = common:sub(1, -2)
        end
      end
      if #common > #partial then
        input = head .. common .. input:sub(pos)
        pos = #head + #common + 1
      end
      add(table.concat(matches, "   "), colors.gray)
    end
  end

  local function execute(line)
    local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then return end
    add(prompt() .. trimmed, colors.lime)
    history[#history + 1] = trimmed
    historyIndex = nil

    local words = {}
    for word in trimmed:gmatch("%S+") do words[#words + 1] = word end
    local name = table.remove(words, 1)
    local entry = commands[name]
    if not entry then
      add(name .. ": unknown command - try help", colors.red)
      return
    end
    local ok, err = pcall(entry.run, words)
    if not ok then add("error: " .. tostring(err), colors.red) end
  end

  -- --------------------------------------------------------------- loop

  add("Slate OS console", colors.yellow)
  add("help lists commands, exit leaves, tab completes", colors.gray)
  add("mouse wheel or PgUp/PgDn scrolls back", colors.gray)
  render()

  while running do
    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "key" then
      if value == K.enter then
        execute(input)
        input, pos, scroll = "", 1, 0
      elseif value == K.backspace then
        if pos > 1 then
          input = input:sub(1, pos - 2) .. input:sub(pos)
          pos = pos - 1
        end
      elseif value == K.delete then
        input = input:sub(1, pos - 1) .. input:sub(pos + 1)
      elseif value == K.left then
        pos = math.max(1, pos - 1)
      elseif value == K.right then
        pos = math.min(#input + 1, pos + 1)
      elseif value == K.home then
        pos = 1
      elseif value == K["end"] then
        pos = #input + 1
      elseif value == K.up then
        if #history > 0 then
          if historyIndex == nil then
            draft = input
            historyIndex = #history
          end
          historyIndex = math.max(1, historyIndex - 1)
          input = history[historyIndex]
          pos = #input + 1
        end
      elseif value == K.down then
        if historyIndex then
          historyIndex = historyIndex + 1
          if historyIndex > #history then
            historyIndex = nil
            input = draft
          else
            input = history[historyIndex]
          end
          pos = #input + 1
        end
      elseif value == K.tab then
        complete()
      elseif value == K.pageUp then
        scroll = scroll + math.max(1, select(2, term.getSize()) - 2)
      elseif value == K.pageDown then
        scroll = math.max(0, scroll - math.max(1, select(2, term.getSize()) - 2))
      elseif value == K.escape then
        if input == "" then
          running = false
        else
          input, pos = "", 1
        end
      end
      render()
    elseif event == "mouse_scroll" then
      -- 1 is wheel up: show older lines.
      scroll = scroll + (value > 0 and 3 or -3)
      render()
    elseif event == "char" then
      input = input:sub(1, pos - 1) .. value .. input:sub(pos)
      pos = pos + 1
      scroll = 0
      render()
    elseif event == "term_resize" then
      render()
    end
  end
end

return M
]==],
  ["slate/apps/disks.lua"] = [==[
-- slate/apps/disks.lua : manage the mirrored storage pool.
local M = { name = "Disks & RAID", description = "mirrored pool over disk drives" }

function M.run(ctx)
  local ui, util, pool = ctx.ui, ctx.util, ctx.pool
  local raidaccess = dofile(ctx.root .. "/lib/raidaccess.lua")
  local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
  local current = select(1, pool.open(ctx.config.poolName))
  local note = nil

  local function refresh()
    if current then current:refresh() end
  end

  local function draw()
    local width, height = term.getSize()
    ui.clear(colors.black)
    -- In a window the title bar already says Disks & RAID, so the bar just
    -- carries the pool name instead of repeating it.
    local title = ui.inWindow and (" pool '" .. ctx.config.poolName .. "'")
      or (" DISKS   pool '" .. ctx.config.poolName .. "'")
    ui.bar(1, title, colors.white, colors.blue)
    local row = 4

    if not current then
      ui.text(1, row, "No storage pool on these drives yet.", colors.yellow, colors.black)
      row = row + 1
      ui.text(1, row, "Insert floppy disks, then press F to format them.", colors.lightGray, colors.black)
      row = row + 2
    else
      refresh()
      local usage = current:usage()
      local rows = current:status()
      ui.text(1, row, string.format("members %d/%d online   mirror %d   chunk %s",
        usage.online, usage.members, current.mirror, util.formatBytes(current.chunkSize)),
        colors.white, colors.black)
      row = row + 1
      ui.text(1, row, string.format("files %d   chunks %d   free %s   usable %s",
        usage.files, usage.chunks, util.formatBytes(usage.free), util.formatBytes(usage.usable)),
        usage.free < 64 * 1024 and colors.red or colors.lightGray, colors.black)
      row = row + 2

      ui.text(1, row, "  ID  DRIVE        STATE     FREE       PARTS", colors.gray, colors.black)
      row = row + 1
      for _, member in ipairs(rows) do
        if row > height - 4 then break end
        ui.text(1, row, string.format("  %2d  %-11s %-9s %-10s %d",
          member.id, member.name, member.online and "online" or "OFFLINE",
          util.formatBytes(member.free), member.chunks),
          member.online and colors.lime or colors.red, colors.black)
        row = row + 1
      end
      if #rows == 0 then
        ui.text(1, row, "  the pool has no members", colors.red, colors.black)
        row = row + 1
      end
    end

    local drives = pool.drives()
    local ready = 0
    for _, drive in ipairs(drives) do
      if drive.path then ready = ready + 1 end
    end
    local status = string.format(" %d drives detected (%d with a disk)", #drives, ready)
    if width >= #status + 17 then status = status .. "   click for menu" end
    ui.fill(1, 2, width, status, colors.lightGray, colors.black)
    if note then
      local lines = ui.wrap(note, math.max(10, width - 1))
      while #lines > 3 do table.remove(lines, 1) end
      for index, line in ipairs(lines) do
        ui.fill(1, height - 1 - (#lines - index), width, " " .. line, colors.yellow, colors.black)
      end
    end
    ui.footer("A add  B bal  F fmt  L files  ? help  Q back")
  end

  local function addDrive()
    local drives = pool.drives()
    if #drives == 0 then
      ui.message({ "No disk drives found.", "", "Attach a disk drive to the computer." })
      return
    end
    if not current then
      ui.message({ "No pool yet.", "", "Press F to format the inserted disks first." })
      return
    end
    local labels = {}
    for _, drive in ipairs(drives) do
      labels[#labels + 1] = string.format("%s  (%s)", drive.name,
        drive.path and "disk ready" or "no disk inserted")
    end
    local choice = ui.menu("Add a drive to '" .. current.name .. "'", labels)
    if not choice then return end

    local id, err = current:addDrive(drives[choice].name)
    if not id then
      note = "add failed: " .. tostring(err)
      return
    end
    note = "member " .. id .. " added - new writes use it"
    if #current:onlineIds() > 1 and ui.confirm("Move existing copies onto the new drive?") then
      local moved = current:rebalance()
      note = "member " .. id .. " added - " .. moved.moved .. " copies moved"
    end
  end

  local function help()
    ui.message({
      "Disks & RAID keys",
      "",
      "A   add another drive to the pool",
      "B   balance copies across the drives",
      "R   repair missing or damaged copies",
      "V   verify every copy, change nothing",
      "F   format the inserted disks into the pool",
      "L   list, view and delete pool files",
      "W   write a new text file",
      "Q   back to the desktop",
      "",
      "Storage full? insert a disk in a drive, press A, then B.",
    }, "help")
  end

  local function balance()
    if not current then note = "no pool to balance"; return end
    local report = current:rebalance()
    ui.message({
      "Balance finished.",
      "",
      "chunks checked: " .. report.checked,
      "copies moved:   " .. report.moved,
      "",
      "new writes and free space now use every drive evenly",
    }, "balance")
    note = "balance: " .. report.moved .. " copies moved"
  end

  local function repair()
    if not current then note = "no pool to repair"; return end
    local report = current:repair()
    ui.message({
      "Repair finished.",
      "",
      "chunks checked:  " .. report.chunks,
      "copies written:  " .. report.copied,
      "bad copies gone: " .. report.bad,
      "chunks lost:     " .. report.lost,
      "",
      report.healthy and "pool is healthy" or "pool is still degraded",
    }, "repair")
    note = "repair: " .. report.copied .. " copies written"
  end

  local function verify()
    if not current then note = "no pool to verify"; return end
    local report = current:verify()
    ui.message({
      "Verify finished.",
      "",
      report.files .. " files, " .. report.chunks .. " chunks",
      report.copies .. " good copies on " .. report.online .. " online member(s)",
      "corrupt: " .. report.corrupt .. "   missing: " .. report.missing .. "   lost: " .. report.lost,
      "chunks short of " .. report.mirror .. " good copies: " .. report.degraded,
      "",
      report.healthy and "result: healthy" or "result: DEGRADED - run repair",
    }, "verify")
    note = report.healthy and "verify: healthy" or "verify: degraded"
  end

  local function format()
    local names, count = {}, 0
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        count = count + 1
        names[#names + 1] = drive.name
      end
    end
    if count == 0 then
      ui.message({ "No drives with a floppy disk inserted.", "", "Insert a disk and try again." })
      return
    end
    if not ui.confirm("Format " .. count .. " drive(s) into '" .. ctx.config.poolName .. "'?") then
      return
    end
    local created, err = pool.format(ctx.config.poolName, { mirror = math.min(2, count) })
    if not created then
      note = "format failed: " .. tostring(err)
      return
    end
    current = created
    note = "formatted " .. count .. " drive(s), mirror " .. created.mirror
  end

  local function showFiles()
    if not current then note = "no pool yet"; return end
    local entries = {}
    for _, entry in ipairs(current:list()) do
      if raidaccess.allowed(ctx.account, entry.path) then entries[#entries + 1] = entry end
    end
    if #entries == 0 then
      ui.message({ "There are no files here you can open.", "", "Press W to make one in your own folder." })
      return
    end
    local labels = {}
    for _, entry in ipairs(entries) do
      labels[#labels + 1] = string.format("%-26s %s", entry.path, util.formatBytes(entry.size))
    end
    local choice = ui.menu("Pool files (" .. #entries .. ")", labels)
    if not choice then return end

    local entry = entries[choice]
    if not raidaccess.allowed(ctx.account, entry.path) then
      note = raidaccess.reason(ctx.account, entry.path)
      return
    end
    local action = ui.menu(entry.path, { "View", "Delete", "Back" })
    if action == 1 then
      local data, err = current:read(entry.path)
      if data then
        ui.pager(entry.path, data)
      else
        ui.message({ "Could not read file:", tostring(err) })
      end
    elseif action == 2 then
      if ui.confirm("Delete " .. entry.path .. "?") then
        local ok, err = current:delete(entry.path)
        if ok then
          note = "deleted " .. entry.path
        else
          note = "delete failed: " .. tostring(err)
        end
      end
    end
  end

  local function writeNote()
    if not current then note = "no pool yet - press F first"; return end
    ui.clear(colors.black)
    ui.bar(1, " new file", colors.white, colors.blue)
    local typed = ui.prompt("file (/raid/users/you/notes.txt): ")
    if not typed then return end
    local name = raidpath.pool(typed)
    if not name then
      note = "give a file name"
      return
    end
    if not raidaccess.allowed(ctx.account, name) then
      note = raidaccess.reason(ctx.account, name)
      return
    end
    local body = ui.prompt("text: ")
    if not body then return end
    local ok, err = current:write(name, body)
    if ok then
      note = "wrote " .. name .. " (" .. util.formatBytes(#body) .. ")"
    else
      note = "write failed: " .. tostring(err)
    end
  end

  -- The same actions as the hotkeys, for the mouse: clicking the screen opens
  -- this list, and the list itself takes clicks.
  local function actionMenu()
    local choice = ui.menu("Disks & RAID", {
      "Add a drive",
      "Balance copies",
      "Repair copies",
      "Verify copies",
      "Format the inserted disks",
      "Pool files",
      "Write a file",
      "Help",
      "Back",
    }, "A B R V F L W ?   click a row")
    if not choice or choice == 9 then return end
    if choice == 1 then addDrive()
    elseif choice == 2 then balance()
    elseif choice == 3 then repair()
    elseif choice == 4 then verify()
    elseif choice == 5 then format()
    elseif choice == 6 then showFiles()
    elseif choice == 7 then writeNote()
    elseif choice == 8 then help()
    end
  end

  while true do
    draw()
    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "mouse_click" then
      actionMenu()
    elseif event == "key" then
      local key = value
      if key == ui.keys.q or key == ui.keys.escape then
        return
      elseif key == ui.keys.a then
        addDrive()
      elseif key == ui.keys.b then
        balance()
      elseif key == ui.keys.slash then
        help()
      elseif key == ui.keys.r then
        repair()
      elseif key == ui.keys.v then
        verify()
      elseif key == ui.keys.f then
        format()
      elseif key == ui.keys.l then
        showFiles()
      elseif key == ui.keys.w then
        writeNote()
      end
    end
  end
end

return M
]==],
  ["slate/apps/drop.lua"] = [==[
-- slate/apps/drop.lua : Slate Drop, a file host for shipping files.
--
-- One computer hosts the drop: uploaded files live in the hosting account's
-- RAID (users/<key>/drop/). Visitors list the files, download any of them
-- into their own downloads folder, or upload one of their files for others.
local M = {
  name = "Slate Drop",
  description = "share files on the web",
  guiWidth = 54,
  guiHeight = 18,
}

local function safeName(name)
  return tostring(name or "file"):gsub("[^%w%._%-]", "_")
end

function M.run(ctx, arg)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to use Slate Drop." })
    return
  end

  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  local services = dofile(ctx.root .. "/lib/services.lua")(ctx, util)
  local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)

  local function disk()
    return select(1, ctx.pool.open(ctx.config.poolName)) or ctx.disk
  end

  local pool = disk()
  if not pool then
    ui.message({ "Slate Drop keeps its files in the RAID.", "There is no storage pool." })
    return
  end
  local key = ctx.account.key
  local pins = {}
  web.open()

  local downloadsRoot = "/raid/" .. web.downloads(ctx.account)

  local function ensureFolder(path)
    if not vfs.isDir(path) then vfs.makeDir(path) end
    return vfs.isDir(path)
  end

  local function ask(server, action, args)
    args = args or {}
    if server.here or tonumber(server.server) == web.computerId() then
      return services.dispatch("drop", disk(), key, action, args)
    end
    local function needsPin(text)
      return text ~= nil and tostring(text):lower():find("pin", 1, true) ~= nil
    end

    local result, err = web.ask(server.server, "drop", action, args, 6)
    if type(result) ~= "table" then
      if not needsPin(err) then
        return { error = tostring(err or "the drop did not answer") }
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
    local again, retryErr = web.ask(server.server, "drop", action, retryArgs, 6)
    if type(again) ~= "table" then
      if needsPin(retryErr) then pins[id] = nil end
      return { error = tostring(retryErr or "the drop did not answer") }
    end
    if again.error and needsPin(again.error) then
      pins[id] = nil
    else
      pins[id] = pin
    end
    return again
  end

  local function findServers()
    local servers = {}
    if web.available() > 0 then
      for _, site in ipairs(web.catalog(2.5)) do
        if site.service == "drop" then servers[#servers + 1] = site end
      end
    end
    return servers
  end

  local function parent(path)
    local clean = tostring(path):gsub("/+$", "")
    local up = clean:match("^(.*)/[^/]+$")
    if not up or up == "" then return "/" end
    return up
  end

  -- Browse the RAID for the file to upload, so nobody has to type a path.
  local function pickFile()
    local directory = "/raid/users/" .. tostring(ctx.account.key)
    while true do
      local names = vfs.list(directory) or {}
      table.sort(names)
      local labels, targets = {}, {}

      labels[#labels + 1] = "Type a path instead"
      targets[#targets + 1] = { kind = "typed" }
      if directory ~= "/" and directory ~= "/raid" then
        labels[#labels + 1] = ".. (folder up)"
        targets[#targets + 1] = { kind = "up" }
      end
      for _, name in ipairs(names) do
        local path = directory .. "/" .. name
        if vfs.isDir(path) then
          labels[#labels + 1] = name .. "/"
          targets[#targets + 1] = { kind = "dir", path = path }
        end
      end
      for _, name in ipairs(names) do
        local path = directory .. "/" .. name
        if not vfs.isDir(path) then
          labels[#labels + 1] = name .. "   " .. util.formatBytes(vfs.getSize(path))
          targets[#targets + 1] = { kind = "file", path = path }
        end
      end
      labels[#labels + 1] = "Cancel"

      local choice = ui.menu("Pick a file   " .. directory, labels, "enter picks   q back")
      if not choice or choice == #labels then return nil end

      local target = targets[choice]
      if not target then
        return nil
      elseif target.kind == "typed" then
        return ui.prompt("File path", "/raid/")
      elseif target.kind == "up" then
        directory = parent(directory)
      elseif target.kind == "dir" then
        directory = target.path
      else
        return target.path
      end
    end
  end

  local function download(server, file)
    local result = ask(server, "get", { name = file.name })
    if result.error then
      ui.message({ "Could not download that file:", tostring(result.error) })
      return
    end
    local folder = downloadsRoot .. "/" .. tostring(server.server)
    if not ensureFolder(downloadsRoot) or not ensureFolder(folder) then
      ui.message({ "Could not make the downloads folder:", folder })
      return
    end
    local target = folder .. "/" .. safeName(file.name)
    if vfs.exists(target) and not ui.confirm("Replace the downloaded " .. safeName(file.name) .. "?") then
      return
    end
    local handle, openErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Could not save it:", tostring(openErr or target) })
      return
    end
    handle.write(result.body or "")
    handle.close()
    if vfs.lastWriteError then
      ui.message({ "Could not save it:", tostring(vfs.lastWriteError) })
      return
    end
    ui.message({
      "Saved " .. target,
      "",
      "It is in your downloads folder, ready for Files or the Editor.",
    })
  end

  local function upload(server)
    local path = pickFile()
    if not path or path == "" then return end

    local handle, err = vfs.open(path, "r")
    if not handle then
      ui.message({ "Could not read that file:", tostring(err or path) })
      return
    end
    local body = handle.readAll() or ""
    handle.close()

    if #body == 0 then
      ui.message({ "That file is empty." })
      return
    end
    if #body > services.DROP_MAX then
      ui.message({ "Files on Slate Drop are limited to " .. services.DROP_MAX .. " bytes." })
      return
    end

    local name = safeName(vfs.getName(path))
    local listing = ask(server, "list", {})
    for _, file in ipairs(listing.files or {}) do
      if file.name == name then
        if not ui.confirm("Replace " .. name .. " on " .. tostring(server.serverName) .. "?") then
          return
        end
        break
      end
    end

    local result = ask(server, "put", {
      name = name, body = body, from = ctx.account.name,
    })
    if result.error then
      ui.message({ "The upload did not go through:", tostring(result.error) })
    else
      ui.message({ (result.replaced and "Replaced " or "Uploaded ")
        .. tostring(result.name) .. " (" .. util.formatBytes(result.size or #body) .. ")." })
    end
  end

  local function files(server)
    while true do
      local result = ask(server, "list", {})
      if result.error then
        ui.message({ "Could not read the drop:", tostring(result.error) })
        return
      end

      local labels = {}
      for _, file in ipairs(result.files or {}) do
        labels[#labels + 1] = string.format("%-20s %8s  %s",
          tostring(file.name), util.formatBytes(file.size or 0), tostring(file.from))
      end
      local count = #labels
      if count == 0 then labels[1] = "(nothing shared yet)" end
      labels[#labels + 1] = "Upload a file"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Slate Drop   " .. tostring(server.serverName), labels,
        "enter opens   q back")
      if not choice or choice == #labels then return end
      if choice == count + 1 then
        upload(server)
      else
        local file = result.files and result.files[choice]
        if file then
          local action = ui.menu(file.name,
            { "Download " .. file.name, "Back" },
            util.formatBytes(file.size or 0) .. "   from " .. tostring(file.from))
          if action == 1 then download(server, file) end
        end
      end
    end
  end

  local function hostDrop()
    local pin = services.ensureServicePin(pool, key, web.available() > 0)
    web.pin = pin
    web.offers = { { key = "drop", name = "Slate Drop" } }
    web.showPage = false
    web.handler = services.handler("drop", pool, key)

    local timer = os.startTimer(1)
    while true do
      local width, height = term.getSize()
      local result = services.dropList(pool, key)
      local files, bytes = result.files or {}, 0
      for _, file in ipairs(files) do bytes = bytes + (file.size or 0) end

      ui.clear(colors.black)
      ui.bar(1, " SLATE DROP HOST", colors.white, colors.blue)
      ui.text(1, 3, ctx.account.name .. "'s drop", colors.yellow, colors.black)
      ui.text(1, 4, "files in users/" .. key .. "/drop/", colors.lightGray, colors.black)
      if web.available() > 0 then
        ui.text(1, 5, "online as " .. web.serverName(), colors.lime, colors.black)
      else
        ui.text(1, 5, "no modem: only this computer can use it", colors.red, colors.black)
      end
      ui.text(1, 7, string.format("%d file%s, %s", #files,
        #files == 1 and "" or "s", util.formatBytes(bytes)), colors.white, colors.black)
      ui.text(1, 8, pin ~= "" and ("service PIN: " .. pin) or "service PIN: open",
        pin ~= "" and colors.lime or colors.yellow, colors.black)

      local row = 9
      for _, file in ipairs(files) do
        if row > height - 3 then break end
        ui.fill(1, row, width, string.format("  %-24s %8s  %s",
          tostring(file.name), util.formatBytes(file.size or 0), tostring(file.from)),
          colors.white, colors.black)
        row = row + 1
      end
      if #files == 0 then
        ui.text(1, row, "  visitors upload files from their own computers",
          colors.gray, colors.black)
      end
      ui.footer("L service PIN   Q stop hosting   " .. web.CHANNEL .. " channel")

      local event, a, b, c, message = os.pullEventRaw()
      if event == "timer" and a == timer then
        timer = os.startTimer(1)
      elseif event == "key" then
        if a == ui.keys.q or a == ui.keys.escape then
          break
        elseif a == ui.keys.l then
          local value = ui.password("New service PIN (blank opens the drop)")
          if value ~= nil then
            services.setServicePin(pool, key, value)
            pin = value
          end
        end
      elseif event == "modem_message" and type(message) == "table" then
        local reply = web.serve(pool, ctx.account, message)
        if reply then web.sendReplies(reply) end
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
    local choice = ui.menu("Slate Drop",
      { "Find a drop on the web", "Host a drop on this computer", "Back" },
      "enter opens   q back")
    if choice == 2 then
      hostDrop()
      return
    end
    if choice ~= 1 then return end

    local servers = findServers()
    local hosted = hosting.load(disk(), ctx.account)
    if hosted and hosted.services.drop then
      table.insert(servers, 1, {
        name = "This computer", server = hosted.server,
        serverName = web.serverName() .. " (here)", here = true,
      })
    end
    if #servers == 0 then
      ui.message({
        "No drop answered on the web.",
        "",
        "Run Slate Drop on another computer and choose",
        "\"Host a drop on this computer\", then connect from here.",
      })
      return
    end
    local labels = {}
    for _, site in ipairs(servers) do
      labels[#labels + 1] = string.format("%-20s %s", tostring(site.name), tostring(site.serverName))
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Drops on the web", labels, "enter connects   q back")
    if not pick or pick == #labels then return end
    server = servers[pick]
  end

  files(server)
  web.close()
end

return M
]==],
  ["slate/apps/editor.lua"] = [==[
-- slate/apps/editor.lua : text editor with a toggleable Lua coding mode.
--
--   editor.run(ctx)          asks for a file, useful from the menu
--   editor.run(ctx, "/path") opens that file, used by the Files app
--
-- F6 turns the Lua mode on and off: line numbers, syntax colouring and
-- automatic indentation. F7 saves, F4 spellchecks, Esc leaves (asking about
-- unsaved work). F4/F6/F7 are used because Minecraft itself takes F2
-- (screenshot), F3 (debug) and F5 (third person), so those never reach the
-- computer.
local M = {
  name = "Editor",
  description = "edit text and Lua",
  guiWidth = 46,
  guiHeight = 17,
}

local KINDS = {
  keyword = colors.magenta,
  string = colors.yellow,
  comment = colors.gray,
  number = colors.orange,
  operator = colors.lightBlue,
}

function M.run(ctx, openedPath)
  local ui = ctx.ui
  local root = ctx.root or "/slate"
  local textedit = dofile(root .. "/lib/textedit.lua")
  local luasyntax = dofile(root .. "/lib/luasyntax.lua")
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)
  local spelllib = dofile(root .. "/lib/spell.lua")
  local luacomplete = dofile(root .. "/lib/luacomplete.lua")

  local lines = { "" }

  local function readFile(target)
    local handle, err = vfs.open(target, "r")
    if not handle then return nil, err end
    local ok, text = pcall(handle.readAll, handle)
    handle.close()
    if not ok or type(text) ~= "string" then return nil, "the file could not be read" end
    return text
  end

  local function loadInto(target)
    local text, err = readFile(target)
    if text then
      lines = textedit.split(text)
      return true
    end
    -- A file that exists but cannot be read must not be replaced silently.
    if vfs.exists(target) then
      ui.message({ "Could not read this file:", target, "", tostring(err or "") })
      return false
    end
    return true
  end

  local function cleanPath(value)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = "/" .. value end
    return value
  end

  local path = cleanPath(openedPath)

  if path then
    if not loadInto(path) then return end
  else
    local entered = ui.prompt("file (/slate/... or /raid/...): ")
    if entered == nil then return end
    path = cleanPath(entered)
    if path and not loadInto(path) then return end
  end

  local luaMode = (not path) or path:lower():match("%.lua$") ~= nil
  local row, col = 1, 1
  local topRow, leftCol = 1, 0
  local modified = false
  local running = true

  local function save()
    local target = path
    if not target then
      target = cleanPath(ui.prompt("save as: "))
      if not target then return false end
    end

    local text = textedit.join(lines)
    local handle, writeErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write this file:", target, "", tostring(writeErr or "") })
      return false
    end
    handle.write(text)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The file was not saved:", target, "", why })
      return false
    end
    if vfs.getSize(target) ~= #text then
      ui.message({ "The file was not written completely:", target })
      return false
    end

    path = target
    modified = false
    return true
  end

  local checker, checkerErr

  local function ensureChecker()
    if checker then return true end
    checker, checkerErr = spelllib.load(vfs, root .. "/data/words.txt",
      root .. "/data/spell-ignore.txt")
    if checker then return true end
    ui.message({ "Spellcheck is not available.", "", tostring(checkerErr or "") },
      "Spellcheck")
    return false
  end

  local function spellCheck()
    if not ensureChecker() then return end

    while true do
      local issues, stats = spelllib.check(checker, lines)
      if #issues == 0 then
        ui.message({ "No spelling issues found.", "",
          string.format("%d words checked.", stats.words) }, "Spellcheck")
        return
      end

      local width = term.getSize()
      local items = {}
      for index, issue in ipairs(issues) do
        local count = issue.count > 1 and (" x" .. issue.count) or ""
        local label = string.format("%s  %d:%d%s", issue.word,
          issue.line, issue.col, count)
        items[index] = label:sub(1, math.max(1, width - 4))
      end

      local choice = ui.menu("Spellcheck", items,
        string.format("%d word(s)   enter opens   q closes", #issues))
      if not choice then return end

      local issue = issues[choice]
      local suggestions = spelllib.suggest(checker, issue.word, 3)
      local actions = { "Jump to the word" }
      for _, suggestion in ipairs(suggestions) do
        actions[#actions + 1] = "Change to " .. suggestion
      end
      actions[#actions + 1] = "Add to dictionary"
      actions[#actions + 1] = "Ignore for now"

      local action = ui.menu("Spell: " .. issue.word, actions,
        string.format("%d:%d", issue.line, issue.col))
      if action == 1 then
        row = math.max(1, math.min(#lines, issue.line))
        col = math.max(1, math.min(#(lines[row] or "") + 1, issue.col))
        return

      elseif action and action >= 2 and action <= 1 + #suggestions then
        local replacement = suggestions[action - 1]
        if issue.token and issue.token:sub(1, 1):match("%u") then
          replacement = replacement:sub(1, 1):upper() .. replacement:sub(2)
        end

        local lineText = lines[issue.line] or ""
        local start = issue.col
        local ending = start + issue.length - 1
        if lineText:sub(start, ending):lower() ~= issue.word then
          local found = lineText:lower():find(issue.word, 1, true)
          if found then start, ending = found, found + issue.length - 1 end
        end
        if lineText:sub(start, ending):lower() == issue.word then
          lines[issue.line] = lineText:sub(1, start - 1) .. replacement
            .. lineText:sub(ending + 1)
          row, col = issue.line, start + #replacement
          modified = true
        end

      elseif action == #actions then
        checker.ignore[issue.word] = true

      elseif action == #actions - 1 then
        local ok, why = spelllib.addIgnore(checker, issue.word)
        if not ok then
          ui.message({ "Could not add that word.", "", tostring(why or "") },
            "Spellcheck")
        end
      end
    end
  end

  local function tabComplete()
    if not luaMode then return false end

    local text = lines[row] or ""
    local from = col
    while from > 1 and text:sub(from - 1, from - 1):match("[%w_]") do
      from = from - 1
    end
    local prefix = text:sub(from, col - 1)
    if #prefix < 3 then return false end

    local after = col
    while after <= #text and text:sub(after, after):match("[%w_]") do
      after = after + 1
    end
    local current = text:sub(from, after - 1)
    local choices = luacomplete.candidates(prefix, lines, current)
    if #choices == 0 then return false end

    -- Extend to the shared part first; a second Tab opens the menu.
    local common = luacomplete.commonPrefix(choices)
    if #common > #prefix then
      lines[row] = text:sub(1, from - 1) .. common .. text:sub(after)
      col = from + #common
      modified = true
      return true
    end

    local choice = ui.menu("Complete: " .. prefix, choices,
      "enter inserts   q cancels")
    if not choice then return true end
    local value = choices[choice]
    lines[row] = text:sub(1, from - 1) .. value .. text:sub(after)
    col = from + #value
    modified = true
    return true
  end

  local function draw()
    local width, height = term.getSize()
    if height < 4 then return end

    local gutter = luaMode and (#tostring(#lines) + 1) or 0
    local viewRows = height - 2
    local contentWidth = math.max(1, width - gutter)

    if row < topRow then topRow = row end
    if row > topRow + viewRows - 1 then topRow = row - viewRows + 1 end
    if topRow < 1 then topRow = 1 end
    if col - 1 < leftCol then leftCol = col - 1 end
    if col - 1 - leftCol >= contentWidth then leftCol = col - 1 - contentWidth + 1 end
    if leftCol < 0 then leftCol = 0 end

    term.setBackgroundColor(colors.black)
    term.clear()

    -- header: file name, modified marker, mode badge
    term.setCursorPos(1, 1)
    term.setBackgroundColor(colors.gray)
    term.setTextColor(colors.white)
    term.clearLine()
    local title = (path or "(new file)") .. (modified and " *" or "")
    term.write(title:sub(1, math.max(1, width - 9)))
    local badge = luaMode and " LUA " or " TEXT "
    if #badge <= width then
      term.setCursorPos(width - #badge + 1, 1)
      term.setBackgroundColor(luaMode and colors.blue or colors.lightGray)
      term.write(badge)
    end

    -- Replay the lines above the viewport so a long comment or string that
    -- started off screen is still coloured correctly.
    local state = {}
    for lineIndex = 1, topRow - 1 do
      local _, carried = luasyntax.scan(lines[lineIndex] or "", state)
      state = carried
    end

    for offset = 0, viewRows - 1 do
      local lineIndex = topRow + offset
      local text = lines[lineIndex]
      local screenRow = 2 + offset
      if text then
        if luaMode then
          local number = tostring(lineIndex)
          term.setCursorPos(1, screenRow)
          term.setBackgroundColor(colors.black)
          term.setTextColor(colors.gray)
          term.write(string.rep(" ", math.max(0, gutter - 1 - #number)) .. number .. " ")
        end

        local spans
        spans, state = luasyntax.scan(text, state)
        local colours = {}
        for _, span in ipairs(spans) do
          local colour = KINDS[span.kind] or colors.white
          for index = span.from, math.min(span.to, #text) do
            colours[index] = colour
          end
        end

        term.setCursorPos(gutter + 1, screenRow)
        term.setBackgroundColor(colors.black)
        local current
        local buffer = {}
        local function flush()
          if current and #buffer > 0 then
            term.setTextColor(current)
            term.write(table.concat(buffer))
            buffer = {}
          end
        end
        for column = 1, contentWidth do
          local index = leftCol + column
          local char = text:sub(index, index)
          if char == "" then char = " " end
          local colour = colours[index] or colors.white
          if colour ~= current then
            flush()
            current = colour
          end
          buffer[#buffer + 1] = char
        end
        flush()
      end
    end

    term.setCursorPos(1, height)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.gray)
    term.clearLine()
    local status = string.format("%d:%d  F6 lua %s  F7 save  F4 spell  Esc",
      row, col, luaMode and "on" or "off")
    term.write(status:sub(1, width))

    term.setCursorBlink(true)
    local cursorX = math.max(1, math.min(width, gutter + col - leftCol))
    term.setCursorPos(cursorX, 2 + math.max(0, math.min(viewRows - 1, row - topRow)))
  end

  local function clampColumn()
    col = math.max(1, math.min(col, #(lines[row] or "") + 1))
  end

  local function pageStep()
    local _, height = term.getSize()
    return math.max(1, height - 4)
  end

  while running do
    draw()
    local event, value, x, y = os.pullEvent()
    if event == "terminate" then return end

    if event == "char" then
      row, col = textedit.insert(lines, row, col, value)
      modified = true

    elseif event == "paste" then
      row, col = textedit.insert(lines, row, col, tostring(value or ""))
      modified = true

    elseif event == "key" then
      local key = value
      if key == ui.keys.enter then
        local indent = luaMode and textedit.autoIndent(lines[row]) or ""
        row, col = textedit.newline(lines, row, col, indent)
        modified = true
      elseif key == ui.keys.backspace then
        row, col = textedit.backspace(lines, row, col)
        modified = true
      elseif key == ui.keys.delete then
        row, col = textedit.delete(lines, row, col)
        modified = true
      elseif key == ui.keys.left then
        if col > 1 then
          col = col - 1
        elseif row > 1 then
          row, col = row - 1, #lines[row - 1] + 1
        end
      elseif key == ui.keys.right then
        if col <= #lines[row] then
          col = col + 1
        elseif row < #lines then
          row, col = row + 1, 1
        end
      elseif key == ui.keys.up then
        row = math.max(1, row - 1)
        clampColumn()
      elseif key == ui.keys.down then
        row = math.min(#lines, row + 1)
        clampColumn()
      elseif key == ui.keys.pageUp then
        row = math.max(1, row - pageStep())
        clampColumn()
      elseif key == ui.keys.pageDown then
        row = math.min(#lines, row + pageStep())
        clampColumn()
      elseif key == ui.keys.home then
        col = 1
      elseif key == ui.keys["end"] then
        col = #lines[row] + 1
      elseif key == ui.keys.tab then
        if not (luaMode and tabComplete()) then
          local spaces = luaMode and "  " or "    "
          row, col = textedit.insert(lines, row, col, spaces)
          modified = true
        end
      elseif key == ui.keys.f6 or key == ui.keys.f2 then
        luaMode = not luaMode
        leftCol = 0
      elseif key == ui.keys.f7 or key == ui.keys.f5 then
        save()
      elseif key == ui.keys.f4 then
        spellCheck()
      elseif key == ui.keys.escape or key == ui.keys.q then
        if modified then
          local choice = ui.menu("Unsaved changes", { "Save and close", "Discard changes", "Keep editing" })
          if choice == 1 then
            if save() then running = false end
          elseif choice == 2 then
            running = false
          end
        else
          running = false
        end
      end

    elseif event == "mouse_click" then
      local width, height = term.getSize()
      local gutter = luaMode and (#tostring(#lines) + 1) or 0
      if y >= 2 and y <= height - 1 then
        row = math.max(1, math.min(#lines, topRow + (y - 2)))
        col = math.max(1, math.min(#lines[row] + 1, leftCol + (x - gutter)))
      end

    elseif event == "mouse_scroll" then
      -- The wheel scrolls the text, three lines a notch.
      local step = (value == 1) and -3 or 3
      row = math.max(1, math.min(#lines, row + step))
      clampColumn()

    elseif event == "term_resize" then
      -- the next draw re-wraps and re-scrolls
    end
  end

  term.setCursorBlink(false)
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
]==],
  ["slate/apps/files.lua"] = [==[
-- slate/apps/files.lua : browse the computer's files and open them.
-- Works in the shell and in a desktop window; on the desktop it opens the
-- editor in its own window instead of taking over the browser.
local M = {
  name = "Files",
  description = "browse and edit files",
  guiWidth = 46,
  guiHeight = 17,
}

function M.run(ctx, startPath)
  local ui, util = ctx.ui, ctx.util
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local home = "/raid/users/" .. tostring(ctx.account and ctx.account.key or "")
  -- Start in the RAID so all the files are visible in one tree, and use H to
  -- jump to this user's own folder.
  local start = vfs.normalise(startPath or "/raid")
  local cwd = vfs.isDir(start) and start or "/"
  local selected = 1
  local top = 1
  local entries = {}
  local running = true

  local function full(name)
    if cwd == "/" then return "/" .. name end
    return cwd .. "/" .. name
  end

  local function load()
    local names = vfs.list(cwd)
    if not names then
      ui.message({ "This folder cannot be read:", cwd })
      return
    end

    table.sort(names, function(left, right)
      local leftDir, rightDir = vfs.isDir(full(left)), vfs.isDir(full(right))
      if leftDir ~= rightDir then return leftDir end
      return left:lower() < right:lower()
    end)

    local list = {}
    if cwd ~= "/" then list[1] = { name = "..", up = true } end
    for _, name in ipairs(names) do
      list[#list + 1] = {
        name = name,
        dir = vfs.isDir(full(name)),
        size = vfs.getSize(full(name)),
      }
    end
    entries = list
    if selected > #entries then selected = math.max(1, #entries) end
  end

  local function openEditor(target)
    if ctx.openWindow then
      ctx.openWindow("editor", target)
      return
    end
    local ok, editor = pcall(dofile, ctx.root .. "/apps/editor.lua")
    if ok and type(editor) == "table" and type(editor.run) == "function" then
      editor.run(ctx, target)
    end
  end

  local function openEntry()
    local entry = entries[selected]
    if not entry then return end
    if entry.up then
      cwd = cwd:match("^(.*)/[^/]*$") or "/"
      if cwd == "" then cwd = "/" end
      selected, top = 1, 1
    elseif entry.dir then
      cwd = full(entry.name)
      selected, top = 1, 1
    else
      openEditor(full(entry.name))
    end
    load()
  end

  local function viewEntry()
    local entry = entries[selected]
    if not entry or entry.up or entry.dir then return end
    local handle, readErr = vfs.open(full(entry.name), "r")
    if not handle then
      ui.message({ "Cannot read this file:", full(entry.name), "", tostring(readErr or "") })
      return
    end
    local data = handle.readAll() or ""
    handle.close()
    ui.pager(entry.name, data)
  end

  local function askName(prompt)
    local value = ui.prompt(prompt)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    return value
  end

  local function newFile()
    local name = askName("new file name: ")
    if not name then return end
    local target = full(name)
    if vfs.exists(target) then
      ui.message({ "That already exists:", target })
      return
    end
    local handle, createErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot create this file:", target, "", tostring(createErr or "") })
      return
    end
    handle.close()
    load()
    for index, entry in ipairs(entries) do
      if entry.name == name then selected = index end
    end
    openEditor(target)
    load()
  end

  local function newFolder()
    local name = askName("new folder name: ")
    if not name then return end
    local target = full(name)
    local ok, err = vfs.makeDir(target)
    if not ok then ui.message({ "Could not create the folder:", tostring(err) }) end
    load()
  end

  local function rename()
    local entry = entries[selected]
    if not entry or entry.up then return end
    local name = ui.prompt("rename to: ", entry.name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return end
    local target = full(name)
    if vfs.exists(target) then
      ui.message({ "That already exists:", target })
      return
    end
    local ok, err = vfs.move(full(entry.name), target)
    if not ok then ui.message({ "Could not rename:", tostring(err) }) end
    load()
  end

  local function remove()
    local entry = entries[selected]
    if not entry or entry.up then return end
    local choice = ui.menu("Delete " .. entry.name .. "?", { "Delete", "Cancel" })
    if choice ~= 1 then return end
    local ok, err = vfs.delete(full(entry.name))
    if not ok then
      ui.message({ "Could not delete:", tostring(err), "", "Only empty folders can be removed." })
    end
    load()
  end

  local function draw()
    load()
    local width, height = term.getSize()
    if height < 4 then return end
    local rows = height - 3

    if selected < top then top = selected end
    if selected > top + rows - 1 then top = selected - rows + 1 end
    if top < 1 then top = 1 end

    ui.clear(colors.black)
    ui.header("Files   " .. cwd,
      string.format("%d entries   %s free", #entries, util.formatBytes(vfs.getFreeSpace(cwd))))

    for offset = 0, rows - 1 do
      local index = top + offset
      local entry = entries[index]
      if entry then
        local active = index == selected
        local fg = active and colors.black or (entry.dir and colors.lightBlue or colors.white)
        local bg = active and colors.yellow or colors.black
        local label
        if entry.up then
          label = ".."
        elseif entry.dir then
          label = entry.name .. "/"
        else
          label = entry.name
        end
        local line = " " .. label
        if entry.size and not entry.dir and not entry.up then
          local size = util.formatBytes(entry.size)
          local room = width - #line - 2
          if room >= #size + 1 then
            line = line .. string.rep(" ", room - #size + 1) .. size
          end
        end
        ui.fill(1, 3 + offset, width, line, fg, bg)
      end
    end

    ui.footer("enter open n file d dir r name x del h home")
  end

  while running do
    draw()
    local event, value, x, y = os.pullEvent()
    if event == "terminate" then return end

    if event == "key" then
      local key = value
      if key == ui.keys.enter or key == ui.keys.e then
        openEntry()
      elseif key == ui.keys.up or key == ui.keys.w then
        if #entries > 0 then
          selected = ((selected - 2) % #entries) + 1
        end
      elseif key == ui.keys.down or key == ui.keys.s then
        if #entries > 0 then
          selected = (selected % #entries) + 1
        end
      elseif key == ui.keys.pageUp then
        selected = math.max(1, selected - math.max(1, select(2, term.getSize()) - 4))
      elseif key == ui.keys.pageDown then
        selected = math.min(#entries, selected + math.max(1, select(2, term.getSize()) - 4))
      elseif key == ui.keys.v then
        viewEntry()
      elseif key == ui.keys.n then
        newFile()
      elseif key == ui.keys.d then
        newFolder()
      elseif key == ui.keys.r then
        rename()
      elseif key == ui.keys.h then
        if vfs.isDir(home) then
          cwd = home
          selected, top = 1, 1
        else
          ui.message({ "No personal folder yet.", "", "It is created when you sign in." })
        end
      elseif key == ui.keys.x then
        remove()
      elseif key == ui.keys.q then
        if cwd ~= "/" then
          cwd = cwd:match("^(.*)/[^/]*$") or "/"
          if cwd == "" then cwd = "/" end
          selected, top = 1, 1
        else
          running = false
        end
      elseif key == ui.keys.escape then
        -- Esc leaves the browser from anywhere; Q walks up the tree.
        running = false
      end

    elseif event == "mouse_click" then
      local height = select(2, term.getSize())
      if y >= 3 and y <= height - 1 then
        local index = top + (y - 3)
        if entries[index] then
          selected = index
          openEntry()
        end
      end

    elseif event == "mouse_scroll" then
      -- The wheel walks the list, three files a notch.
      if #entries > 0 then
        local step = (value == 1) and -3 or 3
        selected = math.max(1, math.min(#entries, selected + step))
      end

    elseif event == "term_resize" then
      -- the next draw re-fits the list
    end
  end

  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
]==],
  ["slate/apps/jukebox.lua"] = [==[
-- slate/apps/jukebox.lua : play Note Block Studio songs on every speaker.
--
-- Four short tunes are built in. The rest of the library is files:
--
--   /raid/users/<you>/music/*.nbs   your own songs
--   /raid/shared/music/*.nbs        songs everybody can play
--
-- .nbt is accepted too: either an NBS song with that extension or a gzipped
-- Minecraft structure export made of note blocks. The "Create a song" screen
-- writes a real .nbs into your music folder, and "Add a song from a file"
-- copies a downloaded song there, so a tune can be added without leaving Slate.
local M = { name = "Jukebox", description = "play .nbs songs on the speakers" }

local BUILTINS = {
  {
    name = "Ode to Joy",
    tempo = 0.26,
    notes = {
      { 10, 1 }, { 10, 1 }, { 11, 1 }, { 13, 1 }, { 13, 1 }, { 11, 1 }, { 10, 1 }, { 8, 1 },
      { 6, 1 }, { 6, 1 }, { 8, 1 }, { 10, 1 }, { 10, 1.5 }, { 8, 0.5 }, { 8, 2 },
      { 10, 1 }, { 10, 1 }, { 11, 1 }, { 13, 1 }, { 13, 1 }, { 11, 1 }, { 10, 1 }, { 8, 1 },
      { 6, 1 }, { 6, 1 }, { 8, 1 }, { 10, 1 }, { 8, 1.5 }, { 6, 0.5 }, { 6, 2 },
    },
  },
  {
    name = "Twinkle",
    tempo = 0.3,
    notes = {
      { 6, 1 }, { 6, 1 }, { 13, 1 }, { 13, 1 }, { 15, 1 }, { 15, 1 }, { 13, 2 },
      { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 1 }, { 8, 1 }, { 6, 2 },
      { 13, 1 }, { 13, 1 }, { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 2 },
      { 13, 1 }, { 13, 1 }, { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 2 },
      { 6, 1 }, { 6, 1 }, { 13, 1 }, { 13, 1 }, { 15, 1 }, { 15, 1 }, { 13, 2 },
      { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 1 }, { 8, 1 }, { 6, 2 },
    },
  },
  {
    name = "Arpeggio",
    tempo = 0.22,
    instrument = "guitar",
    notes = {
      { 6, 1 }, { 10, 1 }, { 13, 1 }, { 18, 1 }, { 13, 1 }, { 10, 1 }, { 6, 1 }, { 22, 1 },
      { 18, 1 }, { 13, 1 }, { 10, 1 }, { 6, 1 }, { 10, 1 }, { 13, 1 }, { 18, 1 }, { 22, 2 },
    },
  },
  {
    name = "Low bells",
    tempo = 0.45,
    instrument = "bell",
    notes = {
      { 0, 1 }, { 6, 1 }, { 12, 1 }, { 6, 1 }, { 0, 1 }, { 6, 1 }, { 12, 1 }, { 18, 2 },
      { 12, 1 }, { 6, 1 }, { 0, 1 }, { 12, 1 }, { 6, 1 }, { 0, 2 },
    },
  },
}

local function speakerList(util)
  local speakers = {}
  for _, name in ipairs(util.findPeripherals("speaker")) do
    local speaker = peripheral.wrap(name)
    if speaker and speaker.playNote then speakers[#speakers + 1] = speaker end
  end
  return speakers
end

local function safeFile(name)
  local clean = tostring(name or "song"):lower()
  clean = clean:gsub("[^%w%._%-]", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if clean == "" then clean = "song" end
  if not clean:match("%.nbs$") then clean = clean .. ".nbs" end
  return clean
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to use the Jukebox." })
    return
  end

  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local songLib = dofile(ctx.root .. "/lib/song.lua")(util)
  local nbtLib = dofile(ctx.root .. "/lib/nbt.lua")(util)
  local speakers = speakerList(util)
  local key = ctx.account.key
  local ownFolder = "/raid/users/" .. tostring(key) .. "/music"

  local builtins = {}
  for _, entry in ipairs(BUILTINS) do
    builtins[#builtins + 1] = songLib.fromNotes(entry.name, entry.tempo, entry.notes, entry.instrument)
  end

  local function ensureOwnFolder()
    if vfs.isDir(ownFolder) then return true end
    local ok, err = vfs.makeDir(ownFolder)
    if not ok then return nil, err end
    return true
  end

  -- Read every song file once; a broken file is remembered so the menu can
  -- say why it will not play instead of silently hiding it.
  local function scan()
    local found, broken = {}, {}
    ensureOwnFolder()
    local folders = {
      { path = ownFolder, source = "yours" },
      { path = "/raid/shared/music", source = "shared" },
    }
    for _, folder in ipairs(folders) do
      local names = vfs.list(folder.path)
      if names then
        table.sort(names)
        for _, name in ipairs(names) do
          local path = folder.path .. "/" .. name
          if songLib.isSongName(name) and not vfs.isDir(path) then
            local music, err = songLib.load(vfs, path, nbtLib)
            if music then
              music.path = path
              music.source = folder.source
              music.file = name
              found[#found + 1] = music
            else
              broken[#broken + 1] = { name = name, reason = tostring(err) }
            end
          end
        end
      end
    end
    table.sort(found, function(a, b)
      return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return found, broken
  end

  local function drawPlaying(music, progress)
    ui.clear(colors.black)
    ui.bar(1, " playing " .. tostring(music.name) .. "   -   any key stops",
      colors.white, colors.magenta)
    if ui.inWindow then
      ui.text(1, 2, " " .. tostring(music.author or "") .. "   " .. tostring(progress),
        colors.lightGray, colors.black)
    else
      ui.text(1, 3, " " .. tostring(music.author or "") .. "   " .. tostring(progress),
        colors.lightGray, colors.black)
    end
  end

  local function waitFor(seconds)
    if seconds <= 0 then return true end
    local timer = os.startTimer(seconds)
    while true do
      local event, value = os.pullEvent()
      if event == "terminate" then return false end
      if event == "key" or event == "mouse_click" then return false end
      if event == "timer" and value == timer then return true end
    end
  end

  local function playNote(speaker, note)
    if note.volume and note.volume <= 0 then return end
    if note.sound and speaker.playSound then
      pcall(speaker.playSound, note.sound, note.volume or 2, 1)
    else
      pcall(speaker.playNote, note.instrument or "harp", note.volume or 2, note.pitch or 6)
    end
  end

  local function play(music)
    if #speakers == 0 then
      ui.message({ "No speaker attached.", "", "Place a speaker next to the computer." })
      return
    end
    local groups = songLib.groups(music)
    if #groups == 0 then
      ui.message({ "This song has no notes in it.", "", tostring(music.name) })
      return
    end

    local tps = math.max(0.01, tonumber(music.tps) or 10)
    local index = 1
    while index <= #groups do
      local group = groups[index]
      -- A speaker accepts at most eight notes in a tick. A huge chord is
      -- trimmed rather than failing every note in it.
      local notes = group.notes
      if #notes > 8 then
        local trimmed = {}
        for position = 1, 8 do trimmed[position] = notes[position] end
        notes = trimmed
      end
      for _, speaker in ipairs(speakers) do
        for _, note in ipairs(notes) do playNote(speaker, note) end
      end

      local nextTick = groups[index + 1] and groups[index + 1].tick
      local wait = nextTick and ((nextTick - group.tick) / tps + 0.02) or (2 / tps + 0.15)
      drawPlaying(music, string.format("tick %d/%d", group.tick, music.length or group.tick))
      if wait > 0 and not waitFor(wait) then
        for _, speaker in ipairs(speakers) do pcall(speaker.stop) end
        return false
      end
      index = index + 1
    end
    for _, speaker in ipairs(speakers) do pcall(speaker.stop) end
    return true
  end

  -- A small step sequencer. It writes the same NBS files the player reads,
  -- so anything made here can be moved to another computer or shared.
  local function importSong()
    local path = ui.prompt("Path of a .nbs or .nbt file")
    if not path or path == "" then return end
    path = vfs.normalise(path)
    if not vfs.exists(path) or vfs.isDir(path) then
      ui.message({ "There is no file at " .. path .. "." })
      return
    end
    local music, why = songLib.load(vfs, path, nbtLib)
    if not music then
      ui.message({ "That file is not a playable song:", tostring(why or "unknown problem") })
      return
    end
    local handle = vfs.open(path, "rb")
    if not handle then
      ui.message({ "The file could not be read." })
      return
    end
    local raw = handle.readAll()
    handle.close()
    local name = tostring(vfs.getName(path)):lower()
    if not songLib.isSongName(name) then
      ui.message({ "Use a .nbs or .nbt file.", "Convert MP3/MP4 on a PC with tools/mp3-to-nbt.py first." })
      return
    end
    name = name:gsub("[^%w%._%-]", "_")
    if name == "" then name = "song.nbs" end
    ensureOwnFolder()
    local target = ownFolder .. "/" .. name
    if vfs.exists(target) and not ui.confirm("Replace " .. name .. "?") then return end
    local out, err = vfs.open(target, "wb")
    if not out then
      ui.message({ "Could not save the song:", tostring(err) })
      return
    end
    out.write(raw)
    out.close()
    ui.message({ "Copied " .. name .. " into your music folder." })
  end

  local function compose(startName)
    local draft = {
      name = startName or "New song",
      author = ctx.account.name,
      tps = 10,
      notes = {},
    }
    local selected = 1
    local cursor = 0

    local function addNote()
      if #speakers == 0 then
        ui.message({ "You can write a song without a speaker,", "but you will not hear it here." })
      end
      local instrument = ui.menu("Instrument",
        songLib.INSTRUMENTS, "enter picks   q cancels")
      if not instrument then return end
      local pitch = ui.prompt("Pitch 0-24 (6)", "", true)
      if not pitch then return end
      if util.trim(pitch) == "" then pitch = "6" end
      pitch = tonumber(pitch)
      if not pitch then
        ui.message({ "Pitch must be a number from 0 to 24." })
        return
      end
      pitch = math.max(0, math.min(24, math.floor(pitch)))
      local length = ui.prompt("Length in ticks (4)", "", true)
      if not length then return end
      length = math.max(1, math.min(400, math.floor(tonumber(length) or 4)))
      draft.notes[#draft.notes + 1] = {
        tick = cursor, layer = 0, instrument = instrument - 1,
        key = pitch + 33, velocity = 100,
      }
      cursor = cursor + length
      selected = #draft.notes
    end

    local function saveDraft()
      local name = ui.prompt("Song name (" .. draft.name .. ")", "", true)
      if not name then return end
      name = util.trim(name)
      if name ~= "" then draft.name = name end
      if draft.name == "" then return end
      local okFolder, folderErr = ensureOwnFolder()
      if not okFolder then
        ui.message({ "Could not make the music folder:", tostring(folderErr) })
        return
      end
      local file = safeFile(draft.name)
      local path = ownFolder .. "/" .. file
      if vfs.exists(path) and not ui.confirm("Replace " .. file .. "?") then return end
      local handle, err = vfs.open(path, "wb")
      if not handle then
        ui.message({ "Could not save the song:", tostring(err) })
        return
      end
      handle.write(songLib.write(draft))
      handle.close()
      ui.message({ "Saved /raid/users/" .. key .. "/music/" .. file, "",
        "It is in the library the next time the Jukebox opens." })
    end

    while true do
      local width, height = term.getSize()
      local rows = math.max(1, height - 4)
      local top = 1
      if selected > rows then top = selected - rows + 1 end
      ui.clear(colors.black)
      ui.bar(1, " Jukebox composer   " .. draft.name .. "   " .. draft.tps .. " t/s",
        colors.white, colors.blue)
      ui.text(1, 2, string.format("  %d note%s   next tick %d", #draft.notes,
        #draft.notes == 1 and "" or "s", cursor), colors.lightGray, colors.black)
      for offset = 0, rows - 1 do
        local index = top + offset
        local note = draft.notes[index]
        if note then
          local active = index == selected
          local instrument = songLib.INSTRUMENTS[(note.instrument or 0) + 1] or "harp"
          local pitch = math.max(0, math.min(24, (note.key or 33) - 33))
          ui.fill(1, 3 + offset, width, string.format("%s %5d  %-14s note %2d",
            active and " >" or "  ", note.tick, instrument, pitch),
            active and colors.yellow or colors.white,
            active and colors.gray or colors.black)
        end
      end
      ui.footer("A add   D delete last   T tempo   P play   S save   Q back")
      if #draft.notes == 0 then
        ui.text(1, 3, "  (no notes yet - press A to add the first one)", colors.gray, colors.black)
      end

      local event, value = os.pullEvent()
      if event == "terminate" then return end
      if event == "key" then
        local pressed = value
        if pressed == ui.keys.q or pressed == ui.keys.escape then
          return
        elseif pressed == ui.keys.a then
          addNote()
        elseif pressed == ui.keys.d then
          if #draft.notes > 0 then
            table.remove(draft.notes, math.min(selected, #draft.notes))
            selected = math.max(1, math.min(selected, #draft.notes))
          end
        elseif pressed == ui.keys.t then
          local valueText = ui.prompt("Ticks per second (" .. draft.tps .. ")", "", true)
          local tps = tonumber(valueText or "")
          if tps and tps >= 1 and tps <= 100 then draft.tps = tps end
        elseif pressed == ui.keys.p then
          play(draft)
        elseif pressed == ui.keys.s then
          saveDraft()
        elseif pressed == ui.keys.up or pressed == ui.keys.w then
          selected = math.max(1, selected - 1)
        elseif pressed == ui.keys.down or pressed == ui.keys.s then
          selected = math.min(math.max(1, #draft.notes), selected + 1)
        end
      end
    end
  end

  while true do
    local library, broken = scan()
    local labels = {}
    for _, music in ipairs(builtins) do labels[#labels + 1] = "  " .. music.name end
    if #library > 0 then labels[#labels + 1] = "---- songs on disk ----" end
    for _, music in ipairs(library) do
      labels[#labels + 1] = string.format("  %-24s %s", music.name,
        music.source == "shared" and "shared" or "")
    end
    local createIndex = #labels + 1
    labels[createIndex] = "  Create a song"
    local importIndex = #labels + 1
    labels[importIndex] = "  Add a song from a file"
    local folderIndex = #labels + 1
    labels[folderIndex] = "  Music folder"
    local rescanIndex = #labels + 1
    labels[rescanIndex] = "  Rescan"
    labels[#labels + 1] = "  Back"

    local choice = ui.menu("Jukebox   " .. #speakers .. " speaker(s)",
      labels, "enter plays   q back")
    if not choice then return end
    if choice == #labels then return end
    if choice == createIndex then
      compose()
    elseif choice == importIndex then
      importSong()
    elseif choice == folderIndex then
      ui.message({
        "Put .nbs songs in:",
        "/raid/users/" .. key .. "/music",
        "",
        "Shared songs go in /raid/shared/music.",
        "A .nbt file can be an NBS song or a note-block structure export.",
        "Use Add a song from a file to copy one here.",
        "Create a song writes an .nbs file without leaving Slate.",
        "",
        "MP3/MP4: see tools/mp3-to-nbt.py in the Slate download.",
      }, "Jukebox   music folder")
    elseif choice == rescanIndex then
      -- The loop rescans at the top; this branch just skips the wait.
    elseif choice <= #builtins then
      play(builtins[choice])
    else
      local index = choice - #builtins - 1
      local music = library[index]
      if music then play(music) end
    end

    if #broken > 0 then
      local lines = { "Some files could not be read:" }
      for _, file in ipairs(broken) do
        lines[#lines + 1] = file.name .. " - " .. file.reason
      end
      lines[#lines + 1] = ""
      lines[#lines + 1] = "These stay in the folder; fix or remove them."
      ui.message(lines, "Jukebox")
    end
  end
end

return M
]==],
  ["slate/apps/mail.lua"] = [==[
-- slate/apps/mail.lua : Slate Mail, mailboxes on the Slate Web.
--
-- One computer hosts the mail server: every mailbox is a folder in the
-- hosting account's RAID (users/<key>/mail/<box>/). The client checks its
-- inbox every few seconds while it is open, so new mail makes the attached
-- speakers chime even when you are reading something else.
local M = {
  name = "Slate Mail",
  description = "send and read mail",
  guiWidth = 54,
  guiHeight = 18,
}

function M.run(ctx, arg)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to use Slate Mail." })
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
    ui.message({ "Slate Mail keeps its mailboxes in the RAID.", "There is no storage pool." })
    return
  end
  local key = ctx.account.key
  local pins = {}
  web.open()

  -- A painting from this account's paintings folder, for an attachment.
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
    if not body then
      ui.message({ "Could not read that painting." })
      return nil
    end
    return body, paths[pick]:match("([^/]+)$")
  end

  local speakers = {}
  for _, name in ipairs(util.findPeripherals("speaker")) do
    local speaker = peripheral.wrap(name)
    if speaker and speaker.playNote then speakers[#speakers + 1] = speaker end
  end

  local function chime()
    for _, speaker in ipairs(speakers) do
      pcall(speaker.playNote, "bell", 2, 18)
    end
  end

  local function ask(server, action, args)
    args = args or {}
    if server.here or tonumber(server.server) == web.computerId() then
      return services.dispatch("mail", disk(), key, action, args)
    end
    local function needsPin(text)
      return text ~= nil and tostring(text):lower():find("pin", 1, true) ~= nil
    end

    local result, err = web.ask(server.server, "mail", action, args, 5)
    if type(result) ~= "table" then
      if not needsPin(err) then
        return { error = tostring(err or "the mail server did not answer") }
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
    local again, retryErr = web.ask(server.server, "mail", action, retryArgs, 5)
    if type(again) ~= "table" then
      if needsPin(retryErr) then pins[id] = nil end
      return { error = tostring(retryErr or "the mail server did not answer") }
    end
    if again.error and needsPin(again.error) then
      pins[id] = nil
    else
      pins[id] = pin
    end
    return again
  end

  local function findServers()
    local servers = {}
    if web.available() > 0 then
      for _, site in ipairs(web.catalog(2.5)) do
        if site.service == "mail" then servers[#servers + 1] = site end
      end
    end
    return servers
  end

  local function compose(server)
    local to = ui.prompt("To (account name)")
    if not to then return end
    local subject = ui.prompt("Subject")
    if not subject then return end
    local body = ui.prompt("Message")
    if not body then return end

    local args = { to = to, subject = subject, body = body, from = ctx.account.name }
    if ui.confirm("Attach a painting?") then
      local art, artName = pickPainting()
      if art then
        args.art, args.artName = art, artName
      end
    end

    local result = ask(server, "send", args)
    if result.error then
      ui.message({ "Could not send it:", tostring(result.error) })
    else
      ui.message({ "Sent to " .. tostring(result.box or to) .. "." })
    end
  end

  local function openMessage(server, message)
    if not message then return end
    local body = ask(server, "read", { user = ctx.account.name, index = message.index })
    if type(body) ~= "table" or body.error then
      ui.message({ "Could not open that message:", tostring(body and body.error or "?") })
      return
    end
    ui.pager(body.subject or "(no subject)",
      "From: " .. tostring(body.from)
        .. (body.art and "\n\n[ painting attached: " .. tostring(body.artName) .. " ]" or "")
        .. "\n\n" .. tostring(body.body or ""))
    if body.art then
      local canvas = paint.parse(body.art)
      if canvas and ui.confirm("View the attached painting?") then
        ui.painting(canvas, body.artName or "painting", "q back")
      end
    end
  end

  local function deleteMessage(server, message)
    if not message then return end
    if not ui.confirm("Delete \"" .. tostring(message.subject) .. "\"?") then return end
    local result = ask(server, "delete", { user = ctx.account.name, index = message.index })
    if result.error then ui.message({ tostring(result.error) }) end
  end

  -- The inbox draws itself so it can poll for new mail on a timer and chime.
  local function inbox(server)
    local messages, unread, selected = {}, 0, 1
    local lastUnread = nil
    local timer = os.startTimer(4)
    local flash = nil
    local status = nil

    local function refresh()
      local result = ask(server, "inbox", { user = ctx.account.name })
      if type(result) ~= "table" or result.error then
        status = tostring(result and result.error or "no answer")
        return status
      end
      status = nil
      messages = result.messages or {}
      unread = tonumber(result.unread) or 0
      if selected > #messages then selected = math.max(1, #messages) end
      return nil
    end

    local first = refresh()
    if first then
      ui.message({ "Could not reach the mailbox:", first })
      return
    end
    lastUnread = unread
    if unread > 0 then chime() end

    while true do
      local width, height = term.getSize()
      local rows = math.max(1, height - 3)
      local top = 1
      if selected > rows then top = selected - rows + 1 end

      ui.clear(colors.black)
      ui.header("Slate Mail   " .. ctx.account.name,
        status and ("offline: " .. status)
          or (tostring(server.serverName) .. "   " .. unread .. " unread"))
      for offset = 0, rows - 1 do
        local index = top + offset
        local message = messages[index]
        if message then
          local active = index == selected
          local marker = message.read and " " or "*"
          local subject = tostring(message.subject)
          local room = math.max(4, width - 16)
          if #subject > room then subject = subject:sub(1, room - 2) .. ".." end
          ui.fill(1, 3 + offset, width,
            string.format("%s %-10s %s%s", marker, tostring(message.from):sub(1, 10), subject,
              message.hasArt and "  [art]" or ""),
            active and colors.yellow or colors.white,
            active and colors.gray or colors.black)
        end
      end
      if #messages == 0 then
        ui.text(1, 3, "  (no mail yet - press C to write to someone)", colors.gray, colors.black)
      end
      if flash then
        ui.fill(1, 2, width, " " .. flash, colors.black, colors.yellow)
      end
      ui.footer("enter read   C write   X delete   R refresh   q back   " .. unread .. " unread")

      local event, a, b, c = os.pullEvent()
      if event == "terminate" then return end
      if event == "timer" and a == timer then
        local err = refresh()
        if err then
          flash = "server: " .. tostring(err)
        elseif unread > lastUnread then
          chime()
          flash = "new mail!"
        end
        lastUnread = unread
        timer = os.startTimer(4)
      elseif event == "mouse_scroll" and a ~= nil then
        selected = math.max(1, math.min(math.max(1, #messages), selected + (a == 1 and -1 or 1)))
      elseif event == "mouse_click" and a == 1 and c and c >= 3 and c <= 2 + rows then
        local index = top + (c - 3)
        if messages[index] then selected = index end
      elseif event == "key" then
        if a == ui.keys.up or a == ui.keys.w then
          selected = math.max(1, selected - 1)
        elseif a == ui.keys.down or a == ui.keys.s then
          selected = math.min(math.max(1, #messages), selected + 1)
        elseif a == ui.keys.enter then
          openMessage(server, messages[selected])
          refresh()
          lastUnread = unread
        elseif a == ui.keys.c then
          compose(server)
          refresh()
          lastUnread = unread
        elseif a == ui.keys.x then
          deleteMessage(server, messages[selected])
          refresh()
          lastUnread = unread
        elseif a == ui.keys.r then
          local err = refresh()
          if err then ui.message({ tostring(err) }) end
          lastUnread = unread
        elseif a == ui.keys.q or a == ui.keys.escape then
          return
        end
      end
    end
  end

  local function hostMail()
    local pin = services.ensureServicePin(pool, key, web.available() > 0)
    web.pin = pin
    web.offers = { { key = "mail", name = "Slate Mail" } }
    web.showPage = false
    web.handler = services.handler("mail", pool, key)

    local log = {}
    local function draw()
      local width, height = term.getSize()
      local result = services.mailboxes(pool, key)
      local boxes, total = result.boxes or {}, 0
      for _, box in ipairs(boxes) do total = total + box.messages end

      ui.clear(colors.black)
      ui.bar(1, " SLATE MAIL SERVER", colors.white, colors.blue)
      ui.text(1, 3, ctx.account.name .. "'s mail server", colors.yellow, colors.black)
      ui.text(1, 4, "mailboxes in users/" .. key .. "/mail/", colors.lightGray, colors.black)
      if web.available() > 0 then
        ui.text(1, 5, "online as " .. web.serverName(), colors.lime, colors.black)
      else
        ui.text(1, 5, "no modem: only this computer can read it", colors.red, colors.black)
      end
      ui.text(1, 7, string.format("%d mailbox%s, %d message%s", #boxes,
        #boxes == 1 and "" or "es", total, total == 1 and "" or "s"),
        colors.white, colors.black)
      ui.text(1, 8, pin ~= "" and ("service PIN: " .. pin) or "service PIN: open",
        pin ~= "" and colors.lime or colors.yellow, colors.black)

      local row = 9
      for _, box in ipairs(boxes) do
        if row > height - 3 then break end
        ui.fill(1, row, width, string.format("  %-20s %3d", box.name, box.messages),
          colors.white, colors.black)
        row = row + 1
      end
      if #boxes == 0 then
        ui.text(1, row, "  mail arrives here when players write to each other",
          colors.gray, colors.black)
      end
      if log[#log] then
        ui.fill(1, height - 1, width, " " .. log[#log], colors.gray, colors.black)
      end
      ui.footer("L service PIN   Q stop the mail server   " .. web.CHANNEL .. " channel")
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
        elseif a == ui.keys.l then
          local value = ui.password("New service PIN (blank opens the mailbox)")
          if value ~= nil then
            services.setServicePin(pool, key, value)
            pin = value
            log[#log + 1] = value == "" and "mail is open to the channel" or "service PIN set"
            while #log > 3 do table.remove(log, 1) end
          end
        end
      elseif event == "modem_message" and type(message) == "table" then
        local reply = web.serve(pool, ctx.account, message)
        if reply then
          web.sendReplies(reply)
          if message.kind == "ask" then
            log[#log + 1] = "computer " .. tostring(message.from or "?") .. " used " .. tostring(message.action)
            while #log > 3 do table.remove(log, 1) end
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
    local choice = ui.menu("Slate Mail",
      { "Read my mail", "Host a mail server", "Back" },
      "enter opens   q back")
    if choice == 2 then
      hostMail()
      return
    end
    if choice ~= 1 then return end

    local servers = findServers()
    local hosted = hosting.load(disk(), ctx.account)
    if hosted and hosted.services.mail then
      table.insert(servers, 1, {
        name = "This computer", server = hosted.server,
        serverName = web.serverName() .. " (here)", here = true,
      })
    end
    if #servers == 0 then
      ui.message({
        "No mail server answered on the web.",
        "",
        "Run Slate Mail on another computer and choose",
        "\"Host a mail server\", then connect from here.",
      })
      return
    end
    local labels = {}
    for _, site in ipairs(servers) do
      labels[#labels + 1] = string.format("%-20s %s", tostring(site.name), tostring(site.serverName))
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Mail servers on the web", labels, "enter connects   q back")
    if not pick or pick == #labels then return end
    server = servers[pick]
  end

  inbox(server)
  web.close()
end

return M
]==],
  ["slate/apps/monitor.lua"] = [==[
-- slate/apps/monitor.lua : draw the storage board on an attached monitor.
-- The board adapts to whatever monitor it is given: every line is wrapped to
-- the monitor width, the drive list switches to a compact layout on narrow
-- screens, and nothing is drawn below the last row.
local M = {
  name = "Monitor board",
  description = "status screen on the monitor",
  guiWidth = 44,
  guiHeight = 9,
}

local SCALES = { 0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, 4, 5 }

-- Build the board as a list of { text, colour } lines. Kept separate from the
-- drawing so it can be checked at any width outside Minecraft.
function M.board(ctx, width)
  local util, pool = ctx.util, ctx.pool
  width = math.max(8, tonumber(width) or 30)
  local narrow = width < 36
  local items = {}
  local function add(text, colour)
    items[#items + 1] = { text = tostring(text), colour = colour or colors.white }
  end

  local instance = select(1, pool.open(ctx.config.poolName))
  if instance then
    instance:refresh()
    local usage = instance:usage()
    add("pool " .. tostring(instance.name))
    add(string.format("%d/%d members online", usage.online, usage.members),
      usage.online < usage.members and colors.red or colors.lightGray)
    add(string.format("%d files, %d chunks", usage.files, usage.chunks), colors.lightGray)
    add(string.format("%s free, %s usable", util.formatBytes(usage.free), util.formatBytes(usage.usable)),
      colors.lightGray)
    add("")

    for _, member in ipairs(instance:status()) do
      local state = member.online and "online" or "OFFLINE"
      local colour = member.online and colors.lime or colors.red
      if narrow then
        add(string.format("#%d %s %s", member.id, member.name, state), colour)
        add(string.format("   %s free, %d parts", util.formatBytes(member.free), member.chunks), colors.gray)
      else
        add(string.format("#%d %-10s %-7s %8s %d parts", member.id, member.name, state,
          util.formatBytes(member.free), member.chunks), colour)
      end
    end
  else
    add("no pool formatted yet", colors.yellow)
    add("run Disks & RAID to format the drives", colors.lightGray)
  end

  add("")
  local printers = util.findPeripherals("printer")
  local modems = util.findPeripherals("modem")
  add("printer: " .. (#printers > 0 and table.concat(printers, ",") or "none"),
    #printers > 0 and colors.lightGray or colors.gray)
  add("modems: " .. (#modems > 0 and table.concat(modems, ",") or "none"), colors.lightGray)
  add("time: " .. os.date("%H:%M"), colors.gray)
  return items
end

-- Draw a list of board lines on a monitor, wrapping to its current size.
local function render(monitor, items, wrap)
  local width, height = monitor.getSize()
  width, height = tonumber(width) or 1, tonumber(height) or 1
  monitor.setBackgroundColor(colors.black)
  monitor.clear()

  local title = " SLATE storage "
  monitor.setCursorPos(1, 1)
  monitor.setBackgroundColor(colors.blue)
  monitor.setTextColor(colors.white)
  monitor.write(title .. string.rep(" ", math.max(0, width - #title)))

  local row = 2
  for _, item in ipairs(items) do
    for _, piece in ipairs(wrap(item.text, width)) do
      if row > height then return end
      monitor.setCursorPos(1, row)
      monitor.setBackgroundColor(colors.black)
      monitor.setTextColor(item.colour or colors.white)
      monitor.write(piece .. string.rep(" ", math.max(0, width - #piece)))
      row = row + 1
    end
    if row > height then return end
  end
end

function M.run(ctx)
  local ui, util, pool = ctx.ui, ctx.util, ctx.pool

  local monitors = util.findPeripherals("monitor")
  if #monitors == 0 then
    ui.message({ "No monitor found.", "", "Place a monitor next to the computer." })
    return
  end
  local monitor = peripheral.wrap(monitors[1])
  if not monitor then
    ui.message({ "Could not talk to the monitor " .. monitors[1] .. "." })
    return
  end

  -- Use the biggest text that still leaves room for the board; fall back to
  -- the smallest scale (the most characters) on a tiny monitor.
  local function fitScale()
    local best
    for _, scale in ipairs(SCALES) do
      if pcall(monitor.setTextScale, scale) then
        local width, height = monitor.getSize()
        width, height = tonumber(width) or 0, tonumber(height) or 0
        if width >= 34 and height >= 8 then best = scale end
      end
    end
    pcall(monitor.setTextScale, best or 0.5)
  end

  local paint = dofile((ctx.root or "/slate") .. "/lib/paint.lua")
  local art, artIndex, paintings = false, 1, {}

  -- Every painting in the pool, plus any saved on the computer itself.
  local function refreshPaintings()
    paintings = {}
    local instance = select(1, pool.open(ctx.config.poolName))
    local function add(label, body)
      local canvas = body and paint.parse(body)
      if canvas then paintings[#paintings + 1] = { label = label, canvas = canvas } end
    end
    if instance then
      for _, entry in ipairs(instance:list()) do
        if entry.path:lower():match("%.paint$") then
          add(entry.path, instance:read(entry.path))
        end
      end
    end
    local names = fs.list("/") or {}
    table.sort(names)
    for _, name in ipairs(names) do
      if name:lower():match("%.paint$") and not fs.isDir("/" .. name) then
        local handle = fs.open("/" .. name, "r")
        if handle then
          local body = handle.readAll()
          handle.close()
          add(name, body)
        end
      end
    end
  end

  -- Art mode: show a shared painting full-screen, cycling through them.
  local function drawArt()
    local item = paintings[artIndex]
    if not item then
      render(monitor, { { text = "no paintings yet", colour = colors.yellow } }, ui.wrap)
      return
    end
    local width, height = monitor.getSize()
    width, height = math.max(1, tonumber(width) or 1), math.max(1, tonumber(height) or 1)
    local canvas = item.canvas
    local scale = math.min(width / canvas.width, height / canvas.height)
    if scale > 1 then scale = 1 end
    local shownWidth = math.max(1, math.floor(canvas.width * scale))
    local shownHeight = math.max(1, math.floor(canvas.height * scale))
    local left = math.floor((width - shownWidth) / 2) + 1
    local top = math.floor((height - shownHeight) / 2) + 1
    monitor.setBackgroundColor(colors.black)
    monitor.clear()
    for row = 1, shownHeight do
      local sourceY = math.min(canvas.height, math.floor((row - 1) / scale) + 1)
      for column = 1, shownWidth do
        local sourceX = math.min(canvas.width, math.floor((column - 1) / scale) + 1)
        local char, colour = paint.get(canvas, sourceX, sourceY)
        monitor.setCursorPos(left + column - 1, top + row - 1)
        monitor.setTextColor(colour or colors.white)
        monitor.setBackgroundColor(colors.black)
        monitor.write(char or " ")
      end
    end
  end

  local function draw()
    if art then
      drawArt()
    else
      render(monitor, M.board(ctx, select(1, monitor.getSize())), ui.wrap)
    end
  end

  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  print("Drawing on " .. monitors[1] .. ".")
  print("A shows the paintings (art mode), N skips one.")
  print("Press Q or Esc here (or click) to stop.")

  fitScale()
  refreshPaintings()
  draw()
  local timer = os.startTimer(2)
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then break end
    if event == "timer" and value == timer then
      if art and #paintings > 0 then
        artIndex = (artIndex % #paintings) + 1
      end
      draw()
      timer = os.startTimer(art and 6 or 2)
    elseif event == "key" then
      if value == ui.keys.q or value == ui.keys.escape then
        break
      elseif value == ui.keys.a then
        art = not art
        if art then
          refreshPaintings()
          artIndex = 1
        end
        draw()
      elseif art and value == ui.keys.n then
        refreshPaintings()
        if #paintings > 0 then artIndex = (artIndex % #paintings) + 1 end
        draw()
      end
    elseif event == "mouse_click" then
      break
    elseif event == "peripheral" or event == "peripheral_detach" or event == "monitor_resize" then
      fitScale()
      draw()
    end
  end
  pcall(monitor.setTextColor, colors.white)
  pcall(monitor.setBackgroundColor, colors.black)
end

return M
]==],
  ["slate/apps/paint.lua"] = [==[
-- slate/apps/paint.lua : draw character pictures and print them.
--
-- A painting is 25x21 characters, one printer page, kept as a plain text
-- .paint file. Draw with the keyboard or the mouse, then print it from here or
-- from the Printer app. Paper is black ink only: "Print as drawn" puts the
-- characters on the page, "Print colours as shades" turns each colour into a
-- shade from light to dark.
--
-- Paintings are saved in /raid/users/<you>/paintings, or anywhere a /raid path
-- points. The file is readable in the Editor, so a picture can be copied or
-- backed up like any other document.
local M = {
  name = "Paint",
  description = "draw pictures and print them",
  guiWidth = 38,
  guiHeight = 19,
}

local TOOLS = { "pen", "line", "rect", "rectfill", "fill", "text", "erase", "select" }
local TOOL_NAMES = { "Pen", "Line", "Rectangle", "Filled rectangle", "Fill", "Text", "Erase",
  "Select" }
local TOOL_LABELS = {
  pen = "pen", line = "line", rect = "rectangle", rectfill = "filled rectangle",
  fill = "fill", text = "text", erase = "erase", select = "select",
}

-- Two rows of buttons under the canvas, so every action is on screen and
-- clickable even when the window is too narrow for one footer line.
local ACTIONS = {
  {
    { label = "TOOL", action = "tool" }, { label = "INK", action = "ink" },
    { label = "BRUSH", action = "brush" }, { label = "FILL", action = "fill" },
    { label = "TEXT", action = "text" },
  },
  {
    { label = "UNDO", action = "undo" }, { label = "SAVE", action = "save" },
    { label = "OPEN", action = "open" }, { label = "SHARE", action = "share" },
    { label = "PRINT", action = "print" },
  },
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local root = ctx.root or "/slate"
  local paint = dofile(root .. "/lib/paint.lua")
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)

  local key = ctx.account and ctx.account.key or "guest"
  local folder = "/raid/users/" .. tostring(key) .. "/paintings"
  local shared = "/raid/shared/paintings"

  local canvas = paint.new()
  local path = nil
  local modified = false
  local tool = "pen"
  local brushIndex = 8                 -- "#"
  local colourIndex = 1                -- white
  local cursorX, cursorY = 1, 1
  local viewX, viewY = 1, 1
  local anchor = nil
  local undo = {}
  local running = true
  local selection = nil
  local clipboard = nil
  local grid = false
  local mirror = false
  local patternKey = "solid"
  local monitorName = nil
  local paletteRects, brushRects, buttonRects = {}, {}, {}

  local function ink()
    return paint.palette[colourIndex].value
  end

  local function brush()
    return paint.brushes[brushIndex]
  end

  -- A plain name belongs in the folder it was typed for: "gg" is
  -- /raid/users/<you>/paintings/gg.paint, not /gg.paint on the computer.
  -- A path that starts with / is used exactly as typed.
  local function resolve(value, base, suffix)
    suffix = suffix or ".paint"
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = base .. "/" .. value end
    if value:sub(-#suffix):lower() ~= suffix then value = value .. suffix end
    return value
  end

  local function fileName()
    return path and vfs.getName(path) or "untitled"
  end

  local function pushUndo()
    undo[#undo + 1] = paint.serialize(canvas)
    if #undo > 20 then table.remove(undo, 1) end
  end

  local function clampCursor()
    cursorX = math.max(1, math.min(canvas.width, cursorX))
    cursorY = math.max(1, math.min(canvas.height, cursorY))
  end

  local function typeText()
    local text = ui.prompt("text: ")
    if text == nil or text == "" then return end
    pushUndo()
    local x, y = cursorX, cursorY
    for index = 1, #text do
      local char = text:sub(index, index)
      paint.set(canvas, x, y, char, ink())
      x = x + 1
      if x > canvas.width then
        x, y = 1, y + 1
        if y > canvas.height then break end
      end
    end
    modified = true
  end

  -- Turn the current selection into corner numbers, or nil when there is none.
  local function selectionBounds()
    if not selection then return nil end
    local x1 = math.min(selection.x1, selection.x2)
    local y1 = math.min(selection.y1, selection.y2)
    local x2 = math.max(selection.x1, selection.x2)
    local y2 = math.max(selection.y1, selection.y2)
    if x1 > canvas.width or y1 > canvas.height then return nil end
    return x1, y1, math.min(x2, canvas.width), math.min(y2, canvas.height)
  end

  local function applyTool()
    if tool == "select" then
      if not anchor then
        anchor = { x = cursorX, y = cursorY }
      else
        selection = {
          x1 = anchor.x, y1 = anchor.y, x2 = cursorX, y2 = cursorY,
        }
        anchor = nil
      end
      return
    end

    if tool == "pen" or tool == "erase" then
      pushUndo()
      local char = tool == "erase" and " " or brush()
      paint.set(canvas, cursorX, cursorY, char, ink())
      if mirror then
        paint.set(canvas, canvas.width - cursorX + 1, cursorY, char, ink())
      end
      modified = true
    elseif tool == "fill" then
      pushUndo()
      if patternKey == "solid" then
        paint.fill(canvas, cursorX, cursorY, brush(), ink())
      else
        paint.fillPattern(canvas, cursorX, cursorY, patternKey, ink(), brush())
      end
      modified = true
    elseif tool == "text" then
      typeText()
    elseif tool == "line" or tool == "rect" or tool == "rectfill" then
      if not anchor then
        anchor = { x = cursorX, y = cursorY }
      else
        pushUndo()
        local function shape(x1, y1, x2, y2)
          if tool == "line" then
            paint.line(canvas, x1, y1, x2, y2, brush(), ink())
          elseif tool == "rectfill" then
            if patternKey == "solid" then
              paint.box(canvas, x1, y1, x2, y2, brush(), ink())
            else
              paint.boxPattern(canvas, x1, y1, x2, y2, patternKey, ink(), brush())
            end
          else
            paint.rect(canvas, x1, y1, x2, y2, brush(), ink())
          end
        end
        shape(anchor.x, anchor.y, cursorX, cursorY)
        if mirror then
          shape(canvas.width - anchor.x + 1, anchor.y,
            canvas.width - cursorX + 1, cursorY)
        end
        anchor = nil
        modified = true
      end
    end
  end

  local function chooseTool()
    local choice = ui.menu("Tool", TOOL_NAMES)
    if not choice then return end
    tool = TOOLS[choice] or "pen"
    anchor = nil
  end

  local function chooseColour()
    local labels = {}
    for _, entry in ipairs(paint.palette) do labels[#labels + 1] = entry.name end
    local choice = ui.menu("Ink colour (paper prints black ink)", labels)
    if choice then colourIndex = choice end
  end

  local function chooseBrush()
    local choice = ui.menu("Brush", paint.brushNames)
    if choice then brushIndex = choice end
  end

  local function undoLast()
    local snapshot = table.remove(undo)
    if not snapshot then
      ui.message({ "There is nothing to undo." })
      return
    end
    local restored = paint.parse(snapshot)
    if not restored then return end
    canvas = restored
    anchor = nil
    modified = true
    clampCursor()
  end

  local function write(target)
    local body = paint.serialize(canvas)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write this painting:", target, "", tostring(err or "") })
      return false
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The painting was not saved:", target, "", why })
      return false
    end
    if vfs.getSize(target) ~= #body then
      ui.message({ "The painting was not written completely:", target })
      return false
    end
    path = target
    modified = false
    return true
  end

  local function saveAs()
    if not vfs.isDir(folder) then vfs.makeDir(folder) end
    local entered = ui.prompt("save as (" .. folder .. "/painting.paint): ", "", true)
    if entered == nil then return false end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target
    if entered == "" then
      target = folder .. "/painting.paint"
    else
      target = resolve(entered, folder)
      if not target then return false end
    end
    return write(target)
  end

  local function save()
    if path then return write(path) end
    return saveAs()
  end

  local function load(target)
    local handle, err = vfs.open(target, "r")
    if not handle then
      ui.message({ "Could not read that painting:", target, "", tostring(err or "") })
      return false
    end
    local body = handle.readAll()
    handle.close()
    local loaded, parseErr = paint.parse(body)
    if not loaded then
      ui.message({ "That is not a Slate painting:", target, "", tostring(parseErr or "") })
      return false
    end
    canvas = loaded
    path = target
    modified = false
    undo = {}
    anchor = nil
    cursorX, cursorY = 1, 1
    viewX, viewY = 1, 1
    return true
  end

  local function openFile()
    if modified and not ui.confirm("Discard unsaved changes?") then return end

    -- Your own paintings first, then the ones everybody shares.
    local items, targets = {}, {}
    local folders = {
      { path = folder, source = "yours" },
      { path = shared, source = "shared" },
    }
    for _, entry in ipairs(folders) do
      local names = vfs.list(entry.path) or {}
      local files = {}
      for _, name in ipairs(names) do
        if name:lower():match("%.paint$") then files[#files + 1] = name end
      end
      table.sort(files)
      for _, name in ipairs(files) do
        items[#items + 1] = name .. "   (" .. entry.source .. ")"
        targets[#targets + 1] = entry.path .. "/" .. name
      end
    end

    -- Paintings saved before the folder default, or moved to the computer
    -- root on purpose, still open from here.
    local rootNames = vfs.list("/") or {}
    table.sort(rootNames)
    for _, name in ipairs(rootNames) do
      if name:lower():match("%.paint$") and not vfs.isDir("/" .. name) then
        items[#items + 1] = name .. "   (computer)"
        targets[#targets + 1] = "/" .. name
      end
    end

    local target
    if #items > 0 then
      items[#items + 1] = "Type a path..."
      local pick = ui.menu("Open a painting", items)
      if not pick then return end
      target = targets[pick]
    end

    if not target then
      local entered = ui.prompt("open (" .. folder .. "/name.paint): ")
      if entered == nil then return end
      target = resolve(entered, folder)
      if not target then return end
    end
    load(target)
  end

  local function newCanvas()
    if modified and not ui.confirm("Discard unsaved changes?") then return end
    canvas = paint.new()
    path = nil
    modified = false
    undo = {}
    anchor = nil
    cursorX, cursorY = 1, 1
    viewX, viewY = 1, 1
  end

  local function findPrinter()
    local printers = util.findPeripherals("printer")
    if #printers == 0 then
      return nil, "No printer attached. Place a printer next to the computer."
    end
    local printer = peripheral.wrap(printers[1])
    if not printer then return nil, "The printer could not be reached." end
    return printer
  end

  local function pageTitle()
    return path and vfs.getName(path) or "painting"
  end

  local function printPainting(shaded)
    local printer, err = findPrinter()
    if not printer then
      ui.message({ tostring(err) })
      return
    end
    local pages, printErr = paint.print(printer, canvas, {
      shaded = shaded, title = pageTitle(), numberPages = true,
    })
    if not pages or pages == 0 then
      ui.message({ "Nothing printed: " .. tostring(printErr or "out of paper or ink") })
    else
      ui.message({ "Printed " .. pages .. " page(s)." })
    end
  end

  local function previewPage(shaded)
    local printer = select(1, findPrinter())
    local pageWidth, pageHeight = paint.pageSize(printer)
    local pages = paint.toPages(canvas, {
      shaded = shaded, pageWidth = pageWidth, pageHeight = pageHeight,
    })
    local rows = {}
    for _, page in ipairs(pages) do
      rows[#rows + 1] = string.format("page %d of %d, %dx%d cells", page.number, page.total,
        page.pageWidth, page.pageHeight)
      for _, line in ipairs(page.rows) do rows[#rows + 1] = line end
      rows[#rows + 1] = ""
    end
    ui.pager("printed page   " .. tostring(pageTitle()), table.concat(rows, "\n"))
  end

  local function shareCopy()
    local name = path and vfs.getName(path) or "painting.paint"
    local entered = ui.prompt("share as (" .. shared .. "/" .. name .. "): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")

    local target
    if entered == "" then
      target = shared .. "/" .. name
    else
      target = resolve(entered, shared)
      if not target then return end
    end

    if not vfs.isDir(shared) then vfs.makeDir(shared) end
    local body = paint.serialize(canvas)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Could not share the painting:", target, "", tostring(err or "") })
      return
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The painting was not shared:", target, "", why })
      return
    end
    ui.message({ "Shared on this server:", target, "",
      "Open it from Paint, or print it from the Printer on any computer." })
  end

  local function printMenu()
    local choice = ui.menu("Print", {
      "Print as drawn",
      "Print colours as shades",
      "Preview as drawn",
      "Preview colours as shades",
      "Back",
    })
    if not choice or choice == 5 then return end
    if choice == 1 then
      printPainting(false)
    elseif choice == 2 then
      printPainting(true)
    elseif choice == 3 then
      previewPage(false)
    else
      previewPage(true)
    end
  end

  local function writeRaw(target, body)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write:", target, "", tostring(err or "") })
      return false
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The file was not written:", why })
      return false
    end
    return true
  end

  local function patternLabel()
    for _, pattern in ipairs(paint.PATTERNS) do
      if pattern.key == patternKey then return pattern.name end
    end
    return "Solid"
  end

  -- ---------------------------------------------------------- selection
  local function copySelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then
      ui.message({ "Select an area first.", "", "Choose the Select tool, then press space at two corners." })
      return
    end
    clipboard = paint.copy(canvas, x1, y1, x2, y2)
    if clipboard then
      ui.message({ string.format("Copied %dx%d cells.", clipboard.width, clipboard.height),
        "Paste with More > Selection > Paste, or save it as a stamp." })
    end
  end

  local function cutSelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then return copySelection() end
    clipboard = paint.copy(canvas, x1, y1, x2, y2)
    pushUndo()
    paint.box(canvas, x1, y1, x2, y2, " ", ink())
    modified = true
    selection = nil
    ui.message({ string.format("Cut %dx%d cells.", clipboard.width, clipboard.height) })
  end

  local function pasteClipboard()
    if not clipboard then
      ui.message({ "The clipboard is empty.", "", "Copy a selection or load a stamp first." })
      return
    end
    pushUndo()
    paint.paste(canvas, clipboard, cursorX, cursorY)
    selection = {
      x1 = cursorX, y1 = cursorY,
      x2 = math.min(canvas.width, cursorX + clipboard.width - 1),
      y2 = math.min(canvas.height, cursorY + clipboard.height - 1),
    }
    modified = true
  end

  local function eraseSelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then return end
    pushUndo()
    paint.box(canvas, x1, y1, x2, y2, " ", ink())
    modified = true
    selection = nil
  end

  local function selectionMenu()
    local pick = ui.menu("Selection", {
      "Copy", "Cut", "Paste at the cursor", "Erase the selection",
      "Select the whole canvas", "Clear the selection", "Back",
    }, "choose Select in the tool menu first")
    if not pick or pick == 7 then return end
    if pick == 1 then copySelection()
    elseif pick == 2 then cutSelection()
    elseif pick == 3 then pasteClipboard()
    elseif pick == 4 then eraseSelection()
    elseif pick == 5 then selection = { x1 = 1, y1 = 1, x2 = canvas.width, y2 = canvas.height }
    elseif pick == 6 then selection = nil
    end
  end

  -- ------------------------------------------------------------- stamps
  local function listStamps()
    local labels, paths = {}, {}
    for _, entry in ipairs({ { path = folder, source = "yours" }, { path = shared, source = "shared" } }) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.stamp$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function loadStamp()
    local labels, paths = listStamps()
    if #labels == 0 then
      ui.message({ "No stamps yet.", "", "Select an area and save it as a stamp first." })
      return
    end
    local pick = ui.menu("Paste a stamp", labels)
    if not pick then return end
    local handle = vfs.open(paths[pick], "r")
    if not handle then return end
    local body = handle.readAll()
    handle.close()
    local stamp = paint.parse(body)
    if not stamp then
      ui.message({ "That stamp is damaged." })
      return
    end
    clipboard = stamp
    pasteClipboard()
  end

  local function saveStamp()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then
      ui.message({ "Select the part to save as a stamp first." })
      return
    end
    local where = ui.menu("Save the stamp in", { "My stamps", "Shared stamps", "Back" })
    if not where or where == 3 then return end
    local base = where == 1 and folder or shared
    if not vfs.isDir(base) then vfs.makeDir(base) end
    local entered = ui.prompt("stamp name (" .. base .. "/name.stamp): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target = entered == "" and (base .. "/stamp.stamp") or resolve(entered, base, ".stamp")
    if not target then return end
    if writeRaw(target, paint.serialize(paint.copy(canvas, x1, y1, x2, y2))) then
      ui.message({ "Stamp saved:", target, "", "Paste it from More > Stamps on this server." })
    end
  end

  local function stampMenu()
    local pick = ui.menu("Stamps", { "Save the selection as a stamp", "Paste a stamp", "Back" })
    if pick == 1 then saveStamp()
    elseif pick == 2 then loadStamp()
    end
  end

  -- -------------------------------------------------------- canvas sizes
  local function resizeTo(width, height)
    width = math.max(1, math.min(200, math.floor(tonumber(width) or canvas.width)))
    height = math.max(1, math.min(200, math.floor(tonumber(height) or canvas.height)))
    if width == canvas.width and height == canvas.height then return end
    pushUndo()
    canvas = paint.resize(canvas, width, height)
    selection = nil
    anchor = nil
    modified = true
    clampCursor()
  end

  local function chooseSize()
    local screenWidth, screenHeight = term.getSize()
    local labels = {}
    for _, preset in ipairs(paint.PRESETS) do
      if preset.key == "screen" then
        labels[#labels + 1] = string.format("Screen  %dx%d (this window)",
          screenWidth, math.max(1, screenHeight - 6))
      else
        labels[#labels + 1] = preset.name
      end
    end
    labels[#labels + 1] = "Custom size..."
    labels[#labels + 1] = "Back"

    local pick = ui.menu("Canvas size (keeps the drawing)", labels)
    if not pick or pick == #labels then return end
    if pick <= #paint.PRESETS then
      local preset = paint.PRESETS[pick]
      if preset.key == "screen" then
        resizeTo(screenWidth, screenHeight - 6)
      else
        resizeTo(preset.width, preset.height)
      end
    else
      local width = ui.prompt("width in cells (" .. canvas.width .. "): ")
      if width == nil then return end
      local height = ui.prompt("height in cells (" .. canvas.height .. "): ")
      if height == nil then return end
      resizeTo(width, height)
    end
  end

  -- ---------------------------------------------------- patterns/templates
  local function choosePattern()
    local labels = {}
    for index, pattern in ipairs(paint.PATTERNS) do
      labels[index] = (pattern.key == patternKey and "[x] " or "[ ] ") .. pattern.name
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Fill pattern", labels)
    if pick and paint.PATTERNS[pick] then patternKey = paint.PATTERNS[pick].key end
  end

  local function applyTemplate(kind)
    if modified and not ui.confirm("Replace the drawing with this template?") then return end
    pushUndo()
    local width, height = canvas.width, canvas.height
    canvas = paint.new(width, height)
    if kind == "border" then
      paint.rect(canvas, 1, 1, width, height, brush(), ink())
    elseif kind == "banner" then
      paint.box(canvas, 1, 1, width, math.min(6, height), brush(), ink())
    elseif kind == "checker" then
      for y = 1, height do
        for x = 1, width do
          paint.set(canvas, x, y, (x + y) % 2 == 0 and brush() or " ", ink())
        end
      end
    elseif kind == "gradient" then
      for y = 1, height do
        local index = math.floor((y - 1) * #paint.shades / math.max(1, height)) + 1
        local char = paint.shades:sub(math.min(index, #paint.shades), math.min(index, #paint.shades))
        for x = 1, width do paint.set(canvas, x, y, char, ink()) end
      end
    end
    selection = nil
    anchor = nil
    modified = true
  end

  local function templateMenu()
    local pick = ui.menu("Template", { "Border", "Banner", "Checkerboard", "Gradient", "Back" })
    if not pick or pick == 5 then return end
    applyTemplate(({ "border", "banner", "checker", "gradient" })[pick])
  end

  local function exportMenu()
    local pick = ui.menu("Export the painting", { "As plain text (.txt)", "As a Lua table (.lua)", "Back" })
    if not pick or pick == 3 then return end
    local base = path and vfs.getName(path) or "painting"
    base = base:gsub("%.[Pp][Aa][Ii][Nn][Tt]$", "")
    local stem = path and path:gsub("%.[Pp][Aa][Ii][Nn][Tt]$", "") or (folder .. "/" .. base)
    local target = stem .. (pick == 1 and ".txt" or ".lua")
    if not vfs.isDir(folder) then vfs.makeDir(folder) end
    local body = pick == 1 and paint.toText(canvas) or paint.toLua(canvas, base)
    if writeRaw(target, body) then
      ui.message({ "Exported:", target, "",
        pick == 1 and "Plain characters, readable in the Editor." or "A Lua table other programs can draw." })
    end
  end

  -- ------------------------------------------------------------- monitor
  local function findMonitor()
    local names = util.findPeripherals("monitor")
    if #names == 0 then return nil end
    local monitor = peripheral.wrap(names[1])
    if not monitor then return nil end
    return monitor, names[1]
  end

  local function drawMonitor()
    if not monitorName then return end
    local monitor = peripheral.wrap(monitorName)
    if not monitor then monitorName = nil; return end
    local ok, width, height = pcall(function() return monitor.getSize() end)
    width, height = tonumber(width), tonumber(height)
    if not ok or not width or not height then return end
    monitor.setBackgroundColor(colors.black)
    monitor.clear()
    local scaleX = canvas.width / math.max(1, width)
    local scaleY = canvas.height / math.max(1, height)
    for my = 1, height do
      for mx = 1, width do
        local x = math.min(canvas.width, math.floor((mx - 1) * scaleX) + 1)
        local y = math.min(canvas.height, math.floor((my - 1) * scaleY) + 1)
        local char, colour = paint.get(canvas, x, y)
        monitor.setCursorPos(mx, my)
        monitor.setTextColor(colour or colors.white)
        monitor.setBackgroundColor(colors.black)
        monitor.write(char or " ")
      end
    end
  end

  local function toggleMonitor()
    if monitorName then
      monitorName = nil
      ui.message({ "Monitor preview off." })
      return
    end
    local monitor, name = findMonitor()
    if not monitor then
      ui.message({ "No monitor attached.", "", "Place a monitor next to the computer." })
      return
    end
    monitorName = name
    drawMonitor()
    ui.message({ "Showing the painting on " .. tostring(name) .. ".", "",
      "Edits appear there as you draw; close Paint to leave the art up." })
  end

  -- The extra tools live here, so the toolbar keeps just the everyday ones.
  local function moreMenu()
    local monitorLabel = monitorName and "Monitor preview: on" or "Monitor preview: off"
    local labels = {
      "Selection...",
      "Stamps...",
      "Canvas size...",
      "Fill pattern: " .. patternLabel(),
      "Grid: " .. (grid and "on" or "off"),
      "Mirror left/right: " .. (mirror and "on" or "off"),
      "Templates...",
      "Export...",
      monitorLabel,
      "Print...",
      "Back",
    }
    local pick = ui.menu("More", labels, "space draws   q back")
    if not pick or pick == 11 then return end
    if pick == 1 then selectionMenu()
    elseif pick == 2 then stampMenu()
    elseif pick == 3 then chooseSize()
    elseif pick == 4 then choosePattern()
    elseif pick == 5 then grid = not grid
    elseif pick == 6 then mirror = not mirror
    elseif pick == 7 then templateMenu()
    elseif pick == 8 then exportMenu()
    elseif pick == 9 then toggleMonitor()
    elseif pick == 10 then printMenu()
    end
  end

  local function quit()
    if not modified then
      running = false
      return
    end
    local choice = ui.menu("Unsaved painting", { "Save and close", "Discard and close", "Keep painting" })
    if choice == 1 then
      if save() then running = false end
    elseif choice == 2 then
      running = false
    end
  end

  local function draw()
    local width, height = term.getSize()
    if height < 9 then return end
    local viewRows = height - 6

    if cursorY < viewY then viewY = cursorY end
    if cursorY > viewY + viewRows - 1 then viewY = cursorY - viewRows + 1 end
    local maxViewY = math.max(1, canvas.height - viewRows + 1)
    if viewY > maxViewY then viewY = maxViewY end
    if viewY < 1 then viewY = 1 end

    if cursorX < viewX then viewX = cursorX end
    if cursorX > viewX + width - 1 then viewX = cursorX - width + 1 end
    local maxViewX = math.max(1, canvas.width - width + 1)
    if viewX > maxViewX then viewX = maxViewX end
    if viewX < 1 then viewX = 1 end

    local shown = canvas
    if anchor and tool ~= "select" then
      shown = paint.clone(canvas)
      if tool == "rect" then
        paint.rect(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      elseif tool == "rectfill" then
        paint.box(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      else
        paint.line(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      end
    end

    ui.clear(colors.black)
    ui.fill(1, 1, width, "", colors.white, colors.blue)

    local title = " Paint   " .. fileName() .. " " .. canvas.width .. "x" .. canvas.height
      .. (modified and " *" or "")
    local badge = TOOL_LABELS[tool] .. "   " .. paint.palette[colourIndex].name
    local titleWidth = width - #badge - 2
    if titleWidth < 10 then
      badge = ""
      titleWidth = width
    end
    ui.text(1, 1, title:sub(1, titleWidth), colors.white, colors.blue)
    if badge ~= "" then
      ui.text(width - #badge + 1, 1, badge, colors.white, colors.blue)
    end

    local selX1, selY1, selX2, selY2 = selectionBounds()
    for row = 1, viewRows do
      local y = viewY + row - 1
      for column = 1, width do
        local x = viewX + column - 1
        if x <= shown.width and y <= shown.height then
          local char, colour = paint.get(shown, x, y)
          if char == nil or char == "" then char = " " end
          local background = colors.black
          if selX1 and x >= selX1 and x <= selX2 and y >= selY1 and y <= selY2 then
            background = colors.blue
          elseif grid and char == " " and (x % 5 == 0 or y % 5 == 0) then
            background = colors.gray
          end
          term.setCursorPos(column, row + 1)
          term.setTextColor(colour or colors.black)
          term.setBackgroundColor(background)
          term.write(char)
        end
      end
    end

    paletteRects = {}
    local swatch = width >= 32 and 2 or 1
    local x = 1
    for index, entry in ipairs(paint.palette) do
      if x + swatch - 1 > width then break end
      local mark = string.rep(" ", swatch)
      if index == colourIndex then
        mark = swatch == 2 and "[]" or "*"
      end
      term.setCursorPos(x, height - 4)
      term.setTextColor(colors.black)
      term.setBackgroundColor(entry.value)
      term.write(mark:sub(1, swatch))
      paletteRects[#paletteRects + 1] = { x1 = x, x2 = x + swatch - 1, index = index }
      x = x + swatch
    end

    brushRects = {}
    -- Wide enough for two cells each when the window allows it, otherwise one;
    -- every brush must stay reachable with the mouse.
    local cell = (#paint.brushes * 2 <= width) and 2 or 1
    x = 1
    for index, char in ipairs(paint.brushes) do
      if x + cell - 1 > width then break end
      local glyph = char
      local byte = string.byte(char) or 32
      if byte < 32 or byte > 126 then
        -- The block glyphs are canvas art, not UI text: label them in ASCII.
        glyph = (paint.brushNames[index] or "?"):sub(1, 1):upper()
      end
      local label = glyph .. string.rep(" ", cell - 1)
      term.setCursorPos(x, height - 3)
      term.setTextColor(index == brushIndex and colors.black or colors.white)
      term.setBackgroundColor(index == brushIndex and colors.yellow or colors.gray)
      term.write(label:sub(1, cell))
      brushRects[#brushRects + 1] = { x1 = x, x2 = x + cell - 1, index = index }
      x = x + cell
    end

    -- Clickable actions, so nothing depends on remembering a key.
    buttonRects = {}
    local function drawButtons(y, actions)
      local x = 1
      for _, item in ipairs(actions) do
        local label = "[" .. item.label .. "]"
        if x + #label - 1 > width then break end
        local active = (item.action == "fill" and tool == "fill")
          or (item.action == "text" and tool == "text")
        term.setCursorPos(x, y)
        term.setTextColor(active and colors.black or colors.white)
        term.setBackgroundColor(active and colors.yellow or colors.gray)
        term.write(label)
        buttonRects[#buttonRects + 1] = {
          x1 = x, x2 = x + #label - 1, y = y, action = item.action,
        }
        x = x + #label + 1
      end
    end
    drawButtons(height - 2, ACTIONS[1])
    drawButtons(height - 1, ACTIONS[2])

    ui.footer("space draw  arrows  M more  Esc back")
    term.setBackgroundColor(colors.black)

    local screenX = cursorX - viewX + 1
    local screenY = cursorY - viewY + 2
    if screenX >= 1 and screenX <= width and screenY >= 2 and screenY <= viewRows + 1 then
      term.setCursorPos(screenX, screenY)
      term.setCursorBlink(true)
    else
      term.setCursorBlink(false)
    end

    drawMonitor()
  end

  local function selectColourAt(mx, my)
    local _, height = term.getSize()
    if my == height - 4 then
      for _, rect in ipairs(paletteRects) do
        if mx >= rect.x1 and mx <= rect.x2 then
          colourIndex = rect.index
          return true
        end
      end
    elseif my == height - 3 then
      for _, rect in ipairs(brushRects) do
        if mx >= rect.x1 and mx <= rect.x2 then
          brushIndex = rect.index
          return true
        end
      end
    end
    return false
  end

  local function runAction(action)
    if action == "tool" then
      chooseTool()
    elseif action == "ink" then
      chooseColour()
    elseif action == "brush" then
      chooseBrush()
    elseif action == "fill" then
      tool = "fill"
      anchor = nil
    elseif action == "text" then
      tool = "text"
      typeText()
    elseif action == "undo" then
      undoLast()
    elseif action == "save" then
      save()
    elseif action == "open" then
      openFile()
    elseif action == "share" then
      shareCopy()
    elseif action == "print" then
      printMenu()
    end
  end

  local function buttonAt(mx, my)
    for _, rect in ipairs(buttonRects) do
      if my == rect.y and mx >= rect.x1 and mx <= rect.x2 then return rect.action end
    end
    return nil
  end

  local function moveCursor(dx, dy)
    cursorX = math.max(1, math.min(canvas.width, cursorX + dx))
    cursorY = math.max(1, math.min(canvas.height, cursorY + dy))
  end

  while running do
    draw()
    local event, a, b, c = os.pullEvent()

    if event == "terminate" then return end

    if event == "key" then
      local code = a
      if code == ui.keys.left then
        moveCursor(-1, 0)
      elseif code == ui.keys.right then
        moveCursor(1, 0)
      elseif code == ui.keys.up then
        moveCursor(0, -1)
      elseif code == ui.keys.down then
        moveCursor(0, 1)
      elseif code == ui.keys.home then
        cursorX = 1
      elseif code == ui.keys["end"] then
        cursorX = canvas.width
      elseif code == ui.keys.pageUp then
        local _, height = term.getSize()
        moveCursor(0, -math.max(1, height - 6))
      elseif code == ui.keys.pageDown then
        local _, height = term.getSize()
        moveCursor(0, math.max(1, height - 6))
      elseif code == (ui.keys.space or 57) or code == ui.keys.enter then
        applyTool()
      elseif code == ui.keys.t then
        chooseTool()
      elseif code == ui.keys.c then
        chooseColour()
      elseif code == ui.keys.b then
        chooseBrush()
      elseif code == ui.keys.u then
        undoLast()
      elseif code == ui.keys.n then
        newCanvas()
      elseif code == ui.keys.o then
        openFile()
      elseif code == ui.keys.s or code == ui.keys.f7 then
        save()
      elseif code == ui.keys.g then
        shareCopy()
      elseif code == ui.keys.p then
        printMenu()
      elseif code == ui.keys.m then
        moreMenu()
      elseif code == ui.keys.escape or code == ui.keys.q then
        quit()
      end

    elseif event == "mouse_click" then
      local button, mx, my = a, b, c
      local width, height = term.getSize()
      if button == 2 then
        moreMenu()
      elseif button == 1 then
        local action = buttonAt(mx, my)
        if action then
          runAction(action)
        elseif not selectColourAt(mx, my) and my >= 2 and my <= height - 5
          and mx >= 1 and mx <= width then
          local x = viewX + mx - 1
          local y = viewY + my - 2
          if x >= 1 and x <= canvas.width and y >= 1 and y <= canvas.height then
            cursorX, cursorY = x, y
            applyTool()
          end
        end
      end

    elseif event == "mouse_drag" then
      if a == 1 and (tool == "pen" or tool == "erase") then
        local width, height = term.getSize()
        if b >= 1 and b <= width and c >= 2 and c <= height - 5 then
          local x = viewX + b - 1
          local y = viewY + c - 2
          if x >= 1 and x <= canvas.width and y >= 1 and y <= canvas.height then
            cursorX, cursorY = x, y
            paint.set(canvas, x, y, tool == "erase" and " " or brush(), ink())
            modified = true
          end
        end
      end

    elseif event == "mouse_scroll" then
      moveCursor(0, (a == 1) and -3 or 3)

    elseif event == "term_resize" then
      -- the next draw reflows the canvas and its rows
    end
  end

  term.setCursorBlink(false)
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
]==],
  ["slate/apps/printer.lua"] = [==[
-- slate/apps/printer.lua : print notes, files and paintings onto paper.
--
-- A painting larger than one page is tiled across pages. A "poster" is just a
-- painting printed with page numbers, and the colour mode prints one pass per
-- ink colour so the same sheet can go through the printer again and again.
local M = { name = "Printer", description = "print notes, files and paintings" }

local function isPainting(name)
  return tostring(name or ""):lower():match("%.paint$") ~= nil
end

local function printText(ui, printer, title, body, width, height)
  local lines = ui.wrap(body, width)
  if #lines == 0 then lines = { "" } end
  local index, pages = 1, 0
  while index <= #lines do
    if not printer.newPage() then
      return pages, "out of paper or ink"
    end
    printer.setPageTitle(title)
    for row = 1, height do
      if index > #lines then break end
      printer.setCursorPos(1, row)
      printer.write(lines[index])
      index = index + 1
    end
    printer.endPage()
    pages = pages + 1
  end
  return pages
end

local function printTextCopies(ui, printer, title, body, width, height, copies)
  local pages, err = 0, nil
  for _ = 1, copies do
    local printed, why = printText(ui, printer, title, body, width, height)
    pages = pages + (printed or 0)
    if not printed or printed == 0 then
      err = why
      break
    end
  end
  return pages, err
end

local function printPaintingCanvas(paint, printer, canvas, title, copies)
  local pages, err = 0, nil
  for _ = 1, copies do
    local printed, why = paint.print(printer, canvas, {
      title = title, numberPages = true,
    })
    pages = pages + (printed or 0)
    if not printed or printed == 0 then
      err = why
      break
    end
  end
  return pages, err
end

-- Paintings the Printer can reach: every .paint in the pool, plus any saved
-- on the computer itself (an older Paint saved a typed name in the root).
function M.paintings(ctx)
  local out = {}
  local instance = select(1, ctx.pool.open(ctx.config.poolName))
  if instance then
    for _, entry in ipairs(instance:list()) do
      if isPainting(entry.path) then
        out[#out + 1] = { path = "/raid/" .. entry.path, label = entry.path }
      end
    end
  end

  local names = fs.list("/") or {}
  table.sort(names)
  for _, name in ipairs(names) do
    if isPainting(name) and not fs.isDir("/" .. name) then
      out[#out + 1] = { path = "/" .. name, label = name .. "   (computer)" }
    end
  end
  return out
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local paint = dofile((ctx.root or "/slate") .. "/lib/paint.lua")
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)

  local printers = util.findPeripherals("printer")
  if #printers == 0 then
    ui.message({ "No printer attached.", "", "Place a printer next to the computer." })
    return
  end
  local printer = peripheral.wrap(printers[1])
  if not printer then
    ui.message({ "The printer could not be reached." })
    return
  end

  local pageWidth, pageHeight = paint.pageSize(printer)

  local function level(method)
    local ok, value = pcall(method)
    if ok and type(value) == "number" then return value end
    return "?"
  end

  local function report(pages, err)
    if not pages or pages == 0 then
      ui.message({ "Nothing printed: " .. tostring(err or "out of paper or ink") })
    else
      ui.message({ "Printed " .. pages .. " page(s)." })
    end
  end

  local function copiesPrompt()
    local entered = ui.prompt("copies (1-9, blank is 1): ", "1")
    if entered == nil then return 0 end
    local copies = math.floor(tonumber(entered) or 1)
    if copies < 1 then copies = 1 end
    if copies > 9 then copies = 9 end
    return copies
  end

  local function choosePainting()
    local paintings = M.paintings(ctx)
    if #paintings == 0 then
      ui.message({ "No paintings yet.", "", "Draw one in Paint and save it as a .paint file." })
      return nil
    end
    local labels = {}
    for _, item in ipairs(paintings) do labels[#labels + 1] = item.label end
    local pick = ui.menu("Print which painting?", labels)
    return pick and paintings[pick] or nil
  end

  local function readPainting(item)
    local handle, err = vfs.open(item.path, "r")
    if not handle then return nil, "could not read it: " .. tostring(err or item.path) end
    local body = handle.readAll()
    handle.close()
    local canvas, parseErr = paint.parse(body)
    if not canvas then return nil, "not a Slate painting: " .. tostring(parseErr or "") end
    return canvas, nil, body
  end

  -- Print a body that may be a painting or plain text. `copies` repeats the
  -- whole job, pages included.
  local function printBody(title, body, name, copies)
    if isPainting(name) then
      local canvas, err = paint.parse(body)
      if not canvas then return 0, "this is not a Slate painting: " .. tostring(err or "") end
      return printPaintingCanvas(paint, printer, canvas, title, copies)
    end
    return printTextCopies(ui, printer, title, body, pageWidth, pageHeight, copies)
  end

  -- ------------------------------------------------------- colour printing
  -- A poster is printed one sheet at a time. Each sheet gets a fresh piece of
  -- paper, then goes through the printer once per colour used on that sheet.
  local function waitKeyOrClick()
    while true do
      local event, a = os.pullEvent()
      if event == "terminate" then return nil end
      if event == "key" then return a end
      if event == "mouse_click" and a == 1 then return ui.keys.enter end
    end
  end

  local function colourPrint()
    local item = choosePainting()
    if not item then return end
    local canvas, err = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return
    end

    local style = ui.menu("Colour print", {
      "Solid colour cells (# blocks)",
      "Characters as drawn",
      "Back",
    }, "one pass per ink colour on each sheet")
    if not style or style == 3 then return end

    local pages = paint.colourPages(canvas, {
      solid = style == 1,
      pageWidth = pageWidth,
      pageHeight = pageHeight,
    })
    local totalPasses, sheets = 0, 0
    for _, page in ipairs(pages) do
      if #page.passes > 0 then
        sheets = sheets + 1
        totalPasses = totalPasses + #page.passes
      end
    end
    if totalPasses == 0 then
      ui.message({ "This painting has nothing to print.", "",
        "Cells drawn as a space are left blank." })
      return
    end

    ui.clear(colors.black)
    ui.header("Colour print   " .. item.label, "ready")
    ui.text(1, 3, string.format("%d sheet(s), %d pass(es).", sheets, totalPasses),
      colors.white, colors.black)
    if sheets > 1 then
      ui.text(1, 4, string.format("Poster: %d tiles, one sheet per tile.", sheets),
        colors.lightGray, colors.black)
    end
    ui.text(1, 6, "Enter starts. Q cancels.", colors.yellow, colors.black)
    ui.text(1, 8, "Each sheet is printed once per colour used on it.", colors.white, colors.black)
    ui.text(1, 9, "Pass 1 uses a fresh sheet; later passes use the same sheet.",
      colors.white, colors.black)
    ui.text(1, 10, "Load the named dye by hand for each pass.", colors.gray, colors.black)
    ui.text(1, 12, "The printer cannot check the dye colour.", colors.gray, colors.black)
    ui.footer("enter or click starts   q cancels")
    local startKey = waitKeyOrClick()
    if startKey ~= ui.keys.enter and startKey ~= ui.keys.y then return end

    local sheetIndex = 0
    for _, page in ipairs(pages) do
      if #page.passes > 0 then
        sheetIndex = sheetIndex + 1
        for passIndex, pass in ipairs(page.passes) do
          local printed = false
          while not printed do
            ui.clear(colors.black)
            ui.header(string.format("Colour print   sheet %d/%d   pass %d/%d",
              sheetIndex, sheets, passIndex, #page.passes), item.label)
            ui.text(1, 3, "Ink: " .. pass.name, colors.yellow, colors.black)
            ui.text(1, 4, string.format("%d cells in this colour", pass.cells),
              colors.lightGray, colors.black)
            if passIndex == 1 then
              ui.text(1, 6, "1. Put a fresh sheet in the printer.", colors.white, colors.black)
            else
              ui.text(1, 6, "1. Put the SAME sheet back in the tray.", colors.white, colors.black)
            end
            ui.text(1, 8, "2. Put " .. pass.name .. " dye in the ink slot.",
              colors.white, colors.black)
            ui.text(1, 9, "Use one stack of that colour.", colors.gray, colors.black)
            ui.text(1, 11, "3. Press Enter to print this pass.", colors.white, colors.black)
            ui.text(1, 13, string.format("Poster tile %d of %d (column %d, row %d).",
              page.number, page.total, page.column, page.row), colors.gray, colors.black)
            ui.footer("enter prints   q stops the whole job")
            local key = waitKeyOrClick()
            if key == nil or key == ui.keys.q or key == ui.keys.escape then return end
            if key == ui.keys.enter then
              local done, why = paint.printPass(printer, pass, {
                title = string.format("%s  tile %d/%d %s", item.label,
                  page.number, page.total, pass.name),
              })
              if done and done > 0 then
                printed = true
              else
                ui.clear(colors.black)
                ui.header("Colour print   nothing printed", item.label)
                ui.text(1, 3, tostring(why or "out of paper or ink"), colors.red, colors.black)
                ui.text(1, 5, "Load the paper or ink, then press Enter to retry.",
                  colors.white, colors.black)
                ui.footer("enter retries   q stops")
                local retry = waitKeyOrClick()
                if retry ~= ui.keys.enter and retry ~= ui.keys.y then return end
              end
            end
          end
        end
        ui.message({
          string.format("Sheet %d of %d finished.", sheetIndex, sheets), "",
          sheetIndex < sheets and "Take it out; the next page starts on a fresh sheet."
            or "That was the last sheet.",
        })
      end
    end
    ui.message({
      string.format("Colour print finished: %d sheet(s), %d pass(es).", sheets, totalPasses),
      "", "Give the ink a moment to dry before you hang it up.",
    })
  end

  -- ------------------------------------------------------------ poster
  local function poster()
    local item = choosePainting()
    if not item then return end
    local canvas, err = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return
    end
    local copies = copiesPrompt()
    if copies == 0 then return end
    report(printPaintingCanvas(paint, printer, canvas, item.label .. "  poster", copies))
  end

  -- ------------------------------------------------------------- queue
  local function choosePoolFile()
    local instance, err = ctx.pool.open(ctx.config.poolName)
    if not instance then
      ui.message({ "No storage pool: " .. tostring(err) })
      return nil
    end
    local entries = instance:list()
    if #entries == 0 then
      ui.message({ "The pool is empty.", "", "Write a file in Disks & RAID first." })
      return nil
    end
    local labels = {}
    for _, entry in ipairs(entries) do
      labels[#labels + 1] = entry.path .. (isPainting(entry.path) and "   [painting]" or "")
    end
    local pick = ui.menu("Print which file?", labels)
    if not pick then return nil end
    local body, readErr = instance:read(entries[pick].path)
    if not body then
      ui.message({ "Could not read file:", tostring(readErr) })
      return nil
    end
    return { path = entries[pick].path, body = body }
  end

  local function newNoteJob()
    local title = ui.prompt("title: ")
    if not title then return nil end
    local body = ui.prompt("text: ")
    if not body then return nil end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "note", title = title, body = body, name = title, copies = copies }
  end

  local function newPaintingJob()
    local item = choosePainting()
    if not item then return nil end
    local canvas, err, body = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return nil
    end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "painting", title = item.label, body = body, name = item.path, copies = copies }
  end

  local function newFileJob()
    local entry = choosePoolFile()
    if not entry then return nil end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "file", title = entry.path, body = entry.body, name = entry.path, copies = copies }
  end

  local function printJobs(jobs)
    local pages, failure = 0, nil
    for _, job in ipairs(jobs) do
      local printed, err = printBody(job.title, job.body, job.name, job.copies)
      pages = pages + (printed or 0)
      if not printed or printed == 0 then
        failure = err
        break
      end
    end
    report(pages, failure)
  end

  local function buildQueue()
    local jobs = {}
    while true do
      local choice = ui.menu("Print queue (" .. #jobs .. ")", {
        "Add a painting",
        "Add a file",
        "Add a note",
        "Start printing",
        "Cancel",
      }, "the queue prints in this order")
      if not choice or choice == 5 then return end
      if choice == 4 then
        if #jobs == 0 then
          ui.message({ "The queue is empty. Add something first." })
        else
          printJobs(jobs)
          return
        end
      else
        local job = choice == 1 and newPaintingJob()
          or choice == 2 and newFileJob()
          or choice == 3 and newNoteJob()
        if job then jobs[#jobs + 1] = job end
      end
    end
  end

  -- ------------------------------------------------------------ booklet
  local function booklet()
    local title = ui.prompt("booklet title: ")
    if title == nil then return end
    local frames = {}
    while true do
      local choice = ui.menu("Booklet (" .. #frames .. " painting(s))", {
        "Add a painting",
        "Print the booklet",
        "Cancel",
      }, "a title page, then one section per painting")
      if not choice or choice == 3 then return end
      if choice == 1 then
        local item = choosePainting()
        if item then
          local canvas, err, body = readPainting(item)
          if canvas then
            frames[#frames + 1] = { title = item.label, body = body }
          else
            ui.message({ tostring(err) })
          end
        end
      elseif #frames == 0 then
        ui.message({ "Add at least one painting first." })
      else
        local header = title .. "\n\n" .. os.date("%Y-%m-%d %H:%M") .. "\n\nA Slate OS booklet"
        local pages, err = printText(ui, printer, title, header, pageWidth, pageHeight)
        for _, frame in ipairs(frames) do
          if pages == 0 then break end
          local canvas = paint.parse(frame.body)
          local printed, why = printPaintingCanvas(paint, printer, canvas, frame.title, 1)
          pages = pages + (printed or 0)
          if not printed or printed == 0 then err = why; break end
        end
        report(pages, err)
        return
      end
    end
  end

  while true do
    local footer = "paper " .. tostring(level(printer.getPaperLevel))
      .. "   ink " .. tostring(level(printer.getInkLevel))
    local choice = ui.menu("Printer", {
      "Print a note",
      "Print a file",
      "Print a painting",
      "Print a file by /raid path",
      "Print a poster",
      "Print several (queue)",
      "Print a booklet",
      "Print in colour (multi-pass)",
      "Back",
    }, footer)
    if not choice or choice == 9 then return end

    if choice == 1 then
      local job = newNoteJob()
      if job then report(printBody(job.title, job.body, job.name, job.copies)) end

    elseif choice == 2 then
      local entry = choosePoolFile()
      if entry then
        local copies = copiesPrompt()
        if copies > 0 then
          report(printBody(entry.path, entry.body, entry.path, copies))
        end
      end

    elseif choice == 3 then
      local item = choosePainting()
      if item then
        local canvas, err = readPainting(item)
        if not canvas then
          ui.message({ tostring(err) })
        else
          local copies = copiesPrompt()
          if copies > 0 then
            report(printPaintingCanvas(paint, printer, canvas, item.label, copies))
          end
        end
      end

    elseif choice == 4 then
      -- Any location the Files app shows works, e.g. /raid/users/bob/list.md
      local path = ui.prompt("file (/raid/users/you/notes.md): ")
      if path ~= nil and path ~= "" then
        local handle, err = vfs.open(path, "r")
        if not handle then
          ui.message({ "Could not read that file:", tostring(err or path) })
        else
          local body = handle.readAll()
          handle.close()
          local copies = copiesPrompt()
          if copies > 0 then
            report(printBody(path, body, path, copies))
          end
        end
      end

    elseif choice == 5 then
      poster()
    elseif choice == 6 then
      buildQueue()
    elseif choice == 7 then
      booklet()
    elseif choice == 8 then
      colourPrint()
    end
  end
end

return M
]==],
  ["slate/apps/server.lua"] = [==[
-- slate/apps/server.lua : Slate Server, one window that hosts everything.
--
-- One computer cannot usefully run one host app per website: windows compete
-- for the screen, and closing the wrong one takes a site offline. Slate
-- Server hosts the public page and the Board, Mail and Drop services from a
-- single window and a single modem channel.
--
-- It also writes users/<key>/hosted while it runs. The Webviewer and the
-- service apps read that marker, so on the same computer they reach the
-- server directly: a computer never hears its own modem transmissions.
--
-- Hosting carries on while the window is minimised, because the desktop still
-- passes network events to it.
local M = {
  name = "Slate Server",
  description = "host the page and all services",
  guiWidth = 58,
  guiHeight = 19,
}

local SERVICE_ORDER = { "board", "mail", "drop" }
local SERVICE_NAMES = {
  board = "Slate Board",
  mail = "Slate Mail",
  drop = "Slate Drop",
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to run the server." })
    return
  end

  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  local services = dofile(ctx.root .. "/lib/services.lua")(ctx, util)
  local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)

  local function disk()
    return select(1, ctx.pool.open(ctx.config.poolName)) or ctx.disk
  end

  local pool = disk()
  if not pool then
    ui.message({ "The server keeps everything in the RAID.", "There is no storage pool." })
    return
  end

  local key = ctx.account.key
  local root = web.root(ctx.account)

  -- A second server window would overwrite the first one's marker, and only
  -- one of them would keep serving locally afterwards. Make it a choice.
  local already = hosting.load(pool, ctx.account)
  if already and not ui.confirm("Another Slate Server is already running here. Start a second one?") then
    return
  end
  local enabled = { board = true, mail = true, drop = true }
  -- Distinguishes this server window from an older one on the same account, so
  -- only this one clears the hosting marker when it closes.
  local session = tostring(web.computerId()) .. "-"
    .. tostring((os.epoch and os.epoch("utc")) or os.time())
    .. "-" .. tostring(math.random(1000, 9999))

  local function ensureFolder()
    for _, entry in ipairs(pool:list()) do
      if entry.path:sub(1, #root) == root then return true end
    end
    return pool:write(root .. ".keep", "")
  end
  ensureFolder()

  -- Every file in the public folder, whatever is ticked for the page.
  local function allFiles()
    local saved = web.only
    web.only = nil
    local files = web.files(pool, ctx.account)
    web.only = saved
    return files
  end

  local function installStarter()
    local source = ctx.root .. "/sites"
    local names = fs.list(source) or {}
    local installed = 0
    for _, name in ipairs(names) do
      if name:match("%.txt$") then
        local handle = fs.open(source .. "/" .. name, "r")
        if handle then
          local body = handle.readAll()
          handle.close()
          if body and pool:write(root .. name, body) then installed = installed + 1 end
        end
      end
    end
    return installed
  end

  local function pickFiles()
    local files = allFiles()
    local chosen = {}
    for _, file in ipairs(files) do chosen[file.name] = true end

    while true do
      local labels = {}
      for _, file in ipairs(files) do
        labels[#labels + 1] = string.format("%s %-20s %8s",
          chosen[file.name] and "[x]" or "[ ]", file.name,
          util.formatBytes(file.size or 0))
      end
      if #files == 0 then labels[1] = "(the public folder is empty)" end
      labels[#labels + 1] = "Add the starter pages"
      labels[#labels + 1] = "Done, keep these"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Files on the page  (" .. root .. ")", labels,
        "enter ticks a file   q back")
      if not choice then return nil end

      if choice == #labels then
        return nil
      elseif choice == #labels - 1 then
        local any = false
        for _, file in ipairs(files) do
          if chosen[file.name] then any = true end
        end
        if any then return chosen end
        ui.message({ "Tick at least one file, or the page will be empty." })
      elseif choice == #labels - 2 then
        local installed = installStarter()
        if installed == 0 then
          ui.message({ "No starter pages were found in " .. ctx.root .. "/sites." })
        end
        files = allFiles()
        chosen = {}
        for _, file in ipairs(files) do chosen[file.name] = true end
      else
        local file = files[choice]
        if file then chosen[file.name] = not chosen[file.name] end
      end
    end
  end

  local chosen = pickFiles()
  if not chosen then return end

  local pin = services.ensureServicePin(pool, key, web.available() > 0)
  web.pin = pin
  web.only = chosen
  web.showPage = true
  web.handlers = {
    board = services.handler("board", pool, key),
    mail = services.handler("mail", pool, key),
    drop = services.handler("drop", pool, key),
  }

  -- Tell this computer what is being hosted, for the Webviewer and the apps.
  local function publish()
    local offers = {}
    for _, name in ipairs(SERVICE_ORDER) do
      if enabled[name] then
        offers[#offers + 1] = { key = name, name = SERVICE_NAMES[name] }
      end
    end
    web.offers = offers
    local pages = {}
    for name in pairs(chosen) do pages[#pages + 1] = name end
    table.sort(pages)
    hosting.save(pool, ctx.account, {
      server = web.computerId(),
      session = session,
      services = { board = enabled.board, mail = enabled.mail, drop = enabled.drop },
      pages = pages,
    })
  end

  publish()
  web.open()

  local log = {}
  local function addLog(text)
    log[#log + 1] = text
    while #log > 3 do table.remove(log, 1) end
  end

  local function serviceLine(name)
    if name == "board" then
      local result = services.boardList(pool, key)
      local posts = 0
      for _, room in ipairs(result.rooms or {}) do posts = posts + room.posts end
      return string.format("%d room%s, %d post%s", #(result.rooms or {}),
        #(result.rooms or {}) == 1 and "" or "s", posts, posts == 1 and "" or "s")
    elseif name == "mail" then
      local result = services.mailboxes(pool, key)
      local messages = 0
      for _, box in ipairs(result.boxes or {}) do messages = messages + box.messages end
      return string.format("%d mailbox%s, %d message%s", #(result.boxes or {}),
        #(result.boxes or {}) == 1 and "" or "es", messages, messages == 1 and "" or "s")
    end
    local result = services.dropList(pool, key)
    return string.format("%d file%s", #(result.files or {}),
      #(result.files or {}) == 1 and "" or "s")
  end

  local function draw()
    local width, height = term.getSize()
    local site = web.site(pool, ctx.account)
    local all = allFiles()

    ui.clear(colors.black)
    ui.bar(1, " SLATE SERVER", colors.white, colors.blue)
    ui.text(1, 3, ctx.account.name .. "'s server", colors.yellow, colors.black)
    if web.available() > 0 then
      ui.text(1, 4, "online as " .. web.serverName() .. "   channel " .. web.CHANNEL,
        colors.lime, colors.black)
    else
      ui.text(1, 4, "no modem: the services work on this computer only",
        colors.red, colors.black)
    end
    ui.text(1, 5, string.format("page: %d of %d files from %s", #site.files, #all, root),
      colors.lightGray, colors.black)
    ui.text(1, 6, "minimise me: hosting carries on", colors.gray, colors.black)

    local row = 8
    for _, name in ipairs(SERVICE_ORDER) do
      local mark = enabled[name] and "[on ]" or "[off]"
      local colour = enabled[name] and colors.white or colors.gray
      ui.fill(1, row, width, string.format(" %s %-14s %s", mark,
        SERVICE_NAMES[name], serviceLine(name)), colour, colors.black)
      row = row + 1
    end

    ui.text(1, 12, services.boardHasAdmin(pool, key)
      and "board admin password: set" or "board admin password: not set",
      colors.gray, colors.black)
    ui.text(1, 13, pin ~= "" and ("service PIN: " .. pin) or "service PIN: open",
      pin ~= "" and colors.lime or colors.yellow, colors.black)

    if log[#log] then
      ui.fill(1, height - 1, width, " " .. log[#log], colors.gray, colors.black)
    end
    ui.footer("B board M mail D drop F files K admin L PIN Q stop")
  end

  local timer = os.startTimer(1)
  while true do
    draw()
    local event, a, b, c, message = os.pullEventRaw()

    if event == "timer" and a == timer then
      timer = os.startTimer(1)
    elseif event == "key" then
      local keyCode = a
      if keyCode == ui.keys.q or keyCode == ui.keys.escape then
        break
      elseif keyCode == ui.keys.b then
        enabled.board = not enabled.board
        publish()
        addLog("Slate Board " .. (enabled.board and "on" or "off"))
      elseif keyCode == ui.keys.m then
        enabled.mail = not enabled.mail
        publish()
        addLog("Slate Mail " .. (enabled.mail and "on" or "off"))
      elseif keyCode == ui.keys.d then
        enabled.drop = not enabled.drop
        publish()
        addLog("Slate Drop " .. (enabled.drop and "on" or "off"))
      elseif keyCode == ui.keys.f then
        local picked = pickFiles()
        if picked then
          chosen = picked
          web.only = chosen
          local count = 0
          for _ in pairs(chosen) do count = count + 1 end
          addLog(count .. " files on the page")
        end
      elseif keyCode == ui.keys.k then
        local password = ui.password("New board admin password (blank removes it)")
        if password ~= nil then
          local result = services.boardSetAdmin(pool, key, password)
          addLog(result.error and tostring(result.error)
            or (password == "" and "board admin password removed" or "board admin password set"))
        end
      elseif keyCode == ui.keys.l then
        local value = ui.password("New service PIN (blank opens every service)")
        if value ~= nil then
          services.setServicePin(pool, key, value)
          pin = value
          addLog(value == "" and "services are open to the channel" or "service PIN set")
        end
      end
    elseif event == "modem_message" and type(message) == "table" then
      local reply = web.serve(pool, ctx.account, message)
      if reply then
        web.sendReplies(reply)
        if message.kind == "catalog" then
          addLog("computer " .. tostring(message.from or "?") .. " listed the server")
        elseif message.kind == "ask" then
          addLog("computer " .. tostring(message.from or "?") .. " used "
            .. tostring(message.service or "?") .. " " .. tostring(message.action or ""))
        elseif message.kind == "fetch" then
          addLog("computer " .. tostring(message.from or "?") .. " got "
            .. tostring(message.path or ""))
        end
      end
    end
  end

  hosting.clear(pool, ctx.account, session)
  web.handlers = nil
  web.offers = nil
  web.showPage = nil
  web.only = nil
  web.pin = nil
  web.close()
end

return M
]==],
  ["slate/apps/settings.lua"] = [==[
-- slate/apps/settings.lua : per-user Slate OS settings.
-- Everything here is stored in the RAID under the signed in account, so two
-- users on the same computer can have different desktops.
local M = { name = "Settings", description = "per-user options" }

local function cycle(list, value)
  for index, item in ipairs(list) do
    if item == value then return list[(index % #list) + 1] end
  end
  return list[1]
end

function M.run(ctx)
  local ui = ctx.ui
  local config = ctx.userconfig

  if not ctx.account then
    ui.message({ "Sign in to change Slate settings." })
    return
  end
  if not config then
    ui.message({ "Settings need the Slate configuration module." })
    return
  end

  local disk = ctx.disk
  local values = config.load(disk, ctx.account.key)
  local apps = (ctx.applist and ctx.applist(ctx)) or {}

  local function save()
    local ok, err = config.save(disk, ctx.account.key, values)
    if not ok then
      ui.message({
        "Could not save the settings:",
        tostring(err),
        "",
        "The change is still used until you sign out.",
      })
    else
      -- The desktop reloads this account's file on its next pass, so a change
      -- shows up straight away instead of at the next sign in.
      ctx.settingsChanged = true
    end
  end

  local byKey = {}
  for _, app in ipairs(apps) do byKey[app.key] = app end

  -- Move a shortcut up or down the desktop order; each move is saved.
  local function reorder()
    if #values.shortcuts < 2 then
      ui.message({ "Pin at least two shortcuts before reordering them." })
      return
    end

    local selected = 1
    while true do
      local width = term.getSize()
      ui.clear(colors.black)
      ui.header("Shortcut order", "up/down move   enter done")
      for position, key in ipairs(values.shortcuts) do
        local app = byKey[key]
        local label = string.format("%d  %s", position, app and app.name or key)
        local active = position == selected
        ui.fill(1, 2 + position, width, (active and " > " or "   ") .. label,
          active and colors.yellow or colors.white,
          active and colors.gray or colors.black)
      end
      ui.footer("enter keeps this order   q keeps it too")

      local key = ui.pullKey(1)
      if key == ui.keys.up then
        if config.moveShortcut(values, selected, -1) then
          selected = selected - 1
          save()
        end
      elseif key == ui.keys.down then
        if config.moveShortcut(values, selected, 1) then
          selected = selected + 1
          save()
        end
      elseif key == ui.keys.enter or key == ui.keys.q or key == ui.keys.escape then
        return
      end
    end
  end

  local function wallpapers()
    local key = tostring(ctx.account.key)
    local ownPrefix = "users/" .. key .. "/paintings/"
    local labels, paths = { "None" }, { "" }
    if disk and disk.list then
      for _, entry in ipairs(disk:list()) do
        local path = entry.path
        if path:lower():match("%.paint$") then
          if path:sub(1, #ownPrefix) == ownPrefix then
            labels[#labels + 1] = "mine   " .. path:sub(#ownPrefix + 1)
            paths[#paths + 1] = path
          elseif path:sub(1, 17) == "shared/paintings/" then
            labels[#labels + 1] = "shared   " .. path:sub(18)
            paths[#paths + 1] = path
          end
        end
      end
    end
    labels[#labels + 1] = "Back"

    local pick = ui.menu("Desktop wallpaper", labels,
      "the picture sits behind the shortcuts and windows")
    if not pick or pick == #labels then return end
    values.wallpaper = paths[pick] or ""
    save()
  end

  local function shortcuts()
    while true do
      local labels = {}
      for _, app in ipairs(apps) do
        labels[#labels + 1] = (config.hasShortcut(values, app.key) and "[x] " or "[ ] ") .. app.name
      end
      labels[#labels + 1] = "Reorder shortcuts"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Desktop shortcuts", labels, "enter adds or removes   q back")
      if not choice or choice == #labels then return end

      if choice == #labels - 1 then
        reorder()
      else
        local app = apps[choice]
        if app then
          if config.hasShortcut(values, app.key) then
            config.removeShortcut(values, app.key)
          else
            config.addShortcut(values, app.key)
          end
          save()
        end
      end
    end
  end

  while true do
    local labels = {
      string.format("%-19s %d added", "Desktop shortcuts", #values.shortcuts),
      string.format("%-19s %s", "Clock", values.clock24 and "24 hour" or "12 hour"),
      string.format("%-19s %s", "Desktop colour", values.background),
      string.format("%-19s %s", "Desktop help", values.header and "shown" or "hidden"),
      string.format("%-19s %s", "Desktop wallpaper", values.wallpaper ~= "" and "set" or "none"),
      string.format("%-19s %s", "Window colour", values.accent),
      "Redraw desktop",
      "Back",
    }

    local choice = ui.menu("Settings   " .. ctx.account.name, labels, "enter changes   q back")
    if not choice or choice == 8 then return end

    if choice == 1 then
      shortcuts()
    elseif choice == 2 then
      values.clock24 = not values.clock24
      save()
    elseif choice == 3 then
      values.background = cycle(config.BACKGROUNDS, values.background)
      save()
    elseif choice == 4 then
      values.header = not values.header
      save()
    elseif choice == 5 then
      wallpapers()
    elseif choice == 6 then
      values.accent = cycle(config.ACCENTS, values.accent)
      save()
    elseif choice == 7 then
      -- Repaint now with this account's saved settings: clears anything left
      -- behind by a crashed app without signing out.
      save()
      if ctx.redrawDesktop then
        ctx.redrawDesktop()
      else
        ui.clear(colors.black)
      end
      return
    end
  end
end

return M
]==],
  ["slate/apps/store.lua"] = [==[
-- slate/apps/store.lua : download and remove user apps.
--
-- The catalogue is hosted separately in the Slate OS repository under
-- store/index.lua. Downloaded apps land in /raid/users/<you>/apps and the
-- normal app list picks them up.
local M = {
  name = "Store",
  description = "download and remove apps",
  guiWidth = 48,
  guiHeight = 17,
}

function M.run(ctx)
  local ui = ctx.ui
  local root = ctx.root or "/slate"
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)
  local appstore = dofile(root .. "/lib/appstore.lua")
  local configPath = root .. "/data/store.txt"

  if not ctx.account then
    ui.message({ "Sign in to use the App Store." })
    return
  end

  local url
  local catalog
  local loadErr
  local function loadCatalog()
    local nextCatalog, nextUrl, err = appstore.load(vfs, configPath)
    if nextCatalog then
      catalog, url, loadErr = nextCatalog, nextUrl, nil
      return true
    end
    loadErr = err
    return false
  end

  if not loadCatalog() then
    ui.message({
      "The App Store could not load its catalogue.",
      "",
      tostring(loadErr or ""),
      "",
      "Set the address in " .. configPath .. ".",
    }, "App Store")
    return
  end

  while true do
    local installed = appstore.installed(ctx, vfs)
    local items = {}
    for _, app in ipairs(catalog.apps) do
      local state = installed[app.id] and " [installed]" or ""
      items[#items + 1] = string.format("%s%s  v%s", app.name, state,
        tostring(app.version or "1"))
    end
    items[#items + 1] = "Update installed apps"
    items[#items + 1] = "Refresh catalogue"

    local choice = ui.menu("App Store", items,
      "enter opens   q closes   " .. tostring(#catalog.apps) .. " app(s)")
    if not choice then return end

    if choice == #items - 1 then
      local updated, failed = 0, 0
      for _, app in ipairs(catalog.apps) do
        if installed[app.id] then
          local ok = appstore.install(ctx, app, url, vfs)
          if ok then updated = updated + 1 else failed = failed + 1 end
        end
      end
      ui.message({
        string.format("%d app(s) updated.", updated),
        failed > 0 and (tostring(failed) .. " could not be updated.") or "All installed apps are current.",
      }, "App Store")
    elseif choice == #items then
      if not loadCatalog() then
        ui.message({
          "The catalogue could not be refreshed.",
          "",
          tostring(loadErr or ""),
        }, "App Store")
      end
    else
      local app = catalog.apps[choice]
      local isInstalled = installed[app.id] == true
      local actions
      if isInstalled then
        actions = { "Update", "Uninstall", "Details", "Back" }
      else
        actions = { "Install", "Details", "Back" }
      end
      local action = ui.menu(app.name, actions, "enter chooses   q back")
      if action == 1 then
        local ok, err = appstore.install(ctx, app, url, vfs)
        if ok then
          ui.message({
            app.name .. (isInstalled and " was updated." or " is installed."),
            "",
            "It is in the app menu.",
          }, "App Store")
        else
          ui.message({ "Could not " .. (isInstalled and "update " or "install ")
            .. app.name .. ".", "", tostring(err or "") }, "App Store")
        end
      elseif action == 2 then
        if isInstalled then
          local ok, err = appstore.uninstall(ctx, app.id, vfs)
          if ok then
            ui.message({ app.name .. " was removed.", "", "It is gone from the app menu." },
              "App Store")
          else
            ui.message({ "Could not remove " .. app.name .. ".", "", tostring(err or "") },
              "App Store")
          end
        else
          ui.message({
            app.name,
            "version " .. tostring(app.version or "1"),
            "",
            tostring(app.description or "No description."),
            "",
            "file: " .. tostring(app.file),
            "installed: no",
          }, "App Store")
        end
      elseif action == 3 and isInstalled then
        ui.message({
          app.name,
          "version " .. tostring(app.version or "1"),
          "",
          tostring(app.description or "No description."),
          "",
          "file: " .. tostring(app.file),
          "installed: yes",
        }, "App Store")
      end
    end
  end
end

return M
]==],
  ["slate/apps/webhost.lua"] = [==[
-- slate/apps/webhost.lua : serve this computer's page on the Slate Web.
--
-- The page is the signed in account's public folder, users/<key>/public/.
-- Before serving, the host ticks which files go on the page, so a private
-- note in the same folder stays private. Starter pages ship with Slate OS
-- and can be copied into the public folder from here.
local M = {
  name = "Webhost",
  description = "serve your page on the web",
  guiWidth = 48,
  guiHeight = 18,
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to host a page." })
    return
  end

  local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)
  local root = web.root(ctx.account)

  local function disk()
    return select(1, ctx.pool.open(ctx.config.poolName)) or ctx.disk
  end

  local pool = disk()
  if not pool then
    ui.message({ "There is no RAID to host from." })
    return
  end

  -- Make the public folder so there is always somewhere to put files.
  local function ensureFolder()
    for _, entry in ipairs(pool:list()) do
      if entry.path:sub(1, #root) == root then return true end
    end
    return pool:write(root .. ".keep", "")
  end
  ensureFolder()

  local function pageFiles()
    return web.files(pool, ctx.account)
  end

  -- Copy the pages that come with Slate OS into the public folder.
  local function installStarter()
    local source = ctx.root .. "/sites"
    local names = fs.list(source) or {}
    local installed = 0
    for _, name in ipairs(names) do
      if name:match("%.txt$") then
        local handle = fs.open(source .. "/" .. name, "r")
        if handle then
          local body = handle.readAll()
          handle.close()
          if body and pool:write(root .. name, body) then installed = installed + 1 end
        end
      end
    end
    return installed
  end

  -- Tick the files that go on the page. Returns the chosen names, or nil if
  -- the player backs out.
  local function pickFiles()
    local files = pageFiles()
    local chosen = {}
    for _, file in ipairs(files) do chosen[file.name] = true end

    while true do
      local labels = {}
      for _, file in ipairs(files) do
        labels[#labels + 1] = string.format("%s %-20s %8s",
          chosen[file.name] and "[x]" or "[ ]", file.name,
          util.formatBytes(file.size or 0))
      end
      if #files == 0 then labels[1] = "(the public folder is empty)" end
      labels[#labels + 1] = "Add the starter pages"
      labels[#labels + 1] = "Start hosting"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("What to host  (" .. root .. ")", labels,
        "enter ticks a file   q back")
      if not choice then return nil end

      if choice == #labels then
        return nil
      elseif choice == #labels - 1 then
        local any = false
        for _, file in ipairs(files) do
          if chosen[file.name] then any = true end
        end
        if not any then
          ui.message({ "Tick at least one file to put on your page." })
        else
          return chosen
        end
      elseif choice == #labels - 2 then
        local installed = installStarter()
        if installed == 0 then
          ui.message({ "No starter pages were found in " .. ctx.root .. "/sites." })
        else
          ui.message({ installed .. " starter pages copied into the public folder." })
        end
        files = pageFiles()
        chosen = {}
        for _, file in ipairs(files) do chosen[file.name] = true end
      else
        local file = files[choice]
        if file then chosen[file.name] = not chosen[file.name] end
      end
    end
  end

  local chosen = pickFiles()
  if not chosen then return end

  web.only = chosen
  local opened = web.open()
  local online = opened > 0
  local log = {}

  local function addLog(text)
    log[#log + 1] = text
    while #log > 3 do table.remove(log, 1) end
  end

  local function draw()
    local width, height = term.getSize()
    local site = web.site(pool, ctx.account)

    ui.clear(colors.black)
    ui.bar(1, " WEB HOST", colors.white, colors.blue)

    ui.text(1, 3, site.name, colors.yellow, colors.black)
    ui.text(1, 4, string.format("%d file%s from %s", #site.files,
      #site.files == 1 and "" or "s", root), colors.lightGray, colors.black)
    if online then
      ui.text(1, 5, "online as " .. site.serverName, colors.lime, colors.black)
    else
      ui.text(1, 5, "no modem: this page is only on this computer", colors.red, colors.black)
    end

    ui.text(1, 7, string.format("%d file%s on the page", #site.files,
      #site.files == 1 and "" or "s"), colors.white, colors.black)
    local row = 8
    for _, file in ipairs(site.files) do
      if row > height - 3 then break end
      ui.fill(1, row, width, string.format("  %-26s %s", file.name, util.formatBytes(file.size or 0)),
        colors.white, colors.black)
      row = row + 1
    end
    if #site.files == 0 then
      ui.text(1, row, "  nothing ticked for the page", colors.gray, colors.black)
    end

    if log[#log] then
      ui.fill(1, height - 1, width, " " .. log[#log], colors.gray, colors.black)
    end
    ui.footer("R refresh   Q stop hosting   " .. web.CHANNEL .. " channel")
  end

  local timer = os.startTimer(1)
  while true do
    draw()
    local event, a, b, c, message = os.pullEventRaw()
    if event == "timer" then
      if a == timer then timer = os.startTimer(1) end
    elseif event == "key" then
      local key = a
      if key == ui.keys.q or key == ui.keys.escape then
        break
      elseif key == ui.keys.r then
        pool = disk() or pool
        online = web.available() > 0
        timer = os.startTimer(1)
      end
    elseif event == "modem_message" and type(message) == "table" then
      pool = disk() or pool
      local reply = web.serve(pool, ctx.account, message)
      if reply then
        web.sendReplies(reply)
        local from = tostring(message.from or "?")
        if message.kind == "fetch" then
          addLog("computer " .. from .. " got " .. tostring(message.path))
        elseif message.kind == "catalog" then
          addLog("computer " .. from .. " listed the page")
        end
      end
    end
  end

  web.only = nil
  web.close()
end

return M
]==],
  ["slate/boot.lua"] = [==[
-- slate/boot.lua : Slate OS boot check, sign in, desktop.
local program = (shell and shell.getRunningProgram()) or "/slate/boot.lua"
local ROOT = program:match("^(.*)/[^/]*$") or "/slate"

local function load(name)
  local ok, value = pcall(dofile, ROOT .. "/" .. name)
  if not ok then
    term.clear()
    term.setCursorPos(1, 1)
    print("Slate OS cannot start: " .. name)
    print(tostring(value))
    return nil
  end
  return value
end

local util = load("lib/util.lua")
local ui = load("lib/ui.lua")
local sha256 = load("lib/sha256.lua")
local poolModule = load("lib/pool.lua")
local accountsModule = load("lib/accounts.lua")
local login = load("lib/login.lua")
local checks = load("lib/checks.lua")
local screenModule = load("lib/screen.lua")
local guiModule = load("lib/gui.lua")
local userconfigModule = load("lib/userconfig.lua")
local hostingModule = load("lib/hosting.lua")
local applistModule = load("lib/applist.lua")
local desktop = load("main.lua")
if not (util and ui and sha256 and poolModule and accountsModule and login and checks
  and screenModule and guiModule and userconfigModule and hostingModule
  and applistModule and desktop) then
  return
end

local gui = guiModule(screenModule)

local pool = poolModule(util)

local ctx = {
  root = ROOT,
  util = util,
  ui = ui,
  pool = pool,
  poolName = "raid",
  accounts = accountsModule(util, sha256),
  userconfig = userconfigModule(util),
  applist = applistModule,
  config = { poolName = "raid" },
}

local function report()
  ctx.disk = pool.open(ctx.poolName)
  local ok, entries = pcall(checks.build, ctx)
  if not ok then
    entries = {
      { text = "summary", tone = "header" },
      { text = "the boot check crashed: " .. tostring(entries), tone = "bad" },
      { text = "", tone = "plain" },
      { text = "you can still try to sign in below", tone = "plain" },
    }
  end
  ui.report("Slate OS   boot check", entries, "up/down scroll   enter to continue")
  return ctx.disk
end

local disk = report()
while not disk do
  local choice = ui.menu("Slate OS   no storage", {
    "Open Disks - format or repair the drives",
    "Shut down",
  }, "Slate keeps users and files in the RAID")
  if choice == 2 or choice == nil then
    os.shutdown()
    return
  end
  local disks = load("apps/disks.lua")
  if disks and disks.run then pcall(disks.run, ctx) end
  disk = report()
end
ctx.disk = disk

while true do
  -- Re-open the pool each time round: an admin may have formatted, added or
  -- removed drives in the Disks app since the last sign in.
  local diskNow = pool.open(ctx.poolName)
  if not diskNow then
    ui.message({
      "The storage pool is not available.",
      "",
      "Signing in needs the RAID. Opening Disks so you can fix it.",
    }, "storage")
    local disks = load("apps/disks.lua")
    if disks and disks.run then pcall(disks.run, ctx) end
    diskNow = pool.open(ctx.poolName)
  end
  if not diskNow then
    ui.message({ "Still no storage pool. Powering off." }, "storage")
    os.shutdown()
    break
  end
  ctx.disk = diskNow

  local okLogin, account = pcall(login.run, ctx)
  if not okLogin then
    ui.message({ "Sign in crashed:", tostring(account), "", "Returning to the shell." }, "Slate OS")
    break
  end
  if not account then break end

  ctx.account = account
  ctx.disk = pool.open(ctx.poolName) or ctx.disk
  pcall(ctx.accounts.ensureHome, ctx.disk, account.key)
  -- Every account gets its own settings file, stamped with its key, so a new
  -- account starts on the defaults rather than somebody else's desktop.
  pcall(ctx.userconfig.ensure, ctx.disk, account.key)
  -- A server window cannot outlive a reboot or a sign out, so clear any
  -- hosting marker an earlier session left behind. Otherwise the Webviewer
  -- would keep listing services that nobody is running.
  pcall(function() hostingModule(ctx, util).clear(ctx.disk, account) end)

  local signingOut = false
  while not signingOut do
    local choice = ui.menu("Slate OS   " .. account.name, {
      string.format("%-13s %s", "Desktop (GUI)", "- windows, taskbar, mouse"),
      string.format("%-13s %s", "Shell (text)", "- the full screen menu"),
    }, (account.admin and "administrator" or "user") .. "   up/down  enter   q = sign out")
    if not choice then break end

    ctx.sessionMode = (choice == 1) and "gui" or "shell"
    ctx.disk = pool.open(ctx.poolName) or ctx.disk

    local okSession, outcome
    if ctx.sessionMode == "gui" then
      okSession, outcome = pcall(gui.run, ctx)
    else
      okSession, outcome = pcall(desktop.run, ctx)
    end

    if not okSession then
      ui.message({ "This session crashed:", tostring(outcome), "", "Back to the mode menu." }, "Slate OS")
      outcome = nil
    end

    -- Apps can format or grow the pool; sessions need the current index.
    ctx.disk = pool.open(ctx.poolName) or ctx.disk

    if outcome == "shutdown" then
      os.shutdown()
      return
    elseif outcome == "mode" then
      -- Same account, back to the mode menu.
    else
      -- "logout" and "switch" both go back to the sign in screen, so the next
      -- account really does sign in as itself.
      signingOut = true
    end
  end
  ctx.account = nil
end

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
]==],
  ["slate/data/store.txt"] = [==[
# The address of the Slate OS Store catalogue on GitHub.
# Replace CHANGE_ME with your GitHub user or organization name after publishing.
# The Store app reads the first line that does not start with #.
https://raw.githubusercontent.com/mixmoo2/Slateos/main/store/index.lua
]==],
  ["slate/data/words.txt"] = [==[
# Slate spell bank. One word per line. Lines starting with # are comments.
# English: google-10000-english, most common first.
# Minecraft: Java 26.1 item, block, entity and biome names, plus mechanics.
# Lua: Lua 5.1, ComputerCraft and Slate words.
the
of
and
to
in
for
is
on
that
by
this
with
you
it
not
or
be
are
from
at
as
your
all
have
new
more
an
was
we
will
home
can
us
about
if
page
my
has
search
free
but
our
one
other
do
no
information
time
they
site
he
up
may
what
which
their
news
out
use
any
there
see
only
so
his
when
contact
here
business
who
web
also
now
help
get
pm
view
online
first
am
been
would
how
were
me
services
some
these
click
its
like
service
than
find
price
date
back
top
people
had
list
name
just
over
state
year
day
into
email
two
health
world
re
next
used
go
work
last
most
products
music
buy
data
make
them
should
product
system
post
her
city
add
policy
number
such
please
available
copyright
support
message
after
best
software
then
jan
good
video
well
where
info
rights
public
books
high
school
through
each
links
she
review
years
order
very
privacy
book
items
company
read
group
sex
need
many
user
said
de
does
set
under
general
research
university
january
mail
full
map
reviews
program
life
know
games
way
days
management
part
could
great
united
hotel
real
item
international
center
ebay
must
store
travel
comments
made
development
report
off
member
details
line
terms
before
hotels
did
send
right
type
because
local
those
using
results
office
education
national
car
design
take
posted
internet
address
community
within
states
area
want
phone
dvd
shipping
reserved
subject
between
forum
family
long
based
code
show
even
black
check
special
prices
website
index
being
women
much
sign
file
link
open
today
technology
south
case
project
same
pages
uk
version
section
own
found
sports
house
related
security
both
county
american
photo
game
members
power
while
care
network
down
computer
systems
three
total
place
end
following
download
him
without
per
access
think
north
resources
current
posts
big
media
law
control
water
history
pictures
size
art
personal
since
including
guide
shop
directory
board
location
change
white
text
small
rating
rate
government
children
during
usa
return
students
shopping
account
times
sites
level
digital
profile
previous
form
events
love
old
john
main
call
hours
image
department
title
description
non
insurance
another
why
shall
property
class
cd
still
money
quality
every
listing
content
country
private
little
visit
save
tools
low
reply
customer
december
compare
movies
include
college
value
article
york
man
card
jobs
provide
food
source
author
different
press
learn
sale
around
print
course
job
canada
process
teen
room
stock
training
too
credit
point
join
science
men
categories
advanced
west
sales
look
english
left
team
estate
box
conditions
select
windows
photos
gay
thread
week
category
note
live
large
gallery
table
register
however
june
october
november
market
library
really
action
start
series
model
features
air
industry
plan
human
provided
tv
yes
required
second
hot
accessories
cost
movie
forums
march
la
september
better
say
questions
july
yahoo
going
medical
test
friend
come
dec
server
pc
study
application
cart
staff
articles
san
feedback
again
play
looking
issues
april
never
users
complete
street
topic
comment
financial
things
working
against
standard
tax
person
below
mobile
less
got
blog
party
payment
equipment
login
student
let
programs
offers
legal
above
recent
park
stores
side
act
problem
red
give
memory
performance
social
august
quote
language
story
sell
options
experience
rates
create
key
body
young
america
important
field
few
east
paper
single
ii
age
activities
club
example
girls
additional
password
latest
something
road
gift
question
changes
night
ca
hard
texas
oct
pay
four
poker
status
browse
issue
range
building
seller
court
february
always
result
audio
light
write
war
nov
offer
blue
groups
al
easy
given
files
event
release
analysis
request
fax
china
making
picture
needs
possible
might
professional
yet
month
major
star
areas
future
space
committee
hand
sun
cards
problems
london
washington
meeting
rss
become
interest
id
child
keep
enter
california
porn
share
similar
garden
schools
million
added
reference
companies
listed
baby
learning
energy
run
delivery
net
popular
term
film
stories
put
computers
journal
reports
co
try
welcome
central
images
president
notice
god
original
head
radio
until
cell
color
self
council
away
includes
track
australia
discussion
archive
once
others
entertainment
agreement
format
least
society
months
log
safety
friends
sure
faq
trade
edition
cars
messages
marketing
tell
further
updated
association
able
having
provides
david
fun
already
green
studies
close
common
drive
specific
several
gold
feb
living
sep
collection
called
short
arts
lot
ask
display
limited
powered
solutions
means
director
daily
beach
past
natural
whether
due
et
electronics
five
upon
period
planning
database
says
official
weather
mar
land
average
done
technical
window
france
pro
region
island
record
direct
microsoft
conference
environment
records
st
district
calendar
costs
style
url
front
statement
update
parts
aug
ever
downloads
early
miles
sound
resource
present
applications
either
ago
document
word
works
material
bill
apr
written
talk
federal
hosting
rules
final
adult
tickets
thing
centre
requirements
via
cheap
nude
kids
finance
true
minutes
else
mark
third
rock
gifts
europe
reading
topics
bad
individual
tips
plus
auto
cover
usually
edit
together
videos
percent
fast
function
fact
unit
getting
global
tech
meet
far
economic
en
player
projects
lyrics
often
subscribe
submit
germany
amount
watch
included
feel
though
bank
risk
thanks
everything
deals
various
words
linux
jul
production
commercial
james
weight
town
heart
advertising
received
choose
treatment
newsletter
archives
points
knowledge
magazine
error
camera
jun
girl
currently
construction
toys
registered
clear
golf
receive
domain
methods
chapter
makes
protection
policies
loan
wide
beauty
manager
india
position
taken
sort
listings
models
michael
known
half
cases
step
engineering
florida
simple
quick
none
wireless
license
paul
friday
lake
whole
annual
published
later
basic
sony
shows
corporate
google
church
method
purchase
customers
active
response
practice
hardware
figure
materials
fire
holiday
chat
enough
designed
along
among
death
writing
speed
html
countries
loss
face
brand
discount
higher
effects
created
remember
standards
oil
bit
yellow
political
increase
advertise
kingdom
base
near
environmental
thought
stuff
french
storage
oh
japan
doing
loans
shoes
entry
stay
nature
orders
availability
africa
summary
turn
mean
growth
notes
agency
king
monday
european
activity
copy
although
drug
pics
western
income
force
cash
employment
overall
bay
river
commission
ad
package
contents
seen
players
engine
port
album
regional
stop
supplies
started
administration
bar
institute
views
plans
double
dog
build
screen
exchange
types
soon
sponsored
lines
electronic
continue
across
benefits
needed
season
apply
someone
held
ny
anything
printer
condition
effective
believe
organization
effect
asked
eur
mind
sunday
selection
casino
pdf
lost
tour
menu
volume
cross
anyone
mortgage
hope
silver
corporation
wish
inside
solution
mature
role
rather
weeks
addition
came
supply
nothing
certain
usr
executive
running
lower
necessary
union
jewelry
according
dc
clothing
mon
com
particular
fine
names
robert
homepage
hour
gas
skills
six
bush
islands
advice
career
military
rental
decision
leave
british
teens
pre
huge
sat
woman
facilities
zip
bid
kind
sellers
middle
move
cable
opportunities
taking
values
division
coming
tuesday
object
lesbian
appropriate
machine
logo
length
actually
nice
score
statistics
client
ok
returns
capital
follow
sample
investment
sent
shown
saturday
christmas
england
culture
band
flash
ms
lead
george
choice
went
starting
registration
fri
thursday
courses
consumer
hi
airport
foreign
artist
outside
furniture
levels
channel
letter
mode
phones
ideas
wednesday
structure
fund
summer
allow
degree
contract
button
releases
wed
homes
super
male
matter
custom
virginia
almost
took
located
multiple
asian
distribution
editor
inn
industrial
cause
potential
song
cnet
ltd
los
hp
focus
late
fall
featured
idea
rooms
female
responsible
inc
communications
win
associated
thomas
primary
cancer
numbers
reason
tool
browser
spring
foundation
answer
voice
eg
friendly
schedule
documents
communication
purpose
feature
bed
comes
police
everyone
independent
ip
approach
cameras
brown
physical
operating
hill
maps
medicine
deal
hold
ratings
chicago
forms
glass
happy
tue
smith
wanted
developed
thank
safe
unique
survey
prior
telephone
sport
ready
feed
animal
sources
mexico
population
pa
regular
secure
navigation
operations
therefore
ass
simply
evidence
station
christian
round
paypal
favorite
understand
option
master
valley
recently
probably
thu
rentals
sea
built
publications
blood
cut
worldwide
improve
connection
publisher
hall
larger
anti
networks
earth
parents
nokia
impact
transfer
introduction
kitchen
strong
tel
carolina
wedding
properties
hospital
ground
overview
ship
accommodation
owners
disease
tx
excellent
paid
italy
perfect
hair
opportunity
kit
classic
basis
command
cities
william
express
anal
award
distance
tree
peter
assessment
ensure
thus
wall
ie
involved
el
extra
especially
interface
pussy
partners
budget
rated
guides
success
maximum
ma
operation
existing
quite
selected
boy
amazon
patients
restaurants
beautiful
warning
wine
locations
horse
vote
forward
flowers
stars
significant
lists
technologies
owner
retail
animals
useful
directly
manufacturer
ways
est
son
providing
rule
mac
housing
takes
iii
gmt
bring
catalog
searches
max
trying
mother
authority
considered
told
xml
traffic
programme
joined
input
strategy
feet
agent
valid
bin
modern
senior
ireland
sexy
teaching
door
grand
testing
trial
charge
units
instead
canadian
cool
normal
wrote
enterprise
ships
entire
educational
md
leading
metal
positive
fl
fitness
chinese
opinion
mb
asia
football
abstract
uses
output
funds
mr
greater
likely
develop
employees
artists
alternative
processing
responsibility
resolution
java
guest
seems
publication
pass
relations
trust
van
contains
session
multi
photography
republic
fees
components
vacation
century
academic
assistance
completed
skin
graphics
indian
prev
ads
mary
il
expected
ring
grade
dating
pacific
mountain
organizations
pop
filter
mailing
vehicle
longer
consider
int
northern
behind
panel
floor
german
buying
match
proposed
default
require
iraq
boys
outdoor
deep
morning
otherwise
allows
rest
protein
plant
reported
hit
transportation
mm
pool
mini
politics
partner
disclaimer
authors
boards
faculty
parties
fish
membership
mission
eye
string
sense
modified
pack
released
stage
internal
goods
recommended
born
unless
richard
detailed
japanese
race
approved
background
target
except
character
usb
maintenance
ability
maybe
functions
ed
moving
brands
places
php
pretty
trademarks
phentermine
spain
southern
yourself
etc
winter
rape
battery
youth
pressure
submitted
boston
incest
debt
keywords
medium
television
interested
core
break
purposes
throughout
sets
dance
wood
msn
itself
defined
papers
playing
awards
fee
studio
reader
virtual
device
established
answers
rent
las
remote
dark
programming
external
apple
le
regarding
instructions
min
offered
theory
enjoy
remove
aid
surface
minimum
visual
host
variety
teachers
isbn
martin
manual
block
subjects
agents
increased
repair
fair
civil
steel
understanding
songs
fixed
wrong
beginning
hands
associates
finally
az
updates
desktop
classes
paris
ohio
gets
sector
capacity
requires
jersey
un
fat
fully
father
electric
saw
instruments
quotes
officer
driver
businesses
dead
respect
unknown
specified
restaurant
mike
trip
pst
worth
mi
procedures
poor
teacher
xxx
eyes
relationship
workers
farm
fucking
georgia
peace
traditional
campus
tom
showing
creative
coast
benefit
progress
funding
devices
lord
grant
sub
agree
fiction
hear
sometimes
watches
careers
beyond
goes
families
led
museum
themselves
fan
transport
interesting
blogs
wife
evaluation
accepted
former
implementation
ten
hits
zone
complex
th
cat
galleries
references
die
presented
jack
flat
flow
agencies
literature
respective
parent
spanish
michigan
columbia
setting
dr
scale
stand
economy
highest
helpful
monthly
critical
frame
musical
definition
secretary
angeles
networking
path
australian
employee
chief
gives
kb
bottom
magazines
packages
detail
francisco
laws
changed
pet
heard
begin
individuals
colorado
royal
clean
switch
russian
largest
african
guy
titles
relevant
guidelines
justice
connect
bible
dev
cup
basket
applied
weekly
vol
installation
described
demand
pp
suite
vegas
na
square
chris
attention
advance
skip
diet
army
auction
gear
lee
os
difference
allowed
correct
charles
nation
selling
lots
piece
sheet
firm
seven
older
illinois
regulations
elements
species
jump
cells
module
resort
facility
random
pricing
dvds
certificate
minister
motion
looks
fashion
directions
visitors
documentation
monitor
trading
forest
calls
whose
coverage
couple
giving
chance
vision
ball
ending
clients
actions
listen
discuss
accept
automotive
naked
goal
successful
sold
wind
communities
clinical
situation
sciences
markets
lowest
highly
publishing
appear
emergency
developing
lives
currency
leather
determine
milf
temperature
palm
announcements
patient
actual
historical
stone
bob
commerce
ringtones
perhaps
persons
difficult
scientific
satellite
fit
tests
village
accounts
amateur
ex
met
pain
xbox
particularly
factors
coffee
www
settings
cum
buyer
cultural
steve
easily
oral
ford
poster
edge
functional
root
au
fi
closed
holidays
ice
pink
zealand
balance
monitoring
graduate
replies
shot
nc
architecture
initial
label
thinking
scott
llc
sec
recommend
canon
hardcore
league
waste
minute
bus
provider
optional
dictionary
cold
accounting
manufacturing
sections
chair
fishing
effort
phase
fields
bag
fantasy
po
letters
motor
va
professor
context
install
shirt
apparel
generally
continued
foot
mass
crime
count
breast
techniques
ibm
rd
johnson
sc
quickly
dollars
websites
religion
claim
driving
permission
surgery
patch
heat
wild
measures
generation
kansas
miss
chemical
doctor
task
reduce
brought
himself
nor
component
enable
exercise
bug
santa
mid
guarantee
leader
diamond
israel
se
processes
soft
servers
alone
meetings
seconds
jones
arizona
keyword
interests
flight
congress
fuel
username
walk
fuck
produced
italian
paperback
classifieds
wait
supported
pocket
saint
rose
freedom
argument
competition
creating
jim
drugs
joint
premium
providers
fresh
characters
attorney
upgrade
di
factor
growing
thousands
km
stream
apartments
pick
hearing
eastern
auctions
therapy
entries
dates
generated
signed
upper
administrative
serious
prime
samsung
limit
began
louis
steps
errors
shops
bondage
del
efforts
informed
ga
ac
thoughts
creek
ft
worked
quantity
urban
practices
sorted
reporting
essential
myself
tours
platform
load
affiliate
labor
immediately
admin
nursing
defense
machines
designated
tags
heavy
covered
recovery
joe
guys
integrated
configuration
cock
merchant
comprehensive
expert
universal
protect
drop
solid
cds
presentation
languages
became
orange
compliance
vehicles
prevent
theme
rich
im
campaign
marine
improvement
vs
guitar
finding
pennsylvania
examples
ipod
saying
spirit
ar
claims
porno
challenge
motorola
acceptance
strategies
mo
seem
affairs
touch
intended
towards
sa
goals
hire
election
suggest
branch
charges
serve
affiliates
reasons
magic
mount
smart
talking
gave
ones
latin
multimedia
xp
tits
avoid
certified
manage
corner
rank
computing
oregon
element
birth
virus
abuse
interactive
requests
separate
quarter
procedure
leadership
tables
define
racing
religious
facts
breakfast
kong
column
plants
faith
chain
developer
identify
avenue
missing
died
approximately
domestic
sitemap
recommendations
moved
houston
reach
comparison
mental
viewed
moment
extended
sequence
inch
attack
sorry
centers
opening
damage
lab
reserve
recipes
cvs
gamma
plastic
produce
snow
placed
truth
counter
failure
follows
eu
weekend
dollar
camp
ontario
automatically
des
minnesota
films
bridge
native
fill
williams
movement
printing
baseball
owned
approval
draft
chart
played
contacts
cc
jesus
readers
clubs
lcd
wa
jackson
equal
adventure
matching
offering
shirts
profit
leaders
posters
institutions
assistant
variable
ave
dj
advertisement
expect
parking
headlines
yesterday
compared
determined
wholesale
workshop
russia
gone
codes
kinds
extension
seattle
statements
golden
completely
teams
fort
cm
wi
lighting
senate
forces
funny
brother
gene
turned
portable
tried
electrical
applicable
disc
returned
pattern
ct
hentai
boat
named
theatre
laser
earlier
manufacturers
sponsor
classical
icon
warranty
dedicated
indiana
direction
harry
basketball
objects
ends
delete
evening
assembly
nuclear
taxes
mouse
signal
criminal
issued
brain
sexual
wisconsin
powerful
dream
obtained
false
da
cast
flower
felt
personnel
passed
supplied
identified
falls
pic
soul
aids
opinions
promote
stated
stats
hawaii
professionals
appears
carry
flag
decided
nj
covers
hr
em
advantage
hello
designs
maintain
tourism
priority
newsletters
adults
clips
savings
iv
graphic
atom
payments
rw
estimated
binding
brief
ended
winning
eight
anonymous
iron
straight
script
served
wants
miscellaneous
prepared
void
dining
alert
integration
atlanta
dakota
tag
interview
mix
framework
disk
installed
queen
vhs
credits
clearly
fix
handle
sweet
desk
criteria
pubmed
dave
massachusetts
diego
hong
vice
associate
ne
truck
behavior
enlarge
ray
frequently
revenue
measure
changing
votes
du
duty
looked
discussions
bear
gain
festival
laboratory
ocean
flights
experts
signs
lack
depth
iowa
whatever
logged
laptop
vintage
train
exactly
dry
explore
maryland
spa
concept
nearly
eligible
checkout
reality
forgot
handling
origin
knew
gaming
feeds
billion
destination
scotland
faster
intelligence
dallas
bought
con
ups
nations
route
followed
specifications
broken
tripadvisor
frank
alaska
zoom
blow
battle
residential
anime
speak
decisions
industries
protocol
query
clip
partnership
editorial
nt
expression
es
equity
provisions
speech
wire
principles
suggestions
rural
shared
sounds
replacement
tape
strategic
judge
spam
economics
acid
bytes
cent
forced
compatible
fight
apartment
height
null
zero
speaker
filed
gb
netherlands
obtain
bc
consulting
recreation
offices
designer
remain
managed
pr
failed
marriage
roll
korea
banks
fr
participants
secret
bath
aa
kelly
leads
negative
austin
favorites
toronto
theater
springs
missouri
andrew
var
perform
healthy
translation
estimates
font
assets
injury
mt
joseph
ministry
drivers
lawyer
figures
married
protected
proposal
sharing
philadelphia
portal
waiting
birthday
beta
fail
gratis
banking
officials
brian
toward
won
slightly
assist
conduct
contained
lingerie
shemale
legislation
calling
parameters
jazz
serving
bags
profiles
miami
comics
matters
houses
doc
postal
relationships
tennessee
wear
controls
breaking
combined
ultimate
wales
representative
frequency
introduced
minor
finish
departments
residents
noted
displayed
mom
reduced
physics
rare
spent
performed
extreme
samples
davis
daniel
bars
reviewed
row
oz
forecast
removed
helps
singles
administrator
cycle
amounts
contain
accuracy
dual
rise
usd
sleep
mg
bird
pharmacy
brazil
creation
static
scene
hunter
addresses
lady
crystal
famous
writer
chairman
violence
fans
oklahoma
speakers
drink
academy
dynamic
gender
eat
permanent
agriculture
dell
cleaning
constitutes
portfolio
practical
delivered
collectibles
infrastructure
exclusive
seat
concerns
colour
vendor
originally
intel
utilities
philosophy
regulation
officers
reduction
aim
bids
referred
supports
nutrition
recording
regions
junior
toll
les
cape
ann
rings
meaning
tip
secondary
wonderful
mine
ladies
henry
ticket
announced
guess
agreed
prevention
whom
ski
soccer
math
import
posting
presence
instant
mentioned
automatic
healthcare
viewing
maintained
ch
increasing
majority
connected
christ
dan
dogs
sd
directors
aspects
austria
ahead
moon
participation
scheme
utility
preview
fly
manner
matrix
containing
combination
devel
amendment
despite
strength
guaranteed
turkey
libraries
proper
distributed
degrees
singapore
enterprises
delta
fear
seeking
inches
phoenix
rs
convention
shares
principal
daughter
standing
voyeur
comfort
colors
wars
cisco
ordering
kept
alpha
appeal
cruise
bonus
certification
previously
hey
bookmark
buildings
specials
beat
disney
household
batteries
adobe
smoking
bbc
becomes
drives
arms
alabama
tea
improved
trees
avg
achieve
positions
dress
subscription
dealer
contemporary
sky
utah
nearby
rom
carried
happen
exposure
panasonic
hide
permalink
signature
gambling
refer
miller
provision
outdoors
clothes
caused
luxury
babes
frames
viagra
certainly
indeed
newspaper
toy
circuit
layer
printed
slow
removal
easier
src
liability
trademark
hip
printers
faqs
nine
adding
kentucky
mostly
eric
spot
taylor
trackback
prints
spend
factory
interior
revised
grow
americans
optical
promotion
relative
amazing
clock
dot
hiv
identity
suites
conversion
feeling
hidden
reasonable
victoria
serial
relief
revision
broadband
influence
ratio
pda
importance
rain
onto
dsl
planet
webmaster
copies
recipe
zum
permit
seeing
proof
dna
diff
tennis
bass
prescription
bedroom
empty
instance
hole
pets
ride
licensed
orlando
specifically
tim
bureau
maine
sql
represent
conservation
pair
ideal
specs
recorded
don
pieces
finished
parks
dinner
lawyers
sydney
stress
cream
ss
runs
trends
yeah
discover
sexo
ap
patterns
boxes
louisiana
hills
javascript
fourth
nm
advisor
mn
marketplace
nd
evil
aware
wilson
shape
evolution
irish
certificates
objectives
stations
suggested
gps
op
remains
acc
greatest
firms
concerned
euro
operator
structures
generic
encyclopedia
usage
cap
ink
charts
continuing
mixed
census
interracial
peak
tn
competitive
exist
wheel
transit
dick
suppliers
salt
compact
poetry
lights
tracking
angel
bell
keeping
preparation
attempt
receiving
matches
accordance
width
noise
engines
forget
array
discussed
accurate
stephen
elizabeth
climate
reservations
pin
playstation
alcohol
greek
instruction
managing
annotation
sister
raw
differences
walking
explain
smaller
newest
establish
gnu
happened
expressed
jeff
extent
sharp
lesbians
ben
lane
paragraph
kill
mathematics
aol
compensation
ce
export
managers
aircraft
modules
sweden
conflict
conducted
versions
employer
occur
percentage
knows
mississippi
describe
concern
backup
requested
citizens
connecticut
heritage
personals
immediate
holding
trouble
spread
coach
kevin
agricultural
expand
supporting
audience
assigned
jordan
collections
ages
participate
plug
specialist
cook
affect
virgin
experienced
investigation
raised
hat
institution
directed
dealers
searching
sporting
helping
perl
affected
lib
bike
totally
plate
expenses
indicate
blonde
ab
proceedings
favourite
transmission
anderson
utc
characteristics
der
lose
organic
seek
experiences
albums
cheats
extremely
verzeichnis
contracts
guests
hosted
diseases
concerning
developers
equivalent
chemistry
tony
neighborhood
nevada
kits
thailand
variables
agenda
anyway
continues
tracks
advisory
cam
curriculum
logic
template
prince
circle
soil
grants
anywhere
psychology
responses
atlantic
wet
circumstances
edward
investor
identification
ram
leaving
wildlife
appliances
matt
elementary
cooking
speaking
sponsors
fox
unlimited
respond
sizes
plain
exit
entered
iran
arm
keys
launch
wave
checking
costa
belgium
printable
holy
acts
guidance
mesh
trail
enforcement
symbol
crafts
highway
buddy
hardcover
observed
dean
setup
poll
booking
glossary
fiscal
celebrity
styles
denver
unix
filled
bond
channels
ericsson
appendix
notify
blues
chocolate
pub
portion
scope
hampshire
supplier
cables
cotton
bluetooth
controlled
requirement
authorities
biology
dental
killed
border
ancient
debate
representatives
starts
pregnancy
causes
arkansas
biography
leisure
attractions
learned
transactions
notebook
explorer
historic
attached
opened
tm
husband
disabled
authorized
crazy
upcoming
britain
concert
retirement
scores
financing
efficiency
sp
comedy
adopted
efficient
weblog
linear
commitment
specialty
bears
jean
hop
carrier
edited
constant
visa
mouth
jewish
meter
linked
portland
interviews
concepts
nh
gun
reflect
pure
deliver
wonder
hell
lessons
fruit
begins
qualified
reform
lens
alerts
treated
discovery
draw
mysql
classified
relating
assume
confidence
alliance
fm
confirm
warm
neither
lewis
howard
offline
leaves
engineer
lifestyle
consistent
replace
clearance
connections
inventory
converter
suck
organisation
babe
checks
reached
becoming
blowjob
safari
objective
indicated
sugar
crew
legs
sam
stick
securities
allen
pdt
relation
enabled
genre
slide
montana
volunteer
tested
rear
democratic
enhance
switzerland
exact
bound
parameter
adapter
processor
node
formal
dimensions
contribute
lock
hockey
storm
micro
colleges
laptops
mile
showed
challenges
editors
mens
threads
bowl
supreme
brothers
recognition
presents
ref
tank
submission
dolls
estimate
encourage
navy
kid
regulatory
inspection
consumers
cancel
limits
territory
transaction
manchester
weapons
paint
delay
pilot
outlet
contributions
continuous
db
czech
resulting
cambridge
initiative
novel
pan
execution
disability
increases
ultra
winner
idaho
contractor
ph
episode
examination
potter
dish
plays
bulletin
ia
pt
indicates
modify
oxford
adam
truly
epinions
painting
committed
extensive
affordable
universe
candidate
databases
patent
slot
psp
outstanding
ha
eating
perspective
planned
watching
lodge
messenger
mirror
tournament
consideration
ds
discounts
sterling
sessions
kernel
boobs
stocks
buyers
journals
gray
catalogue
ea
jennifer
antonio
charged
broad
taiwan
und
chosen
demo
greece
lg
swiss
sarah
clark
labour
hate
terminal
publishers
nights
behalf
caribbean
liquid
rice
nebraska
loop
salary
reservation
foods
gourmet
guard
properly
orleans
saving
nfl
remaining
empire
resume
twenty
newly
raise
prepare
avatar
gary
depending
illegal
expansion
vary
hundreds
rome
arab
lincoln
helped
premier
tomorrow
purchased
milk
decide
consent
drama
visiting
performing
downtown
keyboard
contest
collected
nw
bands
boot
suitable
ff
absolutely
millions
lunch
dildo
audit
push
chamber
guinea
findings
muscle
featuring
iso
implement
clicking
scheduled
polls
typical
tower
yours
sum
misc
calculator
significantly
chicken
temporary
attend
shower
alan
sending
jason
tonight
dear
sufficient
holdem
shell
province
catholic
oak
vat
awareness
vancouver
governor
beer
seemed
contribution
measurement
swimming
spyware
formula
constitution
packaging
solar
jose
catch
jane
pakistan
ps
reliable
consultation
northwest
sir
doubt
earn
finder
unable
periods
classroom
tasks
democracy
attacks
kim
wallpaper
merchandise
const
resistance
doors
symptoms
resorts
biggest
memorial
visitor
twin
forth
insert
baltimore
gateway
ky
dont
alumni
drawing
candidates
charlotte
ordered
biological
fighting
transition
happens
preferences
spy
romance
instrument
bruce
split
themes
powers
heaven
br
bits
pregnant
twice
classification
focused
egypt
physician
hollywood
bargain
wikipedia
cellular
norway
vermont
asking
blocks
normally
lo
spiritual
hunting
diabetes
suit
ml
shift
chip
res
sit
bodies
photographs
cutting
wow
simon
writers
marks
flexible
loved
favourites
mapping
numerous
relatively
birds
satisfaction
represents
char
indexed
pittsburgh
superior
preferred
saved
paying
cartoon
shots
intellectual
moore
granted
choices
carbon
spending
comfortable
magnetic
interaction
listening
effectively
registry
crisis
outlook
massive
denmark
employed
bright
treat
header
cs
poverty
formed
piano
echo
que
grid
sheets
patrick
experimental
puerto
revolution
consolidation
displays
plasma
allowing
earnings
voip
mystery
landscape
dependent
mechanical
journey
delaware
bidding
consultants
risks
banner
applicant
charter
fig
barbara
cooperation
counties
acquisition
ports
implemented
sf
directories
recognized
dreams
blogger
notification
kg
licensing
stands
teach
occurred
textbooks
rapid
pull
hairy
diversity
cleveland
ut
reverse
deposit
seminar
investments
latina
nasa
wheels
sexcam
specify
accessibility
dutch
sensitive
templates
formats
tab
depends
boots
holds
router
concrete
si
editing
poland
folder
womens
css
completion
upload
pulse
universities
technique
contractors
milfhunter
voting
courts
notices
subscriptions
calculate
mc
detroit
alexander
broadcast
converted
metro
toshiba
anniversary
improvements
strip
specification
pearl
accident
nick
accessible
accessory
resident
plot
qty
possibly
airline
typically
representation
regard
pump
exists
arrangements
smooth
conferences
uniprotkb
beastiality
strike
consumption
birmingham
flashing
lp
narrow
afternoon
threat
surveys
sitting
putting
consultant
controller
ownership
committees
penis
legislative
researchers
vietnam
trailer
anne
castle
gardens
missed
malaysia
unsubscribe
antique
labels
willing
bio
molecular
upskirt
acting
heads
stored
exam
logos
residence
attorneys
milfs
antiques
density
hundred
ryan
operators
strange
sustainable
philippines
statistical
beds
breasts
mention
innovation
pcs
employers
grey
parallel
honda
amended
operate
bills
bold
bathroom
stable
opera
definitions
von
doctors
lesson
cinema
asset
ag
scan
elections
drinking
blowjobs
reaction
blank
enhanced
entitled
severe
generate
stainless
newspapers
hospitals
vi
deluxe
humor
aged
monitors
exception
lived
duration
bulk
successfully
indonesia
pursuant
sci
fabric
edt
visits
primarily
tight
domains
capabilities
pmid
contrast
recommendation
flying
recruitment
sin
berlin
cute
organized
ba
para
siemens
adoption
improving
cr
expensive
meant
capture
pounds
buffalo
organisations
plane
pg
explained
seed
programmes
desire
expertise
mechanism
camping
ee
jewellery
meets
welfare
peer
caught
eventually
marked
driven
measured
medline
bottle
agreements
considering
innovative
marshall
massage
rubber
conclusion
closing
tampa
thousand
meat
legend
grace
susan
ing
ks
adams
python
monster
alex
bang
villa
bone
columns
disorders
bugs
collaboration
hamilton
detection
ftp
cookies
inner
formation
tutorial
med
engineers
entity
cruises
gate
holder
proposals
moderator
sw
tutorials
settlement
portugal
lawrence
roman
duties
valuable
erotic
tone
collectables
ethics
forever
dragon
busy
captain
fantastic
imagine
brings
heating
leg
neck
hd
wing
governments
purchasing
scripts
abc
stereo
appointed
taste
dealing
commit
tiny
operational
rail
airlines
liberal
livecam
jay
trips
gap
sides
tube
turns
corresponding
descriptions
cache
belt
jacket
determination
animation
oracle
er
matthew
lease
productions
aviation
hobbies
proud
excess
disaster
console
commands
jr
telecommunications
instructor
giant
achieved
injuries
shipped
bestiality
seats
approaches
biz
alarm
voltage
anthony
nintendo
usual
loading
stamps
appeared
franklin
angle
rob
vinyl
highlights
mining
designers
melbourne
ongoing
worst
imaging
betting
scientists
liberty
wyoming
blackjack
argentina
era
convert
possibility
analyst
commissioner
dangerous
garage
exciting
reliability
thongs
gcc
unfortunately
respectively
volunteers
attachment
ringtone
finland
morgan
derived
pleasure
honor
asp
oriented
eagle
desktops
pants
columbus
nurse
prayer
appointment
workshops
hurricane
quiet
luck
postage
producer
represented
mortgages
dial
responsibilities
cheese
comic
carefully
jet
productivity
investors
crown
par
underground
diagnosis
maker
crack
principle
picks
vacations
gang
semester
calculated
cumshot
fetish
applies
casinos
appearance
smoke
apache
filters
incorporated
nv
craft
cake
notebooks
apart
fellow
blind
lounge
mad
algorithm
semi
coins
andy
gross
strongly
cafe
valentine
hilton
ken
proteins
horror
su
exp
familiar
capable
douglas
debian
till
involving
pen
investing
christopher
admission
epson
shoe
elected
carrying
victory
sand
madison
terrorism
joy
editions
cpu
mainly
ethnic
ran
parliament
actor
finds
seal
situations
fifth
allocated
citizen
vertical
corrections
structural
municipal
describes
prize
sr
occurs
jon
absolute
disabilities
consists
anytime
substance
prohibited
addressed
lies
pipe
soldiers
nr
guardian
lecture
simulation
layout
initiatives
ill
concentration
classics
lbs
lay
interpretation
horses
lol
dirty
deck
wayne
donate
taught
bankruptcy
mp
worker
optimization
alive
temple
substances
prove
discovered
wings
breaks
genetic
restrictions
participating
waters
promise
thin
exhibition
prefer
ridge
cabinet
modem
harris
mph
bringing
sick
dose
evaluate
tiffany
tropical
collect
bet
composition
toyota
streets
nationwide
vector
definitely
shaved
turning
buffer
purple
existence
commentary
larry
limousines
developments
def
immigration
destinations
lets
mutual
pipeline
necessarily
syntax
li
attribute
prison
skill
chairs
nl
everyday
apparently
surrounding
mountains
moves
popularity
inquiry
ethernet
checked
exhibit
throw
trend
sierra
visible
cats
desert
postposted
ya
oldest
rhode
nba
busty
coordinator
obviously
mercury
steven
handbook
greg
navigate
worse
summit
victims
epa
spaces
fundamental
burning
escape
coupons
somewhat
receiver
substantial
tr
progressive
cialis
bb
boats
glance
scottish
championship
arcade
richmond
sacramento
impossible
ron
russell
tells
obvious
fiber
depression
graph
covering
platinum
judgment
bedrooms
talks
filing
foster
modeling
passing
awarded
testimonials
trials
tissue
nz
memorabilia
clinton
masters
bonds
cartridge
alberta
explanation
folk
org
commons
cincinnati
subsection
fraud
electricity
permitted
spectrum
arrival
okay
pottery
emphasis
roger
aspect
workplace
awesome
mexican
confirmed
counts
priced
wallpapers
hist
crash
lift
desired
inter
closer
assumes
heights
shadow
riding
infection
firefox
lisa
expense
grove
eligibility
venture
clinic
korean
healing
princess
mall
entering
packet
spray
studios
involvement
dad
buttons
placement
observations
vbulletin
funded
thompson
winners
extend
roads
subsequent
pat
dublin
rolling
fell
motorcycle
yard
disclosure
establishment
memories
nelson
te
arrived
creates
faces
tourist
cocks
av
mayor
murder
sean
adequate
senator
yield
presentations
grades
cartoons
pour
digest
reg
lodging
tion
dust
hence
wiki
entirely
replaced
radar
rescue
undergraduate
losses
combat
reducing
stopped
occupation
lakes
butt
donations
associations
citysearch
closely
radiation
diary
seriously
kings
shooting
kent
adds
nsw
ear
flags
pci
baker
launched
elsewhere
pollution
conservative
guestbook
shock
effectiveness
walls
abroad
ebony
tie
ward
drawn
arthur
ian
visited
roof
walker
demonstrate
atmosphere
suggests
kiss
beast
ra
operated
experiment
targets
overseas
purchases
dodge
counsel
federation
pizza
invited
yards
assignment
chemicals
gordon
mod
farmers
rc
queries
bmw
rush
ukraine
absence
nearest
cluster
vendors
mpeg
whereas
yoga
serves
woods
surprise
lamp
rico
partial
shoppers
phil
everybody
couples
nashville
ranking
jokes
cst
http
ceo
simpson
twiki
sublime
counseling
palace
acceptable
satisfied
glad
wins
measurements
verify
globe
trusted
copper
milwaukee
rack
medication
warehouse
shareware
ec
rep
dicke
kerry
receipt
supposed
ordinary
nobody
ghost
violation
configure
stability
mit
applying
southwest
boss
pride
institutional
expectations
independence
knowing
reporter
metabolism
keith
champion
cloudy
linda
ross
personally
chile
anna
plenty
solo
sentence
throat
ignore
maria
uniform
excellence
wealth
tall
rm
somewhere
vacuum
dancing
attributes
recognize
brass
writes
plaza
pdas
outcomes
survival
quest
publish
sri
screening
toe
thumbnail
trans
jonathan
whenever
nova
lifetime
api
pioneer
booty
forgotten
acrobat
plates
acres
venue
athletic
thermal
essays
behaviour
vital
telling
fairly
coastal
config
cf
charity
intelligent
edinburgh
vt
excel
modes
obligation
campbell
wake
stupid
harbor
hungary
traveler
urw
segment
realize
regardless
lan
enemy
puzzle
rising
aluminum
wells
wishlist
opens
insight
sms
shit
restricted
republican
secrets
lucky
latter
merchants
thick
trailers
repeat
syndrome
philips
attendance
penalty
drum
glasses
enables
nec
iraqi
builder
vista
jessica
chips
terry
flood
foto
ease
arguments
amsterdam
orgy
arena
adventures
pupils
stewart
announcement
tabs
outcome
xx
appreciate
expanded
casual
grown
polish
lovely
extras
gm
centres
jerry
clause
smile
lands
ri
troops
indoor
bulgaria
armed
broker
charger
regularly
believed
pine
cooling
tend
gulf
rt
rick
trucks
cp
mechanisms
divorce
laura
shopper
tokyo
partly
nikon
customize
tradition
candy
pills
tiger
donald
folks
sensor
exposed
telecom
hunt
angels
deputy
indicators
sealed
thai
emissions
physicians
loaded
fred
complaint
scenes
experiments
balls
afghanistan
dd
boost
spanking
scholarship
governance
mill
founded
supplements
chronic
icons
tranny
moral
den
catering
aud
finger
keeps
pound
locate
camcorder
pl
trained
burn
implementing
roses
labs
ourselves
bread
tobacco
wooden
motors
tough
roberts
incident
gonna
dynamics
lie
crm
rf
conversation
decrease
cumshots
chest
pension
billy
revenues
emerging
worship
bukkake
capability
ak
fe
craig
herself
producing
churches
precision
damages
reserves
contributed
solve
shorts
reproduction
minority
td
diverse
amp
ingredients
sb
ah
johnny
sole
franchise
recorder
complaints
facing
sm
nancy
promotions
tones
passion
rehabilitation
maintaining
sight
laid
clay
defence
patches
weak
refund
usc
towns
environments
trembl
divided
blvd
reception
amd
wise
emails
cyprus
wv
odds
correctly
insider
seminars
consequences
makers
hearts
geography
appearing
integrity
worry
ns
discrimination
eve
carter
legacy
marc
pleased
danger
vitamin
widely
processed
phrase
genuine
raising
implications
functionality
paradise
hybrid
reads
roles
intermediate
emotional
sons
leaf
pad
glory
platforms
ja
bigger
billing
diesel
versus
combine
overnight
geographic
exceed
bs
rod
saudi
fault
cuba
hrs
preliminary
districts
introduce
silk
promotional
kate
chevrolet
babies
bi
karen
compiled
romantic
revealed
specialists
generator
albert
examine
jimmy
graham
suspension
bristol
margaret
compaq
sad
correction
wolf
slowly
authentication
communicate
rugby
supplement
showtimes
cal
portions
infant
promoting
sectors
samuel
fluid
grounds
fits
kick
regards
meal
ta
hurt
machinery
bandwidth
unlike
equation
baskets
probability
pot
dimension
wright
img
barry
proven
schedules
admissions
cached
warren
slip
studied
reviewer
involves
quarterly
rpm
profits
devil
grass
comply
marie
florist
illustrated
cherry
continental
alternate
deutsch
achievement
limitations
kenya
webcam
cuts
funeral
nutten
earrings
enjoyed
automated
chapters
pee
charlie
quebec
nipples
passenger
convenient
dennis
mars
francis
tvs
sized
manga
noticed
socket
silent
literary
egg
mhz
signals
caps
orientation
pill
theft
childhood
swing
symbols
lat
meta
humans
analog
facial
choosing
talent
dated
flexibility
seeker
wisdom
shoot
boundary
mint
packard
offset
payday
philip
elite
gi
spin
holders
believes
swedish
poems
deadline
jurisdiction
robot
displaying
witness
collins
equipped
stages
encouraged
sur
winds
powder
broadway
acquired
assess
wash
cartridges
stones
entrance
gnome
roots
declaration
losing
attempts
gadgets
noble
glasgow
automation
impacts
rev
gospel
advantages
shore
loves
induced
ll
knight
preparing
loose
aims
recipient
linking
extensions
appeals
cl
earned
illness
islamic
athletics
southeast
ieee
ho
alternatives
pending
parker
determining
lebanon
corp
personalized
kennedy
gt
sh
conditioning
teenage
soap
ae
triple
cooper
nyc
vincent
jam
secured
unusual
answered
partnerships
destruction
slots
increasingly
migration
disorder
routine
toolbar
basically
rocks
conventional
titans
applicants
wearing
axis
sought
genes
mounted
habitat
firewall
median
guns
scanner
herein
occupational
animated
horny
judicial
rio
hs
adjustment
hero
integer
treatments
bachelor
attitude
camcorders
engaged
falling
basics
montreal
carpet
rv
struct
lenses
binary
genetics
attended
difficulty
punk
collective
coalition
pi
dropped
enrollment
duke
walter
ai
pace
besides
wage
producers
ot
collector
arc
hosts
interfaces
advertisers
moments
atlas
strings
dawn
representing
observation
feels
torture
carl
deleted
coat
mitchell
mrs
rica
restoration
convenience
returning
ralph
opposition
container
yr
defendant
warner
confirmation
app
embedded
inkjet
supervisor
wizard
corps
actors
liver
peripherals
liable
brochure
morris
bestsellers
petition
eminem
recall
antenna
picked
assumed
departure
minneapolis
belief
killing
bikini
memphis
shoulder
decor
lookup
texts
harvard
brokers
roy
ion
diameter
ottawa
doll
ic
podcast
tit
seasons
peru
interactions
refine
bidder
singer
evans
herald
literacy
fails
aging
nike
intervention
pissing
fed
plugin
attraction
diving
invite
modification
alice
latinas
suppose
customized
reed
involve
moderate
terror
younger
thirty
mice
opposite
understood
rapidly
dealtime
ban
temp
intro
mercedes
zus
assurance
fisting
clerk
happening
vast
mills
outline
amendments
tramadol
holland
receives
jeans
metropolitan
compilation
verification
fonts
ent
odd
wrap
refers
mood
favor
veterans
quiz
mx
sigma
gr
attractive
xhtml
occasion
recordings
jefferson
victim
demands
sleeping
careful
ext
beam
gardening
obligations
arrive
orchestra
sunset
tracked
moreover
minimal
polyphonic
lottery
tops
framed
aside
outsourcing
licence
adjustable
allocation
michelle
essay
discipline
amy
ts
demonstrated
dialogue
identifying
alphabetical
camps
declared
dispatched
aaron
handheld
trace
disposal
shut
florists
packs
ge
installing
switches
romania
voluntary
ncaa
thou
consult
phd
greatly
blogging
mask
cycling
midnight
ng
commonly
pe
photographer
inform
turkish
coal
cry
messaging
pentium
quantum
murray
intent
tt
zoo
largely
pleasant
announce
constructed
additions
requiring
spoke
aka
arrow
engagement
sampling
rough
weird
tee
refinance
lion
inspired
holes
weddings
blade
suddenly
oxygen
cookie
meals
canyon
goto
meters
merely
calendars
arrangement
conclusions
passes
bibliography
pointer
compatibility
stretch
durham
furthermore
permits
cooperative
muslim
xl
neil
sleeve
netscape
cleaner
cricket
beef
feeding
stroke
township
rankings
measuring
cad
hats
robin
robinson
jacksonville
strap
headquarters
sharon
crowd
tcp
transfers
surf
olympic
transformation
remained
attachments
dv
dir
entities
customs
administrators
personality
rainbow
hook
roulette
decline
gloves
israeli
medicare
cord
skiing
cloud
facilitate
subscriber
valve
val
hewlett
explains
proceed
flickr
feelings
knife
jamaica
priorities
shelf
bookstore
timing
liked
parenting
adopt
denied
fotos
incredible
britney
freeware
fucked
donation
outer
crop
deaths
rivers
commonwealth
pharmaceutical
manhattan
tales
katrina
workforce
islam
nodes
tu
fy
thumbs
seeds
cited
lite
ghz
hub
targeted
organizational
skype
realized
twelve
founder
decade
gamecube
rr
dispute
portuguese
tired
titten
adverse
everywhere
excerpt
eng
steam
discharge
ef
drinks
ace
voices
acute
halloween
climbing
stood
sing
tons
perfume
carol
honest
albany
hazardous
restore
stack
methodology
somebody
sue
ep
housewares
reputation
resistant
democrats
recycling
hang
gbp
curve
creator
amber
qualifications
museums
coding
slideshow
tracker
variation
passage
transferred
trunk
hiking
lb
damn
pierre
jelsoft
headset
photograph
oakland
colombia
waves
camel
distributor
lamps
underlying
hood
wrestling
suicide
archived
photoshop
jp
chi
bt
arabia
gathering
projection
juice
chase
mathematical
logical
sauce
fame
extract
specialized
diagnostic
panama
indianapolis
af
payable
corporations
courtesy
criticism
automobile
confidential
rfc
statutory
accommodations
athens
northeast
downloaded
judges
sl
seo
retired
isp
remarks
detected
decades
paintings
walked
arising
nissan
bracelet
ins
eggs
juvenile
injection
yorkshire
populations
protective
afraid
acoustic
railway
cassette
initially
indicator
pointed
hb
jpg
causing
mistake
norton
locked
eliminate
tc
fusion
mineral
sunglasses
ruby
steering
beads
fortune
preference
canvas
threshold
parish
claimed
screens
cemetery
planner
croatia
flows
stadium
venezuela
exploration
mins
fewer
sequences
coupon
nurses
ssl
stem
proxy
gangbang
astronomy
lanka
opt
edwards
drew
contests
flu
translate
announces
mlb
costume
tagged
berkeley
voted
killer
bikes
gates
adjusted
rap
tune
bishop
pulled
corn
gp
shaped
compression
seasonal
establishing
farmer
counters
puts
constitutional
grew
perfectly
tin
slave
instantly
cultures
norfolk
coaching
examined
trek
encoding
litigation
submissions
oem
heroes
painted
lycos
ir
zdnet
broadcasting
horizontal
artwork
cosmetic
resulted
portrait
terrorist
informational
ethical
carriers
ecommerce
mobility
floral
builders
ties
struggle
schemes
suffering
neutral
fisher
rat
spears
prospective
dildos
bedding
ultimately
joining
heading
equally
artificial
bearing
spectacular
coordination
connector
brad
combo
seniors
worlds
guilty
affiliated
activation
naturally
haven
tablet
jury
dos
tail
subscribers
charm
lawn
violent
mitsubishi
underwear
basin
soup
potentially
ranch
constraints
crossing
inclusive
dimensional
cottage
drunk
considerable
crimes
resolved
mozilla
byte
toner
nose
latex
branches
anymore
oclc
delhi
holdings
alien
locator
selecting
processors
pantyhose
plc
broke
nepal
zimbabwe
difficulties
juan
complexity
msg
constantly
browsing
resolve
barcelona
presidential
documentary
cod
territories
melissa
moscow
thesis
thru
jews
nylon
palestinian
discs
rocky
bargains
frequent
trim
nigeria
ceiling
pixels
ensuring
hispanic
cv
cb
legislature
hospitality
gen
anybody
procurement
diamonds
espn
fleet
untitled
bunch
totals
marriott
singing
theoretical
afford
exercises
starring
referral
nhl
surveillance
optimal
quit
distinct
protocols
lung
highlight
substitute
inclusion
hopefully
brilliant
turner
sucking
cents
reuters
ti
fc
gel
todd
spoken
omega
evaluated
stayed
civic
assignments
fw
manuals
doug
sees
termination
watched
saver
thereof
grill
households
gs
redeem
rogers
grain
aaa
authentic
regime
wanna
wishes
bull
montgomery
architectural
louisville
depend
differ
macintosh
movements
ranging
monica
repairs
breath
amenities
virtually
cole
mart
candle
hanging
colored
authorization
tale
verified
lynn
formerly
projector
bp
situated
comparative
std
seeks
herbal
loving
strictly
routing
docs
stanley
psychological
surprised
retailer
vitamins
elegant
gains
renewal
vid
genealogy
opposed
deemed
scoring
expenditure
panties
brooklyn
liverpool
sisters
critics
connectivity
spots
oo
algorithms
hacker
madrid
similarly
margin
coin
bbw
solely
fake
salon
collaborative
norman
fda
excluding
turbo
headed
voters
cure
madonna
commander
arch
ni
murphy
thinks
thats
suggestion
hdtv
soldier
phillips
asin
aimed
justin
bomb
harm
interval
mirrors
spotlight
tricks
reset
brush
investigate
thy
expansys
panels
repeated
assault
connecting
spare
logistics
deer
kodak
tongue
bowling
tri
danish
pal
monkey
proportion
filename
skirt
florence
invest
honey
um
analyses
drawings
significance
scenario
ye
fs
lovers
atomic
approx
symposium
arabic
gauge
essentials
junction
protecting
nn
faced
mat
rachel
solving
transmitted
weekends
screenshots
produces
oven
ted
intensive
chains
kingston
sixth
engage
deviant
noon
switching
quoted
adapters
correspondence
farms
imports
supervision
cheat
bronze
expenditures
sandy
separation
testimony
suspect
celebrities
macro
sender
mandatory
boundaries
crucial
syndication
gym
celebration
kde
adjacent
filtering
tuition
spouse
exotic
viewer
signup
threats
luxembourg
puzzles
reaching
vb
damaged
cams
receptor
piss
laugh
joel
surgical
destroy
citation
pitch
autos
yo
premises
perry
proved
offensive
imperial
dozen
benjamin
deployment
teeth
cloth
studying
colleagues
stamp
lotus
salmon
olympus
separated
proc
cargo
tan
directive
fx
salem
mate
dl
starter
upgrades
likes
butter
pepper
weapon
luggage
burden
chef
tapes
zones
races
isle
stylish
slim
maple
luke
grocery
offshore
governing
retailers
depot
kenneth
comp
alt
pie
blend
harrison
ls
julie
occasionally
cbs
attending
emission
pete
spec
finest
realty
janet
bow
penn
recruiting
apparent
instructional
phpbb
autumn
traveling
probe
midi
permissions
biotechnology
toilet
ranked
jackets
routes
packed
excited
outreach
helen
mounting
recover
tied
lopez
balanced
prescribed
catherine
timely
talked
upskirts
debug
delayed
chuck
reproduced
hon
dale
explicit
calculation
villas
ebook
consolidated
boob
exclude
peeing
occasions
brooks
equations
newton
oils
sept
exceptional
anxiety
bingo
whilst
spatial
respondents
unto
lt
ceramic
prompt
precious
minds
annually
considerations
scanners
atm
xanax
eq
pays
cox
fingers
sunny
ebooks
delivers
je
queensland
necklace
musicians
leeds
composite
unavailable
cedar
arranged
lang
theaters
advocacy
raleigh
stud
fold
essentially
designing
threaded
uv
qualify
fingering
blair
hopes
assessments
cms
mason
diagram
burns
pumps
slut
ejaculation
footwear
sg
vic
beijing
peoples
victor
mario
pos
attach
licenses
utils
removing
advised
brunswick
spider
phys
ranges
pairs
sensitivity
trails
preservation
hudson
isolated
calgary
interim
assisted
divine
streaming
approve
chose
compound
intensity
technological
syndicate
abortion
dialog
venues
blast
wellness
calcium
newport
antivirus
addressing
pole
discounted
indians
shield
harvest
membrane
prague
previews
bangladesh
constitute
locally
concluded
pickup
desperate
mothers
nascar
iceland
demonstration
governmental
manufactured
candles
graduation
mega
bend
sailing
variations
moms
sacred
addiction
morocco
chrome
tommy
springfield
refused
brake
exterior
greeting
ecology
oliver
congo
glen
botswana
nav
delays
synthesis
olive
undefined
unemployment
cyber
verizon
scored
enhancement
newcastle
clone
dicks
velocity
lambda
relay
composed
tears
performances
oasis
baseline
cab
angry
fa
societies
silicon
brazilian
identical
petroleum
compete
ist
norwegian
lover
belong
honolulu
beatles
lips
escort
retention
exchanges
pond
rolls
thomson
barnes
soundtrack
wondering
malta
daddy
lc
ferry
rabbit
profession
seating
dam
cnn
separately
physiology
lil
collecting
das
exports
omaha
tire
participant
scholarships
recreational
dominican
chad
electron
loads
friendship
heather
passport
motel
unions
treasury
warrant
sys
solaris
frozen
occupied
josh
royalty
scales
rally
observer
sunshine
strain
drag
ceremony
somehow
arrested
expanding
provincial
investigations
icq
ripe
yamaha
rely
medications
hebrew
gained
rochester
dying
laundry
stuck
solomon
placing
stops
homework
adjust
assessed
advertiser
enabling
encryption
filling
downloadable
sophisticated
imposed
silence
scsi
focuses
soviet
possession
cu
laboratories
treaty
vocal
trainer
organ
stronger
volumes
advances
vegetables
lemon
toxic
dns
thumbnails
darkness
pty
ws
nuts
nail
bizrate
vienna
implied
span
stanford
sox
stockings
joke
respondent
packing
statute
rejected
satisfy
destroyed
shelter
chapel
gamespot
manufacture
layers
wordpress
guided
vulnerability
accountability
celebrate
accredited
appliance
compressed
bahamas
powell
mixture
zoophilia
bench
univ
tub
rider
scheduling
radius
perspectives
mortality
logging
hampton
christians
borders
therapeutic
pads
butts
inns
bobby
impressive
sheep
accordingly
architect
railroad
lectures
challenging
wines
nursery
harder
cups
ash
microwave
cheapest
accidents
travesti
relocation
stuart
contributors
salvador
ali
salad
np
monroe
tender
violations
foam
temperatures
paste
clouds
competitions
discretion
tft
tanzania
preserve
jvc
poem
vibrator
unsigned
staying
cosmetics
easter
theories
repository
praise
jeremy
venice
jo
concentrations
vibrators
estonia
christianity
veteran
streams
landing
signing
executed
katie
negotiations
realistic
dt
cgi
showcase
integral
asks
relax
namibia
generating
christina
congressional
synopsis
hardly
prairie
reunion
composer
bean
sword
absent
photographic
sells
ecuador
hoping
accessed
spirits
modifications
coral
pixel
float
colin
bias
imported
paths
bubble
por
acquire
contrary
millennium
tribune
vessel
acids
focusing
viruses
cheaper
admitted
dairy
admit
mem
fancy
equality
samoa
gc
achieving
tap
stickers
fisheries
exceptions
reactions
leasing
lauren
beliefs
ci
macromedia
companion
squad
analyze
ashley
scroll
relate
divisions
swim
wages
additionally
suffer
forests
fellowship
nano
invalid
concerts
martial
males
victorian
retain
colours
execute
tunnel
genres
cambodia
patents
copyrights
yn
chaos
lithuania
mastercard
wheat
chronicles
obtaining
beaver
updating
distribute
readings
decorative
kijiji
confused
compiler
enlargement
eagles
bases
vii
accused
bee
campaigns
unity
loud
conjunction
bride
rats
defines
airports
instances
indigenous
begun
cfr
brunette
packets
anchor
socks
validation
parade
corruption
stat
trigger
incentives
cholesterol
gathered
essex
slovenia
notified
differential
beaches
folders
dramatic
surfaces
terrible
routers
cruz
pendant
dresses
baptist
scientist
starsmerchant
hiring
clocks
arthritis
bios
females
wallace
nevertheless
reflects
taxation
fever
pmc
cuisine
surely
practitioners
transcript
myspace
theorem
inflation
thee
nb
ruth
pray
stylus
compounds
pope
drums
contracting
topless
arnold
structured
reasonably
jeep
chicks
bare
hung
cattle
mba
radical
graduates
rover
recommends
controlling
treasure
reload
distributors
flame
levitra
tanks
assuming
monetary
elderly
pit
arlington
mono
particles
floating
extraordinary
tile
indicating
bolivia
spell
hottest
stevens
coordinate
kuwait
exclusively
emily
alleged
limitation
widescreen
compile
squirting
webster
struck
rx
illustration
plymouth
warnings
construct
apps
inquiries
bridal
annex
mag
gsm
inspiration
tribal
curious
affecting
freight
rebate
meetup
eclipse
sudan
ddr
downloading
rec
shuttle
aggregate
stunning
cycles
affects
forecasts
detect
sluts
actively
ciao
ampland
knee
prep
pb
complicated
chem
fastest
butler
shopzilla
injured
decorating
payroll
cookbook
expressions
ton
courier
uploaded
shakespeare
hints
collapse
americas
connectors
twinks
unlikely
oe
gif
pros
conflicts
techno
beverage
tribute
wired
elvis
immune
latvia
travelers
forestry
barriers
cant
jd
rarely
gpl
infected
offerings
martha
genesis
barrier
argue
incorrect
trains
metals
bicycle
furnishings
letting
arise
guatemala
celtic
thereby
irc
jamie
particle
perception
minerals
advise
humidity
bottles
boxing
wy
dm
bangkok
renaissance
pathology
sara
bra
ordinance
hughes
photographers
bitch
infections
jeffrey
chess
operates
brisbane
configured
survive
oscar
festivals
menus
joan
possibilities
duck
reveal
canal
amino
phi
contributing
herbs
clinics
mls
cow
manitoba
analytical
missions
watson
lying
costumes
strict
dive
saddam
circulation
drill
offense
threesome
bryan
cet
protest
handjob
assumption
jerusalem
hobby
tries
transexuales
invention
nickname
fiji
technician
inline
executives
enquiries
washing
audi
staffing
cognitive
exploring
trick
enquiry
closure
raid
ppc
timber
volt
intense
div
playlist
registrar
showers
supporters
ruling
steady
dirt
statutes
withdrawal
myers
drops
predicted
wider
saskatchewan
jc
cancellation
plugins
enrolled
sensors
screw
ministers
publicly
hourly
blame
geneva
freebsd
veterinary
acer
prostores
reseller
dist
handed
suffered
intake
informal
relevance
incentive
butterfly
tucson
mechanics
heavily
swingers
fifty
headers
mistakes
numerical
ons
geek
uncle
defining
xnxx
counting
reflection
sink
accompanied
assure
invitation
devoted
princeton
jacob
sodium
randy
spirituality
hormone
meanwhile
proprietary
timothy
childrens
brick
grip
naval
thumbzilla
medieval
porcelain
avi
bridges
pichunter
captured
watt
thehun
decent
casting
dayton
translated
shortly
cameron
columnists
pins
carlos
reno
donna
andreas
warrior
diploma
cabin
innocent
bdsm
scanning
ide
consensus
polo
valium
copying
rpg
delivering
cordless
patricia
horn
eddie
uganda
fired
journalism
pd
prot
trivia
adidas
perth
frog
grammar
intention
syria
disagree
klein
harvey
tires
logs
undertaken
tgp
hazard
retro
leo
livesex
statewide
semiconductor
gregory
episodes
boolean
circular
anger
diy
mainland
illustrations
suits
chances
interact
snap
happiness
arg
substantially
bizarre
glenn
ur
auckland
olympics
fruits
identifier
geo
worldsex
ribbon
calculations
doe
jpeg
conducting
startup
suzuki
trinidad
ati
kissing
wal
handy
swap
exempt
crops
reduces
accomplished
calculators
geometry
impression
abs
slovakia
flip
guild
correlation
gorgeous
capitol
sim
dishes
rna
barbados
chrysler
nervous
refuse
extends
fragrance
mcdonald
replica
plumbing
brussels
tribe
neighbors
trades
superb
buzz
transparent
nuke
rid
trinity
charleston
handled
legends
boom
calm
champions
floors
selections
projectors
inappropriate
exhaust
comparing
shanghai
speaks
burton
vocational
davidson
copied
scotia
farming
gibson
pharmacies
fork
troy
ln
roller
introducing
batch
organize
appreciated
alter
nicole
latino
ghana
edges
uc
mixing
handles
skilled
fitted
albuquerque
harmony
distinguished
asthma
projected
assumptions
shareholders
twins
developmental
rip
zope
regulated
triangle
amend
anticipated
oriental
reward
windsor
zambia
completing
gmbh
buf
ld
hydrogen
webshots
sprint
comparable
chick
advocate
sims
confusion
copyrighted
tray
inputs
warranties
genome
escorts
documented
thong
medal
paperbacks
coaches
vessels
harbour
walks
sucks
sol
keyboards
sage
knives
eco
vulnerable
arrange
artistic
bat
honors
booth
indie
reflected
unified
bones
breed
detector
ignored
polar
fallen
precise
sussex
respiratory
notifications
msgid
transexual
mainstream
invoice
evaluating
lip
subcommittee
sap
gather
suse
maternity
backed
alfred
colonial
mf
carey
motels
forming
embassy
cave
journalists
danny
rebecca
slight
proceeds
indirect
amongst
wool
foundations
msgstr
arrest
volleyball
mw
adipex
horizon
nu
deeply
toolbox
ict
marina
liabilities
prizes
bosnia
browsers
decreased
patio
dp
tolerance
surfing
creativity
lloyd
describing
optics
pursue
lightning
overcome
eyed
ou
quotations
grab
inspector
attract
brighton
beans
bookmarks
ellis
disable
snake
succeed
leonard
lending
oops
reminder
nipple
xi
searched
behavioral
riverside
bathrooms
plains
sku
ht
raymond
insights
abilities
initiated
sullivan
za
midwest
karaoke
trap
lonely
fool
ve
nonprofit
lancaster
suspended
hereby
observe
julia
containers
attitudes
karl
berry
collar
simultaneously
racial
integrate
bermuda
amanda
sociology
mobiles
screenshot
exhibitions
kelkoo
confident
retrieved
exhibits
officially
consortium
dies
terrace
bacteria
pts
replied
seafood
novels
rh
rrp
recipients
playboy
ought
delicious
traditions
fg
jail
safely
finite
kidney
periodically
fixes
sends
durable
mazda
allied
throws
moisture
hungarian
roster
referring
symantec
spencer
wichita
nasdaq
uruguay
ooo
hz
transform
timer
tablets
tuning
gotten
educators
tyler
futures
vegetable
verse
highs
humanities
independently
wanting
custody
scratch
launches
ipaq
alignment
masturbating
henderson
bk
britannica
comm
ellen
competitors
nhs
rocket
aye
bullet
towers
racks
lace
nasty
visibility
latitude
consciousness
ste
tumor
ugly
deposits
beverly
mistress
encounter
trustees
watts
duncan
reprints
hart
bernard
resolutions
ment
accessing
forty
tubes
attempted
col
midlands
priest
floyd
ronald
analysts
queue
dx
sk
trance
locale
nicholas
biol
yu
bundle
hammer
invasion
witnesses
runner
rows
administered
notion
sq
skins
mailed
oc
fujitsu
spelling
arctic
exams
rewards
beneath
strengthen
defend
aj
frederick
medicaid
treo
infrared
seventh
gods
une
welsh
belly
aggressive
tex
advertisements
quarters
stolen
cia
sublimedirectory
soonest
haiti
disturbed
determines
sculpture
poly
ears
dod
wp
fist
naturals
neo
motivation
lenders
pharmacology
fitting
fixtures
bloggers
mere
agrees
passengers
quantities
petersburg
consistently
powerpoint
cons
surplus
elder
sonic
obituaries
cheers
dig
taxi
punishment
appreciation
subsequently
om
belarus
nat
zoning
gravity
providence
thumb
restriction
incorporate
backgrounds
treasurer
guitars
essence
flooring
lightweight
ethiopia
tp
mighty
athletes
humanity
transcription
jm
holmes
complications
scholars
dpi
scripting
gis
remembered
galaxy
chester
snapshot
caring
loc
worn
synthetic
shaw
vp
segments
testament
expo
dominant
twist
specifics
itunes
stomach
partially
buried
cn
newbie
minimize
darwin
ranks
wilderness
debut
generations
tournaments
bradley
deny
anatomy
bali
judy
sponsorship
headphones
fraction
trio
proceeding
cube
defects
volkswagen
uncertainty
breakdown
milton
marker
reconstruction
subsidiary
strengths
clarity
rugs
sandra
adelaide
encouraging
furnished
monaco
settled
folding
emirates
terrorists
airfare
comparisons
beneficial
distributions
vaccine
belize
crap
fate
viewpicture
promised
volvo
penny
robust
bookings
threatened
minolta
republicans
discusses
gui
porter
gras
jungle
ver
rn
responded
rim
abstracts
zen
ivory
alpine
dis
prediction
pharmaceuticals
andale
fabulous
remix
alias
thesaurus
individually
battlefield
literally
newer
kay
ecological
spice
oval
implies
cg
soma
ser
cooler
appraisal
consisting
maritime
periodic
submitting
overhead
ascii
prospect
shipment
breeding
citations
geographical
donor
mozambique
tension
href
benz
trash
shapes
wifi
tier
fwd
earl
manor
envelope
diane
homeland
disclaimers
championships
excluded
andrea
breeds
rapids
disco
sheffield
bailey
aus
endif
finishing
emotions
wellington
incoming
prospects
lexmark
cleaners
bulgarian
hwy
eternal
cashiers
guam
cite
aboriginal
remarkable
rotation
nam
preventing
productive
boulevard
eugene
ix
gdp
pig
metric
compliant
minus
penalties
bennett
imagination
hotmail
refurbished
joshua
armenia
varied
grande
closest
activated
actress
mess
conferencing
assign
armstrong
politicians
trackbacks
lit
accommodate
tigers
aurora
una
slides
milan
premiere
lender
villages
shade
chorus
christine
rhythm
digit
argued
dietary
symphony
clarke
sudden
accepting
precipitation
marilyn
lions
findlaw
ada
pools
tb
lyric
claire
isolation
speeds
sustained
matched
approximate
rope
carroll
rational
programmer
fighters
chambers
dump
greetings
inherited
warming
incomplete
vocals
chronicle
fountain
chubby
grave
legitimate
biographies
burner
yrs
foo
investigator
gba
plaintiff
finnish
gentle
bm
prisoners
deeper
muslims
hose
mediterranean
nightlife
footage
howto
worthy
reveals
architects
saints
entrepreneur
carries
sig
freelance
duo
excessive
devon
screensaver
helena
saves
regarded
valuation
unexpected
cigarette
fog
characteristic
marion
lobby
egyptian
tunisia
metallica
outlined
consequently
headline
treating
punch
appointments
str
gotta
cowboy
narrative
bahrain
enormous
karma
consist
betty
queens
academics
pubs
quantitative
shemales
lucas
screensavers
subdivision
tribes
vip
defeat
clicks
distinction
honduras
naughty
hazards
insured
harper
livestock
mardi
exemption
tenant
sustainability
cabinets
tattoo
shake
algebra
shadows
holly
formatting
silly
nutritional
yea
mercy
hartford
freely
marcus
sunrise
wrapping
mild
fur
nicaragua
weblogs
timeline
tar
belongs
rj
readily
affiliation
soc
fence
nudist
infinite
diana
ensures
relatives
lindsay
clan
legally
shame
satisfactory
revolutionary
bracelets
sync
civilian
telephony
mesa
fatal
remedy
realtors
breathing
briefly
thickness
adjustments
graphical
genius
discussing
aerospace
fighter
meaningful
flesh
retreat
adapted
barely
wherever
estates
rug
democrat
borough
maintains
failing
shortcuts
ka
retained
voyeurweb
pamela
andrews
marble
extending
jesse
specifies
hull
logitech
surrey
briefing
belkin
dem
accreditation
wav
blackberry
highland
meditation
modular
microphone
macedonia
combining
brandon
instrumental
giants
organizing
shed
balloon
moderators
winston
memo
ham
solved
tide
kazakhstan
hawaiian
standings
partition
invisible
gratuit
consoles
funk
fbi
qatar
magnet
translations
porsche
cayman
jaguar
reel
sheer
commodity
posing
wang
kilometers
rp
bind
thanksgiving
rand
hopkins
urgent
guarantees
infants
gothic
cylinder
witch
buck
indication
eh
congratulations
tba
cohen
sie
usgs
puppy
kathy
acre
graphs
surround
cigarettes
revenge
expires
enemies
lows
controllers
aqua
chen
emma
consultancy
finances
accepts
enjoying
conventions
eva
patrol
smell
pest
hc
italiano
coordinates
rca
fp
carnival
roughly
sticker
promises
responding
reef
physically
divide
stakeholders
hydrocodone
gst
consecutive
cornell
satin
bon
deserve
attempting
mailto
promo
jj
representations
chan
worried
tunes
garbage
competing
combines
mas
beth
bradford
len
phrases
kai
peninsula
chelsea
boring
reynolds
dom
jill
accurately
speeches
reaches
schema
considers
sofa
catalogs
ministries
vacancies
quizzes
parliamentary
obj
prefix
lucia
savannah
barrel
typing
nerve
dans
planets
deficit
boulder
pointing
renew
coupled
viii
myanmar
metadata
harold
circuits
floppy
texture
handbags
jar
ev
somerset
incurred
acknowledge
thoroughly
antigua
nottingham
thunder
tent
caution
identifies
questionnaire
qualification
locks
modelling
namely
miniature
dept
hack
dare
euros
interstate
pirates
aerial
hawk
consequence
rebel
systematic
perceived
origins
hired
makeup
textile
lamb
madagascar
nathan
tobago
presenting
cos
troubleshooting
uzbekistan
indexes
pac
rl
erp
centuries
gl
magnitude
ui
richardson
hindu
dh
fragrances
vocabulary
licking
earthquake
vpn
fundraising
fcc
markers
weights
albania
geological
assessing
lasting
wicked
eds
introduces
kills
roommate
webcams
pushed
webmasters
ro
df
computational
acdbentity
participated
junk
handhelds
wax
lucy
answering
hans
impressed
slope
reggae
failures
poet
conspiracy
surname
theology
nails
evident
whats
rides
rehab
epic
saturn
organizer
nut
allergy
sake
twisted
combinations
preceding
merit
enzyme
cumulative
zshops
planes
edmonton
tackle
disks
condo
pokemon
amplifier
ambien
arbitrary
prominent
retrieve
lexington
vernon
sans
worldcat
titanium
irs
fairy
builds
contacted
shaft
lean
bye
cdt
recorders
occasional
leslie
casio
deutsche
ana
postings
innovations
kitty
postcards
dude
drain
monte
fires
algeria
blessed
luis
reviewing
cardiff
cornwall
favors
potato
panic
explicitly
sticks
leone
transsexual
ez
citizenship
excuse
reforms
basement
onion
strand
pf
sandwich
uw
lawsuit
alto
informative
girlfriend
bloomberg
cheque
hierarchy
influenced
banners
reject
eau
abandoned
bd
circles
italic
beats
merry
mil
scuba
gore
complement
cult
dash
passive
mauritius
valued
cage
checklist
bangbus
requesting
courage
verde
lauderdale
scenarios
gazette
hitachi
divx
extraction
batman
elevation
hearings
coleman
hugh
lap
utilization
beverages
calibration
jake
eval
efficiently
anaheim
ping
textbook
dried
entertaining
prerequisite
luther
frontier
settle
stopping
refugees
knights
hypothesis
palmer
medicines
flux
derby
sao
peaceful
altered
pontiac
regression
doctrine
scenic
trainers
muze
enhancements
renewable
intersection
passwords
sewing
consistency
collectors
conclude
recognised
munich
oman
celebs
gmc
propose
hh
azerbaijan
lighter
rage
adsl
uh
prix
astrology
advisors
pavilion
tactics
trusts
occurring
supplemental
travelling
talented
annie
pillow
induction
derek
precisely
shorter
harley
spreading
provinces
relying
finals
paraguay
steal
parcel
refined
fd
bo
fifteen
widespread
incidence
fears
predict
boutique
acrylic
rolled
tuner
avon
incidents
peterson
rays
asn
shannon
toddler
enhancing
flavor
alike
walt
homeless
horrible
hungry
metallic
acne
blocked
interference
warriors
palestine
listprice
libs
undo
cadillac
atmospheric
malawi
wm
pk
sagem
knowledgestorm
dana
halo
ppm
curtis
parental
referenced
strikes
lesser
publicity
marathon
ant
proposition
gays
pressing
gasoline
apt
dressed
scout
belfast
exec
dealt
niagara
inf
eos
warcraft
charms
catalyst
trader
bucks
allowance
vcr
denial
uri
designation
thrown
prepaid
raises
gem
duplicate
electro
criterion
badge
wrist
civilization
analyzed
vietnamese
heath
tremendous
ballot
lexus
varying
remedies
validity
trustee
maui
handjobs
weighted
angola
squirt
performs
plastics
realm
corrected
jenny
helmet
salaries
postcard
elephant
yemen
encountered
tsunami
scholar
nickel
internationally
surrounded
psi
buses
expedia
geology
pct
wb
creatures
coating
commented
wallet
cleared
smilies
vids
accomplish
boating
drainage
shakira
corners
broader
vegetarian
rouge
yeast
yale
newfoundland
sn
qld
pas
clearing
investigated
dk
ambassador
coated
intend
stephanie
contacting
vegetation
doom
findarticles
louise
kenny
specially
owen
routines
hitting
yukon
beings
bite
issn
aquatic
reliance
habits
striking
myth
infectious
podcasts
singh
gig
gilbert
sas
ferrari
continuity
brook
fu
outputs
phenomenon
ensemble
insulin
assured
biblical
weed
conscious
accent
mysimon
eleven
wives
ambient
utilize
mileage
oecd
prostate
adaptor
auburn
unlock
hyundai
pledge
vampire
angela
relates
nitrogen
xerox
dice
merger
softball
referrals
quad
dock
differently
firewire
mods
nextel
framing
organised
musician
blocking
rwanda
sorts
integrating
vsnet
limiting
dispatch
revisions
papua
restored
hint
armor
riders
chargers
remark
dozens
varies
msie
reasoning
wn
liz
rendered
picking
charitable
guards
annotated
ccd
sv
convinced
openings
buys
burlington
replacing
researcher
watershed
councils
occupations
acknowledged
nudity
kruger
pockets
granny
pork
zu
equilibrium
viral
inquire
pipes
characterized
laden
aruba
cottages
realtor
merge
privilege
edgar
develops
qualifying
chassis
dubai
estimation
barn
pushing
llp
fleece
pediatric
boc
fare
dg
asus
pierce
allan
dressing
techrepublic
sperm
vg
bald
filme
craps
fuji
frost
leon
institutes
mold
dame
fo
sally
yacht
tracy
prefers
drilling
brochures
herb
tmp
alot
ate
breach
whale
traveller
appropriations
suspected
tomatoes
benchmark
beginners
instructors
highlighted
bedford
stationery
idle
mustang
unauthorized
clusters
antibody
competent
momentum
fin
wiring
io
pastor
mud
calvin
uni
shark
contributor
demonstrates
phases
grateful
emerald
gradually
laughing
grows
cliff
desirable
tract
ul
ballet
ol
journalist
abraham
js
bumper
afterwards
webpage
religions
garlic
hostels
shine
senegal
explosion
pn
banned
wendy
briefs
signatures
diffs
cove
mumbai
ozone
disciplines
casa
mu
daughters
conversations
radios
tariff
nvidia
opponent
pasta
simplified
muscles
serum
wrapped
swift
motherboard
runtime
inbox
focal
bibliographic
vagina
eden
distant
incl
champagne
ala
decimal
hq
deviation
superintendent
propecia
dip
nbc
samba
hostel
housewives
employ
mongolia
penguin
magical
influences
inspections
irrigation
miracle
manually
reprint
reid
wt
hydraulic
centered
robertson
flex
yearly
penetration
wound
belle
rosa
conviction
hash
omissions
writings
hamburg
lazy
mv
mpg
retrieval
qualities
cindy
lolita
fathers
carb
charging
cas
marvel
lined
cio
dow
prototype
importantly
rb
petite
apparatus
upc
terrain
dui
pens
explaining
yen
strips
gossip
rangers
nomination
empirical
mh
rotary
worm
dependence
discrete
beginner
boxed
lid
sexuality
polyester
cubic
deaf
commitments
suggesting
sapphire
kinase
skirts
mats
remainder
crawford
labeled
privileges
televisions
specializing
marking
commodities
pvc
serbia
sheriff
griffin
declined
guyana
spies
blah
mime
neighbor
motorcycles
elect
highways
thinkpad
concentrate
intimate
reproductive
preston
deadly
cunt
feof
bunny
chevy
molecules
rounds
longest
refrigerator
tions
intervals
sentences
dentists
usda
exclusion
workstation
holocaust
keen
flyer
peas
dosage
receivers
urls
customise
disposition
variance
navigator
investigators
cameroon
baking
marijuana
adaptive
computed
needle
baths
enb
gg
cathedral
brakes
og
nirvana
ko
fairfield
owns
til
invision
sticky
destiny
generous
madness
emacs
climb
blowing
fascinating
landscapes
heated
lafayette
jackie
wto
computation
hay
cardiovascular
ww
sparc
cardiac
salvation
dover
adrian
predictions
accompanying
vatican
brutal
learners
gd
selective
arbitration
configuring
token
editorials
zinc
sacrifice
seekers
guru
isa
removable
convergence
yields
gibraltar
levy
suited
numeric
anthropology
skating
kinda
aberdeen
emperor
grad
malpractice
dylan
bras
belts
blacks
educated
rebates
reporters
burke
proudly
pix
necessity
rendering
mic
inserted
pulling
basename
kyle
obesity
curves
suburban
touring
clara
vertex
bw
hepatitis
nationally
tomato
andorra
waterproof
expired
mj
travels
flush
waiver
pale
specialties
hayes
humanitarian
invitations
functioning
delight
survivor
garcia
cingular
economies
alexandria
bacterial
moses
counted
undertake
declare
continuously
johns
valves
gaps
impaired
achievements
donors
tear
jewel
teddy
lf
convertible
ata
teaches
ventures
nil
bufing
stranger
tragedy
julian
nest
pam
dryer
painful
velvet
tribunal
ruled
nato
pensions
prayers
funky
secretariat
nowhere
cop
paragraphs
gale
joins
adolescent
nominations
wesley
dim
lately
cancelled
scary
mattress
mpegs
brunei
likewise
banana
introductory
slovak
cakes
stan
reservoir
occurrence
idol
bloody
mixer
remind
wc
worcester
sbjct
demographic
charming
mai
tooth
disciplinary
annoying
respected
stays
disclose
affair
drove
washer
upset
restrict
springer
beside
mines
portraits
rebound
logan
mentor
interpreted
evaluations
fought
baghdad
elimination
metres
hypothetical
immigrants
complimentary
helicopter
pencil
freeze
hk
performer
abu
titled
commissions
sphere
powerseller
moss
ratios
concord
graduated
endorsed
ty
surprising
walnut
lance
ladder
italia
unnecessary
dramatically
liberia
sherman
cork
maximize
cj
hansen
senators
workout
mali
yugoslavia
bleeding
characterization
colon
likelihood
lanes
purse
fundamentals
contamination
mtv
endangered
compromise
masturbation
optimize
stating
dome
caroline
leu
expiration
namespace
align
peripheral
bless
engaging
negotiation
crest
opponents
triumph
nominated
confidentiality
electoral
changelog
welding
orgasm
deferred
alternatively
heel
alloy
condos
plots
polished
yang
gently
greensboro
tulsa
locking
casey
controversial
draws
fridge
blanket
bloom
qc
simpsons
lou
elliott
recovered
fraser
justify
upgrading
blades
pgp
loops
surge
frontpage
trauma
aw
tahoe
advert
possess
demanding
defensive
sip
flashers
subaru
forbidden
tf
vanilla
programmers
pj
monitored
installations
deutschland
picnic
souls
arrivals
spank
cw
practitioner
motivated
wr
dumb
smithsonian
hollow
vault
securely
examining
fioricet
groove
revelation
rg
pursuit
delegation
wires
bl
dictionaries
mails
backing
greenhouse
sleeps
vc
blake
transparency
dee
travis
wx
endless
figured
orbit
currencies
niger
bacon
survivors
positioning
heater
colony
cannon
circus
promoted
forbes
mae
moldova
mel
descending
paxil
spine
trout
enclosed
feat
temporarily
ntsc
cooked
thriller
transmit
apnic
fatty
gerald
pressed
frequencies
scanned
reflections
hunger
mariah
sic
municipality
usps
joyce
detective
surgeon
cement
experiencing
fireplace
endorsement
bg
planners
disputes
textiles
missile
intranet
closes
seq
psychiatry
persistent
deborah
conf
marco
assists
summaries
glow
gabriel
auditor
wma
aquarium
violin
prophet
cir
bracket
looksmart
isaac
oxide
oaks
magnificent
erik
colleague
naples
promptly
modems
adaptation
hu
harmful
paintball
prozac
sexually
enclosure
acm
dividend
newark
kw
paso
glucose
phantom
norm
playback
supervisors
westminster
turtle
ips
distances
absorption
treasures
dsc
warned
neural
ware
fossil
mia
hometown
badly
transcripts
apollo
wan
disappointed
persian
continually
communist
collectible
handmade
greene
entrepreneurs
robots
grenada
creations
jade
scoop
acquisitions
foul
keno
gtk
earning
mailman
sanyo
nested
biodiversity
excitement
somalia
movers
verbal
blink
presently
seas
carlo
workflow
mysterious
novelty
bryant
tiles
voyuer
librarian
subsidiaries
switched
stockholm
tamil
garmin
ru
pose
fuzzy
indonesian
grams
therapist
richards
mrna
budgets
toolkit
promising
relaxation
goat
render
carmen
ira
sen
thereafter
hardwood
erotica
temporal
sail
forge
commissioners
dense
dts
brave
forwarding
qt
awful
nightmare
airplane
reductions
southampton
istanbul
impose
organisms
sega
telescope
viewers
asbestos
portsmouth
cdna
meyer
enters
pod
savage
advancement
wu
harassment
willow
resumes
bolt
gage
throwing
existed
whore
generators
lu
wagon
barbie
dat
favour
soa
knock
urge
smtp
generates
potatoes
thorough
replication
inexpensive
kurt
receptors
peers
roland
optimum
neon
interventions
quilt
huntington
creature
ours
mounts
syracuse
internship
lone
refresh
aluminium
snowboard
beastality
webcast
michel
evanescence
subtle
coordinated
notre
shipments
maldives
stripes
firmware
antarctica
cope
shepherd
lm
canberra
cradle
chancellor
mambo
lime
kirk
flour
controversy
legendary
bool
sympathy
choir
avoiding
beautifully
blond
expects
cho
jumping
fabrics
antibodies
polymer
hygiene
wit
poultry
virtue
burst
examinations
surgeons
bouquet
immunology
promotes
mandate
wiley
departmental
bbs
spas
ind
corpus
johnston
terminology
gentleman
fibre
reproduce
convicted
shades
jets
indices
roommates
adware
qui
intl
threatening
spokesman
zoloft
activists
frankfurt
prisoner
daisy
halifax
encourages
ultram
cursor
assembled
earliest
donated
stuffed
restructuring
insects
terminals
crude
morrison
maiden
simulations
cz
sufficiently
examines
viking
myrtle
bored
cleanup
yarn
knit
conditional
mug
crossword
bother
budapest
conceptual
knitting
attacked
hl
bhutan
liechtenstein
mating
compute
redhead
arrives
translator
automobiles
tractor
allah
continent
ob
unwrap
fares
longitude
resist
challenged
telecharger
hoped
pike
safer
insertion
instrumentation
ids
hugo
wagner
constraint
groundwater
touched
strengthening
cologne
gzip
wishing
ranger
smallest
insulation
newman
marsh
ricky
ctrl
scared
theta
infringement
bent
laos
subjective
monsters
asylum
lightbox
robbie
stake
cocktail
outlets
swaziland
varieties
arbor
mediawiki
configurations
poison
wont
isnt
arent
wasnt
werent
havent
hasnt
hadnt
didnt
doesnt
couldnt
shouldnt
wouldnt
mustnt
shant
aint
youre
youve
youll
youd
theyre
theyve
theyll
theyd
weve
ive
hes
shes
whos
wheres
whens
whys
hows
granite
diorite
andesite
deepslate
cobbled
calcite
tuff
slab
stairs
chiseled
bricks
dripstone
coarse
podzol
rooted
crimson
nylium
warped
cobblestone
planks
spruce
birch
acacia
mangrove
bamboo
mosaic
sapling
propagule
bedrock
suspicious
gravel
ore
redstone
lapis
lazuli
nether
quartz
debris
acos
activator
advancements
allay
allays
allium
amethyst
angler
animator
anvil
anvils
apostrophe
apples
applist
archaeology
archer
args
armadillo
armadillos
arrows
assert
atan
auth
axe
axolotl
axolotls
azalea
azure
backslash
backspace
badlands
baked
bale
bans
barrels
barrens
basalt
bastion
bastions
baz
beacon
beacons
beehive
beetroot
beetroots
berries
biome
biomes
blackstone
blaze
blazes
blindness
blossom
bluet
bobber
bogged
bookshelf
bordure
bows
breaths
breeze
breezes
brewer
brewing
brushes
brute
brutes
bucket
bud
budding
bulb
bulbs
bundles
bushes
cacti
cactus
calc
calibrated
callback
camels
campfire
campfires
candelabra
cane
carpets
carrot
carrots
cartographer
cartography
carved
catalysts
cauldron
cauldrons
cavern
caverns
caves
cctweaked
ceil
chainmail
charcoal
checkbox
chestplate
chests
chickens
chipped
chirp
chunk
chunks
clearline
clump
clumps
cobweb
cocoa
collectgarbage
combos
comma
comparator
comparators
compass
composter
composters
computercraft
concat
conduit
conduits
cores
cornflower
coroutine
cosh
cows
cpath
cracked
craftable
crafter
crafting
creaking
creakings
creeper
creepers
crossbow
crossbows
crying
crystals
ctx
curr
cwd
cyan
daisies
dandelion
datapack
datapacks
daylight
decode
decorated
defaults
deg
deltas
deserialize
deserts
dest
detectors
difftime
digdown
digup
diskeject
dispenser
dispensers
dofile
dolphin
dolphins
donkey
donkeys
dragons
drawbox
drawfilledbox
drawframe
drawline
drawpixel
dripleaf
dropdown
dropper
droppers
dropup
drowned
dst
dune
dye
dyes
elseif
elytra
elytras
emit
enchanted
enchanting
enchantment
enchantments
encode
ender
enderman
endermen
endermite
endermites
endpage
endpoint
endstone
env
equals
equip
eroded
err
evoker
evokers
excavation
eyeblossom
fangs
farmland
fatigue
feather
fences
fermented
fern
ferns
fireball
fireflies
firefly
firework
fishes
fletcher
fletching
flint
flowering
fmod
footer
foreground
fortress
fortresses
foxes
fragment
fragments
frexp
froglight
frogs
frogspawn
frosted
fungus
furnace
furnaces
geode
geodes
getanaloginput
getanalogoutput
getbackgroundcolor
getblockinfo
getblockposition
getbundledinput
getbundledoutput
getcapacity
getcount
getcurrent
getcursorpos
getdisklabel
getdrive
getenv
getfenv
getfocus
getfreespace
getfuellevel
gethook
getinfo
getinklevel
getinput
getitemcount
getitemdetail
getitemspace
getlocal
getmetatable
getmethods
getmountpath
getname
getoutput
getpaperlevel
getregistry
getselectedslot
getsides
getsize
gettextcolor
gettextscale
gettitle
gettype
getupvalue
ghast
ghastling
ghastlings
ghasts
gilded
glazed
glistering
glowing
glowstone
gmatch
golem
golems
grate
grates
gravelly
grindstone
grindstones
groves
gsub
guardians
gunpowder
guster
gutter
handler
harness
hasdata
haste
heartbreak
highlands
hoe
hoglin
hoglins
honeyblock
honeycomb
hooks
hopper
hoppers
hostile
howl
https
husk
hyphae
idx
illager
illagers
illusioner
indented
infested
ingot
init
inspect
installer
invisibility
ipairs
iscolor
iscolour
isdir
isdiskpresent
isopen
ispresent
isreadonly
iswireless
jagged
jigsaw
json
jukebox
jukeboxes
kelp
keypress
knot
lag
lantern
lanterns
lava
ldexp
leash
lectern
lecterns
leftalt
leftbracket
leftctrl
leftshift
leggings
lever
levers
levitation
lichen
lightblue
lightgray
lilac
lilacs
lily
lingering
listener
litter
llama
llamas
loaders
loadfile
loadlib
loadstring
lodestone
loom
looms
lua
luac
luajit
lukewarm
lush
mace
maces
magenta
magma
makedir
mannequin
mannequins
mansion
mansions
masoned
maxn
meadow
meadows
mellohi
melon
melons
minecart
minecarts
minecraft
minecrafts
miner
mineshaft
mineshafts
mob
mobs
modal
modemmessage
modf
mojang
monument
monuments
mooshroom
mossy
mourner
mouseclick
mousedrag
mousescroll
muddy
mul
mule
mules
multiplayer
multishell
mushroom
mushrooms
mutton
mycelium
nautilus
nautiluses
netherite
netherrack
newpage
normalize
noteblock
nugget
num
numpadadd
numpaddecimal
numpaddivide
numpadenter
numpadmultiply
numpadsubtract
observers
obsidian
oceans
ocelot
ocelots
ochre
omen
ominous
oozing
opts
orb
orbs
orchid
orchids
otherside
outpost
outposts
overworld
oxeye
oxidized
padding
pagedown
pagedprint
pageup
paintanim
paintutils
palette
panda
pandas
pane
params
parched
parrot
parse
patrols
payload
pcall
peaks
pearlescent
peonies
peony
peripheraldetach
petals
petrified
phantoms
pickaxe
pickle
pickles
piglin
piglins
pigs
pigstep
pillager
pillagers
pillar
piston
pistons
pitcher
placedown
placeup
plateau
playnote
playsound
poisonous
popen
popped
poppies
poppy
porkchop
portals
potion
potions
pots
potted
pow
precipice
preload
primed
prismarine
ptr
pufferfish
pullitems
pumpkin
pumpkins
purpur
pushitems
quill
quiver
quivers
rad
raft
raidpath
raids
rails
raiser
randomseed
ravager
ravagers
ravine
ravines
rawequal
rawget
rawlen
rawset
realms
rect
rednet
rednetmessage
redo
redraw
refuel
regeneration
reinforced
relic
rename
repeater
repeaters
repeating
repl
req
resin
resize
resolveprogram
resourcepack
resourcepacks
respawn
rib
rightalt
rightbracket
rightctrl
rightshift
rods
rotten
ruin
ruins
runasync
sac
saddle
saddles
sandstone
saplings
saturation
savanna
scaffolding
scoreboard
scrap
scrape
scrollbar
sculk
scute
seagrass
seeall
semicolon
sendto
sentry
serialise
serialisejson
serialize
setanalogoutput
setbackgroundcolor
setbackgroundcolour
setbundledoutput
setcursorpos
setdir
setdisklabel
setfenv
setfocus
sethook
setlocal
setlocale
setmetatable
setoutput
setpagetitle
setpalette
settextcolor
settextcolour
settextscale
setupvalue
setvbuf
shaper
shard
sheaf
shears
shells
sherd
sherds
shields
shipwreck
shipwrecks
shovel
shrieker
shriekers
shroomlight
shulker
shulkers
silverfish
silverfishes
singleplayer
sinh
skeleton
skeletons
skull
slabs
slash
slate
slateos
slice
slider
slime
slimeball
slimeblock
slimes
slopes
slowness
smelt
smelting
smithing
smoker
smokers
sniffer
snort
snout
snowball
snowy
soulfire
sparse
spawn
spawner
spawners
spawning
spear
spectator
spectral
spikes
spire
spit
splash
sponge
spore
sprouts
spyglass
sqrt
squid
squids
stained
stair
stal
statue
steak
stems
stew
stews
stonecutter
stonecutters
stony
strad
stray
strider
striders
stripped
stronghold
strongholds
suckdown
suckup
sunflower
sunflowers
swamp
swamps
tabulate
tadpole
tadpoles
taiga
taigas
tame
tamed
tames
tanh
teardown
terminate
termresize
terracotta
testbundledinput
textutils
tick
ticks
tinted
tipped
tmpfile
tmpname
tnt
tonumber
torch
torches
torchflower
torchflowers
tostring
totem
totems
tps
traceback
traders
trapdoor
trapdoors
trapped
trident
tridents
trimming
trims
tripwire
tulip
tulips
tundra
tunic
turnleft
turnright
turtles
tweaked
twisting
undying
unluck
unpack
unserialise
unserialisejson
urlencode
userconfig
util
vaults
vein
verdant
vex
vexes
vfs
viewport
villager
villagers
vindicator
vindicators
vine
vines
wandering
warden
wardens
warn
wart
warts
wastes
waxed
wayfinder
weakness
weathered
weaving
webviewer
weeping
whisper
whispers
whitelist
wildflower
wildflowers
windswept
witches
wither
withering
withers
wolves
wooded
woodlands
wools
writable
xpcall
zoglin
zoglins
zombie
zombies
zombified
]==],
  ["slate/lib/accounts.lua"] = [==[
-- slate/lib/accounts.lua : Slate OS user accounts, stored in the RAID pool.
--
-- Every account is one file in the pool: users/<key>.user
-- The file holds the display name, whether the account is an administrator,
-- a random salt and a salted SHA-256 hash of the password. An empty hash
-- means the account has no password.
--
--   local accounts = dofile("slate/lib/accounts.lua")(util, sha256)

return function(util, sha256)
  local accounts = {}
  local PREFIX = "users/"

  function accounts.path(key)
    return PREFIX .. key .. ".user"
  end

  function accounts.slug(name)
    local key = tostring(name or ""):lower()
    key = key:gsub("[^%w_%-]", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return key:sub(1, 24)
  end

  function accounts.hash(salt, password)
    return sha256.hex("slate-os:" .. tostring(salt) .. ":" .. tostring(password))
  end

  function accounts.list(disk)
    local out = {}
    if not disk then return out end
    for _, entry in ipairs(disk:list()) do
      local key = entry.path:match("^" .. PREFIX .. "([%w_%-]+)%.user$")
      if key then
        local text = disk:read(entry.path)
        local record = text and util.unserialize(text)
        if type(record) == "table" and record.name then
          record.key = record.key or key
          out[#out + 1] = record
        end
      end
    end
    table.sort(out, function(a, b)
      if a.admin ~= b.admin then return a.admin end
      return a.name:lower() < b.name:lower()
    end)
    return out
  end

  function accounts.find(disk, key)
    for _, record in ipairs(accounts.list(disk)) do
      if record.key == key then return record end
    end
  end

  function accounts.create(disk, name, password, admin)
    if not disk then return nil, "there is no storage pool" end
    -- Newlines and other control bytes would break every one-line menu that
    -- prints a name, so they become spaces before the name is trimmed.
    name = tostring(name):gsub("[%z\1-\31\127]", " "):gsub("%s+", " ")
    name = util.trim(name)
    if name == "" then return nil, "a user name is required" end
    if #name > 20 then return nil, "user names are limited to 20 characters" end
    local key = accounts.slug(name)
    if key == "" then return nil, "that user name cannot be used" end
    for _, record in ipairs(accounts.list(disk)) do
      if record.key == key then
        return nil, "an account called '" .. record.name .. "' already exists"
      end
    end

    local salt = sha256.hex(tostring(os.epoch("utc")) .. ":" .. name .. ":" .. tostring(math.random(1, 1000000)))
    local record = {
      name = name,
      key = key,
      admin = admin and true or false,
      salt = salt,
      hash = (password and #password > 0) and accounts.hash(salt, password) or "",
      created = os.epoch("utc"),
      lastLogin = 0,
    }
    local ok, err = disk:write(accounts.path(key), util.serialize(record))
    if not ok then return nil, err end
    accounts.ensureHome(disk, key)
    return record
  end

  -- Every account gets a folder of its own in the RAID: users/<key>/
  -- Inside it live the web's cookies and downloads, so they are easy to find
  -- in the Files app and belong to that account alone.
  function accounts.home(key)
    return PREFIX .. tostring(key) .. "/"
  end

  function accounts.ensureHome(disk, key)
    if not disk or not key then return nil, "there is no storage pool" end
    local folders = {
      accounts.home(key),
      accounts.home(key) .. "cookies/",
      accounts.home(key) .. "downloads/",
    }

    local have = {}
    for _, entry in ipairs(disk:list()) do
      for _, folder in ipairs(folders) do
        if entry.path:sub(1, #folder) == folder then have[folder] = true end
      end
    end

    for _, folder in ipairs(folders) do
      if not have[folder] then
        local ok, err = disk:write(folder .. ".keep", "")
        if not ok then return nil, err end
      end
    end
    return true
  end

  function accounts.verify(disk, key, password)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.hash and record.hash ~= "" then
      if accounts.hash(record.salt or "", password or "") ~= record.hash then
        return nil, "wrong password"
      end
    end
    record.lastLogin = os.epoch("utc")
    disk:write(accounts.path(record.key), util.serialize(record))
    return record
  end

  function accounts.setPassword(disk, key, password)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if password and #password > 0 then
      record.salt = sha256.hex(tostring(os.epoch("utc")) .. ":" .. record.name)
      record.hash = accounts.hash(record.salt, password)
    else
      record.hash = ""
    end
    return disk:write(accounts.path(record.key), util.serialize(record))
  end

  function accounts.setAdmin(disk, key, admin)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.admin and not admin then
      local admins = 0
      for _, other in ipairs(accounts.list(disk)) do
        if other.admin then admins = admins + 1 end
      end
      if admins <= 1 then return nil, "there must be at least one administrator" end
    end
    record.admin = admin and true or false
    return disk:write(accounts.path(record.key), util.serialize(record))
  end

  function accounts.remove(disk, key)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.admin then
      local admins = 0
      for _, other in ipairs(accounts.list(disk)) do
        if other.admin then admins = admins + 1 end
      end
      if admins <= 1 then return nil, "the last administrator cannot be removed" end
    end
    return disk:delete(accounts.path(record.key))
  end

  return accounts
end
]==],
  ["slate/lib/applist.lua"] = [==[
-- slate/lib/applist.lua : the apps Slate can open, in menu order.
-- Reads the built-in apps folder, then this account's own /apps folder, so a
-- downloaded app shows up in both modes without another list to edit.
--
--   local apps = dofile("slate/lib/applist.lua")(ctx)
--
-- User apps live in the RAID at /raid/users/<key>/apps/<id>.lua. They cannot
-- be loaded with dofile because the RAID is a virtual filesystem, so applist
-- reads the source through vfs and compiles it with loadstring.
return function(ctx)
  local order = {
    console = 1,
    files = 2,
    editor = 3,
    paint = 4,
    animator = 5,
    store = 6,
    browser = 7,
    calc = 8,
    disks = 9,
    monitor = 10,
    jukebox = 11,
    printer = 12,
    board = 13,
    mail = 14,
    drop = 15,
    server = 16,
    webhost = 17,
    settings = 18,
    accounts = 19,
  }

  local apps = {}
  local builtinKeys = {}
  local loader = loadstring or load
  local names = fs.list(ctx.root .. "/apps") or {}
  table.sort(names)

  for _, file in ipairs(names) do
    local key = file:match("^([%w_%-]+)%.lua$")
    if key and (key ~= "accounts" or (ctx.account and ctx.account.admin)) then
      local ok, app = pcall(dofile, ctx.root .. "/apps/" .. file)
      if ok and type(app) == "table" and type(app.run) == "function" then
        app.key = key
        builtinKeys[key] = true
        apps[#apps + 1] = app
      end
    end
  end

  -- Apps the signed-in account installed in its own folder. A user file never
  -- shadows a built-in app with the same name.
  local key = ctx.account and tostring(ctx.account.key or "") or ""
  if key ~= "" then
    local ok, vfs = pcall(function()
      return dofile(ctx.root .. "/lib/vfs.lua")(ctx)
    end)
    if ok and vfs then
      local folder = "/raid/users/" .. key .. "/apps"
      local listOk, userFiles = pcall(vfs.list, folder)
      if not listOk or type(userFiles) ~= "table" then userFiles = {} end
      table.sort(userFiles)
      for _, file in ipairs(userFiles) do
        local name = file:match("^([%w_%-]+)%.lua$")
        if name and not builtinKeys[name] then
          local openOk, handle = pcall(vfs.open, folder .. "/" .. file, "r")
          if openOk and handle then
            local readOk, source = pcall(handle.readAll, handle)
            pcall(handle.close, handle)
            if not readOk or type(source) ~= "string" then source = "" end
            local chunk = loader(source, "@" .. folder .. "/" .. file)
            if chunk then
              local loaded, app = pcall(chunk)
              if loaded and type(app) == "table" and type(app.name) == "string"
                and type(app.run) == "function" then
                app.key = name
                apps[#apps + 1] = app
              end
            end
          end
        end
      end
    end
  end

  table.sort(apps, function(a, b)
    local left = order[a.key] or 99
    local right = order[b.key] or 99
    if left ~= right then return left < right end
    return tostring(a.name) < tostring(b.name)
  end)

  return apps
end
]==],
  ["slate/lib/appstore.lua"] = [==[
-- slate/lib/appstore.lua : the catalogue and installer behind the Store app.
--
-- The catalogue is a Lua table hosted on GitHub. The Store app reads this
-- account's user folder and installs apps there; applist.lua then finds them
-- like any built-in app.
--
--   local store = dofile(root .. "/lib/appstore.lua")
--   local catalogue, url, err = store.load(vfs, root .. "/data/store.txt")
--   store.install(ctx, catalogue.apps[1], url)

local M = {}

local MAX_APP = 200 * 1024

local function trim(value)
  return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function readConfig(vfs, path)
  local handle, err = vfs.open(path, "r")
  if not handle then return nil, err end
  local text = handle.readAll() or ""
  handle.close()
  for line in text:gmatch("[^\n]+") do
    line = trim(line)
    if line ~= "" and line:sub(1, 1) ~= "#" then return line end
  end
  return nil, "the store address is empty"
end

function M.catalogUrl(vfs, path)
  local url, err = readConfig(vfs, path)
  if not url then return nil, err end
  if url:find("CHANGE_ME", 1, true) then
    return nil, "the store address still has CHANGE_ME in " .. tostring(path)
  end
  return url
end

local function fetch(url)
  local http = _G.http
  if not http or type(http.get) ~= "function" then
    return nil, "the http API is disabled in ComputerCraft"
  end

  local ok, response = pcall(http.get, url)
  if not ok then return nil, tostring(response) end
  if not response then return nil, "the server did not answer" end

  local code = 200
  if type(response.getResponseCode) == "function" then
    local answered, value = pcall(response.getResponseCode, response)
    if answered then code = tonumber(value) or code end
  end
  local body = response.readAll and response.readAll() or nil
  if type(response.close) == "function" then response.close() end

  if code ~= 200 then return nil, "the server answered " .. tostring(code) end
  if type(body) ~= "string" then return nil, "the server sent no text" end
  return body
end

function M.resolve(catalogUrl, file)
  if tostring(file):match("^https?://") then return file end
  local base = tostring(catalogUrl):match("^(.*)/[^/]*$") or ""
  return base .. "/" .. tostring(file):gsub("^/", "")
end

function M.parseCatalog(text)
  local loader = loadstring or load
  local chunk, err = loader(text, "@store-index")
  if not chunk then return nil, "the catalogue is not valid Lua: " .. tostring(err) end
  local ok, catalogue = pcall(chunk)
  if not ok then return nil, "the catalogue crashed: " .. tostring(catalogue) end
  if type(catalogue) ~= "table" or type(catalogue.apps) ~= "table" then
    return nil, "the catalogue has no apps table"
  end

  local seen = {}
  for _, app in ipairs(catalogue.apps) do
    if type(app) ~= "table" or type(app.id) ~= "string"
      or not app.id:match("^[a-z0-9][a-z0-9_%-]*$") then
      return nil, "the catalogue has an app with a bad id"
    end
    if seen[app.id] then return nil, "the catalogue repeats " .. app.id end
    seen[app.id] = true
    if type(app.name) ~= "string" or app.name == "" then
      return nil, "the catalogue is missing a name for " .. app.id
    end
    if type(app.file) ~= "string" or app.file == "" then
      return nil, "the catalogue is missing a file for " .. app.id
    end
  end

  return catalogue
end

function M.load(vfs, configPath)
  local url, err = M.catalogUrl(vfs, configPath)
  if not url then return nil, nil, err end
  local text, fetchErr = fetch(url)
  if not text then return nil, url, fetchErr end
  local catalogue, parseErr = M.parseCatalog(text)
  if not catalogue then return nil, url, parseErr end
  return catalogue, url
end

function M.userFolder(ctx)
  local key = ctx.account and tostring(ctx.account.key or "") or ""
  if key == "" then return nil, "sign in before using the Store" end
  return "/raid/users/" .. key .. "/apps"
end

function M.installed(ctx, vfs)
  local folder = M.userFolder(ctx)
  if not folder then return {} end
  local found = {}
  for _, file in ipairs(vfs.list(folder) or {}) do
    local id = file:match("^([%w_%-]+)%.lua$")
    if id then found[id] = true end
  end
  return found
end

function M.install(ctx, app, catalogUrl, vfs)
  local folder, why = M.userFolder(ctx)
  if not folder then return nil, why end
  if type(app) ~= "table" or type(app.id) ~= "string"
    or not app.id:match("^[a-z0-9][a-z0-9_%-]*$") then
    return nil, "that app has no usable id"
  end
  if type(app.file) ~= "string" or app.file == "" then
    return nil, "that app has no file to download"
  end
  if fs.exists(ctx.root .. "/apps/" .. app.id .. ".lua") then
    return nil, "that name belongs to a built-in app"
  end

  vfs = vfs or dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local source, err = fetch(M.resolve(catalogUrl, app.file))
  if not source then return nil, err end
  if #source == 0 then return nil, "the app file is empty" end
  if #source > MAX_APP then return nil, "the app file is too large" end

  if app.size and tonumber(app.size) and #source ~= tonumber(app.size) then
    return nil, "the app file is the wrong size"
  end
  if app.checksum and ctx.util and ctx.util.checksum
    and ctx.util.checksum(source) ~= tostring(app.checksum) then
    return nil, "the app file checksum does not match"
  end

  local loader = loadstring or load
  local chunk, compileErr = loader(source, "@" .. app.id)
  if not chunk then return nil, "the app is not valid Lua: " .. tostring(compileErr) end

  if not vfs.isDir(folder) then
    local made, makeErr = vfs.makeDir(folder)
    if not made then return nil, makeErr or "the apps folder could not be made" end
  end

  local target = folder .. "/" .. app.id .. ".lua"
  local temporary = target .. ".part"
  local handle, openErr = vfs.open(temporary, "w")
  if not handle then return nil, openErr or "the app could not be written" end
  handle.write(source)
  handle.close()
  if vfs.lastWriteError then
    local writeErr = vfs.lastWriteError
    vfs.lastWriteError = nil
    pcall(vfs.delete, temporary)
    return nil, writeErr
  end
  if vfs.getSize(temporary) ~= #source then
    pcall(vfs.delete, temporary)
    return nil, "the app was not written completely"
  end

  local moved, moveErr = vfs.move(temporary, target)
  if not moved then
    pcall(vfs.delete, temporary)
    return nil, moveErr or "the app could not be moved into place"
  end

  if ctx.reloadApps then pcall(ctx.reloadApps) end
  return true
end

function M.uninstall(ctx, id, vfs)
  if type(id) ~= "string" or not id:match("^[a-z0-9][a-z0-9_%-]*$") then
    return nil, "that app has no usable id"
  end
  if fs.exists(ctx.root .. "/apps/" .. id .. ".lua") then
    return nil, "built-in apps cannot be removed"
  end

  local folder, why = M.userFolder(ctx)
  if not folder then return nil, why end
  vfs = vfs or dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local target = folder .. "/" .. id .. ".lua"
  if not vfs.exists(target) then return nil, "that app is not installed" end

  local removed, deleteErr = vfs.delete(target)
  if not removed then return nil, deleteErr or "the app could not be removed" end
  if ctx.reloadApps then pcall(ctx.reloadApps) end
  return true
end

return M
]==],
  ["slate/lib/bases.lua"] = [==[
-- slate/lib/bases.lua : number bases and Minecraft stack arithmetic.
--
-- The calculator shows the same number in base 10, 16, 2 or 64. Base 64 is
-- the one players use for stacks (64 items per stack), and the digits run
-- 0-9 A-Z a-z + / so every digit is one character on screen.
local bases = {}

bases.DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"

-- A number as text in `base` (2..64), integers only, with a leading minus.
function bases.encode(value, base)
  local number = math.floor(tonumber(value) or 0)
  base = math.floor(tonumber(base) or 10)
  if base < 2 then base = 2 end
  if base > 64 then base = 64 end

  local negative = number < 0
  if negative then number = -number end

  local digits = {}
  repeat
    local remainder = number % base
    digits[#digits + 1] = bases.DIGITS:sub(remainder + 1, remainder + 1)
    number = math.floor(number / base)
  until number == 0

  local out = {}
  for index = #digits, 1, -1 do out[#out + 1] = digits[index] end
  return (negative and "-" or "") .. table.concat(out)
end

-- The number a piece of text means in `base`, or nil if a digit is wrong.
-- Hex accepts lower case as well, and a leading minus is allowed.
function bases.decode(text, base)
  base = math.floor(tonumber(base) or 10)
  if base < 2 or base > 64 then return nil end

  local clean = tostring(text or ""):gsub("%s+", "")
  local negative = false
  if clean:sub(1, 1) == "-" then
    negative = true
    clean = clean:sub(2)
  end
  if clean == "" then return nil end

  local value = 0
  for index = 1, #clean do
    local char = clean:sub(index, index)
    -- Hex is case blind, so both "ff" and "FF" mean 255. Base 64 uses both
    -- cases as different digits, so it stays exact.
    if base <= 16 then char = char:upper() end
    local digit = bases.DIGITS:find(char, 1, true)
    if not digit then return nil end
    digit = digit - 1
    if digit >= base then return nil end
    value = value * base + digit
  end
  return negative and -value or value
end

-- Items into stacks and shulker boxes. A stack is 64 items, a shulker box
-- holds 27 stacks and a double chest 54, which is what building maths needs.
function bases.stacks(value)
  local items = math.floor(math.abs(tonumber(value) or 0))
  local stacks = math.floor(items / 64)
  local leftover = items % 64
  local boxes = math.floor(stacks / 27)
  local loose = stacks % 27
  local chests = math.floor(stacks / 54)
  local chestLoose = stacks % 54
  return {
    items = items,
    stacks = stacks,
    leftover = leftover,
    boxes = boxes,
    boxStacks = loose,
    chests = chests,
    chestStacks = chestLoose,
  }
end

-- How many items a redstone signal of 0..15 carries over 255 (a comparator
-- reading a container), and back again.
function bases.signal(items)
  local value = math.floor(tonumber(items) or 0)
  if value < 0 then value = 0 end
  if value > 255 then value = 255 end
  return math.floor(value * 15 / 255 + 0.5)
end

function bases.fromSignal(strength)
  local value = math.floor(tonumber(strength) or 0)
  if value < 0 then value = 0 end
  if value > 15 then value = 15 end
  return math.ceil(value * 255 / 15)
end

return bases
]==],
  ["slate/lib/checks.lua"] = [==[
-- slate/lib/checks.lua : build the boot report shown by Slate OS.
-- Entries carry a tone: "bad" (red), "good" (yellow), "header", "plain"
-- or "muted" (grey).
local checks = {}

local REQUIRED = {
  "boot.lua",
  "main.lua",
  "lib/util.lua",
  "lib/ui.lua",
  "lib/sha256.lua",
  "lib/pool.lua",
  "lib/accounts.lua",
  "lib/login.lua",
  "lib/checks.lua",
  "lib/screen.lua",
  "lib/gui.lua",
  "lib/userconfig.lua",
  "lib/applist.lua",
  "lib/appstore.lua",
  "lib/spell.lua",
  "lib/luacomplete.lua",
  "lib/textedit.lua",
  "lib/luasyntax.lua",
  "lib/vfs.lua",
  "lib/paint.lua",
  "lib/paintanim.lua",
  "lib/raidaccess.lua",
  "lib/raidpath.lua",
  "lib/web.lua",
  "lib/services.lua",
  "lib/hosting.lua",
  "lib/bases.lua",
  "lib/circle.lua",
  "data/words.txt",
  "data/store.txt",
  "sites/index.txt",
  "sites/news.txt",
  "sites/help.txt",
  "apps/console.lua",
  "apps/store.lua",
  "apps/settings.lua",
  "apps/files.lua",
  "apps/editor.lua",
  "apps/paint.lua",
  "apps/animator.lua",
  "apps/disks.lua",
  "apps/monitor.lua",
  "apps/jukebox.lua",
  "apps/printer.lua",
  "apps/accounts.lua",
  "apps/browser.lua",
  "apps/webhost.lua",
  "apps/server.lua",
  "apps/board.lua",
  "apps/mail.lua",
  "apps/drop.lua",
  "apps/calc.lua",
}

local function safe(call, ...)
  local ok, value = pcall(call, ...)
  if ok then return value end
  return nil
end

function checks.build(ctx)
  local util = ctx.util
  local entries = {}
  local warnings = {}

  local function line(text, tone)
    entries[#entries + 1] = { text = text, tone = tone or "plain" }
  end
  local function header(text)
    entries[#entries + 1] = { text = text, tone = "header" }
  end
  local function warn(text)
    warnings[#warnings + 1] = text
  end

  -- ------------------------------------------------------- system files
  local present, missing = 0, {}
  for _, file in ipairs(REQUIRED) do
    if fs.exists(ctx.root .. "/" .. file) then
      present = present + 1
    else
      missing[#missing + 1] = file
      warn("missing system file: " .. ctx.root .. "/" .. file)
    end
  end

  -- -------------------------------------------------------- peripherals
  local names = peripheral.getNames()
  local peripheralLines = {}
  local absent = {}
  local hasDrive = false

  for _, name in ipairs(names) do
    local kinds = peripheral.getType(name)
    local kind = type(kinds) == "table" and table.concat(kinds, "/") or tostring(kinds)
    local wrapped = safe(peripheral.wrap, name)
    local detail, tone = nil, "good"

    if kind == "drive" then
      hasDrive = true
      local mount = wrapped and safe(wrapped.getMountPath)
      if mount then
        local label = wrapped and safe(wrapped.getDiskLabel)
        local capacity = (fs.getCapacity and fs.getCapacity(mount)) or 0
        detail = string.format("floppy at %s   %s free of %s%s", mount,
          util.formatBytes(fs.getFreeSpace(mount)), util.formatBytes(capacity),
          label and (", label '" .. label .. "'") or "")
      else
        detail = "no floppy disk inserted"
        tone = "bad"
        warn("drive '" .. name .. "' has no floppy disk inserted")
      end

    elseif kind == "monitor" then
      local okSize, width, height = pcall(function() return wrapped.getSize() end)
      if okSize and type(width) == "number" then
        detail = string.format("monitor %dx%d   status board", width, height or 0)
      else
        detail = "monitor   status board"
      end

    elseif kind == "speaker" then
      detail = "speaker   jukebox"

    elseif kind == "printer" then
      local paper = wrapped and safe(wrapped.getPaperLevel)
      local ink = wrapped and safe(wrapped.getInkLevel)
      detail = string.format("printer   paper %s, ink %s", tostring(paper or "?"), tostring(ink or "?"))

    elseif kind == "modem" then
      local wireless = wrapped and safe(wrapped.isWireless)
      detail = "modem (" .. (wireless and "wireless" or "wired") .. ")   Slate Web hosting and browsing"
      tone = "good"

    else
      detail = kind .. "   not used by Slate"
      tone = "muted"
    end

    peripheralLines[#peripheralLines + 1] = {
      text = string.format("%-9s %-8s %s", name, kind, detail),
      tone = tone,
    }
  end

  if not hasDrive then
    warn("no disk drives attached - the RAID needs at least one")
  end
  if not util.findPeripherals("monitor")[1] then absent[#absent + 1] = "monitor not attached   the status board is unavailable" end
  if not util.findPeripherals("speaker")[1] then absent[#absent + 1] = "speaker not attached   the jukebox is unavailable" end
  if not util.findPeripherals("printer")[1] then absent[#absent + 1] = "printer not attached   printing is unavailable" end

  -- ------------------------------------------------------------ storage
  local storage = {}
  local disk = ctx.disk
  if disk then
    local usage = disk:usage()
    storage[#storage + 1] = string.format("pool '%s'   %d/%d members online   mirror %d   chunk %s",
      disk.name, usage.online, usage.members, disk.mirror, util.formatBytes(disk.chunkSize))
    storage[#storage + 1] = string.format("%d files, %d chunks   %s free, %s usable",
      usage.files, usage.chunks, util.formatBytes(usage.free), util.formatBytes(usage.usable))
    if usage.online < usage.members then
      warn(string.format("storage degraded: %d of %d members online", usage.online, usage.members))
    end
    if usage.free < 64 * 1024 then
      warn("storage nearly full: " .. util.formatBytes(usage.free) .. " free - add a drive and balance")
    end
  else
    warn("no storage pool - format the drives in Disks & RAID")
  end

  -- ------------------------------------------------------------- report
  header("summary")
  line("")
  if #warnings == 0 then
    line("  no warnings")
  else
    for _, message in ipairs(warnings) do
      line("  ! " .. message, "bad")
    end
  end
  line("")

  header("system files")
  line(string.format("  %d of %d files present", present, #REQUIRED), #missing > 0 and "bad" or "plain")
  for _, file in ipairs(missing) do
    line("  missing   " .. file, "bad")
  end
  line("")

  header("peripherals")
  if #peripheralLines == 0 then
    line("  none attached", "bad")
  else
    for _, item in ipairs(peripheralLines) do
      line("  " .. item.text, item.tone)
    end
  end
  for _, note in ipairs(absent) do
    line("  " .. note, "muted")
  end
  line("")

  header("storage")
  if #storage == 0 then
    line("  no pool", "bad")
  else
    for _, text in ipairs(storage) do line("  " .. text) end
  end

  return entries, warnings
end

return checks
]==],
  ["slate/lib/circle.lua"] = [==[
-- slate/lib/circle.lua : block circles for builders.
--
-- A circle drawn in blocks has to be made of whole blocks, so the outline is
-- worked out from the middle of each block. Odd diameters have one centre
-- block; even diameters have a two-by-two centre instead.
local circle = {}

-- Rows of "#" (outline), "." (filled inside) and " " (outside), plus counts.
-- `diameter` is in blocks, and the plot is diameter x diameter.
function circle.plot(diameter)
  local size = math.floor(tonumber(diameter) or 1)
  if size < 1 then size = 1 end
  if size > 64 then size = 64 end

  local radius = size / 2
  local inside = {}
  for y = 1, size do
    inside[y] = {}
    for x = 1, size do
      local dx = (x - 0.5) - radius
      local dy = (y - 0.5) - radius
      inside[y][x] = (dx * dx + dy * dy) <= (radius * radius)
    end
  end

  local function isInside(x, y)
    if x < 1 or y < 1 or x > size or y > size then return false end
    return inside[y][x]
  end

  local rows, edge, filled = {}, 0, 0
  for y = 1, size do
    local row = {}
    for x = 1, size do
      if inside[y][x] then
        filled = filled + 1
        local border = not (isInside(x - 1, y) and isInside(x + 1, y)
          and isInside(x, y - 1) and isInside(x, y + 1))
        if border then
          edge = edge + 1
          row[#row + 1] = "#"
        else
          row[#row + 1] = "."
        end
      else
        row[#row + 1] = " "
      end
    end
    rows[#rows + 1] = table.concat(row)
  end

  return rows, {
    diameter = size,
    radius = radius,
    edge = edge,
    filled = filled,
    centre = (size % 2 == 1) and "one centre block" or "a 2x2 centre",
  }
end

-- A short building note for the size, since a circle is only as round as the
-- number of blocks allows.
function circle.note(diameter)
  local size = math.max(1, math.floor(tonumber(diameter) or 1))
  if size % 2 == 0 then
    return string.format("even %d: lay out the 2x2 centre first, then work outwards", size)
  end
  return string.format("odd %d: one centre block, then rings of %d blocks or so",
    size, math.max(1, math.floor(size * math.pi / 4)))
end

return circle
]==],
  ["slate/lib/gui.lua"] = [==[
-- slate/lib/gui.lua : the Slate OS desktop and window manager.
--
-- Apps keep using `term` and `os.pullEvent`; while a window is running those
-- are proxied to that window's in-memory screen, so the same app runs in a
-- window without any changes.
--
--   local gui = dofile("slate/lib/gui.lua")(screen)
--   local outcome = gui.run(ctx)   -- "logout" / "shutdown" / "switch"

return function(screen)
  local gui = {}

  local TERM_METHODS = {
    "write", "clear", "clearLine", "setCursorPos", "getCursorPos",
    "setTextColor", "getTextColor", "setBackgroundColor", "getBackgroundColor",
    "getSize", "isColor", "setCursorBlink", "scroll", "getLine",
  }

  -- Only ASCII is used for the desktop chrome: box drawing characters are
  -- missing from some terminal font packs and render as stray letters.
  local ACCENTS = {
    blue = { edge = colors.lightBlue, bar = colors.blue },
    purple = { edge = colors.magenta, bar = colors.purple },
    green = { edge = colors.lime, bar = colors.green },
    orange = { edge = colors.orange, bar = colors.orange },
  }

  local BACKGROUNDS = {
    black = colors.black,
    navy = colors.blue,
    forest = colors.green,
  }

  -- One of these per window: the normal terminal methods, drawing into that
  -- window's buffer, plus `native` and `redirect` so it behaves like a terminal
  -- everywhere. It only becomes the global `term` while its own app is running
  -- (see WM:resume), so the real terminal is always in place when the window
  -- manager draws or when the program returns to the shell.
  local function windowTerm(surface, realTerm)
    local proxy = {}
    for _, name in ipairs(TERM_METHODS) do
      proxy[name] = function(...) return surface[name](surface, ...) end
    end
    proxy.native = function() return realTerm.native and realTerm.native() end
    proxy.redirect = function(target) return realTerm.redirect and realTerm.redirect(target) end
    return proxy
  end

  -- Five values, because some events carry that many (a modem message is
  -- side, channel, reply channel, message, distance).
  function gui.pullEvent(filter)
    while true do
      local event, a, b, c, d = coroutine.yield("pull")
      if filter == nil or event == filter then return event, a, b, c, d end
    end
  end

  function gui.pullEventRaw()
    return coroutine.yield("pull")
  end

  local WM = {}
  WM.__index = WM

  local function clamp(value, low, high)
    if high < low then return low end
    return math.max(low, math.min(value, high))
  end

  -- Lay out the task buttons that fit in `room` columns starting at `offset`.
  -- Returns the offset really used and the buttons, whose x1/x2 are relative
  -- to the strip. Scrolling never stops past the last page, so the strip
  -- cannot scroll into empty space; nothing is ever dropped.
  function gui.fitTasks(labels, room, offset)
    if #labels == 0 or room < 1 then return 1, {} end

    local function layout(start)
      local buttons, cursor = {}, 1
      for index = start, #labels do
        local width = #labels[index]
        if cursor + width - 1 > room then break end
        buttons[#buttons + 1] = { index = index, x1 = cursor, x2 = cursor + width - 1 }
        cursor = cursor + width + 1
      end
      return buttons
    end

    offset = clamp(tonumber(offset) or 1, 1, #labels)
    local maxOffset = #labels
    for start = 1, #labels do
      local page = layout(start)
      if page[#page] and page[#page].index == #labels then
        maxOffset = start
        break
      end
    end
    if offset > maxOffset then offset = maxOffset end
    return offset, layout(offset)
  end

  local function truncate(text, width)
    text = tostring(text or "")
    if #text <= width then return text end
    if width <= 0 then return "" end
    return text:sub(1, width)
  end

  -- ------------------------------------------------------------ lifecycle

  function WM:setup(ctx)
    self.ctx = ctx
    self.width, self.height = term.getSize()
    self.frame = screen.new(self.width, self.height)
    self.windows = {}
    self.dirty = true
    self.menuOpen = false
    self.menuIndex = 1
    self.menuTop = 1
    self.menuItems = {}
    self.menuRects = {}
    self.shortcutRects = {}
    self.drag = nil
    self.outcome = nil
    self.clockTimer = os.startTimer(30)
    self.poolLine = ""
    self.taskOffset = 1
    self.taskButtons = {}
    self.taskArrows = nil

    self.realTerm = term

    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if disk then
      local usage = disk:usage()
      self.poolLine = string.format("RAID %d files, %s free, mirror %d",
        usage.files, ctx.util.formatBytes(usage.free), disk.mirror)
    end

    ctx.settingsChanged = false
    -- Apps in windows skip their own blue title bar: the window has one.
    if ctx.ui then ctx.ui.inWindow = true end
    self:loadConfig()

    self.apps = (ctx.applist and ctx.applist(ctx)) or {}

    -- Lets an app open another one in its own window (Files -> Editor).
    ctx.openWindow = function(key, arg)
      local app = self:findApp(key)
      if app then self:launch(app, arg) end
    end

    -- The Store installs and removes apps while the desktop is running.
    ctx.reloadApps = function()
      self.apps = (ctx.applist and ctx.applist(ctx)) or {}
    end

    -- Settings can ask for the desktop to be repainted straight away.
    ctx.redrawDesktop = function()
      ctx.settingsChanged = false
      self:loadConfig()
      self.taskOffset = 1
      self.dirty = true
    end
  end

  -- Load the signed in account's own settings file. Never shared between
  -- accounts: the file is named after the account and records its owner.
  function WM:loadConfig()
    local config = self.ctx.userconfig
    self.config = (config and self.ctx.account
      and config.load(self.ctx.disk, self.ctx.account.key))
      or (config and config.defaults())
      or { shortcuts = {}, clock24 = true, background = "black", header = true, accent = "blue" }
    self.accent = ACCENTS[self.config.accent] or ACCENTS.blue
    self.headerRows = self.config.header and 4 or 2
  end

  function gui.run(ctx)
    local self = setmetatable({}, WM)
    local ok, err = pcall(function()
      self:setup(ctx)
      self:loop()
    end)

    if ctx.openWindow then ctx.openWindow = nil end
    if ctx.reloadApps then ctx.reloadApps = nil end
    if ctx.redrawDesktop then ctx.redrawDesktop = nil end
    if ctx.ui then ctx.ui.inWindow = false end
    if self.realTerm then term = self.realTerm end
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    if term.setCursorBlink then term.setCursorBlink(false) end
    term.clear()
    term.setCursorPos(1, 1)

    if not ok then error(err, 0) end
    return self.outcome
  end

  function WM:loop()
    self:render()
    while not self.outcome do
      local event, a, b, c, d = os.pullEventRaw()
      if event == "terminate" then
        self.outcome = "logout"
      elseif event == "mouse_click" then
        self:onClick(a, b, c)
      elseif event == "mouse_drag" then
        self:onDrag(a, b, c)
      elseif event == "mouse_up" then
        self.drag = nil
      elseif event == "key" then
        self:onKey(a)
      elseif event == "mouse_scroll" then
        if self.menuOpen then
          -- The start menu scrolls with the wheel like any other list.
          self:moveMenu(a == 1 and -1 or 1)
        elseif c == self.height and self.taskArrows then
          self:scrollTasks(a == 1 and -1 or 1)
        else
          -- Scroll the window under the pointer, not just the focused one.
          local win = self:windowUnder(b, c) or self:top()
          if win then self:resume(win, event, a, b - win.x, c - win.y) end
        end
      elseif event == "char" or event == "paste" then
        local win = self:top()
        if win then self:resume(win, event, a, b, c) end
      else
        -- Peripheral events (modem messages, timers...) can carry a fifth
        -- value; pass everything through so the Web apps can hear the network.
        -- Even a minimised window hears the network and its own timers, so a
        -- minimised Slate Server goes on hosting. It draws into its hidden
        -- screen; the desktop simply does not show it.
        for _, win in ipairs(self.windows) do
          self:resume(win, event, a, b, c, d)
        end
      end
      if event == "timer" and a == self.clockTimer then
        self.clockTimer = os.startTimer(30)
      end
      -- Settings saved by the app while it is open apply on this pass.
      if self.ctx.settingsChanged then
        self.ctx.settingsChanged = false
        self:loadConfig()
      end
      self.dirty = true
      self:render()
    end
  end

  -- -------------------------------------------------------------- windows

  function WM:top()
    for index = #self.windows, 1, -1 do
      if not self.windows[index].minimized then return self.windows[index] end
    end
  end

  function WM:windowUnder(x, y)
    for index = #self.windows, 1, -1 do
      local win = self.windows[index]
      if not win.minimized and x >= win.x and x < win.x + win.w and y >= win.y and y < win.y + win.h then
        return win
      end
    end
  end

  function WM:focus(win)
    if not win then return end
    win.minimized = false
    for index, other in ipairs(self.windows) do
      if other == win then
        table.remove(self.windows, index)
        break
      end
    end
    self.windows[#self.windows + 1] = win
    self.dirty = true
  end

  function WM:remove(win)
    for index, other in ipairs(self.windows) do
      if other == win then
        table.remove(self.windows, index)
        break
      end
    end
    win.co = nil
    -- An app may have formatted or grown the pool; later windows need the
    -- current index, not the one from before it ran.
    self.ctx.disk = self.ctx.pool.open(self.ctx.config.poolName) or self.ctx.disk
    self.dirty = true
  end

  function WM:resume(win, ...)
    if not win or not win.co then return end
    if coroutine.status(win.co) == "dead" then return end
    -- Swap the window's terminal in for the slice in which the app runs, then
    -- put the real one back before anything else touches the screen.
    local realTerm, realPull, realPullRaw = term, os.pullEvent, os.pullEventRaw
    term = win.term
    os.pullEvent = gui.pullEvent
    os.pullEventRaw = gui.pullEventRaw
    local ok, err = coroutine.resume(win.co, ...)
    term, os.pullEvent, os.pullEventRaw = realTerm, realPull, realPullRaw
    if not ok then
      win.co = nil
      win.screen:setBackgroundColor(colors.black)
      win.screen:clear()
      win.screen:setTextColor(colors.red)
      win.screen:setCursorPos(1, 1)
      win.screen:write("this app crashed:\n" .. tostring(err))
    elseif coroutine.status(win.co) == "dead" then
      self:remove(win)
    end
    self.dirty = true
  end

  function WM:close(win)
    if win.closing then return end
    win.closing = true
    for _ = 1, 4 do
      if not win.co or coroutine.status(win.co) == "dead" then break end
      self:resume(win, "key", 1)
    end
    self:remove(win)
  end

  function WM:minimize(win)
    if not win then return end
    win.minimized = true
    self.dirty = true
  end

  function WM:toggleFullscreen(win)
    if not win then return end
    if win.fullscreen then
      win.x, win.y, win.w, win.h = win.saved.x, win.saved.y, win.saved.w, win.saved.h
      win.saved = nil
      win.fullscreen = false
    else
      win.saved = { x = win.x, y = win.y, w = win.w, h = win.h }
      win.x, win.y = 1, 1
      win.w, win.h = self.width, self.height - 1
      win.fullscreen = true
    end
    win.screen:resize(win.w - 2, win.h - 2)
    self:focus(win)
  end

  function WM:launch(app, arg)
    if not app then return end
    self.ctx.disk = self.ctx.pool.open(self.ctx.config.poolName) or self.ctx.disk
    local width = math.min(app.guiWidth or 38, self.width)
    local height = math.min(app.guiHeight or 15, self.height - 1)
    if width < 10 then width = self.width end
    if height < 5 then height = self.height - 1 end
    local offset = (#self.windows % 5) * 2
    local x = clamp(3 + offset, 1, self.width - width + 1)
    local y = clamp(2 + (#self.windows % 3), 1, self.height - height)

    local win = {
      title = app.name,
      app = app,
      screen = screen.new(width - 2, height - 2),
      x = x, y = y, w = width, h = height,
      minimized = false,
      fullscreen = false,
      co = coroutine.create(function() app.run(self.ctx, arg) end),
    }
    win.term = windowTerm(win.screen, self.realTerm)
    self.windows[#self.windows + 1] = win
    self.menuOpen = false
    self:focus(win)
    self:resume(win)
  end

  function WM:findApp(key)
    for _, app in ipairs(self.apps) do
      if app.key == key then return app end
    end
  end

  -- ----------------------------------------------------------------- menu

  function WM:menuEntries()
    local entries = {}
    for _, app in ipairs(self.apps) do
      entries[#entries + 1] = {
        kind = "app",
        label = tostring(app.name),
        hint = tostring(app.description or ""),
        action = function() self:launch(app) end,
      }
    end

    -- Pin the app you were just using straight from the menu.
    local focused = self:top()
    if focused and focused.app and self.ctx.userconfig and self.ctx.account then
      local config = self.ctx.userconfig
      local key = focused.app.key
      local pinned = config.hasShortcut(self.config, key)
      entries[#entries + 1] = {
        kind = "action",
        label = (pinned and "Remove " or "Add ") .. focused.app.name .. " shortcut",
        hint = "desktop",
        action = function()
          if pinned then
            config.removeShortcut(self.config, key)
          else
            config.addShortcut(self.config, key)
          end
          config.save(self.ctx.disk, self.ctx.account.key, self.config)
          self.dirty = true
        end,
      }
    end

    entries[#entries + 1] = { kind = "sep" }
    entries[#entries + 1] = {
      kind = "action", label = "Shell mode", hint = "full screen menu",
      action = function() self.outcome = "mode" end,
    }
    entries[#entries + 1] = {
      kind = "action", label = "Sign out", hint = "",
      action = function() self.outcome = "logout" end,
    }
    entries[#entries + 1] = {
      kind = "action", label = "Shut down", hint = "",
      action = function() self.outcome = "shutdown" end,
    }
    return entries
  end

  function WM:openMenu()
    self.menuItems = self:menuEntries()
    -- Reopen on the row you left, not back at the top. Separators and a
    -- shorter menu both fall back to the first row.
    local index = clamp(self.menuIndex or 1, 1, math.max(1, #self.menuItems))
    if not self.menuItems[index] or self.menuItems[index].kind == "sep" then index = 1 end
    self.menuIndex = index
    self.menuTop = 1
    self.menuOpen = true
    self.dirty = true
  end

  -- Move the menu selection, skipping the separator rows.
  function WM:moveMenu(step)
    local count = #self.menuItems
    if count == 0 then return end
    local index = self.menuIndex
    for _ = 1, count do
      index = ((index - 1 + step) % count) + 1
      if self.menuItems[index].kind ~= "sep" then break end
    end
    self.menuIndex = index
  end

  function WM:onKey(code)
    local K = self.ctx.ui.keys
    if self.menuOpen then
      if code == K.up then
        self:moveMenu(-1)
      elseif code == K.down then
        self:moveMenu(1)
      elseif code == K.enter then
        local entry = self.menuItems[self.menuIndex]
        if entry and entry.action then
          self.menuOpen = false
          entry.action()
        end
      elseif code == K.escape or code == K.f9 then
        self.menuOpen = false
      end
      self.dirty = true
      return
    end

    local win = self:top()
    if code == K.f9 then
      self:openMenu()
    elseif code == K.f10 and win then
      self:close(win)
    elseif (code == K.f8 or code == K.f11) and win then
      self:minimize(win)
    elseif code == K.f12 and win then
      self:toggleFullscreen(win)
    elseif win then
      self:resume(win, "key", code)
    end
  end

  -- ---------------------------------------------------------------- mouse

  -- One notch of the taskbar moves one window; so do the arrow buttons.
  function WM:scrollTasks(step)
    if #self.windows == 0 then return end
    local offset = clamp((self.taskOffset or 1) + step, 1, #self.windows)
    if offset ~= self.taskOffset then
      self.taskOffset = offset
      self.dirty = true
    end
  end

  function WM:onClick(button, x, y)
    if button ~= 1 then return end

    if self.menuOpen then
      for _, item in ipairs(self.menuRects) do
        if y == item.y and x >= item.x1 and x <= item.x2 then
          self.menuOpen = false
          item.entry.action()
          return
        end
      end
      self.menuOpen = false
      return
    end

    if y == self.height and self.slateButton then
      if x >= self.slateButton.x1 and x <= self.slateButton.x2 then
        self:openMenu()
        return
      end
      for _, arrow in ipairs(self.taskArrows or {}) do
        if arrow.on and x >= arrow.x1 and x <= arrow.x2 then
          self:scrollTasks(arrow.dir)
          return
        end
      end
      for _, task in ipairs(self.taskButtons or {}) do
        if x >= task.x1 and x <= task.x2 then
          self:focus(task.win)
          return
        end
      end
      return
    end

    for index = #self.windows, 1, -1 do
      local win = self.windows[index]
      if not win.minimized and x >= win.x and x < win.x + win.w and y >= win.y and y < win.y + win.h then
        self:focus(win)
        if y == win.y then
          if x >= win.x + win.w - 4 and x <= win.x + win.w - 2 then
            self:close(win)
          elseif x >= win.x + win.w - 12 and x <= win.x + win.w - 10 then
            self:minimize(win)
          elseif x >= win.x + win.w - 8 and x <= win.x + win.w - 6 then
            self:toggleFullscreen(win)
          else
            self.drag = { win = win, dx = x - win.x, dy = y - win.y }
          end
        else
          local lx, ly = x - win.x, y - win.y
          if lx >= 1 and ly >= 1 then
            self:resume(win, "mouse_click", button, lx, ly)
          end
        end
        return
      end
    end

    for _, rect in ipairs(self.shortcutRects or {}) do
      if x >= rect.x1 and x <= rect.x2 and y >= rect.y1 and y <= rect.y2 then
        local app = self:findApp(rect.key)
        if app then self:launch(app) end
        return
      end
    end
  end

  function WM:onDrag(button, x, y)
    if button ~= 1 or not self.drag then return end
    local win = self.drag.win
    if win.fullscreen then return end
    win.x = clamp(x - self.drag.dx, 1, self.width - win.w + 1)
    win.y = clamp(y - self.drag.dy, 1, self.height - 1 - win.h + 1)
    self.dirty = true
  end

  -- --------------------------------------------------------------- render

  function WM:put(x, y, text, fg, bg)
    if x < 1 or y < 1 or x > self.width or y > self.height then return end
    self.frame:setCell(x, y, text, fg, bg)
  end

  function WM:writeAt(x, y, text, fg, bg)
    for index = 1, #text do
      self:put(x + index - 1, y, text:sub(index, index), fg, bg)
    end
  end

  function WM:drawWindow(win)
    local x, y, w, h = win.x, win.y, win.w, win.h
    local focused = self:top() == win
    local edge = focused and self.accent.edge or colors.gray
    local barBg = focused and self.accent.bar or colors.gray

    -- Title bar: one clean bar with the name on the left and the buttons on
    -- the right, then '+' corners so the frame reads as a rectangle.
    for index = 1, w - 2 do self:put(x + index, y, " ", colors.white, barBg) end
    self:put(x, y, "+", edge, barBg)
    self:put(x + w - 1, y, "+", edge, barBg)
    self:writeAt(x + 2, y, truncate(win.title, math.max(1, w - 13)), colors.white, barBg)
    self:writeAt(x + w - 12, y, "[-]", colors.white, barBg)          -- minimise
    self:writeAt(x + w - 8, y, win.fullscreen and "[o]" or "[+]", colors.white, barBg)
    self:writeAt(x + w - 4, y, "[x]", colors.white, barBg)

    for row = 1, h - 2 do
      self:put(x, y + row, "|", edge, colors.black)
      self:put(x + w - 1, y + row, "|", edge, colors.black)
      for col = 1, w - 2 do
        local char, fg, bg = win.screen:cell(col, row)
        self:put(x + col, y + row, char, fg, bg)
      end
    end

    self:writeAt(x, y + h - 1, "+" .. string.rep("-", w - 2) .. "+", edge, colors.black)
  end

  function WM:drawTaskbar()
    local y = self.height
    for x = 1, self.width do self:put(x, y, " ", colors.white, colors.gray) end

    local slate = " Slate "
    self:writeAt(1, y, slate, colors.black, colors.lightGray)
    self.slateButton = { x1 = 1, x2 = #slate }

    local clock = self:clock()
    local clockX = self.width - #clock + 1
    self:writeAt(clockX, y, clock, colors.white, colors.gray)

    self.taskButtons = {}
    self.taskArrows = nil

    -- The strip runs from the Slate button to the clock. When the windows do
    -- not all fit it scrolls instead of dropping them, with a < or > button on
    -- either side that still has more.
    local stripLeft = #slate + 2
    local stripRight = clockX - 2
    local room = stripRight - stripLeft + 1

    local function makeLabels(maxWidth)
      local labels, needed = {}, 0
      for index, win in ipairs(self.windows) do
        labels[index] = " " .. truncate(win.title, math.max(1, maxWidth - 2)) .. " "
        needed = needed + #labels[index] + 1
      end
      return labels, math.max(0, needed - 1)
    end

    local widest = math.max(3, math.min(11, room))
    local labels, needed = makeLabels(widest)
    local arrows = needed > room and room >= widest + 6
    if arrows then room = room - 6 end
    widest = math.max(3, math.min(11, room))
    labels = makeLabels(widest)

    local offset, buttons = gui.fitTasks(labels, math.max(1, room), self.taskOffset or 1)
    self.taskOffset = offset

    local taskLeft = stripLeft + (arrows and 3 or 0)
    if arrows then
      local rightOn = #buttons > 0 and buttons[#buttons].index < #self.windows
      local function arrow(col, text, on)
        self:writeAt(col, y, text, on and colors.black or colors.gray,
          on and colors.lightGray or colors.gray)
      end
      arrow(stripLeft, " < ", offset > 1)
      arrow(stripRight - 2, " > ", rightOn)
      self.taskArrows = {
        { x1 = stripLeft, x2 = stripLeft + 2, dir = -1, on = offset > 1 },
        { x1 = stripRight - 2, x2 = stripRight, dir = 1, on = rightOn },
      }
    end

    for _, button in ipairs(buttons) do
      local win = self.windows[button.index]
      local label = labels[button.index]
      local x = taskLeft + button.x1 - 1
      local active = win == self:top() and not win.minimized
      self:writeAt(x, y, label, colors.white, active and colors.blue or colors.black)
      self.taskButtons[#self.taskButtons + 1] = { x1 = x, x2 = x + #label - 1, win = win }
    end
  end

  function WM:clock()
    local format = self.config.clock24 and "%H:%M" or "%I:%M %p"
    local ok, value = pcall(os.date, format)
    if ok and type(value) == "string" then return value end
    return os.date("%H:%M")
  end

  -- Desktop shortcuts: one bordered tile per pinned app, in a grid.
  function WM:drawShortcuts()
    self.shortcutRects = {}
    local apps = {}
    for _, key in ipairs(self.config.shortcuts or {}) do
      local app = self:findApp(key)
      if app then apps[#apps + 1] = app end
    end
    if #apps == 0 then return end

    local tileWidth = math.min(18, math.max(12, math.floor((self.width - 3) / 3)))
    local columns = math.max(1, math.floor((self.width - 2) / (tileWidth + 1)))
    local top = self.headerRows + 2
    for index, app in ipairs(apps) do
      local column = (index - 1) % columns
      local row = math.floor((index - 1) / columns)
      local x = 2 + column * (tileWidth + 1)
      local y = top + row * 3
      if y + 2 <= self.height - 1 then
        self:drawTile(app, x, y, tileWidth)
      end
    end
  end

  -- Shortcut tiles take the desktop's own background colour, border included,
  -- so they sit on the wallpaper instead of cutting black boxes into it.
  function WM:drawTile(app, x, y, width)
    local edge = self.accent.edge
    local bg = BACKGROUNDS[self.config.background] or colors.black
    self:writeAt(x, y, "+" .. string.rep("-", width - 2) .. "+", bg, bg)
    self:put(x, y + 1, "|", bg, bg)
    for col = 1, width - 2 do self:put(x + col, y + 1, " ", colors.white, bg) end
    self:writeAt(x + 2, y + 1, ">", edge, bg)
    self:writeAt(x + 4, y + 1, truncate(app.name, width - 6), colors.white, bg)
    self:put(x + width - 1, y + 1, "|", bg, bg)
    self:writeAt(x, y + 2, "+" .. string.rep("-", width - 2) .. "+", bg, bg)
    self.shortcutRects[#self.shortcutRects + 1] = {
      x1 = x, x2 = x + width - 1, y1 = y, y2 = y + 2, key = app.key,
    }
  end

  function WM:drawMenu()
    local entries = self.menuItems
    local width = math.min(44, self.width)
    local room = math.max(5, self.height - 2)          -- above the taskbar
    local visible = math.max(1, math.min(#entries, room - 4))
    local height = visible + 4
    local x = 1
    local y = math.max(1, self.height - height)

    local edge, bar = self.accent.edge, self.accent.bar
    local maxTop = math.max(1, #entries - visible + 1)
    if self.menuIndex < self.menuTop then self.menuTop = self.menuIndex end
    if self.menuIndex > self.menuTop + visible - 1 then self.menuTop = self.menuIndex - visible + 1 end
    if self.menuTop < 1 then self.menuTop = 1 end
    if self.menuTop > maxTop then self.menuTop = maxTop end

    -- top border and title bar
    self:writeAt(x, y, "+" .. string.rep("-", width - 2) .. "+", edge, colors.black)
    for col = 1, width - 2 do self:put(x + col, y + 1, " ", colors.white, bar) end
    self:put(x, y + 1, "|", edge, bar)
    self:put(x + width - 1, y + 1, "|", edge, bar)
    self:writeAt(x + 2, y + 1, "Slate OS", colors.white, bar)
    local clock = self:clock()
    if width - 4 - #clock >= 4 then
      self:writeAt(x + width - 1 - #clock, y + 1, clock, colors.white, bar)
    end
    self:writeAt(x, y + 2, "+" .. string.rep("-", width - 2) .. "+", colors.gray, colors.black)

    self.menuRects = {}
    for offset = 0, visible - 1 do
      local index = self.menuTop + offset
      local entry = entries[index]
      local row = y + 3 + offset
      self:put(x, row, "|", edge, colors.black)
      self:put(x + width - 1, row, "|", edge, colors.black)
      if entry.kind == "sep" then
        self:writeAt(x + 1, row, string.rep("-", width - 2), colors.gray, colors.black)
      else
        local active = index == self.menuIndex
        local fg = active and colors.black or colors.white
        local bg = active and colors.yellow or colors.black
        for col = 1, width - 2 do self:put(x + col, row, " ", fg, bg) end
        local label = truncate(entry.label, width - 6)
        self:writeAt(x + 3, row, label, fg, bg)
        local hint = tostring(entry.hint or "")
        local space = width - 9 - #label
        if hint ~= "" and space >= 8 then
          if #hint > space then
            hint = hint:sub(1, space - 2)
            local wordEnd = hint:match("^(.*)%s")
            if wordEnd and #wordEnd > 0 then hint = wordEnd end
            hint = hint .. ".."
          end
          self:writeAt(x + width - 2 - #hint, row, hint, active and colors.black or colors.gray, bg)
        end
        self.menuRects[#self.menuRects + 1] = {
          x1 = x + 1, x2 = x + width - 2, y = row, entry = entry,
        }
      end
    end

    self:writeAt(x, y + height - 1, "+" .. string.rep("-", width - 2) .. "+", edge, colors.black)
  end

  function WM:blit()
    local realTerm = self.realTerm
    for y = 1, self.height do
      local x = 1
      while x <= self.width do
        local _, fg, bg = self.frame:cell(x, y)
        local run = {}
        while x <= self.width do
          local char, cfg, cbg = self.frame:cell(x, y)
          if cfg ~= fg or cbg ~= bg then break end
          run[#run + 1] = char
          x = x + 1
        end
        realTerm.setCursorPos(x - #run, y)
        realTerm.setTextColor(fg)
        realTerm.setBackgroundColor(bg)
        realTerm.write(table.concat(run))
      end
    end

    local win = self:top()
    if win then
      realTerm.setCursorPos(win.x + win.screen.x, win.y + win.screen.y)
      if realTerm.setCursorBlink then realTerm.setCursorBlink(true) end
    else
      if realTerm.setCursorBlink then realTerm.setCursorBlink(false) end
      realTerm.setCursorPos(1, 1)
    end
  end

  -- A painting chosen in Settings becomes the desktop picture. It is drawn
  -- below the header and above the taskbar, so the chrome stays readable.
  function WM:drawWallpaper()
    local path = self.config.wallpaper
    if type(path) ~= "string" or path == "" then return end
    local key = tostring(self.ctx.account and self.ctx.account.key or "")
    local own = "users/" .. key .. "/"
    if path:sub(1, #own) ~= own and path:sub(1, 17) ~= "shared/paintings/" then return end

    local disk = self.ctx.disk
    local body = disk and disk:read(path)
    if not body then return end
    self.paintLib = self.paintLib
      or dofile((self.ctx.root or "/slate") .. "/lib/paint.lua")
    local canvas = self.paintLib.parse(body)
    if not canvas then return end

    local top = self.headerRows + 1
    local bottom = self.height - 1
    if bottom < top then return end
    local rows = bottom - top + 1
    for y = top, bottom do
      local sourceY = math.min(canvas.height,
        math.floor((y - top) * canvas.height / rows) + 1)
      for x = 1, self.width do
        local sourceX = math.min(canvas.width,
          math.floor((x - 1) * canvas.width / self.width) + 1)
        local char, colour = self.paintLib.get(canvas, sourceX, sourceY)
        self:put(x, y, char or " ", colour or colors.white, colors.black)
      end
    end
  end

  function WM:render()
    if not self.dirty then return end
    self.dirty = false

    local frame = self.frame
    local background = BACKGROUNDS[self.config.background] or colors.black
    local titleColour = background == colors.black and colors.lightBlue or colors.white
    local infoColour = background == colors.black and colors.gray or colors.lightGray

    frame:setBackgroundColor(background)
    frame:clear()
    self:drawWallpaper()
    frame:setTextColor(titleColour)
    frame:setCursorPos(2, 1)
    frame:write("Slate OS")
    frame:setTextColor(infoColour)
    frame:setCursorPos(2, 2)
    frame:write("signed in as " .. tostring(self.ctx.account and self.ctx.account.name or "?"))
    if self.config.header then
      frame:setCursorPos(2, 3)
      frame:write("F9 menu   F12 maximize   F8 minimize   F10 close")
      if self.poolLine ~= "" then
        frame:setCursorPos(2, 4)
        frame:write(self.poolLine)
      end
    end

    self:drawShortcuts()
    for _, win in ipairs(self.windows) do
      if not win.minimized then self:drawWindow(win) end
    end
    self:drawTaskbar()
    if self.menuOpen then self:drawMenu() end
    self:blit()
  end

  return gui
end
]==],
  ["slate/lib/hosting.lua"] = [==[
-- slate/lib/hosting.lua : what this account's computer is hosting right now.
--
-- The Slate Server writes one small file into the account's RAID folder while
-- it runs: users/<key>/hosted. The Webviewer and the service apps read it, so
-- on a single computer they can reach the server directly, without a modem
-- round trip (a computer never hears its own transmissions).
--
--   local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)
return function(ctx, util)
  local hosting = {}

  -- A dot name: the RAID browser hides dot files, so this stays out of the
  -- way while the server and the web apps can still read it.
  local function path(account)
    return "users/" .. tostring(account and account.key or "?") .. "/.hosted"
  end

  function hosting.save(disk, account, record)
    if not disk or not account or not account.key then return nil end
    record.updated = (os.epoch and os.epoch("utc")) or os.time()
    return disk:write(path(account), util.serialize(record))
  end

  -- With a session id, only that server's own marker is removed. Two server
  -- windows can then run without the one closing last wiping the other's
  -- marker, and a stale marker from an older session stays until its owner
  -- stops (or the next sign in clears it).
  function hosting.clear(disk, account, session)
    if not disk or not account or not account.key then return end
    if session then
      local current = hosting.load(disk, account)
      if current and current.session and current.session ~= session then return end
    end
    disk:delete(path(account))
    -- Older Slate versions wrote a visible "hosted" file; remove it too.
    disk:delete("users/" .. tostring(account.key) .. "/hosted")
  end

  function hosting.load(disk, account)
    if not disk or not account or not account.key then return nil end
    if disk.refresh then disk:refresh() end
    local text = disk:read(path(account))
    if not text then return nil end
    local record = util.unserialize(text)
    if type(record) ~= "table" or not record.server then return nil end
    if type(record.services) ~= "table" then record.services = {} end
    return record
  end

  -- True when this computer is hosting `service` for this account.
  function hosting.offers(disk, account, service)
    local record = hosting.load(disk, account)
    return record ~= nil and record.services[service] == true, record
  end

  return hosting
end
]==],
  ["slate/lib/login.lua"] = [==[
-- slate/lib/login.lua : the Slate OS sign in screen.
--
--   local account = login.run(ctx)   -- nil means shut down or leave
local login = {}

function login.setup(ctx)
  local ui, accounts = ctx.ui, ctx.accounts

  while true do
    ui.header("Slate OS  -  first run", "create the administrator account")
    local width = term.getSize()
    local info = ui.wrap("This account can create and remove other accounts. Leave the password empty for an account with no password.",
      math.max(10, width - 1))
    for index = 1, math.min(#info, 5) do
      ui.text(1, 2 + index, info[index], colors.lightGray, colors.black)
    end

    -- Start empty: the prompt appends, so a prefilled "admin" turned a typed
    -- name into "adminSteve" unless the player deleted it first.
    local name = ui.prompt("username:  (admin)", "")
    if not name then return nil end
    local password = ui.password("password: ")
    if password == nil then return nil end
    local okPassword = true
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return nil end
      if again ~= password then
        okPassword = false
        ui.message({ "The passwords did not match.", "", "Press enter to try again." }, "first run")
      end
    end

    if okPassword then
      local record, err = accounts.create(ctx.disk, name, password, true)
      if record then
        ui.message({ "Administrator '" .. record.name .. "' created.", "", "Press enter to sign in." }, "first run")
        return record
      end
      ui.message({ "Could not create the account:", tostring(err), "", "Press enter to try again." }, "first run")
    end
  end
end

function login.run(ctx)
  local ui, accounts = ctx.ui, ctx.accounts
  if not ctx.disk then return nil end

  local users = accounts.list(ctx.disk)
  if #users == 0 then return login.setup(ctx) end

  while true do
    local labels = {}
    for _, user in ipairs(users) do
      labels[#labels + 1] = string.format("%-16s %s", user.name, user.admin and "administrator" or "user")
    end
    labels[#labels + 1] = "Shut down"

    local choice = ui.menu("Slate OS  -  sign in", labels, "enter to sign in")
    if not choice then return nil end
    if choice == #labels then
      os.shutdown()
      return nil
    end

    local user = users[choice]
    local record, err
    if not user.hash or user.hash == "" then
      record, err = accounts.verify(ctx.disk, user.key, "")
    else
      local password = ui.password("password for " .. user.name .. ": ")
      if password ~= nil then
        record, err = accounts.verify(ctx.disk, user.key, password)
      end
    end

    if record then return record end
    if err then ui.message({ "Sign in failed: " .. tostring(err) }, "Slate OS") end
    users = accounts.list(ctx.disk)
  end
end

return login
]==],
  ["slate/lib/luacomplete.lua"] = [==[
-- slate/lib/luacomplete.lua : Lua and ComputerCraft words for the editor's Tab
-- completion.
--
--   local luacomplete = dofile(root .. "/lib/luacomplete.lua")
--   local choices = luacomplete.candidates("get", lines, "get")
--   local shared = luacomplete.commonPrefix(choices)
--
-- Candidates are the Lua 5.1 words, the ComputerCraft and Slate names that
-- programs use most, and identifiers already in the file. The editor decides
-- when to complete; this module only supplies and filters the words.

local M = {}

local WORDS = {
  -- Lua keywords
  "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
  "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return", "then",
  "true", "until", "while",

  -- Lua 5.1 globals
  "_G", "_VERSION", "assert", "collectgarbage", "dofile", "error", "getfenv",
  "getmetatable", "ipairs", "load", "loadfile", "loadstring", "module", "next",
  "pairs", "pcall", "print", "rawequal", "rawget", "rawset", "require",
  "select", "setfenv", "setmetatable", "tonumber", "tostring", "type", "unpack",
  "xpcall",

  -- libraries
  "coroutine", "debug", "io", "math", "os", "package", "string", "table",

  -- coroutine, string, table, math, io, os, debug and package methods
  "create", "resume", "running", "status", "wrap", "yield",
  "byte", "char", "dump", "find", "format", "gmatch", "gsub", "len", "lower",
  "match", "rep", "reverse", "sub", "upper",
  "concat", "insert", "maxn", "remove", "sort",
  "abs", "acos", "asin", "atan", "atan2", "ceil", "cos", "cosh", "deg", "exp",
  "floor", "fmod", "frexp", "huge", "ldexp", "log", "log10", "max", "min",
  "modf", "pi", "pow", "rad", "random", "randomseed", "sin", "sinh", "sqrt",
  "tan", "tanh",
  "close", "flush", "input", "lines", "open", "output", "popen", "read",
  "seek", "setvbuf", "tmpfile", "write",
  "clock", "date", "difftime", "execute", "exit", "getenv", "rename",
  "setlocale", "time", "tmpname",
  "gethook", "getinfo", "getlocal", "getregistry", "getupvalue", "sethook",
  "setlocal", "setupvalue", "traceback",
  "cpath", "loaded", "loaders", "loadlib", "path", "preload", "seeall",

  -- ComputerCraft libraries
  "peripheral", "fs", "term", "colors", "keys", "textutils", "shell",
  "multishell", "rednet", "redstone", "gps", "vector", "paintutils", "turtle",
  "commands", "disk", "settings", "parallel", "http", "chat",

  -- ComputerCraft methods
  "wrap", "getType", "getName", "getMethods", "call", "isPresent",
  "list", "exists", "isDir", "getSize", "makeDir", "delete", "move", "copy",
  "combine", "getFreeSpace", "getDrive", "getCapacity", "isReadOnly",
  "clear", "clearLine", "setCursorPos", "getCursorPos", "setTextColor",
  "setBackgroundColor", "setTextColour", "setBackgroundColour", "getTextColor",
  "getBackgroundColor", "blink", "scroll", "isColor", "isColour", "native",
  "palette", "setPalette",
  "serialise", "unserialise", "serialiseJSON", "unserialiseJSON", "urlEncode",
  "tabulate", "pretty", "pagedPrint",
  "run", "dir", "setDir", "resolve", "resolveProgram", "launch",
  "getCurrent", "getCount", "setFocus", "getFocus", "getTitle",
  "broadcast", "receive", "lookup", "protocols",
  "getSides", "getInput", "getOutput", "setOutput", "getAnalogInput",
  "getAnalogOutput", "setAnalogOutput", "getBundledInput", "getBundledOutput",
  "setBundledOutput", "testBundledInput",
  "locate", "host",
  "add", "div", "dot", "cross", "normalize", "length", "round",
  "drawPixel", "drawLine", "drawBox", "drawFilledBox", "drawFrame",
  "forward", "back", "turnLeft", "turnRight", "dig", "digUp", "digDown",
  "place", "placeUp", "placeDown", "drop", "dropUp", "dropDown", "select",
  "getSelectedSlot", "getItemCount", "getItemSpace", "getItemDetail", "equip",
  "inspect", "detect", "compare", "suck", "suckUp", "suckDown", "refuel",
  "getFuelLevel", "craft", "attack",
  "newPage", "endPage", "setPageTitle", "getInkLevel", "getPaperLevel",
  "isDiskPresent", "getDiskLabel", "setDiskLabel", "hasData", "getMountPath",
  "pushItems", "pullItems",

  -- Slate names
  "slate", "slateos", "ctx", "ui", "gui", "app", "apps", "lib", "util", "vfs",
  "pool", "raid", "accounts", "config", "userconfig", "applist", "desktop",
  "menu", "window", "frame", "button", "label", "field", "checkbox", "slider",
  "tabs", "monitor", "wallpaper", "paintanim", "animator", "editor", "files",
  "paint", "printer", "mail", "board", "web", "webviewer", "calc", "camera",
  "music", "jukebox", "settings", "disks", "terminal", "startup", "installer",
  "backup", "canvas", "brush", "queue", "poster", "booklet",
  "serialize", "deserialize", "parse", "encode", "decode", "render", "draw",
  "update", "refresh", "redraw", "resize", "click", "keypress", "callback",
  "handler", "listener", "dispatch", "emit", "trigger", "init", "setup",
  "teardown", "args", "params", "opts", "defaults", "background",
  "foreground", "cursor", "gutter", "viewport", "scrollbar", "status",
  "footer", "header", "toolbar", "dialog", "modal", "prompt", "confirm",
  "alert", "input", "output", "result", "error", "value", "index", "count",
  "total", "token", "hash", "salt", "session", "request", "response",
}

local function add(candidates, seen, word)
  if type(word) ~= "string" or #word < 2 then return end
  local key = word:lower()
  if seen[key] then return end
  seen[key] = true
  candidates[#candidates + 1] = word
end

function M.candidates(prefix, lines, current)
  prefix = tostring(prefix or "")
  if prefix == "" then return {} end

  local candidates, seen = {}, {}
  for _, word in ipairs(WORDS) do
    if word:sub(1, #prefix):lower() == prefix:lower() and word ~= current then
      add(candidates, seen, word)
    end
  end

  -- Words that already appear in this file, so user names complete too.
  for _, line in ipairs(lines or {}) do
    for word in tostring(line or ""):gmatch("[%a_][%w_]*") do
      if #word > #prefix and word:sub(1, #prefix):lower() == prefix:lower()
        and word ~= current then
        add(candidates, seen, word)
      end
    end
  end

  if #candidates > 40 then
    local trimmed = {}
    for index = 1, 40 do trimmed[index] = candidates[index] end
    return trimmed
  end
  return candidates
end

function M.commonPrefix(candidates)
  if not candidates or #candidates == 0 then return "" end
  local common = candidates[1]
  for index = 2, #candidates do
    local word = candidates[index]
    local length = math.min(#common, #word)
    local keep = 0
    for column = 1, length do
      if common:sub(column, column):lower() ~= word:sub(column, column):lower() then
        break
      end
      keep = column
    end
    common = common:sub(1, keep)
    if common == "" then break end
  end
  return common
end

return M
]==],
  ["slate/lib/luasyntax.lua"] = [==[
-- slate/lib/luasyntax.lua : Lua highlighting for the editor.
--
--   local spans, state = luasyntax.scan(line, state)
--
-- Each span is { from = firstColumn, to = lastColumn, kind = "keyword" |
-- "string" | "comment" | "number" | "operator" }. Pass the returned state back
-- in for the next line so long strings and --[[ comments carry over.
local luasyntax = {}

local KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

-- [==[ at the given column: returns the equals count and the first column past
-- the opening bracket, or nil when this is not a long bracket.
local function longOpen(line, index)
  local equals = line:sub(index):match("^%[(=*)%[")
  if not equals then return nil end
  return #equals, index + 2 + #equals
end

function luasyntax.scan(line, state)
  line = tostring(line or "")
  state = state or {}
  local spans = {}
  local length = #line
  local index = 1

  local function add(from, to, kind)
    if to >= from then spans[#spans + 1] = { from = from, to = to, kind = kind } end
  end

  while index <= length do
    if state.long then
      local close = "]" .. string.rep("=", state.equals or 0) .. "]"
      local found = line:find(close, index, true)
      if found then
        add(index, found + #close - 1, state.long)
        index = found + #close
        state.long, state.equals = nil, nil
      else
        add(index, length, state.long)
        index = length + 1
      end

    else
      local char = line:sub(index, index)

      if char == "-" and line:sub(index + 1, index + 1) == "-" then
        local equals, after = longOpen(line, index + 2)
        if equals then
          local close = "]" .. string.rep("=", equals) .. "]"
          local found = line:find(close, after, true)
          if found then
            add(index, found + #close - 1, "comment")
            index = found + #close
          else
            add(index, length, "comment")
            state.long, state.equals = "comment", equals
            index = length + 1
          end
        else
          add(index, length, "comment")
          index = length + 1
        end

      elseif char == "[" and longOpen(line, index) then
        local equals, after = longOpen(line, index)
        local close = "]" .. string.rep("=", equals) .. "]"
        local found = line:find(close, after, true)
        if found then
          add(index, found + #close - 1, "string")
          index = found + #close
        else
          add(index, length, "string")
          state.long, state.equals = "string", equals
          index = length + 1
        end

      elseif char == '"' or char == "'" then
        local quote = char
        local walk = index + 1
        local escaped = false
        while walk <= length do
          local current = line:sub(walk, walk)
          if escaped then
            escaped = false
          elseif current == "\\" then
            escaped = true
          elseif current == quote then
            break
          end
          walk = walk + 1
        end
        if walk <= length then
          add(index, walk, "string")
          index = walk + 1
        else
          add(index, length, "string")
          index = length + 1
        end

      elseif char:match("%d") then
        local rest = line:sub(index)
        local number = rest:match("^0[xX]%x+") or rest:match("^%d+%.?%d*[eE]?[%+%-]?%d*") or ""
        if number == "" then number = char end
        add(index, index + #number - 1, "number")
        index = index + #number

      elseif char:match("[%a_]") then
        local word = line:sub(index):match("^[%a_][%w_]*") or char
        if KEYWORDS[word] then add(index, index + #word - 1, "keyword") end
        index = index + #word

      elseif char:match("[%+%-%*/%%%^#=<>~%%%,;:%.%(%)%{%}%[%]]") then
        add(index, index, "operator")
        index = index + 1

      else
        index = index + 1
      end
    end
  end

  return spans, state
end

return luasyntax
]==],
  ["slate/lib/nbt.lua"] = [==[
-- slate/lib/nbt.lua : read the Minecraft structure files used by Note Block
-- Studio, Hyperchoron and structure blocks.
--
-- A structure .nbt is gzipped big-endian NBT. The song layout used by these
-- exporters is one note block per tick: x is the tick, and the block's
-- instrument/note properties are the sound. This module inflates the gzip
-- stream, reads the NBT tree and turns note blocks into the same note events
-- the .nbs reader produces.
--
--   local nbt = dofile(ctx.root .. "/lib/nbt.lua")(util)
--   local raw = file:readAll()
--   local music, err = nbt.structure(raw, "song")
return function(util)
  local nbt = {}

  local bit = rawget(_G, "bit")
  local function band(a, b)
    if bit then return bit.band(a, b) end
    local result, place = 0, 1
    for _ = 1, 32 do
      local aa, bb = a % 2, b % 2
      if aa == 1 and bb == 1 then result = result + place end
      a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
  end
  local function bor(a, b)
    if bit then return bit.bor(a, b) end
    local result, place = 0, 1
    for _ = 1, 32 do
      local aa, bb = a % 2, b % 2
      if aa == 1 or bb == 1 then result = result + place end
      a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
  end
  local function blshift(a, n)
    if bit then return bit.blshift(a, n) end
    return (a * (2 ^ n)) % 4294967296
  end
  local function brshift(a, n)
    if bit then return bit.brshift(a, n) end
    return math.floor(a / (2 ^ n))
  end

  local function le16(text, at)
    local a, b = text:byte(at, at + 1)
    if not b then return nil end
    return a + b * 256
  end
  local function le32(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    if not d then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
  end

  -- ------------------------------------------------------------------ gzip
  -- Minimal inflate: stored, fixed-Huffman and dynamic-Huffman DEFLATE
  -- blocks. It aims at structure files, not at arbitrary archives.
  local function inflate(text, start)
    local pos = start or 1
    local bitPos = 0
    local out = {}

    local function getBit()
      local at = math.floor(bitPos / 8) + pos
      local byte = text:byte(at)
      if not byte then return nil end
      local value = math.floor(byte / (2 ^ (bitPos % 8))) % 2
      bitPos = bitPos + 1
      return value
    end
    local function getBits(count)
      local value = 0
      for index = 0, count - 1 do
        local one = getBit()
        if not one then return nil end
        if one == 1 then value = value + (2 ^ index) end
      end
      return value
    end
    local function alignByte()
      local rem = bitPos % 8
      if rem ~= 0 then bitPos = bitPos + (8 - rem) end
    end

    local function build(lengths)
      local max = 0
      local counts = {}
      for index = 1, #lengths do
        local length = lengths[index]
        if length > 0 then
          counts[length] = (counts[length] or 0) + 1
          if length > max then max = length end
        end
      end
      if max == 0 then return { max = 0, map = {} } end
      local nextCode, code = {}, 0
      for bits = 1, max do
        code = (code + (counts[bits - 1] or 0)) * 2
        nextCode[bits] = code
      end
      local map = {}
      for index = 1, #lengths do
        local length = lengths[index]
        if length > 0 then
          local value = nextCode[length]
          nextCode[length] = value + 1
          map[length] = map[length] or {}
          -- DEFLATE packs Huffman codes most-significant bit first; getBit
          -- already returns them in that order, so the canonical value is the
          -- key (no bit reversal here).
          map[length][value] = index - 1
        end
      end
      return { max = max, map = map }
    end

    local function decode(tree)
      local code = 0
      for length = 1, tree.max do
        local one = getBit()
        if not one then return nil end
        code = code * 2 + one
        local found = tree.map[length] and tree.map[length][code]
        if found ~= nil then return found end
      end
      return nil
    end

    local LENGTH_BASE = {
      3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
      35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    }
    local LENGTH_EXTRA = {
      0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
      3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    }
    local DIST_BASE = {
      1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
      257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
      8193, 12289, 16385, 24577,
    }
    local DIST_EXTRA = {
      0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
      7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    }

    local final = false
    while not final do
      final = getBit() == 1
      local kind = getBits(2)
      if kind == 0 then
        alignByte()
        local at = math.floor(bitPos / 8) + pos
        local length = le16(text, at)
        local inverse = le16(text, at + 2)
        if not length or not inverse or band(length + inverse, 65535) ~= 65535 then
          return nil, "bad stored block"
        end
        pos = at + 4
        bitPos = 0
        for index = 0, length - 1 do out[#out + 1] = text:byte(pos + index) end
        pos = pos + length
      elseif kind == 1 or kind == 2 then
        local litTree, distTree
        if kind == 1 then
          local lit = {}
          for index = 0, 143 do lit[index + 1] = 8 end
          for index = 144, 255 do lit[index + 1] = 9 end
          for index = 256, 279 do lit[index + 1] = 7 end
          for index = 280, 287 do lit[index + 1] = 8 end
          litTree = build(lit)
          local dist = {}
          for index = 1, 32 do dist[index] = 5 end
          distTree = build(dist)
        else
          local hlit = getBits(5)
          local hdist = getBits(5)
          local hclen = getBits(4)
          if not hlit or not hdist or not hclen then return nil, "bad dynamic header" end
          hlit, hdist, hclen = hlit + 257, hdist + 1, hclen + 4
          local order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
          local lengths = {}
          -- The code-length alphabet has symbols 0..18. build() uses
          -- 1-based array positions, so the symbol is stored at symbol + 1.
          for index = 1, hclen do lengths[order[index] + 1] = getBits(3) or 0 end
          for index = hclen + 1, 19 do lengths[order[index] + 1] = 0 end
          local codeTree = build(lengths)
          local all, index = {}, 1
          while index <= hlit + hdist do
            local symbol = decode(codeTree)
            if symbol == nil then return nil, "bad code lengths" end
            if symbol < 16 then
              all[index] = symbol
              index = index + 1
            else
              local repeatCount, value
              if symbol == 16 then
                repeatCount = 3 + (getBits(2) or 0)
                value = all[index - 1] or 0
              elseif symbol == 17 then
                repeatCount = 3 + (getBits(3) or 0)
                value = 0
              else
                repeatCount = 11 + (getBits(7) or 0)
                value = 0
              end
              for _ = 1, repeatCount do
                all[index] = value
                index = index + 1
              end
            end
          end
          local lit, dist = {}, {}
          for at = 1, hlit do lit[at] = all[at] or 0 end
          for at = 1, hdist do dist[at] = all[hlit + at] or 0 end
          litTree, distTree = build(lit), build(dist)
        end

        while true do
          local symbol = decode(litTree)
          if symbol == nil then return nil, "bad literal code" end
          if symbol < 256 then
            out[#out + 1] = symbol
          elseif symbol == 256 then
            break
          else
            local lengthIndex = symbol - 256
            local length = LENGTH_BASE[lengthIndex]
            if not length then return nil, "bad length code" end
            length = length + (getBits(LENGTH_EXTRA[lengthIndex] or 0) or 0)
            local distanceSymbol = decode(distTree)
            local distance = DIST_BASE[distanceSymbol + 1]
            if not distance then return nil, "bad distance code" end
            distance = distance + (getBits(DIST_EXTRA[distanceSymbol + 1] or 0) or 0)
            -- out is 1-based: distance 1 means the last byte written.
            local from = #out - distance + 1
            if from < 1 then return nil, "distance before output" end
            for offset = 0, length - 1 do out[#out + 1] = out[from + offset] or 0 end
          end
        end
      else
        return nil, "reserved deflate block"
      end
    end
    local chunks = {}
    for index = 1, #out, 4096 do
      local last = math.min(#out, index + 4095)
      chunks[#chunks + 1] = string.char(unpack(out, index, last))
    end
    return table.concat(chunks)
  end

  function nbt.gunzip(text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "\31\139" then
      return nil, "not a gzip file"
    end
    local flags = text:byte(4) or 0
    local pos = 11
    if band(flags, 4) ~= 0 then
      local length = le16(text, pos) or 0
      pos = pos + 2 + length
    end
    if band(flags, 8) ~= 0 then
      while text:byte(pos) and text:byte(pos) ~= 0 do pos = pos + 1 end
      pos = pos + 1
    end
    if band(flags, 16) ~= 0 then
      while text:byte(pos) and text:byte(pos) ~= 0 do pos = pos + 1 end
      pos = pos + 1
    end
    if band(flags, 2) ~= 0 then pos = pos + 2 end
    return inflate(text, pos)
  end

  -- ------------------------------------------------------------------- NBT
  local function be16(text, at)
    local a, b = text:byte(at, at + 1)
    if not b then return nil end
    return a * 256 + b
  end
  local function be32(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    if not d then return nil end
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  local function be64(text, at)
    local high, low = be32(text, at), be32(text, at + 4)
    if not high or not low then return nil end
    return high * 4294967296 + low
  end

  local function parseNBT(text)
    local pos = 1
    local function utf()
      local length = be16(text, pos)
      if not length then return nil end
      pos = pos + 2
      local value = text:sub(pos, pos + length - 1)
      if #value < length then return nil end
      pos = pos + length
      return value
    end
    local function payload(tag)
      if tag == 1 then local v = text:byte(pos); pos = pos + 1; return v end
      if tag == 2 then local v = be16(text, pos); pos = pos + 2; return v end
      if tag == 3 then local v = be32(text, pos); pos = pos + 4; return v end
      if tag == 4 then local v = be64(text, pos); pos = pos + 8; return v end
      if tag == 5 then
        local v = be32(text, pos); pos = pos + 4
        if not v then return nil end
        if v >= 2147483648 then v = v - 4294967296 end
        return v / 1
      end
      if tag == 6 then
        local v = be64(text, pos); pos = pos + 8
        if not v then return nil end
        return v / 1
      end
      if tag == 7 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = text:byte(pos) or 0; pos = pos + 1 end
        return out
      end
      if tag == 8 then return utf() end
      if tag == 9 then
        local kind, length = text:byte(pos), be32(text, pos + 1)
        pos = pos + 5
        if not kind or not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(kind) end
        return out
      end
      if tag == 10 then
        local out = {}
        while true do
          local kind = text:byte(pos); pos = pos + 1
          if not kind or kind == 0 then break end
          local name = utf()
          if not name then return nil end
          out[name] = payload(kind)
        end
        return out
      end
      if tag == 11 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(3) end
        return out
      end
      if tag == 12 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(4) end
        return out
      end
      return nil
    end
    local kind = text:byte(pos); pos = pos + 1
    if kind ~= 10 then return nil, "the root is not an NBT compound" end
    local name = utf()
    local root = payload(10)
    if not root then return nil, "the NBT tree is cut short" end
    return root
  end

  function nbt.parse(text)
    if type(text) ~= "string" then return nil, "not a structure file" end
    local raw = text
    if text:sub(1, 2) == "\31\139" then
      local unpacked, err = nbt.gunzip(text)
      if not unpacked then return nil, err end
      raw = unpacked
    end
    return parseNBT(raw)
  end

  -- Convert a structure's note blocks into a song table. A note block's
  -- instrument property is the sound, note is 0..24 and x is the tick.
  function nbt.structure(text, fallbackName)
    local root, err = nbt.parse(text)
    if not root then return nil, err end
    local palette, blocks = root.palette, root.blocks
    if type(palette) ~= "table" or type(blocks) ~= "table" then
      return nil, "this .nbt is not a structure with a palette and blocks"
    end

    local notes = {}
    local lastTick = 0
    for _, block in ipairs(blocks) do
      if type(block) == "table" and type(block.pos) == "table" then
        local state = (tonumber(block.state) or 0) + 1
        local entry = palette[state]
        local name = type(entry) == "table" and tostring(entry.Name or "") or ""
        if name:find("note_block", 1, true) then
          local properties = type(entry.Properties) == "table" and entry.Properties or {}
          local note = math.max(0, math.min(24, tonumber(properties.note) or 0))
          local instrument = tostring(properties.instrument or "harp")
          local tick = math.max(0, tonumber(block.pos[1]) or 0)
          notes[#notes + 1] = {
            tick = tick,
            layer = 0,
            instrument = instrument,
            key = note + 33,
            velocity = 100,
          }
          if tick > lastTick then lastTick = tick end
        end
      end
    end
    if #notes == 0 then return nil, "the structure has no note blocks" end

    table.sort(notes, function(a, b)
      if a.tick ~= b.tick then return a.tick < b.tick end
      return a.key < b.key
    end)
    return {
      name = tostring(fallbackName or "structure"),
      author = "",
      tps = 10,
      length = lastTick,
      notes = notes,
      custom = {},
      vanilla = 16,
      source = "structure",
    }
  end

  function nbt.isNBT(text)
    return type(text) == "string" and (text:sub(1, 2) == "\31\139" or text:byte(1) == 10)
  end

  return nbt
end
]==],
  ["slate/lib/paint.lua"] = [==[
-- slate/lib/paint.lua : the Paint app's canvas, its file format and printing.
--
-- One painting is 25x21 characters, exactly one printer page. Every cell has
-- a character and one of the sixteen colours. The printer prints in black ink
-- only, so a page is printed with the characters as drawn, or with a shade
-- picked from each cell's colour.
--
--   local paint = dofile(ctx.root .. "/lib/paint.lua")
--   local canvas = paint.new()
--   paint.line(canvas, 1, 1, 25, 21, "#", paint.colour("white"))
--   local pages, err = paint.print(printer, canvas, { title = "poster" })
local M = {}

local C = colors or {}

M.WIDTH, M.HEIGHT = 25, 21

-- Canvas sizes Paint offers. "screen" is filled in by the app with the
-- current window size; "compact" is for signs, "poster" tiles four pages.
M.PRESETS = {
  { key = "compact", name = "Compact  13x6", width = 13, height = 6 },
  { key = "paper", name = "Paper  25x21 (one page)", width = 25, height = 21 },
  { key = "poster", name = "Poster  50x42 (four pages)", width = 50, height = 42 },
  { key = "screen", name = "Screen (this window)" },
}

-- Fills for the bucket and the filled rectangle. "solid" uses the brush; the
-- others replace some cells with a space or a pattern character.
M.PATTERNS = {
  { key = "solid", name = "Solid" },
  { key = "checker", name = "Checkerboard" },
  { key = "bricks", name = "Bricks" },
  { key = "dots", name = "Dots" },
  { key = "stripes", name = "Stripes" },
}

-- Characters a brush can paint, in file order. The blank comes first, so an
-- untouched cell is a space. The last four are ComputerCraft's block glyphs:
-- a solid cell and three shade patterns. They are not ASCII, so the brush
-- bar labels them B/D/M/L, but they paint and print as the real block.
M.brushes = {
  " ", ".", ":", "-", "=", "+", "*", "#", "%", "@", "o", "x", "/", "\\", "|", "_",
  string.char(167),   -- full block
  string.char(160),   -- dark shade
  string.char(127),   -- medium shade
  string.char(21),    -- light shade
}

M.brushNames = {
  "blank (space)", "dot .", "colon :", "dash -", "double =", "plus +", "star *",
  "hash #", "percent %", "at @", "ring o", "cross x", "slash /", "backslash \\",
  "bar |", "underscore _", "full block", "dark shade", "medium shade", "light shade",
}

-- The sixteen ComputerCraft colours in terminal order, with a rough lightness
-- used when a colour has to become a paper shade.
M.palette = {
  { name = "white", value = C.white or 1, light = 15 },
  { name = "orange", value = C.orange or 2, light = 9 },
  { name = "magenta", value = C.magenta or 4, light = 6 },
  { name = "light blue", value = C.lightBlue or 8, light = 8 },
  { name = "yellow", value = C.yellow or 16, light = 14 },
  { name = "lime", value = C.lime or 32, light = 11 },
  { name = "pink", value = C.pink or 64, light = 10 },
  { name = "gray", value = C.gray or 128, light = 5 },
  { name = "light gray", value = C.lightGray or 256, light = 12 },
  { name = "cyan", value = C.cyan or 512, light = 9 },
  { name = "purple", value = C.purple or 1024, light = 3 },
  { name = "blue", value = C.blue or 2048, light = 2 },
  { name = "brown", value = C.brown or 4096, light = 4 },
  { name = "green", value = C.green or 8192, light = 4 },
  { name = "red", value = C.red or 16384, light = 5 },
  { name = "black", value = C.black or 32768, light = 0 },
}

-- Lightest first: a bright cell prints as @, a black one as a space.
M.shades = " .:-=+*#%@"

local HEX = "0123456789abcdef"

local function findPalette(value)
  for index, entry in ipairs(M.palette) do
    if entry.value == value then return index, entry end
  end
  return 1, M.palette[1]
end

function M.colour(name)
  for _, entry in ipairs(M.palette) do
    if entry.name == name then return entry.value end
  end
  return M.palette[1].value
end

function M.colourName(value)
  local _, entry = findPalette(value)
  return entry.name
end

function M.light(value)
  local _, entry = findPalette(value)
  return entry.light
end

-- The paper character a colour becomes when a painting is printed shaded.
function M.shade(value)
  local light = M.light(value)
  local index = 1 + math.floor(light * (#M.shades - 1) / 15 + 0.5)
  if index < 1 then index = 1 end
  if index > #M.shades then index = #M.shades end
  return M.shades:sub(index, index)
end

function M.new(width, height)
  width = math.max(1, math.floor(tonumber(width) or M.WIDTH))
  height = math.max(1, math.floor(tonumber(height) or M.HEIGHT))
  local canvas = { width = width, height = height, chars = {}, colours = {} }
  for y = 1, height do
    canvas.chars[y], canvas.colours[y] = {}, {}
    for x = 1, width do
      canvas.chars[y][x] = " "
      canvas.colours[y][x] = C.black or 32768
    end
  end
  return canvas
end

function M.get(canvas, x, y)
  local row = canvas.chars[y]
  if not row then return nil end
  return row[x], (canvas.colours[y] or {})[x]
end

function M.set(canvas, x, y, char, colour)
  if not canvas.chars[y] or canvas.chars[y][x] == nil then return false end
  char = tostring(char or " ")
  if char == "" then char = " " end
  canvas.chars[y][x] = char:sub(1, 1)
  canvas.colours[y][x] = colour or (C.black or 32768)
  return true
end

function M.clone(canvas)
  local copy = M.new(canvas.width, canvas.height)
  for y = 1, canvas.height do
    for x = 1, canvas.width do
      copy.chars[y][x] = canvas.chars[y][x]
      copy.colours[y][x] = canvas.colours[y][x]
    end
  end
  return copy
end

-- A straight line between two cells, with both ends included.
function M.line(canvas, x1, y1, x2, y2, char, colour)
  x1, y1, x2, y2 = math.floor(x1), math.floor(y1), math.floor(x2), math.floor(y2)
  local dx = math.abs(x2 - x1)
  local dy = -math.abs(y2 - y1)
  local stepX = x1 < x2 and 1 or -1
  local stepY = y1 < y2 and 1 or -1
  local err = dx + dy
  while true do
    M.set(canvas, x1, y1, char, colour)
    if x1 == x2 and y1 == y2 then break end
    local twice = 2 * err
    if twice >= dy then
      err = err + dy
      x1 = x1 + stepX
    end
    if twice <= dx then
      err = err + dx
      y1 = y1 + stepY
    end
  end
end

-- A solid rectangle, either corner accepted first.
function M.box(canvas, x1, y1, x2, y2, char, colour)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  for y = y1, y2 do
    for x = x1, x2 do M.set(canvas, x, y, char, colour) end
  end
end

-- The outline of a rectangle, either corner accepted first.
function M.rect(canvas, x1, y1, x2, y2, char, colour)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  M.line(canvas, x1, y1, x2, y1, char, colour)
  M.line(canvas, x2, y1, x2, y2, char, colour)
  M.line(canvas, x2, y2, x1, y2, char, colour)
  M.line(canvas, x1, y2, x1, y1, char, colour)
end

-- A bucket fill: every cell joined to (x, y) with the same character and
-- colour changes. Matching both means an outline keeps the fill inside it,
-- even when the inside and the outline are the same colour.
function M.fill(canvas, x, y, char, colour)
  char = tostring(char or "#"):sub(1, 1)
  local targetRow = canvas.chars[y]
  if not targetRow or targetRow[x] == nil then return 0 end

  local target = targetRow[x]
  local targetColour = canvas.colours[y][x]
  if target == char and targetColour == colour then return 0 end

  local stack = { { x, y } }
  local painted = 0
  while #stack > 0 do
    local point = table.remove(stack)
    local px, py = point[1], point[2]
    if canvas.chars[py] and canvas.chars[py][px] == target
      and canvas.colours[py][px] == targetColour then
      canvas.chars[py][px] = char
      canvas.colours[py][px] = colour
      painted = painted + 1
      stack[#stack + 1] = { px + 1, py }
      stack[#stack + 1] = { px - 1, py }
      stack[#stack + 1] = { px, py + 1 }
      stack[#stack + 1] = { px, py - 1 }
    end
  end
  return painted
end

-- The character a fill pattern puts at (x, y). Patterns that leave a space
-- deliberately punch holes, so a wall or a floor gets texture instead of a
-- flat block of colour.
function M.patternChar(pattern, x, y, base)
  base = tostring(base or "#"):sub(1, 1)
  if pattern == "checker" then
    return ((x + y) % 2 == 0) and base or " "
  elseif pattern == "bricks" then
    if y % 4 == 0 then return "_" end
    local offset = (math.floor(y / 4) % 2 == 0) and 0 or 3
    if (x + offset) % 6 == 0 then return "|" end
    return base
  elseif pattern == "dots" then
    return (x % 3 == 1 and y % 3 == 1) and base or " "
  elseif pattern == "stripes" then
    return (x % 3 == 0) and base or " "
  end
  return base
end

-- A rectangle filled with a pattern. Returns how many cells were touched.
function M.boxPattern(canvas, x1, y1, x2, y2, pattern, colour, base)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  local painted = 0
  for y = y1, y2 do
    for x = x1, x2 do
      if M.set(canvas, x, y, M.patternChar(pattern, x, y, base), colour) then
        painted = painted + 1
      end
    end
  end
  return painted
end

-- A bucket fill with a pattern: the spread rule is the same as M.fill, but
-- each cell gets the pattern's character instead of one brush character.
function M.fillPattern(canvas, x, y, pattern, colour, base)
  base = tostring(base or "#"):sub(1, 1)
  local targetRow = canvas.chars[y]
  if not targetRow or targetRow[x] == nil then return 0 end
  local target = targetRow[x]
  local targetColour = canvas.colours[y][x]

  local stack = { { x, y } }
  local painted = 0
  while #stack > 0 do
    local point = table.remove(stack)
    local px, py = point[1], point[2]
    if canvas.chars[py] and canvas.chars[py][px] == target
      and canvas.colours[py][px] == targetColour then
      canvas.chars[py][px] = M.patternChar(pattern, px, py, base)
      canvas.colours[py][px] = colour
      painted = painted + 1
      stack[#stack + 1] = { px + 1, py }
      stack[#stack + 1] = { px - 1, py }
      stack[#stack + 1] = { px, py + 1 }
      stack[#stack + 1] = { px, py - 1 }
    end
  end
  return painted
end

-- Copy a rectangle into a small canvas-like table for the clipboard or a
-- saved stamp.
function M.copy(canvas, x1, y1, x2, y2)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  x1 = math.max(1, math.floor(x1))
  y1 = math.max(1, math.floor(y1))
  x2 = math.min(canvas.width, math.floor(x2))
  y2 = math.min(canvas.height, math.floor(y2))
  if x2 < x1 or y2 < y1 then return nil end

  local clip = { width = x2 - x1 + 1, height = y2 - y1 + 1, chars = {}, colours = {} }
  for y = 1, clip.height do
    clip.chars[y], clip.colours[y] = {}, {}
    for x = 1, clip.width do
      clip.chars[y][x] = canvas.chars[y1 + y - 1][x1 + x - 1]
      clip.colours[y][x] = canvas.colours[y1 + y - 1][x1 + x - 1]
    end
  end
  return clip
end

-- Paste a copied rectangle with its top-left corner at (x, y). Anything off
-- the canvas is clipped, never wrapped.
function M.paste(canvas, clip, x, y)
  if not clip then return 0 end
  local painted = 0
  for row = 1, clip.height do
    for column = 1, clip.width do
      if M.set(canvas, x + column - 1, y + row - 1,
        clip.chars[row][column], clip.colours[row][column]) then
        painted = painted + 1
      end
    end
  end
  return painted
end

-- A resize keeps the drawing: cells that still fit are copied, new cells are
-- blank. Shrinking crops from the right and bottom.
function M.resize(canvas, width, height)
  local out = M.new(width, height)
  for y = 1, math.min(canvas.height, out.height) do
    for x = 1, math.min(canvas.width, out.width) do
      out.chars[y][x] = canvas.chars[y][x]
      out.colours[y][x] = canvas.colours[y][x]
    end
  end
  return out
end

-- Plain text export: the characters as drawn, one line per row.
function M.toText(canvas)
  local rows = {}
  for y = 1, canvas.height do
    local row = {}
    for x = 1, canvas.width do row[x] = canvas.chars[y][x] end
    rows[#rows + 1] = table.concat(row)
  end
  return table.concat(rows, "\n") .. "\n"
end

-- Lua export for other programs: each row keeps its characters and one
-- palette digit per cell.
function M.toLua(canvas, name)
  local out = {
    "-- A Slate painting exported from Paint.",
    "-- Draw a row with colours.rows[y]:sub(x, x), a palette index 1-16.",
    "return {",
    string.format("  name = %q,", tostring(name or "painting")),
    string.format("  width = %d, height = %d,", canvas.width, canvas.height),
    "  rows = {",
  }
  for y = 1, canvas.height do
    local text, colours = {}, {}
    for x = 1, canvas.width do
      text[x] = canvas.chars[y][x]
      local index = findPalette(canvas.colours[y][x])
      colours[x] = HEX:sub(index, index)
    end
    out[#out + 1] = string.format("    { text = %q, colours = %q },",
      table.concat(text), table.concat(colours))
  end
  out[#out + 1] = "  },"
  out[#out + 1] = "}"
  return table.concat(out, "\n") .. "\n"
end

local function hexDigit(index)
  return HEX:sub(index + 1, index + 1)
end

-- A painting is plain text, so the editor and the pool can carry it:
--
--   slate-paint 2
--   size 25 21
--   <one line per row: per cell, one colour hex digit and two hex digits of
--    the cell's character byte>
--
-- Version 1 used one hex digit for one of the sixteen brushes; those files
-- still open, but every save is version 2 so typed text keeps its letters.
function M.serialize(canvas)
  local out = {
    "slate-paint 2",
    string.format("size %d %d", canvas.width, canvas.height),
  }
  for y = 1, canvas.height do
    local row = {}
    for x = 1, canvas.width do
      local colourIndex = findPalette(canvas.colours[y][x])
      local byte = string.byte(canvas.chars[y][x]) or 32
      row[#row + 1] = hexDigit(colourIndex - 1)
      row[#row + 1] = string.format("%02x", byte)
    end
    out[#out + 1] = table.concat(row)
  end
  return table.concat(out, "\n") .. "\n"
end

function M.parse(text)
  if type(text) ~= "string" or text == "" then return nil, "the painting is empty" end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")

  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end

  local version = 2
  if lines[1] == "slate-paint 1" then
    version = 1
  elseif lines[1] ~= "slate-paint 2" then
    return nil, "this is not a Slate painting"
  end

  local width, height = tostring(lines[2] or ""):match("^size (%d+) (%d+)$")
  width, height = tonumber(width), tonumber(height)
  if not width or not height or width < 1 or height < 1
    or width > 200 or height > 200 then
    return nil, "the painting has no usable size"
  end
  if #lines - 2 < height then
    return nil, "the painting is shorter than its size says"
  end

  local perCell = version == 2 and 3 or 2
  local canvas = M.new(width, height)
  for y = 1, height do
    local row = lines[y + 2] or ""
    if #row < width * perCell then return nil, "row " .. y .. " is cut short" end
    for x = 1, width do
      local at = (x - 1) * perCell + 1
      local colourDigit = tonumber(row:sub(at, at), 16)
      if not colourDigit then return nil, "row " .. y .. " has a bad cell" end
      canvas.colours[y][x] = M.palette[colourDigit + 1].value
      if version == 2 then
        local byte = tonumber(row:sub(at + 1, at + 2), 16)
        if not byte then return nil, "row " .. y .. " has a bad cell" end
        canvas.chars[y][x] = string.char(byte)
      else
        local brushDigit = tonumber(row:sub(at + 1, at + 1), 16)
        if not brushDigit then return nil, "row " .. y .. " has a bad cell" end
        canvas.chars[y][x] = M.brushes[brushDigit + 1] or " "
      end
    end
  end
  return canvas
end

-- How big a sheet of paper is. A printer reports its own page; without one,
-- and with a printer too old to answer, 25x21 is the size Slate draws for.
function M.pageSize(printer)
  if printer then
    local ok, width, height = pcall(function() return printer.getPageSize() end)
    if ok and type(width) == "number" and type(height) == "number"
      and width >= 1 and height >= 1 then
      return math.floor(width), math.floor(height)
    end
  end
  return M.WIDTH, M.HEIGHT
end

-- Split a painting into pages of the paper's size. A 25x21 painting is one
-- page; anything larger is tiled, left to right and top to bottom.
function M.toPages(canvas, opts)
  opts = opts or {}
  local pageWidth = math.max(1, math.floor(tonumber(opts.pageWidth) or M.WIDTH))
  local pageHeight = math.max(1, math.floor(tonumber(opts.pageHeight) or M.HEIGHT))
  local columns = math.ceil(canvas.width / pageWidth)
  local rows = math.ceil(canvas.height / pageHeight)
  local pages = {}
  local number = 0

  for pageY = 1, rows do
    for pageX = 1, columns do
      number = number + 1
      local page = {
        rows = {}, number = number, total = columns * rows,
        pageWidth = pageWidth, pageHeight = pageHeight,
        column = pageX, row = pageY,
      }
      for row = 1, pageHeight do
        local y = (pageY - 1) * pageHeight + row
        local out = {}
        for column = 1, pageWidth do
          local x = (pageX - 1) * pageWidth + column
          local char, colour = M.get(canvas, x, y)
          if not char then char = " " end
          if opts.shaded then char = M.shade(colour) end
          out[#out + 1] = char
        end
        page.rows[row] = table.concat(out)
      end
      pages[#pages + 1] = page
    end
  end
  return pages
end

-- Split a painting into one pass per ink colour. Used for colour printing:
-- each pass prints only the cells of that colour, so the same sheet can be
-- put through the printer once per colour. Cells drawn as a space are left
-- out, otherwise the blank background would print as a solid colour.
--   opts.solid = true  print a full block for every cell of the colour
--   opts.solid = false print the characters as drawn
function M.colourPasses(canvas, opts)
  opts = opts or {}
  local used, counts = {}, {}
  for y = 1, canvas.height do
    for x = 1, canvas.width do
      local char, colour = M.get(canvas, x, y)
      if char and char ~= " " then
        used[colour] = true
        counts[colour] = (counts[colour] or 0) + 1
      end
    end
  end

  local passes = {}
  for _, entry in ipairs(M.palette) do
    if used[entry.value] then
      passes[#passes + 1] = {
        name = entry.name, colour = entry.value, light = entry.light,
        cells = counts[entry.value],
      }
    end
  end
  -- Light ink first, dark ink last: if two passes ever touch, the darker
  -- colour is the one printed on top.
  table.sort(passes, function(a, b)
    if a.light ~= b.light then return a.light > b.light end
    return a.name < b.name
  end)

  -- Printed pages are text, not screens: the full-block glyph is a terminal
  -- character and shows up as formatting junk on paper, so solid cells use a
  -- plain ASCII block instead.
  local function paperChar(char, solid)
    if solid then return "#" end
    local byte = char and char:byte(1)
    if not byte or byte < 32 or char == string.char(167) then return "#" end
    return char
  end

  for _, pass in ipairs(passes) do
    pass.rows = {}
    pass.runs = {}
    for y = 1, canvas.height do
      local row = {}
      for x = 1, canvas.width do
        local char, colour = M.get(canvas, x, y)
        local mine = char and char ~= " " and colour == pass.colour
        row[x] = mine and paperChar(char, opts.solid) or " "
      end
      pass.rows[y] = table.concat(row)

      -- Only the cells of this colour are written. Everything else is left
      -- alone: on a reprinted sheet those cells already hold earlier passes,
      -- and writing spaces over them was erasing every colour but the last.
      local x = 1
      while x <= canvas.width do
        local char, colour = M.get(canvas, x, y)
        if char and char ~= " " and colour == pass.colour then
          local start, run = x, {}
          while x <= canvas.width do
            local nextChar, nextColour = M.get(canvas, x, y)
            if not (nextChar and nextChar ~= " " and nextColour == pass.colour) then break end
            run[#run + 1] = paperChar(nextChar, opts.solid)
            x = x + 1
          end
          pass.runs[#pass.runs + 1] = { y = y, x = start, text = table.concat(run) }
        else
          x = x + 1
        end
      end
    end
  end
  return passes
end

-- Split a painting into printer sheets, and each sheet into colour passes.
-- A poster is printed one sheet at a time: every tile gets its own fresh
-- sheet, then that sheet goes through once per colour used on it. This is
-- what makes colour posters possible without passing one huge sheet through.
function M.colourPages(canvas, opts)
  opts = opts or {}
  local pageWidth = math.max(1, math.floor(tonumber(opts.pageWidth) or M.WIDTH))
  local pageHeight = math.max(1, math.floor(tonumber(opts.pageHeight) or M.HEIGHT))
  local columns = math.ceil(canvas.width / pageWidth)
  local rows = math.ceil(canvas.height / pageHeight)
  local pages = {}
  local number = 0

  for pageY = 1, rows do
    for pageX = 1, columns do
      number = number + 1
      local tile = M.new(pageWidth, pageHeight)
      local cells = 0
      for row = 1, pageHeight do
        for column = 1, pageWidth do
          local x = (pageX - 1) * pageWidth + column
          local y = (pageY - 1) * pageHeight + row
          local char, colour = M.get(canvas, x, y)
          if char then
            M.set(tile, column, row, char, colour)
            if char ~= " " then cells = cells + 1 end
          end
        end
      end
      pages[#pages + 1] = {
        number = number, total = columns * rows,
        column = pageX, row = pageY,
        width = pageWidth, height = pageHeight,
        cells = cells,
        passes = M.colourPasses(tile, { solid = opts.solid }),
      }
    end
  end
  return pages
end

-- Print one colour pass. Returns 1 when the page was printed, or 0 and why.
function M.printPass(printer, pass, opts)
  opts = opts or {}
  if not printer then return 0, "there is no printer" end
  if not pass or not pass.rows then return 0, "that colour pass is empty" end

  local function call(name, ...)
    local method = printer[name]
    if type(method) ~= "function" then return nil, "the printer does not support " .. name end
    local ok, value = pcall(method, ...)
    if not ok then return nil, tostring(value) end
    if value == nil then return true end
    return value
  end

  local started, startErr = call("newPage")
  if started == nil then return 0, startErr end
  if started == false then return 0, "out of paper or ink" end

  if opts.title and type(printer.setPageTitle) == "function" then
    pcall(printer.setPageTitle, opts.title)
  end
  if pass.runs then
    for _, run in ipairs(pass.runs) do
      local moved, moveErr = call("setCursorPos", run.x, run.y)
      if not moved then return 0, moveErr end
      local wrote, writeErr = call("write", run.text)
      if not wrote then return 0, writeErr end
    end
  else
    for row = 1, #pass.rows do
      local moved, moveErr = call("setCursorPos", 1, row)
      if not moved then return 0, moveErr end
      local wrote, writeErr = call("write", pass.rows[row])
      if not wrote then return 0, writeErr end
    end
  end
  local ended, endErr = call("endPage")
  if not ended then return 0, endErr end
  return 1
end

-- Print the painting on `printer`. Returns the number of pages printed and,
-- when something stopped it, a reason such as "out of paper or ink".
function M.print(printer, canvas, opts)
  opts = opts or {}
  if not printer then return 0, "there is no printer" end

  local pageWidth, pageHeight = opts.pageWidth, opts.pageHeight
  if not pageWidth or not pageHeight then
    pageWidth, pageHeight = M.pageSize(printer)
  end

  local pages = M.toPages(canvas, {
    shaded = opts.shaded, pageWidth = pageWidth, pageHeight = pageHeight,
  })

  local function call(name, ...)
    local method = printer[name]
    if type(method) ~= "function" then
      return nil, "the printer does not support " .. name
    end
    local ok, value = pcall(method, ...)
    if not ok then return nil, tostring(value) end
    if value == nil then return true end
    return value
  end

  local printed = 0
  for _, page in ipairs(pages) do
    local started, newErr = call("newPage")
    if started == nil then return printed, newErr end
    if started == false then return printed, "out of paper or ink" end

    local title = opts.title
    if title and opts.numberPages and #pages > 1 then
      title = title .. string.format("  %d/%d", page.number, page.total)
    end
    if title and type(printer.setPageTitle) == "function" then
      pcall(printer.setPageTitle, title)
    end
    for row = 1, #page.rows do
      local moved, moveErr = call("setCursorPos", 1, row)
      if not moved then return printed, moveErr end
      local wrote, writeErr = call("write", page.rows[row])
      if not wrote then return printed, writeErr end
    end
    local ended, endErr = call("endPage")
    if not ended then return printed, endErr end
    printed = printed + 1
  end
  return printed
end

return M
]==],
  ["slate/lib/paintanim.lua"] = [==[
-- slate/lib/paintanim.lua : a small animation format made of Paint frames.
--
--   slate-anim 1
--   size 25 21
--   fps 4
--   frames 3
--   frame
--   <one .paint document>
--   frame
--   <one .paint document>
--
-- Frames are ordinary .paint documents, so the Animator can build a film out
-- of paintings and Paint can still edit any frame on its own.
return function(paint)
local M = {}

function M.new(frames, fps)
  return {
    frames = frames or {},
    fps = math.max(1, math.min(20, math.floor(tonumber(fps) or 4))),
  }
end

function M.serialize(animation)
  local frames = animation.frames or {}
  if #frames == 0 then return nil, "an animation needs at least one frame" end
  local width, height = frames[1].width, frames[1].height
  local out = {
    "slate-anim 1",
    string.format("size %d %d", width, height),
    "fps " .. tostring(animation.fps or 4),
    "frames " .. tostring(#frames),
  }
  for _, frame in ipairs(frames) do
    out[#out + 1] = "frame"
    out[#out + 1] = paint.serialize(frame)
  end
  return table.concat(out, "\n")
end

function M.parse(text)
  if type(text) ~= "string" or text == "" then return nil, "the animation is empty" end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end

  if lines[1] ~= "slate-anim 1" then return nil, "this is not a Slate animation" end
  local width, height = tostring(lines[2] or ""):match("^size (%d+) (%d+)$")
  width, height = tonumber(width), tonumber(height)
  if not width or not height or width < 1 or height < 1 or width > 200 or height > 200 then
    return nil, "the animation has no usable size"
  end
  local fps = tonumber(tostring(lines[3] or ""):match("^fps (%d+)$"))
  local count = tonumber(tostring(lines[4] or ""):match("^frames (%d+)$"))
  if not fps or fps < 1 or fps > 20 then return nil, "the animation has no usable speed" end
  if not count or count < 1 or count > 64 then return nil, "the animation has no usable frame count" end

  local index = 5
  local frames = {}
  for number = 1, count do
    if lines[index] ~= "frame" then
      return nil, "frame " .. number .. " is missing"
    end
    index = index + 1
    local chunk = {}
    while index <= #lines and lines[index] ~= "frame" do
      chunk[#chunk + 1] = lines[index]
      index = index + 1
    end
    local canvas, err = paint.parse(table.concat(chunk, "\n") .. "\n")
    if not canvas then return nil, "frame " .. number .. ": " .. tostring(err) end
    if canvas.width ~= width or canvas.height ~= height then
      return nil, "frame " .. number .. " is a different size"
    end
    frames[#frames + 1] = canvas
  end
  return M.new(frames, fps)
end

return M
end
]==],
  ["slate/lib/pool.lua"] = [==[
-- slate/lib/pool.lua
-- An expandable, mirrored storage pool built on ComputerCraft disk drives.
--
-- Files are split into chunks. Every chunk is written to `mirror` different
-- members, so the pool keeps reading when drives are removed. The placement of
-- every chunk lives in an index file that is replicated on every member, which
-- is what makes adding a drive later safe: old files keep their holders and
-- new writes can use the whole, larger pool.
--
--   local util = dofile("slate/lib/util.lua")
--   local pool = dofile("slate/lib/pool.lua")(util)
--   local disk = pool.format("raid")      -- or pool.open("raid")

return function(util)
  assert(type(util) == "table", "pool.lua needs the util table: dofile(path)(util)")

  local pool = {}

  local DIR = "/raid"
  local DEFAULT_CHUNK = 32 * 1024
  local DEFAULT_MIRROR = 2

  local Pool = {}
  Pool.__index = Pool

  -- -------------------------------------------------------------- helpers

  local function isDrive(name)
    local kinds = peripheral.getType(name)
    if type(kinds) == "table" then
      for _, kind in ipairs(kinds) do
        if kind == "drive" then return true end
      end
      return false
    end
    return kinds == "drive"
  end

  local function readFile(path)
    local handle = fs.open(path, "rb")
    if not handle then return nil end
    local data = handle.readAll()
    handle.close()
    return data
  end

  -- Some ComputerCraft versions return nothing from file.write even when the
  -- write worked, so judge success by the size of the file afterwards.
  local function writeFile(path, data)
    local handle = fs.open(path, "wb")
    if not handle then return nil, "cannot write " .. tostring(path) end
    handle.write(data)
    handle.close()
    if fs.getSize(path) ~= #data then
      return nil, "could not write " .. tostring(path) .. " (disk full?)"
    end
    return true
  end

  local function ensureDir(path)
    if path and not fs.exists(path) then pcall(fs.makeDir, path) end
  end

  local function chunkPath(path, fileId, part)
    return path .. DIR .. "/c" .. fileId .. "-" .. part
  end

  local function readMeta(path)
    local text = readFile(path .. DIR .. "/meta")
    if not text then return nil end
    return util.unserialize(text)
  end

  local function writeMeta(path, poolName, member)
    ensureDir(path .. DIR)
    return writeFile(path .. DIR .. "/meta", util.serialize({ pool = poolName, member = member }))
  end

  local function readIndex(path)
    local text = readFile(path .. DIR .. "/index")
    if not text then return nil end
    return util.unserialize(text)
  end

  local function chooseHolders(online, seed, want)
    local chosen = {}
    local count = #online
    if count == 0 then return chosen end
    local used = {}
    local step = 0
    local target = math.max(1, math.min(want, count))
    while #chosen < target and step < count do
      local index = ((seed - 1 + step) % count) + 1
      if not used[index] then
        used[index] = true
        chosen[#chosen + 1] = online[index]
      end
      step = step + 1
    end
    return chosen
  end

  local function wipeMember(path)
    local dir = path .. DIR
    if not fs.exists(dir) then return end
    local entries = fs.list(dir)
    if entries then
      for _, entry in ipairs(entries) do
        pcall(fs.delete, dir .. "/" .. entry)
      end
    end
    pcall(fs.delete, dir)
  end

  -- ------------------------------------------------------------- assembly

  function pool.drives()
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
      if isDrive(name) then
        local drive = pcall(peripheral.wrap, name) and peripheral.wrap(name) or nil
        local path
        if drive then
          local ok, mount = pcall(drive.getMountPath)
          if ok and type(mount) == "string" and mount ~= "" and fs.exists(mount) then
            path = mount
          end
        end
        found[#found + 1] = { name = name, drive = drive, path = path }
      end
    end
    return found
  end

  function pool.create(name, driveNames, options)
    options = options or {}
    if type(name) ~= "string" or name == "" then
      return nil, "a pool name is required"
    end
    local chunk = tonumber(options.chunkSize) or DEFAULT_CHUNK
    local mirror = tonumber(options.mirror) or DEFAULT_MIRROR

    local wanted
    if driveNames then
      wanted = {}
      for _, driveName in ipairs(driveNames) do wanted[driveName] = true end
    end

    local members = {}
    for _, drive in ipairs(pool.drives()) do
      if drive.path and (not wanted or wanted[drive.name]) then
        local meta = readMeta(drive.path)
        if meta then
          return nil, drive.name .. " already belongs to pool '" .. tostring(meta.pool) .. "'"
        end
        members[#members + 1] = drive
      end
    end
    if #members == 0 then return nil, "no drives with an inserted disk" end

    mirror = math.max(1, math.min(mirror, #members))
    local manifest = {
      name = name,
      seq = 0,
      memberSeq = 0,
      chunkSize = chunk,
      mirror = mirror,
      members = {},
      files = {},
      nextFile = 1,
    }
    local paths = {}
    for index, drive in ipairs(members) do
      local ok, err = writeMeta(drive.path, name, index)
      if not ok then return nil, err end
      manifest.members[index] = {
        name = drive.name,
        added = (os.epoch and os.epoch("utc")) or os.time(),
      }
      manifest.memberSeq = index
      paths[index] = drive.path
    end

    local self = setmetatable({
      name = name,
      manifest = manifest,
      chunkSize = chunk,
      mirror = mirror,
      paths = paths,
    }, Pool)
    local ok, err = self:save()
    if not ok then return nil, err end
    return self
  end

  function pool.format(name, options)
    local names = {}
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        wipeMember(drive.path)
        names[#names + 1] = drive.name
      end
    end
    if #names == 0 then return nil, "no drives with an inserted disk" end
    return pool.create(name, names, options)
  end

  function pool.open(name)
    local newest
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        local meta = readMeta(drive.path)
        if meta and meta.pool == name then
          local index = readIndex(drive.path)
          if index and (not newest or (index.seq or 0) > (newest.seq or 0)) then
            newest = index
          end
        end
      end
    end
    if not newest then return nil, "pool '" .. tostring(name) .. "' was not found" end
    newest.files = newest.files or {}
    newest.members = newest.members or {}

    local self = setmetatable({
      name = name,
      manifest = newest,
      chunkSize = newest.chunkSize or DEFAULT_CHUNK,
      mirror = newest.mirror or DEFAULT_MIRROR,
      paths = {},
    }, Pool)
    self:refresh()
    return self
  end

  -- -------------------------------------------------------------- members

  -- Find the drives that are online right now. This deliberately does not
  -- touch the file index: save() calls it while the in-memory manifest still
  -- holds the changes it is about to write.
  function Pool:refreshPaths()
    self.paths = {}
    local drives = pool.drives()
    for id, member in pairs(self.manifest.members) do
      for _, drive in ipairs(drives) do
        if drive.path and drive.name == member.name then
          local meta = readMeta(drive.path)
          if meta and meta.pool == self.name and meta.member == id then
            self.paths[id] = drive.path
            break
          end
        end
      end
    end
  end

  -- Pick up changes another handle (another window, or a host serving a
  -- request) has written since this pool was opened. refresh() used to update
  -- only the drive paths, so a long-lived handle could keep serving a stale
  -- file index forever. Drive paths are refreshed first, then the newest index
  -- among the online members replaces the cached one.
  function Pool:refresh()
    self:refreshPaths()
    local newest
    for _, path in pairs(self.paths) do
      local index = readIndex(path)
      if index and index.name == self.name
        and (not newest or (index.seq or 0) > (newest.seq or 0)) then
        newest = index
      end
    end
    if newest then
      newest.files = newest.files or {}
      newest.members = newest.members or {}
      self.manifest = newest
      self.chunkSize = newest.chunkSize or self.chunkSize
      self.mirror = newest.mirror or self.mirror
    end
  end

  function Pool:onlineIds()
    local ids = {}
    for id in pairs(self.manifest.members) do
      if self.paths[id] then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
  end

  function Pool:save()
    self:refreshPaths()
    local online = self:onlineIds()
    if #online == 0 then return nil, "no pool members online" end
    self.manifest.seq = (self.manifest.seq or 0) + 1
    local blob = util.serialize(self.manifest)
    local written = 0
    for _, id in ipairs(online) do
      local path = self.paths[id]
      ensureDir(path .. DIR)
      if writeFile(path .. DIR .. "/index", blob) then written = written + 1 end
    end
    if written == 0 then return nil, "could not write the pool index" end
    return true
  end

  function Pool:addDrive(peripheralName)
    self:refresh()
    local target
    for _, drive in ipairs(pool.drives()) do
      if drive.name == peripheralName then target = drive end
    end
    if not target then return nil, "there is no drive called " .. tostring(peripheralName) end
    if not target.path then return nil, "that drive has no disk inserted" end
    local meta = readMeta(target.path)
    if meta then
      return nil, "that disk already belongs to pool '" .. tostring(meta.pool) .. "'"
    end

    local id = (self.manifest.memberSeq or 0) + 1
    local ok, err = writeMeta(target.path, self.name, id)
    if not ok then return nil, err end

    self.manifest.memberSeq = id
    self.manifest.members[id] = {
      name = target.name,
      added = (os.epoch and os.epoch("utc")) or os.time(),
    }
    self.paths[id] = target.path

    local saved, saveErr = self:save()
    if not saved then
      self.manifest.members[id] = nil
      self.paths[id] = nil
      pcall(fs.delete, target.path .. DIR .. "/meta")
      return nil, saveErr
    end
    return id
  end

  -- --------------------------------------------------------------- chunks

  function Pool:writeChunk(id, fileId, part, data)
    local path = self.paths[id]
    if not path then return nil, "member " .. tostring(id) .. " is offline" end
    ensureDir(path .. DIR)
    local target = chunkPath(path, fileId, part)
    local ok, err = writeFile(target, data)
    if not ok then return nil, err end
    local check = readFile(target)
    if check ~= data then
      pcall(fs.delete, target)
      return nil, "verification failed on member " .. tostring(id)
    end
    return true
  end

  function Pool:discard(fileId, parts)
    for _, path in pairs(self.paths) do
      if path then
        for part = 1, parts do
          pcall(fs.delete, chunkPath(path, fileId, part))
        end
      end
    end
  end

  function Pool:write(filePath, data)
    if type(filePath) ~= "string" or filePath == "" then
      return nil, "a file name is required"
    end
    if type(data) ~= "string" then
      return nil, "file contents must be a string"
    end

    self:refresh()
    local online = self:onlineIds()
    if #online == 0 then return nil, "no pool members online" end

    if self.manifest.files[filePath] then
      local ok, err = self:delete(filePath)
      if not ok then return nil, err end
      self:refresh()
      online = self:onlineIds()
    end

    local copies = math.max(1, math.min(self.mirror or 1, #online))
    local needed = #data * copies
    if needed > 0 then
      local free = 0
      for _, id in ipairs(online) do free = free + fs.getFreeSpace(self.paths[id]) end
      if free < needed + 2048 then
        return nil, string.format(
          "pool is full: %s needed, %s free - add a drive (A) then balance (B)",
          util.formatBytes(needed), util.formatBytes(free))
      end
    end

    local fileId = self.manifest.nextFile or 1
    local parts = math.max(1, math.ceil(#data / self.chunkSize))
    local entry = { id = fileId, size = #data, chunks = {} }

    for part = 1, parts do
      local bytes = data:sub((part - 1) * self.chunkSize + 1, part * self.chunkSize)
      local chunk = { len = #bytes, hash = util.checksum(bytes), holders = {} }
      for _, id in ipairs(chooseHolders(online, part + fileId, self.mirror)) do
        if self:writeChunk(id, fileId, part, bytes) then
          chunk.holders[#chunk.holders + 1] = id
        end
      end
      if #chunk.holders == 0 then
        self:discard(fileId, parts)
        return nil, "could not store part " .. part
      end
      entry.chunks[part] = chunk
    end

    self.manifest.nextFile = fileId + 1
    self.manifest.files[filePath] = entry
    local ok, err = self:save()
    if not ok then
      self.manifest.files[filePath] = nil
      self:discard(fileId, parts)
      return nil, err
    end
    return true
  end

  function Pool:readChunk(entry, part, chunk)
    for _, id in ipairs(chunk.holders or {}) do
      local path = self.paths[id]
      if path then
        local bytes = readFile(chunkPath(path, entry.id, part))
        if bytes and #bytes == (chunk.len or #bytes) and util.checksum(bytes) == chunk.hash then
          return bytes
        end
      end
    end
    return nil
  end

  function Pool:read(filePath)
    self:refresh()
    local entry = self.manifest.files[filePath]
    if not entry then return nil, "no such file: " .. tostring(filePath) end

    local pieces = {}
    for part, chunk in ipairs(entry.chunks) do
      local bytes = self:readChunk(entry, part, chunk)
      if not bytes then
        return nil, "part " .. part .. " of '" .. filePath .. "' is missing or corrupt"
      end
      pieces[#pieces + 1] = bytes
    end
    local data = table.concat(pieces)
    if #data ~= entry.size then
      return nil, "size mismatch for '" .. filePath .. "'"
    end
    return data
  end

  function Pool:delete(filePath)
    self:refresh()
    local entry = self.manifest.files[filePath]
    if not entry then return nil, "no such file" end
    for part, chunk in ipairs(entry.chunks) do
      for _, id in ipairs(chunk.holders) do
        local path = self.paths[id]
        if path then pcall(fs.delete, chunkPath(path, entry.id, part)) end
      end
    end
    self.manifest.files[filePath] = nil
    return self:save()
  end

  -- --------------------------------------------------------------- status

  function Pool:fileCount()
    self:refresh()
    local count = 0
    for _ in pairs(self.manifest.files) do count = count + 1 end
    return count
  end

  function Pool:list()
    self:refresh()
    local names = {}
    for name in pairs(self.manifest.files) do names[#names + 1] = name end
    table.sort(names)
    local out = {}
    for _, name in ipairs(names) do
      out[#out + 1] = { path = name, size = self.manifest.files[name].size }
    end
    return out
  end

  function Pool:status()
    self:refresh()
    local rows = {}
    for id, member in pairs(self.manifest.members) do
      local path = self.paths[id]
      local chunks = 0
      if path then
        local entries = fs.list(path .. DIR)
        if entries then
          for _, entry in ipairs(entries) do
            if entry:sub(1, 1) == "c" then chunks = chunks + 1 end
          end
        end
      end
      rows[#rows + 1] = {
        id = id,
        name = member.name,
        added = member.added,
        online = path ~= nil,
        path = path,
        free = path and fs.getFreeSpace(path) or 0,
        capacity = path and fs.getCapacity(path) or 0,
        chunks = chunks,
      }
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
  end

  function Pool:usage()
    local rows = self:status()
    local free = 0
    local chunks = 0
    local online = 0
    local capacity = 0
    for _, row in ipairs(rows) do
      if row.online then online = online + 1 end
      free = free + row.free
      capacity = capacity + row.capacity
      chunks = chunks + row.chunks
    end
    local mirror = math.max(1, self.mirror or 1)
    return {
      members = #rows,
      online = online,
      free = free,
      capacity = capacity,
      usable = math.floor(free / mirror),
      chunks = chunks,
      files = self:fileCount(),
    }
  end

  function Pool:verify()
    self:refresh()
    local online = self:onlineIds()
    local configured = math.max(1, self.mirror or 1)
    local want = configured
    local report = {
      files = 0,
      chunks = 0,
      copies = 0,
      corrupt = 0,
      missing = 0,
      lost = 0,
      degraded = 0,
      healthy = #online >= configured,
      online = (#online),
      mirror = configured,
      missingMembers = math.max(0, configured - #online),
    }
    for filePath, entry in pairs(self.manifest.files) do
      report.files = report.files + 1
      for part, chunk in ipairs(entry.chunks) do
        report.chunks = report.chunks + 1
        local live = 0
        for _, id in ipairs(chunk.holders) do
          local path = self.paths[id]
          if path then
            local bytes = readFile(chunkPath(path, entry.id, part))
            if not bytes then
              report.missing = report.missing + 1
            elseif util.checksum(bytes) ~= chunk.hash then
              report.corrupt = report.corrupt + 1
            else
              live = live + 1
            end
          end
        end
        report.copies = report.copies + live
        if live == 0 then
          report.lost = report.lost + 1
          report.healthy = false
        elseif live < want then
          report.degraded = report.degraded + 1
          report.healthy = false
        end
      end
    end
    return report
  end

  -- Bring every chunk back up to `mirror` good copies across the online
  -- members, dropping damaged copies along the way.
  function Pool:repair()
    self:refresh()
    local online = self:onlineIds()
    local report = { chunks = 0, copied = 0, bad = 0, lost = 0, healthy = true }
    if #online == 0 then
      report.healthy = false
      return report
    end

    local want = math.min(math.max(1, self.mirror or 1), #online)
    for _, entry in pairs(self.manifest.files) do
      for part, chunk in ipairs(entry.chunks) do
        report.chunks = report.chunks + 1
        local good, holders, broken, live = nil, {}, {}, 0
        for _, id in ipairs(chunk.holders) do
          local path = self.paths[id]
          if not path then
            -- keep offline copies in the index: their disk may come back
            holders[#holders + 1] = id
          else
            local bytes = readFile(chunkPath(path, entry.id, part))
            if bytes and util.checksum(bytes) == chunk.hash then
              holders[#holders + 1] = id
              live = live + 1
              good = good or bytes
            else
              broken[#broken + 1] = { id = id, path = path }
            end
          end
        end

        if not good then
          report.lost = report.lost + 1
          report.healthy = false
        else
          for _, copy in ipairs(broken) do
            pcall(fs.delete, chunkPath(copy.path, entry.id, part))
            report.bad = report.bad + 1
          end
          local targets = {}
          for _, id in ipairs(online) do
            if not util.contains(holders, id) then targets[#targets + 1] = id end
          end
          local index = 1
          while live < want and targets[index] do
            local id = targets[index]
            index = index + 1
            if self:writeChunk(id, entry.id, part, good) then
              holders[#holders + 1] = id
              live = live + 1
              report.copied = report.copied + 1
            end
          end
          chunk.holders = holders
        end
      end
    end

    local ok = self:save()
    if not ok then report.healthy = false end
    return report
  end

  -- Move copies off the fullest drives onto the emptiest ones. Run this after
  -- adding a drive so the new space is actually usable.
  function Pool:rebalance()
    self:refresh()
    local online = self:onlineIds()
    local report = { checked = 0, moved = 0 }
    if #online < 2 then return report end

    local function freeSpaceOf(id)
      local path = self.paths[id]
      return path and fs.getFreeSpace(path) or 0
    end

    for _, entry in pairs(self.manifest.files) do
      for part, chunk in ipairs(entry.chunks) do
        report.checked = report.checked + 1
        local holders = {}
        for _, id in ipairs(chunk.holders) do
          if self.paths[id] then holders[#holders + 1] = id end
        end
        if #holders >= 2 then
          table.sort(holders, function(a, b) return freeSpaceOf(a) < freeSpaceOf(b) end)
          local source = holders[1]
          local destination
          for _, id in ipairs(online) do
            if not util.contains(chunk.holders, id) then
              if not destination or freeSpaceOf(id) > freeSpaceOf(destination) then
                destination = id
              end
            end
          end
          if destination and freeSpaceOf(destination) > freeSpaceOf(source) + (chunk.len or 0) + 1024 then
            local bytes = self:readChunk(entry, part, chunk)
            if bytes and self:writeChunk(destination, entry.id, part, bytes) then
              local path = self.paths[source]
              if path then pcall(fs.delete, chunkPath(path, entry.id, part)) end
              for index, id in ipairs(chunk.holders) do
                if id == source then
                  chunk.holders[index] = destination
                  break
                end
              end
              report.moved = report.moved + 1
            end
          end
        end
      end
    end

    if report.moved > 0 then self:save() end
    return report
  end

  return pool
end
]==],
  ["slate/lib/raidaccess.lua"] = [==[
-- slate/lib/raidaccess.lua : who may see or touch a file in the RAID pool.
--
-- Paths are pool-relative, e.g. "users/alice/notes.txt". Account records
-- (users/<key>.user) are never browser files: the Accounts app owns them.
-- A normal user stays inside users/<key>/; administrators and the shared
-- folder are open to everybody.
--
--   local raidaccess = dofile(root .. "/lib/raidaccess.lua")
--   if raidaccess.allowed(ctx.account, entry.path) then ... end
local M = {}

function M.isAccountFile(name)
  return tostring(name):match("^users/[%w_%-]+%.user$") ~= nil
end

function M.allowed(account, name)
  name = tostring(name or "")
  if M.isAccountFile(name) then return false end
  if not account or account.admin then return true end
  if name == "users" then return true end
  if name:sub(1, 6) ~= "users/" then return true end
  local home = "users/" .. tostring(account.key or "")
  if name == home or name:sub(1, #home + 1) == home .. "/" then return true end
  return false
end

-- Why a path was refused, for a message the user can read.
function M.reason(account, name)
  if M.isAccountFile(name) then
    return "account files are managed by the Accounts app"
  end
  return "you can only use your own folder in the RAID"
end

return M
]==],
  ["slate/lib/raidpath.lua"] = [==[
-- slate/lib/raidpath.lua : the RAID paths people type.
--
-- Anything that asks for a file location should accept the RAID the same way
-- the Files app shows it: /raid/users/bob/notes.md. The pool itself stores
-- that file as users/bob/notes.md, so this turns one into the other.
--
--   local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
--   local poolPath = raidpath.pool("/raid/users/bob/notes.md")
return {
  -- "/raid/users/bob/notes.md", "raid/users/bob/notes.md" and
  -- "/users/bob/notes.md" all mean users/bob/notes.md. nil when the text has
  -- no file name in it.
  pool = function(text)
    local clean = tostring(text or ""):gsub("\\", "/"):gsub("^%s+", ""):gsub("%s+$", "")
    clean = clean:gsub("^/+", "")
    if clean == "raid" then return nil end
    clean = clean:gsub("^raid/+", "")
    local parts = {}
    for piece in clean:gmatch("[^/]+") do
      if piece == ".." then
        table.remove(parts)
      elseif piece ~= "." then
        parts[#parts + 1] = piece
      end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "/")
  end,

  -- The path to show back to a person, e.g. "/raid/users/bob/notes.md".
  show = function(poolPath)
    return "/raid/" .. tostring(poolPath or "")
  end,
}
]==],
  ["slate/lib/screen.lua"] = [==[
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
]==],
  ["slate/lib/services.lua"] = [==[
-- slate/lib/services.lua : the server side of the Slate Web services.
--
-- Slate Board, Slate Mail and Slate Drop all keep their data inside the
-- hosting account's own RAID folder:
--
--   users/<key>/board/rooms/<id>/meta      one room
--   users/<key>/board/rooms/<id>/posts/<n> one message
--   users/<key>/board/admin                admin password hash
--   users/<key>/mail/<box>/<n>             one mail message
--   users/<key>/drop/<name>                one shared file
--
-- Hosting apps hand network requests to services.handler(), and the clients
-- call services.dispatch() directly when the server is this computer.
--
--   local services = dofile(ctx.root .. "/lib/services.lua")(ctx, util)
return function(ctx, util)
  local services = {}
  local sha256 = dofile((ctx.root or "slate") .. "/lib/sha256.lua")

  services.BOARD_POST_MAX = 400
  services.MAIL_SUBJECT_MAX = 80
  services.MAIL_BODY_MAX = 4096
  services.DROP_MAX = 8192
  -- A painting attached to a mail or a post. Kept small enough that the
  -- whole message still fits one modem packet.
  services.ART_MAX = 5500

  local function now()
    local ok, value = pcall(os.epoch, "utc")
    if ok and value then return value end
    return os.time() * 1000
  end

  local function folder(key)
    return "users/" .. tostring(key) .. "/"
  end

  local function slug(text, limit)
    local key = tostring(text or ""):lower()
    key = key:gsub("[^%w_%-]", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return key:sub(1, limit or 24)
  end

  local function salt()
    return sha256.hex(tostring(now()) .. ":" .. tostring(math.random(1, 100000000)))
  end

  local function hash(saltValue, password)
    return sha256.hex("slate-web:" .. tostring(saltValue) .. ":" .. tostring(password))
  end

  local function checkPassword(meta, password)
    if not meta or meta.hash == nil or meta.hash == "" then return true end
    return hash(meta.salt, password or "") == meta.hash
  end

  local function fresh(disk)
    if disk and disk.refresh then disk:refresh() end
    return disk
  end

  -- Direct children of a prefix: name -> { dir = bool, size = number }, in
  -- the order the pool listed them. ".keep" markers are not children.
  local function entries(disk, prefix)
    local out, order = {}, {}
    if not disk then return out, order end
    for _, entry in ipairs(disk:list()) do
      if entry.path:sub(1, #prefix) == prefix then
        local rest = entry.path:sub(#prefix + 1)
        if rest ~= "" and rest ~= ".keep" then
          local child = rest:match("^([^/]+)")
          if child then
            if not out[child] then
              out[child] = { dir = false, size = 0 }
              order[#order + 1] = child
            end
            if rest:find("/", 1, true) then
              out[child].dir = true
            else
              out[child].size = entry.size or 0
            end
          end
        end
      end
    end
    return out, order
  end

  local function ensure(disk, prefix)
    local _, order = entries(disk, prefix)
    if #order > 0 then return true end
    local ok, err = disk:write(prefix .. ".keep", "")
    if not ok then return nil, err end
    return true
  end

  -- Attachments are ordinary .paint documents. Returns the clean art and a
  -- name, or nil and why it cannot be attached.
  local paintLib
  local function cleanArt(args)
    local art = tostring(args.art or "")
    if art == "" then return "", "" end
    if #art > services.ART_MAX then
      return nil, "the painting is too big to attach (limit " .. services.ART_MAX .. " bytes)"
    end
    paintLib = paintLib or dofile((ctx.root or "/slate") .. "/lib/paint.lua")
    if not paintLib.parse(art) then
      return nil, "the attachment is not a Slate painting"
    end
    local name = util.trim(tostring(args.artName or "painting.paint"))
    if name == "" then name = "painting.paint" end
    if #name > 60 then name = name:sub(1, 60) end
    return art, name
  end

  local function writeTable(disk, path, value)
    local ok, err = disk:write(path, util.serialize(value))
    if not ok then return nil, err end
    return true
  end

  local function readTable(disk, path)
    fresh(disk)
    local text = disk:read(path)
    if not text then return nil end
    local value = util.unserialize(text)
    if type(value) ~= "table" then return nil end
    return value
  end

  local function nextNumber(disk, prefix)
    local _, order = entries(disk, prefix)
    local highest = 0
    for _, name in ipairs(order) do
      local value = tonumber(name)
      if value and value > highest then highest = value end
    end
    return highest + 1
  end

  -- ----------------------------------------------------------------- board

  local function boardBase(key) return folder(key) .. "board/" end
  local function roomPath(key, id)
    return boardBase(key) .. "rooms/" .. tostring(id) .. "/"
  end

  function services.boardList(disk, key)
    fresh(disk)
    local _, order = entries(disk, boardBase(key) .. "rooms/")
    local rooms = {}
    for _, id in ipairs(order) do
      local meta = readTable(disk, roomPath(key, id) .. "meta")
      if meta and meta.name then
        local _, posts = entries(disk, roomPath(key, id) .. "posts/")
        rooms[#rooms + 1] = {
          id = id,
          name = tostring(meta.name),
          owner = tostring(meta.owner or "?"),
          locked = (meta.hash or "") ~= "",
          posts = #posts,
          created = tonumber(meta.created) or 0,
        }
      end
    end
    table.sort(rooms, function(a, b)
      if a.created ~= b.created then return a.created < b.created end
      return a.id < b.id
    end)
    return { rooms = rooms, admin = services.boardHasAdmin(disk, key) }
  end

  function services.boardCreate(disk, key, args)
    args = args or {}
    local name = util.trim(tostring(args.name or ""))
    if name == "" then return { error = "a room needs a name" } end
    if #name > 24 then return { error = "room names are limited to 24 characters" } end
    fresh(disk)
    if not ensure(disk, boardBase(key) .. "rooms/") then
      return { error = "the host cannot make the board folder" }
    end

    local _, order = entries(disk, boardBase(key) .. "rooms/")
    -- Two rooms with the same name are impossible to tell apart in a menu, so
    -- the second one is refused instead of quietly shadowing the first.
    for _, id in ipairs(order) do
      local existing = readTable(disk, roomPath(key, id) .. "meta")
      if existing and tostring(existing.name):lower() == name:lower() then
        return { error = "a room called " .. tostring(existing.name) .. " already exists" }
      end
    end
    local nextId = 1
    for _, id in ipairs(order) do
      local number = tonumber(id:match("^room%-(%d+)$"))
      if number and number >= nextId then nextId = number + 1 end
    end
    local id = "room-" .. nextId

    local password = tostring(args.password or "")
    local saltValue = salt()
    local meta = {
      name = name,
      owner = tostring(args.owner or "?"),
      created = now(),
      salt = saltValue,
      hash = #password > 0 and hash(saltValue, password) or "",
    }
    local ok, err = writeTable(disk, roomPath(key, id) .. "meta", meta)
    if not ok then return { error = tostring(err) } end
    ensure(disk, roomPath(key, id) .. "posts/")
    return { id = id, name = name, locked = #password > 0 }
  end

  function services.boardRead(disk, key, args)
    args = args or {}
    local id = tostring(args.room or "")
    local meta = readTable(disk, roomPath(key, id) .. "meta")
    if not meta then return { error = "no such room" } end
    if not checkPassword(meta, args.password) then
      return { error = "that room needs a password" }
    end

    fresh(disk)
    local _, order = entries(disk, roomPath(key, id) .. "posts/")
    table.sort(order, function(a, b)
      return (tonumber(a) or 0) < (tonumber(b) or 0)
    end)
    local posts = {}
    for _, name in ipairs(order) do
      local post = readTable(disk, roomPath(key, id) .. "posts/" .. name)
      if post then
        local art = tostring(post.art or "")
        posts[#posts + 1] = {
          index = tonumber(name) or 0,
          from = tostring(post.from or "?"),
          text = tostring(post.text or ""),
          time = tonumber(post.time) or 0,
          hasArt = art ~= "",
          artName = art ~= "" and tostring(post.artName or "painting") or nil,
        }
      end
    end
    return { id = id, name = tostring(meta.name), posts = posts }
  end

  function services.boardPost(disk, key, args)
    args = args or {}
    local id = tostring(args.room or "")
    local meta = readTable(disk, roomPath(key, id) .. "meta")
    if not meta then return { error = "no such room" } end
    if not checkPassword(meta, args.password) then
      return { error = "that room needs a password" }
    end

    local text = util.trim(tostring(args.text or ""))
    local from = util.trim(tostring(args.from or "?"))
    if text == "" then return { error = "the message is empty" } end
    if #text > services.BOARD_POST_MAX then
      return { error = "messages are limited to " .. services.BOARD_POST_MAX .. " characters" }
    end
    if from == "" then from = "?" end

    local art, artName = cleanArt(args)
    if art == nil then return { error = artName } end
    if #text + #art > services.ART_MAX + services.BOARD_POST_MAX then
      return { error = "the post and its painting are too big together" }
    end

    fresh(disk)
    local index = nextNumber(disk, roomPath(key, id) .. "posts/")
    local ok, err = writeTable(disk, roomPath(key, id) .. "posts/" .. index, {
      from = from, text = text, time = now(),
      art = art ~= "" and art or nil,
      artName = art ~= "" and artName or nil,
    })
    if not ok then return { error = tostring(err) } end
    return { ok = true, index = index }
  end

  -- Fetch the painting on one post, separately from the post list, so a room
  -- with several paintings never becomes one huge modem message.
  function services.boardArt(disk, key, args)
    args = args or {}
    local id = tostring(args.room or "")
    local meta = readTable(disk, roomPath(key, id) .. "meta")
    if not meta then return { error = "no such room" } end
    if not checkPassword(meta, args.password) then
      return { error = "that room needs a password" }
    end
    local index = tonumber(args.post)
    if not index then return { error = "which post?" } end
    local post = readTable(disk, roomPath(key, id) .. "posts/" .. math.floor(index))
    if not post or tostring(post.art or "") == "" then
      return { error = "that post has no painting" }
    end
    return { art = post.art, artName = tostring(post.artName or "painting") }
  end

  function services.boardHasAdmin(disk, key)
    local meta = readTable(disk, boardBase(key) .. "admin")
    return meta ~= nil and (meta.hash or "") ~= ""
  end

  function services.boardSetAdmin(disk, key, password)
    password = tostring(password or "")
    if #password == 0 then
      disk:delete(boardBase(key) .. "admin")
      return { ok = true, removed = true }
    end
    if not ensure(disk, boardBase(key)) then
      return { error = "the host cannot make the board folder" }
    end
    local saltValue = salt()
    local ok, err = writeTable(disk, boardBase(key) .. "admin", {
      salt = saltValue, hash = hash(saltValue, password),
    })
    if not ok then return { error = tostring(err) } end
    return { ok = true }
  end

  function services.boardCheckAdmin(disk, key, password)
    return checkPassword(readTable(disk, boardBase(key) .. "admin"), password)
  end

  -- Moderation needs an admin password to have been set: an empty admin file
  -- must not mean "everyone is an admin".
  local function adminAllowed(disk, key, password)
    local meta = readTable(disk, boardBase(key) .. "admin")
    if not meta or (meta.hash or "") == "" then return false end
    return checkPassword(meta, password)
  end

  function services.boardDeletePost(disk, key, args)
    args = args or {}
    if not adminAllowed(disk, key, args.admin) then
      return { error = "the admin password is wrong, or this board has no admin password yet" }
    end
    local index = tonumber(args.post)
    if not index then return { error = "which post should go?" } end
    local path = roomPath(key, tostring(args.room or "")) .. "posts/" .. math.floor(index)
    if not disk:read(path) then return { error = "no such post" } end
    local ok, err = disk:delete(path)
    if not ok then return { error = tostring(err) } end
    return { ok = true }
  end

  function services.boardDeleteRoom(disk, key, args)
    args = args or {}
    if not adminAllowed(disk, key, args.admin) then
      return { error = "the admin password is wrong, or this board has no admin password yet" }
    end
    local id = tostring(args.room or "")
    if not readTable(disk, roomPath(key, id) .. "meta") then
      return { error = "no such room" }
    end
    fresh(disk)
    local prefix = roomPath(key, id)
    local doomed = {}
    for _, entry in ipairs(disk:list()) do
      if entry.path:sub(1, #prefix) == prefix then doomed[#doomed + 1] = entry.path end
    end
    local removed = 0
    for _, path in ipairs(doomed) do
      if disk:delete(path) then removed = removed + 1 end
    end
    return { ok = true, removed = removed }
  end

  -- ------------------------------------------------------------------ mail

  local function mailBase(key) return folder(key) .. "mail/" end

  local function mailbox(disk, key, user)
    local box = slug(user, 24)
    if box == "" then return nil end
    local ok = ensure(disk, mailBase(key) .. box .. "/")
    if not ok then return nil end
    return box
  end

  function services.mailboxes(disk, key)
    fresh(disk)
    local _, order = entries(disk, mailBase(key))
    local boxes = {}
    for _, box in ipairs(order) do
      local _, messages = entries(disk, mailBase(key) .. box .. "/")
      boxes[#boxes + 1] = { name = box, messages = #messages }
    end
    table.sort(boxes, function(a, b) return a.name < b.name end)
    return { boxes = boxes }
  end

  function services.mailSend(disk, key, args)
    args = args or {}
    local box = mailbox(disk, key, args.to)
    if not box then return { error = "that mailbox name cannot be used" } end

    local subject = util.trim(tostring(args.subject or ""))
    if subject == "" then subject = "(no subject)" end
    if #subject > services.MAIL_SUBJECT_MAX then
      return { error = "subjects are limited to " .. services.MAIL_SUBJECT_MAX .. " characters" }
    end
    local body = tostring(args.body or "")
    if #body > services.MAIL_BODY_MAX then
      return { error = "messages are limited to " .. services.MAIL_BODY_MAX .. " characters" }
    end
    local art, artName = cleanArt(args)
    if art == nil then return { error = artName } end
    if #body + #art > services.ART_MAX + 1200 then
      return { error = "the message and its painting are too big together" }
    end

    fresh(disk)
    local index = nextNumber(disk, mailBase(key) .. box .. "/")
    local ok, err = writeTable(disk, mailBase(key) .. box .. "/" .. index, {
      from = util.trim(tostring(args.from or "?")) or "?",
      subject = subject,
      body = body,
      time = now(),
      read = false,
      art = art ~= "" and art or nil,
      artName = art ~= "" and artName or nil,
    })
    if not ok then return { error = tostring(err) } end
    return { ok = true, box = box, index = index }
  end

  function services.mailInbox(disk, key, args)
    args = args or {}
    local box = slug(args.user, 24)
    if box == "" then return { messages = {}, unread = 0 } end

    fresh(disk)
    local _, order = entries(disk, mailBase(key) .. box .. "/")
    local messages = {}
    for _, name in ipairs(order) do
      local index = tonumber(name)
      if index then
        local message = readTable(disk, mailBase(key) .. box .. "/" .. name)
        if message then
          messages[#messages + 1] = {
            index = index,
            from = tostring(message.from or "?"),
            subject = tostring(message.subject or "(no subject)"),
            time = tonumber(message.time) or 0,
            read = message.read and true or false,
            hasArt = tostring(message.art or "") ~= "",
            artName = tostring(message.art or "") ~= ""
              and tostring(message.artName or "painting") or nil,
          }
        end
      end
    end
    table.sort(messages, function(a, b) return a.index < b.index end)

    local unread = 0
    for _, message in ipairs(messages) do
      if not message.read then unread = unread + 1 end
    end
    return { box = box, messages = messages, unread = unread }
  end

  function services.mailRead(disk, key, args)
    args = args or {}
    local box = slug(args.user, 24)
    local index = tonumber(args.index)
    if box == "" or not index then return { error = "which message?" } end

    local path = mailBase(key) .. box .. "/" .. math.floor(index)
    local message = readTable(disk, path)
    if not message then return { error = "no such message" } end
    if not message.read then
      message.read = true
      writeTable(disk, path, message)
    end
    return {
      from = tostring(message.from or "?"),
      subject = tostring(message.subject or "(no subject)"),
      body = tostring(message.body or ""),
      time = tonumber(message.time) or 0,
      art = tostring(message.art or "") ~= "" and tostring(message.art) or nil,
      artName = tostring(message.art or "") ~= "" and tostring(message.artName or "painting") or nil,
    }
  end

  function services.mailDelete(disk, key, args)
    args = args or {}
    local box = slug(args.user, 24)
    local index = tonumber(args.index)
    if box == "" or not index then return { error = "which message?" } end
    local path = mailBase(key) .. box .. "/" .. math.floor(index)
    if not disk:read(path) then return { error = "no such message" } end
    local ok, err = disk:delete(path)
    if not ok then return { error = tostring(err) } end
    return { ok = true }
  end

  -- ------------------------------------------------------------------ drop

  local function dropBase(key) return folder(key) .. "drop/" end

  local function safeName(name)
    local clean = tostring(name or ""):gsub("[^%w%._%-]", "_")
    clean = clean:gsub("^%.+", "")
    return clean:sub(1, 32)
  end

  function services.dropList(disk, key)
    fresh(disk)
    local _, order = entries(disk, dropBase(key))
    local files = {}
    for _, name in ipairs(order) do
      local record = readTable(disk, dropBase(key) .. name)
      if record and record.body ~= nil then
        files[#files + 1] = {
          name = name,
          size = #tostring(record.body),
          from = tostring(record.from or "?"),
          time = tonumber(record.time) or 0,
        }
      end
    end
    table.sort(files, function(a, b) return a.name:lower() < b.name:lower() end)
    return { files = files }
  end

  function services.dropPut(disk, key, args)
    args = args or {}
    local name = safeName(args.name)
    if name == "" then return { error = "that file name cannot be used" } end
    local body = tostring(args.body or "")
    if #body == 0 then return { error = "the file is empty" } end
    if #body > services.DROP_MAX then
      return { error = "files are limited to " .. services.DROP_MAX .. " bytes" }
    end
    if not ensure(disk, dropBase(key)) then
      return { error = "the host cannot make the drop folder" }
    end
    fresh(disk)
    local replaced = disk:read(dropBase(key) .. name) ~= nil
    local ok, err = writeTable(disk, dropBase(key) .. name, {
      body = body,
      from = util.trim(tostring(args.from or "?")) or "?",
      time = now(),
    })
    if not ok then return { error = tostring(err) } end
    return { ok = true, name = name, size = #body, replaced = replaced }
  end

  function services.dropGet(disk, key, args)
    args = args or {}
    local name = safeName(args.name)
    local record = readTable(disk, dropBase(key) .. name)
    if not record or record.body == nil then return { error = "no such file" } end
    return { name = name, body = tostring(record.body), from = tostring(record.from or "?") }
  end

  function services.dropDelete(disk, key, args)
    args = args or {}
    local name = safeName(args.name)
    local path = dropBase(key) .. name
    if not disk:read(path) then return { error = "no such file" } end
    local ok, err = disk:delete(path)
    if not ok then return { error = tostring(err) } end
    return { ok = true }
  end

  -- ------------------------------------------------------------ service PIN
  -- A shared secret for the network services. It is kept in the host's own
  -- RAID folder, never sent as part of a page, and asked for once per client
  -- session. Empty means open, which is the right default on one computer but
  -- a poor one on a shared channel.
  local function pinPath(key)
    return folder(key) .. ".servicepin"
  end

  function services.servicePin(disk, key)
    if not disk then return "" end
    return tostring(disk:read(pinPath(key)) or "")
  end

  function services.setServicePin(disk, key, pin)
    if not disk then return nil, "there is no storage pool" end
    pin = tostring(pin or "")
    local ok, err = disk:write(pinPath(key), pin)
    if not ok then return nil, err end
    return true
  end

  -- Give a networked host a PIN on its first run. A host with no modem can
  -- stay open because only this computer can reach it.
  function services.ensureServicePin(disk, key, networked)
    local pin = services.servicePin(disk, key)
    if pin == "" and networked then
      pin = tostring(math.random(1000, 9999))
      services.setServicePin(disk, key, pin)
    end
    return pin
  end

  -- -------------------------------------------------------------- dispatch

  local function fail(reason) return { error = tostring(reason) } end

  function services.dispatch(kind, disk, key, action, args)
    if not disk then return fail("the host has no RAID") end
    kind = tostring(kind or "")
    action = tostring(action or "")

    if kind == "board" then
      if action == "list" then return services.boardList(disk, key) end
      if action == "read" then return services.boardRead(disk, key, args) end
      if action == "art" then return services.boardArt(disk, key, args) end
      if action == "post" then return services.boardPost(disk, key, args) end
      if action == "new" then return services.boardCreate(disk, key, args) end
      if action == "deletePost" then return services.boardDeletePost(disk, key, args) end
      if action == "deleteRoom" then return services.boardDeleteRoom(disk, key, args) end
      return fail("the board does not know that request")
    end

    if kind == "mail" then
      if action == "send" then return services.mailSend(disk, key, args) end
      if action == "inbox" then return services.mailInbox(disk, key, args) end
      if action == "read" then return services.mailRead(disk, key, args) end
      if action == "delete" then return services.mailDelete(disk, key, args) end
      if action == "boxes" then return services.mailboxes(disk, key) end
      return fail("the mail server does not know that request")
    end

    if kind == "drop" then
      if action == "list" then return services.dropList(disk, key) end
      if action == "get" then return services.dropGet(disk, key, args) end
      if action == "put" then return services.dropPut(disk, key, args) end
      if action == "delete" then return services.dropDelete(disk, key, args) end
      return fail("the drop does not know that request")
    end

    return fail("that service is not offered here")
  end

  -- What a hosting app gives to web.serve.
  function services.handler(kind, disk, key)
    return function(action, args, from)
      return services.dispatch(kind, disk, key, action, args or {})
    end
  end

  return services
end
]==],
  ["slate/lib/sha256.lua"] = [==[
-- slate/lib/sha256.lua : SHA-256 in plain Lua, no bit32 required.
-- Used to store salted password hashes in the account files.

local sha256 = {}

local MOD = 4294967296

-- Bitwise operations on 32-bit values, four bits at a time so the lookup
-- tables stay small enough for a ComputerCraft computer.
local function buildTable(keep)
  local lookup = {}
  for a = 0, 15 do
    for b = 0, 15 do
      local value, bit = 0, 1
      local x, y = a, b
      for _ = 1, 4 do
        local abit, bbit = x % 2, y % 2
        if keep(abit, bbit) then value = value + bit end
        x, y = (x - abit) / 2, (y - bbit) / 2
        bit = bit * 2
      end
      lookup[a * 16 + b + 1] = value
    end
  end
  return lookup
end

local AND_TABLE = buildTable(function(a, b) return a == 1 and b == 1 end)
local XOR_TABLE = buildTable(function(a, b) return a ~= b end)

local function bitop(a, b, lookup)
  local result, scale = 0, 1
  for _ = 1, 8 do
    local an, bn = a % 16, b % 16
    result = result + lookup[an * 16 + bn + 1] * scale
    a, b = (a - an) / 16, (b - bn) / 16
    scale = scale * 16
  end
  return result
end

local function band(a, b) return bitop(a, b, AND_TABLE) end
local function bxor(a, b) return bitop(a, b, XOR_TABLE) end
local function bnot(a) return MOD - 1 - a end

local function rrot(value, bits)
  local low = value % 2 ^ bits
  return ((value - low) / 2 ^ bits) + low * 2 ^ (32 - bits)
end

local function rshift(value, bits)
  return (value - value % 2 ^ bits) / 2 ^ bits
end

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local START = {
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
}

function sha256.hex(message)
  message = tostring(message or "")
  local bytes = {}
  for index = 1, #message do bytes[index] = message:byte(index) end

  local bitLength = #message * 8
  bytes[#bytes + 1] = 0x80
  while (#bytes % 64) ~= 56 do bytes[#bytes + 1] = 0 end

  local low = bitLength % MOD
  local high = (bitLength - low) / MOD
  for shift = 24, 0, -8 do
    bytes[#bytes + 1] = (high - high % 2 ^ shift) / 2 ^ shift % 256
  end
  for shift = 24, 0, -8 do
    bytes[#bytes + 1] = (low - low % 2 ^ shift) / 2 ^ shift % 256
  end

  local h = { START[1], START[2], START[3], START[4], START[5], START[6], START[7], START[8] }

  for block = 1, #bytes, 64 do
    local w = {}
    for i = 0, 15 do
      local base = block + i * 4
      w[i] = ((bytes[base] * 256 + bytes[base + 1]) * 256 + bytes[base + 2]) * 256 + bytes[base + 3]
    end
    for i = 16, 63 do
      local x, y = w[i - 15], w[i - 2]
      local s0 = bxor(bxor(rrot(x, 7), rrot(x, 18)), rshift(x, 3))
      local s1 = bxor(bxor(rrot(y, 17), rrot(y, 19)), rshift(y, 10))
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % MOD
    end

    local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
    for i = 0, 63 do
      local s1 = bxor(bxor(rrot(e, 6), rrot(e, 11)), rrot(e, 25))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = (hh + s1 + ch + K[i + 1] + w[i]) % MOD
      local s0 = bxor(bxor(rrot(a, 2), rrot(a, 13)), rrot(a, 22))
      local maj = bxor(bxor(band(a, b), band(a, c)), band(b, c))
      local t2 = (s0 + maj) % MOD
      hh, g, f, e, d, c, b, a = g, f, e, (d + t1) % MOD, c, b, a, (t1 + t2) % MOD
    end

    h[1] = (h[1] + a) % MOD
    h[2] = (h[2] + b) % MOD
    h[3] = (h[3] + c) % MOD
    h[4] = (h[4] + d) % MOD
    h[5] = (h[5] + e) % MOD
    h[6] = (h[6] + f) % MOD
    h[7] = (h[7] + g) % MOD
    h[8] = (h[8] + hh) % MOD
  end

  local out = {}
  for index = 1, 8 do out[index] = string.format("%08x", h[index]) end
  return table.concat(out)
end

return sha256
]==],
  ["slate/lib/song.lua"] = [==[
-- slate/lib/song.lua : read, write and prepare Note Block Studio songs.
--
-- The song format is the .nbs format from Open Note Block Studio
-- (noteblock.studio/nbs). It is little-endian, with a short header, a
-- compressed list of note blocks, then optional layers and custom
-- instruments. Jukebox also accepts a .nbt file when it actually contains an
-- .nbs song, which is how some converters name their output.
--
-- A parsed song is:
--   { name, author, tps, length, notes = { {tick, layer, instrument, key,
--     velocity, sound} }, custom = { {name, file} } }
--
--   local song = dofile(ctx.root .. "/lib/song.lua")(util)
--   local music, err = song.parse(raw, "song")
return function(util)
  local song = {}

  song.INSTRUMENTS = {
    "harp", "bass", "basedrum", "snare", "hat", "guitar", "flute", "bell",
    "chime", "xylophone", "iron_xylophone", "cow_bell", "didgeridoo", "bit",
    "banjo", "pling",
  }

  song.EXTENSIONS = { nbs = true, nbt = true }

  local function byte(text, at)
    return text:byte(at) or 0
  end

  local function readShort(text, pos)
    local a, b = text:byte(pos), text:byte(pos + 1)
    if not b then return nil end
    return a + b * 256
  end

  local function readInt(text, pos)
    local a, b, c, d = text:byte(pos, pos + 3)
    if not d then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
  end

  local function writeShort(value)
    value = math.floor(tonumber(value) or 0) % 65536
    if value < 0 then value = value + 65536 end
    return string.char(value % 256, math.floor(value / 256) % 256)
  end

  local function writeInt(value)
    value = math.floor(tonumber(value) or 0) % 4294967296
    if value < 0 then value = value + 4294967296 end
    return string.char(value % 256, math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
  end

  local function writeString(value)
    value = tostring(value or "")
    return writeInt(#value) .. value
  end

  -- One cursor for the binary reader. Every read advances it, and a short
  -- file returns nil instead of raising halfway through a song.
  local function reader(text)
    local self = { text = text, pos = 1 }
    function self.byte()
      local value = text:byte(self.pos)
      self.pos = self.pos + 1
      return value
    end
    function self.short()
      local value = readShort(text, self.pos)
      if not value then return nil end
      self.pos = self.pos + 2
      return value
    end
    function self.int()
      local value = readInt(text, self.pos)
      if not value then return nil end
      self.pos = self.pos + 4
      return value
    end
    function self.string()
      local length = self.int()
      if not length or length < 0 then return nil end
      local value = text:sub(self.pos, self.pos + length - 1)
      if #value < length then return nil end
      self.pos = self.pos + length
      return value
    end
    return self
  end

  local function tidyName(name)
    name = tostring(name or ""):gsub("[\r\n\t]", " ")
    name = name:gsub("%s+", " ")
    return util.trim(name)
  end

  -- Parse one .nbs payload. Returns a song table, or nil and a readable error.
  function song.parse(raw, fallbackName, nbtLib)
    if type(raw) ~= "string" or #raw < 20 then return nil, "the song file is empty" end
    -- A .nbt structure is gzipped NBT (or an uncompressed NBT compound). Some
    -- exporters also call their NBS output .nbt; the NBS path below handles
    -- that, so try the magic bytes before deciding.
    if raw:sub(1, 2) == "\31\139" or raw:byte(1) == 10 then
      if nbtLib then
        local music, err = nbtLib.structure(raw, fallbackName)
        if music then return music end
        return nil, tostring(err)
      end
      return nil, "this is a gzipped .nbt structure, not an .nbs song"
    end

    local r = reader(raw)
    local zeros = r.short()
    if not zeros then return nil, "the song header is cut short" end
    local version, vanilla
    local length = 0
    if zeros ~= 0 then
      -- Old NBS: the first short was the song length. These files are rare;
      -- the layout below still reads them, but they have no version fields.
      version, vanilla, length = 0, 10, zeros
    else
      version, vanilla = r.byte(), r.byte()
      if not version or not vanilla then return nil, "the song header is cut short" end
      if version >= 3 then
        length = r.short()
        if not length then return nil, "the song header is cut short" end
      end
    end

    local layerCount = r.short()
    if not layerCount then return nil, "the song header is cut short" end
    local name = r.string() or ""
    local author = r.string() or ""
    r.string() -- original author
    r.string() -- description
    local tempo = r.short()
    if not tempo then return nil, "the song tempo is missing" end
    r.byte(); r.byte(); r.byte() -- autosave, interval, time signature
    for _ = 1, 5 do r.int() end
    r.string() -- imported file name
    if version >= 4 then
      r.byte(); r.byte(); r.short() -- loop, max loops, loop start
    end

    local notes = {}
    local tick = -1
    while true do
      local jump = r.short()
      if not jump or jump == 0 then break end
      tick = tick + jump
      local layer = -1
      while true do
        local layerJump = r.short()
        if not layerJump or layerJump == 0 then break end
        layer = layer + layerJump
        local instrument = r.byte()
        local key = r.byte()
        if instrument == nil or key == nil then return nil, "a note is cut short" end
        local velocity, panning, fine = 100, 100, 0
        if version >= 4 then
          velocity = r.byte() or 100
          panning = r.byte() or 100
          fine = r.short() or 0
        end
        notes[#notes + 1] = {
          tick = tick,
          layer = layer,
          instrument = instrument,
          key = key,
          velocity = velocity,
          panning = panning,
          fine = fine,
        }
      end
    end

    -- Layer names and volumes are not needed for playback, but they must be
    -- consumed so the custom instrument table can be read.
    for _ = 1, layerCount do
      r.string()
      if version > 0 then
        r.byte(); r.byte(); r.byte()
      end
    end

    local custom = {}
    local customCount = r.byte()
    if customCount then
      for index = 1, customCount do
        local customName = r.string() or ""
        local file = r.string() or ""
        local customKey = r.byte() or 45
        r.byte() -- press piano key
        custom[index] = { name = customName, file = file, key = customKey }
      end
    end

    table.sort(notes, function(a, b)
      if a.tick ~= b.tick then return a.tick < b.tick end
      if a.layer ~= b.layer then return a.layer < b.layer end
      return a.instrument < b.instrument
    end)

    local lastTick = length or 0
    for _, note in ipairs(notes) do
      if note.tick > lastTick then lastTick = note.tick end
    end
    return {
      name = tidyName(name) ~= "" and tidyName(name) or tidyName(fallbackName) or "song",
      author = tidyName(author),
      version = version,
      tps = math.max(0.01, tempo / 100),
      length = lastTick,
      notes = notes,
      custom = custom,
      vanilla = vanilla or 16,
    }
  end

  function song.load(vfs, path, nbtLib)
    local handle, err = vfs.open(path, "rb")
    if not handle then return nil, tostring(err or "could not open " .. tostring(path)) end
    local raw = handle.readAll()
    handle.close()
    local name = tostring(path):match("([^/]+)%.[^./]+$") or path
    return song.parse(raw, name, nbtLib)
  end

  -- File systems that are not the RAID still get a stable extension check.
  function song.isSongName(name)
    local extension = tostring(name or ""):lower():match("%.([%w]+)$")
    return extension ~= nil and song.EXTENSIONS[extension] == true
  end

  -- The pitch a speaker should play. Note Block Studio's 33..57 range is the
  -- two octaves a note block can make; outside it the nearest playable note is
  -- used instead of dropping the note entirely.
  function song.pitchOf(note)
    local pitch = math.floor((tonumber(note.key) or 45) - 33 + 0.5)
    if note.fine and note.fine ~= 0 then
      pitch = pitch + math.floor(note.fine / 100 + 0.5)
    end
    return math.max(0, math.min(24, pitch))
  end

  function song.instrumentOf(music, note)
    if type(note.instrument) == "string" then
      local named = note.instrument:lower()
      for _, known in ipairs(song.INSTRUMENTS) do
        if known == named then return known end
      end
      return named ~= "" and named or "harp"
    end
    local index = (tonumber(note.instrument) or 0)
    if index < (music.vanilla or 16) then
      return song.INSTRUMENTS[index + 1] or "harp"
    end
    local custom = music.custom and music.custom[index - (music.vanilla or 16) + 1]
    if custom and custom.file and custom.file ~= "" then
      return nil, custom.file
    end
    return "harp"
  end

  -- Build a playable event list from a note-block song. Events at the same
  -- tick are a chord and are returned as one group.
  function song.groups(music)
    local groups, current = {}, nil
    for _, note in ipairs(music.notes or {}) do
      if not current or current.tick ~= note.tick then
        current = { tick = note.tick, notes = {} }
        groups[#groups + 1] = current
      end
      local pitch = song.pitchOf(note)
      local instrument, sound = song.instrumentOf(music, note)
      current.notes[#current.notes + 1] = {
        pitch = pitch,
        instrument = instrument,
        sound = sound,
        volume = math.max(0, math.min(3, (tonumber(note.velocity) or 100) / 34)),
      }
    end
    return groups
  end

  -- Turn the four little built-in tunes into the same shape as a file song.
  -- tempo is seconds per beat; a beat is four ticks at 20 ticks per second.
  function song.fromNotes(name, tempo, notes, instrument)
    local tps = 20
    local tick = 0
    local out = {}
    for _, note in ipairs(notes or {}) do
      local beats = tonumber(note[2]) or 1
      out[#out + 1] = {
        tick = tick,
        layer = 0,
        instrument = 0,
        key = (tonumber(note[1]) or 6) + 33,
        velocity = 100,
      }
      if instrument and instrument ~= "harp" then
        for index, known in ipairs(song.INSTRUMENTS) do
          if known == instrument then out[#out].instrument = index - 1 end
        end
      end
      tick = tick + math.max(1, math.floor(beats * tempo * tps + 0.5))
    end
    return {
      name = name or "song",
      tps = tps,
      length = tick,
      notes = out,
      custom = {},
      vanilla = 16,
    }
  end

  -- Serialise a song as a modern NBS file. Only the fields a player needs are
  -- written; Note Block Studio accepts the file and can edit it.
  function song.write(music)
    music = music or {}
    local notes = {}
    for _, note in ipairs(music.notes or {}) do notes[#notes + 1] = note end
    table.sort(notes, function(a, b)
      if (a.tick or 0) ~= (b.tick or 0) then return (a.tick or 0) < (b.tick or 0) end
      return (a.layer or 0) < (b.layer or 0)
    end)

    local lastTick, layerCount = 0, 1
    for _, note in ipairs(notes) do
      lastTick = math.max(lastTick, tonumber(note.tick) or 0)
      layerCount = math.max(layerCount, (tonumber(note.layer) or 0) + 1)
    end
    local tempo = math.max(1, math.floor((tonumber(music.tps) or 10) * 100 + 0.5))
    local out = {
      writeShort(0), string.char(5, 16), writeShort(lastTick), writeShort(layerCount),
      writeString(tidyName(music.name) ~= "" and tidyName(music.name) or "Untitled"),
      writeString(tidyName(music.author) or ""),
      writeString(""),
      writeString("made in Slate OS"),
      writeShort(tempo), string.char(0, 0, 4),
      writeInt(0), writeInt(0), writeInt(0), writeInt(0), writeInt(0),
      writeString(""),
      string.char(0, 0), writeShort(0), -- loop off
    }

    local previousTick = -1
    local index = 1
    while index <= #notes do
      local tick = math.max(0, math.floor(tonumber(notes[index].tick) or 0))
      out[#out + 1] = writeShort(tick - previousTick)
      previousTick = tick
      local previousLayer = -1
      while index <= #notes and math.floor(tonumber(notes[index].tick) or 0) == tick do
        local note = notes[index]
        local layer = math.max(0, math.floor(tonumber(note.layer) or 0))
        out[#out + 1] = writeShort(layer - previousLayer)
        previousLayer = layer
        out[#out + 1] = string.char(
          math.max(0, math.min(255, math.floor(tonumber(note.instrument) or 0))),
          math.max(0, math.min(255, math.floor(tonumber(note.key) or 45))),
          math.max(0, math.min(100, math.floor(tonumber(note.velocity) or 100))),
          100)
        out[#out + 1] = writeShort(note.fine or 0)
        index = index + 1
      end
      out[#out + 1] = writeShort(0) -- end of this tick's layers
    end
    out[#out + 1] = writeShort(0) -- end of notes

    for _ = 1, layerCount do
      out[#out + 1] = writeString("")
      out[#out + 1] = string.char(0, 100, 100)
    end
    out[#out + 1] = string.char(0) -- no custom instruments
    return table.concat(out)
  end

  return song
end
]==],
  ["slate/lib/spell.lua"] = [==[
-- slate/lib/spell.lua : a small spellchecker with a word bank and suggestions.
--
-- The bank is one word per line, lower case. A line starting with # is a
-- comment. Checking is done only when the editor asks for it, so typing stays
-- as fast as before.
--
--   local spell = dofile(root .. "/lib/spell.lua")
--   local checker, err = spell.load(vfs, "/slate/data/words.txt",
--                                   "/slate/data/spell-ignore.txt")
--   local issues, stats = spell.check(checker, lines)
--   local choices = spell.suggest(checker, "teh", 3)
--
-- `lines` is the editor's list of lines. Each issue has line, col, length,
-- word and count. camelCase and snake_case identifiers are split into words,
-- so Lua code is checked as words rather than as one long identifier.

local M = {}

local function trim(value)
  return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function readAll(vfs, path)
  local handle, err = vfs.open(path, "r")
  if not handle then return nil, err end
  local ok, text = pcall(handle.readAll, handle)
  handle.close()
  if not ok or type(text) ~= "string" then return nil, "the file could not be read" end
  return text
end

local function normalise(value)
  local word = tostring(value or ""):lower()
  word = word:gsub("[^a-z]", "")
  return word
end

M.normalise = normalise

local function eachWord(text, add)
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
    line = trim(line)
    if line ~= "" and line:sub(1, 1) ~= "#" then
      for raw in line:gmatch("[%a']+") do
        local word = normalise(raw)
        if #word > 1 then add(word) end
      end
    end
  end
end

function M.load(vfs, wordsPath, ignorePath)
  local text, err = readAll(vfs, wordsPath)
  if not text then
    return nil, "the word bank is missing: " .. tostring(wordsPath) .. " (" .. tostring(err) .. ")"
  end

  local checker = {
    vfs = vfs,
    wordsPath = wordsPath,
    ignorePath = ignorePath,
    words = {},
    ignore = {},
    list = {},
  }

  local function add(word)
    word = normalise(word)
    if #word < 2 or checker.words[word] then return end
    checker.words[word] = true
    checker.list[#checker.list + 1] = word
  end

  eachWord(text, add)

  local ignored = ignorePath and readAll(vfs, ignorePath) or nil
  if ignored then
    eachWord(ignored, function(word)
      checker.ignore[word] = true
    end)
  end

  return checker
end

-- Split `getItemCount`, `get_item_count` and `GET_ITEM_COUNT` into words while
-- keeping where each word starts, so the editor can jump to it.
local function partsOf(token)
  local base = token
  if base:match("'s$") then
    base = base:gsub("'s$", "")
  else
    base = base:gsub("'", "")
  end

  local parts = {}
  local index = 1
  while index <= #base do
    local char = base:sub(index, index)
    if char:match("%a") then
      local from = index
      index = index + 1
      while index <= #base do
        local current = base:sub(index, index)
        if not current:match("%a") then break end
        local previous = base:sub(index - 1, index - 1)
        local following = base:sub(index + 1, index + 1)
        local boundary = previous:match("%l") and current:match("%u")
        if not boundary then
          boundary = previous:match("%u") and current:match("%u")
            and following:match("%l")
        end
        if boundary then break end
        index = index + 1
      end
      local word = base:sub(from, index - 1):lower()
      if #word > 2 then
        parts[#parts + 1] = { word = word, from = from, to = index - 1 }
      end
    else
      index = index + 1
    end
  end
  return parts
end

-- Hide URLs, e-mail addresses and web addresses without changing column
-- positions: replace their characters with spaces before checking.
local function maskWeb(text)
  local function blank(value)
    return string.rep(" ", #value)
  end
  text = text:gsub("https?://[%w%p]+", blank)
  text = text:gsub("www%.[%w%p]+", blank)
  text = text:gsub("[%w%.%-_]+@[%w%.%-]+%.[%a]+", blank)
  return text
end

function M.check(checker, lines)
  local issues, seen = {}, {}
  local stats = { words = 0, unknown = 0 }

  for lineIndex, raw in ipairs(lines or {}) do
    local text = maskWeb(tostring(raw or ""))
    local index = 1
    while index <= #text do
      local char = text:sub(index, index)
      if char:match("%a") then
        local from = index
        index = index + 1
        while index <= #text do
          local current = text:sub(index, index)
          if not current:match("[%a']") then break end
          index = index + 1
        end
        local token = text:sub(from, index - 1)
        for _, part in ipairs(partsOf(token)) do
          stats.words = stats.words + 1
          local word = part.word
          if not checker.words[word] and not checker.ignore[word] then
            stats.unknown = stats.unknown + 1
            local existing = seen[word]
            if existing then
              existing.count = existing.count + 1
            else
              local issue = {
                word = word,
                line = lineIndex,
                col = from + part.from - 1,
                length = part.to - part.from + 1,
                token = token,
                count = 1,
              }
              seen[word] = issue
              issues[#issues + 1] = issue
            end
          end
        end
      else
        index = index + 1
      end
    end
  end

  return issues, stats
end

local function distance(a, b)
  if a == b then return 0 end
  local la, lb = #a, #b
  if math.abs(la - lb) > 2 then return 3 end

  local twoBack = {}
  local previous = {}
  for column = 0, lb do previous[column] = column end

  for row = 1, la do
    local current = { [0] = row }
    for column = 1, lb do
      local cost = a:sub(row, row) == b:sub(column, column) and 0 or 1
      local value = math.min(previous[column] + 1, current[column - 1] + 1,
        previous[column - 1] + cost)
      if row > 1 and column > 1
        and a:sub(row, row) == b:sub(column - 1, column - 1)
        and a:sub(row - 1, row - 1) == b:sub(column, column) then
        value = math.min(value, (twoBack[column - 2] or 3) + 1)
      end
      current[column] = value
    end
    twoBack, previous = previous, current
  end

  return previous[lb] or 3
end

-- The closest words, in bank order (common words come first). Two or three
-- choices are enough for the small menu, so keep only those.
function M.suggest(checker, word, limit)
  word = normalise(word)
  limit = limit or 3
  local best = {}

  for order, candidate in ipairs(checker.list) do
    if math.abs(#candidate - #word) <= 2 and not checker.ignore[candidate] then
      local score = distance(word, candidate)
      if score <= 2 then
        local place = #best + 1
        while place > 1 do
          local before = best[place - 1]
          if score < before.score or (score == before.score and order < before.order) then
            place = place - 1
          else
            break
          end
        end
        if place <= limit then
          table.insert(best, place, { word = candidate, score = score, order = order })
          if #best > limit then table.remove(best) end
        end
      end
    end
  end

  local words = {}
  for _, entry in ipairs(best) do words[#words + 1] = entry.word end
  return words
end

function M.addIgnore(checker, word)
  word = normalise(word)
  if word == "" then return nil, "no word was given" end
  if checker.ignore[word] then return true end

  local path = checker.ignorePath
  if not path then return nil, "there is nowhere to save ignored words" end

  local handle, err = checker.vfs.open(path, "a")
  if not handle then return nil, err or "the ignore file could not be opened" end
  handle.write(word .. "\n")
  handle.close()
  if checker.vfs.lastWriteError then
    local why = checker.vfs.lastWriteError
    checker.vfs.lastWriteError = nil
    return nil, why
  end

  checker.ignore[word] = true
  return true
end

return M
]==],
  ["slate/lib/textedit.lua"] = [==[
-- slate/lib/textedit.lua : the text buffer behind the editor.
-- Lines are plain strings in an array; the cursor is a row and a 1-based
-- column where col = #line + 1 means "after the last character".
local textedit = {}

function textedit.split(text)
  text = tostring(text or "")
  local lines = {}
  if text == "" then
    lines[1] = ""
    return lines
  end
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  return lines
end

function textedit.join(lines)
  return table.concat(lines, "\n")
end

-- Insert text (which may contain newlines) at the cursor.
function textedit.insert(lines, row, col, text)
  local line = lines[row] or ""
  local before = line:sub(1, col - 1)
  local after = line:sub(col)
  local pieces = textedit.split(text)

  if #pieces == 1 then
    lines[row] = before .. pieces[1] .. after
    return row, col + #pieces[1]
  end

  lines[row] = before .. pieces[1]
  local at = row + 1
  for index = 2, #pieces - 1 do
    table.insert(lines, at, pieces[index])
    at = at + 1
  end
  table.insert(lines, at, pieces[#pieces] .. after)
  return at, #pieces[#pieces] + 1
end

function textedit.newline(lines, row, col, indent)
  return textedit.insert(lines, row, col, "\n" .. (indent or ""))
end

function textedit.backspace(lines, row, col)
  local line = lines[row] or ""
  if col > 1 then
    lines[row] = line:sub(1, col - 2) .. line:sub(col)
    return row, col - 1
  end
  if row > 1 then
    local previous = lines[row - 1] or ""
    lines[row - 1] = previous .. line
    table.remove(lines, row)
    return row - 1, #previous + 1
  end
  return row, col
end

function textedit.delete(lines, row, col)
  local line = lines[row] or ""
  if col <= #line then
    lines[row] = line:sub(1, col - 1) .. line:sub(col + 1)
    return row, col
  end
  if row < #lines then
    lines[row] = line .. (lines[row + 1] or "")
    table.remove(lines, row + 1)
  end
  return row, col
end

function textedit.indentOf(line)
  return tostring(line or ""):match("^(%s*)") or ""
end

-- The indentation a new line should start with, given the line the cursor was
-- on. Closing keywords and diagram closers step out one level; block openers
-- step in one level. Only two spaces are ever added or removed.
function textedit.autoIndent(line)
  local indent = textedit.indentOf(line)
  local code = tostring(line or "")
  code = code:gsub("%-%-.*$", ""):gsub("%s+$", "")
  local trimmed = code:gsub("^%s+", "")

  local closes = trimmed:match("^%)") or trimmed:match("^%]") or trimmed:match("^%}")
    or trimmed:match("^end%f[%A]") or trimmed:match("^until%f[%A]")
  local branch = trimmed:match("^else")
  if (closes or branch) and #indent >= 2 then
    indent = indent:sub(3)
  end

  local opens = branch or trimmed:match("{$") or trimmed:match("then$")
    or trimmed:match("do$") or trimmed:match("^repeat%f[%A]")
    or trimmed:match("^function%f[%A]")
  if opens then
    indent = indent .. "  "
  end

  return indent
end

return textedit
]==],
  ["slate/lib/ui.lua"] = [==[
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
]==],
  ["slate/lib/userconfig.lua"] = [==[
-- slate/lib/userconfig.lua : per-user Slate OS settings, stored in the RAID.
--
-- One file per account: users/<key>.config
-- Missing or damaged files fall back to the defaults, so a bad save can never
-- stop somebody signing in.
--
--   local userconfig = dofile("slate/lib/userconfig.lua")(util)

return function(util)
  local userconfig = {}

  local PREFIX = "users/"
  local BACKGROUNDS = { black = true, navy = true, forest = true }
  local ACCENTS = { blue = true, purple = true, green = true, orange = true }

  userconfig.DEFAULTS = {
    shortcuts = { "console" },
    clock24 = true,
    background = "black",
    header = true,
    accent = "blue",
    wallpaper = "",
  }

  userconfig.BACKGROUNDS = { "black", "navy", "forest" }
  userconfig.ACCENTS = { "blue", "purple", "green", "orange" }

  function userconfig.path(key)
    return PREFIX .. tostring(key) .. ".config"
  end

  function userconfig.defaults()
    local values = {}
    for name, default in pairs(userconfig.DEFAULTS) do
      if type(default) == "table" then
        local copy = {}
        for index, item in ipairs(default) do copy[index] = item end
        values[name] = copy
      else
        values[name] = default
      end
    end
    return values
  end

  -- Keep only values the desktop understands; anything else uses the default.
  function userconfig.sanitise(values)
    local clean = userconfig.defaults()
    if type(values) ~= "table" then return clean end

    if type(values.shortcuts) == "table" then
      clean.shortcuts = {}
      for _, key in ipairs(values.shortcuts) do
        if type(key) == "string" and key ~= "" and #key <= 32 and not util.contains(clean.shortcuts, key) then
          clean.shortcuts[#clean.shortcuts + 1] = key
        end
      end
    end
    if type(values.clock24) == "boolean" then clean.clock24 = values.clock24 end
    if BACKGROUNDS[values.background] then clean.background = values.background end
    if type(values.header) == "boolean" then clean.header = values.header end
    if ACCENTS[values.accent] then clean.accent = values.accent end
    if type(values.wallpaper) == "string" and #values.wallpaper <= 200
      and values.wallpaper:lower():match("%.paint$")
      and (values.wallpaper:sub(1, 6) == "users/"
        or values.wallpaper:sub(1, 17) == "shared/paintings/") then
      clean.wallpaper = values.wallpaper
    end
    return clean
  end

  -- A saved file always records which account it belongs to. A file with
  -- somebody else's name on it is never loaded: the account starts from the
  -- defaults instead of inheriting another user's desktop.
  function userconfig.load(disk, key)
    if not disk or not key then return userconfig.defaults() end
    local text = disk:read(userconfig.path(key))
    local stored = text and util.unserialize(text)
    if type(stored) ~= "table" then return userconfig.defaults() end
    if stored.owner ~= nil and stored.owner ~= tostring(key) then
      return userconfig.defaults()
    end
    return userconfig.sanitise(stored)
  end

  function userconfig.save(disk, key, values)
    if not disk or not key then return nil, "there is no storage pool" end
    local clean = userconfig.sanitise(values)
    clean.owner = tostring(key)
    return disk:write(userconfig.path(key), util.serialize(clean))
  end

  -- Called when somebody signs in: make sure this account owns a settings
  -- file of its own, creating or claiming it as needed.
  function userconfig.ensure(disk, key)
    if not disk or not key then return nil, "there is no storage pool" end
    local text = disk:read(userconfig.path(key))
    local stored = text and util.unserialize(text)
    if type(stored) == "table" then
      if stored.owner == tostring(key) then return true end
      if stored.owner == nil then
        -- An older file with no owner is this account's own; claim it.
        return userconfig.save(disk, key, stored)
      end
    end
    return userconfig.save(disk, key, userconfig.defaults())
  end

  function userconfig.hasShortcut(values, key)
    return util.contains(values.shortcuts, key)
  end

  function userconfig.addShortcut(values, key)
    if not key or key == "" or userconfig.hasShortcut(values, key) then return false end
    values.shortcuts[#values.shortcuts + 1] = key
    return true
  end

  -- Swap a shortcut with its neighbour; the desktop draws them in this order.
  function userconfig.moveShortcut(values, index, step)
    local list = values.shortcuts
    local target = index + step
    if index < 1 or index > #list or target < 1 or target > #list then return false end
    list[index], list[target] = list[target], list[index]
    return true
  end

  function userconfig.removeShortcut(values, key)
    for index, item in ipairs(values.shortcuts) do
      if item == key then
        table.remove(values.shortcuts, index)
        return true
      end
    end
    return false
  end

  return userconfig
end
]==],
  ["slate/lib/util.lua"] = [==[
-- slate/lib/util.lua : small helpers shared by the Slate OS programs.
local util = {}

function util.trim(value)
  return (tostring(value or ""):gsub("^%s*(.-)%s*$", "%1"))
end

function util.contains(list, wanted)
  for _, value in ipairs(list or {}) do
    if value == wanted then return true end
  end
  return false
end

function util.formatBytes(bytes)
  bytes = tonumber(bytes) or 0
  local units = { "B", "KiB", "MiB", "GiB" }
  local unit = 1
  while bytes >= 1024 and unit < #units do
    bytes = bytes / 1024
    unit = unit + 1
  end
  if unit == 1 then return string.format("%d B", bytes) end
  return string.format("%.1f %s", bytes, units[unit])
end

-- A small, deterministic serialiser. It only handles plain data tables
-- (strings, numbers, booleans and nested tables), which is all the pool
-- index needs, and it avoids depending on textutils.
local function sortedKeys(tbl)
  local keys = {}
  for key in pairs(tbl) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

-- Quote a string as a Lua literal without relying on string.format's %q.
local function quote(value)
  local escaped = value:gsub('[%z\1-\31\\"]', function(char)
    if char == "\\" then return "\\\\" end
    if char == '"' then return '\\"' end
    if char == "\n" then return "\\n" end
    if char == "\r" then return "\\r" end
    if char == "\t" then return "\\t" end
    return string.format("\\%03d", char:byte())
  end)
  return '"' .. escaped .. '"'
end

local function encode(value, out)
  local kind = type(value)
  if kind == "string" then
    out[#out + 1] = quote(value)
  elseif kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      error("cannot store a non-finite number", 0)
    end
    out[#out + 1] = string.format("%.14g", value)
  elseif kind == "boolean" then
    out[#out + 1] = value and "true" or "false"
  elseif kind == "table" then
    out[#out + 1] = "{"
    for _, key in ipairs(sortedKeys(value)) do
      out[#out + 1] = "["
      encode(key, out)
      out[#out + 1] = "]="
      encode(value[key], out)
      out[#out + 1] = ","
    end
    out[#out + 1] = "}"
  else
    error("cannot store a " .. kind, 0)
  end
end

function util.serialize(value)
  local out = {}
  encode(value, out)
  return table.concat(out)
end

function util.unserialize(text)
  if type(text) ~= "string" then return nil end
  local body = util.trim(text)
  if body:sub(1, 1) ~= "{" or body:sub(-1) ~= "}" then return nil end
  local loader = loadstring or load
  local chunk, err = loader("return " .. body)
  if not chunk then return nil, err end
  local ok, value = pcall(chunk)
  if not ok or type(value) ~= "table" then return nil, value end
  return value
end

-- Two independent 32-bit style hashes in one string, used to spot a chunk
-- that was damaged on disk.
function util.checksum(text)
  local h1, h2 = 5381, 52711
  for index = 1, #text do
    local byte = text:byte(index)
    h1 = (h1 * 33 + byte) % 4294967296
    h2 = (h2 * 31 + byte) % 4294967296
  end
  return string.format("%08x%08x", h1, h2)
end

function util.findPeripherals(kind)
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    local kinds = peripheral.getType(name)
    if type(kinds) == "table" then
      for _, entry in ipairs(kinds) do
        if entry == kind then
          found[#found + 1] = name
          break
        end
      end
    elseif kinds == kind then
      found[#found + 1] = name
    end
  end
  return found
end

return util
]==],
  ["slate/lib/vfs.lua"] = [==[
-- slate/lib/vfs.lua : one filesystem for apps: the computer's own files, with
-- the RAID pool mounted as /raid.
--
-- Apps use it exactly like the fs API (exists, isDir, getSize, list, open,
-- makeDir, delete, move, copy, getFreeSpace, combine, getName). Anything under
-- /raid is stored in the pool, so the RAID is browsed as one tree instead of
-- one drive at a time.
--
--   local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
--
-- Empty RAID folders are kept with a hidden ".keep" marker file; the listing
-- hides the markers, so folders behave normally.
return function(ctx)
  local realFs = fs
  local raidaccess = dofile((ctx.root or "slate") .. "/lib/raidaccess.lua")
  local MOUNT = "raid"
  local META = ".keep"

  local vfs = {}

  local function normalise(path)
    local parts = {}
    for piece in tostring(path or ""):gsub("\\", "/"):gmatch("[^/]+") do
      if piece == ".." then
        table.remove(parts)
      elseif piece ~= "." then
        parts[#parts + 1] = piece
      end
    end
    return "/" .. table.concat(parts, "/")
  end

  -- "" for /raid itself, the pool-relative path under it, or nil if the path
  -- is not inside the RAID at all.
  local function relative(path)
    local clean = normalise(path)
    if clean == "/" .. MOUNT then return "" end
    return clean:match("^/" .. MOUNT .. "/(.*)$")
  end

  local function isRaid(path)
    return relative(path) ~= nil
  end

  local function pool()
    local opened, err = ctx.pool.open(ctx.config.poolName)
    if not opened then return nil, err or "there is no RAID pool" end
    return opened
  end

  local function access(name)
    if raidaccess.allowed(ctx.account, name) then return true end
    return false, raidaccess.reason(ctx.account, name)
  end

  local function keyList()
    local disk, err = pool()
    if not disk then return nil, err end
    disk:refresh()
    local names = {}
    for _, entry in ipairs(disk:list()) do names[#names + 1] = entry.path end
    return names, disk
  end

  local function info(name)
    if not access(name) then return nil end
    local disk, err = pool()
    if not disk then return nil, err end
    disk:refresh()
    for _, entry in ipairs(disk:list()) do
      if entry.path == name then return entry end
    end
    return nil
  end

  local function raidIsDir(path)
    local name = relative(path)
    if not name then return false end
    -- /raid only exists while there is a pool to mount.
    if name == "" then return keyList() ~= nil end
    if not access(name) then return false end
    local names = keyList()
    if not names then return false end
    local prefix = name .. "/"
    for _, key in ipairs(names) do
      if key:sub(1, #prefix) == prefix then return true end
    end
    return false
  end

  local function raidList(path)
    local name = relative(path)
    local names, disk = keyList()
    if not names then return nil, disk end
    local prefix = name == "" and "" or (name .. "/")
    local seen, out = {}, {}
    for _, key in ipairs(names) do
      if key:sub(1, #prefix) == prefix then
        local child = key:sub(#prefix + 1):match("^[^/]+")
        -- Dot files are Slate's own markers (.keep, .hosted), not the user's
        -- documents, so the browser leaves them out.
        if child and child ~= META and child:sub(1, 1) ~= "."
          and access(key) and not seen[child] then
          seen[child] = true
          out[#out + 1] = child
        end
      end
    end
    return out
  end

  function vfs.normalise(path)
    return normalise(path)
  end

  function vfs.combine(first, second)
    if second == nil then return normalise(first) end
    return normalise(tostring(first) .. "/" .. tostring(second))
  end

  function vfs.getName(path)
    local clean = normalise(path)
    if clean == "/" then return "/" end
    return clean:match("([^/]+)$") or "/"
  end

  function vfs.exists(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local name = relative(clean)
      if name == "" then return true end
      return raidIsDir(clean) or info(name) ~= nil
    end
    return realFs.exists(clean)
  end

  function vfs.isDir(path)
    local clean = normalise(path)
    if isRaid(clean) then return raidIsDir(clean) end
    return realFs.isDir(clean)
  end

  function vfs.getSize(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local name = relative(clean)
      if name == "" then return 0 end
      local entry = info(name)
      return entry and entry.size or 0
    end
    return realFs.getSize(clean)
  end

  function vfs.isReadOnly(path)
    return false
  end

  function vfs.list(path)
    local clean = normalise(path)
    if isRaid(clean) then return raidList(clean) end

    local names = realFs.list(clean)
    if not names then
      if clean ~= "/" then return nil end
      names = {}
    end
    if clean == "/" then
      local found = false
      for _, name in ipairs(names) do
        if name == MOUNT then found = true end
      end
      if not found and vfs.isDir("/" .. MOUNT) then names[#names + 1] = MOUNT end
    end
    return names
  end

  function vfs.open(path, mode)
    local clean = normalise(path)
    mode = mode or "r"

    if not isRaid(clean) then return realFs.open(clean, mode) end

    local name = relative(clean)
    local allowed, why = access(name)
    if not allowed then return nil, why end
    local disk, err = pool()
    if not disk then return nil, err end

    if mode == "r" or mode == "rb" then
      if name == "" or raidIsDir(clean) then return nil, "is a folder" end
      disk:refresh()
      local data, readErr = disk:read(name)
      if not data then return nil, readErr end
      local position = 1
      return {
        readAll = function()
          local rest = data:sub(position)
          position = #data + 1
          return rest
        end,
        readLine = function()
          local newline = data:find("\n", position, true)
          local line
          if newline then
            line = data:sub(position, newline - 1)
            position = newline + 1
          else
            line = data:sub(position)
            position = #data + 1
          end
          return line
        end,
        close = function() end,
      }
    end

    if mode == "w" or mode == "wb" or mode == "a" or mode == "ab" then
      local collected = {}
      local existing = ""
      if mode:sub(1, 1) == "a" then
        local current = disk:read(name)
        existing = current or ""
      end
      vfs.lastWriteError = nil
      return {
        write = function(text) collected[#collected + 1] = tostring(text) end,
        writeLine = function(text) collected[#collected + 1] = tostring(text) .. "\n" end,
        flush = function() end,
        close = function()
          local ok, writeErr = disk:write(name, existing .. table.concat(collected))
          if not ok then vfs.lastWriteError = tostring(writeErr) end
        end,
      }
    end

    return nil, "unsupported mode"
  end

  function vfs.makeDir(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local name = relative(clean)
      local allowed, why = access(name)
      if not allowed then return nil, why end
      if name == "" or raidIsDir(clean) then return nil, "that folder already exists" end
      local disk, err = pool()
      if not disk then return nil, err end
      local ok, writeErr = disk:write(name .. "/" .. META, "")
      if not ok then return nil, writeErr end
      return true
    end
    local ok, err = pcall(realFs.makeDir, clean)
    if not ok then return nil, tostring(err) end
    return true
  end

  function vfs.delete(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local name = relative(clean)
      local allowed, why = access(name)
      if not allowed then return nil, why end
      if name == "" then return nil, "the RAID itself cannot be deleted" end
      local disk, err = pool()
      if not disk then return nil, err end
      disk:refresh()

      if raidIsDir(clean) then
        local names = keyList()
        local prefix = name .. "/"
        for _, key in ipairs(names or {}) do
          if key:sub(1, #prefix) == prefix and key ~= prefix .. META then
            return nil, "the folder is not empty"
          end
        end
        if not disk.manifest.files[prefix .. META] then return nil, "the folder is not empty" end
        local ok, deleteErr = disk:delete(prefix .. META)
        if not ok then return nil, deleteErr end
        return true
      end

      if not info(name) then return nil, "no such file" end
      local ok, deleteErr = disk:delete(name)
      if not ok then return nil, deleteErr end
      return true
    end

    local ok, err = pcall(realFs.delete, clean)
    if not ok then return nil, tostring(err) end
    return true
  end

  function vfs.copy(from, to)
    local source = normalise(from)
    local target = normalise(to)
    if raidIsDir(source) then return nil, "folders cannot be copied" end

    local handle, err = vfs.open(source, "r")
    if not handle then return nil, err or "cannot read the source" end
    local data = handle.readAll()
    handle.close()

    local out, writeErr = vfs.open(target, "w")
    if not out then return nil, writeErr or "cannot write the target" end
    out.write(data)
    out.close()
    if vfs.lastWriteError then return nil, vfs.lastWriteError end
    return true
  end

  function vfs.move(from, to)
    local source = normalise(from)
    local target = normalise(to)
    if source == target then return true end
    if isRaid(source) then
      local allowed, why = access(relative(source))
      if not allowed then return nil, why end
    end
    if isRaid(target) then
      local allowed, why = access(relative(target))
      if not allowed then return nil, why end
    end
    if raidIsDir(source) then return nil, "folders cannot be moved" end

    if isRaid(source) and isRaid(target) then
      local disk, err = pool()
      if not disk then return nil, err end
      local data, readErr = disk:read(relative(source))
      if not data then return nil, readErr end
      local ok, writeErr = disk:write(relative(target), data)
      if not ok then return nil, writeErr end
      local removed, deleteErr = disk:delete(relative(source))
      if not removed then return nil, deleteErr end
      return true
    end

    if not isRaid(source) and not isRaid(target) then
      local ok, err = pcall(realFs.move, source, target)
      if not ok then return nil, tostring(err) end
      return true
    end

    -- Crossing the mount: copy the bytes and then remove the source.
    local copied, copyErr = vfs.copy(source, target)
    if not copied then return nil, copyErr end
    local removed, deleteErr = vfs.delete(source)
    if not removed then return nil, deleteErr end
    return true
  end

  function vfs.getFreeSpace(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local disk = pool()
      if not disk then return 0 end
      local ok, usage = pcall(disk.usage, disk)
      if ok and usage then return usage.free or 0 end
      return 0
    end
    return realFs.getFreeSpace(clean)
  end

  function vfs.getCapacity(path)
    local clean = normalise(path)
    if isRaid(clean) then
      local disk = pool()
      if not disk then return 0 end
      local ok, usage = pcall(disk.usage, disk)
      if ok and usage then return (usage.usable or 0) + (usage.free or 0) end
      return 0
    end
    if realFs.getCapacity then return realFs.getCapacity(clean) end
    return 0
  end

  return vfs
end
]==],
  ["slate/lib/web.lua"] = [==[
-- slate/lib/web.lua : the Slate Web, a small server network over modems.
--
-- Every computer with a modem can host a page. A page is the public folder of
-- the signed in account: users/<key>/public/ inside the RAID. The Webviewer
-- asks every host on the channel for its page, so its directory can list what
-- is online and which computer holds it. Files are fetched only from the
-- public folder of the host that answered.
--
-- Messages are plain tables on one modem channel:
--   { web = 1, id = "...", from = id, kind = "catalog" }
--   { web = 1, replyTo = "...", kind = "site", site = {...} }
--   { web = 1, id = "...", from = id, server = id, kind = "fetch", path = "..." }
--   { web = 1, replyTo = "...", kind = "file", path = "...", body = "..." }
--
--   local web = dofile(ctx.root .. "/lib/web.lua")(ctx, util)

return function(ctx, util)
  local web = {}

  web.CHANNEL = 4242
  web.VERSION = 1

  -- Modems refuse very large messages, and a page is meant to be read on a
  -- screen. Anything bigger stays off the web with a clear message.
  web.MAX_FILE = 8192

  -- A host can offer a service (board, mail, drop) instead of a plain page.
  -- The Webviewer lists it and opens the matching app on the visitor's own
  -- computer with the server's address.
  web.service = nil

  -- One host can offer several services at once and still serve its page: the
  -- Slate Server app fills this list, and each catalog reply becomes its own
  -- directory entry. `handlers` maps a service key to its answer function.
  web.offers = nil
  web.handlers = nil
  web.showPage = true

  -- When the host picked which files to serve, only those names go out. nil
  -- means the whole public folder.
  web.only = nil

  function web.isHosted(name)
    return web.only == nil or web.only[tostring(name)] == true
  end

  local function modems()
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
      local kind = peripheral.getType(name)
      local isModem = kind == "modem"
      if type(kind) == "table" then
        for _, one in ipairs(kind) do
          if one == "modem" then isModem = true end
        end
      end
      if isModem then
        local modem = peripheral.wrap(name)
        if modem and modem.open and modem.transmit then found[#found + 1] = modem end
      end
    end
    return found
  end

  function web.computerId()
    local ok, id = pcall(os.getComputerID)
    if ok and id then return id end
    return 0
  end

  function web.serverName()
    local ok, label = pcall(os.getComputerLabel)
    if ok and type(label) == "string" and label ~= "" then return label end
    return "computer " .. tostring(web.computerId())
  end

  -- Open every attached modem on the web channel. Returns how many listened,
  -- so an app knows whether it is online or only local.
  function web.open()
    web.modems = web.modems or modems()
    local opened = 0
    for _, modem in ipairs(web.modems) do
      if pcall(modem.open, web.CHANNEL) then opened = opened + 1 end
    end
    web.online = opened > 0
    return opened
  end

  function web.close()
    -- Do not close the modem channel. Several windows share one modem (say a
    -- Slate Server and a Webviewer); closing the channel from either one would
    -- silently cut the other off the network.
    web.online = false
  end

  function web.available()
    -- Callers often ask before open(). Scan here too, otherwise an attached
    -- modem reads as zero and an app wrongly claims it has no modem.
    local found = modems()
    if not web.modems or #web.modems ~= #found then web.modems = found end
    return #found
  end

  function web.id()
    web.seq = (web.seq or 0) + 1
    return tostring(web.computerId()) .. "-" .. tostring(web.seq)
      .. "-" .. tostring(math.random(1000, 9999))
  end

  function web.send(message)
    local sent = 0
    for _, modem in ipairs(web.modems or {}) do
      if pcall(modem.transmit, web.CHANNEL, web.CHANNEL, message) then sent = sent + 1 end
    end
    return sent
  end

  function web.root(account)
    return "users/" .. tostring(account and account.key or "?") .. "/public/"
  end

  function web.cookies(account)
    return "users/" .. tostring(account and account.key or "?") .. "/cookies/"
  end

  function web.downloads(account)
    return "users/" .. tostring(account and account.key or "?") .. "/downloads/"
  end

  function web.cookiePath(account, server)
    return web.cookies(account) .. tostring(server) .. ".cookie"
  end

  function web.downloadPath(account, server, name)
    return web.downloads(account) .. tostring(server) .. "/" .. tostring(name)
  end

  function web.shared(path, account)
    local clean = tostring(path or "")
    -- Reject a traversal *segment*, not any two dots: a public file called
    -- "a..txt" is a perfectly ordinary name and used to be listed on the page
    -- but refused by every fetch.
    for segment in clean:gmatch("[^/]+") do
      if segment == ".." then return false end
    end
    local root = web.root(account)
    return clean:sub(1, #root) == root and #clean > #root
  end

  -- The files a page offers: the top level of users/<key>/public/.
  function web.files(disk, account)
    local out = {}
    if not disk then return out end
    local root = web.root(account)
    for _, entry in ipairs(disk:list()) do
      if entry.path:sub(1, #root) == root then
        local name = entry.path:sub(#root + 1)
        if name ~= "" and name ~= ".keep" and not name:find("/", 1, true)
          and web.isHosted(name) then
          out[#out + 1] = {
            name = name,
            path = entry.path,
            size = entry.size,
            kind = name:lower():match("%.lua$") and "program"
              or (name:lower():match("%.paint$") and "painting" or "text"),
          }
        end
      end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
  end

  function web.site(disk, account)
    return {
      name = tostring(account and account.name or "?") .. "'s page",
      owner = account and account.name or "?",
      server = web.computerId(),
      serverName = web.serverName(),
      files = web.files(disk, account),
      service = web.service and web.service.key or nil,
      serviceName = web.service and web.service.name or nil,
    }
  end

  -- Answer one request. Hosts call this and send the reply back.
  function web.serve(disk, account, message)
    if type(message) ~= "table" or message.web ~= web.VERSION then return nil end
    -- A server window can serve for hours. Reload the index before each
    -- request so a page written by another Slate app is visible immediately;
    -- this used to require restarting the server.
    if disk and disk.refresh then disk:refresh() end
    if (message.kind == "fetch" or message.kind == "ask") and message.server ~= nil
      and tonumber(message.server) ~= web.computerId() then
      return nil                                     -- meant for another host
    end

    if message.kind == "catalog" then
      local replies = {}
      local function add(site)
        replies[#replies + 1] = {
          web = web.VERSION, replyTo = message.id, kind = "site", site = site,
        }
      end

      if web.showPage ~= false then add(web.site(disk, account)) end

      local offers = web.offers or (web.service and { web.service } or {})
      for _, offer in ipairs(offers) do
        add({
          name = offer.name,
          owner = account and account.name or "?",
          server = web.computerId(),
          serverName = web.serverName(),
          files = {},
          service = offer.key,
          serviceName = offer.name,
        })
      end

      return { replies = replies }
    end

    if message.kind == "fetch" then
      local path = tostring(message.path or "")
      if not web.shared(path, account) then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = "not shared by this server" }
      end
      local name = path:sub(#web.root(account) + 1)
      if not web.isHosted(name) then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = "that file is not on this page" }
      end
      local body = disk and disk:read(path)
      if not body then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = "the file is gone" }
      end
      if #body > web.MAX_FILE then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = "the file is too big for the web" }
      end
      return { web = web.VERSION, replyTo = message.id, kind = "file", path = path, body = body }
    end

    -- A service request (board, mail, drop). The hosting app sets web.handler,
    -- a function of (action, args, from) that returns a plain table, or, when
    -- several services run together, web.handlers[service].
    if message.kind == "ask" then
      local supplied = message.pin
      if supplied == nil and type(message.args) == "table" then supplied = message.args.pin end
      if web.pin and web.pin ~= "" and tostring(supplied or "") ~= tostring(web.pin) then
        return { web = web.VERSION, replyTo = message.id, kind = "error",
          error = (supplied == nil or supplied == "") and "PIN required" or "wrong PIN" }
      end
      local service = tostring(message.service or "")
      local handler = nil
      if service ~= "" and web.handlers then handler = web.handlers[service] end
      if not handler then handler = web.handler end
      if not handler then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = "this server does not offer that service" }
      end
      local ok, result = pcall(handler, tostring(message.action or ""), message.args or {}, message.from)
      if not ok then
        return { web = web.VERSION, replyTo = message.id, kind = "error", error = tostring(result) }
      end
      return { web = web.VERSION, replyTo = message.id, kind = "result", result = result }
    end
  end

  -- Send whatever web.serve returned: one reply, or the several site replies
  -- of a host that offers services next to its page.
  function web.sendReplies(reply)
    if type(reply) ~= "table" then return 0 end
    if reply.replies then
      local sent = 0
      for _, one in ipairs(reply.replies) do sent = sent + web.send(one) end
      return sent
    end
    return web.send(reply)
  end

  -- Ask every host on the channel for its page, then wait a moment for the
  -- answers. Returns the pages that came back, without duplicates.
  function web.catalog(timeout)
    if not web.online then return {} end
    local id = web.id()
    web.send({ web = web.VERSION, id = id, from = web.computerId(), kind = "catalog" })

    local sites, seen = {}, {}
    -- Several computers on the channel each send a reply per offered site,
    -- so the wait is a little longer than one host needs.
    local timer = os.startTimer(timeout or 2.5)
    while true do
      local event, a, b, c, message = os.pullEvent()
      if event == "timer" and a == timer then break end
      if event == "modem_message" and type(message) == "table"
        and message.web == web.VERSION and message.replyTo == id
        and message.kind == "site" and type(message.site) == "table" then
        local site = message.site
        local key = tostring(site.server) .. "|" .. tostring(site.name)
        if not seen[key] then
          seen[key] = true
          sites[#sites + 1] = site
        end
      end
    end
    table.sort(sites, function(a, b)
      return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return sites
  end

  -- Ask one host for a file. Returns the body, or nil and why it failed.
  function web.fetch(site, path, timeout)
    if site and site.here then
      local account = ctx.account
      if not web.shared(path, account) then
        return nil, "not shared by this server"
      end
      local name = tostring(path):sub(#web.root(account) + 1)
      if not web.isHosted(name) then return nil, "that file is not on this page" end
      local disk = select(1, ctx.pool.open(ctx.config.poolName))
      if not disk then return nil, "there is no RAID" end
      local body = disk:read(path)
      if not body then return nil, "the file is gone" end
      if #body > web.MAX_FILE then return nil, "the file is too big for the web" end
      return body
    end
    if not web.online then return nil, "this computer has no modem" end

    local id = web.id()
    web.send({
      web = web.VERSION, id = id, from = web.computerId(),
      server = site and site.server, kind = "fetch", path = path,
    })
    local timer = os.startTimer(timeout or 3)
    while true do
      local event, a, b, c, message = os.pullEvent()
      if event == "timer" and a == timer then return nil, "the server did not answer" end
      if event == "modem_message" and type(message) == "table"
        and message.web == web.VERSION and message.replyTo == id then
        if message.kind == "file" then return message.body end
        if message.kind == "error" then return nil, tostring(message.error) end
      end
    end
  end

  -- Ask one host's service to do something (board, mail, drop). Returns the
  -- table the host answered with, or nil and why it failed.
  function web.ask(server, service, action, args, timeout)
    if not web.online then return nil, "this computer has no modem" end
    local id = web.id()
    web.send({
      web = web.VERSION, id = id, from = web.computerId(),
      server = server, service = service, kind = "ask",
      action = action, args = args or {},
    })
    local timer = os.startTimer(timeout or 4)
    while true do
      local event, a, b, c, message = os.pullEvent()
      if event == "timer" and a == timer then return nil, "the server did not answer" end
      if event == "modem_message" and type(message) == "table"
        and message.web == web.VERSION and message.replyTo == id then
        if message.kind == "result" then return message.result end
        if message.kind == "error" then return nil, tostring(message.error) end
      end
    end
  end

  return web
end
]==],
  ["slate/main.lua"] = [==[
-- slate/main.lua : the Slate OS desktop, started after sign in.
local desktop = {}

function desktop.run(ctx)
  local ui = ctx.ui
  local account = ctx.account

  local apps = (ctx.applist and ctx.applist(ctx)) or {}

  local function runApp(app)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
    -- Apps can format or grow the pool; pick the new index up afterwards so
    -- accounts keep reading the current one.
    ctx.disk = ctx.pool.open(ctx.poolName) or ctx.disk
    local ok, err = pcall(app.run, ctx)
    ctx.disk = ctx.pool.open(ctx.poolName) or ctx.disk
    if not ok then
      term.setBackgroundColor(colors.black)
      term.clear()
      term.setCursorPos(1, 1)
      print("Slate OS: " .. app.name .. " crashed:")
      print(tostring(err))
      print("")
      print("press any key")
      os.pullEvent("key")
    end
  end

  local who = account and account.name or "?"
  local role = account and account.admin and "administrator" or "user"

  while true do
    -- The three session actions come first so they can never be hidden below
    -- the fold on a 51x19 screen; previously only the apps were visible.
    local labels = {
      string.format("%-14s %s", "Desktop mode", "- windows, taskbar, mouse"),
      string.format("%-14s %s", "Switch user", "- sign in as somebody else"),
      string.format("%-14s %s", "Shut down", "- power the computer off"),
    }
    for _, app in ipairs(apps) do
      labels[#labels + 1] = string.format("%-14s %s", app.name, "- " .. tostring(app.description))
    end

    local choice = ui.menu("Slate OS   " .. who, labels, role .. "   up/down  enter  q = sign out")
    if not choice then return "logout" end
    if choice == 1 then return "mode" end
    if choice == 2 then return "switch" end
    if choice == 3 then return "shutdown" end
    runApp(apps[choice - 3])
    -- The Store may have installed or removed an app while it was open.
    apps = (ctx.applist and ctx.applist(ctx)) or {}
  end
end

return desktop
]==],
  ["slate/sites/help.txt"] = [==[
HOW THE SLATE WEB WORKS
=======================

No central server. Every computer with a modem can host, and every computer
with a modem can browse. It all runs on modem channel 4242.

A PAGE IS A PUBLIC FOLDER
  users/<you>/public/ inside the RAID. Webhost asks which files in it to
  put on the page before it starts, so the rest of the folder stays private.

THE DIRECTORY
  The Webviewer opens on the Slate Web Directory: every page that answered,
  the computer serving it, and how many files it offers. Your own page is
  always listed, marked (here), so you can browse without a modem.

SERVICES
  Some sites are programs rather than text:
    [Slate Board]  rooms, posts, passwords, admin deletion
    [Slate Mail]   mailboxes that chime your speakers
    [Slate Drop]   upload and download files
  Open one and the matching app starts, pointed at that server.

DOWNLOADS AND COOKIES
  Everything you save lands in /raid/users/<you>/downloads/<server>/.
  Pages you visit leave a small cookie in /raid/users/<you>/cookies/.

Share kindly. A page is a guest on somebody else's computer.
]==],
  ["slate/sites/index.txt"] = [==[
SLATE HOME
==========

Welcome to the Slate Web. This page came with Slate OS, and it is yours now:
edit it in the Editor, or write a new page and tick that one in Webhost.

WHAT IS ON THE WEB
  Slate Board   message rooms, open or locked with a password
  Slate Mail    mail to any account, with a chime on new mail
  Slate Drop    swap files between computers
  Pages         any text or Lua file in a public folder

HOW TO FIND THEM
  Open Slate Board, Slate Mail or Slate Drop and connect to a server.
  The Webviewer directory lists them with a [tag] and the computer
  that is serving them, so you always know where a site lives.

GOOD MANNERS
  Keep pages small: 8 KiB per file.
  Lock a room if it is for friends only.
  Say who you are when you post; nobody can check names on the web.
]==],
  ["slate/sites/news.txt"] = [==[
THE SLATE TIMES
===============

A page that came with the system, for a server that needs some news.

THIS WEEK
  - A first message board opened on computer 12. Rooms are already locked.
  - Someone shipped a redstone timer through Slate Drop. It works.
  - The calculator now does base 64, so stack maths takes one line.

LETTERS
  "I found the Webviewer in the start menu and read a page from the
   other side of the base. Mouse wheel scrolling, lovely."
                                         - a builder, probably

CLASSIFIEDS
  Wanted: a room with a password that nobody forgets.
  For sale: one double chest of cobble. Price: one double chest.

Write your own news in the Editor and tick this file in Webhost.
]==],
  ["startup.lua"] = [==[
-- Slate OS boot script.
-- Copy this file to the computer root (as startup.lua) and the slate folder
-- to /slate, and the system comes up whenever the computer starts.

if not fs.exists("/slate/boot.lua") then
  term.clear()
  term.setCursorPos(1, 1)
  print("Slate OS is not installed.")
  print("Copy the slate folder to /slate on this computer,")
  print("then run /slate/boot.lua or reboot.")
  return
end

shell.run("/slate/boot.lua")
]==],
}

-- The installer and the installed system are both large. On a 1 MB computer
-- there is room for the system or the installer, not both, so remove the
-- installer before writing when the free space is tight. It has already been
-- loaded into memory, and the user can upload it again if needed.
local needed = 0
for _, body in pairs(FILES) do needed = needed + #body end
local running = shell and shell.getRunningProgram and shell.getRunningProgram()
if running and not fs.exists(running) and fs.exists(running .. ".lua") then
  running = running .. ".lua"
end
local free = fs.getFreeSpace and fs.getFreeSpace("/") or nil
if running and free and free < needed and fs.exists(running) then
  local removed = pcall(fs.delete, running)
  if removed then
    print("Removed slate-install to make room for Slate OS.")
  end
end

local function makeDirs(path)
  local partial = ""
  for piece in path:gmatch("[^/]+") do
    partial = partial .. "/" .. piece
    if not fs.isDir(partial) then
      local ok, err = pcall(fs.makeDir, partial)
      if not ok then return nil, err end
    end
  end
  return true
end

local written = 0
for path, body in pairs(FILES) do
  local dir = path:match("^(.*)/[^/]*$")
  if dir then
    local ok, err = makeDirs(dir)
    if not ok then
      print("Slate OS install failed: " .. tostring(err))
      return
    end
  end
  local handle = fs.open("/" .. path, "wb")
  if not handle then
    print("Slate OS install failed: cannot write /" .. path)
    return
  end
  handle.write(body)
  handle.close()
  if fs.getSize("/" .. path) ~= #body then
    print("Slate OS install failed: /" .. path .. " was not written completely")
    return
  end
  written = written + 1
end

print("Slate OS " .. VERSION .. " installed: " .. written .. " files.")
print("")
print("Run /slate/boot.lua now, or reboot the computer (Ctrl+R).")
print("You can delete slate-install afterwards.")
