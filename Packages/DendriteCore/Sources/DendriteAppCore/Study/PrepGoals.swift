import DendriteCore
import Foundation

/// Where a goal is worked on. The raw value is saved with the goal, so never change one.
public enum GoalPlace: RawRepresentable, Equatable {
    case lesson(Lesson), aminoAcids(AminoAcidDeck.Exercise)
    /// Session questions that were missed.
    case missedQuestions
    /// New session questions on one broad topic.
    case topic(String)
    /// Cards that were due. Saved goals call them fact cards, which they were at first.
    case dueCards

    private static let topicPrefix = "topic."

    public init?(rawValue: String) {
        if let lesson = Lesson(rawValue: rawValue) {
            self = .lesson(lesson)
        } else if let exercise = AminoAcidDeck.Exercise(rawValue: rawValue) {
            self = .aminoAcids(exercise)
        } else if rawValue == Self.missedQuestions.rawValue {
            self = .missedQuestions
        } else if rawValue == Self.dueCards.rawValue {
            self = .dueCards
        } else if rawValue.hasPrefix(Self.topicPrefix) {
            self = .topic(String(rawValue.dropFirst(Self.topicPrefix.count)))
        } else {
            return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .lesson(let lesson): lesson.rawValue
        case .aminoAcids(let exercise): exercise.rawValue
        case .missedQuestions: "questions.missed"
        case .topic(let id): Self.topicPrefix + id
        case .dueCards: "facts.due"
        }
    }
}

/// Which goals to suggest. docs/learning.md has the order in words.
public enum GoalChoice: CaseIterable {
    /// The most useful first.
    case missedQuestions, topic, dueCards, startedLesson, aminoAcidReview, newAminoAcids, missedLessonQuestions, newLesson

    public static let maximum = 3

    /// The first few that there is something to do for.
    public static func choose(from options: [GoalChoice: PrepGoal]) -> [PrepGoal] { Array(allCases.compactMap { options[$0] }.prefix(maximum)) }

    public struct Topic: Equatable {
        public let id, name: String
        /// Questions never used.
        public let unused: Int
        /// Still open from the latest exam with logged topics.
        public let isFromLastExam: Bool
    }

    /// `topics` are those to work on, in the order Progress lists them. One without a new question is left to the missed questions.
    public static func topic(from topics: [Topic]) -> Topic? {
        let ready = topics.filter { $0.unused > 0 }
        return ready.first(where: \.isFromLastExam) ?? ready.first
    }
}

/// Answers to session questions and cards. Lesson answers are in the study history.
public struct GoalRecord {
    /// `nil` when the saved answers cannot be read.
    public var bank: QuestionBank?
    public var schedule: CardSchedule?
    /// Goals are suggested once, so they wait until everything can be read.
    public var isReadable: Bool { bank != nil && schedule != nil }
}

/// What a goal's cards or questions have come to.
public struct GoalState {
    public enum Reason: CaseIterable { case hidden, settled, afterExam }
    public var right: Set<String>
    /// Not right yet, and they can still count.
    public var open: Set<String>
    /// Why the others cannot.
    public var reasons: Set<Reason> = []
}

/// Prep goals worked out from saved answers. A logged lesson is exposure only, so it never suggests or completes one.
extension StudyModel {
    private static let cardLimit = 10, newCardLimit = 5, questionLimit = 10
    /// Fewer than the five questions a topic ships with, so a miss doesn't put the goal out of reach.
    private static let topicLimit = 3

    public struct GoalProgress: Equatable {
        public var done: Int
        public var needed: Int
        /// How many of `needed` are out of reach. `GoalState.reasons` says why.
        public var missing = 0
        /// It was finished before, whatever has changed since.
        public var wasFinished = false
        /// The saved answers cannot be read, so `done` means nothing.
        public var isUnreadable = false
        public var isDone: Bool { wasFinished || done > 0 && done >= needed - missing }
        /// Nothing is left to answer, and nothing was.
        public var isClosed: Bool { !wasFinished && missing >= needed }

