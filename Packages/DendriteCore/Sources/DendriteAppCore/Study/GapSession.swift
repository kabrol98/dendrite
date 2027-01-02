import DendriteCore
import Foundation
import Observation

/// New questions one at a time, without help. Dendrite grades each on Check and saves the answer at once.
@MainActor @Observable
public final class QuestionRun {
    /// What its answers are stored under.
    public let sessionID: String
    /// What became of the one she said looks wrong.
    public private(set) var note: String?
    public private(set) var ids: [String]
    public private(set) var index: Int
    /// She went on from the last one.
    private var isOver = false
    /// Chosen and not checked yet.
    public private(set) var picked: String?
    private let practice: PracticeModel
    /// Runs when the place changes.
    @ObservationIgnored public var onMove: () -> Void = {}
    /// What is saved together with an answer, and when its question was first on screen, if that was before now.
    /// `nil` if that can't be prepared. Then nothing is saved, and she can check again.
    @ObservationIgnored var saving: () -> (shown: StudyMoment?, settings: [SettingChange])? = { (nil, []) }
    /// Runs once an answer is saved.
    @ObservationIgnored var onAnswer: () -> Void = {}

    public init(_ sessionID: String, _ ids: [String], at index: Int = 0, practice: PracticeModel) {
        (self.sessionID, self.ids, self.index, self.practice) = (sessionID, ids, index, practice)
    }

    private func answer(_ id: String) -> QuestionUse? { practice.bank.uses(in: sessionID).first { $0.questionID == id && $0.optionID != nil } }

    public var question: BankQuestion? { ids.indices.contains(index) ? practice.bank.question(ids[index]) : nil }
    /// The checked answer to the one on screen.
    public var answer: QuestionUse? { question.flatMap { answer($0.id) } }
    public var isRight: Bool { answer?.optionID == question?.content.keyID }
    public var isLast: Bool { index >= ids.count - 1 }
    public var position: String { "\(index + 1) of \(ids.count)" }

    public func pick(_ optionID: String) { if answer == nil { picked = optionID } }

    fileprivate func tell(_ text: String) { note = text }

    /// "Looks wrong": hides the question everywhere, and another can take its place. `false` if it could not be saved.
    @discardableResult
    public func hide(_ more: (Int) -> [String]) -> Bool {
        guard let id = question?.id else { return false }
        practice.hide(id)
        guard practice.bank.question(id) == nil else { return false }
        settle(more)
        note = "Hidden, and left out of your results. You can bring it back from Hidden questions."
        return true
    }

    public func check() {
        guard answer == nil, let picked, let question, let more = saving() else { return }
        guard practice.save(picked, to: question, in: sessionID, shown: more.shown, with: more.settings) else { return }
        (self.picked, note) = (nil, nil)
        onAnswer()
    }

    /// The explanation of a checked one is on screen, perhaps since an earlier day.
    public func showedAnswers() { if !isOver, let question, answer != nil { practice.showedAnswers([question.id]) } }

    /// False once there are no more.
    public func next() -> Bool {
        guard answer != nil, !isLast else { isOver = answer != nil; return false }
        (index, picked, note) = (index + 1, nil, nil)
        onMove()
        return true
    }

    /// While it was closed, a question could be hidden or answered elsewhere. That one is left out, and another can take its place.
    public func settle(_ more: (Int) -> [String]) {
        guard !practice.isUnreadable else { return }
        let unused = Set(practice.bank.unused.map(\.id)), count = ids.count
        let kept = ids.filter { answer($0) != nil || unused.contains($0) }
        guard kept != ids else { return }
        ids = kept + more(count).filter { !kept.contains($0) }.prefix(count - kept.count)
        index = ids.firstIndex { answer($0) == nil } ?? max(0, ids.count - 1)
        picked = nil
        onMove()
    }

    public var right: [AnsweredQuestion] { answered.filter(\.isRight) }
    public var wrong: [AnsweredQuestion] { answered.filter { !$0.isRight } }
    private var answered: [AnsweredQuestion] {
        ids.compactMap { id in practice.bank.question(id).flatMap { question in answer(id).flatMap { AnsweredQuestion(question, $0, topic: practice.name(of: question.topicID)) } } }
    }
}

