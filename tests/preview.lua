-- Text preview of the desktop, for checking the chrome outside Minecraft.
--   lua tests/preview.lua
local mock = dofile("tests/mock.lua")
mock.install()

local util = dofile("slate/lib/util.lua")
local ui = dofile("slate/lib/ui.lua")
local screenModule = dofile("slate/lib/screen.lua")
local guiFactory = dofile("slate/lib/gui.lua")
local userconfig = dofile("slate/lib/userconfig.lua")(util)
local applist = dofile("slate/lib/applist.lua")
local pool = dofile("slate/lib/pool.lua")(util)

if not fs.isDir("/slate") then fs.makeDir("/slate") end
if not fs.isDir("/slate/apps") then fs.makeDir("/slate/apps") end
for _, name in ipairs({ "console", "disks", "monitor", "jukebox", "printer", "paint", "settings", "accounts" }) do
  local handle = fs.open("/slate/apps/" .. name .. ".lua", "w")
  if handle then handle.close() end
end

local WIDTH, HEIGHT = 51, 19

local function makeTerm()
  local buffer = {}
  for y = 1, HEIGHT do
    buffer[y] = {}
    for x = 1, WIDTH do buffer[y][x] = " " end
  end
  local cursorX, cursorY = 1, 1
  local term = {}
  function term.setCursorPos(x, y) cursorX, cursorY = x, y end
  function term.getCursorPos() return cursorX, cursorY end
  function term.write(text)
    text = tostring(text or "")
    for index = 1, #text do
      local char = text:sub(index, index)
      if cursorX >= 1 and cursorX <= WIDTH and cursorY >= 1 and cursorY <= HEIGHT then
        buffer[cursorY][cursorX] = char
      end
      cursorX = cursorX + 1
    end
  end
  function term.clear()
    for y = 1, HEIGHT do
      for x = 1, WIDTH do buffer[y][x] = " " end
    end
  end
  function term.clearLine()
    if cursorY >= 1 and cursorY <= HEIGHT then
      for x = 1, WIDTH do buffer[cursorY][x] = " " end
    end
  end
  function term.setTextColor() end
  function term.getTextColor() return colors.white end
  function term.setBackgroundColor() end
  function term.getBackgroundColor() return colors.black end
  function term.getSize() return WIDTH, HEIGHT end
  function term.setCursorBlink() end
  function term.isColor() return true end
  function term.scroll() end
  function term.getLine() return "" end
  function term.native() return "native" end
  function term.redirect() return term end
  function term.dump()
    for y = 1, HEIGHT do
      print("|" .. (table.concat(buffer[y]):gsub("%s+$", "")))
    end
  end
  return term
end

local function run(label, events, appsOverride)
  local term = makeTerm()
  local index = 1
  local function pull()
    local event = events[index]
    if not event then return "terminate" end
    index = index + 1
    return unpack(event)
  end

  local oldTerm, oldPull, oldRaw, oldTimer = term, os.pullEvent, os.pullEventRaw, os.startTimer
  _G.term, os.pullEvent, os.pullEventRaw = term, pull, pull
  os.startTimer = function() return 1 end

  local gui = guiFactory(screenModule)
  local ok, err = pcall(gui.run, {
    root = "slate",
    ui = ui,
    util = util,
    pool = { open = function() return nil end },
    config = { poolName = "raid" },
    account = { name = "admin", admin = true, key = "admin" },
    userconfig = userconfig,
    applist = appsOverride and function() return appsOverride end or applist,
    disk = { read = function() return nil end, write = function() return true end },
  })
  term, os.pullEvent, os.pullEventRaw, os.startTimer = oldTerm, oldPull, oldRaw, oldTimer

  print("")
  print("== " .. label .. (ok and "" or ("   ERROR: " .. tostring(err))))
  term.dump()
end

local function appRun(label, app, ctx, events, ...)
  local term = makeTerm()
  local index = 1
  local function pull()
    local event = events[index]
    if not event then return "key", ui.keys.escape end
    index = index + 1
    return unpack(event)
  end

  local oldTerm, oldPull, oldRaw, oldTimer = term, os.pullEvent, os.pullEventRaw, os.startTimer
  _G.term, os.pullEvent, os.pullEventRaw = term, pull, pull
  os.startTimer = function() return 1 end
  local args = { ... }
  local ok, err = pcall(app.run, ctx, unpack(args))
  _G.term, os.pullEvent, os.pullEventRaw, os.startTimer = oldTerm, oldPull, oldRaw, oldTimer

  print("")
  print("== " .. label .. (ok and "" or ("   ERROR: " .. tostring(err))))
  term.dump()
end

local CAPTURE = setmetatable({}, { __tostring = function() return "capture" end })

