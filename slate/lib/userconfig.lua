-- slate/lib/userconfig.lua : per-user Slate OS settings, stored in the RAID.
--
-- One file per account: users/<key>.config
-- Missing or damaged files fall back to the defaults, so a bad save can never
-- stop somebody signing in.
--
--   local userconfig = dofile("slate/lib/userconfig.lua")(util)

return function(util)
  local userconfig = {}

  local PREFIX = "users/"
  local BACKGROUNDS = { black = true, navy = true, forest = true }
  local ACCENTS = { blue = true, purple = true, green = true, orange = true }

  userconfig.DEFAULTS = {
    shortcuts = { "console" },
    clock24 = true,
    background = "black",
    header = true,
    accent = "blue",
    wallpaper = "",
  }

  userconfig.BACKGROUNDS = { "black", "navy", "forest" }
  userconfig.ACCENTS = { "blue", "purple", "green", "orange" }

  function userconfig.path(key)
    return PREFIX .. tostring(key) .. ".config"
  end

  function userconfig.defaults()
    local values = {}
    for name, default in pairs(userconfig.DEFAULTS) do
      if type(default) == "table" then
        local copy = {}
        for index, item in ipairs(default) do copy[index] = item end
        values[name] = copy
      else
        values[name] = default
      end
    end
    return values
  end

  -- Keep only values the desktop understands; anything else uses the default.
  function userconfig.sanitise(values)
    local clean = userconfig.defaults()
    if type(values) ~= "table" then return clean end

    if type(values.shortcuts) == "table" then
      clean.shortcuts = {}
      for _, key in ipairs(values.shortcuts) do
        if type(key) == "string" and key ~= "" and #key <= 32 and not util.contains(clean.shortcuts, key) then
          clean.shortcuts[#clean.shortcuts + 1] = key
        end
      end
    end
    if type(values.clock24) == "boolean" then clean.clock24 = values.clock24 end
    if BACKGROUNDS[values.background] then clean.background = values.background end
    if type(values.header) == "boolean" then clean.header = values.header end
    if ACCENTS[values.accent] then clean.accent = values.accent end
    if type(values.wallpaper) == "string" and #values.wallpaper <= 200
      and values.wallpaper:lower():match("%.paint$")
      and (values.wallpaper:sub(1, 6) == "users/"
        or values.wallpaper:sub(1, 17) == "shared/paintings/") then
      clean.wallpaper = values.wallpaper
    end
    return clean
  end

  -- A saved file always records which account it belongs to. A file with
  -- somebody else's name on it is never loaded: the account starts from the
  -- defaults instead of inheriting another user's desktop.
  function userconfig.load(disk, key)
    if not disk or not key then return userconfig.defaults() end
    local text = disk:read(userconfig.path(key))
    local stored = text and util.unserialize(text)
    if type(stored) ~= "table" then return userconfig.defaults() end
    if stored.owner ~= nil and stored.owner ~= tostring(key) then
      return userconfig.defaults()
    end
    return userconfig.sanitise(stored)
  end

  function userconfig.save(disk, key, values)
    if not disk or not key then return nil, "there is no storage pool" end
    local clean = userconfig.sanitise(values)
    clean.owner = tostring(key)
    return disk:write(userconfig.path(key), util.serialize(clean))
  end

  -- Called when somebody signs in: make sure this account owns a settings
  -- file of its own, creating or claiming it as needed.
  function userconfig.ensure(disk, key)
    if not disk or not key then return nil, "there is no storage pool" end
    local text = disk:read(userconfig.path(key))
    local stored = text and util.unserialize(text)
    if type(stored) == "table" then
      if stored.owner == tostring(key) then return true end
      if stored.owner == nil then
        -- An older file with no owner is this account's own; claim it.
        return userconfig.save(disk, key, stored)
      end
    end
    return userconfig.save(disk, key, userconfig.defaults())
  end

  function userconfig.hasShortcut(values, key)
    return util.contains(values.shortcuts, key)
  end

  function userconfig.addShortcut(values, key)
    if not key or key == "" or userconfig.hasShortcut(values, key) then return false end
    values.shortcuts[#values.shortcuts + 1] = key
    return true
  end

  -- Swap a shortcut with its neighbour; the desktop draws them in this order.
  function userconfig.moveShortcut(values, index, step)
    local list = values.shortcuts
    local target = index + step
    if index < 1 or index > #list or target < 1 or target > #list then return false end
    list[index], list[target] = list[target], list[index]
    return true
  end

  function userconfig.removeShortcut(values, key)
    for index, item in ipairs(values.shortcuts) do
      if item == key then
        table.remove(values.shortcuts, index)
        return true
      end
    end
    return false
  end

  return userconfig
end
