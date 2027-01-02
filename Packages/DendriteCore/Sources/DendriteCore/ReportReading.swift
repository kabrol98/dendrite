import Foundation

/// A word of a PDF and where it is, in points from the bottom left.
public struct ReportWord: Hashable, Sendable {
    /// The color of the bar that a share is printed on: green for right answers, anything else for the others.
    public enum Bar: Hashable, Sendable { case right, other }
    public let text: String
    public let x, y, width, height: Double
    /// `nil` when it isn't on a bar, or the color can't be told.
    public let bar: Bar?
    public init(_ text: String, x: Double, y: Double, width: Double, height: Double, bar: Bar? = nil) { (self.text, self.x, self.y, self.width, self.height, self.bar) = (text, x, y, width, height, bar) }
    /// A share, such as "57.5%".
    static func percent(_ text: String) -> Double? { text.wholeMatch(of: /\d{1,3}(?:\.\d{1,2})?%/) == nil ? nil : Double(text.dropLast()) }
    var middle: Double { y + height / 2 }
    var end: Double { x + width }
}

/// What could be read from a score report, for her to check before anything is saved. What isn't there stays empty. The only number
/// that is ever filled in is one section score, in `workedOut`.
///
/// The text of these PDFs is in a scrambled order and some of it is cut off at the edge, so everything is found by its place on the page.
public struct ReportReading: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public var right, total: Int?
        public init(right: Int? = nil, total: Int? = nil) { (self.right, self.total) = (right, total) }
        public var count: ExamResult.Count? {
            guard let right, let total else { return nil }
            let count = ExamResult.Count(right: right, total: total)
            return count.isValid ? count : nil
        }
    }
    /// Something other than a row that may be wrong.
    public enum Field: Hashable, Sendable { case day, total, score(ExamSection), row(ReportPart) }

    public var name: String?
    /// The day the exam was finished. Never the day the report was printed.
    public var day: LocalDay?
    public var total: Int?
    public var scores: [ExamSection: Int] = [:]
    /// A section score that isn't in the file, from the total and the other three.
    public var workedOut: ExamSection?
    public var rows: [ReportPart: Row] = [:]
    public var changes: ExamReport.Changes?
    public var flagged: ExamReport.Flagged?
    /// In the file more than once with different numbers, so it is left empty.
    public var conflicting: Set<ReportPart> = []
    /// What the passages of a section add up to.
    public var passageSums: [ExamSection: ExamResult.Count] = [:]
    /// Read, but something about it doesn't fit, besides what `check` finds. She should compare it with her report.
    public var uncertain: Set<Field> = []

    public init() {}

    /// `nil` if the words aren't those of a score report. Each page has its own.
    public init?(pages: [[ReportWord]]) {
        let lines = pages.map(Self.lines)
        self.init()
        readExam(pages, lines)
        readScores(pages)
        readSections(lines)
        readRows(lines)
        readChanges(lines)
        guard isReport(lines) else { return nil }
        workOut()
    }

    /// The title, and at least three numbers under names that only this exam has. A subject or a level of difficulty can be in any file.
    private func isReport(_ lines: [[Line]]) -> Bool {
        let own = rows.filter { part, row in
            switch part { case .section, .area, .skill: row.total != nil || conflicting.contains(part); case .subject, .psychSoc, .carsSubject, .difficulty, .passage: false }
        }
        return own.count + scores.count >= 3 && lines.joined().contains { $0.text.contains("Score Report") }
    }

    /// Whether the numbers add up.
    public var check: ReportCheck { ReportCheck(scores: scores, total: total, counts: rows.compactMapValues(\.count)) }

    // MARK: Lines

    struct Line {
        var words: [ReportWord]
        var text: String { words.map(\.text).joined(separator: " ") }
        var middle: Double { words[0].middle }
        /// The words up to the first wide gap, since two columns can share a line.
        var first: [ReportWord] {
            var end = 1
            while end < words.count, words[end].x - words[end - 1].end < 30 { end += 1 }
            return Array(words[..<end])
        }
    }

    /// Words at the same height, from the left. Top of the page first.
    static func lines(_ words: [ReportWord]) -> [Line] {
        var lines: [Line] = []
        for word in words.sorted(by: { ($1.middle, $0.x) < ($0.middle, $1.x) }) {
            if let last = lines.last, last.middle - word.middle < 3.5 { lines[lines.count - 1].words.append(word) } else { lines.append(Line(words: [word])) }
        }
        return lines.map { Line(words: $0.words.sorted { $0.x < $1.x }) }
    }

    // MARK: The exam

    private mutating func readExam(_ pages: [[ReportWord]], _ lines: [[Line]]) {
        guard let first = lines.first else { return }
        let printed = first.lazy.compactMap { $0.text.firstMatch(of: /(\d{1,2}\/\d{1,2}\/\d{2,4}), \d{1,2}:\d{2}/) }.first.flatMap { Self.day(String($0.1)) }
        if let index = first.firstIndex(where: { $0.text.contains("Completed") }) {
            let text = first[index].text
            if let match = text.firstMatch(of: /Completed.* on (\d{1,2}\/\d{1,2}\/(?:\d{4}|\d{2}))$/) {
                day = Self.day(String(match.1))
                // A date cut off after "20" of "2026" would be another year.
                if let day, let printed, let ago = text.firstMatch(of: /Completed (\d{1,5}) days? ago/).flatMap({ Int($0.1) }), abs(printed.days(since: day) - ago) > 1 { uncertain.insert(.day) }
            }
            if index > 0 { name = Self.name(first[index - 1].first.map(\.text).joined(separator: " ")) }
        }
        // The title is also in the line that is printed on top of each page.
        if name == nil { name = first.lazy.compactMap { Line(words: $0.first).text.firstMatch(of: /Score Report - (.+)$/) }.first.flatMap { Self.name(String($0.1)) } }
    }

    private static func name(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.contains("Score Report") ? nil : String(name.prefix(80))
    }

    /// "1/2/27" or "1/2/2027", month first.
    static func day(_ text: String) -> LocalDay? {
        let parts = text.split(separator: "/").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let year = parts[2] < 100 ? 2000 + parts[2] : parts[2]
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return (2000...2099).contains(year) ? LocalDay("\(year)-\(two(parts[0]))-\(two(parts[1]))") : nil
    }

    // MARK: Scores

    /// Each score stands above the name of its section. The numbers of the chart's scale stand left of them all.
    private mutating func readScores(_ pages: [[ReportWord]]) {
        guard let page = pages.first(where: { page in page.contains { $0.text == "Your" } && page.contains { $0.text == "Score" } && page.contains { $0.text == "Total" } }) else { return }
        func number(_ range: ClosedRange<Int>, above label: ReportWord, within width: Double) -> Int? {
            let found = page.filter { word in
                word.text.count == 3 && Int(word.text).map(range.contains) == true && word.y > label.y && (label.x - 15...label.x + width).contains(word.x)
            }
            // The score is set in larger type than anything around it.
            return found.max { $0.height < $1.height }.flatMap { Int($0.text) }
        }
        let names: [(ExamSection, String)] = [(.chemPhys, "Chemical"), (.cars, "Critical"), (.bioBiochem, "Biological"), (.psychSoc, "Psychological,")]
        for (section, word) in names {
            guard let label = page.first(where: { label in label.text == word && page.contains { $0.x > label.x && abs($0.middle - label.middle) < 3.5 && (section == .psychSoc || $0.text == "&") } }) else { continue }
            scores[section] = number(ExamResult.scoreRange, above: label, within: 60)
        }
        if let label = page.first(where: { $0.text == "Total" }) { total = number(ExamReport.totalRange, above: label, within: 60) }
    }

    /// Only when all else is there. Nothing but a possible score.
    private mutating func workOut() {
        let missing = ExamSection.allCases.filter { scores[$0] == nil }
        guard let total, missing.count == 1 else { return }
        let score = total - scores.values.reduce(0, +)
        if ExamResult.scoreRange.contains(score) { (scores[missing[0]], workedOut) = (score, missing[0]) } else { uncertain.formUnion([.total] + scores.keys.map(Field.score)) }
    }

    // MARK: Rows

    /// "Chem/Phys 20/59 Correct", then a row for each passage, over several pages.
    private mutating func readSections(_ lines: [[Line]]) {
        var open: ExamSection?, sums: [ExamSection: (right: Int, total: Int)] = [:]
        for line in lines.joined() {
            let text = line.text
            if let match = text.firstMatch(of: /^(Chem\/Phys|CARS|Bio\/Biochem|Psych\/Soc) (\d{1,3})\/(\d{1,3})(.*)$/) {
                let section: ExamSection = switch match.1 { case "Chem/Phys": .chemPhys; case "CARS": .cars; case "Bio/Biochem": .bioBiochem; default: .psychSoc }
                let row = Row(right: Int(match.2), total: Int(match.3))
                guard rows[.section(section)] == nil else { add(row, to: .section(section)); open = nil; continue }
                rows[.section(section)] = row
                // Without the word after it, the number itself may be cut off.
                if !match.4.hasPrefix(" C") { uncertain.insert(.row(.section(section))) }
                open = section
            } else if let open, let match = text.firstMatch(of: /^(?:Passage|Discrete Question) \d+ (\d{1,2})\/(\d{1,2})/), let right = Int(match.1), let total = Int(match.2) {
                sums[open, default: (0, 0)].right += right
                sums[open, default: (0, 0)].total += total
            }
        }
        for (section, sum) in sums where !conflicting.contains(.section(section)) {
            passageSums[section] = .init(right: sum.right, total: sum.total)
            if rows[.section(section)]?.right != sum.right || rows[.section(section)]?.total != sum.total { uncertain.insert(.row(.section(section))) }
        }
    }

    /// A row that is there again has to say the same. Otherwise nobody can tell which one is right, and both are left out.
    private mutating func add(_ row: Row, to part: ReportPart) {
        guard let known = rows[part], !conflicting.contains(part) else { if rows[part] == nil { rows[part] = row }; return }
        func differ(_ a: Int?, _ b: Int?) -> Bool { a != nil && b != nil && a != b }
        if differ(known.right, row.right) || differ(known.total, row.total) { conflicting.insert(part); rows[part] = Row() } else {
            // If only one of them has a number right, the other one may have had another.
            rows[part] = Row(right: known.right == row.right ? row.right : nil, total: known.total ?? row.total)
        }
    }

    /// A row with its number of questions in brackets, then the share that is right.
    private mutating func readRows(_ lines: [[Line]]) {
        // With a subject's arrow open, its topics are listed below it, further in. One can be called like a subject.
        let subjects = lines.joined().compactMap { line in Self.row(line.text).flatMap { $0.part.isSubject ? (part: $0.part, x: line.words[0].x) : nil } }
        let left = subjects.map(\.x).min() ?? 0, hasBoth = subjects.contains { $0.part == .psychSoc && $0.x < left + 2 }
        func isTopic(_ part: ReportPart, _ line: Line) -> Bool {
            part.isSubject && (line.words[0].x >= left + 2 || hasBoth && [.subject(.psychology), .subject(.sociology)].contains(part))
        }
        for line in lines.joined() {
            let text = line.text
            for match in text.matches(of: /(Pseudo-discrete|Discrete|passage information only|only|outside information) \((\d{1,3})\)/) {
                let part: ReportPart.Passage = switch match.1 { case "Pseudo-discrete": .pseudoDiscrete; case "Discrete": .discrete; case "outside information": .both; default: .passageOnly }
                // The number right is drawn as a picture, so there is no text to read.
                add(Row(total: Int(match.2)), to: .passage(part))
            }
            guard let (part, total) = Self.row(text), !isTopic(part, line) else { continue }
            let percents = line.words.compactMap { word in ReportWord.percent(word.text).map { (value: $0, word: word) } }, sum = percents.reduce(0) { $0 + $1.value }
            var right: Int?
            switch part {
            case .area, .skill:
                // Right, unanswered and wrong, always all three.
                if percents.count == 3 {
                    right = Self.right(percent: percents[0].value, of: total)
                    if abs(sum - 100) > 0.25 { uncertain.insert(.row(part)) }
                }
            default:
                let green = percents.filter { $0.word.bar == .right }
                // A bar without green has nothing right, if all of it is there. Without clear colors, a share could be right, left open or
                // wrong, so the number right stays empty.
                if green.count == 1 { right = Self.right(percent: green[0].value, of: total) } else if percents.allSatisfy({ $0.word.bar == .other }), abs(sum - 100) <= 0.25 { right = 0 }
            }
            add(Row(right: right, total: total), to: part)
        }
    }

    /// What a row is about, and its number of questions.
    private static func row(_ text: String) -> (part: ReportPart, total: Int)? {
        guard let match = text.firstMatch(of: /^(.+?) \((\d{1,3})\)(.*)$/), let part = part(String(match.1)), let total = Int(match.2), total > 0 else { return nil }
        return (part, total)
    }

    private static func part(_ label: String) -> ReportPart? {
        switch label {
        case "Biology": return .subject(.biology)
        case "Biochemistry": return .subject(.biochemistry)
        case "General Chemistry": return .subject(.generalChemistry)
        case "Organic Chemistry": return .subject(.organicChemistry)
        case "Physics": return .subject(.physics)
        case "Psychology": return .subject(.psychology)
        case "Sociology": return .subject(.sociology)
        case "Psychology and Sociology": return .psychSoc
        case "Critical Analysis and Reasoning Skills": return .carsSubject
        case "Lowest", "Low", "Medium", "High", "Highest": return ReportPart.Difficulty(rawValue: label.lowercased()).map(ReportPart.difficulty)
        default: break
        }
        if let match = label.wholeMatch(of: /Foundational Concept (\d{1,2})/), let number = Int(match.1), ReportPart.areas.contains(number) { return .area(number) }
        // Skills 1 to 3 are there twice, for science and for CARS, so the number alone isn't enough.
        guard let match = label.wholeMatch(of: /Skill (\d)\. (.+)/) else { return nil }
        let words = match.2
        let skill: ReportPart.Skill? = switch match.1 {
        case "1": words.contains("Scientific") ? .science1 : words.contains("Comprehension") ? .cars1 : nil
        case "2": words.contains("Scientific") ? .science2 : words.contains("Within") ? .cars2 : nil
        case "3": words.contains("Research") ? .science3 : words.contains("Beyond") ? .cars3 : nil
        case "4": words.contains("Statistical") ? .science4 : nil
        default: nil
        }
        return skill.map(ReportPart.skill)
    }

    /// The number right behind a share with one decimal. `nil` unless exactly one number gives that share.
    static func right(percent: Double, of total: Int) -> Int? {
        let likely = Int((percent * Double(total) / 100).rounded())
        let fitting = (likely - 1...likely + 1).filter { (0...total).contains($0) && abs(Double($0) / Double(total) * 100 - percent) <= 0.0501 }
        return fitting.count == 1 ? fitting[0] : nil
    }

    private mutating func readChanges(_ lines: [[Line]]) {
        for page in lines {
            let text = page.map(\.text).joined(separator: "\n")
            func number(_ pattern: Regex<(Substring, Substring)>) -> Int? { text.firstMatch(of: pattern).flatMap { Int($0.1) } }
            if changes == nil, let gained = number(/Wrong-to-Right \((\d{1,3})\)/), let lost = number(/Right-to-Wrong \((\d{1,3})\)/), let same = number(/Wrong-to-Wrong \((\d{1,3})\)/) {
                changes = .init(wrongToRight: gained, rightToWrong: lost, wrongToWrong: same)
            }
            if flagged == nil, text.contains("Flagged Questions"), let match = text.firstMatch(of: /Correct \((\d{1,3})\) Incomplete \((\d{1,3})\) Incorrect \((\d{1,3})\)/), let right = Int(match.1), let unanswered = Int(match.2), let wrong = Int(match.3) {
                flagged = .init(right: right, unanswered: unanswered, wrong: wrong)
            }
        }
    }
}

