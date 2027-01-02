import DendriteCore
import Foundation
import Observation

/// What the screen of one question needs, whether it stands alone or belongs to a passage.
@MainActor public protocol QuestionAnswering: AnyObject {
    /// The option selected but not checked yet.
    var picked: String? { get }
    var notice: PracticeModel.Notice? { get }
    func pick(_ optionID: String)
    func check()
    func showHint()
    func next()
    func hide(_ questionID: String)
    func undoHide()
}

/// One science passage at a time: choosing, its questions and the results. Every step is saved as it happens, so a relaunch returns
/// to the same question and the same place in the passage.
@MainActor @Observable
public final class PassageModel: QuestionAnswering {
    public enum Screen: Equatable, Sendable { case choosing, question, results }

    /// Which passages to choose from. `nil` means any.
    public struct Filter: Equatable {
        public var section, topicID: String?
        public init(section: String? = nil, topicID: String? = nil) { (self.section, self.topicID) = (section, topicID) }
    }

    public struct Offer: Equatable {
        public let passage: Passage
        /// Every passage that fits was used before.
        public let isRepeat: Bool
        /// Set when she used the passage before an update put these in it. Only they are asked.
        public var added: [Passage.Question] = []

        public init(passage: Passage, isRepeat: Bool, added: [Passage.Question] = []) {
            self.passage = passage
            self.isRepeat = isRepeat
            self.added = added
        }
    }

    /// `added` counts new questions in passages used before.
    public struct Topic: Identifiable {
        public let id, name: String
        public let unused, total, added: Int

        public init(id: String, name: String, unused: Int, total: Int, added: Int = 0) {
            self.id = id
            self.name = name
            self.unused = unused
            self.total = total
            self.added = added
        }
    }

    /// `scroll` is how far down the passage is, from 0 to 1.
    private struct Place: Codable, Equatable { let session, question: String; let scroll: Double }

    public let practice: PracticeModel
    public let passages: [Passage]
    private let generation: Int
    /// The saved answers could not be read, so nothing is offered until they can.
    private var isUnreadable = true
    @ObservationIgnored private var reloading: Task<Void, Never>?
    public private(set) var record = PassageRecord()
    public private(set) var screen = Screen.choosing
    public var filter = Filter()
    /// The one in progress, or the one whose results are showing.
    public private(set) var session: PassageSession?
    public private(set) var passage: Passage?
    private var questionID: String?
    public private(set) var picked: String?
    public private(set) var notice: PracticeModel.Notice?
    @ObservationIgnored public private(set) var scroll = 0.0
    @ObservationIgnored private var saved: Place?
    @ObservationIgnored private var saving: Task<Void, Never>?

    private var study: StudyModel { practice.study }

    public init(practice: PracticeModel) {
        let study = practice.study
        (self.practice, passages, generation) = (practice, study.starter?.passages ?? [], study.generation)
        reload()
    }

    /// Returns to the saved passage.
    private func resume() {
        saved = study.load(Self.placeKey)
        // One whose passage was withdrawn cannot go on.
        guard let open = record.sessions.last(where: { $0.kind == .practice && $0.ended == nil }),
              let id = record.uses(in: open.id).first.flatMap({ Passage.id(ofQuestion: $0.questionID) }), let passage = study.passage(id) else { return }
        (session, self.passage) = (open, passage)
        let place = saved?.session == open.id ? saved : nil
        scroll = place?.scroll ?? 0
        questionID = (questions.first { $0.id == place?.question } ?? nextQuestion ?? questions.last)?.id
        if questionID == nil { (session, self.passage) = (nil, nil) } else { screen = .question }
    }

    // MARK: What the screens show

    /// While this is false the app shows no way into passages.
    public var hasPassages: Bool { !passages.isEmpty && !isUnreadable }
    public var openPassage: Passage? { screen == .question ? passage : nil }
    public var summary: String {
        if let openPassage { return "Continue “\(openPassage.title)”" }
        let count = unusedCount(Filter())
        let added = addedCount(Filter())
        if count == 0, added > 0 { return "\(added) new \(added == 1 ? "question" : "questions") in passages you’ve used" }
        return count == 0 ? "You’ve used them all. You can repeat one." : "A short study with its questions · \(count) new"
    }

