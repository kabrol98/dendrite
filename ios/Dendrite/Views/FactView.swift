import DendriteCore
import SwiftUI

/// Fact cards in Recall: typed cards are graded, the others are rated by the student.
struct FactExercise: View {
    @Bindable var model: FactModel
    @State private var list: CardList?
    @FocusState private var isTyping: Bool
    @AccessibilityFocusState private var readsAnswer: Bool

    private enum CardList: Identifiable { case browse, hidden; var id: Self { self } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let notice = model.notice {
                Flow {
                    Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("fact-notice")
                    Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.buttonStyle(.quiet)
                        .accessibilityLabel(notice.mark == .flagged ? "Undo hiding the card" : "Undo skipping the card")
                }
            }
            if let card = model.card { page(card).id(card.id) } else { finished }
            Divider()
            lists
        }
        // Cards can become due while another screen is open.
        .onAppear { model.refresh() }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
        .onChange(of: model.result) { _, result in if result != nil { readsAnswer = true } }
        .onChange(of: model.isRevealed) { _, isRevealed in if isRevealed { readsAnswer = true } }
        .sheet(item: $list, onDismiss: model.listsClosed) { list in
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
                Button("Show answer") { model.reveal() }.buttonStyle(.primary)
            }
        } else {
            if let result = model.result {
                Label(verdict(result), systemImage: result.isRight ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(result.isRight ? Color.ring : Color.sideChain)
            }
            FactAnswer(card: card).accessibilityFocused($readsAnswer)
            if model.isRevealed {
                Text("How close were you?").font(.body.weight(.semibold))
                Flow {
                    Button(SelfGrade.matched.title) { model.rate(.matched) }.buttonStyle(.primary)
                    Button(SelfGrade.partial.title) { model.rate(.partial) }.buttonStyle(.quiet)
                    Button(SelfGrade.missed.title) { model.rate(.missed) }.buttonStyle(.quiet)
                }
                Text("This is your own rating. It decides when the card comes back, and is kept apart from typed answers.").font(.footnote).foregroundStyle(Color.quiet)
            } else {
                Button("Next") { model.next() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
            }
        }
        Flow {
            Button("I know this already", systemImage: "checkmark") { model.mark(.known) }
                .accessibilityHint("Stops scheduling this card. You can bring it back.")
            Button("Looks wrong", systemImage: "flag") { model.mark(.flagged) }
                .accessibilityHint("Hides this card and leaves it out of your results. You can bring it back.")
        }
        .buttonStyle(.quiet)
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
            Flow {
                Button("Check answer") { model.check() }.buttonStyle(.primary).disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Show answer") { model.reveal() }.buttonStyle(.quiet)
            }
        }
    }

    private func verdict(_ result: FactModel.Result) -> String {
        switch result {
        case .typed(isRight: true, let spelling): spelling.map { "Correct. It’s spelled \($0)." } ?? "Correct"
        case .typed(isRight: false, _): "Not quite. You typed “\(model.text.trimmingCharacters(in: .whitespacesAndNewlines))”. It will come back."
        case .shown: "Shown, so it will come back"
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 14) {
            let waiting = model.waitingForRetry
            Text(waiting == 0 ? "All caught up. Nice work!" : "\(waiting) to try again").font(.display(30)).accessibilityAddTraits(.isHeader)
            if let day = model.nextDueDay, waiting == 0 { Text("The next review is due \(day.friendly).").foregroundStyle(Color.quiet) }
            if let pause = model.pauseReason { Text(pause) }
            Flow {
                if waiting > 0 { Button("Retry missed cards") { model.retryMissed() }.buttonStyle(.primary) }
                if model.moreCount > 0 { Button("Learn \(model.moreCount) more today") { model.askForMore() }.buttonStyle(.quiet) }
            }
            if model.moreCount > 0 {
                Text("New cards are spread out so you meet them all well before the MCAT. Each one you add now comes back for review tomorrow.").font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }
}

private extension FactModel.Result {
    var isRight: Bool { if case .typed(isRight: true, _) = self { true } else { false } }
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

/// Every card by topic. Looking at one here is not a review.
private struct FactBrowser: View {
    let model: FactModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let library = model.schedule?.library {
                    let topics = Dictionary(grouping: library.syllabus.topics.filter { !library.cards(topicID: $0.id, includingSubtopics: false).isEmpty }, by: \.categoryID)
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
            .navigationTitle("Browse cards").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { FactTopic(model: model, topicID: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct FactTopic: View {
    let model: FactModel
    let topicID: String

    var body: some View {
        List {
            ForEach(model.schedule?.library.cards(topicID: topicID, includingSubtopics: false) ?? []) { card in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 14) {
                        FactAnswer(card: card)
                        actions(card)
                    }
                    .padding(.vertical, 6)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: card.prompt)
                        Text(status(card)).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                }
            }
        }
        .navigationTitle(model.name(of: topicID)).navigationBarTitleDisplayMode(.inline)
    }

    private func status(_ card: FactCard) -> String {
        guard let schedule = model.schedule else { return "" }
        if schedule.has(.flagged, card.id) { return "Hidden, because it looks wrong" }
        if schedule.has(.known, card.id) { return "Known already" }
        return schedule.isScheduled(card) ? "In your reviews" : "Not in your reviews"
    }

    private func actions(_ card: FactCard) -> some View {
        Flow {
            if model.schedule?.has(.flagged, card.id) == true {
                Button("Bring back") { model.set(.flagged, card.id, false) }
            } else {
                if model.schedule?.has(.known, card.id) == true {
                    Button("Bring back") { model.set(.known, card.id, false) }
                } else if !card.isCore, model.schedule?.has(.added, card.id) == true {
                    Button("Remove from my reviews", systemImage: "minus") { model.set(.added, card.id, false) }
                } else if !card.isCore {
                    Button("Add to my reviews", systemImage: "plus") { model.set(.added, card.id, true) }
                } else {
                    Button("I know this already", systemImage: "checkmark") { model.set(.known, card.id, true) }
                }
                Button("Looks wrong", systemImage: "flag") { model.set(.flagged, card.id, true) }
            }
        }
        .buttonStyle(.quiet)
    }
}
