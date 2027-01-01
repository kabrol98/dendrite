import DendriteCore
import SwiftUI

// MARK: Equations

/// What is known and what to find. It names no equation: finding the right one is part of the problem.
struct ProblemView: View {
    let problem: EquationDeck.Problem
    /// Above the keyboard there is room for the numbers and the question only.
    let isShort: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: isShort ? 8 : 14) {
            if !isShort {
                Text("No calculator. A close answer counts.").foregroundStyle(Color.quiet)
                StudyText(problem.setup).font(.title3)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(problem.givens) { given in
                    fact(given.text, isShort ? "" : given.variable.meaning)
                }
                ForEach(problem.constants) { constant in fact(constant.text, isShort ? "" : constant.meaning) }
            }
            .padding(isShort ? 10 : 15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.canvas, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line) }
            StudyText(problem.question).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("problem-question")
        }
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...(isShort ? .accessibility1 : .accessibility5))
    }

    private func fact(_ text: String, _ meaning: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { number(text).fixedSize(); Spacer(minLength: 0); about(meaning).fixedSize() }
            VStack(alignment: .leading, spacing: 2) { number(text); about(meaning) }
        }
        .accessibilityElement(children: .combine)
    }
    private func number(_ text: String) -> some View { StudyText(text).font(.title3.weight(.semibold)) }
    @ViewBuilder private func about(_ meaning: String) -> some View { if !meaning.isEmpty { Text(meaning).foregroundStyle(Color.quiet) } }
}

/// The answer worked out with the numbers of the problem.
struct WorkedSteps: View {
    let problem: EquationDeck.Problem
    let equation: EquationDeck.Equation
    /// What went wrong, when that can be told.
    let note: String?

    var body: some View {
        AnswerBox {
            StudyText("\(problem.unknown.symbol) = \(problem.answer.text)").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("worked-answer")
            if let note { Text(note) }
            Text(equation.name).font(.body.weight(.semibold))
            ForEach(Array(problem.steps.enumerated()), id: \.offset) { _, step in Labeled(title: step.kind.title, text: step.text) }
            if let tip = problem.tip { Labeled(title: "Shortcut", text: tip) }
            Labeled(title: "Common mistake", text: equation.mistake)
            SourceLinks(title: equation.sources.count == 1 ? "Source" : "Sources", links: equation.sources.map { ($0.title, $0.url) })
        }
    }
}

extension EquationDeck.Step.Kind {
    var title: String {
        switch self {
        case .equation: "Equation"
        case .rearrange: "Rearranged"
        case .convert: "Converted"
        case .substitute: "With the numbers"
        case .result: "Result"
        }
    }
}

