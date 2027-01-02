import DendriteCore
import DendriteStoreSQLite
import Foundation
import Observation

/// Tone only. It never changes scoring, history or difficulty.
public enum TeachingStyle: String, CaseIterable, Identifiable, Codable {
    case studyPartner, coach, curious
    public var id: Self { self }
    public var title: String {
        switch self {
        case .studyPartner: "Study partner"
        case .coach: "Coach"
        case .curious: "Curious tutor"
        }
    }
    public var modifier: String {
        switch self {
        case .studyPartner: "Think alongside the learner. Invite a prediction and acknowledge specific reasoning."
        case .coach: "Lead with one achievable target. Give concise feedback and a next repetition."
        case .curious: "Ask one probing question at a time. Follow the learner's explanation before introducing a new idea."
        }
    }
}

public struct Preferences: Codable, Equatable {
    public static let maximumNameLength = 16
    public var tutorName = "Sage"
    /// The made-up student's. `nil` until she changes it, and in settings saved before they had one. Never sent.
    public var chosenStudentName: String?
    public var style = TeachingStyle.studyPartner
    /// `yyyy-MM-dd`
    public var examDay = "2027-03-19"
    /// `nil` until the student says the day is right or picks another. Missing from settings saved before 0.2.0.
    public var isExamDayConfirmed: Bool?

    public var examDate: Date {
        guard LocalDay(examDay) != nil else { return .now }
        let parts = examDay.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }

    /// Shown and sent as plain text, so newlines are dropped and the length is capped.
    public mutating func rename(_ text: String) {
        let clean = Self.cleanName(text)
        tutorName = clean.isEmpty ? "Sage" : clean
    }

    static func cleanName(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(maximumNameLength))
    }
}

/// The student's saved history and everything derived from it. All screens read the same observations.
@MainActor @Observable
public final class StudyModel {
    public nonisolated static let lessonTopic = "gene_regulation"
    private static let renamedLessonTopic = "topics.lessonTopicRenamed"
    public static let startingCurriculum = Curriculum(
        topics: [
            Topic(id: "transcription", aliases: ["Transcription"]),
            Topic(id: "translation", aliases: ["Translation"]),
            Topic(id: lessonTopic, aliases: ["Gene regulation", "Gene expression"]),
            Topic(id: AminoAcidDeck.topicID, aliases: ["Amino acids"]),
            Topic(id: "protein_structure", aliases: ["Protein structure"]),
            Topic(id: FunctionalGroupDeck.topicID, aliases: ["Functional groups"]),
        ],
        edges: [
            TopicEdge(from: lessonTopic, predicate: "can_control", to: "transcription"),
            TopicEdge(from: lessonTopic, predicate: "can_control", to: "translation"),
            TopicEdge(from: "translation", predicate: "uses", to: AminoAcidDeck.topicID),
            TopicEdge(from: AminoAcidDeck.topicID, predicate: "influence", to: "protein_structure"),
        ])

    public let deck: AminoAcidDeck
    /// `nil` if the shipped questions could not be read. The saved bank is then left as it is.
    public let starter: StarterBank?
    /// Everything there is to recall. Fact cards are missing if no file could be read, and their saved answers are then left as they are.
    public let cards: RecallCards
    public var factCards: CardLibrary? { cards.library }
    public var groups: FunctionalGroupDeck? { cards.groups }
    public let store: any StudyStore
    /// The switch and limits of question top-ups. Not study data: erasing only turns it off, and restoring leaves it alone.
    public let topUps: TopUpLedger
    public private(set) var curriculum = Curriculum()
    public private(set) var history = StudyHistory([])
    /// Every card's reviews, the one source for what is due. `nil` while the answers to fact cards cannot be read.
    public private(set) var schedule: CardSchedule? { didSet { changes += 1 } }
    /// Counts every change to `schedule`.
    public private(set) var changes = 0
    public private(set) var preferences = Preferences()
    /// What she went over with the answers in view, and when. `PracticeModel.goOver` adds to it.
    public private(set) var discussed = Discussions()
    /// The latest miss on each equation and pathway card.
    public private(set) var missedDrills: [String: MissedDrill] = [:]
    /// Set when a write failed. Nothing was saved in that case.
    public var saveFailed = false
    /// Changes when all data is erased or replaced, so screens drop what they hold. Work that can finish later
    /// must compare it before saving.
    public private(set) var generation = 0
    /// There was nothing saved when it opened, not even by an earlier version that she only looked at.
    @ObservationIgnored public private(set) var isFirstLaunch = false
    @ObservationIgnored public let now: () -> StudyMoment
    /// What is on each open pad right now, by its key. Saved ink can be older if saving failed.
    @ObservationIgnored public var openInk: [String: @MainActor () -> Data?] = [:]
    /// Runs after an answer or a mark is saved, so a goal it finishes is saved as finished.
    @ObservationIgnored public var onAnswer: () -> Void = {}

