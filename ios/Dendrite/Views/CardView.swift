import DendriteCore
import SwiftUI

/// One question with its answer. A drawing sits on the left and the answer on the right, so nothing moves when the keyboard
/// opens. In portrait and with large text they stack.
struct CardView: View {
    let study: StudyModel
    @Bindable var model: RecallSession
    let card: RecallCard
    let scroll: ScrollViewProxy
    let room: CGSize
    let isCramped: Bool
    /// For the page, which makes room.
    @Binding var isTyping: Bool
    @FocusState private var isFocused: Bool
    @AccessibilityFocusState private var readsResult: Bool
    @State private var shownPart: String?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.keys) private var own
    private var keys: Keys { own ?? .shared }

    /// What the keys act on.
    private struct Moment: Hashable { let isAnswered, hasResult: Bool }

    private var isAnswered: Bool { model.result != nil || model.isRevealed }
    private var isDrawing: Bool { card.exercise == .draw }
    private var isWide: Bool { width == .regular && !textSize.isAccessibilitySize && room.width >= 900 }
    /// Words only. A problem has a side of its own, like a picture, so its numbers stay in view.
    private var isText: Bool { !card.isStructure && card.exercise != .solve }
    private var hasPicture: Bool { card.exercise == .name || card.exercise == .find }
    private var isSideBySide: Bool { !isText && !isDrawing && (isWide || (isCramped && width == .regular)) }
    /// Large text leaves room above the keyboard for the picture and the field only. Return checks the answer.
    private var showsOnlyEssentials: Bool { isCramped && textSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: isCramped ? 8 : 18) {
            if !isAnswered, !isCramped, let reason = model.reason {
                Label(reason, systemImage: "calendar").font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("review-reason")
            }
            if isDrawing { drawing } else { question }
            if !isCramped { ActionButtons(actions: model.markActions) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card().frame(maxWidth: isSideBySide || (isDrawing && isWide) ? .infinity : 780).frame(maxWidth: .infinity)
        .id("card")
        .keys(model.cardKeys { isFocused = true }, shown: Moment(isAnswered: isAnswered, hasResult: model.result != nil))
        // After Next by key, the hands are still on the keyboard.
        .task { if keys.hasJustActed, !isAnswered, card.isTyped, card.exercise != .order { isFocused = true } }
        .onChange(of: isFocused) { isTyping = isFocused }
        .onDisappear { isTyping = false }
        .onChange(of: model.hint) { _, hint in if let hint { AccessibilityNotification.Announcement(hint).post() } }
        .onChange(of: model.result) { _, result in
            guard let result else { return }
            isFocused = false
            if case .molecule(let answer) = result { shownPart = answer.firstShown }
            answered()
        }
        .alert(DrawingChecker.question, isPresented: $model.asksToSend) {
            Button("Send and check") { model.agreeToSend() }
            Button("Not now", role: .cancel) {}
        } message: { Text(DrawingChecker.disclosure) }
        .onChange(of: model.drawingCheck) { _, check in if let text = check?.spoken { AccessibilityNotification.Announcement(text).post() } }
        .onChange(of: model.isRevealed) { _, isRevealed in if isRevealed { answered() } }
        .onAppear { if case .molecule(let answer) = model.result { shownPart = answer.firstShown } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in if isAnswered { showAnswer() } }
    }

    private func answered() {
        readsResult = true
        showAnswer()
    }

    /// Brings the answer's start into view where it is below the question, and its end where all of it fits.
    private func showAnswer() {
        guard room.height >= 560, !isSideBySide, !(isDrawing && isWide) else { return }
        let isLong = isDrawing || [.solve, .equation, .order].contains(card.exercise)
        withAnimation { scroll.scrollTo("answer", anchor: textSize.isAccessibilitySize || isLong ? .top : .bottom) }
    }

    // MARK: Typed answers

    /// One layout that changes keeps the keyboard up, where two views would close it.
    private var question: some View {
        (isSideBySide ? AnyLayout(ColumnLayout(ratio: 0.9, spacing: 30)) : AnyLayout(VStackLayout(alignment: .leading, spacing: isCramped ? 8 : 18))) {
            VStack(alignment: .leading, spacing: isCramped ? 6 : 14) { prompt }
                .frame(maxHeight: hasPicture && isCramped ? pictureHeight : nil)
            Group {
                if let result = model.result { answer(result) } else if model.isRevealed { revealed } else { entry }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .keptAboveKeyboard(isTyping: isFocused, hint: model.hint, scroll, id: "question", anchor: isCramped ? .center : nil)
        .onChange(of: isCramped) { if isCramped { scroll.scrollTo("question", anchor: .center) } }
    }

    /// A drawing may shrink, but all of it stays in view: without its top, one molecule can look like another.
    private var pictureHeight: CGFloat { max(150, isSideBySide ? room.height - 60 : room.height - 190) }

    @ViewBuilder private var prompt: some View {
        switch card.kind {
        case .fact(let fact):
            // Only after the answer: "Zymogens" would give one away.
            if isAnswered { Text(model.plan.name(of: fact.topicID)).eyebrow() }
            StudyText(fact.prompt).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("fact-prompt")
        case .aminoAcid(let question):
            if let acid = study.deck.aminoAcid(question.aminoAcidID) { aminoAcid(question, acid) }
        case .group(let group):
            caption("Name the group shown in orange.")
            MoleculeView(structure: group.structure, label: group.structure.spoken, emphasizes: true).frame(maxWidth: .infinity)
        case .molecule(let molecule):
            let structure = model.result == nil ? molecule.structure : shownPart.map(molecule.structure(highlighting:)) ?? molecule.structure
            caption("Which functional groups are in this molecule? Name each kind once.")
            MoleculeView(structure: structure, label: structure.spoken, emphasizes: true).frame(maxWidth: .infinity)
        case .equation(let equation, .recall): EquationPrompt(equation: equation)
        case .equation(_, .solve): if let problem = model.problem { ProblemView(problem: problem, isShort: showsOnlyEssentials) }
        case .pathwayOrder(let pathway): OrderPrompt(pathway: pathway, isAnswered: isAnswered)
        case .pathwayStep(let question): StepPrompt(question: question, pathway: study.cards.pathways?.pathway(question.pathwayID)?.name ?? "")
        case .sideChain, .groupDrawing: EmptyView()
        }
    }

    @ViewBuilder private func aminoAcid(_ question: AminoAcidDeck.Question, _ acid: AminoAcidDeck.AminoAcid) -> some View {
        switch question.prompt {
        case .structure:
            caption("Which amino acid is this?")
            MoleculeView(structure: acid.structure, label: acid.spoken).frame(maxWidth: .infinity)
        case .code(let code):
            caption("Which amino acid has this code?")
            // Georgia has serifs, so I and l cannot be confused.
            Text(code).font(.display(68, relativeTo: .largeTitle)).minimumScaleFactor(0.5).frame(maxWidth: .infinity).padding(.vertical, isCramped ? 0 : 8).speechSpellsOutCharacters()
        case .name(let name):
            caption("What is its one-letter code?")
            Text(acid.names.first == name ? acid.displayName : name).font(.display(34, relativeTo: .largeTitle)).multilineTextAlignment(.center).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity).padding(.vertical, isCramped ? 0 : 18)
        }
    }

    @ViewBuilder private func caption(_ text: String) -> some View {
        if !showsOnlyEssentials { Text(text).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }
    }

    private var asksForCode: Bool { if case .aminoAcid(let question) = card.kind { question.asksForCode } else { false } }

    private var fieldPrompt: String {
        switch card.kind {
        case .aminoAcid: asksForCode ? "One letter" : "Full name"
        case .molecule: model.entries.isEmpty ? "Type a group" : "Another group"
        case .group: "Group name"
        case .equation: "Number"
        case .pathwayStep: "Enzyme name"
        default: "Your answer"
        }
    }

    @ViewBuilder private var entry: some View {
        VStack(alignment: .leading, spacing: isCramped ? 8 : 14) {
            if card.exercise == .order {
                if let ordering = model.ordering { OrderRows(model: model, ordering: ordering) }
            } else if card.isTyped {
                field
                if card.exercise == .find { chips }
                if let hint = model.hint {
                    Label(hint, systemImage: "info.circle").font(.callout).foregroundStyle(Color.sideChain).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("hint")
                        .dynamicTypeSize(...(isCramped ? .accessibility1 : .accessibility5))
                }
            } else {
                Text("Say or write your answer, then compare it.").font(.subheadline)
            }
            if !showsOnlyEssentials { ActionButtons(actions: model.actions) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var field: some View {
        HStack(spacing: 6) {
            // A list of groups is typed in one go. Only a field that can grow keeps the keyboard, and the next letter, after Return.
            TextField(fieldPrompt, text: $model.text, axis: card.exercise == .find ? .vertical : .horizontal)
                .onChange(of: model.text) { _, text in
                    guard card.exercise == .find, text.contains(where: \.isNewline) else { return }
                    let isPressed = keys.note(.return, mayBeOnScreen: true)
                    model.text = text.filter { !$0.isNewline }
                    // Held down, Return adds the group but doesn't go on to check.
                    guard isPressed || !model.text.allSatisfy(\.isWhitespace) else { return }
                    model.submitEntry()
                    isFocused = model.result == nil
                }
                .font(.title3).textInputAutocapitalization(asksForCode ? .characters : .never).autocorrectionDisabled().submitLabel(.done)
                .keyboardType(card.exercise == .solve ? .numbersAndPunctuation : .default)
                .focused($isFocused).leavesWithEscape()
                .onSubmit {
                    // Held down, Return would go on to the next card.
                    keys.note(.return, mayBeOnScreen: true)
                    model.check()
                    isFocused = model.result == nil
                }
                .padding(.leading, 14).frame(minHeight: 52).accessibilityIdentifier("answer")
            if let unit = model.problem?.answer.unit, !unit.isEmpty { StudyText(unit).font(.title3).foregroundStyle(Color.quiet).padding(.trailing, 14).accessibilityLabel("In \(unit)") }
            if card.exercise == .find {
                Button("Add group", systemImage: "plus") { model.submitEntry(); isFocused = model.result == nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                    .frame(width: 44, height: 44).background(Color.chosen, in: .rect(cornerRadius: 11)).hoverEffect().disabled(model.text.allSatisfy(\.isWhitespace))
                    .padding(.trailing, 4)
            }
        }
        .background(.white, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isFocused ? Color.ring : Color(hex: 0xC9D2C6), lineWidth: isFocused ? 2 : 1) }
        .frame(maxWidth: 520)
    }

    @ViewBuilder private var chips: some View {
        if model.entries.isEmpty {
            if !isCramped || isSideBySide { Text("Press return to add each one.").font(.subheadline).foregroundStyle(Color.quiet) }
        } else {
            Flow(spacing: 8) {
                ForEach(Array(model.entries.enumerated()), id: \.element) { index, name in chip(name, index) }
            }
        }
    }

    private func chip(_ name: String, _ index: Int) -> some View {
        let isUnclear = model.unclear.contains(index)
        return HStack(spacing: 0) {
            Button { model.editEntry(index); isFocused = true } label: {
                HStack(spacing: 6) {
                    if isUnclear { Image(systemName: "pencil") }
                    Text(name).multilineTextAlignment(.leading)
                }
                .padding(.leading, 13).padding(.trailing, 6).frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(isUnclear ? "\(name), needs another try" : name).accessibilityHint("Puts it back in the field to change it")
            Button { model.removeEntry(index) } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("Remove \(name)")
        }
        .buttonStyle(.plain)
        .background(isUnclear ? Color.apricot : Color.canvas, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isUnclear ? Color.sideChain : Color.line, lineWidth: isUnclear ? 2 : 1) }
    }

    // MARK: Results

    private func answer(_ result: RecallSession.Result) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(verdict(result), systemImage: result == .claimed ? "person.crop.circle.badge.checkmark" : result.isRight ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.body.weight(.semibold)).foregroundStyle(result.isRight ? Color.ring : Color.sideChain).fixedSize(horizontal: false, vertical: true)
                .accessibilityFocused($readsResult).accessibilityIdentifier("verdict")
            switch card.kind {
            case .fact(let fact): FactAnswer(card: fact)
            case .aminoAcid(let question):
                if let acid = study.deck.aminoAcid(question.aminoAcidID) { AnswerCard(aminoAcid: acid, showsStructure: question.prompt != .structure, note: model.note) }
            case .group(let group): GroupCard(group: group, showsStructure: false, note: model.note)
            case .molecule(let molecule): if case .molecule(let answer) = result { MoleculeResult(molecule: molecule, answer: answer, shown: $shownPart) }
            case .equation(let equation, _): if let problem = model.problem { WorkedSteps(problem: problem, equation: equation, note: model.note) }
            case .pathwayOrder: if let ordering = model.ordering { StepList(steps: ordering.solution, misplaced: model.misplaced) }
            case .pathwayStep(let question): StepAnswer(question: question)
            case .sideChain, .groupDrawing: EmptyView()
            }
            ActionButtons(actions: model.actions)
        }
        .id("answer")
    }

    private func verdict(_ result: RecallSession.Result) -> String {
        switch result {
        case .wrong where card.exercise == .order:
            "Not quite. \(model.misplaced.count) of \(model.steps.count) steps are out of place. It will come back."
        case .right(let spelling): spelling.map { "Correct. It’s spelled “\($0)”." } ?? "Correct"
        case .wrong(_, let named?): "Not quite. You named \(named). It will come back."
        case .wrong(let typed, nil): "Not quite. You typed “\(typed)”. It will come back."
        case .shown: "Shown, so it will come back."
        case .claimed: "Counted as right. This is your own rating, kept apart from typed answers."
        case .molecule(let answer): answer.verdict
        }
    }

    /// A card she rates herself.
    @ViewBuilder private var revealed: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                switch card.kind {
                case .fact(let fact): FactAnswer(card: fact)
                case .equation(let equation, _): EquationAnswer(equation: equation)
                case .pathwayStep(let question): StepAnswer(question: question)
                default: EmptyView()
                }
            }
            .accessibilityFocused($readsResult)
            rating
        }
        .id("answer")
    }

    @ViewBuilder private var rating: some View {
        Text("How close were you?").font(.body.weight(.semibold))
        ActionButtons(actions: model.actions)
        Text("This is your own rating. It decides when this comes back.").font(.footnote).foregroundStyle(Color.quiet)
    }

    // MARK: Drawings

    private var drawing: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch card.kind {
            case .sideChain(let acid):
                Text("Draw the side chain at physiological pH").foregroundStyle(Color.quiet)
                Text(acid.displayName).font(.display(32)).accessibilityAddTraits(.isHeader)
            case .groupDrawing(let group):
                Text("Draw any small molecule that has this group.").foregroundStyle(Color.quiet)
                Text(group.name.capitalizedFirst).font(.display(32)).accessibilityAddTraits(.isHeader)
            default: EmptyView()
            }
            let isBeside = model.isRevealed && isWide
            (isBeside ? AnyLayout(ColumnLayout(ratio: 1, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))) {
                pad
                if model.isRevealed { example.accessibilityFocused($readsResult).id("answer") }
            }
            if model.isRevealed {
                if model.drawingCheck != nil { check }
                rating
            } else {
                ActionButtons(actions: model.actions)
                if model.offersCheck {
                    Text("Check my drawing sends only this drawing and this card to ChatGPT.").font(.footnote).foregroundStyle(Color.quiet)
                }
            }
        }
    }

    @ViewBuilder private var pad: some View {
        if let key = model.inkKey {
            let attempt = model.attempt
            InkPad(study: study, key: key, height: isWide ? 300 : 260, isCurrent: { model.attempt == attempt }, onInk: { if model.padHasInk != $0 { model.padHasInk = $0 } }).id(attempt)
                // What was sent stays as it was, beside what was said about it.
                .disabled(isChecked)
        }
    }

    private var isChecked: Bool {
        switch model.drawingCheck {
        case .checking, .done: true
        case nil, .failed: false
        }
    }

    /// What ChatGPT made of the drawing. Words say what the colors do.
    @ViewBuilder private var check: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.drawingCheck {
            case nil: EmptyView()
            case .checking:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking your drawing. You can rate it without waiting.")
                    Button("Cancel") { model.stopChecking() }.frame(minWidth: 44, minHeight: 44).accessibilityLabel("Cancel the check")
                }
            case .failed(let line): Label(line, systemImage: "info.circle").foregroundStyle(Color.sideChain)
            case .done(let reply):
                switch reply.verdict {
                case .right: Label("ChatGPT thinks this looks right.", systemImage: "checkmark.circle").font(.body.weight(.semibold)).foregroundStyle(Color.ring)
                case .wrong:
                    Label("ChatGPT sees a difference.", systemImage: "exclamationmark.circle").font(.body.weight(.semibold)).foregroundStyle(Color.sideChain)
                    ForEach(reply.differences, id: \.self) { Text("• \(ChemicalText.typeset($0))") }
                case .unclear: Label("ChatGPT can’t tell from this drawing. Compare it with the example.", systemImage: "questionmark.circle").foregroundStyle(Color.sideChain)
                }
                if let suggestion = reply.suggestion {
                    Text("It suggests “\(suggestion.title)”. It can be wrong, so compare the two and choose.").font(.subheadline)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Combining would hide Cancel.
        .accessibilityElement(children: model.drawingCheck == .checking ? .contain : .combine).accessibilityIdentifier("drawing-check")
    }

    @ViewBuilder private var example: some View {
        switch card.kind {
        case .sideChain(let acid): AnswerCard(aminoAcid: acid, showsStructure: true, note: study.deck.contrast(for: acid.id))
        case .groupDrawing(let group): GroupCard(group: group, showsStructure: true)
        default: EmptyView()
        }
    }
}

