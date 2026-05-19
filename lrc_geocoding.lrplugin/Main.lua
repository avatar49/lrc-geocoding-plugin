--[[
  Main.lua
  GPX Geocoding plugin for Lightroom Classic.
  - Matches selected photos to GPX trackpoints by timestamp.
  - Writes GPS coordinates to photo metadata.
  - Optionally reverse geocodes via Nominatim and writes IPTC location fields.
--]]

local LrApplication    = import 'LrApplication'
local LrDialogs        = import 'LrDialogs'
local LrFileUtils      = import 'LrFileUtils'
local LrFunctionContext = import 'LrFunctionContext'
local LrPathUtils      = import 'LrPathUtils'
local LrProgressScope  = import 'LrProgressScope'
local LrTasks          = import 'LrTasks'
local LrView           = import 'LrView'
local LrBinding        = import 'LrBinding'

local GpxParser = require 'GpxParser'
local Geocoder  = require 'Geocoder'

-- ── Helpers ──────────────────────────────────────────────────────────────────

-- Convert Lightroom date (seconds since 2001-01-01) to Unix timestamp
local LR_EPOCH_OFFSET = 978307200  -- seconds between 1970-01-01 and 2001-01-01
local function lrDateToUnix(lrDate)
  return lrDate + LR_EPOCH_OFFSET
end

-- ── Main entry point ─────────────────────────────────────────────────────────

