import Foundation
import Testing
@testable import DendriteCore

/// What VoiceOver reads for a drawing.
@Suite struct StructureDescriptionTests {
    @Test func noDrawingNamesItsAnswer() throws {
        let cards = try loadCards(), deck = try #require(cards.groups)
        let words = deck.groups.flatMap { [$0.name] + $0.names } + deck.molecules.map(\.name)
        for structure in deck.groups.flatMap({ [$0.structure] }) + deck.molecules.map(\.structure) + deck.molecules.flatMap({ molecule in molecule.parts.map { molecule.structure(highlighting: $0.groupID) } }) {
            let spoken = structure.spoken.lowercased()
            for word in words where word.count > 3 { #expect(!spoken.contains(word.lowercased()), "\(word)") }
        }
    }

    @Test func atomsBondsAndHighlightsAreRead() throws {
        let cards = try loadCards(), deck = try #require(cards.groups)
        let nitrile = try #require(deck.groups.first { $0.structure.bonds.contains { $0.order == 3 } })
        #expect(nitrile.structure.spoken.contains("triple bond to"))
        let molecule = try #require(deck.molecules.first { $0.parts.count > 1 })
        let marked = molecule.structure(highlighting: molecule.parts[0].groupID)
        #expect(marked.spoken.contains("Highlighted: ") && marked.spoken != molecule.structure.spoken && molecule.structure.spoken.hasPrefix("Structure with \(molecule.structure.atoms.count) atoms."))
    }
}
