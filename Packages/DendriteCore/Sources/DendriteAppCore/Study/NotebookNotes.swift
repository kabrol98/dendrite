import DendriteCore
import Foundation

/// Where a note belongs. The rows of the map, and the filters.
public enum NotebookSection: String, CaseIterable, Identifiable {
    case chemPhys = "CP", bioBiochem = "BB", psychSoc = "PS", exams
    public var id: Self { self }
    public var title: String { ExamSection(rawValue: rawValue)?.title ?? "How you take exams" }
    /// For VoiceOver.
    public var spokenTitle: String {
        switch self { case .chemPhys: "Chemistry and physics"; case .bioBiochem: "Biology and biochemistry"; case .psychSoc: "Psychology and sociology"; case .exams: title }
    }
}

/// One note as the screens show it: one she confirmed or wrote, or one the app noticed.
public struct NotebookNote: Identifiable, Equatable {
    public enum Source: Equatable { case entry(MixUpNotebook.Entry), noticed(NoticedNote) }
    public enum State: Equatable {
        case maybe, noticed, working, sortedOut
        /// Set aside to make room.
        case older
        public var title: String {
            switch self { case .maybe: "Maybe"; case .noticed: "Noticed"; case .working: "Working on it"; case .sortedOut: "Sorted out"; case .older: "Older note" }
        }
        public var isOpen: Bool { [.maybe, .noticed, .working].contains(self) }
    }
    public let id, sentence: String
    public let state: State
    /// The topic, the area, or that it is about exams.
    public let about: String
    public let topicID: String?
    public let section: NotebookSection?
    public let source: Source

    public var entry: MixUpNotebook.Entry? { if case .entry(let entry) = source { entry } else { nil } }
    public var noticed: NoticedNote? { if case .noticed(let note) = source { note } else { nil } }
}

extension NotebookModel {
    /// Open notes on the page before "More notes". The notebook should name what matters now, not everything there is.
    public static let mostListed = 10
    /// On Progress.
    public static let mostOnCard = 3
    /// How long the map keeps what she sorted out.
    public static let daysOnMap = 30
    /// Cards that today's suggestion asks.
    public static let mostCardsToday = 5

    /// What the app's own notes are worked out from, besides the answers themselves.
    struct NoticedBasis: Equatable {
        let answers, cards, lessons, ideas: Int
        let mistakes: MistakeLog, reports: ExamReports, notebook: MixUpNotebook, removed: [String: NotebookChoices.Dismissal], day: LocalDay
    }
    struct Noticed {
        var notes: [NoticedNote] = []
        var lessons: [String: StudyMoment] = [:]
    }

    /// She can put it back while it is on screen.
    public struct Removal: Equatable {
        fileprivate enum Undo: Equatable {
            /// `removed` is as it was before.
            case entry(MixUpNotebook.Deleted, noteID: String?, removed: NotebookChoices.Dismissal?)
            case noticed(String, removed: NotebookChoices.Dismissal?, wording: String?)
        }
        /// The session that could still take her yes to it back.
        public var sessionID: String? { if case .entry(let deleted, _, _) = undo { deleted.sessionID } else { nil } }
        public let noteID: String
        fileprivate let undo: Undo
        public static let text = "Removed. It won’t come back from the same answers."
    }

    /// Every note, in the order the page shows them.
    public struct Notes {
        public var open: [NotebookNote] = [], sortedOut: [NotebookNote] = [], older: [NotebookNote] = []
        public var isEmpty: Bool { open.isEmpty && sortedOut.isEmpty && older.isEmpty }
        public var all: [NotebookNote] { open + sortedOut + older }

        public func `in`(_ section: NotebookSection?) -> Notes {
            guard let section else { return self }
            func only(_ notes: [NotebookNote]) -> [NotebookNote] { notes.filter { $0.section == section } }
            return Notes(open: only(open), sortedOut: only(sortedOut), older: only(older))
        }
    }

    // MARK: What the app noticed

    /// Worked out again whenever something it rests on changes. Nothing of it is saved.
    private var found: Noticed {
        guard canNotice else { return Noticed() }
        let basis = NoticedBasis(
            answers: practice.changes, cards: study.changes, lessons: gaps.guided.lessons.count, ideas: gaps.ideas.count, mistakes: gaps.strengths.exams.mistakes.log, reports: gaps.strengths.exams.reports.reports,
            notebook: notebook, removed: choices.removed, day: study.now().localDay)
        if let latest, latest.basis == basis { return latest.found }
        guard let record else { return Noticed() }
        var found = Noticed(notes: record.notes(beside: notebook, removed: choices.removed))
        for topic in record.standings { found.lessons[topic.id] = record.lastLesson(on: topic.id) }
        latest = (basis, found)
        return found
    }

