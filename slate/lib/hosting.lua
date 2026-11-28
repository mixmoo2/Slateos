-- slate/lib/hosting.lua : what this account's computer is hosting right now.
--
-- The Slate Server writes one small file into the account's RAID folder while
-- it runs: users/<key>/hosted. The Webviewer and the service apps read it, so
-- on a single computer they can reach the server directly, without a modem
-- round trip (a computer never hears its own transmissions).
--
--   local hosting = dofile(ctx.root .. "/lib/hosting.lua")(ctx, util)
return function(ctx, util)
  local hosting = {}

  -- A dot name: the RAID browser hides dot files, so this stays out of the
  -- way while the server and the web apps can still read it.
  local function path(account)
    return "users/" .. tostring(account and account.key or "?") .. "/.hosted"
  end

  function hosting.save(disk, account, record)
    if not disk or not account or not account.key then return nil end
    record.updated = (os.epoch and os.epoch("utc")) or os.time()
    return disk:write(path(account), util.serialize(record))
  end

  -- With a session id, only that server's own marker is removed. Two server
  -- windows can then run without the one closing last wiping the other's
  -- marker, and a stale marker from an older session stays until its owner
  -- stops (or the next sign in clears it).
  function hosting.clear(disk, account, session)
    if not disk or not account or not account.key then return end
    if session then
      local current = hosting.load(disk, account)
      if current and current.session and current.session ~= session then return end
    end
    disk:delete(path(account))
    -- Older Slate versions wrote a visible "hosted" file; remove it too.
    disk:delete("users/" .. tostring(account.key) .. "/hosted")
  end

  function hosting.load(disk, account)
    if not disk or not account or not account.key then return nil end
    if disk.refresh then disk:refresh() end
    local text = disk:read(path(account))
    if not text then return nil end
    local record = util.unserialize(text)
    if type(record) ~= "table" or not record.server then return nil end
    if type(record.services) ~= "table" then record.services = {} end
    return record
  end

  -- True when this computer is hosting `service` for this account.
  function hosting.offers(disk, account, service)
    local record = hosting.load(disk, account)
    return record ~= nil and record.services[service] == true, record
  end

  return hosting
end
