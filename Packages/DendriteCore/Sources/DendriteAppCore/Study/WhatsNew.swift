import Foundation
import Observation

/// What one update added, in the tour's rows.
public struct WhatsNew: Identifiable, Equatable, Sendable {
    /// Saved once the student has seen it, so never change or reuse one.
    public let id: String
    public let items: [TourFeature]

    public init(id: String, items: [TourFeature]) {
        self.id = id
        self.items = items
    }
}

extension WhatsNew {
    /// The sets that are shown, oldest first. To show the next one, add it at the end.
    public static let released = [drillsAndChecks, weekAndPassages, examScores, scoreReports, tutorMemory, notebook, workedMistakes, teach]

    /// Changes to what the tour covers. They are news only to someone who knew it before.
    private static let changes: Set<String> = ["questions", "weak-first", "more-passages", movedID]
    public static let movedID = "notebook-moved"
    /// What to show someone new.
    public var forNew: [TourFeature] { items.filter { !Self.changes.contains($0.id) } }

    public static let drillsAndChecks = WhatsNew(id: "drills-and-checks", items: [
        TourFeature(id: "gaps", title: "Work on one weak topic", text: "Your tutor goes over what you missed with you, then gives you new questions. ChatGPT gets what you missed only once you’ve agreed to what your tutor gets.", icon: "leaf", place: .tab(.progress)),
        TourFeature(id: "drawings", title: "Check my drawing", text: "With ChatGPT connected, you can get a suggested rating for a structure you drew. The first time it asks you, and each check sends only that drawing and its card.", icon: "pencil.and.outline", place: .topic("functional_groups", .draw)),
        TourFeature(id: "equations", title: "Equations", text: "Recall an equation, or work out a problem that gets new numbers each time. This opens Circuits, one of the topics that has them.", icon: "function", place: .topic("circuits", .solve)),
        TourFeature(id: "pathways", title: "Pathways", text: "Put the steps in order, name the enzymes and recall what controls them. This opens Glucose pathways, one of the topics that has them.", icon: "arrow.triangle.branch", place: .topic("glucose_pathways", .order)),
        TourFeature(id: "questions", title: "More practice questions", text: "Almost every topic now has about 15, up from about 10.", icon: "checklist", place: .practice),
        TourFeature(id: "weak-first", title: "Weak topics sooner", text: "New cards in your daily review come sooner from topics that need work, mixed with cards from your other topics.", icon: "rectangle.on.rectangle", place: .tab(.recall)),
    ])

    public static let weekAndPassages = WhatsNew(id: "week-and-passages", items: [
        TourFeature(id: "week", title: "Your week", text: "See what to work on each day, chosen from your answers, exam mistakes and exam dates. You can skip or swap what it suggests.", icon: "calendar", place: .week),
        TourFeature(id: "check-up", title: "Short check-up", text: "Answer one question on each of up to 10 topics to find weak spots. Start it from Your week.", icon: "checkmark.circle", place: .week),
        TourFeature(id: "passages", title: "Science passages", text: "Read a short study, often with charts or tables, and answer questions on it. Each study is invented for practice.", icon: "doc.text", place: .practice),
        TourFeature(id: "timed", title: "Timed science sections", text: "Do a full or half-length section against the clock, then see your results by passage and topic.", icon: "timer", place: .practice),
        TourFeature(id: "search", title: "Topic search", text: "Find a topic by an everyday word, such as “blood sugar”, or with a small typing mistake.", icon: "magnifyingglass", place: .tab(.recall)),
        TourFeature(id: "keyboard", title: "Keyboard shortcuts", text: "Answer, check and move on with a keyboard. The Study menu lists every shortcut.", icon: "keyboard"),
    ])

    public static let examScores = WhatsNew(id: "exam-scores", items: [
        TourFeature(id: "exam-scores", title: "Practice exam scores", text: "Enter your scores after each practice exam, and see each section from one exam to the next in Progress. They stay on this iPad and in its backups.", icon: "chart.xyaxis.line", place: .tab(.progress)),
        TourFeature(id: "more-passages", title: "More science passages", text: "There are now 159, up from 90, so you can do more timed sections before they run out.", icon: "doc.text", place: .practice),
    ])

    public static let scoreReports = WhatsNew(id: "score-reports", items: [
        TourFeature(id: "score-reports", title: "Import a score report", text: "Choose the PDF of your course’s score report and check what was read, all on this iPad. Progress shows your results by foundational concept, and from the next day Your week also suggests topics from the weakest ones.", icon: "doc.badge.plus", place: .tab(.progress)),
    ])

    public static let tutorMemory = WhatsNew(id: "tutor-memory", items: [
        TourFeature(id: "tutor-memory", title: TourFeature.notebookName, text: "When your tutor guesses a mix-up and you say yes, it’s noted in Progress, and a new question comes back to it after a few days. You can change or delete a note, or write your own.", icon: "bookmark", place: .tab(.progress)),
        TourFeature(id: "tutor-knows", title: "A tutor that knows where you are", text: "With ChatGPT connected, your tutor can use your notes and how your topics are going, in chats and when you work on a topic. It asks you once, and you can turn it off in Profile.", icon: "text.bubble", place: .tab(.tutor)),
    ])

