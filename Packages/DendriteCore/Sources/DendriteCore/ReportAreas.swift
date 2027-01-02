import Foundation

/// Where her score reports say to look: the foundational concepts that went worst. They decide only which topics without a label "Your
/// week" and the check-up ask about first. One concept covers many topics, so this never says what she doesn't know about a topic.
public struct ReportAreas: Hashable, Sendable {
    public struct Area: Hashable, Sendable {
        /// The foundational concept, from 1 to 10.
        public let number: Int
        /// The exam that put it here, and its result there.
        public let exam: LoggedExam, count: ExamReport.Count
        public var name: String { ReportPart.areaName(number) }
        /// For a sentence.
        var result: String { "\(count.right) of \(count.total) right on \(exam.name)" }
    }

    /// At most three, and only those below her average.
    static let most = 3
    /// Each area counts as having this many more questions, answered at her average. So a few questions say little.
    static let pull = 10.0
    /// A report counts in full for 21 days, half after 56 and no more after 112.
    static let (fullDays, halfDays, lastDays) = (21, 56, 112)

    /// The weakest first.
    public let weakest: [Area]

    public init() { weakest = [] }

    /// - Parameter before: leaves out what was imported on this day or later, so that nothing planned for a day changes on it.
    public init(_ reports: ExamReports, on today: LocalDay, before: LocalDay? = nil) {
        // The newest first.
        let reports = reports.reports.reversed().filter { report in before.map { report.imported < $0 } ?? true }
        var parts: [Int: [(weight: Double, exam: LoggedExam, count: ExamReport.Count)]] = [:]
        for number in ReportPart.areas {
            // Each older report with the area counts half as much as the one after it, also within the first weeks.
            var share = 1.0
            for report in reports {
                guard let count = report.counts[.area(number)], count.total > 0 else { continue }
                let weight = share * Self.weight(days: today.days(since: report.exam.day))
                if weight > 0 { parts[number, default: []].append((weight, report.exam, count)) }
                share /= 2
            }
        }
        func sums(_ parts: [(weight: Double, exam: LoggedExam, count: ExamReport.Count)]) -> (right: Double, total: Double) {
            parts.reduce((0, 0)) { ($0.0 + $1.weight * Double($1.count.right), $0.1 + $1.weight * Double($1.count.total)) }
        }
        let all = sums(parts.values.flatMap { $0 })
        guard all.total > 0 else { weakest = []; return }
        let average = all.right / all.total
        weakest = parts.compactMap { number, parts -> (share: Double, area: Area)? in
            let sum = sums(parts), share = (sum.right + Self.pull * average) / (sum.total + Self.pull)
            // Its words name the exam that says it most clearly.
            func missing(_ part: (weight: Double, exam: LoggedExam, count: ExamReport.Count)) -> Double { part.weight * (average * Double(part.count.total) - Double(part.count.right)) }
            guard share < average - 1e-9, let clearest = parts.enumerated().max(by: { (missing($0.element), -$0.offset) < (missing($1.element), -$1.offset) })?.element else { return nil }
            return (share, Area(number: number, exam: clearest.exam, count: clearest.count))
        }
        .sorted { ($0.share, $0.area.number) < ($1.share, $1.area.number) }.prefix(Self.most).map(\.area)
    }

    static func weight(days: Int) -> Double {
        switch days {
        case ...fullDays: 1
        case ...halfDays: 1 - 0.5 * Double(days - fullDays) / Double(halfDays - fullDays)
        case ..<lastDays: 0.5 * Double(lastDays - days) / Double(lastDays - halfDays)
        default: 0
        }
    }

    /// The foundational concept of a category, such as 10 for "10A".
    public static func number(_ categoryID: String) -> Int? { Int(categoryID.prefix { $0.isNumber }) }

    /// How early a category's topics come, from 0, or `nil` when no report points at it.
    func rank(_ categoryID: String) -> Int? { Self.number(categoryID).flatMap { number in weakest.firstIndex { $0.number == number } } }
    func area(of categoryID: String) -> Area? { rank(categoryID).map { weakest[$0] } }

    /// Topics without a label in these areas. The areas take turns, and so do the categories in each. Those closest to a label go first.
    func topics(_ standings: [TopicStrengths.Standing], where isWanted: (TopicStrengths.Standing) -> Bool) -> [(standing: TopicStrengths.Standing, area: Area)] {
        guard !weakest.isEmpty else { return [] }
        let found = standings.enumerated().filter { $0.element.strength == .notEnough && rank($0.element.topic.categoryID) != nil && isWanted($0.element) }
            .sorted { (-$0.element.answers.total, $0.offset) < (-$1.element.answers.total, $1.offset) }.map(\.element)
        var turns: [String: Int] = [:], places: [Int: Int] = [:]
        let inCategory = found.map { standing in
            defer { turns[standing.topic.categoryID, default: 0] += 1 }
            return (standing: standing, turn: turns[standing.topic.categoryID] ?? 0, rank: rank(standing.topic.categoryID)!)
        }
        let inArea = inCategory.enumerated().sorted { ($0.element.turn, $0.offset) < ($1.element.turn, $1.offset) }.map { _, topic in
            defer { places[topic.rank, default: 0] += 1 }
            return (standing: topic.standing, place: places[topic.rank] ?? 0, rank: topic.rank)
        }
        return inArea.sorted { ($0.place, $0.rank) < ($1.place, $1.rank) }.map { ($0.standing, weakest[$0.rank]) }
    }
}
