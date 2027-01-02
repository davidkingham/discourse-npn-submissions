-- Cameras put a JPEG of their own in every raw file. This finds the largest one.
-- It looks for the JPEGs themselves, so it needs to know no maker's file layout.

local RawJpeg = {}

local byte, find, sub = string.byte, string.find, string.sub

local function u16(data, at, little)
  local a, b = byte(data, at, at + 1)
  if not b then
    return nil
  end
  return little and b * 256 + a or a * 256 + b
end

local function u32(data, at, little)
  local first, second = u16(data, at, little), u16(data, at + 2, little)
  if not (first and second) then
    return nil
  end
  return little and second * 65536 + first or first * 65536 + second
end

-- Baseline and progressive. Raw data itself can be a lossless JPEG (C3).
local PICTURE = { [0xC0] = true, [0xC1] = true, [0xC2] = true }
local OTHER_FRAME = { [0xC3] = true, [0xC5] = true, [0xC6] = true, [0xC7] = true, [0xC9] = true, [0xCA] = true, [0xCB] = true, [0xCD] = true, [0xCE] = true, [0xCF] = true }

-- Reads the JPEG that starts at `start`: its last byte, width, height and whether
-- it has EXIF of its own. Nil when it isn't a whole picture.
local function readJpeg(data, start)
  local at, width, height, hasExif = start + 2, nil, nil, false
  while true do
    local lead, marker = byte(data, at, at + 1)
    if lead ~= 0xFF or not marker or OTHER_FRAME[marker] then
      return nil
    end
    if marker == 0xD9 then
      return width and at + 1, width, height, hasExif
    end
    if marker == 0xFF then
      at = at + 1
    else
      local length = u16(data, at + 2)
      if not length or length < 2 then
        return nil
      end
      if PICTURE[marker] then
        height, width = u16(data, at + 5), u16(data, at + 7)
      elseif marker == 0xE1 and sub(data, at + 4, at + 7) == "Exif" then
        hasExif = true
      end
      at = at + 2 + length
      if marker == 0xDA then
        -- The picture itself. In it, FF comes only before 00 or D0 to D7.
        at = find(data, "\255[^%z\208-\215]", at)
        if not at then
          return nil
        end
      end
    end
  end
end

-- How the camera was held, 1 to 8, from the raw file's own header.
local function orientation(data)
  local order = sub(data, 1, 2)
  if order ~= "II" and order ~= "MM" then
    return nil
  end
  local little = order == "II"
  local directory = u32(data, 5, little)
  local count = directory and u16(data, directory + 1, little)
  for i = 0, (count or 0) - 1 do
    local entry = directory + 3 + i * 12
    if u16(data, entry, little) == 0x0112 then
      return u16(data, entry + 8, little)
    end
  end
  return nil
end

-- The same JPEG with a small EXIF block that says which way is up.
local function turned(jpeg, way)
  local exif = "Exif\0\0MM\0\42\0\0\0\8\0\1\1\18\0\3\0\0\0\1\0" .. string.char(way) .. "\0\0\0\0\0\0"
  local length = #exif + 2
  return sub(jpeg, 1, 2) .. "\255\225" .. string.char(math.floor(length / 256), length % 256) .. exif .. sub(jpeg, 3)
end

-- The JPEG, its width and its height as it is shown. Nil when there is none.
function RawJpeg.largest(data)
  local best
  local at = 1
  while true do
    at = find(data, "\255\216\255", at, true)
    if not at then
      break
    end
    local last, width, height, hasExif = readJpeg(data, at)
    if last then
      if not best or width * height > best.width * best.height then
        best = { first = at, last = last, width = width, height = height, hasExif = hasExif }
      end
      at = last
    else
      at = at + 2
    end
  end
  if not best then
    return nil
  end

  local jpeg = sub(data, best.first, best.last)
  local way = orientation(data)
  if way and way > 1 and way <= 8 and not best.hasExif then
    jpeg = turned(jpeg, way)
    if way >= 5 then
      best.width, best.height = best.height, best.width
    end
  end
  return jpeg, best.width, best.height
end

return RawJpeg
