import DendriteCore
import SwiftUI

/// Today's review or a session on one topic: one card at a time, then how it went.
struct SessionView: View {
    let study: StudyModel
    let model: RecallSession
    @Environment(Navigation.self) private var navigation
    /// The page's size above the keyboard.
    @State private var room = CGSize(width: 1000, height: CGFloat.infinity)
    @State private var isTyping = false

    /// With so little room above the keyboard, the question needs all of it.
    private var isCramped: Bool { isTyping && room.height < 620 }

    var body: some View {
        VStack(spacing: 0) {
            if !isCramped { header }
            ScrollViewReader { scroll in
                Page {
                    if let notice = model.notice { NoticeRow(text: notice.text, undo: model.undoAction) }
                    if let card = model.card {
                        CardView(study: study, model: model, card: card, scroll: scroll, room: room, isCramped: isCramped, isTyping: $isTyping)
                            // Also when the same card comes straight back.
                            .id("\(card.id).\(model.attempt)")
                    } else if model.isOver {
                        SessionEnd(model: model)
                    }
                }
                .onChange(of: model.attempt) { scroll.scrollTo("card", anchor: .top) }
            }
            // Next, ratings and the next card's buttons take the place of what was tapped.
            .ignoresTapsAtFirst(model.attempt).ignoresTapsAtFirst(model.result).ignoresTapsAtFirst(model.isRevealed).ignoresTapsAtFirst(model.drawingCheck).ignoresTapsAtFirst(model.notice)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onAppear {
            model.isOpen = true
            if model.scope == .review { model.startReview() } else { model.refresh() }
            // Dropped since, such as at midnight.
            if model.card == nil, !model.isOver { navigation.back() }
        }
        .onDisappear { model.isOpen = false }
        .keys(model.isOver ? [] : [.escape("Stop", leave)], shown: model.attempt)
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }

    private var header: some View {
        Group { if !model.isOver { PlaceHeader(title: model.title, position: model.position, fraction: model.fraction) { stop } } }
    }

    private var stop: some View {
        Button("Stop", systemImage: "xmark", action: leave)
        .buttonStyle(.quiet).accessibilityHint(model.hasAnswers ? "Ends the session. Your answers are saved." : "Ends the session.")
    }

    private func leave() {
        model.stop()
        if !model.isOver { navigation.back() }
    }
}

extension RecallSession {
    /// `type` puts the cursor in the answer's field. What can't be taken back has no key: showing the answer to a typed card
    /// counts as a miss, and "I was right" and hiding are the student's own word.
    func cardKeys(type: @escaping @MainActor () -> Void = {}) -> [KeyAction] {
        guard let card else { return [] }
        let actions = actions
        if isRevealed { return zip("123", actions).map { number, action in KeyAction(title: action.title, key: KeyEquivalent(number), run: action.run) } }
        // Sending a drawing is always a tap. Return would be expected to do that, so it doesn't show the example instead.
        guard !offersCheck || result != nil, let first = actions.first else { return [] }
        if result != nil || !card.isTyped { return KeyAction.go(first.title, first.run) }
        if card.exercise == .order { return first.isEnabled ? KeyAction.go(first.title, space: false, first.run) : [] }
        // What is in the field may be half typed, so Return only goes back to it. There, Return checks.
        return KeyAction.go("Type your answer", space: false, type)
    }

    /// Moves a step of the ordering drill up or down by one. Without one picked, it picks the first.
    func moveStep(_ picked: String?, by places: Int) -> String? {
        guard let from = steps.firstIndex(where: { $0.id == picked }) else { return steps.first?.id }
        moveStep(steps[from].id, to: from + places)
        return picked
    }
}

/// What is open and how far along it is, beside the button that leaves it.
struct PlaceHeader<Leave: View>: View {
    let title: String
    let position: String
    let fraction: Double
    @ViewBuilder let leave: Leave
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                // The hidden copy keeps the title in the middle and clear of the button.
                HStack { leave.fixedSize(); Spacer(); place.fixedSize(); Spacer(); leave.fixedSize().hidden() }
                VStack(alignment: .leading, spacing: 8) { leave; place }.frame(maxWidth: .infinity, alignment: .leading)
            }
            ProgressView(value: fraction).tint(.ring).accessibilityHidden(true)
        }
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12)
    }

    private var place: some View {
        Text("\(Text(title).bold()) · \(position)").fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("session-position")
    }
}

