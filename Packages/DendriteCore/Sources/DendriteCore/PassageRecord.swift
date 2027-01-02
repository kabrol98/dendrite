import Foundation

/// A sitting with science passages. Questions that return in an ordinary study session keep that session's ID instead.
public struct PassageSession: Hashable, Identifiable, Sendable {
    /// Stored, so never change a raw value.
    public enum Kind: String, Hashable, Sendable {
        /// One passage, with feedback after each answer.
        case practice
        /// Part of a practice exam. Its answers count once it has ended.
        case timed
    }

    public let id: String
    public let kind: Kind
    /// "BB", "CP" or "PS".
    public let section: String
    /// `nil` without a limit.
    public let limitMilliseconds: Int?
    /// Measured only when there is a limit.
    public var activeMilliseconds: Int
    public let started: StudyMoment
    public var ended: StudyMoment?

    public init(
        id: String, kind: Kind, section: String, limitMilliseconds: Int? = nil, activeMilliseconds: Int = 0, started: StudyMoment,
        ended: StudyMoment? = nil
    ) {
        (self.id, self.kind, self.section, self.limitMilliseconds) = (id, kind, section, limitMilliseconds)
        (self.activeMilliseconds, self.started, self.ended) = (activeMilliseconds, started, ended)
    }

    /// What to save with a new session, in the order to ask them: every question of its passages, then any others.
    /// A saved one is used up even if it is never answered.
    public func reserve(_ passages: [Passage], questionIDs: [String] = []) -> [QuestionUse] {
        (passages.flatMap { $0.questions.map(\.id) } + questionIDs).map { QuestionUse(sessionID: id, questionID: $0, used: started) }
    }
}

extension Passage {
    /// The passage a question belongs to, which its ID says: "bb.p.sums" for "bb.p.sums.q1". `nil` for any other question.
    public static func id(ofQuestion id: String) -> String? {
        guard id.dropFirst(2).hasPrefix(".p.") else { return nil }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[3].first == "q", Int(parts[3].dropFirst()) != nil else { return nil }
        return parts[..<3].joined(separator: ".")
    }
}

/// Everything stored about passages. The passages themselves ship with the app.
public struct PassageRecord: Hashable, Sendable {
    public var sessions: [PassageSession]
    /// Every question reserved for a session or shown in one, in that order. Some have the ID of an ordinary study session.
    public var uses: [QuestionUse]
    /// Passage questions the student said look wrong, and when.
    public var flags: [String: StudyMoment]
    /// For the questions of timed sections, in no order.
    public var marks: [PassageMark] = []
    /// Rows left out of the above because this version cannot read them. They stay in the file, and in backups.
    public var unreadable = 0
    /// Questions by session where that row cannot be read. They are still used up.
    public var unreadableUses: [String: Set<String>] = [:]
    /// Sessions whose row cannot be read and may be a timed section's. Whether one has ended isn't known, so it keeps its questions and its answers
    /// count for nothing.
    public var unreadableSections: Set<String> = []

    public init(sessions: [PassageSession] = [], uses: [QuestionUse] = [], flags: [String: StudyMoment] = [:]) {
        (self.sessions, self.uses, self.flags) = (sessions, uses, flags)
    }

    /// Every question in any session, answered or not. None of them may come up in a timed section.
    public var usedQuestionIDs: Set<String> { unreadableUses.values.reduce(into: Set(uses.map(\.questionID))) { $0.formUnion($1) } }
    /// Waiting in a timed section that has not ended. They must not come up anywhere else meanwhile.
    public var heldQuestionIDs: Set<String> {
        questionIDs(in: unreadableSections.union(sessions.filter { $0.kind == .timed && $0.ended == nil }.map(\.id)))
    }
    /// In any timed section, answered or not.
    public var timedQuestionIDs: Set<String> { questionIDs(in: unreadableSections.union(sessions.filter { $0.kind == .timed }.map(\.id))) }
    private func questionIDs(in ids: Set<String>) -> Set<String> {
        Set(uses.filter { ids.contains($0.sessionID) }.map(\.questionID)).union(ids.flatMap { unreadableUses[$0] ?? [] })
    }
    public var usedPassageIDs: Set<String> { Set(usedQuestionIDs.compactMap(Passage.id(ofQuestion:))) }

    /// Passages never opened or reserved, in file order. `section` is "BB", "CP", "PS", or `nil` for all.
    public func unused(_ passages: [Passage], section: String? = nil) -> [Passage] {
        let used = usedPassageIDs
        return passages.filter { (section == nil || $0.section == section) && !used.contains($0.id) }
    }

    /// Passages opened before in which an update put questions she has never met, with those questions. Opening one used up all it had then.
    /// None waits in a timed section.
    public func updated(_ passages: [Passage]) -> [(passage: Passage, new: [Passage.Question])] {
        let usedQuestions = usedQuestionIDs, used = usedPassageIDs, held = Set(heldQuestionIDs.compactMap(Passage.id(ofQuestion:)))
        return passages.filter { used.contains($0.id) && !held.contains($0.id) }.compactMap { passage in
            let new = passage.questions.filter { !usedQuestions.contains($0.id) && flags[$0.id] == nil }
            return new.isEmpty ? nil : (passage, new)
        }
    }

    public func uses(in sessionID: String) -> [QuestionUse] { uses.filter { $0.sessionID == sessionID } }

