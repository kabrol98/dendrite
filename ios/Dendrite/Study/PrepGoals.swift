import DendriteCore
import Foundation

/// Where a goal is worked on. The raw value is saved with the goal, so never change one.
enum GoalPlace: RawRepresentable, Equatable {
    case lesson(Lesson), aminoAcids(AminoAcidDeck.Exercise)
    /// Session questions that were missed.
    case missedQuestions
    /// New session questions on one broad topic.
    case topic(String)
    case factCards

    private static let topicPrefix = "topic."

    init?(rawValue: String) {
        if let lesson = Lesson(rawValue: rawValue) {
            self = .lesson(lesson)
        } else if let exercise = AminoAcidDeck.Exercise(rawValue: rawValue) {
            self = .aminoAcids(exercise)
        } else if rawValue == Self.missedQuestions.rawValue {
            self = .missedQuestions
        } else if rawValue == Self.factCards.rawValue {
            self = .factCards
        } else if rawValue.hasPrefix(Self.topicPrefix) {
            self = .topic(String(rawValue.dropFirst(Self.topicPrefix.count)))
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .lesson(let lesson): lesson.rawValue
        case .aminoAcids(let exercise): exercise.rawValue
        case .missedQuestions: "questions.missed"
        case .topic(let id): Self.topicPrefix + id
        case .factCards: "facts.due"
        }
    }
}

/// Which goals to suggest. docs/learning.md has the order in words.
enum GoalChoice: CaseIterable {
    /// The most useful first.
    case missedQuestions, topic, factCards, startedLesson, aminoAcidReview, newAminoAcids, missedLessonQuestions, newLesson

    static let maximum = 3

    /// The first few that there is something to do for.
    static func choose(from options: [GoalChoice: PrepGoal]) -> [PrepGoal] { Array(allCases.compactMap { options[$0] }.prefix(maximum)) }

    struct Topic: Equatable {
        let id, name: String
        /// Questions never used.
        let unused: Int
        /// Still open from the latest exam with logged topics.
        let isFromLastExam: Bool
    }

    /// `topics` are those to work on, in the order Progress lists them. One without a new question is left to the missed questions.
    static func topic(from topics: [Topic]) -> Topic? {
        let ready = topics.filter { $0.unused > 0 }
        return ready.first(where: \.isFromLastExam) ?? ready.first
    }
}

/// Answers to session questions and fact cards. All others are in the study history.
struct GoalRecord {
    let bank: QuestionBank
    /// `nil` when no card file could be read.
    let facts: FactSchedule?
}

/// Prep goals worked out from saved answers. A logged lesson is exposure only, so it never suggests or completes one.
extension StudyModel {
    private static let cardLimit = 10, newCardLimit = 5, questionLimit = 10
    /// Fewer than the five questions a topic ships with, so a miss doesn't put the goal out of reach.
    private static let topicLimit = 3

    struct GoalProgress: Equatable {
        var done: Int
        var needed: Int
        /// How many of `needed` are out of reach, because what they need was hidden, skipped or withdrawn.
        var missing = 0
        var isDone: Bool { done > 0 && done >= needed - missing }
        /// Nothing is left to answer, and nothing was.
        var isClosed: Bool { missing >= needed }
    }

    /// `nil` if the saved answers cannot be read.
    func goalRecord() -> GoalRecord? {
        guard let bank = try? store.bank(), let facts = try? store.facts() else { return nil }
        return GoalRecord(bank: QuestionBank(bank), facts: factCards.map { FactSchedule(library: $0, record: facts) })
    }

