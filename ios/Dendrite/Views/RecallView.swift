import DendriteCore
import SwiftUI

struct RecallView: View {
    let study: StudyModel
    let structure: RecallModel
    let code: RecallModel
    let drawing: DrawingModel
    let facts: FactModel
    @Environment(Navigation.self) private var navigation
    /// The height of the page above the keyboard.
    @State private var room = CGFloat.infinity

    private var showsFacts: Bool { navigation.showsFacts && facts.hasCards }

    private var count: String {
        if showsFacts { return facts.summary }
        return switch navigation.exercise {
        case .structure: "\(structure.remaining) remaining"
        case .code: "\(code.remaining) remaining"
        case .drawing: drawing.status
        }
    }

    var body: some View {
        ScrollViewReader { scroll in page(scroll) }
    }

    private func page(_ scroll: ScrollViewProxy) -> some View {
        Page {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title; Spacer(); status }
                VStack(alignment: .leading, spacing: 6) { title; status }
            }
            VStack(alignment: .leading, spacing: 20) {
                Flow(spacing: 8) {
                    ForEach(AminoAcidDeck.Exercise.allCases, id: \.self) { exercise in
                        let isSelected = !showsFacts && navigation.exercise == exercise
                        Button(exercise.title) { navigation.practice(exercise) }
                            .buttonStyle(.quiet(selected: isSelected))
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                    if facts.hasCards {
                        Button("Fact cards") { navigation.practiceFacts() }.buttonStyle(.quiet(selected: showsFacts))
                            .accessibilityAddTraits(showsFacts ? .isSelected : [])
                    }
                }
                if facts.isUnreadable { Text(FactModel.unreadableNote).font(.subheadline) }
                if showsFacts {
                    FactExercise(model: facts, scroll: scroll)
                } else {
                    switch navigation.exercise {
                    case .structure: TypedExercise(model: structure, scroll: scroll, room: room).id("structure")
                    case .code: TypedExercise(model: code, scroll: scroll, room: room).id("code")
                    case .drawing: DrawingExercise(study: study, model: drawing)
                    }
                }
            }
            .card()
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
    }

    private var title: some View { Text("Active recall").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
    private var status: some View { Text("\(count) · Works offline").font(.subheadline).foregroundStyle(Color.quiet) }
}

extension AminoAcidDeck.Exercise {
    var title: String {
        switch self {
        case .structure: "Structure"
        case .code: "Code"
        case .drawing: "Draw"
        }
    }
}

private struct TypedExercise: View {
    @Bindable var model: RecallModel
    let scroll: ScrollViewProxy
    let room: CGFloat
    @FocusState private var isTyping: Bool
    @AccessibilityFocusState private var readsResult: Bool
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var textSize

    /// The keyboard leaves too little height for a question with its answer below. Tyrosine without its top is phenylalanine,
    /// so the whole question has to stay in view.
    private var isCramped: Bool { isTyping && room < 560 }
    private var isSideBySide: Bool { isCramped && width == .regular }
    /// Then only the structure and the field fit. Return checks the answer, and closing the keyboard brings back the rest.
    private var showsOnlyEssentials: Bool { isCramped && textSize.isAccessibilitySize }
    /// In a narrow window the hint needs the buttons' room, or the structure gets too small to read. Typing brings them back.
    private var showsButtons: Bool { !showsOnlyEssentials && (!isCramped || isSideBySide || model.hint == nil || model.question?.prompt != .structure) }
    private var showsCaption: Bool { !isCramped || (isSideBySide && !showsOnlyEssentials) }

