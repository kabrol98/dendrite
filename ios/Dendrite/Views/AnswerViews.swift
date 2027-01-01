import DendriteCore
import SwiftUI

/// The revealed answer: name, codes, side chain and one distinguishing feature.
struct AnswerCard: View {
    let aminoAcid: AminoAcidDeck.AminoAcid
    let showsStructure: Bool
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(aminoAcid.displayName) · \(aminoAcid.code3) · \(aminoAcid.code1)").font(.display(25)).accessibilityAddTraits(.isHeader)
            if showsStructure { MoleculeView(structure: aminoAcid.structure, label: aminoAcid.spoken).frame(maxWidth: .infinity) }
            Text("\(Text("Side chain").bold().foregroundStyle(Color(hex: 0x99451E)))  \(ChemicalText.typeset(aminoAcid.sideChain))")
            if let note { Text(ChemicalText.typeset(note)) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}

/// What to remember about a functional group.
struct GroupCard: View {
    let group: FunctionalGroupDeck.Group
    /// On a drawing that isn't on screen already.
    let showsStructure: Bool
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.name.capitalizedFirst).font(.display(25)).accessibilityAddTraits(.isHeader)
            if showsStructure { MoleculeView(structure: group.structure, label: group.structure.spoken, emphasizes: true).frame(maxWidth: .infinity) }
            StudyText(ChemicalText.typeset(group.recognize))
            if let note { StudyText(ChemicalText.typeset(note)) }
            Text("\(showsStructure ? "One example" : "This molecule"): \(group.exampleName)").font(.subheadline).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}

/// The answer, why it is right, and where it was checked.
struct FactAnswer: View {
    let card: FactCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                StudyText(card.answer).font(.title3.weight(.semibold))
                StudyText(card.explanation)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("fact-answer")
            SourceLinks(title: card.sources.count == 1 ? "Source" : "Sources", links: card.sources.map { ($0.title, $0.url) })
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}

struct SourceLinks: View {
    let title: String
    let links: [(title: String, url: URL)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
            ForEach(links, id: \.url) { link in
                Link(destination: link.url) { Label(link.title, systemImage: "arrow.up.right").multilineTextAlignment(.leading) }
                    .font(.subheadline).frame(minHeight: 44)
            }
        }
    }
}
