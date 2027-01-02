local LrDialogs = import "LrDialogs"

local Selection = {}

-- The one selected photograph, or nil after telling the member what to select.
function Selection.onePhotograph(catalog)
  -- With nothing selected, getTargetPhotos() is the whole filmstrip, and
  -- getTargetPhoto() is nil.
  local photo = catalog:getTargetPhoto()
  if not photo or #catalog:getTargetPhotos() > 1 then
    LrDialogs.message("Select one photograph", "This test sends one photograph at a time.", "info")
    return nil
  end
  if photo:getRawMetadata("fileFormat") == "VIDEO" then
    LrDialogs.message("That's a video", "Select a photograph instead.", "info")
    return nil
  end
  return photo
end

return Selection
