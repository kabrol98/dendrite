import Foundation

/// When something happened, by a clock the student can change. Setting the clock back never makes it older, and a time that
/// turns out to be in the future still passes.
public struct TopUpMark: Codable, Equatable, Sendable {
    static let hour: Int64 = 3_600_000, day = 24 * hour
    /// 1970 to 2100.
    private static let sane: ClosedRange<Int64> = 0...4_102_444_800_000

    /// Milliseconds since 1970.
    private var at: Int64
    /// What the clock said when it was first seen to be before `at`, or later if it was set back again.
    private var behind: Int64?

    /// Becomes the time of the first `settle`.
    static let unknown = TopUpMark(at: -1)

    private init(at: Int64) { self.at = at }
    public init(_ now: StudyMoment) { at = now.millisecondsSince1970 }

    /// Compares the clock with the mark. Call it before `age`.
    mutating func settle(_ now: Int64) {
        // `unknown`, or a time that only a damaged file holds. Counting from now is the careful choice.
        if !Self.sane.contains(at) { (at, behind) = (now, nil) }
        behind = now >= at ? nil : min(behind.flatMap { Self.sane.contains($0) ? $0 : nil } ?? now, now)
    }

    func age(_ now: Int64) -> Int64 { now - (behind ?? at) }
    /// Waited out while the clock was behind it. It must go now, or it would count again once the clock catches up.
    func isSpent(_ now: Int64) -> Bool { behind != nil && age(now) >= Self.day }
}

/// The switch and the limits of question top-ups. The rules are in docs/tasks/007-question-top-ups.md.
///
/// It is kept apart from the study data, so restoring a backup or erasing everything cannot reset a limit or give consent.
/// Any stored property added here or in the types below must be optional, or an update could not read the file it finds.
public struct TopUpRecord: Codable, Equatable, Sendable {
    /// Why nothing is tried for a day.
    public enum Pause: String, Codable, Sendable {
        case usageLimit, unavailable
        /// The file could not be read, so how much was used is unknown.
        case unreadable
    }

    public struct Batch: Codable, Equatable, Sendable {
        public let id: String
        fileprivate var started: TopUpMark
        /// Questions that reached the bank.
        public var added = 0
        /// It came to a result. One without has stopped early, even if the app was closed during it.
        public var isDone = false
    }

    /// Checked questions that wait for the session and its report to close.
    public struct Held: Codable, Equatable, Sendable {
        public let batchID, topicID: String
        public let questions: [SessionQuestion]
        public init(batchID: String, topicID: String, questions: [SessionQuestion]) {
            (self.batchID, self.topicID, self.questions) = (batchID, topicID, questions)
        }
    }

    private struct Stop: Codable, Equatable { let reason: Pause; var since: TopUpMark }

    /// At most this many batches in any 24 hours.
    public static let maximumBatches = 4
    /// Old batches are kept a while, because setting the clock back makes them count again.
    private static let kept = 16

    public var isOn = false
    public var held: Held?
    private var batches: [Batch] = []
    /// Topics whose batch was no good.
    private var failed: [String: TopUpMark] = [:]
    private var stop: Stop?

    public init(isOn: Bool = false) { self.isOn = isOn }

    /// Stands in for a file that cannot be read. It is off, and full for a day from the first `settle`.
    public static var unreadable: TopUpRecord {
        var record = TopUpRecord()
        record.stop = Stop(reason: .unreadable, since: .unknown)
        return record
    }

    /// Questions still waiting go too, since the student no longer wants new ones.
    public mutating func turnOff() { (isOn, held) = (false, nil) }

    /// Compares every time with the clock. Call it before reading anything below, and save the result.
    public mutating func settle(_ moment: StudyMoment) {
        let now = moment.millisecondsSince1970
        for index in batches.indices { batches[index].started.settle(now) }
        batches.removeAll { $0.started.isSpent(now) }
        for id in failed.keys { failed[id]!.settle(now) }
        failed = failed.filter { !$0.value.isSpent(now) && $0.value.age(now) < 7 * TopUpMark.day }
        stop?.since.settle(now)
        if stop?.since.isSpent(now) == true { stop = nil }
    }

    private func recent(_ moment: StudyMoment) -> [Batch] {
        batches.filter { $0.started.age(moment.millisecondsSince1970) < TopUpMark.day }
    }

    /// Batches in the last 24 hours, and the questions they added.
    public func count(_ now: StudyMoment) -> Int { recent(now).count }
    public func added(_ now: StudyMoment) -> Int { recent(now).reduce(0) { $0 + $1.added } }

    public func pause(_ now: StudyMoment) -> Pause? {
        stop.flatMap { $0.since.age(now.millisecondsSince1970) < TopUpMark.day ? $0.reason : nil }
    }

    public func hasFailed(_ topicID: String, _ now: StudyMoment) -> Bool {
        failed[topicID].map { $0.age(now.millisecondsSince1970) < TopUpMark.day } ?? false
    }

    /// The last batch stopped early less than an hour ago. Without this wait, switching between apps could use up the limit.
    public func isWaiting(_ now: StudyMoment) -> Bool {
        batches.last.map { !$0.isDone && $0.started.age(now.millisecondsSince1970) < TopUpMark.hour } ?? false
    }

    public func canStart(_ now: StudyMoment) -> Bool {
        isOn && held == nil && pause(now) == nil && count(now) < Self.maximumBatches && !isWaiting(now)
    }

    public mutating func start(_ id: String, _ now: StudyMoment) {
        batches = (batches + [Batch(id: id, started: TopUpMark(now))]).suffix(Self.kept)
    }

    /// Changes a batch by its ID, so a late result cannot count towards another one.
    public mutating func finish(_ id: String, added: Int = 0) {
        guard let index = batches.firstIndex(where: { $0.id == id }) else { return }
        (batches[index].isDone, batches[index].added) = (true, added)
    }

    /// Only for a batch that got no response at all.
    public mutating func giveBack(_ id: String) { batches.removeAll { $0.id == id } }

    public mutating func fail(_ topicID: String, _ now: StudyMoment) { failed[topicID] = TopUpMark(now) }
    public mutating func pause(for reason: Pause, _ now: StudyMoment) { stop = Stop(reason: reason, since: TopUpMark(now)) }
}
