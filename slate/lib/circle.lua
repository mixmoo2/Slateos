-- slate/lib/circle.lua : block circles for builders.
--
-- A circle drawn in blocks has to be made of whole blocks, so the outline is
-- worked out from the middle of each block. Odd diameters have one centre
-- block; even diameters have a two-by-two centre instead.
local circle = {}

-- Rows of "#" (outline), "." (filled inside) and " " (outside), plus counts.
-- `diameter` is in blocks, and the plot is diameter x diameter.
function circle.plot(diameter)
  local size = math.floor(tonumber(diameter) or 1)
  if size < 1 then size = 1 end
  if size > 64 then size = 64 end

  local radius = size / 2
  local inside = {}
  for y = 1, size do
    inside[y] = {}
    for x = 1, size do
      local dx = (x - 0.5) - radius
      local dy = (y - 0.5) - radius
      inside[y][x] = (dx * dx + dy * dy) <= (radius * radius)
    end
  end

  local function isInside(x, y)
    if x < 1 or y < 1 or x > size or y > size then return false end
    return inside[y][x]
  end

  local rows, edge, filled = {}, 0, 0
  for y = 1, size do
    local row = {}
    for x = 1, size do
      if inside[y][x] then
        filled = filled + 1
        local border = not (isInside(x - 1, y) and isInside(x + 1, y)
          and isInside(x, y - 1) and isInside(x, y + 1))
        if border then
          edge = edge + 1
          row[#row + 1] = "#"
        else
          row[#row + 1] = "."
        end
      else
        row[#row + 1] = " "
      end
    end
    rows[#rows + 1] = table.concat(row)
  end

  return rows, {
    diameter = size,
    radius = radius,
    edge = edge,
    filled = filled,
    centre = (size % 2 == 1) and "one centre block" or "a 2x2 centre",
  }
end

-- A short building note for the size, since a circle is only as round as the
-- number of blocks allows.
function circle.note(diameter)
  local size = math.max(1, math.floor(tonumber(diameter) or 1))
  if size % 2 == 0 then
    return string.format("even %d: lay out the 2x2 centre first, then work outwards", size)
  end
  return string.format("odd %d: one centre block, then rings of %d blocks or so",
    size, math.max(1, math.floor(size * math.pi / 4)))
end

return circle
