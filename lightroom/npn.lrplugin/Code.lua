local LrDigest = import "LrDigest"

local Code = {}

-- Whoever knows the code can put a photograph in the form that waits for it, so
-- it has to be impossible to guess. math.random isn't good enough.
local function randomBytes()
  local file = WIN_ENV and nil or io.open("/dev/urandom", "rb")
  if file then
    local bytes = file:read(32)
    file:close()
    return bytes
  end
  local LrUUID = import "LrUUID"
  return LrUUID.generateUUID() .. LrUUID.generateUUID()
end

-- 64 characters, 0-9 and a-f.
function Code.new()
  return string.lower(LrDigest.SHA256.digest(randomBytes()))
end

return Code