    private var canNotice: Bool { hasLoaded && !isUnreadable && !practice.isUnreadable && study.schedule != nil && !gaps.strengths.exams.mistakes.isUnreadable }

    /// `nil` while something it needs can't be read.
    var record: NoticedRecord? {
        guard canNotice, let strengths = gaps.labels, let syllabus = gaps.strengths.syllabus else { return nil }
        let ends = Dictionary(gaps.guided.lessons.compactMap { lesson in lesson.questions.last.map { ($0.id, lesson.topicID) } }) { first, _ in first }
        var lessons: [String: StudyMoment] = [:]
        for entry in study.history.entries { if case .attempt(let attempt) = entry.observation.body, let topicID = ends[attempt.itemID] { lessons[topicID] = entry.observation.occurred } }
        return NoticedRecord(
            bank: practice.bank, cards: study.schedule, history: study.history, discussed: study.discussed, strengths: strengths, mistakes: gaps.strengths.exams.mistakes.log,
            reports: gaps.strengths.exams.reports.reports, syllabus: syllabus, idea: idea, lessons: lessons, now: study.now())
    }

    /// Mix-ups she hasn't said anything about, as the tutor may be told. Each says "may".
    public var guesses: [NotebookNote] { notes.open.filter { $0.state == .maybe } }

    // MARK: The list

    /// What can be checked with a new question now comes first. After that the kinds take turns, so that none of them fills the list.
    public var notes: Notes {
        let found = found
        func note(_ entry: MixUpNotebook.Entry) -> NotebookNote {
            let state: NotebookNote.State = switch entry.state {
            case .sortedOut: .sortedOut
            case .setAside: .older
            case .open: entry.hasTried || gaps.worked.hasWorked(on: entry) || found.lessons[entry.point.topicID].map({ $0.millisecondsSince1970 > entry.opened.millisecondsSince1970 }) == true ? .working : .noticed
            }
            return NotebookNote(id: entry.id, sentence: entry.sentence, state: state, about: topic(entry), topicID: entry.point.topicID, section: section(entry.point.topicID), source: .entry(entry))
        }
        let noticed = found.notes.map { (note: show($0), kind: $0.kind) }, entries = notebook.entries(.open)
        func kind(_ isIt: (NoticedNote.Kind) -> Bool) -> [NotebookNote] { noticed.filter { isIt($0.kind) && $0.note.state.isOpen }.map(\.note) }
        let due = entries.filter(canTry), turns = [
            kind { if case .topic = $0 { true } else { false } }, kind { if case .maybe = $0 { true } else { false } }, kind { if case .forgotten = $0 { true } else { false } },
            kind { if case .exam = $0 { true } else { false } }, entries.filter { !due.contains($0) }.map(note), kind { if case .area = $0 { true } else { false } },
        ]
        let inTurn = (0..<(turns.map(\.count).max() ?? 0)).flatMap { place in turns.compactMap { $0.indices.contains(place) ? $0[place] : nil } }
        func sorted(_ note: NotebookNote) -> Int64 {
            if case .sortedOut(let at) = note.noticed?.state { return at.millisecondsSince1970 }
            return (note.entry?.sortedOut ?? note.entry?.opened)?.millisecondsSince1970 ?? 0
        }
        return Notes(
            open: due.map(note) + inTurn, sortedOut: (notebook.entries(.sortedOut).map(note) + noticed.map(\.note).filter { $0.state == .sortedOut }).sorted { sorted($0) > sorted($1) },
            older: notebook.entries(.setAside).map(note))
    }

    /// The first open note on a topic.
    public func note(on topicID: String) -> NotebookNote? { notes.open.first { $0.topicID == topicID } }

    /// For the map: what is open, and what she sorted out lately.
    public func onMap(_ notes: Notes, _ section: NotebookSection) -> [NotebookNote] {
        let now = study.now()
        let open = notes.in(section).open
        return open.filter { $0.state != .working } + open.filter { $0.state == .working } + notes.in(section).sortedOut.filter { note in
            if case .sortedOut(let at) = note.noticed?.state { return now.days(since: at) <= Self.daysOnMap }
            return note.entry?.sortedOut.map { now.days(since: $0) <= Self.daysOnMap } ?? false
        }
    }

    private func section(_ topicID: String) -> NotebookSection? {
        gaps.strengths.syllabus.flatMap { syllabus in syllabus.topics.first { $0.id == topicID }.flatMap { topic in syllabus.categories.first { $0.id == topic.categoryID } } }.flatMap { NotebookSection(rawValue: $0.section) }
    }

