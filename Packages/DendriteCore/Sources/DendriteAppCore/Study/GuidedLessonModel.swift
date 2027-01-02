import DendriteCore
import Foundation
import Observation

/// Every guided lesson, and the student's place in the ones that are open. Several can be open at once.
@MainActor @Observable
public final class GuidedLessonShelf {
    /// What is saved of an unfinished lesson.
    public struct Place: Codable, Equatable {
        public let lessonID: String
        /// The question on screen.
        public var questionID: String
        /// The options checked for each question, in order. The first one is the answer that counts.
        public var tried: [String: [String]] = [:]
        public var hinted: Set<String> = []
        /// Questions whose answer was shown.
        public var shown: Set<String> = []

        public init(
            lessonID: String,
            questionID: String,
            tried: [String: [String]] = [:],
            hinted: Set<String> = [],
            shown: Set<String> = []
        ) {
            self.lessonID = lessonID
            self.questionID = questionID
            self.tried = tried
            self.hinted = hinted
            self.shown = shown
        }
    }

    /// Empty until `load` is done, and then in file order.
    public private(set) var lessons: [GuidedLesson] = []
    /// The latest first.
    public private(set) var places: [Place]
    private let study: StudyModel
    private let generation: Int
    @ObservationIgnored private var models: [String: GuidedLessonModel] = [:]
    @ObservationIgnored private var loading: Task<[GuidedLesson], Never>?
    private static let key = "lessons.open"

    public init(study: StudyModel) {
        self.study = study
        generation = study.generation
        places = study.load(Self.key) ?? []
    }

    /// Reads 139 files, so it stays off the main thread. Nothing needs a lesson while the app opens.
    public func load() async {
        guard lessons.isEmpty, let library = study.factCards else { return }
        // Your week asks for them too, while the app opens.
        let work = loading ?? Task.detached(priority: .userInitiated) { Self.bundled(library) }
        loading = work
        let loaded = await work.value
        if lessons.isEmpty { lessons = loaded }
    }

    public nonisolated static func bundled(_ library: CardLibrary) -> [GuidedLesson] {
        let files = CurriculumResources.urls(in: "lessons")
        return read(files.compactMap { try? Data(contentsOf: $0) }, library)
    }

    /// A broken lesson is left out. The package's tests check the same files and fail instead.
    public nonisolated static func read(_ files: [Data], _ library: CardLibrary) -> [GuidedLesson] {
        func lessons(_ files: [Data]) -> [GuidedLesson]? { try? GuidedLessons(library: library, files: files, checkingWording: false).lessons }
        return lessons(files) ?? files.flatMap { lessons([$0]) ?? [] }
    }

    public func lesson(on topicID: String) -> GuidedLesson? { lessons.first { $0.topicID == topicID } }

    /// Lessons that were started and not finished, the latest first.
    public var open: [GuidedLesson] { places.compactMap { place in lessons.first { $0.id == place.lessonID } } }

    /// The same one each time, so a choice not yet checked is still there after a look at another tab.
    public func model(_ lessonID: String) -> GuidedLessonModel? {
        if let model = models[lessonID] { return model }
        guard let lesson = lessons.first(where: { $0.id == lessonID }) else { return nil }
        let model = GuidedLessonModel(lesson, study: study, shelf: self)
        models[lessonID] = model
        return model
    }

    /// For lists, such as "Lesson · about 10 min" or "Continue: step 3 of 5".
    public func detail(_ lesson: GuidedLesson) -> String {
        guard places.contains(where: { $0.lessonID == lesson.id }), let model = model(lesson.id) else { return "Lesson · about \(lesson.minutes) min" }
        return "Continue: \(model.position.lowercasedFirst)"
    }

    /// `nil` once it is finished, so it starts fresh the next time.
    fileprivate func save(_ place: Place?, for lessonID: String) {
        guard study.generation == generation else { return }
        places = updated(place, lessonID)
        study.save(Self.key, places)
    }