-- Like appRun, but stops the app after a number of events and dumps whatever
-- is on screen at that moment: useful for screens that only exist inside a
-- loop, such as the circle view.
local function appPreview(label, app, ctx, events, captureAt, ...)
  local term = makeTerm()
  local index = 1
  local function pull()
    if index > captureAt then error(CAPTURE, 0) end
    local event = events[index] or { "key", ui.keys.escape }
    index = index + 1
    return unpack(event)
  end

  local oldTerm, oldPull, oldRaw, oldTimer = term, os.pullEvent, os.pullEventRaw, os.startTimer
  _G.term, os.pullEvent, os.pullEventRaw = term, pull, pull
  os.startTimer = function() return 1 end

  local args = { ... }
  local ok, err = pcall(app.run, ctx, unpack(args))
  _G.term, os.pullEvent, os.pullEventRaw, os.startTimer = oldTerm, oldPull, oldRaw, oldTimer

  print("")
  local suffix = ""
  if not ok and err ~= CAPTURE then suffix = "   ERROR: " .. tostring(err) end
  print("== " .. label .. suffix)
  term.dump()
end

mock.write("/demo.lua", table.concat({
  "-- demo",
  "local function greet(name)",
  "  if name then",
  "    print(\"hello \" .. name)",
  "  end",
  "end",
  "",
  "greet(\"world\")",
}, "\n"))

appRun("editor, lua mode", dofile("slate/apps/editor.lua"),
  { ui = ui, root = "slate", util = util }, { { "key", ui.keys.escape } }, "/demo.lua")
appPreview("paint canvas", dofile("slate/apps/paint.lua"),
  { ui = ui, root = "slate", util = util, account = { name = "Admin", key = "admin", admin = true },
    pool = { open = function() return nil end }, config = { poolName = "raid" } },
  { { "key", ui.keys.right }, { "key", ui.keys.down }, { "key", ui.keys.space } }, 3)
mock.addDrive("preview_a", "/preva", 400000)
mock.addDrive("preview_b", "/prevb", 400000)
local previewDisk = pool.create("preview", { "preview_a", "preview_b" }, { chunkSize = 8192, mirror = 2 })
previewDisk:write("users/admin/.keep", "")
previewDisk:write("users/admin/cookies/.keep", "")
previewDisk:write("users/admin/downloads/.keep", "")
previewDisk:write("users/admin/cookies/0.cookie", util.serialize({
  site = "Admin's page (here)", server = 0, serverName = "computer 0",
  last = "notes.md", visits = 3, updated = 0,
}))
previewDisk:write("users/admin/notes.txt", "hello from the raid\nthis is older than the sun")
previewDisk:write("users/admin/ideas.lua", "print(\"an idea\")")
previewDisk:write("shared/plans.txt", "build a bigger base")
previewDisk:write("users/builder/.keep", "")
previewDisk:write("users/builder/cabin.txt", "my own notes")
previewDisk:write("users/admin/public/.keep", "")
previewDisk:write("users/admin/public/notes.md", "welcome to the page")
previewDisk:write("users/admin/public/hello.lua", "print(\"hello web\")")
local previewCtx = {
  ui = ui, root = "slate", util = util,
  account = { name = "Admin", key = "admin", admin = true },
  pool = { open = function() return previewDisk end },
  config = { poolName = "raid" },
  disk = previewDisk,
}
appRun("files, RAID", dofile("slate/apps/files.lua"), previewCtx, {}, "/raid")
appRun("files, user folder", dofile("slate/apps/files.lua"), previewCtx,
  { { "key", ui.keys.h } }, "/raid")
local builderCtx = {
  ui = ui, root = "slate", util = util,
  account = { name = "Builder", key = "builder", admin = false },
  pool = previewCtx.pool,
  config = previewCtx.config,
}
appRun("files, users as a normal user", dofile("slate/apps/files.lua"), builderCtx, {}, "/raid/users")

run("desktop with shortcut", { { "terminate" } })
run("desktop + start menu", { { "key", ui.keys.f9 }, { "terminate" } })
run("console window", { { "key", ui.keys.f9 }, { "key", ui.keys.enter }, { "terminate" } })


-- Twelve windows that stay open, so the taskbar has to scroll off screen.
local stuckApps = {}
for index = 1, 12 do
  stuckApps[index] = {
    key = "app" .. index,
    name = "App " .. index,
    description = "stays open",
    run = function() while true do os.pullEventRaw() end end,
  }
