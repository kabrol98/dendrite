import DendriteCore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// "Fix Pip's mistake" on screen and with the app's own files. What it does is tested in the package.
@MainActor final class WorkedMistakeTests {
    private typealias App = (study: StudyModel, models: ScreenModels, shelf: WorkedMistakeShelf, notebook: NotebookModel)
    private let clock = StudyClock()
    private let odd = "wm.enzymes.add_first", even = "wm.enzymes.carry"

    private func launch(shipped: [WorkedMistake] = []) async throws -> App {
        var starter = try StarterBank.demo()
        let ideas = ["odd", "even"].map { ["id": $0, "name": "The \($0) idea", "mix_up": "Thinks \($0) sums are larger"] }
        starter.worked = shipped.isEmpty ? try StarterBank.demoMistakes(StudyIdea.named(in: [MockProvider.json(["topics": ["enzymes": ideas]])])) : shipped
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study) { "Thinks \($0) sums are larger" }
        await models.gaps.notebook.update()
        return (study, models, models.gaps.worked, models.gaps.notebook)
    }

    @Test func theVerdictIsAboutTheFirstWrongStep() {
        #expect(WorkedMistakePage.verdict(picked: 1, wrong: 1) == "Yes, step 2 is where it goes wrong" && WorkedMistakePage.detail(picked: 1, wrong: 1) == nil)
        #expect(WorkedMistakePage.verdict(picked: 0, wrong: 1) == "It first goes wrong in step 2" && WorkedMistakePage.detail(picked: 0, wrong: 1) == "Step 1 is fine.")
        #expect(WorkedMistakePage.detail(picked: 2, wrong: 1) == "You picked step 3, which follows from the earlier slip.")
    }

    /// As the app loads them, with the real ideas. Without this no answer could sort out a note.
    @Test func itsQuestionHasItsIdeaInTheApp() throws {
        let urls = try #require(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "ideas")), library = try #require(CardLibrary.bundled(nil))
        let ideas = try StudyIdea.named(in: urls.map { try Data(contentsOf: $0) }).filter { $0.topicID == "enzymes" }, worked = try StarterBank.demoMistakes(ideas)
        let loaded = GapModel.bundled(library, try StarterBank.bundled().questions, worked)
        #expect(worked.count == 2)
        for mistake in worked { #expect(loaded.lazy.compactMap { $0.idea(for: mistake.id) }.first?.id == mistake.ideaID) }
    }

    @Test func theAppHasTheShippedProblemsAndNoSamples() throws {
        let bank = try #require(StarterBank.standard())
        #expect(bank.worked.count >= 10 && Set(bank.worked.map(\.id)).isDisjoint(with: [odd, even]) && bank.allQuestions.count == bank.questions.count + bank.worked.count)
    }

    // MARK: On screen

    /// The real root view at the largest text, in both directions. The fields and buttons need names.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)], [DynamicTypeSize.large, .accessibility5])
    func everyStepFits(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let app = try await launch(), navigation = Navigation(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        app.models.finishTours()
        window.rootViewController = UIHostingController(rootView: RootView(study: app.study, account: Harness().app(), navigation: navigation, models: app.models).dynamicTypeSize(type))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        func update() { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
        func widest(_ view: UIView) -> CGFloat { max((view as? UIScrollView)?.contentSize.width ?? 0, view.subviews.map(widest).max() ?? 0) }
        navigation.open(try #require(app.shelf.offer(on: "enzymes")))
        update()
        let exercise = try #require(app.shelf.exercise, "its page opened it")
        #expect(widest(window) <= size.width)
        exercise.pick(1)
        update()
        #expect(widest(window) <= size.width)
        exercise.compare()
        update()
        #expect(widest(window) <= size.width)
        exercise.askQuestion()
        update()
        exercise.run.pick("b")
        exercise.run.check()
        update()
        #expect(try app.study.store.setting(WorkedMistakeShelf.key) == nil, "the page takes in the answer")
        exercise.finish()
        update()
        #expect(widest(window) <= size.width && exercise.isOver)
    }

    /// From the tour or What's new, on a page where it is further down than the screen shows.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)], [DynamicTypeSize.large, .accessibility5])
    func itsButtonIsInViewFromWhatsNew(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        let app = try await launch(), navigation = Navigation(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        app.models.finishTours()
        window.rootViewController = UIHostingController(rootView: RootView(study: app.study, account: Harness().app(), navigation: navigation, models: app.models).dynamicTypeSize(type))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        navigation.open(.exercise(.workedMistake), app.models.practice) { app.models.topic(with: $0) }
        #expect(navigation.screen == .tutorTopic("enzymes"))
        for _ in 0..<100 where navigation.wantedExercise != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(navigation.wantedExercise == nil)
        for _ in 0..<5 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        let page = try #require(scrolls(window).first { $0.bounds.width > size.width * 0.9 }), button = try #require(controls(in: window).first { $0.isButton && $0.label.hasPrefix(app.shelf.title) })
        #expect(page.convert(page.bounds, to: window).insetBy(dx: -1, dy: -1).contains(button.frame), "\(button.frame)")
    }

    private struct Control { let (label, frame, isButton): (String, CGRect, Bool) }

    /// What VoiceOver reaches on the page, which is given the height it needs.
    private func controls(_ app: App, _ id: String, _ width: CGFloat) throws -> [Control] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: width, height: 12_000)
        window.rootViewController = UIHostingController(rootView: WorkedMistakePage(gaps: app.models.gaps, mistakeID: id).environment(Navigation()).environment(Connectivity()).dynamicTypeSize(.accessibility5))
        window.makeKeyAndVisible()
        for _ in 0..<6 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
        return controls(in: window)
    }

    private func controls(in window: UIWindow) -> [Control] {
        var (found, seen): ([Control], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(Control(label: object.accessibilityLabel ?? "", frame: window.convert(object.accessibilityFrame, from: nil), isButton: object.accessibilityTraits.contains(.button))) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }

    /// Each button is there by name, large enough, inside the page and clear of the others.
    private func expect(_ controls: [Control], _ names: [String], _ width: CGFloat) {
        let buttons = controls.filter(\.isButton)
        for name in names { #expect(buttons.contains { $0.label == name && $0.frame.height >= 44 && $0.frame.width >= 44 }, "\(name) in \(buttons.map(\.label))") }
        for control in controls { #expect(!control.label.isEmpty && control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5 && control.frame.maxY <= 12_000, "\(control.label) \(control.frame)") }
        for (index, one) in buttons.enumerated() { for other in buttons[(index + 1)...] { #expect(!one.frame.insetBy(dx: 1, dy: 1).intersects(other.frame), "\(one.label) \(one.frame) and \(other.label) \(other.frame)") } }
    }

    /// The longest chemistry problem in the app, at the largest text.
    @Test(arguments: [CGFloat(375), 744, 1180]) func theLongestChemistryProblemFits(_ width: CGFloat) async throws {
        func length(_ mistake: WorkedMistake) -> Int {
            ([mistake.problem, mistake.why, mistake.question.content.prompt] + mistake.steps + mistake.fixedSteps + mistake.question.content.options.map(\.text)).map(\.count).reduce(0, +)
        }
        let bank = try #require(StarterBank.standard()), chemistry = Set(bank.syllabus.topics.filter { $0.categoryID.hasPrefix("5") }.map(\.id))
        let mistake = try #require(bank.worked.filter { chemistry.contains($0.topicID) }.max { length($0) < length($1) }), content = mistake.question.content
        let app = try await launch(shipped: [mistake])
        #expect(app.notebook.save(NoteDraft(sentence: "I mix these up.", point: .init(topicID: mistake.topicID, subtopic: content.subtopic, ideaID: mistake.ideaID))))
        let steps = mistake.steps.enumerated().map { "Step \($0 + 1). \($1)" }
        var page = try controls(app, mistake.id, width)
        expect(page, steps, width)
        #expect(!page.contains { $0.label == "See what went wrong" })
        let exercise = try #require(app.shelf.exercise)
        exercise.pick(mistake.wrongStep)
        page = try controls(app, mistake.id, width)
        expect(page, steps + ["See what went wrong"], width)
        #expect(page.contains { $0.label == "Your explanation, optional" && $0.frame.height >= 44 })
        exercise.write("The change is the wrong way round.")
        exercise.compare()
        expect(try controls(app, mistake.id, width), ["Try a new question"], width)
        exercise.askQuestion()
        expect(try controls(app, mistake.id, width), content.options.map(\.text) + ["Check"], width)
        exercise.run.pick(content.keyID)
        exercise.run.check()
        expect(try controls(app, mistake.id, width), ["Looks wrong"], width)
        exercise.finish()
        expect(try controls(app, mistake.id, width), ["Done", "Open notebook"], width)
    }
}

// A failed check prints what it read. Without these that is the whole app with every card, which takes half a minute each.
extension StudyModel: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension ScreenModels: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension NotebookModel: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension WorkedMistakeShelf: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension WorkedMistakeExercise: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
