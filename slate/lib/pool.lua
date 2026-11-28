-- slate/lib/pool.lua
-- An expandable, mirrored storage pool built on ComputerCraft disk drives.
--
-- Files are split into chunks. Every chunk is written to `mirror` different
-- members, so the pool keeps reading when drives are removed. The placement of
-- every chunk lives in an index file that is replicated on every member, which
-- is what makes adding a drive later safe: old files keep their holders and
-- new writes can use the whole, larger pool.
--
--   local util = dofile("slate/lib/util.lua")
--   local pool = dofile("slate/lib/pool.lua")(util)
--   local disk = pool.format("raid")      -- or pool.open("raid")

return function(util)
  assert(type(util) == "table", "pool.lua needs the util table: dofile(path)(util)")

  local pool = {}

  local DIR = "/raid"
  local DEFAULT_CHUNK = 32 * 1024
  local DEFAULT_MIRROR = 2

  local Pool = {}
  Pool.__index = Pool

  -- -------------------------------------------------------------- helpers

  local function isDrive(name)
    local kinds = peripheral.getType(name)
    if type(kinds) == "table" then
      for _, kind in ipairs(kinds) do
        if kind == "drive" then return true end
      end
      return false
    end
    return kinds == "drive"
  end

  local function readFile(path)
    local handle = fs.open(path, "rb")
    if not handle then return nil end
    local data = handle.readAll()
    handle.close()
    return data
  end

  -- Some ComputerCraft versions return nothing from file.write even when the
  -- write worked, so judge success by the size of the file afterwards.
  local function writeFile(path, data)
    local handle = fs.open(path, "wb")
    if not handle then return nil, "cannot write " .. tostring(path) end
    handle.write(data)
    handle.close()
    if fs.getSize(path) ~= #data then
      return nil, "could not write " .. tostring(path) .. " (disk full?)"
    end
    return true
  end

  local function ensureDir(path)
    if path and not fs.exists(path) then pcall(fs.makeDir, path) end
  end

  local function chunkPath(path, fileId, part)
    return path .. DIR .. "/c" .. fileId .. "-" .. part
  end

  local function readMeta(path)
    local text = readFile(path .. DIR .. "/meta")
    if not text then return nil end
    return util.unserialize(text)
  end

  local function writeMeta(path, poolName, member)
    ensureDir(path .. DIR)
    return writeFile(path .. DIR .. "/meta", util.serialize({ pool = poolName, member = member }))
  end

  local function readIndex(path)
    local text = readFile(path .. DIR .. "/index")
    if not text then return nil end
    return util.unserialize(text)
  end

  local function chooseHolders(online, seed, want)
    local chosen = {}
    local count = #online
    if count == 0 then return chosen end
    local used = {}
    local step = 0
    local target = math.max(1, math.min(want, count))
    while #chosen < target and step < count do
      local index = ((seed - 1 + step) % count) + 1
      if not used[index] then
        used[index] = true
        chosen[#chosen + 1] = online[index]
      end
      step = step + 1
    end
    return chosen
  end

  local function wipeMember(path)
    local dir = path .. DIR
    if not fs.exists(dir) then return end
    local entries = fs.list(dir)
    if entries then
      for _, entry in ipairs(entries) do
        pcall(fs.delete, dir .. "/" .. entry)
      end
    end
    pcall(fs.delete, dir)
  end

  -- ------------------------------------------------------------- assembly

  function pool.drives()
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
      if isDrive(name) then
        local drive = pcall(peripheral.wrap, name) and peripheral.wrap(name) or nil
        local path
        if drive then
          local ok, mount = pcall(drive.getMountPath)
          if ok and type(mount) == "string" and mount ~= "" and fs.exists(mount) then
            path = mount
          end
        end
        found[#found + 1] = { name = name, drive = drive, path = path }
      end
    end
    return found
  end

  function pool.create(name, driveNames, options)
    options = options or {}
    if type(name) ~= "string" or name == "" then
      return nil, "a pool name is required"
    end
    local chunk = tonumber(options.chunkSize) or DEFAULT_CHUNK
    local mirror = tonumber(options.mirror) or DEFAULT_MIRROR

    local wanted
    if driveNames then
      wanted = {}
      for _, driveName in ipairs(driveNames) do wanted[driveName] = true end
    end

    local members = {}
    for _, drive in ipairs(pool.drives()) do
      if drive.path and (not wanted or wanted[drive.name]) then
        local meta = readMeta(drive.path)
        if meta then
          return nil, drive.name .. " already belongs to pool '" .. tostring(meta.pool) .. "'"
        end
        members[#members + 1] = drive
      end
    end
    if #members == 0 then return nil, "no drives with an inserted disk" end

    mirror = math.max(1, math.min(mirror, #members))
    local manifest = {
      name = name,
      seq = 0,
      memberSeq = 0,
      chunkSize = chunk,
      mirror = mirror,
      members = {},
      files = {},
      nextFile = 1,
    }
    local paths = {}
    for index, drive in ipairs(members) do
      local ok, err = writeMeta(drive.path, name, index)
      if not ok then return nil, err end
      manifest.members[index] = {
        name = drive.name,
        added = (os.epoch and os.epoch("utc")) or os.time(),
      }
      manifest.memberSeq = index
      paths[index] = drive.path
    end

    local self = setmetatable({
      name = name,
      manifest = manifest,
      chunkSize = chunk,
      mirror = mirror,
      paths = paths,
    }, Pool)
    local ok, err = self:save()
    if not ok then return nil, err end
    return self
  end

  function pool.format(name, options)
    local names = {}
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        wipeMember(drive.path)
        names[#names + 1] = drive.name
      end
    end
    if #names == 0 then return nil, "no drives with an inserted disk" end
    return pool.create(name, names, options)
  end

  function pool.open(name)
    local newest
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        local meta = readMeta(drive.path)
        if meta and meta.pool == name then
          local index = readIndex(drive.path)
          if index and (not newest or (index.seq or 0) > (newest.seq or 0)) then
            newest = index
          end
        end
      end
    end
    if not newest then return nil, "pool '" .. tostring(name) .. "' was not found" end
    newest.files = newest.files or {}
    newest.members = newest.members or {}

    local self = setmetatable({
      name = name,
      manifest = newest,
      chunkSize = newest.chunkSize or DEFAULT_CHUNK,
      mirror = newest.mirror or DEFAULT_MIRROR,
      paths = {},
    }, Pool)
    self:refresh()
    return self
  end

  -- -------------------------------------------------------------- members

  -- Find the drives that are online right now. This deliberately does not
  -- touch the file index: save() calls it while the in-memory manifest still
  -- holds the changes it is about to write.
  function Pool:refreshPaths()
    self.paths = {}
    local drives = pool.drives()
    for id, member in pairs(self.manifest.members) do
      for _, drive in ipairs(drives) do
        if drive.path and drive.name == member.name then
          local meta = readMeta(drive.path)
          if meta and meta.pool == self.name and meta.member == id then
            self.paths[id] = drive.path
            break
          end
        end
      end
    end
  end

  -- Pick up changes another handle (another window, or a host serving a
  -- request) has written since this pool was opened. refresh() used to update
  -- only the drive paths, so a long-lived handle could keep serving a stale
  -- file index forever. Drive paths are refreshed first, then the newest index
  -- among the online members replaces the cached one.
  function Pool:refresh()
    self:refreshPaths()
    local newest
    for _, path in pairs(self.paths) do
      local index = readIndex(path)
      if index and index.name == self.name
        and (not newest or (index.seq or 0) > (newest.seq or 0)) then
        newest = index
      end
    end
    if newest then
      newest.files = newest.files or {}
      newest.members = newest.members or {}
      self.manifest = newest
      self.chunkSize = newest.chunkSize or self.chunkSize
      self.mirror = newest.mirror or self.mirror
    end
  end

  function Pool:onlineIds()
    local ids = {}
    for id in pairs(self.manifest.members) do
      if self.paths[id] then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
  end

  function Pool:save()
    self:refreshPaths()
    local online = self:onlineIds()
    if #online == 0 then return nil, "no pool members online" end
    self.manifest.seq = (self.manifest.seq or 0) + 1
    local blob = util.serialize(self.manifest)
    local written = 0
    for _, id in ipairs(online) do
      local path = self.paths[id]
      ensureDir(path .. DIR)
      if writeFile(path .. DIR .. "/index", blob) then written = written + 1 end
    end
    if written == 0 then return nil, "could not write the pool index" end
    return true
  end

  function Pool:addDrive(peripheralName)
    self:refresh()
    local target
    for _, drive in ipairs(pool.drives()) do
      if drive.name == peripheralName then target = drive end
    end
    if not target then return nil, "there is no drive called " .. tostring(peripheralName) end
    if not target.path then return nil, "that drive has no disk inserted" end
    local meta = readMeta(target.path)
    if meta then
      return nil, "that disk already belongs to pool '" .. tostring(meta.pool) .. "'"
    end

    local id = (self.manifest.memberSeq or 0) + 1
    local ok, err = writeMeta(target.path, self.name, id)
    if not ok then return nil, err end

    self.manifest.memberSeq = id
    self.manifest.members[id] = {
      name = target.name,
      added = (os.epoch and os.epoch("utc")) or os.time(),
    }
    self.paths[id] = target.path

    local saved, saveErr = self:save()
    if not saved then
      self.manifest.members[id] = nil
      self.paths[id] = nil
      pcall(fs.delete, target.path .. DIR .. "/meta")
      return nil, saveErr
    end
    return id
  end

  -- --------------------------------------------------------------- chunks

  function Pool:writeChunk(id, fileId, part, data)
    local path = self.paths[id]
    if not path then return nil, "member " .. tostring(id) .. " is offline" end
    ensureDir(path .. DIR)
    local target = chunkPath(path, fileId, part)
    local ok, err = writeFile(target, data)
    if not ok then return nil, err end
    local check = readFile(target)
    if check ~= data then
      pcall(fs.delete, target)
      return nil, "verification failed on member " .. tostring(id)
    end
    return true
  end

  function Pool:discard(fileId, parts)
    for _, path in pairs(self.paths) do
      if path then
        for part = 1, parts do
          pcall(fs.delete, chunkPath(path, fileId, part))
        end
      end
    end
  end

  function Pool:write(filePath, data)
    if type(filePath) ~= "string" or filePath == "" then
      return nil, "a file name is required"
    end
    if type(data) ~= "string" then
      return nil, "file contents must be a string"
    end

    self:refresh()
    local online = self:onlineIds()
    if #online == 0 then return nil, "no pool members online" end

    if self.manifest.files[filePath] then
      local ok, err = self:delete(filePath)
      if not ok then return nil, err end
      self:refresh()
      online = self:onlineIds()
    end

    local copies = math.max(1, math.min(self.mirror or 1, #online))
    local needed = #data * copies
    if needed > 0 then
      local free = 0
      for _, id in ipairs(online) do free = free + fs.getFreeSpace(self.paths[id]) end
      if free < needed + 2048 then
        return nil, string.format(
          "pool is full: %s needed, %s free - add a drive (A) then balance (B)",
          util.formatBytes(needed), util.formatBytes(free))
      end
    end

    local fileId = self.manifest.nextFile or 1
    local parts = math.max(1, math.ceil(#data / self.chunkSize))
    local entry = { id = fileId, size = #data, chunks = {} }

    for part = 1, parts do
      local bytes = data:sub((part - 1) * self.chunkSize + 1, part * self.chunkSize)
      local chunk = { len = #bytes, hash = util.checksum(bytes), holders = {} }
      for _, id in ipairs(chooseHolders(online, part + fileId, self.mirror)) do
        if self:writeChunk(id, fileId, part, bytes) then
          chunk.holders[#chunk.holders + 1] = id
        end
      end
      if #chunk.holders == 0 then
        self:discard(fileId, parts)
        return nil, "could not store part " .. part
      end
      entry.chunks[part] = chunk
    end

    self.manifest.nextFile = fileId + 1
    self.manifest.files[filePath] = entry
    local ok, err = self:save()
    if not ok then
      self.manifest.files[filePath] = nil
      self:discard(fileId, parts)
      return nil, err
    end
    return true
  end

  function Pool:readChunk(entry, part, chunk)
    for _, id in ipairs(chunk.holders or {}) do
      local path = self.paths[id]
      if path then
        local bytes = readFile(chunkPath(path, entry.id, part))
        if bytes and #bytes == (chunk.len or #bytes) and util.checksum(bytes) == chunk.hash then
          return bytes
        end
      end
    end
    return nil
  end

  function Pool:read(filePath)
    self:refresh()
    local entry = self.manifest.files[filePath]
    if not entry then return nil, "no such file: " .. tostring(filePath) end

    local pieces = {}
    for part, chunk in ipairs(entry.chunks) do
      local bytes = self:readChunk(entry, part, chunk)
      if not bytes then
        return nil, "part " .. part .. " of '" .. filePath .. "' is missing or corrupt"
      end
      pieces[#pieces + 1] = bytes
    end
    local data = table.concat(pieces)
    if #data ~= entry.size then
      return nil, "size mismatch for '" .. filePath .. "'"
    end
    return data
  end

  function Pool:delete(filePath)
    self:refresh()
    local entry = self.manifest.files[filePath]
    if not entry then return nil, "no such file" end
    for part, chunk in ipairs(entry.chunks) do
      for _, id in ipairs(chunk.holders) do
        local path = self.paths[id]
        if path then pcall(fs.delete, chunkPath(path, entry.id, part)) end
      end
    end
    self.manifest.files[filePath] = nil
    return self:save()
  end

  -- --------------------------------------------------------------- status

  function Pool:fileCount()
    self:refresh()
    local count = 0
    for _ in pairs(self.manifest.files) do count = count + 1 end
    return count
  end

  function Pool:list()
    self:refresh()
    local names = {}
    for name in pairs(self.manifest.files) do names[#names + 1] = name end
    table.sort(names)
    local out = {}
    for _, name in ipairs(names) do
      out[#out + 1] = { path = name, size = self.manifest.files[name].size }
    end
    return out
  end

  function Pool:status()
    self:refresh()
    local rows = {}
    for id, member in pairs(self.manifest.members) do
      local path = self.paths[id]
      local chunks = 0
      if path then
        local entries = fs.list(path .. DIR)
        if entries then
          for _, entry in ipairs(entries) do
            if entry:sub(1, 1) == "c" then chunks = chunks + 1 end
          end
        end
      end
      rows[#rows + 1] = {
        id = id,
        name = member.name,
        added = member.added,
        online = path ~= nil,
        path = path,
        free = path and fs.getFreeSpace(path) or 0,
        capacity = path and fs.getCapacity(path) or 0,
        chunks = chunks,
      }
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
  end

  function Pool:usage()
    local rows = self:status()
    local free = 0
    local chunks = 0
    local online = 0
    local capacity = 0
    for _, row in ipairs(rows) do
      if row.online then online = online + 1 end
      free = free + row.free
      capacity = capacity + row.capacity
      chunks = chunks + row.chunks
    end
    local mirror = math.max(1, self.mirror or 1)
    return {
      members = #rows,
      online = online,
      free = free,
      capacity = capacity,
      usable = math.floor(free / mirror),
      chunks = chunks,
      files = self:fileCount(),
    }
  end

  function Pool:verify()
    self:refresh()
    local online = self:onlineIds()
    local configured = math.max(1, self.mirror or 1)
    local want = configured
    local report = {
      files = 0,
      chunks = 0,
      copies = 0,
      corrupt = 0,
      missing = 0,
      lost = 0,
      degraded = 0,
      healthy = #online >= configured,
      online = (#online),
      mirror = configured,
      missingMembers = math.max(0, configured - #online),
    }
    for filePath, entry in pairs(self.manifest.files) do
      report.files = report.files + 1
      for part, chunk in ipairs(entry.chunks) do
        report.chunks = report.chunks + 1
        local live = 0
        for _, id in ipairs(chunk.holders) do
          local path = self.paths[id]
          if path then
            local bytes = readFile(chunkPath(path, entry.id, part))
            if not bytes then
              report.missing = report.missing + 1
            elseif util.checksum(bytes) ~= chunk.hash then
              report.corrupt = report.corrupt + 1
            else
              live = live + 1
            end
          end
        end
        report.copies = report.copies + live
        if live == 0 then
          report.lost = report.lost + 1
          report.healthy = false
        elseif live < want then
          report.degraded = report.degraded + 1
          report.healthy = false
        end
      end
    end
    return report
  end

  -- Bring every chunk back up to `mirror` good copies across the online
  -- members, dropping damaged copies along the way.
  function Pool:repair()
    self:refresh()
    local online = self:onlineIds()
    local report = { chunks = 0, copied = 0, bad = 0, lost = 0, healthy = true }
    if #online == 0 then
      report.healthy = false
      return report
    end

    local want = math.min(math.max(1, self.mirror or 1), #online)
    for _, entry in pairs(self.manifest.files) do
      for part, chunk in ipairs(entry.chunks) do
        report.chunks = report.chunks + 1
        local good, holders, broken, live = nil, {}, {}, 0
        for _, id in ipairs(chunk.holders) do
          local path = self.paths[id]
          if not path then
            -- keep offline copies in the index: their disk may come back
            holders[#holders + 1] = id
          else
            local bytes = readFile(chunkPath(path, entry.id, part))
            if bytes and util.checksum(bytes) == chunk.hash then
              holders[#holders + 1] = id
              live = live + 1
              good = good or bytes
            else
              broken[#broken + 1] = { id = id, path = path }
            end
          end
        end

        if not good then
          report.lost = report.lost + 1
          report.healthy = false
        else
          for _, copy in ipairs(broken) do
            pcall(fs.delete, chunkPath(copy.path, entry.id, part))
            report.bad = report.bad + 1
          end
          local targets = {}
          for _, id in ipairs(online) do
            if not util.contains(holders, id) then targets[#targets + 1] = id end
          end
          local index = 1
          while live < want and targets[index] do
            local id = targets[index]
            index = index + 1
            if self:writeChunk(id, entry.id, part, good) then
              holders[#holders + 1] = id
              live = live + 1
              report.copied = report.copied + 1
            end
          end
          chunk.holders = holders
        end
      end
    end

    local ok = self:save()
    if not ok then report.healthy = false end
    return report
  end

  -- Move copies off the fullest drives onto the emptiest ones. Run this after
  -- adding a drive so the new space is actually usable.
  function Pool:rebalance()
    self:refresh()
    local online = self:onlineIds()
    local report = { checked = 0, moved = 0 }
    if #online < 2 then return report end

    local function freeSpaceOf(id)
      local path = self.paths[id]
      return path and fs.getFreeSpace(path) or 0
    end

    for _, entry in pairs(self.manifest.files) do
      for part, chunk in ipairs(entry.chunks) do
        report.checked = report.checked + 1
        local holders = {}
        for _, id in ipairs(chunk.holders) do
          if self.paths[id] then holders[#holders + 1] = id end
        end
        if #holders >= 2 then
          table.sort(holders, function(a, b) return freeSpaceOf(a) < freeSpaceOf(b) end)
          local source = holders[1]
          local destination
          for _, id in ipairs(online) do
            if not util.contains(chunk.holders, id) then
              if not destination or freeSpaceOf(id) > freeSpaceOf(destination) then
                destination = id
              end
            end
          end
          if destination and freeSpaceOf(destination) > freeSpaceOf(source) + (chunk.len or 0) + 1024 then
            local bytes = self:readChunk(entry, part, chunk)
            if bytes and self:writeChunk(destination, entry.id, part, bytes) then
              local path = self.paths[source]
              if path then pcall(fs.delete, chunkPath(path, entry.id, part)) end
              for index, id in ipairs(chunk.holders) do
                if id == source then
                  chunk.holders[index] = destination
                  break
                end
              end
              report.moved = report.moved + 1
            end
          end
        end
      end
    end

    if report.moved > 0 then self:save() end
    return report
  end

  return pool
end