    /// Saves an answer and the place that shows it, or neither. Otherwise a relaunch could ask an answered question again.
    fileprivate func save(_ place: Place, recording attempt: DendriteCore.Attempt, on topicID: String) -> Bool {
        let updated = updated(place, place.lessonID)
        guard study.generation == generation, let value = try? JSONEncoder().encode(updated),
              study.record(attempt, topicID: topicID, with: (Self.key, value)) else { return false }
        places = updated
        return true
    }

    private func updated(_ place: Place?, _ lessonID: String) -> [Place] { [place].compactMap { $0 } + places.filter { $0.lessonID != lessonID } }
}

/// One guided lesson: short steps that each end with a question, then questions on her own. Everything in it is on the iPad,
/// and nothing is sent.
@MainActor @Observable
public final class GuidedLessonModel {
    public struct Reply: Hashable {
        public enum Kind { case wrong, right, shown }
        public let kind: Kind
        public let text: String
        public var verdict: String {
            switch kind { case .wrong: "Not quite."; case .right: "Yes."; case .shown: "The answer." }
        }
    }

    public let lesson: GuidedLesson
    private let study: StudyModel
    private let shelf: GuidedLessonShelf
    private let generation: Int
    private var place: GuidedLessonShelf.Place
    /// Chosen and not checked yet.
    public private(set) var picked: String?
    public private(set) var isOver = false

    fileprivate init(_ lesson: GuidedLesson, study: StudyModel, shelf: GuidedLessonShelf) {
        (self.lesson, self.study, self.shelf) = (lesson, study, shelf)
        generation = study.generation
        place = shelf.places.first { $0.lessonID == lesson.id } ?? Self.start(lesson)
        // An update can replace the question she was on.
        if !lesson.questions.contains(where: { $0.id == place.questionID }) {
            place.questionID = (lesson.questions.first { !isSettled($0) } ?? lesson.questions[0]).id
        }
    }

    private static func start(_ lesson: GuidedLesson) -> GuidedLessonShelf.Place { .init(lessonID: lesson.id, questionID: lesson.questions[0].id) }

    /// `edit` gets the ID of the question on screen.
    private func change(_ edit: (inout GuidedLessonShelf.Place, String) -> Void) {
        edit(&place, place.questionID)
        shelf.save(place, for: lesson.id)
    }

    // MARK: What the screen shows

    private var index: Int { lesson.questions.firstIndex { $0.id == place.questionID } ?? 0 }
    public var question: GuidedLesson.Question { lesson.questions[index] }
    /// `nil` once she is on her own.
    public var step: GuidedLesson.Step? { index < lesson.steps.count ? lesson.steps[index] : nil }
    public var isFirstStep: Bool { index == 0 }
    private var isLastQuestion: Bool { index == lesson.questions.count - 1 }

    public var position: String {
        if isOver { return "Done" }
        return step == nil ? "On your own, \(index - lesson.steps.count + 1) of \(lesson.transfer.count)" : "Step \(index + 1) of \(lesson.steps.count)"
    }
    public var fraction: Double { isOver ? 1 : Double(index) / Double(lesson.questions.count) }

    private func tries(_ question: GuidedLesson.Question) -> [String] { place.tried[question.id] ?? [] }
    private func isSettled(_ question: GuidedLesson.Question) -> Bool { place.shown.contains(question.id) || tries(question).contains(question.item.keyID) }

    /// She got it right or saw the answer, so she can go on.
    public var isSettled: Bool { isSettled(question) }
    public func wasWrong(_ optionID: String) -> Bool { optionID != question.item.keyID && tries(question).contains(optionID) }
    public func isAnswer(_ optionID: String) -> Bool { isSettled && optionID == question.item.keyID }

    public var hint: String? { place.hinted.contains(question.id) ? question.hint : nil }

    /// To what she did last with this question.
    public var reply: Reply? {
        let key = question.item.keyID
        if place.shown.contains(question.id) { return Reply(kind: .shown, text: explanation(key)) }
        return tries(question).last.map { Reply(kind: $0 == key ? .right : .wrong, text: explanation($0)) }
    }

    /// Each reply in the file starts with its verdict, which the screen shows on its own.
    private func explanation(_ optionID: String) -> String {
        let text = question.replies[optionID] ?? "", verdict = optionID == question.item.keyID ? "Yes." : "Not quite."
        return text.hasPrefix(verdict) ? text.dropFirst(verdict.count).trimmingCharacters(in: .whitespaces) : text
    }

