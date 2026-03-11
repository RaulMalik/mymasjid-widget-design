![Widget Sizes](images/banner.png)

An iOS app and widget for displaying live prayer times from your local mosque. The app lets you pick any mosque registered on [my-masjid.com](https://time.my-masjid.com) through a map-based interface, and the widget shows a live countdown to the next prayer directly on your Home Screen or Lock Screen.

Built with SwiftUI, MapKit, and WidgetKit. Supports iOS 26 Liquid Glass.

![Widget Sizes](images/widgets_overview.png)

## Features

- Map-based mosque selector with country, city, and mosque drill-down
- Full-screen prayer timetable view loaded from the mosque's own web page
- Live countdown timer that switches instantly when a prayer time is reached
- Adhan and iqamah times for Fajr, Dhuhr, Asr, Maghrib, and Isha
- Automatic Jummah handling on Fridays (replaces Dhuhr with the mosque's Friday time)
- Per-prayer gradient themes that change based on which prayer is next
- 12-hour and 24-hour time format support (pulled from the mosque's own settings)
- Offline caching so the widget does not hit the API on every refresh
- iOS 26 accented rendering mode support for Clear and Tinted home screen styles
- Six widget families: small, medium, large, plus three Lock Screen variants

## The App

| Map View | Mosque Selection | Timetable |
|----------|-----------------|-----------|
| ![Map](images/app_map.png) | ![Selection](images/app_selection.png) | ![Timetable](images/app_timetable.png) |

The companion app is a full-screen map with a bottom sheet for mosque selection. The flow is:

1. Pick a country from the dropdown. This fetches the list of cities for that country.
2. Pick a city. This fetches all mosques registered in that city.
3. Tap a mosque from the list. The map zooms to its geocoded location and drops a pin.

Once a mosque is selected, its GUID is saved to the shared App Group container. The widget picks it up on its next timeline refresh. You can also tap "Show Timings" to open a full-screen web view of the mosque's official timetable page from my-masjid.com.

The timetable view uses a WKWebView with auto-scaling. It injects a viewport meta tag and then measures the content height after render. If the content is taller than the screen, it scales down using `pageZoom` (clamped to a minimum of 60%) so the full timetable fits without scrolling.

## Widget Variants

### Home Screen

| Small | Medium | Large |
|-------|--------|-------|
| ![Small](images/small.png) | ![Medium](images/medium.png) | ![Large](images/large.png) |

The **small** widget shows the next prayer icon, name, time, countdown, and an adhan/iqamah card at the bottom.

The **medium** widget splits into two halves. The left side shows the mosque name badge, next prayer info, and countdown. The right side lists all five prayers with their adhan and iqamah columns, highlighting the current active prayer.

The **large** widget has a full header with the prayer icon and countdown on top, and a sheet on the bottom half listing all prayers plus sunrise.

### Lock Screen

| Simple | Detailed | Circular |
|--------|----------|----------|
| ![Simple](images/lockscreen_simple.png) | ![Detailed](images/lockscreen_detailed.png) | ![Circular](images/lockscreen_circular.png) |

There are two rectangular Lock Screen widgets in the bundle. The **simple** variant (`MasjidWidget`) shows the next prayer name, countdown, and mosque name. The **detailed** variant (`MasjidDetailedWidget`) shows the next prayer countdown at the top and all five prayer times in columns below with individual icons.

The circular and inline variants are part of the main `MasjidWidget` and show a compact countdown.

### iOS 26 Liquid Glass

| Default | Clear |
|---------|-------|
| ![Default Mode](images/ios26_default.png) | ![Clear Mode](images/ios26_clear.png) |

On iOS 26, the system applies Liquid Glass to widgets automatically when the user picks Clear or Tinted mode. The widget detects the rendering mode through `widgetRenderingMode` and adapts: gradient backgrounds and solid panels are hidden in accented mode so the system glass shows through, text colors switch from white to `.primary`/`.secondary` for legibility, and the location badge uses a subtle translucent background instead of solid gold. Icons are tagged with `.widgetAccentable()` so the system can tint them.

No `.glassEffect()` modifiers are used inside the widget views. The system handles all Liquid Glass rendering externally.

## How the API Works

The app and widget use the my-masjid.com public API. There are four endpoints involved.

### 1. List Countries

```
GET https://time.my-masjid.com/api/Country/GetAllCountries
```

Returns `{ "model": [{ "id": 2, "name": "Denmark" }, ...] }`. The app sorts these alphabetically and presents them in a dropdown.

### 2. List Cities by Country

```
GET https://time.my-masjid.com/api/City/GetCitiesByCountryId?CountryId={country_id}
```

Returns `{ "model": [{ "id": 31, "name": "Copenhagen" }, ...] }`. Shown as a navigable picker after a country is selected.

### 3. Search Mosques by Location

```
GET https://time.my-masjid.com/api/Masjid/SearchMasjidByLocation?CountryId={country_id}&CityId={city_id}
```

Returns `{ "model": [{ "id": 123, "name": "MKC - Vestegn", "guidId": "e71c04a3-...", "address": "...", "city": "...", "country": "..." }, ...] }`. Each mosque has a `guidId` (UUID string) which is the key used by the timings endpoint. The app displays these in a list with name and address; tapping one triggers geocoding and saves the GUID.

### 4. Get Prayer Timings

This is the endpoint the widget uses:

```
GET https://time.my-masjid.com/api/TimingsInfoScreen/GetMasjidTimings?GuidId={mosque_guid}
```

Response:

```json
{
  "model": {
    "masjidDetails": {
      "name": "MKC - Vestegn",
      "shortName": "MKC~Vestegn"
    },
    "masjidSettings": {
      "jumahTime": "13:17",
      "displayTimeIn12HourFormat": false
    },
    "salahTimings": [
      {
        "day": 11,
        "month": 3,
        "fajr": "04:53",
        "shouruq": "06:32",
        "zuhr": "12:21",
        "asr": "15:18",
        "maghrib": "18:09",
        "isha": "19:40",
        "iqamah_Fajr": "05:03",
        "iqamah_Zuhr": "12:31",
        "iqamah_Asr": "15:28",
        "iqamah_Maghrib": "18:19",
        "iqamah_Isha": "19:50"
      }
    ]
  }
}
```

The `salahTimings` array contains one entry per day, each with `day` and `month` fields. The widget filters this array to find today's entry. All times are in `HH:mm` 24-hour format regardless of the `displayTimeIn12HourFormat` setting; that flag only controls how times are formatted in the widget UI.

Key fields from `masjidSettings`:
- `jumahTime` is the Friday prayer time that replaces Zuhr on Fridays (weekday == 6 in Apple's calendar)
- `displayTimeIn12HourFormat` controls whether the widget shows `14:30` or `02:30 PM`

### 5. Timetable Web View

The app also loads the mosque's full timetable page in a web view:

```
https://time.my-masjid.com/timingscreen/{mosque_guid}
```

This is not a JSON endpoint. It is the same page mosques display on their own screens. The app renders it in a WKWebView with auto-fit scaling.

## Architecture

### App Flow

The app (`ContentView.swift`) uses a single `MosqueSelectionViewModel` that manages the three-step selection flow. Each selection triggers the next fetch:

```
selectedCountry (didSet) -> fetchCities()
selectedCity    (didSet) -> fetchMosques()
selectedMosque  (didSet) -> geocodeAndSave()
```

When a mosque is selected, `geocodeAndSave()` does two things: it uses `CLGeocoder` to turn the mosque's address into coordinates (for the map pin), and it writes the GUID to the shared `UserDefaults` suite. It then calls `WidgetCenter.shared.reloadAllTimelines()` to force the widget to refresh immediately.

### Widget Timeline Generation

The widget generates multiple timeline entries per refresh, one for each prayer transition point. This fixes a common WidgetKit issue where `.timer` style countdowns count up instead of down after a prayer time passes.

The problem: if you create a single timeline entry with the next prayer time, the countdown reaches 0:00:00 and then starts counting upward (0:01, 0:02...) because WidgetKit keeps displaying the same entry until the refresh policy kicks in.

The fix is to create an entry at each prayer's adhan time that already points to the following prayer:

```
Entry 1: date=now,         nextPrayer=Maghrib, nextTime=18:09
Entry 2: date=18:09,       nextPrayer=Isha,    nextTime=19:40
Entry 3: date=19:40,       nextPrayer=Fajr,    nextTime=04:53 (tomorrow)
```

WidgetKit picks the entry whose `date` is closest to but not after the current time. At 18:09 it immediately swaps to Entry 2 and the timer counts down to Isha. No gap, no count-up.

### Caching

The API response is cached in `UserDefaults` using the App Group suite (`group.raulmalik.MyMasjid`). The cache key is `MasjidData_{guid}`. On each timeline refresh the widget checks if cached data exists and contains a timing entry for today's day and month. If it does, it skips the network request.

If the cache is stale (no entry for today), the widget fetches fresh data, re-encodes it, and writes it back.

### Data Sharing Between App and Widget

The app and widget communicate through a shared App Group (`group.raulmalik.MyMasjid`). Two keys are written by the app:

| Key | Value | Written by |
|-----|-------|------------|
| `user_selected_masjid_guid` | Mosque UUID string | App (on selection) |
| `user_selected_masjid_name` | Mosque display name | App (on selection) |

The widget reads `user_selected_masjid_guid` on each timeline refresh. If the key is missing, it falls back to the default GUID in `MasjidConfiguration`.

### Rendering Mode Adaptation

The widget reads `@Environment(\.widgetRenderingMode)` to detect full-color mode (Default, Dark) vs accented mode (Clear, Tinted). In accented mode:

- Gradient backgrounds and solid panel fills are not drawn
- Text switches from `.white` to `.primary` / `.secondary`
- The location badge uses translucent `Color.primary.opacity(0.12)` instead of solid gold
- The adhan/iqamah card on the small widget uses `Color.primary.opacity(0.08)`
- Prayer icons use `.widgetAccentable()` so the system can tint them

## Asset Requirements

The widget expects the following image assets in the asset catalog:

| Asset Name | Usage |
|------------|-------|
| `Fajr`, `FajrInvert` | Fajr and Sunrise icon |
| `Dhuhr`, `DhuhrInvert` | Dhuhr/Zuhr icon |
| `Asr`, `AsrInvert` | Asr icon |
| `Maghrib`, `MaghribInvert` | Maghrib icon |
| `Isha`, `IshaInvert` | Isha icon |
| `Jummah`, `JummahInvert` | Jummah (Friday) icon |

The `Invert` variants are white icons for use on gradient backgrounds. The non-inverted variants are used in the prayer list rows where the background is light.

## Prayer Themes

Each prayer period gets its own gradient applied as the widget background:

| Prayer | Start Color | End Color |
|--------|-------------|-----------|
| Fajr / Sunrise | ![](images/colors/102654.svg) `#102654` | ![](images/colors/FFC9A9.svg) `#FFC9A9` |
| Dhuhr | ![](images/colors/00BFFF.svg) `#00BFFF` | ![](images/colors/90E9FF.svg) `#90E9FF` |
| Asr | ![](images/colors/4DA0FF.svg) `#4DA0FF` | ![](images/colors/FFD07E.svg) `#FFD07E` |
| Maghrib | ![](images/colors/FF6E54.svg) `#FF6E54` | ![](images/colors/5826C5.svg) `#5826C5` |
| Isha | ![](images/colors/0f2027.svg) `#0f2027` | ![](images/colors/2c5364.svg) `#2c5364` |
| Jummah | ![](images/colors/0B6E4F.svg) `#0B6E4F` | ![](images/colors/B8FFCE.svg) `#B8FFCE` |

## Setup

1. Clone the repo and open the Xcode project.
2. Make sure the App Group identifier (`group.raulmalik.MyMasjid`) is configured on both the main app target and the widget extension target.
3. Add the prayer icon assets (listed above) to the widget extension's asset catalog.
4. Build and run the app. Select a mosque through the map interface. The widget will pick up the selection automatically.
5. To debug the widget extension directly, set `_XCWidgetKind` to `MasjidWidget` or `MasjidDetailedWidget` in the scheme's WidgetKit Environment settings (under Run > Arguments in the scheme editor).

## Project Structure

```
MyMasjid/
  ContentView.swift          # Main app: map, mosque selection, timetable web view
MasjidWidgetExtension/
  MasjidWidget.swift          # Widget: timeline provider, all widget views, themes
  Assets.xcassets/            # Prayer icon assets (Fajr, Dhuhr, etc.)
```

## Requirements

- iOS 17.0+
- Xcode 15.0+
- iOS 26 / Xcode 26 for Liquid Glass rendering (gracefully degrades on older versions)
