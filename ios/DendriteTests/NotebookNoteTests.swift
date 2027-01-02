import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// The notebook's screens, on real database files with made-up sums. What they show is tested in the package.
@MainActor final class NotebookNoteTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private typealias App = (study: StudyModel, models: ScreenModels, notebook: NotebookModel)

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", _ starter: StarterBank? = nil) async throws -> App {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter ?? .demo(), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study) { "Thinks \($0) sums are larger" }
        await models.gaps.notebook.update()
        return (study, models, models.gaps.notebook)
    }

    /// Question 1 first. Wrong on 2, 3, 4 and 5 misses each idea twice.
    private func practice(_ app: App, _ answers: [Bool] = [true, false, false, false, false]) throws {
        let model = app.models.practice
        model.start("enzymes", .freestyle)
        for isRight in answers {
            let content = try #require(model.question).content
            model.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            model.next()
        }
        #expect(model.finish())
        model.closeReport()
        clock.advance(minutes: 5)
    }

    /// To a lesson and back: the same filter, the same open note and the same open lists.
    @Test func sheComesBackToTheNotebookAsItWas() async throws {
        let app = try await launch(), navigation = Navigation(), ways = app.models.ways
        try practice(app)
        navigation.openNotebook("topic:enzymes")
        func page() throws -> [Seen] { try read(NotebookPage(ways: ways), 744, .large, navigation) }
        let first = try page()
        #expect(first.contains { $0.label.hasPrefix("Delete the note: This topic") }, "\(first.map(\.label))")
        navigation.notebook.section = .bioBiochem
        navigation.notebook.noteID = "idea:enzymes.odd"
        navigation.notebook.othersShown = ["idea:enzymes.odd"]
        let left = navigation.notebook
        navigation.open(try #require(app.models.guided.lesson(on: "enzymes")))
        navigation.back()
        #expect(navigation.screen == .notebook("topic:enzymes") && navigation.notebook == left && left.isAtNote)
        let seen = try page()
        #expect(seen.contains { $0.label.hasPrefix("Not me: ") } && seen.contains { $0.label.hasPrefix("Take the lesson") } && !seen.contains { $0.label.hasPrefix("Delete the note") }, "\(seen.map(\.label))")
        // Opened again from Progress, it is as she left it, from the top. Opened for a note, it shows that one among all.
        navigation.destination = .progress
        navigation.openNotebook()
        #expect(navigation.notebook.section == .bioBiochem && navigation.notebook.noteID == "idea:enzymes.odd" && !navigation.notebook.isAtNote)
        navigation.openNotebook("topic:enzymes")
        #expect(navigation.notebook.section == nil && navigation.notebook.noteID == "topic:enzymes" && navigation.notebook.isAtNote)
    }

    private struct Seen: Equatable { let (label, frame, isButton): (String, CGRect, Bool) }

    /// What VoiceOver reaches on a page at this width and text size, once there is something and it stays the same. On a slow machine that
    /// can take seconds. A page that should be empty is read once.
    private func read(_ view: some View, _ width: CGFloat, _ type: DynamicTypeSize, _ navigation: Navigation = Navigation(), isEmpty: Bool = false, height: CGFloat = 9000, then act: (UIWindow) throws -> Void = { _ in }) throws -> [Seen] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.rootViewController = UIHostingController(rootView: view.environment(navigation).environment(Connectivity()).environment(\.horizontalSizeClass, width < 600 ? .compact : .regular).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        func layOut() { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
        for _ in 0..<6 { layOut() }
        try act(window)
        var found = elements(window)
        let limit = Date.now + 5
        while !isEmpty, .now < limit {
            let last = found
            layOut()
            found = elements(window)
            if !found.isEmpty, found == last { break }
        }
        return found
    }

    private func elements(_ window: UIWindow) -> [Seen] {
        var (found, seen): ([Seen], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(Seen(label: object.accessibilityLabel ?? "", frame: window.convert(object.accessibilityFrame, from: nil), isButton: object.accessibilityTraits.contains(.button))) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }

    private func expect(_ seen: [Seen], buttons: [String], inside width: CGFloat) {
        for name in buttons { #expect(seen.contains { $0.isButton && $0.label.hasPrefix(name) && $0.frame.height >= 44 }, "\(name) in \(seen.filter(\.isButton).map(\.label))") }
        for control in seen { #expect(control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5, "\(control.label) \(control.frame)") }
    }

    @Test(arguments: [CGFloat(375), 744, 1133], [DynamicTypeSize.large, .accessibility5]) func everyScreenFitsAndNamesItsButtons(_ width: CGFloat, _ type: DynamicTypeSize) async throws {
        func at(_ noteID: String) -> Navigation { let navigation = Navigation(); navigation.openNotebook(noteID); return navigation }
        let app = try await launch(), ways = app.models.ways
        #expect(try read(NotebookCard(ways: ways), width, type).contains { $0.label == NotebookCard.empty })
        try practice(app)
        let card = try read(NotebookCard(ways: ways), width, type)
        expect(card, buttons: ["Open notebook", "Add a note"], inside: width)
        #expect(card.contains { $0.label == "Biology and biochemistry: 3 noticed" } && card.contains { $0.label == "Chemistry and physics: nothing noted" } && card.contains { $0.label == "Sage’s notebook" })
        let maybe = try read(NotebookPage(ways: ways), width, type, at("idea:enzymes.odd"))
        expect(maybe, buttons: ["Back to", "Yes, that’s me: You may", "Not me: You may", "Edit the note: You may"], inside: width)
        #expect(!maybe.contains { $0.label.hasPrefix("Delete") }, "Not me does that")
        expect(try read(NotebookPage(ways: ways), width, type, at("topic:enzymes")), buttons: ["Take the lesson", "Other ways", "Edit the note", "Delete the note"], inside: width)
        expect(try read(NotebookLine(notebook: app.notebook, topicID: "enzymes"), width, type), buttons: ["Open notebook"], inside: width)
        #expect(try read(NotebookLine(notebook: app.notebook, topicID: "circuits"), width, type, isEmpty: true).isEmpty)
        clock.advance(days: 1)
        await app.models.week.update()
        expect(try read(WeekCard(week: app.models.week, gaps: app.models.gaps), width, type), buttons: ["Yes, that’s me", "Not me", "Skip the note from Sage’s notebook", "Open Sage’s notebook"], inside: width)
    }

    /// Far down a long page, after Delete and Not me: the message and Undo are on the screen, and on top of nothing.
    @Test(arguments: [CGSize(width: 744, height: 1000), CGSize(width: 1133, height: 620)], [DynamicTypeSize.large, .accessibility5]) func undoIsInViewWhereverSheIs(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let app = try await launch(), navigation = Navigation()
        try practice(app)
        for id in ["topic:enzymes", "idea:enzymes.odd"] {
            navigation.openNotebook(id)
            let note = try #require(app.notebook.notes.all.first { $0.id == id })
            var notes: CGRect?
            let seen = try read(NotebookPage(ways: app.models.ways), size.width, type, navigation, height: size.height) { window in
                func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
                let scroll = try #require(scrolls(window).first { $0.bounds.width > size.width * 0.9 })
                app.notebook.remove(note)
                #expect(app.notebook.removal != nil)
                for _ in 0..<6 {
                    window.layoutIfNeeded()
                    RunLoop.main.run(until: .now + 0.05)
                    scroll.contentOffset.y = max(0, scroll.contentSize.height - scroll.bounds.height)
                }
                notes = scroll.convert(scroll.bounds, to: window)
            }
            let screen = CGRect(origin: .zero, size: size), page = try #require(notes)
            for name in ["Removed.", "Undo removing the note", "Close this message"] {
                let found = try #require(seen.first { $0.label.hasPrefix(name) }, "\(name) in \(seen.map(\.label))")
                #expect(screen.insetBy(dx: -0.5, dy: -0.5).contains(found.frame) && found.frame.minY >= page.maxY - 0.5, "\(name) \(found.frame), page \(page)")
            }
            #expect(page.height > size.height * 0.4, "room is left for the notes: \(page)")
            app.notebook.undoRemoval()
            #expect(app.notebook.removal == nil && app.notebook.notes.all.contains { $0.id == id })
        }
    }

    /// Beside the title, and above it only where the largest text leaves no room.
    @Test(arguments: [CGFloat(375), 744], [DynamicTypeSize.large, .accessibility5]) func theWayBackIsOnTheTitlesLine(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let seen = try read(Page { PageTitle(title: "Your week", detail: "About 30 minutes a day.") }, width, type)
        let back = try #require(seen.first { $0.label == "Back to Today" }), title = try #require(seen.first { $0.label == "Your week" })
        #expect(back.isButton && abs(back.frame.width - 46) < 1 && abs(back.frame.height - 46) < 1)
        if width < 600, type.isAccessibilitySize { #expect(back.frame.maxY <= title.frame.minY + 1) } else {
            #expect(back.frame.maxX < title.frame.minX && back.frame.midY > title.frame.minY && back.frame.midY < title.frame.maxY)
        }
    }
}
