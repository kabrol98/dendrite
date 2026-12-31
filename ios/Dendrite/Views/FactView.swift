import DendriteCore
import SwiftUI

/// Fact cards in Recall: typed cards are graded, the others are rated by the student.
struct FactExercise: View {
    @Bindable var model: FactModel
    var scroll: ScrollViewProxy?
    @State private var list: CardList?
    @FocusState private var isTyping: Bool
    @AccessibilityFocusState private var readsAnswer: Bool

    private enum CardList: Identifiable { case browse, hidden; var id: Self { self } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let notice = model.notice {
                Flow {
                    Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("fact-notice")
                    if let undo = model.undoAction { FactButton(action: undo) }
                }
            }
            if let card = model.card { page(card).id(card.id) } else { finished }
            Divider()
            lists
        }
        // Links, ratings and the next card's buttons take the place of what was tapped.
        .ignoresTapsAtFirst(model.card?.id).ignoresTapsAtFirst(model.result).ignoresTapsAtFirst(model.isRevealed).ignoresTapsAtFirst(model.notice)
        // Cards can become due while another screen is open.
        .onAppear { model.refresh() }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
        .onChange(of: model.result) { _, result in if result != nil { readsAnswer = true } }
        .onChange(of: model.isRevealed) { _, isRevealed in if isRevealed { readsAnswer = true } }
        .sheet(item: $list) { list in
            Group {
                switch list {
                case .browse: FactBrowser(model: model)
                case .hidden: HiddenFacts(model: model)
                }
            }
            .preferredColorScheme(.light).tint(.evergreen)
        }
    }

    private var lists: some View {
        let count = (model.schedule?.cards(marked: .flagged).count ?? 0) + (model.schedule?.cards(marked: .known).count ?? 0)
        return Flow {
            Button("Browse cards", systemImage: "books.vertical") { list = .browse }
            if count > 0 { Button("Hidden and skipped (\(count))", systemImage: "eye.slash") { list = .hidden } }
        }
        .buttonStyle(.quiet)
    }

    @ViewBuilder private func page(_ card: FactCard) -> some View {
        let isAnswered = model.result != nil || model.isRevealed
        if !isAnswered, let today = model.todayReason {
            VStack(alignment: .leading, spacing: 6) {
                Text(today).font(.subheadline).accessibilityIdentifier("today-reason")
                Text(FactModel.coreNote).font(.footnote).foregroundStyle(Color.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        if !isAnswered, let reason = model.reason {
            Label(reason, systemImage: "calendar").font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("review-reason")
        }
        VStack(alignment: .leading, spacing: 6) {
            // Only after the answer: "Zymogens" would give one away.
            if isAnswered { Text(model.name(of: card.topicID)).eyebrow() }
            Text(verbatim: card.prompt).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("fact-prompt")
        }
        .fixedSize(horizontal: false, vertical: true)
        if !isAnswered {
            if card.typedItem != nil { entry } else {
                Text("Say or write your answer, then compare it.").font(.subheadline)
                FactButtons(actions: model.actions)
            }
        } else {
            if let result = model.result {
                Label(verdict(result), systemImage: result == .claimed ? "person.crop.circle.badge.checkmark" : result.isRight ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(result.isRight ? Color.ring : Color.sideChain)
            }
            FactAnswer(card: card).accessibilityFocused($readsAnswer)
            if model.isRevealed {
                Text("How close were you?").font(.body.weight(.semibold))
                FactButtons(actions: model.actions)
                Text("This is your own rating. It decides when the card comes back, and is kept apart from typed answers.").font(.footnote).foregroundStyle(Color.quiet)
            } else {
                FactButtons(actions: model.actions)
            }
        }
        FactButtons(actions: model.markActions)
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Your answer", text: $model.text)
                .font(.title3).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .focused($isTyping)
                .onSubmit { model.check(); isTyping = model.result == nil }
                .padding(.horizontal, 14).frame(maxWidth: 480, minHeight: 52)
                .background(.white, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isTyping ? Color.ring : Color(hex: 0xC9D2C6), lineWidth: isTyping ? 2 : 1) }
                .accessibilityIdentifier("answer")
            if let hint = model.hint { Text(hint).font(.callout).foregroundStyle(Color.sideChain) }
            FactButtons(actions: model.actions)
        }
        .keptAboveKeyboard(isTyping: isTyping, hint: model.hint, scroll)
    }

    private func verdict(_ result: FactModel.Result) -> String {
        switch result {
        case .typed(isRight: true, let spelling): spelling.map { "Correct. It’s spelled \($0)." } ?? "Correct"
        case .typed(isRight: false, _): "Not quite. You typed “\(model.text.trimmingCharacters(in: .whitespacesAndNewlines))”. It will come back."
        case .shown: "Shown, so it will come back"
        case .claimed: "Counted as right. This is your own rating, kept apart from typed answers."
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 14) {
            let waiting = model.waitingForRetry
            Text(waiting == 0 ? (model.offer?.waiting.isEmpty == false ? "That’s enough for today. Nice work!" : "All caught up. Nice work!") : "\(waiting) to try again").font(.display(30)).accessibilityAddTraits(.isHeader)
            if let day = model.nextDueDay, waiting == 0 { Text("The next review is due \(day.friendly).").foregroundStyle(Color.quiet) }
            if let pause = model.pauseReason { Text(pause) }
            FactButtons(actions: model.actions)
            if model.moreCount > 0 {
                Text("\(model.moreNote) \(FactModel.coreNote)").font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }
}

private extension FactModel.Result {
    var isRight: Bool { if case .typed(isRight: true, _) = self { true } else { self == .claimed } }
}

private struct FactButton: View {
    let action: FactAction

    var body: some View {
        Group {
            if action.isPrimary { button.buttonStyle(.primary) } else { button.buttonStyle(.quiet) }
        }
        .disabled(!action.isEnabled)
        .keyboardShortcut(action.isDefault ? .defaultAction : nil)
        .accessibilityLabel(action.label ?? action.title)
        .accessibilityHint(action.hint ?? "")
    }

    @ViewBuilder private var button: some View {
        if let icon = action.icon { Button(action.title, systemImage: icon, action: action.run) } else { Button(action.title, action: action.run) }
    }
}

private struct FactButtons: View {
    let actions: [FactAction]
    var body: some View { Flow { ForEach(actions) { FactButton(action: $0) } } }
}

/// The answer, why it is right, and where it was checked.
private struct FactAnswer: View {
    let card: FactCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: card.answer).font(.title3.weight(.semibold))
                Text(verbatim: card.explanation)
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

// MARK: Lists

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
                                    Text(verbatim: row.text)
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

private struct HiddenFacts: View {
    let model: FactModel

    var body: some View {
        HiddenList(title: "Hidden and skipped", sections: [
            part("Looks wrong", .flagged, "Nothing is hidden.", "You said these look wrong. Bringing one back also brings back any answer you gave."),
            part("Known already", .known, "Nothing is skipped.", "You said you know these. Bringing one back schedules it again."),
        ])
    }

    private func part(_ title: String, _ mark: FactMark, _ empty: String, _ footer: String) -> HiddenList.Part {
        let cards = model.schedule?.cards(marked: mark) ?? []
        return .init(
            title: title, rows: cards.map { .init(id: $0.id, text: $0.prompt, detail: model.name(of: $0.topicID)) },
            footer: cards.isEmpty ? empty : footer, bringBack: { model.set(mark, $0, false) })
    }
}

/// Every card by topic, or those that match a search. Looking at one here is not a review.
private struct FactBrowser: View {
    let model: FactModel
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { if search.allSatisfy(\.isWhitespace) { topics } else { results } }
                .navigationTitle("Browse cards").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cards")
                .autocorrectionDisabled()
                .navigationDestination(for: String.self) { topicID in
                    List { FactRows(model: model, cards: model.schedule?.library.cards(topicID: topicID, includingSubtopics: false) ?? []) }
                        .navigationTitle(model.name(of: topicID)).navigationBarTitleDisplayMode(.inline)
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private var topics: some View {
        if let library = model.schedule?.library {
            let topics = Dictionary(grouping: library.syllabus.topics.filter { !library.cards(topicID: $0.id, includingSubtopics: false).isEmpty }, by: \.categoryID)
            Section { Text("\(FactModel.coreNote) They come up on their own. Add any others you want to review.").font(.subheadline) }
            ForEach(library.syllabus.categories.filter { topics[$0.id] != nil }) { category in
                Section(category.name) {
                    ForEach(topics[category.id] ?? []) { topic in
                        NavigationLink(value: topic.id) {
                            LabeledContent(topic.name, value: "\(library.cards(topicID: topic.id, includingSubtopics: false).count)")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        let cards = model.schedule?.library.search(search) ?? []
        Section(cards.isEmpty ? "No cards match" : "\(cards.count) \(cards.count == 1 ? "card" : "cards")") { FactRows(model: model, cards: cards) }
    }
}

private struct FactRows: View {
    let model: FactModel
    let cards: [FactCard]

    var body: some View {
        ForEach(cards) { card in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 14) {
                    FactAnswer(card: card)
                    FactButtons(actions: model.listActions(card))
                }
                .padding(.vertical, 6)
                // "Add to my reviews" turns into "Remove from my reviews".
                .ignoresTapsAtFirst(model.listActions(card).map(\.title))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: card.prompt)
                    Text(status(card)).font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
        }
    }

    private func status(_ card: FactCard) -> String {
        guard let schedule = model.schedule else { return "" }
        if schedule.has(.flagged, card.id) { return "Hidden, because it looks wrong" }
        if schedule.has(.known, card.id) { return "Known already" }
        guard schedule.isScheduled(card) else { return "Not in your reviews" }
        let kind = card.isCore ? "Core card, in your reviews" : "In your reviews"
        return schedule.claim(on: card.id) == nil ? kind : kind + ". You said your last answer was right"
    }
}
