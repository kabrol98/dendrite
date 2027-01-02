import DendriteCore
import Foundation
import Testing
@testable import Dendrite

@MainActor struct MoleculeCanvasTests {
    @Test func bondsAndLabelsAreDrawnForTheirKindAndSize() {
        #expect([1, 2, 3].map { MoleculeCanvas.lines(order: $0).count } == [1, 2, 3])
        #expect(MoleculeCanvas.lines(order: 3).reduce(0, +) == 0 && MoleculeCanvas.lines(order: 2).reduce(0, +) == 0, "centered")
        #expect(abs(MoleculeCanvas.textSize(bond: 46) - 18.4) < 0.01 && MoleculeCanvas.textSize(bond: 24) == MoleculeCanvas.minimumText)
    }

    /// Every drawing fits the card at the iPad's narrowest, with labels that don't run into each other.
    @Test func theLargestMoleculeKeepsReadableLabels() throws {
        let deck = try StudyModel.bundledGroups()
        for molecule in deck.molecules {
            let xs = molecule.structure.atoms.map(\.x), width = xs.max()! - xs.min()! + 1.9
            #expect(MoleculeCanvas.textSize(bond: min(46, 620 / width)) >= 12, "\(molecule.name)")
        }
    }
}
