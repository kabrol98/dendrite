import DendriteCore
import Foundation

/// Where she is, in two or three lines, and one thing to pick up. Only from what the app already knows.
@MainActor struct TutorOutlook {
    enum Pick {
        case open(OpenWork)
        case note(MixUpNotebook.Entry)
        case week(WeekModel.Row)
        case review
    }

    let study: StudyModel
    let exams: ExamPlanModel
    let practice: PracticeModel
    let plan: RecallPlan
    let openWork: OpenWorkModel
    let week: WeekModel
    let guided: GuidedLessonShelf
    let gaps: GapModel

    /// The next practice exam, or else the MCAT.
    var ahead: String? {
        let today = study.now().localDay
        func when(_ day: LocalDay) -> String {
            switch day.days(since: today) { case 0: "today"; case 1: "tomorrow"; case let days: "in \(days) days, on \(day.friendly)" }
        }
        if let exam = exams.next { return "Your next practice exam, \(exam.name), is \(when(exam.day))." }
        return exams.mcatDay.flatMap { $0 < today ? nil : "Your MCAT is \(when($0))." }
    }

    /// The topic of her latest answer to a question or card.
    var lastTopic: (id: String, at: StudyMoment)? { Self.lastTopic(study, practice) }
    static func lastTopic(_ study: StudyModel, _ practice: PracticeModel) -> (id: String, at: StudyMoment)? {
        let syllabus = study.starter?.syllabus ?? study.factCards?.syllabus
        func broad(_ id: String) -> String { syllabus?.broadTopic(of: id)?.id ?? id }
        var found: [(id: String, at: StudyMoment)] = []
        if let use = practice.bank.record.uses.filter({ $0.optionID != nil }).max(by: { $0.used.millisecondsSince1970 < $1.used.millisecondsSince1970 }),
           let question = practice.bank.record.questions.first(where: { $0.id == use.questionID }) { found.append((question.topicID, use.used)) }
        if let entry = study.history.entries.last(where: { if case .attempt = $0.observation.body { true } else { false } }) { found.append((broad(entry.observation.topicID), entry.observation.occurred)) }
        if let review = study.schedule?.record.reviews.last, let card = study.cards.card(review.cardID) { found.append((broad(card.topicID), review.moment)) }
        return found.max { $0.at.millisecondsSince1970 < $1.at.millisecondsSince1970 }
    }

    var lastWorkedOn: String? {
        guard let last = lastTopic else { return nil }
        let days = study.now().days(since: last.at)
        return "You last worked on \(plan.name(of: last.id).lowercasedFirst) \(days <= 0 ? "today" : days == 1 ? "yesterday" : "on \(last.at.localDay.friendly)")."
    }

    /// What she left unfinished lately, then the note that comes back today, then the rest of today's week.
    var pick: Pick? {
        if let work = openWork.recent.first { return .open(work) }
        if let note = week.note, !note.isDone { return .note(note.entry) }
        if let row = week.next { return .week(row) }
        return plan.offer.map { $0.count > 0 } == true && !week.isUnreadable ? .review : nil
    }

    func text(_ pick: Pick) -> String {
        switch pick {
        case .open(let work):
            let name = switch work {
            case .session(let id): "your session on \(practice.name(of: id).lowercasedFirst)"
            case .recall(let id): "recalling \(plan.name(of: id).lowercasedFirst)"
            case .review: "your daily review"
            case .passage: "your science passage"
            case .guidedLesson(let id): "the lesson “\(guided.model(id)?.lesson.title ?? "")”"
            case .gap(let id): "working on \(plan.name(of: id).lowercasedFirst)"
            case .lesson(let lesson): "the lesson “\(lesson.title)”"
            }
            return "You could pick up \(name) where you left off."
        case .note(let entry): return gaps.notebook.reason(entry)
        case .week(let row): return "Next in your week: \(row.title). \(row.why)"
        case .review: return "Your daily review has cards due today."
        }
    }

    func button(_ pick: Pick) -> String {
        switch pick { case .open: "Continue"; case .note: "Try one question"; case .week: "Start"; case .review: "Start your review" }
    }

    func follow(_ pick: Pick, _ navigation: Navigation) {
        switch pick {
        case .open(let work): navigation.resume(work, gaps: gaps, guided: guided)
        case .note(let entry): navigation.openComeback(entry.id)
        case .week(let row): week.open(row.item, navigation)
        case .review: navigation.openReview()
        }
    }
}
