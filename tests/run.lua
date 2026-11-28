-- Run outside Minecraft from the project root:  lua tests/run.lua
local mock = dofile("tests/mock.lua")
mock.install()

local util = dofile("slate/lib/util.lua")
local ui = dofile("slate/lib/ui.lua")
local sha256 = dofile("slate/lib/sha256.lua")
local pool = dofile("slate/lib/pool.lua")(util)
local accounts = dofile("slate/lib/accounts.lua")(util, sha256)
local checks = dofile("slate/lib/checks.lua")

local checksRun, failures = 0, 0

local function check(condition, label, detail)
  checksRun = checksRun + 1
  if condition then
    io.write("  ok    " .. label .. "\n")
  else
    failures = failures + 1
    io.write("  FAIL  " .. label .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or "") .. "\n")
  end
end

local function payload(bytes, seed)
  local alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,\n"
  local out = {}
  local state = seed or 12345
  for _ = 1, bytes do
    state = (state * 1103515245 + 12345) % 2147483648
    local index = state % #alphabet + 1
    out[#out + 1] = alphabet:sub(index, index)
  end
  return table.concat(out)
end

print("util")
local tricky = 'line\nwith "quotes" and \\ slash'
local round = util.unserialize(util.serialize({ a = { 1, 2, "three" }, b = true, ["odd key"] = "x", c = tricky }))
check(round and round.a[3] == "three" and round.b == true and round["odd key"] == "x" and round.c == tricky,
  "serializer round-trips nested tables and escapes")
check(util.checksum("abc") ~= util.checksum("abd"), "checksums separate different data")
check(util.formatBytes(1048576) == "1.0 MiB", "sizes are human readable", util.formatBytes(1048576))
check(#ui.wrap("one two three four five", 8) == 4, "text wraps to the requested width")

print("sha256")
check(sha256.hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  "matches the 'abc' test vector")
check(sha256.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  "matches the empty test vector")
check(sha256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
  == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  "matches a multi-block test vector")

print("storage")
mock.addDrive("left", "/disk")
mock.addDrive("right", "/disk2")
mock.addDrive("back", "/disk3")

local created, createErr = pool.create("raid", { "left", "right", "back" }, { chunkSize = 32768, mirror = 2 })
check(created ~= nil, "create a pool over three drives", createErr)

if not created then
  print("\n  cannot continue without a pool")
  os.exit(1)
end
check(created.mirror == 2 and #created:status() == 3, "pool reports three mirrored members")

local data = payload(200000)
check(created:write("big.txt", data) ~= nil, "write a 200 KB file")

local reopened, openErr = pool.open("raid")
check(reopened ~= nil, "reopen the pool from the disks", openErr)
check(reopened and reopened:read("big.txt") == data, "file reads back byte for byte")

local rows = reopened:status()
local copies, used = 0, 0
for _, member in ipairs(rows) do
  copies = copies + member.chunks
  if member.chunks > 0 then used = used + 1 end
end
check(copies == 7 * 2, "seven chunks stored twice each", copies)
check(used == 3, "copies are spread over all three drives", used)

print("damage")
local entry = reopened.manifest.files["big.txt"]
local victimId = entry.chunks[1].holders[1]
local victimPath = reopened.paths[victimId] .. "/raid/c" .. entry.id .. "-1"
mock.write(victimPath, "this copy is rubbish")
check(reopened:read("big.txt") == data, "read survives one corrupt copy")

local report = reopened:verify()
check(report.healthy == false and report.corrupt >= 1 and report.lost == 0,
  "verify reports the corrupt copy", "corrupt=" .. report.corrupt)
check(reopened:repair().copied >= 1, "repair writes a replacement copy")
check(reopened:verify().healthy, "pool is healthy after repair")

print("drive failure")
mock.eject("left")
reopened:refresh()
check(reopened:read("big.txt") == data, "read works with a drive ejected")
check(reopened:status()[1].online == false, "status marks the ejected drive offline")

print("growing the pool")
mock.insert("left")
mock.addDrive("top", "/disk4")
local newestId, addErr = reopened:addDrive("top")
check(newestId ~= nil, "hot-add a fourth drive", addErr)
check(reopened:write("note.txt", "hello from Slate") ~= nil, "new writes use the grown pool")

local onNewDrive = false
for _, chunk in ipairs(reopened.manifest.files["note.txt"].chunks) do
  if util.contains(chunk.holders, newestId) then onNewDrive = true end
end
check(onNewDrive, "the new drive receives new chunks")

mock.eject("right")
check(reopened:repair().healthy, "repair fills the gaps left by a failed drive")
check(reopened:verify().healthy, "pool is healthy again")
check(reopened:read("big.txt") == data, "large file still reads after repair")
mock.insert("right")

check(reopened:delete("big.txt"), "delete a file")
check(reopened:read("big.txt") == nil, "the deleted file is gone")
local leftovers = 0
for _, path in ipairs(mock.paths()) do
  if path:find("/raid/c1-", 1, true) then leftovers = leftovers + 1 end
end
check(leftovers == 0, "deleting a file removes its chunk copies", leftovers)

print("expanding a full pool")
check(reopened:write("payload.bin", payload(120000, 777)) ~= nil, "write a larger file")
mock.addDrive("spare", "/spare")
local spareId = reopened:addDrive("spare")
check(spareId ~= nil, "add a spare drive")
local before = reopened:rebalance()
check(before.moved > 0, "balance moves copies onto the spare drive", before.moved)
check(reopened:verify().healthy, "pool stays healthy after balancing")
check(reopened:read("payload.bin") ~= nil, "files still read after balancing")
check(reopened:read("note.txt") == "hello from Slate", "small files survive balancing")

print("accounts")
local admin = accounts.create(reopened, "Admin", "", true)
check(admin ~= nil and admin.admin, "first administrator can have no password")
local user = accounts.create(reopened, "Crafter", "swordfish", false)
check(user ~= nil and not user.admin, "a second account can be created")

local accountFile = false
for _, item in ipairs(reopened:list()) do
  if item.path == "users/admin.user" then accountFile = true end
end
check(accountFile, "the account file lives in the RAID pool")
check(reopened:read("users/admin/.keep") == "", "a new account gets a folder of its own in the RAID")

check(accounts.verify(reopened, admin.key, "") ~= nil, "an empty password signs in")
check(accounts.verify(reopened, user.key, "swordfish") ~= nil, "the stored password verifies")
check(accounts.verify(reopened, user.key, "wrong") == nil, "a wrong password is rejected")
check(#accounts.list(reopened) == 2, "both accounts are listed")
check(accounts.remove(reopened, admin.key) == nil, "the last administrator cannot be removed")
check(accounts.setAdmin(reopened, admin.key, false) == nil, "the last administrator cannot be demoted")

check(accounts.setPassword(reopened, user.key, "newpass") ~= nil, "reset a password")
check(accounts.verify(reopened, user.key, "newpass") ~= nil, "the new password works")
check(accounts.verify(reopened, user.key, "swordfish") == nil, "the old password no longer works")
check(accounts.remove(reopened, user.key) ~= nil, "an account can be removed")

print("full pool")
mock.addDrive("tiny_a", "/tiny1", 40000)
mock.addDrive("tiny_b", "/tiny2", 40000)
local tiny = pool.create("tiny", { "tiny_a", "tiny_b" }, { chunkSize = 8192, mirror = 2 })
check(tiny ~= nil, "create a pool on small disks")
local refused, refusal = tiny:write("huge.bin", payload(60000, 999))
check(refused == nil and tostring(refusal):find("full") ~= nil, "a full pool refuses the write clearly", refusal)
check(tiny:fileCount() == 0 and tiny:read("huge.bin") == nil, "nothing is left behind after a refused write")

print("boot check")
mock.addPeripheral("mon_1", "monitor", { getSize = function() return 29, 12 end })
mock.addPeripheral("printer_1", "printer", {
  getPaperLevel = function() return 42 end,
  getInkLevel = function() return 51 end,
})
mock.addPeripheral("speaker_1", "speaker", {})
mock.addPeripheral("modem_1", "modem", { isWireless = function() return true end })

local entries, warnings = checks.build({ root = "/slate", util = util, disk = nil })
check(#warnings > 0, "boot check reports warnings")
local hasBad, hasGood, hasYellow = false, false, false
for _, item in ipairs(entries) do
  if item.tone == "bad" then hasBad = true end
  if item.tone == "good" then hasGood = true end
  if item.tone == "header" then hasYellow = true end
end
check(hasBad, "warnings use the red tone")
check(hasGood, "attached drives use the yellow tone")
check(hasYellow, "the report has section headers")

local function reported(needle)
  for _, item in ipairs(entries) do
    if tostring(item.text):find(needle, 1, true) then return true end
  end
  return false
end
check(reported("monitor 29x12"), "a monitor is listed with both dimensions")
check(reported("paper 42, ink 51"), "a printer is listed with paper and ink")
check(reported("modem (wireless)"), "a modem is listed as wireless")
check(#ui.wrap("warning: storage nearly full", 12) > 1, "long report lines wrap instead of being cut")

print("gui screen")
local screenModule = dofile("slate/lib/screen.lua")
local buffer = screenModule.new(20, 5)
buffer:setTextColor(colors.yellow)
buffer:setBackgroundColor(colors.black)
buffer:write("hello")
check(buffer:getLine(1):sub(1, 5) == "hello", "a screen buffer keeps written text")
local char, fg = buffer:cell(1, 1)
check(char == "h" and fg == colors.yellow, "cells keep their character and colour")

buffer:setCursorPos(20, 1)
buffer:write("world")
check(buffer:cell(20, 1) == "w", "a character written in the last column stays there")
check(buffer:getLine(2):sub(1, 4) == "orld", "text wraps at the right edge", buffer:getLine(2))

buffer:setCursorPos(1, 5)
buffer:write("bottom")
buffer:write("\n")
check(buffer:getLine(4):sub(1, 6) == "bottom", "a newline at the last row scrolls", buffer:getLine(4))
check(buffer:getLine(1):sub(1, 4) == "orld", "scrolling moves the older rows up", buffer:getLine(1))

buffer:clear()
check(buffer:getLine(3):match("^%s*$") ~= nil, "clear blanks every cell")
buffer:resize(10, 3)
check(buffer:getSize() == 10 and select(2, buffer:getSize()) == 3, "resize replaces the buffer size")

print("apps")
local consoleApp = dofile("slate/apps/console.lua")
check(consoleApp.name == "Console" and type(consoleApp.run) == "function", "the console app loads")
check(consoleApp.guiWidth and consoleApp.guiHeight and consoleApp.guiWidth <= 60,
  "the console asks for a window that fits a small screen")
local guiFactory = dofile("slate/lib/gui.lua")
local gui = guiFactory(screenModule)
check(type(gui.run) == "function" and type(gui.pullEvent) == "function", "the window manager builds from the screen module")
check(ui.keys.tab ~= nil and ui.keys.left ~= nil and ui.keys.f9 ~= nil and ui.keys["end"] ~= nil,
  "ui knows the edit and function keys")

print("text edit")
local textedit = dofile("slate/lib/textedit.lua")
local doc = textedit.split("one\ntwo")
check(#doc == 2 and doc[1] == "one" and doc[2] == "two", "text splits into lines")
local editRow, editCol = textedit.insert(doc, 1, 4, "!")
check(doc[1] == "one!" and editRow == 1 and editCol == 5, "a character inserts at the cursor")
editRow, editCol = textedit.newline(doc, 1, 5, "  ")
check(#doc == 3 and doc[2] == "  " and editRow == 2 and editCol == 3,
  "a newline starts the next line with the indent")
local joinDoc = { "ab", "cd" }
editRow, editCol = textedit.backspace(joinDoc, 2, 1)
check(joinDoc[1] == "abcd" and #joinDoc == 1 and editRow == 1 and editCol == 3,
  "backspace at the start joins the previous line")
local deleteDoc = { "abc" }
check(textedit.delete(deleteDoc, 1, 2) and deleteDoc[1] == "ac",
  "delete removes the character under the cursor")
check(textedit.join({ "ab", "cd" }) == "ab\ncd", "lines join back into text")
check(textedit.autoIndent("  if x then") == "    ", "auto indent steps in after then")
check(textedit.autoIndent("  end") == "", "auto indent steps out before end")
check(textedit.autoIndent("    local x = 1") == "    ", "auto indent keeps a plain line's indent")

print("lua syntax")
local luasyntax = dofile("slate/lib/luasyntax.lua")
local function syntaxKinds(line, state)
  local spans, newState = luasyntax.scan(line, state)
  local counts = {}
  for _, span in ipairs(spans) do
    counts[span.kind] = (counts[span.kind] or 0) + 1
  end
  return counts, newState
end
local syntax = syntaxKinds("local x = 42 -- note")
check(syntax.keyword == 1 and syntax.number == 1 and syntax.comment == 1,
  "lua keywords, numbers and comments are found")
syntax = syntaxKinds('print("hi", {1, 2})')
check(syntax.string == 1 and syntax.operator and syntax.operator >= 2,
  "strings and brackets are found")
local longState
syntax, longState = syntaxKinds("--[[ a long comment")
check(syntax.comment == 1, "a long comment opens")
syntax, longState = syntaxKinds("still inside", longState)
check(syntax.comment == 1, "a long comment carries to the next line")
syntax, longState = syntaxKinds("]] after the comment", longState)
check(longState.long == nil, "the long comment closes")
syntax = syntaxKinds("local y = 1", longState)
check(syntax.comment == nil and syntax.keyword == 1, "text after a long comment is normal code")
syntax = syntaxKinds("x = [[long string")
check(syntax.string == 1, "a long string opens")

print("files and editor")
local filesApp = dofile("slate/apps/files.lua")
local editorApp = dofile("slate/apps/editor.lua")
check(filesApp.name == "Files" and type(filesApp.run) == "function", "the files app loads")
check(editorApp.name == "Editor" and type(editorApp.run) == "function", "the editor app loads")

print("settings")
local userconfig = dofile("slate/lib/userconfig.lua")(util)
local values = userconfig.defaults()
check(userconfig.hasShortcut(values, "console"), "a new desktop starts with the console shortcut")
check(userconfig.addShortcut(values, "disks") and userconfig.hasShortcut(values, "disks"),
  "a desktop shortcut can be added")
check(userconfig.addShortcut(values, "disks") == false, "the same shortcut is not added twice")
check(userconfig.removeShortcut(values, "disks") and not userconfig.hasShortcut(values, "disks"),
  "a desktop shortcut can be removed")
userconfig.addShortcut(values, "disks")
userconfig.addShortcut(values, "monitor")
check(userconfig.moveShortcut(values, 2, -1) and values.shortcuts[1] == "disks",
  "a shortcut moves up the desktop order")
check(userconfig.moveShortcut(values, 1, 1) and values.shortcuts[2] == "disks",
  "a shortcut moves back down the desktop order")
check(userconfig.moveShortcut(values, 1, -1) == false,
  "a shortcut cannot move above the first place")
check(userconfig.moveShortcut(values, #values.shortcuts, 1) == false,
  "a shortcut cannot move past the last place")
values.clock24 = false
values.background = "purple"
values.accent = "green"
check(userconfig.save(reopened, "admin", values) ~= nil, "per-user settings save into the RAID")
local loadedValues = userconfig.load(reopened, "admin")
check(loadedValues.clock24 == false and loadedValues.accent == "green",
  "settings come back for the same user")
check(loadedValues.background == "black", "an unknown desktop colour falls back to the default")
check(#userconfig.load(reopened, "nobody").shortcuts > 0,
  "a user without a settings file gets the defaults")

-- Every account owns its settings file; one never reads another's.
local other = userconfig.defaults()
other.background = "forest"
other.shortcuts = { "files" }
check(userconfig.save(reopened, "guest", other) ~= nil, "a second account saves its own settings")
check(userconfig.load(reopened, "guest").background == "forest",
  "the second account gets its own settings back")
check(userconfig.load(reopened, "admin").background == "black",
  "the second account's settings do not change the first account's")
local adminShortcuts = userconfig.load(reopened, "admin").shortcuts
check(adminShortcuts[1] == "console" and util.contains(adminShortcuts, "disks"),
  "shortcuts stay with the account that made them")
check(userconfig.ensure(reopened, "fresh") ~= nil
  and userconfig.load(reopened, "fresh").accent == "blue",
  "a new account is given its own default settings")
reopened:write("users/stolen.config", reopened:read("users/admin.config"))
check(userconfig.load(reopened, "stolen").shortcuts[1] == "console",
  "another account's settings file is not inherited")

local realPullEvent = os.pullEvent
os.pullEvent = function() return "mouse_scroll", 1 end
local wheelKey, wheelLines = ui.pullKey(3)
os.pullEvent = realPullEvent
check(wheelKey == ui.keys.up and wheelLines == 3, "the mouse wheel scrolls text up")

print("menus")
local menuTerm = {}
function menuTerm.getSize() return 40, 12 end
function menuTerm.setBackgroundColor() end
function menuTerm.setTextColor() end
function menuTerm.clear() end
function menuTerm.clearLine() end
function menuTerm.setCursorPos() end
function menuTerm.write() end

local savedTerm, savedMenuPull = term, os.pullEvent
term = menuTerm
local menuEvents = {}
local function menuPull()
  local event = table.remove(menuEvents, 1)
  if not event then return "key", ui.keys.escape end
  return unpack(event)
end
os.pullEvent = menuPull

ui.menuMemory = {}
local menuItems = { "one", "two", "three" }
menuEvents = { { "key", ui.keys.down }, { "key", ui.keys.enter } }
local firstPick = ui.menu("Test menu", menuItems)
menuEvents = { { "key", ui.keys.enter } }
local secondPick = ui.menu("Test menu", menuItems)
check(firstPick == 2 and secondPick == 2,
  "a menu reopens on the row chosen last", tostring(secondPick))

menuEvents = { { "mouse_click", 1, 2, 4 } }
local clickedPick = ui.menu("Click menu", menuItems)
check(clickedPick == 2, "clicking a menu row picks it", tostring(clickedPick))

menuEvents = { { "mouse_scroll", 1 }, { "key", ui.keys.enter } }
local wheeledPick = ui.menu("Wheel menu", menuItems)
check(wheeledPick == 3, "the mouse wheel walks a menu", tostring(wheeledPick))

ui.menuMemory["Test menu"] = 3
menuEvents = { { "key", ui.keys.enter } }
local clampedPick = ui.menu("Test menu", { "one", "two" })
check(clampedPick == 1, "a shorter menu falls back to the first row", tostring(clampedPick))

local confirmEvents = {}
local function confirmPull()
  local event = table.remove(confirmEvents, 1)
  if not event then return "key", ui.keys.escape end
  return unpack(event)
end
os.pullEvent = confirmPull
confirmEvents = { { "mouse_click", 1, 26, 12 } }
check(ui.confirm("Format the disks?") == true, "clicking yes answers a confirmation")
confirmEvents = { { "mouse_click", 1, 35, 12 } }
check(ui.confirm("Format the disks?") == false, "clicking no answers a confirmation")
os.pullEvent = menuPull

print("window chrome")
local chromeRow = {}
local chromeX, chromeY = 1, 1
local chromeTerm = {}
function chromeTerm.getSize() return 40, 12 end
function chromeTerm.setBackgroundColor() end
function chromeTerm.setTextColor() end
function chromeTerm.setCursorPos(x, y) chromeX, chromeY = x, y end
function chromeTerm.clear() chromeRow = {} chromeX, chromeY = 1, 1 end
function chromeTerm.write(text)
  chromeRow[chromeY] = (chromeRow[chromeY] or "") .. tostring(text)
end
term = chromeTerm
ui.inWindow = false
ui.header("Settings", "sub")
local shellTitle = chromeRow[1] or ""
chromeRow = {}
ui.inWindow = true
ui.header("Settings", "sub")
check(shellTitle:find("Settings", 1, true) ~= nil,
  "a full screen app still draws its own title bar")
check((chromeRow[1] or "") == "" and (chromeRow[2] or ""):find("sub", 1, true) ~= nil,
  "a window skips the app's own copy of the title")
ui.inWindow = false
term = savedTerm
os.pullEvent = savedMenuPull

print("raid paths")
local raidpath = dofile("slate/lib/raidpath.lua")
check(raidpath.pool("/raid/users/bob/notes.md") == "users/bob/notes.md",
  "/raid paths are accepted where a file is asked for")
check(raidpath.pool("raid/users/bob/notes.md") == "users/bob/notes.md",
  "a RAID path without the leading slash still works")
check(raidpath.pool("/raid") == nil, "the RAID folder itself is not a file")
check(raidpath.show("users/bob/notes.md") == "/raid/users/bob/notes.md",
  "pool paths are shown as RAID paths")

print("web")
local web = dofile("slate/lib/web.lua")({
  pool = { open = function() return reopened end },
  config = { poolName = "raid" },
}, util)
local webAccount = { key = "admin", name = "Admin" }
reopened:write("users/admin/public/.keep", "")
reopened:write("users/admin/public/notes.md", "hello from the web")
reopened:write("users/admin/public/tool.lua", "print('hi')")
reopened:write("users/admin/private.txt", "not shared")

local webSite = web.site(reopened, webAccount)
check(#webSite.files == 2, "a page shares the public folder", #webSite.files)
check(webSite.files[1].kind == "text" and webSite.files[2].kind == "program",
  "a page marks Lua files as programs")
check(webSite.server ~= nil and webSite.serverName ~= "",
  "a page names the server hosting it")

local catalogReply = web.serve(reopened, webAccount,
  { web = web.VERSION, id = "r1", from = 7, kind = "catalog" })
check(catalogReply and catalogReply.replies and #catalogReply.replies == 1
  and catalogReply.replies[1].kind == "site" and #catalogReply.replies[1].site.files == 2,
  "a host answers a directory request with its page")

local fileReply = web.serve(reopened, webAccount,
  { web = web.VERSION, id = "r2", server = web.computerId(), kind = "fetch",
    path = "users/admin/public/notes.md" })
check(fileReply and fileReply.kind == "file" and fileReply.body == "hello from the web",
  "a host sends a shared file")

local secretReply = web.serve(reopened, webAccount,
  { web = web.VERSION, id = "r3", server = web.computerId(), kind = "fetch",
    path = "users/admin/private.txt" })
check(secretReply and secretReply.kind == "error",
  "a host refuses files outside the public folder")
check(web.serve(reopened, webAccount,
  { web = web.VERSION, id = "r4", server = 999999, kind = "fetch",
    path = "users/admin/public/notes.md" }) == nil,
  "a host ignores requests meant for another server")
local escaped = web.serve(reopened, webAccount,
  { web = web.VERSION, id = "r5", server = web.computerId(), kind = "fetch",
    path = "users/admin/public/../private.txt" })
check(escaped and escaped.kind == "error", "a host refuses a path that climbs out")
check(not web.online and #web.catalog() == 0, "a computer without a modem has no other pages")

local browserApp = dofile("slate/apps/browser.lua")
check(browserApp.name == "Webviewer" and type(browserApp.run) == "function", "the webviewer loads")
local webhostApp = dofile("slate/apps/webhost.lua")
check(webhostApp.name == "Webhost" and type(webhostApp.run) == "function", "the webhost loads")

print("cookies and downloads")
do
local folderAccount = accounts.create(reopened, "Folders", "", false)
check(folderAccount ~= nil and reopened:read("users/folders/cookies/.keep") ~= nil,
  "a new account gets a cookies folder")
check(reopened:read("users/folders/downloads/.keep") ~= nil,
  "a new account gets a downloads folder")
check(web.cookies({ key = "bob" }) == "users/bob/cookies/",
  "cookies live in the account folder")
check(web.downloads({ key = "bob" }) == "users/bob/downloads/",
  "downloads live in the account folder")
check(web.cookiePath({ key = "bob" }, 3) == "users/bob/cookies/3.cookie",
  "a cookie is one file per server")
check(web.downloadPath({ key = "bob" }, 3, "x.lua") == "users/bob/downloads/3/x.lua",
  "a download is kept per server")

local webTerm = {}
function webTerm.getSize() return 50, 18 end
function webTerm.setBackgroundColor() end
function webTerm.setTextColor() end
function webTerm.clear() end
function webTerm.clearLine() end
function webTerm.setCursorPos() end
function webTerm.write() end

local browserCtx = {
  root = "slate",
  ui = ui,
  util = util,
  account = webAccount,
  pool = { open = function() return reopened end },
  config = { poolName = "raid" },
  disk = reopened,
}

local function browserEvents(list)
  local index = 1
  return function()
    local event = list[index]
    if not event then return "key", ui.keys.escape end
    index = index + 1
    return unpack(event)
  end
end

local savedWebTerm, savedWebPull = term, os.pullEvent
term = webTerm
os.pullEvent = browserEvents({
  { "key", ui.keys.enter },   -- this computer's page
  { "key", ui.keys.enter },   -- notes.md
  { "key", ui.keys.enter },   -- View
  { "key", ui.keys.escape },  -- leave the viewer
  { "key", ui.keys.q },       -- back to the directory
  { "key", ui.keys.q },       -- close the browser
})
local viewOk, viewErr = pcall(browserApp.run, browserCtx)
check(viewOk, "the webviewer views a page without errors", viewErr)
local cookieText = reopened:read("users/admin/cookies/" .. web.computerId() .. ".cookie")
local cookieData = cookieText and util.unserialize(cookieText)
check(type(cookieData) == "table" and cookieData.site ~= nil and cookieData.visits == 1,
  "viewing a page leaves a cookie in the account's cookies folder", cookieText)

os.pullEvent = browserEvents({
  { "key", ui.keys.enter },   -- page
  { "key", ui.keys.down },    -- tool.lua
  { "key", ui.keys.enter },   -- open its menu
  { "key", ui.keys.down },    -- Download
  { "key", ui.keys.enter },   -- save it
  { "key", ui.keys.enter },   -- dismiss the message
  { "key", ui.keys.q },       -- back to the directory
  { "key", ui.keys.q },       -- close the browser
})
local downloadOk, downloadErr = pcall(browserApp.run, browserCtx)
check(downloadOk, "the webviewer downloads without errors", downloadErr)
local downloaded = reopened:read("users/admin/downloads/" .. web.computerId() .. "/tool.lua")
check(downloaded == "print('hi')",
  "a download lands in the account's downloads folder", downloaded)

os.pullEvent = savedWebPull
term = savedWebTerm
end

print("window clicks")
do
  local clicked = {}
  local clickApp = {
    name = "Clicker",
    description = "records a click",
    run = function()
      for _ = 1, 2 do
        local event, button, x, y = os.pullEvent()
        clicked[#clicked + 1] = { event = event, button = button, x = x, y = y }
      end
    end,
  }

  local clickTerm = {}
  for _, method in ipairs({ "setCursorPos", "write", "clear", "clearLine", "setTextColor",
    "setBackgroundColor", "setCursorBlink", "scroll" }) do
    clickTerm[method] = function() end
  end
  function clickTerm.getSize() return 60, 20 end
  function clickTerm.getCursorPos() return 1, 1 end
  function clickTerm.getTextColor() return colors.white end
  function clickTerm.getBackgroundColor() return colors.black end
  function clickTerm.isColor() return true end
  function clickTerm.getLine() return "" end
  function clickTerm.native() return "native" end
  function clickTerm.redirect() return clickTerm end

  local clickEvents = {
    { "key", ui.keys.f9 },
    { "key", ui.keys.enter },
    { "mouse_click", 1, 4, 3 },
    { "key", ui.keys.f8 },                                -- minimise the window
    { "modem_message", "back", 4242, 4242, { web = 1 }, 3 },
    { "terminate" },
  }
  local position = 1
  local function clickPull()
    local event = clickEvents[position]
    if not event then return "terminate" end
    position = position + 1
    return unpack(event)
  end

  local oldTerm, oldPull, oldRaw = term, os.pullEvent, os.pullEventRaw
  local oldTimer = os.startTimer
  term, os.pullEvent, os.pullEventRaw = clickTerm, clickPull, clickPull
  os.startTimer = function() return 1 end

  guiFactory(screenModule).run({
    root = "slate",
    ui = ui,
    util = util,
    pool = { open = function() return nil end },
    config = { poolName = "raid" },
    account = { name = "Admin", admin = false, key = "admin" },
    userconfig = userconfig,
    applist = function() return { clickApp } end,
    disk = { read = function() return nil end, write = function() return true end },
  })

  term, os.pullEvent, os.pullEventRaw, os.startTimer = oldTerm, oldPull, oldRaw, oldTimer

  check(clicked[1] ~= nil and clicked[1].event == "mouse_click", "a click reaches the window app")
  check(clicked[1] and clicked[1].x == 1 and clicked[1].y == 1,
    "window clicks arrive at the cell that was clicked",
    clicked[1] and (tostring(clicked[1].x) .. "," .. tostring(clicked[1].y)) or "none")
  check(clicked[2] ~= nil and clicked[2].event == "modem_message",
    "a minimised window still hears the network", clicked[2] and clicked[2].event or "none")
end

print("web services")
do
  local bases = dofile("slate/lib/bases.lua")
  local circle = dofile("slate/lib/circle.lua")
  local services = dofile("slate/lib/services.lua")({ root = "slate" }, util)

  check(bases.encode(64, 10) == "64" and bases.encode(255, 16) == "FF",
    "numbers print in base 10 and 16")
  check(bases.encode(2, 2) == "10" and bases.decode("10", 2) == 2, "binary round trips")
  check(bases.encode(64, 64) == "10" and bases.decode("10", 64) == 64, "base 64 counts stacks")
  check(bases.decode("ff", 16) == 255, "hex accepts either case")
  check(bases.decode("2", 2) == nil, "a digit too big for the base is refused")
  local stackMath = bases.stacks(1728)
  check(stackMath.stacks == 27 and stackMath.boxes == 1 and stackMath.leftover == 0,
    "1728 items is one shulker box")
  check(bases.signal(255) == 15 and bases.signal(0) == 0, "redstone signal maths")

  local rows, stats = circle.plot(7)
  check(#rows == 7 and stats.edge > 0 and stats.filled > stats.edge,
    "a circle plot has an outline and a fill")
  check(rows[4]:sub(4, 4) == ".", "the middle of a 7 circle is filled")

  services.boardSetAdmin(reopened, "admin", "boss")
  check(services.boardHasAdmin(reopened, "admin"), "the board stores an admin password")
  local made = services.boardCreate(reopened, "admin",
    { name = "Builders", password = "pick", owner = "Admin" })
  check(made.id ~= nil and made.locked, "a locked room is created")
  local rooms = services.boardList(reopened, "admin")
  check(#rooms.rooms == 1 and rooms.rooms[1].locked, "the room list shows the lock")
  check(services.boardRead(reopened, "admin", { room = made.id }).error ~= nil,
    "a locked room refuses the wrong password")
  local allowed = services.boardRead(reopened, "admin", { room = made.id, password = "pick" })
  check(allowed.name == "Builders" and #allowed.posts == 0, "the right password opens the room")
  services.boardPost(reopened, "admin",
    { room = made.id, password = "pick", from = "Admin", text = "first post" })
  local read = services.boardRead(reopened, "admin", { room = made.id, password = "pick" })
  check(#read.posts == 1 and read.posts[1].text == "first post", "a post is stored in the room")
  check(services.boardDeletePost(reopened, "admin",
    { room = made.id, post = 1, admin = "nope" }).error ~= nil,
    "deleting a post needs the admin password")
  check(services.boardDeletePost(reopened, "admin",
    { room = made.id, post = 1, admin = "boss" }).ok,
    "the admin deletes a post")
  local openRoom = services.boardCreate(reopened, "admin", { name = "Lobby", owner = "Admin" })
  check(openRoom.id and not openRoom.locked, "a room can be open")
  check(services.boardDeleteRoom(reopened, "admin", { room = openRoom.id, admin = "boss" }).ok,
    "the admin deletes a room")

  check(services.mailSend(reopened, "admin",
    { to = "Admin", from = "Builder", subject = "Hi", body = "hello" }).ok,
    "mail is sent to a mailbox")
  local inbox = services.mailInbox(reopened, "admin", { user = "Admin" })
  check(#inbox.messages == 1 and inbox.unread == 1, "the inbox has one unread message")
  local message = services.mailRead(reopened, "admin",
    { user = "Admin", index = inbox.messages[1].index })
  check(message.subject == "Hi" and message.body == "hello", "a message reads back")
  check(services.mailInbox(reopened, "admin", { user = "Admin" }).unread == 0,
    "reading clears unread")
  services.mailSend(reopened, "admin",
    { to = "Admin", from = "Builder", subject = "Again", body = "x" })
  local again = services.mailInbox(reopened, "admin", { user = "Admin" })
  check(again.unread == 1 and #again.messages == 2, "new mail arrives next to old mail")
  check(services.mailDelete(reopened, "admin",
    { user = "Admin", index = again.messages[1].index }).ok, "a message can be deleted")

  check(services.dropPut(reopened, "admin",
    { name = "timer.lua", body = "print(1)", from = "Admin" }).ok,
    "a file is uploaded to the drop")
  local files = services.dropList(reopened, "admin").files
  check(#files == 1 and files[1].name == "timer.lua", "the drop lists the file")
  check(services.dropGet(reopened, "admin", { name = "timer.lua" }).body == "print(1)",
    "a file downloads from the drop")
  check(services.dropPut(reopened, "admin",
    { name = "big.txt", body = string.rep("x", services.DROP_MAX + 1) }).error ~= nil,
    "oversized uploads are refused")

  services.boardSetAdmin(reopened, "admin", "")
  check(services.boardDeleteRoom(reopened, "admin", { room = made.id, admin = "" }).error ~= nil,
    "without an admin password nobody can moderate")
  services.boardSetAdmin(reopened, "admin", "boss")

  local webService = dofile("slate/lib/web.lua")({
    pool = { open = function() return reopened end },
    config = { poolName = "raid" },
  }, util)
  webService.service = { key = "board", name = "Slate Board" }
  webService.handler = services.handler("board", reopened, "admin")
  local serviceSite = webService.site(reopened, webAccount)
  check(serviceSite.service == "board" and serviceSite.serviceName == "Slate Board",
    "a host can offer a named service")
  local reply = webService.serve(reopened, webAccount, {
    web = webService.VERSION, id = "ask-1", from = 9, kind = "ask", action = "list", args = {},
  })
  check(reply and reply.kind == "result" and reply.result.rooms ~= nil,
    "a service request is answered with a result")
  webService.only = { ["notes.md"] = true }
  local filtered = webService.files(reopened, webAccount)
  check(#filtered == 1 and filtered[1].name == "notes.md",
    "a host only shares the ticked files")

  webService.handler = nil
  webService.offers = {
    { key = "board", name = "Slate Board" },
    { key = "mail", name = "Slate Mail" },
  }
  local catalog = webService.serve(reopened, webAccount, {
    web = webService.VERSION, id = "cat-1", from = 9, kind = "catalog",
  })
  check(type(catalog) == "table" and #catalog.replies == 3,
    "one server lists its page and two services", catalog and #catalog.replies)
  check(catalog.replies[2].site.service == "board" and catalog.replies[3].site.service == "mail",
    "each service is its own directory entry")

  webService.handlers = { mail = function(action) return { ok = true, action = action } end }
  local routed = webService.serve(reopened, webAccount, {
    web = webService.VERSION, id = "ask-2", from = 9, kind = "ask",
    service = "mail", action = "boxes", args = {},
  })
  check(routed and routed.kind == "result" and routed.result.ok,
    "asks are routed to the right service")
  local missing = webService.serve(reopened, webAccount, {
    web = webService.VERSION, id = "ask-3", from = 9, kind = "ask",
    service = "drop", action = "list", args = {},
  })
  check(missing and missing.kind == "error", "a service the server does not run is refused")

  local hosting = dofile("slate/lib/hosting.lua")({ root = "slate" }, util)
  hosting.save(reopened, webAccount, { server = 7, services = { board = true } })
  local marker = hosting.load(reopened, webAccount)
  check(marker and marker.server == 7 and marker.services.board,
    "the server marker is readable")
  check(hosting.offers(reopened, webAccount, "board"), "the marker says which service is on")
  check(not hosting.offers(reopened, webAccount, "mail"),
    "a service that is off is not offered")
  hosting.clear(reopened, webAccount)
  check(hosting.load(reopened, webAccount) == nil, "stopping the server clears the marker")

  for _, name in ipairs({ "calc", "paint", "board", "mail", "drop", "server" }) do
    local app = dofile("slate/apps/" .. name .. ".lua")
    check(type(app.run) == "function", "the " .. name .. " app loads")
  end
  local starter = io.open("slate/sites/index.txt", "r")
  check(starter ~= nil, "the starter site pages ship with Slate")
  if starter then starter:close() end
end

print("apps list")
-- applist reads the apps folder, so give the mock filesystem one to list.
-- The files themselves are loaded from the real project by dofile.
if not fs.isDir("/slate") then fs.makeDir("/slate") end
if not fs.isDir("/slate/apps") then fs.makeDir("/slate/apps") end
for _, name in ipairs({ "console", "files", "editor", "paint", "browser", "disks", "monitor", "jukebox", "printer", "webhost", "settings", "accounts" }) do
  local handle = fs.open("/slate/apps/" .. name .. ".lua", "w")
  if handle then handle.close() end
end
local applist = dofile("slate/lib/applist.lua")
local adminApps = applist({ root = "slate", account = { name = "Admin", admin = true } })
local hasSettingsApp, hasAccountsApp = false, false
for _, app in ipairs(adminApps) do
  if app.key == "settings" then hasSettingsApp = true end
  if app.key == "accounts" then hasAccountsApp = true end
end
check(#adminApps >= 5 and hasSettingsApp, "settings appears in the app list")
check(hasAccountsApp, "an administrator sees the accounts app")
local hasBrowser, hasWebhost = false, false
for _, app in ipairs(adminApps) do
  if app.key == "browser" then hasBrowser = true end
  if app.key == "webhost" then hasWebhost = true end
end
check(hasBrowser and hasWebhost, "the web apps appear in the app list")
check(adminApps[1].key == "console", "the console comes first in menus")
local guestApps = applist({ root = "slate", account = { name = "Guest", admin = false } })
local guestHasAccounts = false
for _, app in ipairs(guestApps) do
  if app.key == "accounts" then guestHasAccounts = true end
end
check(not guestHasAccounts, "a normal user does not see the accounts app")
local settingsApp = dofile("slate/apps/settings.lua")
check(settingsApp.name == "Settings" and type(settingsApp.run) == "function", "the settings app loads")

print("monitor board")
local monitorApp = dofile("slate/apps/monitor.lua")
local fakeDisk = {
  name = "raid",
  refresh = function() end,
  usage = function()
    return { files = 4, chunks = 12, free = 1048576, usable = 524288, online = 2, members = 3 }
  end,
  status = function()
    return {
      { id = 1, name = "left", online = true, free = 1048576, chunks = 6 },
      { id = 2, name = "right_drive_long_name", online = false, free = 0, chunks = 0 },
      { id = 3, name = "back", online = true, free = 0, chunks = 6 },
    }
  end,
}
local boardCtx = {
  util = util,
  pool = { open = function() return fakeDisk end },
  config = { poolName = "raid" },
}
for _, width in ipairs({ 16, 32, 60 }) do
  local items = monitorApp.board(boardCtx, width)
  local widest, rows = 0, 0
  for _, item in ipairs(items) do
    for _, piece in ipairs(ui.wrap(item.text, width)) do
      rows = rows + 1
      if #piece > widest then widest = #piece end
    end
  end
  check(#items > 0 and rows > 0 and widest <= width,
    "the monitor board wraps to a " .. width .. " wide monitor", widest)
end
local sawOffline = false
for _, item in ipairs(monitorApp.board(boardCtx, 32)) do
  if item.text:find("OFFLINE", 1, true) and item.colour == colors.red then sawOffline = true end
end
check(sawOffline, "an offline drive is shown in red")

print("desktop")
local fakeTerm = { writes = 0 }
function fakeTerm.write(text) fakeTerm.writes = fakeTerm.writes + 1 end
function fakeTerm.clear() end
function fakeTerm.clearLine() end
function fakeTerm.setCursorPos() end
function fakeTerm.getCursorPos() return 1, 1 end
function fakeTerm.setTextColor() end
function fakeTerm.getTextColor() return colors.white end
function fakeTerm.setBackgroundColor() end
function fakeTerm.getBackgroundColor() return colors.black end
function fakeTerm.getSize() return 60, 20 end
function fakeTerm.setCursorBlink() end
function fakeTerm.isColor() return true end
function fakeTerm.scroll() end
function fakeTerm.getLine() return "" end
function fakeTerm.native() return "the real terminal" end
function fakeTerm.redirect() return fakeTerm end

local events = {
  { "key", ui.keys.f9 },
  { "key", ui.keys.enter },
  { "char", "h" },
  { "char", "i" },
  { "key", ui.keys.enter },
  { "key", ui.keys.pageUp },
  { "mouse_scroll", -1, 5, 5 },
  { "terminate" },
}
local nextEvent = 1
local function fakePullRaw()
  local event = events[nextEvent]
  if not event then return "terminate" end
  nextEvent = nextEvent + 1
  return unpack(event)
end

local createdScreens = {}
local realNewScreen = screenModule.new
screenModule.new = function(width, height)
  local created = realNewScreen(width, height)
  createdScreens[#createdScreens + 1] = created
  return created
end

local oldTerm, oldPull, oldRaw = term, os.pullEvent, os.pullEventRaw
local oldTimer = os.startTimer
term, os.pullEvent, os.pullEventRaw = fakeTerm, fakePullRaw, fakePullRaw
os.startTimer = function() return 1 end

local desktopCtx = {
  root = "slate",
  ui = ui,
  util = util,
  pool = { open = function() return nil end },
  config = { poolName = "raid" },
  account = { name = "Admin", admin = false, key = "admin" },
  userconfig = userconfig,
  applist = applist,
  disk = { read = function() return nil end, write = function() return true end },
}
local outcome = gui.run(desktopCtx)

check(outcome == "logout", "the desktop returns an outcome on terminate", outcome)
check(term == fakeTerm, "the real terminal is back after the desktop")
check(os.pullEvent == fakePullRaw and os.pullEventRaw == fakePullRaw,
  "the real event functions are back after the desktop")
check(fakeTerm.writes > 0, "the desktop drew on the real terminal", fakeTerm.writes)
check(fakeTerm.native() == "the real terminal", "the real terminal still has native")

local foundGreeting, foundCommand = false, false
for _, buffer in ipairs(createdScreens) do
  local width, height = buffer:getSize()
  for y = 1, height do
    local line = buffer:getLine(y)
    if line:find("Slate OS console", 1, true) then foundGreeting = true end
    if line:find("hi: unknown command", 1, true) then foundCommand = true end
  end
end
check(foundGreeting, "the console window draws its greeting")
check(foundCommand, "typing and enter run a command inside the window")

-- The default desktop has a Console shortcut; clicking its tile opens it.
local clickEvents = { { "mouse_click", 1, 4, 7 }, { "terminate" } }
local clickIndex = 1
local function clickPull()
  local event = clickEvents[clickIndex]
  if not event then return "terminate" end
  clickIndex = clickIndex + 1
  return unpack(event)
end
createdScreens = {}
term, os.pullEvent, os.pullEventRaw = fakeTerm, clickPull, clickPull
os.startTimer = function() return 1 end
gui.run(desktopCtx)
local openedFromShortcut = false
for _, buffer in ipairs(createdScreens) do
  local width, height = buffer:getSize()
  for y = 1, height do
    if buffer:getLine(y):find("Slate OS console", 1, true) then openedFromShortcut = true end
  end
end
check(openedFromShortcut, "clicking a desktop shortcut opens that app")

-- Shortcut tiles take the desktop colour instead of cutting black boxes.
local navyValues = userconfig.defaults()
navyValues.background = "navy"
local navyText = util.serialize(navyValues)
local navyCtx = {
  root = "slate",
  ui = ui,
  util = util,
  pool = { open = function() return nil end },
  config = { poolName = "raid" },
  account = { name = "Admin", admin = false, key = "admin" },
  userconfig = userconfig,
  applist = applist,
  disk = { read = function() return navyText end, write = function() return true end },
}
createdScreens = {}
local function navyPull() return "terminate" end
term, os.pullEvent, os.pullEventRaw = fakeTerm, navyPull, navyPull
os.startTimer = function() return 1 end
gui.run(navyCtx)
local navyFrame
for _, buffer in ipairs(createdScreens) do
  local w, h = buffer:getSize()
  if w == 60 and h == 20 then navyFrame = buffer end
end
local tileChar, tileFg, tileBg = nil, nil, nil
if navyFrame then tileChar, tileFg, tileBg = navyFrame:cell(2, 6) end
check(tileChar == "+" and tileBg == colors.blue,
  "a shortcut tile takes the desktop colour", tostring(tileBg))

print("wallpaper setting")
do
  local picture = "users/admin/paintings/sign.paint"
  check(userconfig.sanitise({ wallpaper = picture }).wallpaper == picture,
    "a painting can be the desktop wallpaper")
  check(userconfig.sanitise({ wallpaper = "other/secret.paint" }).wallpaper == "",
    "a wallpaper outside the user's own or shared paintings is refused")
  check(userconfig.sanitise({ wallpaper = "users/admin/paintings/sign.txt" }).wallpaper == "",
    "only .paint files can be wallpaper")
end

print("settings screen")
local settingsDisk = { text = nil }
function settingsDisk.read(_, path) return settingsDisk.text end
function settingsDisk.write(_, path, body)
  settingsDisk.text = body
  return true
end
local screenValues = userconfig.defaults()
screenValues.shortcuts = { "console", "disks", "monitor" }
userconfig.save(settingsDisk, "admin", screenValues)

local screenApps = applist({ root = "slate", account = { name = "Admin", admin = false } })
local settingsKeys = { { "key", ui.keys.enter } }
for _ = 1, #screenApps do settingsKeys[#settingsKeys + 1] = { "key", ui.keys.down } end
settingsKeys[#settingsKeys + 1] = { "key", ui.keys.enter }
settingsKeys[#settingsKeys + 1] = { "key", ui.keys.down }
settingsKeys[#settingsKeys + 1] = { "key", ui.keys.enter }
settingsKeys[#settingsKeys + 1] = { "key", ui.keys.q }
settingsKeys[#settingsKeys + 1] = { "key", ui.keys.q }

local settingsIndex, settingsCalls = 1, 0
local function settingsPull()
  settingsCalls = settingsCalls + 1
  if settingsCalls > 60 then return "key", ui.keys.escape end
  local event = settingsKeys[settingsIndex]
  if not event then return "key", ui.keys.escape end
  settingsIndex = settingsIndex + 1
  return unpack(event)
end

os.pullEvent = settingsPull
local settingsOk, settingsErr = pcall(settingsApp.run, {
  root = "slate",
  ui = ui,
  util = util,
  userconfig = userconfig,
  applist = applist,
  account = { name = "Admin", admin = false, key = "admin" },
  disk = settingsDisk,
})
os.pullEvent = clickPull
check(settingsOk, "the settings screens run without errors", settingsErr)
local savedValues = util.unserialize(settingsDisk.text)
check(savedValues and savedValues.shortcuts[1] == "disks",
  "reordering moves the shortcut and saves it",
  savedValues and table.concat(savedValues.shortcuts, ","))
check(savedValues and savedValues.owner == "admin",
  "the settings file records which account owns it")

print("settings redraw button")
local redrawCalls = 0
local redrawEvents = {}
for _ = 1, 6 do redrawEvents[#redrawEvents + 1] = { "key", ui.keys.down } end
redrawEvents[#redrawEvents + 1] = { "key", ui.keys.enter }
local redrawIndex = 1
local function redrawPull()
  local event = redrawEvents[redrawIndex]
  if not event then return "key", ui.keys.escape end
  redrawIndex = redrawIndex + 1
  return unpack(event)
end
local redrawDisk = { text = nil }
function redrawDisk.read(_, path) return redrawDisk.text end
function redrawDisk.write(_, path, body)
  redrawDisk.text = body
  return true
end
userconfig.save(redrawDisk, "admin", userconfig.defaults())
local redrawCtx = {
  root = "slate",
  ui = ui,
  util = util,
  userconfig = userconfig,
  applist = applist,
  account = { name = "Admin", admin = false, key = "admin" },
  disk = redrawDisk,
  redrawDesktop = function() redrawCalls = redrawCalls + 1 end,
}
os.pullEvent = redrawPull
local redrawOk, redrawErr = pcall(settingsApp.run, redrawCtx)
os.pullEvent = clickPull
check(redrawOk, "the settings redraw button runs without errors", redrawErr)
check(redrawCalls == 1 and redrawCtx.settingsChanged == true,
  "the redraw button asks the desktop to repaint now")

print("taskbar")
local function taskLabels(count)
  local labels = {}
  for index = 1, count do labels[index] = " W" .. index .. " " end
  return labels
end
local fitOffset, fitted = gui.fitTasks(taskLabels(8), 40, 1)
check(fitOffset == 1 and #fitted == 8, "every task shows when they all fit")
local many = taskLabels(12)
fitOffset, fitted = gui.fitTasks(many, 20, 1)
check(fitOffset == 1 and #fitted > 0 and #fitted < #many,
  "the task strip shows a page when the windows do not fit")
local _, endPage = gui.fitTasks(many, 20, 99)
check(endPage[#endPage] and endPage[#endPage].index == #many,
  "scrolling reaches the last task")
local endOffset = select(1, gui.fitTasks(many, 20, 99))
check(endOffset > 1 and endOffset < #many, "scrolling stops before running past the end", endOffset)
local outside = false
for _, button in ipairs(endPage) do
  if button.x1 < 1 or button.x2 > 20 then outside = true end
end
check(not outside, "every task button stays inside the strip")
local _, empty = gui.fitTasks({}, 20, 1)
check(#empty == 0, "an empty taskbar has no buttons")

print("editor window")
mock.write("/note.lua", "")
local editorEvents = {
  { "char", "h" }, { "char", "e" }, { "char", "l" }, { "char", "l" }, { "char", "o" },
  { "key", ui.keys.f7 },
  { "key", ui.keys.escape },
}
local editorIndex = 1
local function editorPull()
  local event = editorEvents[editorIndex]
  if not event then return "key", ui.keys.escape end
  editorIndex = editorIndex + 1
  return unpack(event)
end
os.pullEvent = editorPull
local editorOk, editorErr = pcall(editorApp.run, { ui = ui, root = "slate" }, "/note.lua")
os.pullEvent = clickPull
check(editorOk, "the editor runs without errors", editorErr)
check(mock.read("/note.lua") == "hello", "typing and F7 save the file", mock.read("/note.lua"))

print("raid access")
local raidaccess = dofile("slate/lib/raidaccess.lua")
check(raidaccess.allowed({ key = "builder" }, "users/builder/notes.txt"),
  "a user can reach their own RAID path")
check(not raidaccess.allowed({ key = "builder" }, "users/admin/notes.txt"),
  "a user cannot reach another user's path")
check(raidaccess.allowed({ key = "builder", admin = true }, "users/admin/notes.txt"),
  "an administrator can reach every user path")
check(raidaccess.allowed({ key = "builder" }, "shared/plans.txt"),
  "the shared folder is open to every user")
check(not raidaccess.allowed({ key = "admin", admin = true }, "users/admin.user"),
  "account records are never browser files")
check(raidaccess.allowed({ key = "builder" }, "users"),
  "the users folder itself can be listed")

print("raid as one filesystem")
local raidCtx = { pool = { open = function() return reopened end }, config = { poolName = "raid" } }
local vfs = dofile("slate/lib/vfs.lua")(raidCtx)
check(vfs.isDir("/raid"), "the RAID appears as one folder")
check(util.contains(vfs.list("/") or {}, "raid"), "the computer root lists the RAID")
check(vfs.isDir("/raid/users/admin"), "each user has a folder in the RAID")

local raidFile = vfs.open("/raid/users/admin/notes.txt", "w")
check(raidFile ~= nil, "a file can be created inside the RAID")
if raidFile then
  raidFile.write("hi there")
  raidFile.close()
end
check(vfs.lastWriteError == nil, "the RAID keeps the new file", vfs.lastWriteError)
check(vfs.getSize("/raid/users/admin/notes.txt") == 8, "the RAID file reports its size")
check(vfs.exists("/raid/users/admin/notes.txt"), "the RAID file exists")
check(util.contains(vfs.list("/raid/users/admin") or {}, "notes.txt"),
  "the file is listed in the user's folder")

local raidRead = vfs.open("/raid/users/admin/notes.txt", "r")
check(raidRead ~= nil and raidRead.readAll() == "hi there", "the RAID file reads back")
if raidRead then raidRead.close() end

check(vfs.move("/raid/users/admin/notes.txt", "/raid/users/admin/renamed.txt"),
  "a RAID file can be renamed")
check(vfs.exists("/raid/users/admin/renamed.txt") and not vfs.exists("/raid/users/admin/notes.txt"),
  "the rename moved the RAID file")
check(vfs.delete("/raid/users/admin/renamed.txt"), "a RAID file can be deleted")
check(reopened:read("users/admin/renamed.txt") == nil, "the pool agrees the file is gone")

check(vfs.makeDir("/raid/users/admin/empty"), "an empty RAID folder can be made")
check(vfs.isDir("/raid/users/admin/empty"), "the empty RAID folder stays")
check(util.contains(vfs.list("/raid/users/admin") or {}, "empty"), "the empty folder is listed")
check(not util.contains(vfs.list("/raid/users/admin") or {}, ".keep"),
  "folder markers stay hidden from the listing")
check(vfs.delete("/raid/users/admin/empty"), "the empty RAID folder can be removed")
check(vfs.exists("/raid/users/admin/empty") == false, "the removed folder is gone")

mock.write("/outside.txt", "from the computer")
check(vfs.copy("/outside.txt", "/raid/users/admin/outside.txt"),
  "a computer file can be copied into the RAID")
local copied = vfs.open("/raid/users/admin/outside.txt", "r")
check(copied ~= nil and copied.readAll() == "from the computer", "the RAID copy holds the same text")
if copied then copied.close() end

local brokenPool = {
  manifest = { files = {} },
  refreshed = 0,
  refresh = function() end,
  list = function() return {} end,
  read = function() return nil, "no such file" end,
  write = function() return nil, "the pool is full" end,
  delete = function() return nil, "no such file" end,
  usage = function() return { free = 0, usable = 0 } end,
}
local fullVfs = dofile("slate/lib/vfs.lua")({
  pool = { open = function() return brokenPool end },
  config = { poolName = "raid" },
})
local full = fullVfs.open("/raid/x.txt", "w")
check(full ~= nil, "a write handle opens even when the pool is full")
if full then
  full.write("data")
  full.close()
end
check(fullVfs.lastWriteError and fullVfs.lastWriteError:find("full") ~= nil,
  "a refused RAID write says why instead of crashing", fullVfs.lastWriteError)

print("editor in the RAID")
local raidEditorEvents = {
  { "char", "R" }, { "char", "a" }, { "char", "i" }, { "char", "d" },
  { "key", ui.keys.f7 },
  { "key", ui.keys.escape },
}
local raidEditorIndex = 1
local function raidEditorPull()
  local event = raidEditorEvents[raidEditorIndex]
  if not event then return "key", ui.keys.escape end
  raidEditorIndex = raidEditorIndex + 1
  return unpack(event)
end
os.pullEvent = raidEditorPull
local raidEditorOk, raidEditorErr = pcall(editorApp.run, {
  ui = ui, util = util, root = "slate",
  pool = { open = function() return reopened end },
  config = { poolName = "raid" },
}, "/raid/users/admin/typed.txt")
os.pullEvent = clickPull
check(raidEditorOk, "the editor opens a RAID file without errors", raidEditorErr)
check(reopened:read("users/admin/typed.txt") == "Raid",
  "the editor saves a new file into the RAID", reopened:read("users/admin/typed.txt"))

print("RAID folders per user")
local builder = accounts.create(reopened, "Builder", "pw", false)
check(builder ~= nil, "a normal account exists for the folder test")
local asBuilder = dofile("slate/lib/vfs.lua")({
  pool = { open = function() return reopened end },
  config = { poolName = "raid" },
  account = { key = builder.key, admin = false },
})
local builderNames = asBuilder.list("/raid/users") or {}
check(util.contains(builderNames, builder.key), "a user sees their own folder in the RAID")
check(not util.contains(builderNames, "admin"), "a user does not see other users' folders")
check(not util.contains(builderNames, builder.key .. ".user"),
  "account records are hidden from the browser")
check(asBuilder.isDir("/raid/users/admin") == false, "another user's folder is not browsable")
check(asBuilder.exists("/raid/users/admin/typed.txt") == false,
  "another user's file is not visible")
local denied, deniedWhy = asBuilder.open("/raid/users/admin/typed.txt", "r")
check(denied == nil and tostring(deniedWhy):find("own folder") ~= nil,
  "reading another user's file is refused", deniedWhy)
local ownFile = asBuilder.open("/raid/users/" .. builder.key .. "/mine.txt", "w")
check(ownFile ~= nil, "a user can write in their own folder")
if ownFile then
  ownFile.write("mine")
  ownFile.close()
end
check(reopened:read("users/" .. builder.key .. "/mine.txt") == "mine",
  "the user's file lands in their own RAID folder")
check(asBuilder.delete("/raid/users/admin/typed.txt") == nil,
  "deleting another user's file is refused")
check(asBuilder.delete("/raid/users/admin.user") == nil,
  "account records cannot be deleted from the browser")

local asAdmin = dofile("slate/lib/vfs.lua")({
  pool = { open = function() return reopened end },
  config = { poolName = "raid" },
  account = { key = "admin", admin = true },
})
check(util.contains(asAdmin.list("/raid/users") or {}, builder.key),
  "an administrator sees every user folder")
check(asAdmin.exists("/raid/users/" .. builder.key .. "/mine.txt"),
  "an administrator can reach any user's files")
check(not util.contains(asAdmin.list("/raid/users") or {}, builder.key .. ".user"),
  "account records stay hidden even for administrators")

screenModule.new = realNewScreen
term, os.pullEvent, os.pullEventRaw = oldTerm, oldPull, oldRaw
os.startTimer = oldTimer

local function edgeCaseChecks()
print("circle plots")
do
  local circle = dofile("slate/lib/circle.lua")

  local function connected(rows)
    for y = 1, #rows do
      for x = 1, #rows[y] do
        if rows[y]:sub(x, x) == "#" then
          local neighbours = 0
          for dy = -1, 1 do
            for dx = -1, 1 do
              if dx ~= 0 or dy ~= 0 then
                local other = rows[y + dy]
                if other and other:sub(x + dx, x + dx) == "#" then
                  neighbours = neighbours + 1
                end
              end
            end
          end
          if neighbours == 0 then return false end
        end
      end
    end
    return true
  end

  local oneRows = circle.plot(1)
  check(#oneRows == 1 and oneRows[1] == "#", "a single block is a one block circle")
  for _, diameter in ipairs({ 2, 3, 4, 5, 8, 11, 17 }) do
    local rows, stats = circle.plot(diameter)
    check(#rows == diameter and stats.filled >= stats.edge and connected(rows),
      "a " .. diameter .. " block circle is one connected outline")
  end
  local _, tinyStats = circle.plot(0)
  check(tinyStats.diameter == 1, "a zero diameter becomes one block")
  local _, hugeStats = circle.plot(500)
  check(hugeStats.diameter == 64, "a huge diameter is capped at 64")
  local _, evenStats = circle.plot(8)
  check(evenStats.centre == "a 2x2 centre", "an even circle says it has a 2x2 centre")
  local _, oddStats = circle.plot(9)
  check(oddStats.centre == "one centre block", "an odd circle says it has one centre block")
end

print("board edges")
do
  local services = dofile("slate/lib/services.lua")({ root = "slate" }, util)
  services.boardSetAdmin(reopened, "admin", "boss")

  local first = services.boardCreate(reopened, "admin", { name = "Traders", owner = "Admin" })
  check(first.id ~= nil, "a room can be made")
  local second = services.boardCreate(reopened, "admin",
    { name = " traders ", owner = "Admin" })
  check(second.error ~= nil, "a room name is unique regardless of case and spaces")

  check(services.boardList(reopened, "admin").admin == true,
    "the board tells clients an admin password is set")
  services.boardSetAdmin(reopened, "admin", "")
  check(services.boardList(reopened, "admin").admin == false,
    "the board tells clients when admin is off")
  services.boardSetAdmin(reopened, "admin", "boss")

  local put = services.dropPut(reopened, "admin", { name = "same.txt", body = "one", from = "A" })
  local again = services.dropPut(reopened, "admin", { name = "same.txt", body = "two", from = "A" })
  check(put.ok and not put.replaced, "a new upload is not a replacement")
  check(again.ok and again.replaced, "uploading the same name reports a replacement")
end

print("hosting marker")
do
  local hosting = dofile("slate/lib/hosting.lua")({ root = "slate" }, util)
  local owner = { key = "admin", name = "Admin" }
  hosting.save(reopened, owner, {
    server = 12, session = "one", services = { board = true },
    pages = { "a.txt", "b.txt" },
  })
  local record = hosting.load(reopened, owner)
  check(record.session == "one" and #record.pages == 2,
    "the marker records the session and the hosted pages")
  hosting.clear(reopened, owner, "two")
  check(hosting.load(reopened, owner) ~= nil,
    "another server window cannot clear this marker")
  hosting.clear(reopened, owner, "one")
  check(hosting.load(reopened, owner) == nil, "the server clears its own marker")
end

print("a whole web of computers")
do
  local services = dofile("slate/lib/services.lua")({ root = "slate" }, util)
  local players = {
    { key = "ann", name = "Ann" },
    { key = "ben", name = "Ben" },
    { key = "cara", name = "Cara" },
    { key = "dev", name = "Dev" },
  }
  for _, player in ipairs(players) do
    reopened:write("users/" .. player.key .. "/.keep", "")
    reopened:write("users/" .. player.key .. "/public/.keep", "")
    reopened:write("users/" .. player.key .. "/public/page.txt", "page by " .. player.name)
  end

  local hosts = {}
  for index, player in ipairs(players) do
    local instance = dofile("slate/lib/web.lua")({
      pool = { open = function() return reopened end },
      config = { poolName = "raid" },
    }, util)
    instance.computerId = function() return 100 + index end
    instance.offers = {
      { key = "board", name = "Slate Board" },
      { key = "mail", name = "Slate Mail" },
    }
    instance.handlers = {
      board = services.handler("board", reopened, player.key),
      mail = services.handler("mail", reopened, player.key),
    }
    hosts[index] = { net = instance, account = player }
  end

  local function catalogue()
    local sites, seen = {}, {}
    for _, host in ipairs(hosts) do
      local reply = host.net.serve(reopened, host.account, {
        web = host.net.VERSION, id = "cat", from = 0, kind = "catalog",
      })
      for _, one in ipairs(reply.replies or {}) do
        local site = one.site
        local key = tostring(site.server) .. "|" .. tostring(site.name)
        if not seen[key] then
          seen[key] = true
          sites[#sites + 1] = site
        end
      end
    end
    return sites
  end

  local sites = catalogue()
  check(#sites == 12, "four computers offer 12 sites between them", #sites)
  local boards, mails, pages = 0, 0, 0
  for _, site in ipairs(sites) do
    if site.service == "board" then
      boards = boards + 1
    elseif site.service == "mail" then
      mails = mails + 1
    else
      pages = pages + 1
    end
  end
  check(boards == 4 and mails == 4 and pages == 4,
    "every page and service is listed once", boards .. "/" .. mails .. "/" .. pages)

  local sent = hosts[2].net.serve(reopened, hosts[2].account, {
    web = hosts[2].net.VERSION, id = "fleet-ask", from = 99, server = 102,
    service = "mail", kind = "ask", action = "send",
    args = { to = "Ann", from = "Ben", subject = "Hi", body = "one" },
  })
  check(sent.kind == "result" and sent.result.ok, "a client can write to another server")
  check(#services.mailInbox(reopened, "ben", { user = "Ann" }).messages == 1,
    "the message is in that server's mailbox")
  check(#services.mailInbox(reopened, "cara", { user = "Ann" }).messages == 0,
    "another server's mailbox is untouched")

  table.remove(hosts, 3)
  check(#catalogue() == 9, "an offline computer removes only its own sites")
end

print("one modem, several apps")
do
  local modemState = { opened = {}, sent = {}, closed = 0 }
  mock.addPeripheral("modem_bus", "modem", {
    isWireless = function() return true end,
    open = function(channel) modemState.opened[channel] = true end,
    close = function() modemState.closed = modemState.closed + 1 end,
    transmit = function(channel, reply, message)
      modemState.sent[#modemState.sent + 1] = message
    end,
  })

  local net = dofile("slate/lib/web.lua")({
    pool = { open = function() return reopened end },
    config = { poolName = "raid" },
  }, util)
  local opened = net.open()
  check(opened >= 1 and net.online, "an attached modem puts the computer online")
  check(modemState.opened[net.CHANNEL] == true, "the web channel is opened")
  local before = #modemState.sent
  net.send({ web = net.VERSION, kind = "test" })
  check(#modemState.sent == before + 1, "the web transmits on its channel")
  local closes = modemState.closed
  net.close()
  check(modemState.closed == closes,
    "closing one app's web leaves the shared channel open")
  check(not net.online, "a closed web is offline for its own app")
end

end

edgeCaseChecks()

print("format")
local formatted = pool.format("raid2", { mirror = 2 })
check(formatted ~= nil and formatted:fileCount() == 0, "format starts a fresh, empty pool")
check(pool.open("raid") == nil, "the old pool index is gone after format")

print("")
print(string.format("%d checks, %d failed", checksRun, failures))
if failures > 0 then os.exit(1) end
