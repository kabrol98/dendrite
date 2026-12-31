import DendriteCore
import SwiftUI

extension TopicStrength {
    var title: String {
        switch self {
        case .notEnough: "Not enough yet"
        case .needsWork: "Needs work"
        case .gettingThere: "Getting there"
        case .strong: "Strong"
        }
    }
    fileprivate var color: Color {
        switch self {
        case .notEnough: .canvas
        case .needsWork: .apricot
        case .gettingThere: .lilac
        case .strong: .sage
        }
    }
}

/// The first card in Progress: what to work on, and the way to every topic.
struct TopicStrengthCard: View {
    let model: TopicStrengthModel
    @State private var showsAll = false
    private static let limit = 4

    var body: some View {
        // Worked out once, because it goes through every answer.
        if let overview = model.overview {
            VStack(alignment: .leading, spacing: 14) {
                Text("Topics to work on").font(.display(25)).accessibilityAddTraits(.isHeader)
                Text("From answers you gave without help, and mistakes you logged from practice exams.").foregroundStyle(Color.quiet)
                RewatchNotice(model: model)
                if overview.toWorkOn.isEmpty { Text(Self.empty(overview)).accessibilityIdentifier("no-topics-to-work-on") }
                BlockedNote(overview: overview, rows: Array(overview.toWorkOn.prefix(Self.limit)))
                ForEach(overview.toWorkOn.prefix(Self.limit)) { row in
                    TopicStrengthRow(model: model, row: row)
                    Color.line.frame(height: 1)
                }
                if !overview.toWorkOn.isEmpty, overview.waiting > 0 {
                    Text("\(overview.waiting) more \(overview.waiting == 1 ? "topic" : "topics") to work on, with nothing to practice right now.").foregroundStyle(Color.quiet)
                }
                fact("Topics covered, right or wrong", overview.covered)
                if overview.sessionQuestions.total > 0 { fact("Session questions right without help", overview.sessionQuestions) }
                Button("See all topics") { showsAll = true }.buttonStyle(.quiet).padding(.top, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            .accessibilityElement(children: .contain)
            .sheet(isPresented: $showsAll) { AllTopicsSheet(model: model).preferredColorScheme(.light).tint(.evergreen) }
            .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
        }
    }

    static func empty(_ overview: TopicStrengthModel.Overview) -> String {
        if overview.waiting > 0 { return "\(overview.waiting) \(overview.waiting == 1 ? "topic" : "topics") to work on, with nothing to practice right now. See all topics for details." }
        if overview.labeled.isEmpty { return "Nothing yet. A topic gets a label after \(TopicStrengths.minimumAnswers) answers without help." }
        return "Nothing stands out right now."
    }

    private func fact(_ title: String, _ tally: Tally) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text("\(tally.correct) of \(tally.total)").font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RewatchNotice: View {
    let model: TopicStrengthModel

    var body: some View {
        if let notice = model.notice {
            Flow {
                Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44)
                Button("Undo", systemImage: "arrow.uturn.backward") { model.undoRewatch() }.buttonStyle(.quiet).accessibilityLabel("Undo logging the topic")
            }
        }
    }
}

/// Why some Practice buttons are off.
private struct BlockedNote: View {
    let overview: TopicStrengthModel.Overview
    let rows: [TopicStrengthModel.Row]
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let open = overview.openSession, rows.contains(where: { $0.practice == .blocked }) {
            Flow {
                Text("Finish your session on \(open) to start another topic.").frame(minHeight: 44)
                Button("Resume session") { navigation.openPractice() }.buttonStyle(.quiet)
            }
        }
    }
}

/// One topic: its label, what that rests on, and a way to practice it.
struct TopicStrengthRow: View {
    let model: TopicStrengthModel
    let row: TopicStrengthModel.Row
    var showsRatings = false
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) { text.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading); button }
                VStack(alignment: .leading, spacing: 10) { text; button }
            }
            if let rewatch = row.rewatch {
                VStack(alignment: .leading, spacing: 10) {
                    Label(rewatch, systemImage: "play.rectangle").fixedSize(horizontal: false, vertical: true)
                    Button("I rewatched it", systemImage: "checkmark") { model.logRewatch(row) }.buttonStyle(.quiet)
                        .accessibilityLabel("I rewatched \(row.name)").accessibilityHint("Logs it in your study history")
                }
                .padding(17).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 5) {
            Flow {
                Text(row.name).font(.body.weight(.semibold))
                Text(row.standing.strength.title).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 3)
                    .background(row.standing.strength.color, in: .capsule)
            }
            ForEach(row.details, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.quiet) }
            if showsRatings, let ratings = row.ratings { Text(ratings).font(.subheadline).foregroundStyle(Color.quiet) }
            if case .nothing(let reason) = row.practice, row.standing.strength != .strong { Text(reason).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var button: some View {
        if let title = row.practice.title {
            Button(title) { model.practice(row, navigation) }.buttonStyle(.quiet).fixedSize().disabled(row.practice == .blocked)
                .accessibilityLabel("\(title): \(row.name)")
        }
    }
}

/// Every broad topic. Those without a label stay folded by exam category.
private struct AllTopicsSheet: View {
    let model: TopicStrengthModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let overview = model.overview {
                    let labeled = [TopicStrength.needsWork, .gettingThere, .strong].filter { overview.labeled[$0] != nil }
                    Section {
                        RewatchNotice(model: model)
                        BlockedNote(overview: overview, rows: overview.labeled.values.flatMap { $0 })
                        Text("Labels use your latest \(TopicStrengths.latest) questions and \(TopicStrengths.latest) cards in each topic, answered without help. Needs work is under 60% right. Strong is 80% or more, with right answers on different days.")
                            .font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    ForEach(labeled, id: \.self) { strength in
                        Section(strength.title) { ForEach(overview.labeled[strength]!) { TopicStrengthRow(model: model, row: $0, showsRatings: true).padding(.vertical, 4) } }
                    }
                    Section(TopicStrength.notEnough.title) {
                        ForEach(overview.unlabeled) { category in
                            DisclosureGroup {
                                ForEach(category.rows) { TopicStrengthRow(model: model, row: $0, showsRatings: true).padding(.vertical, 4) }
                            } label: {
                                LabeledContent(category.name, value: "\(category.rows.count)").frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .navigationTitle("All topics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
