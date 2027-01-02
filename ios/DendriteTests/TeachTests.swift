import DendriteCore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// "Teach Pip" on screen and with the app's own files. What it does is tested in the package.
@MainActor final class TeachTests {
    private final class Replies: TutorService {
        var texts: [String] = []
        var signInID: String?
        func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
            try willSend()
            if texts.isEmpty { throw CancellationError() }
            onText(texts.removeFirst())
        }
    }
    private let replies = Replies()

    private func launch() async throws -> (study: StudyModel, models: ScreenModels, shelf: TeachShelf, account: AppModel) {
        var starter = try StarterBank.demo()
        starter.teach = try #require(StarterBank.standard()).teach
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, factCards: CardLibrary.bundled(nil)), account = Harness().app()
        let models = ScreenModels(study: study, account: account)
        await models.guided.load()
        account.signIn()
        await account.task?.value
        return (study, models, TeachShelf(study: study, practice: models.practice, service: replies), account)
    }

    @Test func theAppHasTheShippedTopicsAndTheirLessons() async throws {
        let app = try await launch(), topics = app.study.starter?.teach ?? []
        #expect(topics.count == 3 && app.models.gaps.teach.offer(on: "alcohols") != nil, "connected in the demo")
        for topic in topics {
            let lesson = try #require(app.models.guided.lesson(on: topic.id)), titles = lesson.steps.map(\.title)
            for point in topic.points { #expect(titles.contains(point.step), "\(point.id)") }
        }
    }

    private struct Control { let (label, frame, isButton): (String, CGRect, Bool) }

    /// Otherwise the system lists none of them.
    private func showControls() {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
    }

    /// What VoiceOver reaches, in its order, on a page that is given the height it needs.
    private func controls(_ page: some View, _ width: CGFloat) throws -> [Control] {
        let navigation = Navigation()
        // From the topic's page, as in the app.
        for _ in 0..<2 { navigation.openTutorTopic("enzyme_control") }
        showControls()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: width, height: 12_000)
        window.rootViewController = UIHostingController(rootView: page.environment(navigation).environment(Connectivity()).dynamicTypeSize(.accessibility5))
        window.makeKeyAndVisible()
        for _ in 0..<6 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
        return reached(window)
    }

    private func reached(_ window: UIWindow) -> [Control] {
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

    /// Each button is there by name, large enough, inside the page and clear of the others. The texts come in this order.
    private func expect(_ controls: [Control], _ names: [String], order: [String], _ width: CGFloat) {
        let buttons = controls.filter(\.isButton), labels = controls.map(\.label).joined(separator: "\n")
        for name in names { #expect(buttons.contains { $0.label == name && $0.frame.height >= 43.5 && $0.frame.width >= 43.5 }, "\(name) in \(buttons.map(\.label))") }
        for control in controls { #expect(control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5 && control.frame.maxY <= 12_000, "\(control.label) \(control.frame)") }
        for (index, one) in buttons.enumerated() { for other in buttons[(index + 1)...] { #expect(!one.frame.insetBy(dx: 1, dy: 1).intersects(other.frame), "\(one.label) and \(other.label)") } }
        let places = order.map { labels.range(of: $0)?.lowerBound }
        #expect(!places.contains(nil) && zip(places, places.dropFirst()).allSatisfy { $0! < $1! }, "\(order) in \(labels)")
    }

    /// The longest topic, at the largest text, on a narrow window and a wide one.
    @Test(arguments: [CGFloat(375), 820, 1180]) func everyStepFitsAndReads(_ width: CGFloat) async throws {
        let app = try await launch(), id = "enzyme_control"
        let page = TeachPage(shelf: app.shelf, guided: app.models.guided, account: app.account, topicID: id)
        app.shelf.open(id)
        let exercise = try #require(app.shelf.exercise(id)), site = try #require(exercise.topic.point("competitive_site"))
        var found = try controls(page, width)
        expect(found, ["Back", "Send", "Just see the points"], order: ["Teach Pip", exercise.topic.opening, "microphone", "Demo mode"], width)
        replies.texts = [#"{"covered":[{"point":"competitive_site","words":"sits in the active site"}],"wrong":[{"point":"noncompetitive_rates","words":"Km goes up for both"}],"next":"none"}"#]
        exercise.draft = "It sits in the active site. Km goes up for both."
        exercise.send()
        await exercise.task?.value
        found = try controls(page, width)
        expect(found, ["Send", "Stop and see the points"], order: [exercise.topic.opening, "You said: It sits", "not sure about this part", "microphone"], width)
        exercise.draft = "I don't know"
        exercise.send()
        await exercise.task?.value
        expect(try controls(page, width), ["Try again", "Next question", "Edit what you wrote", "See the points"], order: ["You said: I don't know", "didn’t answer", "Demo mode"], width)
        exercise.finish()
        found = try controls(page, width)
        expect(found, ["Back", "Done", "In the lesson: \(site.step)"], order: ["Here’s how it went", "You covered", site.text, "Not covered yet", "Km goes up for both", "The right version"], width)
        app.shelf.begin(id)
        app.shelf.open(id)
        try #require(app.shelf.exercise(id)).finish()
        found = try controls(page, width)
        expect(found, ["Done"], order: ["Here are the points", "another time", site.text], width)
        #expect(!found.contains { $0.label.contains("Thanks") || $0.label.contains("deleted") || $0.label.contains("Not covered") }, "she wrote nothing")
    }

    /// After a long answer at the largest text, the message and its first button would be far below the screen.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)]) func aFailedReplyIsInView(_ size: CGSize) async throws {
        let app = try await launch(), id = "enzyme_control", navigation = Navigation()
        showControls()
        for _ in 0..<2 { navigation.openTutorTopic(id) }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: TeachPage(shelf: app.shelf, guided: app.models.guided, account: app.account, topicID: id).environment(navigation).environment(Connectivity()).dynamicTypeSize(.accessibility5))
        window.makeKeyAndVisible()
        func update(_ count: Int = 6) { for _ in 0..<count { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
        update()
        let exercise = try #require(app.shelf.exercise(id))
        exercise.draft = String(repeating: "A competitive inhibitor sits in the active site. ", count: 30)
        exercise.send()
        update()
        await exercise.task?.value
        update(30)
        #expect(exercise.isStuck)
        for label in ["didn’t answer", "Try again"] {
            let frame = try #require(reached(window).first { $0.label.contains(label) }?.frame, "\(label)")
            #expect(frame.minY >= 0 && frame.maxY <= size.height, "\(label) \(frame)")
        }
    }

    /// From the tour or What's new, on a page where it is further down than the screen shows.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)], [DynamicTypeSize.large, .accessibility5])
    func itsButtonIsInViewFromWhatsNew(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let app = try await launch(), navigation = Navigation(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        showControls()
        app.models.finishTours()
        window.rootViewController = UIHostingController(rootView: RootView(study: app.study, account: app.account, navigation: navigation, models: app.models).dynamicTypeSize(type))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        navigation.open(try #require(WhatsNew.teach.items.first?.place), app.models.practice) { app.models.topic(with: $0) }
        #expect(navigation.screen == .tutorTopic("alcohols"))
        for _ in 0..<100 where navigation.wantedExercise != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(navigation.wantedExercise == nil)
        for _ in 0..<5 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        let page = try #require(scrolls(window).first { $0.bounds.width > size.width * 0.9 }), button = try #require(reached(window).first { $0.isButton && $0.label.hasPrefix(app.models.gaps.teach.title) })
        #expect(page.convert(page.bounds, to: window).insetBy(dx: -1, dy: -1).contains(button.frame), "\(button.frame)")
    }

    /// The real root view in both directions. Nothing is wider than the screen.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)], [DynamicTypeSize.large, .accessibility5])
    func itFitsTheScreen(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let app = try await launch(), navigation = Navigation(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        app.models.finishTours()
        window.rootViewController = UIHostingController(rootView: RootView(study: app.study, account: app.account, navigation: navigation, models: app.models).dynamicTypeSize(type))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        func update() { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
        func widest(_ view: UIView) -> CGFloat { max((view as? UIScrollView)?.contentSize.width ?? 0, view.subviews.map(widest).max() ?? 0) }
        let shelf = app.models.gaps.teach
        navigation.openTeach("alcohols", shelf)
        update()
        let exercise = try #require(shelf.exercise("alcohols"), "its page opened it")
        #expect(widest(window) <= size.width)
        exercise.draft = "A strong base takes the hydrogen from the alcohol's oxygen and leaves an alkoxide ion."
        exercise.send()
        await exercise.task?.value
        update()
        #expect(widest(window) <= size.width && exercise.place.covered.map(\.point) == ["alkoxide"], "the demo judges sensibly")
        exercise.finish()
        update()
        #expect(widest(window) <= size.width && exercise.isOver)
    }
}

extension TeachShelf: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension TeachExercise: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
