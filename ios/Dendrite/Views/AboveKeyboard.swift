import SwiftUI

extension View {
    /// Keeps a typed answer's field, hint and buttons in view above the on-screen keyboard. The system only keeps the field.
    func keptAboveKeyboard(isTyping: Bool, hint: String?, _ scroll: ScrollViewProxy?) -> some View {
        modifier(AboveKeyboard(isTyping: isTyping, hint: hint, scroll: scroll))
    }
}

private struct AboveKeyboard: ViewModifier {
    let isTyping: Bool
    let hint: String?
    let scroll: ScrollViewProxy?
    @Environment(\.dynamicTypeSize) private var textSize
    private static let id = "typed-answer"

    func body(content: Content) -> some View {
        content
            .id(Self.id)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in show() }
            .onChange(of: hint) { _, hint in if hint != nil { show() } }
    }

    private func show() {
        guard isTyping else { return }
        // At the largest sizes not everything fits, so the field and the hint win over the buttons.
        // Otherwise the anchor is just short of the bottom, which leaves a little room under the buttons.
        withAnimation { scroll?.scrollTo(Self.id, anchor: textSize.isAccessibilitySize ? .top : UnitPoint(x: 0.5, y: 0.88)) }
    }
}
