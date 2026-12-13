import Foundation

/// A person page's line under the name (#18): "Born 2 April 1975 (Age 51) ·
/// Santiago, Chile", "2 April 1925 – 5 May 2020 (Age 95) · …" (the current
/// age, or the age at death; Benjamin 2026-12-11), "Died 5 May 2020", or the
/// place alone. Whatever the server lacks is left out; with nothing, `nil`.
///
/// A 1 January date shows its year alone, and the line no age: TMDB enters a
/// year-only date that way (its people bible), so the day and the age would
/// be guesses (Benjamin, 2026-12-12). A real 1 January birthday loses its day.
enum PersonLifeLine {
    static func text(birth: Date?, death: Date?, place: [String]?, locale: Locale = .current, now: Date = .now) -> String? {
        // Jellyfin sends these as midnight UTC: read in local time, a birthday
        // west of UTC showed the day before.
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        func isYearOnly(_ date: Date) -> Bool {
            let parts = calendar.dateComponents([.month, .day], from: date)
            return parts.month == 1 && parts.day == 1
        }
        func formatted(_ date: Date) -> String {
            var style = isYearOnly(date)
                ? Date.FormatStyle(locale: locale).year()
                : Date.FormatStyle(date: .long, time: .omitted, locale: locale)
            style.timeZone = utc
            return date.formatted(style)
        }
        // Whole years, turning on the birthday.
        func age(from birth: Date, to end: Date) -> Int {
            calendar.dateComponents([.year], from: birth, to: end).year ?? 0
        }
        let dates: String? = switch (birth, death) {
        case let (birth?, death?):
            "\(formatted(birth)) \u{2013} \(formatted(death))"
                + (isYearOnly(birth) || isYearOnly(death) ? "" : " " + String(localized: "(Age \(age(from: birth, to: death)))"))
        case let (birth?, nil):
            isYearOnly(birth)
                ? String(localized: "Born \(formatted(birth))")
                : String(localized: "Born \(formatted(birth)) (Age \(age(from: birth, to: now)))")
        case let (nil, death?): String(localized: "Died \(formatted(death))")
        case (nil, nil): nil
        }
        // The first only: the server can list the same place twice, spelled differently.
        let place = place?.first?.trimmingCharacters(in: .whitespaces)
        let parts = [dates, place].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}
