-- slate/lib/gui.lua : the Slate OS desktop and window manager.
--
-- Apps keep using `term` and `os.pullEvent`; while a window is running those
-- are proxied to that window's in-memory screen, so the same app runs in a
-- window without any changes.
--
--   local gui = dofile("slate/lib/gui.lua")(screen)
--   local outcome = gui.run(ctx)   -- "logout" / "shutdown" / "switch"

return function(screen)
  local gui = {}

  local TERM_METHODS = {
    "write", "clear", "clearLine", "setCursorPos", "getCursorPos",
    "setTextColor", "getTextColor", "setBackgroundColor", "getBackgroundColor",
    "getSize", "isColor", "setCursorBlink", "scroll", "getLine",
  }

  -- Only ASCII is used for the desktop chrome: box drawing characters are
  -- missing from some terminal font packs and render as stray letters.
  local ACCENTS = {
    blue = { edge = colors.lightBlue, bar = colors.blue },
    purple = { edge = colors.magenta, bar = colors.purple },
    green = { edge = colors.lime, bar = colors.green },
    orange = { edge = colors.orange, bar = colors.orange },
  }

  local BACKGROUNDS = {
    black = colors.black,
    navy = colors.blue,
    forest = colors.green,
  }

  -- One of these per window: the normal terminal methods, drawing into that
  -- window's buffer, plus `native` and `redirect` so it behaves like a terminal
  -- everywhere. It only becomes the global `term` while its own app is running
  -- (see WM:resume), so the real terminal is always in place when the window
  -- manager draws or when the program returns to the shell.
  local function windowTerm(surface, realTerm)
    local proxy = {}
    for _, name in ipairs(TERM_METHODS) do
      proxy[name] = function(...) return surface[name](surface, ...) end
    end
    proxy.native = function() return realTerm.native and realTerm.native() end
    proxy.redirect = function(target) return realTerm.redirect and realTerm.redirect(target) end
    return proxy
  end

  -- Five values, because some events carry that many (a modem message is
  -- side, channel, reply channel, message, distance).
  function gui.pullEvent(filter)
    while true do
      local event, a, b, c, d = coroutine.yield("pull")
      if filter == nil or event == filter then return event, a, b, c, d end
    end
  end

  function gui.pullEventRaw()
    return coroutine.yield("pull")
  end

  local WM = {}
  WM.__index = WM

  local function clamp(value, low, high)
    if high < low then return low end
    return math.max(low, math.min(value, high))
  end

  -- Lay out the task buttons that fit in `room` columns starting at `offset`.
  -- Returns the offset really used and the buttons, whose x1/x2 are relative
  -- to the strip. Scrolling never stops past the last page, so the strip
  -- cannot scroll into empty space; nothing is ever dropped.
  function gui.fitTasks(labels, room, offset)
    if #labels == 0 or room < 1 then return 1, {} end

    local function layout(start)
      local buttons, cursor = {}, 1
      for index = start, #labels do
        local width = #labels[index]
        if cursor + width - 1 > room then break end
        buttons[#buttons + 1] = { index = index, x1 = cursor, x2 = cursor + width - 1 }
        cursor = cursor + width + 1
      end
      return buttons
    end

    offset = clamp(tonumber(offset) or 1, 1, #labels)
    local maxOffset = #labels
    for start = 1, #labels do
      local page = layout(start)
      if page[#page] and page[#page].index == #labels then
        maxOffset = start
        break
      end
    end
    if offset > maxOffset then offset = maxOffset end
    return offset, layout(offset)
  end

  local function truncate(text, width)
    text = tostring(text or "")
    if #text <= width then return text end
    if width <= 0 then return "" end
    return text:sub(1, width)
  end

  -- ------------------------------------------------------------ lifecycle

  function WM:setup(ctx)
    self.ctx = ctx
    self.width, self.height = term.getSize()
    self.frame = screen.new(self.width, self.height)
    self.windows = {}
    self.dirty = true
    self.menuOpen = false
    self.menuIndex = 1
    self.menuTop = 1
    self.menuItems = {}
    self.menuRects = {}
    self.shortcutRects = {}
    self.drag = nil
    self.outcome = nil
    self.clockTimer = os.startTimer(30)
    self.poolLine = ""
    self.taskOffset = 1
    self.taskButtons = {}
    self.taskArrows = nil

    self.realTerm = term

    local disk = select(1, ctx.pool.open(ctx.config.poolName))
    if disk then
      local usage = disk:usage()
      self.poolLine = string.format("RAID %d files, %s free, mirror %d",
        usage.files, ctx.util.formatBytes(usage.free), disk.mirror)
    end

    ctx.settingsChanged = false
    -- Apps in windows skip their own blue title bar: the window has one.
    if ctx.ui then ctx.ui.inWindow = true end
    self:loadConfig()

    self.apps = (ctx.applist and ctx.applist(ctx)) or {}

    -- Lets an app open another one in its own window (Files -> Editor).
    ctx.openWindow = function(key, arg)
      local app = self:findApp(key)
      if app then self:launch(app, arg) end
    end

    -- The Store installs and removes apps while the desktop is running.
    ctx.reloadApps = function()
      self.apps = (ctx.applist and ctx.applist(ctx)) or {}
    end

    -- Settings can ask for the desktop to be repainted straight away.
    ctx.redrawDesktop = function()
      ctx.settingsChanged = false
      self:loadConfig()
      self.taskOffset = 1
      self.dirty = true
    end
  end

  -- Load the signed in account's own settings file. Never shared between
  -- accounts: the file is named after the account and records its owner.
  function WM:loadConfig()
    local config = self.ctx.userconfig
    self.config = (config and self.ctx.account
      and config.load(self.ctx.disk, self.ctx.account.key))
      or (config and config.defaults())
      or { shortcuts = {}, clock24 = true, background = "black", header = true, accent = "blue" }
    self.accent = ACCENTS[self.config.accent] or ACCENTS.blue
    self.headerRows = self.config.header and 4 or 2
  end

  function gui.run(ctx)
    local self = setmetatable({}, WM)
    local ok, err = pcall(function()
      self:setup(ctx)
      self:loop()
    end)

    if ctx.openWindow then ctx.openWindow = nil end
    if ctx.reloadApps then ctx.reloadApps = nil end
    if ctx.redrawDesktop then ctx.redrawDesktop = nil end
    if ctx.ui then ctx.ui.inWindow = false end
    if self.realTerm then term = self.realTerm end
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    if term.setCursorBlink then term.setCursorBlink(false) end
    term.clear()
    term.setCursorPos(1, 1)

    if not ok then error(err, 0) end
    return self.outcome
  end

  function WM:loop()
    self:render()
    while not self.outcome do
      local event, a, b, c, d = os.pullEventRaw()
      if event == "terminate" then
        self.outcome = "logout"
      elseif event == "mouse_click" then
        self:onClick(a, b, c)
      elseif event == "mouse_drag" then
        self:onDrag(a, b, c)
      elseif event == "mouse_up" then
        self.drag = nil
      elseif event == "key" then
        self:onKey(a)
      elseif event == "mouse_scroll" then
        if self.menuOpen then
          -- The start menu scrolls with the wheel like any other list.
          self:moveMenu(a == 1 and -1 or 1)
        elseif c == self.height and self.taskArrows then
          self:scrollTasks(a == 1 and -1 or 1)
        else
          -- Scroll the window under the pointer, not just the focused one.
          local win = self:windowUnder(b, c) or self:top()
          if win then self:resume(win, event, a, b - win.x, c - win.y) end
        end
      elseif event == "char" or event == "paste" then
        local win = self:top()
        if win then self:resume(win, event, a, b, c) end
      else
        -- Peripheral events (modem messages, timers...) can carry a fifth
        -- value; pass everything through so the Web apps can hear the network.
        -- Even a minimised window hears the network and its own timers, so a
        -- minimised Slate Server goes on hosting. It draws into its hidden
        -- screen; the desktop simply does not show it.
        for _, win in ipairs(self.windows) do
          self:resume(win, event, a, b, c, d)
        end
      end
      if event == "timer" and a == self.clockTimer then
        self.clockTimer = os.startTimer(30)
      end
      -- Settings saved by the app while it is open apply on this pass.
      if self.ctx.settingsChanged then
        self.ctx.settingsChanged = false
        self:loadConfig()
      end
      self.dirty = true
      self:render()
    end
  end

  -- -------------------------------------------------------------- windows

  function WM:top()
    for index = #self.windows, 1, -1 do
      if not self.windows[index].minimized then return self.windows[index] end
    end
  end

  function WM:windowUnder(x, y)
    for index = #self.windows, 1, -1 do
      local win = self.windows[index]
      if not win.minimized and x >= win.x and x < win.x + win.w and y >= win.y and y < win.y + win.h then
        return win
      end
    end
  end

  function WM:focus(win)
    if not win then return end
    win.minimized = false
    for index, other in ipairs(self.windows) do
      if other == win then
        table.remove(self.windows, index)
        break
      end
    end
    self.windows[#self.windows + 1] = win
    self.dirty = true
  end

  function WM:remove(win)
    for index, other in ipairs(self.windows) do
      if other == win then
        table.remove(self.windows, index)
        break
      end
    end
    win.co = nil
    -- An app may have formatted or grown the pool; later windows need the
    -- current index, not the one from before it ran.
    self.ctx.disk = self.ctx.pool.open(self.ctx.config.poolName) or self.ctx.disk
    self.dirty = true
  end

  function WM:resume(win, ...)
    if not win or not win.co then return end
    if coroutine.status(win.co) == "dead" then return end
    -- Swap the window's terminal in for the slice in which the app runs, then
    -- put the real one back before anything else touches the screen.
    local realTerm, realPull, realPullRaw = term, os.pullEvent, os.pullEventRaw
    term = win.term
    os.pullEvent = gui.pullEvent
    os.pullEventRaw = gui.pullEventRaw
    local ok, err = coroutine.resume(win.co, ...)
    term, os.pullEvent, os.pullEventRaw = realTerm, realPull, realPullRaw
    if not ok then
      win.co = nil
      win.screen:setBackgroundColor(colors.black)
      win.screen:clear()
      win.screen:setTextColor(colors.red)
      win.screen:setCursorPos(1, 1)
      win.screen:write("this app crashed:\n" .. tostring(err))
    elseif coroutine.status(win.co) == "dead" then
      self:remove(win)
    end
    self.dirty = true
  end

  function WM:close(win)
    if win.closing then return end
    win.closing = true
    for _ = 1, 4 do
      if not win.co or coroutine.status(win.co) == "dead" then break end
      self:resume(win, "key", 1)
    end
    self:remove(win)
  end

  function WM:minimize(win)
    if not win then return end
    win.minimized = true
    self.dirty = true
  end

  function WM:toggleFullscreen(win)
    if not win then return end
    if win.fullscreen then
      win.x, win.y, win.w, win.h = win.saved.x, win.saved.y, win.saved.w, win.saved.h
      win.saved = nil
      win.fullscreen = false
    else
      win.saved = { x = win.x, y = win.y, w = win.w, h = win.h }
      win.x, win.y = 1, 1
      win.w, win.h = self.width, self.height - 1
      win.fullscreen = true
    end
    win.screen:resize(win.w - 2, win.h - 2)
    self:focus(win)
  end

  function WM:launch(app, arg)
    if not app then return end
    self.ctx.disk = self.ctx.pool.open(self.ctx.config.poolName) or self.ctx.disk
    local width = math.min(app.guiWidth or 38, self.width)
    local height = math.min(app.guiHeight or 15, self.height - 1)
    if width < 10 then width = self.width end
    if height < 5 then height = self.height - 1 end
    local offset = (#self.windows % 5) * 2
    local x = clamp(3 + offset, 1, self.width - width + 1)
    local y = clamp(2 + (#self.windows % 3), 1, self.height - height)

    local win = {
      title = app.name,
      app = app,
      screen = screen.new(width - 2, height - 2),
      x = x, y = y, w = width, h = height,
      minimized = false,
      fullscreen = false,
      co = coroutine.create(function() app.run(self.ctx, arg) end),
    }
    win.term = windowTerm(win.screen, self.realTerm)
    self.windows[#self.windows + 1] = win
    self.menuOpen = false
    self:focus(win)
    self:resume(win)
  end

  function WM:findApp(key)
    for _, app in ipairs(self.apps) do
      if app.key == key then return app end
    end
  end

  -- ----------------------------------------------------------------- menu

  function WM:menuEntries()
    local entries = {}
    for _, app in ipairs(self.apps) do
      entries[#entries + 1] = {
        kind = "app",
        label = tostring(app.name),
        hint = tostring(app.description or ""),
        action = function() self:launch(app) end,
      }
    end

    -- Pin the app you were just using straight from the menu.
    local focused = self:top()
    if focused and focused.app and self.ctx.userconfig and self.ctx.account then
      local config = self.ctx.userconfig
      local key = focused.app.key
      local pinned = config.hasShortcut(self.config, key)
      entries[#entries + 1] = {
        kind = "action",
        label = (pinned and "Remove " or "Add ") .. focused.app.name .. " shortcut",
        hint = "desktop",
        action = function()
          if pinned then
            config.removeShortcut(self.config, key)
          else
            config.addShortcut(self.config, key)
          end
          config.save(self.ctx.disk, self.ctx.account.key, self.config)
          self.dirty = true
        end,
      }
    end

    entries[#entries + 1] = { kind = "sep" }
    entries[#entries + 1] = {
      kind = "action", label = "Shell mode", hint = "full screen menu",
      action = function() self.outcome = "mode" end,
    }
    entries[#entries + 1] = {
      kind = "action", label = "Sign out", hint = "",
      action = function() self.outcome = "logout" end,
    }
    entries[#entries + 1] = {
      kind = "action", label = "Shut down", hint = "",
      action = function() self.outcome = "shutdown" end,
    }
    return entries
  end

  function WM:openMenu()
    self.menuItems = self:menuEntries()
    -- Reopen on the row you left, not back at the top. Separators and a
    -- shorter menu both fall back to the first row.
    local index = clamp(self.menuIndex or 1, 1, math.max(1, #self.menuItems))
    if not self.menuItems[index] or self.menuItems[index].kind == "sep" then index = 1 end
    self.menuIndex = index
    self.menuTop = 1
    self.menuOpen = true
    self.dirty = true
  end

  -- Move the menu selection, skipping the separator rows.
  function WM:moveMenu(step)
    local count = #self.menuItems
    if count == 0 then return end
    local index = self.menuIndex
    for _ = 1, count do
      index = ((index - 1 + step) % count) + 1
      if self.menuItems[index].kind ~= "sep" then break end
    end
    self.menuIndex = index
  end

  function WM:onKey(code)
    local K = self.ctx.ui.keys
    if self.menuOpen then
      if code == K.up then
        self:moveMenu(-1)
      elseif code == K.down then
        self:moveMenu(1)
      elseif code == K.enter then
        local entry = self.menuItems[self.menuIndex]
        if entry and entry.action then
          self.menuOpen = false
          entry.action()
        end
      elseif code == K.escape or code == K.f9 then
        self.menuOpen = false
      end
      self.dirty = true
      return
    end

    local win = self:top()
    if code == K.f9 then
      self:openMenu()
    elseif code == K.f10 and win then
      self:close(win)
    elseif (code == K.f8 or code == K.f11) and win then
      self:minimize(win)
    elseif code == K.f12 and win then
      self:toggleFullscreen(win)
    elseif win then
      self:resume(win, "key", code)
    end
  end

  -- ---------------------------------------------------------------- mouse

  -- One notch of the taskbar moves one window; so do the arrow buttons.
  function WM:scrollTasks(step)
    if #self.windows == 0 then return end
    local offset = clamp((self.taskOffset or 1) + step, 1, #self.windows)
    if offset ~= self.taskOffset then
      self.taskOffset = offset
      self.dirty = true
    end
  end

  function WM:onClick(button, x, y)
    if button ~= 1 then return end

    if self.menuOpen then
      for _, item in ipairs(self.menuRects) do
        if y == item.y and x >= item.x1 and x <= item.x2 then
          self.menuOpen = false
          item.entry.action()
          return
        end
      end
      self.menuOpen = false
      return
    end

    if y == self.height and self.slateButton then
      if x >= self.slateButton.x1 and x <= self.slateButton.x2 then
        self:openMenu()
        return
      end
      for _, arrow in ipairs(self.taskArrows or {}) do
        if arrow.on and x >= arrow.x1 and x <= arrow.x2 then
          self:scrollTasks(arrow.dir)
          return
        end
      end
      for _, task in ipairs(self.taskButtons or {}) do
        if x >= task.x1 and x <= task.x2 then
          self:focus(task.win)
          return
        end
      end
      return
    end

    for index = #self.windows, 1, -1 do
      local win = self.windows[index]
      if not win.minimized and x >= win.x and x < win.x + win.w and y >= win.y and y < win.y + win.h then
        self:focus(win)
        if y == win.y then
          if x >= win.x + win.w - 4 and x <= win.x + win.w - 2 then
            self:close(win)
          elseif x >= win.x + win.w - 12 and x <= win.x + win.w - 10 then
            self:minimize(win)
          elseif x >= win.x + win.w - 8 and x <= win.x + win.w - 6 then
            self:toggleFullscreen(win)
          else
            self.drag = { win = win, dx = x - win.x, dy = y - win.y }
          end
        else
          local lx, ly = x - win.x, y - win.y
          if lx >= 1 and ly >= 1 then
            self:resume(win, "mouse_click", button, lx, ly)
          end
        end
        return
      end
    end

    for _, rect in ipairs(self.shortcutRects or {}) do
      if x >= rect.x1 and x <= rect.x2 and y >= rect.y1 and y <= rect.y2 then
        local app = self:findApp(rect.key)
        if app then self:launch(app) end
        return
      end
    end
  end

  function WM:onDrag(button, x, y)
    if button ~= 1 or not self.drag then return end
    local win = self.drag.win
    if win.fullscreen then return end
    win.x = clamp(x - self.drag.dx, 1, self.width - win.w + 1)
    win.y = clamp(y - self.drag.dy, 1, self.height - 1 - win.h + 1)
    self.dirty = true
  end

  -- --------------------------------------------------------------- render

  function WM:put(x, y, text, fg, bg)
    if x < 1 or y < 1 or x > self.width or y > self.height then return end
    self.frame:setCell(x, y, text, fg, bg)
  end

  function WM:writeAt(x, y, text, fg, bg)
    for index = 1, #text do
      self:put(x + index - 1, y, text:sub(index, index), fg, bg)
    end
  end

  function WM:drawWindow(win)
    local x, y, w, h = win.x, win.y, win.w, win.h
    local focused = self:top() == win
    local edge = focused and self.accent.edge or colors.gray
    local barBg = focused and self.accent.bar or colors.gray

    -- Title bar: one clean bar with the name on the left and the buttons on
    -- the right, then '+' corners so the frame reads as a rectangle.
    for index = 1, w - 2 do self:put(x + index, y, " ", colors.white, barBg) end
    self:put(x, y, "+", edge, barBg)
    self:put(x + w - 1, y, "+", edge, barBg)
    self:writeAt(x + 2, y, truncate(win.title, math.max(1, w - 13)), colors.white, barBg)
    self:writeAt(x + w - 12, y, "[-]", colors.white, barBg)          -- minimise
    self:writeAt(x + w - 8, y, win.fullscreen and "[o]" or "[+]", colors.white, barBg)
    self:writeAt(x + w - 4, y, "[x]", colors.white, barBg)

    for row = 1, h - 2 do
      self:put(x, y + row, "|", edge, colors.black)
      self:put(x + w - 1, y + row, "|", edge, colors.black)
      for col = 1, w - 2 do
        local char, fg, bg = win.screen:cell(col, row)
        self:put(x + col, y + row, char, fg, bg)
      end
    end

    self:writeAt(x, y + h - 1, "+" .. string.rep("-", w - 2) .. "+", edge, colors.black)
  end

  function WM:drawTaskbar()
    local y = self.height
    for x = 1, self.width do self:put(x, y, " ", colors.white, colors.gray) end

    local slate = " Slate "
    self:writeAt(1, y, slate, colors.black, colors.lightGray)
    self.slateButton = { x1 = 1, x2 = #slate }

    local clock = self:clock()
    local clockX = self.width - #clock + 1
    self:writeAt(clockX, y, clock, colors.white, colors.gray)

    self.taskButtons = {}
    self.taskArrows = nil

    -- The strip runs from the Slate button to the clock. When the windows do
    -- not all fit it scrolls instead of dropping them, with a < or > button on
    -- either side that still has more.
    local stripLeft = #slate + 2
    local stripRight = clockX - 2
    local room = stripRight - stripLeft + 1

    local function makeLabels(maxWidth)
      local labels, needed = {}, 0
      for index, win in ipairs(self.windows) do
        labels[index] = " " .. truncate(win.title, math.max(1, maxWidth - 2)) .. " "
        needed = needed + #labels[index] + 1
      end
      return labels, math.max(0, needed - 1)
    end

    local widest = math.max(3, math.min(11, room))
    local labels, needed = makeLabels(widest)
    local arrows = needed > room and room >= widest + 6
    if arrows then room = room - 6 end
    widest = math.max(3, math.min(11, room))
    labels = makeLabels(widest)

    local offset, buttons = gui.fitTasks(labels, math.max(1, room), self.taskOffset or 1)
    self.taskOffset = offset

    local taskLeft = stripLeft + (arrows and 3 or 0)
    if arrows then
      local rightOn = #buttons > 0 and buttons[#buttons].index < #self.windows
      local function arrow(col, text, on)
        self:writeAt(col, y, text, on and colors.black or colors.gray,
          on and colors.lightGray or colors.gray)
      end
      arrow(stripLeft, " < ", offset > 1)
      arrow(stripRight - 2, " > ", rightOn)
      self.taskArrows = {
        { x1 = stripLeft, x2 = stripLeft + 2, dir = -1, on = offset > 1 },
        { x1 = stripRight - 2, x2 = stripRight, dir = 1, on = rightOn },
      }
    end

    for _, button in ipairs(buttons) do
      local win = self.windows[button.index]
      local label = labels[button.index]
      local x = taskLeft + button.x1 - 1
      local active = win == self:top() and not win.minimized
      self:writeAt(x, y, label, colors.white, active and colors.blue or colors.black)
      self.taskButtons[#self.taskButtons + 1] = { x1 = x, x2 = x + #label - 1, win = win }
    end
  end

  function WM:clock()
    local format = self.config.clock24 and "%H:%M" or "%I:%M %p"
    local ok, value = pcall(os.date, format)
    if ok and type(value) == "string" then return value end
    return os.date("%H:%M")
  end

  -- Desktop shortcuts: one bordered tile per pinned app, in a grid.
  function WM:drawShortcuts()
    self.shortcutRects = {}
    local apps = {}
    for _, key in ipairs(self.config.shortcuts or {}) do
      local app = self:findApp(key)
      if app then apps[#apps + 1] = app end
    end
    if #apps == 0 then return end

    local tileWidth = math.min(18, math.max(12, math.floor((self.width - 3) / 3)))
    local columns = math.max(1, math.floor((self.width - 2) / (tileWidth + 1)))
    local top = self.headerRows + 2
    for index, app in ipairs(apps) do
      local column = (index - 1) % columns
      local row = math.floor((index - 1) / columns)
      local x = 2 + column * (tileWidth + 1)
      local y = top + row * 3
      if y + 2 <= self.height - 1 then
        self:drawTile(app, x, y, tileWidth)
      end
    end
  end

  -- Shortcut tiles take the desktop's own background colour, border included,
  -- so they sit on the wallpaper instead of cutting black boxes into it.
  function WM:drawTile(app, x, y, width)
    local edge = self.accent.edge
    local bg = BACKGROUNDS[self.config.background] or colors.black
    self:writeAt(x, y, "+" .. string.rep("-", width - 2) .. "+", bg, bg)
    self:put(x, y + 1, "|", bg, bg)
    for col = 1, width - 2 do self:put(x + col, y + 1, " ", colors.white, bg) end
    self:writeAt(x + 2, y + 1, ">", edge, bg)
    self:writeAt(x + 4, y + 1, truncate(app.name, width - 6), colors.white, bg)
    self:put(x + width - 1, y + 1, "|", bg, bg)
    self:writeAt(x, y + 2, "+" .. string.rep("-", width - 2) .. "+", bg, bg)
    self.shortcutRects[#self.shortcutRects + 1] = {
      x1 = x, x2 = x + width - 1, y1 = y, y2 = y + 2, key = app.key,
    }
  end

  function WM:drawMenu()
    local entries = self.menuItems
    local width = math.min(44, self.width)
    local room = math.max(5, self.height - 2)          -- above the taskbar
    local visible = math.max(1, math.min(#entries, room - 4))
    local height = visible + 4
    local x = 1
    local y = math.max(1, self.height - height)

    local edge, bar = self.accent.edge, self.accent.bar
    local maxTop = math.max(1, #entries - visible + 1)
    if self.menuIndex < self.menuTop then self.menuTop = self.menuIndex end
    if self.menuIndex > self.menuTop + visible - 1 then self.menuTop = self.menuIndex - visible + 1 end
    if self.menuTop < 1 then self.menuTop = 1 end
    if self.menuTop > maxTop then self.menuTop = maxTop end

    -- top border and title bar
    self:writeAt(x, y, "+" .. string.rep("-", width - 2) .. "+", edge, colors.black)
    for col = 1, width - 2 do self:put(x + col, y + 1, " ", colors.white, bar) end
    self:put(x, y + 1, "|", edge, bar)
    self:put(x + width - 1, y + 1, "|", edge, bar)
    self:writeAt(x + 2, y + 1, "Slate OS", colors.white, bar)
    local clock = self:clock()
    if width - 4 - #clock >= 4 then
      self:writeAt(x + width - 1 - #clock, y + 1, clock, colors.white, bar)
    end
    self:writeAt(x, y + 2, "+" .. string.rep("-", width - 2) .. "+", colors.gray, colors.black)

    self.menuRects = {}
    for offset = 0, visible - 1 do
      local index = self.menuTop + offset
      local entry = entries[index]
      local row = y + 3 + offset
      self:put(x, row, "|", edge, colors.black)
      self:put(x + width - 1, row, "|", edge, colors.black)
      if entry.kind == "sep" then
        self:writeAt(x + 1, row, string.rep("-", width - 2), colors.gray, colors.black)
      else
        local active = index == self.menuIndex
        local fg = active and colors.black or colors.white
        local bg = active and colors.yellow or colors.black
        for col = 1, width - 2 do self:put(x + col, row, " ", fg, bg) end
        local label = truncate(entry.label, width - 6)
        self:writeAt(x + 3, row, label, fg, bg)
        local hint = tostring(entry.hint or "")
        local space = width - 9 - #label
        if hint ~= "" and space >= 8 then
          if #hint > space then
            hint = hint:sub(1, space - 2)
            local wordEnd = hint:match("^(.*)%s")
            if wordEnd and #wordEnd > 0 then hint = wordEnd end
            hint = hint .. ".."
          end
          self:writeAt(x + width - 2 - #hint, row, hint, active and colors.black or colors.gray, bg)
        end
        self.menuRects[#self.menuRects + 1] = {
          x1 = x + 1, x2 = x + width - 2, y = row, entry = entry,
        }
      end
    end

    self:writeAt(x, y + height - 1, "+" .. string.rep("-", width - 2) .. "+", edge, colors.black)
  end

  function WM:blit()
    local realTerm = self.realTerm
    for y = 1, self.height do
      local x = 1
      while x <= self.width do
        local _, fg, bg = self.frame:cell(x, y)
        local run = {}
        while x <= self.width do
          local char, cfg, cbg = self.frame:cell(x, y)
          if cfg ~= fg or cbg ~= bg then break end
          run[#run + 1] = char
          x = x + 1
        end
        realTerm.setCursorPos(x - #run, y)
        realTerm.setTextColor(fg)
        realTerm.setBackgroundColor(bg)
        realTerm.write(table.concat(run))
      end
    end

    local win = self:top()
    if win then
      realTerm.setCursorPos(win.x + win.screen.x, win.y + win.screen.y)
      if realTerm.setCursorBlink then realTerm.setCursorBlink(true) end
    else
      if realTerm.setCursorBlink then realTerm.setCursorBlink(false) end
      realTerm.setCursorPos(1, 1)
    end
  end

  -- A painting chosen in Settings becomes the desktop picture. It is drawn
  -- below the header and above the taskbar, so the chrome stays readable.
  function WM:drawWallpaper()
    local path = self.config.wallpaper
    if type(path) ~= "string" or path == "" then return end
    local key = tostring(self.ctx.account and self.ctx.account.key or "")
    local own = "users/" .. key .. "/"
    if path:sub(1, #own) ~= own and path:sub(1, 17) ~= "shared/paintings/" then return end

    local disk = self.ctx.disk
    local body = disk and disk:read(path)
    if not body then return end
    self.paintLib = self.paintLib
      or dofile((self.ctx.root or "/slate") .. "/lib/paint.lua")
    local canvas = self.paintLib.parse(body)
    if not canvas then return end

    local top = self.headerRows + 1
    local bottom = self.height - 1
    if bottom < top then return end
    local rows = bottom - top + 1
    for y = top, bottom do
      local sourceY = math.min(canvas.height,
        math.floor((y - top) * canvas.height / rows) + 1)
      for x = 1, self.width do
        local sourceX = math.min(canvas.width,
          math.floor((x - 1) * canvas.width / self.width) + 1)
        local char, colour = self.paintLib.get(canvas, sourceX, sourceY)
        self:put(x, y, char or " ", colour or colors.white, colors.black)
      end
    end
  end

  function WM:render()
    if not self.dirty then return end
    self.dirty = false

    local frame = self.frame
    local background = BACKGROUNDS[self.config.background] or colors.black
    local titleColour = background == colors.black and colors.lightBlue or colors.white
    local infoColour = background == colors.black and colors.gray or colors.lightGray

    frame:setBackgroundColor(background)
    frame:clear()
    self:drawWallpaper()
    frame:setTextColor(titleColour)
    frame:setCursorPos(2, 1)
    frame:write("Slate OS")
    frame:setTextColor(infoColour)
    frame:setCursorPos(2, 2)
    frame:write("signed in as " .. tostring(self.ctx.account and self.ctx.account.name or "?"))
    if self.config.header then
      frame:setCursorPos(2, 3)
      frame:write("F9 menu   F12 maximize   F8 minimize   F10 close")
      if self.poolLine ~= "" then
        frame:setCursorPos(2, 4)
        frame:write(self.poolLine)
      end
    end

    self:drawShortcuts()
    for _, win in ipairs(self.windows) do
      if not win.minimized then self:drawWindow(win) end
    end
    self:drawTaskbar()
    if self.menuOpen then self:drawMenu() end
    self:blit()
  end

  return gui
end