private struct NoticeRow: View {
    let text: String
    let undo: RecallAction?
    var body: some View {
        Flow {
            Label(text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("fact-notice")
            if let undo { ActionButton(action: undo) }
        }
    }
}

private struct SessionEnd: View {
    let model: RecallSession
    @Environment(Navigation.self) private var navigation
    private static let shown = 6

    var body: some View {
        let (right, count, missed, extra) = (model.right, model.scored, model.firstMisses, model.extra)
        VStack(alignment: .leading, spacing: 18) {
            Text(model.title).eyebrow()
            Text(title(right, count, extra)).font(.display(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            if extra > 0 {
                Text("\(extra) right \(extra == 1 ? "answer isn’t" : "answers aren’t") in the score, because you had gone over \(extra == 1 ? "that card" : "those cards") today.").foregroundStyle(Color.quiet)
            }
            if !missed.isEmpty {
                Text("The \(missed.count == 1 ? "one" : "\(missed.count)") you missed will come back in your daily review.")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(missed.prefix(Self.shown)) { card in
                        Label { StudyText(card.summary) } icon: { Image(systemName: "arrow.counterclockwise").foregroundStyle(Color.sideChain) }.padding(.vertical, 10)
                        Color.line.frame(height: 1)
                    }
                    if missed.count > Self.shown { Text("And \(missed.count - Self.shown) more.").foregroundStyle(Color.quiet).padding(.top, 10) }
                }
            }
            Flow {
                if model.retryCount > 0 { Button("Retry \(model.retryCount) missed") { model.retryMissed() }.buttonStyle(.primary) }
                if model.retryCount > 0 { done.buttonStyle(.quiet) } else { done.buttonStyle(.primary) }
                if !missed.isEmpty, model.scope == .topic, let id = model.round.topicID {
                    Button("Ask your tutor") { model.close(); navigation.askTutor(about: id) }.buttonStyle(.quiet)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card().frame(maxWidth: 780).frame(maxWidth: .infinity)
        .ignoresTapsAtFirst(true)
        .keys((model.retryCount > 0 ? KeyAction.go("Retry \(model.retryCount) missed") { model.retryMissed() } : KeyAction.go("Done", leave)) + [.escape("Done", leave)])
    }

    private func leave() { model.close(); navigation.back() }
    private var done: some View { Button("Done", action: leave) }

    private func title(_ right: Int, _ count: Int, _ extra: Int) -> String {
        if count == 0, extra > 0 { return "Extra practice done" }
        if count == 0 { return "You’re done for today" }
        if right < count { return "\(right) of \(count) right" }
        return count == 1 ? "1 of 1 right. Nice work!" : "All \(count) right. Nice work!"
    }
}

extension RecallCard {
    /// Names the card once it has been answered.
    var summary: String {
        switch kind {
        case .fact(let card): card.prompt
        case .aminoAcid(let question): question.summary
        case .sideChain(let acid): "Draw \(acid.name.lowercased())"
        case .group(let group): "\(group.name.capitalizedFirst): \(ChemicalText.typeset(group.recognize))"
        case .groupDrawing(let group): "Draw \(group.name.lowercasedFirst)"
        case .molecule(let molecule): "Groups in \(molecule.name.lowercasedFirst)"
        case .equation(let equation, let form): "\(equation.name): \(form == .solve ? "a problem" : "the equation")"
        case .pathwayOrder(let pathway): "Steps of \(pathway.name.lowercasedFirst)"
        case .pathwayStep(let question): (question.form == .enzyme ? "Enzyme: " : "Controls: ") + (question.step.reaction ?? question.step.event)
        }
    }
}

private extension AminoAcidDeck.Question {
    /// What was asked, with the first accepted answer.
    var summary: String {
        let answer = item.acceptedAnswers.first ?? ""
        return switch prompt {
        case .structure: "Structure of \(answer.lowercased())"
        case .code(let code): "\(code): \(answer)"
        case .name(let name): "\(name): \(answer)"
        }
    }
}

struct ActionButton: View {
    let action: RecallAction

    var body: some View {
        Group {
            if action.isPrimary { button.buttonStyle(.primary) } else { button.buttonStyle(.quiet) }
        }
        .disabled(!action.isEnabled)
        .accessibilityLabel(action.label ?? action.title)
        .accessibilityHint(action.hint ?? "")
    }

    @ViewBuilder private var button: some View {
        if let icon = action.icon { Button(action.title, systemImage: icon, action: action.run) } else { Button(action.title, action: action.run) }
    }
}

struct ActionButtons: View {
    let actions: [RecallAction]
    var body: some View { Flow { ForEach(actions) { ActionButton(action: $0) } } }
}
