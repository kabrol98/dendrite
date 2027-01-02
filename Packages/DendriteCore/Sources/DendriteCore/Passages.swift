import Foundation

/// A short science text about an invented study, with the questions asked about it.
public struct Passage: Hashable, Identifiable, Sendable {
    public enum Block: Hashable, Sendable {
        /// One paragraph.
        case text(String)
        case table(Table)
        case chart(Chart)
    }

    public struct Table: Hashable, Sendable, Decodable {
        /// "Table 1", as the text calls it.
        public let label, caption: String
        public let columns: [String]
        /// Each has one cell for every column.
        public let rows: [[String]]
    }

    public struct Chart: Hashable, Sendable, Decodable {
        public enum Style: String, Hashable, Sendable, Decodable { case line, scatter, bar }
        public enum Scale: String, Hashable, Sendable, Decodable { case linear, log }

        public struct Axis: Hashable, Sendable, Decodable {
            public let label: String
            /// `nil` for the categories under bars, and empty for a quantity without a unit, such as pH.
            public let unit: String?
            /// `nil` only for the categories under bars.
            public let scale: Scale?
        }

        public struct Point: Hashable, Sendable, Decodable {
            /// Set in a line or scatter chart.
            public let x: Double?
            /// Set in a bar chart.
            public let category: String?
            public let y: Double
            /// How far the error bar reaches above and below `y`.
            public let error: Double?
        }

        public struct Series: Hashable, Sendable, Decodable {
            public let name: String
            public let points: [Point]
        }

        /// "Figure 1", as the text calls it.
        public let label, caption: String
        public let style: Style
        public let x, y: Axis
        /// In a bar chart, all have the same categories in the same order.
        public let series: [Series]
    }

    public struct Question: Hashable, Identifiable, Sendable {
        /// A broad topic. One passage can mix several.
        public let topicID: String
        /// `false` if outside knowledge is enough to answer it.
        public let needsPassage: Bool
        public let content: SessionQuestion
        public var id: String { content.id }
    }

    public let id: String
    /// The exam section: "BB", "CP" or "PS".
    public let section: String
    public let title: String
    public let blocks: [Block]
    public let questions: [Question]
}

/// A passage question that has ever shipped, from curriculum/passages_released.json. Of one the app no longer has, this is all that is left.
public struct ReleasedQuestion: Hashable, Sendable, Decodable {
    /// The topic it counted for, and the option that was right.
    public let topic, key: String
    public init(topic: String, key: String) { (self.topic, self.key) = (topic, key) }

    /// All of them by ID, from the file.
    public static func all(_ file: Data) throws -> [String: ReleasedQuestion] { try JSONDecoder().decode(File.self, from: file).questions }
    private struct File: Decodable { let questions: [String: ReleasedQuestion] }
}

/// The passages that ship with the app. Loading fails if any of them is broken, so a bad key never reaches a student.
/// `fixtures/check_passages.py` applies the same rules and more. The format is in curriculum/passages.md.
public struct Passages: Sendable {
    static let sections = ["BB", "CP", "PS"]

    /// In file order.
    public let passages: [Passage]

    /// `files` may be empty. As with `StarterQuestions`, the app can skip the rules about wording at launch.
    /// Passage faults throw a `PassageError`, and faults in a question or source a `StarterQuestionError`.
    public init(syllabus: Syllabus, files: [Data], checkingWording: Bool = true) throws {
        let sectionOf = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        // Amino acids belong to 1A, but the exam's chemistry section asks about them too.
        let sections = Dictionary(uniqueKeysWithValues: syllabus.topics.filter { $0.parentID == nil }.map { topic in
            (topic.id, Set(([topic.categoryID] + topic.alsoIn).compactMap { sectionOf[$0] }))
        })
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var ids: Set<String> = []
        passages = try files.map { data in
            let file = try decoder.decode(File.self, from: data), id = file.id
            guard file.schemaVersion == 1 else { throw PassageError.unsupportedVersion }
            guard file.contentStatus == "source-checked", file.data == "invented" else { throw PassageError.notChecked(id) }
            guard Self.sections.contains(file.section), id.hasPrefix(file.section.lowercased() + ".p."), ids.insert(id).inserted else {
                throw PassageError.badID(id)
            }
            let blocks = try file.blocks.map { try $0.block(in: id) }
            try Self.check(blocks, title: file.title, in: id, checkingWording: checkingWording)

            let sources = try SourceRecord.checked(file.sources, checkingWording: checkingWording)
            guard (4...7).contains(file.questions.count), file.questions.count(where: { $0.needsPassage == false }) * 3 <= file.questions.count
            else { throw PassageError.badQuestions(id) }
            var prompts: Set<String> = [], numbers: Set<Int> = []
            let questions = try file.questions.map { record in
                // In any order, since a replaced question's number is never used again.
                guard Passage.id(ofQuestion: record.id) == id, let number = Int(record.id.dropFirst(id.count + 2)), number > 0, record.id == "\(id).q\(number)",
                    numbers.insert(number).inserted else { throw StarterQuestionError.badID(record.id) }
                guard sections[record.topic]?.contains(file.section) == true else { throw StarterQuestionError.badTopic(record.id) }
                guard let needsPassage = record.needsPassage else { throw PassageError.badQuestions(id) }
                let content = try record.content(sources: sources, checkingWording: checkingWording)
                // The bank's own rule for what can be shown and graded.
                guard BankQuestion(topicID: record.topic, origin: .starter, content: content) != nil else { throw StarterQuestionError.badText(record.id) }
                guard prompts.insert(SessionScreen.collapsed(record.prompt).lowercased()).inserted else {
                    throw StarterQuestionError.repeatedPrompt(record.id)
                }
                return Passage.Question(topicID: record.topic, needsPassage: needsPassage, content: content)
            }
            return Passage(id: id, section: file.section, title: file.title, blocks: blocks, questions: questions)
        }
    }

