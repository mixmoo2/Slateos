-- slate/lib/bases.lua : number bases and Minecraft stack arithmetic.
--
-- The calculator shows the same number in base 10, 16, 2 or 64. Base 64 is
-- the one players use for stacks (64 items per stack), and the digits run
-- 0-9 A-Z a-z + / so every digit is one character on screen.
local bases = {}

bases.DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"

-- A number as text in `base` (2..64), integers only, with a leading minus.
function bases.encode(value, base)
  local number = math.floor(tonumber(value) or 0)
  base = math.floor(tonumber(base) or 10)
  if base < 2 then base = 2 end
  if base > 64 then base = 64 end

  local negative = number < 0
  if negative then number = -number end

  local digits = {}
  repeat
    local remainder = number % base
    digits[#digits + 1] = bases.DIGITS:sub(remainder + 1, remainder + 1)
    number = math.floor(number / base)
  until number == 0

  local out = {}
  for index = #digits, 1, -1 do out[#out + 1] = digits[index] end
  return (negative and "-" or "") .. table.concat(out)
end

-- The number a piece of text means in `base`, or nil if a digit is wrong.
-- Hex accepts lower case as well, and a leading minus is allowed.
function bases.decode(text, base)
  base = math.floor(tonumber(base) or 10)
  if base < 2 or base > 64 then return nil end

  local clean = tostring(text or ""):gsub("%s+", "")
  local negative = false
  if clean:sub(1, 1) == "-" then
    negative = true
    clean = clean:sub(2)
  end
  if clean == "" then return nil end

  local value = 0
  for index = 1, #clean do
    local char = clean:sub(index, index)
    -- Hex is case blind, so both "ff" and "FF" mean 255. Base 64 uses both
    -- cases as different digits, so it stays exact.
    if base <= 16 then char = char:upper() end
    local digit = bases.DIGITS:find(char, 1, true)
    if not digit then return nil end
    digit = digit - 1
    if digit >= base then return nil end
    value = value * base + digit
  end
  return negative and -value or value
end

-- Items into stacks and shulker boxes. A stack is 64 items, a shulker box
-- holds 27 stacks and a double chest 54, which is what building maths needs.
function bases.stacks(value)
  local items = math.floor(math.abs(tonumber(value) or 0))
  local stacks = math.floor(items / 64)
  local leftover = items % 64
  local boxes = math.floor(stacks / 27)
  local loose = stacks % 27
  local chests = math.floor(stacks / 54)
  local chestLoose = stacks % 54
  return {
    items = items,
    stacks = stacks,
    leftover = leftover,
    boxes = boxes,
    boxStacks = loose,
    chests = chests,
    chestStacks = chestLoose,
  }
end

-- How many items a redstone signal of 0..15 carries over 255 (a comparator
-- reading a container), and back again.
function bases.signal(items)
  local value = math.floor(tonumber(items) or 0)
  if value < 0 then value = 0 end
  if value > 255 then value = 255 end
  return math.floor(value * 15 / 255 + 0.5)
end

function bases.fromSignal(strength)
  local value = math.floor(tonumber(strength) or 0)
  if value < 0 then value = 0 end
  if value > 15 then value = 15 end
  return math.ceil(value * 255 / 15)
end

return bases
