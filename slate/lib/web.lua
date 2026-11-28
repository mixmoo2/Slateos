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