end
local manyEvents = {}
for index = 1, 12 do
  manyEvents[#manyEvents + 1] = { "key", ui.keys.f9 }
  for _ = 2, index do manyEvents[#manyEvents + 1] = { "key", ui.keys.down } end
  manyEvents[#manyEvents + 1] = { "key", ui.keys.enter }
end
manyEvents[#manyEvents + 1] = { "terminate" }
run("desktop with 12 windows", manyEvents, stuckApps)

-- Settings in its window: the window title bar is the only place the program
-- name appears, so the accent colour is not repeated inside.
local settingsWindow = { { "key", ui.keys.f9 } }
for _ = 1, 5 do settingsWindow[#settingsWindow + 1] = { "key", ui.keys.down } end
settingsWindow[#settingsWindow + 1] = { "key", ui.keys.enter }
settingsWindow[#settingsWindow + 1] = { "mouse_click", 1, 30, 2 }   -- [-] on the title bar
settingsWindow[#settingsWindow + 1] = { "terminate" }
run("desktop + settings window, then minimise", settingsWindow)

-- Clicking the > arrow walks the task strip along the off-screen windows.
local scrolled = {}
for index = 1, #manyEvents - 1 do scrolled[index] = manyEvents[index] end
for _ = 1, 8 do scrolled[#scrolled + 1] = { "mouse_click", 1, 44, 19 } end
scrolled[#scrolled + 1] = { "terminate" }
run("desktop taskbar scrolled", scrolled, stuckApps)

local previewAccounts = dofile("slate/lib/accounts.lua")(util, dofile("slate/lib/sha256.lua"))
local consoleCtx = {
  ui = ui, root = "slate", util = util,
  account = { name = "Admin", key = "admin", admin = true },
  accounts = previewAccounts,
  pool = { open = function() return previewDisk end },
  config = { poolName = "raid" },
  disk = previewDisk,
}
local consoleEvents = {}
for _, char in ipairs({ "l", "s", " ", "/", "r", "a", "i", "d" }) do
  consoleEvents[#consoleEvents + 1] = { "char", char }
end
consoleEvents[#consoleEvents + 1] = { "key", ui.keys.enter }
for _, char in ipairs({ "h", "e", "l", "p" }) do
  consoleEvents[#consoleEvents + 1] = { "char", char }
end
consoleEvents[#consoleEvents + 1] = { "key", ui.keys.enter }
consoleEvents[#consoleEvents + 1] = { "key", ui.keys.escape }
appRun("console, ls /raid and help", dofile("slate/apps/console.lua"), consoleCtx, consoleEvents)

local webCtx = {
  ui = ui, root = "slate", util = util,
  account = { name = "Admin", key = "admin", admin = true },
  pool = previewCtx.pool,
  config = previewCtx.config,
  disk = previewDisk,
}
appRun("webviewer directory", dofile("slate/apps/browser.lua"), webCtx, {})
appRun("webhost", dofile("slate/apps/webhost.lua"), webCtx, {})
appRun("calculator", dofile("slate/apps/calc.lua"), webCtx, {})

-- Seed a board, a mailbox and a drop so the service screens have content.
local previewServices = dofile("slate/lib/services.lua")({ root = "slate" }, util)
previewServices.boardCreate(previewDisk, "admin",
  { name = "Builders", password = "", owner = "Admin" })
previewServices.boardPost(previewDisk, "admin",
  { room = "room-1", from = "Builder", text = "the roof lines up at last" })
previewServices.mailSend(previewDisk, "admin",
  { to = "Admin", from = "Builder", subject = "Cobble run", body = "two shulkers ready" })
previewServices.dropPut(previewDisk, "admin",
  { name = "timer.lua", body = "print(1)", from = "Builder" })

local hereCtx = {
  ui = ui, root = "slate", util = util,
  account = { name = "Admin", key = "admin", admin = true },
  pool = previewCtx.pool,
  config = previewCtx.config,
  disk = previewDisk,
}
local here = { server = 0, serverName = "computer 0", here = true }
appRun("board host", dofile("slate/apps/board.lua"), hereCtx,
  { { "key", ui.keys.down }, { "key", ui.keys.enter } })
appRun("board, rooms", dofile("slate/apps/board.lua"), hereCtx, {}, here)
appRun("mail host", dofile("slate/apps/mail.lua"), hereCtx,
  { { "key", ui.keys.down }, { "key", ui.keys.enter } })
appRun("mail, inbox", dofile("slate/apps/mail.lua"), hereCtx, {}, here)
appRun("drop host", dofile("slate/apps/drop.lua"), hereCtx,
  { { "key", ui.keys.down }, { "key", ui.keys.enter } })
appRun("drop, files", dofile("slate/apps/drop.lua"), hereCtx, {}, here)

-- The Slate Server with everything on, and the directory a single computer
-- sees because of its hosting marker.
appRun("slate server", dofile("slate/apps/server.lua"), hereCtx,
  { { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.enter } })
local previewHosting = dofile("slate/lib/hosting.lua")({ root = "slate" }, util)
previewHosting.save(previewDisk, previewCtx.account,
  { server = 0, services = { board = true, mail = true, drop = true } })
appRun("webviewer with a local server", dofile("slate/apps/browser.lua"), webCtx, {})
appPreview("calculator circle 9", dofile("slate/apps/calc.lua"), webCtx,
  { { "key", ui.keys.f3 }, { "key", ui.keys.enter }, { "char", "9" },
    { "key", ui.keys.enter } }, 4)
appPreview("board room menu", dofile("slate/apps/board.lua"), hereCtx,
  { { "key", ui.keys.enter } }, 1, here)
appPreview("drop upload picker", dofile("slate/apps/drop.lua"), hereCtx,
  { { "key", ui.keys.down }, { "key", ui.keys.enter } }, 2, here)

appRun("settings", dofile("slate/apps/settings.lua"), {
  ui = ui, root = "slate", util = util, userconfig = userconfig, applist = applist,
  account = { name = "Admin", key = "admin", admin = true },
  disk = { read = function() return nil end, write = function() return true end },
}, {})
