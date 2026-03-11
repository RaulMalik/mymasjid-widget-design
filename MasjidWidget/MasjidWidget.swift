//
//  MasjidWidget.swift
//  MasjidWidget
//
//  Created by do flame on 27/11/2024.
//  Optimized: Multi-entry timeline (fixes count-up bug), iOS 26 accented rendering support
//

import WidgetKit
import SwiftUI

// MARK: - Configuration

struct MasjidConfiguration {
    static let countryId = 2
    static let cityId = 31
    static let masjidGuid = "e71c04a3-db20-4a9b-9cd2-c63c5970ffe7"
    
    static let baseAPIURL = "https://time.my-masjid.com/api"
    static let timingsEndpoint = "\(baseAPIURL)/TimingsInfoScreen/GetMasjidTimings"
    static let appGroupIdentifier = "group.raulmalik.MyMasjid"
}

// MARK: - Cache Manager

final class CacheManager {
    static let shared = CacheManager()
    private let defaults: UserDefaults
    
    private init() {
        defaults = UserDefaults(suiteName: MasjidConfiguration.appGroupIdentifier) ?? .standard
    }
    
    func cacheData(_ data: Data, for key: String) { defaults.set(data, forKey: key) }
    func getCachedData(for key: String) -> Data? { defaults.data(forKey: key) }
    func cacheDate(_ date: Date, for key: String) { defaults.set(date, forKey: key) }
    func getCachedDate(for key: String) -> Date? { defaults.object(forKey: key) as? Date }
}

// MARK: - Data Models

struct MasjidData: Codable {
    let model: MasjidModel
}

struct MasjidModel: Codable {
    let masjidDetails: MasjidDetails
    let masjidSettings: MasjidSettings
    let salahTimings: [SalahTiming]
}

struct MasjidDetails: Codable {
    let name: String
    let shortName: String?
}

struct MasjidSettings: Codable {
    let jumahTime: String
    let displayTimeIn12HourFormat: Bool
}

struct SalahTiming: Codable {
    let fajr, shouruq, zuhr, asr, maghrib, isha: String
    let day, month: Int
    let iqamah_Fajr, iqamah_Zuhr, iqamah_Asr, iqamah_Maghrib, iqamah_Isha: String
}

// MARK: - Timeline Entry

struct SimpleEntry: TimelineEntry {
    let date: Date
    let masjidName: String
    let masjidShortName: String
    let nextPrayerName: String
    let nextPrayerTime: Date
    let imageName: String
    let shouruqTime: String
    
    let fajrStartTime: String
    let dhuhrStartTime: String
    let asrStartTime: String
    let maghribStartTime: String
    let ishaStartTime: String
    let jummahAzanTime: String
    let jummahIqamaTime: String
    
    let fajrIqamaTime: String
    let dhuhrIqamaTime: String
    let asrIqamaTime: String
    let maghribIqamaTime: String
    let ishaIqamaTime: String
}

// MARK: - Resolved Prayer (internal helper for timeline generation)

/// A prayer with its absolute Date, name, and iqamah time already resolved.
private struct ResolvedPrayer {
    let name: String       // e.g. "Fajr", "Jummah", "Dhuhr", "Asr", "Maghrib", "Isha"
    let adhanDate: Date
    let adhanFormatted: String
    let iqamaFormatted: String
}

// MARK: - Timeline Provider

