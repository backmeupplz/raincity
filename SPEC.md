# Raincity Transit: spec

Open the app and it shows when the next bus, SkyTrain, SeaBus or West Coast Express leaves from the stops around you. Without location it shows a map and a search box. That is the whole product, so every platform keeps the same small scope and makes it fast and polished.

- Name: **Raincity Transit**. Domain: https://raincitytransit.com. Bundle/package id: `com.borodutch.raincity`.
- Platforms: web (`web/`, no build step), iOS + iPadOS (`ios/`, SwiftUI), Android phones, tablets and foldables (`android/`, Kotlin + Compose).
- Data: TransLink GTFS (static) and GTFS-realtime trip updates, cached by our backend (`server/`). Realtime covers buses only. Rail, SeaBus and WCE are scheduled times, which the UI must mark as such.
- Never use the TransLink name or logo as branding. TransLink's terms require this line to be shown prominently, e.g. at the bottom of the list and in About: **"Route and arrival data used in this product or service is provided by permission of TransLink."**

## API

Base URL: `https://raincitytransit.com`. JSON, gzip/br. Server time is under 5 ms per request, but the server is in Germany, so each request costs ~190 ms of network from Vancouver. Clients must never chain requests on the hot path, and must show cached or optimistic UI immediately.

Times are unix seconds. `now` is the server clock; compute "minutes away" as `round((t - now) / 60)` using the offset between `now` and the device clock, so a wrong device clock doesn't matter.

### `GET /api/nearby?lat=49.2827&lon=-123.1207`

The main screen in one request. Every line (route + direction) near the rider, each taken from the **nearest** stop that serves it, sorted nearest stop first, then by stop order of the server. Up to 3 departures per line in the next 90 minutes. Searches 500 m, widening to 1.5 km if there are fewer than 4 stops.

```json
{
  "now": 1797543483,
  "live": 1797543467,            // realtime feed timestamp, 0 if none
  "lines": [{
    "route": "2",                 // label for the badge; rail uses the line name ("Expo Line")
    "long": "Macdonald",
    "kind": "bus",                // bus | rail | ferry | commuter
    "color": "#2B3440", "text": "#FFFFFF",   // badge colours
    "headsign": "Burrard Station",
    "deps": [{"t": 1797543593, "live": true, "delay": -60}],  // delay = seconds vs schedule
    "stop": {"id": "30", "code": "50030", "name": "Northbound Burrard St @ Robson St",
             "lat": 49.283593, "lon": -123.12214, "kind": "bus", "dist": 144}
  }],
  "stops": [{"id": "4882", "code": "54830", "name": "Southbound Howe St @ W Georgia St",
             "lat": 49.282906, "lon": -123.119595, "kind": "bus", "dist": 83,
             "routes": ["14", "4", "7"]}]
}
```

`stops` lists, nearest first, only the places at least one of `lines` leaves from (every nearby place when `lines` is empty), so `stops[0]` is the right name for "Near …".

### `GET /api/stops/{id}`

One stop (or station: platform ids resolve to their station), all of its lines, up to 5 departures each in the next 3 hours, soonest line first. Same `line` shape without `stop`. Response: `{now, live, stop: {id, code, name, lat, lon, kind, routes}, lines: [...]}`. 404 `{"error": "unknown stop"}`.

### `GET /api/search?q=burrard[&lat=..&lon=..]`

Stops by 5-digit stop number (exact), name prefix, all words in the name, number prefix, then route served. Up to 25, nearest first within a rank when lat/lon are given (then `dist` is set). Response: `{stops: [stop]}`.

### `GET /api/stops`

Every stop/station for the map: `{version, stops: [[id, name, lat, lon, kind], ...]}` (~8,800 rows, ~120 KB gzipped). ETag + `max-age=3600`; cache it on disk and send `If-None-Match`.

### `GET /api/health`

`{version, stops, trips, realtime_age, realtime_trips}`.

## Screens

### 1. Nearby (home)