LrTasks.startAsyncTask(function()
  LrFunctionContext.callWithContext('GPX Geocoding', function(context)

    local catalog  = LrApplication.activeCatalog()
    local photos   = catalog:getTargetPhotos()

    if #photos == 0 then
      LrDialogs.message('GPX Geocoding', 'No photos selected. Please select photos in the Library module.', 'info')
      return
    end

    -- ── Auto-detect GPX in photo folder ──────────────────────────────────────
    local autoGpx = ''
    local firstPath = photos[1]:getRawMetadata('path')
    if firstPath then
      local folder = LrPathUtils.parent(firstPath)
      local entries = LrFileUtils.directoryEntries(folder)
      if entries then
        for entry in entries do
          if entry:lower():match('%.gpx$') then
            autoGpx = entry
            break
          end
        end
      end
    end

    -- ── Dialog ───────────────────────────────────────────────────────────────
    local f      = LrView.osFactory()
    local props  = LrBinding.makePropertyTable(context)

    props.gpxPath       = autoGpx
    props.gpxLabel      = autoGpx ~= '' and ('GPX: ' .. LrPathUtils.leafName(autoGpx)) or 'No GPX file selected'
    props.timeOffsetMin = '0'
    props.toleranceSec  = '30'
    props.mode          = 'sync'   -- 'sync' | 'syncAndGeocode' | 'geocodeOnly'

    local result = LrDialogs.presentModalDialog({
      title   = 'GPX Geocoding — ' .. #photos .. ' photo(s) selected',
      contents = f:column {
        bind_to_object = props,
        spacing = f:label_spacing(),

        -- GPX file row
        f:row {
          f:static_text { title = 'GPX file:', width = 90 },
          f:edit_field {
            value          = LrView.bind('gpxLabel'),
            width_in_chars = 35,
            enabled        = false,
          },
          f:push_button {
            title  = 'Browse…',
            action = function()
              local path = LrDialogs.runOpenPanel({
                title                = 'Select GPX File',
                canChooseFiles       = true,
                canChooseDirectories = false,
                allowsMultipleSelection = false,
                fileTypes            = { 'gpx', 'GPX' },
              })
              if path and path[1] then
                props.gpxPath  = path[1]
                props.gpxLabel = LrPathUtils.leafName(path[1])
              end
            end,
          },
        },

        -- Time offset
        f:row {
          f:static_text { title = 'Camera time offset (minutes):', width = 220 },
          f:edit_field  {
            value          = LrView.bind('timeOffsetMin'),
            width_in_chars = 6,
          },
          f:static_text { title = '(+ if camera was ahead of GPS clock)' },
        },

        -- Tolerance
        f:row {
          f:static_text { title = 'Match tolerance (seconds):', width = 220 },
          f:edit_field  {
            value          = LrView.bind('toleranceSec'),
            width_in_chars = 6,
          },
        },

        f:separator { fill_horizontal = 1 },

        -- Mode selection
        f:static_text { title = 'Action:', font = '<system/bold>' },

        f:row {
          f:radio_button {
            title         = 'Sync coordinates only',
            value         = LrView.bind('mode'),
            checked_value = 'sync',
          },
        },
        f:row {
          f:radio_button {
            title         = 'Sync coordinates + Reverse geocode',
            value         = LrView.bind('mode'),
            checked_value = 'syncAndGeocode',
          },
        },
        f:row {
          f:radio_button {
            title         = 'Reverse geocode only  (uses GPS coordinates already in photos)',
            value         = LrView.bind('mode'),
            checked_value = 'geocodeOnly',
          },
        },

        f:static_text {
          title           = 'Reverse geocode options require internet (Nominatim, 1 req/sec).\n'
                         .. '"Geocode only" does not need a GPX file.',
          height_in_lines = 2,
          text_color      = LrView.system_color and LrView.system_color('disabledControlText') or nil,
        },
      },

      actionVerb = 'Run',
      cancelVerb = 'Cancel',
    })

    if result == 'cancel' then return end

    local mode      = props.mode
    local doSync    = (mode == 'sync' or mode == 'syncAndGeocode')
    local doGeocode = (mode == 'syncAndGeocode' or mode == 'geocodeOnly')

    -- ── Validate inputs ───────────────────────────────────────────────────────
    local timeOffsetSec = (tonumber(props.timeOffsetMin) or 0) * 60
    local toleranceSec  = tonumber(props.toleranceSec) or 30

    local points
    if doSync then
      if props.gpxPath == '' then
        LrDialogs.message('GPX Geocoding', 'Please select a GPX file.', 'warning')
        return
      end

      -- ── Parse GPX ──────────────────────────────────────────────────────────
      local err
      points, err = GpxParser.parse(props.gpxPath)
      if not points then
        LrDialogs.message('GPX Geocoding', 'Failed to parse GPX:\n' .. (err or ''), 'critical')
        return
      end
    end

    -- ── Progress scope ────────────────────────────────────────────────────────
    local progress = LrProgressScope({
      title        = 'GPX Geocoding',
      functionContext = context,
    })
    progress:setCancelable(true)

    local matched   = 0
    local unmatched = 0
    local geocoded  = 0
    local errors    = {}

    for i, photo in ipairs(photos) do
      if progress:isCanceled() then break end

      progress:setPortionComplete(i - 1, #photos)
      progress:setCaption(string.format('Processing %d / %d…', i, #photos))

      if doSync then
        -- ── GPX coordinate sync ───────────────────────────────────────────────
        local lrDate = photo:getRawMetadata('dateTimeOriginal')
        if not lrDate then
          unmatched = unmatched + 1
          errors[#errors + 1] = LrPathUtils.leafName(photo:getFormattedMetadata('fileName')) .. ': no capture time'
        else
          local photoTs = lrDateToUnix(lrDate) - timeOffsetSec
          local pt, diff = GpxParser.nearest(points, photoTs, toleranceSec)

          if not pt then
            unmatched = unmatched + 1
            errors[#errors + 1] = string.format('%s: nearest point %.0fs away (tolerance %ds)',
              LrPathUtils.leafName(photo:getFormattedMetadata('fileName')), diff, toleranceSec)
          else
            local altitude = pt.ele
            if altitude == nil then
              altitude = Geocoder.getElevation(pt.lat, pt.lon)
            end

            catalog:withWriteAccessDo('Set GPS coordinates', function()
              photo:setRawMetadata('gps', {
                latitude  = pt.lat,
                longitude = pt.lon,
              })
              if altitude ~= nil then
                photo:setRawMetadata('gpsAltitude', altitude)
              end
            end)
            matched = matched + 1

            if doGeocode then
              local loc, geoErr = Geocoder.reverse(pt.lat, pt.lon)
              if loc then
                catalog:withWriteAccessDo('Set location metadata', function()
                  if loc.city        ~= '' then photo:setRawMetadata('city',           loc.city)        end
                  if loc.state       ~= '' then photo:setRawMetadata('stateProvince',  loc.state)       end
                  if loc.country     ~= '' then photo:setRawMetadata('country',        loc.country)     end
                  if loc.countryCode ~= '' then photo:setRawMetadata('isoCountryCode', loc.countryCode) end
                  if loc.sublocation ~= '' then photo:setRawMetadata('location',       loc.sublocation) end
                end)
                geocoded = geocoded + 1
              else
                errors[#errors + 1] = string.format('%s: reverse geocoding failed — %s',
                  LrPathUtils.leafName(photo:getFormattedMetadata('fileName')), geoErr or '')
              end
              LrTasks.sleep(1.0)
            end
          end
        end

      else
        -- ── Geocode only: use existing GPS coordinates in the photo ───────────
        local gps = photo:getRawMetadata('gps')
        if not gps or not gps.latitude or not gps.longitude then
          unmatched = unmatched + 1
          errors[#errors + 1] = LrPathUtils.leafName(photo:getFormattedMetadata('fileName')) .. ': no GPS coordinates in photo'
        else
          local loc, geoErr = Geocoder.reverse(gps.latitude, gps.longitude)
          if loc then
            catalog:withWriteAccessDo('Set location metadata', function()
              if loc.city        ~= '' then photo:setRawMetadata('city',           loc.city)        end
              if loc.state       ~= '' then photo:setRawMetadata('stateProvince',  loc.state)       end
              if loc.country     ~= '' then photo:setRawMetadata('country',        loc.country)     end
              if loc.countryCode ~= '' then photo:setRawMetadata('isoCountryCode', loc.countryCode) end
              if loc.sublocation ~= '' then photo:setRawMetadata('location',       loc.sublocation) end
            end)
            geocoded = geocoded + 1
            matched  = matched + 1
          else
            unmatched = unmatched + 1
            errors[#errors + 1] = string.format('%s: reverse geocoding failed — %s',
              LrPathUtils.leafName(photo:getFormattedMetadata('fileName')), geoErr or '')
          end
          LrTasks.sleep(1.0)
        end
      end
    end

    progress:done()

    -- ── Summary ───────────────────────────────────────────────────────────────
    local summary
    if mode == 'sync' then
      summary = string.format('%d photo(s) matched and updated.\n%d photo(s) not matched.', matched, unmatched)
    elseif mode == 'syncAndGeocode' then
      summary = string.format('%d photo(s) matched and updated.\n%d photo(s) not matched.\n%d photo(s) reverse geocoded.', matched, unmatched, geocoded)
    else
      summary = string.format('%d photo(s) reverse geocoded.\n%d photo(s) skipped (no GPS coordinates).', geocoded, unmatched)
    end

    if #errors > 0 then
      local maxShow = 10
      local shown = {}
      for j = 1, math.min(#errors, maxShow) do shown[#shown+1] = '• ' .. errors[j] end
      if #errors > maxShow then shown[#shown+1] = string.format('… and %d more.', #errors - maxShow) end
      summary = summary .. '\n\nWarnings:\n' .. table.concat(shown, '\n')
    end

    LrDialogs.message('GPX Geocoding — Done', summary, 'info')

  end)
end)
