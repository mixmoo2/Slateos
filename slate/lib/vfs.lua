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
