import DendriteCore
import DendriteStoreSQLite
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

@MainActor private final class HangingTutor: TutorService {
    var signInID: String?
    func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws { try await Task.sleep(for: .seconds(20)) }
}

/// What keys on a hardware keyboard do, and what they must never do.
@MainActor @Suite(.serialized) final class KeyTests {
    private final class Time { var now = 100.0 }
    private let clock = StudyClock(), time = Time(), navigation = Navigation()
    private let keys: Keys
    private let window: UIWindow

    init() throws {
        keys = Keys { [time] in time.now }
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }
    isolated deinit { window.isHidden = true }

    private let enter = "0 \r", escape = "0 \u{1B}", space = "0  "

    private func study(_ starter: StarterBank? = nil, facts: Bool = false) throws -> StudyModel {
        let library = facts ? CardLibrary.bundled(nil) : nil, syllabus = library?.syllabus
        return try StudyModel(
            store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: starter ?? .demo(), factCards: library,
            pathways: syllabus.map { try StudyModel.bundledPathways($0) }, now: { [clock] in clock.now })
    }

    private func show(_ study: StudyModel) async throws -> ScreenModels {
        let account = Harness().app(), models = ScreenModels(study: study, account: account)
        models.tour.finish()
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: account, navigation: navigation, models: models).environment(\.keys, keys))
        window.makeKeyAndVisible()
        try await wait { !self.keys.items.isEmpty }
        return models
    }

    /// Up to three seconds of real time, for the screen to catch up.
    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<60 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            if isDone() { return }
        }
        #expect(isDone())
    }
    /// Time to read what is on screen.
    private func settle() async throws {
        for _ in 0..<4 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        time.now += 2
    }
    /// As a key held down for three seconds after it was pressed.
    private func hold(_ id: String) async throws {
        time.now += 0.4
        for _ in 0..<26 {
            keys.press(id)
            try await Task.sleep(for: .milliseconds(5))
            time.now += 0.1
        }
    }
    private func lists(_ id: String) -> Bool { keys.items.contains { $0.id == id } }
    private func titles(_ actions: [KeyAction]) -> [String] { actions.map(\.title) }

    // MARK: When a key counts

    private final class Gate {
        private var gate = KeyGate()
        func callAsFunction(_ id: String, at time: Double, shown: Double?, canRepeat: Bool = false) -> Bool { gate.accepts(id, at: time, shown: shown, canRepeat: canRepeat) }
    }

    @Test func aHeldKeyCountsOnce() {
        let gate = Gate()
        #expect(gate("a", at: 10, shown: 0))
        for step in 0..<50 { #expect(!gate("a", at: 10.4 + Double(step) / 10, shown: 0)) }
        #expect(gate("b", at: 15, shown: 0), "another key")
        #expect(!gate("a", at: 15.5, shown: 0), "still held")
        #expect(gate("a", at: 16.3, shown: 0), "pressed again")
    }

    @Test func aKeyWaitsUntilThePageHasBeenThereAMoment() {
        let gate = Gate()
        #expect(!gate("a", at: 10.5, shown: 10))
        #expect(!gate("a", at: 10.9, shown: 10), "held since then")
        #expect(gate("b", at: 10.7, shown: 10) && gate("c", at: 10, shown: nil))
        #expect(gate("d", at: 20, shown: 0, canRepeat: true) && gate("d", at: 20.1, shown: 0, canRepeat: true))
    }

    /// Keeping an answer's key down may repeat on its question, where the answer can change, but never on the next one.
    @Test func aKeyHeldSinceBeforeAQuestionNeverCountsOnIt() {
        let gate = Gate()
        for step in 0..<10 { #expect(gate("1", at: 10 + Double(step) / 10, shown: 0, canRepeat: true)) }
        for step in 10..<60 { #expect(!gate("1", at: 10 + Double(step) / 10, shown: 10.95, canRepeat: true), "still held") }
        #expect(gate("1", at: 17, shown: 10.95, canRepeat: true), "pressed again")
    }

    // MARK: On the real screens

    @Test func aStudySessionWorksByKeys() async throws {
        let models = try await show(study()), practice = models.practice
        navigation.openPractice()
        practice.start("enzymes", .freestyle)
        try await wait { self.lists("0 1") }
        try await settle()
        let first = try #require(practice.question)
        keys.press(enter)
        #expect(practice.picked == nil && practice.current?.optionID == nil, "nothing to check yet")
        time.now += 1
        keys.press("0 b")
        #expect(practice.picked == first.content.options[1].id)
        keys.press("0 1")
        #expect(practice.picked == first.content.options[0].id && practice.current?.optionID == nil, "it can be changed")
        try await wait { self.lists(self.enter) }
        keys.press(enter)
        #expect(practice.current?.optionID == first.content.options[0].id)
        try await hold(enter)
        #expect(practice.question == first, "holding Return leaves the explanation in view")
        keys.press("0 2")
        #expect(practice.current?.optionID == first.content.options[0].id, "the first answer counts")
        try await settle()
        keys.press(space)
        #expect(practice.question != first && practice.current?.optionID == nil)
        try await settle()
        #expect(!lists("\(EventModifiers.command.rawValue) f"), "a question isn't left for a search")
        keys.press(escape)
        #expect(practice.screen == .report)
        try await hold(escape)
        #expect(practice.screen == .report, "holding Escape leaves the report in view")
        try await settle()
        keys.press(escape)
        #expect(practice.screen == .choosing)
    }

    @Test func nothingReachesAPageUnderASheet() async throws {
        let models = try await show(study()), practice = models.practice
        navigation.openPractice()
        practice.start("enzymes", .freestyle)
        try await wait { self.lists("0 1") }
        try await settle()
        keys.press("0 1")
        navigation.sheet = .log
        try await wait { self.lists(self.escape) && !self.lists("0 1") }
        try await settle()
        keys.press(enter)
        keys.press("\(EventModifiers.command.rawValue) 2")
        #expect(practice.current?.optionID == nil && navigation.screen == .practice)
        keys.press(escape)
        #expect(navigation.sheet == nil && practice.screen == .question, "Escape closes the sheet only")
        try await wait { self.lists("0 1") }
        try await hold(escape)
        #expect(practice.screen == .question)
    }

    @Test func nothingReachesAPageUnderAnAlert() async throws {
        let study = try study(), models = try await show(study), practice = models.practice
        navigation.openPractice()
        practice.start("enzymes", .freestyle)
        try await wait { self.lists("0 1") }
        try await settle()
        keys.press("0 1")
        #expect(practice.picked == practice.question?.content.options[0].id && practice.picked != nil)
        try await wait { self.lists(self.enter) }
        study.saveFailed = true
        try await wait { self.window.rootViewController?.presentedViewController != nil }
        try await settle()
        for id in [enter, escape, space, "0 2"] { keys.press(id) }
        #expect(practice.screen == .question && practice.current?.optionID == nil && practice.picked == practice.question?.content.options[0].id)
        study.saveFailed = false
        try await wait { self.window.rootViewController?.presentedViewController == nil }
    }

    @Test func keysBelongToTheTextWhileTyping() async throws {
        let models = try await show(study()), practice = models.practice
        navigation.openPractice()
        practice.start("enzymes", .freestyle)
        try await wait { self.lists("0 1") }
        let field = UITextField()
        window.rootViewController?.view.addSubview(field)
        #expect(field.becomeFirstResponder())
        try await settle()
        for id in ["0 1", "0 a", space, enter] { keys.press(id) }
        #expect(practice.picked == nil && practice.current?.optionID == nil)
        keys.press(escape)
        #expect(!field.isFirstResponder && practice.screen == .question, "Escape only leaves the field")
        try await hold(escape)
        #expect(practice.screen == .question)
    }

    @Test func commandKeysOpenTabsAndSearch() async throws {
        _ = try await show(study())
        let command = EventModifiers.command.rawValue
        for (number, tab) in zip(1...4, Destination.allCases) {
            time.now += 1
            keys.press("\(command) \(number)")
            #expect(navigation.destination == tab)
        }
        keys.press("\(command) f")
        #expect(navigation.destination == .recall && navigation.screen == nil)
        try await wait { !self.navigation.wantsSearch }
        navigation.askTutor(about: "enzymes")
        try await settle()
        keys.press("\(command) f")
        #expect(navigation.destination == .tutor && navigation.screen == nil)
    }

    // MARK: Passages, timed sections and the week

    private func command(_ key: String) -> String { "\(EventModifiers.command.rawValue) \(key)" }
    private let (up, down) = ("0 \(KeyEquivalent.upArrow.character)", "0 \(KeyEquivalent.downArrow.character)")

    private func bank(full: Bool = false) throws -> StarterBank {
        var bank = try full ? StarterBank.fullDemo() : .demo()
        bank.addShippedPassages()
        return bank
    }

    @Test func aPassageWorksByKeys() async throws {
        let models = try await show(study(bank())), passages = models.passages
        navigation.openPassages()
        try await wait { self.keys.items.contains { $0.title == "Start passage" } }
        try await settle()
        keys.press(enter)
        try await wait { self.lists("0 1") && self.lists(self.down) }
        try await settle()
        let first = try #require(passages.question)
        #expect(!lists(escape) && !lists(command("f")) && lists(command("[")), "ending it would use up its other questions")
        // iPadOS keeps the arrows from the menu, so the page takes them itself.
        func taker(_ view: UIView) -> UIView? { view.isFirstResponder ? view : view.subviews.lazy.compactMap(taker).first }
        #expect(taker(window)?.keyCommands?.map(\.input) == [UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow])
        keys.press(down)
        let once = passages.scroll
        #expect(once > 0)
        try await hold(down)
        #expect(passages.scroll > once)
        time.now += 1
        let place = passages.scroll
        keys.press(up)
        #expect(passages.scroll < place && passages.question == first && passages.picked == nil)
        keys.press("0 b")
        #expect(passages.picked == first.content.options[1].id)
        try await wait { self.lists(self.enter) }
        keys.press(enter)
        #expect(passages.current?.optionID == first.content.options[1].id)
        try await hold(enter)
        #expect(passages.question == first, "the explanation stays in view")
        try await settle()
        keys.press(enter)
        #expect(passages.question != first)
        try await hold(enter)
        #expect(passages.number == 2 && passages.current?.optionID == nil)
        keys.press(escape)
        #expect(passages.screen == .question && navigation.screen == .passage)
    }

    @Test func aTimedSectionWorksByKeys() async throws {
        let models = try await show(study(bank(full: true))), timed = models.timed
        navigation.openTimed()
        timed.appeared()
        timed.length = .half
        try await settle()
        #expect(!lists(enter), "the clock can't be paused, so starting it is a tap")
        timed.start()
        try await wait { self.lists("0 1") }
        try await settle()
        #expect(keys.items.allSatisfy { $0.key != .escape && $0.modifiers.isEmpty }, "nothing leaves it")
        #expect(keys.items.allSatisfy { !$0.title.localizedCaseInsensitiveContains("end") && !$0.title.localizedCaseInsensitiveContains("clock") })
        #expect(!lists("0 p") && lists("0 n") && lists("0 f") && lists("0 l"))

        let first = try #require(timed.item)
        keys.press("0 2")
        keys.press("0 1")
        #expect(timed.use(first)?.optionID == first.content.options[0].id, "it can be changed")
        keys.press("0 f")
        #expect(timed.isFlagged(first))
        try await hold("0 f")
        #expect(timed.isFlagged(first))
        keys.press(enter)
        #expect(timed.item?.number == 2)
        // Both are still down.
        for _ in 0..<26 {
            keys.press(enter)
            keys.press("0 f")
            try await Task.sleep(for: .milliseconds(5))
            time.now += 0.1
        }
        let second = try #require(timed.item)
        #expect(second.number == 2 && !timed.isAnswered(second) && !timed.isFlagged(second))

        // An answer's key that stays down when the next question comes.
        try await settle()
        keys.press("0 3")
        #expect(timed.use(second)?.optionID == second.content.options[2].id)
        keys.press("0 n")
        #expect(timed.item?.number == 3)
        for _ in 0..<5 { window.layoutIfNeeded(); keys.press("0 3"); try await Task.sleep(for: .milliseconds(20)); time.now += 0.1 }
        try await hold("0 3")
        #expect(timed.item.map(timed.isAnswered) == false)
        try await wait { self.lists("0 p") }
        try await settle()
        keys.press("0 p")
        #expect(timed.item?.number == 2)

        keys.press(escape)
        for key in ["1", "[", "f", "/"] { keys.press(command(key)) }
        #expect(timed.screen == .running && timed.item?.number == 2 && navigation.sheet == nil && !timed.hidesClock)

        // The list opens by its key, and by Return on the last question. Escape closes only the list.
        try await settle()
        keys.press("0 l")
        try await wait { self.window.rootViewController?.presentedViewController != nil && self.lists(self.escape) }
        try await settle()
        keys.press("0 1")
        keys.press(escape)
        try await wait { self.window.rootViewController?.presentedViewController == nil && self.lists("0 1") }
        #expect(timed.screen == .running && timed.item?.number == 2)
        timed.go(to: try #require(timed.items.last))
        try await wait { self.keys.items.contains { $0.title == "Check the list" } }
        try await settle()
        #expect(!lists("0 n"))
        keys.press(enter)
        try await wait { self.window.rootViewController?.presentedViewController != nil }
        #expect(timed.screen == .running)
        try await wait { self.lists(self.escape) }
        try await settle()
        keys.press(escape)
        try await wait { self.window.rootViewController?.presentedViewController == nil }

        // Going over it.
        timed.end()
        try await wait { self.keys.items.contains { $0.title == "Pick another section" } }
        timed.review(timed.items.first { !timed.isRight($0) })
        try await wait { self.lists("0 n") }
        try await settle()
        let reviewed = timed.reviewed?.id
        keys.press("0 n")
        #expect(timed.reviewed != nil && timed.reviewed?.id != reviewed)
        try await wait { self.lists("0 p") }
        try await settle()
        keys.press("0 p")
        #expect(timed.reviewed?.id == reviewed)
        try await settle()
        keys.press(escape)
        #expect(timed.reviewed == nil && timed.screen == .results)
    }

    /// Return opens the first thing that isn't done.
    @Test func theWeekAndItsCheckUpWorkByKeys() async throws {
        let models = try await show(study(facts: true)), week = models.week
        navigation.openWeek()
        try await wait { week.plan != nil && self.keys.items.contains { $0.title == "Daily review" } }
        #expect(keys.items.allSatisfy { !$0.title.contains("Skip") && !$0.title.contains("Swap") })
        let plan = week.plan
        try await settle()
        keys.press(enter)
        #expect(navigation.screen == .review && week.plan == plan)

        navigation.openWeek()
        await week.startCheckUp(navigation)
        #expect(navigation.screen == .practice && models.practice.session?.isCheckUp == true)
        try await wait { self.lists("0 1") }
        try await settle()
        let first = try #require(models.practice.question)
        keys.press("0 1")
        try await wait { self.lists(self.enter) }
        keys.press(enter)
        #expect(models.practice.current?.optionID == first.content.options[0].id)
        try await hold(enter)
        #expect(models.practice.question == first)
        try await settle()
        keys.press(enter)
        #expect(models.practice.question != first)
    }

    // MARK: The menu

    @Test func theMenuLeadsToEveryShortcutAndEscapeClosesTheSheets() async throws {
        _ = try await show(study())
        try await wait { self.lists(self.command("/")) }
        keys.press(command("/"))
        for sheet in [Navigation.Sheet.shortcuts, .whatsNew] {
            if navigation.sheet == nil { navigation.sheet = sheet }
            #expect(navigation.sheet == sheet)
            try await wait { self.lists(self.escape) }
            try await settle()
            keys.press(escape)
            #expect(navigation.sheet == nil)
            try await wait { self.window.rootViewController?.presentedViewController == nil && !self.lists(self.escape) }
        }
        let groups = ShortcutList.groups
        #expect(Set(groups.map(\.id)).count == groups.count && groups.allSatisfy { Set($0.rows.map(\.id)).count == $0.rows.count })
    }

    /// The menu is where iPadOS looks for a key, so each may be there once.
    @Test func everyKeyIsListedOnceWithAName() async throws {
        let models = try await show(study())
        navigation.openPractice()
        try await settle()
        models.practice.start("enzymes", .freestyle)
        try await wait { self.lists("0 1") }
        #expect(Set(keys.items.map(\.id)).count == keys.items.count && keys.items.allSatisfy { !$0.title.isEmpty })
        #expect(keys.items.filter { !$0.isExtra }.map(\.title) == (1...models.practice.question!.content.options.count).map { "Answer \($0)" } + ["Finish now", "Today", "Tutor", "Recall", "Progress", "All shortcuts"])
    }

    @Test func todayStartsNothingWhileItAsksForTheDate() async throws {
        let study = try study()
        _ = try await show(study)
        #expect(study.asksForExamDay)
        try await settle()
        #expect(!lists(enter))
        study.setExamDay(LocalDay("2030-01-05")!)
        try await wait { self.lists(self.enter) }
    }

    // MARK: Recall

    private func session(_ study: StudyModel, _ exercise: RecallExercise, _ topicID: String) -> RecallSession { topicSession(study, exercise, topicID: topicID, length: 5) }

    @Test func aTypedCardHasNoKeyThatCountsAsAMiss() throws {
        let session = session(try study(), .name, FunctionalGroupDeck.topicID)
        var asked = false
        let empty = session.cardKeys { asked = true }
        #expect(titles(empty) == ["Type your answer"])
        empty[0].run()
        #expect(asked && session.result == nil)
        session.text = "nonsense"
        // Outside the field, Return only goes back to it. What is there may be half typed.
        #expect(titles(session.cardKeys()) == ["Type your answer"])
        asked = false
        session.cardKeys { asked = true }[0].run()
        #expect(asked && session.result == nil)
        session.reveal()
        #expect(titles(session.cardKeys()) == ["Next", "Next"] && session.cardKeys().map(\.key) == [.return, .space])
    }

    @Test func aCardSheRatesTakesThreeKeys() throws {
        let study = try study(facts: true)
        let card = try #require(study.cards.all.first { !$0.isTyped && $0.exercise == .facts }), session = ScreenModels(study: study, account: Harness().app()).session
        session.start(topicID: card.topicID, cards: [card])
        #expect(titles(session.cardKeys()) == ["Show answer", "Show answer"])
        session.cardKeys()[0].run()
        #expect(session.isRevealed && session.cardKeys().map(\.key) == ["1", "2", "3"] && titles(session.cardKeys()) == session.actions.map(\.title))
        session.cardKeys()[0].run()
        #expect(session.isOver && session.right == 1)
    }

    @Test func arrowsMoveAStepByOne() throws {
        let study = try study(facts: true), card = try #require(study.cards.all.first { $0.exercise == .order })
        let session = ScreenModels(study: study, account: Harness().app()).session
        session.start(topicID: card.topicID, cards: [card])
        let steps = session.steps.map(\.id)
        #expect(session.cardKeys().isEmpty, "the order it starts in can't be checked")
        #expect(session.moveStep(nil, by: 1) == steps[0] && session.steps.map(\.id) == steps, "the first press only picks a step")
        #expect(session.moveStep(steps[0], by: -1) == steps[0] && session.steps.map(\.id) == steps, "already at the top")
        #expect(session.moveStep(steps[0], by: 1) == steps[0] && session.steps.map(\.id) == [steps[1], steps[0]] + steps.dropFirst(2))
        #expect(titles(session.cardKeys()) == ["Check answer"])
    }

    // MARK: Lessons

    /// One press answers, so a key held down must not answer the next question too.
    @Test func aHeldKeyAnswersOneQuestion() async throws {
        let models = try await show(study()), lesson = try #require(models.lessons.first { $0.lesson == .operons })
        navigation.open(.operons as Lesson)
        try await wait { self.lists("0 3") }
        try await settle()
        keys.press("0 3")
        #expect(lesson.progress.answers.count == 1 && lesson.solvedCount == 1, "3 is right")
        try await wait { self.keys.items.contains { $0.title == "Answer 1" } }
        try await hold("0 3")
        for _ in 0..<5 { keys.press("0 3"); time.now += 0.1 }
        #expect(lesson.progress.answers.count == 1, "still held")
        time.now += 2
        keys.press("0 3")
        #expect(lesson.progress.answers.count == 2)
    }

    /// The reply can finish between what the page shows and the press.
    @Test func escapeNeverSends() async throws {
        let service = HangingTutor(), study = try study(), chat = TutorChat(conversationID: "keys", study: study, service: service)
        var sent = 0
        func keys() -> [KeyAction] { chat.chatKeys(canSend: { chat.canSend }) { sent += 1; chat.send() } }
        #expect(keys().isEmpty)
        chat.draft = "Why?"
        let send = keys()
        #expect(titles(send) == ["Send"])
        send[0].run()
        for _ in 0..<1000 where !chat.isReplying { await Task.yield() }
        let stop = keys()
        #expect(stop.count == 2 && chat.isReplying && sent == 1)
        send[0].run()
        #expect(sent == 1, "already on its way")
        stop.first { $0.key == .escape }?.run()
        await chat.task?.value
        #expect(!chat.isReplying)
        chat.draft = "A draft"
        for action in stop { action.run() }
        #expect(sent == 1 && chat.draft == "A draft")
    }

    @Test func anOlderLessonsKeysAnswerTheOpenQuestion() throws {
        let study = try study(), models = ScreenModels(study: study, account: Harness().app())
        for tutor in models.lessons {
            for step in tutor.lesson.steps {
                let keys = tutor.questionKeys
                #expect(keys.filter { !$0.isExtra }.count == step.options.count)
                let right = try #require(step.options.firstIndex { $0.id == step.item.keyID })
                keys[right].run()
                #expect(tutor.progress.answers[step.id] == step.item.keyID)
                if titles(tutor.questionKeys).first == "Try a follow-up" { tutor.questionKeys[0].run() }
            }
            #expect(tutor.isAtEnd && tutor.questionKeys.isEmpty)
        }
    }

    @Test func aGuidedLessonWorksByKeys() async throws {
        let study = try study(facts: true), models = ScreenModels(study: study, account: Harness().app())
        await models.guided.load()
        let lesson = try #require(models.guided.model("lesson.enzymes")), start = lesson.position
        func key(_ key: KeyEquivalent) -> KeyAction? { lesson.questionKeys.first { $0.key == key } }
        #expect(key(.return) == nil, "nothing to check yet")
        let right = try #require(lesson.question.options.firstIndex { $0.id == lesson.question.item.keyID })
        lesson.questionKeys[right].run()
        #expect(lesson.picked == lesson.question.item.keyID && key(.space) == nil)
        key(.return)?.run()
        #expect(lesson.isSettled && lesson.position == start && key("1") == nil)
        key(.space)?.run()
        #expect(lesson.position != start)
    }
}