    /// Inserts or updates a session, its uses and one flag, as `PassageStore` does.
    public mutating func save(_ session: PassageSession, uses new: [QuestionUse], hiding flag: (questionID: String, at: StudyMoment)? = nil) {
        if let flag { flags[flag.questionID] = flag.at }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index] = session } else { sessions.append(session) }
        new.forEach { save($0) }
    }

    public mutating func save(_ mark: PassageMark) {
        if let index = marks.firstIndex(where: { ($0.sessionID, $0.questionID) == (mark.sessionID, mark.questionID) }) { marks[index] = mark } else { marks.append(mark) }
    }

    mutating func save(_ use: QuestionUse) {
        if let index = uses.firstIndex(where: { ($0.sessionID, $0.questionID) == (use.sessionID, use.questionID) }) { uses[index] = use } else { uses.append(use) }
    }
}

public protocol PassageStore: Sendable {
    func passages() throws -> PassageRecord
    /// Whether a timed section is open now, from its own row. One that cannot be read doesn't count, since nothing could end it.
    func isInTimedSection() throws -> Bool
    /// Saves a new session with the questions it reserves, all of it or none. Throws if the session exists, or if it is timed and
    /// any of the questions was in an earlier passage session, or answered or hinted in an ordinary one.
    func startPassages(_ session: PassageSession, reserving uses: [QuestionUse]) throws
    /// Updates a session, together with one question's use and one flag when given.
    func savePassages(_ session: PassageSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws
    /// Updates a timed session, together with one question's use, its mark and a setting when given.
    func saveTimed(_ session: PassageSession, use: QuestionUse?, mark: PassageMark?, with setting: SettingChange?) throws
}

extension BankSnapshot {
    /// Adds the passage questions that were answered or hidden, so a missed one comes back, counts and can be unhidden like any other.
    /// Passage questions not used yet stay out, because they are only asked with the rest of their passage. `released` tells which answers
    /// to questions the app no longer has were right.
    public func including(_ passages: [Passage], _ record: PassageRecord, released: [String: ReleasedQuestion] = [:]) -> BankSnapshot {
        var all = self
        let own = Dictionary(record.sessions.map { ($0.id, $0) }) { first, _ in first }
        // In an ordinary session, even a question only shown matters: a relaunch returns to it.
        let counted = record.uses.filter { use in !record.unreadableSections.contains(use.sessionID) && own[use.sessionID].map { use.isSpent && ($0.kind == .practice || $0.ended != nil) } ?? true }
        let known = Set(counted.map(\.questionID)).union(record.flags.keys)
        let shipped = passages.flatMap(\.questions), current = Set(shipped.map(\.id))
        all.withdrawn = released.filter { known.contains($0.key) && !current.contains($0.key) }
        all.questions += shipped.filter { known.contains($0.id) }
            .compactMap { BankQuestion(topicID: $0.topicID, origin: .starter, content: $0.content) }
        all.flags.merge(record.flags) { first, _ in first }
        all.passageSessions = own.mapValues(\.started)
        all.unreadableUses.merge(record.unreadableUses) { $0.union($1) }
        (all.heldQuestionIDs, all.timedQuestionIDs) = (record.heldQuestionIDs, record.timedQuestionIDs)
        // A passage's questions are saved when it starts, so their place says nothing about when they were answered. In an ordinary
        // session it does, whatever happened to the iPad's clock, so those keep their order.
        let reserved = counted.filter { own[$0.sessionID] != nil }.enumerated()
            .sorted { ($0.element.used.millisecondsSince1970, $0.offset) < ($1.element.used.millisecondsSince1970, $1.offset) }.map(\.element)
        let timed = reserved.filter { own[$0.sessionID]?.kind == .timed }
        all.uses = Self.leading(timed, in: Self.merged(Self.merged(uses, counted.filter { own[$0.sessionID] == nil }), reserved))
        return all
    }

    /// What `including` gives after one more hint or answer in an open passage, without going through the rest. False, and nothing changes, if it isn't
    /// the latest, as after the iPad's clock was set back.
    public mutating func add(_ use: QuestionUse, to question: Passage.Question, in session: PassageSession) -> Bool {
        guard uses.allSatisfy({ $0.used.millisecondsSince1970 <= use.used.millisecondsSince1970 }) else { return false }
        if !questions.contains(where: { $0.id == question.id }), let new = BankQuestion(topicID: question.topicID, origin: .starter, content: question.content) { questions.append(new) }
        passageSessions[session.id] = session.started
        uses.removeAll { ($0.sessionID, $0.questionID) == (use.sessionID, use.questionID) }
        uses.append(use)
        return true
    }

    /// A timed section takes only new questions and holds them until it ends, so its answer to one came before any other. That is
    /// certain, and the time may not be: the iPad's date can have been changed since.
    private static func leading(_ timed: [QuestionUse], in uses: [QuestionUse]) -> [QuestionUse] {
        var waiting = Dictionary(timed.map { ($0.questionID, $0) }) { first, _ in first }
        let firsts = waiting
        return uses.flatMap { use in
            let first = waiting.removeValue(forKey: use.questionID)
            return use == firsts[use.questionID] ? [first].compactMap { $0 } : [first, use].compactMap { $0 }
        }
    }

    /// By time, with each list in its own order.
    private static func merged(_ uses: [QuestionUse], _ others: [QuestionUse]) -> [QuestionUse] {
        var (merged, rest) = ([QuestionUse](), others[...])
        for use in uses {
            while let next = rest.first, next.used.millisecondsSince1970 < use.used.millisecondsSince1970 { merged.append(rest.removeFirst()) }
            merged.append(use)
        }
        return merged + rest
    }
}

extension BankQuestion {
    /// `nil` for a question that stands alone.
    public var passageID: String? { Passage.id(ofQuestion: id) }
}
