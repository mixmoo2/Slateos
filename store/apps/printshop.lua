-- Print Shop : build the chest-fed printer, stock it, then print paintings
-- and posters in several colour passes.
--
-- The printer is a normal CC:Tweaked printer. Hoppers feed paper from the
-- Paper input chest into the printer's paper tray, and dye from the Dye input
-- chest into its ink slot. A hopper under the printer puts finished pages in
-- the Results chest. The app moves the required paper, dye and pages between
-- those chests for each pass, so the printer is never loaded by hand.
local M = {
  name = "Print Shop",
  description = "build a chest-fed printer and print colour posters",
  guiWidth = 62,
  guiHeight = 22,
}

local DYES = {
  ["white"] = { "minecraft:white_dye", "minecraft:bone_meal" },
  ["orange"] = { "minecraft:orange_dye" },
  ["magenta"] = { "minecraft:magenta_dye" },
  ["light blue"] = { "minecraft:light_blue_dye" },
  ["yellow"] = { "minecraft:yellow_dye" },
  ["lime"] = { "minecraft:lime_dye" },
  ["pink"] = { "minecraft:pink_dye" },
  ["gray"] = { "minecraft:gray_dye" },
  ["light gray"] = { "minecraft:light_gray_dye" },
  ["cyan"] = { "minecraft:cyan_dye" },
  ["purple"] = { "minecraft:purple_dye" },
  ["blue"] = { "minecraft:lapis_lazuli", "minecraft:blue_dye" },
  ["brown"] = { "minecraft:cocoa_beans", "minecraft:brown_dye" },
  ["green"] = { "minecraft:cactus_green", "minecraft:green_dye" },
  ["red"] = { "minecraft:red_dye" },
  ["black"] = { "minecraft:ink_sac", "minecraft:black_dye" },
}

local DYE_ITEMS = {}
for _, aliases in pairs(DYES) do
  for _, itemName in ipairs(aliases) do DYE_ITEMS[itemName] = true end
end

local paletteFallback = {
  { name = "white" }, { name = "orange" }, { name = "magenta" },
  { name = "light blue" }, { name = "yellow" }, { name = "lime" },
  { name = "pink" }, { name = "gray" }, { name = "light gray" },
  { name = "cyan" }, { name = "purple" }, { name = "blue" },
  { name = "brown" }, { name = "green" }, { name = "red" }, { name = "black" },
}
local paletteCache = nil

local function paintPalette()
  return paletteCache or paletteFallback
end

local function isDyeItem(itemName)
  itemName = tostring(itemName or "")
  return DYE_ITEMS[itemName] or itemName:match("_dye$") ~= nil
end

local function isPrintedItem(itemName)
  itemName = tostring(itemName or "")
  return itemName == "computercraft:printed_page"
    or itemName == "computercraft:printed_pages"
end

local function dyeAliases(colour)
  return DYES[colour] or {}
end

local function cleanName(value)
  return tostring(value or ""):gsub("^minecraft:", ""):gsub("_", " ")
end

local function typeList(name)
  local ok, kinds = pcall(peripheral.getType, name)
  if not ok or not kinds then return {} end
  if type(kinds) == "string" then return { kinds } end
  if type(kinds) ~= "table" then return {} end
  return kinds
end

local function inventory(name)
  local ok, wrapped = pcall(peripheral.wrap, name)
  if not ok or not wrapped then return nil end
  if type(wrapped.list) ~= "function" or type(wrapped.size) ~= "function" then return nil end
  return wrapped
end

local function isInventoryPeripheral(name)
  if not inventory(name) then return false end
  for _, kind in ipairs(typeList(name)) do
    kind = tostring(kind)
    if kind == "inventory" or kind == "minecraft:chest" or kind == "minecraft:barrel"
      or kind == "minecraft:shulker_box" or kind:match("chest") then
      return true
    end
  end

  -- A wired network can expose an inventory with a modded type name. The
  -- method set is the real test, and it is what this app needs anyway.
  local wrapped = inventory(name)
  return wrapped and type(wrapped.pushItems) == "function"
end

