import DendriteCore
import Foundation
import Observation

/// Finds the topic to work on, from the app's own labels, and holds the session on it. Nothing here asks the tutor which topic
/// or how she is doing.
@MainActor @Observable
public final class GapModel {
    public struct Offer: Identifiable {
        public enum Kind {
            case work
            /// Missed on a practice exam, with too few answers for a label.
            case check
        }
        public let kind: Kind
        public let standing: TopicStrengths.Standing
        /// New questions to ask, at most three.
        public let newQuestions: Int
        public var id: String { standing.id }
        public var name: String { standing.topic.name }

        public init(kind: Kind, standing: TopicStrengths.Standing, newQuestions: Int) {
            self.kind = kind
            self.standing = standing
            self.newQuestions = newQuestions
        }

        /// "3 of 7 questions and 4 of 6 cards right, without help."
        public var evidence: String {
            let (questions, cards) = (standing.questions, standing.cards)
            let parts = [(questions, "question"), (cards, "card")].filter { $0.0.total > 0 }.map { "\($0.0.correct) of \(TopicCatalog.items($0.0.total, $0.1))" }
            let right = parts.isEmpty ? "No answers without help yet." : parts.joined(separator: " and ") + " right" + (kind == .work ? ", without help." : " without help.")
            return kind == .work ? right + (onPassages == 0 ? "" : " \(onPassages) missed on science passages \(onPassages == 1 ? "comes" : "come") back in study sessions instead, with the passage.") : right + " Dendrite needs \(TopicStrengths.minimumAnswers) answers to say more."
        }
        /// Missed passage questions. They count above, but aren't gone over here.
        private var onPassages: Int { standing.missed.count { if case .question(let id) = $0 { Passage.id(ofQuestion: id) != nil } else { false } } }
        /// "1 missed on a practice exam: reasoning slip."
        public var exam: String? {
            guard standing.examMistakes > 0 else { return nil }
            return "\(standing.examMistakes) missed on \(standing.exams == 1 ? "a practice exam" : "\(standing.exams) practice exams"): \(standing.examReasons.map(\.title.lowercasedFirst).joined(separator: ", "))."
        }
        public var start: String { kind == .work ? "Work on it" : "Answer \(TopicCatalog.items(newQuestions, "question"))" }
    }

    private let study: StudyModel
    private let practice: PracticeModel
    public let strengths: TopicStrengthModel
    public let guided: GuidedLessonShelf
    private let service: any TutorService
    private let generation: Int
    /// The unfinished one. At most one topic at a time.
    public private(set) var open: GapSession?
    /// On screen, also once it is finished.
    public private(set) var session: GapSession?
    public private(set) var notice: String?
    /// The idea each question and card tests. Empty until loaded, and while there are no tags.
    public var ideas: [StudyIdeas] = []
    @ObservationIgnored private var hasLoadedIdeas = false
    /// The day each topic was finished, as `yyyy-MM-dd`.
    private var done: [String: String]
    /// Set by a restore, so that what a session in the backup says isn't taken for her records.
    public static let restoredKey = "gaps.restored"
    /// That mark is still saved.
    private var isMarked = false
    private var hasRebuilt = false
    @ObservationIgnored private var restoredDraftsGone = false
    private static let doneKey = "gaps.finished"
    /// What "See exactly what's sent" shows while it is open.
    @ObservationIgnored private var onSheet: GapMaterial?

    /// What the tutor remembers. A yes in a session goes there.
    @ObservationIgnored public private(set) lazy var notebook = NotebookModel(study: study, practice: practice, gaps: self)

    /// What the made-up student got wrong, for her to put right.
    @ObservationIgnored public private(set) lazy var worked = WorkedMistakeShelf(study: study, practice: practice)

    /// What she can explain to that student.
    @ObservationIgnored public private(set) lazy var teach = TeachShelf(study: study, practice: practice, service: service)

    /// Whether the tutor may be told that, and everything else a session sends.
    @ObservationIgnored public private(set) lazy var sharing = TutorSharing(study: study, practice: practice, service: service, gaps: self)

    public init(study: StudyModel, practice: PracticeModel, strengths: TopicStrengthModel, guided: GuidedLessonShelf, service: any TutorService) {
        (self.study, self.practice, self.strengths, self.guided, self.service) = (study, practice, strengths, guided, service)
        generation = study.generation
        done = study.load(Self.doneKey) ?? [:]
        // If it can't even be read, it is taken as set.
        do { isMarked = try study.store.setting(Self.restoredKey) != nil } catch { isMarked = true }
        // One from a backup waits for `load`.
        if !isMarked { resume(study.load(GapSession.key)) }
    }

