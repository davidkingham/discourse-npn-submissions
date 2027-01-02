-- lua5.1 lightroom/test/run.lua, from anywhere.

local here = arg[0]:match("^(.*)/[^/]*$") or "."
local plugin = here .. "/../npn.lrplugin/"
package.path = plugin .. "?.lua;" .. package.path

local function check(name, ok)
  print((ok and "ok    " or "FAILED ") .. name)
  if not ok then
    os.exit(1)
  end
end

-- What the stand-ins saw, and how they answer.
local seen, answers

local function reset(changes)
  seen = { messages = {}, gets = 0, deleted = {} }
  answers = { confirm = "ok", selected = 1, format = "RAW", opensAfter = 2, postStatus = 200, cancelAfter = nil }
  for key, value in pairs(changes or {}) do
    answers[key] = value
  end
end

local photo = {
  getRawMetadata = function(_, key)
    return key == "fileFormat" and answers.format or nil
  end,
  getFormattedMetadata = function(_, key)
    return ({ title = "Heron at dawn", keywordTagsForExport = "Birds, Black and White" })[key]
  end,
}

local modules = {
  LrApplication = {
    activeCatalog = function()
      return {
        getTargetPhoto = function()
          return answers.selected > 0 and photo or nil
        end,
        getTargetPhotos = function()
          local all = {}
          -- As in Lightroom: nothing selected means the whole filmstrip.
          for i = 1, answers.selected > 0 and answers.selected or 40 do
            all[i] = photo
          end
          return all
        end,
      }
    end,
  },
  LrDialogs = {
    attachErrorDialogToFunctionContext = function() end,
    confirm = function(_, info)
      seen.asked = info
      return answers.confirm
    end,
    message = function(title)
      seen.messages[#seen.messages + 1] = title
    end,
  },
  LrDigest = {
    SHA256 = {
      digest = function(bytes)
        check("the code comes from 32 random bytes", #bytes == 32)
        return string.rep("AB", 32)
      end,
    },
  },
  LrExportSession = function(params)
    seen.export = params
    return {
      renditions = function()
        return ipairs({
          {
            waitForRender = function()
              if answers.exportProblem then
                return false, answers.exportProblem
              end
              return true, "/tmp/heron.jpg"
            end,
          },
        })
      end,
    }
  end,
  LrFileUtils = {
    exists = function()
      return true
    end,
    delete = function(path)
      seen.deleted[#seen.deleted + 1] = path
    end,
  },
  LrFunctionContext = {
    postAsyncTaskWithContext = function(_, run)
      local cleanups = {}
      run({
        addCleanupHandler = function(_, handler)
          cleanups[#cleanups + 1] = handler
        end,
      })
      for _, handler in ipairs(cleanups) do
        handler()
      end
    end,
  },
  LrHttp = {
    openUrlInBrowser = function(url)
      seen.url = url
    end,
    get = function(url)
      seen.gets = seen.gets + 1
      seen.getUrl = url
      local open = seen.gets > answers.opensAfter
      return '{"open":' .. tostring(open) .. "}", { status = 200 }
    end,
    postMultipart = function(url, parts)
      seen.post = { url = url }
      for _, part in ipairs(parts) do
        seen.post[part.name] = part.value or part.filePath
      end
      return "{}", { status = answers.postStatus }
    end,
  },
  LrPathUtils = {
    leafName = function(path)
      return path:match("[^/]*$")
    end,
  },
  LrProgressScope = function()
    return {
      setCancelable = function() end,
      setCaption = function() end,
      done = function() end,
      isCanceled = function()
        return answers.cancelAfter ~= nil and seen.gets >= answers.cancelAfter
      end,
    }
  end,
  LrTasks = { sleep = function() end },
}

function import(name)
  return assert(modules[name], "no stand-in for " .. name)
end

local function send(changes)
  reset(changes)
  dofile(plugin .. "SendToNpn.lua")
end

local code = string.rep("ab", 32)
local forum = "https://community.naturephotographers.network"

send()
check("opens the form with the code", seen.url == forum .. "/submit?type=image&lightroom=" .. code)
check("waits until the form asks", seen.gets == 3)
check("asks about the same code", seen.getUrl == forum .. "/npn-submissions/lightroom/" .. code .. "/open.json")
check("sends to the same code", seen.post.url == forum .. "/npn-submissions/lightroom/" .. code .. "/photograph.json")
check("sends the file", seen.post.file == "/tmp/heron.jpg")
check("sends title and keywords", seen.post.title == "Heron at dawn" and seen.post.keywords == "Birds, Black and White")
check("removes the exported file", seen.deleted[1] == "/tmp/heron.jpg")
check("says nothing when it worked", #seen.messages == 0)
check("leaves the location out", seen.export.exportSettings.LR_removeLocationMetadata == true)

send({ confirm = "other" })
check("weekly challenge", seen.url:find("type=weekly_challenge", 1, true) ~= nil)

send({ confirm = "cancel" })
check("cancel does nothing", not seen.export and not seen.url)

send({ selected = 0 })
check("nothing selected", seen.messages[1] == "Select one photograph" and not seen.asked)

send({ selected = 2 })
check("two selected", seen.messages[1] == "Select one photograph" and not seen.asked)

send({ exportProblem = "Disk full" })
check("a failed export opens no form", seen.messages[1] == "The photograph couldn't be exported" and not seen.url)

send({ opensAfter = 1000 })
check("gives up when the form never asks", seen.messages[1] == "The photograph didn't reach NPN" and not seen.post)

send({ opensAfter = 1000, cancelAfter = 3 })
check("canceling while it waits is quiet", #seen.messages == 0 and not seen.post and #seen.deleted == 1)

send({ postStatus = 422 })
check("a refusal is told", seen.messages[1] == "The photograph didn't reach NPN")

-- RawJpeg, with a made-up raw file: a small preview, a lossless JPEG as Canon's
-- raw data is, and a large preview, in a file that says it was held upright.
local RawJpeg = require("RawJpeg")

local function jpeg(frame, width, height)
  local function two(n)
    return string.char(math.floor(n / 256), n % 256)
  end
  return "\255\216\255" .. string.char(frame) .. "\0\11\8" .. two(height) .. two(width) .. "\1\1\17\0"
    .. "\255\218\0\8\1\1\0\0\63\0" .. "ab\255\0cd\255\208ef" .. "\255\217"
end

local function raw(way)
  return "MM\0\42\0\0\0\8\0\1\1\18\0\3\0\0\0\1\0" .. string.char(way) .. "\0\0\0\0\0\0"
    .. jpeg(0xC0, 160, 120) .. "\255\216\255 noise" .. jpeg(0xC3, 8000, 6000) .. jpeg(0xC0, 6000, 4000) .. "rest"
end

local found, width, height = RawJpeg.largest(raw(1))
check("finds the largest JPEG", found == jpeg(0xC0, 6000, 4000) and width == 6000 and height == 4000)

found, width, height = RawJpeg.largest(raw(8))
check("turns it upright", width == 4000 and height == 6000 and found:find("Exif\0\0MM", 1, true) ~= nil)

check("no JPEG", RawJpeg.largest("nothing here \255\216\255") == nil)
print("All passed")
