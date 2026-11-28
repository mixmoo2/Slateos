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
