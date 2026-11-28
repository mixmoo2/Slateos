-- slate/lib/nbt.lua : read the Minecraft structure files used by Note Block
-- Studio, Hyperchoron and structure blocks.
--
-- A structure .nbt is gzipped big-endian NBT. The song layout used by these
-- exporters is one note block per tick: x is the tick, and the block's
-- instrument/note properties are the sound. This module inflates the gzip
-- stream, reads the NBT tree and turns note blocks into the same note events
-- the .nbs reader produces.
--
--   local nbt = dofile(ctx.root .. "/lib/nbt.lua")(util)
--   local raw = file:readAll()
--   local music, err = nbt.structure(raw, "song")
return function(util)
  local nbt = {}

  local bit = rawget(_G, "bit")
  local function band(a, b)
    if bit then return bit.band(a, b) end
    local result, place = 0, 1
    for _ = 1, 32 do
      local aa, bb = a % 2, b % 2
      if aa == 1 and bb == 1 then result = result + place end
      a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
  end
  local function bor(a, b)
    if bit then return bit.bor(a, b) end
    local result, place = 0, 1
    for _ = 1, 32 do
      local aa, bb = a % 2, b % 2
      if aa == 1 or bb == 1 then result = result + place end
      a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
  end
  local function blshift(a, n)
    if bit then return bit.blshift(a, n) end
    return (a * (2 ^ n)) % 4294967296
  end
  local function brshift(a, n)
    if bit then return bit.brshift(a, n) end
    return math.floor(a / (2 ^ n))
  end

  local function le16(text, at)
    local a, b = text:byte(at, at + 1)
    if not b then return nil end
    return a + b * 256
  end
  local function le32(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    if not d then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
  end

  -- ------------------------------------------------------------------ gzip
  -- Minimal inflate: stored, fixed-Huffman and dynamic-Huffman DEFLATE
  -- blocks. It aims at structure files, not at arbitrary archives.
  local function inflate(text, start)
    local pos = start or 1
    local bitPos = 0
    local out = {}

    local function getBit()
      local at = math.floor(bitPos / 8) + pos
      local byte = text:byte(at)
      if not byte then return nil end
      local value = math.floor(byte / (2 ^ (bitPos % 8))) % 2
      bitPos = bitPos + 1
      return value
    end
    local function getBits(count)
      local value = 0
      for index = 0, count - 1 do
        local one = getBit()
        if not one then return nil end
        if one == 1 then value = value + (2 ^ index) end
      end
      return value
    end
    local function alignByte()
      local rem = bitPos % 8
      if rem ~= 0 then bitPos = bitPos + (8 - rem) end
    end

    local function build(lengths)
      local max = 0
      local counts = {}
      for index = 1, #lengths do
        local length = lengths[index]
        if length > 0 then
          counts[length] = (counts[length] or 0) + 1
          if length > max then max = length end
        end
      end
      if max == 0 then return { max = 0, map = {} } end
      local nextCode, code = {}, 0
      for bits = 1, max do
        code = (code + (counts[bits - 1] or 0)) * 2
        nextCode[bits] = code
      end
      local map = {}
      for index = 1, #lengths do
        local length = lengths[index]
        if length > 0 then
          local value = nextCode[length]
          nextCode[length] = value + 1
          map[length] = map[length] or {}
          -- DEFLATE packs Huffman codes most-significant bit first; getBit
          -- already returns them in that order, so the canonical value is the
          -- key (no bit reversal here).
          map[length][value] = index - 1
        end
      end
      return { max = max, map = map }
    end

    local function decode(tree)
      local code = 0
      for length = 1, tree.max do
        local one = getBit()
        if not one then return nil end
        code = code * 2 + one
        local found = tree.map[length] and tree.map[length][code]
        if found ~= nil then return found end
      end
      return nil
    end

    local LENGTH_BASE = {
      3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
      35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    }
    local LENGTH_EXTRA = {
      0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
      3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    }
    local DIST_BASE = {
      1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
      257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
      8193, 12289, 16385, 24577,
    }
    local DIST_EXTRA = {
      0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
      7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    }

    local final = false
    while not final do
      final = getBit() == 1
      local kind = getBits(2)
      if kind == 0 then
        alignByte()
        local at = math.floor(bitPos / 8) + pos
        local length = le16(text, at)
        local inverse = le16(text, at + 2)
        if not length or not inverse or band(length + inverse, 65535) ~= 65535 then
          return nil, "bad stored block"
        end
        pos = at + 4
        bitPos = 0
        for index = 0, length - 1 do out[#out + 1] = text:byte(pos + index) end
        pos = pos + length
      elseif kind == 1 or kind == 2 then
        local litTree, distTree
        if kind == 1 then
          local lit = {}
          for index = 0, 143 do lit[index + 1] = 8 end
          for index = 144, 255 do lit[index + 1] = 9 end
          for index = 256, 279 do lit[index + 1] = 7 end
          for index = 280, 287 do lit[index + 1] = 8 end
          litTree = build(lit)
          local dist = {}
          for index = 1, 32 do dist[index] = 5 end
          distTree = build(dist)
        else
          local hlit = getBits(5)
          local hdist = getBits(5)
          local hclen = getBits(4)
          if not hlit or not hdist or not hclen then return nil, "bad dynamic header" end
          hlit, hdist, hclen = hlit + 257, hdist + 1, hclen + 4
          local order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
          local lengths = {}
          -- The code-length alphabet has symbols 0..18. build() uses
          -- 1-based array positions, so the symbol is stored at symbol + 1.
          for index = 1, hclen do lengths[order[index] + 1] = getBits(3) or 0 end
          for index = hclen + 1, 19 do lengths[order[index] + 1] = 0 end
          local codeTree = build(lengths)
          local all, index = {}, 1
          while index <= hlit + hdist do
            local symbol = decode(codeTree)
            if symbol == nil then return nil, "bad code lengths" end
            if symbol < 16 then
              all[index] = symbol
              index = index + 1
            else
              local repeatCount, value
              if symbol == 16 then
                repeatCount = 3 + (getBits(2) or 0)
                value = all[index - 1] or 0
              elseif symbol == 17 then
                repeatCount = 3 + (getBits(3) or 0)
                value = 0
              else
                repeatCount = 11 + (getBits(7) or 0)
                value = 0
              end
              for _ = 1, repeatCount do
                all[index] = value
                index = index + 1
              end
            end
          end
          local lit, dist = {}, {}
          for at = 1, hlit do lit[at] = all[at] or 0 end
          for at = 1, hdist do dist[at] = all[hlit + at] or 0 end
          litTree, distTree = build(lit), build(dist)
        end

        while true do
          local symbol = decode(litTree)
          if symbol == nil then return nil, "bad literal code" end
          if symbol < 256 then
            out[#out + 1] = symbol
          elseif symbol == 256 then
            break
          else
            local lengthIndex = symbol - 256
            local length = LENGTH_BASE[lengthIndex]
            if not length then return nil, "bad length code" end
            length = length + (getBits(LENGTH_EXTRA[lengthIndex] or 0) or 0)
            local distanceSymbol = decode(distTree)
            local distance = DIST_BASE[distanceSymbol + 1]
            if not distance then return nil, "bad distance code" end
            distance = distance + (getBits(DIST_EXTRA[distanceSymbol + 1] or 0) or 0)
            -- out is 1-based: distance 1 means the last byte written.
            local from = #out - distance + 1
            if from < 1 then return nil, "distance before output" end
            for offset = 0, length - 1 do out[#out + 1] = out[from + offset] or 0 end
          end
        end
      else
        return nil, "reserved deflate block"
      end
    end
    local chunks = {}
    for index = 1, #out, 4096 do
      local last = math.min(#out, index + 4095)
      chunks[#chunks + 1] = string.char(unpack(out, index, last))
    end
    return table.concat(chunks)
  end

  function nbt.gunzip(text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "\31\139" then
      return nil, "not a gzip file"
    end
    local flags = text:byte(4) or 0
    local pos = 11
    if band(flags, 4) ~= 0 then
      local length = le16(text, pos) or 0
      pos = pos + 2 + length
    end
    if band(flags, 8) ~= 0 then
      while text:byte(pos) and text:byte(pos) ~= 0 do pos = pos + 1 end
      pos = pos + 1
    end
    if band(flags, 16) ~= 0 then
      while text:byte(pos) and text:byte(pos) ~= 0 do pos = pos + 1 end
      pos = pos + 1
    end
    if band(flags, 2) ~= 0 then pos = pos + 2 end
    return inflate(text, pos)
  end

  -- ------------------------------------------------------------------- NBT
  local function be16(text, at)
    local a, b = text:byte(at, at + 1)
    if not b then return nil end
    return a * 256 + b
  end
  local function be32(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    if not d then return nil end
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  local function be64(text, at)
    local high, low = be32(text, at), be32(text, at + 4)
    if not high or not low then return nil end
    return high * 4294967296 + low
  end

  local function parseNBT(text)
    local pos = 1
    local function utf()
      local length = be16(text, pos)
      if not length then return nil end
      pos = pos + 2
      local value = text:sub(pos, pos + length - 1)
      if #value < length then return nil end
      pos = pos + length
      return value
    end
    local function payload(tag)
      if tag == 1 then local v = text:byte(pos); pos = pos + 1; return v end
      if tag == 2 then local v = be16(text, pos); pos = pos + 2; return v end
      if tag == 3 then local v = be32(text, pos); pos = pos + 4; return v end
      if tag == 4 then local v = be64(text, pos); pos = pos + 8; return v end
      if tag == 5 then
        local v = be32(text, pos); pos = pos + 4
        if not v then return nil end
        if v >= 2147483648 then v = v - 4294967296 end
        return v / 1
      end
      if tag == 6 then
        local v = be64(text, pos); pos = pos + 8
        if not v then return nil end
        return v / 1
      end
      if tag == 7 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = text:byte(pos) or 0; pos = pos + 1 end
        return out
      end
      if tag == 8 then return utf() end
      if tag == 9 then
        local kind, length = text:byte(pos), be32(text, pos + 1)
        pos = pos + 5
        if not kind or not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(kind) end
        return out
      end
      if tag == 10 then
        local out = {}
        while true do
          local kind = text:byte(pos); pos = pos + 1
          if not kind or kind == 0 then break end
          local name = utf()
          if not name then return nil end
          out[name] = payload(kind)
        end
        return out
      end
      if tag == 11 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(3) end
        return out
      end
      if tag == 12 then
        local length = be32(text, pos); pos = pos + 4
        if not length then return nil end
        local out = {}
        for index = 1, length do out[index] = payload(4) end
        return out
      end
      return nil
    end
    local kind = text:byte(pos); pos = pos + 1
    if kind ~= 10 then return nil, "the root is not an NBT compound" end
    local name = utf()
    local root = payload(10)
    if not root then return nil, "the NBT tree is cut short" end
    return root
  end

  function nbt.parse(text)
    if type(text) ~= "string" then return nil, "not a structure file" end
    local raw = text
    if text:sub(1, 2) == "\31\139" then
      local unpacked, err = nbt.gunzip(text)
      if not unpacked then return nil, err end
      raw = unpacked
    end
    return parseNBT(raw)
  end

  -- Convert a structure's note blocks into a song table. A note block's
  -- instrument property is the sound, note is 0..24 and x is the tick.
  function nbt.structure(text, fallbackName)
    local root, err = nbt.parse(text)
    if not root then return nil, err end
    local palette, blocks = root.palette, root.blocks
    if type(palette) ~= "table" or type(blocks) ~= "table" then
      return nil, "this .nbt is not a structure with a palette and blocks"
    end

    local notes = {}
    local lastTick = 0
    for _, block in ipairs(blocks) do
      if type(block) == "table" and type(block.pos) == "table" then
        local state = (tonumber(block.state) or 0) + 1
        local entry = palette[state]
        local name = type(entry) == "table" and tostring(entry.Name or "") or ""
        if name:find("note_block", 1, true) then
          local properties = type(entry.Properties) == "table" and entry.Properties or {}
          local note = math.max(0, math.min(24, tonumber(properties.note) or 0))
          local instrument = tostring(properties.instrument or "harp")
          local tick = math.max(0, tonumber(block.pos[1]) or 0)
          notes[#notes + 1] = {
            tick = tick,
            layer = 0,
            instrument = instrument,
            key = note + 33,
            velocity = 100,
          }
          if tick > lastTick then lastTick = tick end
        end
      end
    end
    if #notes == 0 then return nil, "the structure has no note blocks" end

    table.sort(notes, function(a, b)
      if a.tick ~= b.tick then return a.tick < b.tick end
      return a.key < b.key
    end)
    return {
      name = tostring(fallbackName or "structure"),
      author = "",
      tps = 10,
      length = lastTick,
      notes = notes,
      custom = {},
      vanilla = 16,
      source = "structure",
    }
  end

  function nbt.isNBT(text)
    return type(text) == "string" and (text:sub(1, 2) == "\31\139" or text:byte(1) == 10)
  end

  return nbt
end
