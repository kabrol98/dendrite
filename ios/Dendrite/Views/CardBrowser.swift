import DendriteCore
import SwiftUI

/// Questions or cards the student took out, each with a way back.
struct HiddenList: View {
    struct Row: Identifiable { let id, text, detail: String }
    struct Part: Identifiable {
        var title: String?
        let rows: [Row]
        let footer: String
        let bringBack: (String) -> Void
        var id: String { title ?? "" }
    }

    let title: String
    let sections: [Part]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    StudyText(row.text)
                                    Text(row.detail).font(.subheadline).foregroundStyle(Color.quiet)
                                }
                                Spacer(minLength: 12)
                                Button("Bring back") { section.bringBack(row.id) }.buttonStyle(.quiet).accessibilityLabel("Bring back: \(row.text)")
                            }
                        }
                    } header: { if let title = section.title { Text(title) } } footer: { Text(section.footer) }
                }
            }
            // The next row moves up under the finger.
            .ignoresTapsAtFirst(sections.flatMap(\.rows).map(\.id))
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct HiddenCards: View {
    let plan: RecallPlan

    var body: some View {
        HiddenList(title: "Hidden and skipped", sections: [
            part("Looks wrong", .flagged, "Nothing is hidden.", "You said these look wrong. Bringing one back also brings back any answer you gave."),
            part("Known already", .known, "Nothing is skipped.", "You said you know these. Bringing one back schedules it again."),
        ])
    }

    private func part(_ title: String, _ mark: FactMark, _ empty: String, _ footer: String) -> HiddenList.Part {
        let cards = plan.schedule?.cards(marked: mark) ?? []
        return .init(
            title: title, rows: cards.map { .init(id: $0.id, text: $0.summary, detail: plan.name(of: $0.topicID)) },
            footer: cards.isEmpty ? empty : footer, bringBack: { plan.set(mark, $0, false) })
    }
}

