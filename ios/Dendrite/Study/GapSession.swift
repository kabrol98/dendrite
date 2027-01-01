import DendriteCore
import Foundation
import Observation

/// New questions one at a time, without help. Dendrite grades each on Check and saves the answer at once.
@MainActor @Observable
final class QuestionRun {
    /// What its answers are stored under.
    let sessionID: String
    private(set) var ids: [String]
    private(set) var index: Int
    /// Chosen and not checked yet.
    private(set) var picked: String?
    private let practice: PracticeModel
    /// Runs when the place changes.
    @ObservationIgnored var onMove: () -> Void = {}

    init(_ sessionID: String, _ ids: [String], at index: Int = 0, practice: PracticeModel) {
        (self.sessionID, self.ids, self.index, self.practice) = (sessionID, ids, index, practice)
    }

    private func answer(_ id: String) -> QuestionUse? { practice.bank.uses(in: sessionID).first { $0.questionID == id && $0.optionID != nil } }

    var question: BankQuestion? { ids.indices.contains(index) ? practice.bank.question(ids[index]) : nil }
    /// The checked answer to the one on screen.
    var answer: QuestionUse? { question.flatMap { answer($0.id) } }
    var isRight: Bool { answer?.optionID == question?.content.keyID }
    var isLast: Bool { index >= ids.count - 1 }
    var position: String { "\(index + 1) of \(ids.count)" }

    func pick(_ optionID: String) { if answer == nil { picked = optionID } }

    func check() {
        guard answer == nil, let picked, let question, practice.save(picked, to: question, in: sessionID) else { return }
        self.picked = nil
    }

    /// False once there are no more.
    func next() -> Bool {
        guard answer != nil, !isLast else { return false }
        (index, picked) = (index + 1, nil)
        onMove()
        return true
    }

    /// While it was closed, a question could be hidden or answered elsewhere. That one is left out, and another can take its place.
    func settle(_ more: (Int) -> [String]) {
        let used = practice.bank.used { _ in true }, count = ids.count
        let kept = ids.filter { answer($0) != nil || practice.bank.question($0) != nil && !used.contains($0) }
        guard kept != ids else { return }
        ids = kept + more(count).filter { !kept.contains($0) }.prefix(count - kept.count)
        index = ids.firstIndex { answer($0) == nil } ?? max(0, ids.count - 1)
        picked = nil
        onMove()
    }

    var right: [AnsweredQuestion] { answered.filter(\.isRight) }
    var wrong: [AnsweredQuestion] { answered.filter { !$0.isRight } }
    private var answered: [AnsweredQuestion] {
        ids.compactMap { id in practice.bank.question(id).flatMap { question in answer(id).flatMap { AnsweredQuestion(question, $0, topic: practice.name(of: question.topicID)) } } }
    }
}

/// Work on one weak topic: find the mix-up with the tutor and fix it, or go over it alone or with the lesson, then answer new
/// questions. The app runs the steps and grades. Every step is saved, so it continues in place after a relaunch or a restore.
@MainActor @Observable
final class GapSession {
    enum Way: String, Codable { case tutor, alone, lesson }
    enum Step: String, Codable { case mixUp, fix, review, lesson, questions, end }

    /// A request that has no usable reply yet. Her words are in it, so they stay on screen.
    enum Pending: Codable, Equatable { case opening, guess(String), ideas(Reaction), reply(String), answer(String) }
    enum Reaction: Codable, Equatable {
        case yes, unsure, instead(String)
        /// What she tapped or typed.
        var text: String { switch self { case .yes: "Yes, that’s it."; case .unsure: "I’m not sure."; case .instead(let text): text } }
        fileprivate var task: String {
            switch self {
            case .yes: "The student said that the guess about their mix-up is right."
            case .unsure: "The student isn't sure what they mixed up. Go through the idea behind missed_1 from the start."
            case .instead: "The student said that the guess about their mix-up is wrong. Their last message says what they were thinking instead. If it doesn't, go through the idea behind missed_1 from the start."
            }
        }
    }

