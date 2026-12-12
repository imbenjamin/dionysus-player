import Foundation

/// A person page's line under the name (#18): "Born 2 April 1975 (Age 51) ·
/// Santiago, Chile", "2 April 1925 – 5 May 2020 (Age 95) · …" (the current
/// age, or the age at death; Benjamin 2026-12-11), "Died 5 May 2020", or the
/// place alone. Whatever the server lacks is left out; with nothing, `nil`.
enum PersonLifeLine {
    static func text(birth: Date?, death: Date?, place: [String]?, locale: Locale = .current, now: Date = .now) -> String? {
        // Jellyfin sends these as midnight UTC: read in local time, a birthday
        // west of UTC showed the day before.
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: locale)
        let utc = TimeZone(identifier: "UTC")!
        style.timeZone = utc
        let dates: String? = switch (birth, death) {
        case let (birth?, death?): "\(birth.formatted(style)) \u{2013} \(death.formatted(style)) " + String(localized: "(Age \(age(birth: birth, now: death, timeZone: utc)))")
        case let (birth?, nil): String(localized: "Born \(birth.formatted(style)) (Age \(age(birth: birth, now: now, timeZone: utc)))")
        case let (nil, death?): String(localized: "Died \(death.formatted(style))")
        case (nil, nil): nil
        }
        // The first only: the server can list the same place twice, spelled differently.
        let place = place?.first?.trimmingCharacters(in: .whitespaces)
        let parts = [dates, place].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// Whole years, turning on the birthday, read in UTC like the date itself.
    private static func age(birth: Date, now: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year], from: birth, to: now).year ?? 0
    }
}
