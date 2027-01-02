import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Science passages on the ones that ship with the app, with the made-up question bank.
@MainActor final class PassageTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name + ".sqlite").path(percentEncoded: false) }

    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "live") throws -> StudyModel {
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        return try StudyModel(store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
    }

    private func launch(_ name: String = "live") throws -> PassageModel { PassageModel(practice: PracticeModel(study: try study(name))) }

    private func answer(_ model: PassageModel, right: Bool = true) throws {
        let content = try #require(model.question).content
        model.pick(right ? content.keyID : try #require(content.options.first { $0.id != content.keyID }).id)
        model.check()
    }

    // MARK: Choosing

    /// How many passages ship.
    private static let shipped = 159

    private func edit(_ name: String, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path(name), &database) == SQLITE_OK && sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    // MARK: On screen

    private func show(_ view: some View, size: CGSize, type: DynamicTypeSize = .large) async throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view.environment(Navigation()).environment(\.horizontalSizeClass, .regular).dynamicTypeSize(type).foregroundStyle(Color.ink).background(Color.canvas))
        window.makeKeyAndVisible()
        try await update(window)
        return window
    }

    /// Waits without holding the main thread, which the sign-in tests need within their time limit.
    private func update(_ window: UIWindow) async throws {
        for _ in 0..<12 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The passage's pane, then the question's.
    private func panes(_ window: UIWindow) -> [(view: UIScrollView, frame: CGRect)] {
        func find(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find) }
        return find(window).filter { $0.bounds.height > 60 }.map { ($0, $0.convert($0.bounds, to: window)) }.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    @Test(arguments: [
        (CGSize(width: 1210, height: 700), DynamicTypeSize.large, true), (CGSize(width: 834, height: 1050), .large, false),
        (CGSize(width: 1210, height: 700), .accessibility5, false), (CGSize(width: 834, height: 1050), .accessibility5, false),
    ]) func thePassageIsBesideTheQuestionOrAboveIt(_ size: CGSize, _ type: DynamicTypeSize, _ isSideBySide: Bool) async throws {
        let model = try launch()
        model.start()
        let window = try await show(PassageView(model: model), size: size, type: type)
        defer { window.isHidden = true }
        let panes = panes(window)
        try #require(panes.count == 2)
        let (passage, question) = (panes[0].frame, panes[1].frame)
        if isSideBySide {
            #expect(passage.maxX <= question.minX + 1 && abs(passage.minY - question.minY) < 2 && passage.height > 500)
        } else {
            #expect(passage.maxY <= question.minY + 1 && abs(passage.width - size.width) < 2 && passage.height > 150 && question.height > 150, "\(passage) \(question)")
        }
        #expect(panes.allSatisfy { $0.view.contentSize.width <= $0.frame.width + 1 }, "nothing is wider than its pane")
    }

    @Test func thePassageKeepsItsPlaceBetweenQuestionsWhenTurnedAndAfterARelaunch() async throws {
        var model = try launch()
        model.start()
        let wide = CGSize(width: 1210, height: 700)
        var window = try await show(PassageView(model: model), size: wide)
        let pane = try #require(panes(window).first?.view), hidden = pane.contentSize.height - pane.bounds.height
        try #require(hidden > 200)
        pane.contentOffset.y = hidden * 0.5
        try await update(window)
        #expect(abs(model.scroll - 0.5) < 0.03, "\(model.scroll)")
        try answer(model)
        model.next()
        try await update(window)
        #expect(abs(pane.contentOffset.y - hidden * 0.5) < 3 && model.number == 2)
        // Turned: another height, the same part of the passage.
        window.frame.size = CGSize(width: 834, height: 1050)
        try await update(window)
        let turned = try #require(panes(window).first?.view)
        #expect(abs(turned.contentOffset.y / (turned.contentSize.height - turned.bounds.height) - 0.5) < 0.05)
        model.savePlace()
        window.isHidden = true

        model = try launch()
        window = try await show(PassageView(model: model), size: wide)
        defer { window.isHidden = true }
        let reopened = try #require(panes(window).first?.view)
        #expect(model.number == 2 && abs(reopened.contentOffset.y / (reopened.contentSize.height - reopened.bounds.height) - 0.5) < 0.05, "\(reopened.contentOffset)")
    }

    @Test func showingOnlyOnePaneKeepsBothPlaces() async throws {
        let model = try launch()
        model.start()
        let window = try await show(PassageView(model: model), size: CGSize(width: 834, height: 1050), type: .accessibility5)
        defer { window.isHidden = true }
        func find<V: UIView>(_ type: V.Type, in view: UIView) -> [V] { ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) } }
        let picker = try #require(find(UISegmentedControl.self, in: window).first), both = panes(window)
        try #require(both.count == 2)
        let (passage, question) = (both[0].view, both[1].view)
        passage.contentOffset.y = 700
        question.contentOffset.y = 200
        try await update(window)
        let scroll = model.scroll
        for choice in [1, 2, 1, 0] {
            picker.selectedSegmentIndex = choice
            picker.sendActions(for: .valueChanged)
            try await update(window)
            #expect(panes(window).count == (choice == 0 ? 2 : 1))
            #expect(abs(model.scroll - scroll) < 0.01, "\(choice): \(model.scroll) \(scroll)")
        }
        #expect(scroll > 0.1 && abs(passage.contentOffset.y - 700) < 4 && abs(question.contentOffset.y - 200) < 4, "\(passage.contentOffset) \(question.contentOffset)")
    }

    /// Processor seconds the main thread uses in the next half second.
    private func mainThreadTime() -> Double {
        func now() -> Double {
            var usage = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &usage)
            return Double(usage.tv_sec) + Double(usage.tv_nsec) / 1e9
        }
        let before = now()
        RunLoop.main.run(until: .now + 0.5)
        return now() - before
    }

    /// Nothing may keep laying itself out: a screen left alone uses no processor time.
    @Test(arguments: [CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210)], [DynamicTypeSize.large, .accessibility5])
    func thePassageRestsWhenLeftAlone(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        // One with a chart and one with a table. Kept short, because measuring holds the main thread.
        for id in ["bb.p.salt_response_gene", "ps.p.quarry_panels"] {
            var starter = try StarterBank.demo()
            starter.addShippedPassages()
            starter.passages = starter.passages.filter { $0.id == id }
            try #require(starter.passages.count == 1)
            let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
            let account = Harness().app(), navigation = Navigation(), models = ScreenModels(study: study, account: account)
            // Otherwise the welcome tour is on screen, not the passage.
            models.finishTours()
            models.passages.start()
            navigation.openPassages()
            let window = try await show(RootView(study: study, account: account, navigation: navigation, models: models), size: size, type: type)
            defer { window.isHidden = true }
            // On a slow machine it can take a while to come to rest. One that keeps laying itself out never does.
            var used: [Double] = []
            repeat {
                try await Task.sleep(for: .milliseconds(400))
                used.append(mainThreadTime())
            } while used.last! >= 0.05 && used.count < 8
            #expect(used.last! < 0.05, "\(id) used \(used) s in half a second each")
        }
    }

    @Test func aReturningQuestionShowsItsPassage() async throws {
        let model = try launch()
        model.start()
        try answer(model, right: false)
        model.finish()
        clock.advance(days: 1)
        model.practice.refresh()
        model.practice.startReview()
        let topUps = ScreenModels(study: model.practice.study, account: Harness().app()).topUps
        let window = try await show(PracticeView(model: model.practice, topUps: topUps, passages: model), size: CGSize(width: 1210, height: 700))
        defer { window.isHidden = true }
        let panes = panes(window)
        #expect(panes.count == 2 && panes[0].frame.maxX <= panes[1].frame.minX + 1)
    }

    /// Draws every chart and table into the folder named by PASSAGE_GALLERY, for a person to look at. Skipped otherwise.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PASSAGE_GALLERY"] != nil)) func gallery() async throws {
        let output = URL(filePath: try #require(ProcessInfo.processInfo.environment["PASSAGE_GALLERY"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        for (name, width, type, style) in [("normal", 525.0, DynamicTypeSize.large, UIUserInterfaceStyle.light), ("largest-dark", 754, .accessibility5, .dark)] {
            for passage in starter.passages {
                for (index, block) in passage.blocks.enumerated() {
                    let view: AnyView, kind: String
                    switch block {
                    case .text: continue
                    case .chart(let chart): (view, kind) = (AnyView(PassageChart(chart: chart)), "chart")
                    case .table(let table): (view, kind) = (AnyView(PassageTable(table: table)), "table")
                    }
                    let window = try await show(ScrollView { view.padding(8) }, size: CGSize(width: width + 16, height: 1100), type: type)
                    window.overrideUserInterfaceStyle = style
                    window.layoutIfNeeded()
                    let scroll = try #require(panes(window).first?.view), height = min(scroll.contentSize.height + scroll.adjustedContentInset.top + 8, 1100)
                    let image = UIGraphicsImageRenderer(size: CGSize(width: width + 16, height: height)).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                    try #require(image.pngData()).write(to: output.appending(path: "\(name)-\(kind)-\(passage.id)-\(index).png"))
                    #expect(scroll.contentSize.width <= width + 17, "\(passage.id)")
                    window.isHidden = true
                }
            }
        }
    }
}