    struct Exchange: Codable, Equatable { let asked, reply: String }
    /// What she did with one idea.
    struct Work: Codable, Equatable {
        var answer, reply: String?
        var showsAnotherWay = false
        var asked: [Exchange] = []
    }

    /// All that is saved, as the setting `gaps.open`.
    struct Place: Codable, Equatable {
        /// Her new answers are stored under this ID.
        let id: String
        let material: GapMaterial
        /// Questions right and answered when it started.
        let rightBefore, answeredBefore: Int
        let started: String
        var way: Way
        var step: Step
        var opening: GapOpening?
        var said, guess: String?
        /// She said the guess is wrong.
        var isGuessWrong = false
        var reaction: Reaction?
        var ideas: [GapIdea] = []
        var idea = 0
        var work: [Work] = []
        var pending: Pending?
        /// On her own: the missed item on screen.
        var item = 0
        var questions: [String]?
        var question = 0
    }

    /// Why there is no reply. Not saved: after a relaunch, a request without one counts as not answered.
    enum Trouble: Equatable {
        case noAnswer, stopped
        /// The app's own message about the plan or another reply.
        case message(String, canRetry: Bool)
    }

    private(set) var place: Place
    private(set) var trouble: Trouble?
    private(set) var isWaiting = false
    private(set) var run: QuestionRun?
    /// Her answer, and apart from it a question about the idea. Both are saved as they are typed.
    var draft: String { didSet { if draft != oldValue { saveDraft(Self.draftKey, draft) } } }
    var sideDraft: String { didSet { if sideDraft != oldValue { saveDraft(Self.sideDraftKey, sideDraft) } } }
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// Changes when a reply is no longer wanted.
    @ObservationIgnored private var round = 0

    private let study: StudyModel
    private let practice: PracticeModel
    private let service: any TutorService
    /// Holds this session, so not the other way round.
    @ObservationIgnored private weak var gaps: GapModel?
    private let generation: Int
    static let key = "gaps.open", draftKey = "gaps.draft", sideDraftKey = "gaps.sideDraft"
    static let maximumDraft = 2_000, newQuestions = 3
    static let whatInstead = "What were you thinking instead?"

    init(_ place: Place, study: StudyModel, practice: PracticeModel, service: any TutorService, gaps: GapModel) {
        (self.place, self.study, self.practice, self.service, self.gaps) = (place, study, practice, service, gaps)
        generation = study.generation
        draft = study.load(Self.draftKey) ?? ""
        sideDraft = study.load(Self.sideDraftKey) ?? ""
        if place.step == .questions { openQuestions() }
    }

    private var isCurrent: Bool { study.generation == generation && gaps?.holds(self) == true }

    private func saveDraft(_ key: String, _ text: String) { if isCurrent { study.save(key, text.isEmpty ? nil : text) } }

    private func change(_ edit: (inout Place) -> Void) {
        edit(&place)
        if isCurrent { study.save(Self.key, place) }
    }

    // MARK: What the screen shows

    var material: GapMaterial { place.material }
    var topicID: String { material.topicID }
    /// The missed question the tutor starts with.
    var first: MissedItem { material.missed[0] }
    var idea: GapIdea? { place.ideas.indices.contains(place.idea) ? place.ideas[place.idea] : nil }
    var work: Work { place.work.indices.contains(place.idea) ? place.work[place.idea] : Work() }
    var isLastIdea: Bool { place.idea >= place.ideas.count - 1 }
    var checkedText: (isLesson: Bool, text: String) { prompt.checkedText(idea?.about ?? "") }
    var item: MissedItem { material.missed[min(place.item, material.missed.count - 1)] }
    var isLastItem: Bool { place.item >= material.missed.count - 1 }

