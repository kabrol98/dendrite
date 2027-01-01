import Foundation

/// The subjects a course's report breaks an exam into. Raw values are saved, so never change one.
public enum ReportSubject: String, CaseIterable, Hashable, Sendable {
    case biology, biochemistry, generalChemistry = "general_chemistry", organicChemistry = "organic_chemistry", physics, psychology, sociology
}

/// What the student entered for one practice exam. Anything can be missing. It holds no questions, because they are copyrighted.
public struct ExamResult: Hashable, Sendable, Identifiable {
    public static let scoreRange = 118...132
    public static let maximumQuestions = 999

    public struct Count: Hashable, Sendable {
        public let right, total: Int
        public init(right: Int, total: Int) { (self.right, self.total) = (right, total) }
        public var isValid: Bool { (1...ExamResult.maximumQuestions).contains(total) && (0...total).contains(right) }
    }

    /// A copy of the exam's name and day, so the scores still make sense after the exam leaves the calendar.
    public var exam: LoggedExam
    public var sections: [ExamSection: Int]
    public var subjects: [ReportSubject: Count]
    public var id: String { exam.id }

    public init(exam: LoggedExam, sections: [ExamSection: Int] = [:], subjects: [ReportSubject: Count] = [:]) {
        (self.exam, self.sections, self.subjects) = (exam, sections, subjects)
    }

    /// Only when all four sections are there.
    public var total: Int? { sections.count == ExamSection.allCases.count ? sections.values.reduce(0, +) : nil }

    public var isValid: Bool {
        !(sections.isEmpty && subjects.isEmpty) && sections.values.allSatisfy(Self.scoreRange.contains) && subjects.values.allSatisfy(\.isValid)
    }
}

/// Practice exam scores, entered by hand and only shown. Nothing else in the app is worked out from them, and they are neither shared
/// nor sent. They are one setting, so that a version without them keeps everything else in a backup that has them.
public struct ExamScores: Hashable, Sendable {
    public static let key = "exam.scores"
    /// Raise it when an older app could misread what is saved.
    static let version = 1

    public enum ReadError: Error { case newerVersion, damaged }

    /// By day. Exams on the same day keep the order they were entered in.
    public private(set) var results: [ExamResult] = []

    public init() {}

    public func result(of examID: String) -> ExamResult? { results.first { $0.id == examID } }

    // MARK: Changes

    public mutating func save(_ result: ExamResult) {
        if let index = results.firstIndex(where: { $0.id == result.id }) { results[index] = result } else { results.append(result) }
        sort()
    }
    public mutating func delete(_ examID: String) { results.removeAll { $0.id == examID } }
    /// Follows a renamed or moved exam.
    public mutating func update(_ exam: LoggedExam) {
        guard let index = results.firstIndex(where: { $0.id == exam.id }) else { return }
        results[index].exam = exam
        sort()
    }
    private mutating func sort() {
        results = results.enumerated().sorted { ($0.element.exam.day, $0.offset) < ($1.element.exam.day, $1.offset) }.map(\.element)
    }

    // MARK: What they show

    public struct Point: Hashable, Sendable {
        public let exam: LoggedExam
        public let score: Int
    }

    /// One section's scores, earliest first, leaving out exams without one.
    public func points(_ section: ExamSection) -> [Point] { results.compactMap { result in result.sections[section].map { Point(exam: result.exam, score: $0) } } }

    public struct Lowest: Hashable, Sendable {
        public let exam: LoggedExam
        public let score: Int
        /// More than one if they are equal.
        public let sections: [ExamSection]
        /// Out of this many sections with a score.
        public let scored: Int
        public var isAll: Bool { sections.count == scored }
    }

    /// On the latest exam that has two sections to compare.
    public var lowest: Lowest? {
        guard let latest = results.last(where: { $0.sections.count > 1 }), let score = latest.sections.values.min() else { return nil }
        return Lowest(exam: latest.exam, score: score, sections: ExamSection.allCases.filter { latest.sections[$0] == score }, scored: latest.sections.count)
    }

    // MARK: Saving

    private struct File: Codable {
        struct Result: Codable {
            let exam, name, day: String
            let sections: [String: Int]
            let subjects: [String: Count]
        }
        struct Count: Codable { let right, total: Int }
        let version: Int
        let results: [Result]
    }

    /// All of it, or it throws: part of it would look like the whole, and the next save would delete the rest.
    public init(_ data: Data) throws(ReadError) {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let version = try? decoder.decode(Header.self, from: data).version else { throw .damaged }
        guard version <= Self.version else { throw .newerVersion }
        guard version == Self.version, let file = try? decoder.decode(File.self, from: data) else { throw .damaged }
        for saved in file.results {
            guard let day = LocalDay(saved.day) else { throw .damaged }
            var result = ExamResult(exam: LoggedExam(id: saved.exam, name: saved.name, day: day))
            for (key, score) in saved.sections {
                guard let section = ExamSection(rawValue: key) else { throw .damaged }
                result.sections[section] = score
            }
            for (key, count) in saved.subjects {
                guard let subject = ReportSubject(rawValue: key) else { throw .damaged }
                result.subjects[subject] = ExamResult.Count(right: count.right, total: count.total)
            }
            guard result.isValid, self.result(of: saved.exam) == nil else { throw .damaged }
            results.append(result)
        }
        sort()
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(File(version: Self.version, results: results.map { result in
            File.Result(
                exam: result.id, name: result.exam.name, day: result.exam.day.description,
                sections: Dictionary(uniqueKeysWithValues: result.sections.map { ($0.rawValue, $1) }),
                subjects: Dictionary(uniqueKeysWithValues: result.subjects.map { ($0.rawValue, File.Count(right: $1.right, total: $1.total)) }))
        }))
    }
}
