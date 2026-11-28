-- slate/lib/util.lua : small helpers shared by the Slate OS programs.
local util = {}

function util.trim(value)
  return (tostring(value or ""):gsub("^%s*(.-)%s*$", "%1"))
end

function util.contains(list, wanted)
  for _, value in ipairs(list or {}) do
    if value == wanted then return true end
  end
  return false
end

function util.formatBytes(bytes)
  bytes = tonumber(bytes) or 0
  local units = { "B", "KiB", "MiB", "GiB" }
  local unit = 1
  while bytes >= 1024 and unit < #units do
    bytes = bytes / 1024
    unit = unit + 1
  end
  if unit == 1 then return string.format("%d B", bytes) end
  return string.format("%.1f %s", bytes, units[unit])
end

-- A small, deterministic serialiser. It only handles plain data tables
-- (strings, numbers, booleans and nested tables), which is all the pool
-- index needs, and it avoids depending on textutils.
local function sortedKeys(tbl)
  local keys = {}
  for key in pairs(tbl) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

-- Quote a string as a Lua literal without relying on string.format's %q.
local function quote(value)
  local escaped = value:gsub('[%z\1-\31\\"]', function(char)
    if char == "\\" then return "\\\\" end
    if char == '"' then return '\\"' end
    if char == "\n" then return "\\n" end
    if char == "\r" then return "\\r" end
    if char == "\t" then return "\\t" end
    return string.format("\\%03d", char:byte())
  end)
  return '"' .. escaped .. '"'
end

local function encode(value, out)
  local kind = type(value)
  if kind == "string" then
    out[#out + 1] = quote(value)
  elseif kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      error("cannot store a non-finite number", 0)
    end
    out[#out + 1] = string.format("%.14g", value)
  elseif kind == "boolean" then
    out[#out + 1] = value and "true" or "false"
  elseif kind == "table" then
    out[#out + 1] = "{"
    for _, key in ipairs(sortedKeys(value)) do
      out[#out + 1] = "["
      encode(key, out)
      out[#out + 1] = "]="
      encode(value[key], out)
      out[#out + 1] = ","
    end
    out[#out + 1] = "}"
  else
    error("cannot store a " .. kind, 0)
  end
end

function util.serialize(value)
  local out = {}
  encode(value, out)
  return table.concat(out)
end

function util.unserialize(text)
  if type(text) ~= "string" then return nil end
  local body = util.trim(text)
  if body:sub(1, 1) ~= "{" or body:sub(-1) ~= "}" then return nil end
  local loader = loadstring or load
  local chunk, err = loader("return " .. body)
  if not chunk then return nil, err end
  local ok, value = pcall(chunk)
  if not ok or type(value) ~= "table" then return nil, value end
  return value
end

-- Two independent 32-bit style hashes in one string, used to spot a chunk
-- that was damaged on disk.
function util.checksum(text)
  local h1, h2 = 5381, 52711
  for index = 1, #text do
    local byte = text:byte(index)
    h1 = (h1 * 33 + byte) % 4294967296
    h2 = (h2 * 31 + byte) % 4294967296
  end
  return string.format("%08x%08x", h1, h2)
end

function util.findPeripherals(kind)
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    local kinds = peripheral.getType(name)
    if type(kinds) == "table" then
      for _, entry in ipairs(kinds) do
        if entry == kind then
          found[#found + 1] = name
          break
        end
      end
    elseif kinds == kind then
      found[#found + 1] = name
    end
  end
  return found
end

return util