struct EquationPrompt: View {
    let equation: EquationDeck.Equation
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What is this equation?").foregroundStyle(Color.quiet)
            StudyText(equation.name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("equation-name")
            StudyText(equation.use)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct EquationAnswer: View {
    let equation: EquationDeck.Equation
    var body: some View {
        AnswerBox {
            StudyText(equation.equation).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("equation-answer")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(equation.variables) { variable in
                    StudyText("\(variable.symbol): \(variable.meaning)" + (variable.unit.used.isEmpty ? "" : ", in \(variable.unit.used)"))
                }
                ForEach(equation.constants) { StudyText("\($0.text), \($0.meaning)") }
            }
            Labeled(title: "When it holds", text: equation.applies)
            Labeled(title: "Common mistake", text: equation.mistake)
            SourceLinks(title: equation.sources.count == 1 ? "Source" : "Sources", links: equation.sources.map { ($0.title, $0.url) })
        }
    }
}

// MARK: Pathways

/// Which pathway, and what comes before and after the steps she puts in order.
struct OrderPrompt: View {
    let pathway: PathwayDeck.Pathway
    let isAnswered: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isAnswered { Text("Put these steps in order. Drag a handle, or tap the arrows.").foregroundStyle(Color.quiet) }
            Text(pathway.name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pathway-name")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Where a dragged step belongs. Steps differ in height, so it is worked out from those.
enum StepOrder {
    static let spacing = 10.0

    static func middle(_ index: Int, _ heights: [Double]) -> Double { heights.prefix(index).reduce(0) { $0 + $1 + spacing } + heights[index] / 2 }

    /// The place for the step at `index` when its middle is at `center`. It changes places with a step once it has passed that
    /// one's middle, and after that the two don't swap back unless it returns.
    static func place(_ index: Int, center: Double, _ heights: [Double]) -> Int {
        var (index, heights) = (index, heights)
        while index + 1 < heights.count, center > middle(index + 1, heights) { heights.swapAt(index, index + 1); index += 1 }
        while index > 0, center < middle(index - 1, heights) { heights.swapAt(index, index - 1); index -= 1 }
        return index
    }
}

/// The steps to put in order. Each can be dragged by its handle or moved with its buttons.
struct OrderRows: View {
    let model: RecallSession
    let ordering: PathwayDeck.Ordering
    private struct Drag { let id: String; let start: Double; var center: Double }
    @State private var drag: Drag?
    @State private var heights: [String: Double] = [:]
    /// The step that the up and down keys move.
    @State private var picked: String?
    /// The arrow that is held down.
    @State private var arrow: KeyEquivalent?
    @FocusState private var hasKeys: Bool
    @Environment(\.keys) private var own
    private var keys: Keys { own ?? .shared }
    /// Also turns off when the system ends the drag.
    @GestureState private var isDragging = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let steps = model.steps
        VStack(alignment: .leading, spacing: 14) {
            if keys.isInUse { Text("On a keyboard, press a step’s number, then the up and down arrows to move it.").font(.subheadline).foregroundStyle(Color.quiet) }
            if let before = ordering.before { neighbor("Before these", before) }
            VStack(spacing: StepOrder.spacing) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let isLifted = drag?.id == step.id
                    row(step, index, steps.count, isLifted: isLifted)
                        .offset(y: isLifted ? (drag?.center ?? 0) - StepOrder.middle(index, sizes(steps)) : 0)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { heights[step.id] = $0 }
                        .zIndex(isLifted ? 1 : 0)
                        .transaction { if isLifted { $0.animation = nil } }
                }
            }
            .coordinateSpace(.named("steps"))
            if let after = ordering.after { neighbor("After these", after) }
        }
        .focusable().focusEffectDisabled().focused($hasKeys)
        // An arrow held down moves the step once. iPadOS moves the focus here only with the first arrow, and then leaves out the start
        // of that press, so what comes next counts instead.
        .onKeyPress(keys: [.upArrow, .downArrow], phases: .all) { press in
            let isNew = press.phase == .down || arrow != press.key
            arrow = press.phase == .up ? nil : press.key
            guard isNew else { return .handled }
            keys.note(press.key)
            let places = press.key == .upArrow ? -1 : 1
            withAnimation(motion) { picked = model.moveStep(picked, by: places) }
            if let now = model.steps.firstIndex(where: { $0.id == picked }) { AccessibilityNotification.Announcement("Now step \(now + 1) of \(steps.count)").post() }
            return .handled
        }
        .keys(zip("123456789", steps).map { number, step in
            KeyAction(title: "Pick step \(number), then ↑ or ↓", key: KeyEquivalent(number), canRepeat: true) { (picked, hasKeys) = (step.id, true) }
        })
        .task { hasKeys = true }
        .onChange(of: isDragging) { if !isDragging { withAnimation(motion) { drag = nil } } }
    }

    private var motion: Animation? { reducesMotion ? nil : .snappy(duration: 0.25) }
    private func sizes(_ steps: [PathwayDeck.Step]) -> [Double] { steps.map { heights[$0.id] ?? 0 } }

    private func neighbor(_ title: String, _ step: PathwayDeck.Step) -> some View {
        Text("\(Text(title).bold()): \(step.event)").font(.subheadline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ step: PathwayDeck.Step, _ index: Int, _ count: Int, isLifted: Bool) -> some View {
        let isLarge = textSize.isAccessibilitySize
        return HStack(spacing: 4) {
            handle(step, index)
            (isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Color.quiet).contentTransition(.identity).accessibilityHidden(true)
                    StudyText(step.event).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .accessibilityValue("Step \(index + 1) of \(count)")
                        .accessibilityActions {
                            if index > 0 { Button("Move up") { move(step, to: index - 1, count) } }
                            if index + 1 < count { Button("Move down") { move(step, to: index + 1, count) } }
                        }
                }
                HStack(spacing: 2) {
                    arrow("Move up", "chevron.up", step, to: index - 1, count)
                    arrow("Move down", "chevron.down", step, to: index + 1, count)
                }
            }
        }
        .padding(.vertical, 8).padding(.trailing, 6)
        .background(isLifted || picked == step.id ? Color.chosen : .white, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isLifted || picked == step.id ? Color.ring : Color.line, lineWidth: isLifted || picked == step.id ? 2 : 1) }
    }

    /// Only the handle starts a drag, so the page still scrolls from anywhere else.
    private func handle(_ step: PathwayDeck.Step, _ index: Int) -> some View {
        Image(systemName: "line.3.horizontal").foregroundStyle(Color.quiet).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44, maxHeight: .infinity).contentShape(.rect).hoverEffect()
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("steps"))
                .updating($isDragging) { _, isOn, _ in isOn = true }
                .onChanged { value in
                    let steps = model.steps, sizes = sizes(steps)
                    guard let now = steps.firstIndex(where: { $0.id == step.id }), !sizes.contains(0) else { return }
                    let start = drag?.id == step.id ? drag!.start : StepOrder.middle(now, sizes), center = start + value.translation.height
                    drag = Drag(id: step.id, start: start, center: center)
                    let place = StepOrder.place(now, center: center, sizes)
                    if place != now { withAnimation(motion) { model.moveStep(step.id, to: place) } }
                })
            .accessibilityHidden(true)
    }

    private func arrow(_ title: String, _ icon: String, _ step: PathwayDeck.Step, to index: Int, _ count: Int) -> some View {
        Button { move(step, to: index, count) } label: {
            Image(systemName: icon).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect().foregroundStyle(Color.evergreen.opacity((0..<count).contains(index) ? 1 : 0.25))
        .disabled(!(0..<count).contains(index)).dynamicTypeSize(...(.accessibility2))
        .accessibilityLabel("\(title): \(step.event)")
    }

    private func move(_ step: PathwayDeck.Step, to index: Int, _ count: Int) {
        withAnimation(motion) { model.moveStep(step.id, to: index) }
        AccessibilityNotification.Announcement("Now step \(index + 1) of \(count)").post()
    }
}

