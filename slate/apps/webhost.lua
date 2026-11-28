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
