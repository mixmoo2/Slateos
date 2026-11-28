-- slate/apps/monitor.lua : draw the storage board on an attached monitor.
-- The board adapts to whatever monitor it is given: every line is wrapped to
-- the monitor width, the drive list switches to a compact layout on narrow
-- screens, and nothing is drawn below the last row.
local M = {
  name = "Monitor board",
  description = "status screen on the monitor",
  guiWidth = 44,
  guiHeight = 9,
}

local SCALES = { 0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, 4, 5 }

-- Build the board as a list of { text, colour } lines. Kept separate from the
-- drawing so it can be checked at any width outside Minecraft.
function M.board(ctx, width)
  local util, pool = ctx.util, ctx.pool
  width = math.max(8, tonumber(width) or 30)
  local narrow = width < 36
  local items = {}
  local function add(text, colour)
    items[#items + 1] = { text = tostring(text), colour = colour or colors.white }
  end

  local instance = select(1, pool.open(ctx.config.poolName))
  if instance then
    instance:refresh()
    local usage = instance:usage()
    add("pool " .. tostring(instance.name))
    add(string.format("%d/%d members online", usage.online, usage.members),
      usage.online < usage.members and colors.red or colors.lightGray)
    add(string.format("%d files, %d chunks", usage.files, usage.chunks), colors.lightGray)
    add(string.format("%s free, %s usable", util.formatBytes(usage.free), util.formatBytes(usage.usable)),
      colors.lightGray)
    add("")

    for _, member in ipairs(instance:status()) do
      local state = member.online and "online" or "OFFLINE"
      local colour = member.online and colors.lime or colors.red
      if narrow then
        add(string.format("#%d %s %s", member.id, member.name, state), colour)
        add(string.format("   %s free, %d parts", util.formatBytes(member.free), member.chunks), colors.gray)
      else
        add(string.format("#%d %-10s %-7s %8s %d parts", member.id, member.name, state,
          util.formatBytes(member.free), member.chunks), colour)
      end
    end
  else
    add("no pool formatted yet", colors.yellow)
    add("run Disks & RAID to format the drives", colors.lightGray)
  end

  add("")
  local printers = util.findPeripherals("printer")
  local modems = util.findPeripherals("modem")
  add("printer: " .. (#printers > 0 and table.concat(printers, ",") or "none"),
    #printers > 0 and colors.lightGray or colors.gray)
  add("modems: " .. (#modems > 0 and table.concat(modems, ",") or "none"), colors.lightGray)
  add("time: " .. os.date("%H:%M"), colors.gray)
  return items
end

-- Draw a list of board lines on a monitor, wrapping to its current size.
local function render(monitor, items, wrap)
  local width, height = monitor.getSize()
  width, height = tonumber(width) or 1, tonumber(height) or 1
  monitor.setBackgroundColor(colors.black)
  monitor.clear()

  local title = " SLATE storage "
  monitor.setCursorPos(1, 1)
  monitor.setBackgroundColor(colors.blue)
  monitor.setTextColor(colors.white)
  monitor.write(title .. string.rep(" ", math.max(0, width - #title)))

  local row = 2
  for _, item in ipairs(items) do
    for _, piece in ipairs(wrap(item.text, width)) do
      if row > height then return end
      monitor.setCursorPos(1, row)
      monitor.setBackgroundColor(colors.black)
      monitor.setTextColor(item.colour or colors.white)
      monitor.write(piece .. string.rep(" ", math.max(0, width - #piece)))
      row = row + 1
    end
    if row > height then return end
  end
end

function M.run(ctx)
  local ui, util, pool = ctx.ui, ctx.util, ctx.pool

  local monitors = util.findPeripherals("monitor")
  if #monitors == 0 then
    ui.message({ "No monitor found.", "", "Place a monitor next to the computer." })
    return
  end
  local monitor = peripheral.wrap(monitors[1])
  if not monitor then
    ui.message({ "Could not talk to the monitor " .. monitors[1] .. "." })
    return
  end

  -- Use the biggest text that still leaves room for the board; fall back to
  -- the smallest scale (the most characters) on a tiny monitor.
  local function fitScale()
    local best
    for _, scale in ipairs(SCALES) do
      if pcall(monitor.setTextScale, scale) then
        local width, height = monitor.getSize()
        width, height = tonumber(width) or 0, tonumber(height) or 0
        if width >= 34 and height >= 8 then best = scale end
      end
    end
    pcall(monitor.setTextScale, best or 0.5)
  end

  local paint = dofile((ctx.root or "/slate") .. "/lib/paint.lua")
  local art, artIndex, paintings = false, 1, {}

  -- Every painting in the pool, plus any saved on the computer itself.
  local function refreshPaintings()
    paintings = {}
    local instance = select(1, pool.open(ctx.config.poolName))
    local function add(label, body)
      local canvas = body and paint.parse(body)
      if canvas then paintings[#paintings + 1] = { label = label, canvas = canvas } end
    end
    if instance then
      for _, entry in ipairs(instance:list()) do
        if entry.path:lower():match("%.paint$") then
          add(entry.path, instance:read(entry.path))
        end
      end
    end
    local names = fs.list("/") or {}
    table.sort(names)
    for _, name in ipairs(names) do
      if name:lower():match("%.paint$") and not fs.isDir("/" .. name) then
        local handle = fs.open("/" .. name, "r")
        if handle then
          local body = handle.readAll()
          handle.close()
          add(name, body)
        end
      end
    end
  end

  -- Art mode: show a shared painting full-screen, cycling through them.
  local function drawArt()
    local item = paintings[artIndex]
    if not item then
      render(monitor, { { text = "no paintings yet", colour = colors.yellow } }, ui.wrap)
      return
    end
    local width, height = monitor.getSize()
    width, height = math.max(1, tonumber(width) or 1), math.max(1, tonumber(height) or 1)
    local canvas = item.canvas
    local scale = math.min(width / canvas.width, height / canvas.height)
    if scale > 1 then scale = 1 end
    local shownWidth = math.max(1, math.floor(canvas.width * scale))
    local shownHeight = math.max(1, math.floor(canvas.height * scale))
    local left = math.floor((width - shownWidth) / 2) + 1
    local top = math.floor((height - shownHeight) / 2) + 1
    monitor.setBackgroundColor(colors.black)
    monitor.clear()
    for row = 1, shownHeight do
      local sourceY = math.min(canvas.height, math.floor((row - 1) / scale) + 1)
      for column = 1, shownWidth do
        local sourceX = math.min(canvas.width, math.floor((column - 1) / scale) + 1)
        local char, colour = paint.get(canvas, sourceX, sourceY)
        monitor.setCursorPos(left + column - 1, top + row - 1)
        monitor.setTextColor(colour or colors.white)
        monitor.setBackgroundColor(colors.black)
        monitor.write(char or " ")
      end
    end
  end

  local function draw()
    if art then
      drawArt()
    else
      render(monitor, M.board(ctx, select(1, monitor.getSize())), ui.wrap)
    end
  end

  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  print("Drawing on " .. monitors[1] .. ".")
  print("A shows the paintings (art mode), N skips one.")
  print("Press Q or Esc here (or click) to stop.")

  fitScale()
  refreshPaintings()
  draw()
  local timer = os.startTimer(2)
  while true do
    local event, value = os.pullEvent()
    if event == "terminate" then break end
    if event == "timer" and value == timer then
      if art and #paintings > 0 then
        artIndex = (artIndex % #paintings) + 1
      end
      draw()
      timer = os.startTimer(art and 6 or 2)
    elseif event == "key" then
      if value == ui.keys.q or value == ui.keys.escape then
        break
      elseif value == ui.keys.a then
        art = not art
        if art then
          refreshPaintings()
          artIndex = 1
        end
        draw()
      elseif art and value == ui.keys.n then
        refreshPaintings()
        if #paintings > 0 then artIndex = (artIndex % #paintings) + 1 end
        draw()
      end
    elseif event == "mouse_click" then
      break
    elseif event == "peripheral" or event == "peripheral_detach" or event == "monitor_resize" then
      fitScale()
      draw()
    end
  end
  pcall(monitor.setTextColor, colors.white)
  pcall(monitor.setBackgroundColor, colors.black)
end

return M
