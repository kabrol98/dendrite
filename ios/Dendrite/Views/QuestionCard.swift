import DendriteCore
import SwiftUI

/// Says what just happened, and offers to undo it.
struct QuestionNotice: View {
    let notice: PracticeModel.Notice?
    let undo: () -> Void

    var body: some View {
        if let notice {
            Flow {
                Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("practice-notice")
                if notice.hidden != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }.buttonStyle(.quiet).accessibilityLabel("Undo hiding the question")
                }
            }
        }
    }
}

extension QuestionNotice {
    init(model: any QuestionAnswering) { self.init(notice: model.notice, undo: model.undoHide) }
}

/// A page with a question that scrolls to the feedback once there is some.
struct QuestionScroll<Content: View>: View {
    let use: QuestionUse
    @ViewBuilder var content: Content
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollViewReader { scroll in
            Page { content }
                // Feedback can open below the edge of the screen. Large text can make it taller than the screen, so then
                // its start matters, where it says right or wrong.
                .onChange(of: use) { old, new in
                    guard old.questionID == new.questionID else { return }
                    withAnimation { scroll.scrollTo(QuestionFeedback.id, anchor: type.isAccessibilitySize || width == .compact ? .top : .bottom) }
                }
        }
    }
}

enum QuestionFeedback { static let id = "feedback" }

extension QuestionAnswering {
    /// Picking can be changed until the answer is checked. Hints and "Looks wrong" have no keys.
    func questionKeys(_ content: SessionQuestion, _ use: QuestionUse, nextTitle: String, checked: @escaping @MainActor () -> Void = {}) -> [KeyAction] {
        if use.optionID != nil { return KeyAction.go(nextTitle) { self.next() } }
        return KeyAction.answers(content.options.map(\.id), pick) + (picked == nil ? [] : KeyAction.go("Check", space: false) { self.check(); checked() })
    }
}

/// One question with its options, its feedback, its buttons and their keys. `extra` adds a button.
struct QuestionCard<Extra: View>: View {
    let model: any QuestionAnswering
    let content: SessionQuestion
    let use: QuestionUse
    let eyebrow: String
    var nextTitle = "Next"
    var isGenerated = false
    /// The way out by key, where there is one.
    var stop: KeyAction?
    @ViewBuilder var extra: Extra
    @AccessibilityFocusState private var readsFeedback: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(eyebrow).eyebrow()
            StudyText(content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(content.options) { option in
                let isPicked = (use.optionID ?? model.picked) == option.id
                Button { model.pick(option.id) } label: {
                    Label { StudyText(option.text) } icon: { Image(systemName: icon(option)) }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.quiet(selected: isPicked))
                // Not disabled once answered, because that would fade the text being read.
                .allowsHitTesting(use.optionID == nil)
                .accessibilityLabel(label(option))
                .accessibilityAddTraits(isPicked ? .isSelected : [])
            }
            VStack(alignment: .leading, spacing: 14) {
                if use.optionID != nil {
                    Reply(feedback + " " + content.explanation).accessibilityFocused($readsFeedback)
                    SourceLinks(title: StudySession.label, links: content.sources.map { ($0.title, $0.url) })
                } else if use.wasHinted {
                    Reply(content.hint)
                }
                Flow {
                    if use.optionID != nil {
                        Button(nextTitle) { model.next() }.buttonStyle(.primary)
                    } else {
                        Button("Check") { model.check(); readsFeedback = true }.buttonStyle(.primary)
                            .disabled(model.picked == nil).accessibilityHint(model.picked == nil ? "Choose an answer first." : "Your first checked answer counts.")
                        if !use.wasHinted { Button("Hint", systemImage: "lightbulb") { model.showHint() }.buttonStyle(.quiet) }
                    }
                    extra
                    Button("Looks wrong", systemImage: "flag") { model.hide(content.id) }.buttonStyle(.quiet)
                        .accessibilityHint("Hides this question and leaves it out of your results. You can bring it back.")
                }
            }
            .id(QuestionFeedback.id)
            if isGenerated, use.optionID != nil { GeneratedNote() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .keys(model.questionKeys(content, use, nextTitle: nextTitle) { readsFeedback = true } + [stop].compactMap { $0 }, shown: use)
    }

    private func icon(_ option: SessionOption) -> String {
        guard let chosen = use.optionID else { return option.id == model.picked ? "largecircle.fill.circle" : "circle" }
        if option.id == content.keyID { return "checkmark.circle.fill" }
        return option.id == chosen ? "xmark.circle.fill" : "circle"
    }

    private func label(_ option: SessionOption) -> String {
        guard let chosen = use.optionID else { return option.text }
        return option.text + (option.id == chosen ? ", your answer" : "") + (option.id == content.keyID ? ", correct" : "")
    }

    private var feedback: String {
        guard use.optionID == content.keyID else { return "Not quite. This one comes back on a later day." }
        return use.wasHinted ? "Right, with a hint. This one comes back on a later day." : "Right."
    }
}