    /// Different items answered correctly since the goal was set, up to and including the exam day.
    /// Reads the saved answers if `record` is `nil`.
    func progress(of goal: PrepGoal, before day: LocalDay, in record: GoalRecord? = nil) -> GoalProgress {
        guard let check = goal.check else { return GoalProgress(done: goal.isTicked ? 1 : 0, needed: 1) }
        let counts = { (moment: StudyMoment) in moment.millisecondsSince1970 >= check.since && moment.localDay <= day }
        let items = Set(check.items), right: Set<String>, available: Int
        switch GoalPlace(rawValue: check.place) {
        case .missedQuestions:
            guard let bank = (record ?? goalRecord())?.bank else { return GoalProgress(done: 0, needed: check.needed) }
            right = bank.answeredRight(where: counts).intersection(items)
            available = items.count { bank.question($0) != nil }
        case .topic(let id):
            guard let bank = (record ?? goalRecord())?.bank else { return GoalProgress(done: 0, needed: check.needed) }
            // Only questions that were new then, so a review of missed ones doesn't complete two goals.
            let used = bank.used { $0.millisecondsSince1970 < check.since }, new = Set(bank.questions.filter { $0.topicID == id }.map(\.id)).subtracting(used)
            right = bank.answeredRight(where: counts).intersection(new)
            available = new.count
        case .factCards:
            guard let facts = (record ?? goalRecord())?.facts else { return GoalProgress(done: 0, needed: check.needed) }
            right = facts.answeredRight(where: counts).intersection(items)
            available = items.count { facts.card($0).map(facts.isScheduled) ?? false }
        case .lesson, .aminoAcids, nil:
            right = Set(history.entries.compactMap { entry in
                guard counts(entry.observation.occurred), case .attempt(let attempt) = entry.observation.body, items.contains(attempt.cardID ?? attempt.itemID),
                      check.allowsHelp ? attempt.response.isCorrect : attempt.response.isIndependentSuccess else { return nil }
                return attempt.cardID ?? attempt.itemID
            })
            available = check.needed
        }
        return GoalProgress(done: min(right.count, check.needed), needed: check.needed, missing: max(0, check.needed - available))
    }

    /// Whether working on a goal means something the student has not met yet.
    func addsNewWork(_ check: PrepGoal.Check) -> Bool {
        switch GoalPlace(rawValue: check.place) {
        case .topic, .lesson, nil: return true
        case .missedQuestions, .factCards: return false
        case .aminoAcids:
            let met = Set(history.entries.compactMap { entry in if case .attempt(let attempt) = entry.observation.body { attempt.cardID } else { nil } })
            return !met.isSuperset(of: check.items)
        }
    }

    func suggestedGoals() -> [PrepGoal] { goalRecord().map(suggestedGoals) ?? [] }

    func suggestedGoals(from record: GoalRecord) -> [PrepGoal] {
        let cards = cardGoal()
        var options: [GoalChoice: PrepGoal] = [:]
        options[.missedQuestions] = missedQuestionGoal(record.bank)
        options[.topic] = topicGoal(record)
        options[.factCards] = factGoal(record.facts)
        options[.startedLesson] = lessonGoal(started: true)
        options[.aminoAcidReview] = cards
        options[.newAminoAcids] = newCardGoal(except: Set(cards?.check?.items ?? []))
        options[.missedLessonQuestions] = mistakesGoal()
        if options[.startedLesson] == nil { options[.newLesson] = lessonGoal(started: false) }
        return GoalChoice.choose(from: options)
    }

    private func missedQuestionGoal(_ bank: QuestionBank) -> PrepGoal? {
        let due = bank.reviews(at: now()).filter(\.isDue).map(\.question.id)
        guard !due.isEmpty else { return nil }
        let needed = min(due.count, Self.questionLimit)
        return goal("Get \(needed) missed question\(needed == 1 ? "" : "s") right",
                    "\(due.count) \(due.count == 1 ? "was" : "were") due when this was set.", due, needed: needed, at: .missedQuestions)
    }

    private func topicGoal(_ record: GoalRecord) -> PrepGoal? {
        guard let syllabus = starter?.syllabus ?? factCards?.syllabus ?? CardLibrary.bundledSyllabus() else { return nil }
        let log = (try? store.mistakeLog()) ?? MistakeLog(), lastExam = log.loggedTopics.map(\.examDay).max()
        let strengths = TopicStrengths(syllabus: syllabus, curriculum: curriculum, history: history, bank: record.bank, facts: record.facts, mistakes: log)
        let left = record.bank.standings(at: now())
        let topic = GoalChoice.topic(from: strengths.toWorkOn.map { standing in
            .init(id: standing.id, name: standing.topic.name, unused: left[standing.id]?.unused ?? 0,
                  isFromLastExam: standing.lastExam != nil && standing.lastExam == lastExam)
        })
        guard let topic else { return nil }
        let needed = min(topic.unused, Self.topicLimit)
        return goal("Get \(needed) new question\(needed == 1 ? "" : "s") right on “\(topic.name)”",
                    topic.isFromLastExam ? "You logged a question on this from your practice exam on \(lastExam!.friendly)."
                        : "It was on your list of topics to work on when this was set.",
                    [], needed: needed, at: .topic(topic.id))
    }