- Opens straight into the list. Ask for location on first launch with one sentence of context. While waiting for a fix, show the last cached nearby result (persisted) dimmed with "Updating…", never a spinner on an empty screen.
- Use a coarse/last-known fix first and refine; re-request `/api/nearby` when the rider moves >75 m.
- Refresh every 20 s while visible, pull-to-refresh, and on return to foreground. Countdown minutes recompute every 10 s locally between fetches.
- Header: wordmark "Raincity" (left), map button (right; it becomes a list button on the map; one-pane windows only, since two panes already show the map; it opens the map without the keyboard). Under it, the search field, always visible on the list and on the map. Under that, one muted line: "Near Howe St & W Georgia St" (the nearest stop's name with its direction word dropped) and "Live · updated 12 s ago" or "Scheduled times" when `live` is 0.
- **Line row** (the core element, ~72 pt tall):
  - left: route badge, a rounded rectangle (radius 8) in `color` with `text` colour, bold, min-width 44. Rail badges use the short form: "Expo", "Millennium", "Canada", "WCE"; SeaBus "SeaBus".
  - middle: headsign as the title (17 pt semibold, one line, truncated); below it the stop name and distance, muted 13 pt ("Burrard St @ Robson St · 144 m"; drop the "Northbound " etc. prefix and show the direction as an arrow glyph only if useful).
  - right: the first departure large (28 pt, tabular figures) with "min" small under it, or "Now" under 1 minute; then the next two as small muted text ("8, 15 min"). Live times use the accent colour plus a small static live glyph (two short arcs, like a signal); scheduled times are the normal ink colour with no glyph. No pulsing or blinking anywhere.
- Tap a row → Stop screen for its stop.
- Empty state (no lines within 1.5 km, e.g. outside Metro Vancouver): "No stops near you" + a button that opens the map.
- Bottom of the list: the TransLink attribution line, muted, 12 pt.

### 2. Map + search (shown when location is denied/unavailable, and from the map button)

- Full-screen map centred on downtown Vancouver (49.2827, -123.1207, zoom 13) or on the rider. Stop pins from `/api/stops`, bus and rail in one style: an accent ring on a surface fill, rail stations bigger with a thicker ring. Both show at every zoom, so bus stops are visible without location at the default zoom 13; bus dots shrink at low zoom (about 2 px radius at 10–13, 6 px at 17) so the map stays readable. The selected stop is a filled accent dot.
- Floating search field at the top (the same field as on Nearby): debounced 150 ms, `/api/search`, results list replaces the map content while typing. Row: stop name, "Stop 50030 · 2, 44, 99", distance if known.
- Tap a pin or a result → Stop screen.
- If location is denied, show a slim banner "Turn on location to see what's near you" with a button to the system settings.

### 3. Stop

- Title: stop name; subtitle "Stop 50030" (bus) or the lines served (station). A small map snippet is optional.
- Lines at this stop in rows as on Nearby (without the stop line under the headsign), up to 5 times each: big first time, then the rest small.
- Refresh every 20 s while visible. Share button shares `https://raincitytransit.com/s/{id}`.
- Deep link: `https://raincitytransit.com/s/{id}` opens this screen (web route; universal/app links later).

### Wide layouts (tablets, iPad, foldables open, desktop web ≥ 840 px)

Two panes: list (Nearby, or search results) on the left at 380–420 px, map on the right showing the rider, nearby stops and the selected stop highlighted. Selecting a row selects the stop on the map and shows the Stop pane in place of the list, with back. State (selected stop, search text, scroll) survives rotation, folding and split view.

### Feedback

- *Send feedback* opens the system mail composer on a `mailto:` link to support@borodutch.com, percent-encoded, with the subject `Raincity Transit feedback (<platform> <version>)` (platform `iPhone`, `iPad`, `Android` or `Web`; the web app has no version, so `Raincity Transit feedback (Web)`). The body is two empty lines to write in, then `--` and one line each for `App` (name, platform, version and build), `System` (OS and version; on the web the browser and OS), `Device` (the hardware model, never the device's name; apps only) and `Language`. Nothing else: never the location, stops, searches or the page URL.
- With no mail app (Android without an `ACTION_SENDTO` handler, iOS when `mailto:` doesn't open), the address, subject and details go on the clipboard and a toast says so. A web page can't tell whether a mail app took the link, so the web app follows it in place (a native mail app taking it doesn't unload the page; a web mail handler such as Gmail takes the tab) and always shows a toast that offers *Copy*.
- Where: a speech-bubble *Send feedback* button in the Nearby header, left of the map button, in every window size (so the list column of a two-pane layout too); in the search field's empty trailing slot when the map + search screen is home (location off); in the header of the first-launch location screen (Android; on iOS that screen sits under the Nearby header); and a *Send feedback* link first in the attribution footer. The web app has it in the header on every screen and in the footer.

## Design

- Calm, signage-like, high contrast. No emoji, no gradients, no cards-around-everything, no uppercase eyebrow labels, no drop-shadow stacks. Rows separated by hairlines. Generous 16 px side margins.
- Font: **Atkinson Hyperlegible Next** (OFL; Google Fonts) for everything, tabular figures for times. Bundle it in the apps.
- Colours (tokens, same names everywhere):

| token | light | dark |
|---|---|---|
| `bg` | `#F7F8FA` | `#0C1016` |
| `surface` | `#FFFFFF` | `#151B23` |
| `ink` | `#0E1722` | `#E9EEF4` |
| `muted` | `#5B6676` | `#98A3B3` |
| `line` (hairline) | `#E3E7ED` | `#232B36` |
| `accent` (live, links, rail ring) | `#0A7C86` | `#3CC6CF` |

  Text contrast ≥ 4.5:1 in both themes. The accent is never a background behind text.
- Follow the system light/dark setting.
- Touch targets ≥ 44 pt. Dynamic Type / font scaling supported (rows grow).
- Motion: only short fades/slides (≤ 200 ms) for navigation and when times update. Respect Reduce Motion.

## Platform notes

- **iOS:** SwiftUI, iOS 17+, universal (`TARGETED_DEVICE_FAMILY = "1,2"`), all orientations, iPad multitasking, iPhone Duo (both displays; state survives folding). MapKit for maps. Core Location "when in use". No third-party dependencies.
- **Android:** Kotlin, Compose, minSdk 26, window size classes (compact = single pane; medium/expanded = two panes), no orientation lock, state survives fold/rotation (`rememberSaveable`/ViewModel). Maps: MapLibre Native with the OpenFreeMap style `https://tiles.openfreemap.org/styles/positron` (dark: `https://tiles.openfreemap.org/styles/dark`) and attribution shown. Fused location is not required; use `LocationManager` so there's no Play Services dependency (F-Droid friendly).
- **Web:** plain HTML/CSS/JS modules, no framework, no build. MapLibre GL JS from a pinned CDN version, loaded only when the map is first shown. OpenFreeMap styles as above. Installable PWA (manifest + service worker caching the shell and `/api/stops`).
