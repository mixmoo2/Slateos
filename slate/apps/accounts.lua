-- slate/apps/accounts.lua : create and manage Slate OS accounts (admin only).
local M = { name = "Accounts", description = "add and manage user accounts" }

function M.run(ctx)
  local ui, accounts = ctx.ui, ctx.accounts
  if not ctx.account or not ctx.account.admin then
    ui.message({ "Only an administrator can manage accounts." })
    return
  end

  local function newAccount()
    ui.header("New account", nil)
    local name = ui.prompt("username: ")
    if not name then return end
    local password = ui.password("password: ")
    if password == nil then return end
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return end
      if again ~= password then
        ui.message({ "The passwords did not match.", "", "Press enter to try again." })
        return
      end
    end
    local record, err = accounts.create(ctx.disk, name, password, false)
    if record then
      ui.message({ "Account '" .. record.name .. "' created." })
    else
      ui.message({ "Could not create the account:", tostring(err) })
    end
  end

  local function resetPassword(user)
    local password = ui.password("new password for " .. user.name .. ": ")
    if password == nil then return end
    if password ~= "" then
      local again = ui.password("repeat:   ")
      if again == nil then return end
      if again ~= password then
        ui.message({ "The passwords did not match." })
        return
      end
    end
    local ok, err = accounts.setPassword(ctx.disk, user.key, password)
    if ok then
      ui.message({ "Password updated.", "", password == "" and "This account now has no password." or "" })
    else
      ui.message({ "Could not update the password:", tostring(err) })
    end
  end

  local function toggleAdmin(user)
    local ok, err = accounts.setAdmin(ctx.disk, user.key, not user.admin)
    if ok then
      ui.message({ user.name .. (user.admin and " is no longer an administrator." or " is now an administrator.") })
    else
      ui.message({ "Could not change the account:", tostring(err) })
    end
  end

  local function removeAccount(user)
    if not ui.confirm("Remove " .. user.name .. "?") then return end
    local ok, err = accounts.remove(ctx.disk, user.key)
    if ok then
      ui.message({ "Account '" .. user.name .. "' removed." })
    else
      ui.message({ "Could not remove the account:", tostring(err) })
    end
  end

  while true do
    local users = accounts.list(ctx.disk)
    local labels = { "New account" }
    for _, user in ipairs(users) do
      labels[#labels + 1] = string.format("%-16s %s", user.name, user.admin and "administrator" or "user")
    end

    local choice = ui.menu("Accounts (" .. #users .. ")", labels, "enter to manage   q back")
    if not choice then return end
    if choice == 1 then
      newAccount()
    else
      local user = users[choice - 1]
      local action = ui.menu(user.name, { "Reset password", "Make administrator", "Remove account", "Back" })
      if action == 1 then
        resetPassword(user)
      elseif action == 2 then
        toggleAdmin(user)
      elseif action == 3 then
        removeAccount(user)
      end
    end
  end
end

return M
