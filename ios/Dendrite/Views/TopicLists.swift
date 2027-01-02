import DendriteCore
import SwiftUI

extension Subject {
    var icon: String {
        switch self {
        case .biology: "leaf"
        case .chemistry: "hexagon"
        case .psychology: "person"
        }
    }
    var color: Color {
        switch self {
        case .biology: .mint
        case .chemistry: .apricot
        case .psychology: .lilac
        }
    }
}

/// Returns to the screen that opened this one.
struct BackButton: View {
    /// For VoiceOver, where it leads somewhere else than `Navigation` says.
    var label: String?
    var action: (() -> Void)?
    @Environment(Navigation.self) private var navigation
    static let size = 46.0

    private func goBack() { if let action { action() } else { navigation.back() } }

    var body: some View {
        Button(action: goBack) {
            Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.ink).frame(width: Self.size, height: Self.size)
                .background(Color.paper, in: .circle).overlay { Circle().strokeBorder(Color.line) }.contentShape(.circle)
        }
        .buttonStyle(.plain).hoverEffect().help("Back")
        .accessibilityLabel(label ?? (navigation.backTitle == "Back" ? "Back" : "Back to \(navigation.backTitle)"))
        .keys([KeyAction(title: "Back", key: "[", modifiers: .command, run: goBack)])
    }
}

/// The way back on the line of a page's title. The button stays level with the first line of a long title.
struct BackRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    /// Half the height of the title's letters.
    @ScaledMetric(relativeTo: .largeTitle) private var middle = 13.0

    var body: some View {
        // At the largest sizes a narrow window has no room beside it.
        if width == .compact, type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) { BackButton(); content }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                BackButton().alignmentGuide(.firstTextBaseline) { [middle] in $0[VerticalAlignment.center] + middle }
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The name of a page, with the way back beside it.
struct PageTitle: View {
    let title: String
    var detail: String?
    var body: some View {
        BackRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.display(40, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).foregroundStyle(Color.quiet) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct IconTile: View {
    let icon: String
    let color: Color
    var body: some View {
        Image(systemName: icon).font(.title3).frame(width: 48, height: 48).background(color, in: .rect(cornerRadius: 15)).accessibilityHidden(true)
    }
}

/// A row that opens something.
struct LinkRow: View {
    let title: String
    let detail: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 15) {
                IconTile(icon: icon, color: color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect()
    }
}

/// Rows with lines between them.
struct RowStack<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let items: Data
    @ViewBuilder let row: (Data.Element) -> Row
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Color.line.frame(height: 1) }
                row(item)
            }
        }
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
            TextField(prompt, text: $text).focused(focus).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                .accessibilityIdentifier("topic-search")
            if !text.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.quiet)
                    .frame(minWidth: 44, minHeight: 44).contentShape(.rect).hoverEffect()
            }
        }
        .padding(.leading, 15).padding(.trailing, text.isEmpty ? 15 : 2).frame(minHeight: 50)
        .background(.white, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xC9D2C6)) }
    }
}

/// What a search found.
struct TopicResults: View {
    let found: [TopicCatalog.Found]
    /// The one that Return opens.
    let highlighted: Int
    let detail: (String) -> String
    let open: (String) -> Void

    var body: some View {
        Group {
            if found.isEmpty {
                Text("No topic matches. Try another word for it, or a broader one.").padding(.vertical, 8)
            } else {
                RowStack(items: found) { result in
                    LinkRow(title: result.topic.name, detail: result.reason.map { "\($0) · \(detail(result.id))" } ?? detail(result.id), icon: result.topic.subject.icon, color: result.topic.subject.color) { open(result.id) }
                        .highlighted(found.indices.contains(highlighted) && found[highlighted].id == result.id)
                }
            }
        }
        .followsHighlight(highlighted, found.map(\.id))
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// The three subjects, each opening its topics.
struct SubjectButtons: View {
    let catalog: TopicCatalog
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All topics").font(.body.weight(.semibold)).foregroundStyle(Color.quiet).accessibilityAddTraits(.isHeader)
            Tiles(columns: 3) {
                ForEach(Subject.allCases) { subject in
                    LinkRow(title: subject.title, detail: TopicCatalog.items(catalog.topics(in: subject).count, "topic"), icon: subject.icon, color: subject.color) { navigation.open(subject) }
                        .padding(.horizontal, 16).padding(.vertical, 4).frame(maxHeight: .infinity)
                        .background(Color.paper, in: .rect(cornerRadius: 20)).overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.line) }
                }
            }
        }
    }
}

/// Equal columns. Fewer in portrait, and one in a narrow window or with large text.
struct Tiles<Content: View>: View {
    let columns: Int
    /// In portrait.
    var narrow = 1
    @ViewBuilder let content: Content
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @State private var room = 1000.0

    var body: some View {
        let count = width == .compact || type.isAccessibilitySize ? 1 : room < 800 ? narrow : columns
        Grids(columns: count, spacing: 14) { content }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
    }
}

/// Rows of equal height, where a lazy grid would leave them uneven.
private struct Grids: Layout {
    let columns: Int
    let spacing: Double

    private func heights(_ width: Double, _ subviews: Subviews) -> [Double] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)].map { $0.sizeThatFits(.init(width: width, height: nil)).height }.max() ?? 0
        }
    }
    private func width(_ total: Double) -> Double { max(0, (total - spacing * Double(columns - 1)) / Double(columns)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 700, heights = heights(width(total), subviews)
        return CGSize(width: total, height: heights.reduce(0, +) + spacing * Double(max(0, heights.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = width(bounds.width), heights = heights(width, subviews)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: bounds.minX + Double(column) * (width + spacing), y: y), proposal: .init(width: width, height: height))
            }
            y += height + spacing
        }
    }
}

/// One subject's topics, by exam category.
struct SubjectPage: View {
    let catalog: TopicCatalog
    let subject: Subject
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let isTutor = navigation.destination == .tutor
        Page {
            PageTitle(title: subject.title, detail: TopicCatalog.items(catalog.topics(in: subject).count, "topic"))
            ForEach(catalog.categories(in: subject)) { category in
                VStack(alignment: .leading, spacing: 6) {
                    Text(category.name).font(.display(23)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    RowStack(items: category.topics) { topic in
                        LinkRow(title: topic.name, detail: isTutor ? catalog.tutorDetail(topic.id) : catalog.detail(topic.id), icon: subject.icon, color: subject.color) {
                            if isTutor { navigation.openTutorTopic(topic.id) } else { navigation.openTopic(topic.id) }
                        }
                    }
                }
                .card()
            }
        }
    }
}
