extension MolecularStructure {
    /// The drawing in words, for VoiceOver: each atom with its bonds, and which atoms are highlighted. It never names a group,
    /// since that would be the answer.
    public var spoken: String {
        let count = atoms.count == 1 ? "1 atom" : "\(atoms.count) atoms"
        let marked = atoms.indices.filter { atoms[$0].sideChain }
        let highlighted = marked.isEmpty || marked.count == atoms.count ? "" : " Highlighted: \(Self.list(marked.map { "\($0 + 1)" }))."
        return "Structure with \(count).\(highlighted) " + atoms.indices.map(describe).joined(separator: " ")
    }

    /// For example "2, carbon, double bond to 3, single bond to 4." Each bond is read once, from the atom that comes first.
    private func describe(_ index: Int) -> String {
        let atom = atoms[index], own = bonds.filter { $0.from == index || $0.to == index }
        var parts = ["\(index + 1)", Self.elements[atom.element] ?? atom.element]
        // Carbons are drawn without their hydrogens.
        let hydrogens = atom.element == "C" ? max(0, 4 - own.reduce(0) { $0 + $1.order }) : atom.hydrogens
        if hydrogens > 0 { parts[1] += " with \(hydrogens) \(hydrogens == 1 ? "hydrogen" : "hydrogens")" }
        if atom.charge != 0 { parts[1] += atom.charge > 0 ? ", positive charge" : ", negative charge" }
        for bond in own {
            let other = bond.from == index ? bond.to : bond.from
            guard other > index else { continue }
            let order = bond.order == 3 ? "triple" : bond.order == 2 ? "double" : "single"
            let stereo = bond.stereo.map { $0 == .wedge ? ", on a wedge" : ", on a dashed wedge" } ?? ""
            parts.append("\(order) bond to \(other + 1)\(stereo)")
        }
        return parts.joined(separator: ", ") + "."
    }

    private static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    private static let elements = [
        "C": "carbon", "N": "nitrogen", "O": "oxygen", "S": "sulfur", "P": "phosphorus", "H": "hydrogen", "F": "fluorine", "Cl": "chlorine",
        "Br": "bromine", "I": "iodine",
    ]
}
