import Charts
import DendriteCore
import SwiftUI

/// Color, symbol and dashes together tell a chart's lines apart, and color and stripes its bars, so none of them has to on its own.
/// The colors were checked for contrast on the paper background and for color blindness. Like the rest of the app, they don't change in dark mode.
private struct SeriesStyle {
    let color: Color
    let symbol: BasicChartSymbolShape
    let dash: [CGFloat]
    /// Later ones are drawn on top and smaller, so that equal points all show.
    let size: CGFloat
    /// How the stripes on its bars run.
    enum Stripes { case none, rising, level, upright }
    var stripes = Stripes.none
    @MainActor var fill: AnyShapeStyle {
        if stripes == .none { return AnyShapeStyle(color) }
        let side = 8.0, tile = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor(color).setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let path = UIBezierPath()
            switch stripes {
            case .none: break
            // Past the corners, so that the tiles join.
            case .rising: for x in [-side, 0, side] { path.move(to: CGPoint(x: x - 2, y: side + 2)); path.addLine(to: CGPoint(x: x + side + 2, y: -2)) }
            case .level: path.move(to: CGPoint(x: 0, y: side / 2)); path.addLine(to: CGPoint(x: side, y: side / 2))
            case .upright: path.move(to: CGPoint(x: side / 2, y: 0)); path.addLine(to: CGPoint(x: side / 2, y: side))
            }
            UIColor(Color.canvas).setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        return AnyShapeStyle(ImagePaint(image: Image(uiImage: tile)))
    }
    static let all = [
        SeriesStyle(color: Color(hex: 0x158A5E), symbol: .circle, dash: [], size: 120), SeriesStyle(color: Color(hex: 0xB5530F), symbol: .square, dash: [7, 4], size: 60, stripes: .rising),
        SeriesStyle(color: Color(hex: 0x4457C9), symbol: .triangle, dash: [2, 3], size: 44, stripes: .level), SeriesStyle(color: Color(hex: 0xC04A96), symbol: .diamond, dash: [9, 3, 2, 3], size: 36, stripes: .upright),
    ]
}

/// The name of a table or chart, above it.
private struct ExhibitTitle: View {
    let label, caption: String
    var body: some View {
        Text("\(Text(label + ".").bold()) \(Text(verbatim: caption.keepingFormulasTogether))").font(.subheadline).fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(label). \(caption)")
    }
}

struct PassageChart: View {
    let chart: Passage.Chart
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsNumbers = false
    @State private var width = 480.0