    private func resume(_ place: GapSession.Place?) {
        // One without anything to go over can only come from an edited backup, unless it is past that.
        if var place, !place.material.missed.isEmpty || place.step == .questions || place.step == .lesson, place.work.count == place.ideas.count, place.step != .end {
            // With the tutor the next request brings it up to date.
            if place.step == .review { place.material = updatingDrills(place.material) }
            open = GapSession(place, study: study, practice: practice, service: service, gaps: self)
            session = open
        }
    }

    /// The lessons and the tags, off the main thread, and then a session from a backup, which needs both.
    public func load() async {
        await guided.load()
        await loadIdeas()
        finishRestore()
    }

    /// Until a session from a backup has been looked up, none can start, or it would be lost.
    public var isReady: Bool { !isMarked || hasRebuilt }

    /// Looks up by ID what a session from a backup was about. The marker stays until all of it is saved: without it, a relaunch would
    /// take what is saved for what she missed. While something it needs can't be read, nothing changes: what she missed
    /// would look like nothing. The next `load` tries again.
    private func finishRestore() {
        guard isMarked, study.generation == generation else { return }
        if !hasRebuilt {
            guard strengths.canRead(), let saved = try? study.store.setting(GapSession.key) ?? Data() else { return }
            let place = try? JSONDecoder().decode(GapSession.Place.self, from: saved)
            // Before it is opened, since it reads them.
            restoredDraftsGone = clearDrafts()
            hasRebuilt = true
            resume(place.flatMap { $0.restored(material($0.material.topicID)) })
        } else if !restoredDraftsGone {
            restoredDraftsGone = clearDrafts()
        }
        guard study.save(GapSession.key, open?.place), restoredDraftsGone, study.save(Self.restoredKey, Bool?.none) else { return }
        isMarked = false
    }

    private func clearDrafts() -> Bool { [GapSession.draftKey, GapSession.sideDraftKey].allSatisfy { study.save($0, String?.none) } }

    /// A broken tag file is left out, as if its category had none: the package's tests check them.
    private func loadIdeas() async {
        guard !hasLoadedIdeas, ideas.isEmpty, let library = study.factCards, let starter = study.starter else { return }
        let found = await Task.detached(priority: .userInitiated) { Self.bundled(library, starter.questions, starter.worked) }.value
        hasLoadedIdeas = true
        if ideas.isEmpty { ideas = found }
    }

    public nonisolated static func bundled(_ library: CardLibrary, _ questions: [BankQuestion], _ worked: [WorkedMistake] = []) -> [StudyIdeas] {
        let files = CurriculumResources.urls(in: "ideas")
        return files.compactMap { file in
            guard var data = try? Data(contentsOf: file) else { return nil }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demo"), let demo = DemoIdeas.file(data, questions) { data = demo }
            #endif
            return try? StudyIdeas(library: library, questions: questions, files: [data], worked: worked)
        }
    }

    // MARK: Choosing the topic

    private var today: String { study.now().localDay.description }

    private func offer(_ standing: TopicStrengths.Standing) -> Offer? {
        guard done[standing.id] != today else { return nil }
        let left = practice.bank.standing(standing.id, at: study.now()), new = min(left.unused, GapSession.newQuestions)
        if standing.strength == .needsWork {
            let items = MissedItems(study: study, bank: practice.bank, lessons: guided.lessons, ideas: ideas)
            return left.unused + left.due > 0 && items.missed(standing).contains { items.item($0) != nil } ? Offer(kind: .work, standing: standing, newQuestions: new) : nil
        }
        return standing.strength == .notEnough && standing.examMistakes > 0 && new > 0 ? Offer(kind: .check, standing: standing, newQuestions: new) : nil
    }

    /// Topics that Your week can plan work on. It chooses among them, and keeps what she skipped.
    public var toPlan: Set<String> { Set(strengths.strengths?.weakest.compactMap(offer).map(\.id) ?? []) }
    /// Topics finished today.
    public var finishedToday: Set<String> { Set(done.filter { $0.value == today }.keys) }
    /// Whether there is something to go over, also once today's answers changed the label.
    public func canStart(_ topicID: String) -> Bool {
        let items = MissedItems(study: study, bank: practice.bank, lessons: guided.lessons, ideas: ideas)
        return standing(topicID).map { items.missed($0).contains { items.item($0) != nil } } ?? false
    }

    /// For a topic's own page and Progress.
    public func offer(on topicID: String) -> Offer? { standing(topicID).flatMap(offer) }

    /// The labels that Progress shows.
    public var labels: TopicStrengths? { strengths.strengths }
    public func standing(_ topicID: String) -> TopicStrengths.Standing? { labels?.standings.first { $0.id == topicID } }

    public func newQuestions(on topicID: String, after missed: [MissedItem], count: Int) -> [String] {
        MissedItems(study: study, bank: practice.bank, lessons: guided.lessons, ideas: ideas).newQuestions(on: topicID, after: missed, count: count)
    }