private extension DrawingChecker.State {
    /// For VoiceOver, when an answer arrives.
    var spoken: String? {
        switch self {
        case .checking: nil
        case .failed(let line): line
        case .done(let reply):
            switch reply.verdict {
            case .right: "ChatGPT thinks this looks right."
            case .wrong: "ChatGPT sees a difference. " + reply.differences.joined(separator: " ")
            case .unclear: "ChatGPT can’t tell from this drawing."
            }
        }
    }
}

/// Each group in the molecule, and what was named wrong. Tapping one highlights it in the drawing.
private struct MoleculeResult: View {
    let molecule: FunctionalGroupDeck.Molecule
    let answer: MoleculeAnswer
    @Binding var shown: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(molecule.name.capitalizedFirst).font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Tap a group to see it in the drawing.").font(.subheadline).foregroundStyle(Color.quiet)
            ForEach(answer.parts) { part in row(part) }
            ForEach(answer.wrong) { note(Text("\(Text(verbatim: $0.text).bold()) \($0.note.map(ChemicalText.typeset) ?? "")")) }
            ForEach(answer.also) { Text($0.text).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ part: MoleculeAnswer.Part) -> some View {
        let isShown = shown == part.id
        return Button { shown = part.id } label: {
            HStack {
                Image(systemName: part.isFound ? "checkmark" : "plus").foregroundStyle(part.isFound ? Color.ring : Color.sideChain).accessibilityHidden(true)
                Text(part.name.capitalizedFirst + (part.count > 1 ? " × \(part.count)" : "")).multilineTextAlignment(.leading)
                Spacer()
                if !part.isFound, !answer.wasShown { Text("Missed").foregroundStyle(Color.sideChain) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.quiet(selected: isShown)).accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityLabel("\(part.name)\(part.count > 1 ? ", \(part.count) times" : "")\(answer.wasShown ? "" : part.isFound ? ", found" : ", missed")")
    }

    private func note(_ text: Text) -> some View {
        text.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color.apricot.opacity(0.6), in: .rect(cornerRadius: 16))
    }
}
