import DendriteCore
import Foundation
import Observation

/// A few steps shown one after another. `WhatsNew` lists what later updates added, and shows it after a first tour.
struct Tour {
    let steps: [TourStep]
}

struct TourStep: Identifiable, Equatable {
    /// What a step shows below its text. Settings use the same controls as the rest of the app.
    enum Content: Equatable {
        case welcome, examDate, practiceExams, tutor, connection
        case features([TourFeature])
    }
    /// Saved as the student's place, so never change one.
    let id: String
    let title: String
    let text: String
    let content: Content

    var features: [TourFeature] { if case .features(let items) = content { items } else { [] } }
}

/// One thing the app can do, in one or two plain sentences.
struct TourFeature: Identifiable, Equatable {
    /// A screen the student can open from here.
    enum Place: Hashable {
        case tab(Destination), practice, week, exams, share
        /// A topic in Recall, with the exercise to pick.
        case topic(String, RecallExercise)
    }
    let id: String
    let title: String
    let text: String
    let icon: String
    /// `nil` where there is no one screen to open.
    var place: Place?
}

extension Tour {
    static let features = Tour(steps: [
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
            TourFeature(id: "sessions", title: "Study sessions", text: "Pick a topic and a time, and answer practice questions. Ones you miss come back another day.", icon: "checklist", place: .practice),
            TourFeature(id: "mistakes", title: "Exam mistakes", text: "After a practice exam, log each question you missed and why. That helps choose what to work on next.", icon: "square.and.pencil", place: .exams),
            TourFeature(id: "wrong", title: "Something looks wrong?", text: "Tap Looks wrong on a fact card or practice question. It’s hidden and left out of your results, and you can bring it back.", icon: "flag"),
            TourFeature(id: "share", title: "Share your progress", text: "Show Dendrite’s maker how studying is going, if you want to. You see what’s included and choose where it goes.", icon: "square.and.arrow.up", place: .share),
        ])),
    ])
}

/// What is saved about the tour. Settings she changes on the way are saved as settings, not here.
struct TourProgress: Codable, Equatable {
    var step: String?
    /// Finished or skipped.
    var isFinished = false
    var followsRestore = false
}

/// Shows the tour when the app opens, until it is finished or skipped. A restore starts it again, and so does the button in
/// Profile. Nothing else does, so it never appears over a lesson or a session.
@MainActor @Observable
final class TourModel {
    /// What the first step says.
    enum Opening { case new, updated, restored }
    enum Stage {
        case showing
        /// The student is looking at a screen and can come back.
        case aside
        case closed
    }

    nonisolated static let key = "tour"
    let tour: Tour
    private let study: StudyModel
    @ObservationIgnored private let generation: Int
    private(set) var stage: Stage
    private var progress: TourProgress
    private let hasStudied: () -> Bool

    init(study: StudyModel, tour: Tour = .features, hasStudied: @escaping () -> Bool) {
        (self.study, self.tour, self.hasStudied) = (study, tour, hasStudied)
        generation = study.generation
        let progress: TourProgress = study.load(Self.key) ?? TourProgress()
        (self.progress, stage) = (progress, progress.isFinished ? .closed : .showing)
    }

    var isShowing: Bool { stage == .showing }
    var isAside: Bool { stage == .aside }
    private var index: Int { tour.steps.firstIndex { $0.id == progress.step } ?? 0 }
    var step: TourStep { tour.steps[index] }
    /// Counts from 1.
    var number: Int { index + 1 }
    var isLast: Bool { number == tour.steps.count }
    /// Someone who had an earlier version isn't new, even if she never studied with it.
    var opening: Opening { progress.followsRestore ? .restored : isNewInstall && !hasStudied() ? .new : .updated }
    /// On the first launch, and later by what `WhatsNewModel` saved then. Erasing everything starts anew as well.
    private var isNewInstall: Bool { study.isFirstLaunch || (study.load(WhatsNewModel.key) as WhatsNewRecord?)?.isNew == true }

    /// The first step's text. After a restore it says what the backup left out, since she may skip the rest.
    func welcome(_ connection: AppModel.Connection?) -> String {
        let isConnected = if case .signedIn = connection { true } else { false }
        let what = "Check a few settings, then see what you can do here. You can skip this, and open it again from Profile."
        return switch opening {
        case .new: what
        case .updated: (hasStudied() ? "Your study history and settings are all here. " : "") + what
        case .restored: BackupModel.restoredMessage(isConnected: isConnected, allowsPlan: connection != .signedIn(plan: false)) + " " + what
        }
    }

    func next() { if !isLast { move(to: index + 1) } }
    func back() { if index > 0 { move(to: index - 1) } }
    private func move(to index: Int) { save { $0.step = tour.steps[index].id } }

    /// The last step's button, and Skip.
    func finish() {
        stage = .closed
        save { $0 = TourProgress(isFinished: true) }
    }

    func replay() {
        save { $0 = TourProgress() }
        stage = .showing
    }

    func stepAside() {
        guard stage == .showing else { return }
        noteOpened()
        stage = .aside
    }
    /// Opening something from the last step finishes the tour, so the next launch doesn't bring it back. Until then she can return to it.
    func noteOpened() { if isLast { save { $0.isFinished = true } } }
    func comeBack() { if stage == .aside { stage = .showing } }

    /// A place that can't be saved only means that the tour starts a little earlier next time, so nothing is reported.
    private func save(_ change: (inout TourProgress) -> Void) {
        change(&progress)
        guard study.generation == generation, let data = try? JSONEncoder().encode(progress) else { return }
        try? study.store.saveSetting(Self.key, data)
    }
}