    var steps: [String] {
        switch place.way {
        case .tutor: ["Find the mix-up", "Fix it", "New questions", "What’s next"]
        case .alone: ["What you missed", "New questions", "What’s next"]
        case .lesson: ["Lesson", "New questions", "What’s next"]
        }
    }
    var stepIndex: Int {
        switch place.step {
        case .mixUp, .review, .lesson: 0
        case .fix: 1
        case .questions: steps.count - 2
        case .end: steps.count - 1
        }
    }
    /// For the ways back to it: "Working on your gaps · step 2 of 4, fix it".
    var position: String { "Working on your gaps · step \(stepIndex + 1) of \(steps.count), \(steps[stepIndex].lowercasedFirst)" }

    /// What she sent last, while there is no reply to it.
    var pendingText: String? {
        switch place.pending {
        case .guess(let text), .reply(let text), .answer(let text): text
        case .ideas(let reaction): reaction.text
        case .opening, nil: nil
        }
    }
    /// The reply being waited for is to a question beside the step, so it shows there.
    var isAsideAsking: Bool { if case .answer = place.pending { true } else { false } }
    /// There is a request without a reply, and nothing is on its way.
    var isStuck: Bool { place.pending != nil && !isWaiting }

    // MARK: The tutor

    private var prompt: GapPrompt { GapPrompt(material, study.preferences) }

    /// The conversation so far, as it is sent with each request.
    private var turns: [ChatPrompt.Turn] {
        var turns = [ChatPrompt.Turn(isStudent: true, text: GapPrompt.firstMessage)]
        func add(_ isStudent: Bool, _ text: String?) { if let text { turns.append(.init(isStudent: isStudent, text: text)) } }
        add(false, place.opening?.question)
        add(true, place.said)
        add(false, place.guess)
        if place.isGuessWrong { add(true, "Not quite."); add(false, Self.whatInstead) }
        add(true, place.reaction?.text)
        for (idea, work) in zip(place.ideas, place.work).prefix(place.idea + 1) {
            add(false, ([idea.title] + idea.paragraphs + (work.showsAnotherWay ? [idea.anotherWay] : []) + [idea.question]).joined(separator: "\n"))
            for exchange in work.asked { add(true, exchange.asked); add(false, exchange.reply) }
            add(true, work.answer)
            add(false, work.reply)
        }
        return turns
    }

    private var asked: [String] { [place.opening?.question].compactMap { $0 } + place.ideas.map(\.question) }

    private func chat(_ pending: Pending, after fault: GapFault?) -> ChatPrompt {
        let step: GapPrompt.Step, last: String?
        switch pending {
        case .opening: (step, last) = (.opening, nil)
        case .guess(let text): (step, last) = (.guess, text)
        case .ideas(let reaction): (step, last) = (.ideas(reaction: reaction.task), reaction.text)
        case .reply(let text): (step, last) = (.reply(question: idea?.question ?? ""), text)
        case .answer(let text): (step, last) = (idea.map(GapPrompt.Step.answer) ?? .guess, text)
        }
        return prompt.chat(step, turns + (last.map { [.init(isStudent: true, text: $0)] } ?? []), after: fault)
    }

    /// One request, and one more if the reply can't be used.
    private func ask(_ pending: Pending) {
        guard !isWaiting, isCurrent, place.way == .tutor else { return }
        change { $0.pending = pending }
        (trouble, isWaiting) = (nil, true)
        round += 1
        let round = round
        task = Task {
            var fault: GapFault?, trouble: Trouble? = .noAnswer
            do {
                for _ in 0..<2 {
                    var text = ""
                    try await service.reply(to: chat(pending, after: fault)) { text += $0 }
                    guard self.round == round, isCurrent else { return }
                    do {
                        try take(text, for: pending)
                        trouble = nil
                        break
                    } catch let error as GapFault { fault = error }
                }
            } catch let error as Failure { trouble = Self.trouble(error) } catch {}
            guard self.round == round else { return }
            (isWaiting, self.trouble) = (false, trouble)
        }
    }