    private func factGoal(_ facts: FactSchedule?) -> PrepGoal? {
        guard let due = facts?.typedCoreDue(at: now()), !due.isEmpty else { return nil }
        let needed = min(due.count, Self.cardLimit)
        return goal("Type \(needed) fact card\(needed == 1 ? "" : "s") right",
                    "\(due.count) core card\(due.count == 1 ? "" : "s") with typed answers \(due.count == 1 ? "was" : "were") due when this was set. The first try each day counts.",
                    due, needed: needed, at: .factCards)
    }

    private func goal(_ title: String, _ why: String, _ items: [String], needed: Int, allowsHelp: Bool = false, at place: GoalPlace) -> PrepGoal {
        PrepGoal(title: title, why: why, check: .init(
            since: now().millisecondsSince1970, items: items, needed: needed, allowsHelp: allowsHelp, place: place.rawValue))
    }

    /// Cards missed last time or due now, for the exercise with more of them.
    private func cardGoal() -> PrepGoal? {
        let moment = now()
        let options = [AminoAcidDeck.Exercise.structure, .code].map { exercise in
            let ids = Set((deck.questions[exercise] ?? []).map(\.id))
            let cards = queue.pending.filter { ids.contains($0.cardID) }
            let missed = cards.filter { $0.cardsUntilRetry != nil }.map(\.cardID)
            let due = cards.filter { $0.cardsUntilRetry == nil && $0.isReady(at: moment) }.map(\.cardID)
            return (exercise: exercise, missed: missed, due: due)
        }
        let best = options[1].missed.count + options[1].due.count > options[0].missed.count + options[0].due.count ? options[1] : options[0]
        let items = best.missed + best.due
        guard !items.isEmpty else { return nil }
        let needed = min(items.count, Self.cardLimit)
        var reasons: [String] = []
        if !best.missed.isEmpty { reasons.append("\(best.missed.count) missed last time") }
        if !best.due.isEmpty { reasons.append("\(best.due.count) due for review") }
        return goal("Get \(needed) amino acid \(best.exercise.cardNoun(needed)) right",
                    "When this was set: \(reasons.joined(separator: ", ")).", items, needed: needed, at: .aminoAcids(best.exercise))
    }

    /// Questions in a finished lesson with a wrong answer and no unassisted right answer since. Uses the lesson with the most.
    private func mistakesGoal() -> PrepGoal? {
        var missed: Set<String> = []
        for case .attempt(let attempt) in history.entries.map(\.observation.body) {
            if attempt.response.isError { missed.insert(attempt.itemID) } else if attempt.response.isIndependentSuccess { missed.remove(attempt.itemID) }
        }
        let solved = solvedItems
        var best: (lesson: Lesson, items: [String])?
        for lesson in Lesson.allCases where lesson.steps.allSatisfy({ solved.contains($0.id) }) {
            let items = lesson.steps.map(\.id).filter(missed.contains)
            if items.count > best?.items.count ?? 0 { best = (lesson, items) }
        }
        guard let best else { return nil }
        let count = best.items.count
        return goal("Retry \(count) \(best.lesson.title) question\(count == 1 ? "" : "s") without help",
                    "You missed \(count == 1 ? "it" : "them") before. If the lesson still shows your old answers, choose Start again first.",
                    best.items, needed: count, at: .lesson(best.lesson))
    }

    private func lessonGoal(started: Bool) -> PrepGoal? {
        let solved = solvedItems
        let tried = Set(history.entries.compactMap { entry -> String? in
            if case .attempt(let attempt) = entry.observation.body { attempt.itemID } else { nil }
        })
        guard let lesson = Lesson.allCases.first(where: { lesson in
            !lesson.steps.allSatisfy { solved.contains($0.id) } && lesson.steps.contains { tried.contains($0.id) } == started
        }) else { return nil }
        let items = lesson.steps.map(\.id).filter { !solved.contains($0) }
        let total = lesson.steps.count
        return goal("\(started ? "Finish" : "Work through") the \(lesson.title) lesson",
                    started ? "\(total - items.count) of \(total) questions were answered correctly when this was set. Hints are fine."
                        : "You had not answered its \(total) questions when this was set. Hints are fine.",
                    items, needed: items.count, allowsHelp: true, at: .lesson(lesson))
    }

    /// Cards the milestone still needs: structures first, then codes.
    private func newCardGoal(except taken: Set<String>) -> PrepGoal? {
        for exercise in [AminoAcidDeck.Exercise.structure, .code] {
            let known = knownCards(exercise)
            let all = (deck.questions[exercise] ?? []).map(\.id)
            let items = all.filter { !known.contains($0) && !taken.contains($0) }
            guard !items.isEmpty else { continue }
            let needed = min(items.count, Self.newCardLimit)
            return goal("Recall \(needed) \(known.isEmpty ? "" : "more ")amino acid \(exercise.cardNoun(needed))",
                        "\(known.isEmpty ? "None" : "\(known.count)") of the \(all.count) had been recalled when this was set.",
                        items, needed: needed, at: .aminoAcids(exercise))
        }
        return nil
    }

