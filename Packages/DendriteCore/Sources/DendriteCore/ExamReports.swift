import Foundation

/// One row of a course's score report. The raw value is saved, so never change one.
public enum ReportPart: Hashable, Sendable, RawRepresentable {
    public enum Skill: String, CaseIterable, Sendable { case science1 = "s1", science2 = "s2", science3 = "s3", science4 = "s4", cars1 = "c1", cars2 = "c2", cars3 = "c3" }
    public enum Difficulty: String, CaseIterable, Sendable { case lowest, low, medium, high, highest }
    /// What a question needs from its passage.
    public enum Passage: String, CaseIterable, Sendable { case discrete, pseudoDiscrete = "pseudo", passageOnly = "only", both }

    case section(ExamSection)
    case subject(ReportSubject)
    /// Psychology and sociology in one row, which can't be split.
    case psychSoc
    /// CARS as it is listed among the subjects.
    case carsSubject
    /// A foundational concept, from 1 to 10.
    case area(Int)
    case skill(Skill)
    case difficulty(Difficulty)
    case passage(Passage)

    public static let areas = 1...10
    /// As on a report.
    public static let all: [ReportPart] = ExamSection.allCases.map(Self.section) + subjects + areas.map(Self.area) + Skill.allCases.map(Self.skill)
        + Difficulty.allCases.map(Self.difficulty) + Passage.allCases.map(Self.passage)
    public static let subjects: [ReportPart] = ReportSubject.allCases.map(Self.subject) + [.psychSoc, .carsSubject]

    public init?(rawValue: String) {
        guard let part = Self.byRawValue[rawValue] else { return nil }
        self = part
    }
    public static func areaName(_ number: Int) -> String {
        switch number {
        case 1: "Proteins, genes and metabolism"
        case 2: "Cells, microbes and development"
        case 3: "Nerves, hormones and organ systems"
        case 4: "Physics of living systems"
        case 5: "Chemistry of living systems"
        case 6: "Senses, thinking and emotion"
        case 7: "Behavior and learning"
        case 8: "Self and others"
        case 9: "Society and culture"
        default: "Inequality"
        }
    }

    private static let byRawValue = Dictionary(uniqueKeysWithValues: all.map { ($0.rawValue, $0) })

    public var rawValue: String {
        switch self {
        case .section(let section): "section:\(section.rawValue)"
        case .subject(let subject): "subject:\(subject.rawValue)"
        case .psychSoc: "subject:psych_soc"
        case .carsSubject: "subject:cars"
        case .area(let number): "area:\(number)"
        case .skill(let skill): "skill:\(skill.rawValue)"
        case .difficulty(let difficulty): "difficulty:\(difficulty.rawValue)"
        case .passage(let passage): "passage:\(passage.rawValue)"
        }
    }
}

/// What a score report says beyond the scores in `ExamScores`, which keeps the section scores and the separate subjects. It holds no
/// questions. Anything can be missing.
public struct ExamReport: Hashable, Sendable, Identifiable {
    public typealias Count = ExamResult.Count
    public static let totalRange = 472...528

    /// How many answers she changed.
    public struct Changes: Hashable, Sendable, Codable {
        public var wrongToRight, rightToWrong, wrongToWrong: Int
        public init(wrongToRight: Int, rightToWrong: Int, wrongToWrong: Int) { (self.wrongToRight, self.rightToWrong, self.wrongToWrong) = (wrongToRight, rightToWrong, wrongToWrong) }
    }
    public struct Flagged: Hashable, Sendable, Codable {
        public var right, unanswered, wrong: Int
        public init(right: Int, unanswered: Int, wrong: Int) { (self.right, self.unanswered, self.wrong) = (right, unanswered, wrong) }
    }
    /// The exam as the file names it, to know the same report again after the exam was renamed or moved.
    public struct Printed: Hashable, Sendable {
        public var name: String?, day: LocalDay?
        public init(name: String?, day: LocalDay?) { (self.name, self.day) = (name, day) }
    }

    /// A copy of the exam's name and day, as in `ExamResult`.
    public var exam: LoggedExam
    public var printed: Printed
    /// The day it was first imported.
    public var imported: LocalDay
    /// As on the report, also when a section score is missing.
    public var total: Int?
    /// The section whose score isn't in the file but follows from the others, and that score.
    public var workedOut: ExamSection?
    public var counts: [ReportPart: Count]
    public var changes: Changes?
    public var flagged: Flagged?
    public var id: String { exam.id }

    public init(exam: LoggedExam, printed: Printed, imported: LocalDay, total: Int? = nil, workedOut: ExamSection? = nil, counts: [ReportPart: Count] = [:], changes: Changes? = nil, flagged: Flagged? = nil) {
        (self.exam, self.printed, self.imported, self.total, self.workedOut) = (exam, printed, imported, total, workedOut)
        (self.counts, self.changes, self.flagged) = (counts, changes, flagged)
    }

    public var isValid: Bool {
        let numbers = [changes?.wrongToRight, changes?.rightToWrong, changes?.wrongToWrong, flagged?.right, flagged?.unanswered, flagged?.wrong].compactMap { $0 }
        return !(total == nil && counts.isEmpty && changes == nil && flagged == nil) && total.map(Self.totalRange.contains) ?? true
            && counts.values.allSatisfy(\.isValid) && numbers.allSatisfy((0...ExamResult.maximumQuestions).contains)
    }
}

