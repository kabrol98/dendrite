import SwiftUI

/// Something a key on a hardware keyboard does on the page that is open.
struct KeyAction {
    let title: String
    let key: KeyEquivalent
    var modifiers: EventModifiers = []
    /// Another key for something listed already, so it goes below the rest.
    var isExtra = false
    /// Doing it again changes nothing, so a quick second press counts.
    var canRepeat = false
    let run: @MainActor () -> Void

    var id: String { "\(modifiers.rawValue) \(key.character)" }

    /// Return and, unless it checks an answer, Space.
    static func go(_ title: String, space: Bool = true, _ run: @escaping @MainActor () -> Void) -> [KeyAction] {
        [KeyAction(title: title, key: .return, run: run)] + (space ? [KeyAction(title: title, key: .space, isExtra: true, run: run)] : [])
    }

    static func escape(_ title: String, _ run: @escaping @MainActor () -> Void) -> KeyAction { KeyAction(title: title, key: .escape, run: run) }

    /// 1 to 4 and A to D, from the top. Only a choice that can still be changed may repeat: where a key `grades` at once, holding
    /// it would answer the next question too.
    static func answers(_ ids: [String], grades: Bool = false, _ pick: @escaping @MainActor (String) -> Void) -> [KeyAction] {
        let numbers = zip("123456789", ids).map { number, id in KeyAction(title: "Answer \(number)", key: KeyEquivalent(number), canRepeat: !grades) { pick(id) } }
        let letters = zip("abcdefgh", ids).map { letter, id in
            KeyAction(title: "Answer \(letter.uppercased())", key: KeyEquivalent(letter), isExtra: true, canRepeat: !grades) { pick(id) }
        }
        return numbers + letters
    }
}

/// Decides whether a key that arrives counts. A held key repeats, and would otherwise check an answer and then leave it unread.
struct KeyGate {
    /// Repeats come after 0.4 seconds and then every 0.1, so a pause this long means that the key was pressed again.
    static let pause = 0.7
    /// The same as for taps: what has only just appeared has not been read.
    static let settling = 0.6
    private var last: [String: Double] = [:]
    /// When each was pressed, rather than repeated.
    private var began: [String: Double] = [:]

    /// Notes every arrival, also those that don't count, so that a key held down never counts twice.
    /// `shown` is when what the key acts on appeared, or `nil` where that doesn't matter.
    mutating func accepts(_ key: String, at now: Double, shown: Double?, canRepeat: Bool = false) -> Bool {
        let before = last[key]
        last[key] = now
        if let before, now - before < Self.pause {
            // Held since before this was shown, it would act on the next question too.
            guard canRepeat, shown.map({ $0 < began[key] ?? now }) != false else { return false }
        } else {
            began[key] = now
        }
        return shown.map { now - $0 >= Self.settling } ?? true
    }
}

/// The keys of the page in front. They are listed in the Study menu, which is also how they work and what iPadOS shows when
/// Command is held. Nothing reaches a page that a sheet, a question or an alert covers.
@MainActor @Observable
final class Keys {
    static let shared = Keys()

    struct Item: Equatable, Identifiable {
        let id, title: String
        let key: KeyEquivalent
        let modifiers: EventModifiers
        let isExtra: Bool

        init(_ action: KeyAction) { (id, title, key, modifiers, isExtra) = (action.id, action.title, action.key, action.modifiers, action.isExtra) }
    }

    /// What the menu lists now.
    private(set) var items: [Item] = []
    /// Pages show what only keys need, such as the highlighted result, once a key has been used.
    private(set) var isInUse = false

    @ObservationIgnored private var gate = KeyGate()
    @ObservationIgnored private var probes: [KeyProbe] = []
    @ObservationIgnored private var isRefreshing = false
    /// What was in front when last looked at, and since when.
    @ObservationIgnored private var front: (id: ObjectIdentifier, since: Double)?
    @ObservationIgnored private var acted = -Double.infinity
    @ObservationIgnored private let now: () -> Double

    init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    /// A key did something a moment ago, so the next page may put the cursor in its field.
    var hasJustActed: Bool { now() - acted < 1 }

    /// For keys that a field or a list takes itself. Held down, they don't go on to do something else.
    /// Returns whether it was pressed, and not just held. A field also gets Return from the on-screen keyboard.
    @discardableResult
    func note(_ key: KeyEquivalent, mayBeOnScreen: Bool = false) -> Bool {
        if !isInUse, !mayBeOnScreen { isInUse = true }
        return gate.accepts("0 \(key.character)", at: now(), shown: nil)
    }