    public static let notebook = WhatsNew(id: "notebook", items: [
        TourFeature(id: movedID, title: "The notebook is in Progress now", text: "It moved from the Tutor page, and it’s the first card in Progress.", icon: "bookmark", place: .tab(.progress)),
        TourFeature(id: "notebook-notices", title: "What to work on, in one place", text: "The notebook also lists topics to work on, facts you keep forgetting, low areas on a score report and how you take exams. Open a note for a way to work on it.", icon: "list.bullet", place: .tab(.progress)),
        TourFeature(id: "notebook-guesses", title: "Maybe notes", text: "When you miss the same idea more than once, the notebook guesses what you mix up. Say yes to keep a guess, or Not me to drop it.", icon: "questionmark.bubble", place: .tab(.progress)),
    ])
}

/// What is saved about the sets, by their IDs.
public struct WhatsNewRecord: Codable, Equatable {
    /// Opened or closed by her.
    public var seen: Set<String> = []
    /// Already in the app when it was installed, so no update added them.
    public var installed: Set<String> = []
    /// Set on a new install, so that what it came with is shown after the tour, which leaves most of it out. Missing in what
    /// earlier versions saved, and taken out by a restore.
    public var isNew: Bool?
    /// Changes she never saw the old way of, by the item. Profile leaves them out too.
    public var passedBy: Set<String>?

    public init(seen: Set<String> = [], installed: Set<String> = [], isNew: Bool? = nil, passedBy: Set<String>? = nil) {
        self.seen = seen
        self.installed = installed
        self.isNew = isNew
        self.passedBy = passedBy
    }
}

/// Which sets Today still offers, once the tour is out of the way: those she hasn't opened or closed that an update added, or that
/// the app came with if she is new.
@MainActor @Observable
public final class WhatsNewModel {
    public nonisolated static let key = "whats-new"
    private let sets: [WhatsNew]
    private let study: StudyModel
    private let tour: TourModel
    @ObservationIgnored private let generation: Int
    /// `nil` while it can't be read. Then nothing is offered, and nothing is overwritten.
    private var record: WhatsNewRecord?

    /// Make it before she can do anything, since a first launch is told from an update by what is saved.
    public init(study: StudyModel, tour: TourModel, sets: [WhatsNew] = WhatsNew.released) {
        (self.study, self.tour, self.sets, generation) = (study, tour, sets, study.generation)
        tour.updates = Set(sets.map(\.id))
        let saved, place: Data?
        do { (saved, place) = (try study.store.setting(Self.key), try study.store.setting(TourModel.key)) } catch { return }
        // A damaged one counts as empty, so at worst she sees a set again.
        record = saved.flatMap { try? JSONDecoder().decode(WhatsNewRecord.self, from: $0) } ?? WhatsNewRecord()
        if saved == nil, place == nil, study.isFirstLaunch { save { ($0.installed, $0.isNew) = (Set(sets.map(\.id)), true) } }
    }

    /// Everything, for Profile. The newest comes first.
    public var all: [TourFeature] { sets.reversed().flatMap(\.items).filter { !isPassedBy($0) } }

    /// The notebook moved only for someone who has seen the notes on it from before the move. Coming from an older version, she finds
    /// both sets at once, and the notebook has always been where it is.
    private func isPassedBy(_ item: TourFeature) -> Bool {
        guard item.id == WhatsNew.movedID, let record else { return false }
        return record.passedBy?.contains(item.id) == true || !record.seen.contains(WhatsNew.tutorMemory.id)
    }
    /// What Today's card opens, all on one page.
    public var unseen: [TourFeature] {
        guard let record else { return [] }
        return sets.reversed().filter { !record.seen.contains($0.id) }.flatMap { set in
            !record.installed.contains(set.id) ? set.items : record.isNew == true ? set.forNew : []
        }.filter { !isPassedBy($0) }
    }
    /// She never saw the app without some of them, so they aren't called an update.
    public var isForNew: Bool { record.map { record in record.isNew == true && sets.contains { record.installed.contains($0.id) && !record.seen.contains($0.id) } } ?? false }
    public var title: String { isForNew ? "More you can do" : "What’s new" }
    /// Never beside the tour, nor while she is looking around from it.
    public var isOffered: Bool { tour.stage == .closed && !unseen.isEmpty }

    /// Opening the notes or closing the card. Also for what the app came with, or an older backup would offer it after a restore.
    public func markSeen() {
        let ids = sets.map(\.id)
        guard let record, !record.seen.isSuperset(of: ids) else { return }
        let passed = Set(sets.flatMap(\.items).filter(isPassedBy).map(\.id))
        save {
            if !passed.isEmpty { $0.passedBy = ($0.passedBy ?? []).union(passed) }
            $0.seen.formUnion(ids)
        }
    }

    /// The notebook's tour, for someone who knew the app before it. Everything else she hasn't seen is its last step.
    /// That can include what the app came with, if she never opened it. Right after the whole tour, as on a restored iPad, the card
    /// on Today is enough.
    public var tourOfUpdate: Tour? {
        let id = WhatsNew.tutorMemory.id
        return isOffered && record?.installed.contains(id) == false && !tour.hasCovered(id) ? .notebook(unseen) : nil
    }

    /// If it can't be saved, she only sees the card again next time, so nothing is reported.
    private func save(_ change: (inout WhatsNewRecord) -> Void) {
        guard study.generation == generation, var new = record else { return }
        change(&new)
        record = new
        try? study.store.saveSetting(Self.key, JSONEncoder().encode(new))
    }
}
