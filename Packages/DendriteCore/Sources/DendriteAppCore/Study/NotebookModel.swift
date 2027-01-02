import DendriteCore
import Foundation
import Observation

/// What a new note, or a change to one, starts from.
public struct NoteDraft: Hashable {
    /// `nil` for a new one.
    public var entryID: String?
    public var sentence = ""
    public var point: MixUpNotebook.Point?
    /// What she missed, when she writes one after work on a gap.
    public var itemID, answer: String?

    public init(entryID: String? = nil, sentence: String = "", point: MixUpNotebook.Point? = nil, itemID: String? = nil, answer: String? = nil) {
        self.entryID = entryID
        self.sentence = sentence
        self.point = point
        self.itemID = itemID
        self.answer = answer
    }
}

/// The tutor's notebook: keeps the notebook, reads the saved answers into it, and asks the one question that looks back. The rules are in
/// `MixUpNotebook`. It is saved as one setting, and nothing here sends anything.
@MainActor @Observable
public final class NotebookModel {
    /// The note that comes back today.
    public struct Today {
        public let entry: MixUpNotebook.Entry
        /// It was tried today.
        public let isDone: Bool

        public init(entry: MixUpNotebook.Entry, isDone: Bool) {
            self.entry = entry
            self.isDone = isDone
        }
    }

    /// The question on screen.
    public struct Comeback {
        public let entryID: String
        public let run: QuestionRun
        /// Otherwise it is on the same topic only, and can't sort the note out.
        public let isSamePoint: Bool

        public init(entryID: String, run: QuestionRun, isSamePoint: Bool) {
            self.entryID = entryID
            self.run = run
            self.isSamePoint = isSamePoint
        }
    }

    public static let key = "memory.notebook"
    public static func keptKey(_ number: Int) -> String { "\(key).kept.\(number)" }
    private let study: StudyModel
    private let practice: PracticeModel
    /// Owns this, and knows what each question and card tests.
    private unowned let gaps: GapModel
    private let generation: Int
    public private(set) var notebook = MixUpNotebook()
    public var title: String { "\(study.preferences.tutorName)’s notebook" }
    /// What is saved is damaged or from a newer version. Nothing is saved over it.
    public private(set) var isUnreadable = false
    /// Nobody knows what is saved, so there is nothing to start over from either.
    public private(set) var canStartOver = false
    public private(set) var comeback: Comeback?
    /// Until then a question's idea isn't known, and an answer could be taken for less than it is.
    @ObservationIgnored private var hasLoaded = false

    public init(study: StudyModel, practice: PracticeModel, gaps: GapModel) {
        (self.study, self.practice, self.gaps) = (study, practice, gaps)
        generation = study.generation
        do {
            guard let data = try study.store.setting(Self.key) else { return }
            if let saved = try? JSONDecoder().decode(MixUpNotebook.self, from: data), saved.isSound { notebook = saved } else { (isUnreadable, canStartOver) = (true, true) }
        } catch { isUnreadable = true }
    }

    /// False if it could not be saved, and then nothing changed. She is told only about what she did herself.
    @discardableResult
    private func change(isHers: Bool = true, _ edit: (inout MixUpNotebook) -> Void) -> Bool {
        guard study.generation == generation, !isUnreadable else { return false }
        var new = notebook
        edit(&new)
        guard new != notebook else { return true }
        do { try study.store.saveSetting(Self.key, JSONEncoder().encode(new)) } catch {
            if isHers { study.saveFailed = true }
            return false
        }
        notebook = new
        return true
    }

    /// An empty notebook, once the old one has a place of its own.
    public func startOver() {
        guard study.generation == generation, canStartOver else { return }
        do {
            if let old = try study.store.setting(Self.key) {
                guard let free = try (1...9).map(Self.keptKey).first(where: { try study.store.setting($0) == nil }) else { throw CocoaError(.fileWriteUnknown) }
                try study.store.saveSetting(free, old)
            }
            try study.store.saveSetting(Self.key, JSONEncoder().encode(MixUpNotebook()))
        } catch { study.saveFailed = true; return }
        (notebook, isUnreadable, canStartOver) = (MixUpNotebook(), false, false)
    }