/// Imported score reports, one for each exam at most. They are one setting beside `ExamScores`, so a version without them keeps
/// everything else. They are neither shared nor sent.
public struct ExamReports: Hashable, Sendable {
    public static let key = "exam.reports"
    /// Raise it when an older app could misread what is saved, as with a new `ReportPart`.
    static let version = 1
    public typealias ReadError = ExamScores.ReadError

    /// By day.
    public private(set) var reports: [ExamReport] = []

    public init() {}

    public func report(of examID: String) -> ExamReport? { reports.first { $0.id == examID } }

    /// The same report imported before, whatever its exam is called now.
    public func same(as printed: ExamReport.Printed) -> ExamReport? {
        guard let name = printed.name, let day = printed.day else { return nil }
        return reports.last { $0.printed.day == day && $0.printed.name.map(ExamName.init) == ExamName(name) }
    }

    public mutating func save(_ report: ExamReport) {
        if let index = reports.firstIndex(where: { $0.id == report.id }) { reports[index] = report } else { reports.append(report) }
        sort()
    }
    public mutating func delete(_ examID: String) { reports.removeAll { $0.id == examID } }
    /// Follows a renamed or moved exam.
    public mutating func update(_ exam: LoggedExam) {
        guard let index = reports.firstIndex(where: { $0.id == exam.id }) else { return }
        reports[index].exam = exam
        sort()
    }
    private mutating func sort() {
        reports = reports.enumerated().sorted { ($0.element.exam.day, $0.offset) < ($1.element.exam.day, $1.offset) }.map(\.element)
    }

    // MARK: Areas

    /// With fewer questions, a difference between two exams says too little to show.
    public static let minimumToCompare = 10

    public struct Move: Hashable, Sendable {
        public let exam: LoggedExam
        public let before: ExamReport.Count
    }

    /// An area's count on the report before this one that has it. Only if both have enough questions.
    public func move(_ area: Int, on examID: String) -> Move? {
        guard let index = reports.firstIndex(where: { $0.id == examID }), let now = reports[index].counts[.area(area)], now.total >= Self.minimumToCompare,
              let last = reports[..<index].last(where: { $0.counts[.area(area)] != nil && $0.exam.day < reports[index].exam.day }), let before = last.counts[.area(area)], before.total >= Self.minimumToCompare else { return nil }
        return Move(exam: last.exam, before: before)
    }

    // MARK: Saving

    private struct File: Codable {
        struct Report: Codable {
            let exam, name, day, imported: String
            let printedName, printedDay: String?
            let total: Int?
            let workedOut: String?
            let counts: [String: Count]
            let changes: ExamReport.Changes?
            let flagged: ExamReport.Flagged?
        }
        struct Count: Codable { let right, total: Int }
        let version: Int
        let reports: [Report]
    }

    /// All of it, or it throws, as in `ExamScores`.
    public init(_ data: Data) throws(ReadError) {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let version = try? decoder.decode(Header.self, from: data).version else { throw .damaged }
        guard version <= Self.version else { throw .newerVersion }
        guard version == Self.version, let file = try? decoder.decode(File.self, from: data) else { throw .damaged }
        for saved in file.reports {
            guard let day = LocalDay(saved.day), let imported = LocalDay(saved.imported), self.report(of: saved.exam) == nil else { throw .damaged }
            var printed = ExamReport.Printed(name: saved.printedName, day: nil)
            if let text = saved.printedDay {
                guard let day = LocalDay(text) else { throw .damaged }
                printed.day = day
            }
            var report = ExamReport(exam: LoggedExam(id: saved.exam, name: saved.name, day: day), printed: printed, imported: imported, total: saved.total, changes: saved.changes, flagged: saved.flagged)
            if let text = saved.workedOut {
                guard let section = ExamSection(rawValue: text) else { throw .damaged }
                report.workedOut = section
            }
            for (key, count) in saved.counts {
                guard let part = ReportPart(rawValue: key) else { throw .damaged }
                report.counts[part] = .init(right: count.right, total: count.total)
            }
            guard report.isValid else { throw .damaged }
            reports.append(report)
        }
        sort()
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(File(version: Self.version, reports: reports.map { report in
            File.Report(
                exam: report.id, name: report.exam.name, day: report.exam.day.description, imported: report.imported.description,
                printedName: report.printed.name, printedDay: report.printed.day?.description, total: report.total, workedOut: report.workedOut?.rawValue,
                counts: Dictionary(uniqueKeysWithValues: report.counts.map { ($0.rawValue, File.Count(right: $1.right, total: $1.total)) }),
                changes: report.changes, flagged: report.flagged)
        }))
    }
}

/// An exam's name for comparing: "Full Length 1" and "FL1" are the same.
public struct ExamName: Hashable, Sendable {
    private let text: String
    public init(_ name: String) {
        let plain = name.lowercased().replacing("full length", with: "fl").replacing("full-length", with: "fl")
        text = String(plain.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
    /// Names of nothing but signs are never the same.
    public static func == (a: ExamName, b: ExamName) -> Bool { a.text == b.text && !a.text.isEmpty }
}
