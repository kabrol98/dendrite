import Foundation

/// A Gregorian calendar day with no time zone attached.
public struct LocalDay: Hashable, Comparable, Sendable, CustomStringConvertible {
    /// Days since 1970-01-01.
    private let ordinal: Int

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    public init(containing instant: Date, in timeZone: TimeZone) {
        let shifted = instant.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: instant))
        ordinal = Int((shifted / 86_400).rounded(.down))
    }

    /// Parses `yyyy-MM-dd`, rejecting dates that do not exist.
    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).compactMap { Int($0) }
        // A longer year could overflow below.
        guard text.utf8.count == 10, parts.count == 3,
              let date = Self.utcCalendar.date(
                from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        ordinal = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        guard description == text else { return nil }
    }

    private init(ordinal: Int) { self.ordinal = ordinal }

    public func adding(days: Int) -> LocalDay { LocalDay(ordinal: ordinal + days) }
    public func days(since other: LocalDay) -> Int { ordinal - other.ordinal }
    public static func < (a: LocalDay, b: LocalDay) -> Bool { a.ordinal < b.ordinal }

    public var description: String {
        let date = Date(timeIntervalSince1970: Double(ordinal) * 86_400)
        let c = Self.utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

/// A UTC instant plus the local day the student experienced it on. The day is fixed at
/// capture for display, so later travel does not move past study to another day. To compare
/// two moments use `days(since:)`, not their local days.
public struct StudyMoment: Hashable, Sendable {
    /// Whole milliseconds, so a moment is identical before and after storage.
    public let millisecondsSince1970: Int64
    public let timeZoneID: String
    public let localDay: LocalDay

    public var instant: Date { Date(timeIntervalSince1970: Double(millisecondsSince1970) / 1000) }

    public init(_ instant: Date, in timeZone: TimeZone) {
        millisecondsSince1970 = Int64((instant.timeIntervalSince1970 * 1000).rounded())
        timeZoneID = timeZone.identifier
        localDay = LocalDay(
            containing: Date(timeIntervalSince1970: Double(millisecondsSince1970) / 1000), in: timeZone)
    }

    /// Calendar days since a moment logged earlier, with both days taken in this moment's zone
    /// so that travel alone never counts as a day. Negative if the clock was moved back.
    /// Falls back to the stored days when the zone is unknown on this device.
    public func days(since earlier: StudyMoment) -> Int {
        // In one zone both days are known already. This runs for every answer, and working out a day takes time.
        if timeZoneID == earlier.timeZoneID { return localDay.days(since: earlier.localDay) }
        guard let zone = TimeZone(identifier: timeZoneID) else {
            return localDay.days(since: earlier.localDay)
        }
        return LocalDay(containing: instant, in: zone)
            .days(since: LocalDay(containing: earlier.instant, in: zone))
    }

    /// Rebuilds a stored moment without recomputing its day.
    package init(millisecondsSince1970: Int64, timeZoneID: String, localDay: LocalDay) {
        self.millisecondsSince1970 = millisecondsSince1970
        self.timeZoneID = timeZoneID
        self.localDay = localDay
    }
}