    /// The questions this sitting started with, without hidden ones. One an update added has no saved use, and neither has one whose
    /// use can't be read, so neither can take an answer.
    public var questions: [Passage.Question] { passage.map(visible)?.filter { use($0.id) != nil } ?? [] }
    public var question: Passage.Question? { questions.first { $0.id == questionID } }
    public var number: Int { (questions.firstIndex { $0.id == questionID } ?? 0) + 1 }
    public var current: QuestionUse? { questionID.flatMap(use) }
    public var isLast: Bool { nextQuestion == nil }

    /// The latest sitting's are at the end, and this runs many times for each screen.
    public func use(_ questionID: String) -> QuestionUse? { session.flatMap { session in record.uses.last { $0.sessionID == session.id && $0.questionID == questionID } } }

    private func visible(_ passage: Passage) -> [Passage.Question] { passage.questions.filter { record.flags[$0.id] == nil } }

    /// The next one without an answer, starting after the one on screen.
    private var nextQuestion: Passage.Question? {
        let open = questions.filter { use($0.id)?.optionID == nil && $0.id != questionID }
        let index = passage?.questions.firstIndex { $0.id == questionID } ?? -1
        return open.first { open in (passage?.questions.firstIndex { $0.id == open.id } ?? 0) > index } ?? open.first
    }

    // MARK: Results

    public var answered: [(question: Passage.Question, use: QuestionUse)] {
        questions.compactMap { question in use(question.id).flatMap { $0.optionID == nil ? nil : (question, $0) } }
    }
    /// As everywhere else. A right answer to one she had seen that day doesn't count. `nil` only while the answers can't be read.
    public func result(_ use: QuestionUse) -> SessionReport.Result? { practice.bank.result(of: use) }
    /// Only answers that count, so a passage repeated on the same day may have none.
    public var score: Tally {
        let counted = answered.filter { practice.bank.counts($0.use) }
        return Tally(correct: counted.count { result($0.use) == .right }, total: counted.count)
    }
    public var uncounted: Int { answered.count - score.total }
    /// Questions of this sitting that an update has withdrawn. Like hidden ones, they are left out of every result. The answers stay saved.
    public var withdrawn: [QuestionUse] {
        guard let session, let passage else { return [] }
        let current = Set(passage.questions.map(\.id))
        return record.uses(in: session.id).filter { !current.contains($0.questionID) }
    }
    /// How many come back in study sessions, and the day all of them can. One left after opening its hint does too.
    public var comingBack: (count: Int, from: LocalDay)? {
        let now = study.now(), here = Set(questions.map(\.id)), days = practice.bank.reviews(at: now).filter { here.contains($0.question.id) }.map(\.daysAway)
        return days.max().map { (days.count, now.localDay.adding(days: $0)) }
    }

    // MARK: Choosing

    private func pool(_ filter: Filter) -> [Passage] {
        passages.filter { passage in
            (filter.section == nil || passage.section == filter.section) && (filter.topicID == nil || passage.questions.contains { $0.topicID == filter.topicID }) && !visible(passage).isEmpty
        }
    }

    public func unusedCount(_ filter: Filter) -> Int { record.unused(pool(filter)).count }

    /// Passages used before an update put new questions in them. With a topic, only those whose new questions ask about it.
    private func updated(_ filter: Filter) -> [(passage: Passage, new: [Passage.Question])] {
        record.updated(pool(filter)).filter { filter.topicID == nil || $0.new.contains { $0.topicID == filter.topicID } }
    }
    /// How many such questions fit.
    public func addedCount(_ filter: Filter) -> Int { updated(filter).reduce(0) { $0 + $1.new.count { filter.topicID == nil || $0.topicID == filter.topicID } } }

