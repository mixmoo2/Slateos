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
