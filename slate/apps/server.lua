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