struct Provider: TimelineProvider {
    
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(
            date: Date(),
            masjidName: "Loading...",
            masjidShortName: "Loading",
            nextPrayerName: "Asr",
            nextPrayerTime: Date().addingTimeInterval(3600),
            imageName: "Asr",
            shouruqTime: "04:51",
            fajrStartTime: "02:57", dhuhrStartTime: "13:17", asrStartTime: "17:40",
            maghribStartTime: "21:41", ishaStartTime: "21:51",
            jummahAzanTime: "13:17", jummahIqamaTime: "13:27",
            fajrIqamaTime: "03:12", dhuhrIqamaTime: "13:27", asrIqamaTime: "17:50",
            maghribIqamaTime: "21:46", ishaIqamaTime: "21:51"
        )
    }
    
    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> Void) {
        completion(placeholder(in: context))
    }
    
    func getTimeline(in context: Context, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        let defaults = UserDefaults(suiteName: MasjidConfiguration.appGroupIdentifier)
        let guidToUse = defaults?.string(forKey: "user_selected_masjid_guid") ?? MasjidConfiguration.masjidGuid
        fetchAndBuildTimeline(guidId: guidToUse, completion: completion)
    }
    
    // MARK: Fetch
    
    private func fetchAndBuildTimeline(guidId: String, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        let now = Date()
        let components = Calendar.current.dateComponents([.day, .month], from: now)
        guard let currentDay = components.day, let currentMonth = components.month else {
            completion(Timeline(entries: [errorEntry()], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        
        let cachedKey = "MasjidData_\(guidId)"
        
        // Try cache first
        if let cachedData = CacheManager.shared.getCachedData(for: cachedKey),
           let decoded = try? JSONDecoder().decode(MasjidData.self, from: cachedData),
           decoded.model.salahTimings.contains(where: { $0.day == currentDay && $0.month == currentMonth }) {
            buildTimeline(from: decoded, completion: completion)
            return
        }
        
        // Fetch fresh data
        guard let url = URL(string: "\(MasjidConfiguration.timingsEndpoint)?GuidId=\(guidId)") else {
            completion(Timeline(entries: [errorEntry()], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data = data, let decoded = try? JSONDecoder().decode(MasjidData.self, from: data) {
                if let encoded = try? JSONEncoder().encode(decoded) {
                    CacheManager.shared.cacheData(encoded, for: cachedKey)
                    CacheManager.shared.cacheDate(Date(), for: "MasjidDataDate_\(guidId)")
                }
                buildTimeline(from: decoded, completion: completion)
            } else {
                completion(Timeline(entries: [errorEntry()], policy: .after(Date().addingTimeInterval(3600))))
            }
        }.resume()
    }
    
    // MARK: Build Timeline (MULTI-ENTRY — fixes count-up bug)
    
    /// Generates one entry per prayer transition so the widget swaps the instant a prayer arrives.
    /// WidgetKit will display the entry whose `date` is <= the current time, so the `.timer`
    /// style always counts DOWN to a future target — never up.
    private func buildTimeline(from data: MasjidData, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        let now = Date()
        let calendar = Calendar.current
        let details = data.model.masjidDetails
        let settings = data.model.masjidSettings
        let use12Hour = settings.displayTimeIn12HourFormat
        let weekday = calendar.component(.weekday, from: now)
        
        // Resolve today's timing
        guard let todayTiming = data.model.salahTimings.first(where: {
            let c = calendar.dateComponents([.day, .month], from: now)
            return $0.day == c.day && $0.month == c.month
        }) else {
            completion(Timeline(entries: [errorEntry()], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        
        // Try to get tomorrow's timing (for Isha → Fajr transition)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let tomorrowTiming = data.model.salahTimings.first(where: {
            let c = calendar.dateComponents([.day, .month], from: tomorrow)
            return $0.day == c.day && $0.month == c.month
        })
        
        // Build ordered list of ResolvedPrayers for today
        let isFriday = (weekday == 6)
        let zuhrRaw = isFriday ? settings.jumahTime : todayTiming.zuhr
        let zuhrIqamaRaw = isFriday ? settings.jumahTime : todayTiming.iqamah_Zuhr
        let zuhrName = isFriday ? "Jummah" : "Dhuhr"
        
        let rawPrayers: [(name: String, adhanRaw: String, iqamaRaw: String)] = [
            ("Fajr",    todayTiming.fajr,    todayTiming.iqamah_Fajr),
            (zuhrName,  zuhrRaw,             zuhrIqamaRaw),
            ("Asr",     todayTiming.asr,     todayTiming.iqamah_Asr),
            ("Maghrib", todayTiming.maghrib, todayTiming.iqamah_Maghrib),
            ("Isha",    todayTiming.isha,    todayTiming.iqamah_Isha),
        ]
        
        let resolved: [ResolvedPrayer] = rawPrayers.compactMap { p in
            guard let adhanDate = dateFromTimeString(p.adhanRaw, on: now) else { return nil }
            return ResolvedPrayer(
                name: p.name,
                adhanDate: adhanDate,
                adhanFormatted: formatTime(p.adhanRaw, use12Hour),
                iqamaFormatted: formatTime(p.iqamaRaw, use12Hour)
            )
        }
        
        // Shared formatted strings for the full row display
        let fajrStart    = formatTime(todayTiming.fajr, use12Hour)
        let dhuhrStart   = formatTime(isFriday ? settings.jumahTime : todayTiming.zuhr, use12Hour)
        let asrStart     = formatTime(todayTiming.asr, use12Hour)
        let maghribStart = formatTime(todayTiming.maghrib, use12Hour)
        let ishaStart    = formatTime(todayTiming.isha, use12Hour)
        let shouruq      = formatTime(todayTiming.shouruq, use12Hour)
        let jummahAzan   = formatTime(settings.jumahTime, use12Hour)
        
        let fajrIqama    = formatTime(todayTiming.iqamah_Fajr, use12Hour)
        let dhuhrIqama   = formatTime(isFriday ? settings.jumahTime : todayTiming.iqamah_Zuhr, use12Hour)
        let asrIqama     = formatTime(todayTiming.iqamah_Asr, use12Hour)
        let maghribIqama = formatTime(todayTiming.iqamah_Maghrib, use12Hour)
        let ishaIqama    = formatTime(todayTiming.iqamah_Isha, use12Hour)
        
        let shortName = details.shortName ?? String(details.name.prefix(15))
        
        func makeEntry(entryDate: Date, nextName: String, nextTime: Date) -> SimpleEntry {
            var imageName = nextName
            if imageName == "Dhuhr" || imageName == "Zuhr" { imageName = "Dhuhr" }
            if nextName == "Jummah" { imageName = "Jummah" }
            
            return SimpleEntry(
                date: entryDate,
                masjidName: details.name,
                masjidShortName: shortName,
                nextPrayerName: nextName,
                nextPrayerTime: nextTime,
                imageName: imageName,
                shouruqTime: shouruq,
                fajrStartTime: fajrStart, dhuhrStartTime: dhuhrStart,
                asrStartTime: asrStart, maghribStartTime: maghribStart, ishaStartTime: ishaStart,
                jummahAzanTime: jummahAzan, jummahIqamaTime: jummahAzan,
                fajrIqamaTime: fajrIqama, dhuhrIqamaTime: dhuhrIqama,
                asrIqamaTime: asrIqama, maghribIqamaTime: maghribIqama, ishaIqamaTime: ishaIqama
            )
        }
        
        // --- Generate entries for each prayer transition ---
        var entries: [SimpleEntry] = []
        
        for i in 0..<resolved.count {
            let current = resolved[i]
            let nextIndex = i + 1
            
            // If this prayer hasn't happened yet, the period BEFORE it shows this prayer as next
            if current.adhanDate > now && entries.isEmpty {
                // Entry for "right now" showing this prayer as next
                entries.append(makeEntry(entryDate: now, nextName: current.name, nextTime: current.adhanDate))
            }
            
            // At the moment this prayer arrives, the NEXT prayer becomes the target
            if nextIndex < resolved.count {
                let next = resolved[nextIndex]
                if current.adhanDate > now || entries.isEmpty {
                    entries.append(makeEntry(entryDate: current.adhanDate, nextName: next.name, nextTime: next.adhanDate))
                }
            } else {
                // Last prayer (Isha) → next is tomorrow's Fajr
                if let tomorrowT = tomorrowTiming,
                   let tomorrowFajrDate = dateFromTimeString(tomorrowT.fajr, on: tomorrow) {
                    entries.append(makeEntry(entryDate: current.adhanDate, nextName: "Fajr", nextTime: tomorrowFajrDate))
                } else {
                    // Fallback: request refresh in 1 hour
                    let fallbackDate = current.adhanDate.addingTimeInterval(3600)
                    entries.append(makeEntry(entryDate: current.adhanDate, nextName: "Fajr", nextTime: fallbackDate))
                }
            }
        }
        
        // Edge case: all prayers have passed (late night)
        if entries.isEmpty {
            if let tomorrowT = tomorrowTiming,
               let tomorrowFajrDate = dateFromTimeString(tomorrowT.fajr, on: tomorrow) {
                entries.append(makeEntry(entryDate: now, nextName: "Fajr", nextTime: tomorrowFajrDate))
            } else {
                entries.append(makeEntry(entryDate: now, nextName: "Fajr", nextTime: now.addingTimeInterval(3600)))
            }
        }
        
        // Refresh after the last entry's target time (+ small buffer)
        let refreshDate = (entries.last?.nextPrayerTime ?? now).addingTimeInterval(60)
        completion(Timeline(entries: entries, policy: .after(refreshDate)))
    }
    
    // MARK: Helpers
    
    private func errorEntry() -> SimpleEntry {
        SimpleEntry(
            date: Date(), masjidName: "Error", masjidShortName: "Error",
            nextPrayerName: "N/A", nextPrayerTime: Date(), imageName: "Fajr", shouruqTime: "-",
            fajrStartTime: "-", dhuhrStartTime: "-", asrStartTime: "-",
            maghribStartTime: "-", ishaStartTime: "-",
            jummahAzanTime: "-", jummahIqamaTime: "-",
            fajrIqamaTime: "-", dhuhrIqamaTime: "-", asrIqamaTime: "-",
            maghribIqamaTime: "-", ishaIqamaTime: "-"
        )
    }
    
    /// Parse a "HH:mm" time string into a full Date on the given day.
    private func dateFromTimeString(_ time: String, on referenceDate: Date) -> Date? {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "HH:mm"
        guard let parsed = fmt.date(from: time) else { return nil }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: parsed)
        return Calendar.current.date(bySettingHour: comps.hour!, minute: comps.minute!, second: 0, of: referenceDate)
    }
    
    func formatTime(_ time: String, _ use12Hour: Bool) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "HH:mm"
        guard let d = fmt.date(from: time) else { return time }
        fmt.dateFormat = use12Hour ? "hh:mm a" : "HH:mm"
        return fmt.string(from: d)
    }
}

// MARK: - UI Helpers & Extensions

struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:  (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:  (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:  (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (1, 1, 1, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
    
    static let masjidGold = Color(red: 0.85, green: 0.68, blue: 0.35)
}

// MARK: - Location Badge

struct LocationBadge: View {
    let name: String
    @Environment(\.widgetRenderingMode) var renderingMode
    
    var body: some View {
        let isFullColor = renderingMode == .fullColor
        
        HStack(spacing: 3) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 9))
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isFullColor ? Color.masjidGold : Color.primary.opacity(0.12))
        .foregroundColor(isFullColor ? .white : .primary)
        .clipShape(Capsule())
        .shadow(color: isFullColor ? .black.opacity(0.15) : .clear, radius: 2, x: 0, y: 1)
    }
}

// MARK: - Theme

struct PrayerTheme {
    let gradient: LinearGradient
    let textColor: Color
    
    static func forPrayer(_ prayer: String) -> PrayerTheme {
        switch prayer.lowercased() {
        case "fajr", "sunrise", "shouruq":
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "102654"), Color(hex: "FFC9A9")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        case "dhuhr", "zuhr":
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "00BFFF"), Color(hex: "90E9FF")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        case "asr":
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "4DA0FF"), Color(hex: "FFD07E")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        case "maghrib":
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "FF6E54"), Color(hex: "5826C5")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        case "jummah":
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "0B6E4F"), Color(hex: "B8FFCE")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        default: // Isha and fallback
            return PrayerTheme(
                gradient: LinearGradient(colors: [Color(hex: "0f2027"), Color(hex: "2c5364")], startPoint: .topLeading, endPoint: .bottomTrailing),
                textColor: .white)
        }
    }
}