    /// The topics of a section's passages, by name.
    public func topics(in section: String) -> [Topic] {
        let pool = pool(Filter(section: section)), unused = Set(record.unused(pool).map(\.id))
        let added = Dictionary(grouping: record.updated(pool).flatMap(\.new), by: \.topicID).mapValues(\.count)
        let holders = Dictionary(grouping: pool.flatMap { passage in Set(passage.questions.map(\.topicID)).map { (topic: $0, passage: passage.id) } }, by: \.topic)
        return holders.map { id, all in Topic(id: id, name: practice.name(of: id), unused: all.count { unused.contains($0.passage) }, total: all.count, added: added[id] ?? 0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A passage never used comes first: for a topic the one with most questions on it, otherwise from the section used least.
    /// Then the one with most questions that an update added, and only those are asked. When none is left, the one used longest ago.
    public func offer(_ filter: Filter) -> Offer? {
        let pool = pool(filter), unused = record.unused(pool)
        if let topicID = filter.topicID, let best = unused.enumerated().max(by: { a, b in
            let (x, y) = (a.element.questions.count { $0.topicID == topicID }, b.element.questions.count { $0.topicID == topicID })
            return x == y ? a.offset > b.offset : x < y
        }) { return Offer(passage: best.element, isRepeat: false) }
        if !unused.isEmpty {
            let used = record.usedPassageIDs, counts = Dictionary(grouping: passages.filter { used.contains($0.id) }, by: \.section).mapValues(\.count)
            let section = unused.map(\.section).min { counts[$0, default: 0] < counts[$1, default: 0] }
            return unused.first { $0.section == section }.map { Offer(passage: $0, isRepeat: false) }
        }
        if let best = updated(filter).max(by: { $0.new.count < $1.new.count }) { return Offer(passage: best.passage, isRepeat: false, added: best.new) }
        var last: [String: Int] = [:]
        for (index, use) in record.uses.enumerated() { Passage.id(ofQuestion: use.questionID).map { last[$0] = index } }
        let held = Set(record.heldQuestionIDs.compactMap(Passage.id(ofQuestion:)))
        let used = record.usedQuestionIDs
        return pool.filter { !held.contains($0.id) && visible($0).contains { used.contains($0.id) } }.min { last[$0.id, default: -1] < last[$1.id, default: -1] }.map { Offer(passage: $0, isRepeat: true) }
    }

    // MARK: Answering

    /// Opening a passage uses it up, answered or not, so a timed section can never show it.
    public func start() {
        guard screen == .choosing, let offer = offer(filter) else { return }
        let passage = offer.passage
        let new = PassageSession(id: UUID().uuidString, kind: .practice, section: passage.section, started: study.now())
        // A repeat leaves out what an update added, which would otherwise be used up while she asked for another topic.
        let used = offer.isRepeat ? record.usedQuestionIDs : []
        let asked = offer.isRepeat ? passage.questions.filter { used.contains($0.id) } : offer.added.isEmpty ? passage.questions : offer.added
        let uses = new.reserve([], questionIDs: asked.map(\.id))
        guard write({ try study.store.startPassages(new, reserving: uses) }, then: { $0.save(new, uses: uses) }) else { return }
        (session, self.passage, questionID, picked, notice, scroll) = (new, passage, nil, nil, nil, 0)
        (questionID, screen) = (nextQuestion?.id, .question)
        savePlace()
    }

    public func showHint() {
        guard var use = current, use.optionID == nil, !use.wasHinted else { return }
        (use.wasHinted, use.used) = (true, study.now())
        save(use)
    }

    public func pick(_ optionID: String) {
        guard current?.optionID == nil, question?.content.options.contains(where: { $0.id == optionID }) == true else { return }
        picked = optionID
    }

    /// Makes the selected option the answer. Only the first answer counts.
    public func check() {
        guard let picked, var use = current, use.optionID == nil else { return }
        (use.optionID, use.used) = (picked, study.now())
        if save(use) { (self.picked, notice) = (nil, nil) }
    }

    public func next() {
        guard current?.optionID != nil else { return }
        notice = nil
        advance()
    }

    private func advance() {
        picked = nil
        guard let next = nextQuestion else { finish(); return }
        questionID = next.id
        savePlace()
    }

    public func finish() { finish(hiding: nil) }

    @discardableResult
    private func finish(hiding id: String?) -> Bool {
        guard var ended = session, ended.ended == nil, screen == .question else { return false }
        let moment = study.now(), flag = id.map { (questionID: $0, at: moment) }
        ended.ended = moment
        guard write({ try study.store.savePassages(ended, use: nil, hiding: flag) }, then: { $0.save(ended, uses: [], hiding: flag) }) else { return false }
        if id != nil { hidden() }
        (session, questionID, picked, screen) = (ended, nil, nil, .results)
        savePlace()
        showedAnswers()
        if answered.isEmpty, id == nil {
            closeResults()
            let gone = record.uses(in: ended.id).contains { $0.optionID != nil }
            notice = .init(text: "\(gone ? "Every question you answered is hidden or no longer in the app" : "You didn’t answer any questions"), so there are no results. The passage still counts as used.")
        }
        return true
    }

    public func closeResults() {
        guard screen == .results else { return }
        (session, passage, notice, screen, scroll) = (nil, nil, nil, .choosing, 0)
    }

    // MARK: Questions that look wrong

    /// Hides a question everywhere and leaves it out of every result.
    public func hide(_ questionID: String) {
        guard let session else { return }
        if questionID == self.questionID, nextQuestion == nil {
            guard finish(hiding: questionID) else { return }
        } else {
            let flag = (questionID: questionID, at: study.now()), isOnScreen = questionID == self.questionID
            guard write({ try study.store.savePassages(session, use: nil, hiding: flag) }, then: { $0.save(session, uses: [], hiding: flag) }) else { return }
            hidden()
            if isOnScreen { advance() }
        }
        notice = .init(text: "Hidden, and left out of your results. You can bring it back from Hidden questions in Study session.", hidden: questionID)
    }

    /// Every result leaves it out, or counts it again.
    private func hidden() {
        practice.reload()
        study.onAnswer()
    }

    /// Brings back the question just hidden, and returns to it unless it or the one on screen was answered.
    public func undoHide() {
        guard let id = notice?.hidden, var session else { return }
        // Hiding the last one ended the passage, so it opens again.
        let reopens = screen == .results && use(id)?.optionID == nil && !questions.contains { use($0.id)?.optionID == nil }
        guard write({ try study.store.setFlag(id, nil) }, then: { $0.flags[id] = nil }) else { return }
        hidden()
        notice = nil
        if reopens {
            session.ended = nil
            guard write({ try study.store.savePassages(session, use: nil, hiding: nil) }, then: { $0.save(session, uses: []) }) else { return }
            (self.session, screen) = (session, .question)
        }
        guard screen == .question, reopens || current?.optionID == nil && current?.wasHinted != true else { return }
        (questionID, picked) = (id, nil)
        savePlace()
    }

    // MARK: Saving

    private static let placeKey = "passage.place"

    /// Takes in what a timed section used. Not on screen, so nothing was seen. If it can't be read now, it tries again until it can.
    public func reload() {
        reloading?.cancel()
        guard study.generation == generation else { return }
        guard let saved = try? study.store.passages() else {
            reloading = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                // Closes the pages if it still can't.
                self?.practice.reload()
                self?.reload()
            }
            return
        }
        record = saved
        if isUnreadable {
            isUnreadable = false
            resume()
        }
    }

    /// Takes in what study sessions changed meanwhile, such as a hidden question brought back.
    public func appeared() {
        guard study.generation == generation, !isUnreadable else { return }
        reload()
        if screen == .question, question == nil { advance() }
        showedAnswers()
    }

    /// What is on screen gives answers away, perhaps from an earlier day.
    public func showedAnswers() {
        practice.showedAnswers(screen == .results ? answered.map(\.question.id) : [current].compactMap { $0?.optionID == nil ? nil : $0?.questionID })
    }

    /// Called many times while the passage scrolls, so it is saved once that stops.
    public func scrolled(to fraction: Double) {
        guard screen == .question, fraction != scroll else { return }
        scroll = fraction
        saving?.cancel()
        saving = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.savePlace()
        }
    }

    /// Not worth an alert if it fails, because every answer is saved already.
    public func savePlace() {
        saving?.cancel()
        guard study.generation == generation else { return }
        let place = session.flatMap { session in questionID.map { Place(session: session.id, question: $0, scroll: scroll) } }
        guard place != saved, (try? study.store.saveSetting(Self.placeKey, place.map { try JSONEncoder().encode($0) })) != nil else { return }
        saved = place
    }

    @discardableResult
    private func save(_ use: QuestionUse) -> Bool {
        guard let session, let question else { return false }
        guard write({ try study.store.savePassages(session, use: use, hiding: nil) }, then: { $0.save(session, uses: [use]) }) else { return false }
        practice.add(use, to: question, in: session)
        study.onAnswer()
        return true
    }

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    private func write(_ change: () throws -> Void, then update: (inout PassageRecord) -> Void) -> Bool {
        guard study.generation == generation, !isUnreadable else { return false }
        do { try change() } catch {
            study.saveFailed = true
            return false
        }
        update(&record)
        return true
    }
}

extension StudyModel {
    public func passage(_ id: String) -> Passage? { starter?.passages.first { $0.id == id } }

    /// The question bank with what was answered in passages, so a missed question comes back and counts like any other.
    public func bankSnapshot() throws -> BankSnapshot { try store.bank().including(starter?.passages ?? [], store.passages(), released: starter?.released ?? [:]) }
}