/// Cards to look through. Looking at one here is not a review.
struct CardBrowser: View {
    let plan: RecallPlan
    let study: StudyModel
    let catalog: TopicCatalog
    /// One topic's cards, or `nil` for every topic.
    var topicID: String?
    @State private var search = ""
    @State private var isSearchOpen = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let topicID {
                    TopicCards(plan: plan, study: study, topicID: topicID).navigationTitle(plan.name(of: topicID))
                } else {
                    List { if search.allSatisfy(\.isWhitespace) { topics } else { results } }
                        .navigationTitle("Browse cards")
                        .keys([KeyAction(title: "Search cards", key: "f", modifiers: .command) { isSearchOpen = true }])
                        .searchable(text: $search, isPresented: $isSearchOpen, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cards")
                        .autocorrectionDisabled()
                        .navigationDestination(for: String.self) { id in
                            TopicCards(plan: plan, study: study, topicID: id).navigationTitle(plan.name(of: id)).navigationBarTitleDisplayMode(.inline)
                        }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private var topics: some View {
        Section { Text("\(RecallPlan.coreNote) They come up on their own. Add any others you want to review.").font(.subheadline) }
        ForEach(Subject.allCases) { subject in
            ForEach(catalog.categories(in: subject)) { category in
                let topics = category.topics.filter { catalog.cardCount($0.id) > 0 }
                if !topics.isEmpty { Section(category.name) { ForEach(topics) { row($0) } } }
            }
        }
    }

    private func row(_ topic: TopicCatalog.Topic) -> some View {
        NavigationLink(value: topic.id) { LabeledContent(topic.name, value: catalog.detail(topic.id)) }
    }

    @ViewBuilder private var results: some View {
        let cards = study.factCards?.search(search) ?? [], topics = catalog.search(search).filter { $0.reason != nil && TopicCards.hasStructures($0.id) }
        if !topics.isEmpty { Section("Structures") { ForEach(topics) { row($0.topic) } } }
        Section(cards.isEmpty ? "No cards match" : "\(cards.count) \(cards.count == 1 ? "card" : "cards")") { FactRows(plan: plan, cards: cards) }
    }
}

/// Everything one topic has: its structures, equations and pathways, then its facts.
private struct TopicCards: View {
    let plan: RecallPlan
    let study: StudyModel
    let topicID: String

    static func hasStructures(_ id: String) -> Bool { [FunctionalGroupDeck.topicID, AminoAcidDeck.topicID].contains(id) }

    var body: some View {
        List {
            if topicID == FunctionalGroupDeck.topicID, let deck = study.groups {
                Section("Groups") { ForEach(deck.groups) { group in StructureRow(title: group.name.capitalizedFirst) { GroupCard(group: group, showsStructure: true) } } }
                Section("Molecules") { ForEach(deck.molecules) { molecule in StructureRow(title: molecule.name.capitalizedFirst) { MoleculeParts(molecule: molecule, deck: deck) } } }
            }
            if topicID == AminoAcidDeck.topicID {
                Section("Amino acids") { ForEach(study.deck.aminoAcids) { acid in StructureRow(title: acid.name) { AnswerCard(aminoAcid: acid, showsStructure: true, note: study.deck.contrast(for: acid.id)) } } }
            }
            let equations = study.cards.equations?.equations.filter { $0.topicID == topicID } ?? [], pathways = study.cards.pathways?.pathways.filter { $0.topicID == topicID } ?? []
            if !equations.isEmpty { Section("Equations") { ForEach(equations) { equation in StructureRow(title: equation.name) { EquationAnswer(equation: equation) } } } }
            if !pathways.isEmpty { Section("Pathways") { ForEach(pathways) { pathway in StructureRow(title: pathway.name) { PathwaySteps(pathway: pathway) } } } }
            let facts = study.factCards?.cards(topicID: topicID) ?? []
            if !facts.isEmpty { Section(Self.hasStructures(topicID) || !equations.isEmpty || !pathways.isEmpty ? "Fact cards" : "") { FactRows(plan: plan, cards: facts) } }
        }
    }
}

private struct StructureRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View { DisclosureGroup { content.padding(.vertical, 6) } label: { Text(title).frame(minHeight: 32) } }
}

private struct PathwaySteps: View {
    let pathway: PathwayDeck.Pathway
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudyText(pathway.summary)
            StepList(steps: pathway.steps)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MoleculeParts: View {
    let molecule: FunctionalGroupDeck.Molecule
    let deck: FunctionalGroupDeck
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MoleculeView(structure: molecule.structure, label: molecule.structure.spoken).frame(maxWidth: .infinity)
            Text(molecule.parts.compactMap { part in deck.group(part.groupID).map { $0.name + (part.occurrences.count > 1 ? " × \(part.occurrences.count)" : "") } }.formatted(.list(type: .and)).capitalizedFirst)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FactRows: View {
    let plan: RecallPlan
    let cards: [FactCard]

    var body: some View {
        ForEach(cards) { card in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 14) {
                    FactAnswer(card: card)
                    ActionButtons(actions: plan.listActions(card))
                }
                .padding(.vertical, 6)
                // "Add to my reviews" turns into "Remove from my reviews".
                .ignoresTapsAtFirst(plan.listActions(card).map(\.title))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    StudyText(card.prompt)
                    Text(status(card)).font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
        }
    }

    private func status(_ card: FactCard) -> String {
        guard let schedule = plan.schedule else { return "" }
        if schedule.has(.flagged, card.id) { return "Hidden, because it looks wrong" }
        if schedule.has(.known, card.id) { return "Known already" }
        guard schedule.card(card.id).map(schedule.isScheduled) == true else { return "Not in your reviews" }
        let kind = card.isCore ? "Core card, in your reviews" : "In your reviews"
        return schedule.claim(on: card.id) == nil ? kind : kind + ". You said your last answer was right"
    }
}
