import DendriteCore
import Foundation

/// Where a chart's axis starts and ends, and its labeled values.
public struct ChartScale: Equatable {
    public let domain: ClosedRange<Double>
    public let ticks: [Double]
    public let isLog: Bool

    /// With `labelsValues`, an axis with few values that lie well apart, such as tested doses, is labeled at those.
    /// It then ends at the last value instead of a round one.
    public init(_ values: [Double], isLog: Bool, startsAtZero: Bool = false, labelsValues: Bool = false) {
        self.isLog = isLog
        let low = values.min() ?? 0, high = values.max() ?? 1
        let distinct = Set(values).sorted()
        func isSpread(_ values: [Double], over length: Double) -> Bool { values.count <= 7 && zip(values, values.dropFirst()).allSatisfy { $1 - $0 >= length * 0.08 } }
        if isLog, labelsValues, isSpread(distinct.map(log10), over: log10(high / low)) { (domain, ticks) = (low...high, distinct); return }
        if isLog {
            let (first, last) = (floor(log10(low) + 1e-9), ceil(log10(high) - 1e-9))
            let isShort = log10(high / low) <= 2, steps = isShort ? [1.0, 2, 5] : [1]
            var all = stride(from: first, through: last, by: 1).flatMap { power in steps.map { Self.clean($0 * pow(10, power)) } }
            if let start = all.lastIndex(where: { $0 <= low * 1.000001 }) { all.removeFirst(start) }
            if let end = all.firstIndex(where: { $0 >= high * 0.999999 }) { all.removeLast(all.count - end - 1) }
            (domain, ticks) = (all.first!...all.last!, all)
            return
        }
        // Zero belongs on the axis unless the values are all far from it.
        let bottom = low > 0 && (startsAtZero || low <= high / 2) ? 0 : low, top = high < 0 && startsAtZero ? 0 : high
        if labelsValues, top > bottom {
            let all = bottom < low ? [bottom] + distinct : distinct
            if isSpread(all, over: top - bottom) { (domain, ticks) = (bottom...top, all); return }
        }
        let rough = max(top - bottom, 1e-9) / (labelsValues ? 6 : 5), power = pow(10, floor(log10(rough)))
        let step = [1, 2, 5, 10].map { $0 * power }.first { $0 >= rough * 0.999 } ?? power * 10
        let first = floor(bottom / step + 1e-9), last = max(ceil(top / step - 1e-9), first + 1)
        let all = stride(from: first, through: last, by: 1).map { Self.clean($0 * step) }
        if labelsValues, top > bottom { (domain, ticks) = (bottom...top, all.filter { $0 >= bottom && $0 <= top }) } else { (domain, ticks) = (all.first!...all.last!, all) }
    }

    /// Without the last digits that binary fractions add, as in 0.30000000000000004.
    private static func clean(_ value: Double) -> Double { Double(String(format: "%.10g", value)) ?? value }

    /// Large values as powers of ten, such as 10⁶ and 2×10⁶, and the same way along the whole axis.
    public func label(_ tick: Double) -> String {
        guard isLog, domain.upperBound >= 1e6, domain.lowerBound >= 1 else { return Self.text(tick, isGrouped: domain.upperBound >= 10_000) }
        let power = Int(floor(log10(tick) + 1e-9)), share = Self.clean(tick / pow(10, Double(power)))
        return (share == 1 ? "" : Self.text(share) + "×") + "10" + String(power).map { String("⁰¹²³⁴⁵⁶⁷⁸⁹".dropFirst($0.wholeNumberValue ?? 0).first!) }.joined()
    }

    /// Digits are grouped only from 10,000, so a year reads as one.
    public static func text(_ value: Double, isGrouped: Bool = false) -> String {
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US")).precision(.significantDigits(1...6)).grouping(isGrouped || abs(value) >= 10_000 ? .automatic : .never)
        return value.formatted(style).replacingOccurrences(of: "-", with: "−")
    }
}

extension Passage.Chart.Axis {
    /// "Time (h)", and "pH" without a unit.
    public var title: String { label + (unit.map { $0.isEmpty ? "" : " (\($0))" } ?? "") + (scale == .log ? ", log scale" : "") }
}

extension Passage.Chart {
    public var xScale: ChartScale? { style == .bar ? nil : ChartScale(series.flatMap { $0.points.compactMap(\.x) }, isLog: x.scale == .log, labelsValues: true) }
    /// Bars start at zero, and error bars stay inside.
    public var yScale: ChartScale {
        ChartScale(series.flatMap { $0.points.flatMap { [$0.y - ($0.error ?? 0), $0.y + ($0.error ?? 0)] } }, isLog: y.scale == .log, startsAtZero: style == .bar)
    }

    /// What VoiceOver says after the title.
    public var spokenSummary: String {
        let kind = switch style { case .line: "Line chart"; case .scatter: "Scatter plot"; case .bar: "Bar chart" }
        let errors = series.contains { $0.points.contains { ($0.error ?? 0) > 0 } } ? " With error bars." : ""
        return "\(kind) in \(label). Horizontal axis: \(x.title). Vertical axis: \(y.title).\(errors)"
    }

    /// Every value of a series, as "0: 12; 5: 20 ± 3".
    public func values(_ series: Series) -> String {
        series.points.map { point in
            "\(point.category ?? ChartScale.text(point.x ?? 0)): \(ChartScale.text(point.y))" + (point.error.map { $0 > 0 ? " ± \(ChartScale.text($0))" : "" } ?? "")
        }.joined(separator: "; ")
    }

    /// The same for VoiceOver, which reads "±" poorly.
    public func spoken(_ series: Series) -> String {
        "\(series.name). \(x.label): \(y.label). " + values(series).replacingOccurrences(of: "±", with: "plus or minus").replacingOccurrences(of: "−", with: "minus ")
    }
}

/// How wide a table's columns are.
public enum TableColumns {
    /// `least` fits each column's longest word and `ideal` its longest cell on one line. `nil` if the words don't fit.
    public static func widths(_ available: Double, least: [Double], ideal: [Double]) -> [Double]? {
        let (small, large) = (least.reduce(0, +), ideal.reduce(0, +))
        guard !least.isEmpty, small <= available else { return nil }
        if large <= available { return ideal.map { $0 + (available - large) / Double(ideal.count) } }
        let share = (available - small) / (large - small)
        return zip(least, ideal).map { $0 + ($1 - $0) * share }
    }
}
