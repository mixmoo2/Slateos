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
    items[#items + 1] = "Refresh catalogue"

    local choice = ui.menu("App Store", items,
      "enter opens   q closes   " .. tostring(#catalog.apps) .. " app(s)")
    if not choice then return end

    if choice == #items then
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
      local actions = {
        isInstalled and "Uninstall" or "Install",
        "Details",
        "Back",
      }
      local action = ui.menu(app.name, actions, "enter chooses   q back")
      if action == 1 then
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
          local ok, err = appstore.install(ctx, app, url, vfs)
          if ok then
            ui.message({ app.name .. " is installed.", "", "It is now in the app menu." },
              "App Store")
          else
            ui.message({ "Could not install " .. app.name .. ".", "", tostring(err or "") },
              "App Store")
          end
        end
      elseif action == 2 then
        ui.message({
          app.name,
          "version " .. tostring(app.version or "1"),
          "",
          tostring(app.description or "No description."),
          "",
          "file: " .. tostring(app.file),
          "installed: " .. (isInstalled and "yes" or "no"),
        }, "App Store")
      end
    end
  end
end

return M
