import DendriteCore
import Foundation
import Observation

enum Destination: String, CaseIterable, Identifiable {
    case today = "Today", tutor = "Tutor", recall = "Recall", progress = "Progress"
    var id: Self { self }
    var icon: String {
        switch self {
        case .today: "house"
        case .tutor: "text.bubble"
        case .recall: "rectangle.on.rectangle"
        case .progress: "chart.bar"
        }
    }
}

/// Which screen and sheet are showing. Opening a screen remembers the one before it, so Back always returns there.
@MainActor @Observable
final class Navigation {
    enum Sheet: Hashable, Identifiable { case log, profile, sharing, exams, addExams, share, whatsNew, shortcuts, examLog(String), logMistake(String), examScores(String), question(AnsweredQuestion), note(NoteDraft); var id: Self { self } }

    /// A screen opened from a tab's first page.
    enum Screen: Hashable {
        /// Study sessions.
        case practice
        /// Science passages.
        case passage
        /// Timed sections.
        case timed
        /// Topic connections.
        case connections
        /// One subject's topics, in Recall or Tutor.
        case subject(Subject)
        /// A topic in Recall, with the exercise to pick if it was opened for one.
        case topic(String, RecallExercise? = nil)
        case review, session
        case week
        case tutorTopic(String)
        case lesson(Lesson)
        /// By its ID.
        case guidedLesson(String)
        /// Work on her gaps in one topic: before it starts, the open session, and a few questions to see whether there is a gap.
        case gapStart(String), gap, gapCheck(String)
        /// What the tutor remembers, and the question for one of those notes.
        /// `notebook` opens at a note, if it names one.
        case notebook(String? = nil), comeback(String)
        /// The made-up student's worked answer to put right, by its ID, and the note she started it from.
        case workedMistake(String, noteID: String? = nil)
    }

    struct NotebookPlace: Equatable {
        /// `nil` for all notes.
        var section: NotebookSection?
        /// The open note.
        var noteID: String?
        var showsMore = false
        /// Notes whose other ways are open.
        var othersShown: Set<String> = []
        /// It opens at the top, unless it was opened for a note or she is on her way back to one.
        var isAtNote = false

        mutating func arrive(at noteID: String?) {
            isAtNote = noteID != nil
            if let noteID { (self.noteID, section) = (noteID, nil) }
        }
    }

    private struct Place { let tab: Destination; var screen: Screen? }
    private var places = [Place(tab: .today)] { didSet { moves += 1 } }
    /// Counts every time a screen is opened, even the one that is already showing.
    private(set) var moves = 0

    /// Choosing any tab, even the one that is showing, opens its first page.
    var destination: Destination {
        get { places.last!.tab }
        set {
            places = [Place(tab: newValue)]
            (recallSearch, tutorSearch) = ("", "")
        }
    }
    /// `nil` on a tab's first page.
    var screen: Screen? { places.last!.screen }
    /// Kept while a result is open.
    var recallSearch = ""
    var tutorSearch = ""
    var sheet: Sheet?
    /// How she left the notebook, kept while the app is open.
    var notebook = NotebookPlace()
    /// With the name she gave the tutor.
    var notebookTitle = "Your tutor’s notebook"
    /// The search field takes the cursor, and turns this off.
    var wantsSearch = false

    /// The topic search of the tutor while it is open, otherwise Recall's.
    func openSearch() {
        destination = destination == .tutor ? .tutor : .recall
        wantsSearch = true
    }

    private func open(_ screen: Screen, in tab: Destination) { places.append(Place(tab: tab, screen: screen)) }

    func back() {
        if places.count > 1 { places.removeLast() } else { destination = destination }
    }

    /// The name of the screen that Back returns to.
    var backTitle: String {
        guard places.count > 1 else { return destination.rawValue }
        let place = places[places.count - 2]
        return switch place.screen {
        case nil: place.tab == .tutor ? "All topics" : place.tab.rawValue
        case .subject(let subject): subject.title
        case .practice: "Study session"
        case .passage: "Science passage"
        case .timed: "Timed section"
        case .week: "Your week"
        case .connections: "Topic connections"
        case .notebook: notebookTitle
        case .lesson(let lesson): lesson.title
        case .topic, .tutorTopic, .review, .session, .guidedLesson, .gapStart, .gap, .gapCheck, .comeback, .workedMistake: "Back"
        }
    }

