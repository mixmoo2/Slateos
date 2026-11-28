-- slate/lib/song.lua : read, write and prepare Note Block Studio songs.
--
-- The song format is the .nbs format from Open Note Block Studio
-- (noteblock.studio/nbs). It is little-endian, with a short header, a
-- compressed list of note blocks, then optional layers and custom
-- instruments. Jukebox also accepts a .nbt file when it actually contains an
-- .nbs song, which is how some converters name their output.
--
-- A parsed song is:
--   { name, author, tps, length, notes = { {tick, layer, instrument, key,
--     velocity, sound} }, custom = { {name, file} } }
--
--   local song = dofile(ctx.root .. "/lib/song.lua")(util)
--   local music, err = song.parse(raw, "song")
return function(util)
  local song = {}

  song.INSTRUMENTS = {
    "harp", "bass", "basedrum", "snare", "hat", "guitar", "flute", "bell",
    "chime", "xylophone", "iron_xylophone", "cow_bell", "didgeridoo", "bit",
    "banjo", "pling",
  }

  song.EXTENSIONS = { nbs = true, nbt = true }

  local function byte(text, at)
    return text:byte(at) or 0
  end

  local function readShort(text, pos)
    local a, b = text:byte(pos), text:byte(pos + 1)
    if not b then return nil end
    return a + b * 256
  end

  local function readInt(text, pos)
    local a, b, c, d = text:byte(pos, pos + 3)
    if not d then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
  end

  local function writeShort(value)
    value = math.floor(tonumber(value) or 0) % 65536
    if value < 0 then value = value + 65536 end
    return string.char(value % 256, math.floor(value / 256) % 256)
  end

  local function writeInt(value)
    value = math.floor(tonumber(value) or 0) % 4294967296
    if value < 0 then value = value + 4294967296 end
    return string.char(value % 256, math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
  end

  local function writeString(value)
    value = tostring(value or "")
    return writeInt(#value) .. value
  end

  -- One cursor for the binary reader. Every read advances it, and a short
  -- file returns nil instead of raising halfway through a song.
  local function reader(text)
    local self = { text = text, pos = 1 }
    function self.byte()
      local value = text:byte(self.pos)
      self.pos = self.pos + 1
      return value
    end
    function self.short()
      local value = readShort(text, self.pos)
      if not value then return nil end
      self.pos = self.pos + 2
      return value
    end
    function self.int()
      local value = readInt(text, self.pos)
      if not value then return nil end
      self.pos = self.pos + 4
      return value
    end
    function self.string()
      local length = self.int()
      if not length or length < 0 then return nil end
      local value = text:sub(self.pos, self.pos + length - 1)
      if #value < length then return nil end
      self.pos = self.pos + length
      return value
    end
    return self
  end

  local function tidyName(name)
    name = tostring(name or ""):gsub("[\r\n\t]", " ")
    name = name:gsub("%s+", " ")
    return util.trim(name)
  end

  -- Parse one .nbs payload. Returns a song table, or nil and a readable error.
  function song.parse(raw, fallbackName, nbtLib)
    if type(raw) ~= "string" or #raw < 20 then return nil, "the song file is empty" end
    -- A .nbt structure is gzipped NBT (or an uncompressed NBT compound). Some
    -- exporters also call their NBS output .nbt; the NBS path below handles
    -- that, so try the magic bytes before deciding.
    if raw:sub(1, 2) == "\31\139" or raw:byte(1) == 10 then
      if nbtLib then
        local music, err = nbtLib.structure(raw, fallbackName)
        if music then return music end
        return nil, tostring(err)
      end
      return nil, "this is a gzipped .nbt structure, not an .nbs song"
    end

    local r = reader(raw)
    local zeros = r.short()
    if not zeros then return nil, "the song header is cut short" end
    local version, vanilla
    local length = 0
    if zeros ~= 0 then
      -- Old NBS: the first short was the song length. These files are rare;
      -- the layout below still reads them, but they have no version fields.
      version, vanilla, length = 0, 10, zeros
    else
      version, vanilla = r.byte(), r.byte()
      if not version or not vanilla then return nil, "the song header is cut short" end
      if version >= 3 then
        length = r.short()
        if not length then return nil, "the song header is cut short" end
      end
    end

    local layerCount = r.short()
    if not layerCount then return nil, "the song header is cut short" end
    local name = r.string() or ""
    local author = r.string() or ""
    r.string() -- original author
    r.string() -- description
    local tempo = r.short()
    if not tempo then return nil, "the song tempo is missing" end
    r.byte(); r.byte(); r.byte() -- autosave, interval, time signature
    for _ = 1, 5 do r.int() end
    r.string() -- imported file name
    if version >= 4 then
      r.byte(); r.byte(); r.short() -- loop, max loops, loop start
    end

    local notes = {}
    local tick = -1
    while true do
      local jump = r.short()
      if not jump or jump == 0 then break end
      tick = tick + jump
      local layer = -1
      while true do
        local layerJump = r.short()
        if not layerJump or layerJump == 0 then break end
        layer = layer + layerJump
        local instrument = r.byte()
        local key = r.byte()
        if instrument == nil or key == nil then return nil, "a note is cut short" end
        local velocity, panning, fine = 100, 100, 0
        if version >= 4 then
          velocity = r.byte() or 100
          panning = r.byte() or 100
          fine = r.short() or 0
        end
        notes[#notes + 1] = {
          tick = tick,
          layer = layer,
          instrument = instrument,
          key = key,
          velocity = velocity,
          panning = panning,
          fine = fine,
        }
      end
    end

    -- Layer names and volumes are not needed for playback, but they must be
    -- consumed so the custom instrument table can be read.
    for _ = 1, layerCount do
      r.string()
      if version > 0 then
        r.byte(); r.byte(); r.byte()
      end
    end

    local custom = {}
    local customCount = r.byte()
    if customCount then
      for index = 1, customCount do
        local customName = r.string() or ""
        local file = r.string() or ""
        local customKey = r.byte() or 45
        r.byte() -- press piano key
        custom[index] = { name = customName, file = file, key = customKey }
      end
    end

    table.sort(notes, function(a, b)
      if a.tick ~= b.tick then return a.tick < b.tick end
      if a.layer ~= b.layer then return a.layer < b.layer end
      return a.instrument < b.instrument
    end)

    local lastTick = length or 0
    for _, note in ipairs(notes) do
      if note.tick > lastTick then lastTick = note.tick end
    end
    return {
      name = tidyName(name) ~= "" and tidyName(name) or tidyName(fallbackName) or "song",
      author = tidyName(author),
      version = version,
      tps = math.max(0.01, tempo / 100),
      length = lastTick,
      notes = notes,
      custom = custom,
      vanilla = vanilla or 16,
    }
  end

  function song.load(vfs, path, nbtLib)
    local handle, err = vfs.open(path, "rb")
    if not handle then return nil, tostring(err or "could not open " .. tostring(path)) end
    local raw = handle.readAll()
    handle.close()
    local name = tostring(path):match("([^/]+)%.[^./]+$") or path
    return song.parse(raw, name, nbtLib)
  end

  -- File systems that are not the RAID still get a stable extension check.
  function song.isSongName(name)
    local extension = tostring(name or ""):lower():match("%.([%w]+)$")
    return extension ~= nil and song.EXTENSIONS[extension] == true
  end

  -- The pitch a speaker should play. Note Block Studio's 33..57 range is the
  -- two octaves a note block can make; outside it the nearest playable note is
  -- used instead of dropping the note entirely.
  function song.pitchOf(note)
    local pitch = math.floor((tonumber(note.key) or 45) - 33 + 0.5)
    if note.fine and note.fine ~= 0 then
      pitch = pitch + math.floor(note.fine / 100 + 0.5)
    end
    return math.max(0, math.min(24, pitch))
  end

  function song.instrumentOf(music, note)
    if type(note.instrument) == "string" then
      local named = note.instrument:lower()
      for _, known in ipairs(song.INSTRUMENTS) do
        if known == named then return known end
      end
      return named ~= "" and named or "harp"
    end
    local index = (tonumber(note.instrument) or 0)
    if index < (music.vanilla or 16) then
      return song.INSTRUMENTS[index + 1] or "harp"
    end
    local custom = music.custom and music.custom[index - (music.vanilla or 16) + 1]
    if custom and custom.file and custom.file ~= "" then
      return nil, custom.file
    end
    return "harp"
  end

  -- Build a playable event list from a note-block song. Events at the same
  -- tick are a chord and are returned as one group.
  function song.groups(music)
    local groups, current = {}, nil
    for _, note in ipairs(music.notes or {}) do
      if not current or current.tick ~= note.tick then
        current = { tick = note.tick, notes = {} }
        groups[#groups + 1] = current
      end
      local pitch = song.pitchOf(note)
      local instrument, sound = song.instrumentOf(music, note)
      current.notes[#current.notes + 1] = {
        pitch = pitch,
        instrument = instrument,
        sound = sound,
        volume = math.max(0, math.min(3, (tonumber(note.velocity) or 100) / 34)),
      }
    end
    return groups
  end

  -- Turn the four little built-in tunes into the same shape as a file song.
  -- tempo is seconds per beat; a beat is four ticks at 20 ticks per second.
  function song.fromNotes(name, tempo, notes, instrument)
    local tps = 20
    local tick = 0
    local out = {}
    for _, note in ipairs(notes or {}) do
      local beats = tonumber(note[2]) or 1
      out[#out + 1] = {
        tick = tick,
        layer = 0,
        instrument = 0,
        key = (tonumber(note[1]) or 6) + 33,
        velocity = 100,
      }
      if instrument and instrument ~= "harp" then
        for index, known in ipairs(song.INSTRUMENTS) do
          if known == instrument then out[#out].instrument = index - 1 end
        end
      end
      tick = tick + math.max(1, math.floor(beats * tempo * tps + 0.5))
    end
    return {
      name = name or "song",
      tps = tps,
      length = tick,
      notes = out,
      custom = {},
      vanilla = 16,
    }
  end

  -- Serialise a song as a modern NBS file. Only the fields a player needs are
  -- written; Note Block Studio accepts the file and can edit it.
  function song.write(music)
    music = music or {}
    local notes = {}
    for _, note in ipairs(music.notes or {}) do notes[#notes + 1] = note end
    table.sort(notes, function(a, b)
      if (a.tick or 0) ~= (b.tick or 0) then return (a.tick or 0) < (b.tick or 0) end
      return (a.layer or 0) < (b.layer or 0)
    end)

    local lastTick, layerCount = 0, 1
    for _, note in ipairs(notes) do
      lastTick = math.max(lastTick, tonumber(note.tick) or 0)
      layerCount = math.max(layerCount, (tonumber(note.layer) or 0) + 1)
    end
    local tempo = math.max(1, math.floor((tonumber(music.tps) or 10) * 100 + 0.5))
    local out = {
      writeShort(0), string.char(5, 16), writeShort(lastTick), writeShort(layerCount),
      writeString(tidyName(music.name) ~= "" and tidyName(music.name) or "Untitled"),
      writeString(tidyName(music.author) or ""),
      writeString(""),
      writeString("made in Slate OS"),
      writeShort(tempo), string.char(0, 0, 4),
      writeInt(0), writeInt(0), writeInt(0), writeInt(0), writeInt(0),
      writeString(""),
      string.char(0, 0), writeShort(0), -- loop off
    }

    local previousTick = -1
    local index = 1
    while index <= #notes do
      local tick = math.max(0, math.floor(tonumber(notes[index].tick) or 0))
      out[#out + 1] = writeShort(tick - previousTick)
      previousTick = tick
      local previousLayer = -1
      while index <= #notes and math.floor(tonumber(notes[index].tick) or 0) == tick do
        local note = notes[index]
        local layer = math.max(0, math.floor(tonumber(note.layer) or 0))
        out[#out + 1] = writeShort(layer - previousLayer)
        previousLayer = layer
        out[#out + 1] = string.char(
          math.max(0, math.min(255, math.floor(tonumber(note.instrument) or 0))),
          math.max(0, math.min(255, math.floor(tonumber(note.key) or 45))),
          math.max(0, math.min(100, math.floor(tonumber(note.velocity) or 100))),
          100)
        out[#out + 1] = writeShort(note.fine or 0)
        index = index + 1
      end
      out[#out + 1] = writeShort(0) -- end of this tick's layers
    end
    out[#out + 1] = writeShort(0) -- end of notes

    for _ = 1, layerCount do
      out[#out + 1] = writeString("")
      out[#out + 1] = string.char(0, 100, 100)
    end
    out[#out + 1] = string.char(0) -- no custom instruments
    return table.concat(out)
  end

  return song
end
