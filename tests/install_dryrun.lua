-- Dry run the generated installer against the mock CC filesystem and compare
-- every written file with the source on disk.
local mock = dofile("tests/mock.lua")
mock.install()
local realPrint = print
local installLog = {}
_G.print = function(...)
  local parts = {}
  for index = 1, select("#", ...) do parts[#parts + 1] = tostring((select(index, ...))) end
  installLog[#installLog + 1] = table.concat(parts, " ")
end
dofile("slate-install.lua")
_G.print = realPrint

local function slurp(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local data = handle:read("*a")
  handle:close()
  return data
end

local checked, bad = 0, 0
for _, path in ipairs(mock.paths()) do
  local source = path:sub(2)
  local expected = slurp(source)
  if expected == nil then
    print("MISSING SOURCE " .. source)
    bad = bad + 1
  elseif mock.read(path) ~= expected then
    print("MISMATCH " .. path)
    bad = bad + 1
  end
  checked = checked + 1
end
for _, line in ipairs(installLog) do print("installer: " .. line) end
print(checked .. " files written, " .. bad .. " mismatched")
if bad > 0 or checked < 17 then os.exit(1) end
