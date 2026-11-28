-- slate/apps/settings.lua : per-user Slate OS settings.
-- Everything here is stored in the RAID under the signed in account, so two
-- users on the same computer can have different desktops.
local M = { name = "Settings", description = "per-user options" }

local function cycle(list, value)
  for index, item in ipairs(list) do
    if item == value then return list[(index % #list) + 1] end
  end
  return list[1]
end

function M.run(ctx)
  local ui = ctx.ui
  local config = ctx.userconfig

  if not ctx.account then
    ui.message({ "Sign in to change Slate settings." })
    return
  end
  if not config then
    ui.message({ "Settings need the Slate configuration module." })
    return
  end

  local disk = ctx.disk
  local values = config.load(disk, ctx.account.key)
  local apps = (ctx.applist and ctx.applist(ctx)) or {}

  local function save()
    local ok, err = config.save(disk, ctx.account.key, values)
    if not ok then
      ui.message({
        "Could not save the settings:",
        tostring(err),
        "",
        "The change is still used until you sign out.",
      })
    else
      -- The desktop reloads this account's file on its next pass, so a change
      -- shows up straight away instead of at the next sign in.
      ctx.settingsChanged = true
    end
  end

  local byKey = {}
  for _, app in ipairs(apps) do byKey[app.key] = app end

  -- Move a shortcut up or down the desktop order; each move is saved.
  local function reorder()
    if #values.shortcuts < 2 then
      ui.message({ "Pin at least two shortcuts before reordering them." })
      return
    end

    local selected = 1
    while true do
      local width = term.getSize()
      ui.clear(colors.black)
      ui.header("Shortcut order", "up/down move   enter done")
      for position, key in ipairs(values.shortcuts) do
        local app = byKey[key]
        local label = string.format("%d  %s", position, app and app.name or key)
        local active = position == selected
        ui.fill(1, 2 + position, width, (active and " > " or "   ") .. label,
          active and colors.yellow or colors.white,
          active and colors.gray or colors.black)
      end
      ui.footer("enter keeps this order   q keeps it too")

      local key = ui.pullKey(1)
      if key == ui.keys.up then
        if config.moveShortcut(values, selected, -1) then
          selected = selected - 1
          save()
        end
      elseif key == ui.keys.down then
        if config.moveShortcut(values, selected, 1) then
          selected = selected + 1
          save()
        end
      elseif key == ui.keys.enter or key == ui.keys.q or key == ui.keys.escape then
        return
      end
    end
  end

  local function wallpapers()
    local key = tostring(ctx.account.key)
    local ownPrefix = "users/" .. key .. "/paintings/"
    local labels, paths = { "None" }, { "" }
    if disk and disk.list then
      for _, entry in ipairs(disk:list()) do
        local path = entry.path
        if path:lower():match("%.paint$") then
          if path:sub(1, #ownPrefix) == ownPrefix then
            labels[#labels + 1] = "mine   " .. path:sub(#ownPrefix + 1)
            paths[#paths + 1] = path
          elseif path:sub(1, 17) == "shared/paintings/" then
            labels[#labels + 1] = "shared   " .. path:sub(18)
            paths[#paths + 1] = path
          end
        end
      end
    end
    labels[#labels + 1] = "Back"

    local pick = ui.menu("Desktop wallpaper", labels,
      "the picture sits behind the shortcuts and windows")
    if not pick or pick == #labels then return end
    values.wallpaper = paths[pick] or ""
    save()
  end

  local function shortcuts()
    while true do
      local labels = {}
      for _, app in ipairs(apps) do
        labels[#labels + 1] = (config.hasShortcut(values, app.key) and "[x] " or "[ ] ") .. app.name
      end
      labels[#labels + 1] = "Reorder shortcuts"
      labels[#labels + 1] = "Back"

      local choice = ui.menu("Desktop shortcuts", labels, "enter adds or removes   q back")
      if not choice or choice == #labels then return end

      if choice == #labels - 1 then
        reorder()
      else
        local app = apps[choice]
        if app then
          if config.hasShortcut(values, app.key) then
            config.removeShortcut(values, app.key)
          else
            config.addShortcut(values, app.key)
          end
          save()
        end
      end
    end
  end

  while true do
    local labels = {
      string.format("%-19s %d added", "Desktop shortcuts", #values.shortcuts),
      string.format("%-19s %s", "Clock", values.clock24 and "24 hour" or "12 hour"),
      string.format("%-19s %s", "Desktop colour", values.background),
      string.format("%-19s %s", "Desktop help", values.header and "shown" or "hidden"),
      string.format("%-19s %s", "Desktop wallpaper", values.wallpaper ~= "" and "set" or "none"),
      string.format("%-19s %s", "Window colour", values.accent),
      "Redraw desktop",
      "Back",
    }

    local choice = ui.menu("Settings   " .. ctx.account.name, labels, "enter changes   q back")
    if not choice or choice == 8 then return end

    if choice == 1 then
      shortcuts()
    elseif choice == 2 then
      values.clock24 = not values.clock24
      save()
    elseif choice == 3 then
      values.background = cycle(config.BACKGROUNDS, values.background)
      save()
    elseif choice == 4 then
      values.header = not values.header
      save()
    elseif choice == 5 then
      wallpapers()
    elseif choice == 6 then
      values.accent = cycle(config.ACCENTS, values.accent)
      save()
    elseif choice == 7 then
      -- Repaint now with this account's saved settings: clears anything left
      -- behind by a crashed app without signing out.
      save()
      if ctx.redrawDesktop then
        ctx.redrawDesktop()
      else
        ui.clear(colors.black)
      end
      return
    end
  end
end

return M
