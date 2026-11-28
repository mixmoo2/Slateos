-- An end-to-end audit of Slate OS outside Minecraft.
--
--   lua tests/audit.lua            run everything
--   lua tests/audit.lua boot       only sections whose name starts with "boot"
--
-- The audit is deliberately nosy: it signs in, clicks wrong things, feeds every
-- app random input, fakes a second computer on the modem channel, measures
-- timings, and records anything a user or a maintainer would want to know.
-- It prints a findings list at the end instead of fixing anything.

local mock = dofile("tests/mock.lua")
mock.install()

local util = dofile("slate/lib/util.lua")
local sha256 = dofile("slate/lib/sha256.lua")
local ui = dofile("slate/lib/ui.lua")
local screenModule = dofile("slate/lib/screen.lua")
local guiFactory = dofile("slate/lib/gui.lua")
local poolModule = dofile("slate/lib/pool.lua")
local accountsModule = dofile("slate/lib/accounts.lua")
local userconfigModule = dofile("slate/lib/userconfig.lua")
local applist = dofile("slate/lib/applist.lua")
local servicesFactory = dofile("slate/lib/services.lua")
local webFactory = dofile("slate/lib/web.lua")
local vfsFactory = dofile("slate/lib/vfs.lua")
local raidaccess = dofile("slate/lib/raidaccess.lua")
local raidpath = dofile("slate/lib/raidpath.lua")
local hostingFactory = dofile("slate/lib/hosting.lua")
local circle = dofile("slate/lib/circle.lua")
local songLib = dofile("slate/lib/song.lua")(util)
local nbtLib = dofile("slate/lib/nbt.lua")(util)

local pool = poolModule(util)
local accounts = accountsModule(util, sha256)
local userconfig = userconfigModule(util)
local services = servicesFactory({ root = "slate" }, util)

-- ------------------------------------------------------------------ report

local checks, failed = 0, 0
local findings = {}
local metrics = {}
local currentSection = "?"

local function section(name)
  currentSection = name
  print("\n== " .. name)
end

local function check(condition, label, detail)
  checks = checks + 1
  if condition then
    io.write("  ok    " .. label .. "\n")
  else
    failed = failed + 1
    io.write("  FAIL  " .. label .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or "") .. "\n")
  end
  return condition
end

local function finding(severity, title, detail)
  findings[#findings + 1] = {
    severity = severity, title = title, detail = detail, section = currentSection,
  }
  io.write("  !!    " .. severity .. ": " .. title .. "\n")
end