        public init(done: Int, needed: Int, missing: Int = 0, wasFinished: Bool = false, isUnreadable: Bool = false) {
            self.done = done
            self.needed = needed
            self.missing = missing
            self.wasFinished = wasFinished
            self.isUnreadable = isUnreadable
        }
    }

    public func goalRecord() -> GoalRecord {
        GoalRecord(bank: (try? bankSnapshot()).map { QuestionBank($0, discussed: discussed) }, schedule: (try? store.facts()).map { CardSchedule(cards: cards, record: $0, history: history, discussed: discussed) })
    }

    /// Different items answered correctly since the goal was set, up to and including the exam day.
    /// Reads the saved answers if `record` is `nil`.
    public func progress(of goal: PrepGoal, before day: LocalDay, in record: GoalRecord? = nil) -> GoalProgress {
        guard let check = goal.check else { return GoalProgress(done: goal.isTicked ? 1 : 0, needed: 1) }
        guard let state = goalState(check, before: day, in: record) else { return GoalProgress(done: 0, needed: check.needed, wasFinished: goal.isTicked, isUnreadable: true) }
        // Once the exam is over, time alone must not finish a goal.
        let isOver = now().localDay > day
        return GoalProgress(done: min(state.right.count, check.needed), needed: check.needed,
                            missing: isOver ? 0 : max(0, check.needed - state.right.count - state.open.count),
                            wasFinished: goal.isTicked && (isOver || goal.isLowered != true))
    }

    /// `nil` if the answers it needs cannot be read.
    public func goalState(_ check: PrepGoal.Check, before day: LocalDay, in record: GoalRecord? = nil) -> GoalState? {
        let counts = { (moment: StudyMoment) in moment.millisecondsSince1970 >= check.since && moment.localDay <= day }
        let items = Set(check.items)
        switch GoalPlace(rawValue: check.place) {
        case .missedQuestions:
            guard let bank = (record ?? goalRecord()).bank else { return nil }
            return questionState(items, bank, counts)
        case .topic(let id):
            guard let bank = (record ?? goalRecord()).bank else { return nil }
            // Only questions that were new then or came later, so a review of missed ones doesn't complete two goals.
            let used = bank.used { $0.millisecondsSince1970 < check.since }
            let later = bank.record.questions.filter { $0.topicID == id && !$0.isRetired && !used.contains($0.id) }.map(\.id)
            // Right answers to passage questions an update has withdrawn since keep counting.
            let withdrawn = bank.answeredRight(where: counts).filter { bank.record.withdrawn[$0]?.topic == id && !used.contains($0) }
            return questionState(items.union(later).union(withdrawn), bank, counts)
        case .dueCards:
            guard let facts = (record ?? goalRecord()).schedule else { return nil }
            var state = GoalState(right: facts.answeredRight(where: counts).intersection(items), open: [])
            let (now, pending) = (now(), Dictionary(facts.pending.map { ($0.cardID, $0) }) { first, _ in first })
            for id in items.subtracting(state.right) {
                guard let review = pending[id] else { state.reasons.insert(.hidden); continue }
                // "I was right", or a right answer too soon to count, can move a card past the exam. A miss never makes a goal easier.
                if !review.followsMiss, now.localDay.adding(days: review.daysUntilDue(at: now)) > day { state.reasons.insert(.afterExam) } else { state.open.insert(id) }
            }
            return state
        case .lesson, .aminoAcids, nil:
            let right = Set(history.entries.compactMap { entry -> String? in
                guard counts(entry.observation.occurred), case .attempt(let attempt) = entry.observation.body, items.contains(attempt.cardID ?? attempt.itemID),
                      check.allowsHelp ? attempt.response.isCorrect : attempt.response.isIndependentSuccess && !isAfterSeeing(attempt, at: entry.observation.occurred) else { return nil }
                return attempt.cardID ?? attempt.itemID
            })
            return GoalState(right: right, open: items.subtracting(right))
        }
    }

