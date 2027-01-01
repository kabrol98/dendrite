import DendriteCore
import SwiftUI

/// The strip above a passage and its question. Its text stops growing early, to leave them room.
struct PassageBar<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 10)
            .overlay(alignment: .bottom) { Color.line.frame(height: 1) }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// A passage beside its question in landscape, and otherwise above it. Each scrolls on its own.
struct PassageSplit<Question: View>: View {
    enum Pane: String, CaseIterable { case both = "Both", passage = "Passage", question = "Question" }

    let passage: Passage
    /// Where the passage opens, from 0 at its top to 1 at its end.
    let scroll: Double
    let onScroll: (Double) -> Void
    @ViewBuilder let question: Question
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @State private var pane = Pane.both

    static func isSideBySide(_ room: CGSize, isCompact: Bool, _ type: DynamicTypeSize) -> Bool {
        !isCompact && !type.isAccessibilitySize && room.width >= 900 && room.width > room.height
    }

    var body: some View {
        // The room the screen offers, not the size of what is in it: that depends on the width set here, and would never settle.
        GeometryReader { room in panes(room.size) }
    }

    private func panes(_ room: CGSize) -> some View {
        let isWide = Self.isSideBySide(room, isCompact: width == .compact, type)
        return VStack(spacing: 0) {
            if !isWide {
                Picker("Show", selection: $pane) { ForEach(Pane.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 8)
            }
            // The same two panes either way, so turning the iPad keeps what is selected and where each is.
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                // One that is not shown keeps its place, with no height.
                let (showsPassage, showsQuestion) = (isWide || pane != .question, isWide || pane != .passage)
                PassagePane(passage: passage, scroll: scroll, onScroll: onScroll, isShown: showsPassage).frame(width: isWide ? (room.width * 0.52).rounded() : nil)
                    .frame(maxHeight: showsPassage ? .infinity : 0).clipped().opacity(showsPassage ? 1 : 0).accessibilityHidden(!showsPassage)
                if isWide || pane == .both { Color.line.frame(width: isWide ? 1 : nil, height: isWide ? nil : 2) }
                question.frame(maxWidth: .infinity, maxHeight: showsQuestion ? .infinity : 0).clipped().opacity(showsQuestion ? 1 : 0).accessibilityHidden(!showsQuestion)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: room.width, height: room.height)
    }
}

/// The passage's text, tables and charts.
struct PassagePane: View {
    let passage: Passage
    let scroll: Double
    let onScroll: (Double) -> Void
    var isShown = true
    @Environment(\.horizontalSizeClass) private var width
    @State private var place = Place()
    private static let contentID = "passage"

    /// Not observed, because every step of a scroll changes it.
    private final class Place {
        var fraction: Double?
        var content = 0.0, viewport = 0.0
        /// Scrolling back to the saved place is not the student's own scrolling.
        var settles = ContinuousClock.now
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                PassageContent(passage: passage)
                    .padding(.horizontal, width == .compact ? 18 : 32).padding(.vertical, 22)
                    .frame(maxWidth: 820).frame(maxWidth: .infinity)
                    .id(Self.contentID)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { moved($0, reader) }
            }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { if abs($0 - place.viewport) > 0.5 { place.viewport = $0; restore(reader) } }
            .keys(isShown ? [
                KeyAction(title: "Scroll the passage down", key: .downArrow, canRepeat: true) { step(1, reader) },
                KeyAction(title: "Scroll the passage up", key: .upArrow, canRepeat: true) { step(-1, reader) },
            ] : [])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper)
        .accessibilityElement(children: .contain).accessibilityLabel("Passage")
    }

    private func moved(_ frame: CGRect, _ reader: ScrollViewProxy) {
        // Turning the iPad or another text size changes the height, and then the same part should stay in view.
        guard abs(frame.height - place.content) <= 0.5 else { place.content = frame.height; restore(reader); return }
        let hidden = place.content - place.viewport
        // While the question has the screen, this has no height and its place must not change.
        guard hidden > 1, place.viewport > 1, .now >= place.settles else { return }
        let fraction = min(max(-frame.minY / hidden, 0), 1)
        place.fraction = fraction
        onScroll(fraction)
    }

    /// A few lines, so that what was read last stays in view.
    private func step(_ direction: Double, _ reader: ScrollViewProxy) {
        let hidden = place.content - place.viewport
        guard hidden > 1, place.viewport > 1 else { return }
        let fraction = min(max((place.fraction ?? scroll) + direction * min(120, place.viewport / 2) / hidden, 0), 1)
        place.fraction = fraction
        onScroll(fraction)
        reader.scrollTo(Self.contentID, anchor: UnitPoint(x: 0, y: fraction))
    }

    private func restore(_ reader: ScrollViewProxy) {
        let fraction = place.fraction ?? scroll
        place.fraction = fraction
        guard place.content > place.viewport, place.viewport > 1 else { return }
        place.settles = .now + .milliseconds(250)
        reader.scrollTo(Self.contentID, anchor: UnitPoint(x: 0, y: fraction))
    }
}

struct PassageContent: View {
    let passage: Passage

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Passage").eyebrow()
                Text(passage.title).font(.display(28)).accessibilityAddTraits(.isHeader)
                Label(Self.invented, systemImage: "info.circle").font(.footnote).foregroundStyle(Color.quiet)
            }
            ForEach(Array(passage.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text): StudyText(text).lineSpacing(4)
                case .table(let table): PassageTable(table: table)
                case .chart(let chart): PassageChart(chart: chart)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static let invented = "This study and its numbers are invented for practice."
}