    private var styles: [(series: Passage.Chart.Series, style: SeriesStyle)] { Array(zip(chart.series, SeriesStyle.all)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExhibitTitle(label: chart.label, caption: chart.caption)
            VStack(alignment: .leading, spacing: 8) {
                if chart.series.count > 1 { legend }
                Text(verbatim: chart.y.title).fontWeight(.semibold).padding(.bottom, 4)
                plot.frame(height: type.isAccessibilitySize ? 420 : type >= .xxLarge ? 320 : 270).onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                Text(verbatim: chart.x.title).fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .font(.footnote).foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
            // Larger than this, the labels would leave no room for the chart. The numbers below it have no such limit.
            .dynamicTypeSize(...(sizeClass == .compact ? DynamicTypeSize.xxxLarge : .accessibility2))
            .accessibilityRepresentation {
                VStack {
                    Text(chart.spokenSummary)
                    ForEach(chart.series, id: \.name) { Text(chart.spoken($0)) }
                }
            }
            if type.isAccessibilitySize {
                Button(showsNumbers ? "Hide the numbers" : "Show the numbers") { showsNumbers.toggle() }.buttonStyle(.quiet).accessibilityHidden(true)
                if showsNumbers {
                    ForEach(chart.series, id: \.name) { series in
                        Text("\(Text(series.name).bold())\n\(chart.values(series))").fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.canvas, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line) }
        .accessibilityElement(children: .contain)
    }

    private var legend: some View {
        Flow(spacing: 14) {
            ForEach(styles, id: \.series.name) { series, style in
                HStack(spacing: 7) {
                    if chart.style == .bar {
                        RoundedRectangle(cornerRadius: 3).fill(style.fill).frame(width: 18, height: 16)
                    } else {
                        ZStack {
                            if chart.style == .line {
                                Path { $0.move(to: CGPoint(x: 0, y: 7)); $0.addLine(to: CGPoint(x: 34, y: 7)) }.stroke(style.color, style: StrokeStyle(lineWidth: 2, dash: style.dash))
                            }
                            style.symbol.fill(style.color).frame(width: 10, height: 10)
                        }
                        .frame(width: 34, height: 14)
                    }
                    Text(verbatim: series.name)
                }
            }
        }
    }

    @ViewBuilder private var plot: some View {
        let y = chart.yScale
        let base = Chart {
            ForEach(styles, id: \.series.name) { series, style in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    if chart.style == .bar { bar(point, series, style) } else { dot(point, series, style) }
                }
            }
        }
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: y.ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: value.as(Double.self) == 0 ? 1.5 : 1)).foregroundStyle(value.as(Double.self) == 0 ? Color.quiet : Color.line)
                AxisValueLabel { if let tick = value.as(Double.self) { label(y.label(tick)) } }
            }
        }
        if let x = chart.xScale {
            VStack(spacing: 0) {
                base
                    .chartYScale(domain: y.domain, type: y.isLog ? .log : .linear)
                    .chartXScale(domain: x.domain, range: .plotDimension(padding: 16), type: x.isLog ? .log : .linear)
                    .chartXAxis {
                        AxisMarks(values: x.ticks) { _ in AxisTick(length: 5, stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.quiet) }
                    }
                    // Charts sets these labels beside their ticks and drops the last one when it is wide.
                    .chartOverlay { chart in
                        GeometryReader { room in
                            if let plot = chart.plotFrame.map({ room[$0] }) {
                                ForEach(x.ticks, id: \.self) { tick in
                                    if let place = chart.position(forX: tick) {
                                        label(x.label(tick)).fixedSize().frame(width: 0, height: 0, alignment: .top).position(x: plot.minX + place, y: plot.maxY + 6)
                                    }
                                }
                            }
                        }
                    }
                label("0").hidden()
            }
        } else {
            base
                .chartYScale(domain: y.domain)
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel { if let name = value.as(String.self) { CategoryLabel(name: name, count: chart.series.first?.points.count ?? 1, width: width) } }
                    }
                }
        }
    }

    private func label(_ text: String) -> some View { Text(verbatim: text).font(.footnote).monospacedDigit().foregroundStyle(Color.ink) }

    @ChartContentBuilder private func dot(_ point: Passage.Chart.Point, _ series: Passage.Chart.Series, _ style: SeriesStyle) -> some ChartContent {
        let x = PlottableValue.value(chart.x.label, point.x ?? 0), y = PlottableValue.value(chart.y.label, point.y)
        if let error = point.error, error > 0 {
            RuleMark(x: x, yStart: .value(chart.y.label, point.y - error), yEnd: .value(chart.y.label, point.y + error)).foregroundStyle(style.color).lineStyle(StrokeStyle(lineWidth: 1.5))
            ForEach([-error, error], id: \.self) { PointMark(x: x, y: .value(chart.y.label, point.y + $0)).symbol { Cap(color: style.color) } }
        }
        if chart.style == .line {
            LineMark(x: x, y: y, series: .value("Line", series.name)).foregroundStyle(style.color).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round, dash: style.dash))
        }
        PointMark(x: x, y: y).foregroundStyle(style.color).symbol(style.symbol).symbolSize(style.size)
    }

    @ChartContentBuilder private func bar(_ point: Passage.Chart.Point, _ series: Passage.Chart.Series, _ style: SeriesStyle) -> some ChartContent {
        let x = PlottableValue.value(chart.x.label, point.category ?? ""), group = PlottableValue.value("Group", series.name)
        BarMark(x: x, y: .value(chart.y.label, point.y)).position(by: group).foregroundStyle(style.fill).cornerRadius(3)
        if let error = point.error, error > 0 {
            RuleMark(x: x, yStart: .value(chart.y.label, point.y - error), yEnd: .value(chart.y.label, point.y + error)).position(by: group).foregroundStyle(Color.ink)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            ForEach([-error, error], id: \.self) { PointMark(x: x, y: .value(chart.y.label, point.y + $0)).position(by: group).symbol { Cap(color: .ink) } }
        }
    }

    /// The end of an error bar.
    private struct Cap: View {
        let color: Color
        var body: some View { Rectangle().fill(color).frame(width: 9, height: 1.5) }
    }

    /// Wraps within its share of the chart, where Charts would cut it short.
    private struct CategoryLabel: View {
        let name: String
        let count: Int
        let width: Double
        var body: some View {
            Text(verbatim: name).font(count > 4 ? .caption : .footnote).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                .frame(width: max(40, (width - 50) / Double(count) - 6)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Columns as wide as their words need. Where they don't fit, each row becomes a short list.
struct PassageTable: View {
    let table: Passage.Table
    @Environment(\.dynamicTypeSize) private var type
    @State private var width = 0.0
    private static let padding = 10.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ExhibitTitle(label: table.label, caption: table.caption)
                // Measured here rather than on the columns, whose width follows from it.
                .frame(maxWidth: .infinity, alignment: .leading).onGeometryChange(for: Double.self) { $0.size.width.rounded(.down) } action: { width = $0 }
            VStack(alignment: .leading, spacing: 0) {
                if width > 0 { if let widths { grid(widths) } else { lists } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.canvas).clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
        }
        .accessibilityElement(children: .contain)
    }

    private var widths: [Double]? {
        guard type < .accessibility2 else { return nil }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type))
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits), bold = UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        func measure(_ text: String, _ isBold: Bool) -> Double { ceil((text as NSString).size(withAttributes: [.font: isBold ? bold : font]).width) + Self.padding * 2 + 1 }
        let columns = table.columns.indices.map { column in
            [(table.columns[column], true)] + table.rows.map { ($0[column], column == 0) }
        }.map { cells in cells.map { ($0.0.keepingFormulasTogether, $0.1) } }
        return TableColumns.widths(
            width, least: columns.map { $0.flatMap { text, isBold in text.split(separator: " ").map { measure(String($0), isBold) } }.max() ?? 0 },
            ideal: columns.map { $0.map(measure).max() ?? 0 })
    }

    private func grid(_ widths: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row(table.columns, widths) { _ in true }.background(Color(hex: 0xF2F0E8)).accessibilityHidden(true)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, cells in
                Color.line.frame(height: 1)
                row(cells, widths) { $0 == 0 }.accessibilityElement(children: .ignore).accessibilityLabel(spoken(cells))
            }
        }
    }

    private func row(_ cells: [String], _ widths: [Double], isBold: @escaping (Int) -> Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { column, text in
                StudyText(text).font(.subheadline.weight(isBold(column) ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Self.padding).padding(.vertical, 10).frame(width: widths[column], alignment: .topLeading)
            }
        }
    }

    private var lists: some View {
        ForEach(Array(table.rows.enumerated()), id: \.offset) { index, cells in
            if index > 0 { Color.line.frame(height: 1) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { column, text in
                    StudyText("\(table.columns[column]): \(text)").fontWeight(column == 0 ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).accessibilityElement(children: .ignore).accessibilityLabel(spoken(cells))
        }
    }

    private func spoken(_ cells: [String]) -> String { zip(table.columns, cells).map { "\($0): \($1)" }.joined(separator: ", ") }
}
