local LrExportSession = import "LrExportSession"
local LrFileUtils = import "LrFileUtils"

local Jpeg = {}

-- What the form asks for: sRGB, 2000 pixels on the long edge, quality around 70.
Jpeg.SETTINGS = {
  LR_export_destinationType = "tempFolder",
  LR_export_useSubfolder = false,
  LR_collisionHandling = "rename",
  LR_reimportExportedPhoto = false,
  LR_export_postProcessing = "doNothing",
  LR_renamingTokensOn = false,
  LR_format = "JPEG",
  LR_jpeg_quality = 0.7,
  LR_jpeg_useLimitSize = false,
  LR_export_colorSpace = "sRGB",
  LR_size_doConstrain = true,
  LR_size_resizeType = "longEdge",
  LR_size_units = "pixels",
  LR_size_maxWidth = 2000,
  LR_size_maxHeight = 2000,
  LR_size_doNotEnlarge = true,
  LR_outputSharpeningOn = true,
  LR_outputSharpeningMedia = "screen",
  LR_outputSharpeningLevel = 2,
  LR_useWatermark = false,
  -- The form reads the camera and the exposure from the file.
  LR_embeddedMetadataOption = "all",
  LR_removeLocationMetadata = true,
  LR_removeFaceMetadata = true,
}

-- The path of the exported file, or nil and what went wrong.
function Jpeg.export(photo)
  local session = LrExportSession({
    photosToExport = { photo },
    exportSettings = Jpeg.SETTINGS,
  })
  for _, rendition in session:renditions() do
    local done, pathOrProblem = rendition:waitForRender()
    if done then
      return pathOrProblem
    end
    return nil, pathOrProblem
  end
  return nil, "Lightroom didn't export anything."
end

function Jpeg.discard(path)
  if LrFileUtils.exists(path) then
    LrFileUtils.delete(path)
  end
end

return Jpeg
