import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Missed questions that come back across topics, and what Today and the session page do with them. Made-up sums on real files.
@MainActor final class DueQuestionTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Every model the screens use, on the same file, as after a relaunch.
    private func launch(_ file: String = "study", _ starter: StarterBank? = try? .demo()) throws -> ScreenModels {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: file).path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
        return models(study)
    }

    private func models(_ study: StudyModel) -> ScreenModels {
        let models = ScreenModels(study: study, account: Harness().app())
        models.practice = PracticeModel(study: study, uptime: { [clock] in clock.uptime })
        return models
    }

    private func step(_ models: ScreenModels) -> TodayStep {
        .next(lessons: [models.tutor, models.operons], sessions: models.practice, plan: models.plan, examLog: models.examLog)
    }

    private func answer(_ model: PracticeModel, right: Bool = true) throws {
        let content = try #require(model.question).content
        model.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
    }

    /// Misses this many new questions and closes the report. Returns their IDs.
    @discardableResult
    private func miss(_ model: PracticeModel, _ topic: String, _ count: Int = 1) throws -> [String] {
        model.start(topic, .freestyle)
        var missed: [String] = []
        for index in 0..<count {
            if index > 0 { model.next() }
            missed.append(try #require(model.current?.questionID))
            try answer(model, right: false)
        }
        model.finish()
        model.closeReport()
        clock.advance(minutes: 1)
        return missed
    }

    private func finish(_ tutor: TutorModel) { for step in tutor.lesson.steps { tutor.answer(step, step.item.keyID) } }

    // MARK: On screen

    private func show(_ view: some View, size: CGSize) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        update(window)
        return window
    }

    private func update(_ window: UIWindow) {
        for _ in 0..<12 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
        }
    }

    /// Presses a button as VoiceOver does. SwiftUI only builds that tree while something asks for it.
    private func tap(_ label: String, in window: UIWindow) throws {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        update(window)
        var seen: Set<ObjectIdentifier> = []
        func find(_ object: NSObject, _ depth: Int) -> NSObject? {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
            if object.isAccessibilityElement, object.accessibilityLabel == label, object.accessibilityTraits.contains(.button) { return object }
            let count = object.accessibilityElementCount(), indexed = count == NSNotFound ? [] : (0..<max(0, count)).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            let children = indexed + (object.accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((object as? UIView)?.subviews ?? [])
            for child in children { if let found = find(child, depth + 1) { return found } }
            return nil
        }
        let button = try #require(find(window, 0), "\(label)")
        #expect(button.accessibilityActivate())
    }

    private func scrollView(_ window: UIWindow) throws -> UIScrollView {
        func find(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find) }
        return try #require(find(window).max { $0.contentSize.height < $1.contentSize.height })
    }

    /// Start is in a bar below the list, which leaves most of the screen to the topics.
    @Test(arguments: [CGSize(width: 820, height: 1000), CGSize(width: 1180, height: 680)], [DynamicTypeSize.large, .accessibility5])
    func startStaysBelowTheTopics(size: CGSize, type: DynamicTypeSize) throws {
        let models = try launch("full", .fullDemo())
        let window = try show(PracticeView(model: models.practice, topUps: models.topUps).environment(Navigation()).dynamicTypeSize(type), size: size)
        defer { window.isHidden = true }
        let bar = try scrollView(window).adjustedContentInset.bottom - window.safeAreaInsets.bottom
        #expect(bar >= 60 && bar < size.height * 0.35, "\(bar)")
    }

    @Test func atTheLargestTextTheVerdictShowsFirst() throws {
        var file = try JSONSerialization.jsonObject(with: StarterBank.demoFile("1A", ["enzymes": 1])) as! [String: Any], questions = file["questions"] as! [[String: Any]]
        questions[0]["explanation"] = String(repeating: "This made-up sum has a long explanation. ", count: 20)
        file["questions"] = questions
        let models = try launch("long", StarterBank(files: [JSONSerialization.data(withJSONObject: file)])), model = models.practice
        model.start("enzymes", .five)
        let window = try show(PracticeView(model: model, topUps: models.topUps).environment(Navigation()).dynamicTypeSize(.accessibility5), size: CGSize(width: 1180, height: 680))
        defer { window.isHidden = true }
        let scroll = try scrollView(window), before = scroll.contentSize.height
        try answer(model)
        update(window)
        update(window)
        // The feedback starts near where the page ended before, so that is what the top of the screen shows.
        #expect(scroll.contentSize.height > before + 680 && scroll.contentOffset.y > 0 && scroll.contentOffset.y < before, "\(scroll.contentOffset.y) of \(before)")
    }

    /// With nothing logged there is no list to see first.
    @Test func theFirstMissedQuestionOpensTheFormDirectly() async throws {
        let models = try launch(), navigation = Navigation(), study = models.practice.study
        models.finishTours()
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.examLog.exam), mistakes = models.exams.mistakes
        navigation.openLog(exam, in: mistakes)
        #expect(navigation.sheet == .logMistake(exam.id))
        let window = try show(RootView(study: study, account: Harness().app(), navigation: navigation, models: models), size: CGSize(width: 820, height: 1180))
        defer { window.isHidden = true }
        update(window)
        func bars(_ view: UIView) -> [UINavigationBar] { ((view as? UINavigationBar).map { [$0] } ?? []) + view.subviews.flatMap(bars) }
        #expect(window.rootViewController?.presentedViewController.flatMap { bars($0.view).first?.topItem?.title } == "Missed question")
        try tap("Done", in: window)
        try await wait(for: "the form to close") { navigation.sheet == nil && window.rootViewController?.presentedViewController == nil }
        #expect(navigation.destination == .today && mistakes.count(exam.id) == 0)

        let editor = MistakeEditor(mistakes, examID: exam.id, exam: exam)
        editor.draft.section = .cars
        editor.draft.reason = MistakeReason.allCases.first
        #expect(!editor.save() && mistakes.count(exam.id) == 1)
        navigation.openLog(exam, in: mistakes)
        #expect(navigation.sheet == .examLog(exam.id))
    }

    @Test func theExamPromptOpensThatExamsLog() throws {
        let models = try launch(), navigation = Navigation(), study = models.practice.study
        models.finishTours()
        models.exams.add("Trial", on: clock.now.localDay)
        navigation.sheet = .examLog(try #require(models.examLog.exam).id)
        let window = try show(RootView(study: study, account: Harness().app(), navigation: navigation, models: models), size: CGSize(width: 820, height: 1180))
        defer { window.isHidden = true }
        update(window)
        func bars(_ view: UIView) -> [UINavigationBar] { ((view as? UINavigationBar).map { [$0] } ?? []) + view.subviews.flatMap(bars) }
        let sheet = try #require(window.rootViewController?.presentedViewController)
        #expect(bars(sheet.view).first?.topItem?.title == "Mistakes")
    }
}
