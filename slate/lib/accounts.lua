-- slate/lib/accounts.lua : Slate OS user accounts, stored in the RAID pool.
--
-- Every account is one file in the pool: users/<key>.user
-- The file holds the display name, whether the account is an administrator,
-- a random salt and a salted SHA-256 hash of the password. An empty hash
-- means the account has no password.
--
--   local accounts = dofile("slate/lib/accounts.lua")(util, sha256)

return function(util, sha256)
  local accounts = {}
  local PREFIX = "users/"

  function accounts.path(key)
    return PREFIX .. key .. ".user"
  end

  function accounts.slug(name)
    local key = tostring(name or ""):lower()
    key = key:gsub("[^%w_%-]", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return key:sub(1, 24)
  end

  function accounts.hash(salt, password)
    return sha256.hex("slate-os:" .. tostring(salt) .. ":" .. tostring(password))
  end

  function accounts.list(disk)
    local out = {}
    if not disk then return out end
    for _, entry in ipairs(disk:list()) do
      local key = entry.path:match("^" .. PREFIX .. "([%w_%-]+)%.user$")
      if key then
        local text = disk:read(entry.path)
        local record = text and util.unserialize(text)
        if type(record) == "table" and record.name then
          record.key = record.key or key
          out[#out + 1] = record
        end
      end
    end
    table.sort(out, function(a, b)
      if a.admin ~= b.admin then return a.admin end
      return a.name:lower() < b.name:lower()
    end)
    return out
  end

  function accounts.find(disk, key)
    for _, record in ipairs(accounts.list(disk)) do
      if record.key == key then return record end
    end
  end

  function accounts.create(disk, name, password, admin)
    if not disk then return nil, "there is no storage pool" end
    -- Newlines and other control bytes would break every one-line menu that
    -- prints a name, so they become spaces before the name is trimmed.
    name = tostring(name):gsub("[%z\1-\31\127]", " "):gsub("%s+", " ")
    name = util.trim(name)
    if name == "" then return nil, "a user name is required" end
    if #name > 20 then return nil, "user names are limited to 20 characters" end
    local key = accounts.slug(name)
    if key == "" then return nil, "that user name cannot be used" end
    for _, record in ipairs(accounts.list(disk)) do
      if record.key == key then
        return nil, "an account called '" .. record.name .. "' already exists"
      end
    end

    local salt = sha256.hex(tostring(os.epoch("utc")) .. ":" .. name .. ":" .. tostring(math.random(1, 1000000)))
    local record = {
      name = name,
      key = key,
      admin = admin and true or false,
      salt = salt,
      hash = (password and #password > 0) and accounts.hash(salt, password) or "",
      created = os.epoch("utc"),
      lastLogin = 0,
    }
    local ok, err = disk:write(accounts.path(key), util.serialize(record))
    if not ok then return nil, err end
    accounts.ensureHome(disk, key)
    return record
  end

  -- Every account gets a folder of its own in the RAID: users/<key>/
  -- Inside it live the web's cookies and downloads, so they are easy to find
  -- in the Files app and belong to that account alone.
  function accounts.home(key)
    return PREFIX .. tostring(key) .. "/"
  end

  function accounts.ensureHome(disk, key)
    if not disk or not key then return nil, "there is no storage pool" end
    local folders = {
      accounts.home(key),
      accounts.home(key) .. "cookies/",
      accounts.home(key) .. "downloads/",
    }

    local have = {}
    for _, entry in ipairs(disk:list()) do
      for _, folder in ipairs(folders) do
        if entry.path:sub(1, #folder) == folder then have[folder] = true end
      end
    end

    for _, folder in ipairs(folders) do
      if not have[folder] then
        local ok, err = disk:write(folder .. ".keep", "")
        if not ok then return nil, err end
      end
    end
    return true
  end

  function accounts.verify(disk, key, password)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.hash and record.hash ~= "" then
      if accounts.hash(record.salt or "", password or "") ~= record.hash then
        return nil, "wrong password"
      end
    end
    record.lastLogin = os.epoch("utc")
    disk:write(accounts.path(record.key), util.serialize(record))
    return record
  end

  function accounts.setPassword(disk, key, password)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if password and #password > 0 then
      record.salt = sha256.hex(tostring(os.epoch("utc")) .. ":" .. record.name)
      record.hash = accounts.hash(record.salt, password)
    else
      record.hash = ""
    end
    return disk:write(accounts.path(record.key), util.serialize(record))
  end

  function accounts.setAdmin(disk, key, admin)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.admin and not admin then
      local admins = 0
      for _, other in ipairs(accounts.list(disk)) do
        if other.admin then admins = admins + 1 end
      end
      if admins <= 1 then return nil, "there must be at least one administrator" end
    end
    record.admin = admin and true or false
    return disk:write(accounts.path(record.key), util.serialize(record))
  end

  function accounts.remove(disk, key)
    local record = accounts.find(disk, key)
    if not record then return nil, "no such account" end
    if record.admin then
      local admins = 0
      for _, other in ipairs(accounts.list(disk)) do
        if other.admin then admins = admins + 1 end
      end
      if admins <= 1 then return nil, "the last administrator cannot be removed" end
    end
    return disk:delete(accounts.path(record.key))
  end

  return accounts
end