local function chestNames()
  local names = {}
  for _, name in ipairs(peripheral.getNames() or {}) do
    if isInventoryPeripheral(name) then names[#names + 1] = name end
  end
  table.sort(names)
  return names
end

local function scan(name)
  local wrapped = inventory(name)
  local info = {
    name = name, inv = wrapped, paper = 0, dye = 0, printed = 0,
    slots = 0, used = 0, dyeColours = {}, unknownDye = 0,
  }
  if not wrapped then return info end

  local okSize, size = pcall(function() return wrapped.size() end)
  info.slots = okSize and tonumber(size) or 0

  local ok, list = pcall(function() return wrapped.list() end)
  if not ok or type(list) ~= "table" then
    info.error = tostring(list or "the chest could not be read")
    return info
  end

  for _, item in pairs(list) do
    if type(item) == "table" then
      local itemName = tostring(item.name or "")
      local count = tonumber(item.count) or 0
      info.used = info.used + 1
      if itemName == "minecraft:paper" then
        info.paper = info.paper + count
      elseif isDyeItem(itemName) then
        info.dye = info.dye + count
        local matched = false
        for _, entry in ipairs(paintPalette()) do
          for _, alias in ipairs(dyeAliases(entry.name)) do
            if alias == itemName then
              info.dyeColours[entry.name] = (info.dyeColours[entry.name] or 0) + count
              matched = true
              break
            end
          end
          if matched then break end
        end
        if not matched then info.unknownDye = info.unknownDye + count end
      elseif isPrintedItem(itemName) then
        info.printed = info.printed + count
      end
    end
  end
  return info
end

local function stockOf(names)
  local out = {
    paper = 0, dye = 0, printed = 0, dyeColours = {}, unknownDye = 0,
    slots = 0, used = 0, errors = {},
  }
  local seen = {}
  for _, name in ipairs(names or {}) do
    if name and not seen[name] then
      seen[name] = true
      local info = scan(name)
      out.paper = out.paper + info.paper
      out.dye = out.dye + info.dye
      out.printed = out.printed + info.printed
      out.slots = out.slots + info.slots
      out.used = out.used + info.used
      out.unknownDye = out.unknownDye + info.unknownDye
      for colour, count in pairs(info.dyeColours) do
        out.dyeColours[colour] = (out.dyeColours[colour] or 0) + count
      end
      if info.error then out.errors[#out.errors + 1] = info.name .. ": " .. info.error end
    end
  end
  return out
end

local function addUnique(list, seen, name)
  if name and not seen[name] then
    seen[name] = true
    list[#list + 1] = name
  end
end

local function roleNames(roles, key)
  if not roles then return {} end
  if key == "supply" then
    local out, seen = {}, {}
    for _, name in ipairs(roles.supply or {}) do addUnique(out, seen, name) end
    return out
  end
  return roles[key] and { roles[key] } or {}
end

local function allChestNames(roles)
  local out, seen = {}, {}
  for _, key in ipairs({ "supply", "paper", "dye", "output" }) do
    for _, name in ipairs(roleNames(roles, key)) do addUnique(out, seen, name) end
  end
  return out
end

local function itemList(name)
  local wrapped = inventory(name)
  if not wrapped then return nil, nil end
  local ok, list = pcall(function() return wrapped.list() end)
  if not ok or type(list) ~= "table" then return nil, wrapped end
  return list, wrapped
end

local function findSlot(name, predicate)
  local list = itemList(name)
  if not list then return nil end
  local slots = {}
  for slot, item in pairs(list) do
    if type(item) == "table" and predicate(item) then slots[#slots + 1] = slot end
  end
  table.sort(slots)
  return slots[1]
end

local function countItem(name, predicate)
  local list = itemList(name)
  if not list then return 0 end
  local count = 0
  for _, item in pairs(list) do
    if type(item) == "table" and predicate(item) then
      count = count + (tonumber(item.count) or 0)
    end
  end
  return count
end

local function moveOne(fromName, toName, slot)
  if not fromName or not toName or fromName == toName or not slot then return 0 end
  local source = inventory(fromName)
  if not source or type(source.pushItems) ~= "function" then return 0 end
  local ok, moved = pcall(function() return source.pushItems(toName, slot, 1) end)
  if not ok then return 0, tostring(moved) end
  return tonumber(moved) or 0
end

local function moveOneFromStock(roles, target, predicate)
  for _, sourceName in ipairs(roleNames(roles, "supply")) do
    local slot = findSlot(sourceName, predicate)
    if slot then
      local moved, why = moveOne(sourceName, target, slot)
      if moved > 0 then return moved, sourceName end
      return 0, why or ("could not move an item out of " .. sourceName)
    end
  end
  return 0
end

local function isPaper(item)
  return tostring(item.name or "") == "minecraft:paper"
end

local function isPrinted(item)
  return isPrintedItem(item.name)
end

local function isDyeColour(colour)
  return function(item)
    local itemName = tostring(item.name or "")
    for _, alias in ipairs(dyeAliases(colour)) do
      if alias == itemName then return true end
    end
    return false
  end
end

local function printedSlots(name)
  local out, list = {}, itemList(name)
  for slot, item in pairs(list or {}) do
    if type(item) == "table" and isPrinted(item) then out[slot] = true end
  end
  return out
end

local function newPrintedSlot(name, before)
  local list = itemList(name)
  if not list then return nil end
  local slots = {}
  for slot, item in pairs(list) do
    if type(item) == "table" and isPrinted(item) and not (before and before[slot]) then
      slots[#slots + 1] = slot
    end
  end
  table.sort(slots)
  if slots[1] then return slots[1] end
end

local function printerName()
  local names = {}
  for _, name in ipairs(peripheral.getNames() or {}) do
    for _, kind in ipairs(typeList(name)) do
      if tostring(kind) == "printer" then names[#names + 1] = name; break end
    end
  end
  table.sort(names)
  return names[1]
end

local function printerHandle()
  local name = printerName()
  if not name then return nil, "No printer attached. Build the printer first." end
  local ok, printer = pcall(peripheral.wrap, name)
  if not ok or not printer then return nil, "The printer could not be reached." end
  return printer, name
end

local function level(printer, method)
  if not printer or type(printer[method]) ~= "function" then return "?" end
  local ok, value = pcall(printer[method])
  if ok and type(value) == "number" then return value end
  return "?"
end

local function dyeLabel(colour)
  return tostring(colour or "")
end

local function dyeCount(stock, colour)
  return (stock.dyeColours or {})[colour] or 0
end

local function colourStockText(stock)
  local out = {}
  for _, entry in ipairs(paintPalette()) do
    local count = dyeCount(stock, entry.name)
    if count > 0 then out[#out + 1] = entry.name .. " " .. count end
  end
  if stock.unknownDye and stock.unknownDye > 0 then
    out[#out + 1] = "other dye " .. stock.unknownDye
  end
  if #out == 0 then return "no dye counted" end
  return table.concat(out, ", ")
end

local function paintingPath(name)
  return tostring(name or ""):lower():match("%.paint$") ~= nil
end

-- Paintings the shop can reach: every .paint in the pool, plus a painting
-- saved directly on the computer. The pool already contains the account's
-- paintings folder, so those show up with their /raid path.
function M.paintings(ctx)
  local out, seen = {}, {}
  local function add(path, label)
    if not path or seen[path] then return end
    seen[path] = true
    out[#out + 1] = { path = path, label = label or path }
  end

  local okPool, instance = pcall(function()
    return select(1, ctx.pool.open(ctx.config and ctx.config.poolName))
  end)
  if okPool and instance then
    for _, entry in ipairs(instance:list()) do
      if paintingPath(entry.path) then
        add("/raid/" .. entry.path, entry.path)
      end
    end
  end

  local names = fs.list("/") or {}
  table.sort(names)
  for _, name in ipairs(names) do
    if paintingPath(name) and not fs.isDir("/" .. name) then
      add("/" .. name, name .. "   (computer)")
    end
  end

  table.sort(out, function(a, b) return a.label < b.label end)
  return out
end

local function readPainting(vfs, paint, item)
  local handle, err = vfs.open(item.path, "r")
  if not handle then return nil, "Could not read " .. item.path .. ": " .. tostring(err or "") end
  local body = handle.readAll()
  handle.close()
  local canvas, parseErr = paint.parse(body)
  if not canvas then return nil, "Not a Slate painting: " .. tostring(parseErr or "") end
  return canvas
end

local function choosePainting(ctx, vfs, paint, ui)
  local paintings = M.paintings(ctx)
  if #paintings == 0 then
    ui.message({ "No paintings found.", "",
      "Draw one in Paint and save it as a .paint file." })
    return nil
  end

  local labels = {}
  for _, item in ipairs(paintings) do labels[#labels + 1] = item.label end
  labels[#labels + 1] = "Type a painting path..."
  local pick = ui.menu("Which painting?", labels)
  if not pick then return nil end
  if pick == #labels then
    local path = ui.prompt("painting path (/raid/users/you/paintings/name.paint): ")
    if not path or path == "" then return nil end
    return { path = path, label = path }
  end
  return paintings[pick]
end

local function configPath(ctx)
  local key = ctx.account and tostring(ctx.account.key or "") or ""
  if key ~= "" and key ~= "guest" then
    return "/raid/users/" .. key .. "/printshop.cfg"
  end
  return "/printshop.cfg"
end

local function saveRoles(ctx, vfs, roles)
  local path = configPath(ctx)
  if path:sub(1, 5) == "/raid" then
    local folder = path:match("^(.*)/[^/]+$")
    if folder and not vfs.exists(folder) then pcall(vfs.makeDir, folder) end
  end
  local ok, err = pcall(function()
    local handle, openErr = vfs.open(path, "w")
    if not handle then error(openErr or "cannot write " .. path, 0) end
    handle.write(ctx.util.serialize(roles))
    handle.close()
  end)
  if not ok or vfs.lastWriteError then
    vfs.lastWriteError = nil
    return nil, tostring(err or "the chest setup could not be saved")
  end
  return true, path
end

local function loadRoles(ctx, vfs)
  local path = configPath(ctx)
  if not vfs.exists(path) then return nil end
  local ok, roles = pcall(function()
    local handle = vfs.open(path, "r")
    if not handle then return nil end
    local body = handle.readAll()
    handle.close()
    return ctx.util.unserialize(body)
  end)
  if not ok or type(roles) ~= "table" then return nil end

  if type(roles.supply) == "string" then roles.supply = { roles.supply } end
  if type(roles.supply) ~= "table" or #roles.supply == 0 then return nil end
  for _, name in ipairs(roles.supply) do
    if not isInventoryPeripheral(name) then return nil end
  end
  for _, key in ipairs({ "paper", "dye" }) do
    if type(roles[key]) ~= "string" or not isInventoryPeripheral(roles[key]) then
      return nil
    end
  end
  if roles.output and (type(roles.output) ~= "string" or not isInventoryPeripheral(roles.output)) then
    roles.output = nil
  end
  return roles
end

local function describeChest(name)
  local info = scan(name)
  return string.format("%s   %d slots   paper %d   dye %d",
    name, info.slots, info.paper, info.dye)
end

local function buildGuide(ui)
  ui.report("Build the chest-fed printer", {
    { text = "The chests hold the stock; hoppers feed the printer and return its pages.", tone = "header" },
    { text = "" },
    { text = "        [ stock ][ stock ]   <- double chest with paper + dye", tone = "good" },
    { text = "              |" },
    { text = "        [ paper in ] [ printer ] [ dye in ]" },
    { text = "                         |" },
    { text = "                   [ results ]" },
    { text = "                         |" },
    { text = "                 [ computer + wired modem ]" },
    { text = "" },
    { text = "1. Put the printer beside the computer, or attach a wired modem to both and cable them together.", tone = "plain" },
    { text = "2. Put a wired modem on every chest and on the printer, then cable them to the computer.", tone = "plain" },
    { text = "3. Put a hopper under Paper input pointing into the printer's paper tray (top side).", tone = "plain" },
    { text = "4. Put a hopper under Dye input pointing into the printer's ink slot (back or side).", tone = "plain" },
    { text = "5. Put a hopper under the printer's output tray pointing into Results. It must only take printed pages; filter it if it can reach the paper or ink slots.", tone = "plain" },
    { text = "6. Stock is the double chest: plain paper and every dye you own, plus spares. Results keeps finished sheets.", tone = "plain" },
    { text = "" },
    { text = "The app pulls one paper and one dye from Stock for a pass, then moves the printed sheet from Results back to Paper input for the next colour. The final sheet stays in Results. Keep the input chests small; do not preload every colour into Dye input.", tone = "good" },
    { text = "" },
    { text = "Run Setup chests after the build. It scans the wired inventories and saves which chest is which.", tone = "muted" },
  }, "Print Shop build guide")
end

local function setup(ctx, vfs, inventories, ui)
  buildGuide(ui)
  if #inventories == 0 then
    ui.message({ "No chest inventories found.", "",
      "Put a wired modem on each chest and connect them to this computer.",
      "Then choose Set up chests again." })
    return nil
  end

  local used = {}
  local function available()
    local out = {}
    for _, name in ipairs(inventories) do
      if not used[name] then out[#out + 1] = name end
    end
    return out
  end

  local function chooseOne(title, hint, optional)
    local names = available()
    if #names == 0 then
      if not optional then
        ui.message({ "No unused chest left for " .. title .. ".", "",
          "Add another chest to the wired network, or use a double chest." })
      end
      return nil
    end
    local labels = {}
    for _, name in ipairs(names) do labels[#labels + 1] = describeChest(name) end
    labels[#labels + 1] = optional and "Skip" or "Back"
    local pick = ui.menu(title, labels, hint or "choose a chest")
    if not pick or pick == #labels then return nil end
    local name = names[pick]
    used[name] = true
    return name
  end

  local function chooseSupply()
    local names = available()
    if #names == 0 then return nil end
    local labels = {}
    for _, name in ipairs(names) do labels[#labels + 1] = describeChest(name) end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Stock chest (double chest)", labels,
      "pick the chest with paper and dye stock")
    if not pick or pick == #labels then return nil end
    local name = names[pick]
    used[name] = true
    return name
  end

  local first = chooseSupply()
  if not first then return nil end
  local supply = { first }
  if ui.confirm("Does the double chest show a second chest peripheral?") then
    local second = chooseSupply()
    if second then supply[#supply + 1] = second end
  end

  local paper = chooseOne("Paper input chest", "hopper feeds the printer paper tray")
  if not paper then return nil end
  local dye = chooseOne("Dye input chest", "hopper feeds the printer ink slot")
  if not dye then return nil end
  local output = chooseOne("Results chest", "hopper from the printer output lands here")
  if not output then return nil end

  local roles = { supply = supply, paper = paper, dye = dye, output = output }
  ui.report("Chest setup", {
    { text = "Stock: " .. table.concat(supply, ", "), tone = "plain" },
    { text = "Paper input: " .. paper, tone = "plain" },
    { text = "Dye input: " .. dye, tone = "plain" },
    { text = "Results: " .. output, tone = "plain" },
    { text = "", tone = "plain" },
    { text = "The saved names must stay valid after a reboot.", tone = "muted" },
  }, "enter continues")
  if not ui.confirm("Save these chest roles?") then return nil end

  local ok, path = saveRoles(ctx, vfs, roles)
  if ok then
    ui.message({ "Chest setup saved.", "", path, "",
      "The app will remember these chests next time." })
  else
    ui.message({ "Chest setup could not be saved.", "", tostring(path or ""), "",
      "You can still use it until you close the app." })
  end
  return roles
end

local function stockLines(roles, printer, printerLabel)
  local supply = stockOf(roleNames(roles, "supply"))
  local paper = stockOf(roleNames(roles, "paper"))
  local dye = stockOf(roleNames(roles, "dye"))
  local output = stockOf(roleNames(roles, "output"))
  return {
    { text = "Printer " .. tostring(printerLabel or "none"), tone = "header" },
    { text = "  paper tray " .. tostring(level(printer, "getPaperLevel"))
      .. "   ink slot " .. tostring(level(printer, "getInkLevel")), tone = "plain" },
    { text = "" },
    { text = "Stock (double chest)", tone = "header" },
    { text = "  paper " .. supply.paper .. "   dye " .. supply.dye
      .. "   slots used " .. supply.used .. "/" .. supply.slots, tone = "plain" },
    { text = "Paper input", tone = "header" },
    { text = "  paper " .. paper.paper .. "   slots used " .. paper.used .. "/" .. paper.slots, tone = "plain" },
    { text = "Dye input", tone = "header" },
    { text = "  " .. colourStockText(dye), tone = "plain" },
    { text = "Results", tone = "header" },
    { text = "  printed pages " .. output.printed .. "   slots used " .. output.used .. "/" .. output.slots, tone = "plain" },
  }
end

local function refill(ctx, roles, kind, ui)
  local target = kind == "paper" and roles.paper or roles.dye
  if not target then
    ui.message({ "No " .. kind .. " input chest is set up." })
    return
  end

  local moved, why
  if kind == "paper" then
    moved, why = moveOneFromStock(roles, target, isPaper)
  else
    local labels, colours = {}, {}
    local stock = stockOf(roleNames(roles, "supply"))
    for _, entry in ipairs(paintPalette()) do
      local count = dyeCount(stock, entry.name)
      if count > 0 then
        colours[#colours + 1] = entry.name
        labels[#labels + 1] = entry.name .. "  " .. count
      end
    end
    if #labels == 0 then
      ui.message({ "No dye in Stock.", "", "Put dye in the Stock chest first." })
      return
    end
    labels[#labels + 1] = "Back"
    local pick = ui.menu("Which dye?", labels, "one item goes to Dye input")
    if not pick or pick == #labels then return end
    moved, why = moveOneFromStock(roles, target, isDyeColour(colours[pick]))
  end

  if moved and moved > 0 then
    ui.message({ string.format("Moved 1 %s item into the %s input chest.",
      kind, kind), "", "The hopper will feed the printer when it needs it." })
  else
    ui.message({ "Nothing moved.", "", tostring(why or
      "The Stock chest is empty, the input chest is full, or they are the same chest.") })
  end
end

local function stockMenu(ctx, roles, printer, printerLabel, ui)
  ui.report("Print Shop stock", stockLines(roles, printer, printerLabel),
    "up/down scroll   enter to continue")
  local choice = ui.menu("Stock actions", {
    "Move one paper from Stock to Paper input",
    "Move one dye from Stock to Dye input",
    "Show stock again",
    "Back",
  }, "the printer job does this automatically")
  if choice == 1 then refill(ctx, roles, "paper", ui)
  elseif choice == 2 then refill(ctx, roles, "dye", ui)
  elseif choice == 3 then stockMenu(ctx, roles, printer, printerLabel, ui)
  end
end

local function waitForStart(ui)
  while true do
    local event, a = os.pullEvent()
    if event == "terminate" then return nil end
    if event == "key" then return a end
    if event == "mouse_click" and a == 1 then return ui.keys.enter end
  end
end

local function printProgress(ui, item, page, passIndex, pass, totalSheets, sheetIndex,
    paperStock, dyeStock, status)
  ui.clear(colors.black)
  ui.header(string.format("Multi-pass   sheet %d/%d   pass %d/%d",
    sheetIndex, totalSheets, passIndex, #page.passes), item.label)
  ui.text(1, 3, "Ink colour: " .. dyeLabel(pass.name), colors.yellow, colors.black)
  ui.text(1, 4, "Paper input: " .. tostring(paperStock)
    .. "   Dye input: " .. tostring(dyeStock), colors.lightGray, colors.black)
  ui.text(1, 6, passIndex == 1
      and "Fresh sheet: taking paper from Stock."
      or "Returning the printed sheet from Results for the next colour.",
    colors.white, colors.black)
  ui.text(1, 8, "Taking " .. dyeLabel(pass.name) .. " dye from Stock.",
    colors.white, colors.black)
  ui.text(1, 10, tostring(status or "Feeding the printer through the input chests..."),
    colors.gray, colors.black)
  if page.total > 1 then
    ui.text(1, 12, string.format("Poster tile %d of %d (column %d, row %d).",
      page.number, page.total, page.column, page.row), colors.gray, colors.black)
  end
  local height = select(2, term.getSize())
  ui.text(1, math.max(14, height - 4),
    "The app moves items; the hoppers feed the paper tray and ink slot.",
    colors.gray, colors.black)
  ui.footer("working...")
end

local function inkEmpty(printer)
  local ink = level(printer, "getInkLevel")
  if ink == "?" then return true end
  return (tonumber(ink) or 0) == 0
end

local function waitForPrinter(printer)
  local paper = level(printer, "getPaperLevel")
  local ink = level(printer, "getInkLevel")
  if paper == "?" and ink == "?" then
    os.sleep(0.4)
    return true
  end
  for _ = 1, 50 do
    paper = level(printer, "getPaperLevel")
    ink = level(printer, "getInkLevel")
    local paperReady = paper == "?" or (tonumber(paper) or 0) > 0
    local inkReady = ink == "?" or (tonumber(ink) or 0) > 0
    if paperReady and inkReady then return true end
    os.sleep(0.1)
  end
  return nil, "The printer did not receive paper and dye. Check both input hoppers."
end

local function printerHasPaper(printer)
  local paper = level(printer, "getPaperLevel")
  if paper == "?" then return nil end
  return (tonumber(paper) or 0) > 0
end

local function returnWrongDye(roles, colour)
  local target = roleNames(roles, "supply")[1]
  if not target then return true end
  local list = itemList(roles.dye)
  local matches = isDyeColour(colour)
  for slot, item in pairs(list or {}) do
    if type(item) == "table" and isDyeItem(item.name) and not matches(item) then
      local moved = moveOne(roles.dye, target, slot)
      if moved == 0 then
        return nil, "Dye input contains " .. cleanName(item.name)
          .. " and it could not be returned to Stock."
      end
    end
  end
  return true
end

local function recoverRawOutput(roles)
  -- A fast output hopper can grab paper or dye while the input hopper is
  -- still feeding the printer. Put those raw supplies back where they belong
  -- instead of leaving them in Results.
  local output = itemList(roles.output)
  local moved = 0
  local stockName = roleNames(roles, "supply")[1]
  for slot, item in pairs(output or {}) do
    if type(item) == "table" then
      local target
      if isPaper(item) then
        target = roles.paper
      elseif isDyeItem(item.name) then
        target = stockName
      end
      if target and moveOne(roles.output, target, slot) > 0 then
        moved = moved + 1
      end
    end
  end
  return moved
end

local function preparePass(roles, printer, pass, passIndex)
  if not roles.output then
    return nil, "No Results chest is set up. Run Set up chests first."
  end

  recoverRawOutput(roles)

  -- The input hopper may already have taken the sheet from Paper input and
  -- put it in the printer, so either place proves the printer has paper.
  local paperInPrinter = printerHasPaper(printer)
  if passIndex > 1 then
    if countItem(roles.paper, isPrinted) == 0 and paperInPrinter ~= true then
      return nil, "The printed sheet did not return to Paper input. Check the Results hopper."
    end
  elseif countItem(roles.paper, isPaper) == 0 and paperInPrinter ~= true then
    local moved, why = moveOneFromStock(roles, roles.paper, isPaper)
    if moved == 0 then
      return nil, "No plain paper in Stock for a fresh sheet." .. (why and (" " .. why) or "")
    end
  end

  if not inkEmpty(printer) then
    return nil, "The printer still has ink in its slot. Pull it out so the next colour is clean."
  end

  local clean, cleanWhy = returnWrongDye(roles, pass.name)
  if not clean then return nil, cleanWhy end
  if countItem(roles.dye, isDyeColour(pass.name)) == 0 then
    local moved, why = moveOneFromStock(roles, roles.dye, isDyeColour(pass.name))
    if moved == 0 then
      return nil, "No " .. dyeLabel(pass.name) .. " dye in Stock." .. (why and (" " .. why) or "")
    end
  end

  return waitForPrinter(printer)
end

local function waitForOutput(roles, before)
  for _ = 1, 50 do
    local slot = newPrintedSlot(roles.output, before)
    if slot then return slot end
    os.sleep(0.1)
  end
  return nil, "The printed sheet did not reach Results. Check the output hopper."
end

local function printJob(ctx, paint, vfs, roles, ui, poster)
  local printer, printerLabel = printerHandle()
  if not printer then
    ui.message({ tostring(printerLabel or "No printer attached."), "",
      "Build the printer and connect it to this computer." })
    return
  end
  if not roles then
    ui.message({ "No chest setup yet.", "", "Choose Set up chests first." })
    return
  end
  if not roles.output then
    ui.message({ "No Results chest is set up.", "",
      "The printer needs a Results chest to return each pass.",
      "Run Set up chests and assign one." })
    return
  end

  local item = choosePainting(ctx, vfs, paint, ui)
  if not item then return end
  local canvas, err = readPainting(vfs, paint, item)
  if not canvas then
    ui.message({ tostring(err) })
    return
  end

  local style = ui.menu("Colour print", {
    "Solid colour blocks (recommended)",
    "Characters as drawn",
    "Back",
  }, "one pass per ink colour on each sheet")
  if not style or style == 3 then return end

  local pageWidth, pageHeight = paint.pageSize(printer)
  local pages = paint.colourPages(canvas, {
    solid = style == 1,
    pageWidth = pageWidth,
    pageHeight = pageHeight,
  })

  local totalPasses, sheets = 0, 0
  local missing = {}
  local neededColour = {}
  for _, page in ipairs(pages) do
    if #page.passes > 0 then
      sheets = sheets + 1
      totalPasses = totalPasses + #page.passes
      for _, pass in ipairs(page.passes) do
        neededColour[pass.name] = (neededColour[pass.name] or 0) + 1
      end
    end
  end
  if totalPasses == 0 then
    ui.message({ "This painting has nothing to print.", "",
      "Cells drawn as a space are left blank." })
    return
  end

  local allNames = {}
  local seenName = {}
  for _, key in ipairs({ "supply", "paper", "dye" }) do
    for _, name in ipairs(roleNames(roles, key)) do addUnique(allNames, seenName, name) end
  end
  local stock = stockOf(allNames)
  if stock.paper < sheets then
    missing[#missing + 1] = "paper " .. sheets .. " needed, " .. stock.paper .. " in stock"
  end
  for _, entry in ipairs(paintPalette()) do
    local needed = neededColour[entry.name] or 0
    if needed > 0 and dyeCount(stock, entry.name) < needed then
      missing[#missing + 1] = entry.name .. " dye " .. needed .. " needed, "
        .. dyeCount(stock, entry.name) .. " in stock"
    end
  end

  local lines = {
    { text = item.label, tone = "header" },
    { text = string.format("%d sheet(s), %d colour pass(es).", sheets, totalPasses), tone = "plain" },
    { text = poster and "Poster mode: each tile is one sheet." or "Painting mode.", tone = "muted" },
    { text = "" },
    { text = "Paper input: " .. stockOf(roleNames(roles, "paper")).paper
      .. "   Stock paper: " .. stockOf(roleNames(roles, "supply")).paper, tone = "plain" },
    { text = "Dye input: " .. colourStockText(stockOf(roleNames(roles, "dye"))), tone = "plain" },
    { text = "Results: " .. stockOf(roleNames(roles, "output")).printed .. " printed page(s)", tone = "plain" },
    { text = "Printer paper tray: " .. tostring(level(printer, "getPaperLevel"))
      .. "   ink slot: " .. tostring(level(printer, "getInkLevel")), tone = "plain" },
  }
  if #missing > 0 then
    lines[#lines + 1] = { text = "Missing from Stock: " .. table.concat(missing, ", "), tone = "bad" }
  end
  lines[#lines + 1] = { text = "", tone = "plain" }
  lines[#lines + 1] = { text = "The app pulls one paper and one dye from Stock for each pass.", tone = "good" }
  lines[#lines + 1] = { text = "After every colour it returns the page from Results to Paper input.", tone = "good" }
  ui.report("Ready to print", lines, "enter starts   q cancels")
  local start = ui.menu("Start the job?", { "Start", "Back" }, "the app feeds the printer for every pass")
  if start ~= 1 then return end

  local function stopJob(why)
    ui.clear(colors.black)
    ui.header("Print Shop   job stopped", item.label)
    ui.text(1, 3, tostring(why or "the job could not continue"), colors.red, colors.black)
    ui.text(1, 5, "Check the Stock, input and Results chests, then run it again.",
      colors.white, colors.black)
    ui.text(1, math.max(8, select(2, term.getSize()) - 3),
      "The app left the chests as they were at the failed pass.", colors.gray, colors.black)
    ui.footer("enter returns")
    waitForStart(ui)
  end

  local sheetIndex = 0
  for _, page in ipairs(pages) do
    if #page.passes > 0 then
      sheetIndex = sheetIndex + 1
      for passIndex, pass in ipairs(page.passes) do
                local paperStock = stockOf(roleNames(roles, "paper")).paper
        local dyeStock = stockOf(roleNames(roles, "dye")).dyeColours[pass.name] or 0
        local before = printedSlots(roles.output)
        printProgress(ui, item, page, passIndex, pass, sheets, sheetIndex,
          paperStock, dyeStock, "Taking the needed items from Stock...")
        local ready, why = preparePass(roles, printer, pass, passIndex)
        if not ready then stopJob(why); return end

        -- Print immediately. A hopper moves one item every four ticks
        -- (0.4 s), so scanning chests or redrawing the screen here gives an
        -- output hopper time to pull the just-loaded paper or dye first.
        local printed, printWhy = paint.printPass(printer, pass, {
          title = string.format("%s  tile %d/%d  %s",
            poster and (item.label .. "  poster") or item.label,
            page.number, page.total, pass.name),
        })
        if not printed or printed == 0 then
          stopJob(printWhy or "the printer did not print this pass")
          return
        end

        local slot, outputWhy = waitForOutput(roles, before)
        if not slot then stopJob(outputWhy); return end

        if passIndex < #page.passes then
          local moved, moveWhy = moveOne(roles.output, roles.paper, slot)
          if moved == 0 then
            stopJob("The printed sheet could not go back into Paper input."
              .. (moveWhy and (" " .. moveWhy) or ""))
            return
          end
        end
      end

      if sheetIndex < sheets then
        printProgress(ui, item, page, #page.passes, page.passes[#page.passes],
          sheets, sheetIndex, stockOf(roleNames(roles, "paper")).paper,
          stockOf(roleNames(roles, "dye")).dyeColours[page.passes[#page.passes].name] or 0,
          string.format("Sheet %d/%d finished in Results. Next sheet starts fresh.",
            sheetIndex, sheets))
        os.sleep(0.5)
      end
    end
  end

  ui.message({
    string.format("Colour job finished: %d sheet(s), %d pass(es).", sheets, totalPasses),
    "",
    "Finished sheets are in Results.",
    "The app took paper and dye from Stock and moved each page between passes.",
  })
end

function M.run(ctx)
  local ui = ctx.ui
  local root = ctx.root or "/slate"
  local paint = dofile(root .. "/lib/paint.lua")
  local vfs = dofile(root .. "/lib/vfs.lua")(ctx)
  paletteCache = paint.palette

  local roles = loadRoles(ctx, vfs)
  if roles then
    -- A remembered double chest may have lost one half; keep the valid half.
    local kept = {}
    for _, name in ipairs(roles.supply) do
      if isInventoryPeripheral(name) then kept[#kept + 1] = name end
    end
    roles.supply = kept
    if #roles.supply == 0 then roles = nil end
  end

  while true do
    local printer, printerLabel = printerHandle()
    local chestCount = #chestNames()
    local footer = printer
      and string.format("printer: %s   paper %s   ink %s   chests %d",
        printerLabel, tostring(level(printer, "getPaperLevel")),
        tostring(level(printer, "getInkLevel")), chestCount)
      or ("no printer attached   chests " .. chestCount)

    local choice = ui.menu("Print Shop", {
      "Build guide",
      roles and "Set up chests (replace current)" or "Set up chests",
      "Print a painting (multi-pass)",
      "Print a poster (multi-pass)",
      "Stock check / refill",
      "Rescan chests",
      "Quit",
    }, footer)

    if not choice or choice == 7 then return end

    if choice == 1 then
      buildGuide(ui)
    elseif choice == 2 then
      local inventories = chestNames()
      local nextRoles = setup(ctx, vfs, inventories, ui)
      if nextRoles then roles = nextRoles end
    elseif choice == 3 then
      printJob(ctx, paint, vfs, roles, ui, false)
    elseif choice == 4 then
      printJob(ctx, paint, vfs, roles, ui, true)
    elseif choice == 5 then
      if not roles then
        ui.message({ "No chest setup yet.", "", "Choose Set up chests first." })
      else
        local p, name = printerHandle()
        stockMenu(ctx, roles, p, name, ui)
      end
    elseif choice == 6 then
      local inventories = chestNames()
      ui.message({ string.format("Found %d chest inventory peripheral(s).", #inventories), "",
        #inventories == 0 and "Add wired modems and connect the chests."
          or "The list is refreshed. Set up chests to assign roles." })
    end
  end
end

return M
