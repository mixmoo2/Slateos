-- slate/lib/luacomplete.lua : Lua and ComputerCraft words for the editor's Tab
-- completion.
--
--   local luacomplete = dofile(root .. "/lib/luacomplete.lua")
--   local choices = luacomplete.candidates("get", lines, "get")
--   local shared = luacomplete.commonPrefix(choices)
--
-- Candidates are the Lua 5.1 words, the ComputerCraft and Slate names that
-- programs use most, and identifiers already in the file. The editor decides
-- when to complete; this module only supplies and filters the words.

local M = {}

local WORDS = {
  -- Lua keywords
  "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
  "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return", "then",
  "true", "until", "while",

  -- Lua 5.1 globals
  "_G", "_VERSION", "assert", "collectgarbage", "dofile", "error", "getfenv",
  "getmetatable", "ipairs", "load", "loadfile", "loadstring", "module", "next",
  "pairs", "pcall", "print", "rawequal", "rawget", "rawset", "require",
  "select", "setfenv", "setmetatable", "tonumber", "tostring", "type", "unpack",
  "xpcall",

  -- libraries
  "coroutine", "debug", "io", "math", "os", "package", "string", "table",

  -- coroutine, string, table, math, io, os, debug and package methods
  "create", "resume", "running", "status", "wrap", "yield",
  "byte", "char", "dump", "find", "format", "gmatch", "gsub", "len", "lower",
  "match", "rep", "reverse", "sub", "upper",
  "concat", "insert", "maxn", "remove", "sort",
  "abs", "acos", "asin", "atan", "atan2", "ceil", "cos", "cosh", "deg", "exp",
  "floor", "fmod", "frexp", "huge", "ldexp", "log", "log10", "max", "min",
  "modf", "pi", "pow", "rad", "random", "randomseed", "sin", "sinh", "sqrt",
  "tan", "tanh",
  "close", "flush", "input", "lines", "open", "output", "popen", "read",
  "seek", "setvbuf", "tmpfile", "write",
  "clock", "date", "difftime", "execute", "exit", "getenv", "rename",
  "setlocale", "time", "tmpname",
  "gethook", "getinfo", "getlocal", "getregistry", "getupvalue", "sethook",
  "setlocal", "setupvalue", "traceback",
  "cpath", "loaded", "loaders", "loadlib", "path", "preload", "seeall",

  -- ComputerCraft libraries
  "peripheral", "fs", "term", "colors", "keys", "textutils", "shell",
  "multishell", "rednet", "redstone", "gps", "vector", "paintutils", "turtle",
  "commands", "disk", "settings", "parallel", "http", "chat",

  -- ComputerCraft methods
  "wrap", "getType", "getName", "getMethods", "call", "isPresent",
  "list", "exists", "isDir", "getSize", "makeDir", "delete", "move", "copy",
  "combine", "getFreeSpace", "getDrive", "getCapacity", "isReadOnly",
  "clear", "clearLine", "setCursorPos", "getCursorPos", "setTextColor",
  "setBackgroundColor", "setTextColour", "setBackgroundColour", "getTextColor",
  "getBackgroundColor", "blink", "scroll", "isColor", "isColour", "native",
  "palette", "setPalette",
  "serialise", "unserialise", "serialiseJSON", "unserialiseJSON", "urlEncode",
  "tabulate", "pretty", "pagedPrint",
  "run", "dir", "setDir", "resolve", "resolveProgram", "launch",
  "getCurrent", "getCount", "setFocus", "getFocus", "getTitle",
  "broadcast", "receive", "lookup", "protocols",
  "getSides", "getInput", "getOutput", "setOutput", "getAnalogInput",
  "getAnalogOutput", "setAnalogOutput", "getBundledInput", "getBundledOutput",
  "setBundledOutput", "testBundledInput",
  "locate", "host",
  "add", "div", "dot", "cross", "normalize", "length", "round",
  "drawPixel", "drawLine", "drawBox", "drawFilledBox", "drawFrame",
  "forward", "back", "turnLeft", "turnRight", "dig", "digUp", "digDown",
  "place", "placeUp", "placeDown", "drop", "dropUp", "dropDown", "select",
  "getSelectedSlot", "getItemCount", "getItemSpace", "getItemDetail", "equip",
  "inspect", "detect", "compare", "suck", "suckUp", "suckDown", "refuel",
  "getFuelLevel", "craft", "attack",
  "newPage", "endPage", "setPageTitle", "getInkLevel", "getPaperLevel",
  "isDiskPresent", "getDiskLabel", "setDiskLabel", "hasData", "getMountPath",
  "pushItems", "pullItems",

  -- Slate names
  "slate", "slateos", "ctx", "ui", "gui", "app", "apps", "lib", "util", "vfs",
  "pool", "raid", "accounts", "config", "userconfig", "applist", "desktop",
  "menu", "window", "frame", "button", "label", "field", "checkbox", "slider",
  "tabs", "monitor", "wallpaper", "paintanim", "animator", "editor", "files",
  "paint", "printer", "mail", "board", "web", "webviewer", "calc", "camera",
  "music", "jukebox", "settings", "disks", "terminal", "startup", "installer",
  "backup", "canvas", "brush", "queue", "poster", "booklet",
  "serialize", "deserialize", "parse", "encode", "decode", "render", "draw",
  "update", "refresh", "redraw", "resize", "click", "keypress", "callback",
  "handler", "listener", "dispatch", "emit", "trigger", "init", "setup",
  "teardown", "args", "params", "opts", "defaults", "background",
  "foreground", "cursor", "gutter", "viewport", "scrollbar", "status",
  "footer", "header", "toolbar", "dialog", "modal", "prompt", "confirm",
  "alert", "input", "output", "result", "error", "value", "index", "count",
  "total", "token", "hash", "salt", "session", "request", "response",
}

local function add(candidates, seen, word)
  if type(word) ~= "string" or #word < 2 then return end
  local key = word:lower()
  if seen[key] then return end
  seen[key] = true
  candidates[#candidates + 1] = word
end

function M.candidates(prefix, lines, current)
  prefix = tostring(prefix or "")
  if prefix == "" then return {} end

  local candidates, seen = {}, {}
  for _, word in ipairs(WORDS) do
    if word:sub(1, #prefix):lower() == prefix:lower() and word ~= current then
      add(candidates, seen, word)
    end
  end

  -- Words that already appear in this file, so user names complete too.
  for _, line in ipairs(lines or {}) do
    for word in tostring(line or ""):gmatch("[%a_][%w_]*") do
      if #word > #prefix and word:sub(1, #prefix):lower() == prefix:lower()
        and word ~= current then
        add(candidates, seen, word)
      end
    end
  end

  if #candidates > 40 then
    local trimmed = {}
    for index = 1, 40 do trimmed[index] = candidates[index] end
    return trimmed
  end
  return candidates
end

function M.commonPrefix(candidates)
  if not candidates or #candidates == 0 then return "" end
  local common = candidates[1]
  for index = 2, #candidates do
    local word = candidates[index]
    local length = math.min(#common, #word)
    local keep = 0
    for column = 1, length do
      if common:sub(column, column):lower() ~= word:sub(column, column):lower() then
        break
      end
      keep = column
    end
    common = common:sub(1, keep)
    if common == "" then break end
  end
  return common
end

return M
