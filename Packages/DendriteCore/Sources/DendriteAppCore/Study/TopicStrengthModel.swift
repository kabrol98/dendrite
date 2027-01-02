import DendriteCore
import Foundation
import Observation

/// Stronger and weaker topics for Progress, with what to do about each. DendriteCore works it out from the answers, logged
/// lessons and exam mistakes each time. Only dismissed rewatch suggestions are saved.
@MainActor @Observable
public final class TopicStrengthModel {
    /// What a tap can start now.
    public enum Practice: Equatable {
        case questions
        /// The topic of the session in progress.
        case resume
        /// Only one session can be open, and it is on another topic.
        case blocked
        case cards
        /// Nothing now. The text says why.
        case nothing(String)

        public var title: String? {
            switch self {
            case .questions, .blocked: "Practice"
            case .resume: "Resume"
            case .cards: "Practice cards"
            case .nothing: nil
            }
        }
    }

    public struct Row: Identifiable {
        public let standing: TopicStrengths.Standing
        public let practice: Practice
        /// From the answers, then from practice exams.
        public let details: [String]
        /// The student's own ratings, kept apart from the label.
        public let ratings: String?
        /// Why to go back to the topic's video.
        public let rewatch: String?
        /// How to clear an exam mistake when there is nothing to practice.
        public let clearing: String?
        /// A lesson logged today would end the suggestion, or clear the mistake.
        public let canLogRewatch: Bool
        public var id: String { standing.id }
        public var name: String { standing.topic.name }
        public var isPracticable: Bool { practice.title != nil }
    }

    /// Everything the screens show, worked out in one pass.
    public struct Overview {
        public struct Category: Identifiable {
            public let id, name: String
            public let rows: [Row]
        }
        /// Topics to work on that can be practiced now, or have a video to rewatch.
        public let toWorkOn: [Row]
        /// Topics that need work with nothing to do for them now.
        public let waiting: Int
        /// Topics with a label.
        public let labeled: [TopicStrength: [Row]]
        /// Topics without one, by exam category.
        public let unlabeled: [Category]
        public let covered: Tally
        public let sessionQuestions: Tally
        /// The topic of the session in progress.
        public let openSession: String?
    }

    public struct Notice: Equatable {
        public let text: String
        public let undo: Undo
        public enum Undo: Equatable {
            case lesson(StudyObservation)
            /// The topic, and the day it was dismissed before.
            case dismissal(String, String?)
        }
        public var undoLabel: String { if case .lesson = undo { "Undo logging the topic" } else { "Undo dismissing the suggestion" } }
    }

    private let study: StudyModel
    private let sessions: PracticeModel
    public let exams: ExamPlanModel
    public private(set) var notice: Notice?
    /// The day each topic's suggestion was last dismissed, as `yyyy-MM-dd`.
    private var dismissed: [String: String]
    private static let dismissedKey = "topics.rewatchDismissed"
    @ObservationIgnored public private(set) lazy var syllabus = study.starter?.syllabus ?? study.factCards?.syllabus ?? CardLibrary.bundledSyllabus()

    public init(study: StudyModel, sessions: PracticeModel, exams: ExamPlanModel) {
        (self.study, self.sessions, self.exams) = (study, sessions, exams)
        dismissed = study.load(Self.dismissedKey) ?? [:]
    }

    /// What the labels are worked out from.
    private struct Basis: Equatable {
        let answers, cards: Int
        let mistakes: MistakeLog
        let dismissed: [String: LocalDay]
    }
    /// Kept until something in it changes, because several screens ask and it goes through every answer.
    @ObservationIgnored private var latest: (basis: Basis, strengths: TopicStrengths)?

    /// `nil` only if the topic list cannot be read.
    public var strengths: TopicStrengths? {
        guard let syllabus else { return nil }
        // A day still to come was saved while the clock was wrong.
        let dismissed = dismissed.compactMapValues(LocalDay.init).filter { $0.value <= sessions.now.localDay }
        // Every answer and logged lesson changes one of these counts.
        let basis = Basis(answers: sessions.changes, cards: study.changes, mistakes: exams.mistakes.log, dismissed: dismissed)
        if let latest, latest.basis == basis { return latest.strengths }
        let strengths = TopicStrengths(
            syllabus: syllabus, curriculum: study.curriculum, history: study.history, bank: sessions.bank, cards: study.schedule, mistakes: exams.mistakes.log,
            dismissed: dismissed, discussed: study.discussed)
        latest = (basis, strengths)
        return strengths
    }

