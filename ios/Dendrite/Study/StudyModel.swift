import DendriteCore
import DendriteStoreSQLite
import Foundation
import Observation

/// Tone only. It never changes scoring, history or difficulty.
enum TeachingStyle: String, CaseIterable, Identifiable, Codable {
    case studyPartner, coach, curious
    var id: Self { self }
    var title: String {
        switch self {
        case .studyPartner: "Study partner"
        case .coach: "Coach"
        case .curious: "Curious tutor"
        }
    }
    var modifier: String {
        switch self {
        case .studyPartner: "Think alongside the learner. Invite a prediction and acknowledge specific reasoning."
        case .coach: "Lead with one achievable target. Give concise feedback and a next repetition."
        case .curious: "Ask one probing question at a time. Follow the learner's explanation before introducing a new idea."
        }
    }
}

struct Preferences: Codable, Equatable {
    static let maximumNameLength = 16
    var tutorName = "Sage"
    var style = TeachingStyle.studyPartner
    /// `yyyy-MM-dd`
    var examDay = "2027-03-19"
    /// `nil` until the student says the day is right or picks another. Missing from settings saved before 0.2.0.
    var isExamDayConfirmed: Bool?

    var examDate: Date {
        guard LocalDay(examDay) != nil else { return .now }
        let parts = examDay.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }

    /// Shown and sent as plain text, so newlines are dropped and the length is capped.
    mutating func rename(_ text: String) {
        let clean = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        tutorName = clean.isEmpty ? "Sage" : String(clean.prefix(Self.maximumNameLength))
    }
}

/// The student's saved history and everything derived from it. All screens read the same observations.
@MainActor @Observable
final class StudyModel {
    static let lessonTopic = "gene_regulation"
    private static let renamedLessonTopic = "topics.lessonTopicRenamed"
    static let startingCurriculum = Curriculum(
        topics: [
            Topic(id: "transcription", aliases: ["Transcription"]),
            Topic(id: "translation", aliases: ["Translation"]),
            Topic(id: lessonTopic, aliases: ["Gene regulation", "Gene expression"]),
            Topic(id: AminoAcidDeck.topicID, aliases: ["Amino acids"]),
            Topic(id: "protein_structure", aliases: ["Protein structure"]),
        ],
        edges: [
            TopicEdge(from: lessonTopic, predicate: "can_control", to: "transcription"),
            TopicEdge(from: lessonTopic, predicate: "can_control", to: "translation"),
            TopicEdge(from: "translation", predicate: "uses", to: AminoAcidDeck.topicID),
            TopicEdge(from: AminoAcidDeck.topicID, predicate: "influence", to: "protein_structure"),
        ])

    let deck: AminoAcidDeck
    /// `nil` if the shipped questions could not be read. The saved bank is then left as it is.
    let starter: StarterBank?
    /// `nil` if no fact card file could be read. The saved answers are then left as they are.
    let factCards: CardLibrary?
    let store: any StudyStore
    /// The switch and limits of question top-ups. Not study data: erasing only turns it off, and restoring leaves it alone.
    let topUps: TopUpLedger
    private(set) var curriculum = Curriculum()
    private(set) var history = StudyHistory([])
    /// Typed cards only.
    private(set) var queue = ReviewQueue(history: StudyHistory([]))
    /// Drawings, scheduled from the student's own ratings. Kept apart so neither kind counts towards the other's retries.
    private(set) var drawingQueue = ReviewQueue(reviews: [])
    private(set) var preferences = Preferences()
    /// Set when a write failed. Nothing was saved in that case.
    var saveFailed = false
    /// Set after a restore, to tell the student.
    var wasRestored = false
    /// Changes when all data is erased or replaced, so screens drop what they hold. Work that can finish later
    /// must compare it before saving.
    private(set) var generation = 0
    @ObservationIgnored let now: () -> StudyMoment
    /// Runs after an answer or a mark is saved, so a goal it finishes is saved as finished.
    @ObservationIgnored var onAnswer: () -> Void = {}

    init(store: any StudyStore, deck: AminoAcidDeck, starter: StarterBank? = nil, factCards: CardLibrary? = nil, topUps: TopUpLedger = TopUpLedger(), now: @escaping () -> StudyMoment = { StudyMoment(.now, in: .current) }) throws {
        self.store = store
        self.deck = deck
        self.starter = starter
        self.factCards = factCards
        self.topUps = topUps
        self.now = now
        try prepare()
    }

    static func bundledDeck() throws -> AminoAcidDeck {
        func data(_ name: String) throws -> Data {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            return try Data(contentsOf: url)
        }
        return try AminoAcidDeck(deck: data("amino_acids"), structures: data("amino_acid_structures"))
    }

