-- slate/apps/printer.lua : print notes, files and paintings onto paper.
--
-- A painting larger than one page is tiled across pages. A "poster" is just a
-- painting printed with page numbers, and the colour mode prints one pass per
-- ink colour so the same sheet can go through the printer again and again.
local M = { name = "Printer", description = "print notes, files and paintings" }

local function isPainting(name)
  return tostring(name or ""):lower():match("%.paint$") ~= nil
end

local function printText(ui, printer, title, body, width, height)
  local lines = ui.wrap(body, width)
  if #lines == 0 then lines = { "" } end
  local index, pages = 1, 0
  while index <= #lines do
    if not printer.newPage() then
      return pages, "out of paper or ink"
    end
    printer.setPageTitle(title)
    for row = 1, height do
      if index > #lines then break end
      printer.setCursorPos(1, row)
      printer.write(lines[index])
      index = index + 1
    end
    printer.endPage()
    pages = pages + 1
  end
  return pages
end

local function printTextCopies(ui, printer, title, body, width, height, copies)
  local pages, err = 0, nil
  for _ = 1, copies do
    local printed, why = printText(ui, printer, title, body, width, height)
    pages = pages + (printed or 0)
    if not printed or printed == 0 then
      err = why
      break
    end
  end
  return pages, err
end

local function printPaintingCanvas(paint, printer, canvas, title, copies)
  local pages, err = 0, nil
  for _ = 1, copies do
    local printed, why = paint.print(printer, canvas, {
      title = title, numberPages = true,
    })
    pages = pages + (printed or 0)
    if not printed or printed == 0 then
      err = why
      break
    end
  end
  return pages, err
end

