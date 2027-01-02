import Foundation

/// What the tutor remembers: mix-ups that the student confirmed or wrote down, each open until she gets a new question on the same
/// point right. Plain values and rules, apart from any screen. In docs/learning.md in words.
public struct MixUpNotebook: Codable, Hashable, Sendable {
    public static let currentVersion = 1
    /// More would crowd out the ones that matter now.
    public static let mostOpen = 12
    public static let maximumSentence = 400
    /// Days until an open one comes back: at first, after one try, and after more.
    static let waits = [3, 7, 14]
    /// Starts the ID of the session that asks a question for a note. It is stored, so never change it.
    private static let sessionPrefix = "memory."

    /// Saved, so never change a raw value.
    public enum Author: String, Codable, Sendable { case tutor, lesson, student }
    public enum State: String, Codable, Sendable {
        case open, sortedOut
        /// The oldest, once there were too many. It is kept and not asked about.
        case setAside
    }

    /// A later question that says something about the note.
    public struct Try: Codable, Hashable, Sendable {
        public enum Result: String, Codable, Sendable {
            case right, missed
            /// On the same broad topic only, so it shows nothing about the mix-up itself.
            case practice
        }
        public let questionID: String
        public internal(set) var at: StudyMoment
        public let result: Result
    }

    /// What a note is about. A question on the same point has the same idea. If either has none, the same subtopic will do.
    public struct Point: Codable, Hashable, Sendable {
        /// A broad topic.
        public var topicID: String
        public var subtopic: String?
        /// The family of questions and cards, as in `StudyIdeas`.
        public var ideaID: String?
        public init(topicID: String, subtopic: String? = nil, ideaID: String? = nil) { (self.topicID, self.subtopic, self.ideaID) = (topicID, subtopic, ideaID) }
        /// Whether both are about the same thing, also if a subtopic goes by another name for the same idea.
        func isSame(as other: Point) -> Bool {
            topicID == other.topicID && ideaID == other.ideaID && (ideaID != nil || subtopic == other.subtopic)
        }
    }

    public struct Entry: Codable, Hashable, Identifiable, Sendable {
        public let id: String
        public internal(set) var point: Point
        public internal(set) var sentence: String
        /// Who worded the sentence, and where the note came from. They differ once she corrects it.
        public internal(set) var author, source: Author
        /// The question or card it came from, and her answer to it.
        public let itemID: String?
        public internal(set) var answer: String?
        public internal(set) var made: StudyMoment
        /// Since when it has been open: made, or opened again.
        public internal(set) var opened: StudyMoment
        public internal(set) var state = State.open
        public internal(set) var sortedOut: StudyMoment?
        /// Every try since it was made, in order.
        public internal(set) var tries: [Try] = []

        /// Those since it was last opened, which decide when it comes back.
        private var recent: [Try] { tries.filter { $0.at.millisecondsSince1970 >= opened.millisecondsSince1970 } }
        fileprivate var anchor: StudyMoment { recent.last?.at ?? opened }
        fileprivate var wait: Int { waits[min(recent.count, waits.count - 1)] }

        /// 0 when it can come back now. A negative count means that the clock was ahead, and waiting could take months.
        public func daysAway(at now: StudyMoment) -> Int {
            let days = now.days(since: anchor)
            return days < 0 ? 0 : max(0, wait - days)
        }
        /// The next day it can come back. `nil` unless it is open.
        public func nextDay(at now: StudyMoment) -> LocalDay? { state == .open ? now.localDay.adding(days: daysAway(at: now)) : nil }
        /// Since it was last opened.
        public var hasTried: Bool { !recent.isEmpty }
        public func tried(onDayOf now: StudyMoment) -> Try? { tries.last { now.days(since: $0.at) == 0 } }
    }

    /// The one suggestion of a day. `entryID` is `nil` once she said not today.
    private struct Offer: Codable, Hashable { let at: StudyMoment; var entryID: String? }
    /// Her last yes, until the session can't take it back any more.
    fileprivate struct Yes: Codable, Hashable { let sessionID, entryID: String; var before: Entry? }

    public private(set) var version = currentVersion
    public private(set) var entries: [Entry] = []
    /// Questions and cards whose note she deleted. They never bring one back.
    public private(set) var deletedItemIDs: Set<String> = []
    private var offer: Offer?
    private var yes: Yes?

    public init() {}

    /// Whether this version can use it. Anything else is left as it is.
    public var isSound: Bool { version == Self.currentVersion && Set(entries.map(\.id)).count == entries.count }