    /// A report can lead to the next session, which takes its place.
    func openPractice() { if screen != .practice { open(.practice, in: .today) } }
    func openPassages() { open(.passage, in: .today) }
    func openTimed() { open(.timed, in: .today) }
    func openWeek() { open(.week, in: .today) }
    func openConnections() { open(.connections, in: .progress) }
    func open(_ subject: Subject) { open(.subject(subject), in: destination) }
    func openTopic(_ id: String, _ exercise: RecallExercise? = nil) { open(.topic(id, exercise), in: .recall) }
    func open(_ lesson: Lesson) { open(.lesson(lesson), in: .tutor) }
    func open(_ lesson: GuidedLesson) { open(.guidedLesson(lesson.id), in: .tutor) }
    /// From Today: the list, or the form when there is nothing to list yet.
    func openLog(_ exam: PracticeExam, in mistakes: MistakeLogModel) {
        sheet = mistakes.isUnreadable || mistakes.count(exam.id) > 0 ? .examLog(exam.id) : .logMistake(exam.id)
    }
    func openReview() { open(.review, in: .recall) }

    /// The topic's session, over its page so that ending it leads there.
    func openSession(_ topicID: String) {
        if case .topic(topicID, _) = screen {} else { openTopic(topicID) }
        open(.session, in: .recall)
    }

    /// Back leads to the tutor's topics, so that the two pages about a topic never pile up.
    func askTutor(about topicID: String) {
        destination = .tutor
        open(.tutorTopic(topicID), in: .tutor)
    }

    func open(_ offer: GapModel.Offer) { open(offer.kind == .work ? .gapStart(offer.id) : .gapCheck(offer.id), in: .tutor) }
    func openGapStart(_ topicID: String) { replace(with: .gapStart(topicID)) }
    /// Back from the session leads to where the work was offered, so it takes the place of the pages before it.
    func startGap(lesson: GuidedLesson? = nil) { replace(with: lesson.map { .guidedLesson($0.id) } ?? .gap) }

    /// From where it is offered. A session that is at its lesson opens that.
    func continueGap(_ session: GapSession, lesson: GuidedLesson?) {
        open(session.place.step == .lesson ? lesson.map { .guidedLesson($0.id) } ?? .gap : .gap, in: .tutor)
    }

    /// It is part of Progress. From the question for a note that was opened there, it leads back instead of opening a second one.
    func openNotebook(_ noteID: String? = nil) {
        let isExercise = switch screen { case .comeback, .workedMistake: true; default: false }
        if isExercise, places.count > 1, case .notebook = places[places.count - 2].screen { back() } else { open(.notebook(noteID), in: .progress) }
        notebook.arrive(at: noteID)
    }
    func openComeback(_ entryID: String) { open(.comeback(entryID), in: destination) }
    func open(_ mistake: WorkedMistake, for noteID: String? = nil) { open(.workedMistake(mistake.id, noteID: noteID), in: destination) }

    /// Where unfinished work goes on.
    func resume(_ work: OpenWork, gaps: GapModel, guided: GuidedLessonShelf) {
        switch work {
        case .session: openPractice()
        case .recall(let id): openSession(id)
        case .review: openReview()
        case .passage: openPassages()
        case .guidedLesson(let id): if let lesson = guided.model(id)?.lesson { open(lesson) }
        case .gap(let id):
            gaps.clearNotice()
            if let session = gaps.open { continueGap(session, lesson: guided.lesson(on: id)) }
        case .lesson(let lesson): open(lesson)
        }
    }

    private func replace(with new: Screen) {
        switch screen {
        case .gapStart, .gapCheck, .guidedLesson, .gap: places.removeLast()
        default: break
        }
        open(new, in: .tutor)
    }

    /// From the tour or the notes on an update. A sheet makes way for the screen.
    func open(_ place: TourFeature.Place, _ sessions: PracticeModel) {
        sheet = nil
        switch place {
        case .tab(let tab): destination = tab
        case .practice:
            sessions.closeReport()
            // From the first page each time, so that Back never leads to a second copy.
            destination = .today
            openPractice()
        case .week:
            destination = .today
            openWeek()
        case .topic(let id, let exercise):
            destination = .recall
            openTopic(id, exercise)
        case .exams: sheet = .exams
        case .share: sheet = .share
        }
    }

    /// From the tutor's own pages.
    func openTutorTopic(_ id: String) { open(.tutorTopic(id), in: .tutor) }
}
