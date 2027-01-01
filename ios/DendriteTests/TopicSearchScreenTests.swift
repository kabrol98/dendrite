import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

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
}
