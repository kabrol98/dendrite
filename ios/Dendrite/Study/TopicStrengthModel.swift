import DendriteCore
import Foundation
import Observation

/// Stronger and weaker topics for Progress, with what to do about each. Nothing here is saved: DendriteCore works it out
/// from the answers, logged lessons and exam mistakes each time.
@MainActor @Observable
final class TopicStrengthModel {
    /// What a tap can start now.
    enum Practice: Equatable {
        case questions
        /// The topic of the session in progress.
        case resume
        /// Only one session can be open, and it is on another topic.
        case blocked
        case factCards
        case aminoAcids(AminoAcidDeck.Exercise)
        /// Nothing now. The text says why.
        case nothing(String)

        var title: String? {
            switch self {
            case .questions, .blocked: "Practice"
            case .resume: "Resume"
            case .factCards, .aminoAcids: "Practice cards"
            case .nothing: nil
            }
        }
    }

    struct Row: Identifiable {
        let standing: TopicStrengths.Standing
        let practice: Practice
        /// From the answers, then from practice exams.
        let details: [String]
        /// The student's own ratings, kept apart from the label.
        let ratings: String?
        /// Why to go back to the topic's video.
        let rewatch: String?
        var id: String { standing.id }
        var name: String { standing.topic.name }
        var isPracticable: Bool { practice.title != nil }
    }

    /// Everything the screens show, worked out in one pass.
    struct Overview {
        struct Category: Identifiable {
            let id, name: String
            let rows: [Row]
        }
        /// Topics to work on that can be practiced now, or have a video to rewatch.
        let toWorkOn: [Row]
        /// Topics that need work with nothing to do for them now.
        let waiting: Int
        /// Topics with a label.
        let labeled: [TopicStrength: [Row]]
        /// Topics without one, by exam category.
        let unlabeled: [Category]
        let covered: Tally
        let sessionQuestions: Tally
        /// The topic of the session in progress.
        let openSession: String?
    }

    struct Notice: Equatable {
        let text: String
        /// The lesson just logged, for Undo.
        let lesson: StudyObservation
    }

    private let study: StudyModel
    private let sessions: PracticeModel
    private let facts: FactModel
    private let exams: ExamPlanModel
    private(set) var notice: Notice?
    @ObservationIgnored private lazy var syllabus = study.starter?.syllabus ?? study.factCards?.syllabus ?? CardLibrary.bundledSyllabus()

    init(study: StudyModel, sessions: PracticeModel, facts: FactModel, exams: ExamPlanModel) {
        (self.study, self.sessions, self.facts, self.exams) = (study, sessions, facts, exams)
    }

    /// `nil` only if the topic list cannot be read. Goes through every answer, so read it once per screen update.
    var overview: Overview? {
        guard let syllabus else { return nil }
        let strengths = TopicStrengths(
            syllabus: syllabus, curriculum: study.curriculum, history: study.history, bank: sessions.bank, facts: facts.schedule, mistakes: exams.mistakes.log)
        let standings = sessions.bank.standings(at: sessions.now)
        let open = sessions.session.flatMap { $0.ended == nil ? $0.topicID : nil }
        func row(_ standing: TopicStrengths.Standing) -> Row {
            Row(
                standing: standing, practice: practice(standing, standings[standing.id], open), details: details(standing),
                ratings: standing.rated.total == 0 ? nil : "Your own ratings: \(standing.rated.correct) of \(standing.rated.total) “Got it”",
                rewatch: standing.rewatch.map { rewatch($0, standing.topic) })
        }
        let rows = strengths.standings.map(row), byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let work = strengths.toWorkOn.map { byID[$0.id]! }, ready = work.filter { $0.isPracticable || $0.rewatch != nil }
        let unlabeled = Dictionary(grouping: rows.filter { $0.standing.strength == .notEnough }) { $0.standing.topic.categoryID }
        return Overview(
            toWorkOn: ready, waiting: work.count - ready.count,
            labeled: Dictionary(grouping: rows.filter { $0.standing.strength != .notEnough }) { $0.standing.strength },
            unlabeled: syllabus.categories.compactMap { category in unlabeled[category.id].map { .init(id: category.id, name: category.name, rows: $0) } },
            covered: Tally(correct: rows.count { $0.standing.isCovered }, total: rows.count), sessionQuestions: strengths.sessionQuestions,
            openSession: open.map(sessions.name))
    }