    private func show(_ note: NoticedNote) -> NotebookNote {
        let state: NotebookNote.State = switch note.state { case .noticed: if case .maybe = note.kind { .maybe } else { .noticed }; case .working: .working; case .sortedOut: .sortedOut }
        let section: NotebookSection?, about: String
        switch note.kind {
        case .area(let area):
            section = gaps.strengths.syllabus?.categories.first { ReportAreas.number($0.id) == area.number }.flatMap { NotebookSection(rawValue: $0.section) }
            about = "Score report"
        case .exam: (section, about) = (.exams, "Practice exams")
        case .maybe, .forgotten, .topic: (section, about) = (note.topicID.flatMap(self.section), note.topicID.map(practice.name) ?? "")
        }
        return NotebookNote(id: note.id, sentence: choices.wordings[note.id] ?? sentence(note), state: state, about: about, topicID: note.topicID, section: section, source: .noticed(note))
    }

    private func idea(named id: String) -> StudyIdea? { gaps.ideas.lazy.flatMap(\.ideas).first { $0.id == id } }

    private func sentence(_ note: NoticedNote) -> String {
        switch note.kind {
        case .maybe(let id): return idea(named: id)?.sentence(isConfirmed: false) ?? "You may be mixing something up here."
        case .forgotten(let cards): return cards.count == 1 ? "You keep forgetting the same card." : "You keep forgetting the same \(cards.count) cards."
        case .topic(let standing):
            if standing.strength == .needsWork { return "This topic needs work." }
            return standing.examMistakes > 0 ? "You missed this on \(standing.exams == 1 ? "a practice exam" : "\(standing.exams) practice exams")." : "You’ve missed this on different days."
        case .area(let area): return "“\(area.name)” was one of your lowest areas."
        case .exam(let reason, _): return reason == .ranOutOfTime ? "You ran out of time on \(TopicCatalog.items(note.count, "question"))." : "You misread \(TopicCatalog.items(note.count, "question"))."
        }
    }

    /// Why it is here, in a sentence or two.
    public func why(_ note: NotebookNote) -> [String] {
        guard let noticed = note.noticed else { return note.entry.map { [Self.origin($0), state($0)] } ?? [] }
        switch noticed.kind {
        case .maybe(let id):
            let days = [noticed.first, noticed.last].compactMap { $0?.localDay.friendly }, when = Set(days).count > 1 ? "between \(days[0]) and \(days[1])" : days.first.map { "on \($0)" } ?? ""
            return ["You missed \(noticed.count) questions or cards on \(idea(named: id).map { "“\($0.name)”" } ?? "the same idea") \(when). This is only a guess, so say if it isn’t you."]
        case .forgotten(let cards):
            if noticed.state != .noticed, note.state == .sortedOut { return ["You recalled \(cards.count == 1 ? "it" : "them") on two days in a row."] }
            return ["You missed \(cards.count == 1 ? "it" : "each of them") on at least \(NoticedRecord.missesForForgotten) days. Recall \(cards.count == 1 ? "it" : "them") on two later days, and this is sorted out."]
        case .topic: return []
        case .area(let area): return ["You got \(area.count.right) of \(area.count.total) right here on \(area.exam.name). A report covers many topics at once, so it can’t say which of them need work."]
        case .exam(let reason, let exam): return ["You logged this as “\(reason.title)” after \(exam.name). It’s about the exam, not about any topic."]
        }
    }

    /// The fronts of the cards she keeps forgetting.
    public func prompts(_ note: NotebookNote) -> [String] {
        guard case .forgotten(let cards) = note.noticed?.kind else { return [] }
        return cards.compactMap { study.schedule?.card($0)?.fact?.prompt }
    }

    // MARK: What she decides

    /// "Yes" to a guess. From now on it is a mix-up she confirmed, and comes back as a new question.
    public func confirm(_ note: NotebookNote) {
        guard case .maybe(let id) = note.noticed?.kind, let idea = idea(named: id), let items = note.noticed?.itemIDs else { return }
        decide { notebook, _ in
            // She sorted this one out before.
            if let old = notebook.entries.first(where: { $0.point.ideaID == id && $0.state != .open }) { notebook.reopen(old.id, at: study.now()); return }
            let itemID = items.last { !notebook.deletedItemIDs.contains($0) && notebook.entry(about: $0) == nil }
            notebook.add(UUID().uuidString, idea.sentence(isConfirmed: true), by: .tutor, on: .init(topicID: idea.topicID, subtopic: idea.name, ideaID: id), itemID: itemID, at: study.now())
        }
    }

