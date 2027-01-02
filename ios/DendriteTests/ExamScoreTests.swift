import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Made-up exams and scores. The clock starts on Wednesday, December 30, 2026, at 15:00.
@MainActor final class ExamScoreTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name + ".sqlite").path(percentEncoded: false) }
    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "live") throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
    }
    private func plan(_ name: String = "live") throws -> ExamPlanModel { ExamPlanModel(study: try study(name)) }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }

    @discardableResult
    private func add(_ plan: ExamPlanModel, _ name: String, _ on: String, _ scores: [Int] = []) throws -> String {
        plan.add(name, on: day(on))
        let exam = try #require(plan.plan.exams.last)
        if !scores.isEmpty {
            let editor = try #require(ScoreEditor(plan, examID: exam.id))
            for (section, score) in zip(ExamSection.allCases, scores) { editor.draft[section] = "\(score)" }
            #expect(editor.save())
        }
        return exam.id
    }
    private func numbers(_ plan: ExamPlanModel, _ id: String) -> [Int?] { ExamSection.allCases.map { plan.scores.result(id)?.sections[$0] } }

    // MARK: Drafts that can't be read or cleared

    private func failing() throws -> (FailingStore, StudyModel) {
        let store = FailingStore()
        return (store, try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now }))
    }
    private func draft(_ cars: String) -> ScoreDraft { var draft = ScoreDraft(); draft[.cars] = cars; return draft }

    // MARK: Backups

    private func restore(_ source: StudyModel, into target: StudyModel) async throws {
        let file = folder.appending(path: UUID().uuidString)
        try #require(source.store as? SQLiteStudyStore).writeBackup(to: file)
        let model = BackupModel(study: target, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        try #require(model.pending != nil)
        model.restore()
        #expect(target.generation == 1 && model.notice == nil)
    }

    // MARK: What they must not reach

    private func practice(_ models: ScreenModels, _ answers: [Bool]) throws {
        models.practice.start("enzymes", .freestyle)
        for isRight in answers {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        models.practice.finish()
        models.practice.closeReport()
    }

    /// Today can stay open all day, and past midnight.
    @Test func anOpenTodayKeepsTheOfferUpToDate() async throws {
        let study = try study(), account = Harness().app(), models = ScreenModels(study: study, account: account)
        models.finishTours()
        let id = try add(models.exams, "Trial", "2026-12-30")
        try add(models.exams, "Next", "2026-12-31")
        let window = try window(CGSize(width: 820, height: 1180), RootView(study: study, account: account, navigation: Navigation(), models: models))
        defer { window.isHidden = true }
        #expect(models.scorePrompt.exam == nil)
        clock.advance(minutes: 120)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        #expect(models.scorePrompt.exam?.id == id)
        clock.advance(minutes: 7 * 60)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        #expect(models.exams.today == day("2026-12-31") && models.scorePrompt.exam == nil, "midnight isn't the evening of the next exam")
    }

    // MARK: Screens

    private func update(_ window: UIWindow) { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
    private func window(_ size: CGSize, _ view: some View) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        update(window)
        return window
    }
    private func views<View: UIView>(_ type: View.Type, in view: UIView) -> [View] { ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) } }

    private struct Control { let (label, frame, isButton): (String, CGRect, Bool) }
    /// Everything VoiceOver can reach, with its frame in the window. SwiftUI only builds this tree while something asks for it.
    private func controls(in window: UIWindow) -> [Control] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        update(window)
        var (found, seen): ([Control], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement || object is UITextField {
                // Late in a long run, a text field's accessibility frame can be empty, though the field itself isn't.
                let frame = (object as? UITextField).map { $0.convert($0.bounds, to: window) } ?? window.convert(object.accessibilityFrame, from: nil)
                found.append(Control(label: object.accessibilityLabel ?? "", frame: frame, isButton: object.accessibilityTraits.contains(.button)))
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }
    private func expectInside(_ controls: [Control], _ width: CGFloat) {
        for control in controls {
            #expect(control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5 && control.frame.width > 20 && control.frame.height > 10, "\(control.label) \(control.frame)")
        }
    }

    /// Each control by itself, since what is cut off doesn't make the page wider.
    @Test(arguments: [CGFloat(375), 820, 1180], [DynamicTypeSize.large, .accessibility5]) func everyControlOnTheCardIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let models = ScreenModels(study: try study(), account: Harness().app()), plan = models.exams
        try practice(models, [true, false, false, false, false])
        try add(plan, "A practice exam with quite a long name", "2026-12-10", [124, 126, 120, 128])
        try add(plan, "Second exam", "2026-12-15", [125, 126, 121, 128])
        try add(plan, "Without scores", "2026-12-20")
        let card = PracticeExamsCard(plan: plan, strengths: models.strengths, sessions: models.practice, timed: models.timed).environment(Navigation())
        let window = try window(CGSize(width: width, height: 6000), card.frame(maxHeight: .infinity, alignment: .top).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let shown = controls(in: window), buttons = shown.filter(\.isButton)
        for label in ["Bio/Biochem topic", "Change scores for A practice exam", "Change scores for Second exam", "Add scores from Without scores", "All practice exams"] {
            #expect(buttons.contains { $0.label.contains(label) && $0.frame.height >= 44 }, "\(label) in \(buttons.map(\.label))")
        }
        for section in ExamSection.allCases { #expect(shown.contains { $0.label.hasPrefix(section.title + ".") }) }
        expectInside(shown, width)
    }

    @Test(arguments: [CGFloat(375), 700], [DynamicTypeSize.large, .accessibility5]) func everyFieldOfTheSheetIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30", [124])
        var draft = try #require(plan.scores.result(id).map(ScoreDraft.init))
        (draft[.cars], draft[right: .organicChemistry], draft[total: .organicChemistry]) = ("999", "100", "100")
        #expect(plan.scores.keep(draft, for: id))
        let window = try window(CGSize(width: width, height: 6000), ScoreSheet(plan: plan, examID: id).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let fields = ExamSection.allCases.map { "\($0.title) score" } + ReportSubject.allCases.flatMap { ["\($0.title), number right", "\($0.title), number of questions"] }
        // A slow computer can need longer to lay out the first sheet.
        var shown = controls(in: window)
        for _ in 0..<40 where views(UITextField.self, in: window).count < fields.count { shown = controls(in: window) }
        let found = views(UITextField.self, in: window), seen = "\(found.map { "\($0.accessibilityLabel ?? "no name") \($0.convert($0.bounds, to: window))" })"
        #expect(found.count == fields.count && found.allSatisfy { $0.bounds.width >= 60 && $0.bounds.height >= 20 }, "\(seen)")
        // Late in a long run on GitHub, the fields had no names, though everything else had. A plain field that surely has one tells whether that is iOS or the sheet.
        let named = Set(fields).isSubset(of: shown.map(\.label))
        if !named {
            let plain = try self.window(CGSize(width: width, height: 400), Form { TextField("", text: .constant("")).accessibilityLabel("Plain field") })
            defer { plain.isHidden = true }
            let isNaming = controls(in: plain).contains { $0.label == "Plain field" }
            print("Fields without their names. A plain field has \(isNaming ? "its name" : "none either"). \(seen)")
            #expect(!isNaming, "\(seen)")
        }
        for label in ["Cancel", "Save", "Delete these scores", "A section score is from 118 to 132."] { #expect(shown.contains { $0.label == label }, "\(label)") }
        expectInside(shown.filter { !$0.label.contains("scroll bar") }, width)
    }

    /// None, one and several exams, at every width.
    // MARK: Imported reports

    private func imported(_ plan: ExamPlanModel, _ change: (inout ReportFixture) -> Void = { _ in }) throws {
        var fixture = ReportFixture()
        change(&fixture)
        #expect(ReportImport(plan, try ReportPDF.read(fixture.data())).save())
    }

    @Test(arguments: [CGFloat(375), 820, 1180], [DynamicTypeSize.large, .accessibility5]) func everyControlOfTheReportsIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let models = ScreenModels(study: try study(), account: Harness().app()), plan = models.exams
        try imported(plan) { ($0.name, $0.taken, $0.ago) = ("Trial 2", "11/22/26", 41); $0.areas[0].1 = 12; $0.areas[1].1 = 13 }
        try imported(plan)
        let card = PracticeExamsCard(plan: plan, strengths: models.strengths, sessions: models.practice, timed: models.timed).environment(Navigation())
        let window = try window(CGSize(width: width, height: 9000), card.frame(maxHeight: .infinity, alignment: .top).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let shown = controls(in: window)
        for label in ["Import a report", "Everything in the report on Trial 3"] { #expect(shown.contains { $0.label == label && $0.isButton && $0.frame.height >= 44 }, "\(label)") }
        #expect(shown.contains { $0.label == "Foundational concept 1, Proteins, genes and metabolism. 17 of 30 right, 57%. Was 12 of 30 (40%) on Trial 2, Nov 22." })
        #expect(shown.contains { $0.label == "Foundational concept 10, Inequality. 3 of 4 right, 75%." }, "too few to compare")
        #expect(!shown.contains { $0.label == "Everything in the report on Trial 2" }, "only the newest is open")
        expectInside(shown, width)
    }

    @Test(arguments: [CGFloat(375), 700], [DynamicTypeSize.large, .accessibility5]) func everyFieldOfAReportIsNamedAndInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let model = ReportImport(try plan(), try ReportPDF.read(ReportFixture().data()))
        let window = try window(CGSize(width: width, height: 20_000), ReportReviewSheet(model: model).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        // A name, 4 scores, the total, 4 sections, 10 areas, 7 subjects, 7 skills, 5 levels and 4 kinds with two fields each, and 6 numbers.
        let count = 6 + 37 * 2 + 6
        var shown = controls(in: window)
        for _ in 0..<40 where views(UITextField.self, in: window).count < count { shown = controls(in: window) }
        let found = views(UITextField.self, in: window)
        #expect(found.count == count && found.allSatisfy { $0.bounds.width >= 60 && $0.bounds.height >= 20 }, "\(found.count)")
        let names = ["Name of the exam", "Psych/Soc score", "Total score", "5. Chemistry of living systems, number right", "Psychology and sociology, number of questions", "Changed from wrong to right"]
        if !Set(names).isSubset(of: shown.map(\.label)) {
            // As in `everyFieldOfTheSheetIsInside`.
            let plain = try self.window(CGSize(width: width, height: 400), Form { TextField("", text: .constant("")).accessibilityLabel("Plain field") })
            defer { plain.isHidden = true }
            #expect(!controls(in: plain).contains { $0.label == "Plain field" }, "\(Set(names).subtracting(shown.map(\.label)))")
        }
        for label in ["Cancel", "Save", "Worked out from the total and the other three. It isn’t in the file.", "The file shows these numbers right only in pictures, so they couldn’t be read. A row without one isn’t saved."] { #expect(shown.contains { $0.label.contains(label) }, "\(label)") }
        expectInside(shown.filter { !$0.label.contains("scroll bar") }, width)
    }

    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820), CGSize(width: 375, height: 800)], [DynamicTypeSize.large, .accessibility5])
    func progressFits(_ size: CGSize, _ type: DynamicTypeSize) throws {
        let study = try study(), account = Harness().app(), models = ScreenModels(study: study, account: account), navigation = Navigation()
        models.finishTours()
        navigation.destination = .progress
        let window = try window(size, RootView(study: study, account: account, navigation: navigation, models: models).dynamicTypeSize(type))
        defer { window.isHidden = true }
        var heights: [CGFloat] = []
        for count in 0..<3 {
            if count > 0 { try add(models.exams, "Practice exam \(count)", "2026-12-\(10 + count)", [124 + count, 126, 127, 128]) }
            update(window)
            let page = try #require(views(UIScrollView.self, in: window).first { $0.bounds.width > size.width * 0.9 })
            #expect(page.contentSize.width <= size.width + 1)
            heights.append(page.contentSize.height)
        }
        #expect(heights[1] > heights[0] + 200 && heights[2] > heights[1])
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility5]) func theSheetHasOneFieldForEachSection(_ type: DynamicTypeSize) throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30")
        let window = try window(CGSize(width: 700, height: 2600), ScoreSheet(plan: plan, examID: id).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let fields = views(UITextField.self, in: window)
        #expect(fields.count == 4 && fields.allSatisfy { $0.bounds.height >= 20 && $0.bounds.width >= 60 })
    }

    @Test func commandReturnSavesOnlyWhatIsComplete() async throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30"), save = "\(EventModifiers.command.rawValue) \r"
        final class Time { var now = 100.0 }
        let time = Time(), keys = Keys { time.now }
        func open() throws -> UIWindow { try window(CGSize(width: 700, height: 1000), ScoreSheet(plan: plan, examID: id).environment(\.keys, keys)) }
        func settle(until isDone: () -> Bool) async throws { for _ in 0..<60 where !isDone() { try await Task.sleep(for: .milliseconds(50)) } }
        _ = plan.scores.keep({ var draft = ScoreDraft(); draft[.cars] = "12"; return draft }(), for: id)
        var shown = try open()
        try await settle { !keys.items.isEmpty }
        #expect(!keys.items.contains { $0.id == save })
        shown.isHidden = true
        shown.rootViewController = nil
        _ = plan.scores.keep({ var draft = ScoreDraft(); draft[.cars] = "126"; return draft }(), for: id)
        shown = try open()
        defer { shown.isHidden = true }
        try await settle { keys.items.contains { $0.id == save } }
        time.now += 2
        keys.press(save)
        #expect(numbers(plan, id) == [nil, 126, nil, nil])
    }
}
