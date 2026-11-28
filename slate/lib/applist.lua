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
