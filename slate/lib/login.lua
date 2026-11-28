-- slate/lib/login.lua : the Slate OS sign in screen.
--
--   local account = login.run(ctx)   -- nil means shut down or leave
local login = {}

function login.setup(ctx)
  local ui, accounts = ctx.ui, ctx.accounts

  while true do
    ui.header("Slate OS  -  first run", "create the administrator account")
    local width = term.getSize()
    local info = ui.wrap("This account can create and remove other accounts. Leave the password empty for an account with no password.",
      math.max(10, width - 1))
    for index = 1, math.min(#info, 5) do
      ui.text(1, 2 + index, info[index], colors.lightGray, colors.black)
    end

    -- Start empty: the prompt appends, so a prefilled "admin" turned a typed
    -- name into "adminSteve" unless the player deleted it first.
    local name = ui.prompt("username:  (admin)", "")
    if not name then return nil end
    local password = ui.password("password: ")
    if password == nil then return nil end
    local okPassword = true
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return nil end
      if again ~= password then
        okPassword = false
        ui.message({ "The passwords did not match.", "", "Press enter to try again." }, "first run")
      end
    end

    if okPassword then
      local record, err = accounts.create(ctx.disk, name, password, true)
      if record then
        ui.message({ "Administrator '" .. record.name .. "' created.", "", "Press enter to sign in." }, "first run")
        return record
      end
      ui.message({ "Could not create the account:", tostring(err), "", "Press enter to try again." }, "first run")
    end
  end
end

function login.run(ctx)
  local ui, accounts = ctx.ui, ctx.accounts
  if not ctx.disk then return nil end

  local users = accounts.list(ctx.disk)
  if #users == 0 then return login.setup(ctx) end

  while true do
    local labels = {}
    for _, user in ipairs(users) do
      labels[#labels + 1] = string.format("%-16s %s", user.name, user.admin and "administrator" or "user")
    end
    labels[#labels + 1] = "Shut down"

    local choice = ui.menu("Slate OS  -  sign in", labels, "enter to sign in")
    if not choice then return nil end
    if choice == #labels then
      os.shutdown()
      return nil
    end

    local user = users[choice]
    local record, err
    if not user.hash or user.hash == "" then
      record, err = accounts.verify(ctx.disk, user.key, "")
    else
      local password = ui.password("password for " .. user.name .. ": ")
      if password ~= nil then
        record, err = accounts.verify(ctx.disk, user.key, password)
      end
    end

    if record then return record end
    if err then ui.message({ "Sign in failed: " .. tostring(err) }, "Slate OS") end
    users = accounts.list(ctx.disk)
  end
end

return login
