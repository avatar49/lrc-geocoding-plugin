# LRC GPX Geocoding Plugin

Lightroom Classic plugin that matches selected photos to a GPX track by timestamp, writes GPS coordinates, altitude, and optionally reverse geocodes via Nominatim (OpenStreetMap).

## Features

- Auto-detects GPX file in the same folder as selected photos
- Matches photos to nearest trackpoint by timestamp
- Writes GPS coordinates and altitude to photo metadata
- Reverse geocodes via Nominatim (free, no API key): city, state, country, neighbourhood, road
- Configurable camera time offset (for clock drift) and match tolerance

## Installation

1. In Lightroom Classic → **File → Plug-in Manager**
2. Click **Add** and navigate to `lrc_geocoding.lrplugin`
3. The menu item appears under **File → Plug-in Extras → GPX Geocoding…**

## Assigning a Keyboard Shortcut (macOS)

1. **System Settings → Keyboard → Keyboard Shortcuts → App Shortcuts**
2. Click **+**
3. Application: **Adobe Lightroom Classic**
4. Menu Title: type **three spaces** followed by `GPX Geocoding…`
   - The `…` ellipsis character: copy from here → `…` (not three dots)
   - Full entry: `   GPX Geocoding…`
5. Press your desired key combination
6. Click **Done**

> The three leading spaces are required because Lightroom Classic nests plugin items in the menu and macOS needs them to match the full menu path.

## Usage

1. Select photos in the Library module
2. **File → Plug-in Extras → GPX Geocoding…** (or your keyboard shortcut)
3. The GPX file is auto-filled if one exists in the photo folder — or click Browse
4. Set camera time offset if your camera clock was out of sync with the GPS
5. Set match tolerance (default 30 seconds)
6. Choose:
   - **Sync Coordinates** — writes GPS + altitude only
   - **Sync + Reverse Geocode** — also adds city, country, neighbourhood, road (1 req/sec)

## Notes

- Reverse geocoding uses [Nominatim](https://nominatim.openstreetmap.org/) — free, no API key, requires internet
- Rate limited to 1 request per second per Nominatim's terms of use
- Altitude is read from GPX `<ele>` tags if present, otherwise fetched from Open-Elevation API
