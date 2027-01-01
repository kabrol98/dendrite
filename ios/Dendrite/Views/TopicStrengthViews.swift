import DendriteCore
import SwiftUI

extension TopicStrength {
    var title: String {
        switch self {
        case .notEnough: "Not enough yet"
        case .needsWork: "Needs work"
        case .gettingThere: "Getting there"
        case .rightSoFar: "Right so far"
        case .strong: "Strong"
        }
    }
    var color: Color {
        switch self {
        case .notEnough: .canvas
        case .needsWork: .apricot
        case .gettingThere: .lilac
        case .rightSoFar, .strong: .sage
        }
    }
}

/// The first card in Progress: what to work on, and the way to every topic.
struct TopicStrengthCard: View {
    let model: TopicStrengthModel
    let gaps: GapModel
    let guided: GuidedLessonShelf
    @State private var showsAll = false
    private static let limit = 4

    var body: some View {
        // Worked out once, because it goes through every answer.
        if let overview = model.overview {
            VStack(alignment: .leading, spacing: 14) {
                Text("Topics to work on").font(.display(25)).accessibilityAddTraits(.isHeader)
                Text("From answers you gave without help, and mistakes you logged from practice exams.").foregroundStyle(Color.quiet)
                RewatchNotice(model: model)
                // Otherwise its own row below continues it.
                if let open = gaps.open, !overview.toWorkOn.prefix(Self.limit).contains(where: { $0.id == open.topicID }) {
                    GapContinue(gaps: gaps, guided: guided, session: open)
                    Color.line.frame(height: 1)
                }
                if overview.toWorkOn.isEmpty { Text(Self.empty(overview)).accessibilityIdentifier("no-topics-to-work-on") }
                BlockedNote(overview: overview, rows: Array(overview.toWorkOn.prefix(Self.limit)))
                ForEach(overview.toWorkOn.prefix(Self.limit)) { row in
                    TopicStrengthRow(model: model, gaps: gaps, guided: guided, row: row, openSession: overview.openSession)
                    Color.line.frame(height: 1)
                }
                if !overview.toWorkOn.isEmpty, overview.waiting > 0 {
                    Text("\(overview.waiting) more \(overview.waiting == 1 ? "topic" : "topics") to work on, with nothing to practice right now.").foregroundStyle(Color.quiet)
                }
                fact("Topics covered, right or wrong", overview.covered)
                if overview.sessionQuestions.total > 0 { fact("Of the session questions you answered without help", overview.sessionQuestions, " right") }
                Button("See all topics") { showsAll = true }.buttonStyle(.quiet).padding(.top, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            // Dismissing a suggestion moves the next one up.
            .ignoresTapsAtFirst(model.notice)
            .accessibilityElement(children: .contain)
            .sheet(isPresented: $showsAll) { AllTopicsSheet(model: model).closesWithEscape().preferredColorScheme(.light).tint(.evergreen) }
            .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
        }
    }

    static func empty(_ overview: TopicStrengthModel.Overview) -> String {
        if overview.waiting > 0 { return "\(overview.waiting) \(overview.waiting == 1 ? "topic" : "topics") to work on, with nothing to practice right now. See all topics for details." }
        if overview.labeled.isEmpty { return "Nothing yet. A topic gets a label after \(TopicStrengths.minimumAnswers) answers without help." }
        return "Nothing stands out right now."
    }

    private func fact(_ title: String, _ tally: Tally, _ unit: String = "") -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text("\(tally.correct) of \(tally.total)\(unit)").font(.body.weight(.semibold)).monospacedDigit()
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
                Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.buttonStyle(.quiet).accessibilityLabel(notice.undoLabel)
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
    /// `nil` in the full list, which has no way to start work on a gap.
    var gaps: GapModel?
    var guided: GuidedLessonShelf?
    let row: TopicStrengthModel.Row
    let openSession: String?
    /// In the full list: the ratings too, and beside each button that is off, why.
    var isFull = false
    @Environment(Navigation.self) private var navigation

    private var offer: GapModel.Offer? { gaps?.offer(on: row.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let gaps, let guided, let open = gaps.open, open.topicID == row.id {
                GapContinue(gaps: gaps, guided: guided, session: open)
            } else {
                let offer = offer
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) { text(offer).frame(minWidth: 260, maxWidth: .infinity, alignment: .leading); buttons(offer) }
                    VStack(alignment: .leading, spacing: 10) { text(offer); buttons(offer) }
                }
            }
            if let suggestion = row.rewatch ?? row.clearing {
                VStack(alignment: .leading, spacing: 10) {
                    Label(suggestion, systemImage: "play.rectangle").fixedSize(horizontal: false, vertical: true)
                    Flow {
                        if row.canLogRewatch {
                            Button("I rewatched it", systemImage: "checkmark") { model.logRewatch(row) }.buttonStyle(.quiet)
                                .accessibilityLabel("I rewatched \(row.name)").accessibilityHint("Logs it in your study history")
                        }
                        if row.rewatch != nil {
                            Button("Dismiss") { model.dismissRewatch(row) }.buttonStyle(.quiet)
                                .accessibilityLabel("Dismiss the suggestion for \(row.name)").accessibilityHint("It comes back after a new miss on a later day")
                        }
                    }
                }
                .padding(17).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func text(_ offer: GapModel.Offer?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Flow {
                Text(row.name).font(.body.weight(.semibold))
                StrengthLabel(strength: row.standing.strength)
            }
            ForEach(offer.map { [$0.evidence, $0.exam].compactMap { $0 } } ?? row.details, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.quiet) }
            if isFull, let ratings = row.ratings { Text(ratings).font(.subheadline).foregroundStyle(Color.quiet) }
            if case .nothing(let reason) = row.practice, ![.strong, .rightSoFar].contains(row.standing.strength) { Text(reason).font(.subheadline).foregroundStyle(Color.quiet) }
            if isFull, row.practice == .blocked, let openSession {
                Text("Finish your session on \(openSession) first.").font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ offer: GapModel.Offer?) -> some View {
        HStack(spacing: 10) {
            if let offer { Button(offer.start) { navigation.open(offer) }.buttonStyle(.quiet).fixedSize().accessibilityLabel("\(offer.start): \(row.name)") }
            if offer?.kind != .check { button(offer) }
        }
    }

    @ViewBuilder private func button(_ offer: GapModel.Offer?) -> some View {
        if let title = row.practice.title {
            Button(offer != nil && [.questions, .blocked].contains(row.practice) ? "Just practice" : title) { model.practice(row, navigation) }.buttonStyle(.quiet).fixedSize().disabled(row.practice == .blocked)
                .accessibilityLabel("\(title): \(row.name)")
                .accessibilityHint(row.practice == .blocked ? openSession.map { "Finish your session on \($0) first" } ?? "" : "")
        }
    }
}

/// The topics to work on in one exam section.
struct SectionTopicsSheet: View {
    let model: TopicStrengthModel
    let section: ExamSection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let overview = model.overview {
                    let all = overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows), byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
                    let rows = model.toWorkOn(in: section).compactMap { byID[$0] }
                    Section {
                        RewatchNotice(model: model)
                        BlockedNote(overview: overview, rows: rows)
                        Text(rows.isEmpty ? "Nothing left to work on here right now." : "From answers you gave without help, and mistakes you logged from practice exams.").font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    ForEach(rows) { TopicStrengthRow(model: model, row: $0, openSession: overview.openSession, isFull: true).padding(.vertical, 4) }
                }
            }
            .ignoresTapsAtFirst(model.notice)
            .navigationTitle("\(section.title) topics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
                    let labeled = [TopicStrength.needsWork, .gettingThere, .rightSoFar, .strong].filter { overview.labeled[$0] != nil }
                    Section {
                        RewatchNotice(model: model)
                        BlockedNote(overview: overview, rows: overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows))
                        Text("Labels use your latest \(TopicStrengths.latest) questions and \(TopicStrengths.latest) cards in each topic, answered without help. A card’s answer you had to show counts as not right. Needs work is under 60% right. Strong is 80% or more, with right answers on different days. Right so far is the same on one day, with nothing left to check it on another. Cards can’t hide questions you missed.")
                            .font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    ForEach(labeled, id: \.self) { strength in
                        Section(strength.title) { ForEach(overview.labeled[strength]!) { TopicStrengthRow(model: model, row: $0, openSession: overview.openSession, isFull: true).padding(.vertical, 4) } }
                    }
                    Section(TopicStrength.notEnough.title) {
                        ForEach(overview.unlabeled) { category in
                            DisclosureGroup {
                                ForEach(category.rows) { TopicStrengthRow(model: model, row: $0, openSession: overview.openSession, isFull: true).padding(.vertical, 4) }
                            } label: {
                                LabeledContent(category.name, value: "\(category.rows.count)").frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .ignoresTapsAtFirst(model.notice)
            .navigationTitle("All topics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