    /// Cards whose latest answer was right, without help, as `milestone` counts them.
    private func knownCards(_ exercise: AminoAcidDeck.Exercise) -> Set<String> {
        let ids = Set((deck.questions[exercise] ?? []).map(\.id))
        var known: Set<String> = []
        for case .attempt(let attempt) in history.entries.map(\.observation.body) {
            guard let card = attempt.cardID, ids.contains(card) else { continue }
            if attempt.response.isIndependentSuccess { known.insert(card) } else { known.remove(card) }
        }
        return known
    }

    /// Questions ever answered correctly, with or without help.
    private var solvedItems: Set<String> {
        Set(history.entries.compactMap { entry in
            if case .attempt(let attempt) = entry.observation.body, attempt.response.isCorrect { attempt.itemID } else { nil }
        })
    }
}

// MARK: What to do about one

extension ExamPlanModel {
    /// One button, or why there is none now.
    struct GoalStep {
        var title: String?
        var note: String?
        var run: (Navigation) -> Void = { _ in }
    }

    func step(for goal: PrepGoal, in exam: PracticeExam) -> GoalStep {
        guard let check = goal.check else { return GoalStep() }
        let progress = progress(of: goal, in: exam), place = GoalPlace(rawValue: check.place)
        let gone = place == .factCards ? "hidden, skipped or withdrawn" : "hidden or withdrawn"
        if progress.isClosed { return GoalStep(note: "Nothing is left to answer here. What this needed was \(gone).") }
        if progress.isDone { return GoalStep(note: progress.done < progress.needed ? "The rest were \(gone)." : nil) }
        guard let place else { return GoalStep(note: "This goal is from another version of Dendrite.") }
        if isRestDay, study.addsNewWork(check) {
            return GoalStep(note: plan.exams.contains { $0.day == today } ? "Nothing new today, because you have a practice exam." : "Nothing new today, so you can go over yesterday’s practice exam.")
        }
        switch place {
        case .lesson(let lesson): return GoalStep(title: "Open the lesson") { $0.open(lesson) }
        case .aminoAcids(let exercise): return GoalStep(title: "Practice amino acids") { $0.practice(exercise) }
        case .factCards: return factStep(check)
        case .missedQuestions, .topic: return sessionStep(place, check)
        }
    }

    private func factStep(_ check: PrepGoal.Check) -> GoalStep {
        guard let facts, let schedule = facts.schedule else { return GoalStep(note: "Fact cards can’t be read right now.") }
        let due = Set(schedule.typedCoreDue(at: study.now()))
        return due.isDisjoint(with: check.items) ? GoalStep(note: "The rest come back on a later day.") : GoalStep(title: "Practice fact cards") { $0.practiceFacts() }
    }

    private func sessionStep(_ place: GoalPlace, _ check: PrepGoal.Check) -> GoalStep {
        guard let sessions else { return GoalStep() }
        let topicID = if case .topic(let id) = place { id } else { PracticeSession.allTopics }
        // Only one session can be open.
        if let open = sessions.session, open.ended == nil {
            let isThis = open.topicID == topicID
            return GoalStep(title: isThis ? "Resume" : "Finish your open session", note: isThis ? nil : "You have a session open on \(sessions.name(of: open.topicID)).") { $0.openPractice() }
        }
        let later = "The rest come back tomorrow."
        guard case .topic = place else {
            let items = Set(check.items)
            guard sessions.bank.reviews(at: study.now()).contains(where: { $0.isDue && items.contains($0.question.id) }) else { return GoalStep(note: later) }
            return GoalStep(title: "Review missed questions") { sessions.startReview(); $0.openPractice() }
        }
        let left = sessions.bank.standing(topicID, at: study.now())
        guard left.unused + left.due > 0 else { return GoalStep(note: later) }
        return GoalStep(title: "Practice this topic") { sessions.suggest(topicID); $0.openPractice() }
    }
}

private extension AttemptResponse {
    /// Right, with or without help.
    var isCorrect: Bool { if case .answered(_, isCorrect: true, _) = self { true } else { false } }
}

private extension AminoAcidDeck.Exercise {
    func cardNoun(_ count: Int) -> String { (self == .code ? "code" : "structure") + (count == 1 ? "" : "s") }
}
