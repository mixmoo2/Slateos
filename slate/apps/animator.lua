-- slate/apps/animator.lua : play and build animations out of Paint pictures.
--
-- An animation is a list of ordinary .paint frames stored in one .paintanim
-- file. The Animator makes films out of paintings, plays them on the computer
-- or on a monitor, and shares them the same way Paint shares pictures.
local M = {
  name = "Animator",
  description = "play and build painting animations",
  guiWidth = 50,
  guiHeight = 16,
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local root = ctx.root or "/slate"
  local paint = dofile(root .. "/lib/paint.lua")
  local paintanim = dofile(root .. "/lib/paintanim.lua")(paint)
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)

  local key = ctx.account and ctx.account.key or "guest"
  local folder = "/raid/users/" .. tostring(key) .. "/animations"
  local shared = "/raid/shared/animations"
  local paintingFolders = {
    { path = "/raid/users/" .. tostring(key) .. "/paintings", source = "yours" },
    { path = "/raid/shared/paintings", source = "shared" },
  }

  local animation = nil
  local path = nil

  local function resolve(value, base, suffix)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = base .. "/" .. value end
    if value:sub(-#suffix):lower() ~= suffix then value = value .. suffix end
    return value
  end

  local function writeFile(target, body)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write:", target, "", tostring(err or "") })
      return false
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The file was not written:", why })
      return false
    end
    return true
  end

  local function readAll(target)
    local handle = vfs.open(target, "r")
    if not handle then return nil end
    local body = handle.readAll()
    handle.close()
    return body
  end

  local function listPaintings()
    local labels, paths = {}, {}
    for _, entry in ipairs(paintingFolders) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.paint$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function choosePainting()
    local labels, paths = listPaintings()
    if #labels == 0 then
      ui.message({ "No paintings yet.", "", "Draw one in Paint, then come back." })
      return nil
    end
    local pick = ui.menu("Pick a frame", labels)
    if not pick then return nil end
    local body = readAll(paths[pick])
    local canvas, err = paint.parse(body or "")
    if not canvas then
      ui.message({ "That painting is damaged:", tostring(err or "") })
      return nil
    end
    return canvas, paths[pick]
  end

  local function listAnimations()
    local labels, paths = {}, {}
    for _, entry in ipairs({
      { path = folder, source = "yours" },
      { path = shared, source = "shared" },
    }) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.paintanim$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function save()
    local target = path
    if not target then
      if not vfs.isDir(folder) then vfs.makeDir(folder) end
      local entered = ui.prompt("animation name (" .. folder .. "/film.paintanim): ", "", true)
      if entered == nil then return false end
      entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
      target = entered == "" and (folder .. "/film.paintanim")
        or resolve(entered, folder, ".paintanim")
      if not target then return false end
    end
    local body = paintanim.serialize(animation)
    if not body then
      ui.message({ "This animation has no frames." })
      return false
    end
    if writeFile(target, body) then
      path = target
      return true
    end
    return false
  end

  local function newAnimation()
    local frames = {}
    while true do
      local labels, paths = listPaintings()
      if #labels == 0 then
        ui.message({ "No paintings to use as frames.", "", "Draw some in Paint first." })
        return
      end
      labels[#labels + 1] = "Done (" .. #frames .. " frame(s))"
      local pick = ui.menu("Add frames   " .. #frames .. " chosen", labels)
      if not pick or pick == #labels then break end
      local body = readAll(paths[pick])
      local canvas, err = paint.parse(body or "")
      if not canvas then
        ui.message({ "That painting is damaged:", tostring(err or "") })
      elseif #frames > 0 and (canvas.width ~= frames[1].width
        or canvas.height ~= frames[1].height) then
        ui.message({
          "Every frame must be the same size.",
          "",
          string.format("This one is %dx%d; the animation is %dx%d.",
            canvas.width, canvas.height, frames[1].width, frames[1].height),
        })
      else
        frames[#frames + 1] = canvas
      end
    end
    if #frames == 0 then return end

    local fpsText = ui.prompt("frames per second (1-20): ", "4")
    if fpsText == nil then return end
    animation = paintanim.new(frames, tonumber(fpsText) or 4)
    path = nil
    if save() then
      ui.message({ string.format("Animation saved: %d frames at %d fps.", #frames, animation.fps), "",
        path })
    end
  end

  local function addFrame()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local canvas = choosePainting()
    if not canvas then return end
    local first = animation.frames[1]
    if canvas.width ~= first.width or canvas.height ~= first.height then
      ui.message({ "That painting is the wrong size.", "",
        string.format("Frames are %dx%d.", first.width, first.height) })
      return
    end
    animation.frames[#animation.frames + 1] = canvas
    if save() then
      ui.message({ "Frame added: " .. #animation.frames .. " frames." })
    end
  end

  local function openAnimation()
    local labels, paths = listAnimations()
    if #labels == 0 then
      ui.message({ "No animations yet.", "", "Make one from paintings first." })
      return
    end
    local pick = ui.menu("Open an animation", labels)
    if not pick then return end
    local body = readAll(paths[pick])
    local loaded, err = paintanim.parse(body or "")
    if not loaded then
      ui.message({ "That animation is damaged:", tostring(err or "") })
      return
    end
    animation = loaded
    path = paths[pick]
    ui.message({ string.format("%s: %d frames, %dx%d, %d fps.", vfs.getName(path),
      #animation.frames, animation.frames[1].width, animation.frames[1].height,
      animation.fps) })
  end

  local function setSpeed()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local entered = ui.prompt("frames per second (1-20): ", tostring(animation.fps))
    if entered == nil then return end
    animation.fps = math.max(1, math.min(20, math.floor(tonumber(entered) or animation.fps)))
    if save() then ui.message({ "Speed: " .. animation.fps .. " fps." }) end
  end

  local function share()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local name = path and vfs.getName(path) or "film.paintanim"
    local entered = ui.prompt("share as (" .. shared .. "/" .. name .. "): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target = entered == "" and (shared .. "/" .. name)
      or resolve(entered, shared, ".paintanim")
    if not target then return end
    if not vfs.isDir(shared) then vfs.makeDir(shared) end
    local body = paintanim.serialize(animation)
    if body and writeFile(target, body) then
      ui.message({ "Shared on this server:", target, "",
        "Open it from Animator on any computer." })
    end
  end

  -- Draw a frame into a terminal or monitor, centred, scaled to fit when it
  -- is bigger than the screen.
  local function render(target, canvas, maxWidth, maxHeight, x, y, upscale)
    local scale = math.min(maxWidth / canvas.width, maxHeight / canvas.height)
    if not upscale and scale > 1 then scale = 1 end
    local width = math.max(1, math.floor(canvas.width * scale))
    local height = math.max(1, math.floor(canvas.height * scale))
    local left = x + math.floor((maxWidth - width) / 2)
    local top = y + math.floor((maxHeight - height) / 2)
    for row = 1, height do
      local sourceY = math.min(canvas.height, math.floor((row - 1) / scale) + 1)
      for column = 1, width do
        local sourceX = math.min(canvas.width, math.floor((column - 1) / scale) + 1)
        local char, colour = paint.get(canvas, sourceX, sourceY)
        target.setCursorPos(left + column - 1, top + row - 1)
        target.setTextColor(colour or colors.white)
        target.setBackgroundColor(colors.black)
        target.write(char or " ")
      end
    end
  end

  local function playHere()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local frame = 1
    local interval = 1 / animation.fps
    local timer = os.startTimer(interval)
    while true do
      local width, height = term.getSize()
      term.setBackgroundColor(colors.black)
      term.clear()
      render(term, animation.frames[frame], width, height - 1, 1, 1, false)
      ui.footer(string.format("frame %d/%d   %d fps   q stops", frame,
        #animation.frames, animation.fps))
      local event, a = os.pullEvent()
      if event == "terminate" then return end
      if event == "timer" and a == timer then
        frame = (frame % #animation.frames) + 1
        timer = os.startTimer(interval)
      elseif event == "key" then
        if a == ui.keys.q or a == ui.keys.escape or a == ui.keys.space then return end
        if a == ui.keys.left then
          frame = ((frame - 2) % #animation.frames) + 1
          timer = os.startTimer(interval)
        elseif a == ui.keys.right then
          frame = (frame % #animation.frames) + 1
          timer = os.startTimer(interval)
        end
      elseif event == "mouse_click" then
        return
      end
    end
  end

  local function playOnMonitor()
    if not animation then
      ui.message({ "Open or create an animation first." })
      return
    end
    local names = util.findPeripherals("monitor")
    if #names == 0 then
      ui.message({ "No monitor attached.", "", "Place a monitor next to the computer." })
      return
    end
    local monitor = peripheral.wrap(names[1])
    if not monitor then
      ui.message({ "The monitor could not be reached." })
      return
    end
    ui.message({ "Playing on " .. names[1] .. ".", "", "Press any key or click here to stop." })

    local frame = 1
    local timer = os.startTimer(1 / animation.fps)
    while true do
      local width, height = monitor.getSize()
      width, height = tonumber(width) or 1, tonumber(height) or 1
      monitor.setBackgroundColor(colors.black)
      monitor.clear()
      render(monitor, animation.frames[frame], width, height, 1, 1, true)
      local event, a = os.pullEvent()
      if event == "terminate" then return end
      if event == "timer" and a == timer then
        frame = (frame % #animation.frames) + 1
        timer = os.startTimer(1 / animation.fps)
      elseif event == "key" or event == "mouse_click" or event == "peripheral_detach" then
        return
      end
    end
  end

  while true do
    local name = path and vfs.getName(path) or "no animation open"
    local footer = animation
      and string.format("%d frames   %dx%d   %d fps   q back",
        #animation.frames, animation.frames[1].width, animation.frames[1].height, animation.fps)
      or "build one from paintings   q back"
    local choice = ui.menu("Animator   " .. name, {
      "Play here",
      "Play on a monitor",
      "New animation from paintings",
      "Add a painting as a frame",
      "Open an animation",
      string.format("Speed: %d fps", animation and animation.fps or 4),
      "Share a copy",
      "Back",
    }, footer)
    if not choice or choice == 8 then return end
    if choice == 1 then playHere()
    elseif choice == 2 then playOnMonitor()
    elseif choice == 3 then newAnimation()
    elseif choice == 4 then addFrame()
    elseif choice == 5 then openAnimation()
    elseif choice == 6 then setSpeed()
    elseif choice == 7 then share()
    end
  end
end

return M
