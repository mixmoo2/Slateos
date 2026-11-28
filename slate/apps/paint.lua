-- slate/apps/paint.lua : draw character pictures and print them.
--
-- A painting is 25x21 characters, one printer page, kept as a plain text
-- .paint file. Draw with the keyboard or the mouse, then print it from here or
-- from the Printer app. Paper is black ink only: "Print as drawn" puts the
-- characters on the page, "Print colours as shades" turns each colour into a
-- shade from light to dark.
--
-- Paintings are saved in /raid/users/<you>/paintings, or anywhere a /raid path
-- points. The file is readable in the Editor, so a picture can be copied or
-- backed up like any other document.
local M = {
  name = "Paint",
  description = "draw pictures and print them",
  guiWidth = 38,
  guiHeight = 19,
}

local TOOLS = { "pen", "line", "rect", "rectfill", "fill", "text", "erase", "select" }
local TOOL_NAMES = { "Pen", "Line", "Rectangle", "Filled rectangle", "Fill", "Text", "Erase",
  "Select" }
local TOOL_LABELS = {
  pen = "pen", line = "line", rect = "rectangle", rectfill = "filled rectangle",
  fill = "fill", text = "text", erase = "erase", select = "select",
}

-- Two rows of buttons under the canvas, so every action is on screen and
-- clickable even when the window is too narrow for one footer line.
local ACTIONS = {
  {
    { label = "TOOL", action = "tool" }, { label = "INK", action = "ink" },
    { label = "BRUSH", action = "brush" }, { label = "FILL", action = "fill" },
    { label = "TEXT", action = "text" },
  },
  {
    { label = "UNDO", action = "undo" }, { label = "SAVE", action = "save" },
    { label = "OPEN", action = "open" }, { label = "SHARE", action = "share" },
    { label = "PRINT", action = "print" },
  },
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local root = ctx.root or "/slate"
  local paint = dofile(root .. "/lib/paint.lua")
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)

  local key = ctx.account and ctx.account.key or "guest"
  local folder = "/raid/users/" .. tostring(key) .. "/paintings"
  local shared = "/raid/shared/paintings"

  local canvas = paint.new()
  local path = nil
  local modified = false
  local tool = "pen"
  local brushIndex = 8                 -- "#"
  local colourIndex = 1                -- white
  local cursorX, cursorY = 1, 1
  local viewX, viewY = 1, 1
  local anchor = nil
  local undo = {}
  local running = true
  local selection = nil
  local clipboard = nil
  local grid = false
  local mirror = false
  local patternKey = "solid"
  local monitorName = nil
  local paletteRects, brushRects, buttonRects = {}, {}, {}

  local function ink()
    return paint.palette[colourIndex].value
  end

  local function brush()
    return paint.brushes[brushIndex]
  end

  -- A plain name belongs in the folder it was typed for: "gg" is
  -- /raid/users/<you>/paintings/gg.paint, not /gg.paint on the computer.
  -- A path that starts with / is used exactly as typed.
  local function resolve(value, base, suffix)
    suffix = suffix or ".paint"
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = base .. "/" .. value end
    if value:sub(-#suffix):lower() ~= suffix then value = value .. suffix end
    return value
  end

  local function fileName()
    return path and vfs.getName(path) or "untitled"
  end

  local function pushUndo()
    undo[#undo + 1] = paint.serialize(canvas)
    if #undo > 20 then table.remove(undo, 1) end
  end

  local function clampCursor()
    cursorX = math.max(1, math.min(canvas.width, cursorX))
    cursorY = math.max(1, math.min(canvas.height, cursorY))
  end

  local function typeText()
    local text = ui.prompt("text: ")
    if text == nil or text == "" then return end
    pushUndo()
    local x, y = cursorX, cursorY
    for index = 1, #text do
      local char = text:sub(index, index)
      paint.set(canvas, x, y, char, ink())
      x = x + 1
      if x > canvas.width then
        x, y = 1, y + 1
        if y > canvas.height then break end
      end
    end
    modified = true
  end

  -- Turn the current selection into corner numbers, or nil when there is none.
  local function selectionBounds()
    if not selection then return nil end
    local x1 = math.min(selection.x1, selection.x2)
    local y1 = math.min(selection.y1, selection.y2)
    local x2 = math.max(selection.x1, selection.x2)
    local y2 = math.max(selection.y1, selection.y2)
    if x1 > canvas.width or y1 > canvas.height then return nil end
    return x1, y1, math.min(x2, canvas.width), math.min(y2, canvas.height)
  end

  local function applyTool()
    if tool == "select" then
      if not anchor then
        anchor = { x = cursorX, y = cursorY }
      else
        selection = {
          x1 = anchor.x, y1 = anchor.y, x2 = cursorX, y2 = cursorY,
        }
        anchor = nil
      end
      return
    end

    if tool == "pen" or tool == "erase" then
      pushUndo()
      local char = tool == "erase" and " " or brush()
      paint.set(canvas, cursorX, cursorY, char, ink())
      if mirror then
        paint.set(canvas, canvas.width - cursorX + 1, cursorY, char, ink())
      end
      modified = true
    elseif tool == "fill" then
      pushUndo()
      if patternKey == "solid" then
        paint.fill(canvas, cursorX, cursorY, brush(), ink())
      else
        paint.fillPattern(canvas, cursorX, cursorY, patternKey, ink(), brush())
      end
      modified = true
    elseif tool == "text" then
      typeText()
    elseif tool == "line" or tool == "rect" or tool == "rectfill" then
      if not anchor then
        anchor = { x = cursorX, y = cursorY }
      else
        pushUndo()
        local function shape(x1, y1, x2, y2)
          if tool == "line" then
            paint.line(canvas, x1, y1, x2, y2, brush(), ink())
          elseif tool == "rectfill" then
            if patternKey == "solid" then
              paint.box(canvas, x1, y1, x2, y2, brush(), ink())
            else
              paint.boxPattern(canvas, x1, y1, x2, y2, patternKey, ink(), brush())
            end
          else
            paint.rect(canvas, x1, y1, x2, y2, brush(), ink())
          end
        end
        shape(anchor.x, anchor.y, cursorX, cursorY)
        if mirror then
          shape(canvas.width - anchor.x + 1, anchor.y,
            canvas.width - cursorX + 1, cursorY)
        end
        anchor = nil
        modified = true
      end
    end
  end

  local function chooseTool()
    local choice = ui.menu("Tool", TOOL_NAMES)
    if not choice then return end
    tool = TOOLS[choice] or "pen"
    anchor = nil
  end

  local function chooseColour()
    local labels = {}
    for _, entry in ipairs(paint.palette) do labels[#labels + 1] = entry.name end
    local choice = ui.menu("Ink colour (paper prints black ink)", labels)
    if choice then colourIndex = choice end
  end

  local function chooseBrush()
    local choice = ui.menu("Brush", paint.brushNames)
    if choice then brushIndex = choice end
  end

  local function undoLast()
    local snapshot = table.remove(undo)
    if not snapshot then
      ui.message({ "There is nothing to undo." })
      return
    end
    local restored = paint.parse(snapshot)
    if not restored then return end
    canvas = restored
    anchor = nil
    modified = true
    clampCursor()
  end

  local function write(target)
    local body = paint.serialize(canvas)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write this painting:", target, "", tostring(err or "") })
      return false
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The painting was not saved:", target, "", why })
      return false
    end
    if vfs.getSize(target) ~= #body then
      ui.message({ "The painting was not written completely:", target })
      return false
    end
    path = target
    modified = false
    return true
  end

  local function saveAs()
    if not vfs.isDir(folder) then vfs.makeDir(folder) end
    local entered = ui.prompt("save as (" .. folder .. "/painting.paint): ", "", true)
    if entered == nil then return false end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target
    if entered == "" then
      target = folder .. "/painting.paint"
    else
      target = resolve(entered, folder)
      if not target then return false end
    end
    return write(target)
  end

  local function save()
    if path then return write(path) end
    return saveAs()
  end

  local function load(target)
    local handle, err = vfs.open(target, "r")
    if not handle then
      ui.message({ "Could not read that painting:", target, "", tostring(err or "") })
      return false
    end
    local body = handle.readAll()
    handle.close()
    local loaded, parseErr = paint.parse(body)
    if not loaded then
      ui.message({ "That is not a Slate painting:", target, "", tostring(parseErr or "") })
      return false
    end
    canvas = loaded
    path = target
    modified = false
    undo = {}
    anchor = nil
    cursorX, cursorY = 1, 1
    viewX, viewY = 1, 1
    return true
  end

  local function openFile()
    if modified and not ui.confirm("Discard unsaved changes?") then return end

    -- Your own paintings first, then the ones everybody shares.
    local items, targets = {}, {}
    local folders = {
      { path = folder, source = "yours" },
      { path = shared, source = "shared" },
    }
    for _, entry in ipairs(folders) do
      local names = vfs.list(entry.path) or {}
      local files = {}
      for _, name in ipairs(names) do
        if name:lower():match("%.paint$") then files[#files + 1] = name end
      end
      table.sort(files)
      for _, name in ipairs(files) do
        items[#items + 1] = name .. "   (" .. entry.source .. ")"
        targets[#targets + 1] = entry.path .. "/" .. name
      end
    end

    -- Paintings saved before the folder default, or moved to the computer
    -- root on purpose, still open from here.
    local rootNames = vfs.list("/") or {}
    table.sort(rootNames)
    for _, name in ipairs(rootNames) do
      if name:lower():match("%.paint$") and not vfs.isDir("/" .. name) then
        items[#items + 1] = name .. "   (computer)"
        targets[#targets + 1] = "/" .. name
      end
    end

    local target
    if #items > 0 then
      items[#items + 1] = "Type a path..."
      local pick = ui.menu("Open a painting", items)
      if not pick then return end
      target = targets[pick]
    end

    if not target then
      local entered = ui.prompt("open (" .. folder .. "/name.paint): ")
      if entered == nil then return end
      target = resolve(entered, folder)
      if not target then return end
    end
    load(target)
  end

  local function newCanvas()
    if modified and not ui.confirm("Discard unsaved changes?") then return end
    canvas = paint.new()
    path = nil
    modified = false
    undo = {}
    anchor = nil
    cursorX, cursorY = 1, 1
    viewX, viewY = 1, 1
  end

  local function findPrinter()
    local printers = util.findPeripherals("printer")
    if #printers == 0 then
      return nil, "No printer attached. Place a printer next to the computer."
    end
    local printer = peripheral.wrap(printers[1])
    if not printer then return nil, "The printer could not be reached." end
    return printer
  end

  local function pageTitle()
    return path and vfs.getName(path) or "painting"
  end

  local function printPainting(shaded)
    local printer, err = findPrinter()
    if not printer then
      ui.message({ tostring(err) })
      return
    end
    local pages, printErr = paint.print(printer, canvas, {
      shaded = shaded, title = pageTitle(), numberPages = true,
    })
    if not pages or pages == 0 then
      ui.message({ "Nothing printed: " .. tostring(printErr or "out of paper or ink") })
    else
      ui.message({ "Printed " .. pages .. " page(s)." })
    end
  end

  local function previewPage(shaded)
    local printer = select(1, findPrinter())
    local pageWidth, pageHeight = paint.pageSize(printer)
    local pages = paint.toPages(canvas, {
      shaded = shaded, pageWidth = pageWidth, pageHeight = pageHeight,
    })
    local rows = {}
    for _, page in ipairs(pages) do
      rows[#rows + 1] = string.format("page %d of %d, %dx%d cells", page.number, page.total,
        page.pageWidth, page.pageHeight)
      for _, line in ipairs(page.rows) do rows[#rows + 1] = line end
      rows[#rows + 1] = ""
    end
    ui.pager("printed page   " .. tostring(pageTitle()), table.concat(rows, "\n"))
  end

  local function shareCopy()
    local name = path and vfs.getName(path) or "painting.paint"
    local entered = ui.prompt("share as (" .. shared .. "/" .. name .. "): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")

    local target
    if entered == "" then
      target = shared .. "/" .. name
    else
      target = resolve(entered, shared)
      if not target then return end
    end

    if not vfs.isDir(shared) then vfs.makeDir(shared) end
    local body = paint.serialize(canvas)
    local handle, err = vfs.open(target, "w")
    if not handle then
      ui.message({ "Could not share the painting:", target, "", tostring(err or "") })
      return
    end
    handle.write(body)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The painting was not shared:", target, "", why })
      return
    end
    ui.message({ "Shared on this server:", target, "",
      "Open it from Paint, or print it from the Printer on any computer." })
  end

  local function printMenu()
    local choice = ui.menu("Print", {
      "Print as drawn",
      "Print colours as shades",
      "Preview as drawn",
      "Preview colours as shades",
      "Back",
    })
    if not choice or choice == 5 then return end
    if choice == 1 then
      printPainting(false)
    elseif choice == 2 then
      printPainting(true)
    elseif choice == 3 then
      previewPage(false)
    else
      previewPage(true)
    end
  end

  local function writeRaw(target, body)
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

  local function patternLabel()
    for _, pattern in ipairs(paint.PATTERNS) do
      if pattern.key == patternKey then return pattern.name end
    end
    return "Solid"
  end

  -- ---------------------------------------------------------- selection
  local function copySelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then
      ui.message({ "Select an area first.", "", "Choose the Select tool, then press space at two corners." })
      return
    end
    clipboard = paint.copy(canvas, x1, y1, x2, y2)
    if clipboard then
      ui.message({ string.format("Copied %dx%d cells.", clipboard.width, clipboard.height),
        "Paste with More > Selection > Paste, or save it as a stamp." })
    end
  end

  local function cutSelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then return copySelection() end
    clipboard = paint.copy(canvas, x1, y1, x2, y2)
    pushUndo()
    paint.box(canvas, x1, y1, x2, y2, " ", ink())
    modified = true
    selection = nil
    ui.message({ string.format("Cut %dx%d cells.", clipboard.width, clipboard.height) })
  end

  local function pasteClipboard()
    if not clipboard then
      ui.message({ "The clipboard is empty.", "", "Copy a selection or load a stamp first." })
      return
    end
    pushUndo()
    paint.paste(canvas, clipboard, cursorX, cursorY)
    selection = {
      x1 = cursorX, y1 = cursorY,
      x2 = math.min(canvas.width, cursorX + clipboard.width - 1),
      y2 = math.min(canvas.height, cursorY + clipboard.height - 1),
    }
    modified = true
  end

  local function eraseSelection()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then return end
    pushUndo()
    paint.box(canvas, x1, y1, x2, y2, " ", ink())
    modified = true
    selection = nil
  end

  local function selectionMenu()
    local pick = ui.menu("Selection", {
      "Copy", "Cut", "Paste at the cursor", "Erase the selection",
      "Select the whole canvas", "Clear the selection", "Back",
    }, "choose Select in the tool menu first")
    if not pick or pick == 7 then return end
    if pick == 1 then copySelection()
    elseif pick == 2 then cutSelection()
    elseif pick == 3 then pasteClipboard()
    elseif pick == 4 then eraseSelection()
    elseif pick == 5 then selection = { x1 = 1, y1 = 1, x2 = canvas.width, y2 = canvas.height }
    elseif pick == 6 then selection = nil
    end
  end

  -- ------------------------------------------------------------- stamps
  local function listStamps()
    local labels, paths = {}, {}
    for _, entry in ipairs({ { path = folder, source = "yours" }, { path = shared, source = "shared" } }) do
      local names = vfs.list(entry.path) or {}
      table.sort(names)
      for _, name in ipairs(names) do
        if name:lower():match("%.stamp$") then
          labels[#labels + 1] = name .. "   (" .. entry.source .. ")"
          paths[#paths + 1] = entry.path .. "/" .. name
        end
      end
    end
    return labels, paths
  end

  local function loadStamp()
    local labels, paths = listStamps()
    if #labels == 0 then
      ui.message({ "No stamps yet.", "", "Select an area and save it as a stamp first." })
      return
    end
    local pick = ui.menu("Paste a stamp", labels)
    if not pick then return end
    local handle = vfs.open(paths[pick], "r")
    if not handle then return end
    local body = handle.readAll()
    handle.close()
    local stamp = paint.parse(body)
    if not stamp then
      ui.message({ "That stamp is damaged." })
      return
    end
    clipboard = stamp
    pasteClipboard()
  end

  local function saveStamp()
    local x1, y1, x2, y2 = selectionBounds()
    if not x1 then
      ui.message({ "Select the part to save as a stamp first." })
      return
    end
    local where = ui.menu("Save the stamp in", { "My stamps", "Shared stamps", "Back" })
    if not where or where == 3 then return end
    local base = where == 1 and folder or shared
    if not vfs.isDir(base) then vfs.makeDir(base) end
    local entered = ui.prompt("stamp name (" .. base .. "/name.stamp): ", "", true)
    if entered == nil then return end
    entered = tostring(entered):gsub("^%s+", ""):gsub("%s+$", "")
    local target = entered == "" and (base .. "/stamp.stamp") or resolve(entered, base, ".stamp")
    if not target then return end
    if writeRaw(target, paint.serialize(paint.copy(canvas, x1, y1, x2, y2))) then
      ui.message({ "Stamp saved:", target, "", "Paste it from More > Stamps on this server." })
    end
  end

  local function stampMenu()
    local pick = ui.menu("Stamps", { "Save the selection as a stamp", "Paste a stamp", "Back" })
    if pick == 1 then saveStamp()
    elseif pick == 2 then loadStamp()
    end
  end

  -- -------------------------------------------------------- canvas sizes
  local function resizeTo(width, height)
    width = math.max(1, math.min(200, math.floor(tonumber(width) or canvas.width)))
    height = math.max(1, math.min(200, math.floor(tonumber(height) or canvas.height)))
    if width == canvas.width and height == canvas.height then return end
    pushUndo()
    canvas = paint.resize(canvas, width, height)
    selection = nil
    anchor = nil
    modified = true
    clampCursor()
  end

  local function chooseSize()
    local screenWidth, screenHeight = term.getSize()
    local labels = {}
    for _, preset in ipairs(paint.PRESETS) do
      if preset.key == "screen" then
        labels[#labels + 1] = string.format("Screen  %dx%d (this window)",
          screenWidth, math.max(1, screenHeight - 6))
      else
        labels[#labels + 1] = preset.name
      end
    end
    labels[#labels + 1] = "Custom size..."
    labels[#labels + 1] = "Back"

    local pick = ui.menu("Canvas size (keeps the drawing)", labels)
    if not pick or pick == #labels then return end
    if pick <= #paint.PRESETS then
      local preset = paint.PRESETS[pick]
      if preset.key == "screen" then
        resizeTo(screenWidth, screenHeight - 6)
      else
        resizeTo(preset.width, preset.height)
      end
    else
      local width = ui.prompt("width in cells (" .. canvas.width .. "): ")
      if width == nil then return end
      local height = ui.prompt("height in cells (" .. canvas.height .. "): ")
      if height == nil then return end
      resizeTo(width, height)
    end
  end

  -- ---------------------------------------------------- patterns/templates
  local function choosePattern()
    local labels = {}
    for index, pattern in ipairs(paint.PATTERNS) do
      labels[index] = (pattern.key == patternKey and "[x] " or "[ ] ") .. pattern.name
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Fill pattern", labels)
    if pick and paint.PATTERNS[pick] then patternKey = paint.PATTERNS[pick].key end
  end

  local function applyTemplate(kind)
    if modified and not ui.confirm("Replace the drawing with this template?") then return end
    pushUndo()
    local width, height = canvas.width, canvas.height
    canvas = paint.new(width, height)
    if kind == "border" then
      paint.rect(canvas, 1, 1, width, height, brush(), ink())
    elseif kind == "banner" then
      paint.box(canvas, 1, 1, width, math.min(6, height), brush(), ink())
    elseif kind == "checker" then
      for y = 1, height do
        for x = 1, width do
          paint.set(canvas, x, y, (x + y) % 2 == 0 and brush() or " ", ink())
        end
      end
    elseif kind == "gradient" then
      for y = 1, height do
        local index = math.floor((y - 1) * #paint.shades / math.max(1, height)) + 1
        local char = paint.shades:sub(math.min(index, #paint.shades), math.min(index, #paint.shades))
        for x = 1, width do paint.set(canvas, x, y, char, ink()) end
      end
    end
    selection = nil
    anchor = nil
    modified = true
  end

  local function templateMenu()
    local pick = ui.menu("Template", { "Border", "Banner", "Checkerboard", "Gradient", "Back" })
    if not pick or pick == 5 then return end
    applyTemplate(({ "border", "banner", "checker", "gradient" })[pick])
  end

  local function exportMenu()
    local pick = ui.menu("Export the painting", { "As plain text (.txt)", "As a Lua table (.lua)", "Back" })
    if not pick or pick == 3 then return end
    local base = path and vfs.getName(path) or "painting"
    base = base:gsub("%.[Pp][Aa][Ii][Nn][Tt]$", "")
    local stem = path and path:gsub("%.[Pp][Aa][Ii][Nn][Tt]$", "") or (folder .. "/" .. base)
    local target = stem .. (pick == 1 and ".txt" or ".lua")
    if not vfs.isDir(folder) then vfs.makeDir(folder) end
    local body = pick == 1 and paint.toText(canvas) or paint.toLua(canvas, base)
    if writeRaw(target, body) then
      ui.message({ "Exported:", target, "",
        pick == 1 and "Plain characters, readable in the Editor." or "A Lua table other programs can draw." })
    end
  end

  -- ------------------------------------------------------------- monitor
  local function findMonitor()
    local names = util.findPeripherals("monitor")
    if #names == 0 then return nil end
    local monitor = peripheral.wrap(names[1])
    if not monitor then return nil end
    return monitor, names[1]
  end

  local function drawMonitor()
    if not monitorName then return end
    local monitor = peripheral.wrap(monitorName)
    if not monitor then monitorName = nil; return end
    local ok, width, height = pcall(function() return monitor.getSize() end)
    width, height = tonumber(width), tonumber(height)
    if not ok or not width or not height then return end
    monitor.setBackgroundColor(colors.black)
    monitor.clear()
    local scaleX = canvas.width / math.max(1, width)
    local scaleY = canvas.height / math.max(1, height)
    for my = 1, height do
      for mx = 1, width do
        local x = math.min(canvas.width, math.floor((mx - 1) * scaleX) + 1)
        local y = math.min(canvas.height, math.floor((my - 1) * scaleY) + 1)
        local char, colour = paint.get(canvas, x, y)
        monitor.setCursorPos(mx, my)
        monitor.setTextColor(colour or colors.white)
        monitor.setBackgroundColor(colors.black)
        monitor.write(char or " ")
      end
    end
  end

  local function toggleMonitor()
    if monitorName then
      monitorName = nil
      ui.message({ "Monitor preview off." })
      return
    end
    local monitor, name = findMonitor()
    if not monitor then
      ui.message({ "No monitor attached.", "", "Place a monitor next to the computer." })
      return
    end
    monitorName = name
    drawMonitor()
    ui.message({ "Showing the painting on " .. tostring(name) .. ".", "",
      "Edits appear there as you draw; close Paint to leave the art up." })
  end

  -- The extra tools live here, so the toolbar keeps just the everyday ones.
  local function moreMenu()
    local monitorLabel = monitorName and "Monitor preview: on" or "Monitor preview: off"
    local labels = {
      "Selection...",
      "Stamps...",
      "Canvas size...",
      "Fill pattern: " .. patternLabel(),
      "Grid: " .. (grid and "on" or "off"),
      "Mirror left/right: " .. (mirror and "on" or "off"),
      "Templates...",
      "Export...",
      monitorLabel,
      "Print...",
      "Back",
    }
    local pick = ui.menu("More", labels, "space draws   q back")
    if not pick or pick == 11 then return end
    if pick == 1 then selectionMenu()
    elseif pick == 2 then stampMenu()
    elseif pick == 3 then chooseSize()
    elseif pick == 4 then choosePattern()
    elseif pick == 5 then grid = not grid
    elseif pick == 6 then mirror = not mirror
    elseif pick == 7 then templateMenu()
    elseif pick == 8 then exportMenu()
    elseif pick == 9 then toggleMonitor()
    elseif pick == 10 then printMenu()
    end
  end

  local function quit()
    if not modified then
      running = false
      return
    end
    local choice = ui.menu("Unsaved painting", { "Save and close", "Discard and close", "Keep painting" })
    if choice == 1 then
      if save() then running = false end
    elseif choice == 2 then
      running = false
    end
  end

  local function draw()
    local width, height = term.getSize()
    if height < 9 then return end
    local viewRows = height - 6

    if cursorY < viewY then viewY = cursorY end
    if cursorY > viewY + viewRows - 1 then viewY = cursorY - viewRows + 1 end
    local maxViewY = math.max(1, canvas.height - viewRows + 1)
    if viewY > maxViewY then viewY = maxViewY end
    if viewY < 1 then viewY = 1 end

    if cursorX < viewX then viewX = cursorX end
    if cursorX > viewX + width - 1 then viewX = cursorX - width + 1 end
    local maxViewX = math.max(1, canvas.width - width + 1)
    if viewX > maxViewX then viewX = maxViewX end
    if viewX < 1 then viewX = 1 end

    local shown = canvas
    if anchor and tool ~= "select" then
      shown = paint.clone(canvas)
      if tool == "rect" then
        paint.rect(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      elseif tool == "rectfill" then
        paint.box(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      else
        paint.line(shown, anchor.x, anchor.y, cursorX, cursorY, brush(), ink())
      end
    end

    ui.clear(colors.black)
    ui.fill(1, 1, width, "", colors.white, colors.blue)

    local title = " Paint   " .. fileName() .. " " .. canvas.width .. "x" .. canvas.height
      .. (modified and " *" or "")
    local badge = TOOL_LABELS[tool] .. "   " .. paint.palette[colourIndex].name
    local titleWidth = width - #badge - 2
    if titleWidth < 10 then
      badge = ""
      titleWidth = width
    end
    ui.text(1, 1, title:sub(1, titleWidth), colors.white, colors.blue)
    if badge ~= "" then
      ui.text(width - #badge + 1, 1, badge, colors.white, colors.blue)
    end

    local selX1, selY1, selX2, selY2 = selectionBounds()
    for row = 1, viewRows do
      local y = viewY + row - 1
      for column = 1, width do
        local x = viewX + column - 1
        if x <= shown.width and y <= shown.height then
          local char, colour = paint.get(shown, x, y)
          if char == nil or char == "" then char = " " end
          local background = colors.black
          if selX1 and x >= selX1 and x <= selX2 and y >= selY1 and y <= selY2 then
            background = colors.blue
          elseif grid and char == " " and (x % 5 == 0 or y % 5 == 0) then
            background = colors.gray
          end
          term.setCursorPos(column, row + 1)
          term.setTextColor(colour or colors.black)
          term.setBackgroundColor(background)
          term.write(char)
        end
      end
    end

    paletteRects = {}
    local swatch = width >= 32 and 2 or 1
    local x = 1
    for index, entry in ipairs(paint.palette) do
      if x + swatch - 1 > width then break end
      local mark = string.rep(" ", swatch)
      if index == colourIndex then
        mark = swatch == 2 and "[]" or "*"
      end
      term.setCursorPos(x, height - 4)
      term.setTextColor(colors.black)
      term.setBackgroundColor(entry.value)
      term.write(mark:sub(1, swatch))
      paletteRects[#paletteRects + 1] = { x1 = x, x2 = x + swatch - 1, index = index }
      x = x + swatch
    end

    brushRects = {}
    -- Wide enough for two cells each when the window allows it, otherwise one;
    -- every brush must stay reachable with the mouse.
    local cell = (#paint.brushes * 2 <= width) and 2 or 1
    x = 1
    for index, char in ipairs(paint.brushes) do
      if x + cell - 1 > width then break end
      local glyph = char
      local byte = string.byte(char) or 32
      if byte < 32 or byte > 126 then
        -- The block glyphs are canvas art, not UI text: label them in ASCII.
        glyph = (paint.brushNames[index] or "?"):sub(1, 1):upper()
      end
      local label = glyph .. string.rep(" ", cell - 1)
      term.setCursorPos(x, height - 3)
      term.setTextColor(index == brushIndex and colors.black or colors.white)
      term.setBackgroundColor(index == brushIndex and colors.yellow or colors.gray)
      term.write(label:sub(1, cell))
      brushRects[#brushRects + 1] = { x1 = x, x2 = x + cell - 1, index = index }
      x = x + cell
    end

    -- Clickable actions, so nothing depends on remembering a key.
    buttonRects = {}
    local function drawButtons(y, actions)
      local x = 1
      for _, item in ipairs(actions) do
        local label = "[" .. item.label .. "]"
        if x + #label - 1 > width then break end
        local active = (item.action == "fill" and tool == "fill")
          or (item.action == "text" and tool == "text")
        term.setCursorPos(x, y)
        term.setTextColor(active and colors.black or colors.white)
        term.setBackgroundColor(active and colors.yellow or colors.gray)
        term.write(label)
        buttonRects[#buttonRects + 1] = {
          x1 = x, x2 = x + #label - 1, y = y, action = item.action,
        }
        x = x + #label + 1
      end
    end
    drawButtons(height - 2, ACTIONS[1])
    drawButtons(height - 1, ACTIONS[2])

    ui.footer("space draw  arrows  M more  Esc back")
    term.setBackgroundColor(colors.black)

    local screenX = cursorX - viewX + 1
    local screenY = cursorY - viewY + 2
    if screenX >= 1 and screenX <= width and screenY >= 2 and screenY <= viewRows + 1 then
      term.setCursorPos(screenX, screenY)
      term.setCursorBlink(true)
    else
      term.setCursorBlink(false)
    end

    drawMonitor()
  end

  local function selectColourAt(mx, my)
    local _, height = term.getSize()
    if my == height - 4 then
      for _, rect in ipairs(paletteRects) do
        if mx >= rect.x1 and mx <= rect.x2 then
          colourIndex = rect.index
          return true
        end
      end
    elseif my == height - 3 then
      for _, rect in ipairs(brushRects) do
        if mx >= rect.x1 and mx <= rect.x2 then
          brushIndex = rect.index
          return true
        end
      end
    end
    return false
  end

  local function runAction(action)
    if action == "tool" then
      chooseTool()
    elseif action == "ink" then
      chooseColour()
    elseif action == "brush" then
      chooseBrush()
    elseif action == "fill" then
      tool = "fill"
      anchor = nil
    elseif action == "text" then
      tool = "text"
      typeText()
    elseif action == "undo" then
      undoLast()
    elseif action == "save" then
      save()
    elseif action == "open" then
      openFile()
    elseif action == "share" then
      shareCopy()
    elseif action == "print" then
      printMenu()
    end
  end

  local function buttonAt(mx, my)
    for _, rect in ipairs(buttonRects) do
      if my == rect.y and mx >= rect.x1 and mx <= rect.x2 then return rect.action end
    end
    return nil
  end

  local function moveCursor(dx, dy)
    cursorX = math.max(1, math.min(canvas.width, cursorX + dx))
    cursorY = math.max(1, math.min(canvas.height, cursorY + dy))
  end

  while running do
    draw()
    local event, a, b, c = os.pullEvent()

    if event == "terminate" then return end

    if event == "key" then
      local code = a
      if code == ui.keys.left then
        moveCursor(-1, 0)
      elseif code == ui.keys.right then
        moveCursor(1, 0)
      elseif code == ui.keys.up then
        moveCursor(0, -1)
      elseif code == ui.keys.down then
        moveCursor(0, 1)
      elseif code == ui.keys.home then
        cursorX = 1
      elseif code == ui.keys["end"] then
        cursorX = canvas.width
      elseif code == ui.keys.pageUp then
        local _, height = term.getSize()
        moveCursor(0, -math.max(1, height - 6))
      elseif code == ui.keys.pageDown then
        local _, height = term.getSize()
        moveCursor(0, math.max(1, height - 6))
      elseif code == (ui.keys.space or 57) or code == ui.keys.enter then
        applyTool()
      elseif code == ui.keys.t then
        chooseTool()
      elseif code == ui.keys.c then
        chooseColour()
      elseif code == ui.keys.b then
        chooseBrush()
      elseif code == ui.keys.u then
        undoLast()
      elseif code == ui.keys.n then
        newCanvas()
      elseif code == ui.keys.o then
        openFile()
      elseif code == ui.keys.s or code == ui.keys.f7 then
        save()
      elseif code == ui.keys.g then
        shareCopy()
      elseif code == ui.keys.p then
        printMenu()
      elseif code == ui.keys.m then
        moreMenu()
      elseif code == ui.keys.escape or code == ui.keys.q then
        quit()
      end

    elseif event == "mouse_click" then
      local button, mx, my = a, b, c
      local width, height = term.getSize()
      if button == 2 then
        moreMenu()
      elseif button == 1 then
        local action = buttonAt(mx, my)
        if action then
          runAction(action)
        elseif not selectColourAt(mx, my) and my >= 2 and my <= height - 5
          and mx >= 1 and mx <= width then
          local x = viewX + mx - 1
          local y = viewY + my - 2
          if x >= 1 and x <= canvas.width and y >= 1 and y <= canvas.height then
            cursorX, cursorY = x, y
            applyTool()
          end
        end
      end

    elseif event == "mouse_drag" then
      if a == 1 and (tool == "pen" or tool == "erase") then
        local width, height = term.getSize()
        if b >= 1 and b <= width and c >= 2 and c <= height - 5 then
          local x = viewX + b - 1
          local y = viewY + c - 2
          if x >= 1 and x <= canvas.width and y >= 1 and y <= canvas.height then
            cursorX, cursorY = x, y
            paint.set(canvas, x, y, tool == "erase" and " " or brush(), ink())
            modified = true
          end
        end
      end

    elseif event == "mouse_scroll" then
      moveCursor(0, (a == 1) and -3 or 3)

    elseif event == "term_resize" then
      -- the next draw reflows the canvas and its rows
    end
  end

  term.setCursorBlink(false)
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