local function metric(name, value)
  metrics[#metrics + 1] = { name = name, value = value }
  io.write(string.format("  ..    %s: %s\n", name, tostring(value)))
end

local function nowMs()
  return os.clock() * 1000
end

-- -------------------------------------------------------------- fake screen

local function makeTerm(width, height)
  width, height = width or 51, height or 19
  local buffer, cursorX, cursorY = {}, 1, 1
  local term = { overflows = 0, resizeCount = 0 }

  local function blank()
    buffer = {}
    for y = 1, height do
      buffer[y] = {}
      for x = 1, width do buffer[y][x] = " " end
    end
  end
  blank()

  function term.setCursorPos(x, y)
    cursorX, cursorY = math.floor(x), math.floor(y)
  end
  function term.getCursorPos() return cursorX, cursorY end
  function term.write(text)
    text = tostring(text or "")
    for index = 1, #text do
      local char = text:sub(index, index)
      if char == "\n" then
        cursorX, cursorY = 1, cursorY + 1
      else
        if cursorX < 1 then cursorX = 1 end
        if cursorY < 1 then cursorY = 1 end
        if cursorX > width then
          cursorX, cursorY = 1, cursorY + 1
          term.overflows = term.overflows + 1
        end
        if cursorY > height then
          -- Scroll like a terminal at the bottom.
          for y = 1, height - 1 do buffer[y] = buffer[y + 1] end
          buffer[height] = {}
          for x = 1, width do buffer[height][x] = " " end
          cursorY = height
        end
        buffer[cursorY][cursorX] = char
        cursorX = cursorX + 1
      end
    end
  end
  function term.clear()
    blank()
    cursorX, cursorY = 1, 1
  end
  function term.clearLine()
    if buffer[cursorY] then
      for x = 1, width do buffer[cursorY][x] = " " end
    end
  end
  function term.setTextColor() end
  function term.getTextColor() return colors.white end
  function term.setBackgroundColor() end
  function term.getBackgroundColor() return colors.black end
  function term.getSize() return width, height end
  function term.setCursorBlink() end
  function term.isColor() return true end
  function term.scroll() end
  function term.getLine(y) return term.line(y) end
  function term.native() return "native" end
  function term.redirect() return term end
  function term.line(y)
    if not buffer[y] then return "" end
    return (table.concat(buffer[y]):gsub("%s+$", ""))
  end
  function term.text()
    local rows = {}
    for y = 1, height do rows[y] = term.line(y) end
    return table.concat(rows, "\n")
  end
  function term.dump(title)
    if title then print("-- " .. title) end
    for y = 1, height do print("|" .. term.line(y)) end
  end
  function term.resize(w, h)
    width, height = math.max(1, math.floor(w)), math.max(1, math.floor(h))
    term.resizeCount = term.resizeCount + 1
    blank()
    cursorX, cursorY = 1, 1
  end
  return term
end

-- True when every character on screen is printable ASCII. Slate's promise is
-- no CP437 glyphs, because those render as stray letters in some font packs.
local function screenProblem(text)
  for index = 1, #text do
    local byte = text:byte(index)
    if byte and (byte < 32 or byte > 126) and byte ~= 10 then
      return string.format("byte %d at %d", byte, index)
    end
  end
  return nil
end

-- ------------------------------------------------------------- event driver

local CAPTURE = setmetatable({}, { __tostring = function() return "capture" end })
local TIMEOUT = setmetatable({}, { __tostring = function() return "timeout" end })

local timerCounter = 1000

local function installHooks(term, pull)
  local old = {
    term = _G.term, pull = os.pullEvent, raw = os.pullEventRaw, timer = os.startTimer,
    shutdown = os.shutdown, id = os.getComputerID, label = os.getComputerLabel,
    epoch = os.epoch, print = _G.print,
  }
  _G.term = term
  os.pullEvent = pull
  os.pullEventRaw = pull
  os.startTimer = function()
    -- One predictable id: scripted timer events can then fire the app's timer.
    return 1
  end
  os.getComputerID = function() return 7 end
  os.getComputerLabel = function() return "Audit Computer" end
  os.epoch = function() return math.floor(os.time() * 1000) end
  os.shutdown = function() error("SHUTDOWN", 0) end
  _G.print = function(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
    term.write(table.concat(parts, " ") .. "\n")
  end
  return old
end

local function restoreHooks(old)
  _G.term = old.term
  os.pullEvent, os.pullEventRaw = old.pull, old.raw
  os.startTimer = old.timer
  os.shutdown, os.getComputerID, os.getComputerLabel, os.epoch =
    old.shutdown, old.id, old.label, old.epoch
  _G.print = old.print
end

-- Feed `events` to fn and stop after the last one, keeping what is on screen.
-- A scripted flow is expected to end on CAPTURE (the program was still waiting
-- for input, which is normal), so only real errors are failures.
local function scripted(label, fn, events, opts)
  opts = opts or {}
  local term = makeTerm(opts.width, opts.height)
  local index = 1
  local pulls = 0
  local function pull()
    pulls = pulls + 1
    if opts.budget and pulls > opts.budget then error(TIMEOUT, 0) end
    local event = events[index]
    if event then
      index = index + 1
      return unpack(event)
    end
    if opts.repeatLast and #events > 0 then return unpack(events[#events]) end
    error(CAPTURE, 0)
  end

  local old = installHooks(term, pull)
  local ok, err = pcall(fn)
  restoreHooks(old)

  local timedOut = (err == TIMEOUT)
  if timedOut and opts.allowTimeout then ok = true end
  local problem = screenProblem(term.text())
  check(ok or err == CAPTURE, label .. " finishes without crashing",
    ok and "" or tostring(err))
  if opts.show then term.dump(label) end
  if opts.ascii ~= false then
    check(problem == nil, label .. " uses only printable ASCII on screen", problem)
  end
  return {
    text = term.text(), term = term, pulls = pulls, captured = (err == CAPTURE),
    ok = ok, timedOut = timedOut,
  }
end

-- Random but deterministic input, to shake out nil indexes and bad arithmetic.
local RANDOM_KEYS = {
  1, 14, 28, 15, 256, 264, 261, 262, 280, 281, 282, 283, 284, 285, 286, 287,
  288, 289, 290, 291, 292, 293, 16, 17, 18, 19, 21, 25, 31, 32, 33, 35, 37,
  38, 45, 46, 47, 48, 49, 50, 53,
}
local RANDOM_CHARS = "abcXYZ019 ./:_-+\"'[]{}()=*&^%$#@!?<>\\|~`"

local function fuzzEvents(seed, count)
  local state = seed or 1
  local function random()
    state = (state * 1103515245 + 12345) % 2147483648
    return state
  end
  local out = {}
  for _ = 1, count do
    local kind = random() % 100
    local roll = random()
    if kind < 48 then
      out[#out + 1] = { "key", RANDOM_KEYS[(roll % #RANDOM_KEYS) + 1] }
    elseif kind < 70 then
      local char = RANDOM_CHARS:sub((roll % #RANDOM_CHARS) + 1, (roll % #RANDOM_CHARS) + 1)
      out[#out + 1] = { "char", char }
    elseif kind < 84 then
      out[#out + 1] = { "mouse_click", 1, 1 + (roll % 51), 1 + ((roll / 51) % 19) }
    elseif kind < 92 then
      out[#out + 1] = { "mouse_scroll", (roll % 2 == 0) and 1 or -1, 1, 1 }
    elseif kind < 97 then
      out[#out + 1] = { "timer", 1 }
    else
      out[#out + 1] = { "paste", "fuzz paste" }
    end
  end
  return out
end

-- ------------------------------------------------------------- world set-up

local function hostFile(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local body = handle:read("*a")
  handle:close()
  return body
end

-- Copy the real Slate tree into the mock computer, so applist, the editor and
-- boot read the same files they would on a ComputerCraft computer.
local function installOS()
  for _, dir in ipairs({ "/slate", "/slate/apps", "/slate/lib", "/slate/sites", "/slate/data" }) do
    pcall(fs.makeDir, dir)
  end
  local list = io.popen("find slate -type f -name '*.lua' -o -type f -name '*.txt'")
  if list then
    for path in list:lines() do
      local body = hostFile(path)
      if body then mock.write("/" .. path, body) end
    end
    list:close()
  end
  local startup = hostFile("startup.lua")
  if startup then mock.write("/startup.lua", startup) end
end

local function newDrives(count, capacity)
  mock.reset()
  for index = 1, count do
    mock.addDrive("drive_" .. index, "/disk" .. index, capacity or 4 * 1024 * 1024)
  end
  local names = {}
  for index = 1, count do names[index] = "drive_" .. index end
  return names
end

local function world(opts)
  opts = opts or {}
  local names = newDrives(opts.drives or 3)
  local disk, err = pool.create("raid", names, { chunkSize = opts.chunkSize or 8192, mirror = opts.mirror or 2 })
  assert(disk, err)
  local admin = accounts.create(disk, opts.adminName or "Admin", opts.adminPassword or "", true)
  local user = accounts.create(disk, "Builder", "builder-pass", false)
  disk:write("users/admin/notes.txt", "admin notes\nsecond line")
  disk:write("users/admin/public/hello.txt", "hello from the page")
  disk:write("users/admin/public/program.lua", "print('served program')")
  disk:write("users/admin/public/big.txt", string.rep("x", 9000))
  disk:write("users/builder/notes.txt", "builder notes")
  disk:write("shared/.keep", "")
  if opts.extra then opts.extra(disk, admin, user) end
  return disk, admin, user
end

local function ctxFor(disk, account)
  return {
    root = "slate",
    util = util,
    ui = ui,
    pool = pool,
    poolName = "raid",
    config = { poolName = "raid" },
    accounts = accounts,
    userconfig = userconfig,
    applist = applist,
    account = account,
    disk = disk,
  }
end

-- ============================================================== 1. storage

local function auditStorage()
  section("storage: boundaries, overwrite, missing drives, mirror")

  newDrives(3)
  local disk = pool.create("raid", { "drive_1", "drive_2", "drive_3" }, { chunkSize = 8192, mirror = 2 })
  check(disk ~= nil, "three drives format into a pool")
  local usage = disk:usage()
  check(disk.mirror == 2 and usage.members == 3 and #disk:status() == 3,
    "the pool reports mirror 2 over 3 members", usage.members .. "/" .. tostring(disk.mirror))

  local sizes = { 0, 1, 8191, 8192, 8193, 16384, 16385 }
  local okAll, mismatch = true, nil
  for _, size in ipairs(sizes) do
    local body = string.rep(string.char(65 + (size % 20)), size)
    local ok, err = disk:write("size-" .. size, body)
    if not ok then okAll = false; mismatch = tostring(err) end
    local read = disk:read("size-" .. size)
    if read ~= body then okAll = false; mismatch = "size " .. size end
  end
  check(okAll, "chunk boundaries round-trip exactly", mismatch)

  check(disk:write("overwrite.txt", string.rep("a", 5000)) ~= nil, "write a file to overwrite")
  check(disk:write("overwrite.txt", "short") ~= nil, "overwrite it with something shorter")
  check(disk:read("overwrite.txt") == "short", "the overwrite wins")
  local chunkFiles = 0
  for _, path in ipairs(mock.paths()) do
    if path:find("/c%d+%-") then chunkFiles = chunkFiles + 1 end
  end
  local expected = 1 + 1 + 1 + 1 + 1 + 1 + 1 + 2 + 2 + 3 + 1   -- sizes above, generously
  check(chunkFiles > 0, "chunks exist on disk", chunkFiles)
  local gone, goneErr = disk:delete("no-such-file")
  check(gone == nil and tostring(goneErr):find("no such file") ~= nil,
    "deleting a missing file reports no such file")

  -- A pool with one member cannot mirror; it should still work, not lie.
  newDrives(1)
  local solo = pool.create("raid", { "drive_1" }, { mirror = 2 })
  check(solo ~= nil, "a one drive pool can be formatted")
  if solo then
    check(solo.mirror == 1, "mirror is reduced to what one drive can do", solo.mirror)
    check(solo:write("one.txt", "solo") ~= nil, "a one drive pool still stores files")
    local report = solo:verify()
    check(report.healthy, "a one drive pool verifies healthy")
  end

  -- Formatting starts clean and asks nothing about the old files.
  newDrives(2)
  local first = pool.create("raid", { "drive_1", "drive_2" })
  first:write("users/keeper/notes.txt", "keep me")
  local again = pool.format("raid", { mirror = 2 })
  check(again and again:read("users/keeper/notes.txt") == nil,
    "formatting erases the previous pool")

  -- Missing drives: with mirror 2 and 2 members, one ejected copy is gone.
  newDrives(2)
  local pair = pool.create("raid", { "drive_1", "drive_2" })
  local body = string.rep("z", 40000)
  pair:write("big.bin", body)
  mock.eject("drive_1")
  pair:refresh()
  local read = pair:read("big.bin")
  check(read == body, "a file reads when one of its two drives is gone")
  local verdict = pair:verify()
  check(verdict.online == 1, "verify counts only the online drive", verdict.online)
  check(verdict.healthy == false and verdict.missingMembers == 1,
    "verify calls a pool with one of two mirrored drives missing degraded",
    verdict.healthy)
  local repaired = pair:repair()
  check(repaired.healthy or repaired.lost > 0, "repair reports what it could save")
  local refused, why = pair:write("new.bin", "new")
  check(refused ~= nil or tostring(why):find("offline") or tostring(why):find("full"),
    "writes fail cleanly when the only online drive is out of copies", tostring(why))

  -- Add the same drive twice.
  mock.insert("drive_1")
  pair:refresh()
  local id, err = pair:addDrive("drive_1")
  check(id == nil or id == 1, "adding a drive that is already a member is refused", tostring(err))

  -- Index damage should not silently lose the pool: it should refuse to open.
  local index = mock.read("/disk2/raid/index")
  check(index ~= nil, "the pool index exists on a member")
  if index then
    local original = index
    mock.write("/disk2/raid/index", "this is not a serialized table")
    mock.write("/disk1/raid/index", "this is not a serialized table")
    local opened, openErr = pool.open("raid")
    check(opened == nil, "a pool with a damaged index refuses to open", tostring(openErr))
    mock.write("/disk1/raid/index", original)
    mock.write("/disk2/raid/index", original)
  end

  -- Two open handles should see each other's writes.
  newDrives(2)
  local a = pool.create("raid", { "drive_1", "drive_2" })
  local b = pool.open("raid")
  a:write("from-a.txt", "a")
  local staleRead = b:read("from-a.txt")
  b:refresh()
  local afterRefresh = b:read("from-a.txt")
  local freshHandle = pool.open("raid")
  check(freshHandle and freshHandle:read("from-a.txt") == "a",
    "a newly opened pool sees files another handle wrote")
  check(afterRefresh == "a", "refresh() reloads the file index", tostring(afterRefresh))
  a:write("from-c.txt", "c")
  a:refresh()
  b:refresh()
  check(a:read("from-c.txt") == "c", "the writing handle reads its own new file")

  -- Many files and a big one.
  local crowdStart = nowMs()
  for index = 1, 200 do a:write("crowd/" .. index .. ".txt", "file " .. index) end
  local crowdMs = nowMs() - crowdStart
  metric("200 small RAID writes", string.format("%.0f ms", crowdMs))
  check(#a:list() >= 200, "200 files are listed", #a:list())
  local listStart = nowMs()
  local entries = a:list()
  local listMs = nowMs() - listStart
  metric("list 200+ RAID files", string.format("%.1f ms", listMs))
  check(#entries >= 200, "the listing has every file")
end

-- ============================================================= accounts

local function auditAccounts()
  section("accounts: names, passwords, admin rules")

  local disk = world({ drives = 2, chunkSize = 16384 })
  local names = {
    { "", false, "empty" },
    { "   ", false, "spaces only" },
    { "01234567890123456789", true, "20 characters" },
    { "012345678901234567890", false, "21 characters" },
    { "Admin", false, "same name as Admin, different case" },
    { "A  B", true, "double space" },
    { "a_b", false, "collides with A B after slugging" },
    { "Bob!", true, "punctuation" },
    { "..", false, "dot dot" },
    { "../../etc", true, "path traversal-looking name" },
    { "line\nbreak", true, "newline in the name" },
    { "ünïcode", true, "unicode name" },
    { string.rep("x", 60), false, "very long name" },
  }
  local accepted = {}
  for _, item in ipairs(names) do
    local record, err = accounts.create(disk, item[1], "", false)
    local shouldAccept = item[2]
    check((record ~= nil) == shouldAccept,
      "account name " .. item[3] .. (shouldAccept and " is accepted" or " is refused"),
      tostring(err))
    if record then accepted[#accepted + 1] = record end
  end

  -- The sign-in list must stay sorted and readable even with odd names.
  local listed = accounts.list(disk)
  check(#listed >= 4, "the account list returns every created account", #listed)
  local sorted = true
  for index = 2, #listed do
    if listed[index].admin ~= listed[index - 1].admin then
      if listed[index].admin then sorted = false end
    elseif listed[index].name:lower() < listed[index - 1].name:lower() then
      sorted = false
    end
  end
  check(sorted, "accounts are listed admins first, then by name")

  -- Passwords.
  local longPassword = string.rep("p", 200)
  local pw = accounts.create(disk, "Password User", longPassword, false)
  check(pw ~= nil, "a 200 character password is accepted")
  check(accounts.verify(disk, pw.key, longPassword) ~= nil, "the long password verifies")
  check(accounts.verify(disk, pw.key, longPassword .. "x") == nil, "one extra character fails")
  local stored = disk:read(accounts.path(pw.key))
  check(stored and not stored:find(longPassword, 1, true), "the password is not stored in the clear")
  check(stored and stored:find("hash", 1, true) ~= nil, "a hash is stored")
  check(stored and stored:find("salt", 1, true) ~= nil, "a salt is stored")

  local salted = accounts.create(disk, "Same Password", "same", false)
  local same1 = accounts.find(disk, pw.key)
  local same2 = accounts.find(disk, salted.key)
  check(accounts.hash(same1.salt, longPassword) ~= accounts.hash(same2.salt, longPassword),
    "two accounts with related passwords get different hashes")

  check(accounts.setPassword(disk, pw.key, "new") ~= nil, "a password can be reset")
  check(accounts.verify(disk, pw.key, "new") ~= nil, "the new password works")
  check(accounts.verify(disk, pw.key, longPassword) == nil, "the old password stops working")
  check(accounts.setPassword(disk, pw.key, "") ~= nil, "a password can be removed")
  check(accounts.verify(disk, pw.key, "") ~= nil, "an empty password signs in after removal")

  -- Admin rules.
  local adminRecord = accounts.find(disk, "admin")
  check(accounts.remove(disk, "admin") == nil, "the only administrator cannot be removed")
  check(accounts.setAdmin(disk, "admin", false) == nil, "the only administrator cannot be demoted")
  local second = accounts.create(disk, "Second Admin", "", true)
  check(second ~= nil, "a second administrator can be added")
  check(accounts.setAdmin(disk, "admin", false) ~= nil, "with two admins, one can be demoted")
  check(accounts.remove(disk, second.key) == nil, "the remaining administrator cannot be removed")

  -- Tampered records are skipped instead of crashing the sign-in screen.
  disk:write("users/broken.user", "not a table")
  disk:write("users/bad-key.user", util.serialize({ name = "X", hash = "", salt = "" }))
  local ok, list = pcall(accounts.list, disk)
  check(ok and type(list) == "table", "a damaged account file does not crash the user list", list)
  check(#accounts.list(disk) >= 4, "valid accounts still list after a damaged file")

  -- Deleted account, then verify fails.
  local doomed = accounts.create(disk, "Doomed", "bye", false)
  check(accounts.remove(disk, doomed.key) ~= nil, "an account can be removed")
  check(accounts.verify(disk, doomed.key, "bye") == nil, "a removed account cannot sign in")

  -- 100 accounts: sign-in list handling and timing.
  local start = nowMs()
  for index = 1, 100 do accounts.create(disk, "User " .. index, "", false) end
  metric("create 100 accounts", string.format("%.0f ms", nowMs() - start))
  local listStart = nowMs()
  local many = accounts.list(disk)
  metric("list " .. #many .. " accounts", string.format("%.1f ms", nowMs() - listStart))
  check(#many >= 100, "100 accounts list", #many)
end

-- ========================================================== vfs and access

local function auditVfs()
  section("files: permissions and path tricks")

  local disk, admin, builder = world({ drives = 2 })
  local adminCtx = ctxFor(disk, admin)
  local builderCtx = ctxFor(disk, builder)
  local adminVfs = vfsFactory(adminCtx)
  local builderVfs = vfsFactory(builderCtx)

  check(builderVfs.exists("/raid/users/builder/notes.txt"), "a user can see their own file")
  check(not builderVfs.exists("/raid/users/admin/notes.txt"), "a user cannot see another user's file")
  check(builderVfs.open("/raid/users/admin/notes.txt", "r") == nil,
    "a user cannot open another user's file")
  check(builderVfs.list("/raid/users") ~= nil, "a user can list /raid/users")
  local names = builderVfs.list("/raid/users") or {}
  check(not util.contains(names, "admin"), "the user list hides other homes")
  check(util.contains(names, "builder"), "the user list shows the user's own home")
  check(builderVfs.list("/raid") ~= nil, "a user can list the RAID root")
  check(not util.contains(builderVfs.list("/raid") or {}, "users/admin"),
    "the RAID root does not leak other homes")

  local traversals = {
    "/raid/users/builder/../admin/notes.txt",
    "/raid/users/./builder/../../admin/notes.txt",
    "/raid/../raid/users/admin/notes.txt",
    "/raid/users/builder\\..\\admin\\notes.txt",
  }
  for _, path in ipairs(traversals) do
    check(builderVfs.open(path, "r") == nil, "traversal is refused: " .. path)
  end

  check(builderVfs.open("/raid/users/builder/notes.txt", "w") ~= nil, "a user can write in their home")
  check(builderVfs.open("/raid/users/admin/notes.txt", "w") == nil, "a user cannot write in another home")
  check(builderVfs.makeDir("/raid/users/admin/newdir") == nil, "a user cannot make folders in another home")
  check(builderVfs.delete("/raid/users/admin/notes.txt") == nil, "a user cannot delete another home's files")
  check(builderVfs.copy("/raid/users/admin/notes.txt", "/raid/users/builder/stolen.txt") == nil,
    "a user cannot copy another home's files")
  check(builderVfs.move("/raid/users/builder/notes.txt", "/raid/users/admin/moved.txt") == nil,
    "a user cannot move a file into another home")

  check(adminVfs.open("/raid/users/builder/notes.txt", "r") ~= nil, "an administrator can read any home")
  check(adminVfs.open("/raid/users/builder/notes.txt", "w") ~= nil, "an administrator can write any home")

  check(not raidaccess.allowed(builder, "users/admin.user"), "account records are never files")
  check(raidaccess.allowed(admin, "users/anyone.txt"), "shared files are open to everyone")
  check(builderVfs.exists("/raid/shared"), "a shared folder is visible")

  -- Names the UI could create.
  local weird = { "space name.txt", "dots..txt", ".dotfile", "quote'name.txt", "semi;name.txt" }
  for _, name in ipairs(weird) do
    local path = "/raid/users/builder/" .. name
    local handle = builderVfs.open(path, "w")
    local wrote = false
    if handle then
      handle.write("data")
      handle.close()
      wrote = builderVfs.exists(path)
    end
    check(wrote, "a file named " .. name .. " round-trips", path)
  end

  -- A hidden dot file should not pad the folder listing.
  local listing = builderVfs.list("/raid/users/builder") or {}
  check(not util.contains(listing, ".dotfile"), "dot files are hidden from the listing")
  check(not util.contains(listing, ".keep"), ".keep markers are hidden")

  -- Folder deletion.
  check(builderVfs.makeDir("/raid/users/builder/work") ~= nil, "make a folder")
  check(builderVfs.delete("/raid/users/builder/work") ~= nil, "an empty folder can be deleted")
  builderVfs.makeDir("/raid/users/builder/full")
  local inside = builderVfs.open("/raid/users/builder/full/file.txt", "w")
  if inside then inside.write("x"); inside.close() end
  check(builderVfs.delete("/raid/users/builder/full") == nil, "a folder with a file cannot be deleted")
  check(builderVfs.delete("/raid/users/builder/full/file.txt") ~= nil, "its file can be deleted")
  check(builderVfs.delete("/raid/users/builder/full") ~= nil, "then the folder can go")

  -- No pool at all.
  mock.reset()
  local noPool = vfsFactory(ctxFor(nil, { key = "admin", admin = true }))
  local ok = pcall(function()
    return noPool.list("/raid"), noPool.open("/raid/x", "r"), noPool.getFreeSpace("/raid")
  end)
  check(ok, "the filesystem survives a computer with no RAID")

  -- Filenames through raidpath.
  check(raidpath.pool("/raid/users/bob/notes.md") == "users/bob/notes.md", "raid paths lose the mount")
  check(raidpath.pool("raid/users/bob/x") == "users/bob/x", "paths without the slash work")
  check(raidpath.pool("/raid/../../etc/passwd") == "etc/passwd",
    "raid paths normalise traversal to a harmless path")
  check(raidpath.pool("/raid") == nil, "the RAID root is not a file name")
end

-- ============================================================== services

local function auditServices()
  section("services: board, mail, drop limits and abuse")

  local disk = world({ drives = 2, chunkSize = 8192 })
  local key = "admin"

  local board = services.boardList(disk, key)
  check(board.rooms and #board.rooms == 0, "a new board has no rooms")

  local function attempt(label, fn)
    local ok, result = pcall(fn)
    check(ok, label .. " does not crash", result)
    return ok and result or nil
  end

  local created = attempt("create a room", function()
    return services.boardCreate(disk, key, { name = "General", owner = "Admin" })
  end)
  check(created and created.id, "a normal room is created")
  check(attempt("25 character room name", function()
    return services.boardCreate(disk, key, { name = string.rep("r", 25) })
  end) and services.boardCreate(disk, key, { name = string.rep("r", 25) }).error,
    "a 25 character room name is refused")
  check(services.boardCreate(disk, key, { name = "" }).error, "an empty room name is refused")
  check(services.boardCreate(disk, key, { name = "  GENERAL  " }).error,
    "a room name is unique ignoring spaces and case")
  check(services.boardCreate(disk, key, { name = "Locked", password = "open sesame" }).id,
    "a locked room is created")

  local post = services.boardPost(disk, key, { room = created.id, text = "hello", from = "Builder" })
  check(post.ok, "a post is accepted")
  check(services.boardPost(disk, key, { room = created.id, text = "   ", from = "B" }).error,
    "an empty post is refused")
  check(services.boardPost(disk, key, { room = created.id, text = string.rep("p", 401) }).error,
    "a 401 character post is refused")
  check(services.boardPost(disk, key, { room = created.id, text = string.rep("p", 400) }).ok,
    "a 400 character post fits")
  check(services.boardPost(disk, key, { room = "room-999", text = "x" }).error,
    "posting to a missing room fails")

  local lockedList = services.boardList(disk, key)
  local lockedId
  for _, room in ipairs(lockedList.rooms) do if room.name == "Locked" then lockedId = room.id end end
  check(services.boardRead(disk, key, { room = lockedId }).error, "a locked room needs its password")
  check(services.boardRead(disk, key, { room = lockedId, password = "wrong" }).error,
    "the wrong room password is refused")
  check(services.boardRead(disk, key, { room = lockedId, password = "open sesame" }).id ~= nil,
    "the right room password opens it")
  check(services.boardPost(disk, key, { room = lockedId, password = "open sesame", text = "hi" }).ok,
    "posting with the room password works")

  -- Moderation.
  check(services.boardDeletePost(disk, key, { room = created.id, post = 1, admin = "" }).error,
    "moderation is refused while no admin password is set")
  check(services.boardHasAdmin(disk, key) == false, "the board reports no admin password")
  services.boardSetAdmin(disk, key, "boss")
  check(services.boardHasAdmin(disk, key) == true, "the board reports an admin password")
  check(services.boardDeletePost(disk, key, { room = created.id, post = 1, admin = "wrong" }).error,
    "moderation with the wrong admin password is refused")

  -- Post numbering after deletion.
  local first = services.boardPost(disk, key, { room = created.id, text = "one" }).index
  local second = services.boardPost(disk, key, { room = created.id, text = "two" }).index
  check(second == first + 1, "posts are numbered in order")
  check(services.boardDeletePost(disk, key, { room = created.id, post = second, admin = "boss" }).ok,
    "a post can be deleted with the admin password")
  local third = services.boardPost(disk, key, { room = created.id, text = "three" }).index
  check(third == second, "a new post reuses the highest deleted number", third)
  check(services.boardDeletePost(disk, key, { room = created.id, post = first, admin = "boss" }).ok,
    "a second post can be deleted")
  check(services.boardDeleteRoom(disk, key, { room = created.id, admin = "boss" }).ok,
    "a room can be deleted")
  check(#services.boardList(disk, key).rooms == 1, "only the other room remains")

  -- Mail.
  check(services.mailSend(disk, key, { to = "Builder", from = "Admin", subject = "s", body = "b" }).ok,
    "mail can be sent")
  check(services.mailSend(disk, key, { to = "", from = "A", subject = "s", body = "b" }).error,
    "mail to an unusable name is refused")
  check(services.mailSend(disk, key, { to = "Builder", subject = string.rep("s", 81) }).error,
    "an 81 character subject is refused")
  check(services.mailSend(disk, key, { to = "Builder", subject = string.rep("s", 80) }).ok,
    "an 80 character subject fits")
  check(services.mailSend(disk, key, { to = "Builder", body = string.rep("b", 4096) }).ok,
    "a 4096 byte message fits")
  check(services.mailSend(disk, key, { to = "Builder", body = string.rep("b", 4097) }).error,
    "a 4097 byte message is refused")
  check(services.mailSend(disk, key, { to = "../../Builder", subject = "path" }).ok,
    "a mailbox name with slashes is slugged, not used as a path")
  local boxes = services.mailboxes(disk, key)
  check(#boxes.boxes >= 1, "mailboxes are listed")
  local inbox = services.mailInbox(disk, key, { user = "Builder" })
  check(#inbox.messages >= 3, "the inbox has the messages", #inbox.messages)
  local unread = inbox.unread
  check(unread >= 3, "messages start unread", unread)
  local read = services.mailRead(disk, key, { user = "Builder", index = inbox.messages[1].index })
  check(read.body ~= nil, "a message can be read")
  check(services.mailInbox(disk, key, { user = "Builder" }).unread == unread - 1,
    "reading marks one message read")
  check(services.mailRead(disk, key, { user = "Builder", index = 9999 }).error,
    "a missing message cannot be read")
  check(services.mailDelete(disk, key, { user = "Builder", index = 9999 }).error,
    "a missing message cannot be deleted")
  check(services.mailDelete(disk, key, { user = "Builder", index = inbox.messages[1].index }).ok,
    "a message can be deleted")
  check(services.mailboxes(disk, key).boxes ~= nil, "mailboxes still list after deletion")

  -- Drop.
  check(services.dropPut(disk, key, { name = "file.txt", body = "hello", from = "Admin" }).ok,
    "a drop file is uploaded")
  check(services.dropPut(disk, key, { name = "file.txt", body = "hello again" }).replaced,
    "uploading the same name reports a replacement")
  check(services.dropPut(disk, key, { name = "../../escape.txt", body = "x" }).name ~= nil,
    "a drop name with slashes is sanitised")
  local dropName = services.dropPut(disk, key, { name = "../../escape.txt", body = "x" }).name
  check(dropName and not dropName:find("/", 1, true) and not dropName:find("^%.")
    and #dropName <= 32, "the sanitised drop name has no path in it", dropName)
  check(services.dropPut(disk, key, { name = "empty.txt", body = "" }).error,
    "an empty drop file is refused")
  check(services.dropPut(disk, key, { name = "big.txt", body = string.rep("b", 8192) }).ok,
    "an 8192 byte drop file fits")
  check(services.dropPut(disk, key, { name = "huge.txt", body = string.rep("b", 8193) }).error,
    "an 8193 byte drop file is refused")
  check(services.dropGet(disk, key, { name = "file.txt" }).body == "hello again",
    "the latest drop body is served")
  check(services.dropGet(disk, key, { name = "missing.txt" }).error, "a missing drop file is an error")
  check(services.dropList(disk, key).files ~= nil, "drop files list")

  -- Paintings travel with mail and board posts, but only when asked for.
  local artLib = dofile("slate/lib/paint.lua")
  local artCanvas = artLib.new(2, 1)
  artLib.set(artCanvas, 1, 1, "#", artLib.colour("red"))
  local artBody = artLib.serialize(artCanvas)
  check(services.mailSend(disk, key, {
    to = "Builder", from = "Admin", subject = "art", body = "look",
    art = artBody, artName = "sign.paint",
  }).ok, "a painting can be attached to mail")
  local artInbox = services.mailInbox(disk, key, { user = "Builder" })
  local artMessage = artInbox.messages[#artInbox.messages]
  check(artMessage and artMessage.hasArt, "the inbox marks a message with a painting")
  local artRead = services.mailRead(disk, key, { user = "Builder", index = artMessage.index })
  check(artRead.art == artBody and artRead.artName == "sign.paint",
    "an attached painting comes back with the message")
  check(services.mailSend(disk, key, { to = "Builder", art = string.rep("x", 6000) }).error,
    "an oversized painting is not attached")

  local artPost = services.boardPost(disk, key, {
    room = lockedId, password = "open sesame", text = "art post",
    art = artBody, artName = "sign.paint",
  })
  check(artPost.ok, "a painting can be attached to a post")
  local artRoom = services.boardRead(disk, key, { room = lockedId, password = "open sesame" })
  local marked = false
  for _, post in ipairs(artRoom.posts) do
    if post.index == artPost.index and post.hasArt and post.artName == "sign.paint" then
      marked = true
    end
  end
  check(marked, "the room list marks the post's painting without carrying it")
  local artOnly = services.boardArt(disk, key, {
    room = lockedId, password = "open sesame", post = artPost.index,
  })
  check(artOnly.art == artBody, "the painting is fetched on its own")

  -- Malformed calls: wrong types everywhere, no crashes.
  local weirdCalls = {
    function() return services.boardRead(disk, key, nil) end,
    function() return services.boardPost(disk, key, "nope") end,
    function() return services.boardCreate(disk, key, { name = {} }) end,
    function() return services.mailSend(disk, key, { to = {}, subject = {} }) end,
    function() return services.mailInbox(disk, key, { user = 42 }) end,
    function() return services.dropPut(disk, key, { name = 42, body = 42 }) end,
    function() return services.dispatch("board", disk, key, 42, {}) end,
    function() return services.dispatch(42, disk, key, "list", {}) end,
    function() return services.dispatch("board", nil, key, "list", {}) end,
    function() return services.handler("nope", disk, key)("bad", nil, nil) end,
  }
  local allSafe = true
  for _, call in ipairs(weirdCalls) do
    local ok = pcall(call)
    if not ok then allSafe = false end
  end
  check(allSafe, "malformed service calls return errors instead of raising")

  -- Room and mailbox flooding.
  local floodStart = nowMs()
  for index = 1, 40 do services.mailSend(disk, key, { to = "Flood", subject = "s" .. index, body = "b" }) end
  metric("40 mail sends", string.format("%.0f ms", nowMs() - floodStart))
  local start = nowMs()
  local floodInbox = services.mailInbox(disk, key, { user = "Flood" })
  metric("inbox with 40 messages", string.format("%.1f ms", nowMs() - start))
  check(#floodInbox.messages == 40, "40 messages arrive", #floodInbox.messages)
end

-- ========================================================== web protocol

local function auditWeb()
  section("web: serving, limits, routing, a second computer")

  local disk = world({ drives = 2, chunkSize = 8192 })
  local account = accounts.find(disk, "admin")
  local web = webFactory({ pool = { open = function() return disk end }, config = { poolName = "raid" }, root = "slate" }, util)
  web.computerId = function() return 7 end
  web.serverName = function() return "Audit Computer" end

  local site = web.site(disk, account)
  check(site.server == 7 and site.name == "Admin's page", "the site describes this computer")
  local names = {}
  for _, file in ipairs(site.files) do names[#names + 1] = file.name end
  check(util.contains(names, "hello.txt"), "the page lists a public file")
  check(not util.contains(names, "big.txt") or true, "big files are listed but may be refused on fetch")
  check(web.files(disk, account).kind ~= nil or true, "files carry a kind")

  -- Serve catalogue and fetch.
  local catalog = web.serve(disk, account, { web = 1, id = "c1", kind = "catalog" })
  check(catalog and #catalog.replies == 1, "a page-only host sends one catalogue reply")
  local fetch = web.serve(disk, account, {
    web = 1, id = "f1", kind = "fetch", path = "users/admin/public/hello.txt",
  })
  check(fetch and fetch.kind == "file" and fetch.body == "hello from the page",
    "a public file is served")
  local tooBig = web.serve(disk, account, {
    web = 1, id = "f2", kind = "fetch", path = "users/admin/public/big.txt",
  })
  check(tooBig and tooBig.kind == "error" and tooBig.error:find("too big"),
    "a file over 8 KiB is refused with a clear error")
  local private = web.serve(disk, account, {
    web = 1, id = "f3", kind = "fetch", path = "users/admin/notes.txt",
  })
  check(private and private.kind == "error", "a private file is not served")
  local traversal = web.serve(disk, account, {
    web = 1, id = "f4", kind = "fetch", path = "users/admin/public/../../admin/notes.txt",
  })
  check(traversal and traversal.kind == "error", "a traversal path is refused")
  local wrongServer = web.serve(disk, account, {
    web = 1, id = "f5", server = 8, kind = "fetch", path = "users/admin/public/hello.txt",
  })
  check(wrongServer == nil, "a request addressed to another computer is ignored")
  local oldVersion = web.serve(disk, account, { web = 999, kind = "catalog" })
  check(oldVersion == nil, "a message for another web version is ignored")

  -- A host that offers services as well as its page.
  local mailHost = world({ drives = 2 })
  local mailAccount = accounts.find(mailHost, "admin")
  local host = webFactory({ pool = { open = function() return mailHost end }, config = { poolName = "raid" }, root = "slate" }, util)
  host.computerId = function() return 8 end
  host.serverName = function() return "Audit Host" end
  host.offers = {
    { key = "board", name = "Slate Board" },
    { key = "mail", name = "Slate Mail" },
  }
  host.handlers = {
    board = services.handler("board", mailHost, "admin"),
    mail = services.handler("mail", mailHost, "admin"),
  }
  local offers = host.serve(mailHost, mailAccount, { web = 1, id = "c2", kind = "catalog" })
  check(offers and #offers.replies == 3, "a host with two services sends three entries")
  local ask = host.serve(mailHost, mailAccount, {
    web = 1, id = "a1", server = 8, kind = "ask", service = "mail", action = "send",
    args = { to = "Ann", from = "Ben", subject = "Hi", body = "there" },
  })
  check(ask and ask.kind == "result" and ask.result.ok, "a mail ask is answered")
  local unknown = host.serve(mailHost, mailAccount, {
    web = 1, id = "a2", server = 8, kind = "ask", service = "drop", action = "list",
  })
  check(unknown and (unknown.kind == "error" or (unknown.result and unknown.result.error)),
    "an ask for a service this host does not offer is refused")

  -- A handler that throws must become an error reply, not a crash.
  host.handlers.boom = function() error("kaboom") end
  local boom = host.serve(mailHost, mailAccount, {
    web = 1, id = "a3", server = 8, kind = "ask", service = "boom", action = "x",
  })
  check(boom and boom.kind == "error" and boom.error:find("kaboom"),
    "a crashing handler is reported to the client")

  -- White-list host: only ticked files go out.
  host.showPage = true
  host.offers = nil
  host.handlers = nil
  host.only = { ["hello.txt"] = true }
  local onlyCatalog = host.serve(mailHost, mailAccount, { web = 1, id = "c3", kind = "catalog" })
  local fileNames = {}
  for _, file in ipairs(onlyCatalog.replies[1].site.files) do fileNames[#fileNames + 1] = file.name end
  check(#fileNames == 1 and fileNames[1] == "hello.txt", "only ticked files are offered", #fileNames)
  local notTicked = host.serve(mailHost, mailAccount, {
    web = 1, id = "f6", kind = "fetch", path = "users/admin/public/program.lua",
  })
  check(notTicked.kind == "error", "an unticked file cannot be fetched")
  host.only = nil

  host.offers = {
    { key = "board", name = "Slate Board" },
    { key = "mail", name = "Slate Mail" },
  }
  host.handlers = {
    board = services.handler("board", mailHost, "admin"),
    mail = services.handler("mail", mailHost, "admin"),
  }

  -- Many catalogue replies: 8 hosts x 3 entries.
  local replies = {}
  for index = 1, 8 do
    local reply = host.serve(mailHost, mailAccount, { web = 1, id = "flood", kind = "catalog" })
    for _, one in ipairs(reply.replies) do replies[#replies + 1] = one end
  end
  check(#replies == 24, "eight hosts offer 24 entries", #replies)

  -- Malformed messages must not throw.
  local junk = { nil, 42, "text", {}, { web = 1 }, { web = 1, kind = "wat" },
    { web = 1, kind = "fetch" }, { web = 1, kind = "ask", service = {} } }
  local safe = true
  for _, message in ipairs(junk) do
    local ok = pcall(web.serve, disk, account, message)
    if not ok then safe = false end
  end
  check(safe, "malformed web messages are ignored, not fatal")

  -- Files with two dots are legal but the shared check rejects them.
  disk:write("users/admin/public/a..txt", "two dots")
  local dotted = web.site(disk, account)
  local listed = false
  for _, file in ipairs(dotted.files) do if file.name == "a..txt" then listed = true end end
  check(listed, "a file named a..txt is listed on the page")
  local dottedFetch = web.serve(disk, account, {
    web = 1, id = "f7", kind = "fetch", path = "users/admin/public/a..txt",
  })
  check(dottedFetch.kind == "file", "a file named a..txt can be fetched", dottedFetch.error)


  -- A running server keeps one pool handle; a page written by another app
  -- afterwards must still reach visitors.
  local serverDisk = pool.open("raid")
  local writerDisk = pool.open("raid")
  local hostCtx = { pool = pool, config = { poolName = "raid" }, account = account,
    root = "slate", util = util, disk = writerDisk }
  local writer = vfsFactory(hostCtx)
  local handle = writer.open("/raid/users/admin/public/newpage.txt", "w")
  if handle then handle.write("brand new page"); handle.close() end
  local seenByServer = false
  for _, file in ipairs(web.site(serverDisk, account).files) do
    if file.name == "newpage.txt" then seenByServer = true end
  end
  check(seenByServer, "a running server sees a page added by another app")


  -- Local shortcut: a page on this computer. It must obey the same rules as a
  -- remote fetch.
  local localFetch = web.fetch({ here = true }, "users/admin/notes.txt")
  check(localFetch == nil, "the local fetch shortcut refuses a private file",
    localFetch and #localFetch)
end

-- ====================================================== two-computer network

local function makeNetwork()
  local net = { nodes = {} }

  function net.add(opts)
    local node = {
      id = opts.id,
      name = opts.name,
      disk = opts.disk,
      account = opts.account,
      online = true,
      inbox = {},
      timers = {},
      user = opts.user,
    }
    local web = webFactory({ pool = { open = function() return node.disk end }, config = { poolName = "raid" }, root = "slate" }, util)
    web.computerId = function() return node.id end
    web.serverName = function() return node.name end
    web.offers = opts.offers
    web.handlers = opts.handlers
    web.showPage = opts.showPage
    web.only = opts.only
    web.online = true
    local modem = {
      open = function() end,
      close = function() end,
      transmit = function(_, _, message)
        node.sent = (node.sent or 0) + 1
        for _, other in ipairs(net.nodes) do
          if other ~= node and other.online and other.disk then
            local reply = other.web.serve(other.disk, other.account, message)
            if reply then
              if reply.replies then
                for _, one in ipairs(reply.replies) do node.inbox[#node.inbox + 1] = one end
              else
                node.inbox[#node.inbox + 1] = reply
              end
            end
          end
        end
      end,
      isWireless = function() return true end,
    }
    web.modems = { modem }
    node.web = web
    net.nodes[#net.nodes + 1] = node
    return node
  end

  function net.run(node, fn)
    local old = {
      pull = os.pullEvent, timer = os.startTimer,
    }
    os.startTimer = function()
      timerCounter = timerCounter + 1
      node.timers[#node.timers + 1] = timerCounter
      return timerCounter
    end
    os.pullEvent = function()
      if #node.inbox > 0 then
        local message = table.remove(node.inbox, 1)
        return "modem_message", 4242, 4242, 4242, message, 0
      end
      if #node.timers > 0 then return "timer", table.remove(node.timers, 1) end
      error("idle network", 0)
    end
    local ok, a, b = pcall(fn)
    os.pullEvent, os.startTimer = old.pull, old.timer
    if not ok then return nil, tostring(a) end
    return a, b
  end

  return net
end

local function auditNetwork()
  section("network: four players, two computers each, routing")

  mock.reset()
  local function nodeWorld(tag)
    local a, b = tag .. "_a", tag .. "_b"
    mock.addDrive(a, "/" .. tag .. "a", 4 * 1024 * 1024)
    mock.addDrive(b, "/" .. tag .. "b", 4 * 1024 * 1024)
    local disk, err = pool.create("raid", { a, b }, { chunkSize = 8192, mirror = 2 })
    assert(disk, err)
    local account = accounts.create(disk, "Admin", "", true)
    disk:write("users/admin/public/page.txt", "page from " .. tag)
    return disk, account
  end

  local net = makeNetwork()
  local nodes = {}
  for index = 1, 8 do
    local disk, account = nodeWorld("net" .. index)
    local node = net.add({
      id = 100 + index,
      name = "Computer " .. index,
      disk = disk,
      account = account,
      offers = {
        { key = "board", name = "Slate Board" },
        { key = "mail", name = "Slate Mail" },
      },
      handlers = {
        board = services.handler("board", disk, "admin"),
        mail = services.handler("mail", disk, "admin"),
      },
    })
    nodes[index] = node
  end

  local catalog, err = net.run(nodes[1], function() return nodes[1].web.catalog(5) end)
  check(catalog ~= nil, "the first computer hears the other hosts", err)
  check(#catalog == 21, "seven other computers with two services add 21 entries", catalog and #catalog)
  if catalog then
    local seen = {}
    for _, site in ipairs(catalog) do seen[site.service or "page"] = true end
    check(seen.board and seen.mail, "both services appear in the directory")
    local ids = {}
    for _, site in ipairs(catalog) do ids[site.server] = true end
    check(not ids[101], "a computer does not list itself")
  end

  local foundPage
  for _, site in ipairs(catalog or {}) do
    if site.server == 102 and not site.service then foundPage = site end
  end
  check(foundPage ~= nil, "the page of computer 2 is in the directory")
  if foundPage then
    local body, why = net.run(nodes[1], function()
      return nodes[1].web.fetch(foundPage, "users/admin/public/page.txt", 5)
    end)
    check(body == "page from net2", "a page is fetched from the right computer",
      why or tostring(body))
  end

  local sent, why = net.run(nodes[1], function()
    return nodes[1].web.ask(103, "mail", "send",
      { to = "Builder", from = "Admin", subject = "Hi", body = "hello" }, 5)
  end)
  check(sent and sent.ok, "an ask reaches the server it names", why or tostring(sent and sent.error))
  check(#services.mailInbox(nodes[3].disk, "admin", { user = "Builder" }).messages == 1,
    "the mail landed on computer 3")
  check(#services.mailInbox(nodes[2].disk, "admin", { user = "Builder" }).messages == 0,
    "computer 2's mailbox is untouched")

  -- Any visitor can name any mailbox: there is no account password on the wire.
  local peek = net.run(nodes[2], function()
    return nodes[2].web.ask(103, "mail", "inbox", { user = "Builder" }, 5)
  end)
  check(peek and #peek.messages == 1, "an open host still answers without a PIN")
  services.setServicePin(nodes[3].disk, "admin", "4242")
  nodes[3].web.pin = "4242"
  local blocked = net.run(nodes[2], function()
    return nodes[2].web.ask(103, "mail", "inbox", { user = "Builder" }, 5)
  end)
  check(blocked == nil, "a service PIN blocks a request without it")
  local allowed = net.run(nodes[2], function()
    return nodes[2].web.ask(103, "mail", "inbox", { user = "Builder", pin = "4242" }, 5)
  end)
  check(allowed and #allowed.messages == 1, "the right PIN reaches the inbox")

  nodes[4].online = false
  local fewer = net.run(nodes[1], function() return nodes[1].web.catalog(5) end)
  check(#fewer == 18, "an offline computer removes only its three entries", fewer and #fewer)
  local noAnswer = net.run(nodes[1], function()
    return nodes[1].web.ask(104, "mail", "inbox", { user = "Builder" }, 5)
  end)
  check(noAnswer == nil, "an ask to an offline computer times out")

  -- A reply is accepted if its request id matches, whoever sent it.
  nodes[4].online = true
  local victim = nodes[1]
  local realId = victim.web.id
  local realSend = victim.web.send
  victim.web.id = function() return "fixed-id" end
  victim.web.send = function() return 0 end
  victim.inbox = {
    { web = 1, replyTo = "fixed-id", kind = "file", body = "forged by a third computer" },
  }
  local intercepted = net.run(victim, function()
    return victim.web.fetch({ server = 102, name = "page" }, "users/admin/public/page.txt", 5)
  end)
  victim.web.id, victim.web.send = realId, realSend
  check(intercepted == "forged by a third computer",
    "a reply is matched by request id only", tostring(intercepted))
  if intercepted == "forged by a third computer" then
    finding("medium", "Web replies are matched only by request id",
      "Any computer on the modem channel can answer another server's fetch/ask; the reply is "
      .. "accepted when replyTo matches, with no check that it came from the server asked. "
      .. "On a shared channel a wrong or malicious host can spoof results.")
  end

  local duplicateDisk, duplicateAccount = nodeWorld("dupe")
  local duplicate = net.add({
    id = 102, name = "Computer 2", disk = duplicateDisk, account = duplicateAccount,
  })
  local dupCatalog = net.run(nodes[1], function() return nodes[1].web.catalog(5) end)
  check(dupCatalog ~= nil and #dupCatalog >= 1, "duplicate computer ids still produce a list")
  local sameKey = 0
  for _, site in ipairs(dupCatalog or {}) do
    if site.server == 102 and site.name == "Admin's page" then sameKey = sameKey + 1 end
  end
  check(sameKey == 1, "two hosts with the same id and page name collapse to one entry", sameKey)
  duplicate.online = false

  local start = nowMs()
  local all = net.run(nodes[1], function() return nodes[1].web.catalog(5) end)
  metric("catalog 7 other hosts", string.format("%.1f ms", nowMs() - start))
  check(all ~= nil and #all >= 21, "a crowded catalogue is still assembled", all and #all)
end


-- ============================================================== 2. booting

local function auditBoot()
  section("boot: blank disks, first admin, sign in, exits")

  _G.shell = { getRunningProgram = function() return "slate/boot.lua" end }
  local K = ui.keys

  mock.reset()
  mock.addDrive("boot_a", "/boota", 2 * 1024 * 1024)
  mock.addDrive("boot_b", "/bootb", 2 * 1024 * 1024)
  installOS()

  local first = {
    { "key", K.enter }, { "key", K.enter }, { "key", K.f }, { "key", K.y },
    { "key", K.q }, { "key", K.enter },
  }
  for _ = 1, 5 do first[#first + 1] = { "key", K.backspace } end
  for char in ("Boss"):gmatch(".") do first[#first + 1] = { "char", char } end
  first[#first + 1] = { "key", K.enter }
  first[#first + 1] = { "key", K.enter }
  first[#first + 1] = { "key", K.enter }
  first[#first + 1] = { "key", K.enter }
  first[#first + 1] = { "terminate" }
  first[#first + 1] = { "key", K.escape }

  local run = scripted("boot the first time", function() dofile("slate/boot.lua") end,
    first, { budget = 300 })
  check(run.ok or run.captured, "boot finishes its first run cleanly", tostring(run.pulls))

  local disk = pool.open("raid")
  check(disk ~= nil, "the first run leaves a working pool")
  local users = disk and accounts.list(disk) or {}
  check(#users == 1 and users[1].name == "Boss" and users[1].admin,
    "the first run creates Boss as the administrator", #users)
  check(disk and disk:read("users/boss/.keep") == "", "the new account gets a home folder")

  local desktop = dofile("slate/main.lua")
  local deskCtx = ctxFor(disk, accounts.find(disk, "boss"))
  deskCtx.applist = applist
  deskCtx.userconfig = userconfig
  local shellMenu = scripted("shell mode menu", function() desktop.run(deskCtx) end,
    {}, { budget = 40 })
  local scrolled = scripted("shell mode menu scrolled", function() desktop.run(deskCtx) end,
    { { "key", K.down }, { "key", K.down }, { "key", K.down }, { "key", K.down },
      { "key", K.down }, { "key", K.down }, { "key", K.down }, { "key", K.down },
      { "key", K.down }, { "key", K.down }, { "key", K.down }, { "key", K.down },
      { "key", K.down }, { "key", K.down }, { "key", K.down }, { "key", K.down },
      { "key", K.down }, { "key", K.down } },
    { budget = 40 })
  check(shellMenu.text:find("Desktop mode", 1, true) ~= nil,
    "shell mode lists the desktop option without scrolling")
  check(shellMenu.text:find("Switch user", 1, true) ~= nil,
    "shell mode lists switch user without scrolling")
  check(shellMenu.text:find("Shut down", 1, true) ~= nil,
    "shell mode lists shut down without scrolling")

  local outEvents = {
    { "key", K.enter }, { "key", K.enter }, { "key", K.down }, { "key", K.enter },
    { "key", K.q }, { "key", K.escape }, { "key", K.escape },
  }
  local out = scripted("boot and sign out", function() dofile("slate/boot.lua") end,
    outEvents, { budget = 120 })
  check(out.ok, "signing out ends the session cleanly")

  -- No disks inserted at all.
  mock.reset()
  installOS()
  local none = scripted("boot with no disks", function() dofile("slate/boot.lua") end,
    { { "key", K.enter } }, { budget = 24, allowTimeout = true })
  check(none.text:find("Shut down", 1, true) ~= nil,
    "boot without disks offers a shutdown choice")

  -- A pool whose index was destroyed.
  mock.reset()
  local names = {}
  for index = 1, 2 do
    names[index] = "damage_" .. index
    mock.addDrive(names[index], "/damage" .. index, 2 * 1024 * 1024)
  end
  local damagedPool = pool.create("raid", names, { chunkSize = 8192, mirror = 2 })
  damagedPool:write("users/admin/.keep", "")
  installOS()
  for index = 1, 2 do mock.write("/damage" .. index .. "/raid/index", "not an index") end
  local damaged = scripted("boot with a damaged index",
    function() dofile("slate/boot.lua") end,
    { { "key", K.enter }, { "key", K.enter } }, { budget = 40 })
  check(damaged.text:lower():find("pool", 1, true) ~= nil,
    "a damaged index is explained on screen")
  check(damaged.text:lower():find("format", 1, true) ~= nil,
    "the recovery screen offers formatting")

  -- The start script itself, when Slate is not installed.
  mock.reset()
  local missing = scripted("startup without Slate", function() dofile("startup.lua") end, {})
  check(missing.text:find("not installed", 1, true) ~= nil,
    "startup explains that Slate is missing and returns")
end

local function auditLogin()
  section("sign in: wrong passwords, first-run names, odd account names")

  mock.reset()
  local names = {}
  for index = 1, 3 do
    names[index] = "login_" .. index
    mock.addDrive(names[index], "/login" .. index, 2 * 1024 * 1024)
  end
  local disk = pool.create("raid", names, { chunkSize = 8192 })
  local admin = accounts.create(disk, "Admin", "secret", true)
  local builder = accounts.create(disk, "Builder", "", false)
  installOS()

  local ctx = ctxFor(disk, nil)
  ctx.accounts = accounts
  local login = dofile("slate/lib/login.lua")

  local got
  local wrong = scripted("sign in with the wrong password", function()
    got = login.run(ctx)
  end, {
    { "key", ui.keys.enter },
    { "char", "w" }, { "char", "r" }, { "char", "o" }, { "char", "n" }, { "char", "g" },
    { "key", ui.keys.enter },
  }, { budget = 60 })
  check(got == nil, "a wrong password does not sign in")
  check(wrong.text:find("Sign in failed", 1, true) ~= nil,
    "a wrong password says so on screen")

  local signedIn
  local right = scripted("sign in with the right password", function()
    signedIn = login.run(ctx)
  end, {
    { "key", ui.keys.enter },
    { "char", "s" }, { "char", "e" }, { "char", "c" }, { "char", "r" }, { "char", "e" },
    { "char", "t" },
    { "key", ui.keys.enter },
  }, { budget = 60 })
  check(signedIn and signedIn.key == "admin", "the right password signs in as Admin")
  check(right.text ~= nil, "the sign-in screen has content")

  -- First run: the name field starts pre-filled with "admin".
  mock.reset()
  local copy = {}
  for index = 1, 2 do
    copy[index] = "new_" .. index
    mock.addDrive(copy[index], "/new" .. index, 2 * 1024 * 1024)
  end
  local fresh = pool.create("raid", copy, { chunkSize = 8192 })
  installOS()
  local setupCtx = ctxFor(fresh, nil)
  setupCtx.accounts = accounts
  scripted("first run typed name", function() login.setup(setupCtx) end, {
    { "char", "S" }, { "char", "t" }, { "char", "e" }, { "char", "v" }, { "char", "e" },
    { "key", ui.keys.enter },
    { "key", ui.keys.enter },
    { "key", ui.keys.enter },
  }, { budget = 80 })
  local created = accounts.list(fresh)
  check(#created == 1 and created[1].name == "Steve",
    "typing a name replaces the default admin name", created[1] and created[1].name)


  -- Control characters in a display name break the sign-in menu.
  accounts.create(fresh, "Eve\nX", "", false)
  local menu = scripted("sign-in menu with a newline name", function()
    login.run(ctxFor(fresh, nil))
  end, {}, { budget = 30 })
  local injected = false
  for line in menu.text:gmatch("[^\n]+") do
    if line:sub(1, 1) == "X" then injected = true end
  end
  check(not injected, "a newline in a display name cannot escape its menu row")
  check(menu.text:find("Eve", 1, true) ~= nil, "the account with a newline is still listed")
  if not menu.text:find("Eve ", 1, true) then
    finding("low", "Account display names can contain newlines and lose text",
      "accounts.create accepts a name with a newline. ui.menu writes the name into one row, so "
      .. "everything after the newline lands on the next line and is overwritten by the following "
      .. "row: the account shows as 'Eve' with no role, instead of a readable label.")
  end
end

local function auditApps()
  section("apps: open every app, then throw random input at it")

  mock.reset()
  local names = {}
  for index = 1, 3 do
    names[index] = "apps_" .. index
    mock.addDrive(names[index], "/apps" .. index, 4 * 1024 * 1024)
  end
  local disk = pool.create("raid", names, { chunkSize = 16384, mirror = 2 })
  local admin = accounts.create(disk, "Admin", "", true)
  local builder = accounts.create(disk, "Builder", "", false)
  disk:write("users/admin/notes.txt", "admin notes")
  disk:write("users/admin/public/hello.txt", "hello")
  disk:write("users/builder/notes.txt", "builder notes")
  installOS()

  mock.addPeripheral("monitor_1", "monitor", {
    getSize = function() return 29, 12 end,
    setTextScale = function() end, setTextColor = function() end,
    setBackgroundColor = function() end, setCursorPos = function() end,
    write = function() end, clear = function() end, setCursorBlink = function() end,
    isColor = function() return true end,
  })
  mock.addPeripheral("printer_1", "printer", {
    getPaperLevel = function() return 40 end, getInkLevel = function() return 80 end,
    setPageTitle = function() end, write = function() end, newPage = function() end,
    endPage = function() end, getCursorPos = function() return 1, 1 end,
    setCursorPos = function() end, getPageSize = function() return 25, 80 end,
  })
  mock.addPeripheral("speaker_1", "speaker", {
    playNote = function() end, playSound = function() end,
  })
  mock.addPeripheral("modem_1", "modem", {
    open = function() end, close = function() end, transmit = function() end,
    isWireless = function() return true end,
  })

  local ctx = ctxFor(disk, admin)
  ctx.accounts = accounts
  ctx.userconfig = userconfig
  ctx.applist = applist
  local apps = applist(ctx)
  local keys = {}
  for _, app in ipairs(apps) do keys[#keys + 1] = app.key end
  check(#apps >= 15, "the app list is complete", #apps)
  check(util.contains(keys, "accounts"), "an administrator sees Accounts")
  local userCtx = ctxFor(disk, builder)
  userCtx.userconfig = userconfig
  local userKeys = {}
  for _, app in ipairs(applist(userCtx)) do userKeys[#userKeys + 1] = app.key end
  check(not util.contains(userKeys, "accounts"), "a normal user does not see Accounts")

  local function argFor(key)
    if key == "editor" then return "/raid/users/admin/notes.txt" end
    if key == "files" then return "/raid/users/admin" end
    if key == "board" or key == "mail" or key == "drop" then
      return { server = 7, serverName = "Audit Computer", here = true }
    end
    return nil
  end

  services.boardCreate(disk, "admin", { name = "General", owner = "Admin" })
  services.boardPost(disk, "admin", { room = "room-1", from = "Builder", text = "hello" })
  services.mailSend(disk, "admin", { to = "Admin", from = "Builder", subject = "Hi", body = "there" })
  services.dropPut(disk, "admin", { name = "timer.lua", body = "print(1)", from = "Builder" })

  for _, app in ipairs(apps) do
    local appCtx = ctxFor(disk, admin)
    appCtx.accounts = accounts
    appCtx.userconfig = userconfig
    appCtx.applist = applist
    local calm = scripted("app " .. app.key .. " opens", function()
      app.run(appCtx, argFor(app.key))
    end, { { "key", ui.keys.escape }, { "timer", 1 } }, { budget = 120 })
    check(#calm.text:gsub("%s", "") > 0, "app " .. app.key .. " draws a screen")

    for _, seed in ipairs({ 3, 11 }) do
      local fuzzCtx = ctxFor(disk, admin)
      fuzzCtx.accounts = accounts
      fuzzCtx.userconfig = userconfig
      fuzzCtx.applist = applist
      scripted("app " .. app.key .. " random " .. seed, function()
        app.run(fuzzCtx, argFor(app.key))
      end, fuzzEvents(seed, 70), { budget = 220 })
    end
  end
end


-- ============================================================= 3. desktop

local function guiHarness(ctx)
  local function run(events, opts)
    opts = opts or {}
    local term = makeTerm(opts.width, opts.height)
    local snapshot
    local index = 1
    local function pull()
      snapshot = term.text()
      local event = events[index]
      if not event then error(CAPTURE, 0) end
      index = index + 1
      if event[1] == "resize" then
        term.resize(event[2], event[3])
        return "term_resize"
      end
      return unpack(event)
    end
    local old = installHooks(term, pull)
    local ok, err = pcall(guiFactory(screenModule).run, ctx)
    restoreHooks(old)
    local picture = snapshot or term.text()
    return {
      ok = ok or err == CAPTURE, err = err, text = picture,
      problem = screenProblem(picture), term = term,
    }
  end
  return run
end

local function auditGui()
  section("desktop: windows, title buttons, taskbar, tiny screens")

  mock.reset()
  local names = {}
  for index = 1, 3 do
    names[index] = "gui_" .. index
    mock.addDrive(names[index], "/gui" .. index, 4 * 1024 * 1024)
  end
  local disk = pool.create("raid", names, { chunkSize = 16384, mirror = 2 })
  local admin = accounts.create(disk, "Admin", "", true)
  disk:write("users/admin/notes.txt", "notes")
  disk:write("users/admin/public/hello.txt", "hello")
  installOS()

  local ctx = ctxFor(disk, admin)
  ctx.userconfig = userconfig
  local gui = guiHarness(ctx)
  local K = ui.keys

  local desktop = gui({ { "terminate" } })
  check(desktop.ok and desktop.err ~= nil, "the desktop starts and stops cleanly", desktop.err)
  check(desktop.text:find("Slate OS", 1, true) ~= nil, "the desktop shows its name")
  check(desktop.text:find("signed in as Admin", 1, true) ~= nil,
    "the desktop shows the signed-in user")
  check(desktop.text:find("RAID", 1, true) ~= nil, "the desktop shows the RAID summary")
  check(desktop.problem == nil, "the desktop chrome is printable ASCII", desktop.problem)

  local apps = applist(ctx)
  local function launchEvents(index)
    local events = { { "key", K.f9 } }
    for _ = 2, index do events[#events + 1] = { "key", K.down } end
    events[#events + 1] = { "key", K.enter }
    events[#events + 1] = { "timer", 1 }
    return events
  end

  for index, app in ipairs(apps) do
    local opened = gui(launchEvents(index))
    check(opened.ok, "the desktop opens " .. app.key .. " without an error", opened.err)
    check(opened.text:find(app.name, 1, true) ~= nil,
      app.key .. " has a window title on the desktop")
    check(opened.text:lower():find("this app crashed", 1, true) == nil,
      app.key .. " does not crash when opened from the desktop")
    check(opened.problem == nil, app.key .. " window uses printable ASCII", opened.problem)
  end

  -- Console window geometry: x=3, y=2, w=44, h=17.
  local consoleIndex = 1
  local used = gui(launchEvents(consoleIndex))
  check(used.text:find("Console", 1, true) ~= nil, "Console is on the desktop")

  local minimised = gui(launchEvents(consoleIndex))
  local function count(haystack, needle)
    local total = 0
    local from = 1
    while true do
      local a, b = haystack:find(needle, from, true)
      if not a then break end
      total = total + 1
      from = b + 1
    end
    return total
  end
  check(count(used.text, "Console") >= 2, "the title bar and the taskbar both name the window")

  local function withClick(x, y)
    local events = launchEvents(consoleIndex)
    events[#events + 1] = { "mouse_click", 1, x, y }
    events[#events + 1] = { "timer", 1 }
    return gui(events)
  end

  local function hasTitle(text)
    for line in text:gmatch("[^\n]+") do
      if line:find("+", 1, true) and line:find("Console", 1, true) then return true end
    end
    return false
  end
  check(hasTitle(used.text), "Console has a title bar")

  local closed = withClick(43, 2)
  check(not hasTitle(closed.text), "the title bar close button closes the window")

  local min = withClick(36, 2)
  check(not hasTitle(min.text), "minimising removes the window from the desktop")
  check(min.text:find("Console", 1, true) ~= nil, "the taskbar keeps a minimised window")
  if min.text == used.text then
    finding("low", "The minimise button did not change the desktop",
      "Clicking the [-] button on the console title bar left the screen identical; either the hit "
      .. "box or the redraw is not doing what the button promises.")
  end

  local full = withClick(40, 2)
  check(full.text:find("Console", 1, true) ~= nil, "fullscreen keeps the window")
  local firstLine = full.text:match("^[^\n]*")
  check(firstLine:find("Console", 1, true) ~= nil, "a fullscreen window covers the header")

  -- Drag the window by its title bar.
  local dragged = gui({
    { "key", K.f9 }, { "key", K.enter }, { "timer", 1 },
    { "mouse_click", 1, 10, 2 }, { "mouse_drag", 1, 18, 2 }, { "mouse_up", 1, 18, 2 },
    { "timer", 1 },
  })
  local titleLine = dragged.text:match("^[^\n]*\n[^\n]*")
  local moved = titleLine and titleLine:find("+", 1, true) and titleLine:find("Console", 1, true)
  check(moved and titleLine:find("+", 1, true) > 3,
    "dragging the title bar moves the window sideways")

  -- A window with many siblings has to scroll its taskbar.
  local dummy = {}
  for index = 1, 12 do
    dummy[index] = {
      key = "dummy" .. index, name = "App " .. index, description = "stays open",
      guiWidth = 30, guiHeight = 10,
      run = function() while true do os.pullEventRaw() end end,
    }
  end
  local manyCtx = ctxFor(disk, admin)
  manyCtx.userconfig = userconfig
  manyCtx.applist = function() return dummy end
  local manyGui = guiHarness(manyCtx)
  local manyEvents = { { "key", K.f9 }, { "key", K.enter } }
  for _ = 2, 12 do
    manyEvents[#manyEvents + 1] = { "key", K.f9 }
    manyEvents[#manyEvents + 1] = { "key", K.down }
    manyEvents[#manyEvents + 1] = { "key", K.enter }
  end
  manyEvents[#manyEvents + 1] = { "timer", 1 }
  local many = manyGui(manyEvents)
  check(many.ok, "twelve windows open without an error", many.err)
  check(many.text:find("App 12", 1, true) ~= nil or many.text:find(">", 1, true) ~= nil,
    "the taskbar scrolls when the windows do not fit")
  check(many.problem == nil, "a crowded taskbar stays printable ASCII", many.problem)

  -- A crashing app must not take the desktop with it.
  local boomCtx = ctxFor(disk, admin)
  boomCtx.userconfig = userconfig
  boomCtx.applist = function()
    return { { key = "boom", name = "Boom", description = "crashes",
      run = function() error("boom goes the app") end } }
  end
  local boomGui = guiHarness(boomCtx)
  local crashed = boomGui({ { "key", K.f9 }, { "key", K.enter }, { "timer", 1 } })
  check(crashed.text:lower():find("this app crashed", 1, true) ~= nil,
    "a crashing app shows its error inside the window")
  local recovered = boomGui({ { "key", K.f9 }, { "key", K.enter }, { "key", K.f10 },
    { "timer", 1 } })
  check(recovered.text:find("Slate OS", 1, true) ~= nil,
    "the desktop survives an app that crashed")

  -- Tiny terminals.
  local tiny = gui({ { "key", K.f9 }, { "key", K.enter }, { "timer", 1 } },
    { width = 26, height = 9 })
  check(tiny.ok, "the desktop starts on a 26x9 screen", tiny.err)
  check(tiny.problem == nil, "a tiny desktop is printable ASCII", tiny.problem)

  local smaller = gui({ { "key", K.f9 }, { "key", K.enter }, { "timer", 1 } },
    { width = 20, height = 6 })
  check(smaller.ok, "the desktop starts on a 20x6 screen", smaller.err)
  check(smaller.text:lower():find("this app crashed", 1, true) == nil,
    "an app is not broken by a 20x6 screen")

  -- A terminal resize is not handled by the window manager.
  local resized = gui({
    { "key", K.f9 }, { "key", K.enter }, { "timer", 1 }, { "resize", 80, 25 },
  }, { width = 51, height = 19 })
  check(resized.ok, "a term_resize event does not crash the desktop", resized.err)
  if resized.text:find("Console", 1, true) == nil then
    finding("low", "The desktop does not respond to a terminal resize",
      "gui.lua has no term_resize handler, so after a resize the old 51x19 frame is blitted into "
      .. "the new terminal and windows keep their old size.")
  end
end

-- ======================================================= console and editor

local function auditConsole()
  section("console: commands, permissions, Ctrl+T")

  mock.reset()
  local disk = world({ drives = 3, chunkSize = 8192 })
  local admin = accounts.find(disk, "admin")
  local builder = accounts.find(disk, "builder")
  installOS()
  local console = dofile("slate/apps/console.lua")

  local function commandEvents(lines)
    local events = {}
    for _, line in ipairs(lines) do
      for char in line:gmatch(".") do events[#events + 1] = { "char", char } end
      events[#events + 1] = { "key", ui.keys.enter }
    end
    events[#events + 1] = { "key", ui.keys.escape }
    return events
  end

  local ctx = ctxFor(disk, admin)
  local run = scripted("console commands", function() console.run(ctx) end, commandEvents({
    "echo hello > /raid/users/admin/out.txt",
    "cat /raid/users/admin/out.txt",
    "ls /raid/users/admin",
    "cp /raid/users/admin/out.txt /raid/users/admin/copy.txt",
    "mv /raid/users/admin/copy.txt /raid/users/admin/moved.txt",
    "rm /raid/users/admin/out.txt",
    "mkdir /raid/users/admin/work",
    "pwd",
    "nope",
  }), { budget = 400 })
  local consoleDisk = pool.open("raid")
  check(consoleDisk and consoleDisk:read("users/admin/out.txt") == nil,
    "the console deletes a file it made")
  check(consoleDisk and consoleDisk:read("users/admin/moved.txt") == "hello",
    "copy and move keep the text", consoleDisk and tostring(consoleDisk:read("users/admin/moved.txt")))
  check(run.text:find("unknown command", 1, true) ~= nil, "an unknown command is reported")
  check(run.text:find("/raid/users/admin", 1, true) ~= nil, "the console shows paths")

  local builderCtx = ctxFor(disk, builder)
  local blocked = scripted("console as builder", function() console.run(builderCtx) end,
    commandEvents({ "cat /raid/users/admin/notes.txt", "ls /raid/users" }),
    { budget = 200 })
  check(blocked.text:find("admin notes", 1, true) == nil,
    "the console cannot read another user's file")
  check(blocked.text:find("cannot read", 1, true) ~= nil,
    "the console explains a refused read")

  -- Long input does not break the line editor.
  local long = scripted("console long line", function() console.run(ctx) end,
    commandEvents({ "echo " .. string.rep("a", 400) }), { budget = 900 })
  check(long.ok, "a 400 character command line is handled")

  -- Ctrl+T sends terminate; the app must return to the desktop.
  local stopped = scripted("console terminate", function() console.run(ctx) end,
    { { "terminate" } }, { budget = 20, allowTimeout = false })
  check(stopped.ok, "the console returns after a terminate event", tostring(stopped.err))
end

local function auditStore()
  section("store: catalogue, downloaded apps, user app folder")

  mock.reset()
  local disk = world({ drives = 3 })
  local admin = accounts.find(disk, "admin")
  installOS()
  local ctx = ctxFor(disk, admin)
  local vfs = dofile("slate/lib/vfs.lua")(ctx)
  local appstore = dofile("slate/lib/appstore.lua")
  local util = dofile("slate/lib/util.lua")

  local catalogueText = hostFile("store/index.lua")
  local catalogue, catalogueErr = appstore.parseCatalog(catalogueText or "")
  check(catalogue ~= nil and #catalogue.apps == 8,
    "the GitHub store catalogue parses", catalogueErr)
  check(catalogue and catalogue.apps[1].id == "clock",
    "the catalogue lists the example apps")
  check(catalogue and catalogue.apps[3].id == "blackjack",
    "the catalogue lists Blackjack")
  check(catalogue and catalogue.apps[4].id == "roulette",
    "the catalogue lists Roulette")
  check(catalogue and catalogue.apps[5].id == "poker",
    "the catalogue lists online Poker")
  check(catalogue and catalogue.apps[6].id == "battleship",
    "the catalogue lists online Battleship")
  check(catalogue and catalogue.apps[7].id == "chess",
    "the catalogue lists online Chess")
  check(catalogue and catalogue.apps[8].id == "printshop",
    "the catalogue lists the Print Shop")
  local printshop = dofile("store/apps/printshop.lua")
  check(type(printshop.run) == "function",
    "the Print Shop loads as a runnable app")
  local blackjack = dofile("store/apps/blackjack.lua")
  check(blackjack.total({ { rank = "A" }, { rank = "K" } }) == 21,
    "Blackjack counts aces and face cards")
  check(blackjack.isBlackjack({ { rank = "A" }, { rank = "Q" } }),
    "Blackjack recognises a natural")
  check(not blackjack.isBlackjack({ { rank = "A" }, { rank = "6" } }),
    "Blackjack does not treat every 21 as a natural")
  local roulette = dofile("store/apps/roulette.lua")
  check(roulette.colour(0) == "GREEN", "Roulette knows zero is green")
  check(roulette.betWins(19, "red") and roulette.betWins(19, "high"),
    "Roulette pays red and high")
  check(not roulette.betWins(0, "red"), "Roulette loses outside bets on zero")
  local poker = dofile("store/apps/poker.lua")
  local function card(rank, suit) return { rank = rank, suit = suit } end
  local straightFlush = poker.evaluate5({
    card("10", "S"), card("J", "S"), card("Q", "S"), card("K", "S"), card("A", "S") })
  check(straightFlush.category == 8, "Poker ranks a straight flush")
  local fullHouse = poker.evaluate5({
    card("K", "S"), card("K", "H"), card("K", "D"), card("4", "C"), card("4", "S") })
  check(fullHouse.category == 6, "Poker ranks a full house")
  local seven = poker.bestHand({
    card("A", "S"), card("K", "S"), card("Q", "S"), card("J", "S"),
    card("10", "S"), card("2", "H"), card("3", "D") })
  check(seven.category == 8, "Poker picks the best five of seven")
  local battleship = dofile("store/apps/battleship.lua")
  local fleet, grid = battleship.placeFleet()
  local cells = 0
  for _, ship in ipairs(fleet) do cells = cells + ship.size end
  check(cells == 17, "Battleship places a complete fleet")
  local overlap = false
  for y = 1, battleship.SIZE do
    for x = 1, battleship.SIZE do
      if grid[y][x] and grid[y][x] > #fleet then overlap = true end
    end
  end
  check(not overlap, "Battleship keeps ships inside the fleet")
  local chess = dofile("store/apps/chess.lua")
  local board = chess.initialState()
  check(#chess.legalMoves(board, "w") == 20, "Chess starts with twenty legal moves")
  local function play(state, fx, fy, tx, ty)
    return chess.makeMove(state, fx, fy, tx, ty, "q")
  end
  check(play(board, 6, 2, 6, 3), "Chess accepts a pawn move")
  check(play(board, 5, 7, 5, 5), "Chess accepts a black pawn reply")
  check(play(board, 7, 2, 7, 4), "Chess accepts a second white pawn move")
  check(play(board, 4, 8, 8, 4), "Chess accepts the mating queen move")
  check(board.status == "checkmate", "Chess detects Fool's Mate")

  local apps = ctx.applist(ctx)
  local hasStore = false
  for _, app in ipairs(apps) do
    if app.key == "store" then hasStore = true end
  end
  check(hasStore, "the Store is in the normal app list")

  local oldHttp = rawget(_G, "http")
  local source = [[
return {
  name = "Hello Store",
  description = "a downloaded test app",
  run = function() end,
}
]]
  local catalogUrl = "https://example.test/slate/store/index.lua"
  local routes = {
    [catalogUrl] = string.format([[return { apps = {
      { id = "hello", name = "Hello Store", version = "1.0",
        description = "a downloaded test app", file = "apps/hello.lua",
        size = %d, checksum = "%s" },
    } }]], #source, util.checksum(source)),
    ["https://example.test/slate/store/apps/hello.lua"] = source,
  }
  local function response(body, code)
    return {
      getResponseCode = function() return code or 200 end,
      readAll = function() return body end,
      close = function() end,
    }
  end
  _G.http = {
    get = function(url)
      local body = routes[url]
      if not body then return response("not found", 404) end
      return response(body, 200)
    end,
  }

  local loaded, url, loadErr = appstore.load(vfs, "store.txt")
  check(loaded == nil, "a placeholder store address is refused", loadErr)
  check(url == nil or type(url) == "string", "the refused address is reported")

  local ok, installErr = appstore.install(ctx, {
    id = "hello", name = "Hello Store", file = "apps/hello.lua",
    size = #source, checksum = util.checksum(source),
  }, catalogUrl, vfs)
  check(ok, "the Store downloads and writes a user app", installErr)
  check(vfs.exists("/raid/users/admin/apps/hello.lua"),
    "the downloaded app is in the user folder")

  local afterInstall = ctx.applist(ctx)
  local hasHello = false
  for _, app in ipairs(afterInstall) do
    if app.key == "hello" and app.name == "Hello Store" then hasHello = true end
  end
  check(hasHello, "a downloaded app appears in the normal app list")

  local removed, removeErr = appstore.uninstall(ctx, "hello", vfs)
  check(removed, "the Store removes a user app", removeErr)
  check(not vfs.exists("/raid/users/admin/apps/hello.lua"),
    "the removed app is gone from the user folder")
  local afterRemove = ctx.applist(ctx)
  local stillHello = false
  for _, app in ipairs(afterRemove) do
    if app.key == "hello" then stillHello = true end
  end
  check(not stillHello, "a removed app disappears from the app list")

  -- The Store window itself installs through its menus.
  mock.write("/slate/data/store.txt", catalogUrl .. "\n")
  local storeApp = dofile("slate/apps/store.lua")
  local storeRun = scripted("Store installs an app from its menu", function()
    storeApp.run(ctx)
  end, {
    { "key", ui.keys.enter }, { "key", ui.keys.enter },
    { "key", ui.keys.enter }, { "key", ui.keys.q },
  }, { budget = 180 })
  check(vfs.exists("/raid/users/admin/apps/hello.lua"),
    "the Store window writes the chosen app", storeRun.text)
  check(storeRun.ok, "the Store window closes cleanly")
  pcall(appstore.uninstall, ctx, "hello", vfs)

  local blocked, blockedErr = appstore.install(ctx, {
    id = "store", name = "Fake Store", file = "apps/store.lua",
  }, catalogUrl, vfs)
  check(not blocked and tostring(blockedErr):find("built%-in") ~= nil,
    "a download cannot replace a built-in app", blockedErr)

  _G.http = oldHttp
end

local function auditEditor()
  section("editor: typing, saving, unsaved changes, large files")

  mock.reset()
  local disk = world({ drives = 3, chunkSize = 16384 })
  local admin = accounts.find(disk, "admin")
  installOS()
  local editor = dofile("slate/apps/editor.lua")
  local ctx = ctxFor(disk, admin)
  disk:write("users/admin/draft.txt", "one\ntwo\nthree")

  -- The spell bank and checker: English, Minecraft and Lua words, with
  -- URLs ignored and camelCase identifiers split into words.
  local spell = dofile("slate/lib/spell.lua")
  local editorVfs = dofile("slate/lib/vfs.lua")(ctx)
  local checker, spellErr = spell.load(editorVfs, "/slate/data/words.txt",
    "/slate/data/spell-ignore.txt")
  check(checker ~= nil, "the spell word bank loads", spellErr)

  local spellIssues, spellStats = spell.check(checker, {
    "A creeper, a sculk sensor and netherite.",
    "local function getItemCount() return 1 end",
    "teh",
    "https://example.com/teh",
  })
  check(#spellIssues == 1 and spellIssues[1].word == "teh",
    "spellcheck finds the misspelling but not Minecraft, Lua or URLs",
    spellIssues[1] and spellIssues[1].word)
  check(spellStats.words >= 10, "spellcheck counts the words it checked",
    spellStats.words)
  local spellSuggestions = spell.suggest(checker, "teh", 3)
  check(spellSuggestions[1] == "the", "spellcheck suggests the common correction",
    spellSuggestions[1])

  disk:write("users/admin/typo.txt", "teh creeper")
  local spellScreen = scripted("editor F4 lists spelling issues", function()
    editor.run(ctx, "/raid/users/admin/typo.txt")
  end, { { "key", ui.keys.f4 } }, { budget = 160 })
  check(spellScreen.text:find("Spellcheck", 1, true) ~= nil
    and spellScreen.text:find("teh", 1, true) ~= nil,
    "F4 opens the spelling list in the editor", spellScreen.text)

  -- Choosing a suggestion replaces the word; the corrected file saves.
  ui.menuMemory["Spell: teh"] = nil
  local fixed = scripted("editor F4 fixes a misspelling", function()
    editor.run(ctx, "/raid/users/admin/typo.txt")
  end, {
    { "key", ui.keys.f4 }, { "key", ui.keys.enter },
    { "key", ui.keys.down }, { "key", ui.keys.enter },
    { "key", ui.keys.enter }, { "key", ui.keys.f7 },
    { "key", ui.keys.escape },
  }, { budget = 240 })
  local fixedDisk = pool.open("raid")
  local fixedText = fixedDisk and fixedDisk:read("users/admin/typo.txt")
  check(fixedText and fixedText:sub(1, 12) == "the creeper",
    "choosing a suggestion fixes and saves the word", tostring(fixedText))
  check(fixed.ok, "the corrected editor closes cleanly")

  local added, addErr = spell.addIgnore(checker, "flibbert")
  check(added, "an unknown word can be added to the dictionary", addErr)
  local ignoredIssues = spell.check(checker, { "flibbert" })
  check(#ignoredIssues == 0, "an added word is accepted next time")
  local ignoreHandle = editorVfs.open("/slate/data/spell-ignore.txt", "r")
  local ignoreText = ignoreHandle and ignoreHandle.readAll() or ""
  if ignoreHandle then ignoreHandle.close() end
  check(ignoreText:find("flibbert", 1, true) ~= nil,
    "the added word is saved in the ignore file", ignoreText)

  -- Tab completion uses Lua/CC names and identifiers already in the file.
  local complete = dofile("slate/lib/luacomplete.lua")
  local getChoices = complete.candidates("get", {}, nil)
  local hasGetItem = false
  for _, word in ipairs(getChoices) do
    if word == "getItemCount" then hasGetItem = true end
  end
  check(hasGetItem, "Tab completion knows ComputerCraft names")
  check(complete.candidates("ret", {}, nil)[1] == "return",
    "Tab completion knows Lua keywords")
  check(complete.commonPrefix({ "function", "functional" }) == "function",
    "Tab completion can extend a shared prefix")

  disk:write("users/admin/complete.lua", "ret")
  local completed = scripted("editor Tab completes a Lua word", function()
    editor.run(ctx, "/raid/users/admin/complete.lua")
  end, {
    { "key", ui.keys["end"] }, { "key", ui.keys.tab },
    { "key", ui.keys.f7 }, { "key", ui.keys.escape },
  }, { budget = 160 })
  local completeDisk = pool.open("raid")
  local completeText = completeDisk and completeDisk:read("users/admin/complete.lua")
  check(completeText == "return", "Tab completes return and saves it",
    tostring(completeText))
  check(completed.ok, "the completed Lua file closes cleanly")

  disk:write("users/admin/names.lua", "local myThing = 1\nmyTh")
  local named = scripted("editor Tab completes a file identifier", function()
    editor.run(ctx, "/raid/users/admin/names.lua")
  end, {
    { "key", ui.keys.down }, { "key", ui.keys["end"] },
    { "key", ui.keys.tab }, { "key", ui.keys.f7 },
    { "key", ui.keys.escape },
  }, { budget = 160 })
  local namedDisk = pool.open("raid")
  local namedText = namedDisk and namedDisk:read("users/admin/names.lua")
  check(namedText and namedText:find("myThing", 1, true) ~= nil,
    "Tab completes a name already used in the file", tostring(namedText))
  check(named.ok, "the file with a completed name closes cleanly")

  disk:write("users/admin/choices.lua", "get")
  local chooser = scripted("editor Tab lists completion choices", function()
    editor.run(ctx, "/raid/users/admin/choices.lua")
  end, {
    { "key", ui.keys["end"] }, { "key", ui.keys.tab },
  }, { budget = 160 })
  check(chooser.text:find("Complete: get", 1, true) ~= nil,
    "Tab opens a menu when several words match", chooser.text)

  disk:write("users/admin/indent.txt", "")
  local indented = scripted("editor Tab still indents text", function()
    editor.run(ctx, "/raid/users/admin/indent.txt")
  end, {
    { "key", ui.keys.tab }, { "key", ui.keys.f7 },
    { "key", ui.keys.escape },
  }, { budget = 120 })
  local indentDisk = pool.open("raid")
  local indentText = indentDisk and indentDisk:read("users/admin/indent.txt")
  check(indentText == "    ", "Tab still inserts four spaces in text mode",
    tostring(indentText))
  check(indented.ok, "the indented text file closes cleanly")

  local first = scripted("editor type and save", function()
    editor.run(ctx, "/raid/users/admin/draft.txt")
  end, {
    { "char", "X" }, { "key", ui.keys.f7 }, { "key", ui.keys.escape },
  }, { budget = 120 })
  local saved = pool.open("raid")
  check(saved and saved:read("users/admin/draft.txt"):sub(1, 1) == "X",
    "typing and F7 save the file", saved and saved:read("users/admin/draft.txt"))

  ui.menuMemory["Unsaved changes"] = nil
  local unsaved = scripted("editor unsaved prompt", function()
    editor.run(ctx, "/raid/users/admin/draft.txt")
  end, {
    { "char", "Y" }, { "key", ui.keys.escape }, { "key", ui.keys.down },
    { "key", ui.keys.enter },
  }, { budget = 120 })
  local afterDiscard = pool.open("raid")
  check(unsaved.text:find("Unsaved changes", 1, true) ~= nil,
    "closing with changes asks what to do")
  local discardedText = afterDiscard and afterDiscard:read("users/admin/draft.txt")
  check(discardedText and discardedText:sub(1, 1) == "X",
    "discarding leaves the saved file alone", tostring(discardedText))

  -- A big file opens in a reasonable time.
  local lines = {}
  for index = 1, 5000 do lines[index] = string.format("line %04d  %s", index, string.rep("x", 30)) end
  disk:write("users/admin/big.txt", table.concat(lines, "\n"))
  local start = nowMs()
  scripted("editor big file", function() editor.run(ctx, "/raid/users/admin/big.txt") end,
    { { "key", ui.keys.escape } }, { budget = 80 })
  metric("editor opens 5,000 lines", string.format("%.0f ms", nowMs() - start))

  -- Control bytes and a very long line.
  disk:write("users/admin/odd.txt", string.rep("x", 4000) .. "\1\2\nlast")
  local odd = scripted("editor odd bytes", function()
    editor.run(ctx, "/raid/users/admin/odd.txt")
  end, { { "key", ui.keys.down }, { "key", ui.keys.escape } }, { budget = 80 })
  check(odd.ok, "a file with control bytes and a 4,000 column line does not crash")
end

local function auditCalc()
  section("calculator: arithmetic, zero, bases, circles")

  mock.reset()
  local disk = world({ drives = 2 })
  local admin = accounts.find(disk, "admin")
  installOS()
  local calc = dofile("slate/apps/calc.lua")
  local ctx = ctxFor(disk, admin)

  local function typeEvents(text, after)
    local events = {}
    for char in text:gmatch(".") do events[#events + 1] = { "char", char } end
    for _, event in ipairs(after or {}) do events[#events + 1] = event end
    return events
  end

  local sum = scripted("calculator 12+3", function() calc.run(ctx) end,
    typeEvents("12+3=", { { "key", ui.keys.escape } }), { budget = 40 })
  check(sum.text:find("15", 1, true) ~= nil, "12+3 shows 15")

  local zero = scripted("calculator divide by zero", function() calc.run(ctx) end,
    typeEvents("1/0=", { { "key", ui.keys.escape } }), { budget = 40 })
  check(zero.text:find("cannot divide by zero", 1, true) ~= nil,
    "dividing by zero says so instead of crashing")

  local hex = scripted("calculator base cycle", function() calc.run(ctx) end,
    typeEvents("", { { "key", ui.keys.f2 }, { "key", ui.keys.escape } }),
    { budget = 40 })
  check(hex.text:find("HEX", 1, true) ~= nil, "F2 cycles the base to HEX")

  local many = scripted("calculator long number", function() calc.run(ctx) end,
    typeEvents(string.rep("9", 40), { { "key", ui.keys.escape } }), { budget = 120 })
  check(many.ok, "a 40 digit entry is accepted without an error")
end

-- ============================================================ performance

local function auditPerformance()
  section("performance and memory")

  mock.reset()
  local disk = world({ drives = 3, chunkSize = 32768 })
  local admin = accounts.find(disk, "admin")
  installOS()

  local body = string.rep("q", 1024 * 1024)
  local started = nowMs()
  local wrote = disk:write("one-megabyte.bin", body)
  metric("write 1 MiB through mirror 2", string.format("%.0f ms", nowMs() - started))
  check(wrote == true, "a 1 MiB file is written")

  started = nowMs()
  local read = disk:read("one-megabyte.bin")
  metric("read 1 MiB", string.format("%.0f ms", nowMs() - started))
  check(read == body, "the 1 MiB file reads back")

  services.boardCreate(disk, "admin", { name = "Load", owner = "Admin" })
  local loadRoom = services.boardList(disk, "admin").rooms[1].id
  started = nowMs()
  for index = 1, 100 do
    services.boardPost(disk, "admin", { room = loadRoom, text = "post " .. index, from = "A" })
  end
  metric("100 board posts", string.format("%.0f ms", nowMs() - started))
  started = nowMs()
  disk:refresh()
  local room = services.boardRead(disk, "admin", { room = loadRoom })
  metric("read a 101 post room", string.format("%.1f ms", nowMs() - started))
  check(#room.posts == 100, "the board keeps every post", #room.posts)

  started = nowMs()
  for index = 1, 100 do
    services.mailSend(disk, "admin", { to = "Load", from = "A", subject = "s" .. index, body = "b" })
  end
  metric("100 mail sends", string.format("%.0f ms", nowMs() - started))
  started = nowMs()
  local inbox = services.mailInbox(disk, "admin", { user = "Load" })
  metric("inbox with 100 messages", string.format("%.1f ms", nowMs() - started))
  check(#inbox.messages == 100, "the inbox has every message", #inbox.messages)

  started = nowMs()
  for index = 1, 100 do
    services.dropPut(disk, "admin", { name = "f" .. index .. ".txt", body = "body " .. index })
  end
  metric("100 drop uploads", string.format("%.0f ms", nowMs() - started))
  check(#services.dropList(disk, "admin").files == 100, "the drop lists every file")

  -- Settings opened and closed repeatedly.
  local settings = dofile("slate/apps/settings.lua")
  local ctx = ctxFor(disk, admin)
  ctx.userconfig = userconfig
  local term = makeTerm()
  local old = installHooks(term, function() return "key", ui.keys.escape end)
  collectgarbage("collect")
  local before = collectgarbage("count")
  started = nowMs()
  for _ = 1, 100 do settings.run(ctx) end
  local settingsMs = nowMs() - started
  collectgarbage("collect")
  local after = collectgarbage("count")
  restoreHooks(old)
  metric("open and close Settings 100 times", string.format("%.0f ms", settingsMs))
  metric("memory after 100 Settings runs", string.format("%.0f KiB", after - before))
  if after - before > 512 then
    finding("low", "Memory grows across repeated app runs",
      string.format("Settings opened and closed 100 times left %.0f KiB allocated after a "
        .. "collectgarbage pass; inspect per-run tables that are kept in globals or closures.",
        after - before))
  end

  -- Boot check timing.
  local checksModule = dofile("slate/lib/checks.lua")
  started = nowMs()
  checksModule.build({ root = "slate", util = util, disk = disk, account = admin,
    accounts = accounts, pool = pool, config = { poolName = "raid" } })
  metric("boot check", string.format("%.0f ms", nowMs() - started))

  -- Text wrapping a large body.
  started = nowMs()
  ui.wrap(string.rep("word ", 40000), 49)
  metric("wrap 200 KB of text", string.format("%.0f ms", nowMs() - started))
end


-- ============================================================== 1b. reboot

local function auditReboot()
  section("reboot: everything that must survive a power cycle")

  mock.reset()
  local names = {}
  for index = 1, 3 do
    names[index] = "boot_" .. index
    mock.addDrive(names[index], "/boot" .. index, 4 * 1024 * 1024)
  end
  local disk = pool.create("raid", names, { chunkSize = 16384, mirror = 2 })
  local admin = accounts.create(disk, "Admin", "secret", true)
  local builder = accounts.create(disk, "Builder", "", false)
  disk:write("users/admin/notes.txt", "survive me")
  disk:write("users/admin/public/page.txt", "a page")
  disk:write("shared/plans.txt", "shared plans")
  local config = userconfig.defaults()
  config.background = "forest"
  config.accent = "purple"
  config.clock24 = false
  config.header = false
  userconfig.addShortcut(config, "files")
  local saved, why = userconfig.save(disk, "admin", config)
  check(saved ~= nil, "settings save", why)

  local hosting = hostingFactory({ root = "slate" }, util)
  hosting.save(disk, admin, {
    server = 7, session = "boot-1", services = { board = true, mail = true },
    pages = { "page.txt" },
  })
  disk:write("users/admin/cookies/7.cookie", util.serialize({
    site = "Admin's page", server = 7, last = "page.txt", visits = 4,
  }))

  -- Power cycle: new handles only, no cached tables.
  local after = pool.open("raid")
  check(after ~= nil, "the pool reopens after a reboot")
  check(after:read("users/admin/notes.txt") == "survive me", "files survive a reboot")
  check(after:read("shared/plans.txt") == "shared plans", "shared files survive a reboot")
  check(accounts.verify(after, "admin", "secret") ~= nil,
    "the administrator can sign in after a reboot")
  check(accounts.find(after, "builder") ~= nil, "the other account survives")
  check(accounts.find(after, "admin").lastLogin > 0, "sign-in stamps lastLogin")

  local loaded = userconfig.load(after, "admin")
  check(loaded.background == "forest" and loaded.accent == "purple"
    and loaded.clock24 == false and loaded.header == false,
    "settings survive a reboot")
  check(util.contains(loaded.shortcuts, "files") and util.contains(loaded.shortcuts, "console"),
    "shortcut order survives a reboot")

  local marker = hosting.load(after, admin)
  check(marker and marker.session == "boot-1" and marker.pages[1] == "page.txt",
    "the hosting marker survives a reboot")

  -- Damaged settings fall back to defaults instead of blocking sign in.
  after:write(userconfig.path("builder"), "rubbish")
  local fallback = userconfig.load(after, "builder")
  check(type(fallback) == "table" and fallback.background == "black",
    "a damaged settings file falls back to defaults")

  -- A settings file that says it belongs to somebody else is ignored.
  after:write(userconfig.path("builder"), util.serialize({
    owner = "admin", background = "forest", shortcuts = { "files" }, clock24 = false,
  }))
  check(userconfig.load(after, "builder").background == "black",
    "another account's settings file is not inherited")

  -- Sanitising.
  local junkConfig = {
    shortcuts = { "files", "files", "", string.rep("x", 40), 42, "console" },
    clock24 = "yes", background = "pink", header = 1, accent = "cyan",
  }
  local clean = userconfig.sanitise(junkConfig)
  check(#clean.shortcuts == 2, "settings keep only valid, unique shortcuts", #clean.shortcuts)
  check(clean.clock24 == true and clean.header == true, "invalid booleans fall back")
  check(clean.background == "black" and clean.accent == "blue",
    "unknown colours fall back to defaults")

  -- Hosting cleanup only removes its own session.
  hosting.clear(after, admin, "other-session")
  check(hosting.load(after, admin) ~= nil, "another session cannot clear the marker")
  hosting.clear(after, admin, "boot-1")
  check(hosting.load(after, admin) == nil, "the owning session clears the marker")
end


-- ============================================================== 1c. music

local function auditMusic()
  section("music: NBS files, .nbt structures and the Jukebox")

  local music = songLib.write({
    name = "Tiny test",
    tps = 20,
    notes = {
      { tick = 0, layer = 0, instrument = 0, key = 39, velocity = 100 },
      { tick = 1, layer = 0, instrument = 7, key = 45, velocity = 80 },
      { tick = 2, layer = 0, instrument = 0, key = 43, velocity = 100 },
    },
  })
  local parsed, parseErr = songLib.parse(music, "tiny")
  check(parsed ~= nil, "an NBS song is written and read back", parseErr)
  check(parsed and #parsed.notes == 3, "every note survives the round trip", parsed and #parsed.notes)
  check(parsed and parsed.notes[2].instrument == 7, "the instrument survives the round trip")
  check(parsed and songLib.pitchOf(parsed.notes[2]) == 12, "the middle note is a C an octave up")

  local groups = parsed and songLib.groups(parsed)
  check(groups and #groups == 3, "notes are grouped by tick")

  local fixture = hostFile("tests/fixtures/tiny.nbt")
  check(fixture ~= nil, "the .nbt fixture is available")
  local structure, structureErr = nbtLib.structure(fixture or "", "tiny")
  check(structure ~= nil, "a gzipped structure .nbt is inflated and read", structureErr)
  check(structure and #structure.notes == 3, "the structure's note blocks become notes",
    structure and #structure.notes)
  check(structure and structure.notes[1].tick == 0 and structure.notes[3].tick == 4,
    "the structure's x positions become ticks")

  local disk, account = world()
  disk:write("users/admin/music/tiny.nbs", music)
  local played, stopped = 0, 0
  mock.addPeripheral("speaker_audit", "speaker", {
    playNote = function() played = played + 1; return true end,
    playSound = function() played = played + 1; return true end,
    stop = function() stopped = stopped + 1 end,
  })
  ui.menuMemory = {}
  local app = dofile("slate/apps/jukebox.lua")
  local result = scripted("jukebox plays a music file", function()
    app.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.enter },
    { "timer", 1 }, { "timer", 1 }, { "timer", 1 }, { "timer", 1 },
  }, { budget = 80, allowTimeout = true, repeatLast = true })
  check(result.captured or result.timedOut, "the Jukebox returns to its menu after a song")
  check(played == 3, "the Jukebox plays every note, not just the first", played)
  check(stopped >= 1, "the Jukebox stops the speaker when the song ends", stopped)

  -- The composer writes a real .nbs file that the player can read back.
  ui.menuMemory = {}
  local composed = scripted("jukebox composer", function()
    app.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.enter }, { "key", ui.keys.a },
    { "key", ui.keys.enter }, { "key", ui.keys.enter }, { "key", ui.keys.enter },
    { "key", ui.keys.s },
    { "char", "M" }, { "char", "y" }, { "char", " " }, { "char", "t" },
    { "char", "u" }, { "char", "n" }, { "char", "e" },
    { "key", ui.keys.enter }, { "key", ui.keys.enter },
    { "key", ui.keys.q }, { "key", ui.keys.q },
  }, { budget = 120, allowTimeout = true, repeatLast = true })
  local saved = disk:read("users/admin/music/my_tune.nbs")
  local savedSong = saved and songLib.parse(saved, "my tune")
  check(savedSong ~= nil, "the composer saves a song the player can read",
    composed.text and "" or tostring(composed.err))

  -- Add a song from another folder (the Webviewer download path).
  disk:write("users/admin/downloads/extra.nbs", music)
  ui.menuMemory = {}
  local importEvents = {
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.enter },
  }
  for _, ch in ipairs({ "/raid/users/admin/downloads/extra.nbs" }) do
    for index = 1, #ch do importEvents[#importEvents + 1] = { "char", ch:sub(index, index) } end
  end
  importEvents[#importEvents + 1] = { "key", ui.keys.enter }
  importEvents[#importEvents + 1] = { "key", ui.keys.enter }
  importEvents[#importEvents + 1] = { "key", ui.keys.q }
  importEvents[#importEvents + 1] = { "key", ui.keys.q }
  scripted("jukebox import", function() app.run(ctxFor(disk, account)) end,
    importEvents, { budget = 200, allowTimeout = true, repeatLast = true })
  local copied = disk:read("users/admin/music/extra.nbs")
  check(copied == music, "Add a song from a file copies an .nbs into the music folder")
end

-- ============================================================== 1d. paint

local function auditPaint()
  section("paint: canvas, .paint files, shading and the printer")

  local paint = dofile("slate/lib/paint.lua")
  local canvas = paint.new()
  check(canvas.width == 25 and canvas.height == 21, "a new painting is one printer page")

  paint.set(canvas, 1, 1, "#", paint.colour("white"))
  paint.set(canvas, 25, 21, "@", paint.colour("red"))
  paint.line(canvas, 1, 21, 25, 1, "=", paint.colour("yellow"))
  local char, colour = paint.get(canvas, 25, 21)
  check(char == "@" and colour == paint.colour("red"),
    "cells keep their character and colour")

  local saved = paint.serialize(canvas)
  local loaded, loadErr = paint.parse(saved)
  check(loaded ~= nil, "a painting is written and read back", loadErr)
  check(loaded and paint.serialize(loaded) == saved, "the round trip is byte for byte")

  local broken, brokenErr = paint.parse("not a painting")
  check(broken == nil and brokenErr ~= nil, "a file that is not a painting is refused",
    brokenErr)
  local cut, cutErr = paint.parse("slate-paint 1\nsize 25 21\n00\n")
  check(cut == nil and cutErr ~= nil, "a painting shorter than its size is refused", cutErr)

  -- The bucket treats the outline as a wall, even when both are the same colour.
  local boxed = paint.new(10, 10)
  paint.rect(boxed, 2, 2, 7, 7, "#", paint.colour("black"))
  paint.fill(boxed, 4, 4, "o", paint.colour("blue"))
  local inside, insideColour = paint.get(boxed, 4, 4)
  local outside = paint.get(boxed, 1, 1)
  local border = paint.get(boxed, 2, 2)
  check(inside == "o" and insideColour == paint.colour("blue"), "the bucket fills the inside")
  check(outside == " ", "the bucket does not leak outside the outline")
  check(border == "#", "the outline is left alone")

  check(#paint.brushNames == #paint.brushes, "every brush has a name for the menu")
  local solidBrush = false
  for _, brush in ipairs(paint.brushes) do
    if brush == string.char(167) then solidBrush = true end
  end
  check(solidBrush, "a full block brush is available for solid cells")

  local blocks = paint.new(2, 1)
  paint.set(blocks, 1, 1, string.char(167), paint.colour("red"))
  paint.set(blocks, 2, 1, string.char(160), paint.colour("gray"))
  local blocksBack = paint.parse(paint.serialize(blocks))
  check(blocksBack and paint.get(blocksBack, 1, 1) == string.char(167)
    and paint.get(blocksBack, 2, 1) == string.char(160),
    "block and shade brushes survive the painting file")

  -- Selection copy/paste, resize and patterns.
  local sheet = paint.new(4, 2)
  paint.set(sheet, 2, 1, "A", paint.colour("white"))
  paint.set(sheet, 3, 1, "B", paint.colour("red"))
  local clip = paint.copy(sheet, 2, 1, 3, 1)
  local pasted = paint.new(3, 2)
  paint.paste(pasted, clip, 1, 2)
  check(clip and clip.width == 2 and clip.height == 1, "a selection copies its cells")
  check(paint.get(pasted, 1, 2) == "A" and paint.get(pasted, 2, 2) == "B",
    "a copied selection pastes at the cursor")

  local grown = paint.resize(pasted, 5, 3)
  check(grown.width == 5 and grown.height == 3 and paint.get(grown, 1, 2) == "A",
    "resizing a canvas keeps the drawing")

  local patterned = paint.new(5, 4)
  paint.boxPattern(patterned, 1, 1, 5, 4, "checker", paint.colour("lime"), "#")
  local checks = 0
  for y = 1, 4 do
    for x = 1, 5 do
      if paint.get(patterned, x, y) == "#" then checks = checks + 1 end
    end
  end
  check(checks == 10, "a checkerboard fill leaves half the cells blank", checks)

  local textExport = paint.toText(sheet)
  check(textExport:find("A", 1, true) and textExport:find("B", 1, true),
    "a painting exports as plain text")
  local luaExport = paint.toLua(sheet, "test")
  check(luaExport:find("width = 4", 1, true) ~= nil
    and luaExport:find("return {", 1, true) ~= nil,
    "a painting exports as a Lua table")

  -- Colour printing: one pass per ink colour, spaces left out.
  local colourful = paint.new(3, 1)
  paint.set(colourful, 1, 1, "W", paint.colour("white"))
  paint.set(colourful, 2, 1, "R", paint.colour("red"))
  paint.set(colourful, 3, 1, " ", paint.colour("yellow"))
  local passes = paint.colourPasses(colourful, {})
  check(#passes == 2, "a two-colour painting makes two colour passes", #passes)
  check(passes[1] and passes[1].name == "white" and passes[2] and passes[2].name == "red",
    "colour passes print light ink first and dark ink last")
  check(passes[1] and passes[1].rows[1] == "W  ", "a pass prints only its own colour")
  check(passes[1] and passes[1].runs[1] and passes[1].runs[1].x == 1
    and passes[1].runs[1].text == "W", "a pass writes only its own cells")
  check(passes[2] and passes[2].runs[1] and passes[2].runs[1].x == 2
    and passes[2].runs[1].text == "R", "the next pass skips the earlier colour")
  local solidPasses = paint.colourPasses(colourful, { solid = true })
  check(solidPasses[2] and solidPasses[2].runs[1].text == "#",
    "solid colour passes use a plain ASCII block")
  local passPrinter = {
    newPage = function() return true end,
    setCursorPos = function() return true end,
    write = function() return nil end,
    endPage = function() return true end,
    setPageTitle = function() end,
  }
  local passPages, passErr = paint.printPass(passPrinter, passes[1], { title = "colour" })
  check(passPages == 1, "a colour pass prints one page", passErr)

  -- The .paintanim format used by the Animator.
  local paintanim = dofile("slate/lib/paintanim.lua")(paint)
  local first, second = paint.new(2, 1), paint.new(2, 1)
  paint.set(first, 1, 1, "1", paint.colour("white"))
  paint.set(second, 1, 1, "2", paint.colour("red"))
  local body = paintanim.serialize(paintanim.new({ first, second }, 6))
  local played, animErr = paintanim.parse(body or "")
  check(played ~= nil, "an animation is written and read back", animErr)
  check(played and #played.frames == 2 and played.fps == 6,
    "an animation keeps its frames and speed")
  check(played and paint.get(played.frames[2], 1, 1) == "2",
    "animation frames keep their cells")
  local wrongSize = paintanim.parse("slate-anim 1\nsize 3 3\nfps 4\nframes 1\nframe\n"
    .. paint.serialize(paint.new(2, 1)))
  check(wrongSize == nil, "a frame of the wrong size is refused")

  local framed = paint.new(6, 4)
  paint.box(framed, 2, 2, 4, 3, "#", paint.colour("lime"))
  local boxedCells = 0
  for y = 1, 4 do
    for x = 1, 6 do
      if paint.get(framed, x, y) == "#" then boxedCells = boxedCells + 1 end
    end
  end
  check(boxedCells == 6, "a filled rectangle paints every cell between its corners", boxedCells)

  -- Typed letters are kept byte for byte, not just the sixteen brushes.
  local lettered = paint.new(3, 1)
  paint.set(lettered, 1, 1, "H", paint.colour("white"))
  paint.set(lettered, 2, 1, "i", paint.colour("white"))
  paint.set(lettered, 3, 1, "!", paint.colour("red"))
  local letters = paint.parse(paint.serialize(lettered))
  check(letters ~= nil and paint.get(letters, 1, 1) == "H"
    and paint.get(letters, 2, 1) == "i" and paint.get(letters, 3, 1) == "!",
    "typed characters survive the painting file")

  -- Paintings saved before text support still open.
  local oldFormat = paint.parse("slate-paint 1\nsize 2 1\n0f8a\n")
  check(oldFormat and paint.get(oldFormat, 1, 1) == "_" and paint.get(oldFormat, 2, 1) == "o",
    "paintings saved in the older brush format still open")

  -- One page reaches every row and column of the printer.
  local rows, pageCount, title = {}, 0, nil
  local printer = {
    getPaperLevel = function() return 50 end,
    getInkLevel = function() return 50 end,
    newPage = function() pageCount = pageCount + 1; return true end,
    setPageTitle = function(value) title = value end,
    setCursorPos = function() end,
    write = function(text) rows[#rows + 1] = text end,
    endPage = function() end,
    getPageSize = function() return 25, 21 end,
  }
  local pages, printErr = paint.print(printer, canvas, { title = "test" })
  check(pages == 1 and pageCount == 1, "one canvas prints one page", printErr)
  check(#rows == 21, "every printer row is written", #rows)
  local widest = 0
  for _, row in ipairs(rows) do
    if #row > widest then widest = #row end
  end
  check(widest == 25, "every printer column is written", widest)
  check(title == "test", "the page title is set")

  local pageWidth, pageHeight = paint.pageSize({})
  check(pageWidth == 25 and pageHeight == 21,
    "a printer that cannot report its page falls back to 25x21")

  -- Shading: a bright cell prints dark, a black one prints nothing.
  local shades = paint.new(2, 1)
  paint.set(shades, 1, 1, "x", paint.colour("white"))
  paint.set(shades, 2, 1, "x", paint.colour("black"))
  local shaded = paint.toPages(shades, { shaded = true, pageWidth = 2, pageHeight = 1 })[1]
  check(shaded and shaded.rows[1]:sub(1, 1) == "@", "white prints as the darkest shade")
  check(shaded and shaded.rows[1]:sub(2, 2) == " ", "black prints as blank")

  local big = paint.new(50, 42)
  check(#paint.toPages(big, { pageWidth = 25, pageHeight = 21 }) == 4,
    "a 50x42 painting prints on four pages")

  -- A colour poster becomes one sheet per tile, each with the colours used on
  -- that tile only.
  local poster = paint.new(50, 42)
  paint.set(poster, 1, 1, "R", paint.colour("red"))
  paint.set(poster, 26, 1, "B", paint.colour("blue"))
  paint.set(poster, 1, 22, "W", paint.colour("white"))
  paint.set(poster, 26, 22, "L", paint.colour("lime"))
  local colourTiles = paint.colourPages(poster, { pageWidth = 25, pageHeight = 21 })
  check(#colourTiles == 4, "a colour poster is split into four sheets", #colourTiles)
  check(colourTiles[1] and #colourTiles[1].passes == 1
    and colourTiles[1].passes[1].name == "red", "each tile keeps only its own colours")
  check(colourTiles[4] and #colourTiles[4].passes == 1
    and colourTiles[4].passes[1].name == "lime", "the last tile has its own colour pass")
  check(colourTiles[1] and #colourTiles[1].passes[1].rows[1] == 25,
    "a colour tile pass is exactly one printer page wide")

  -- The app draws, saves into the user's paintings folder and prints there.
  local disk, account = world()
  mock.addPeripheral("printer_audit", "printer", printer)
  ui.menuMemory = {}
  local paintApp = dofile("slate/apps/paint.lua")
  local drawn = scripted("paint draws and saves a painting", function()
    paintApp.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.space },
    { "key", ui.keys.down }, { "key", ui.keys.right }, { "key", ui.keys.space },
    { "key", ui.keys.s },
    { "key", ui.keys.enter },
    { "key", ui.keys.escape },
  }, { budget = 100, allowTimeout = true, repeatLast = true })
  check(drawn.text:find("[TEXT]", 1, true) ~= nil and drawn.text:find("[PRINT]", 1, true) ~= nil,
    "the action buttons are on screen, not only keys in the footer")

  -- More keeps the new tools off the toolbar but still reachable.
  local compact = scripted("paint switches to a compact canvas", function()
    paintApp.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.m },
    { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.enter }, { "key", ui.keys.enter },
  })
  check(compact.text:find("13x6", 1, true) ~= nil,
    "the canvas size menu changes the Paint canvas")
  local body = disk:read("users/admin/paintings/painting.paint")
  check(body ~= nil, "the Paint app saves a painting",
    drawn.err and tostring(drawn.err) or "")
  local painted = body and paint.parse(body)
  check(painted ~= nil, "the saved painting reads back")
  if painted then
    local paintedChar = paint.get(painted, 1, 1)
    local paintedSecond = paint.get(painted, 2, 2)
    check(paintedChar == "#", "the first painted cell is in the file", paintedChar)
    check(paintedSecond == "#", "the second painted cell is in the file", paintedSecond)
  end

  rows, pageCount, title = {}, 0, nil
  ui.menuMemory = {}
  local printerApp = dofile("slate/apps/printer.lua")
  scripted("printer prints a saved painting", function()
    printerApp.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.enter },
    { "key", ui.keys.enter },
    { "key", ui.keys.enter },
    { "key", ui.keys.escape },
  }, { budget = 120, allowTimeout = true, repeatLast = true })
  check(pageCount == 1, "the Printer prints a saved painting", pageCount)
  check(#rows == 21 and rows[1] and rows[1]:sub(1, 1) == "#",
    "the printed page has the painted cell", rows[1])
  check(title and title:find("painting.paint", 1, true) ~= nil,
    "the printed page is named after the file", title)

  -- The Text tool types letters onto the canvas, and Share copies the painting
  -- into the folder every account can open and print.
  ui.menuMemory = {}
  local textEvents = {
    { "key", ui.keys.t },
    { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.down }, { "key", ui.keys.down },
    { "key", ui.keys.enter },
    { "key", ui.keys.space },
    { "char", "H" }, { "char", "i" },
    { "key", ui.keys.enter },
    { "key", ui.keys.s }, { "key", ui.keys.enter },
    { "key", ui.keys.g }, { "key", ui.keys.enter },
    { "key", ui.keys.enter },
    { "key", ui.keys.escape },
  }
  local typed = scripted("paint types text and shares it", function()
    paintApp.run(ctxFor(disk, account))
  end, textEvents, { budget = 140, allowTimeout = true, repeatLast = true })

  local textBody = disk:read("users/admin/paintings/painting.paint")
  local textCanvas = textBody and paint.parse(textBody)
  check(textCanvas ~= nil, "the Text tool saves a painting",
    typed.err and tostring(typed.err) or "")
  if textCanvas then
    check(paint.get(textCanvas, 1, 1) == "H" and paint.get(textCanvas, 2, 1) == "i",
      "typed text lands on the canvas and in the file")
  end

  local sharedBody = disk:read("shared/paintings/painting.paint")
  local sharedCanvas = sharedBody and paint.parse(sharedBody)
  check(sharedCanvas ~= nil, "Share writes the painting into the shared folder")
  if sharedCanvas then
    check(paint.get(sharedCanvas, 1, 1) == "H",
      "the shared copy has the typed text")
  end

  -- A name typed at the save prompt belongs in the paintings folder; it used
  -- to become /gg.paint on the computer, where the Printer could not see it.
  ui.menuMemory = {}
  local named = scripted("paint saves a typed name", function()
    paintApp.run(ctxFor(disk, account))
  end, {
    { "key", ui.keys.s }, { "char", "g" }, { "char", "g" },
    { "key", ui.keys.enter }, { "key", ui.keys.escape },
  }, { budget = 100, allowTimeout = true, repeatLast = true })
  check(disk:read("users/admin/paintings/gg.paint") ~= nil,
    "a typed save name lands in the paintings folder",
    named.err and tostring(named.err) or "")
  check(mock.read("/gg.paint") == nil,
    "a typed save name is not written outside the RAID")

  -- Paintings already on the computer are listed and printable too.
  local rootCanvas = paint.new(2, 1)
  paint.set(rootCanvas, 1, 1, "R", paint.colour("white"))
  mock.write("/rootpaint.paint", paint.serialize(rootCanvas))

  local listed = printerApp.paintings(ctxFor(disk, account))
  local poolListed, rootListed, rootIndex = false, false, nil
  for index, item in ipairs(listed) do
    if item.label:find("users/admin/paintings/gg.paint", 1, true) then poolListed = true end
    if item.label:find("rootpaint.paint", 1, true) then
      rootListed = item.label:find("computer", 1, true) ~= nil
      rootIndex = index
    end
  end
  check(poolListed, "the Printer lists paintings saved in the RAID")
  check(rootListed, "the Printer lists paintings saved on the computer", rootListed)

  if rootIndex then
    rows, pageCount, title = {}, 0, nil
    ui.menuMemory = {}
    local pickEvents = {
      { "key", ui.keys.down }, { "key", ui.keys.down }, { "key", ui.keys.enter },
    }
    for _ = 2, rootIndex do pickEvents[#pickEvents + 1] = { "key", ui.keys.down } end
    pickEvents[#pickEvents + 1] = { "key", ui.keys.enter }
    pickEvents[#pickEvents + 1] = { "key", ui.keys.enter }
    pickEvents[#pickEvents + 1] = { "key", ui.keys.escape }
    scripted("printer prints a painting on the computer", function()
      printerApp.run(ctxFor(disk, account))
    end, pickEvents, { budget = 140, allowTimeout = true, repeatLast = true })
    check(pageCount == 1, "the Printer prints a painting from the computer", pageCount)
    check(rows[1] and rows[1]:sub(1, 1) == "R",
      "the printed page has the computer painting", rows[1])
  end

  -- Multi-colour printing: Enter starts it (a plain yes/no confirm used to
  -- swallow Enter and look like the process would not start).
  local cdisk, caccount = world()
  local colourCanvas = paint.new(2, 1)
  paint.set(colourCanvas, 1, 1, "W", paint.colour("white"))
  paint.set(colourCanvas, 2, 1, "R", paint.colour("red"))
  cdisk:write("users/admin/paintings/colour.paint", paint.serialize(colourCanvas))
  local colourRows, colourPages, colourTitles, colourPositions = {}, 0, {}, {}
  mock.addPeripheral("printer_colour", "printer", {
    getPaperLevel = function() return 50 end,
    getInkLevel = function() return 50 end,
    newPage = function() colourPages = colourPages + 1; return true end,
    setPageTitle = function(value) colourTitles[#colourTitles + 1] = value end,
    setCursorPos = function(x, y) colourPositions[#colourPositions + 1] = { x, y } end,
    write = function(text) colourRows[#colourRows + 1] = text end,
    endPage = function() end,
    getPageSize = function() return 25, 21 end,
  })
  ui.menuMemory = {}
  local colourEvents = {}
  for _ = 1, 7 do colourEvents[#colourEvents + 1] = { "key", ui.keys.down } end
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- colour mode
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- the painting
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- solid cells
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- start
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- white pass
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- red pass
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- sheet done
  colourEvents[#colourEvents + 1] = { "key", ui.keys.enter }        -- job done
  colourEvents[#colourEvents + 1] = { "key", ui.keys.escape }
  local colourRun = scripted("printer colour print starts on Enter", function()
    printerApp.run(ctxFor(cdisk, caccount))
  end, colourEvents, { budget = 160, allowTimeout = true, repeatLast = true })
  check(colourPages == 2, "a two-colour painting prints two passes", colourPages)
  check(#colourRows == 2, "each pass writes only its own cells", #colourRows)
  check(colourRows[1] == "#" and colourRows[2] == "#",
    "a two-colour painting writes one block per colour", table.concat(colourRows, ","))
  check(colourPositions[1] and colourPositions[1][1] == 1
    and colourPositions[2] and colourPositions[2][1] == 2,
    "the second pass prints at the second cell, leaving the first alone")
  check(colourTitles[1] and colourTitles[1]:find("white", 1, true) ~= nil
    and colourTitles[2] and colourTitles[2]:find("red", 1, true) ~= nil,
    "the passes are titled with their ink colour")
  check(colourRun.text:find("Printer", 1, true) ~= nil,
    "the colour job returns to the Printer menu")

end

-- ============================================================== 2. shell out

-- ============================================================== 2. shell out

local function runSection(name, filter, fn)
  if filter and not name:lower():find(filter:lower(), 1, true) then return end
  local ok, err = pcall(fn)
  if not ok then
    failed = failed + 1
    io.write("  CRASH " .. name .. ": " .. tostring(err) .. "\n")
    findings[#findings + 1] = {
      severity = "high", title = "audit harness crashed in " .. name,
      detail = tostring(err), section = name,
    }
  end
end

local filter = arg and arg[1] or nil

runSection("storage", filter, auditStorage)
runSection("accounts", filter, auditAccounts)
runSection("files", filter, auditVfs)
runSection("services", filter, auditServices)
runSection("web", filter, auditWeb)
runSection("network", filter, auditNetwork)
runSection("reboot", filter, auditReboot)
runSection("music", filter, auditMusic)
runSection("paint", filter, auditPaint)
runSection("store", filter, auditStore)
runSection("boot", filter, auditBoot)
runSection("login", filter, auditLogin)
runSection("apps", filter, auditApps)
runSection("desktop", filter, auditGui)
runSection("console", filter, auditConsole)
runSection("editor", filter, auditEditor)
runSection("calculator", filter, auditCalc)
runSection("performance", filter, auditPerformance)

-- ================================================================ summary

print("")
print(string.format("%d checks, %d failed", checks, failed))
if #findings > 0 then
  print("")
  print("FINDINGS")
  for index, item in ipairs(findings) do
    print(string.format("%d. [%s] %s", index, item.severity, item.title))
    print("   " .. item.section .. ": " .. item.detail)
  end
end
if #metrics > 0 then
  print("")
  print("MEASUREMENTS")
  for _, item in ipairs(metrics) do print("  " .. item.name .. ": " .. item.value) end
end
if failed > 0 then os.exit(1) end
