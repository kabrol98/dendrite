import SwiftUI

extension View {
    /// Keeps a typed answer's field, hint and buttons in view above the on-screen keyboard. The system only keeps the field.
    /// `anchor` replaces where it usually comes to rest. Two of these in one page need different IDs.
    func keptAboveKeyboard(isTyping: Bool, hint: String?, _ scroll: ScrollViewProxy?, id: String = "typed-answer", anchor: UnitPoint? = nil) -> some View {
        modifier(AboveKeyboard(isTyping: isTyping, hint: hint, scroll: scroll, id: id, anchor: anchor))
    }
}

private struct AboveKeyboard: ViewModifier {
    let isTyping: Bool
    let hint: String?
    let scroll: ScrollViewProxy?
    let id: String
    let anchor: UnitPoint?
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        content
            .id(id)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in show() }
            .onChange(of: hint) { _, hint in if hint != nil { show() } }
    }

    private func show() {
        guard isTyping else { return }
        // At the largest sizes not everything fits, so the field and the hint win over the buttons.
        // Otherwise the anchor is just short of the bottom, which leaves a little room under the buttons.
        withAnimation { scroll?.scrollTo(id, anchor: anchor ?? (textSize.isAccessibilitySize ? .top : UnitPoint(x: 0.5, y: 0.88))) }
    }
}