    // MARK: Wording

    private func details(_ standing: TopicStrengths.Standing) -> [String] {
        let answers = standing.answers, missing = TopicStrengths.minimumAnswers - answers.total
        var parts: [String] = []
        if answers.total > 0 {
            parts.append("\(answers.correct) of \(answers.total) right without help")
            if missing > 0 { parts[0] += ". \(missing) more for a label." }
            if standing.strength == .gettingThere, standing.isMostlyRight { parts[0] += ", all on one day. Strong needs right answers on another day." }
            if standing.strength == .strong { parts[0] += ", on \(standing.rightDays) days" }
            // Answers do not expire, so an old one shows its age.
            if let last = standing.lastAnswered, sessions.now.days(since: last) > 30 { parts.append("Last answered \(last.localDay.friendly)") }
        } else {
            parts.append("No answers without help yet")
        }
        if standing.examMistakes > 0 { parts.append("\(standing.examMistakes) missed on \(standing.exams == 1 ? "a practice exam" : "\(standing.exams) practice exams")") }
        return parts
    }

    private func rewatch(_ rewatch: TopicStrengths.Rewatch, _ topic: Syllabus.Entry) -> String {
        let last = rewatch.lesson.map { " You logged “\(study.title(of: $0.topicID))” on \($0.occurred.localDay.friendly)." } ?? ""
        return "You’ve missed this on \(rewatch.days) different days.\(last) Try rewatching your course’s video that covers “\(topic.name)”."
    }

    // MARK: Practicing

    private func practice(_ standing: TopicStrengths.Standing, _ left: QuestionBank.Standing?, _ open: String?) -> Practice {
        if open == standing.id { return .resume }
        if let left, left.unused + left.due > 0 { return open == nil ? .questions : .blocked }
        // The missed cards themselves come back in Recall.
        for item in standing.missed.reversed() {
            switch item {
            case .factCard(let id): if let card = facts.schedule?.card(id), facts.schedule?.isScheduled(card) == true { return .factCards }
            case .aminoAcidCard(let id):
                if let exercise = study.deck.questions.first(where: { $0.value.contains { $0.id == id } })?.key { return .aminoAcids(exercise) }
            case .question, .lessonStep: break
            }
        }
        if let waiting = left?.waiting, waiting > 0 { return .nothing("\(waiting) \(waiting == 1 ? "question comes" : "questions come") back tomorrow") }
        return .nothing(left == nil ? "No questions on this yet" : "You’ve used every question here")
    }

    func practice(_ row: Row, _ navigation: Navigation) {
        switch row.practice {
        case .questions:
            sessions.suggest(row.id)
            navigation.openPractice()
        case .resume: navigation.openPractice()
        case .factCards: navigation.practiceFacts()
        case .aminoAcids(let exercise): navigation.practice(exercise)
        case .blocked, .nothing: break
        }
    }

    // MARK: Rewatching

    /// Logs the topic as studied today, like "I just studied…". That ends the suggestion.
    func logRewatch(_ row: Row) {
        // A topic the student renamed keeps its own name.
        let title = study.curriculum.topics.contains { $0.id == row.id } ? study.title(of: row.id) : row.name
        let before = Set(study.lessons.map(\.id))
        guard study.logLesson(title), let lesson = study.lessons.first(where: { !before.contains($0.id) }) else { return }
        notice = Notice(text: "Logged \(title) in your study history.", lesson: lesson)
    }

    func undoRewatch() {
        guard let notice else { return }
        if study.lessons.contains(notice.lesson) { study.removeLesson(notice.lesson) }
        self.notice = nil
    }

    /// Progress was opened again, so the last notice is old.
    func appeared() {
        notice = nil
        sessions.refresh()
    }
}
