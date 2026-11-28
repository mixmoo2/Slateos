-- slate/apps/disks.lua : manage the mirrored storage pool.
local M = { name = "Disks & RAID", description = "mirrored pool over disk drives" }

function M.run(ctx)
  local ui, util, pool = ctx.ui, ctx.util, ctx.pool
  local raidaccess = dofile(ctx.root .. "/lib/raidaccess.lua")
  local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
  local current = select(1, pool.open(ctx.config.poolName))
  local note = nil

  local function refresh()
    if current then current:refresh() end
  end

  local function draw()
    local width, height = term.getSize()
    ui.clear(colors.black)
    -- In a window the title bar already says Disks & RAID, so the bar just
    -- carries the pool name instead of repeating it.
    local title = ui.inWindow and (" pool '" .. ctx.config.poolName .. "'")
      or (" DISKS   pool '" .. ctx.config.poolName .. "'")
    ui.bar(1, title, colors.white, colors.blue)
    local row = 4

    if not current then
      ui.text(1, row, "No storage pool on these drives yet.", colors.yellow, colors.black)
      row = row + 1
      ui.text(1, row, "Insert floppy disks, then press F to format them.", colors.lightGray, colors.black)
      row = row + 2
    else
      refresh()
      local usage = current:usage()
      local rows = current:status()
      ui.text(1, row, string.format("members %d/%d online   mirror %d   chunk %s",
        usage.online, usage.members, current.mirror, util.formatBytes(current.chunkSize)),
        colors.white, colors.black)
      row = row + 1
      ui.text(1, row, string.format("files %d   chunks %d   free %s   usable %s",
        usage.files, usage.chunks, util.formatBytes(usage.free), util.formatBytes(usage.usable)),
        usage.free < 64 * 1024 and colors.red or colors.lightGray, colors.black)
      row = row + 2

      ui.text(1, row, "  ID  DRIVE        STATE     FREE       PARTS", colors.gray, colors.black)
      row = row + 1
      for _, member in ipairs(rows) do
        if row > height - 4 then break end
        ui.text(1, row, string.format("  %2d  %-11s %-9s %-10s %d",
          member.id, member.name, member.online and "online" or "OFFLINE",
          util.formatBytes(member.free), member.chunks),
          member.online and colors.lime or colors.red, colors.black)
        row = row + 1
      end
      if #rows == 0 then
        ui.text(1, row, "  the pool has no members", colors.red, colors.black)
        row = row + 1
      end
    end

    local drives = pool.drives()
    local ready = 0
    for _, drive in ipairs(drives) do
      if drive.path then ready = ready + 1 end
    end
    local status = string.format(" %d drives detected (%d with a disk)", #drives, ready)
    if width >= #status + 17 then status = status .. "   click for menu" end
    ui.fill(1, 2, width, status, colors.lightGray, colors.black)
    if note then
      local lines = ui.wrap(note, math.max(10, width - 1))
      while #lines > 3 do table.remove(lines, 1) end
      for index, line in ipairs(lines) do
        ui.fill(1, height - 1 - (#lines - index), width, " " .. line, colors.yellow, colors.black)
      end
    end
    ui.footer("A add  B bal  F fmt  L files  ? help  Q back")
  end

  local function addDrive()
    local drives = pool.drives()
    if #drives == 0 then
      ui.message({ "No disk drives found.", "", "Attach a disk drive to the computer." })
      return
    end
    if not current then
      ui.message({ "No pool yet.", "", "Press F to format the inserted disks first." })
      return
    end
    local labels = {}
    for _, drive in ipairs(drives) do
      labels[#labels + 1] = string.format("%s  (%s)", drive.name,
        drive.path and "disk ready" or "no disk inserted")
    end
    local choice = ui.menu("Add a drive to '" .. current.name .. "'", labels)
    if not choice then return end

    local id, err = current:addDrive(drives[choice].name)
    if not id then
      note = "add failed: " .. tostring(err)
      return
    end
    note = "member " .. id .. " added - new writes use it"
    if #current:onlineIds() > 1 and ui.confirm("Move existing copies onto the new drive?") then
      local moved = current:rebalance()
      note = "member " .. id .. " added - " .. moved.moved .. " copies moved"
    end
  end

  local function help()
    ui.message({
      "Disks & RAID keys",
      "",
      "A   add another drive to the pool",
      "B   balance copies across the drives",
      "R   repair missing or damaged copies",
      "V   verify every copy, change nothing",
      "F   format the inserted disks into the pool",
      "L   list, view and delete pool files",
      "W   write a new text file",
      "Q   back to the desktop",
      "",
      "Storage full? insert a disk in a drive, press A, then B.",
    }, "help")
  end

  local function balance()
    if not current then note = "no pool to balance"; return end
    local report = current:rebalance()
    ui.message({
      "Balance finished.",
      "",
      "chunks checked: " .. report.checked,
      "copies moved:   " .. report.moved,
      "",
      "new writes and free space now use every drive evenly",
    }, "balance")
    note = "balance: " .. report.moved .. " copies moved"
  end

  local function repair()
    if not current then note = "no pool to repair"; return end
    local report = current:repair()
    ui.message({
      "Repair finished.",
      "",
      "chunks checked:  " .. report.chunks,
      "copies written:  " .. report.copied,
      "bad copies gone: " .. report.bad,
      "chunks lost:     " .. report.lost,
      "",
      report.healthy and "pool is healthy" or "pool is still degraded",
    }, "repair")
    note = "repair: " .. report.copied .. " copies written"
  end

  local function verify()
    if not current then note = "no pool to verify"; return end
    local report = current:verify()
    ui.message({
      "Verify finished.",
      "",
      report.files .. " files, " .. report.chunks .. " chunks",
      report.copies .. " good copies on " .. report.online .. " online member(s)",
      "corrupt: " .. report.corrupt .. "   missing: " .. report.missing .. "   lost: " .. report.lost,
      "chunks short of " .. report.mirror .. " good copies: " .. report.degraded,
      "",
      report.healthy and "result: healthy" or "result: DEGRADED - run repair",
    }, "verify")
    note = report.healthy and "verify: healthy" or "verify: degraded"
  end

  local function format()
    local names, count = {}, 0
    for _, drive in ipairs(pool.drives()) do
      if drive.path then
        count = count + 1
        names[#names + 1] = drive.name
      end
    end
    if count == 0 then
      ui.message({ "No drives with a floppy disk inserted.", "", "Insert a disk and try again." })
      return
    end
    if not ui.confirm("Format " .. count .. " drive(s) into '" .. ctx.config.poolName .. "'?") then
      return
    end
    local created, err = pool.format(ctx.config.poolName, { mirror = math.min(2, count) })
    if not created then
      note = "format failed: " .. tostring(err)
      return
    end
    current = created
    note = "formatted " .. count .. " drive(s), mirror " .. created.mirror
  end

  local function showFiles()
    if not current then note = "no pool yet"; return end
    local entries = {}
    for _, entry in ipairs(current:list()) do
      if raidaccess.allowed(ctx.account, entry.path) then entries[#entries + 1] = entry end
    end
    if #entries == 0 then
      ui.message({ "There are no files here you can open.", "", "Press W to make one in your own folder." })
      return
    end
    local labels = {}
    for _, entry in ipairs(entries) do
      labels[#labels + 1] = string.format("%-26s %s", entry.path, util.formatBytes(entry.size))
    end
    local choice = ui.menu("Pool files (" .. #entries .. ")", labels)
    if not choice then return end

    local entry = entries[choice]
    if not raidaccess.allowed(ctx.account, entry.path) then
      note = raidaccess.reason(ctx.account, entry.path)
      return
    end
    local action = ui.menu(entry.path, { "View", "Delete", "Back" })
    if action == 1 then
      local data, err = current:read(entry.path)
      if data then
        ui.pager(entry.path, data)
      else
        ui.message({ "Could not read file:", tostring(err) })
      end
    elseif action == 2 then
      if ui.confirm("Delete " .. entry.path .. "?") then
        local ok, err = current:delete(entry.path)
        if ok then
          note = "deleted " .. entry.path
        else
          note = "delete failed: " .. tostring(err)
        end
      end
    end
  end

  local function writeNote()
    if not current then note = "no pool yet - press F first"; return end
    ui.clear(colors.black)
    ui.bar(1, " new file", colors.white, colors.blue)
    local typed = ui.prompt("file (/raid/users/you/notes.txt): ")
    if not typed then return end
    local name = raidpath.pool(typed)
    if not name then
      note = "give a file name"
      return
    end
    if not raidaccess.allowed(ctx.account, name) then
      note = raidaccess.reason(ctx.account, name)
      return
    end
    local body = ui.prompt("text: ")
    if not body then return end
    local ok, err = current:write(name, body)
    if ok then
      note = "wrote " .. name .. " (" .. util.formatBytes(#body) .. ")"
    else
      note = "write failed: " .. tostring(err)
    end
  end

  -- The same actions as the hotkeys, for the mouse: clicking the screen opens
  -- this list, and the list itself takes clicks.
  local function actionMenu()
    local choice = ui.menu("Disks & RAID", {
      "Add a drive",
      "Balance copies",
      "Repair copies",
      "Verify copies",
      "Format the inserted disks",
      "Pool files",
      "Write a file",
      "Help",
      "Back",
    }, "A B R V F L W ?   click a row")
    if not choice or choice == 9 then return end
    if choice == 1 then addDrive()
    elseif choice == 2 then balance()
    elseif choice == 3 then repair()
    elseif choice == 4 then verify()
    elseif choice == 5 then format()
    elseif choice == 6 then showFiles()
    elseif choice == 7 then writeNote()
    elseif choice == 8 then help()
    end
  end

  while true do
    draw()
    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "mouse_click" then
      actionMenu()
    elseif event == "key" then
      local key = value
      if key == ui.keys.q or key == ui.keys.escape then
        return
      elseif key == ui.keys.a then
        addDrive()
      elseif key == ui.keys.b then
        balance()
      elseif key == ui.keys.slash then
        help()
      elseif key == ui.keys.r then
        repair()
      elseif key == ui.keys.v then
        verify()
      elseif key == ui.keys.f then
        format()
      elseif key == ui.keys.l then
        showFiles()
      elseif key == ui.keys.w then
        writeNote()
      end
    end
  end
end

return M