// MARK: - Asset Helpers

func prayerIconAsset(for prayer: String, invert: Bool) -> String {
    let base: String
    switch prayer.lowercased() {
    case "fajr":           base = "Fajr"
    case "dhuhr", "zuhr":  base = "Dhuhr"
    case "asr":            base = "Asr"
    case "maghrib":        base = "Maghrib"
    case "isha":           base = "Isha"
    case "jummah":         base = "Jummah"
    case "sunrise":        base = "Fajr"
    default:               base = "Fajr"
    }
    return invert ? "\(base)Invert" : base
}

func currentActivePrayer(nextPrayer: String, weekday: Int) -> String {
    let order = (weekday == 6)
        ? ["Fajr", "Jummah", "Asr", "Maghrib", "Isha"]
        : ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"]
    guard let index = order.firstIndex(where: { $0.caseInsensitiveCompare(nextPrayer) == .orderedSame }) else {
        return "Isha"
    }
    return order[index == 0 ? (order.count - 1) : (index - 1)]
}

/// Resolve adhan/iqamah strings for the next prayer from an entry.
func adhanTime(for entry: SimpleEntry, weekday: Int) -> String {
    switch entry.nextPrayerName.lowercased() {
    case "fajr":                          return entry.fajrStartTime
    case "dhuhr", "zuhr":                 return weekday == 6 ? entry.jummahAzanTime : entry.dhuhrStartTime
    case "jummah":                        return entry.jummahAzanTime
    case "asr":                           return entry.asrStartTime
    case "maghrib":                       return entry.maghribStartTime
    case "isha":                          return entry.ishaStartTime
    default:                              return "-"
    }
}

