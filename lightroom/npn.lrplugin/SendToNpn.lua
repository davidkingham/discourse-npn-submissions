-- Exports the selected photograph, opens the submission form in the browser and
-- hands the photograph to it. README.md in the folder above says how.

local LrApplication = import "LrApplication"
local LrDialogs = import "LrDialogs"
local LrFunctionContext = import "LrFunctionContext"
local LrHttp = import "LrHttp"
local LrProgressScope = import "LrProgressScope"
local LrTasks = import "LrTasks"

local Code = require "Code"
local Handoff = require "Handoff"
local Jpeg = require "Jpeg"
local Selection = require "Selection"

local FORMS = { ok = "image", other = "weekly_challenge" }

local function chooseForm(title, keywords)
  local lines = {
    "Title: " .. (title ~= "" and title or "none yet, you can add it in the form"),
    "Keywords: " .. (keywords ~= "" and keywords or "none"),
    "",
    "The form opens in your browser with the photograph in it. Nothing is posted until you submit it there.",
  }
  local answer = LrDialogs.confirm(
    "Send this photograph to NPN?",
    table.concat(lines, "\n"),
    "Image for Critique",
    "Cancel",
    "Weekly Challenge"
  )
  return FORMS[answer]
end

LrFunctionContext.postAsyncTaskWithContext("Send to NPN", function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)

  local photo = Selection.onePhotograph(LrApplication.activeCatalog())
  if not photo then
    return
  end
  local title = photo:getFormattedMetadata("title") or ""
  -- Only what the member lets Lightroom export, without parent keywords they hid.
  local keywords = photo:getFormattedMetadata("keywordTagsForExport") or ""
  local form = chooseForm(title, keywords)
  if not form then
    return
  end

  local progress = LrProgressScope({
    title = "Sending to NPN",
    functionContext = context,
  })
  progress:setCancelable(true)

  progress:setCaption("Exporting the photograph")
  local path, problem = Jpeg.export(photo)
  if not path then
    LrDialogs.message("The photograph couldn't be exported", problem, "warning")
    return
  end
  context:addCleanupHandler(function()
    Jpeg.discard(path)
  end)
  if progress:isCanceled() then
    return
  end

  local code = Code.new()
  LrHttp.openUrlInBrowser(Handoff.formUrl(form, code))

  progress:setCaption("Waiting for the form in your browser")
  local sent
  sent, problem = Handoff.send(code, path, title, keywords, {
    canceled = function()
      return progress:isCanceled()
    end,
    sending = function()
      progress:setCaption("Sending the photograph")
    end,
    pause = LrTasks.sleep,
  })
  progress:done()
  if not sent and problem then
    LrDialogs.message("The photograph didn't reach NPN", problem, "warning")
  end
end)