    private static func trouble(_ failure: Failure) -> Trouble {
        switch failure.kind {
        case .busy: .message(failure.message, canRetry: true)
        case .provider(let error) where error.rawCode == "subscription_sharing_usage_limit_exceeded": .message(failure.message, canRetry: false)
        default: .noAnswer
        }
    }

    /// Puts a reply in its place, or throws and changes nothing.
    private func take(_ text: String, for pending: Pending) throws {
        switch pending {
        case .opening:
            let opening = try prompt.opening(text)
            change { ($0.opening, $0.pending) = (opening, nil) }
        case .guess(let said):
            let guess = try prompt.guess(text)
            change { ($0.said, $0.guess, $0.pending) = (said, guess, nil) }
        case .ideas(let reaction):
            let ideas = try prompt.ideas(text, asked: asked)
            change {
                ($0.reaction, $0.ideas, $0.work, $0.idea) = (reaction, ideas, ideas.map { _ in Work() }, 0)
                ($0.step, $0.pending) = (.fix, nil)
            }
        case .reply(let answer):
            let reply = try prompt.reply(text)
            change { ($0.work[$0.idea].answer, $0.work[$0.idea].reply, $0.pending) = (answer, reply, nil) }
        case .answer(let question):
            let reply = try prompt.reply(text)
            change { $0.work[$0.idea].asked.append(Exchange(asked: question, reply: reply)); $0.pending = nil }
        }
    }

    /// Gives up on a question beside the step, and goes back to the step.
    func dropAside() {
        guard !isWaiting, case .answer(let text) = place.pending else { return }
        if sideDraft.isEmpty { sideDraft = text }
        trouble = nil
        change { $0.pending = nil }
    }

    func tryAgain() { if let pending = place.pending { ask(pending) } }

    /// Stops waiting, and gives back what she typed.
    func cancel() {
        guard isWaiting else { return }
        round += 1
        task?.cancel()
        isWaiting = false
        switch place.pending {
        // There is nothing to go back to.
        case .opening: trouble = .stopped; return
        case .guess(let text), .reply(let text), .ideas(.instead(let text)): if draft.isEmpty { draft = text }
        case .answer(let text): if sideDraft.isEmpty { sideDraft = text }
        case .ideas, nil: break
        }
        change { $0.pending = nil }
    }

    /// The screens are going away for good.
    func stop() {
        round += 1
        task?.cancel()
        isWaiting = false
    }

    // MARK: What she does

    /// Her screen opened. What is on it shows right answers, so those wait another day.
    func opened() {
        guard isCurrent else { return }
        markSeen()
        if place.step == .mixUp, place.opening == nil, place.pending == nil { ask(.opening) }
        if place.step == .questions { settleQuestions() }
    }

    private func markSeen() {
        let seen: [String] = switch place.step {
        case .mixUp, .fix: material.missed.map(\.id)
        case .review: place.way == .alone ? material.missed.prefix(place.item + 1).map(\.id) : []
        case .lesson, .questions, .end: []
        }
        let today = study.now(), new = seen.filter { id in study.discussed.last(id).map { $0.localDay != today.localDay } ?? true }
        if !new.isEmpty { _ = practice.goOver(new) }
    }