func iqamahTime(for entry: SimpleEntry, weekday: Int) -> String {
    switch entry.nextPrayerName.lowercased() {
    case "fajr":                          return entry.fajrIqamaTime
    case "dhuhr", "zuhr":                 return weekday == 6 ? entry.jummahIqamaTime : entry.dhuhrIqamaTime
    case "jummah":                        return entry.jummahIqamaTime
    case "asr":                           return entry.asrIqamaTime
    case "maghrib":                       return entry.maghribIqamaTime
    case "isha":                          return entry.ishaIqamaTime
    default:                              return "-"
    }
}

// MARK: - Small Widget View

struct SmallWidgetView: View {
    var entry: SimpleEntry
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.widgetRenderingMode) var renderingMode
    
    private var theme: PrayerTheme { PrayerTheme.forPrayer(entry.imageName) }
    
    var body: some View {
        let weekday = Calendar.current.component(.weekday, from: Date())
        let isFullColor = renderingMode == .fullColor
        
        ZStack {
            if isFullColor {
                theme.gradient
            }
            
            VStack(spacing: 0) {
                Spacer()
                
                // Centered Icon & Prayer Info
                VStack(spacing: 2) {
                    Image(prayerIconAsset(for: entry.nextPrayerName, invert: isFullColor))
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                        .widgetAccentable()
                        .padding(.bottom, 2)
                    
                    Text(entry.nextPrayerName)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(isFullColor ? .white : .primary)
                    Text(entry.nextPrayerTime, style: .time)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isFullColor ? .white.opacity(0.9) : .primary)
                    Text(entry.nextPrayerTime, style: .timer)
                        .font(.system(size: 12))
                        .foregroundColor(isFullColor ? .white.opacity(0.8) : .secondary)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                
                Spacer()
                
                // Bottom Info Card (always visible)
                HStack {
                    VStack(spacing: 2) {
                        Text("Adhan").font(.caption2).foregroundColor(.secondary)
                        Text(adhanTime(for: entry, weekday: weekday))
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    
                    Divider().frame(height: 20)
                    
                    VStack(spacing: 2) {
                        Text("Iqamah").font(.caption2).foregroundColor(.secondary)
                        Text(iqamahTime(for: entry, weekday: weekday))
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 8)
                .background(isFullColor
                    ? (colorScheme == .dark ? Color(red: 0.15, green: 0.15, blue: 0.15) : Color.white)
                    : Color.primary.opacity(0.08))
                .cornerRadius(16)
                .shadow(color: isFullColor ? .black.opacity(0.15) : .clear, radius: 4, x: 0, y: 2)
            }
            .padding(14)
        }
        .containerBackground(for: .widget) { theme.gradient }
    }
}

// MARK: - Medium Widget View

struct MediumWidgetView: View {
    var entry: SimpleEntry
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.widgetRenderingMode) var renderingMode
    
    private var theme: PrayerTheme { PrayerTheme.forPrayer(entry.imageName) }
    
    var body: some View {
        let weekday = Calendar.current.component(.weekday, from: Date())
        let activePrayer = currentActivePrayer(nextPrayer: entry.nextPrayerName, weekday: weekday)
        let isFullColor = renderingMode == .fullColor
        
        GeometryReader { geo in
            ZStack {
                if isFullColor {
                    theme.gradient
                }
                
                HStack(spacing: 0) {
                    // Left panel
                    VStack(alignment: .leading, spacing: 0) {
                        LocationBadge(name: entry.masjidShortName)
                        
                        Spacer()
                        
                        Image(prayerIconAsset(for: entry.nextPrayerName, invert: isFullColor))
                            .resizable()
                            .scaledToFit()
                            .frame(width: 44, height: 44)
                            .widgetAccentable()
                            .padding(.bottom, 6)
                        
                        Text(entry.nextPrayerName)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(isFullColor ? .white : .primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(entry.nextPrayerTime, style: .time)
                                .font(.headline).fontWeight(.semibold)
                                .foregroundColor(isFullColor ? .white.opacity(0.95) : .primary)
                            Text(entry.nextPrayerTime, style: .timer)
                                .font(.subheadline).monospacedDigit()
                                .foregroundColor(isFullColor ? .white.opacity(0.8) : .secondary)
                        }
                        
                        Spacer()
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    .frame(width: geo.size.width * 0.44, alignment: .leading)
                    
                    // Right panel
                    ZStack {
                        if isFullColor {
                            rightPanelBackground
                        }
                        
                        VStack(spacing: 0) {
                            HStack {
                                Text("Prayer").frame(maxWidth: .infinity, alignment: .leading)
                                Text("Adhan").frame(width: 50, alignment: .trailing)
                                Text("Iqamah").frame(width: 50, alignment: .trailing)
                            }
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, 14)
                            .padding(.bottom, 6)
                            
                            VStack(spacing: 0) {
                                PrayerRow(name: "Fajr", adhan: entry.fajrStartTime, iqamah: entry.fajrIqamaTime, isActive: activePrayer == "Fajr")
                                if weekday == 6 {
                                    PrayerRow(name: "Jummah", adhan: entry.jummahAzanTime, iqamah: entry.jummahIqamaTime, isActive: activePrayer == "Jummah")
                                } else {
                                    PrayerRow(name: "Dhuhr", adhan: entry.dhuhrStartTime, iqamah: entry.dhuhrIqamaTime, isActive: activePrayer == "Dhuhr")
                                }
                                PrayerRow(name: "Asr", adhan: entry.asrStartTime, iqamah: entry.asrIqamaTime, isActive: activePrayer == "Asr")
                                PrayerRow(name: "Maghrib", adhan: entry.maghribStartTime, iqamah: entry.maghribIqamaTime, isActive: activePrayer == "Maghrib")
                                PrayerRow(name: "Isha", adhan: entry.ishaStartTime, iqamah: entry.ishaIqamaTime, isActive: activePrayer == "Isha")
                            }
                            .padding(.horizontal, 6)
                            
                            Spacer()
                        }
                    }
                    .frame(width: geo.size.width * 0.56)
                }
            }
        }
        .containerBackground(for: .widget) { theme.gradient }
    }
    
    @ViewBuilder
    private var rightPanelBackground: some View {
        (colorScheme == .dark ? Color(red: 0.12, green: 0.12, blue: 0.12) : Color.white)
            .cornerRadius(20, corners: [.topLeft, .bottomLeft])
            .shadow(radius: 5)
    }
}