    // MARK: Writing

    /// She said yes to the tutor's guess about this.
    public func confirmed(_ guess: String, on item: MissedItem, topicID: String, in sessionID: String) {
        change { $0.confirm(UUID().uuidString, Self.sentence(guess), on: point(item, topicID), itemID: item.id, answer: item.chosen, in: sessionID, at: study.now()) }
    }
    public func takeBack(in sessionID: String) { change { $0.takeBack(in: sessionID) } }
    public func confirmed(in sessionID: String) -> MixUpNotebook.Entry? { notebook.confirmed(in: sessionID) }

    /// Once she said yes it isn't a guess any more: "It sounds like you counted…" becomes "You counted…".
    public static func sentence(_ guess: String) -> String {
        let text = guess.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.prefixMatch(of: /(?i)(?:it (?:sounds|looks|seems) (?:to me )?(?:like|as if|as though|that)|maybe|perhaps|i think(?: that)?),? (?=you\b)/) else { return text }
        let rest = String(text[start.range.upperBound...])
        return (rest.prefix(1).uppercased() + rest.dropFirst()).replacing(/\?$/, with: ".")
    }

    private func point(_ item: MissedItem, _ topicID: String) -> MixUpNotebook.Point {
        .init(topicID: topicID, subtopic: practice.bank.question(item.id)?.content.subtopic ?? item.idea, ideaID: item.ideaID)
    }

    /// Her own note on what the tutor guessed wrong, with what she told it instead.
    public func draft(after session: GapSession) -> NoteDraft {
        var draft = NoteDraft(point: point(session.first, session.topicID), itemID: session.first.id, answer: session.first.chosen)
        if case .instead(let text) = session.place.reaction, text.count <= MixUpNotebook.maximumSentence { draft.sentence = text }
        return draft
    }

    public func draft(changing entry: MixUpNotebook.Entry) -> NoteDraft { NoteDraft(entryID: entry.id, sentence: entry.sentence, point: entry.point, itemID: entry.itemID) }

    public func canSave(_ draft: NoteDraft) -> Bool {
        let length = draft.sentence.trimmingCharacters(in: .whitespacesAndNewlines).count
        return draft.point != nil && length > 0 && length <= MixUpNotebook.maximumSentence && !isUnreadable
    }

    public func save(_ draft: NoteDraft) -> Bool {
        guard canSave(draft), let point = draft.point else { return false }
        return change {
            if let id = draft.entryID { $0.correct(id, to: draft.sentence, on: point, at: study.now()) } else {
                $0.add(UUID().uuidString, draft.sentence, by: .student, on: point, itemID: draft.itemID, answer: draft.answer, at: study.now())
            }
        }
    }

    public func delete(_ entry: MixUpNotebook.Entry) { change { $0.delete(entry.id) } }
    public func reopen(_ entry: MixUpNotebook.Entry) { change { $0.reopen(entry.id, at: study.now()) } }

    /// What a note on a topic can be about, so that a question can test it.
    public func ideas(on topicID: String) -> [StudyIdea] { gaps.ideas.flatMap(\.ideas).filter { $0.topicID == topicID } }

    // MARK: Coming back

    private func idea(_ itemID: String) -> String? { gaps.ideas.lazy.compactMap { $0.idea(for: itemID) }.first?.id }

    /// Takes in the answers since the last time, once what they test is known.
    public func update() async {
        if !hasLoaded {
            await gaps.load()
            hasLoaded = true
        }
        refresh()
    }

    public func refresh() { change(isHers: false, takeIn) }