    private func typed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.count > Self.maximumDraft || isWaiting || place.pending != nil ? nil : text
    }
    var canSend: Bool { typed(draft) != nil }
    var canAsk: Bool { typed(sideDraft) != nil }

    /// Sends what she typed as the answer to whatever is open.
    func send() {
        guard let text = typed(draft) else { return }
        answer(text)
        draft = ""
    }

    /// One of the quick replies. What she typed stays.
    func answer(_ text: String) {
        guard place.pending == nil else { return }
        switch place.step {
        case .mixUp where place.opening != nil && place.guess == nil: ask(.guess(text))
        case .mixUp where place.isGuessWrong: ask(.ideas(.instead(text)))
        case .fix where idea != nil && work.reply == nil: ask(.reply(text))
        default: break
        }
    }

    func confirmGuess() { if place.guess != nil, place.pending == nil { ask(.ideas(.yes)) } }
    /// Asked once. Whatever she says next, the session goes on.
    func rejectGuess() { if place.guess != nil, place.pending == nil { change { $0.isGuessWrong = true } } }
    func isNotSure() { if place.isGuessWrong, place.pending == nil { ask(.ideas(.unsure)) } }

    func showAnotherWay() { if idea != nil, !work.showsAnotherWay { change { $0.work[$0.idea].showsAnotherWay = true } } }

    /// Beside the step. Its own question stays open.
    func askAside() {
        guard place.step == .fix, idea != nil, let text = typed(sideDraft) else { return }
        ask(.answer(text))
        sideDraft = ""
    }

    /// The next idea, or the new questions. Also how she skips the question, and gives up on a reply.
    func nextIdea() {
        guard place.step == .fix, !isWaiting else { return }
        (trouble, draft, sideDraft) = (nil, "", "")
        if isLastIdea { startQuestions() } else { change { $0.idea += 1; $0.pending = nil } }
    }

    /// Without the tutor from here on.
    func goOverAlone() {
        guard place.step == .mixUp || place.step == .fix else { return }
        stop()
        (trouble, draft, sideDraft) = (nil, "", "")
        change { ($0.way, $0.step, $0.item, $0.pending) = (.alone, .review, 0, nil) }
        markSeen()
    }

    func nextItem() {
        guard place.step == .review else { return }
        if isLastItem { startQuestions() } else { change { $0.item += 1 }; markSeen() }
    }

    // MARK: New questions

    func startQuestions() {
        guard place.step != .questions, place.step != .end else { return }
        let ids = newQuestions(Self.newQuestions)
        change { ($0.step, $0.questions, $0.question, $0.pending) = (.questions, ids, 0, nil) }
        openQuestions()
    }

    private func newQuestions(_ count: Int) -> [String] { gaps?.newQuestions(on: topicID, after: material.missed, count: count) ?? [] }

    private func openQuestions() {
        let run = QuestionRun(place.id, place.questions ?? [], at: place.question, practice: practice)
        run.onMove = { [weak self, weak run] in if let run { self?.change { ($0.questions, $0.question) = (run.ids, run.index) } } }
        self.run = run
    }

    private func settleQuestions() {
        run?.settle(newQuestions)
        // All that was left could have been answered elsewhere.
        if let run, run.ids.isEmpty, place.questions?.isEmpty == false { change { $0.questions = [] } }
    }

    func nextQuestion() { if run?.next() == false { finish() } }

    /// The end page is not kept: what it shows is in Progress and in the reviews.
    func finish() {
        guard place.step != .end else { return }
        change { $0.step = .end }
        gaps?.finished(self)
    }

    /// Started on an earlier day, so "today" would be wrong.
    var startedToday: Bool { place.started == study.now().localDay.description }

    struct ComingBack: Equatable { let now, tomorrow, later, cards, inAWeek: Int }

    /// Where everything she missed or got right here stands now.
    var comingBack: ComingBack {
        let reviews = Dictionary(practice.bank.reviews(at: study.now()).map { ($0.question.id, $0) }) { first, _ in first }
        let here = Set(run?.ids ?? [])
        let missed = Set(material.missed.filter { !$0.isCard }.map(\.id)).union(here).compactMap { reviews[$0] }.filter { !$0.isCheck }
        let cards = material.missed.count { item in item.isCard && study.schedule.map { schedule in schedule.card(item.id).map(schedule.isScheduled) ?? false } ?? false }
        return ComingBack(now: missed.count(where: \.isDue), tomorrow: missed.count { $0.daysAway == 1 }, later: missed.count { $0.daysAway > 1 }, cards: cards,
                          inAWeek: here.compactMap { reviews[$0] }.count(where: \.isCheck))
    }
}