    func press(_ id: String) {
        if !isInUse { isInUse = true }
        let now = now(), found = action(id)
        let isCommand = found?.action.modifiers.contains(.command) == true
        let accepted = gate.accepts(id, at: now, shown: isCommand ? nil : max(found?.probe.since ?? now, front?.since ?? now), canRepeat: found?.action.canRepeat == true)
        guard accepted, let found else { return }
        if !isCommand, let typing = found.probe.window?.typing {
            // Everything else belongs to the text.
            if found.action.key == .escape { typing.resignFirstResponder() }
            return
        }
        acted = now
        found.action.run()
    }

    /// What a page does with a key comes before what works everywhere.
    private func action(_ id: String) -> (probe: KeyProbe, action: KeyAction)? {
        let inFront = inFront()
        return (inFront.filter { !$0.isGeneral } + inFront.filter(\.isGeneral)).lazy.compactMap { probe in probe.actions.first { $0.id == id }.map { (probe, $0) } }.first
    }

    private func inFront() -> [KeyProbe] {
        let found = probes.compactMap { probe in probe.front.map { (probe, $0) } }
        if let top = found.first?.1, front?.id != ObjectIdentifier(top) { front = (ObjectIdentifier(top), now()) }
        return found.map(\.0)
    }

    fileprivate func appeared(_ probe: KeyProbe) {
        probe.since = now()
        if !probes.contains(where: { $0 === probe }) { probes.append(probe) }
        refresh()
    }

    fileprivate func left(_ probe: KeyProbe) {
        probes.removeAll { $0 === probe }
        refresh()
    }

    fileprivate func changed(_ probe: KeyProbe) { probe.since = now() }

    /// Once all pages are up to date. While an alert or a closing sheet covers them, the menu stays as it is.
    fileprivate func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            var inFront: [KeyProbe] = []
            for _ in 0..<10 {
                await Task.yield()
                inFront = self.inFront()
                if !inFront.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            isRefreshing = false
            guard !inFront.isEmpty else { return }
            inFront.forEach { $0.takeArrows() }
            var seen = Set<String>()
            let new = (inFront.filter { !$0.isGeneral } + inFront.filter(\.isGeneral)).flatMap(\.actions).filter { seen.insert($0.id).inserted }
                .map(Item.init)
            if new != items { items = new }
        }
    }
}

extension EnvironmentValues {
    /// Tests replace it.
    @Entry var keys: Keys? = nil
    /// Scrolls the page that search results are on.
    @Entry var resultScroll: ScrollViewProxy? = nil
}

/// Lists the keys of the page in front.
struct KeyMenu: Commands {
    var body: some Commands { CommandMenu("Study") { KeyMenuItems(keys: .shared) } }
}

private struct KeyMenuItems: View {
    let keys: Keys
    var body: some View {
        let search = Keys.Item(KeyAction(title: "Search topics", key: "f", modifiers: .command) {})
        let others = keys.items.filter { $0.id != search.id }, found = keys.items.first { $0.id == search.id }
        ForEach(others.filter { !$0.isExtra }, content: button)
        Divider()
        ForEach(others.filter(\.isExtra), content: button)
        // Stays in the menu where there is nothing to search. Otherwise iPadOS's own Find takes Command-F, and keeps it on the next pages.
        button(found ?? search).disabled(found == nil)
    }
    private func button(_ item: Keys.Item) -> some View {
        Button(item.title) { keys.press(item.id) }.keyboardShortcut(item.key, modifiers: item.modifiers)
    }
}

extension View {
    /// What keys do while this is on screen. They wait a moment after it appears and after `shown` changes.
    /// `isGeneral` is for what works everywhere, unless the page has another use for the key.
    func keys(_ actions: [KeyAction], shown: some Hashable = 0, isGeneral: Bool = false) -> some View {
        background { KeyReader(actions: actions, shown: shown, isGeneral: isGeneral).frame(width: 0, height: 0).accessibilityHidden(true) }
    }

    /// For a sheet's content. Newer versions of iPadOS close most sheets with Escape themselves.
    func closesWithEscape() -> some View { modifier(EscapeCloses()) }

    /// For a field: Escape puts the cursor away. The menu doesn't get that key while she types.
    func leavesWithEscape() -> some View { modifier(EscapeLeaves()) }

    /// For a search field: Return opens the highlighted result, and the up and down arrows move the highlight.
    /// Only a hardware keyboard sends these, so the on-screen Search key still just closes the keyboard.
    func searchKeys(_ text: String, _ highlighted: Binding<Int>, count: Int, open: @escaping (Int) -> Void) -> some View {
        modifier(SearchKeys(text: text, highlighted: highlighted, count: count, open: open))
    }

    /// For the list of results: the highlighted one is scrolled into view.
    func followsHighlight<ID: Hashable>(_ highlighted: Int, _ ids: [ID]) -> some View { modifier(FollowsHighlight(highlighted: highlighted, ids: ids)) }

