-- A test on its own: can we get a version without the member's edits, and never
-- touch those edits? It saves the camera's own JPEG from inside the raw file to
-- the desktop. Nothing is sent, and the catalog isn't changed.

local LrApplication = import "LrApplication"
local LrDialogs = import "LrDialogs"
local LrFileUtils = import "LrFileUtils"
local LrFunctionContext = import "LrFunctionContext"
local LrPathUtils = import "LrPathUtils"
local LrShell = import "LrShell"

local RawJpeg = require "RawJpeg"
local Selection = require "Selection"

local function read(path)
  local file, problem = io.open(path, "rb")
  if not file then
    return nil, problem
  end
  local data = file:read("*a")
  file:close()
  return data
end

LrFunctionContext.postAsyncTaskWithContext("Save the camera's version", function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)

  local photo = Selection.onePhotograph(LrApplication.activeCatalog())
  if not photo then
    return
  end
  -- Lightroom can rewrite the JPEG in a DNG with the member's edits in it.
  if photo:getRawMetadata("fileFormat") ~= "RAW" then
    LrDialogs.message(
      "Select a camera raw file",
      "This test needs the original raw file, like a NEF, CR3 or ARW. A DNG, TIFF or JPEG can have edits in it already.",
      "info"
    )
    return
  end
  local path = photo:getRawMetadata("path")
  if not LrFileUtils.exists(path) then
    LrDialogs.message("The raw file isn't available", "Is the drive it's on connected?", "warning")
    return
  end

  local data, problem = read(path)
  if not data then
    LrDialogs.message("The raw file couldn't be read", problem, "warning")
    return
  end
  local jpeg, width, height = RawJpeg.largest(data)
  if not jpeg then
    LrDialogs.message("No JPEG found", "This camera's raw files don't seem to have one inside.", "warning")
    return
  end

  local name = LrPathUtils.removeExtension(LrPathUtils.leafName(path)) .. "-camera.jpg"
  local target = LrFileUtils.chooseUniqueFileName(
    LrPathUtils.child(LrPathUtils.getStandardFilePath("desktop"), name)
  )
  local file
  file, problem = io.open(target, "wb")
  if not file then
    LrDialogs.message("The file couldn't be saved", problem, "warning")
    return
  end
  file:write(jpeg)
  file:close()

  LrShell.revealInShell(target)
  LrDialogs.message(
    "Saved to your desktop",
    string.format("%s, %d × %d pixels. This is the camera's own JPEG, without your edits.", LrPathUtils.leafName(target), width, height),
    "info"
  )
end)
