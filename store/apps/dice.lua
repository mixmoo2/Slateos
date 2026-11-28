-- Dice : roll the standard D&D set from the Slate OS Store.
local M = {
  name = "Dice",
  description = "roll d4, d6, d8, d10, d12, d20 or d100",
  guiWidth = 30,
  guiHeight = 9,
}

local DICE = { 4, 6, 8, 10, 12, 20, 100 }

function M.run(ctx)
  local ui = ctx.ui
  local selected = 6
  local roll = nil
  math.randomseed(os.time())

  local function draw()
    local width, height = term.getSize()
    local sides = DICE[selected]
    local labels = {}
    for index, value in ipairs(DICE) do
      local label = "d" .. value
      labels[index] = index == selected and "[" .. label .. "]" or label
    end
    local row = table.concat(labels, " ")
    local result = roll and tostring(roll) or "-"

    ui.clear(colors.black)
    ui.header("Dice")
    ui.text(1, 2, "Die: d" .. sides, colors.yellow, colors.black)
    ui.text(math.max(1, math.floor((width - #row) / 2)), 3, row,
      colors.lightGray, colors.black)
    ui.text(1, 4, "range 1-" .. sides, colors.gray, colors.black)
    ui.text(math.max(1, math.floor((width - #result) / 2)),
      math.max(5, math.floor(height / 2) + 1), result, colors.yellow, colors.black)
    ui.footer("left/right choose   space roll   q close")
  end

  while true do
    draw()
    local event, value = os.pullEvent()
    if event == "key" then
      if value == ui.keys.q or value == ui.keys.escape then
        return
      elseif value == ui.keys.left or value == ui.keys.up then
        selected = ((selected - 2) % #DICE) + 1
        roll = nil
      elseif value == ui.keys.right or value == ui.keys.down then
        selected = (selected % #DICE) + 1
        roll = nil
      elseif value == ui.keys.space then
        roll = math.random(1, DICE[selected])
      end
    end
  end
end

return M
