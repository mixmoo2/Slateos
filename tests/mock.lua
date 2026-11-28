-- tests/mock.lua : just enough of the ComputerCraft API to exercise the Slate OS
-- logic outside Minecraft. Not used by the in-game programs.

local mock = {}

local files = {}
local dirs = { ["/"] = true }
local mounts = {}
local peripherals = { names = {}, types = {}, state = {} }

local function normalise(path)
  if path == nil then return nil end
  local parts = {}
  for piece in tostring(path):gsub("\\", "/"):gmatch("[^/]+") do
    if piece == ".." then
      if #parts > 0 then table.remove(parts) end
    elseif piece ~= "." then
      parts[#parts + 1] = piece
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function parent(path)
  if path == "/" then return nil end
  local up = path:match("^(.*)/[^/]*$")
  if up == nil or up == "" then return "/" end
  return up
end

local fs = {}

function fs.combine(a, b)
  if a == nil then return normalise(b) end
  if b == nil or b == "" then return normalise(a) end
  return normalise(a .. "/" .. b)
end

function fs.exists(path)
  local p = normalise(path)
  return files[p] ~= nil or dirs[p] == true
end

function fs.isDir(path)
  return dirs[normalise(path)] == true
end

function fs.makeDir(path)
  local p = normalise(path)
  if files[p] ~= nil or dirs[p] then error("File exists", 0) end
  local up = parent(p)
  if not up or not dirs[up] then error("No such directory: " .. tostring(up), 0) end
  dirs[p] = true
end

function fs.delete(path)
  local p = normalise(path)
  if files[p] ~= nil then
    files[p] = nil
    return true
  end
  if dirs[p] then
    for child in pairs(files) do
      if parent(child) == p then error("Directory not empty", 0) end
    end
    for child in pairs(dirs) do
      if child ~= p and parent(child) == p then error("Directory not empty", 0) end
    end
    dirs[p] = nil
    return true
  end
  return false
end

function fs.open(path, mode)
  local p = normalise(path)
  mode = mode or "r"

  if mode == "r" or mode == "rb" then
    local data = files[p]
    if data == nil then return nil end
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
    local up = parent(p)
    if up and not dirs[up] then return nil end
    if mode == "a" or mode == "ab" then
      if files[p] == nil then files[p] = "" end
    else
      files[p] = ""
    end
    local collected = {}
    return {
      -- Matches the in-game behaviour: write() may return nothing at all.
      write = function(text)
        collected[#collected + 1] = tostring(text)
      end,
      writeLine = function(text) collected[#collected + 1] = tostring(text) .. "\n" end,
      flush = function() end,
      close = function() files[p] = files[p] .. table.concat(collected) end,
    }
  end

  return nil
end

function fs.list(path)
  local p = normalise(path)
  if not dirs[p] then return nil end
  local out = {}
  for child in pairs(files) do
    if parent(child) == p then out[#out + 1] = child:match("[^/]+$") end
  end
  for child in pairs(dirs) do
    if child ~= p and parent(child) == p then out[#out + 1] = child:match("[^/]+$") end
  end
  table.sort(out)
  return out
end

function fs.getSize(path)
  local data = files[normalise(path)]
  return data and #data or 0
end

local function mountFor(path)
  local p = normalise(path)
  local best, capacity
  for mount, size in pairs(mounts) do
    if p == mount or p:sub(1, #mount + 1) == mount .. "/" then
      if not best or #mount > #best then
        best, capacity = mount, size
      end
    end
  end
  return best, capacity
end

function fs.getCapacity(path)
  local _, capacity = mountFor(path)
  return capacity or 0
end

function fs.getFreeSpace(path)
  local mount, capacity = mountFor(path)
  if not mount then return 0 end
  local used = 0
  for file, data in pairs(files) do
    if file:sub(1, #mount + 1) == mount .. "/" then used = used + #data end
  end
  return math.max(0, capacity - used)
end

local peripheral = {}

function peripheral.getNames()
  local out = {}
  for index, name in ipairs(peripherals.names) do out[index] = name end
  return out
end

function peripheral.getType(name)
  return peripherals.types[name]
end

function peripheral.wrap(name)
  local record = peripherals.state[name]
  if not record then return nil end
  if record.methods then return record.methods end
  return {
    getMountPath = function()
      if record.inserted then return record.path end
      return nil
    end,
    isDiskPresent = function() return record.inserted end,
    hasData = function() return record.inserted end,
    getDiskLabel = function() return record.label end,
    setDiskLabel = function(label) record.label = label end,
    ejectDisk = function() record.inserted = false end,
  }
end

function peripheral.find(kind)
  for _, name in ipairs(peripherals.names) do
    if peripherals.types[name] == kind then return name end
  end
  return nil
end

-- ------------------------------------------------------------- test hooks

function mock.addPeripheral(name, kind, methods)
  peripherals.names[#peripherals.names + 1] = name
  peripherals.types[name] = kind
  peripherals.state[name] = { inserted = true, methods = methods or {} }
end

function mock.addDrive(name, path, capacity)
  path = normalise(path)
  dirs[path] = true
  mounts[path] = capacity or 1000000
  peripherals.names[#peripherals.names + 1] = name
  peripherals.types[name] = "drive"
  peripherals.state[name] = { inserted = true, path = path }
  return peripherals.state[name]
end

function mock.eject(name)
  local record = assert(peripherals.state[name], "no such drive: " .. tostring(name))
  record.inserted = false
end

function mock.insert(name)
  local record = assert(peripherals.state[name], "no such drive: " .. tostring(name))
  record.inserted = true
end

function mock.read(path)
  return files[normalise(path)]
end

function mock.write(path, data)
  files[normalise(path)] = data
end

function mock.paths()
  local out = {}
  for path in pairs(files) do out[#out + 1] = path end
  table.sort(out)
  return out
end

function mock.reset()
  files = {}
  dirs = { ["/"] = true }
  mounts = {}
  peripherals = { names = {}, types = {}, state = {} }
end

function mock.install()
  _G.fs = fs
  _G.peripheral = peripheral
  _G.colors = _G.colors or {
    white = 1, orange = 2, magenta = 4, lightBlue = 8, yellow = 16, lime = 32,
    pink = 64, gray = 128, lightGray = 256, cyan = 512, purple = 1024, blue = 2048,
    brown = 4096, green = 8192, red = 16384, black = 32768,
  }
  _G.keys = _G.keys or {
    escape = 1, backspace = 14, enter = 28, up = 256, down = 264,
    pageUp = 280, pageDown = 281, q = 16, w = 17, s = 31, a = 30, b = 48,
    f = 33, l = 38, v = 47, y = 21, n = 49, slash = 53,
  }
  if not os.epoch then
    os.epoch = function() return math.floor(os.time() * 1000) end
  end
  return mock
end

return mock
