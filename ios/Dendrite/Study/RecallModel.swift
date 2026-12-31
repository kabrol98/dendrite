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
/// The ratings decide what comes next: due and missed drawings, then ones never drawn, then extra practice.
@MainActor @Observable
final class DrawingModel {
    private let study: StudyModel
    private(set) var aminoAcid: AminoAcidDeck.AminoAcid?
    private(set) var isRevealed = false
    /// Why this drawing is showing. Set before the rating, which changes the schedule.
    private(set) var reason: String?
    /// Drawings left in extra practice, which the student starts when nothing is due. Saved so a relaunch resumes it.
    private var extra: [AminoAcidDeck.AminoAcid] {
        didSet { if study.generation == generation { study.save(Self.extraKey, extra.map(\.id)) } }
    }
    /// What the counts and the order are worked out for, so that they always agree. `refresh` moves it on.
    private var moment: StudyMoment
    private let generation: Int
    private static let extraKey = "draw.extra"
    /// Up to version 0.1.1: everything left in the round, whatever its rating.
    private static let oldRoundKey = "draw.round"
    /// Changes with every new drawing, so the pad starts blank even when the same amino acid comes back at once.
    /// A pad from an earlier attempt must not save: its drawing was rated, or left blank.
    private(set) var attempt = 0
    /// What the pad last reported. Saved ink can be missing during the first stroke, or if saving it failed.
    @ObservationIgnored var padHasInk = false

    init(study: StudyModel) {
        self.study = study
        generation = study.generation
        moment = study.now()
        if let saved: [String] = study.load(Self.extraKey) {
            extra = saved.compactMap(study.deck.aminoAcid)
        } else {
            // The schedule already brings back what was never drawn, partly right or missed. Only a repeat round
            // could hold drawings last rated "Got it", so those are what is left of one.
            let old: [String] = study.load(Self.oldRoundKey) ?? []
            let grades = study.drawingGrades
            extra = old.compactMap(study.deck.aminoAcid).filter { grades[$0.drawingItemID] == .matched }
        }
        // Ink is erased by the rating, so what still has some was being drawn. It goes first, whatever became due since.
        if let unfinished = study.deck.aminoAcids.first(where: { (study.load(Self.inkKey($0)) as Data?) != nil }) {
            aminoAcid = unfinished
            keepCurrent()
        } else {
            advance()
        }
    }

    private static func inkKey(_ aminoAcid: AminoAcidDeck.AminoAcid) -> String { "ink.draw.\(aminoAcid.id)" }
    var inkKey: String? { aminoAcid.map(Self.inkKey) }

    /// Due, missed or never drawn, in deck order.
    private var offered: [AminoAcidDeck.AminoAcid] {
        let ids = Set(study.drawingQueue.offeredCardIDs(at: moment, from: study.deck.aminoAcids.map(\.drawingItemID)))
        return study.deck.aminoAcids.filter { ids.contains($0.drawingItemID) }
    }
    var readyCount: Int { offered.count }
    var extraCount: Int { Set(extra).subtracting(offered).count }
    /// The count on Today and in Recall.
    var status: String {
        let parts = [readyCount > 0 ? "\(readyCount) to draw" : nil, extraCount > 0 ? "\(extraCount) extra" : nil].compactMap { $0 }
        return parts.isEmpty ? "Nothing due" : parts.joined(separator: ", ")
    }
    /// Missed drawings that are waiting for others to come first.
    var waitingForRetry: [AminoAcidDeck.AminoAcid] {
        let waiting = Set(study.drawingQueue.pending.filter { $0.cardsUntilRetry != nil }.map(\.cardID))
        return study.deck.aminoAcids.filter { waiting.contains($0.drawingItemID) }
    }
    var nextDueDay: LocalDay? {
        study.drawingQueue.pending.map { $0.daysUntilDue(at: moment) }.min().map(moment.localDay.adding)
    }

    func reveal() { isRevealed = true }

    func rate(_ grade: SelfGrade) {
        guard isRevealed, let current = aminoAcid, study.recordDrawing(current, grade: grade) else { return }
        study.save(Self.inkKey(current), nil as Data?)
        extra = extra.filter { $0 != current }
        advance()
    }

    private func advance() {
        moment = study.now()
        show(next)
    }

    private func show(_ next: AminoAcidDeck.AminoAcid?) {
        attempt += 1
        (aminoAcid, isRevealed, padHasInk) = (next, false, false)
        explain()
    }

    private var next: AminoAcidDeck.AminoAcid? {
        let next = study.drawingQueue.nextCard(at: moment, from: study.deck.aminoAcids.map(\.drawingItemID))
        // A missed drawing keeps waiting for three others while there are any.
        let waiting = waitingForRetry
        return study.deck.aminoAcids.first { $0.drawingItemID == next } ?? extra.first { !waiting.contains($0) } ?? extra.first
    }

    /// Counts the drawing in progress as extra when it is not due, as after travel to an earlier day.
    private func keepCurrent() {
        if let aminoAcid, !offered.contains(aminoAcid), !extra.contains(aminoAcid) { extra.insert(aminoAcid, at: 0) }
        if !isRevealed { explain() }
    }

    private var isInProgress: Bool {
        isRevealed || padHasInk || inkKey.flatMap { study.load($0) as Data? } != nil
    }

    private func explain() { reason = aminoAcid.map { study.reviewReason(forDrawing: $0) } }

    /// Follows the schedule after time has passed or the time zone changed. Never replaces a drawing in progress.
    func refresh() {
        moment = study.now()
        let next = next
        // The same drawing keeps its pad, so cleared ink can still be brought back with Undo.
        if isInProgress || next == aminoAcid { keepCurrent() } else { show(next) }
    }

    func retryMissed() { practice(waitingForRetry) }
    func practiceAll() { practice(study.deck.aminoAcids) }
    private func practice(_ drawings: [AminoAcidDeck.AminoAcid]) {
        extra = drawings
        advance()
    }
}
