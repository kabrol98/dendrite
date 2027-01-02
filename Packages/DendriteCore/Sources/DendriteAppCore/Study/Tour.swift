import DendriteCore
import Foundation
import Observation

/// A few steps shown one after another. `WhatsNew` lists what later updates added, and shows it after a first tour.
public struct Tour: Sendable {
    public let steps: [TourStep]
    /// Shown once to someone who knew the app before, instead of the card on Today. Her place in it isn't saved.
    public var isUpdate = false

    public init(steps: [TourStep], isUpdate: Bool = false) {
        self.steps = steps
        self.isUpdate = isUpdate
    }
}

public struct TourStep: Identifiable, Equatable, Sendable {
    /// What a step shows below its text. Settings use the same controls as the rest of the app.
    public enum Content: Equatable, Sendable {
        case welcome, examDate, practiceExams, tutor, connection
        case features([TourFeature])
    }
    /// Saved as the student's place, so never change one.
    public let id: String
    public let title: String
    public let text: String
    public let content: Content

    public var features: [TourFeature] { if case .features(let items) = content { items } else { [] } }
}

/// The exercises with Pip, among the ways to practice a topic on its page in Tutor. Only some topics have them.
public enum TopicExercise: Hashable, Sendable { case workedMistake, teach }

/// One thing the app can do, in one or two plain sentences.
public struct TourFeature: Identifiable, Equatable, Sendable {
    /// A screen the student can open from here.
    public enum Place: Hashable, Sendable {
        case tab(Destination), practice, week, exams, share
        /// A topic that has this exercise now, or else the Tutor page.
        case exercise(TopicExercise)
        /// A topic in Recall, with the exercise to pick.
        case topic(String, RecallExercise)
    }
    public let id: String
    public let title: String
    public let text: String
    public let icon: String
    /// `nil` where there is no one screen to open.
    public var place: Place?

    /// Shown as the notebook's own name, since she names the tutor.
    public static let notebookName = "Your tutor’s notebook"
    public func title(_ notebook: String) -> String { title == Self.notebookName ? notebook : title }

    public init(id: String, title: String, text: String, icon: String, place: Place? = nil) {
        self.id = id
        self.title = title
        self.text = text
        self.icon = icon
        self.place = place
    }
}

extension Tour {
    /// What came with the notebook, from what she hasn't seen yet. `nil` if the notebook isn't among it.
    public static func notebook(_ unseen: [TourFeature]) -> Tour? {
        let own = WhatsNew.tutorMemory.items, rest = unseen.filter { !own.contains($0) }
        guard own.allSatisfy(unseen.contains) else { return nil }
        return Tour(steps: [
            TourStep(id: "notebook", title: "Your tutor keeps a notebook", text: "It holds your mix-ups, so you don’t have to remember them. You’ll find it in Progress, and you can come back here after a look.", content: .features(own)),
            TourStep(id: "tutor", title: "Make your tutor yours", text: "Give it any name you like and pick how it teaches. Its notebook gets the name too. You can change both later in Profile.", content: .tutor),
            TourStep(id: "share", title: "Share how it’s going", text: "This is the best way to get Dendrite fixed and improved for you. Once a week is plenty, and right after a practice exam is a good time.", content: .features([
                TourFeature(id: "share", title: "Share your progress", text: "See what’s included, then choose who gets it. Nothing is sent until you do. Later you’ll find it in Profile.", icon: "square.and.arrow.up", place: .share),
            ])),
        ] + (rest.isEmpty ? [] : [TourStep(id: "more", title: "More to try", text: "Tap one to open it. You’ll find all of this again in Profile, under What’s new.", content: .features(rest))]), isUpdate: true)
    }

    public static let features = Tour(steps: [
        // The first step's words depend on how she got here: `TourModel.Opening`.
        TourStep(id: "welcome", title: "", text: "", content: .welcome),
        TourStep(id: "exam-date", title: "When is your MCAT?", text: "Your reviews and practice exams are planned around this day.", content: .examDate),
        TourStep(id: "practice-exams", title: "Your practice exams", text: "Add the days you’ll take them. Before each one you’ll get up to three small goals.", content: .practiceExams),
        TourStep(id: "tutor", title: "Your tutor", text: "Pick a name and a teaching style. Style changes tone only.", content: .tutor),
        TourStep(id: "connection", title: "Connect ChatGPT", text: "Your tutor answers through your own ChatGPT account. Lessons, cards and practice questions work without it, and you can connect later in Profile.", content: .connection),
        TourStep(id: "features", title: "What you can do", text: "Tap one to open it. You can come back here afterwards.", content: .features([
            TourFeature(id: "review", title: "Today’s review", text: "One short set of cards each day, from all your topics. Start it from Today or Recall.", icon: "house", place: .tab(.today)),
            TourFeature(id: "recall", title: "Recall any topic", text: "Pick a topic and practice its cards whenever you like.", icon: "rectangle.on.rectangle", place: .tab(.recall)),
            TourFeature(id: "lessons", title: "Lessons", text: "Short lessons, each on one common mix-up. Open a topic in Tutor or Recall to find its lesson.", icon: "book", place: .tab(.tutor)),
            TourFeature(id: "notebook", title: TourFeature.notebookName, text: "What to come back to, with one good way to work on each. It’s the first card in Progress.", icon: "bookmark", place: .tab(.progress)),
            TourFeature(id: "sessions", title: "Study sessions", text: "Pick a topic and a time, and answer practice questions. Ones you miss come back another day.", icon: "checklist", place: .practice),
            TourFeature(id: "mistakes", title: "Exam mistakes", text: "After a practice exam, log each question you missed and why. That helps choose what to work on next.", icon: "square.and.pencil", place: .exams),
            TourFeature(id: "wrong", title: "Something looks wrong?", text: "Tap Looks wrong on a fact card or practice question. It’s hidden and left out of your results, and you can bring it back.", icon: "flag"),
            TourFeature(id: "share", title: "Share your progress", text: "Show Dendrite’s maker how studying is going, if you want to. You see what’s included and choose where it goes.", icon: "square.and.arrow.up", place: .share),
        ])),
    ])
}

