-- slate/apps/console.lua : the Slate OS command console.
-- Runs fullscreen in shell mode and inside a window in GUI mode.
local M = {
  name = "Console",
  description = "command line for Slate OS",
  guiWidth = 44,
  guiHeight = 17,
}

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  local K = ui.keys
  local raidaccess = dofile(ctx.root .. "/lib/raidaccess.lua")
  local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
  -- One filesystem, like the Files app: the RAID is mounted at /raid, so
  -- /raid/users/bob/notes.md works in every console command.
  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local account = ctx.account
  local who = account and account.name or "guest"

  local cwd = "/"
  local input = ""
  local pos = 1
  local lines = {}
  local history = {}
  local historyIndex = nil
  local draft = ""
  local scroll = 0
  local running = true

  local function screenWidth()
    local width = term.getSize()
    return width
  end

  -- Lines are stored unwrapped and wrapped again on every draw, so text is
  -- never cut off when the window is maximised or the terminal is resized.
  local function add(text, colour)
    for raw in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
      lines[#lines + 1] = { text = raw, colour = colour or colors.white }
    end
    if #lines > 600 then
      local trimmed = {}
      for index = #lines - 599, #lines do trimmed[#trimmed + 1] = lines[index] end
      lines = trimmed
    end
  end

  -- A line built from coloured pieces, e.g. a command name and its summary.
  local function addParts(parts)
    lines[#lines + 1] = { parts = parts }
  end

  local function wrapParts(parts, width)
    local out = {}
    local line, colour, length = {}, nil, 0
    local function flush()
      if #line > 0 then out[#out + 1] = { text = table.concat(line), colour = colour } end
      line, colour, length = {}, nil, 0
    end
    for _, part in ipairs(parts) do
      local text = tostring(part.text or "")
      local at = 1
      while at <= #text do
        local room = width - length
        if room <= 0 then
          flush()
          room = width
        end
        local piece = text:sub(at, at + room - 1)
        line[#line + 1] = piece
        colour = colour or part.colour
        length = length + #piece
        at = at + #piece
      end
    end
    flush()
    return out
  end

  local function viewport()
    local width, height = term.getSize()
    local wrapWidth = math.max(8, width - 1)
    local view = {}
    for _, entry in ipairs(lines) do
      if entry.parts then
        for _, piece in ipairs(wrapParts(entry.parts, wrapWidth)) do
          view[#view + 1] = piece
        end
      else
        for _, piece in ipairs(ui.wrap(entry.text, wrapWidth)) do
          view[#view + 1] = { text = piece, colour = entry.colour }
        end
      end
    end
    return view, width, height, math.max(0, #view - math.max(1, height - 1))
  end

  local function prompt()
    local text = who .. "@slate:" .. cwd .. "$ "
    if #text > screenWidth() - 4 then return "$ " end
    return text
  end

  local function resolve(path)
    path = tostring(path or "")
    if path == "" or path == "." then return cwd end
    if path == "~" then return "/" end
    if path:sub(1, 1) ~= "/" then
      path = (cwd == "/" and "" or cwd) .. "/" .. path
    end
    local parts = {}
    for piece in path:gmatch("[^/]+") do
      if piece == ".." then
        table.remove(parts)
      elseif piece ~= "." then
        parts[#parts + 1] = piece
      end
    end
    return "/" .. table.concat(parts, "/")
  end

  local function removeTree(path)
    local entries = vfs.list(path)
    if entries then
      for _, entry in ipairs(entries) do
        local child = vfs.combine(path, entry)
        if vfs.isDir(child) then removeTree(child) else vfs.delete(child) end
      end
    end
    vfs.delete(path)
  end

  local function render()
    local view, width, height, maxScroll = viewport()
    if height < 2 then return end
    if scroll > maxScroll then scroll = maxScroll end
    if scroll < 0 then scroll = 0 end
    term.setBackgroundColor(colors.black)
    term.clear()

    local rows = height - 1
    local last = math.max(0, #view - scroll)
    local first = math.max(1, last - rows + 1)
    for index = first, last do
      local entry = view[index]
      term.setCursorPos(1, index - first + 1)
      term.setTextColor(entry.colour or colors.white)
      term.write(entry.text:sub(1, width))
    end

    local label = prompt()
    term.setCursorPos(1, height)
    term.setBackgroundColor(colors.gray)
    term.setTextColor(colors.white)
    term.clearLine()
    term.setTextColor(colors.lime)
    term.write(label)

    local available = math.max(1, width - #label)
    local start = math.max(1, pos - available + 1)
    local shown = input:sub(start, start + available - 1)
    term.setTextColor(colors.white)
    term.setBackgroundColor(colors.black)
    term.write(shown)
    term.setCursorPos(math.min(width, #label + (pos - start) + 1), height)

    if scroll > 0 then
      local marker = " ^" .. scroll .. " "
      if #marker <= width then
        term.setCursorPos(width - #marker + 1, height)
        term.setBackgroundColor(colors.gray)
        term.setTextColor(colors.yellow)
        term.write(marker)
        term.setBackgroundColor(colors.black)
        term.setCursorPos(math.min(width - #marker, #label + (pos - start) + 1), height)
      end
    end
  end

  local commands = {}

  local function command(name, summary, handler)
    commands[name] = { summary = summary, run = handler }
  end

  -- ------------------------------------------------------------ commands

  command("help", "list commands, or explain one", function(args)
    if args[1] then
      local entry = commands[args[1]]
      if not entry then return add("help: no command called " .. args[1], colors.red) end
      return add(args[1] .. "  -  " .. entry.summary, colors.yellow)
    end
    add("Slate OS console commands", colors.yellow)
    local names = {}
    for name in pairs(commands) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      -- The command name in yellow, the summary in grey, so the list scans.
      addParts({
        { text = string.format("  %-9s ", name), colour = colors.yellow },
        { text = commands[name].summary, colour = colors.lightGray },
      })
    end
  end)

  command("ls", "list a directory", function(args)
    local path = resolve(args[1])
    if not vfs.exists(path) then return add("ls: no such path: " .. path, colors.red) end
    if not vfs.isDir(path) then
      return add(string.format("%8d  %s", vfs.getSize(path), path))
    end
    local entries = vfs.list(path) or {}
    table.sort(entries)
    if #entries == 0 then return add("(empty)", colors.gray) end
    for _, entry in ipairs(entries) do
      local child = vfs.combine(path, entry)
      if vfs.isDir(child) then
        add("  " .. entry .. "/", colors.lightBlue)
      else
        add(string.format("  %-22s %s", entry, util.formatBytes(vfs.getSize(child))))
      end
    end
  end)

  command("cd", "change directory", function(args)
    local path = resolve(args[1] or "/")
    if not vfs.isDir(path) then return add("cd: not a directory: " .. path, colors.red) end
    cwd = path
  end)

  command("pwd", "print the working directory", function()
    add(cwd)
  end)

  command("cat", "print a file", function(args)
    if not args[1] then return add("cat <file>", colors.yellow) end
    local path = resolve(args[1])
    if vfs.isDir(path) then return add("cat: " .. path .. " is a directory", colors.red) end
    local handle = vfs.open(path, "r")
    if not handle then return add("cat: cannot read " .. path, colors.red) end
    local data = handle.readAll()
    handle.close()
    add(data)
  end)

  command("echo", "print text, or write it to a file", function(args)
    local redirect, append
    for index, word in ipairs(args) do
      if word == ">" or word == ">>" then
        append = word == ">>"
        redirect = args[index + 1]
        for remove = #args, index, -1 do table.remove(args, remove) end
        break
      end
    end
    local text = table.concat(args, " ")
    if redirect then
      local path = resolve(redirect)
      local handle = vfs.open(path, append and "a" or "w")
      if not handle then return add("echo: cannot write " .. path, colors.red) end
      handle.write(text .. (append and "\n" or ""))
      handle.close()
      return add("wrote " .. path, colors.lime)
    end
    add(text)
  end)

  command("touch", "create an empty file", function(args)
    if not args[1] then return add("touch <file>", colors.yellow) end
    local path = resolve(args[1])
    local handle = vfs.open(path, "a")
    if not handle then return add("touch: cannot write " .. path, colors.red) end
    handle.close()
  end)

  command("mkdir", "create a directory", function(args)
    if not args[1] then return add("mkdir <dir>", colors.yellow) end
    local path = resolve(args[1])
    if vfs.exists(path) then return add("mkdir: already exists: " .. path, colors.red) end
    vfs.makeDir(path)
  end)

  command("rm", "delete a file, or -r a directory", function(args)
    local recursive = false
    local target
    for _, word in ipairs(args) do
      if word == "-r" then recursive = true else target = target or word end
    end
    if not target then return add("rm [-r] <path>", colors.yellow) end
    local path = resolve(target)
    if not vfs.exists(path) then return add("rm: no such path: " .. path, colors.red) end
    if vfs.isDir(path) then
      if not recursive then return add("rm: " .. path .. " is a directory (use -r)", colors.red) end
      removeTree(path)
    else
      vfs.delete(path)
    end
  end)

  command("cp", "copy a file", function(args)
    if not args[1] or not args[2] then return add("cp <source> <dest>", colors.yellow) end
    vfs.copy(resolve(args[1]), resolve(args[2]))
  end)

  command("mv", "move or rename a file", function(args)
    if not args[1] or not args[2] then return add("mv <source> <dest>", colors.yellow) end
    vfs.move(resolve(args[1]), resolve(args[2]))
  end)

  command("tree", "show a directory tree", function(args)
    local path = resolve(args[1])
    if not vfs.isDir(path) then return add("tree: not a directory: " .. path, colors.red) end
    add(path, colors.yellow)
    local function walk(directory, prefix, depth)
      if depth > 4 then return end
      local entries = vfs.list(directory) or {}
      table.sort(entries)
      for index, entry in ipairs(entries) do
        local child = vfs.combine(directory, entry)
        local last = index == #entries
        add(prefix .. (last and "\\-- " or "|-- ") .. entry, vfs.isDir(child) and colors.lightBlue or colors.white)
        if vfs.isDir(child) then
          walk(child, prefix .. (last and "    " or "|   "), depth + 1)
        end
      end
    end
    walk(path, "", 1)
  end)

  command("df", "show free space on the computer and the RAID", function()
    local capacity = (vfs.getCapacity and vfs.getCapacity("/")) or 0
    add(string.format("computer   %s free of %s", util.formatBytes(vfs.getFreeSpace("/")), util.formatBytes(capacity)))
    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if not disk then return add("RAID       no pool - open Disks and press F", colors.yellow) end
    local usage = disk:usage()
    add(string.format("RAID %-6s %s free, %s usable, %d files, mirror %d",
      disk.name, util.formatBytes(usage.free), util.formatBytes(usage.usable), usage.files, disk.mirror))
  end)

  command("raid", "RAID files: raid ls | cat <f> | put <f> <text> | rm <f>", function(args)
    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if not disk then return add("raid: no pool - open Disks and press F", colors.red) end
    local sub = args[1]
    -- /raid/users/bob/notes.md and users/bob/notes.md both work here.
    if sub ~= "ls" and args[2] then
      local given = raidpath.pool(args[2])
      if given then args[2] = given end
    end
    local function permitted(name)
      if raidaccess.allowed(account, name) then return true end
      add("raid: " .. raidaccess.reason(account, name), colors.red)
      return false
    end
    if sub == "ls" then
      local entries = {}
      for _, entry in ipairs(disk:list()) do
        if raidaccess.allowed(account, entry.path) then entries[#entries + 1] = entry end
      end
      if #entries == 0 then return add("(empty)", colors.gray) end
      for _, entry in ipairs(entries) do
        add(string.format("  %-24s %s", entry.path, util.formatBytes(entry.size)))
      end
    elseif sub == "cat" then
      if not args[2] then return add("raid cat <file>", colors.yellow) end
      if not permitted(args[2]) then return end
      local data, err = disk:read(args[2])
      if not data then return add("raid: " .. tostring(err), colors.red) end
      add(data)
    elseif sub == "put" then
      local name = args[2]
      table.remove(args, 1)
      table.remove(args, 1)
      if not name then return add("raid put <file> <text>", colors.yellow) end
      if not permitted(name) then return end
      local ok, err = disk:write(name, table.concat(args, " "))
      add(ok and ("wrote " .. name) or ("raid: " .. tostring(err)), ok and colors.lime or colors.red)
    elseif sub == "rm" then
      if not args[2] then return add("raid rm <file>", colors.yellow) end
      if not permitted(args[2]) then return end
      local ok, err = disk:delete(args[2])
      add(ok and ("removed " .. args[2]) or ("raid: " .. tostring(err)), ok and colors.lime or colors.red)
    else
      add("usage: raid ls | cat <file> | put <file> <text> | rm <file>", colors.yellow)
    end
  end)

  command("date", "show the in-game date and time", function()
    add(os.date("%Y-%m-%d %H:%M"))
  end)

  command("whoami", "show the signed in account", function()
    add(who .. (account and account.admin and "  (administrator)" or ""))
  end)

  command("users", "list the Slate accounts", function()
    if not ctx.disk then return add("no storage pool", colors.red) end
    for _, user in ipairs(ctx.accounts.list(ctx.disk)) do
      add(string.format("  %-16s %s", user.name, user.admin and "administrator" or "user"))
    end
  end)

  command("mode", "show the session mode", function()
    add("session mode: " .. tostring(ctx.sessionMode or "shell"))
  end)

  command("history", "show the command history", function()
    for index, line in ipairs(history) do
      add(string.format("%4d  %s", index, line), colors.gray)
    end
  end)

  command("clear", "clear the screen", function()
    lines = {}
    scroll = 0
  end)

  command("exit", "leave the console", function()
    running = false
  end)

  -- ---------------------------------------------------------- completion

  local function complete()
    local before = input:sub(1, pos - 1)
    if not before:find("%s") then
      local matches = {}
      for name in pairs(commands) do
        if name:sub(1, #before) == before then matches[#matches + 1] = name end
      end
      table.sort(matches)
      if #matches == 0 then return end
      if #matches == 1 then
        input = matches[1] .. " " .. input:sub(pos)
        pos = #matches[1] + 2
      else
        add(table.concat(matches, "   "), colors.gray)
      end
      return
    end

    local prefix = before:match("([^%s]*)$") or ""
    local head = before:sub(1, #before - #prefix)
    local directory, partial = prefix:match("^(.*/)([^/]*)$")
    if not directory then directory, partial = "", prefix end
    local path = resolve(directory == "" and "." or directory)
    local entries = vfs.list(path)
    if not entries then return end

    local matches = {}
    for _, entry in ipairs(entries) do
      if entry:sub(1, #partial) == partial then
        local candidate = directory .. entry
        if vfs.isDir(vfs.combine(path, entry)) then candidate = candidate .. "/" end
        matches[#matches + 1] = candidate
      end
    end
    table.sort(matches)
    if #matches == 0 then return end
    if #matches == 1 then
      input = head .. matches[1] .. input:sub(pos)
      pos = #head + #matches[1] + 1
    else
      local common = matches[1]
      for index = 2, #matches do
        while #common > 0 and matches[index]:sub(1, #common) ~= common do
          common = common:sub(1, -2)
        end
      end
      if #common > #partial then
        input = head .. common .. input:sub(pos)
        pos = #head + #common + 1
      end
      add(table.concat(matches, "   "), colors.gray)
    end
  end

  local function execute(line)
    local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then return end
    add(prompt() .. trimmed, colors.lime)
    history[#history + 1] = trimmed
    historyIndex = nil

    local words = {}
    for word in trimmed:gmatch("%S+") do words[#words + 1] = word end
    local name = table.remove(words, 1)
    local entry = commands[name]
    if not entry then
      add(name .. ": unknown command - try help", colors.red)
      return
    end
    local ok, err = pcall(entry.run, words)
    if not ok then add("error: " .. tostring(err), colors.red) end
  end

  -- --------------------------------------------------------------- loop

  add("Slate OS console", colors.yellow)
  add("help lists commands, exit leaves, tab completes", colors.gray)
  add("mouse wheel or PgUp/PgDn scrolls back", colors.gray)
  render()

  while running do
    local event, value = os.pullEvent()
    if event == "terminate" then return end
    if event == "key" then
      if value == K.enter then
        execute(input)
        input, pos, scroll = "", 1, 0
      elseif value == K.backspace then
        if pos > 1 then
          input = input:sub(1, pos - 2) .. input:sub(pos)
          pos = pos - 1
        end
      elseif value == K.delete then
        input = input:sub(1, pos - 1) .. input:sub(pos + 1)
      elseif value == K.left then
        pos = math.max(1, pos - 1)
      elseif value == K.right then
        pos = math.min(#input + 1, pos + 1)
      elseif value == K.home then
        pos = 1
      elseif value == K["end"] then
        pos = #input + 1
      elseif value == K.up then
        if #history > 0 then
          if historyIndex == nil then
            draft = input
            historyIndex = #history
          end
          historyIndex = math.max(1, historyIndex - 1)
          input = history[historyIndex]
          pos = #input + 1
        end
      elseif value == K.down then
        if historyIndex then
          historyIndex = historyIndex + 1
          if historyIndex > #history then
            historyIndex = nil
            input = draft
          else
            input = history[historyIndex]
          end
          pos = #input + 1
        end
      elseif value == K.tab then
        complete()
      elseif value == K.pageUp then
        scroll = scroll + math.max(1, select(2, term.getSize()) - 2)
      elseif value == K.pageDown then
        scroll = math.max(0, scroll - math.max(1, select(2, term.getSize()) - 2))
      elseif value == K.escape then
        if input == "" then
          running = false
        else
          input, pos = "", 1
        end
      end
      render()
    elseif event == "mouse_scroll" then
      -- 1 is wheel up: show older lines.
      scroll = scroll + (value > 0 and 3 or -3)
      render()
    elseif event == "char" then
      input = input:sub(1, pos - 1) .. value .. input:sub(pos)
      pos = pos + 1
      scroll = 0
      render()
    elseif event == "term_resize" then
      render()
    end
  end
end

return M
