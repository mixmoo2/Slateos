-- slate/apps/jukebox.lua : play Note Block Studio songs on every speaker.
--
-- Four short tunes are built in. The rest of the library is files:
--
--   /raid/users/<you>/music/*.nbs   your own songs
--   /raid/shared/music/*.nbs        songs everybody can play
--
-- .nbt is accepted too: either an NBS song with that extension or a gzipped
-- Minecraft structure export made of note blocks. The "Create a song" screen
-- writes a real .nbs into your music folder, and "Add a song from a file"
-- copies a downloaded song there, so a tune can be added without leaving Slate.
local M = { name = "Jukebox", description = "play .nbs songs on the speakers" }

local BUILTINS = {
  {
    name = "Ode to Joy",
    tempo = 0.26,
    notes = {
      { 10, 1 }, { 10, 1 }, { 11, 1 }, { 13, 1 }, { 13, 1 }, { 11, 1 }, { 10, 1 }, { 8, 1 },
      { 6, 1 }, { 6, 1 }, { 8, 1 }, { 10, 1 }, { 10, 1.5 }, { 8, 0.5 }, { 8, 2 },
      { 10, 1 }, { 10, 1 }, { 11, 1 }, { 13, 1 }, { 13, 1 }, { 11, 1 }, { 10, 1 }, { 8, 1 },
      { 6, 1 }, { 6, 1 }, { 8, 1 }, { 10, 1 }, { 8, 1.5 }, { 6, 0.5 }, { 6, 2 },
    },
  },
  {
    name = "Twinkle",
    tempo = 0.3,
    notes = {
      { 6, 1 }, { 6, 1 }, { 13, 1 }, { 13, 1 }, { 15, 1 }, { 15, 1 }, { 13, 2 },
      { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 1 }, { 8, 1 }, { 6, 2 },
      { 13, 1 }, { 13, 1 }, { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 2 },
      { 13, 1 }, { 13, 1 }, { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 2 },
      { 6, 1 }, { 6, 1 }, { 13, 1 }, { 13, 1 }, { 15, 1 }, { 15, 1 }, { 13, 2 },
      { 11, 1 }, { 11, 1 }, { 10, 1 }, { 10, 1 }, { 8, 1 }, { 8, 1 }, { 6, 2 },
    },
  },
  {
    name = "Arpeggio",
    tempo = 0.22,
    instrument = "guitar",
    notes = {
      { 6, 1 }, { 10, 1 }, { 13, 1 }, { 18, 1 }, { 13, 1 }, { 10, 1 }, { 6, 1 }, { 22, 1 },
      { 18, 1 }, { 13, 1 }, { 10, 1 }, { 6, 1 }, { 10, 1 }, { 13, 1 }, { 18, 1 }, { 22, 2 },
    },
  },
  {
    name = "Low bells",
    tempo = 0.45,
    instrument = "bell",
    notes = {
      { 0, 1 }, { 6, 1 }, { 12, 1 }, { 6, 1 }, { 0, 1 }, { 6, 1 }, { 12, 1 }, { 18, 2 },
      { 12, 1 }, { 6, 1 }, { 0, 1 }, { 12, 1 }, { 6, 1 }, { 0, 2 },
    },
  },
}

local function speakerList(util)
  local speakers = {}
  for _, name in ipairs(util.findPeripherals("speaker")) do
    local speaker = peripheral.wrap(name)
    if speaker and speaker.playNote then speakers[#speakers + 1] = speaker end
  end
  return speakers
end

local function safeFile(name)
  local clean = tostring(name or "song"):lower()
  clean = clean:gsub("[^%w%._%-]", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if clean == "" then clean = "song" end
  if not clean:match("%.nbs$") then clean = clean .. ".nbs" end
  return clean
end

function M.run(ctx)
  local ui, util = ctx.ui, ctx.util
  if not ctx.account then
    ui.message({ "Sign in to use the Jukebox." })
    return
  end

  local vfs = dofile(ctx.root .. "/lib/vfs.lua")(ctx)
  local songLib = dofile(ctx.root .. "/lib/song.lua")(util)
  local nbtLib = dofile(ctx.root .. "/lib/nbt.lua")(util)
  local speakers = speakerList(util)
  local key = ctx.account.key
  local ownFolder = "/raid/users/" .. tostring(key) .. "/music"

  local builtins = {}
  for _, entry in ipairs(BUILTINS) do
    builtins[#builtins + 1] = songLib.fromNotes(entry.name, entry.tempo, entry.notes, entry.instrument)
  end

  local function ensureOwnFolder()
    if vfs.isDir(ownFolder) then return true end
    local ok, err = vfs.makeDir(ownFolder)
    if not ok then return nil, err end
    return true
  end

  -- Read every song file once; a broken file is remembered so the menu can
  -- say why it will not play instead of silently hiding it.
  local function scan()
    local found, broken = {}, {}
    ensureOwnFolder()
    local folders = {
      { path = ownFolder, source = "yours" },
      { path = "/raid/shared/music", source = "shared" },
    }
    for _, folder in ipairs(folders) do
      local names = vfs.list(folder.path)
      if names then
        table.sort(names)
        for _, name in ipairs(names) do
          local path = folder.path .. "/" .. name
          if songLib.isSongName(name) and not vfs.isDir(path) then
            local music, err = songLib.load(vfs, path, nbtLib)
            if music then
              music.path = path
              music.source = folder.source
              music.file = name
              found[#found + 1] = music
            else
              broken[#broken + 1] = { name = name, reason = tostring(err) }
            end
          end
        end
      end
    end
    table.sort(found, function(a, b)
      return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return found, broken
  end

  local function drawPlaying(music, progress)
    ui.clear(colors.black)
    ui.bar(1, " playing " .. tostring(music.name) .. "   -   any key stops",
      colors.white, colors.magenta)
    if ui.inWindow then
      ui.text(1, 2, " " .. tostring(music.author or "") .. "   " .. tostring(progress),
        colors.lightGray, colors.black)
    else
      ui.text(1, 3, " " .. tostring(music.author or "") .. "   " .. tostring(progress),
        colors.lightGray, colors.black)
    end
  end

  local function waitFor(seconds)
    if seconds <= 0 then return true end
    local timer = os.startTimer(seconds)
    while true do
      local event, value = os.pullEvent()
      if event == "terminate" then return false end
      if event == "key" or event == "mouse_click" then return false end
      if event == "timer" and value == timer then return true end
    end
  end

  local function playNote(speaker, note)
    if note.volume and note.volume <= 0 then return end
    if note.sound and speaker.playSound then
      pcall(speaker.playSound, note.sound, note.volume or 2, 1)
    else
      pcall(speaker.playNote, note.instrument or "harp", note.volume or 2, note.pitch or 6)
    end
  end

  local function play(music)
    if #speakers == 0 then
      ui.message({ "No speaker attached.", "", "Place a speaker next to the computer." })
      return
    end
    local groups = songLib.groups(music)
    if #groups == 0 then
      ui.message({ "This song has no notes in it.", "", tostring(music.name) })
      return
    end

    local tps = math.max(0.01, tonumber(music.tps) or 10)
    local index = 1
    while index <= #groups do
      local group = groups[index]
      -- A speaker accepts at most eight notes in a tick. A huge chord is
      -- trimmed rather than failing every note in it.
      local notes = group.notes
      if #notes > 8 then
        local trimmed = {}
        for position = 1, 8 do trimmed[position] = notes[position] end
        notes = trimmed
      end
      for _, speaker in ipairs(speakers) do
        for _, note in ipairs(notes) do playNote(speaker, note) end
      end

      local nextTick = groups[index + 1] and groups[index + 1].tick
      local wait = nextTick and ((nextTick - group.tick) / tps + 0.02) or (2 / tps + 0.15)
      drawPlaying(music, string.format("tick %d/%d", group.tick, music.length or group.tick))
      if wait > 0 and not waitFor(wait) then
        for _, speaker in ipairs(speakers) do pcall(speaker.stop) end
        return false
      end
      index = index + 1
    end
    for _, speaker in ipairs(speakers) do pcall(speaker.stop) end
    return true
  end

  -- A small step sequencer. It writes the same NBS files the player reads,
  -- so anything made here can be moved to another computer or shared.
  local function importSong()
    local path = ui.prompt("Path of a .nbs or .nbt file")
    if not path or path == "" then return end
    path = vfs.normalise(path)
    if not vfs.exists(path) or vfs.isDir(path) then
      ui.message({ "There is no file at " .. path .. "." })
      return
    end
    local music, why = songLib.load(vfs, path, nbtLib)
    if not music then
      ui.message({ "That file is not a playable song:", tostring(why or "unknown problem") })
      return
    end
    local handle = vfs.open(path, "rb")
    if not handle then
      ui.message({ "The file could not be read." })
      return
    end
    local raw = handle.readAll()
    handle.close()
    local name = tostring(vfs.getName(path)):lower()
    if not songLib.isSongName(name) then
      ui.message({ "Use a .nbs or .nbt file.", "Convert MP3/MP4 on a PC with tools/mp3-to-nbt.py first." })
      return
    end
    name = name:gsub("[^%w%._%-]", "_")
    if name == "" then name = "song.nbs" end
    ensureOwnFolder()
    local target = ownFolder .. "/" .. name
    if vfs.exists(target) and not ui.confirm("Replace " .. name .. "?") then return end
    local out, err = vfs.open(target, "wb")
    if not out then
      ui.message({ "Could not save the song:", tostring(err) })
      return
    end
    out.write(raw)
    out.close()
    ui.message({ "Copied " .. name .. " into your music folder." })
  end

  local function compose(startName)
    local draft = {
      name = startName or "New song",
      author = ctx.account.name,
      tps = 10,
      notes = {},
    }
    local selected = 1
    local cursor = 0

    local function addNote()
      if #speakers == 0 then
        ui.message({ "You can write a song without a speaker,", "but you will not hear it here." })
      end
      local instrument = ui.menu("Instrument",
        songLib.INSTRUMENTS, "enter picks   q cancels")
      if not instrument then return end
      local pitch = ui.prompt("Pitch 0-24 (6)", "", true)
      if not pitch then return end
      if util.trim(pitch) == "" then pitch = "6" end
      pitch = tonumber(pitch)
      if not pitch then
        ui.message({ "Pitch must be a number from 0 to 24." })
        return
      end
      pitch = math.max(0, math.min(24, math.floor(pitch)))
      local length = ui.prompt("Length in ticks (4)", "", true)
      if not length then return end
      length = math.max(1, math.min(400, math.floor(tonumber(length) or 4)))
      draft.notes[#draft.notes + 1] = {
        tick = cursor, layer = 0, instrument = instrument - 1,
        key = pitch + 33, velocity = 100,
      }
      cursor = cursor + length
      selected = #draft.notes
    end

    local function saveDraft()
      local name = ui.prompt("Song name (" .. draft.name .. ")", "", true)
      if not name then return end
      name = util.trim(name)
      if name ~= "" then draft.name = name end
      if draft.name == "" then return end
      local okFolder, folderErr = ensureOwnFolder()
      if not okFolder then
        ui.message({ "Could not make the music folder:", tostring(folderErr) })
        return
      end
      local file = safeFile(draft.name)
      local path = ownFolder .. "/" .. file
      if vfs.exists(path) and not ui.confirm("Replace " .. file .. "?") then return end
      local handle, err = vfs.open(path, "wb")
      if not handle then
        ui.message({ "Could not save the song:", tostring(err) })
        return
      end
      handle.write(songLib.write(draft))
      handle.close()
      ui.message({ "Saved /raid/users/" .. key .. "/music/" .. file, "",
        "It is in the library the next time the Jukebox opens." })
    end

    while true do
      local width, height = term.getSize()
      local rows = math.max(1, height - 4)
      local top = 1
      if selected > rows then top = selected - rows + 1 end
      ui.clear(colors.black)
      ui.bar(1, " Jukebox composer   " .. draft.name .. "   " .. draft.tps .. " t/s",
        colors.white, colors.blue)
      ui.text(1, 2, string.format("  %d note%s   next tick %d", #draft.notes,
        #draft.notes == 1 and "" or "s", cursor), colors.lightGray, colors.black)
      for offset = 0, rows - 1 do
        local index = top + offset
        local note = draft.notes[index]
        if note then
          local active = index == selected
          local instrument = songLib.INSTRUMENTS[(note.instrument or 0) + 1] or "harp"
          local pitch = math.max(0, math.min(24, (note.key or 33) - 33))
          ui.fill(1, 3 + offset, width, string.format("%s %5d  %-14s note %2d",
            active and " >" or "  ", note.tick, instrument, pitch),
            active and colors.yellow or colors.white,
            active and colors.gray or colors.black)
        end
      end
      ui.footer("A add   D delete last   T tempo   P play   S save   Q back")
      if #draft.notes == 0 then
        ui.text(1, 3, "  (no notes yet - press A to add the first one)", colors.gray, colors.black)
      end

      local event, value = os.pullEvent()
      if event == "terminate" then return end
      if event == "key" then
        local pressed = value
        if pressed == ui.keys.q or pressed == ui.keys.escape then
          return
        elseif pressed == ui.keys.a then
          addNote()
        elseif pressed == ui.keys.d then
          if #draft.notes > 0 then
            table.remove(draft.notes, math.min(selected, #draft.notes))
            selected = math.max(1, math.min(selected, #draft.notes))
          end
        elseif pressed == ui.keys.t then
          local valueText = ui.prompt("Ticks per second (" .. draft.tps .. ")", "", true)
          local tps = tonumber(valueText or "")
          if tps and tps >= 1 and tps <= 100 then draft.tps = tps end
        elseif pressed == ui.keys.p then
          play(draft)
        elseif pressed == ui.keys.s then
          saveDraft()
        elseif pressed == ui.keys.up or pressed == ui.keys.w then
          selected = math.max(1, selected - 1)
        elseif pressed == ui.keys.down or pressed == ui.keys.s then
          selected = math.min(math.max(1, #draft.notes), selected + 1)
        end
      end
    end
  end

  while true do
    local library, broken = scan()
    local labels = {}
    for _, music in ipairs(builtins) do labels[#labels + 1] = "  " .. music.name end
    if #library > 0 then labels[#labels + 1] = "---- songs on disk ----" end
    for _, music in ipairs(library) do
      labels[#labels + 1] = string.format("  %-24s %s", music.name,
        music.source == "shared" and "shared" or "")
    end
    local createIndex = #labels + 1
    labels[createIndex] = "  Create a song"
    local importIndex = #labels + 1
    labels[importIndex] = "  Add a song from a file"
    local folderIndex = #labels + 1
    labels[folderIndex] = "  Music folder"
    local rescanIndex = #labels + 1
    labels[rescanIndex] = "  Rescan"
    labels[#labels + 1] = "  Back"

    local choice = ui.menu("Jukebox   " .. #speakers .. " speaker(s)",
      labels, "enter plays   q back")
    if not choice then return end
    if choice == #labels then return end
    if choice == createIndex then
      compose()
    elseif choice == importIndex then
      importSong()
    elseif choice == folderIndex then
      ui.message({
        "Put .nbs songs in:",
        "/raid/users/" .. key .. "/music",
        "",
        "Shared songs go in /raid/shared/music.",
        "A .nbt file can be an NBS song or a note-block structure export.",
        "Use Add a song from a file to copy one here.",
        "Create a song writes an .nbs file without leaving Slate.",
        "",
        "MP3/MP4: see tools/mp3-to-nbt.py in the Slate download.",
      }, "Jukebox   music folder")
    elseif choice == rescanIndex then
      -- The loop rescans at the top; this branch just skips the wait.
    elseif choice <= #builtins then
      play(builtins[choice])
    else
      local index = choice - #builtins - 1
      local music = library[index]
      if music then play(music) end
    end

    if #broken > 0 then
      local lines = { "Some files could not be read:" }
      for _, file in ipairs(broken) do
        lines[#lines + 1] = file.name .. " - " .. file.reason
      end
      lines[#lines + 1] = ""
      lines[#lines + 1] = "These stay in the folder; fix or remove them."
      ui.message(lines, "Jukebox")
    end
  end
end

return M
