import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

@MainActor @Observable final class HighlightedRow { var index = 0 }

/// The search in Recall and Tutor, which also knows the groups, molecules and amino acids. The package tests the words themselves.
@MainActor struct TopicSearchScreenTests {
    private struct Searches: Decodable { let searches: [String: [String]]; let nonsense: [String] }

    private func catalog() throws -> TopicCatalog {
        let study = try StudyModel(
            store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: .demo(), factCards: CardLibrary.bundled(nil), now: { [clock = StudyClock()] in clock.now })
        return TopicCatalog(study: study, practice: PracticeModel(study: study))
    }

    @Test func realisticSearchesFindTheirTopic() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../fixtures/topic_searches.json").standardized
        let list = try JSONDecoder().decode(Searches.self, from: Data(contentsOf: file)), catalog = try catalog()
        #expect(list.searches.values.joined().count >= 300)
        for (id, texts) in list.searches {
            for text in texts {
                let found = catalog.search(text).prefix(3).map(\.id)
                #expect(found.contains(id), "\(text): \(found)")
            }
        }
        for text in list.nonsense { #expect(catalog.search(text).isEmpty, "\(text): \(catalog.search(text).map(\.id))") }
    }

    /// "Ph" is in many names, such as "phenols", but pH is one thing.
    @Test(arguments: [("pH", "acids_and_bases"), ("DNA", "nucleic_acids"), ("force", "forces"), ("blood sugar", "fuel_integration"), ("aspirin", FunctionalGroupDeck.topicID), ("lysine", AminoAcidDeck.topicID)])
    func anExactMatchComesFirst(_ text: String, _ id: String) throws { #expect(try catalog().search(text).first?.id == id) }

    @Test func theWordsComeWithTheApp() throws { #expect(try Syllabus.bundled().search("krebs").first?.id == "citric_acid_cycle") }

    private struct Results: View {
        let found: [TopicCatalog.Found]
        let highlighted: HighlightedRow
        var body: some View { Page { TopicResults(found: found, highlighted: highlighted.index, detail: { _ in "" }) { _ in } } }
    }

    /// The index is ready before she types, and the main thread doesn't build it. Times are of the main thread.
    @Test func openingTheAppGetsTheSearchReady() async throws {
        func milliseconds(_ work: () -> Void) -> Double {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
        }
        let unprepared = try catalog(), cold = milliseconds { _ = unprepared.search("e") }
        let catalog = try catalog()
        await catalog.prepareSearch().value
        let first = milliseconds { _ = catalog.search("e") }, warm = milliseconds { _ = catalog.search("el") }
        print("SEARCH cold \(cold) ms, prepared \(first) ms, warm \(warm) ms")
        #expect(first < 20 && first < cold / 2 && warm < 20)
    }

    /// With the arrow keys, what Return opens has to be on screen.
    @Test func theHighlightedResultStaysInView() async throws {
        let found = try catalog().search("biology"), highlighted = HighlightedRow()
        #expect(found.count > 30)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: Results(found: found, highlighted: highlighted))
        window.makeKeyAndVisible()
        func scroll(_ view: UIView) -> UIScrollView? { view as? UIScrollView ?? view.subviews.lazy.compactMap(scroll).first }
        func wait(_ isDone: (UIScrollView) -> Bool) async throws -> Bool {
            for _ in 0..<60 {
                window.layoutIfNeeded()
                if let view = scroll(window), isDone(view) { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        #expect(try await wait { $0.contentSize.height > $0.bounds.height * 2 && $0.contentOffset.y <= 0 })
        highlighted.index = found.count - 1
        #expect(try await wait { $0.contentOffset.y > $0.contentSize.height - $0.bounds.height - 150 })
        highlighted.index = 0
        #expect(try await wait { $0.contentOffset.y < 150 })
    }
}