    /// Whether everything the labels and the misses come from could be read. Tries again what could not. The questions are read only once,
    /// so they wait for the next launch.
    public func canRead() -> Bool {
        study.readFactsAgain()
        exams.mistakes.refresh()
        return syllabus != nil && study.schedule != nil && !sessions.isUnreadable && !exams.mistakes.isUnreadable
    }

    /// `nil` only if the topic list cannot be read. Read it once per screen update.
    public var overview: Overview? {
        guard let syllabus, let strengths else { return nil }
        let standings = sessions.bank.standings(at: sessions.now), hidden = Set(sessions.bank.hidden.map(\.topicID))
        let open = sessions.session.flatMap { $0.ended == nil ? $0.topicID : nil }
        func row(_ standing: TopicStrengths.Standing) -> Row {
            let practice = practice(standing, standings[standing.id], open, isHidden: hidden.contains(standing.id))
            let canClear = standing.lastExam.map { sessions.now.localDay > $0 } ?? true
            return Row(
                standing: standing, practice: practice, details: details(standing),
                ratings: standing.rated.total == 0 ? nil : "Your own ratings: \(standing.rated.correct) of \(standing.rated.total) “Got it”",
                rewatch: standing.rewatch.map { rewatch($0, standing.topic) },
                clearing: practice.title == nil && standing.examMistakes > 0 ? clearing(standing, canClear) : nil,
                canLogRewatch: standing.rewatch != nil || canClear)
        }
        let rows = strengths.standings.map(row), byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let work = strengths.toWorkOn.map { byID[$0.id]! }, ready = work.filter { $0.isPracticable || $0.rewatch != nil || $0.clearing != nil }
        let unlabeled = Dictionary(grouping: rows.filter { $0.standing.strength == .notEnough }) { $0.standing.topic.categoryID }
        return Overview(
            toWorkOn: ready, waiting: work.count { $0.standing.strength == .needsWork } - ready.count { $0.standing.strength == .needsWork },
            labeled: Dictionary(grouping: rows.filter { $0.standing.strength != .notEnough }) { $0.standing.strength },
            unlabeled: syllabus.categories.compactMap { category in unlabeled[category.id].map { .init(id: category.id, name: category.name, rows: $0) } },
            covered: Tally(correct: rows.count { $0.standing.isCovered }, total: rows.count), sessionQuestions: strengths.sessionQuestions,
            openSession: open.map(sessions.name))
    }

    /// The topics to work on that belong to one exam section, in the same order as all of them.
    public func toWorkOn(in section: ExamSection) -> [String] {
        guard let syllabus, let strengths else { return [] }
        let categories = Set(syllabus.categories.filter { $0.section == section.rawValue }.map(\.id))
        return strengths.toWorkOn.filter { !categories.isDisjoint(with: [$0.topic.categoryID] + $0.topic.alsoIn) }.map(\.id)
    }

    // MARK: Wording

    private func details(_ standing: TopicStrengths.Standing) -> [String] {
        let answers = standing.answers, missing = TopicStrengths.minimumAnswers - answers.total
        var parts: [String] = []
        if answers.total > 0 {
            if standing.strength == .rightSoFar {
                parts.append("\(answers.correct) of \(answers.total) right. There are no more questions to check it on another day yet.")
            } else {
                parts.append(Self.share(standing))
            }
            if missing > 0 { parts.append("\(missing) more for a label") }
            if standing.strength == .gettingThere, standing.isMostlyRight { parts.append("Strong needs right answers on another day too") }
            if standing.strength == .strong { parts.append("Right on \(standing.rightDays) days") }
            // Answers do not expire, so an old one shows its age.
            if let last = standing.lastAnswered, sessions.now.days(since: last) > 30 { parts.append("Last answered \(last.localDay.friendly)") }
        } else {
            parts.append("No answers without help yet")
        }
        if standing.examMistakes > 0 { parts.append("\(standing.examMistakes) missed on \(standing.exams == 1 ? "a practice exam" : "\(standing.exams) practice exams")") }
        return parts
    }