-- Paintings the Printer can reach: every .paint in the pool, plus any saved
-- on the computer itself (an older Paint saved a typed name in the root).
function M.paintings(ctx)
  local out = {}
  local instance = select(1, ctx.pool.open(ctx.config.poolName))
  if instance then
    for _, entry in ipairs(instance:list()) do
      if isPainting(entry.path) then
        out[#out + 1] = { path = "/raid/" .. entry.path, label = entry.path }
      end
    end
  end

  local names = fs.list("/") or {}
  table.sort(names)
  for _, name in ipairs(names) do
    if isPainting(name) and not fs.isDir("/" .. name) then
      out[#out + 1] = { path = "/" .. name, label = name .. "   (computer)" }
    end
  end
  return out
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local paint = dofile((ctx.root or "/slate") .. "/lib/paint.lua")
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)

  local printers = util.findPeripherals("printer")
  if #printers == 0 then
    ui.message({ "No printer attached.", "", "Place a printer next to the computer." })
    return
  end
  local printer = peripheral.wrap(printers[1])
  if not printer then
    ui.message({ "The printer could not be reached." })
    return
  end

  local pageWidth, pageHeight = paint.pageSize(printer)

  local function level(method)
    local ok, value = pcall(method)
    if ok and type(value) == "number" then return value end
    return "?"
  end

  local function report(pages, err)
    if not pages or pages == 0 then
      ui.message({ "Nothing printed: " .. tostring(err or "out of paper or ink") })
    else
      ui.message({ "Printed " .. pages .. " page(s)." })
    end
  end

  local function copiesPrompt()
    local entered = ui.prompt("copies (1-9, blank is 1): ", "1")
    if entered == nil then return 0 end
    local copies = math.floor(tonumber(entered) or 1)
    if copies < 1 then copies = 1 end
    if copies > 9 then copies = 9 end
    return copies
  end

  local function choosePainting()
    local paintings = M.paintings(ctx)
    if #paintings == 0 then
      ui.message({ "No paintings yet.", "", "Draw one in Paint and save it as a .paint file." })
      return nil
    end
    local labels = {}
    for _, item in ipairs(paintings) do labels[#labels + 1] = item.label end
    local pick = ui.menu("Print which painting?", labels)
    return pick and paintings[pick] or nil
  end

  local function readPainting(item)
    local handle, err = vfs.open(item.path, "r")
    if not handle then return nil, "could not read it: " .. tostring(err or item.path) end
    local body = handle.readAll()
    handle.close()
    local canvas, parseErr = paint.parse(body)
    if not canvas then return nil, "not a Slate painting: " .. tostring(parseErr or "") end
    return canvas, nil, body
  end

  -- Print a body that may be a painting or plain text. `copies` repeats the
  -- whole job, pages included.
  local function printBody(title, body, name, copies)
    if isPainting(name) then
      local canvas, err = paint.parse(body)
      if not canvas then return 0, "this is not a Slate painting: " .. tostring(err or "") end
      return printPaintingCanvas(paint, printer, canvas, title, copies)
    end
    return printTextCopies(ui, printer, title, body, pageWidth, pageHeight, copies)
  end

  -- ------------------------------------------------------- colour printing
  -- A poster is printed one sheet at a time. Each sheet gets a fresh piece of
  -- paper, then goes through the printer once per colour used on that sheet.
  local function waitKeyOrClick()
    while true do
      local event, a = os.pullEvent()
      if event == "terminate" then return nil end
      if event == "key" then return a end
      if event == "mouse_click" and a == 1 then return ui.keys.enter end
    end
  end

  local function colourPrint()
    local item = choosePainting()
    if not item then return end
    local canvas, err = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return
    end

    local style = ui.menu("Colour print", {
      "Solid colour cells (# blocks)",
      "Characters as drawn",
      "Back",
    }, "one pass per ink colour on each sheet")
    if not style or style == 3 then return end

    local pages = paint.colourPages(canvas, {
      solid = style == 1,
      pageWidth = pageWidth,
      pageHeight = pageHeight,
    })
    local totalPasses, sheets = 0, 0
    for _, page in ipairs(pages) do
      if #page.passes > 0 then
        sheets = sheets + 1
        totalPasses = totalPasses + #page.passes
      end
    end
    if totalPasses == 0 then
      ui.message({ "This painting has nothing to print.", "",
        "Cells drawn as a space are left blank." })
      return
    end

    ui.clear(colors.black)
    ui.header("Colour print   " .. item.label, "ready")
    ui.text(1, 3, string.format("%d sheet(s), %d pass(es).", sheets, totalPasses),
      colors.white, colors.black)
    if sheets > 1 then
      ui.text(1, 4, string.format("Poster: %d tiles, one sheet per tile.", sheets),
        colors.lightGray, colors.black)
    end
    ui.text(1, 6, "Enter starts. Q cancels.", colors.yellow, colors.black)
    ui.text(1, 8, "Each sheet is printed once per colour used on it.", colors.white, colors.black)
    ui.text(1, 9, "Pass 1 uses a fresh sheet; later passes use the same sheet.",
      colors.white, colors.black)
    ui.text(1, 10, "Load the named dye by hand for each pass.", colors.gray, colors.black)
    ui.text(1, 12, "The printer cannot check the dye colour.", colors.gray, colors.black)
    ui.footer("enter or click starts   q cancels")
    local startKey = waitKeyOrClick()
    if startKey ~= ui.keys.enter and startKey ~= ui.keys.y then return end

    local sheetIndex = 0
    for _, page in ipairs(pages) do
      if #page.passes > 0 then
        sheetIndex = sheetIndex + 1
        for passIndex, pass in ipairs(page.passes) do
          local printed = false
          while not printed do
            ui.clear(colors.black)
            ui.header(string.format("Colour print   sheet %d/%d   pass %d/%d",
              sheetIndex, sheets, passIndex, #page.passes), item.label)
            ui.text(1, 3, "Ink: " .. pass.name, colors.yellow, colors.black)
            ui.text(1, 4, string.format("%d cells in this colour", pass.cells),
              colors.lightGray, colors.black)
            if passIndex == 1 then
              ui.text(1, 6, "1. Put a fresh sheet in the printer.", colors.white, colors.black)
            else
              ui.text(1, 6, "1. Put the SAME sheet back in the tray.", colors.white, colors.black)
            end
            ui.text(1, 8, "2. Put " .. pass.name .. " dye in the ink slot.",
              colors.white, colors.black)
            ui.text(1, 9, "Use one stack of that colour.", colors.gray, colors.black)
            ui.text(1, 11, "3. Press Enter to print this pass.", colors.white, colors.black)
            ui.text(1, 13, string.format("Poster tile %d of %d (column %d, row %d).",
              page.number, page.total, page.column, page.row), colors.gray, colors.black)
            ui.footer("enter prints   q stops the whole job")
            local key = waitKeyOrClick()
            if key == nil or key == ui.keys.q or key == ui.keys.escape then return end
            if key == ui.keys.enter then
              local done, why = paint.printPass(printer, pass, {
                title = string.format("%s  tile %d/%d %s", item.label,
                  page.number, page.total, pass.name),
              })
              if done and done > 0 then
                printed = true
              else
                ui.clear(colors.black)
                ui.header("Colour print   nothing printed", item.label)
                ui.text(1, 3, tostring(why or "out of paper or ink"), colors.red, colors.black)
                ui.text(1, 5, "Load the paper or ink, then press Enter to retry.",
                  colors.white, colors.black)
                ui.footer("enter retries   q stops")
                local retry = waitKeyOrClick()
                if retry ~= ui.keys.enter and retry ~= ui.keys.y then return end
              end
            end
          end
        end
        ui.message({
          string.format("Sheet %d of %d finished.", sheetIndex, sheets), "",
          sheetIndex < sheets and "Take it out; the next page starts on a fresh sheet."
            or "That was the last sheet.",
        })
      end
    end
    ui.message({
      string.format("Colour print finished: %d sheet(s), %d pass(es).", sheets, totalPasses),
      "", "Give the ink a moment to dry before you hang it up.",
    })
  end

  -- ------------------------------------------------------------ poster
  local function poster()
    local item = choosePainting()
    if not item then return end
    local canvas, err = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return
    end
    local copies = copiesPrompt()
    if copies == 0 then return end
    report(printPaintingCanvas(paint, printer, canvas, item.label .. "  poster", copies))
  end

  -- ------------------------------------------------------------- queue
  local function choosePoolFile()
    local instance, err = ctx.pool.open(ctx.config.poolName)
    if not instance then
      ui.message({ "No storage pool: " .. tostring(err) })
      return nil
    end
    local entries = instance:list()
    if #entries == 0 then
      ui.message({ "The pool is empty.", "", "Write a file in Disks & RAID first." })
      return nil
    end
    local labels = {}
    for _, entry in ipairs(entries) do
      labels[#labels + 1] = entry.path .. (isPainting(entry.path) and "   [painting]" or "")
    end
    local pick = ui.menu("Print which file?", labels)
    if not pick then return nil end
    local body, readErr = instance:read(entries[pick].path)
    if not body then
      ui.message({ "Could not read file:", tostring(readErr) })
      return nil
    end
    return { path = entries[pick].path, body = body }
  end

  local function newNoteJob()
    local title = ui.prompt("title: ")
    if not title then return nil end
    local body = ui.prompt("text: ")
    if not body then return nil end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "note", title = title, body = body, name = title, copies = copies }
  end

  local function newPaintingJob()
    local item = choosePainting()
    if not item then return nil end
    local canvas, err, body = readPainting(item)
    if not canvas then
      ui.message({ tostring(err) })
      return nil
    end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "painting", title = item.label, body = body, name = item.path, copies = copies }
  end

  local function newFileJob()
    local entry = choosePoolFile()
    if not entry then return nil end
    local copies = copiesPrompt()
    if copies == 0 then return nil end
    return { kind = "file", title = entry.path, body = entry.body, name = entry.path, copies = copies }
  end

  local function printJobs(jobs)
    local pages, failure = 0, nil
    for _, job in ipairs(jobs) do
      local printed, err = printBody(job.title, job.body, job.name, job.copies)
      pages = pages + (printed or 0)
      if not printed or printed == 0 then
        failure = err
        break
      end
    end
    report(pages, failure)
  end

  local function buildQueue()
    local jobs = {}
    while true do
      local choice = ui.menu("Print queue (" .. #jobs .. ")", {
        "Add a painting",
        "Add a file",
        "Add a note",
        "Start printing",
        "Cancel",
      }, "the queue prints in this order")
      if not choice or choice == 5 then return end
      if choice == 4 then
        if #jobs == 0 then
          ui.message({ "The queue is empty. Add something first." })
        else
          printJobs(jobs)
          return
        end
      else
        local job = choice == 1 and newPaintingJob()
          or choice == 2 and newFileJob()
          or choice == 3 and newNoteJob()
        if job then jobs[#jobs + 1] = job end
      end
    end
  end

  -- ------------------------------------------------------------ booklet
  local function booklet()
    local title = ui.prompt("booklet title: ")
    if title == nil then return end
    local frames = {}
    while true do
      local choice = ui.menu("Booklet (" .. #frames .. " painting(s))", {
        "Add a painting",
        "Print the booklet",
        "Cancel",
      }, "a title page, then one section per painting")
      if not choice or choice == 3 then return end
      if choice == 1 then
        local item = choosePainting()
        if item then
          local canvas, err, body = readPainting(item)
          if canvas then
            frames[#frames + 1] = { title = item.label, body = body }
          else
            ui.message({ tostring(err) })
          end
        end
      elseif #frames == 0 then
        ui.message({ "Add at least one painting first." })
      else
        local header = title .. "\n\n" .. os.date("%Y-%m-%d %H:%M") .. "\n\nA Slate OS booklet"
        local pages, err = printText(ui, printer, title, header, pageWidth, pageHeight)
        for _, frame in ipairs(frames) do
          if pages == 0 then break end
          local canvas = paint.parse(frame.body)
          local printed, why = printPaintingCanvas(paint, printer, canvas, frame.title, 1)
          pages = pages + (printed or 0)
          if not printed or printed == 0 then err = why; break end
        end
        report(pages, err)
        return
      end
    end
  end

  while true do
    local footer = "paper " .. tostring(level(printer.getPaperLevel))
      .. "   ink " .. tostring(level(printer.getInkLevel))
    local choice = ui.menu("Printer", {
      "Print a note",
      "Print a file",
      "Print a painting",
      "Print a file by /raid path",
      "Print a poster",
      "Print several (queue)",
      "Print a booklet",
      "Print in colour (multi-pass)",
      "Back",
    }, footer)
    if not choice or choice == 9 then return end

    if choice == 1 then
      local job = newNoteJob()
      if job then report(printBody(job.title, job.body, job.name, job.copies)) end

    elseif choice == 2 then
      local entry = choosePoolFile()
      if entry then
        local copies = copiesPrompt()
        if copies > 0 then
          report(printBody(entry.path, entry.body, entry.path, copies))
        end
      end

    elseif choice == 3 then
      local item = choosePainting()
      if item then
        local canvas, err = readPainting(item)
        if not canvas then
          ui.message({ tostring(err) })
        else
          local copies = copiesPrompt()
          if copies > 0 then
            report(printPaintingCanvas(paint, printer, canvas, item.label, copies))
          end
        end
      end

    elseif choice == 4 then
      -- Any location the Files app shows works, e.g. /raid/users/bob/list.md
      local path = ui.prompt("file (/raid/users/you/notes.md): ")
      if path ~= nil and path ~= "" then
        local handle, err = vfs.open(path, "r")
        if not handle then
          ui.message({ "Could not read that file:", tostring(err or path) })
        else
          local body = handle.readAll()
          handle.close()
          local copies = copiesPrompt()
          if copies > 0 then
            report(printBody(path, body, path, copies))
          end
        end
      end

    elseif choice == 5 then
      poster()
    elseif choice == 6 then
      buildQueue()
    elseif choice == 7 then
      booklet()
    elseif choice == 8 then
      colourPrint()
    end
  end
end

return M