    private func questionState(_ items: Set<String>, _ bank: QuestionBank, _ counts: (StudyMoment) -> Bool) -> GoalState {
        let right = bank.answeredRight(where: counts).intersection(items), left = items.subtracting(right)
        let open = left.intersection(bank.unsettled.map(\.id))
        // One that is neither open nor hidden is settled: its key was corrected, or the iPad's clock was wrong at the time.
        return GoalState(right: right, open: open, reasons: Set(left.subtracting(open).map { bank.question($0) == nil ? .hidden : .settled }))
    }

    /// Whether working on a goal means something the student has not met yet.
    public func addsNewWork(_ check: PrepGoal.Check) -> Bool {
        switch GoalPlace(rawValue: check.place) {
        case .topic, nil: return true
        case .missedQuestions, .dueCards: return false
        case .aminoAcids, .lesson:
            let met = Set(history.entries.compactMap { entry in if case .attempt(let attempt) = entry.observation.body { attempt.cardID ?? attempt.itemID } else { nil } })
            return !met.isSuperset(of: check.items)
        }
    }

    /// As for an exam at the far end of the window.
    public func suggestedGoals() -> [PrepGoal] {
        let day = now().localDay.adding(days: ExamPlanModel.goalWindow)
        return suggestedGoals(from: goalRecord(), before: day, exams: [day])
    }

    /// `exams` are the days of every practice exam, which reviews are planned around.
    public func suggestedGoals(from record: GoalRecord, before day: LocalDay, exams: [LocalDay]) -> [PrepGoal] {
        guard record.isReadable, let bank = record.bank else { return [] }
        let cards = aminoAcidGoal(record.schedule)
        var options: [GoalChoice: PrepGoal] = [:]
        options[.missedQuestions] = missedQuestionGoal(bank)
        options[.topic] = topicGoal(bank, record.schedule)
        options[.dueCards] = record.schedule.flatMap { dueCardGoal($0, before: day, exams: exams) }
        options[.startedLesson] = lessonGoal(started: true)
        options[.aminoAcidReview] = cards
        options[.newAminoAcids] = newCardGoal(except: Set(cards?.check?.items ?? []))
        options[.missedLessonQuestions] = mistakesGoal()
        if options[.startedLesson] == nil { options[.newLesson] = lessonGoal(started: false) }
        return GoalChoice.choose(from: options)
    }

    private func missedQuestionGoal(_ bank: QuestionBank) -> PrepGoal? {
        let due = bank.reviews(at: now()).filter { $0.isDue && !$0.isCheck }.map(\.question.id)
        guard !due.isEmpty else { return nil }
        let needed = min(due.count, Self.questionLimit)
        return goal("Get \(needed) missed question\(needed == 1 ? "" : "s") right",
                    "\(due.count) \(due.count == 1 ? "was" : "were") due when this was set.", due, needed: needed, at: .missedQuestions)
    }

    private func topicGoal(_ bank: QuestionBank, _ cards: CardSchedule?) -> PrepGoal? {
        guard let syllabus = starter?.syllabus ?? factCards?.syllabus ?? CardLibrary.bundledSyllabus() else { return nil }
        let log = (try? store.mistakeLog()) ?? MistakeLog(), lastExam = log.loggedTopics.map(\.examDay).max()
        let strengths = TopicStrengths(syllabus: syllabus, curriculum: curriculum, history: history, bank: bank, cards: cards, mistakes: log, discussed: discussed)
        let left = bank.standings(at: now())
        let topic = GoalChoice.topic(from: strengths.toWorkOn.map { standing in
            .init(id: standing.id, name: standing.topic.name, unused: left[standing.id]?.unused ?? 0,
                  isFromLastExam: standing.lastExam != nil && standing.lastExam == lastExam)
        })
        guard let topic else { return nil }
        let needed = min(topic.unused, Self.topicLimit), used = bank.used { _ in true }
        return goal("Get \(needed) new question\(needed == 1 ? "" : "s") right on “\(topic.name)”",
                    topic.isFromLastExam ? "You logged a question on this from your practice exam on \(lastExam!.friendly)."
                        : "It was on your list of topics to work on when this was set.",
                    bank.questions.filter { $0.topicID == topic.id && !used.contains($0.id) }.map(\.id), needed: needed, at: .topic(topic.id))
    }

