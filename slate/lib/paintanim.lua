-- slate/lib/paintanim.lua : a small animation format made of Paint frames.
--
--   slate-anim 1
--   size 25 21
--   fps 4
--   frames 3
--   frame
--   <one .paint document>
--   frame
--   <one .paint document>
--
-- Frames are ordinary .paint documents, so the Animator can build a film out
-- of paintings and Paint can still edit any frame on its own.
return function(paint)
local M = {}

function M.new(frames, fps)
  return {
    frames = frames or {},
    fps = math.max(1, math.min(20, math.floor(tonumber(fps) or 4))),
  }
end

function M.serialize(animation)
  local frames = animation.frames or {}
  if #frames == 0 then return nil, "an animation needs at least one frame" end
  local width, height = frames[1].width, frames[1].height
  local out = {
    "slate-anim 1",
    string.format("size %d %d", width, height),
    "fps " .. tostring(animation.fps or 4),
    "frames " .. tostring(#frames),
  }
  for _, frame in ipairs(frames) do
    out[#out + 1] = "frame"
    out[#out + 1] = paint.serialize(frame)
  end
  return table.concat(out, "\n")
end

function M.parse(text)
  if type(text) ~= "string" or text == "" then return nil, "the animation is empty" end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end

  if lines[1] ~= "slate-anim 1" then return nil, "this is not a Slate animation" end
  local width, height = tostring(lines[2] or ""):match("^size (%d+) (%d+)$")
  width, height = tonumber(width), tonumber(height)
  if not width or not height or width < 1 or height < 1 or width > 200 or height > 200 then
    return nil, "the animation has no usable size"
  end
  local fps = tonumber(tostring(lines[3] or ""):match("^fps (%d+)$"))
  local count = tonumber(tostring(lines[4] or ""):match("^frames (%d+)$"))
  if not fps or fps < 1 or fps > 20 then return nil, "the animation has no usable speed" end
  if not count or count < 1 or count > 64 then return nil, "the animation has no usable frame count" end

  local index = 5
  local frames = {}
  for number = 1, count do
    if lines[index] ~= "frame" then
      return nil, "frame " .. number .. " is missing"
    end
    index = index + 1
    local chunk = {}
    while index <= #lines and lines[index] ~= "frame" do
      chunk[#chunk + 1] = lines[index]
      index = index + 1
    end
    local canvas, err = paint.parse(table.concat(chunk, "\n") .. "\n")
    if not canvas then return nil, "frame " .. number .. ": " .. tostring(err) end
    if canvas.width ~= width or canvas.height ~= height then
      return nil, "frame " .. number .. " is a different size"
    end
    frames[#frames + 1] = canvas
  end
  return M.new(frames, fps)
end

return M
end
