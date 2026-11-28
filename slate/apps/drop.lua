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