/// Work on one weak topic: find the mix-up with the tutor and fix it, or go over it alone or with the lesson, then answer new
/// questions. The app runs the steps and grades. Every step is saved, so it continues in place after a relaunch or a restore.
@MainActor @Observable
public final class GapSession {
    public enum Way: String, Codable { case tutor, alone, lesson }
    public enum Step: String, Codable { case mixUp, fix, review, lesson, questions, end }

    /// A request that has no usable reply yet. Her words are in it, so they stay on screen.
    public enum Pending: Codable, Equatable { case opening, guess(String), ideas(Reaction), reply(String), answer(String) }
    public enum Reaction: Codable, Equatable {
        case yes, unsure, instead(String)
        /// What she tapped or typed.
        public var text: String { switch self { case .yes: "Yes, that’s it."; case .unsure: "I’m not sure."; case .instead(let text): text } }
        fileprivate var task: String {
            switch self {
            case .yes: "The student said that the guess about their mix-up is right."
            case .unsure: "The student isn't sure what they mixed up. Go through the idea behind missed_1 from the start."
            case .instead: "The student said that the guess about their mix-up is wrong. Their last message says what they were thinking instead. If it doesn't, go through the idea behind missed_1 from the start."
            }
        }
    }

    public struct Exchange: Codable, Equatable { public let asked, reply: String }
    /// What she did with one idea.
    public struct Work: Codable, Equatable {
        public var answer, reply: String?
        public var showsAnotherWay = false
        public var asked: [Exchange] = []
    }

    /// All that is saved, as the setting `gaps.open`.
    public struct Place: Codable, Equatable {
        /// Her new answers are stored under this ID.
        public let id: String
        public var material: GapMaterial
        /// Questions right and answered when it started.
        public let rightBefore, answeredBefore: Int
        public let started: String
        public var way: Way
        public var step: Step
        public var opening: GapOpening?
        public var said, guess: String?
        /// She said the guess is wrong.
        public var isGuessWrong = false
        public var reaction: Reaction?
        public var ideas: [GapIdea] = []
        public var idea = 0
        public var work: [Work] = []
        public var pending: Pending?
        /// On her own: the missed item on screen.
        public var item = 0
        public var questions: [String]?
        public var question = 0
        /// Why the tutor's part waits at its start. Nothing is sent until she starts it again.
        public var sharing: Sharing?
        /// The sign-in it was started on. It goes on with no other, even if its end could not be saved.
        public var signIn: String?
    }

    public enum Sharing: String, Codable {
        /// Only in what earlier versions saved: something she missed was left out, or the words about it changed.
        case removed, changed
        /// It came from a backup.
        case restored
        /// She hasn't agreed to what the tutor gets since it got more, or turned it off.
        case notAgreed
        /// ChatGPT was disconnected, or access to it was withdrawn. The next sign-in can be another account.
        case signedOut
    }

    /// Why there is no reply. Not saved: after a relaunch, a request without one counts as not answered. Another try is always
    /// offered, and never made by itself.
    public enum Trouble: Equatable {
        case noAnswer, stopped
        /// The app's own message about the plan or another reply.
        case message(String)
    }
    public static let limitText = "You’ve reached your ChatGPT limit. Try later, or go over it on your own."

    public private(set) var place: Place
    public private(set) var trouble: Trouble?
    public private(set) var isWaiting = false
    public private(set) var run: QuestionRun?
    /// Something the conversation was about is gone, so it has just started over. Not saved.
    public private(set) var hasStartedOver = false
    /// Her answer, and apart from it a question about the idea. Both are saved as they are typed.
    public var draft: String { didSet { if draft != oldValue { saveDraft(Self.draftKey, draft) } } }
    public var sideDraft: String { didSet { if sideDraft != oldValue { saveDraft(Self.sideDraftKey, sideDraft) } } }
    @ObservationIgnored public private(set) var task: Task<Void, Never>?
    /// The latest from the tutor, or why there is nothing, for VoiceOver. Numbered, so that the same words twice are read twice.
    public struct Spoken: Equatable { public let number: Int; public let text: String }
    public private(set) var spoken: Spoken?
    private func say(_ text: String) { spoken = Spoken(number: (spoken?.number ?? 0) + 1, text: text) }
    /// What is on the page has been recorded as seen.
    private var isRecorded = false
    /// Her questions would look as if they were gone, so it waits.
    public var isUnreadable: Bool { practice.isUnreadable }
    /// The page would show right answers that could not be recorded as seen, so it waits. `opened` tries again.
    public var isHeldBack: Bool { !isRecorded && [.mixUp, .fix, .review].contains(place.step) }
    /// Something else is on screen in place of the step, so nothing may act on it, by key either.
    public var isCovered: Bool { isUnreadable || isGivingAway || isHeldBack }
    /// Changes when a reply is no longer wanted.
    @ObservationIgnored private var round = 0
    /// A timed section opened before the request went out. It is sent once she is back here.
    @ObservationIgnored private var isPaused = false