    /// Questions and cards apart, because questions can hold a label down.
    private static func share(_ standing: TopicStrengths.Standing) -> String {
        let (questions, cards) = (standing.questions, standing.cards)
        if questions.total == 0 { return "Of the cards, \(cards.correct) of \(cards.total) right without help." }
        let text = "Of the questions you answered without help, \(questions.correct) of \(questions.total) right."
        return cards.total == 0 ? text : text + " Of the cards, \(cards.correct) of \(cards.total) right."
    }

    private func rewatch(_ rewatch: TopicStrengths.Rewatch, _ topic: Syllabus.Entry) -> String {
        let last = rewatch.lesson.map { " You logged “\(study.title(of: $0.topicID))” on \($0.occurred.localDay.friendly)." } ?? ""
        return "You’ve missed this on \(rewatch.days) different days.\(last) Try rewatching your course’s video that covers “\(topic.name)”."
    }

    private func clearing(_ standing: TopicStrengths.Standing, _ canClear: Bool) -> String {
        let mistakes = standing.examMistakes == 1 ? "exam mistake" : "exam mistakes", video = "your course’s video that covers “\(standing.topic.name)”"
        return canClear ? "To clear the \(mistakes), rewatch \(video), or log a lesson on it." : "To clear the \(mistakes), rewatch \(video) tomorrow or later."
    }

    // MARK: Practicing

    private func practice(_ standing: TopicStrengths.Standing, _ left: QuestionBank.Standing?, _ open: String?, isHidden: Bool) -> Practice {
        if open == standing.id { return .resume }
        if let left, left.unused + left.due > 0 { return open == nil ? .questions : .blocked }
        // A topic's cards can be practiced at any time.
        let missed = standing.missed.contains { item in
            switch item {
            case .factCard(let id), .structureCard(let id): study.schedule.map { schedule in schedule.card(id).map(schedule.isScheduled) ?? false } ?? false
            case .question, .lessonStep: false
            }
        }
        if missed { return .cards }
        if let waiting = left?.waiting, waiting > 0 { return .nothing("\(waiting) \(waiting == 1 ? "question comes" : "questions come") back tomorrow") }
        let reason = left != nil ? "You’ve used every question here." : isHidden ? "You’ve hidden every question here. You can bring them back in Study session, on Today." : "No questions on this yet."
        // Nothing is left to ask, so what is left is a card.
        return .nothing(standing.hasMore ? reason + " You can practice its cards in Recall." : reason)
    }

    public func practice(_ row: Row, _ navigation: Navigation) {
        switch row.practice {
        case .questions:
            sessions.suggest(row.id)
            navigation.openPractice()
        case .resume: navigation.openPractice()
        case .cards: navigation.openTopic(row.id)
        case .blocked, .nothing: break
        }
    }

    // MARK: Rewatching

    /// Logs the topic as studied today, like "I just studied…". That ends the suggestion.
    public func logRewatch(_ row: Row) {
        guard let syllabus else { return }
        // A topic the student renamed keeps its own name.
        let title = study.curriculum.topics.contains { $0.id == row.id } ? study.title(of: row.id) : row.name
        let before = Set(study.lessons.map(\.id)), lessonTopics = TopicStrengths.LessonTopics(syllabus)
        // A renamed topic can still answer to this name while it counts for another one.
        guard study.logLesson(title, where: { lessonTopics.broadTopic(of: $0) == row.id }),
            let lesson = study.lessons.first(where: { !before.contains($0.id) })
        else { return }
        notice = Notice(text: "Logged \(study.title(of: lesson.topicID)) in your study history.", undo: .lesson(lesson))
    }

    /// Hides only the suggestion, until a new miss on a later day.
    public func dismissRewatch(_ row: Row) {
        notice = Notice(text: "Dismissed. It comes back if you miss \(row.name) again on a later day.", undo: .dismissal(row.id, dismissed[row.id]))
        dismiss(row.id, study.now().localDay.description)
    }

    private func dismiss(_ id: String, _ day: String?) {
        dismissed[id] = day
        study.save(Self.dismissedKey, dismissed.isEmpty ? nil : dismissed)
    }

    public func undo() {
        switch notice?.undo {
        case .lesson(let lesson): if study.lessons.contains(lesson) { study.removeLesson(lesson) }
        case .dismissal(let id, let day): dismiss(id, day)
        case nil: break
        }
        notice = nil
    }

    /// Progress was opened again, so the last notice is old.
    public func appeared() {
        notice = nil
        sessions.refresh()
    }
}
