import DendriteCore
import Foundation

/// Prep goals worked out from saved answers. Logged lessons are exposure only, so they are never used here.
extension StudyModel {
    static let maximumGoals = 3
    private static let cardLimit = 10, newCardLimit = 5

    struct GoalProgress: Equatable {
        var done: Int
        var needed: Int
        var isDone: Bool { done >= needed }
    }

    /// Different items answered correctly since the goal was set, up to and including the exam day.
    func progress(of goal: PrepGoal, before day: LocalDay) -> GoalProgress {
        guard let check = goal.check else { return GoalProgress(done: goal.isTicked ? 1 : 0, needed: 1) }
        let items = Set(check.items)
        var right: Set<String> = []
        for entry in history.entries {
            let moment = entry.observation.occurred
            guard moment.millisecondsSince1970 >= check.since, moment.localDay <= day,
                  case .attempt(let attempt) = entry.observation.body, items.contains(attempt.cardID ?? attempt.itemID),
                  check.allowsHelp ? attempt.response.isCorrect : attempt.response.isIndependentSuccess else { continue }
            right.insert(attempt.cardID ?? attempt.itemID)
        }
        return GoalProgress(done: min(right.count, check.needed), needed: check.needed)
    }

    /// At most three, most useful first: cards to review, missed lesson questions, a started lesson, new cards, a new lesson.
    func suggestedGoals() -> [PrepGoal] {
        let cards = cardGoal()
        let started = lessonGoal(started: true)
        let goals = [cards, mistakesGoal(), started, newCardGoal(except: Set(cards?.check?.items ?? [])),
                     started == nil ? lessonGoal(started: false) : nil]
        return Array(goals.compactMap { $0 }.prefix(Self.maximumGoals))
    }

    private func goal(_ title: String, _ why: String, _ items: [String], needed: Int, allowsHelp: Bool = false, at place: String) -> PrepGoal {
        PrepGoal(title: title, why: why, check: .init(
            since: now().millisecondsSince1970, items: items, needed: needed, allowsHelp: allowsHelp, place: place))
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
                    "When this was set: \(reasons.joined(separator: ", ")).", items, needed: needed, at: best.exercise.rawValue)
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
                    best.items, needed: count, at: best.lesson.rawValue)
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
                    items, needed: items.count, allowsHelp: true, at: lesson.rawValue)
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
                        items, needed: needed, at: exercise.rawValue)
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

private extension AttemptResponse {
    /// Right, with or without help.
    var isCorrect: Bool { if case .answered(_, isCorrect: true, _) = self { true } else { false } }
}

private extension AminoAcidDeck.Exercise {
    func cardNoun(_ count: Int) -> String { (self == .code ? "code" : "structure") + (count == 1 ? "" : "s") }
}