extension PathwayDeck.Ordering {
    /// Places, counting from 1, whose step can change places with the next.
    static func swaps(in steps: [PathwayDeck.Step]) -> [Int] { steps.indices.dropLast().filter { steps[$0].place == steps[$0 + 1].place }.map { $0 + 1 } }
    var swaps: [Int] { Self.swaps(in: solution) }
}

extension PathwayDeck.Step {
    /// How a typed order names it.
    var shortID: String { id.split(separator: ".").last.map(String.init) ?? id }
}

extension PathwayDeck.Question {
    /// "Which enzyme does this?"
    var asked: String {
        if form == .enzyme { return "Which enzyme does this?" }
        if step.activators.isEmpty { return "What slows this down?" }
        return step.inhibitors.isEmpty ? "What speeds this up?" : "What speeds this up, and what slows it down?"
    }
}

/// Steps in their right order.
struct StepList: View {
    let steps: [PathwayDeck.Step]
    /// Where she had each step that was out of place, counting from 1.
    var misplaced: [String: Int] = [:]

    var body: some View {
        AnswerBox {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Color.quiet)
                    VStack(alignment: .leading, spacing: 2) {
                        StudyText(step.event)
                        if let reaction = step.reaction { Reaction(text: reaction).font(.subheadline).foregroundStyle(Color.quiet) }
                        if let enzyme = step.enzyme { StudyText(enzyme.name.capitalizedFirst).font(.subheadline).foregroundStyle(Color.quiet) }
                        if let place = misplaced[step.id] {
                            Label("You had this at \(place)", systemImage: "arrow.up.arrow.down").font(.subheadline.weight(.semibold)).foregroundStyle(Color.sideChain)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(PathwayDeck.Ordering.swaps(in: steps), id: \.self) { Text("Steps \($0) and \($0 + 1) can come in either order.").font(.subheadline) }
        }
    }
}

/// A step without the answer: its enzyme, or what controls it.
struct StepPrompt: View {
    let question: PathwayDeck.Question
    let pathway: String

    var body: some View {
        let step = question.step
        VStack(alignment: .leading, spacing: 8) {
            Text("\(question.asked) (\(pathway))").foregroundStyle(Color.quiet)
            Group {
                if question.form == .control, let enzyme = step.enzyme { StudyText(enzyme.name.capitalizedFirst) }
                else if let reaction = step.reaction { Reaction(text: reaction) }
                else { StudyText(step.event) }
            }
            .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("step-prompt")
            if question.form == .control, step.enzyme != nil, let reaction = step.reaction { Reaction(text: reaction) }
            if step.reaction != nil || step.enzyme != nil { StudyText(step.event) }
            if question.form == .enzyme {
                if !step.uses.isEmpty { Labeled(title: "Uses", text: step.uses.joined(separator: ", ")) }
                if !step.makes.isEmpty { Labeled(title: "Also makes", text: step.makes.joined(separator: ", ")) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct StepAnswer: View {
    let question: PathwayDeck.Question

    var body: some View {
        let step = question.step
        AnswerBox {
            if question.form == .enzyme, let enzyme = step.enzyme {
                StudyText(enzyme.name.capitalizedFirst).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("enzyme-answer")
            }
            if !step.activators.isEmpty { Labeled(title: "Speeds it up", text: step.activators.joined(separator: ", ")) }
            if !step.inhibitors.isEmpty { Labeled(title: "Slows it down", text: step.inhibitors.joined(separator: ", ")) }
            Labeled(title: "Where", text: step.location)
            if let note = step.note { StudyText(note) }
            SourceLinks(title: step.sources.count == 1 ? "Source" : "Sources", links: step.sources.map { ($0.title, $0.url) })
        }
    }
}

// MARK: Parts

/// "glucose → pyruvate", with the arrow in words for VoiceOver.
private struct Reaction: View {
    let text: String
    var body: some View {
        StudyText(text).accessibilityLabel(text.replacing("→", with: "to").replacing("⇌", with: "to and from"))
    }
}

private struct Labeled: View {
    let title: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
            StudyText(text)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AnswerBox<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .fixedSize(horizontal: false, vertical: true)
            .padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}
