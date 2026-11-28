-- slate/lib/raidpath.lua : the RAID paths people type.
--
-- Anything that asks for a file location should accept the RAID the same way
-- the Files app shows it: /raid/users/bob/notes.md. The pool itself stores
-- that file as users/bob/notes.md, so this turns one into the other.
--
--   local raidpath = dofile(ctx.root .. "/lib/raidpath.lua")
--   local poolPath = raidpath.pool("/raid/users/bob/notes.md")
return {
  -- "/raid/users/bob/notes.md", "raid/users/bob/notes.md" and
  -- "/users/bob/notes.md" all mean users/bob/notes.md. nil when the text has
  -- no file name in it.
  pool = function(text)
    local clean = tostring(text or ""):gsub("\\", "/"):gsub("^%s+", ""):gsub("%s+$", "")
    clean = clean:gsub("^/+", "")
    if clean == "raid" then return nil end
    clean = clean:gsub("^raid/+", "")
    local parts = {}
    for piece in clean:gmatch("[^/]+") do
      if piece == ".." then
        table.remove(parts)
      elseif piece ~= "." then
        parts[#parts + 1] = piece
      end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "/")
  end,

  -- The path to show back to a person, e.g. "/raid/users/bob/notes.md".
  show = function(poolPath)
    return "/raid/" .. tostring(poolPath or "")
  end,
}