    public func newCount(_ topicID: String) -> Int { min(practice.bank.standing(topicID, at: study.now()).unused, GapSession.newQuestions) }

    // MARK: Starting

    /// What the session would be about. `nil` if nothing that was missed can be shown.
    public func material(_ topicID: String) -> GapMaterial? {
        guard let standing = standing(topicID) else { return nil }
        let items = MissedItems(study: study, bank: practice.bank, lessons: guided.lessons, ideas: ideas), missed = items.inOrder(items.missed(standing))
        return missed.isEmpty ? nil : GapMaterial(topicID: topicID, topic: standing.topic.name, missed: missed, examReasons: standing.examReasons.map(\.title), lesson: guided.lesson(on: topicID).map(GapMaterial.Lesson.init))
    }

    public func updatingDrills(_ material: GapMaterial) -> GapMaterial {
        MissedItems(study: study, bank: practice.bank, lessons: guided.lessons, ideas: ideas).updatingDrills(material)
    }

    /// What is left of it, in the words of now. `nil` if her record can't be read, and then nothing may be sent.
    public func keeping(_ material: GapMaterial, isRebuilt: Bool = false) -> GapMaterial? {
        !strengths.canRead() ? nil : material.keeping(self.material(material.topicID), isRebuilt: isRebuilt)
    }

    /// The first request, exactly as starting with the tutor sends it.
    public func firstRequest(_ material: GapMaterial) -> ChatPrompt {
        GapPrompt(material: material, style: study.preferences.style, memory: sharing.memory(on: material.topic)).chat(.opening, [.init(isStudent: true, text: GapPrompt.firstMessage)])
    }

    /// What "See exactly what's sent" shows. It holds right answers, so the items are recorded as gone over first. `nil` if that could not
    /// be saved, or while a study session is open that can ask one of them.
    public func shown(_ material: GapMaterial) -> GapShown? {
        guard study.generation == generation, blocking == nil, practice.goOver(material.missed.shownIDs(study)) else { return nil }
        onSheet = material
        return GapShown(material: material, memory: sharing.memory(on: material.topic), request: firstRequest(material))
    }

    public func closedShown() { onSheet = nil }
    /// It is still open on another day.
    public func showedAnswers() { if study.generation == generation, let onSheet { practice.showedAnswers(onSheet.missed.shownIDs(study)) } }

    /// Another study session has to be finished first, since both could ask the same question.
    public var blocking: String? { practice.openName }

    /// Starts on exactly this material, in place of one on another topic. Its saved answers stay. False if nothing started, as with the
    /// tutor before she has agreed to what it gets.
    public func start(_ material: GapMaterial, _ way: GapSession.Way) -> Bool {
        guard study.generation == generation, isReady, blocking == nil, !practice.isInTimedSection, !material.missed.isEmpty, way != .tutor || sharing.isOn else { return false }
        // First, so that nothing is shared or shown that could come back today as if it were fresh.
        let shown = way == .tutor ? material.missed : way == .alone ? Array(material.missed.prefix(1)) : []
        if !shown.isEmpty, !practice.goOver(shown.shownIDs(study)) { return false }
        let before = standing(material.topicID)?.answers
        let place = GapSession.Place(
            id: PracticeSession.newGapID(UUID().uuidString), material: material, rightBefore: before?.correct ?? 0, answeredBefore: before?.total ?? 0, started: today,
            way: way, step: way == .tutor ? .mixUp : way == .alone ? .review : .lesson, signIn: way == .tutor ? service.signInID : nil)
        session?.stop()
        for key in [GapSession.draftKey, GapSession.sideDraftKey] { study.save(key, String?.none) }
        study.save(GapSession.key, place)
        let new = GapSession(place, study: study, practice: practice, service: service, gaps: self)
        (open, session, notice) = (new, new, nil)
        return true
    }

    /// The account is gone, or may change. What she agreed to share ends with it.
    public func endSharing() {
        sharing.end()
        open?.endSharing(.signedOut)
    }

    /// Turned off in Profile.
    public func turnOffSharing() {
        sharing.turnOff()
        open?.endSharing(.notAgreed)
    }

    public func holds(_ session: GapSession) -> Bool { open === session }

    /// Its lesson is done, so the new questions come next. Without any, the work is done.
    public func lessonFinished(on topicID: String) {
        guard let open, open.topicID == topicID, open.place.way == .lesson, open.place.step == .lesson else { return }
        open.startQuestions()
        if open.run?.ids.isEmpty == true { open.finish() }
    }

    public func finished(_ session: GapSession) {
        guard holds(session), !practice.isUnreadable else { return }
        done = done.filter { $0.value == today }
        done[session.topicID] = today
        study.save(Self.doneKey, done)
        for key in [GapSession.key, GapSession.draftKey, GapSession.sideDraftKey] { study.save(key, String?.none) }
        open = nil
    }