// MARK: - Large Widget View

struct LargeWidgetView: View {
    var entry: SimpleEntry
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.widgetRenderingMode) var renderingMode
    
    private var theme: PrayerTheme { PrayerTheme.forPrayer(entry.imageName) }
    
    var body: some View {
        let weekday = Calendar.current.component(.weekday, from: Date())
        let activePrayer = currentActivePrayer(nextPrayer: entry.nextPrayerName, weekday: weekday)
        let isFullColor = renderingMode == .fullColor
        
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if isFullColor {
                    theme.gradient.ignoresSafeArea()
                }
                
                VStack(spacing: 0) {
                    // Top header
                    HStack(alignment: .top) {
                        HStack(alignment: .center, spacing: 16) {
                            Image(prayerIconAsset(for: entry.nextPrayerName, invert: isFullColor))
                                .resizable()
                                .scaledToFit()
                                .frame(width: 56, height: 56)
                                .widgetAccentable()
                                .shadow(color: isFullColor ? .black.opacity(0.1) : .clear, radius: 4, x: 0, y: 2)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.nextPrayerName)
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundColor(isFullColor ? .white : .primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .shadow(color: isFullColor ? .black.opacity(0.1) : .clear, radius: 2, x: 0, y: 1)
                                
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.nextPrayerTime, style: .time)
                                        .font(.title3).fontWeight(.semibold)
                                        .foregroundColor(isFullColor ? .white.opacity(0.95) : .primary)
                                    Text(entry.nextPrayerTime, style: .timer)
                                        .font(.headline).monospacedDigit()
                                        .foregroundColor(isFullColor ? .white.opacity(0.8) : .secondary)
                                }
                            }
                        }
                        
                        Spacer()
                        
                        LocationBadge(name: entry.masjidShortName)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .frame(height: geo.size.height * 0.35, alignment: .top)
                    
                    // Bottom sheet
                    ZStack {
                        sheetBackground
                        
                        VStack(spacing: 0) {
                            HStack {
                                Text("Prayer").frame(maxWidth: .infinity, alignment: .leading)
                                Text("Adhan").frame(width: 60, alignment: .trailing)
                                Text("Iqamah").frame(width: 60, alignment: .trailing)
                            }
                            .font(.caption).fontWeight(.medium).foregroundColor(.secondary)
                            .padding(.horizontal, 24)
                            .padding(.top, 20)
                            .padding(.bottom, 8)
                            
                            Divider().padding(.horizontal, 24)
                            
                            VStack(spacing: 2) {
                                PrayerRow(name: "Fajr", adhan: entry.fajrStartTime, iqamah: entry.fajrIqamaTime, isActive: activePrayer == "Fajr", isLarge: true)
                                PrayerRow(name: "Sunrise", adhan: entry.shouruqTime, iqamah: "", isActive: false, isLarge: true)
                                if weekday == 6 {
                                    PrayerRow(name: "Jummah", adhan: entry.jummahAzanTime, iqamah: entry.jummahIqamaTime, isActive: activePrayer == "Jummah", isLarge: true)
                                } else {
                                    PrayerRow(name: "Dhuhr", adhan: entry.dhuhrStartTime, iqamah: entry.dhuhrIqamaTime, isActive: activePrayer == "Dhuhr", isLarge: true)
                                }
                                PrayerRow(name: "Asr", adhan: entry.asrStartTime, iqamah: entry.asrIqamaTime, isActive: activePrayer == "Asr", isLarge: true)
                                PrayerRow(name: "Maghrib", adhan: entry.maghribStartTime, iqamah: entry.maghribIqamaTime, isActive: activePrayer == "Maghrib", isLarge: true)
                                PrayerRow(name: "Isha", adhan: entry.ishaStartTime, iqamah: entry.ishaIqamaTime, isActive: activePrayer == "Isha", isLarge: true)
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            
                            Spacer()
                        }
                        .padding(.bottom, 12)
                    }
                    .frame(height: geo.size.height * 0.65)
                }
            }
        }
        .containerBackground(for: .widget) { theme.gradient }
    }
    
    @ViewBuilder
    private var sheetBackground: some View {
        if isFullColor {
            (colorScheme == .dark ? Color(red: 0.12, green: 0.12, blue: 0.12) : Color.white)
                .cornerRadius(24, corners: [.topLeft, .topRight])
                .shadow(radius: 8, y: -2)
        } else {
            Color.primary.opacity(0.06)
                .cornerRadius(24, corners: [.topLeft, .topRight])
        }
    }
    
    private var isFullColor: Bool { renderingMode == .fullColor }
}