    /// The student's database, encrypted by iPadOS whenever the iPad has not been unlocked since starting.
    static func standard() throws -> StudyModel {
        let folder = URL.applicationSupportDirectory.appending(path: "Study")
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try? FileManager.default.removeItem(at: BackupModel.workFolder)
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        let starter = StarterBank.standard()
        return try StudyModel(store: SQLiteStudyStore(path: path), deck: bundledDeck(), starter: starter, factCards: .bundled(starter?.syllabus), topUps: .standard())
    }

    /// Adds topics, cards and questions this version needs and keeps every edit already made.
    private func prepare() throws {
        try Self.addMissing(to: store, deck, starter)
        preferences = Self.load("preferences", from: store) ?? Preferences()
        try refresh()
    }

    private static func addMissing(to store: any StudyStore, _ deck: AminoAcidDeck, _ starter: StarterBank?) throws {
        var saved = try store.snapshot().curriculum
        let isNew = saved.topics.isEmpty
        let known = Set(saved.topics.map(\.id))
        saved.topics += startingCurriculum.topics.filter { !known.contains($0.id) }
        if isNew { saved.edges = startingCurriculum.edges }
        // Earlier versions called this topic "Gene expression", which read wrongly in "can control transcription".
        // Done once, so the student can still choose that name.
        let isRenamed = try store.setting(renamedLessonTopic) != nil
        let renamed = isRenamed ? nil : saved.topics.firstIndex { $0.id == lessonTopic && $0.aliases == ["Gene expression", "Gene regulation"] }
        if let renamed { saved.topics[renamed].aliases.reverse() }
        if saved.topics.count != known.count || renamed != nil { try store.saveCurriculum(saved) }
        if !isRenamed { try store.saveSetting(renamedLessonTopic, Data("true".utf8)) }
        try store.saveCards(deck.cards)
        // Study history, chats and backups must open even if the question bank cannot be updated. The next launch tries again.
        if let starter { try? store.saveStarterQuestions(starter.questions) }
    }

    private func refresh() throws { show(try store.snapshot()) }

    private func show(_ snapshot: StudySnapshot) {
        curriculum = snapshot.curriculum
        history = StudyHistory(snapshot.observations)
        queue = ReviewQueue(history: history)
        drawingQueue = ReviewQueue(reviews: history.selfRatings.map(\.review))
    }