    /// Marks the result that Return opens, once keys are in use.
    func highlighted(_ isHighlighted: Bool) -> some View { modifier(Highlight(isHighlighted: isHighlighted)) }
}

private struct EscapeCloses: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View { content.keys([.escape("Close") { dismiss() }], isGeneral: true) }
}

private struct EscapeLeaves: ViewModifier {
    @Environment(\.keys) private var own
    func body(content: Content) -> some View {
        content.onKeyPress(.escape, phases: .down) { _ in
            (own ?? .shared).note(.escape)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            return .handled
        }
    }
}

private struct SearchKeys: ViewModifier {
    let text: String
    @Binding var highlighted: Int
    let count: Int
    let open: (Int) -> Void
    @Environment(\.keys) private var own

    func body(content: Content) -> some View {
        content
            .onKeyPress(phases: .down) { press in
                let keys = own ?? .shared
                keys.note(press.key)
                guard count > 0, press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                switch press.key {
                case .return: open(min(highlighted, count - 1))
                case .downArrow: highlighted = min(highlighted + 1, count - 1)
                case .upArrow: highlighted = max(highlighted - 1, 0)
                default: return .ignored
                }
                return .handled
            }
            .leavesWithEscape()
            .onChange(of: text) { highlighted = 0 }
    }
}

private struct FollowsHighlight<ID: Hashable>: ViewModifier {
    let highlighted: Int
    let ids: [ID]
    @Environment(\.resultScroll) private var scroll
    func body(content: Content) -> some View {
        content.onChange(of: highlighted) { if ids.indices.contains(highlighted) { scroll?.scrollTo(ids[highlighted]) } }
    }
}

private struct Highlight: ViewModifier {
    let isHighlighted: Bool
    @Environment(\.keys) private var own
    func body(content: Content) -> some View {
        let isShown = isHighlighted && (own ?? .shared).isInUse
        content.overlay { if isShown { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.ring, lineWidth: 2).allowsHitTesting(false) } }
            .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

private struct KeyReader<Shown: Hashable>: UIViewRepresentable {
    let actions: [KeyAction]
    let shown: Shown
    let isGeneral: Bool
    @Environment(\.keys) private var own

    func makeUIView(context: Context) -> KeyProbe { KeyProbe(own ?? .shared) }

    func updateUIView(_ probe: KeyProbe, context: Context) {
        (probe.actions, probe.isGeneral) = (actions, isGeneral)
        if probe.shown != AnyHashable(shown) {
            probe.shown = shown
            probe.keys.changed(probe)
        }
        probe.keys.refresh()
    }
}

/// An empty view that knows where its page is, and so whether anything covers it.
final class KeyProbe: UIView {
    fileprivate let keys: Keys
    fileprivate(set) var actions: [KeyAction] = []
    fileprivate var isGeneral = false
    fileprivate var shown: AnyHashable?
    /// When what the keys act on appeared.
    fileprivate var since = 0.0

    fileprivate init(_ keys: Keys) {
        self.keys = keys
        super.init(frame: .zero)
        (isUserInteractionEnabled, isAccessibilityElement) = (false, false)
    }
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { keys.left(self) } else { keys.appeared(self) }
    }

    // iPadOS keeps the arrow keys from the menu, to move its focus. They come here when nothing else has the cursor.
    private static let arrows = [KeyEquivalent.upArrow: UIKeyCommand.inputUpArrow, .downArrow: UIKeyCommand.inputDownArrow]
    override var canBecomeFirstResponder: Bool { actions.contains { Self.arrows[$0.key] != nil } }
    override var keyCommands: [UIKeyCommand]? {
        actions.compactMap { action in
            guard let input = Self.arrows[action.key] else { return nil }
            let command = UIKeyCommand(title: action.title, action: #selector(pressed), input: input, propertyList: action.id)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }
    @objc private func pressed(_ command: UIKeyCommand) { if let id = command.propertyList as? String { keys.press(id) } }
    fileprivate func takeArrows() {
        if canBecomeFirstResponder, !isFirstResponder, let window, !window.hasFirstResponder { becomeFirstResponder() }
    }

    /// What is on top in the window, if this is part of it.
    fileprivate var front: UIViewController? {
        guard var top = window?.rootViewController else { return nil }
        while let next = top.presentedViewController { top = next }
        guard !top.isBeingDismissed else { return nil }
        var responder: UIResponder? = self
        while let current = responder {
            if current === top { return top }
            responder = current.next
        }
        return nil
    }
}

private extension UIView {
    var hasFirstResponder: Bool { isFirstResponder || subviews.contains(where: \.hasFirstResponder) }
    /// The field or text that has the cursor.
    var typing: UIView? {
        if isFirstResponder { return self is any UITextInput ? self : nil }
        return subviews.lazy.compactMap(\.typing).first
    }
}