    /// "Not me", and Delete. The same answers never bring it back, and it changes no label.
    public func remove(_ note: NotebookNote) {
        switch note.source {
        case .entry(let entry): delete(entry)
        case .noticed:
            let old = Removal(noteID: note.id, undo: .noticed(note.id, removed: choices.removed[note.id], wording: choices.wordings[note.id]))
            let covers = record?.evidence(for: note.id)
            if decide({ $1.remove(note.id, covers: covers) }) { removal = old }
        }
    }

    /// A guess about the same idea goes with it.
    public func delete(_ entry: MixUpNotebook.Entry) {
        let noteID = (entry.point.ideaID ?? entry.itemID.flatMap(idea)).map(NoticedNote.ideaNote)
        let removed = noteID.flatMap { choices.removed[$0] }, covers = noteID.flatMap { record?.evidence(for: $0) }
        var deleted: MixUpNotebook.Deleted?
        let isDone = decide {
            deleted = $0.delete(entry.id)
            if let noteID { $1.remove(noteID, covers: covers, itemID: entry.itemID) }
        }
        if isDone, let deleted { removal = Removal(noteID: entry.id, undo: .entry(deleted, noteID: noteID, removed: removed)) }
    }

    public func undoRemoval() {
        guard let removal else { return }
        let isDone = switch removal.undo {
        case .noticed(let id, let removed, let wording): decide { $1.putBack(id, removed: removed, wording: wording) }
        case .entry(let deleted, let noteID, let removed):
            decide {
                $0.putBack(deleted)
                if let noteID { $1.putBack(noteID, removed: removed, wording: $1.wordings[noteID]) }
            }
        }
        if isDone { self.removal = nil }
    }

    /// Her own words for it. A guess she words herself is her own note from then on.
    public func draft(changing note: NotebookNote) -> NoteDraft {
        switch note.source {
        case .entry(let entry): return draft(changing: entry)
        case .noticed(let noticed):
            guard case .maybe(let id) = noticed.kind, let idea = idea(named: id) else { return NoteDraft(noticedID: note.id, sentence: note.sentence) }
            return NoteDraft(sentence: idea.sentence(isConfirmed: true), point: .init(topicID: idea.topicID, subtopic: idea.name, ideaID: id))
        }
    }

    // MARK: Today

    /// What the app suggests today when no note of hers comes back.
    public struct Suggestion {
        /// `nil` once nothing of the note is left, because she put its last cards away.
        public let note: NotebookNote?
        public let isDone: Bool
        /// The ones to recall. Empty for a guess.
        public let cards: [String]
    }

    /// A guess to say yes or no to, or else cards she keeps forgetting. Not the same one two days in a row if there is another.
    public func chooseSuggestion() {
        let now = study.now()
        // One of hers that she put off or deleted was today's.
        guard !choices.isChosen(at: now), !notebook.hasOffered(at: now) else { return }
        let open = notes.open, candidates = open.filter { $0.state == .maybe } + open.filter { if case .forgotten = $0.noticed?.kind { !cardsToday($0).isEmpty } else { false } }
        let note = candidates.first { $0.id != choices.lastSuggested } ?? candidates.first
        decide(isHers: false) { $1.choose(note?.id, cards: note.map(cardsToday) ?? [], at: now) }
    }

    private func cardsToday(_ note: NotebookNote) -> [String] {
        guard case .forgotten(let cards) = note.noticed?.kind else { return [] }
        return Array(cards.filter { study.schedule?.card($0) != nil }.prefix(Self.mostCardsToday))
    }

    public var suggestion: Suggestion? {
        let now = study.now()
        guard let id = choices.today(at: now) else { return nil }
        // Those of this morning: once she recalls one, it may not be among the forgotten ones any more.
        let chosen = choices.cards(at: now), note = notes.all.first { $0.id == id }
        if let schedule = study.schedule, note != nil || !chosen.isEmpty && choices.removed[id] == nil {
            // Recall passes over the ones she put away, so nothing waits for them.
            let cards = chosen.filter { schedule.card($0) != nil && !schedule.has(.known, $0) && !schedule.has(.flagged, $0) }
            let answered = Set(schedule.answers.filter { now.days(since: $0.moment) == 0 }.map(\.cardID))
            return Suggestion(note: note, isDone: !chosen.isEmpty && answered.isSuperset(of: cards), cards: cards)
        }
        // She said yes, so it is a note of hers now. After "Not me" there is nothing to show.
        return notes.open.first { note in note.entry?.point.ideaID.map(NoticedNote.ideaNote) == id }.map { Suggestion(note: $0, isDone: true, cards: []) }
    }

    public func noSuggestionToday() { decide { $0.notToday(at: study.now()); $1.choose(nil, at: study.now()) } }
}