    /// Runs one write. On failure nothing is saved and the student is told.
    @discardableResult
    private func write(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            try refresh()
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    // MARK: Settings and drafts

    func load<T: Decodable>(_ key: String) -> T? { Self.load(key, from: store) }

    private static func load<T: Decodable>(_ key: String, from store: any StudyStore) -> T? {
        (try? store.setting(key)).flatMap { $0 }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func save(_ key: String, _ value: (some Encodable)?) {
        do { try store.saveSetting(key, value.map { try JSONEncoder().encode($0) }) } catch { saveFailed = true }
    }

    func update(_ change: (inout Preferences) -> Void) {
        change(&preferences)
        save("preferences", preferences)
    }

    var asksForExamDay: Bool { preferences.isExamDayConfirmed != true }
    /// The student's own choice, so it is not asked for again.
    func setExamDay(_ day: LocalDay) { update { ($0.examDay, $0.isExamDayConfirmed) = (day.description, true) } }

    var daysToExam: Int? { LocalDay(preferences.examDay).map { $0.days(since: now().localDay) } }

    // MARK: Lessons

    func title(of topicID: String) -> String {
        curriculum.topics.first { $0.id == topicID }?.aliases.first ?? topicID
    }

    /// Logged lessons, newest first.
    var lessons: [StudyObservation] { history.entries.map(\.observation).filter { $0.body == .exposure }.reversed() }

    /// Topics to offer when logging. A title that is not listed becomes a new topic.
    var suggestedTopics: [Topic] {
        let logged = Set(lessons.map(\.topicID))
        return curriculum.topics.filter { !logged.contains($0.id) }
    }

    /// Uses the topic that has this title and passes `fits`, or else adds one.
    @discardableResult
    func logLesson(_ title: String, on date: Date? = nil, where fits: (Topic) -> Bool = { _ in true }) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let recorded = now()
        let zone = TimeZone(identifier: recorded.timeZoneID) ?? .current
        let occurred = date.map { StudyMoment(min($0, recorded.instant), in: zone) } ?? recorded
        var updated = curriculum
        let topicID: String
        if let match = topic(named: title, where: fits) {
            topicID = match.id
        } else {
            topicID = "user." + UUID().uuidString.lowercased()
            updated.topics.append(Topic(id: topicID, aliases: [title]))
        }
        // Logging the same lesson twice in a day is a repeated tap, not more study.
        guard !lessons.contains(where: { $0.topicID == topicID && $0.occurred.localDay == occurred.localDay }) else { return true }
        return write {
            if updated != curriculum { try store.saveCurriculum(updated) }
            try store.append([StudyObservation(
                id: UUID().uuidString, topicID: topicID, source: .studentLog, occurred: occurred, recorded: recorded, body: .exposure)])
        }
    }

    /// Permanently deletes a logged lesson, and its title if the student made it up. Answers on the same topic are kept.
    func removeLesson(_ observation: StudyObservation) {
        write {
            try store.deleteObservation(id: observation.id)
            let id = observation.topicID
            guard id.hasPrefix("user."), try !store.snapshot().observations.contains(where: { $0.topicID == id }) else { return }
            var updated = curriculum
            updated.topics.removeAll { $0.id == id }
            updated.edges.removeAll { $0.from == id || $0.to == id }
            try store.saveCurriculum(updated)
        }
    }

    /// Replaces the topic map after a correction. `TopicMap` checks it first.
    func saveTopics(_ corrected: Curriculum) -> Bool { write { try store.saveCurriculum(corrected) } }

    // MARK: Practice

    @discardableResult
    func record(_ attempt: DendriteCore.Attempt, topicID: String, source: ObservationSource = .practice) -> Bool {
        let isSaved = write {
            try store.append([StudyObservation(
                id: UUID().uuidString, topicID: topicID, source: source, occurred: now(), body: .attempt(attempt))])
        }
        if isSaved { onAnswer() }
        return isSaved
    }

    @discardableResult
    func recordDrawing(_ aminoAcid: AminoAcidDeck.AminoAcid, grade: SelfGrade) -> Bool {
        write {
            try store.append([StudyObservation(
                id: UUID().uuidString, topicID: AminoAcidDeck.topicID, source: .practice, occurred: now(),
                body: .drawingSelfGrade(itemID: aminoAcid.drawingItemID, grade: grade))])
        }
    }

    struct Milestone: Equatable {
        /// Cards whose latest answer was right, without help.
        var known = 0
        var total = 0
        /// Known cards last answered on a later day than the time before.
        var retained = 0
        var fraction: Double { total == 0 ? 0 : Double(known) / Double(total) }
    }

    func milestone(_ exercise: AminoAcidDeck.Exercise) -> Milestone {
        let ids = Set((deck.questions[exercise] ?? []).map(\.id))
        var latest: [String: (known: Bool, retained: Bool)] = [:]
        for entry in history.entries {
            guard case .attempt(let attempt) = entry.observation.body, let card = attempt.cardID, ids.contains(card) else { continue }
            let known = attempt.response.isIndependentSuccess
            // An early repeat on the same day does not undo a delayed success.
            let retained = known && (entry.evidence == .delayedIndependentAnswer || (entry.evidence == .sameDayRepeat && latest[card]?.retained == true))
            latest[card] = (known, retained)
        }
        return Milestone(known: latest.values.count { $0.known }, total: ids.count, retained: latest.values.count { $0.retained })
    }

    /// The latest self-rating of each drawing. Kept apart from scored answers.
    var drawingGrades: [String: SelfGrade] {
        Dictionary(history.selfRatings.map { ($0.itemID, $0.grade) }) { _, latest in latest }
    }

    /// Where the drawings stand by the student's own latest ratings, in deck order. `nil` holds those never drawn.
    var drawingStanding: [SelfGrade?: [AminoAcidDeck.AminoAcid]] {
        let grades = drawingGrades
        return Dictionary(grouping: deck.aminoAcids) { grades[$0.drawingItemID] }
    }

    /// Typed cards that can be practiced now: due, waiting for a retry, or new. `DrawingModel` counts drawings.
    func readyCount(_ exercise: AminoAcidDeck.Exercise) -> Int {
        queue.offeredCardIDs(at: now(), from: (deck.questions[exercise] ?? []).map(\.id)).count
    }

    // MARK: Erasing and restoring

    func eraseEverything() {
        // Off first, so new questions never start arriving again after an erase.
        let before = topUps.record
        guard topUps.save({ $0.turnOff() }) else { saveFailed = true; return }
        do { try store.deleteAll() } catch {
            topUps.save { $0 = before }
            saveFailed = true
            return
        }
        // The data is gone now, so this counts as erased even if setting up again fails. The next launch does that too.
        preferences = Preferences()
        show(StudySnapshot(curriculum: Self.startingCurriculum))
        try? prepare()
        generation += 1
    }

    /// Replaces everything with a checked backup. Every step that can fail comes before the swap or is the swap itself.
    /// It runs on the main actor without pausing, so any other save lands before it and is replaced, or after it and
    /// sees the new generation.
    func restore(_ backup: StudyBackup) throws {
        guard let store = store as? SQLiteStudyStore else { throw BackupError.unavailable }
        try Self.addMissing(to: backup.store, deck, starter)
        let snapshot = try backup.store.snapshot()
        let restored: Preferences? = Self.load("preferences", from: backup.store)
        try store.replaceEverything(with: backup)
        generation += 1
        // Questions still waiting were meant for the data that was just replaced.
        topUps.note { $0.held = nil }
        preferences = restored ?? Preferences()
        // The file may have been edited, so the name follows the same rules as typing it.
        preferences.rename(preferences.tutorName)
        show(snapshot)
        (saveFailed, wasRestored) = (false, true)
    }
}