    /// On her own there is no help before the first answer.
    private var allowsHelp: Bool { !isSettled && (step != nil || !tries(question).isEmpty) }
    public var canShowHint: Bool { allowsHelp && hint == nil }
    public var canShowAnswer: Bool { allowsHelp && !tries(question).isEmpty }
    public var canCheck: Bool { picked != nil && !isSettled }
    /// Steps only. There is no way back to them from the questions at the end.
    public var canGoBack: Bool { !isOver && step != nil && index > 0 }
    public var nextTitle: String { isLastQuestion ? "Finish" : step == nil ? "Next question" : index == lesson.steps.count - 1 ? "Next" : "Next step" }

    // MARK: What she does

    public func pick(_ optionID: String) {
        guard !isSettled, !wasWrong(optionID) else { return }
        picked = optionID
    }

    public func check() {
        guard canCheck, let picked, study.generation == generation else { return }
        let assistance: Assistance = !tries(question).isEmpty ? .afterReveal : hint != nil ? .hint : .none
        var answered = place
        answered.tried[question.id, default: []].append(picked)
        guard let attempt = try? question.item.grade(.answer(picked, assistance: assistance)),
              shelf.save(answered, recording: attempt, on: lesson.topicID) else { return }
        (place, self.picked) = (answered, nil)
    }

    public func showHint() { if canShowHint { change { $0.hinted.insert($1) } } }

    public func showAnswer() {
        guard canShowAnswer else { return }
        change { $0.shown.insert($1) }
        picked = nil
    }

    public func next() {
        guard isSettled, !isOver else { return }
        guard !isLastQuestion else {
            isOver = true
            shelf.save(nil, for: lesson.id)
            return
        }
        show(index + 1)
    }

    public func back() {
        guard canGoBack else { return }
        show(index - 1)
        picked = nil
    }

    private func show(_ index: Int) {
        let id = lesson.questions[index].id
        change { place, _ in place.questionID = id }
    }

    /// Her screen closed. A finished lesson starts fresh the next time.
    public func leave() {
        if isOver { (place, isOver, picked) = (Self.start(lesson), false, nil) }
    }

    // MARK: The end

    /// Questions at the end that she got right the first time.
    public var right: Int { lesson.transfer.count { tries($0).first == $0.item.keyID } }

    /// How many of this time's first answers count, as `TopicStrengths` does it. One given again on the same day doesn't, even if the
    /// lesson ends after midnight, and neither does one to a question she had gone over that day.
    public var counted: Int {
        lesson.transfer.count { question in
            // The first answer is the only one without help, so the latest of those is from this time.
            let first = study.history.entries.last { entry in
                guard case .attempt(let attempt) = entry.observation.body, case .answered(_, _, .none) = attempt.response else { return false }
                return attempt.itemID == question.id
            }
            return first.map { ($0.evidence == .independentAnswer || $0.evidence == .delayedIndependentAnswer) && !study.discussed.holds(question.id, isCard: false, at: $0.observation.occurred) } ?? false
        }
    }

    /// Its cards, without those she hid or skipped.
    public var cards: [RecallCard] {
        guard let schedule = study.schedule else { return [] }
        return lesson.nextCardIDs.compactMap(schedule.card).filter { !schedule.has(.known, $0.id) && !schedule.has(.flagged, $0.id) }
    }

    /// Adds them to the daily review and starts a session with them. False if that could not be saved, and then no session started.
    public func startCards(in session: RecallSession) -> Bool {
        let cards = cards
        guard !cards.isEmpty, study.generation == generation else { return false }
        for card in cards where study.schedule?.isScheduled(card) == false { guard study.setMark(.added, card.id, true) else { return false } }
        session.start(topicID: lesson.topicID, cards: cards)
        return true
    }

    public var sources: [SessionSource] {
        var seen = Set<SessionSource>()
        return lesson.questions.flatMap(\.sources).filter { seen.insert($0).inserted }
    }
}
