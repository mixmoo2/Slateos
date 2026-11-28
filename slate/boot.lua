-- slate/boot.lua : Slate OS boot check, sign in, desktop.
local program = (shell and shell.getRunningProgram()) or "/slate/boot.lua"
local ROOT = program:match("^(.*)/[^/]*$") or "/slate"

local function load(name)
  local ok, value = pcall(dofile, ROOT .. "/" .. name)
  if not ok then
    term.clear()
    term.setCursorPos(1, 1)
    print("Slate OS cannot start: " .. name)
    print(tostring(value))
    return nil
  end
  return value
end

local util = load("lib/util.lua")
local ui = load("lib/ui.lua")
local sha256 = load("lib/sha256.lua")
local poolModule = load("lib/pool.lua")
local accountsModule = load("lib/accounts.lua")
local login = load("lib/login.lua")
local checks = load("lib/checks.lua")
local screenModule = load("lib/screen.lua")
local guiModule = load("lib/gui.lua")
local userconfigModule = load("lib/userconfig.lua")
local hostingModule = load("lib/hosting.lua")
local applistModule = load("lib/applist.lua")
local desktop = load("main.lua")
if not (util and ui and sha256 and poolModule and accountsModule and login and checks
  and screenModule and guiModule and userconfigModule and hostingModule
  and applistModule and desktop) then
  return
end

local gui = guiModule(screenModule)

local pool = poolModule(util)

local ctx = {
  root = ROOT,
  util = util,
  ui = ui,
  pool = pool,
  poolName = "raid",
  accounts = accountsModule(util, sha256),
  userconfig = userconfigModule(util),
  applist = applistModule,
  config = { poolName = "raid" },
}

local function report()
  ctx.disk = pool.open(ctx.poolName)
  local ok, entries = pcall(checks.build, ctx)
  if not ok then
    entries = {
      { text = "summary", tone = "header" },
      { text = "the boot check crashed: " .. tostring(entries), tone = "bad" },
      { text = "", tone = "plain" },
      { text = "you can still try to sign in below", tone = "plain" },
    }
  end
  ui.report("Slate OS   boot check", entries, "up/down scroll   enter to continue")
  return ctx.disk
end

local disk = report()
while not disk do
  local choice = ui.menu("Slate OS   no storage", {
    "Open Disks - format or repair the drives",
    "Shut down",
  }, "Slate keeps users and files in the RAID")
  if choice == 2 or choice == nil then
    os.shutdown()
    return
  end
  local disks = load("apps/disks.lua")
  if disks and disks.run then pcall(disks.run, ctx) end
  disk = report()
end
ctx.disk = disk

while true do
  -- Re-open the pool each time round: an admin may have formatted, added or
  -- removed drives in the Disks app since the last sign in.
  local diskNow = pool.open(ctx.poolName)
  if not diskNow then
    ui.message({
      "The storage pool is not available.",
      "",
      "Signing in needs the RAID. Opening Disks so you can fix it.",
    }, "storage")
    local disks = load("apps/disks.lua")
    if disks and disks.run then pcall(disks.run, ctx) end
    diskNow = pool.open(ctx.poolName)
  end
  if not diskNow then
    ui.message({ "Still no storage pool. Powering off." }, "storage")
    os.shutdown()
    break
  end
  ctx.disk = diskNow

  local okLogin, account = pcall(login.run, ctx)
  if not okLogin then
    ui.message({ "Sign in crashed:", tostring(account), "", "Returning to the shell." }, "Slate OS")
    break
  end
  if not account then break end

  ctx.account = account
  ctx.disk = pool.open(ctx.poolName) or ctx.disk
  pcall(ctx.accounts.ensureHome, ctx.disk, account.key)
  -- Every account gets its own settings file, stamped with its key, so a new
  -- account starts on the defaults rather than somebody else's desktop.
  pcall(ctx.userconfig.ensure, ctx.disk, account.key)
  -- A server window cannot outlive a reboot or a sign out, so clear any
  -- hosting marker an earlier session left behind. Otherwise the Webviewer
  -- would keep listing services that nobody is running.
  pcall(function() hostingModule(ctx, util).clear(ctx.disk, account) end)

  local signingOut = false
  while not signingOut do
    local choice = ui.menu("Slate OS   " .. account.name, {
      string.format("%-13s %s", "Desktop (GUI)", "- windows, taskbar, mouse"),
      string.format("%-13s %s", "Shell (text)", "- the full screen menu"),
    }, (account.admin and "administrator" or "user") .. "   up/down  enter   q = sign out")
    if not choice then break end

    ctx.sessionMode = (choice == 1) and "gui" or "shell"
    ctx.disk = pool.open(ctx.poolName) or ctx.disk

    local okSession, outcome
    if ctx.sessionMode == "gui" then
      okSession, outcome = pcall(gui.run, ctx)
    else
      okSession, outcome = pcall(desktop.run, ctx)
    end

    if not okSession then
      ui.message({ "This session crashed:", tostring(outcome), "", "Back to the mode menu." }, "Slate OS")
      outcome = nil
    end

    -- Apps can format or grow the pool; sessions need the current index.
    ctx.disk = pool.open(ctx.poolName) or ctx.disk

    if outcome == "shutdown" then
      os.shutdown()
      return
    elseif outcome == "mode" then
      -- Same account, back to the mode menu.
    else
      -- "logout" and "switch" both go back to the sign in screen, so the next
      -- account really does sign in as itself.
      signingOut = true
    end
  end
  ctx.account = nil
end

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