    var body: some View {
        if let question = model.question, let aminoAcid = model.aminoAcid {
            VStack(spacing: 18) {
                if model.result == nil, let reason = model.reason {
                    Label(reason, systemImage: "calendar").font(.subheadline).foregroundStyle(Color.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("review-reason")
                }
                // One layout that changes keeps the keyboard up, where two views would close it.
                (isSideBySide ? AnyLayout(HStackLayout(alignment: showsOnlyEssentials ? .top : .center, spacing: 24)) : AnyLayout(VStackLayout(spacing: isCramped ? 8 : 18))) {
                    VStack(spacing: isCramped ? 8 : 18) { prompt(question, aminoAcid) }
                    if let result = model.result {
                        answer(result, question, aminoAcid)
                    } else {
                        entry(question)
                    }
                }
                // The structure takes what the field, the hint and the buttons leave.
                .frame(height: isCramped ? max(180, room - 16) : nil, alignment: showsOnlyEssentials ? .top : .center)
                .keptAboveKeyboard(isTyping: isCramped, hint: model.hint, scroll, id: "whole-question", anchor: .center)
            }
            // Next, and then the next card's "Show answer", take the place of what was tapped.
            .ignoresTapsAtFirst(model.question?.id).ignoresTapsAtFirst(model.result)
            // Next can be below the edge of the screen. While the keyboard closes, the page is still too short to tell.
            .onChange(of: model.result) { showNext() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in showNext() }
            .frame(maxWidth: .infinity)
        } else {
            finished.ignoresTapsAtFirst(true)
        }
    }

    private func showNext() {
        guard model.result != nil, room >= 560 else { return }
        // Large text can make the answer taller than the screen, so then its start matters.
        withAnimation { if textSize.isAccessibilitySize { scroll.scrollTo("result", anchor: .top) } else { scroll.scrollTo("next") } }
    }

    @ViewBuilder private func prompt(_ question: AminoAcidDeck.Question, _ aminoAcid: AminoAcidDeck.AminoAcid) -> some View {
        switch question.prompt {
        case .structure:
            if showsCaption { caption("Which amino acid is this?") }
            MoleculeView(structure: aminoAcid.structure, description: aminoAcid.sideChain)
        case .code(let code):
            if showsCaption { caption("Which amino acid has this code?") }
            // Georgia has serifs, so I and l cannot be confused.
            Text(code).font(.display(68, relativeTo: .largeTitle)).minimumScaleFactor(0.5).padding(.vertical, isCramped ? 0 : 8).speechSpellsOutCharacters()
        case .name(let name):
            if showsCaption { caption("What is its one-letter code?") }
            Text(aminoAcid.names.first == name ? aminoAcid.displayName : name).font(.display(34, relativeTo: .largeTitle)).multilineTextAlignment(.center).minimumScaleFactor(0.5).padding(.vertical, isCramped ? 0 : 18)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entry(_ question: AminoAcidDeck.Question) -> some View {
        VStack(spacing: isCramped && !isSideBySide ? 8 : 14) {
            TextField(question.asksForCode ? "One letter" : "Full name", text: $model.text)
                .font(.title3).multilineTextAlignment(.center)
                .textInputAutocapitalization(question.asksForCode ? .characters : .words)
                .autocorrectionDisabled().keyboardType(.asciiCapable).submitLabel(.done)
                .focused($isTyping)
                .onSubmit { model.check(); isTyping = model.result == nil }
                .padding(.horizontal, 14).frame(maxWidth: 380, minHeight: 52)
                .background(.white, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isTyping ? Color.ring : Color(hex: 0xC9D2C6), lineWidth: isTyping ? 2 : 1) }
                .accessibilityIdentifier("answer")
            if let hint = model.hint {
                Text(hint).font(.callout).foregroundStyle(Color.sideChain).multilineTextAlignment(.center)
                    // At the largest sizes the whole hint only fits beside or below the question if it is smaller.
                    .dynamicTypeSize(...(!isCramped ? .accessibility5 : isSideBySide ? .accessibility1 : .xxxLarge))
            }
            if showsButtons {
                ViewThatFits(in: .horizontal) { HStack(spacing: 10) { buttons }; VStack(spacing: 10) { buttons } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .keptAboveKeyboard(isTyping: isTyping && !isCramped, hint: model.hint, scroll)
        .onChange(of: model.result) { _, result in if result != nil { readsResult = true } }
    }

    @ViewBuilder private var buttons: some View {
        Button("Check answer") { model.check() }.buttonStyle(.primary).disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Show answer") { model.reveal() }.buttonStyle(.quiet)
    }

    private func answer(_ result: RecallModel.Result, _ question: AminoAcidDeck.Question, _ aminoAcid: AminoAcidDeck.AminoAcid) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(verdict(result), systemImage: result.isCorrect ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.body.weight(.semibold)).foregroundStyle(result.isCorrect ? Color.ring : Color.sideChain)
                .accessibilityFocused($readsResult)
            AnswerCard(aminoAcid: aminoAcid, showsStructure: question.prompt != .structure, note: result.contrast)
            Button("Next") { model.advance() }.buttonStyle(.primary).keyboardShortcut(.defaultAction).padding(.bottom, 12).id("next")
        }
        .id("result")
        .onAppear { readsResult = true }
    }

    private func verdict(_ result: RecallModel.Result) -> String {
        if result.isCorrect { return result.spelling.map { "Correct. It’s spelled \($0)." } ?? "Correct" }
        if result.wasRevealed { return "Shown, so it will come back" }
        return result.confusedWith.map { "Not quite. You named \($0.name.lowercased()) (\($0.code1)). It will come back." } ?? "Not quite. It will come back."
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 14) {
            let waiting = model.waitingForRetry.count
            Text(waiting == 0 ? "All caught up. Nice work!" : "\(waiting) to try again").font(.display(30)).accessibilityAddTraits(.isHeader)
            if let day = model.nextDueDay, waiting == 0 { Text("The next review is due \(day.friendly).").foregroundStyle(Color.quiet) }
            Flow {
                if waiting > 0 { Button("Retry missed cards") { model.retryMissed() }.buttonStyle(.primary) }
                Button("Practice all") { model.practiceAll() }.buttonStyle(.quiet)
            }
            Text("Extra practice counts misses, but doesn’t move your next review later.").font(.footnote).foregroundStyle(Color.quiet)
        }
        .padding(.vertical, 12)
    }
}

/// Sets the deck's plain-text formulas with subscripts and signs, such as "-CH2-COO-" as "–CH₂–COO⁻".
enum ChemicalText {
    static func typeset(_ text: String) -> String {
        var result = text
        for (pattern, replacement) in [
            (#"(COO|O)-(?![A-Za-z])"#, "$1⁻"), (#"(NH[23]?)\+"#, "$1⁺"), (#"(?<=[CNO]H)2|(?<=\))2"#, "₂"), (#"(?<=[CNO]H)3|(?<=\))3"#, "₃"),
            (#"(?<= )-(?=\d)"#, "−"), (#"(?<=[()₂₃ ])-(?=[A-Z(])|(?<=[A-Z])-(?=[CNOS]H|CO)"#, "–"),
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }
}

extension SelfGrade {
    var title: String {
        switch self {
        case .matched: "Got it"
        case .partial: "Partly"
        case .missed: "Missed it"
        }
    }
}

/// The revealed answer: name, codes, side chain and one distinguishing feature.
struct AnswerCard: View {
    let aminoAcid: AminoAcidDeck.AminoAcid
    let showsStructure: Bool
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(aminoAcid.displayName) · \(aminoAcid.code3) · \(aminoAcid.code1)").font(.display(25)).accessibilityAddTraits(.isHeader)
            if showsStructure { MoleculeView(structure: aminoAcid.structure, description: aminoAcid.sideChain).frame(maxWidth: .infinity) }
            Text("\(Text("Side chain").bold().foregroundStyle(Color(hex: 0x99451E)))  \(ChemicalText.typeset(aminoAcid.sideChain))")
            if let note { Text(ChemicalText.typeset(note)) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}

private struct DrawingExercise: View {
    let study: StudyModel
    let model: DrawingModel

    var body: some View {
        // Drawings can become due while another screen is open.
        content.onAppear { model.refresh() }
    }

    @ViewBuilder private var content: some View {
        if let aminoAcid = model.aminoAcid, let key = model.inkKey {
            VStack(alignment: .leading, spacing: 16) {
                if !model.isRevealed, let reason = model.reason {
                    Label(reason, systemImage: "calendar").font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("review-reason")
                }
                Text("Draw the side chain at physiological pH").foregroundStyle(Color.quiet)
                Text(aminoAcid.displayName).font(.display(32)).accessibilityAddTraits(.isHeader)
                let attempt = model.attempt
                InkPad(study: study, key: key, isCurrent: { model.attempt == attempt }, onInk: { model.padHasInk = $0 }).id(attempt)
                // Not the pad, where a stroke can start at once.
                if model.isRevealed {
                    AnswerCard(aminoAcid: aminoAcid, showsStructure: true, note: study.deck.contrast(for: aminoAcid.id)).ignoresTapsAtFirst(attempt)
                    Text("How close was your drawing?").font(.body.weight(.semibold))
                    Flow {
                        Button(SelfGrade.matched.title) { model.rate(.matched) }.buttonStyle(.primary)
                        Button(SelfGrade.partial.title) { model.rate(.partial) }.buttonStyle(.quiet)
                        Button(SelfGrade.missed.title) { model.rate(.missed) }.buttonStyle(.quiet)
                    }
                    .ignoresTapsAtFirst(attempt)
                    Text("This is your own rating. It decides when the drawing comes back, and is kept apart from scored answers.").font(.footnote).foregroundStyle(Color.quiet)
                } else {
                    Text("Draw it, compare it with the reference, then mark it yourself.").font(.subheadline)
                    Button("Show reference") { model.reveal() }.buttonStyle(.primary).ignoresTapsAtFirst(attempt)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                let waiting = model.waitingForRetry.count
                Text(waiting == 0 ? "All caught up. Nice work!" : "\(waiting) to try again").font(.display(30)).accessibilityAddTraits(.isHeader)
                if let day = model.nextDueDay, waiting == 0 { Text("The next drawing is due \(day.friendly).").foregroundStyle(Color.quiet) }
                Flow {
                    if waiting > 0 { Button("Retry missed drawings") { model.retryMissed() }.buttonStyle(.primary) }
                    Button("Practice all \(study.deck.aminoAcids.count)") { model.practiceAll() }.buttonStyle(.quiet)
                }
                Text("In extra practice, “Got it” doesn’t move a drawing’s next review later. “Partly” and “Missed it” bring it back tomorrow.").font(.footnote).foregroundStyle(Color.quiet)
            }
            .ignoresTapsAtFirst(true)
            .padding(.vertical, 12)
        }
    }
}

extension LocalDay {
    /// For example "January 2". Formatted without a time zone shift.
    var friendly: String {
        guard let date = try? Date(description + "T12:00:00Z", strategy: .iso8601) else { return description }
        var style = Date.FormatStyle.dateTime.month(.wide).day()
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