    private func takeIn(_ notebook: inout MixUpNotebook) {
        guard hasLoaded, !notebook.entries.isEmpty, !practice.isUnreadable, !practice.isInTimedSection else { return }
        notebook.update(from: practice.bank, idea: idea, at: study.now())
    }

    /// With every answer so far, also those not taken in yet. It saves nothing, so a screen can read it while it draws.
    public var current: MixUpNotebook {
        var current = notebook
        takeIn(&current)
        return current
    }

    /// For the day's plan. Whether a note comes back today.
    public func chooseToday() -> Bool {
        guard hasLoaded, !practice.isUnreadable else { return false }
        change(isHers: false) {
            takeIn(&$0)
            $0.chooseToday(from: practice.bank, idea: idea, at: study.now())
        }
        return today != nil
    }

    public var today: Today? {
        let now = study.now()
        return notebook.today(at: now).map { Today(entry: $0, isDone: $0.tried(onDayOf: now) != nil) }
    }
    public func notToday() { change { $0.notToday(at: study.now()) } }

    /// For its page. Her answer stays on screen when she returns to it, until the note is offered again.
    public func open(_ entryID: String) {
        refresh()
        let isOffered = today.map { $0.entry.id == entryID && !$0.isDone } == true
        if let comeback, comeback.entryID == entryID, comeback.run.answer != nil, !isOffered { comeback.run.showedAnswers() } else { start(entryID) }
    }

    /// Asks a question for the note that comes back today. It is an ordinary answer, so there is no place to save.
    public func start(_ entryID: String) {
        guard study.generation == generation, gaps.blocking == nil, !practice.isInTimedSection, let today, !today.isDone, today.entry.id == entryID,
              let found = notebook.question(for: today.entry, in: practice.bank, idea: idea) else { comeback = nil; return }
        comeback = Comeback(entryID: entryID, run: QuestionRun(MixUpNotebook.sessionID(for: entryID, UUID().uuidString), [found.question.id], practice: practice), isSamePoint: found.isSamePoint)
    }

    /// "Looks wrong". The answer counts for nothing, and another question can take its place.
    public func hideQuestion() {
        guard let old = comeback, old.run.answer != nil, old.run.hide({ _ in [] }) else { return }
        refresh()
        start(old.entryID)
    }

    /// What the answer on screen did to its note.
    public func outcome(_ comeback: Comeback) -> MixUpNotebook.Try? {
        guard let id = comeback.run.ids.first else { return nil }
        return notebook.entry(comeback.entryID)?.tries.last { $0.questionID == id }
    }

    // MARK: Words

    public func topic(_ entry: MixUpNotebook.Entry) -> String { practice.name(of: entry.point.topicID) }

    /// "You said yes to this on December 30."
    public static func origin(_ entry: MixUpNotebook.Entry) -> String {
        let day = entry.made.localDay.friendly, changed = entry.author == .student && entry.source != .student ? ", and changed the wording" : ""
        return switch entry.source {
        case .tutor: "You said yes to this on \(day)\(changed)."
        case .lesson: "From a lesson on \(day)\(changed)."
        case .student: "You wrote this on \(day)."
        }
    }

    public func state(_ entry: MixUpNotebook.Entry) -> String {
        let now = study.now()
        switch entry.state {
        case .sortedOut: return "Sorted out on \((entry.sortedOut ?? entry.made).localDay.friendly): you got this right in a new question."
        case .setAside: return "Set aside to make room. It won’t come back as a question unless you open it again."
        case .open:
            guard let day = entry.nextDay(at: now), entry.daysAway(at: now) > 0 else { return "Open. A new question can check it now." }
            return "Open. A new question can check it from \(day.friendly)."
        }
    }

    /// Why it is suggested. It doesn't say what the mix-up was: that would be a hint.
    public func reason(_ entry: MixUpNotebook.Entry) -> String {
        "You noted a mix-up in \(topic(entry).lowercasedFirst) on \(entry.made.localDay.friendly). See if it’s clear now."
    }
}
