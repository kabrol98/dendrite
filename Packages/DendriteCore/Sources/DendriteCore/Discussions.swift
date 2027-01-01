/// When the student last went over a question or card with its answer in view, such as with the tutor or on her own.
/// Such an item comes back a day later at the earliest, and an answer to it on that day says nothing about the topic.
public struct Discussions: Hashable, Sendable, Codable {
    /// By question, card or lesson question ID, in the order they happened. Every one is kept: an answer given between two of them
    /// must not count later on.
    private var moments: [String: [Stored]] = [:]

    public init() {}

    private struct Stored: Hashable, Sendable, Codable {
        let at: Int64
        let zone, day: String

        init(_ moment: StudyMoment) { (at, zone, day) = (moment.millisecondsSince1970, moment.timeZoneID, moment.localDay.description) }
        /// `nil` if a backup was edited into something that is no day.
        var moment: StudyMoment? { LocalDay(day).map { StudyMoment(millisecondsSince1970: at, timeZoneID: zone, localDay: $0) } }
    }

    public mutating func add(_ itemIDs: some Sequence<String>, at moment: StudyMoment) {
        for id in itemIDs { moments[id, default: []].append(Stored(moment)) }
    }

    /// The latest one, or the latest up to a moment.
    public func last(_ itemID: String, upTo moment: StudyMoment? = nil) -> StudyMoment? {
        moments[itemID]?.last { stored in moment.map { stored.at <= $0.millisecondsSince1970 } ?? true }?.moment
    }

    /// The one rule for what going over something holds back: its answer was in view too recently for a right answer at this moment to
    /// prove anything. That lasts until the next day, and for a card at least some hours too, so a minute past midnight is not enough.
    public func holds(_ itemID: String, isCard: Bool = true, at moment: StudyMoment) -> Bool {
        last(itemID, upTo: moment).map { isCard ? !TopicStrengths.isLaterDay(moment, than: $0) : moment.days(since: $0) < 1 } ?? false
    }
}
