--[[
  GpxParser.lua
  Parses a GPX file and returns a list of trackpoints sorted by time.
  Each trackpoint: { lat, lon, time }  where time is a Unix timestamp (seconds).
--]]

local GpxParser = {}

-- Parse ISO 8601 UTC timestamp → Unix seconds
-- Handles: 2024-03-15T10:30:00Z  and  2024-03-15T10:30:00.000Z
local function parseIso8601(s)
  if not s then return nil end
  local yr, mo, dy, hr, mi, se =
    s:match('(%d%d%d%d)-(%d%d)-(%d%d)T(%d%d):(%d%d):(%d%d)')
  if not yr then return nil end

  -- LrDate.timeFromComponents works in local time, so we use a manual approach.
  -- We convert to Unix epoch via the Julian Day Number method (UTC).
  yr, mo, dy = tonumber(yr), tonumber(mo), tonumber(dy)
  hr, mi, se = tonumber(hr), tonumber(mi), tonumber(se)

  -- Days since Unix epoch (1970-01-01) using Julian Day Number
  local a = math.floor((14 - mo) / 12)
  local y = yr + 4800 - a
  local m = mo + 12 * a - 3
  local jdn = dy + math.floor((153 * m + 2) / 5) + 365 * y
            + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) - 32045
  local unixDays = jdn - 2440588  -- JDN of 1970-01-01
  return unixDays * 86400 + hr * 3600 + mi * 60 + se
end

function GpxParser.parse(filePath)
  local f = io.open(filePath, 'r')
  if not f then return nil, 'Cannot open GPX file: ' .. filePath end
  local content = f:read('*a')
  f:close()

  local points = {}

  -- Normalise line endings, flatten to single line for reliable pattern matching
  content = content:gsub('\r\n', ' '):gsub('\r', ' '):gsub('\n', ' ')
  for block in content:gmatch('<trkpt(.-)</trkpt>') do
    local lat    = block:match('lat="([%-%.%d]+)"')
    local lon    = block:match('lon="([%-%.%d]+)"')
    local time   = block:match('<time>(.-)</time>')
    local ele    = block:match('<ele>(.-)</ele>')
    local magvar = block:match('<magvar>(.-)</magvar>') or block:match('<course>(.-)</course>')
    local ts     = parseIso8601(time)
    if lat and lon and ts then
      points[#points + 1] = {
        lat  = tonumber(lat),
        lon  = tonumber(lon),
        time = ts,
        ele  = tonumber(ele),
        dir  = tonumber(magvar),
      }
    end
  end

  if #points == 0 then
    return nil, 'No trackpoints found in GPX file.'
  end

  -- Sort by time (should already be sorted but be safe)
  table.sort(points, function(a, b) return a.time < b.time end)

  return points, nil
end

-- Find the nearest trackpoint to a given Unix timestamp.
-- Returns the trackpoint or nil if the nearest is farther than toleranceSecs.
function GpxParser.nearest(points, ts, toleranceSecs)
  local best, bestDiff = nil, math.huge
  for _, pt in ipairs(points) do
    local diff = math.abs(pt.time - ts)
    if diff < bestDiff then
      bestDiff = diff
      best = pt
    end
  end
  if best and bestDiff <= toleranceSecs then
    return best, bestDiff
  end
  return nil, bestDiff
end

return GpxParser
