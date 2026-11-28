-- slate/apps/files.lua : browse the computer's files and open them.
-- Works in the shell and in a desktop window; on the desktop it opens the
-- editor in its own window instead of taking over the browser.
local M = {
  name = "Files",
  description = "browse and edit files",
  guiWidth = 46,
  guiHeight = 17,
}

function M.run(ctx, startPath)
  local ui, util = ctx.ui, ctx.util
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local home = "/raid/users/" .. tostring(ctx.account and ctx.account.key or "")
  -- Start in the RAID so all the files are visible in one tree, and use H to
  -- jump to this user's own folder.
  local start = vfs.normalise(startPath or "/raid")
  local cwd = vfs.isDir(start) and start or "/"
  local selected = 1
  local top = 1
  local entries = {}
  local running = true

  local function full(name)
    if cwd == "/" then return "/" .. name end
    return cwd .. "/" .. name
  end

  local function load()
    local names = vfs.list(cwd)
    if not names then
      ui.message({ "This folder cannot be read:", cwd })
      return
    end

    table.sort(names, function(left, right)
      local leftDir, rightDir = vfs.isDir(full(left)), vfs.isDir(full(right))
      if leftDir ~= rightDir then return leftDir end
      return left:lower() < right:lower()
    end)

    local list = {}
    if cwd ~= "/" then list[1] = { name = "..", up = true } end
    for _, name in ipairs(names) do
      list[#list + 1] = {
        name = name,
        dir = vfs.isDir(full(name)),
        size = vfs.getSize(full(name)),
      }
    end
    entries = list
    if selected > #entries then selected = math.max(1, #entries) end
  end

  local function openEditor(target)
    if ctx.openWindow then
      ctx.openWindow("editor", target)
      return
    end
    local ok, editor = pcall(dofile, ctx.root .. "/apps/editor.lua")
    if ok and type(editor) == "table" and type(editor.run) == "function" then
      editor.run(ctx, target)
    end
  end

  local function openEntry()
    local entry = entries[selected]
    if not entry then return end
    if entry.up then
      cwd = cwd:match("^(.*)/[^/]*$") or "/"
      if cwd == "" then cwd = "/" end
      selected, top = 1, 1
    elseif entry.dir then
      cwd = full(entry.name)
      selected, top = 1, 1
    else
      openEditor(full(entry.name))
    end
    load()
  end

  local function viewEntry()
    local entry = entries[selected]
    if not entry or entry.up or entry.dir then return end
    local handle, readErr = vfs.open(full(entry.name), "r")
    if not handle then
      ui.message({ "Cannot read this file:", full(entry.name), "", tostring(readErr or "") })
      return
    end
    local data = handle.readAll() or ""
    handle.close()
    ui.pager(entry.name, data)
  end

  local function askName(prompt)
    local value = ui.prompt(prompt)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    return value
  end

  local function newFile()
    local name = askName("new file name: ")
    if not name then return end
    local target = full(name)
    if vfs.exists(target) then
      ui.message({ "That already exists:", target })
      return
    end
    local handle, createErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot create this file:", target, "", tostring(createErr or "") })
      return
    end
    handle.close()
    load()
    for index, entry in ipairs(entries) do
      if entry.name == name then selected = index end
    end
    openEditor(target)
    load()
  end

  local function newFolder()
    local name = askName("new folder name: ")
    if not name then return end
    local target = full(name)
    local ok, err = vfs.makeDir(target)
    if not ok then ui.message({ "Could not create the folder:", tostring(err) }) end
    load()
  end

  local function rename()
    local entry = entries[selected]
    if not entry or entry.up then return end
    local name = ui.prompt("rename to: ", entry.name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return end
    local target = full(name)
    if vfs.exists(target) then
      ui.message({ "That already exists:", target })
      return
    end
    local ok, err = vfs.move(full(entry.name), target)
    if not ok then ui.message({ "Could not rename:", tostring(err) }) end
    load()
  end

  local function remove()
    local entry = entries[selected]
    if not entry or entry.up then return end
    local choice = ui.menu("Delete " .. entry.name .. "?", { "Delete", "Cancel" })
    if choice ~= 1 then return end
    local ok, err = vfs.delete(full(entry.name))
    if not ok then
      ui.message({ "Could not delete:", tostring(err), "", "Only empty folders can be removed." })
    end
    load()
  end

  local function draw()
    load()
    local width, height = term.getSize()
    if height < 4 then return end
    local rows = height - 3

    if selected < top then top = selected end
    if selected > top + rows - 1 then top = selected - rows + 1 end
    if top < 1 then top = 1 end

    ui.clear(colors.black)
    ui.header("Files   " .. cwd,
      string.format("%d entries   %s free", #entries, util.formatBytes(vfs.getFreeSpace(cwd))))

    for offset = 0, rows - 1 do
      local index = top + offset
      local entry = entries[index]
      if entry then
        local active = index == selected
        local fg = active and colors.black or (entry.dir and colors.lightBlue or colors.white)
        local bg = active and colors.yellow or colors.black
        local label
        if entry.up then
          label = ".."
        elseif entry.dir then
          label = entry.name .. "/"
        else
          label = entry.name
        end
        local line = " " .. label
        if entry.size and not entry.dir and not entry.up then
          local size = util.formatBytes(entry.size)
          local room = width - #line - 2
          if room >= #size + 1 then
            line = line .. string.rep(" ", room - #size + 1) .. size
          end
        end
        ui.fill(1, 3 + offset, width, line, fg, bg)
      end
    end

    ui.footer("enter open n file d dir r name x del h home")
  end

  while running do
    draw()
    local event, value, x, y = os.pullEvent()
    if event == "terminate" then return end

    if event == "key" then
      local key = value
      if key == ui.keys.enter or key == ui.keys.e then
        openEntry()
      elseif key == ui.keys.up or key == ui.keys.w then
        if #entries > 0 then
          selected = ((selected - 2) % #entries) + 1
        end
      elseif key == ui.keys.down or key == ui.keys.s then
        if #entries > 0 then
          selected = (selected % #entries) + 1
        end
      elseif key == ui.keys.pageUp then
        selected = math.max(1, selected - math.max(1, select(2, term.getSize()) - 4))
      elseif key == ui.keys.pageDown then
        selected = math.min(#entries, selected + math.max(1, select(2, term.getSize()) - 4))
      elseif key == ui.keys.v then
        viewEntry()
      elseif key == ui.keys.n then
        newFile()
      elseif key == ui.keys.d then
        newFolder()
      elseif key == ui.keys.r then
        rename()
      elseif key == ui.keys.h then
        if vfs.isDir(home) then
          cwd = home
          selected, top = 1, 1
        else
          ui.message({ "No personal folder yet.", "", "It is created when you sign in." })
        end
      elseif key == ui.keys.x then
        remove()
      elseif key == ui.keys.q then
        if cwd ~= "/" then
          cwd = cwd:match("^(.*)/[^/]*$") or "/"
          if cwd == "" then cwd = "/" end
          selected, top = 1, 1
        else
          running = false
        end
      elseif key == ui.keys.escape then
        -- Esc leaves the browser from anywhere; Q walks up the tree.
        running = false
      end

    elseif event == "mouse_click" then
      local height = select(2, term.getSize())
      if y >= 3 and y <= height - 1 then
        local index = top + (y - 3)
        if entries[index] then
          selected = index
          openEntry()
        end
      end

    elseif event == "mouse_scroll" then
      -- The wheel walks the list, three files a notch.
      if #entries > 0 then
        local step = (value == 1) and -3 or 3
        selected = math.max(1, math.min(#entries, selected + step))
      end

    elseif event == "term_resize" then
      -- the next draw re-fits the list
    end
  end

  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
