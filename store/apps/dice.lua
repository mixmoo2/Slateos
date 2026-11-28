-- Dice : a small example app from the Slate OS Store.
local M = {
  name = "Dice",
  description = "roll a six-sided die",
  guiWidth = 24,
  guiHeight = 8,
}

function M.run(ctx)
  local ui = ctx.ui
  local roll = 1
  math.randomseed(os.time())

  while true do
    local width, height = term.getSize()
    local face = tostring(roll)
    local dots = string.rep(".", roll)

    ui.clear(colors.black)
    ui.header("Dice")
    ui.text(math.max(1, math.floor((width - #face) / 2)),
      math.max(3, math.floor(height / 2)), face, colors.yellow, colors.black)
    ui.text(math.max(1, math.floor((width - #dots) / 2)),
      math.max(4, math.floor(height / 2) + 2), dots, colors.lightGray, colors.black)
    ui.footer("space rolls   q closes")

    local event, value = os.pullEvent()
    if event == "key" then
      if value == ui.keys.q or value == ui.keys.escape then
        return
      elseif value == ui.keys.space then
        roll = math.random(1, 6)
      end
    end
  end
end

return M
