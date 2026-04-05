--[[
  Geocoder.lua
  Reverse geocoding via Nominatim (OpenStreetMap). Free, no API key required.
  Rate limit: 1 request per second — enforced by the caller.
--]]

local LrHttp = import 'LrHttp'

local Geocoder = {}

local NOMINATIM_URL  = 'https://nominatim.openstreetmap.org/reverse'
local ELEVATION_URL  = 'https://api.open-elevation.com/api/v1/lookup'
local USER_AGENT     = 'LightroomGpxGeocoding/1.0 (personal use)'

-- Extract a JSON string value by key from a raw JSON string
local function jsonStr(s, key)
  return s:match('"' .. key .. '"%s*:%s*"([^"]*)"') or ''
end

-- Returns a table with location fields or nil + error string.
function Geocoder.reverse(lat, lon)
  local url = string.format(
    '%s?format=jsonv2&lat=%.7f&lon=%.7f&zoom=16&addressdetails=1',
    NOMINATIM_URL, lat, lon
  )

  local result, _ = LrHttp.get(url, {
    { field = 'User-Agent', value = USER_AGENT },
    { field = 'Accept-Language', value = 'en' },
  })

  if not result or result == '' then
    return nil, 'Network error contacting Nominatim'
  end

  -- Parse fields we need directly from the JSON string
  local city = jsonStr(result, 'city')
  if city == '' then city = jsonStr(result, 'town') end
  if city == '' then city = jsonStr(result, 'village') end
  if city == '' then city = jsonStr(result, 'hamlet') end

  local countryCode = jsonStr(result, 'country_code'):upper()

  local neighbourhood = jsonStr(result, 'neighbourhood')
  if neighbourhood == '' then neighbourhood = jsonStr(result, 'suburb') end
  if neighbourhood == '' then neighbourhood = jsonStr(result, 'quarter') end

  local road = jsonStr(result, 'road')

  local sublocation = neighbourhood
  if sublocation ~= '' and road ~= '' then
    sublocation = sublocation .. ', ' .. road
  elseif road ~= '' then
    sublocation = road
  end

  return {
    city        = city,
    state       = jsonStr(result, 'state'),
    country     = jsonStr(result, 'country'),
    countryCode = countryCode,
    sublocation = sublocation,
    displayName = jsonStr(result, 'display_name'),
  }
end

-- Get elevation from Open-Elevation API (fallback when GPX has no <ele>)
function Geocoder.getElevation(lat, lon)
  local url = string.format(
    '%s?locations=%.7f,%.7f',
    ELEVATION_URL, lat, lon
  )
  local result, _ = LrHttp.get(url, {
    { field = 'User-Agent', value = USER_AGENT },
  })
  if not result or result == '' then return nil end
  -- Response: {"results":[{"latitude":...,"longitude":...,"elevation":123}]}
  local elev = result:match('"elevation"%s*:%s*([%-%.%d]+)')
  return tonumber(elev)
end

return Geocoder
