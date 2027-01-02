-- The form in the browser is signed in, and Lightroom isn't. So the form tells
-- the forum that it waits for a photograph under this code, and only then does
-- the forum take one from here.

local LrHttp = import "LrHttp"
local LrPathUtils = import "LrPathUtils"

local Handoff = {}

Handoff.FORUM = "https://community.naturephotographers.network"

-- Time enough to sign in first.
local TRIES = 150
local SECONDS_BETWEEN = 2

local function address(code)
  return Handoff.FORUM .. "/npn-submissions/lightroom/" .. code
end

function Handoff.formUrl(form, code)
  return Handoff.FORUM .. "/submit?type=" .. form .. "&lightroom=" .. code
end

local function formIsOpen(code)
  local body, headers = LrHttp.get(address(code) .. "/open.json")
  return body and headers and headers.status == 200 and string.find(body, '"open":true', 1, true)
end

-- True, or nil and what went wrong. Nil alone when the member canceled.
function Handoff.send(code, path, title, keywords, steps)
  local tries = 0
  while not formIsOpen(code) do
    tries = tries + 1
    if tries == TRIES then
      return nil,
        "The form in your browser never asked for it. Check that you're signed in to NPN there, then send it again."
    end
    steps.pause(SECONDS_BETWEEN)
    if steps.canceled() then
      return nil
    end
  end

  steps.sending()
  local body, headers = LrHttp.postMultipart(address(code) .. "/photograph.json", {
    { name = "title", value = title },
    { name = "keywords", value = keywords },
    {
      name = "file",
      fileName = LrPathUtils.leafName(path),
      filePath = path,
      contentType = "image/jpeg",
    },
  })
  local status = headers and headers.status
  if body and status == 200 then
    return true
  end
  return nil, "The forum answered with " .. (status and tostring(status) or "nothing") .. ". Try sending it again."
end

return Handoff
