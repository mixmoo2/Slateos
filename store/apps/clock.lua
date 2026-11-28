-- Clock : a small example app from the Slate OS Store.
local M = {
  name = "Clock",
  description = "a big clock and today's date",
  guiWidth = 30,
  guiHeight = 10,
}

function M.run(ctx)
  local ui = ctx.ui
  local timer = os.startTimer(1)

  while true do
    local width, height = term.getSize()
    local clock = os.date("%H:%M:%S")
    local day = os.date("%A %d %B %Y")
    if #day > width - 2 then day = day:sub(1, width - 2) end

    ui.clear(colors.black)
    ui.header("Clock")
    ui.text(math.max(1, math.floor((width - #clock) / 2)),
      math.max(3, math.floor(height / 2)), clock, colors.yellow, colors.black)
    ui.text(math.max(1, math.floor((width - #day) / 2)),
      math.max(4, math.floor(height / 2) + 2), day, colors.lightGray, colors.black)
    ui.footer("q closes")

    local event, value = os.pullEvent()
    if event == "key" and (value == ui.keys.q or value == ui.keys.escape) then
      return
    elseif event == "timer" and value == timer then
      timer = os.startTimer(1)
    end
  end
end

return M