    public func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }
    public func entry(about itemID: String) -> Entry? { entries.first { $0.itemID == itemID } }
    /// The latest first.
    public func entries(_ state: State) -> [Entry] {
        entries.filter { $0.state == state }.sorted { ($0.sortedOut ?? $0.opened).millisecondsSince1970 > ($1.sortedOut ?? $1.opened).millisecondsSince1970 }
    }

    // MARK: Writing in it

    /// Adds a note, or joins it to the one about the same question or card. Her own wording stays unless she writes again.
    /// `nil` if she deleted the note on this item: only she can bring it back, by writing one.
    @discardableResult
    public mutating func add(_ id: String, _ sentence: String, by author: Author, on point: Point, itemID: String? = nil, answer: String? = nil, at now: StudyMoment) -> Entry? {
        guard let sentence = Self.clean(sentence) else { return nil }
        if let itemID {
            if author == .student { deletedItemIDs.remove(itemID) } else if deletedItemIDs.contains(itemID) { return nil }
        }
        if let index = entries.firstIndex(where: { itemID != nil && $0.itemID == itemID }) {
            if author == .student || entries[index].author != .student { (entries[index].sentence, entries[index].author) = (sentence, author) }
            (entries[index].source, entries[index].made, entries[index].answer) = (author, now, answer ?? entries[index].answer)
            if entries[index].state != .open { open(index, at: now) }
            if author == .student, yes?.entryID == entries[index].id { yes?.before = entries[index] }
            return entries[index]
        }
        let entry = Entry(id: id, point: point, sentence: sentence, author: author, source: author, itemID: itemID, answer: answer, made: now, opened: now)
        entries.append(entry)
        makeRoom(for: id)
        return entry
    }

    /// The tutor's guess, when she said yes to it.
    public mutating func confirm(_ id: String, _ sentence: String, on point: Point, itemID: String, answer: String?, in sessionID: String, at now: StudyMoment) {
        // A second guess in the same session, once it started over.
        let before = yes.flatMap { $0.sessionID == sessionID && entry($0.entryID)?.itemID == itemID ? $0 : nil }.map(\.before) ?? entry(about: itemID)
        if let entry = add(id, sentence, by: .tutor, on: point, itemID: itemID, answer: answer, at: now) { yes = Yes(sessionID: sessionID, entryID: entry.id, before: before) }
    }

    /// She took that yes back in the same session, so it is as if she had never said it. What she changed herself since then stays.
    public mutating func takeBack(in sessionID: String) {
        guard let yes, yes.sessionID == sessionID else { return }
        self.yes = nil
        guard let index = entries.firstIndex(where: { $0.id == yes.entryID }) else { return }
        guard let before = yes.before else { entries.remove(at: index); return }
        entries[index] = before
        // Others may have taken its place since.
        makeRoom(for: "")
    }

    /// What she confirmed in a session, if it is still there.
    public func confirmed(in sessionID: String) -> Entry? { yes.flatMap { $0.sessionID == sessionID ? entry($0.entryID) : nil } }

    /// Her own change. On another point, what she answered on the old one shows nothing, so the note starts over.
    public mutating func correct(_ id: String, to sentence: String, on point: Point, at now: StudyMoment) {
        guard let index = entries.firstIndex(where: { $0.id == id }), let sentence = Self.clean(sentence) else { return }
        let old = entries[index]
        func change(_ entry: inout Entry) {
            if old.sentence != sentence { (entry.sentence, entry.author) = (sentence, .student) }
            entry.point = point
            guard !old.point.isSame(as: point) else { return }
            // Also without any tries: an answer from before the move could be taken for one.
            (entry.tries, entry.opened, entry.sortedOut) = ([], now, nil)
            if entry.state == .sortedOut { entry.state = .open }
        }
        change(&entries[index])
        guard entries[index] != old else { return }
        // Taking her yes back must not undo this.
        if yes?.entryID == id {
            var before = yes?.before ?? entries[index]
            change(&before)
            yes?.before = before
        }
        if old.state != .open, entries[index].state == .open { makeRoom(for: id) }
    }

    /// What `putBack` needs to undo a `delete`.
    public struct Deleted: Hashable, Sendable {
        public let entry: Entry
        /// Its question or card was already kept from bringing one back.
        fileprivate let wasDeleted: Bool
        /// Her yes, if its session could still take it back.
        fileprivate let yes: Yes?
        public var sessionID: String? { yes?.sessionID }
    }

    @discardableResult
    public mutating func delete(_ id: String) -> Deleted? {
        guard let entry = entry(id) else { return nil }
        let deleted = Deleted(entry: entry, wasDeleted: entry.itemID.map(deletedItemIDs.contains) ?? false, yes: yes?.entryID == id ? yes : nil)
        if let itemID = entry.itemID { deletedItemIDs.insert(itemID) }
        entries.removeAll { $0.id == id }
        if deleted.yes != nil { yes = nil }
        return deleted
    }

    /// Undoes `delete`, with the yes that its session can take back unless she has said another since.
    public mutating func putBack(_ deleted: Deleted) {
        guard entry(deleted.entry.id) == nil else { return }
        if let itemID = deleted.entry.itemID, !deleted.wasDeleted { deletedItemIDs.remove(itemID) }
        entries.append(deleted.entry)
        if yes == nil { yes = deleted.yes }
        makeRoom(for: deleted.entry.id)
    }

    /// Opens one that was sorted out or set aside. It comes back like a new one.
    public mutating func reopen(_ id: String, at now: StudyMoment) {
        if let index = entries.firstIndex(where: { $0.id == id && $0.state != .open }) { open(index, at: now) }
    }

    private mutating func open(_ index: Int, at now: StudyMoment) {
        (entries[index].state, entries[index].opened, entries[index].sortedOut) = (.open, now, nil)
        makeRoom(for: entries[index].id)
    }

    /// The one open longest makes room.
    private mutating func makeRoom(for id: String) {
        while entries.count(where: { $0.state == .open }) > Self.mostOpen {
            guard let oldest = entries.indices.filter({ entries[$0].state == .open && entries[$0].id != id }).min(by: { entries[$0].opened.millisecondsSince1970 < entries[$1].opened.millisecondsSince1970 }) else { return }
            entries[oldest].state = .setAside
        }
    }

    /// One line. `nil` if nothing is left.
    static func clean(_ text: String) -> String? {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty || text.count > maximumSentence ? nil : text
    }

    // MARK: Coming back

    /// A question she hasn't seen for a note: on the same idea, or the same subtopic if an idea isn't known, then only the same topic.
    public func question(for entry: Entry, in bank: QuestionBank, idea: (String) -> String?) -> (question: BankQuestion, isSamePoint: Bool)? {
        let seen = Set(bank.record.uses.map(\.questionID))
        let found = bank.unused.enumerated().filter { $0.element.topicID == entry.point.topicID && $0.element.id != entry.itemID && !seen.contains($0.element.id) }
            .map { (question: $0.element, rank: Self.rank($0.element, entry.point, idea), place: $0.offset) }
            .min { ($0.rank, $0.question.origin == .starter ? 0 : 1, $0.place) < ($1.rank, $1.question.origin == .starter ? 0 : 1, $1.place) }
        return found.map { ($0.question, $0.rank < 2) }
    }

    /// 0 for the same idea, 1 for the same subtopic when either has no idea, and 2 for the same topic only.
    private static func rank(_ question: BankQuestion, _ point: Point, _ idea: (String) -> String?) -> Int {
        if let noted = point.ideaID, let asked = idea(question.id) { return noted == asked ? 0 : 2 }
        return point.subtopic.map { $0.caseInsensitiveCompare(question.content.subtopic) == .orderedSame } == true ? 1 : 2
    }

    public static func sessionID(for entryID: String, _ unique: String) -> String { "\(sessionPrefix)\(entryID).\(unique)" }

    /// Reads the saved answers, so an answer counts wherever it was given and a crash loses nothing. Doing it again changes nothing.
    /// Only the first answer to a question she had not seen counts, without help, once the note was due. A worked mistake's question can
    /// wait for days with its explanation already read, so the note must have been due when she first saw it. If that can't be
    /// read, the answer decides nothing.
    public mutating func update(from bank: QuestionBank, idea: (String) -> String?, at now: StudyMoment) {
        var seen = Set<String>()
        // A worked mistake's question is first asked in its own session. A later review is never the first, even if the clock was set back.
        let firsts = bank.record.uses.filter { !$0.questionID.hasPrefix(WorkedMistake.prefix) || PracticeSession.isWorkedID($0.sessionID) }.sorted { $0.used.millisecondsSince1970 < $1.used.millisecondsSince1970 }.filter { seen.insert($0.questionID).inserted }
        let shown = Dictionary(bank.record.sessions.filter { PracticeSession.isWorkedID($0.id) }.map { ($0.id, $0.started) }) { first, _ in first }
        func isDue(_ entry: Entry, at moment: StudyMoment) -> Bool { moment.millisecondsSince1970 > entry.anchor.millisecondsSince1970 && moment.days(since: entry.anchor) >= entry.wait }
        for index in entries.indices where entries[index].state != .setAside {
            var entry = entries[index]
            // "Looks wrong" leaves an answer out of everything. A withdrawn question's answer stays.
            let hidden = entry.tries.filter { bank.record.flags[$0.questionID] != nil }
            if !hidden.isEmpty {
                entry.tries.removeAll { bank.record.flags[$0.questionID] != nil }
                if entry.state == .sortedOut, hidden.contains(where: { $0.result == .right && $0.at == entry.sortedOut }) { (entry.state, entry.sortedOut) = (.open, nil) }
            }
            // From before the clock was set back.
            if entry.state == .open, now.days(since: entry.anchor) < 0 {
                entry.opened = min(entry.opened, now)
                for place in entry.tries.indices where now.days(since: entry.tries[place].at) < 0 { entry.tries[place].at = now }
            }
            for use in firsts where entry.state == .open {
                guard isDue(entry, at: use.used), let first = PracticeSession.isWorkedID(use.sessionID) ? shown[use.sessionID] : use.used, isDue(entry, at: first), !entry.tries.contains(where: { $0.questionID == use.questionID }),
                      use.questionID != entry.itemID, let question = bank.question(use.questionID), question.passageID == nil, question.topicID == entry.point.topicID,
                      !bank.hadHelp(use), let result = bank.result(of: use), result == .right || result == .wrong else { continue }
                if Self.rank(question, entry.point, idea) < 2 {
                    entry.tries.append(Try(questionID: question.id, at: use.used, result: result == .right ? .right : .missed))
                    if result == .right { (entry.state, entry.sortedOut) = (.sortedOut, use.used) }
                } else if use.sessionID.hasPrefix(Self.sessionID(for: entry.id, "")) {
                    entry.tries.append(Try(questionID: question.id, at: use.used, result: .practice))
                }
            }
            entries[index] = entry
        }
        // One that is open again can be one too many.
        entries.last { $0.state == .open }.map { makeRoom(for: $0.id) }
    }

    /// Chooses the note to come back today, unless one was chosen or she said not today: the one that has been due longest and has
    /// a question left.
    public mutating func chooseToday(from bank: QuestionBank, idea: (String) -> String?, at now: StudyMoment) {
        guard offer.map({ now.days(since: $0.at) != 0 }) ?? true else { return }
        let due = entries.filter { $0.state == .open && $0.daysAway(at: now) == 0 }
            .sorted { now.days(since: $0.anchor) - $0.wait > now.days(since: $1.anchor) - $1.wait }
        offer = due.first { question(for: $0, in: bank, idea: idea) != nil }.map { Offer(at: now, entryID: $0.id) }
    }

    /// The one chosen for today, while it waits or once it was tried today.
    public func today(at now: StudyMoment) -> Entry? {
        guard let offer, now.days(since: offer.at) == 0, let entry = offer.entryID.flatMap({ self.entry($0) }) else { return nil }
        return entry.tried(onDayOf: now) != nil || entry.state == .open && entry.daysAway(at: now) == 0 ? entry : nil
    }

    /// Whether one was offered today, also if she put it off or deleted it since.
    public func hasOffered(at now: StudyMoment) -> Bool { offer.map { now.days(since: $0.at) == 0 } ?? false }
    public mutating func notToday(at now: StudyMoment) { offer = Offer(at: now, entryID: nil) }
}

private func min(_ a: StudyMoment, _ b: StudyMoment) -> StudyMoment { a.millisecondsSince1970 <= b.millisecondsSince1970 ? a : b }

/// As it was captured, with its day.
extension StudyMoment: Codable {
    private enum CodingKeys: String, CodingKey { case at, zone, day }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let day = LocalDay(try values.decode(String.self, forKey: .day)) else { throw DecodingError.dataCorruptedError(forKey: .day, in: values, debugDescription: "No such day") }
        self.init(millisecondsSince1970: try values.decode(Int64.self, forKey: .at), timeZoneID: try values.decode(String.self, forKey: .zone), localDay: day)
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(millisecondsSince1970, forKey: .at)
        try values.encode(timeZoneID, forKey: .zone)
        try values.encode(localDay.description, forKey: .day)
    }
}
