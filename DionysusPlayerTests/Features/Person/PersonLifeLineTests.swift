import XCTest
@testable import Dionysus

/// The person page's "Born … · Place" line (#18).
final class PersonLifeLineTests: XCTestCase {
    private let locale = Locale(identifier: "en_GB")
    /// Fixed, so the age a living person's line carries doesn't drift.
    private let now = ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z")!
    private var savedTimeZone: TimeZone!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
    }

    override func tearDown() {
        NSTimeZone.default = savedTimeZone
        super.tearDown()
    }

    /// Jellyfin sends dates as midnight UTC.
    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso + "T00:00:00Z")!
    }

    /// Benjamin, 2026-12-11: someone who has died shows the age they died
    /// at, turning on the birthday like a living person's.
    func test_deathAge_isAgeAtDeath() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1925-05-06"), death: date("2020-05-05"), place: nil, locale: locale, now: now),
            "6 May 1925 – 5 May 2020 (Age 94)"
        )
    }

    func test_bornWithPlace() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1975-04-02"), death: nil, place: ["Santiago, Chile"], locale: locale, now: now),
            "Born 2 April 1975 (Age 51) · Santiago, Chile"
        )
    }

    /// Benjamin, 2026-12-11: a living person's current age follows the date.
    func test_ageTurnsOnTheBirthday() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1975-12-11"), death: nil, place: nil, locale: locale, now: now),
            "Born 11 December 1975 (Age 51)"
        )
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1975-12-12"), death: nil, place: nil, locale: locale, now: now),
            "Born 12 December 1975 (Age 50)"
        )
    }

    func test_birthAndDeath() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1925-04-02"), death: date("2020-05-05"), place: ["Santiago, Chile"], locale: locale, now: now),
            "2 April 1925 – 5 May 2020 (Age 95) · Santiago, Chile"
        )
    }

    func test_deathOnly() {
        XCTAssertEqual(PersonLifeLine.text(birth: nil, death: date("2020-05-05"), place: nil, locale: locale, now: now), "Died 5 May 2020")
    }

    func test_placeOnly() {
        XCTAssertEqual(PersonLifeLine.text(birth: nil, death: nil, place: ["Santiago, Chile"], locale: locale, now: now), "Santiago, Chile")
    }

    func test_nothing() {
        XCTAssertNil(PersonLifeLine.text(birth: nil, death: nil, place: nil, locale: locale, now: now))
        XCTAssertNil(PersonLifeLine.text(birth: nil, death: nil, place: ["", "  "], locale: locale, now: now))
    }

    /// SavareseHillFlix sent ["New York City, New York, United States", "New York City, New York, USA"].
    func test_usesFirstPlaceOnly() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: nil, death: nil, place: ["New York City, New York, United States", "New York City, New York, USA"], locale: locale, now: now),
            "New York City, New York, United States"
        )
    }

    /// TMDB enters a year-only date as 1 January ("When only the year is
    /// known (e.g. 1968), the date can be entered as 1968-01-01", its people
    /// bible), so a 1 January date shows its year alone, and no age, which
    /// would be a guess (Benjamin, 2026-12-12).
    func test_firstOfJanuaryBirth_showsTheYearAlone() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1965-01-01"), death: nil, place: ["Leeds, England"], locale: locale, now: now),
            "Born 1965 · Leeds, England"
        )
    }

    func test_firstOfJanuaryBirth_withADeath_showsNoAge() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1925-01-01"), death: date("2020-05-05"), place: nil, locale: locale, now: now),
            "1925 – 5 May 2020"
        )
    }

    func test_firstOfJanuaryDeath_showsTheYearAlone() {
        XCTAssertEqual(
            PersonLifeLine.text(birth: date("1925-04-02"), death: date("2020-01-01"), place: nil, locale: locale, now: now),
            "2 April 1925 – 2020"
        )
        XCTAssertEqual(PersonLifeLine.text(birth: nil, death: date("2020-01-01"), place: nil, locale: locale, now: now), "Died 2020")
    }

    /// Read in UTC like everything else: midnight on 1 January UTC is still
    /// 31 December west of Greenwich.
    func test_firstOfJanuary_isJudgedInUTC() {
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(PersonLifeLine.text(birth: date("1965-01-01"), death: nil, place: nil, locale: locale, now: now), "Born 1965")
    }

    /// West of UTC, a local-time formatter showed the day before.
    func test_formatsInUTC() {
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(PersonLifeLine.text(birth: date("1963-01-12"), death: nil, place: nil, locale: locale, now: now), "Born 12 January 1963 (Age 63)")
    }
}
