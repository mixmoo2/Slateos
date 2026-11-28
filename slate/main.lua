-- slate/main.lua : the Slate OS desktop, started after sign in.
local desktop = {}

function desktop.run(ctx)
  local ui = ctx.ui
  local account = ctx.account

  local apps = (ctx.applist and ctx.applist(ctx)) or {}

  local function runApp(app)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
    -- Apps can format or grow the pool; pick the new index up afterwards so
    -- accounts keep reading the current one.
    ctx.disk = ctx.pool.open(ctx.poolName) or ctx.disk
    local ok, err = pcall(app.run, ctx)
    ctx.disk = ctx.pool.open(ctx.poolName) or ctx.disk
    if not ok then
      term.setBackgroundColor(colors.black)
      term.clear()
      term.setCursorPos(1, 1)
      print("Slate OS: " .. app.name .. " crashed:")
      print(tostring(err))
      print("")
      print("press any key")
      os.pullEvent("key")
    end
  end

  local who = account and account.name or "?"
  local role = account and account.admin and "administrator" or "user"

  while true do
    -- The three session actions come first so they can never be hidden below
    -- the fold on a 51x19 screen; previously only the apps were visible.
    local labels = {
      string.format("%-14s %s", "Desktop mode", "- windows, taskbar, mouse"),
      string.format("%-14s %s", "Switch user", "- sign in as somebody else"),
      string.format("%-14s %s", "Shut down", "- power the computer off"),
    }
    for _, app in ipairs(apps) do
      labels[#labels + 1] = string.format("%-14s %s", app.name, "- " .. tostring(app.description))
    end

    local choice = ui.menu("Slate OS   " .. who, labels, role .. "   up/down  enter  q = sign out")
    if not choice then return "logout" end
    if choice == 1 then return "mode" end
    if choice == 2 then return "switch" end
    if choice == 3 then return "shutdown" end
    runApp(apps[choice - 3])
    -- The Store may have installed or removed an app while it was open.
    apps = (ctx.applist and ctx.applist(ctx)) or {}
  end
end

return desktop
