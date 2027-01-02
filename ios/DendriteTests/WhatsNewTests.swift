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

    // MARK: Who sees them

    /// The tour leaves these out, so they come after it, in words for someone new.
    @Test func aNewInstallSeesWhatTheTourLeavesOut() throws {
        let first = try launch([one])
        #expect(ids(first).isEmpty && first.tour.isShowing)
        first.practice.study.logLesson("Cell cycle")
        first.tour.finish()
        #expect(ids(first) == ["a"] && first.whatsNew.isForNew)
        let second = try launch([one])
        #expect(ids(second) == ["a"] && second.whatsNew.isForNew, "until she opens or closes it")
        second.whatsNew.markSeen()
        #expect(try ids(launch([one])).isEmpty)
        let updated = try launch([one, two])
        #expect(ids(updated) == ["b"] && !updated.whatsNew.isForNew, "the next update's set")
    }

    @Test func closingTheAppDuringTheFirstTourChangesNothing() throws {
        let first = try launch([one])
        first.tour.next()
        let second = try launch([one])
        #expect(ids(second).isEmpty)
        second.tour.finish()
        #expect(ids(second) == ["a"] && second.whatsNew.isForNew)
    }

    /// News about what the tour covers means nothing to someone new.
    @Test func someoneNewReadsOnlyWhatMakesSenseToThem() throws {
        let models = try launch(WhatsNew.released)
        models.tour.finish()
        let items = models.whatsNew.unseen, toured = Set(Tour.features.steps.flatMap(\.features).map(\.id))
        #expect(Set(items.map(\.id)).isSuperset(of: ["week", "check-up", "passages", "timed", "gaps", "drawings"]) && toured.isDisjoint(with: items.map(\.id)))
        for item in items { #expect(!["up from", "sooner", "new in", " now "].contains { "\(item.title) \(item.text)".lowercased().contains($0) }, "\(item.id)") }
        #expect(models.whatsNew.all.map(\.id).sorted() == WhatsNew.released.flatMap(\.items).map(\.id).filter { $0 != WhatsNew.movedID }.sorted(), "Profile has everything but the move")
    }

    /// From a version without a tour, where she only looked around or set something.
    @Test func whoeverOpenedAnEarlierVersionIsNotNew() throws {
        try study("set").setExamDay(clock.now.localDay.adding(days: 90))
        _ = try study("opened")
        for name in ["set", "opened"] {
            let models = try launch([one], name)
            models.tour.finish()
            #expect(ids(models) == ["a"] && !models.whatsNew.isForNew, "\(name)")
        }
    }

    /// Installed with the version before this one, which told her nothing.
    @Test func anInstallOfAnEarlierVersionSeesOnlyWhatWasAddedSince() throws {
        let study = try use()
        study.save(WhatsNewModel.key, ["seen": [], "installed": ["one"]])
        let models = try launch([one, two])
        #expect(ids(models) == ["b"] && !models.whatsNew.isForNew)
    }

    @Test func anUpdateShowsThemUntilTheyAreOpenedOrClosed() throws {
        _ = try use()
        for _ in 0..<2 { #expect(try ids(launch([one])) == ["a"]) }
        let models = try launch([one])
        models.whatsNew.markSeen()
        #expect(ids(models).isEmpty)
        #expect(try ids(launch([one])).isEmpty)
    }

    /// From a version that had no tour.
    @Test func theTourComesFirst() throws {
        try study().logLesson("Cell cycle")
        let models = try launch([one])
        #expect(models.tour.isShowing && ids(models).isEmpty)
        models.tour.stepAside()
        #expect(ids(models).isEmpty, "she is looking around from the tour")
        models.tour.comeBack()
        models.tour.finish()
        #expect(ids(models) == ["a"])
        models.tour.replay()
        #expect(ids(models).isEmpty)
    }

    @Test func skippedBuildsAreOnOnePageNewestFirst() throws {
        _ = try use()
        let models = try launch([one, two])
        #expect(ids(models) == ["b", "a"])
        models.whatsNew.markSeen()
        #expect(try ids(launch([one, two])).isEmpty && ids(launch([two, one])).isEmpty)
    }

    // MARK: The update's own tour

    private func shown(_ models: ScreenModels) -> [String] { models.showUpdate(); return models.tour.isShowing ? models.tour.tour.steps.map(\.id) : [] }

    @Test func anUpdateOpensItsTourOnce() throws {
        let study = try use()
        study.save(WhatsNewModel.key, WhatsNewRecord(seen: Set(WhatsNew.released.map(\.id)).subtracting(["score-reports", "tutor-memory"])))
        #expect(try shown(launch(WhatsNew.released)) == ["notebook", "tutor", "share", "more"])
        let models = try launch(WhatsNew.released)
        #expect(shown(models).count == 4 && models.tour.step.id == "notebook" && !models.whatsNew.isOffered, "closed on the way, it starts again")
        for _ in 0..<3 { models.tour.next() }
        #expect(models.tour.isLast && models.tour.step.features.map(\.id) == ["score-reports"])
        models.tour.finish()
        #expect(!models.tour.isShowing && !models.whatsNew.isOffered && shown(models).isEmpty)
        #expect(try shown(launch(WhatsNew.released)).isEmpty && !launch(WhatsNew.released).whatsNew.isOffered)
        models.tour.replay()
        #expect(models.tour.step.content == .welcome && models.tour.number == 1, "Profile has the whole tour")
    }

    /// From 0.6.1 straight to here. She never saw the notebook anywhere else.
    @Test func whoeverSkippedTheFirstNotebookHearsOfNoMove() throws {
        let study = try use()
        study.save(WhatsNewModel.key, ["seen": ["drills-and-checks", "week-and-passages", "exam-scores"], "installed": []])
        let models = try launch(WhatsNew.released)
        #expect(shown(models) == ["notebook", "tutor", "share", "more"])
        let steps = models.tour.tour.steps
        #expect(steps.last?.features.map(\.id) == ["worked-mistakes", "notebook-notices", "notebook-guesses", "score-reports"])
        let text = steps.flatMap { [$0.title, $0.text] + $0.features.flatMap { [$0.title, $0.text] } }.joined(separator: " ").lowercased()
        for word in ["moved", " now", "tutor page", "no longer"] { #expect(!text.contains(word), "\(word)") }
        #expect(steps[0].text.contains("Progress"))
        models.tour.finish()
        let after = try launch(WhatsNew.released)
        #expect(!after.whatsNew.isOffered && !after.whatsNew.all.contains { $0.id == WhatsNew.movedID } && after.whatsNew.all.contains { $0.id == "notebook-notices" }, "nor in Profile later")
    }

    /// From 0.6.2, where the notebook was on the Tutor page. Whether she had updated to that or installed it.
    @Test(arguments: [true, false]) func whoeverKnewTheFirstNotebookHearsOfTheMove(_ wasInstalled: Bool) throws {
        let study = try use(), before = WhatsNew.released.dropLast(2).map(\.id)
        study.save(WhatsNewModel.key, ["seen": before, "installed": wasInstalled ? before : []])
        let models = try launch(WhatsNew.released)
        #expect(shown(models).isEmpty, "the tour doesn't open again")
        #expect(ids(models) == ["worked-mistakes", "notebook-moved", "notebook-notices", "notebook-guesses"] && !models.whatsNew.isForNew)
        models.whatsNew.markSeen()
        let after = try launch(WhatsNew.released)
        #expect(ids(after).isEmpty && after.whatsNew.all.contains { $0.id == WhatsNew.movedID })
    }

    @Test func skippingTheUpdatesTourOrOpeningItsLastPageIsEnough() throws {
        for (name, act) in [("skip", { $0.finish() }), ("open", { for _ in 0..<3 { $0.next() }; $0.stepAside() })] as [(String, (TourModel) -> Void)] {
            _ = try use(name)
            let models = try launch(WhatsNew.released, name)
            #expect(shown(models).count == 4)
            act(models.tour)
            if name == "open" {
                #expect(models.tour.isAside)
                models.tour.comeBack()
                #expect(models.tour.step.id == "more")
            }
            #expect(try shown(launch(WhatsNew.released, name)).isEmpty, "\(name)")
        }
    }

    /// She installed the version before, and never opened the card with what it came with.
    @Test func whoeverLeftTheCardAloneStillGetsIt() throws {
        let before = WhatsNew.released.dropLast(3)
        try launch(Array(before)).tour.finish()
        let models = try launch(WhatsNew.released)
        #expect(models.whatsNew.isForNew && shown(models) == ["notebook", "tutor", "share", "more"])
        for _ in 0..<3 { models.tour.next() }
        #expect(Set(models.tour.step.features.map(\.id)).isSuperset(of: ["score-reports", "week", "passages"]))
    }

    /// Looking at the notebook from the first step leads back to it.
    @Test func lookingAroundFromTheUpdatesTourLeadsBack() throws {
        _ = try use()
        let models = try launch(WhatsNew.released)
        #expect(!shown(models).isEmpty)
        models.tour.stepAside()
        #expect(models.tour.isAside && !models.whatsNew.isOffered)
        models.tour.comeBack()
        #expect(models.tour.step.id == "notebook")
        #expect(try !shown(launch(WhatsNew.released)).isEmpty)
    }

    @Test func nobodyGetsTwoToursAtOnce() throws {
        let new = try launch(WhatsNew.released, "new")
        #expect(shown(new) == Tour.features.steps.map(\.id))
        new.tour.finish()
        #expect(shown(new).isEmpty, "someone new gets the card")
        #expect(try shown(launch(WhatsNew.released, "new")).isEmpty)
        #expect(try shown({ _ = try use("other"); return try launch([one], "other") }()).isEmpty, "no notebook in it")
    }

    // MARK: Saved values

    @Test func aDamagedValueShowsThemOnceMore() throws {
        let study = try use()
        try study.store.saveSetting(WhatsNewModel.key, Data("not JSON".utf8))
        let models = try launch([one])
        #expect(ids(models) == ["a"])
        models.whatsNew.markSeen()
        #expect(try ids(launch([one])).isEmpty)
    }

    @Test func aSetFromANewerVersionStaysSeen() throws {
        try use().save(WhatsNewModel.key, WhatsNewRecord(seen: ["two"]))
        try launch([one]).whatsNew.markSeen()
        #expect(try ids(launch([one, two])).isEmpty)
    }

    @Test func erasingKeepsWhatSheHasSeen() throws {
        let study = try use()
        models(study, [one]).whatsNew.markSeen()
        study.eraseEverything()
        #expect(try ids(models(study, [one])).isEmpty && ids(launch([one])).isEmpty)
        #expect(try ids(launch([one, two])) == ["b"])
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

    /// The usual move to another iPad: a new install, then the old backup.
    @Test func anOldBackupShowsTheTourAndThenThem() async throws {
        let old = try use("old"), before = try launch([one], "new"), study = before.practice.study
        try await restore(old, into: study)
        // The screens of before can't write to the restored data.
        before.whatsNew.markSeen()
        let after = models(study, [one])
        #expect(after.tour.isShowing && ids(after).isEmpty)
        after.tour.finish()
        #expect(ids(after) == ["a"])
    }

    /// From an iPad where she was new and hadn't opened them yet.
    @Test func aRestoredInstallIsNotNew() async throws {
        let old = try launch([one], "old"), study = try study("new")
        old.tour.finish()
        #expect(ids(old) == ["a"])
        try await restore(old.practice.study, into: study)
        let after = models(study, [one, two])
        after.tour.finish()
        #expect(ids(after) == ["b"] && !after.whatsNew.isForNew)
    }

    /// Read in Profile on the new install, which came with it.
    @Test func whatWasReadInProfileStaysReadAfterARestore() async throws {
        let old = try use("old"), before = try launch([one], "new"), study = before.practice.study
        before.whatsNew.markSeen()
        #expect(ids(before).isEmpty)
        try await restore(old, into: study)
        let after = models(study, [one])
        after.tour.finish()
        #expect(ids(after).isEmpty)
    }

    @Test func restoringDoesNotRepeatWhatWasSeenOnEitherSide() async throws {
        let old = try use("old"), new = try use("new")
        models(old, [one]).whatsNew.markSeen()
        models(new, [two]).whatsNew.markSeen()
        try await restore(old, into: new)
        let after = models(new, [one, two])
        after.tour.finish()
        #expect(after.whatsNew.unseen.isEmpty)
    }

    // MARK: The notes

    @Test func everySetIsPlainAndHasItsOwnID() {
        let sets = WhatsNew.released, items = sets.flatMap(\.items)
        #expect(Set(sets.map(\.id)).count == sets.count && Set(items.map(\.id)).count == items.count)
        let tour = Tour.notebook(items)
        for text in items.map(\.text) + (tour?.steps.flatMap(\.features).map(\.text) ?? []).filter({ !$0.hasPrefix("See what’s") }) { #expect(text.hasSuffix(".") && text.count { ".?!".contains($0) } <= 2 && !text.contains("!"), "\(text)") }
    }

    /// What the notes say about the content, and that each topic has what its button picks.
    @Test func theContentIsThere() throws {
        let library = try #require(CardLibrary.bundled(nil)), syllabus = library.syllabus
        let study = try StudyModel(
            store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), factCards: library,
            equations: StudyModel.bundledEquations(syllabus), pathways: StudyModel.bundledPathways(syllabus), now: { [clock] in clock.now })
        let schedule = try #require(study.schedule)
        for item in WhatsNew.released.flatMap(\.items) {
            guard case .topic(let id, let exercise) = item.place else { continue }
            #expect(schedule.exercises(topicID: id).contains(exercise), "\(item.id)")
            let name = try #require(syllabus.topics.first { $0.id == id }?.name)
            if item.text.contains("This opens") { #expect(item.text.contains("This opens \(name),")) }
        }
        let counts = Dictionary(grouping: try StarterBank.bundled().questions, by: \.topicID).mapValues(\.count)
        #expect(counts.values.count { (14...16).contains($0) } > counts.count * 9 / 10)
    }

    @Test func aButtonClosesTheSheetAndOpensThePlace() throws {
        let models = try launch([one]), navigation = Navigation()
        func open(_ place: TourFeature.Place) { navigation.sheet = .whatsNew; navigation.open(place, models.practice) }
        open(.topic("circuits", .solve))
        #expect(navigation.sheet == nil && navigation.screen == .topic("circuits", .solve))
        navigation.back()
        #expect(navigation.destination == .recall && navigation.screen == nil)
        open(.tab(.progress))
        #expect(navigation.sheet == nil && navigation.destination == .progress)
        open(.week)
        #expect(navigation.sheet == nil && navigation.screen == .week && navigation.backTitle == "Today")
        open(.exams)
        #expect(navigation.sheet == .exams)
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

        let list = WhatsNewList(items: models.whatsNew.all, model: models.whatsNew, sessions: models.practice, navigation: navigation)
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
