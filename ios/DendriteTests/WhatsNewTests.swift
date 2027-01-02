import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Who sees the notes on an update, and where they lead. Real database files, each test in its own folder.
@MainActor final class WhatsNewTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let one = WhatsNew(id: "one", items: [TourFeature(id: "a", title: "A", text: "A.", icon: "leaf")])
    private let two = WhatsNew(id: "two", items: [TourFeature(id: "b", title: "B", text: "B.", icon: "leaf")])

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func study(_ name: String = "study") throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: folder.appending(path: name).path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
    }
    /// The screens' models on the same file, as after a relaunch, with these sets in the app.
    private func launch(_ sets: [WhatsNew], _ name: String = "study") throws -> ScreenModels { try models(study(name), sets) }
    private func models(_ study: StudyModel, _ sets: [WhatsNew]) -> ScreenModels {
        let models = ScreenModels(study: study, account: Harness().app())
        models.whatsNew = WhatsNewModel(study: study, tour: models.tour, sets: sets)
        return models
    }
    private func ids(_ models: ScreenModels) -> [String] { models.whatsNew.isOffered ? models.whatsNew.unseen.map(\.id) : [] }
    /// The app before it had any notes, used and with its tour finished.
    private func use(_ name: String = "study") throws -> StudyModel {
        let study = try study(name), tour = TourModel(study: study) { true }
        study.logLesson("Cell cycle")
        tour.finish()
        return study
    }

    // MARK: Restoring

    private func restore(_ old: StudyModel, into study: StudyModel) async throws {
        let model = BackupModel(study: old, folder: folder.appending(path: "work"))
        await model.prepare()
        let file = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: file)
        let other = BackupModel(study: study, folder: folder.appending(path: "work"))
        await other.open(.success(file))
        try #require(other.pending != nil, "\(other.notice ?? "")")
        other.restore()
    }

    // MARK: The screens

    private func update(_ window: UIWindow) { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }

    /// The card takes one line, so the page below it hardly moves. The page fits every width.
    @Test(arguments: [CGSize(width: 834, height: 1210), CGSize(width: 1210, height: 834), CGSize(width: 375, height: 800)], [DynamicTypeSize.large, .accessibility5])
    func theCardIsSmallAndThePageFits(_ size: CGSize, _ type: DynamicTypeSize) throws {
        let study = try use(), models = models(study, [WhatsNew.drillsAndChecks, WhatsNew.weekAndPassages]), navigation = Navigation()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: Harness().app(), navigation: navigation, models: models).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        func page() throws -> UIScrollView {
            func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
            return try #require(scrolls(window).first { $0.bounds.width > size.width * 0.9 })
        }
        update(window)
        #expect(models.whatsNew.isOffered)
        let with = try page().contentSize
        models.whatsNew.markSeen()
        update(window)
        let height = try with.height - page().contentSize.height
        #expect(height > 40 && height < (type == .large ? 85 : size.width < 400 ? 300 : 130), "\(height)")

        let list = WhatsNewList(items: models.whatsNew.all, model: models.whatsNew, sessions: models.practice, topicWith: { _ in nil }, navigation: navigation)
        window.rootViewController = UIHostingController(rootView: list.dynamicTypeSize(type))
        update(window)
        #expect(try page().contentSize.width <= size.width + 1)
    }

    @Test func openingTheSheetMarksThemSeenAndKeepsThemOnThePage() throws {
        let study = try use(), models = models(study, [one]), navigation = Navigation()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: Harness().app(), navigation: navigation, models: models))
        window.makeKeyAndVisible()
        update(window)
        #expect(models.whatsNew.isOffered && window.rootViewController?.presentedViewController == nil, "it never opens by itself")
        navigation.sheet = .whatsNew
        for _ in 0..<40 where models.whatsNew.isOffered { update(window) }
        #expect(!models.whatsNew.isOffered && navigation.sheet == .whatsNew)
    }
}
