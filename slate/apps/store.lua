-- slate/apps/store.lua : download and remove user apps.
--
-- The catalogue is hosted separately in the Slate OS repository under
-- store/index.lua. Downloaded apps land in /raid/users/<you>/apps and the
-- normal app list picks them up.
local M = {
  name = "Store",
  description = "download and remove apps",
  guiWidth = 48,
  guiHeight = 17,
}

function M.run(ctx)
  local ui = ctx.ui
  local root = ctx.root or "/slate"
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)
  local appstore = dofile(root .. "/lib/appstore.lua")
  local configPath = root .. "/data/store.txt"

  if not ctx.account then
    ui.message({ "Sign in to use the App Store." })
    return
  end

  local url
  local catalog
  local loadErr
  local function loadCatalog()
    local nextCatalog, nextUrl, err = appstore.load(vfs, configPath)
    if nextCatalog then
      catalog, url, loadErr = nextCatalog, nextUrl, nil
      return true
    end
    loadErr = err
    return false
  end

  if not loadCatalog() then
    ui.message({
      "The App Store could not load its catalogue.",
      "",
      tostring(loadErr or ""),
      "",
      "Set the address in " .. configPath .. ".",
    }, "App Store")
    return
  end

  while true do
    local installed = appstore.installed(ctx, vfs)
    local items = {}
    for _, app in ipairs(catalog.apps) do
      local state = installed[app.id] and " [installed]" or ""
      items[#items + 1] = string.format("%s%s  v%s", app.name, state,
        tostring(app.version or "1"))
    end
    items[#items + 1] = "Update installed apps"
    items[#items + 1] = "Refresh catalogue"

    local choice = ui.menu("App Store", items,
      "enter opens   q closes   " .. tostring(#catalog.apps) .. " app(s)")
    if not choice then return end

    if choice == #items - 1 then
      local updated, failed = 0, 0
      for _, app in ipairs(catalog.apps) do
        if installed[app.id] then
          local ok = appstore.install(ctx, app, url, vfs)
          if ok then updated = updated + 1 else failed = failed + 1 end
        end
      end
      ui.message({
        string.format("%d app(s) updated.", updated),
        failed > 0 and (tostring(failed) .. " could not be updated.") or "All installed apps are current.",
      }, "App Store")
    elseif choice == #items then
      if not loadCatalog() then
        ui.message({
          "The catalogue could not be refreshed.",
          "",
          tostring(loadErr or ""),
        }, "App Store")
      end
    else
      local app = catalog.apps[choice]
      local isInstalled = installed[app.id] == true
      local actions
      if isInstalled then
        actions = { "Update", "Uninstall", "Details", "Back" }
      else
        actions = { "Install", "Details", "Back" }
      end
      local action = ui.menu(app.name, actions, "enter chooses   q back")
      if action == 1 then
        local ok, err = appstore.install(ctx, app, url, vfs)
        if ok then
          ui.message({
            app.name .. (isInstalled and " was updated." or " is installed."),
            "",
            "It is in the app menu.",
          }, "App Store")
        else
          ui.message({ "Could not " .. (isInstalled and "update " or "install ")
            .. app.name .. ".", "", tostring(err or "") }, "App Store")
        end
      elseif action == 2 then
        if isInstalled then
          local ok, err = appstore.uninstall(ctx, app.id, vfs)
          if ok then
            ui.message({ app.name .. " was removed.", "", "It is gone from the app menu." },
              "App Store")
          else
            ui.message({ "Could not remove " .. app.name .. ".", "", tostring(err or "") },
              "App Store")
          end
        else
          ui.message({
            app.name,
            "version " .. tostring(app.version or "1"),
            "",
            tostring(app.description or "No description."),
            "",
            "file: " .. tostring(app.file),
            "installed: no",
          }, "App Store")
        end
      elseif action == 3 and isInstalled then
        ui.message({
          app.name,
          "version " .. tostring(app.version or "1"),
          "",
          tostring(app.description or "No description."),
          "",
          "file: " .. tostring(app.file),
          "installed: yes",
        }, "App Store")
      end
    end
  end
end

return M
