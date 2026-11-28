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