    public init(store: any StudyStore, deck: AminoAcidDeck, groups: FunctionalGroupDeck? = nil, starter: StarterBank? = nil, factCards: CardLibrary? = nil, equations: EquationDeck? = nil, pathways: PathwayDeck? = nil, topUps: TopUpLedger = TopUpLedger(), now: @escaping () -> StudyMoment = { StudyMoment(.now, in: .current) }) throws {
        self.store = store
        self.deck = deck
        self.starter = starter
        cards = RecallCards(library: factCards, aminoAcids: deck, groups: groups, equations: equations, pathways: pathways)
        self.topUps = topUps
        self.now = now
        try prepare()
    }

    private static func bundled(_ name: String) throws -> Data {
        try CurriculumResources.data(named: name)
    }

    public static func bundledDeck() throws -> AminoAcidDeck {
        try AminoAcidDeck(deck: bundled("amino_acids"), structures: bundled("amino_acid_structures"))
    }

    public static func bundledGroups() throws -> FunctionalGroupDeck {
        try FunctionalGroupDeck(deck: bundled("functional_groups"), structures: bundled("functional_group_structures"))
    }

    public static func bundledEquations(_ syllabus: Syllabus?) throws -> EquationDeck { try EquationDeck(bundled("equations"), topics: broadTopics(syllabus)) }
    public static func bundledPathways(_ syllabus: Syllabus?) throws -> PathwayDeck { try PathwayDeck(bundled("pathways"), topics: broadTopics(syllabus)) }

    /// The topics that Recall lists. A card on any other could not be found.
    private static func broadTopics(_ syllabus: Syllabus?) -> Set<String> {
        Set((syllabus ?? CardLibrary.bundledSyllabus())?.topics.filter { $0.parentID == nil }.map(\.id) ?? [])
    }

