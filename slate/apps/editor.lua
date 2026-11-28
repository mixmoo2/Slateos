-- slate/apps/editor.lua : text editor with a toggleable Lua coding mode.
--
--   editor.run(ctx)          asks for a file, useful from the menu
--   editor.run(ctx, "/path") opens that file, used by the Files app
--
-- F6 turns the Lua mode on and off: line numbers, syntax colouring and
-- automatic indentation. F7 saves, F4 spellchecks, Esc leaves (asking about
-- unsaved work). F4/F6/F7 are used because Minecraft itself takes F2
-- (screenshot), F3 (debug) and F5 (third person), so those never reach the
-- computer.
local M = {
  name = "Editor",
  description = "edit text and Lua",
  guiWidth = 46,
  guiHeight = 17,
}

local KINDS = {
  keyword = colors.magenta,
  string = colors.yellow,
  comment = colors.gray,
  number = colors.orange,
  operator = colors.lightBlue,
}

function M.run(ctx, openedPath)
  local ui = ctx.ui
  local root = ctx.root or "/slate"
  local textedit = dofile(root .. "/lib/textedit.lua")
  local luasyntax = dofile(root .. "/lib/luasyntax.lua")
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)
  local spelllib = dofile(root .. "/lib/spell.lua")
  local luacomplete = dofile(root .. "/lib/luacomplete.lua")

  local lines = { "" }

  local function readFile(target)
    local handle, err = vfs.open(target, "r")
    if not handle then return nil, err end
    local ok, text = pcall(handle.readAll, handle)
    handle.close()
    if not ok or type(text) ~= "string" then return nil, "the file could not be read" end
    return text
  end

  local function loadInto(target)
    local text, err = readFile(target)
    if text then
      lines = textedit.split(text)
      return true
    end
    -- A file that exists but cannot be read must not be replaced silently.
    if vfs.exists(target) then
      ui.message({ "Could not read this file:", target, "", tostring(err or "") })
      return false
    end
    return true
  end

  local function cleanPath(value)
    value = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if value:sub(1, 1) ~= "/" then value = "/" .. value end
    return value
  end

  local path = cleanPath(openedPath)

  if path then
    if not loadInto(path) then return end
  else
    local entered = ui.prompt("file (/slate/... or /raid/...): ")
    if entered == nil then return end
    path = cleanPath(entered)
    if path and not loadInto(path) then return end
  end

  local luaMode = (not path) or path:lower():match("%.lua$") ~= nil
  local row, col = 1, 1
  local topRow, leftCol = 1, 0
  local modified = false
  local running = true

  local function save()
    local target = path
    if not target then
      target = cleanPath(ui.prompt("save as: "))
      if not target then return false end
    end

    local text = textedit.join(lines)
    local handle, writeErr = vfs.open(target, "w")
    if not handle then
      ui.message({ "Cannot write this file:", target, "", tostring(writeErr or "") })
      return false
    end
    handle.write(text)
    handle.close()
    if vfs.lastWriteError then
      local why = vfs.lastWriteError
      vfs.lastWriteError = nil
      ui.message({ "The file was not saved:", target, "", why })
      return false
    end
    if vfs.getSize(target) ~= #text then
      ui.message({ "The file was not written completely:", target })
      return false
    end

    path = target
    modified = false
    return true
  end

  local checker, checkerErr

  local function ensureChecker()
    if checker then return true end
    checker, checkerErr = spelllib.load(vfs, root .. "/data/words.txt",
      root .. "/data/spell-ignore.txt")
    if checker then return true end
    ui.message({ "Spellcheck is not available.", "", tostring(checkerErr or "") },
      "Spellcheck")
    return false
  end

  local function spellCheck()
    if not ensureChecker() then return end

    while true do
      local issues, stats = spelllib.check(checker, lines)
      if #issues == 0 then
        ui.message({ "No spelling issues found.", "",
          string.format("%d words checked.", stats.words) }, "Spellcheck")
        return
      end

      local width = term.getSize()
      local items = {}
      for index, issue in ipairs(issues) do
        local count = issue.count > 1 and (" x" .. issue.count) or ""
        local label = string.format("%s  %d:%d%s", issue.word,
          issue.line, issue.col, count)
        items[index] = label:sub(1, math.max(1, width - 4))
      end

      local choice = ui.menu("Spellcheck", items,
        string.format("%d word(s)   enter opens   q closes", #issues))
      if not choice then return end

      local issue = issues[choice]
      local suggestions = spelllib.suggest(checker, issue.word, 3)
      local actions = { "Jump to the word" }
      for _, suggestion in ipairs(suggestions) do
        actions[#actions + 1] = "Change to " .. suggestion
      end
      actions[#actions + 1] = "Add to dictionary"
      actions[#actions + 1] = "Ignore for now"

      local action = ui.menu("Spell: " .. issue.word, actions,
        string.format("%d:%d", issue.line, issue.col))
      if action == 1 then
        row = math.max(1, math.min(#lines, issue.line))
        col = math.max(1, math.min(#(lines[row] or "") + 1, issue.col))
        return

      elseif action and action >= 2 and action <= 1 + #suggestions then
        local replacement = suggestions[action - 1]
        if issue.token and issue.token:sub(1, 1):match("%u") then
          replacement = replacement:sub(1, 1):upper() .. replacement:sub(2)
        end

        local lineText = lines[issue.line] or ""
        local start = issue.col
        local ending = start + issue.length - 1
        if lineText:sub(start, ending):lower() ~= issue.word then
          local found = lineText:lower():find(issue.word, 1, true)
          if found then start, ending = found, found + issue.length - 1 end
        end
        if lineText:sub(start, ending):lower() == issue.word then
          lines[issue.line] = lineText:sub(1, start - 1) .. replacement
            .. lineText:sub(ending + 1)
          row, col = issue.line, start + #replacement
          modified = true
        end

      elseif action == #actions then
        checker.ignore[issue.word] = true

      elseif action == #actions - 1 then
        local ok, why = spelllib.addIgnore(checker, issue.word)
        if not ok then
          ui.message({ "Could not add that word.", "", tostring(why or "") },
            "Spellcheck")
        end
      end
    end
  end

  local function tabComplete()
    if not luaMode then return false end

    local text = lines[row] or ""
    local from = col
    while from > 1 and text:sub(from - 1, from - 1):match("[%w_]") do
      from = from - 1
    end
    local prefix = text:sub(from, col - 1)
    if #prefix < 3 then return false end

    local after = col
    while after <= #text and text:sub(after, after):match("[%w_]") do
      after = after + 1
    end
    local current = text:sub(from, after - 1)
    local choices = luacomplete.candidates(prefix, lines, current)
    if #choices == 0 then return false end

    -- Extend to the shared part first; a second Tab opens the menu.
    local common = luacomplete.commonPrefix(choices)
    if #common > #prefix then
      lines[row] = text:sub(1, from - 1) .. common .. text:sub(after)
      col = from + #common
      modified = true
      return true
    end

    local choice = ui.menu("Complete: " .. prefix, choices,
      "enter inserts   q cancels")
    if not choice then return true end
    local value = choices[choice]
    lines[row] = text:sub(1, from - 1) .. value .. text:sub(after)
    col = from + #value
    modified = true
    return true
  end

  local function draw()
    local width, height = term.getSize()
    if height < 4 then return end

    local gutter = luaMode and (#tostring(#lines) + 1) or 0
    local viewRows = height - 2
    local contentWidth = math.max(1, width - gutter)

    if row < topRow then topRow = row end
    if row > topRow + viewRows - 1 then topRow = row - viewRows + 1 end
    if topRow < 1 then topRow = 1 end
    if col - 1 < leftCol then leftCol = col - 1 end
    if col - 1 - leftCol >= contentWidth then leftCol = col - 1 - contentWidth + 1 end
    if leftCol < 0 then leftCol = 0 end

    term.setBackgroundColor(colors.black)
    term.clear()

    -- header: file name, modified marker, mode badge
    term.setCursorPos(1, 1)
    term.setBackgroundColor(colors.gray)
    term.setTextColor(colors.white)
    term.clearLine()
    local title = (path or "(new file)") .. (modified and " *" or "")
    term.write(title:sub(1, math.max(1, width - 9)))
    local badge = luaMode and " LUA " or " TEXT "
    if #badge <= width then
      term.setCursorPos(width - #badge + 1, 1)
      term.setBackgroundColor(luaMode and colors.blue or colors.lightGray)
      term.write(badge)
    end

    -- Replay the lines above the viewport so a long comment or string that
    -- started off screen is still coloured correctly.
    local state = {}
    for lineIndex = 1, topRow - 1 do
      local _, carried = luasyntax.scan(lines[lineIndex] or "", state)
      state = carried
    end

    for offset = 0, viewRows - 1 do
      local lineIndex = topRow + offset
      local text = lines[lineIndex]
      local screenRow = 2 + offset
      if text then
        if luaMode then
          local number = tostring(lineIndex)
          term.setCursorPos(1, screenRow)
          term.setBackgroundColor(colors.black)
          term.setTextColor(colors.gray)
          term.write(string.rep(" ", math.max(0, gutter - 1 - #number)) .. number .. " ")
        end

        local spans
        spans, state = luasyntax.scan(text, state)
        local colours = {}
        for _, span in ipairs(spans) do
          local colour = KINDS[span.kind] or colors.white
          for index = span.from, math.min(span.to, #text) do
            colours[index] = colour
          end
        end

        term.setCursorPos(gutter + 1, screenRow)
        term.setBackgroundColor(colors.black)
        local current
        local buffer = {}
        local function flush()
          if current and #buffer > 0 then
            term.setTextColor(current)
            term.write(table.concat(buffer))
            buffer = {}
          end
        end
        for column = 1, contentWidth do
          local index = leftCol + column
          local char = text:sub(index, index)
          if char == "" then char = " " end
          local colour = colours[index] or colors.white
          if colour ~= current then
            flush()
            current = colour
          end
          buffer[#buffer + 1] = char
        end
        flush()
      end
    end

    term.setCursorPos(1, height)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.gray)
    term.clearLine()
    local status = string.format("%d:%d  F6 lua %s  F7 save  F4 spell  Esc",
      row, col, luaMode and "on" or "off")
    term.write(status:sub(1, width))

    term.setCursorBlink(true)
    local cursorX = math.max(1, math.min(width, gutter + col - leftCol))
    term.setCursorPos(cursorX, 2 + math.max(0, math.min(viewRows - 1, row - topRow)))
  end

  local function clampColumn()
    col = math.max(1, math.min(col, #(lines[row] or "") + 1))
  end

  local function pageStep()
    local _, height = term.getSize()
    return math.max(1, height - 4)
  end

  while running do
    draw()
    local event, value, x, y = os.pullEvent()
    if event == "terminate" then return end

    if event == "char" then
      row, col = textedit.insert(lines, row, col, value)
      modified = true

    elseif event == "paste" then
      row, col = textedit.insert(lines, row, col, tostring(value or ""))
      modified = true

    elseif event == "key" then
      local key = value
      if key == ui.keys.enter then
        local indent = luaMode and textedit.autoIndent(lines[row]) or ""
        row, col = textedit.newline(lines, row, col, indent)
        modified = true
      elseif key == ui.keys.backspace then
        row, col = textedit.backspace(lines, row, col)
        modified = true
      elseif key == ui.keys.delete then
        row, col = textedit.delete(lines, row, col)
        modified = true
      elseif key == ui.keys.left then
        if col > 1 then
          col = col - 1
        elseif row > 1 then
          row, col = row - 1, #lines[row - 1] + 1
        end
      elseif key == ui.keys.right then
        if col <= #lines[row] then
          col = col + 1
        elseif row < #lines then
          row, col = row + 1, 1
        end
      elseif key == ui.keys.up then
        row = math.max(1, row - 1)
        clampColumn()
      elseif key == ui.keys.down then
        row = math.min(#lines, row + 1)
        clampColumn()
      elseif key == ui.keys.pageUp then
        row = math.max(1, row - pageStep())
        clampColumn()
      elseif key == ui.keys.pageDown then
        row = math.min(#lines, row + pageStep())
        clampColumn()
      elseif key == ui.keys.home then
        col = 1
      elseif key == ui.keys["end"] then
        col = #lines[row] + 1
      elseif key == ui.keys.tab then
        if not (luaMode and tabComplete()) then
          local spaces = luaMode and "  " or "    "
          row, col = textedit.insert(lines, row, col, spaces)
          modified = true
        end
      elseif key == ui.keys.f6 or key == ui.keys.f2 then
        luaMode = not luaMode
        leftCol = 0
      elseif key == ui.keys.f7 or key == ui.keys.f5 then
        save()
      elseif key == ui.keys.f4 then
        spellCheck()
      elseif key == ui.keys.escape or key == ui.keys.q then
        if modified then
          local choice = ui.menu("Unsaved changes", { "Save and close", "Discard changes", "Keep editing" })
          if choice == 1 then
            if save() then running = false end
          elseif choice == 2 then
            running = false
          end
        else
          running = false
        end
      end

    elseif event == "mouse_click" then
      local width, height = term.getSize()
      local gutter = luaMode and (#tostring(#lines) + 1) or 0
      if y >= 2 and y <= height - 1 then
        row = math.max(1, math.min(#lines, topRow + (y - 2)))
        col = math.max(1, math.min(#lines[row] + 1, leftCol + (x - gutter)))
      end

    elseif event == "mouse_scroll" then
      -- The wheel scrolls the text, three lines a notch.
      local step = (value == 1) and -3 or 3
      row = math.max(1, math.min(#lines, row + step))
      clampColumn()

    elseif event == "term_resize" then
      -- the next draw re-wraps and re-scrolls
    end
  end

  term.setCursorBlink(false)
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
end

return M