    /// From the cards the daily time is expected to reach by the exam.
    private func dueCardGoal(_ cards: CardSchedule, before day: LocalDay, exams: [LocalDay]) -> PrepGoal? {
        let due = cards.typedDue(at: now())
        guard !due.isEmpty else { return nil }
        let days = RecallPlan.reviewDays(cards, self, exams: exams), left = day.days(since: now().localDay)
        let expected = due.filter { days[$0].map { $0 <= left } ?? false }
        guard !expected.isEmpty else { return nil }
        let needed = min(expected.count, Self.cardLimit)
        return goal("Get \(needed) due card\(needed == 1 ? "" : "s") right",
                    "\(due.count) fact and functional group card\(due.count == 1 ? "" : "s") with typed answers \(due.count == 1 ? "was" : "were") due when this was set. The first try each day counts.",
                    expected, needed: needed, at: .dueCards)
    }

    private func goal(_ title: String, _ why: String, _ items: [String], needed: Int, allowsHelp: Bool = false, at place: GoalPlace) -> PrepGoal {
        PrepGoal(title: title, why: why, check: .init(
            since: now().millisecondsSince1970, items: items, needed: needed, allowsHelp: allowsHelp, place: place.rawValue))
    }

    /// Cards missed last time or due now, for the exercise with more of them.
    private func aminoAcidGoal(_ schedule: CardSchedule?) -> PrepGoal? {
        let moment = now()
        let options = [AminoAcidDeck.Exercise.structure, .code].map { exercise in
            let ids = Set((deck.questions[exercise] ?? []).map(\.id))
            let cards = (schedule?.queue.pending ?? []).filter { ids.contains($0.cardID) }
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
        for observation in history.entries.map(\.observation) {
            guard case .attempt(let attempt) = observation.body, !isAfterSeeing(attempt, at: observation.occurred) else { continue }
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
        for observation in history.entries.map(\.observation) {
            guard case .attempt(let attempt) = observation.body, let card = attempt.cardID, ids.contains(card), !isAfterSeeing(attempt, at: observation.occurred) else { continue }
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
    public struct GoalStep {
        public var title: String?
        public var note: String?
        public var run: (Navigation) -> Void = { _ in }
    }

    public static let unreadableNote = "Your saved answers can’t be read right now, so this can’t be counted. Close Dendrite and open it again."

    public func step(for goal: PrepGoal, in exam: PracticeExam) -> GoalStep {
        guard let check = goal.check else { return GoalStep() }
        let progress = progress(of: goal, in: exam), place = GoalPlace(rawValue: check.place)
        if progress.isUnreadable { return GoalStep(note: progress.isDone ? nil : Self.unreadableNote) }
        guard let state = study.goalState(check, before: exam.day, in: record) else { return GoalStep() }
        let isOne = check.items.count == 1, why = Self.phrase(state.reasons, place, isOne: progress.isClosed && isOne)
        if progress.isClosed { return GoalStep(note: "Nothing is left to do for this goal. Its \(place == .dueCards ? "card" : "question")\(isOne ? "" : "s") \(why).") }
        if progress.isDone { return GoalStep(note: progress.missing > 0 && progress.done < progress.needed ? "The rest \(why)." : nil) }
        guard let place else { return GoalStep(note: "This goal is from another version of Dendrite.") }
        if isRestDay, study.addsNewWork(check) {
            return GoalStep(note: plan.exams.contains { $0.day == today } ? "Nothing new today, because you have a practice exam." : "Nothing new today, so you can go over yesterday’s practice exam.")
        }
        var step = switch place {
        case .lesson(let lesson): GoalStep(title: "Open the lesson") { $0.open(lesson) }
        case .aminoAcids(let exercise): GoalStep(title: "Practice amino acids") { $0.openTopic(AminoAcidDeck.topicID, exercise.recall) }
        case .dueCards: dueCardStep(state.open, exam.day)
        case .missedQuestions, .topic: sessionStep(place, state.open, exam.day)
        }
        if progress.missing > 0 { step.note = ["\(progress.needed - progress.missing) is enough now. Some \(why).", step.note].compactMap { $0 }.joined(separator: " ") }
        return step
    }

    private static func phrase(_ reasons: Set<GoalState.Reason>, _ place: GoalPlace?, isOne: Bool) -> String {
        GoalState.Reason.allCases.filter(reasons.contains).map { reason in
            switch reason {
            case .hidden: (isOne ? "was " : "were ") + (place == .dueCards ? "hidden, skipped or withdrawn" : "hidden or withdrawn")
            case .settled: "no longer need\(isOne ? "s" : "") an answer"
            case .afterExam: "\(isOne ? "isn’t" : "aren’t") due again until after the exam"
            }
        }.joined(separator: ", or ")
    }

    private func dueCardStep(_ open: Set<String>, _ day: LocalDay) -> GoalStep {
        guard let recall, let schedule = recall.schedule, let offer = recall.offer else { return GoalStep(note: Self.unreadableNote) }
        let now = study.now(), pending = schedule.pending.filter { open.contains($0.cardID) }
        let due = pending.filter { $0.daysUntilDue(at: now) == 0 }.map(\.cardID), fresh = due.filter { schedule.isFresh($0, at: now) }
        if !Set(fresh).isDisjoint(with: offer.due) { return GoalStep(title: "Open today’s review") { $0.openReview() } }
        if !fresh.isEmpty { return GoalStep(note: "The rest are waiting, because today’s reviews are full. They come up on a later day, or when you ask for more in Recall.") }
        if !due.isEmpty {
            let isAhead = due.contains { schedule.lastReviewed($0)!.millisecondsSince1970 > now.millisecondsSince1970 }
            return GoalStep(note: isAhead ? "The iPad’s date or time is earlier than your last answers, so new ones don’t count yet." : "You saw the rest a few hours ago. They count again later today.")
        }
        let days = pending.map { $0.daysUntilDue(at: now) }
        if days.allSatisfy({ now.localDay.adding(days: $0) > day }) { return GoalStep(note: "The rest come back after the exam.") }
        if days.allSatisfy({ $0 == 1 }) { return GoalStep(note: "The rest come back tomorrow.") }
        return GoalStep(note: "The rest come back \(days.allSatisfy { now.localDay.adding(days: $0) >= day } ? "on the day of the exam" : "on a later day").")
    }

    private func sessionStep(_ place: GoalPlace, _ open: Set<String>, _ day: LocalDay) -> GoalStep {
        guard let sessions else { return GoalStep() }
        // Missed today, so they come back on a later day.
        let waiting = sessions.bank.reviews(at: study.now()).filter { !$0.isDue }.map(\.question.id)
        guard !open.subtracting(waiting).isEmpty else { return GoalStep(note: today >= day ? "The rest come back tomorrow, after the exam." : "The rest come back tomorrow.") }
        let topicID = if case .topic(let id) = place { id } else { PracticeSession.allTopics }
        // Only one session can be open.
        if let session = sessions.session, session.ended == nil {
            let isThis = session.topicID == topicID
            return GoalStep(title: isThis ? "Resume" : "Finish your open session", note: isThis ? nil : "You have a session open on \(sessions.name(of: session.topicID)).") { $0.openPractice() }
        }
        if place == .missedQuestions { return GoalStep(title: "Review questions") { sessions.startReview(); $0.openPractice() } }
        return GoalStep(title: "Practice this topic") { sessions.suggest(topicID); $0.openPractice() }
    }
}

private extension AttemptResponse {
    /// Right, with or without help.
    var isCorrect: Bool { if case .answered(_, isCorrect: true, _) = self { true } else { false } }
}

extension AminoAcidDeck.Exercise {
    public var recall: RecallExercise {
        switch self {
        case .structure: .name
        case .code: .code
        case .drawing: .draw
        }
    }
}

private extension AminoAcidDeck.Exercise {
    func cardNoun(_ count: Int) -> String { (self == .code ? "code" : "structure") + (count == 1 ? "" : "s") }
}