    /// The student's database, encrypted by iPadOS whenever the iPad has not been unlocked since starting.
    public static func standard() throws -> StudyModel {
        let folder = URL.applicationSupportDirectory.appending(path: "Study")
        #if os(macOS)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #else
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        #endif
        for folder in [BackupModel.workFolder, ProgressShare.workFolder] { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        let starter = StarterBank.standard(), factCards = CardLibrary.bundled(starter?.syllabus), syllabus = starter?.syllabus ?? factCards?.syllabus
        // Without one of these files the rest still works, and the answers to its cards stay as they are.
        return try StudyModel(
            store: SQLiteStudyStore(path: path), deck: bundledDeck(), groups: try? bundledGroups(), starter: starter, factCards: factCards,
            equations: try? bundledEquations(syllabus), pathways: try? bundledPathways(syllabus), topUps: .standard())
    }

    /// Adds topics, cards and questions this version needs and keeps every edit already made.
    private func prepare() throws {
        isFirstLaunch = try Self.addMissing(to: store, cards, starter)
        preferences = Self.load("preferences", from: store) ?? Preferences()
        discussed = Self.load(Self.discussedKey, from: store) ?? Discussions()
        missedDrills = Self.load(MissedDrill.key, from: store) ?? [:]
        try refresh()
    }

    /// True if there were no topics, which every version saves when it first opens.
    @discardableResult
    private static func addMissing(to store: any StudyStore, _ cards: RecallCards, _ starter: StarterBank?) throws -> Bool {
        var saved = try store.snapshot().curriculum
        let isNew = saved.topics.isEmpty
        let known = Set(saved.topics.map(\.id))
        for topic in startingCurriculum.topics where !known.contains(topic.id) {
            saved.topics.append(Topic(id: topic.id, aliases: topic.aliases.map { unusedName($0, in: saved.topics) }))
        }
        if isNew { saved.edges = startingCurriculum.edges }
        // Earlier versions called this topic "Gene expression", which read wrongly in "can control transcription".
        // Done once, so the student can still choose that name.
        let isRenamed = try store.setting(renamedLessonTopic) != nil
        let renamed = isRenamed ? nil : saved.topics.firstIndex { $0.id == lessonTopic && $0.aliases == ["Gene expression", "Gene regulation"] }
        if let renamed { saved.topics[renamed].aliases.reverse() }
        if saved.topics.count != known.count || renamed != nil { try store.saveCurriculum(saved) }
        if !isRenamed { try store.saveSetting(renamedLessonTopic, Data("true".utf8)) }
        try store.saveCards((cards.aminoAcids?.cards ?? []) + (cards.groups?.cards ?? []))
        // Study history, chats and backups must open even if the question bank cannot be updated. The next launch tries again.
        if let starter { try? store.saveStarterQuestions(starter.allQuestions) }
        return isNew
    }

    private func refresh() throws { show(try store.snapshot()) }

    private func show(_ snapshot: StudySnapshot) {
        curriculum = snapshot.curriculum
        history = StudyHistory(snapshot.observations)
        reschedule((try? store.facts()))
    }

    private func reschedule(_ record: FactRecord?) { schedule = record.map { CardSchedule(cards: cards, record: $0, history: history, discussed: discussed) } }

    /// Tries again after the answers to fact cards could not be read.
    public func readFactsAgain() { if schedule == nil, let record = try? store.facts() { reschedule(record) } }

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

    public func load<T: Decodable>(_ key: String) -> T? { Self.load(key, from: store) }

    private static func load<T: Decodable>(_ key: String, from store: any StudyStore) -> T? {
        (try? store.setting(key)).flatMap { $0 }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// False if it could not be saved. The student is told.
    @discardableResult
    public func save(_ key: String, _ value: (some Encodable)?) -> Bool {
        do { try store.saveSetting(key, value.map { try JSONEncoder().encode($0) }) } catch { saveFailed = true; return false }
        return true
    }

    public func update(_ change: (inout Preferences) -> Void) {
        change(&preferences)
        save("preferences", preferences)
    }

    private static let discussedKey = "gaps.discussed"

    /// False if it could not be saved, and then nothing changed.
    public func discuss(_ itemIDs: [String]) -> Bool {
        var updated = discussed
        updated.add(itemIDs, at: now())
        do { try store.saveSetting(Self.discussedKey, JSONEncoder().encode(updated)) } catch { saveFailed = true; return false }
        discussed = updated
        if let record = schedule?.record, itemIDs.contains(where: { cards.card($0) != nil }) { reschedule(record) }
        return true
    }

    /// So that working on a gap can show exactly this drill again. If it can't be saved, a problem or an order is left out there.
    public func noteMissedDrill(_ card: RecallCard, reviewID: String, number: Int?) {
        guard card.isDrill, let number, let text = DrillText(card, number: number, in: cards) else { return }
        missedDrills[card.id] = MissedDrill(reviewID: reviewID, number: number, fingerprint: text.fingerprint)
        save(MissedDrill.key, missedDrills)
    }

    public var asksForExamDay: Bool { preferences.isExamDayConfirmed != true }
    /// The student's own choice, so it is not asked for again.
    public func setExamDay(_ day: LocalDay) { update { ($0.examDay, $0.isExamDayConfirmed) = (day.description, true) } }

    public var daysToExam: Int? { LocalDay(preferences.examDay).map { $0.days(since: now().localDay) } }

    // MARK: Lessons

    public func title(of topicID: String) -> String {
        curriculum.topics.first { $0.id == topicID }?.aliases.first ?? topicID
    }

    /// Logged lessons, newest first.
    public var lessons: [StudyObservation] { history.entries.map(\.observation).filter { $0.body == .exposure }.reversed() }

    /// Topics to offer when logging. A title that is not listed becomes a new topic.
    public var suggestedTopics: [Topic] {
        let logged = Set(lessons.map(\.topicID))
        return curriculum.topics.filter { !logged.contains($0.id) }
    }

    /// Uses the topic that has this title and passes `fits`, or else adds one.
    @discardableResult
    public func logLesson(_ title: String, on date: Date? = nil, where fits: (Topic) -> Bool = { _ in true }) -> Bool {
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
    public func removeLesson(_ observation: StudyObservation) {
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
    public func saveTopics(_ corrected: Curriculum) -> Bool { write { try store.saveCurriculum(corrected) } }

    // MARK: Practice

    /// Saves `setting` with the answer, or neither.
    @discardableResult
    public func record(_ attempt: DendriteCore.Attempt, topicID: String, source: ObservationSource = .practice, with setting: SettingChange? = nil) -> Bool {
        let isSaved = write {
            try addTopic(topicID)
            try store.append([StudyObservation(
                id: UUID().uuidString, topicID: topicID, source: source, occurred: now(), body: .attempt(attempt))], with: setting)
        }
        if isSaved { onAnswer() }
        return isSaved
    }

    /// The store takes answers only on topics it has, and starts with a few of the syllabus's. A lesson can be on any of them.
    private func addTopic(_ id: String) throws {
        guard !curriculum.topics.contains(where: { $0.id == id }), let topic = factCards?.syllabus.topics.first(where: { $0.id == id }) else { return }
        var updated = curriculum
        updated.topics.append(Topic(id: id, aliases: [Self.unusedName(topic.name, in: updated.topics)]))
        try store.saveCurriculum(updated)
    }

    /// She may have logged a topic of her own under this name. Her topic keeps it.
    private static func unusedName(_ name: String, in topics: [Topic]) -> String {
        var (unused, count) = (name, 1)
        while topic(named: unused, in: topics) != nil {
            unused = count == 1 ? "\(name) (lesson)" : "\(name) (lesson \(count))"
            count += 1
        }
        return unused
    }

    @discardableResult
    public func recordDrawing(_ itemID: String, topicID: String, grade: SelfGrade) -> Bool {
        let isSaved = write {
            try store.append([StudyObservation(
                id: UUID().uuidString, topicID: topicID, source: .practice, occurred: now(), body: .drawingSelfGrade(itemID: itemID, grade: grade))])
        }
        if isSaved { onAnswer() }
        return isSaved
    }

    /// Changes fact card answers and marks. What is shown changes only after the store has it.
    public func writeFacts(_ change: () throws -> Void, then update: (inout FactRecord) -> Void) -> Bool {
        guard var record = schedule?.record else { return false }
        do { try change() } catch {
            saveFailed = true
            return false
        }
        update(&record)
        reschedule(record)
        onAnswer()
        return true
    }

    public func setMark(_ mark: FactMark, _ cardID: String, _ isOn: Bool) -> Bool {
        let moment = isOn ? now() : nil
        return writeFacts({ try store.setMark(mark, cardID, moment) }, then: { $0.set(mark, cardID, moment) })
    }

    /// Right without help, but just after she went over it with the answer in view, so it earns nothing.
    public func isAfterSeeing(_ attempt: DendriteCore.Attempt, at moment: StudyMoment) -> Bool {
        attempt.isAfterSeeing(discussed, at: moment)
    }

    public struct Milestone: Equatable {
        /// Cards whose latest answer was right, without help. One given just after she went over the card is passed over.
        public var known = 0
        public var total = 0
        /// Known cards last answered on a later day than the time before.
        public var retained = 0
        public var fraction: Double { total == 0 ? 0 : Double(known) / Double(total) }
    }

    public func milestone(_ exercise: AminoAcidDeck.Exercise) -> Milestone {
        let ids = Set((deck.questions[exercise] ?? []).map(\.id))
        var latest: [String: (known: Bool, retained: Bool)] = [:]
        for entry in history.entries {
            guard case .attempt(let attempt) = entry.observation.body, let card = attempt.cardID, ids.contains(card), !isAfterSeeing(attempt, at: entry.observation.occurred) else { continue }
            let known = attempt.response.isIndependentSuccess
            // An early repeat on the same day does not undo a delayed success.
            let retained = known && (entry.evidence == .delayedIndependentAnswer || (entry.evidence == .sameDayRepeat && latest[card]?.retained == true))
            latest[card] = (known, retained)
        }
        return Milestone(known: latest.values.count { $0.known }, total: ids.count, retained: latest.values.count { $0.retained })
    }

    /// The latest self-rating of each drawing. Kept apart from scored answers.
    public var drawingGrades: [String: SelfGrade] {
        Dictionary(history.selfRatings.map { ($0.itemID, $0.grade) }) { _, latest in latest }
    }

    public struct Drawing: Identifiable { public let id, name, topicID: String }

    /// Every side chain and functional group there is to draw.
    public var drawings: [Drawing] {
        deck.aminoAcids.map { Drawing(id: $0.drawingItemID, name: $0.name, topicID: AminoAcidDeck.topicID) }
            + (groups?.groups ?? []).map { Drawing(id: $0.drawingItemID, name: $0.name, topicID: FunctionalGroupDeck.topicID) }
    }

    /// Where the drawings stand by the student's own latest ratings. `nil` holds those never drawn.
    public var drawingStanding: [SelfGrade?: [Drawing]] {
        let grades = drawingGrades
        return Dictionary(grouping: drawings) { grades[$0.id] }
    }

    // MARK: Erasing and restoring

    public func eraseEverything() {
        // Off first, so new questions never start arriving again after an erase.
        let before = topUps.record
        guard topUps.save({ $0.turnOff() }) else { saveFailed = true; return }
        let tour: TourProgress? = load(TourModel.key), news: WhatsNewRecord? = load(WhatsNewModel.key)
        do { try store.deleteAll() } catch {
            topUps.save { $0 = before }
            saveFailed = true
            return
        }
        // The data is gone now, so this counts as erased even if setting up again fails. The next launch does that too.
        preferences = Preferences()
        (discussed, missedDrills) = (Discussions(), [:])
        show(StudySnapshot(curriculum: Self.startingCurriculum))
        try? prepare()
        // She has seen the tour, and can open it from Profile.
        if tour?.isFinished == true { save(TourModel.key, tour) }
        if let news { save(WhatsNewModel.key, news) }
        generation += 1
    }

    /// Replaces everything with a checked backup. Every step that can fail comes before the swap or is the swap itself.
    /// It runs on the main actor without pausing, so any other save lands before it and is replaced, or after it and
    /// sees the new generation.
    public func restore(_ backup: StudyBackup) throws {
        guard let store = store as? SQLiteStudyStore else { throw BackupError.unavailable }
        try Self.addMissing(to: backup.store, cards, starter)
        // Shows the tour again, whatever the backup or this iPad says about it. It also tells the student that the restore worked.
        try backup.store.saveSetting(TourModel.key, JSONEncoder().encode(TourProgress(followsRestore: true)))
        // What she has seen on this iPad stays seen. What it was installed with may still be new to her. She isn't, though.
        let here: WhatsNewRecord? = load(WhatsNewModel.key), there: WhatsNewRecord? = Self.load(WhatsNewModel.key, from: backup.store)
        if here?.seen.isEmpty == false || there?.isNew != nil {
            var news = there ?? WhatsNewRecord()
            news.seen.formUnion(here?.seen ?? [])
            if let passed = here?.passedBy { news.passedBy = (news.passedBy ?? []).union(passed) }
            news.isNew = nil
            try backup.store.saveSetting(WhatsNewModel.key, JSONEncoder().encode(news))
        }
        // Before the swap, so an open session on her gaps can't come back as if she had agreed to share it on this iPad.
        if try backup.store.setting(GapSession.key) != nil { try backup.store.saveSetting(GapModel.restoredKey, JSONEncoder().encode(true)) }
        // What she said on this iPad about what the tutor gets still holds, whatever the backup says.
        try backup.store.saveSetting(TutorSharing.key, store.setting(TutorSharing.key))
        let snapshot = try backup.store.snapshot()
        let restored: Preferences? = Self.load("preferences", from: backup.store)
        try store.replaceEverything(with: backup)
        generation += 1
        // Questions still waiting were meant for the data that was just replaced.
        topUps.note { $0.held = nil }
        preferences = restored ?? Preferences()
        // The file may have been edited, so the name follows the same rules as typing it.
        preferences.rename(preferences.tutorName)
        preferences.renameStudent(preferences.studentName)
        discussed = load(Self.discussedKey) ?? Discussions()
        missedDrills = load(MissedDrill.key) ?? [:]
        show(snapshot)
        saveFailed = false
    }
}

extension DendriteCore.Attempt {
    /// As `CardSchedule.isAfterSeeing`, for a structure card or a lesson's question.
    public func isAfterSeeing(_ discussed: Discussions, at moment: StudyMoment) -> Bool {
        response.isIndependentSuccess && discussed.holds(cardID ?? itemID, isCard: cardID != nil, at: moment)
    }
}