// MARK: - Reusable Prayer Row

struct PrayerRow: View {
    let name: String
    let adhan: String
    let iqamah: String
    let isActive: Bool
    var isLarge = false
    
    @Environment(\.colorScheme) var scheme
    
    private var fontSize: CGFloat { isLarge ? 16 : 13 }
    private var iconSize: CGFloat { isLarge ? 24 : 20 }
    private var adhanWidth: CGFloat { isLarge ? 65 : 50 }
    private var textWeight: Font.Weight { isActive ? .semibold : .regular }
    private var textOpacity: Double { isActive ? 1.0 : 0.8 }
    
    var body: some View {
        HStack {
            HStack(spacing: 8) {
                Image(prayerIconAsset(for: name, invert: scheme == .dark))
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .widgetAccentable()
                
                Text(name)
                    .font(.system(size: fontSize, weight: textWeight))
                    .foregroundColor(.primary.opacity(textOpacity))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            Text(adhan)
                .font(.system(size: fontSize, weight: textWeight))
                .monospacedDigit()
                .frame(width: adhanWidth, alignment: .trailing)
                .foregroundColor(.primary.opacity(textOpacity))
            
            Text(iqamah)
                .font(.system(size: fontSize, weight: textWeight))
                .monospacedDigit()
                .frame(width: adhanWidth, alignment: .trailing)
                .foregroundColor(.primary.opacity(textOpacity))
        }
        .padding(.vertical, isLarge ? 5 : 3)
        .padding(.horizontal, 8)
        .background(activeHighlight)
    }
    
    @ViewBuilder
    private var activeHighlight: some View {
        if isActive {
            RoundedRectangle(cornerRadius: 6)
                .fill(scheme == .dark ? Color.white.opacity(0.15) : Color(hex: "f0f0f0"))
        } else {
            Color.clear
        }
    }
}

// MARK: - Lock Screen: Simple Rectangular

struct AccessoryRectangularView: View {
    var entry: SimpleEntry
    
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(prayerIconAsset(for: entry.nextPrayerName, invert: true))
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 34)
            
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.nextPrayerName.uppercased())
                    .font(.system(size: 15, weight: .bold))
                Text(entry.nextPrayerTime, style: .timer)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .multilineTextAlignment(.leading)
                Text(entry.masjidName)
                    .font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
        }
        .containerBackground(.clear, for: .widget)
    }
}