    private static func check(_ blocks: [Passage.Block], title: String, in id: String, checkingWording: Bool) throws {
        var texts = [title], tables = 0, charts = 0, hasText = false
        for block in blocks {
            switch block {
            case .text(let text):
                hasText = true
                texts.append(text)
            case .table(let table):
                tables += 1
                guard table.label == "Table \(tables)", table.isSound else { throw PassageError.badExhibit(id, table.label) }
                texts += [table.caption] + table.columns + table.rows.joined()
            case .chart(let chart):
                charts += 1
                guard chart.label == "Figure \(charts)", chart.isSound else { throw PassageError.badExhibit(id, chart.label) }
                texts += [chart.caption, chart.x.label, chart.y.label] + chart.series.map(\.name) + chart.series.flatMap { $0.points.compactMap(\.category) }
            }
        }
        guard hasText, tables + charts <= 2, texts.allSatisfy({ checkingWording ? SessionScreen.clean($0) == $0 : !$0.allSatisfy(\.isWhitespace) })
        else { throw PassageError.badText(id) }
    }

    private struct File: Decodable {
        let schemaVersion: Int
        let contentStatus, id, section, title, data: String
        let sources: [SourceRecord]
        let blocks: [BlockRecord]
        let questions: [QuestionRecord]
    }

    /// Any kind of block. Which fields it needs depends on `kind`.
    private struct BlockRecord: Decodable {
        enum CodingKeys: CodingKey { case kind, text }
        let block: Passage.Block?

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            block = switch try fields.decode(String.self, forKey: .kind) {
            case "text": .text(try fields.decode(String.self, forKey: .text))
            case "table": .table(try Passage.Table(from: decoder))
            case "chart": .chart(try Passage.Chart(from: decoder))
            default: nil
            }
        }

        func block(in id: String) throws -> Passage.Block {
            guard let block else { throw PassageError.unknownBlock(id) }
            return block
        }
    }
}

extension Passage.Table {
    fileprivate var isSound: Bool {
        (2...5).contains(columns.count) && (1...7).contains(rows.count) && rows.allSatisfy { $0.count == columns.count }
            && Set(columns).count == columns.count
    }
}

extension Passage.Chart {
    /// Whether it can be drawn as it is: JSON has no infinite numbers, so only their signs and order matter.
    fileprivate var isSound: Bool {
        guard (1...4).contains(series.count), Set(series.map(\.name)).count == series.count, y.unit != nil, let yScale = y.scale,
            series.allSatisfy({ (style == .bar ? 1 : 2)...12 ~= $0.points.count })
        else { return false }
        let points = series.flatMap(\.points)
        guard points.allSatisfy({ point in
            let error = point.error ?? 0
            return error >= 0 && (yScale == .linear || point.y - error > 0) && (point.category != nil) == (style == .bar) && (point.x == nil) == (style == .bar)
        }) else { return false }
        if style == .bar {
            let categories = series[0].points.map(\.category)
            // A bar's length has to start at zero, which a log scale doesn't have.
            return yScale == .linear && x.unit == nil && x.scale == nil && points.count > 1 && Set(categories).count == categories.count
                && series.allSatisfy { $0.points.map(\.category) == categories }
        }
        guard x.unit != nil, let xScale = x.scale, xScale == .linear || points.allSatisfy({ $0.x! > 0 }) else { return false }
        return style == .scatter || series.allSatisfy { series in zip(series.points, series.points.dropFirst()).allSatisfy { $0.x! < $1.x! } }
    }
}

/// Each case but the first names the passage at fault.
public enum PassageError: Error, Equatable {
    case unsupportedVersion
    /// Not source-checked, or not marked as invented data.
    case notChecked(String)
    /// Used twice, or not its section's prefix.
    case badID(String)
    case unknownBlock(String)
    /// Without text, blank, oversized, holding a link, or with more than two exhibits.
    case badText(String)
    /// A chart or table that cannot be drawn, or whose label is out of order. Names the exhibit too.
    case badExhibit(String, String)
    /// Not 4 to 7 questions, one that does not say whether it needs the passage, or over a third that do not.
    case badQuestions(String)
}
