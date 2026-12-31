import DendriteCore
import Foundation
import Observation

/// One typed exercise: which card is showing, what was typed and how it was marked.
@MainActor @Observable
final class RecallModel {
    struct Result: Equatable {
        let isCorrect: Bool
        let wasRevealed: Bool
        /// The amino acid the student named instead.
        let confusedWith: AminoAcidDeck.AminoAcid?
        let contrast: String?
        /// The right spelling, when a small mistake was overlooked.
        var spelling: String?
    }

    let exercise: AminoAcidDeck.Exercise
    private let study: StudyModel
    private let questions: [AminoAcidDeck.Question]
    private(set) var question: AminoAcidDeck.Question?
    private(set) var result: Result?
    /// Asks for another try when the text was not an answer. Nothing is recorded.
    private(set) var hint: String?
    /// Why this card is showing. Set before the answer, which changes the schedule.
    private(set) var reason: String?
    var text = "" { didSet { if text != oldValue { hint = nil } } }
    /// Cards left in extra practice, which the student starts when nothing is due.
    private var extra: [AminoAcidDeck.Question] = []

    init(_ exercise: AminoAcidDeck.Exercise, study: StudyModel) {
        self.exercise = exercise
        self.study = study
        questions = study.deck.questions[exercise] ?? []
        advance()
    }

    var aminoAcid: AminoAcidDeck.AminoAcid? { question.flatMap { study.deck.aminoAcid($0.aminoAcidID) } }
    var remaining: Int { extra.isEmpty ? study.readyCount(exercise) : extra.count + (result == nil ? 1 : 0) }
    /// Missed cards that are waiting for others to come first.
    var waitingForRetry: [AminoAcidDeck.Question] {
        let waiting = Set(study.queue.pending.filter { $0.cardsUntilRetry != nil }.map(\.cardID))
        return questions.filter { waiting.contains($0.id) }
    }
    var nextDueDay: LocalDay? {
        let (ids, now) = (Set(questions.map(\.id)), study.now())
        return study.queue.pending.filter { ids.contains($0.cardID) }.map { $0.daysUntilDue(at: now) }.min().map(now.localDay.adding)
    }

    func check() {
        guard let question, let aminoAcid, result == nil else { return }
        guard let named = study.deck.recognized(text, for: question) else {
            hint = question.asksForCode
                ? "Type one letter that stands for an amino acid."
                : "That isn’t one of the 20 full names. Check the spelling. This didn’t count."
            return
        }
        let attempt = question.item.grade(.answer(text.trimmingCharacters(in: .whitespacesAndNewlines)), reading: named.answer)
        guard study.record(attempt, topicID: question.card.topicID) else { return }
        let isCorrect = attempt.response.isIndependentSuccess
        let other = isCorrect ? nil : named.aminoAcid
        result = Result(isCorrect: isCorrect, wasRevealed: false, confusedWith: other,
                        contrast: study.deck.contrast(for: aminoAcid.id, confusedWith: other?.id),
                        spelling: isCorrect && !named.isExact ? named.answer.lowercased() : nil)
    }

    /// Showing the answer is never counted as knowing it.
    func reveal() {
        guard let question, let aminoAcid, result == nil,
              study.record(question.item.grade(.reveal), topicID: question.card.topicID) else { return }
        result = Result(isCorrect: false, wasRevealed: true, confusedWith: nil, contrast: study.deck.contrast(for: aminoAcid.id))
    }

    func advance() {
        (result, hint, text) = (nil, nil, "")
        if !extra.isEmpty {
            question = extra.removeFirst()
        } else {
            let next = study.queue.nextCard(at: study.now(), from: questions.map(\.id))
            question = questions.first { $0.id == next }
        }
        explain()
    }

    private func explain() { reason = question.map { study.reviewReason(for: $0.id) } }

    /// Picks up cards that became due while the app was away. Never replaces a card in progress.
    func refresh() {
        if question == nil { advance() } else if result == nil { explain() }
    }

    func retryMissed() { practice(waitingForRetry) }
    func practiceAll() { practice(questions.shuffled()) }
    private func practice(_ cards: [AminoAcidDeck.Question]) {
        guard !cards.isEmpty else { return }
        extra = cards
        advance()
    }
}

/// Side chain drawing. The student compares and rates it; nothing is graded automatically.
@MainActor @Observable
final class DrawingModel {
    private let study: StudyModel
    private(set) var aminoAcid: AminoAcidDeck.AminoAcid?
    private(set) var isRevealed = false
    /// What is left in this round, saved so a relaunch resumes it.
    private var queue: [AminoAcidDeck.AminoAcid] {
        didSet { if study.generation == generation { study.save(Self.roundKey, queue.map(\.id)) } }
    }
    private let generation: Int
    private static let roundKey = "draw.round"
    /// Changes with every rating, so the pad starts blank even when the same amino acid comes back at once.
    private(set) var attempt = 0

    init(study: StudyModel) {
        self.study = study
        generation = study.generation
        if let saved: [String] = study.load(Self.roundKey) {
            queue = saved.compactMap(study.deck.aminoAcid)
        } else {
            queue = study.deck.aminoAcids
        }
        aminoAcid = queue.first
    }

    var remaining: Int { queue.count }
    var inkKey: String? { aminoAcid.map { "ink.draw.\($0.id)" } }

    func reveal() { isRevealed = true }

    func rate(_ grade: SelfGrade) {
        guard isRevealed, let current = aminoAcid, study.recordDrawing(current, grade: grade) else { return }
        study.save(inkKey!, nil as Data?)
        queue = Array(queue.dropFirst()) + (grade == .matched ? [] : [current])
        attempt += 1
        aminoAcid = queue.first
        isRevealed = false
    }

    func startAgain() {
        queue = study.deck.aminoAcids
        aminoAcid = queue.first
        isRevealed = false
    }
}