// MARK: - Lock Screen: Detailed Rectangular

struct DetailedAccessoryRectangularView: View {
    var entry: SimpleEntry
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(entry.nextPrayerName)
                    .font(.system(size: 16, weight: .bold))
                Text(entry.nextPrayerTime, style: .timer)
                    .font(.system(size: 16, weight: .semibold))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 3)
            
            HStack(alignment: .bottom, spacing: 0) {
                prayerColumn(prayerName: "Fajr", displayName: "FJR", time: entry.fajrStartTime)
                separator
                prayerColumn(prayerName: "Dhuhr", displayName: "DHR", time: entry.dhuhrStartTime)
                separator
                prayerColumn(prayerName: "Asr", displayName: "ASR", time: entry.asrStartTime)
                separator
                prayerColumn(prayerName: "Maghrib", displayName: "MGB", time: entry.maghribStartTime)
                separator
                prayerColumn(prayerName: "Isha", displayName: "ISH", time: entry.ishaStartTime)
            }
        }
        .containerBackground(.clear, for: .widget)
    }
    
    private var separator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.4))
            .frame(width: 0.5, height: 20)
            .padding(.bottom, 4)
    }
    
    @ViewBuilder
    private func prayerColumn(prayerName: String, displayName: String, time: String) -> some View {
        VStack(spacing: 0) {
            Image(prayerIconAsset(for: prayerName, invert: true))
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
            Text(displayName)
                .font(.system(size: 7, weight: .medium))
                .textCase(.uppercase)
                .opacity(0.7)
            Text(time)
                .font(.system(size: 8, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Lock Screen: Circular

struct AccessoryCircularView: View {
    var entry: SimpleEntry
    
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                
                Image(prayerIconAsset(for: entry.nextPrayerName, invert: true))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                
                Text(entry.nextPrayerName.uppercased())
                    .font(.system(size: 8, weight: .heavy))
                    .tracking(0.5)
                    .padding(.vertical, 1)
                
                Text(entry.nextPrayerTime, style: .timer)
                    .font(.system(size: 9, weight: .semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                
                Spacer(minLength: 0)
            }
        }
        .containerBackground(.clear, for: .widget)
    }
}

// MARK: - Lock Screen: Inline

struct AccessoryInlineView: View {
    var entry: SimpleEntry
    var body: some View {
        Text("\(entry.nextPrayerName): ") + Text(entry.nextPrayerTime, style: .timer)
    }
}

// MARK: - Main Widget View Router

struct WidgetView: View {
    var entry: SimpleEntry
    @Environment(\.widgetFamily) var family
    
    var body: some View {
        switch family {
        case .systemSmall:          SmallWidgetView(entry: entry)
        case .systemMedium:         MediumWidgetView(entry: entry)
        case .systemLarge:          LargeWidgetView(entry: entry)
        case .accessoryRectangular: AccessoryRectangularView(entry: entry)
        case .accessoryCircular:    AccessoryCircularView(entry: entry)
        case .accessoryInline:      AccessoryInlineView(entry: entry)
        default:                    SmallWidgetView(entry: entry)
        }
    }
}

// MARK: - Widget Definitions

struct MasjidWidget: Widget {
    let kind = "MasjidWidget"
    
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            WidgetView(entry: entry)
        }
        .configurationDisplayName("Masjid Prayer Times")
        .description("Shows prayer times for your local masjid")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct MasjidDetailedWidget: Widget {
    let kind = "MasjidDetailedWidget"
    
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            DetailedAccessoryRectangularView(entry: entry)
        }
        .configurationDisplayName("Detailed Prayer Times")
        .description("Shows next prayer countdown and all daily times.")
        .supportedFamilies([.accessoryRectangular])
        .contentMarginsDisabled()
    }
}

// MARK: - Bundle

@main
struct MasjidWidgetBundle: WidgetBundle {
    var body: some Widget {
        MasjidWidget()
        MasjidDetailedWidget()
    }
}

// MARK: - Preview

struct MasjidWidget_Previews: PreviewProvider {
    static var sampleEntry: SimpleEntry {
        SimpleEntry(
            date: Date(),
            masjidName: "MKC - Vestegn",
            masjidShortName: "MKC - Vestegn",
            nextPrayerName: "Asr",
            nextPrayerTime: Date().addingTimeInterval(3600),
            imageName: "Asr",
            shouruqTime: "4:51",
            fajrStartTime: "2:57", dhuhrStartTime: "13:17",
            asrStartTime: "17:40", maghribStartTime: "21:41", ishaStartTime: "21:51",
            jummahAzanTime: "13:17", jummahIqamaTime: "13:27",
            fajrIqamaTime: "3:12", dhuhrIqamaTime: "13:27",
            asrIqamaTime: "17:50", maghribIqamaTime: "21:46", ishaIqamaTime: "21:51"
        )
    }
    
    static var previews: some View {
        Group {
            WidgetView(entry: sampleEntry)
                .previewContext(WidgetPreviewContext(family: .systemSmall))
                .previewDisplayName("Small")
            WidgetView(entry: sampleEntry)
                .previewContext(WidgetPreviewContext(family: .systemMedium))
                .previewDisplayName("Medium")
            DetailedAccessoryRectangularView(entry: sampleEntry)
                .previewContext(WidgetPreviewContext(family: .accessoryRectangular))
                .previewDisplayName("Detailed Lock Screen")
        }
    }
}