    private let study: StudyModel
    private let practice: PracticeModel
    private let service: any TutorService
    /// Holds this session, so not the other way round.
    @ObservationIgnored private weak var gaps: GapModel?
    private let generation: Int
    public static let key = "gaps.open", draftKey = "gaps.draft", sideDraftKey = "gaps.sideDraft"
    public static let maximumDraft = 2_000, newQuestions = 3
    public static let whatInstead = "What were you thinking instead?"

    public init(_ place: Place, study: StudyModel, practice: PracticeModel, service: any TutorService, gaps: GapModel) {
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

    public var material: GapMaterial { place.material }
    public var topicID: String { material.topicID }
    /// The missed question the tutor starts with.
    public var first: MissedItem { material.missed[0] }
    public var idea: GapIdea? { place.ideas.indices.contains(place.idea) ? place.ideas[place.idea] : nil }
    public var work: Work { place.work.indices.contains(place.idea) ? place.work[place.idea] : Work() }
    public var isLastIdea: Bool { place.idea >= place.ideas.count - 1 }
    public var checkedText: (isLesson: Bool, text: String) { prompt.checkedText(idea?.about ?? "") }
    public var item: MissedItem { material.missed[min(place.item, material.missed.count - 1)] }
    public var isLastItem: Bool { place.item >= material.missed.count - 1 }

    public var steps: [String] {
        switch place.way {
        case .tutor: ["Find the mix-up", "Fix it", "New questions", "What’s next"]
        case .alone: ["What you missed", "New questions", "What’s next"]
        case .lesson: ["Lesson", "New questions", "What’s next"]
        }
    }
    public var stepIndex: Int {
        switch place.step {
        case .mixUp, .review, .lesson: 0
        case .fix: 1
        case .questions: steps.count - 2
        case .end: steps.count - 1
        }
    }
    /// For the ways back to it: "Working on your gaps · step 2 of 4, fix it".
    public var position: String { "Working on your gaps · step \(stepIndex + 1) of \(steps.count), \(steps[stepIndex].lowercasedFirst)" }

    /// Roughly what is left, of `WeekPlanner.gapSeconds` at most.
    public var secondsLeft: Int {
        let all = WeekPlanner.gapSeconds, questions = (Self.newQuestions + 1) * WeekPlanner.questionSeconds
        return switch place.step {
        case .mixUp, .lesson: all
        case .fix: all * 2 / 3
        case .review: min(all, (material.missed.count - place.item) * WeekPlanner.questionSeconds + questions)
        case .questions: max(1, (run?.ids.count ?? 0) - (run?.index ?? 0)) * WeekPlanner.questionSeconds
        case .end: 0
        }
    }

    /// What she sent last, while there is no reply to it.
    public var pendingText: String? {
        switch place.pending {
        case .guess(let text), .reply(let text), .answer(let text): text
        case .ideas(let reaction): reaction.text
        case .opening, nil: nil
        }
    }
    /// The reply being waited for is to a question beside the step, so it shows there.
    public var isAsideAsking: Bool { if case .answer = place.pending { true } else { false } }
    /// There is a request without a reply, and nothing is on its way.
    public var isStuck: Bool { place.pending != nil && !isWaiting }

    // MARK: The tutor

    private var prompt: GapPrompt { GapPrompt(material: material, style: study.preferences.style) }

    /// What the page says when there is no reply.
    public var troubleText: String {
        switch trouble {
        case .message(let text): text
        case .stopped: "You stopped your tutor. Try again, or carry on without it."
        case .noAnswer, nil: "Your tutor didn’t answer. Try again, or carry on without it."
        }
    }

    // MARK: What may be shared

    /// Brings what is sent up to date, with the words of now and without what was hidden, withdrawn or settled. If the conversation was about
    /// something that is gone, it starts over, and another request takes the place of `pending`. `nil` if nothing may be sent.
    private func updated(_ pending: Pending) -> Pending? {
        guard let gaps else { return nil }
        guard gaps.sharing.hasAgreed else { askAgain(place.signIn == service.signInID ? .notAgreed : .signedOut, material); return nil }
        guard let now = gaps.keeping(material) else { return nil }
        if now == material { return pending }
        if now.missed.isEmpty { askAgain(.removed, now); return nil }
        let names = Dictionary(now.missed.enumerated().map { ($1.id, GapPrompt.key($0)) }) { first, _ in first }
        // What each idea rests on, by its name in the next request.
        let about = place.ideas.map { idea in idea.about == GapPrompt.lessonKey ? now.lesson.map { _ in idea.about } : material.missed.indices.first { GapPrompt.key($0) == idea.about }.flatMap { names[material.missed[$0].id] } }
        guard now.missed[0].id == first.id, about.allSatisfy({ $0 != nil }) else {
            giveBack()
            change { place in
                let signIn = place.signIn
                place = place.startingOver(with: now, nil)
                (place.signIn, place.pending) = (signIn, .opening)
            }
            hasStartedOver = true
            return .opening
        }
        change {
            $0.material = now
            for (index, about) in about.enumerated() { $0.ideas[index].about = about! }
        }
        return pending
    }

    /// The tutor's part goes back to its start, and waits for her.
    private func askAgain(_ reason: Sharing, _ now: GapMaterial) {
        trouble = nil
        // Her own words outlast Dendrite's: what she had just sent, or was typing, waits in the box that comes next. Nothing sends it but her.
        // Without anything left to go over no box comes, and after signing out the next account can be another one.
        if reason != .signedOut, !now.missed.isEmpty { giveBack() } else { (draft, sideDraft) = ("", "") }
        change { $0 = $0.startingOver(with: now, reason) }
        // Nothing is left to go over.
        if now.missed.isEmpty {
            startQuestions()
            run?.tell("What you missed here was hidden, withdrawn or settled, so there’s nothing left to go over.")
        }
    }

    /// She turned it off, or the account is gone or may change. Nothing more is sent until she agrees again, also after a relaunch. The steps
    /// without the tutor go on.
    public func endSharing(_ reason: Sharing) {
        guard isCurrent, place.way == .tutor, place.step == .mixUp || place.step == .fix else { return }
        // Saved once more, in case the iPad was full the first time.
        guard place.sharing == nil else {
            // What she typed was for the account that is gone.
            if reason == .signedOut { (draft, sideDraft) = ("", "") }
            change { _ in }
            return
        }
        stop()
        askAgain(reason, material)
    }

    /// The lessons and tags have loaded, so what would be shared is complete. Nothing is sent.
    public func prepareToShare() async {
        await gaps?.load()
        guard isCurrent, let sharing = place.sharing, let now = gaps?.keeping(material, isRebuilt: sharing == .restored), now != material else { return }
        if now.missed.isEmpty { askAgain(sharing, now) } else { change { $0 = $0.startingOver(with: now, sharing) } }
    }

    /// The tutor's part starts again, for what is on screen.
    public func startAgain() {
        guard place.sharing != nil, !isWaiting, isCurrent, gaps?.sharing.isOn == true, !material.missed.isEmpty, markSeen() else { return }
        change { ($0.sharing, $0.signIn) = (nil, service.signInID) }
        ask(.opening)
    }

    /// An ordinary session waits for her answer to something this page would give away.
    public var isGivingAway: Bool {
        guard let open = practice.session, open.ended == nil else { return false }
        let asked = Set(practice.bank.uses(in: open.id).filter { $0.optionID == nil }.map(\.questionID))
        return switch place.step {
        case .mixUp, .fix, .review: material.missed.contains { asked.contains($0.id) }
        // These wait for any other session.
        case .lesson, .questions, .end: false
        }
    }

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

    /// With what the app remembers now, so that a note she deleted is never in it.
    private func chat(_ pending: Pending, after fault: GapFault?) -> ChatPrompt {
        let prompt = GapPrompt(material: material, style: study.preferences.style, memory: gaps?.sharing.memory(on: material.topic))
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

    /// What it holds changed while it was on its way out, so it is made again.
    private struct Outdated: Error {}

    /// One request, and one more if the reply can't be used.
    private func ask(_ pending: Pending) {
        guard !isWaiting, isCurrent, place.way == .tutor, place.sharing == nil, !isCovered, !practice.isInTimedSection else { return }
        change { $0.pending = pending }
        (trouble, isWaiting, hasStartedOver) = (nil, true, false)
        round += 1
        let round = round
        task = Task {
            var fault: GapFault?, trouble: Trouble? = .noAnswer, pending = pending, tries = 0, versions = 0
            do {
                // So that what is sent is what the iPad holds now.
                await gaps?.load()
                await gaps?.notebook.update()
                // Something could keep changing, so this ends too.
                while tries < 2, versions < 10 {
                    guard self.round == round, isCurrent else { return }
                    guard !practice.isInTimedSection else { (trouble, isPaused) = (nil, true); break }
                    // Before every request, since she can hide something while she waits.
                    guard let next = updated(pending) else { trouble = nil; break }
                    if next != pending { (pending, fault, tries) = (next, nil, 0) }
                    let (asked, reason) = (pending, fault), prompt = chat(asked, after: reason)
                    versions += 1
                    var text = ""
                    do {
                        // And again when it is about to leave: renewing access or finding the model can take long enough for her to hide
                        // something, change a note, open a session on it, turn sharing off, disconnect or erase.
                        try await service.reply(to: prompt) { [self] in
                            guard !Task.isCancelled, self.round == round, isCurrent, place.sharing == nil, !isGivingAway, let gaps else { throw CancellationError() }
                            guard place.signIn == service.signInID else { askAgain(.signedOut, material); throw CancellationError() }
                            guard gaps.sharing.isOn else { askAgain(.notAgreed, material); throw CancellationError() }
                            guard let now = gaps.keeping(material) else { throw CancellationError() }
                            guard now == material, chat(asked, after: reason) == prompt else { throw Outdated() }
                        } onText: { text += $0 }
                    } catch is Outdated { continue }
                    guard self.round == round, isCurrent else { return }
                    tries += 1
                    do {
                        try take(text, for: pending)
                        trouble = nil
                        break
                    } catch let error as GapFault { fault = error }
                }
            } catch let error as Failure {
                isPaused = error.kind == .busy && practice.isInTimedSection
                trouble = isPaused ? nil : Self.trouble(error)
            } catch {}
            guard self.round == round else { return }
            // She has to agree again, and the page says why.
            if place.pending == nil { trouble = nil }
            (isWaiting, self.trouble) = (false, trouble)
            if trouble != nil { say(troubleText) }
        }
    }

    static func trouble(_ failure: Failure, limit: String = limitText) -> Trouble {
        switch failure.kind {
        case .busy: .message(failure.message)
        case .provider(let error) where error.rawCode == "subscription_sharing_usage_limit_exceeded": .message(limit)
        default: .noAnswer
        }
    }

    /// Puts a reply in its place, or throws and changes nothing.
    private func take(_ text: String, for pending: Pending) throws {
        switch pending {
        case .opening:
            let opening = try prompt.opening(text)
            change { ($0.opening, $0.pending) = (opening, nil) }
            say(opening.question)
        case .guess(let said):
            let guess = try prompt.guess(text)
            change { ($0.said, $0.guess, $0.pending) = (said, guess, nil) }
            say(guess)
        case .ideas(let reaction):
            let ideas = try prompt.ideas(text, asked: asked)
            change {
                ($0.reaction, $0.ideas, $0.work, $0.idea) = (reaction, ideas, ideas.map { _ in Work() }, 0)
                ($0.step, $0.pending) = (.fix, nil)
            }
            say("\(ideas.count == 1 ? "One idea" : "Two ideas") from your tutor. \(ideas[0].title)")
        case .reply(let answer):
            let reply = try prompt.reply(text)
            change { ($0.work[$0.idea].answer, $0.work[$0.idea].reply, $0.pending) = (answer, reply, nil) }
            say(reply)
        case .answer(let question):
            let reply = try prompt.reply(text)
            change { $0.work[$0.idea].asked.append(Exchange(asked: question, reply: reply)); $0.pending = nil }
            say(reply)
        }
    }

    /// Gives up on a question beside the step, and goes back to the step.
    public func dropAside() {
        guard !isWaiting, case .answer(let text) = place.pending else { return }
        if sideDraft.isEmpty { sideDraft = text }
        trouble = nil
        change { $0.pending = nil }
    }

    public func tryAgain() { if let pending = place.pending { ask(pending) } }

    /// Stops waiting, and gives back what she typed.
    public func cancel() {
        guard isWaiting else { return }
        round += 1
        task?.cancel()
        isWaiting = false
        // There is nothing to go back to.
        if place.pending == .opening { trouble = .stopped; return }
        giveBack()
        change { $0.pending = nil }
    }

    /// Puts what she sent without getting a reply back in its box, unless she has typed something new there.
    private func giveBack() {
        switch place.pending {
        case .guess(let text), .reply(let text), .ideas(.instead(let text)): if draft.isEmpty { draft = text }
        case .answer(let text): if sideDraft.isEmpty { sideDraft = text }
        case .opening, .ideas, nil: break
        }
    }

    /// The screens are going away for good.
    public func stop() {
        round += 1
        task?.cancel()
        isWaiting = false
    }

    // MARK: What she does

    /// Her screen opened. What is on it shows right answers, so those wait another day. If that can't be saved, nothing is shown or sent.
    public func opened() {
        guard isCurrent, !isUnreadable, !isGivingAway, markSeen() else { return }
        if place.step == .mixUp, place.sharing == nil, place.opening == nil, place.pending == nil { ask(.opening) }
        if place.step == .questions { settleQuestions(); showedAnswers() }
        if isPaused, !practice.isInTimedSection, let pending = place.pending { isPaused = false; ask(pending) }
    }

    /// Her screen is still open on another day. If that can't be saved, the page is held back from then on.
    public func showedAnswers() {
        guard isCurrent, !isCovered else { return }
        if place.step == .questions { if gaps?.blocking == nil { run?.showedAnswers() } } else { isRecorded = markSeen() }
    }

    /// Records what the page shows, or what it is about to show. False if that could not be saved.
    private func markSeen(in step: Step? = nil, item: Int? = nil) -> Bool {
        let seen: [String] = switch step ?? place.step {
        case .mixUp, .fix: material.missed.shownIDs(study)
        case .review: Array(material.missed.prefix((item ?? place.item) + 1)).shownIDs(study)
        case .lesson, .questions, .end: []
        }
        let now = study.now(), new = seen.filter { id in study.discussed.last(id).map { now.days(since: $0) != 0 } ?? true }
        guard new.isEmpty || practice.goOver(new) else { return false }
        isRecorded = true
        return true
    }

    private func typed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.count > Self.maximumDraft || isWaiting || place.pending != nil ? nil : text
    }
    public var canSend: Bool { typed(draft) != nil }
    public var canAsk: Bool { typed(sideDraft) != nil }

    /// Sends what she typed as the answer to whatever is open.
    public func send() {
        guard let text = typed(draft) else { return }
        answer(text)
        if place.pending != nil { draft = "" }
    }

    /// One of the quick replies. What she typed stays.
    public func answer(_ text: String) {
        guard place.pending == nil else { return }
        switch place.step {
        case .mixUp where place.opening != nil && place.guess == nil: ask(.guess(text))
        case .mixUp where place.isGuessWrong: ask(.ideas(.instead(text)))
        case .fix where idea != nil && work.reply == nil: ask(.reply(text))
        default: break
        }
    }

    /// Only now is the guess more than the tutor's own, so it goes into the notebook.
    public func confirmGuess() {
        guard let guess = place.guess, !place.isGuessWrong, place.pending == nil else { return }
        ask(.ideas(.yes))
        if place.pending != nil { gaps?.notebook.confirmed(guess, on: first, topicID: topicID, in: place.id) }
    }
    /// Asked once. Whatever she says next, the session goes on.
    public func rejectGuess() {
        guard place.guess != nil, place.pending == nil else { return }
        change { $0.isGuessWrong = true }
        // She can have said yes first, and then stopped the reply.
        gaps?.notebook.takeBack(in: place.id)
    }
    public func isNotSure() { if place.isGuessWrong, place.pending == nil { ask(.ideas(.unsure)) } }

    public func showAnotherWay() { if idea != nil, !work.showsAnotherWay { change { $0.work[$0.idea].showsAnotherWay = true } } }

    /// Beside the step. Its own question stays open.
    public func askAside() {
        guard place.step == .fix, idea != nil, let text = typed(sideDraft) else { return }
        ask(.answer(text))
        if place.pending != nil { sideDraft = "" }
    }

    /// The next idea, or the new questions. Also how she skips the question, and gives up on a reply.
    public func nextIdea() {
        guard place.step == .fix, !isWaiting else { return }
        (trouble, draft, sideDraft) = (nil, "", "")
        if isLastIdea { startQuestions() } else { change { $0.idea += 1; $0.pending = nil } }
    }

    /// Without the tutor from here on.
    public func goOverAlone() {
        guard place.step == .mixUp || place.step == .fix, markSeen(in: .review, item: 0) else { return }
        stop()
        (trouble, draft, sideDraft) = (nil, "", "")
        let material = gaps?.updatingDrills(material) ?? material
        change { ($0.material, $0.way, $0.step, $0.item, $0.pending, $0.sharing) = (material, .alone, .review, 0, nil, nil) }
    }

    public func nextItem() {
        guard place.step == .review else { return }
        if isLastItem { startQuestions() } else if markSeen(item: place.item + 1) { change { $0.item += 1 } }
    }

    // MARK: New questions

    public func startQuestions() {
        guard !isUnreadable, place.step != .questions, place.step != .end else { return }
        let ids = newQuestions(Self.newQuestions)
        change { ($0.step, $0.questions, $0.question, $0.pending, $0.sharing) = (.questions, ids, 0, nil, nil) }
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

    /// "Looks wrong", after she answered.
    public func hideQuestion() {
        guard place.step == .questions, run?.answer != nil else { return }
        run?.hide(newQuestions)
    }

    public func nextQuestion() { if run?.next() == false { finish() } }

    /// The end page is not kept: what it shows is in Progress and in the reviews.
    public func finish() {
        guard !isUnreadable, place.step != .end else { return }
        change { $0.step = .end }
        gaps?.finished(self)
    }

    public struct ComingBack: Equatable {
        public let now, tomorrow, later, cards, inAWeek: Int
        public init(now: Int, tomorrow: Int, later: Int, cards: Int, inAWeek: Int) {
            (self.now, self.tomorrow, self.later, self.cards, self.inAWeek) = (now, tomorrow, later, cards, inAWeek)
        }
    }

    /// Where everything she missed or got right here stands now.
    public var comingBack: ComingBack {
        let reviews = Dictionary(practice.bank.reviews(at: study.now()).map { ($0.question.id, $0) }) { first, _ in first }
        let here = Set(run?.ids ?? [])
        let missed = Set(material.missed.filter { !$0.isCard }.map(\.id)).union(here).compactMap { reviews[$0] }.filter { !$0.isCheck }
        let cards = material.missed.count { item in item.isCard && study.schedule.map { schedule in schedule.card(item.id).map(schedule.isScheduled) ?? false } ?? false }
        return ComingBack(now: missed.count(where: \.isDue), tomorrow: missed.count { $0.daysAway == 1 }, later: missed.count { $0.daysAway > 1 }, cards: cards,
                          inAWeek: here.compactMap { reviews[$0] }.count(where: \.isCheck))
    }
}

extension GapSession.Place {
    /// Back to the first step, without the conversation.
    fileprivate func startingOver(with material: GapMaterial, _ sharing: GapSession.Sharing?) -> Self {
        var new = GapSession.Place(id: id, material: material, rightBefore: rightBefore, answeredBefore: answeredBefore, started: started, way: .tutor, step: .mixUp)
        new.sharing = sharing
        return new
    }

    /// From a backup. Its texts count for nothing: what was missed is looked up again by ID, and the
    /// tutor's part starts over. `nil` if nothing is left to go on with.
    public func restored(_ found: GapMaterial?) -> Self? {
        let now = material.keeping(found, isRebuilt: true)
        if step == .questions || step == .lesson {
            return GapSession.Place(id: id, material: now, rightBefore: rightBefore, answeredBefore: answeredBefore, started: started, way: way, step: step, questions: questions, question: question)
        }
        guard !now.missed.isEmpty else { return nil }
        if way == .tutor { return startingOver(with: now, .restored) }
        return GapSession.Place(id: id, material: now, rightBefore: rightBefore, answeredBefore: answeredBefore, started: started, way: way, step: step, item: min(max(0, item), now.missed.count - 1))
    }
}