private extension ReportPart {
    /// Listed by subject.
    var isSubject: Bool { switch self { case .subject, .psychSoc, .carsSubject: true; default: false } }
}

/// Whether the numbers of a report agree with each other. Each group is compared only once all of it is there.
public struct ReportCheck: Hashable, Sendable {
    /// What doesn't add up.
    public enum Problem: Hashable, Sendable {
        case total(sections: Int, total: Int)
        /// What the total and the other three leave for a section isn't a score.
        case rest(ExamSection, Int)
        /// The first is the sum of the parts.
        case areas(ExamResult.Count, ExamResult.Count)
        case scienceSkills(ExamResult.Count, ExamResult.Count), carsSkills(ExamResult.Count, ExamResult.Count), cars(ExamResult.Count, ExamResult.Count)
        case difficulty(ExamResult.Count, ExamResult.Count), passages(ExamResult.Count, ExamResult.Count)
    }
    public private(set) var problems: [Problem] = []
    public private(set) var doubtful: Set<ReportReading.Field> = []

    /// Subjects aren't added up: a question can belong to two of them.
    public init(scores: [ExamSection: Int], total: Int?, counts: [ReportPart: ExamResult.Count]) {
        func sum(_ parts: [ReportPart]) -> ExamResult.Count? {
            let found = parts.compactMap { counts[$0] }
            return found.count == parts.count ? .init(right: found.reduce(0) { $0 + $1.right }, total: found.reduce(0) { $0 + $1.total }) : nil
        }
        func compare(_ parts: [ReportPart], _ whole: [ReportPart], _ problem: (ExamResult.Count, ExamResult.Count) -> Problem) {
            guard let parts = sum(parts), let sections = sum(whole), parts != sections else { return }
            problems.append(problem(parts, sections))
        }
        func note(_ parts: [ReportPart], _ whole: [ReportPart], _ problem: (ExamResult.Count, ExamResult.Count) -> Problem) {
            let before = problems.count
            compare(parts, whole, problem)
            if problems.count > before { doubtful.formUnion((parts + whole).map(ReportReading.Field.row)) }
        }
        if let total, scores.count == ExamSection.allCases.count {
            let sections = scores.values.reduce(0, +)
            if sections != total {
                problems.append(.total(sections: sections, total: total))
                doubtful.formUnion([.total] + scores.keys.map(ReportReading.Field.score))
            }
        }
        let missing = ExamSection.allCases.filter { scores[$0] == nil }
        if let total, missing.count == 1 {
            let rest = total - scores.values.reduce(0, +)
            if !ExamResult.scoreRange.contains(rest) {
                problems.append(.rest(missing[0], rest))
                doubtful.formUnion([.total] + scores.keys.map(ReportReading.Field.score))
            }
        }
        let science: [ReportPart] = [.section(.chemPhys), .section(.bioBiochem), .section(.psychSoc)], all = ExamSection.allCases.map(ReportPart.section)
        // Not for each section: a few questions of one belong to an area of another.
        note(ReportPart.areas.map(ReportPart.area), science, Problem.areas)
        note([.skill(.science1), .skill(.science2), .skill(.science3), .skill(.science4)], science, Problem.scienceSkills)
        note([.skill(.cars1), .skill(.cars2), .skill(.cars3)], [.section(.cars)], Problem.carsSkills)
        note([.carsSubject], [.section(.cars)], Problem.cars)
        note(ReportPart.Difficulty.allCases.map(ReportPart.difficulty), all, Problem.difficulty)
        note(ReportPart.Passage.allCases.map(ReportPart.passage), all, Problem.passages)
    }
}
