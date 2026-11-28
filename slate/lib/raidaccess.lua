-- slate/lib/raidaccess.lua : who may see or touch a file in the RAID pool.
--
-- Paths are pool-relative, e.g. "users/alice/notes.txt". Account records
-- (users/<key>.user) are never browser files: the Accounts app owns them.
-- A normal user stays inside users/<key>/; administrators and the shared
-- folder are open to everybody.
--
--   local raidaccess = dofile(root .. "/lib/raidaccess.lua")
--   if raidaccess.allowed(ctx.account, entry.path) then ... end
local M = {}

function M.isAccountFile(name)
  return tostring(name):match("^users/[%w_%-]+%.user$") ~= nil
end

function M.allowed(account, name)
  name = tostring(name or "")
  if M.isAccountFile(name) then return false end
  if not account or account.admin then return true end
  if name == "users" then return true end
  if name:sub(1, 6) ~= "users/" then return true end
  local home = "users/" .. tostring(account.key or "")
  if name == home or name:sub(1, #home + 1) == home .. "/" then return true end
  return false
end

-- Why a path was refused, for a message the user can read.
function M.reason(account, name)
  if M.isAccountFile(name) then
    return "account files are managed by the Accounts app"
  end
  return "you can only use your own folder in the RAID"
end

return M
