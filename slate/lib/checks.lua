-- slate/lib/checks.lua : build the boot report shown by Slate OS.
-- Entries carry a tone: "bad" (red), "good" (yellow), "header", "plain"
-- or "muted" (grey).
local checks = {}

local REQUIRED = {
  "boot.lua",
  "main.lua",
  "lib/util.lua",
  "lib/ui.lua",
  "lib/sha256.lua",
  "lib/pool.lua",
  "lib/accounts.lua",
  "lib/login.lua",
  "lib/checks.lua",
  "lib/screen.lua",
  "lib/gui.lua",
  "lib/userconfig.lua",
  "lib/applist.lua",
  "lib/appstore.lua",
  "lib/spell.lua",
  "lib/luacomplete.lua",
  "lib/textedit.lua",
  "lib/luasyntax.lua",
  "lib/vfs.lua",
  "lib/paint.lua",
  "lib/paintanim.lua",
  "lib/raidaccess.lua",
  "lib/raidpath.lua",
  "lib/web.lua",
  "lib/services.lua",
  "lib/hosting.lua",
  "lib/bases.lua",
  "lib/circle.lua",
  "data/words.txt",
  "data/store.txt",
  "sites/index.txt",
  "sites/news.txt",
  "sites/help.txt",
  "apps/console.lua",
  "apps/store.lua",
  "apps/settings.lua",
  "apps/files.lua",
  "apps/editor.lua",
  "apps/paint.lua",
  "apps/animator.lua",
  "apps/disks.lua",
  "apps/monitor.lua",
  "apps/jukebox.lua",
  "apps/printer.lua",
  "apps/accounts.lua",
  "apps/browser.lua",
  "apps/webhost.lua",
  "apps/server.lua",
  "apps/board.lua",
  "apps/mail.lua",
  "apps/drop.lua",
  "apps/calc.lua",
}

local function safe(call, ...)
  local ok, value = pcall(call, ...)
  if ok then return value end
  return nil
end

function checks.build(ctx)
  local util = ctx.util
  local entries = {}
  local warnings = {}

  local function line(text, tone)
    entries[#entries + 1] = { text = text, tone = tone or "plain" }
  end
  local function header(text)
    entries[#entries + 1] = { text = text, tone = "header" }
  end
  local function warn(text)
    warnings[#warnings + 1] = text
  end

  -- ------------------------------------------------------- system files
  local present, missing = 0, {}
  for _, file in ipairs(REQUIRED) do
    if fs.exists(ctx.root .. "/" .. file) then
      present = present + 1
    else
      missing[#missing + 1] = file
      warn("missing system file: " .. ctx.root .. "/" .. file)
    end
  end

  -- -------------------------------------------------------- peripherals
  local names = peripheral.getNames()
  local peripheralLines = {}
  local absent = {}
  local hasDrive = false

  for _, name in ipairs(names) do
    local kinds = peripheral.getType(name)
    local kind = type(kinds) == "table" and table.concat(kinds, "/") or tostring(kinds)
    local wrapped = safe(peripheral.wrap, name)
    local detail, tone = nil, "good"

    if kind == "drive" then
      hasDrive = true
      local mount = wrapped and safe(wrapped.getMountPath)
      if mount then
        local label = wrapped and safe(wrapped.getDiskLabel)
        local capacity = (fs.getCapacity and fs.getCapacity(mount)) or 0
        detail = string.format("floppy at %s   %s free of %s%s", mount,
          util.formatBytes(fs.getFreeSpace(mount)), util.formatBytes(capacity),
          label and (", label '" .. label .. "'") or "")
      else
        detail = "no floppy disk inserted"
        tone = "bad"
        warn("drive '" .. name .. "' has no floppy disk inserted")
      end

    elseif kind == "monitor" then
      local okSize, width, height = pcall(function() return wrapped.getSize() end)
      if okSize and type(width) == "number" then
        detail = string.format("monitor %dx%d   status board", width, height or 0)
      else
        detail = "monitor   status board"
      end

    elseif kind == "speaker" then
      detail = "speaker   jukebox"

    elseif kind == "printer" then
      local paper = wrapped and safe(wrapped.getPaperLevel)
      local ink = wrapped and safe(wrapped.getInkLevel)
      detail = string.format("printer   paper %s, ink %s", tostring(paper or "?"), tostring(ink or "?"))

    elseif kind == "modem" then
      local wireless = wrapped and safe(wrapped.isWireless)
      detail = "modem (" .. (wireless and "wireless" or "wired") .. ")   Slate Web hosting and browsing"
      tone = "good"

    else
      detail = kind .. "   not used by Slate"
      tone = "muted"
    end

    peripheralLines[#peripheralLines + 1] = {
      text = string.format("%-9s %-8s %s", name, kind, detail),
      tone = tone,
    }
  end

  if not hasDrive then
    warn("no disk drives attached - the RAID needs at least one")
  end
  if not util.findPeripherals("monitor")[1] then absent[#absent + 1] = "monitor not attached   the status board is unavailable" end
  if not util.findPeripherals("speaker")[1] then absent[#absent + 1] = "speaker not attached   the jukebox is unavailable" end
  if not util.findPeripherals("printer")[1] then absent[#absent + 1] = "printer not attached   printing is unavailable" end

  -- ------------------------------------------------------------ storage
  local storage = {}
  local disk = ctx.disk
  if disk then
    local usage = disk:usage()
    storage[#storage + 1] = string.format("pool '%s'   %d/%d members online   mirror %d   chunk %s",
      disk.name, usage.online, usage.members, disk.mirror, util.formatBytes(disk.chunkSize))
    storage[#storage + 1] = string.format("%d files, %d chunks   %s free, %s usable",
      usage.files, usage.chunks, util.formatBytes(usage.free), util.formatBytes(usage.usable))
    if usage.online < usage.members then
      warn(string.format("storage degraded: %d of %d members online", usage.online, usage.members))
    end
    if usage.free < 64 * 1024 then
      warn("storage nearly full: " .. util.formatBytes(usage.free) .. " free - add a drive and balance")
    end
  else
    warn("no storage pool - format the drives in Disks & RAID")
  end

  -- ------------------------------------------------------------- report
  header("summary")
  line("")
  if #warnings == 0 then
    line("  no warnings")
  else
    for _, message in ipairs(warnings) do
      line("  ! " .. message, "bad")
    end
  end
  line("")

  header("system files")
  line(string.format("  %d of %d files present", present, #REQUIRED), #missing > 0 and "bad" or "plain")
  for _, file in ipairs(missing) do
    line("  missing   " .. file, "bad")
  end
  line("")

  header("peripherals")
  if #peripheralLines == 0 then
    line("  none attached", "bad")
  else
    for _, item in ipairs(peripheralLines) do
      line("  " .. item.text, item.tone)
    end
  end
  for _, note in ipairs(absent) do
    line("  " .. note, "muted")
  end
  line("")

  header("storage")
  if #storage == 0 then
    line("  no pool", "bad")
  else
    for _, text in ipairs(storage) do line("  " .. text) end
  end

  return entries, warnings
end

return checks