/// What is saved about the tour. Settings she changes on the way are saved as settings, not here.
public struct TourProgress: Codable, Equatable {
    public var step: String?
    /// Finished or skipped.
    public var isFinished = false
    public var followsRestore = false
    /// The updates this app had when it was finished, by `WhatsNew`'s IDs. Missing in what earlier versions saved.
    public var covered: Set<String>?

    public init(step: String? = nil, isFinished: Bool = false, followsRestore: Bool = false, covered: Set<String>? = nil) {
        self.step = step
        self.isFinished = isFinished
        self.followsRestore = followsRestore
        self.covered = covered
    }
}

/// Shows the tour when the app opens, until it is finished or skipped. A restore starts it again, and so does the button in
/// Profile. Nothing else does, so it never appears over a lesson or a session.
@MainActor @Observable
public final class TourModel {
    /// What the first step says.
    public enum Opening { case new, updated, restored }
    public enum Stage {
        case showing
        /// The student is looking at a screen and can come back.
        case aside
        case closed
    }

    public nonisolated static let key = "tour"
    public private(set) var tour: Tour
    private let full: Tour
    private let study: StudyModel
    @ObservationIgnored private let generation: Int
    public private(set) var stage: Stage
    private var progress: TourProgress
    /// Of an update's tour.
    private var updateStep: String?
    private var onUpdateSeen: () -> Void = {}
    private let hasStudied: () -> Bool
    /// What is in this app, from `WhatsNewModel`.
    @ObservationIgnored var updates: Set<String> = []

    public init(study: StudyModel, tour: Tour = .features, hasStudied: @escaping () -> Bool) {
        (self.study, self.tour, full, self.hasStudied) = (study, tour, tour, hasStudied)
        generation = study.generation
        let progress: TourProgress = study.load(Self.key) ?? TourProgress()
        (self.progress, stage) = (progress, progress.isFinished ? .closed : .showing)
    }

    public var isShowing: Bool { stage == .showing }
    public var isAside: Bool { stage == .aside }
    /// Whether she finished or skipped the whole tour in an app that had this update.
    func hasCovered(_ update: String) -> Bool { progress.covered?.contains(update) == true }
    private var index: Int { tour.steps.firstIndex { $0.id == (tour.isUpdate ? updateStep : progress.step) } ?? 0 }
    public var step: TourStep { tour.steps[index] }
    /// Counts from 1.
    public var number: Int { index + 1 }
    public var isLast: Bool { number == tour.steps.count }
    /// Someone who had an earlier version isn't new, even if she never studied with it.
    public var opening: Opening { progress.followsRestore ? .restored : isNewInstall && !hasStudied() ? .new : .updated }
    /// On the first launch, and later by what `WhatsNewModel` saved then. Erasing everything starts anew as well.
    private var isNewInstall: Bool { study.isFirstLaunch || (study.load(WhatsNewModel.key) as WhatsNewRecord?)?.isNew == true }

    /// The first step's text. After a restore it says what the backup left out, since she may skip the rest.
    public func welcome(_ connection: AppModel.Connection?) -> String {
        let isConnected = if case .signedIn = connection { true } else { false }
        let what = "Check a few settings, then see what you can do here. You can skip this, and open it again from Profile."
        return switch opening {
        case .new: what
        case .updated: (hasStudied() ? "Your study history and settings are all here. " : "") + what
        case .restored: BackupModel.restoredMessage(isConnected: isConnected, allowsPlan: connection != .signedIn(plan: false)) + " " + what
        }
    }

    public func next() { if !isLast { move(to: index + 1) } }
    public func back() { if index > 0 { move(to: index - 1) } }
    private func move(to index: Int) {
        let id = tour.steps[index].id
        if tour.isUpdate { updateStep = id } else { save { $0.step = id } }
    }

    /// Only after the first tour. Closing the app on the way shows it again, from the start.
    public func show(_ update: Tour, onSeen: @escaping () -> Void) {
        guard stage == .closed else { return }
        (tour, updateStep, onUpdateSeen, stage) = (update, nil, onSeen, .showing)
    }

    /// The last step's button, and Skip.
    public func finish() {
        stage = .closed
        guard !tour.isUpdate else { onUpdateSeen(); tour = full; return }
        save { $0 = TourProgress(isFinished: true, covered: updates) }
    }

    public func replay() {
        if tour.isUpdate { onUpdateSeen() }
        tour = full
        save { $0 = TourProgress() }
        stage = .showing
    }

    public func stepAside() {
        guard stage == .showing else { return }
        noteOpened()
        stage = .aside
    }
    /// Opening something from the last step finishes the tour, so the next launch doesn't bring it back. Until then she can return to it.
    public func noteOpened() {
        guard isLast else { return }
        if tour.isUpdate { onUpdateSeen() } else { save { ($0.isFinished, $0.covered) = (true, updates) } }
    }
    public func comeBack() { if stage == .aside { stage = .showing } }

    /// A place that can't be saved only means that the tour starts a little earlier next time, so nothing is reported.
    private func save(_ change: (inout TourProgress) -> Void) {
        change(&progress)
        guard study.generation == generation, let data = try? JSONEncoder().encode(progress) else { return }
        try? study.store.saveSetting(Self.key, data)
    }
}
