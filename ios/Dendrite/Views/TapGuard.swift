import SwiftUI

extension View {
    /// Ignores taps for 0.6 seconds after this appears and after `value` changes. The second half of a double tap would
    /// otherwise land on whatever took the button's place, such as an option whose first answer can't be changed.
    func ignoresTapsAtFirst(_ value: some Equatable) -> some View { modifier(TapGuard(value: value)) }

    /// Keeps a sheet open for its first 0.6 seconds. The second half of a double tap lands outside it, which would close it again.
    func staysOpenAtFirst() -> some View { background { SheetGuard() } }
}

/// Behind the sheet's content, so it adds to what the content says about closing instead of replacing it.
private struct SheetGuard: View {
    @State private var isNew = true
    var body: some View {
        Color.clear.interactiveDismissDisabled(isNew)
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                isNew = false
            }
    }
}

private struct TapGuard<Value: Equatable>: ViewModifier {
    let value: Value
    /// What has been on screen long enough to take a tap.
    @State private var ready: Value?

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(ready == value)
            .onDisappear { ready = nil }
            .task(id: value) {
                ready = nil
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                ready = value
            }
    }
}
