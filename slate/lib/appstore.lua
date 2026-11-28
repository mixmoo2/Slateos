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
