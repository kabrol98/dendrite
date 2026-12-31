import SwiftUI

/// Garden's light appearance, from docs/design/garden/tokens.json.
extension Color {
    static let canvas = Color(hex: 0xFAF9F3), paper = Color(hex: 0xFFFEFA), ink = Color(hex: 0x193F36)
    static let quiet = Color(hex: 0x597067), evergreen = Color(hex: 0x174F40), sage = Color(hex: 0xDCEBDC)
    static let chosen = Color(hex: 0xE1ECE1), line = Color(hex: 0xE0E2D8), apricot = Color(hex: 0xF5E4CD)
    static let lilac = Color(hex: 0xE8E3F3), mint = Color(hex: 0xDFEDE5), ring = Color(hex: 0x357764)
    static let ringTrack = Color(hex: 0xE8EDE6), molecule = Color(hex: 0x213C36), sideChain = Color(hex: 0xAD5229)

    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Georgia that grows with Dynamic Type.
    static func display(_ size: CGFloat, relativeTo style: TextStyle = .title) -> Font { .custom("Georgia", size: size, relativeTo: style) }
}

struct Card: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    func body(content: Content) -> some View {
        content
            .padding(width == .compact ? 19 : 26)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.paper, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Color.line) }
    }
}

extension View {
    func card() -> some View { modifier(Card()) }
    func eyebrow() -> some View {
        font(.caption.weight(.semibold)).tracking(1.5).textCase(.uppercase).foregroundStyle(Color.quiet)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 12).frame(minHeight: 48)
            .background(Color.evergreen.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4), in: .capsule)
            .contentShape(.hoverEffect, .capsule).hoverEffect()
    }
}

struct QuietButton: ButtonStyle {
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium)).foregroundStyle(Color.ink.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, 15).padding(.vertical, 10).frame(minHeight: 46)
            .background(isSelected || configuration.isPressed ? Color.chosen : Color.paper.opacity(0.6), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isSelected ? Color.ring : Color.line) }
            .contentShape(.hoverEffect, .rect(cornerRadius: 14)).hoverEffect()
    }
}

extension ButtonStyle where Self == PrimaryButton { static var primary: PrimaryButton { .init() } }
extension ButtonStyle where Self == QuietButton {
    static var quiet: QuietButton { .init() }
    static func quiet(selected: Bool) -> QuietButton { .init(isSelected: selected) }
}

/// Two columns side by side, or stacked when space is short or text is large.
struct Columns<Leading: View, Trailing: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    var ratio = 1.44
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if width == .compact || type.isAccessibilitySize {
            VStack(spacing: 22) { leading; trailing }
        } else {
            ColumnLayout(ratio: ratio, spacing: 22) { leading; trailing }
        }
    }
}

struct ColumnLayout: Layout {
    let ratio: Double
    let spacing: Double

    private func widths(_ total: Double) -> [Double] {
        let left = (total - spacing) * ratio / (ratio + 1)
        return [left, total - spacing - left]
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 700
        let height = zip(subviews, widths(width)).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: .init(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// Wraps buttons onto more lines instead of squeezing them.
struct Flow: Layout {
    var spacing = 10.0

    private func rows(_ width: Double, _ subviews: Subviews) -> [(frame: CGRect, index: Int)] {
        var (x, y, rowHeight) = (0.0, 0.0, 0.0)
        return subviews.enumerated().map { index, view in
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, rowHeight) = (0, y + rowHeight + spacing, 0) }
            defer { x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
            return (CGRect(origin: CGPoint(x: x, y: y), size: size), index)
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = rows(proposal.width ?? .infinity, subviews).map(\.frame)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, index) in rows(bounds.width, subviews) {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

struct MilestoneRing: View {
    let milestone: StudyModel.Milestone
    @ScaledMetric(relativeTo: .title2) private var size = 104.0

    var body: some View {
        ZStack {
            Circle().stroke(Color.ringTrack, lineWidth: 9)
            Circle().trim(from: 0, to: milestone.fraction).stroke(Color.ring, style: .init(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(milestone.known)/\(milestone.total)").font(.display(25, relativeTo: .title2)).minimumScaleFactor(0.6).padding(12)
        }
        .frame(width: size, height: size)
        .accessibilityElement().accessibilityLabel("\(milestone.known) of \(milestone.total) recalled")
    }
}