    // MARK: Leaving

    public func closed() { if open != nil { notice = "Saved. Continue any time." } }
    /// The notice was read, or is old.
    public func clearNotice() { notice = nil }
    public func cancelReplies() {
        session?.stop()
        teach.stop()
    }

    // MARK: Too little to go on

    /// A few new questions, to see whether there is a gap. They are ordinary answers, so there is no place to save.
    public func check(_ topicID: String, count: Int = GapSession.newQuestions) -> QuestionRun {
        let run = QuestionRun("check.\(UUID().uuidString)", newQuestions(on: topicID, after: [], count: min(count, GapSession.newQuestions)), practice: practice)
        checking = run
        return run
    }
    /// The one on screen, which its page holds.
    @ObservationIgnored public private(set) weak var checking: QuestionRun?
}

/// What the sheet shows, fixed when it opens: only what was recorded as gone over.
public struct GapShown: Identifiable {
    public let material: GapMaterial
    public let memory: TutorMemory?
    public let request: ChatPrompt
    public let id = UUID()

    public init(material: GapMaterial, memory: TutorMemory? = nil, request: ChatPrompt) {
        self.material = material
        self.memory = memory
        self.request = request
    }
}

/// The words about sharing. Change them together with `GapPrompt`.
public enum GapDisclosure {
    public static let never = TutorSharingWords.never
    public static let when = "It goes to OpenAI through your ChatGPT plan. The first time, your tutor starts only after you agree to what it gets."
    public static let agreed = "It goes to OpenAI through your ChatGPT plan, as you agreed. You can turn that off in Profile."

    public static func rows(_ material: GapMaterial, _ notebook: String = "Your tutor’s notebook") -> [(title: String, detail: String)] {
        [
            ("The topic", material.topic),
            ("What you missed on it", "\(material.count), with the answers you gave"),
            material.examReasons.isEmpty ? nil : ("Why you missed it on a practice exam", material.examReasons.map { "“\($0)”" }.joined(separator: ", ")),
            ("Dendrite’s own notes on this topic", material.lesson == nil ? "The checked answers and explanations" : "The checked lesson, answers and explanations"),
            ("From \(notebook)", TutorSharingWords.memory),
            ("This conversation", "What you type here, and the style you chose for your tutor"),
        ].compactMap { $0 }
    }

    public static func exact(_ request: ChatPrompt) -> String {
        let messages = request.turns.map { "\($0.isStudent ? "You" : "Tutor"): \($0.text)" }
        let form = request.format.map { ["Form of the reply (\($0.name)):\n" + String(decoding: $0.schema, as: UTF8.self)] } ?? []
        return ([request.instructions] + messages + form).joined(separator: "\n\n")
    }
}

public enum GapWording {
    public static let startedOver = "Something you missed here was hidden, withdrawn or settled, so your tutor started over with what’s left."

    public static func startAgain(_ reason: GapSession.Sharing) -> String {
        switch reason {
        case .removed, .changed: "What you missed here has changed, so your tutor starts over with what’s there now."
        case .notAgreed: "Your tutor works with you once you’ve agreed to what it gets. Nothing more is sent until then, and it starts over."
        case .signedOut: "ChatGPT was disconnected, so what you agreed to has ended. Nothing more is sent until you agree again, and your tutor starts over."
        case .restored: "This came from a backup, so your tutor starts over. Nothing is sent until you start."
        }
    }

    /// What the new answers did to the topic's record. Only the app's own counts and label, and the same answers as the label.
    public static func change(_ standing: TopicStrengths.Standing, rightBefore: Int, answeredBefore: Int, answered: Int) -> String {
        let answers = standing.answers, things = standing.cards.total == 0 ? TopicCatalog.items(answers.total, "question") : "\(answers.total) questions and cards"
        let now = "\(answers.correct) of \(things) right."
        guard answered > 0 else { return "There are no new questions left on this topic, so nothing has changed yet: " + now }
        let before = answeredBefore == 0 ? "You had answered none before." : "Before this it was \(rightBefore) of \(answeredBefore)."
        // Cards can't make up for too many missed questions.
        let share = standing.share != answers.accuracy ? " of the questions" : ""
        let next: String? = switch standing.strength {
        case .needsWork: "It stays at Needs work until 60%\(share) are right."
        case .gettingThere: standing.isMostlyRight ? "Strong needs right answers on another day too." : "Strong needs 80%\(share), on two different days."
        case .notEnough: "Dendrite needs \(TopicStrengths.minimumAnswers) answers to say more."
        case .rightSoFar, .strong: nil
        }
        return [now, before, next].compactMap { $0 }.joined(separator: " ")
    }
}
