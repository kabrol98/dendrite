import CoreGraphics
import CoreText
import Foundation

/// Draws a made-up score report in the layout of a course's PDF: numbers in charts, text cut off at the right edge, and pieces
/// in any order. Every number is invented. The app's tests use this file too.
struct ReportFixture {
    struct Row {
        var label: String, total: Int, right: Int, open = 0
        /// Further in, as a topic below its subject.
        var inset = 0.0
    }
    var name = "Trial 3", taken = "12/6/26", ago = 27, printed = "1/2/27, 8:15 PM"
    var total: Int? = 496
    /// By the first words of the section's name.
    var scores: [(String, String, Int)] = [("Chemical & Physical", "Foundations", 121), ("Critical Analysis &", "Reasoning Skills", 125), ("Biological & Biochemical", "Foundations", 126)]
    var sections = [Row(label: "Chem/Phys", total: 59, right: 22), Row(label: "CARS", total: 53, right: 31), Row(label: "Bio/Biochem", total: 59, right: 34), Row(label: "Psych/Soc", total: 59, right: 28)]
    /// What the passages of a section add up to, when that isn't its own number.
    var passageRight: [String: Int] = [:]
    var subjects = [
        Row(label: "Biology", total: 40, right: 23), Row(label: "Biochemistry", total: 33, right: 18), Row(label: "General Chemistry", total: 21, right: 9), Row(label: "Organic Chemistry", total: 13, right: 4),
        Row(label: "Physics", total: 16, right: 6), Row(label: "Psychology and Sociology", total: 61, right: 29), Row(label: "Critical Analysis and Reasoning Skills", total: 53, right: 31),
    ]
    var areas = [(30, 17), (15, 8), (15, 9), (24, 9), (34, 13), (17, 8), (19, 9), (11, 6), (8, 2), (4, 3)]
    var skills = [
        Row(label: "Skill 1. Knowledge of Scientific Principles", total: 70, right: 36), Row(label: "Skill 2. Scientific Reasoning and Problem-solving", total: 52, right: 24),
        Row(label: "Skill 3. Reasoning about the Design and Execution of Research", total: 27, right: 12), Row(label: "Skill 4. Data-based and Statistical Reasoning", total: 28, right: 12),
        Row(label: "Skill 1. Foundations of Comprehension", total: 12, right: 7), Row(label: "Skill 2. Reasoning Within the Text", total: 21, right: 12), Row(label: "Skill 3. Reasoning Beyond the Text", total: 20, right: 12),
    ]
    var difficulty = [Row(label: "Lowest", total: 19, right: 14), Row(label: "Low", total: 43, right: 25), Row(label: "Medium", total: 85, right: 43), Row(label: "High", total: 72, right: 29), Row(label: "Highest", total: 11, right: 4)]
    /// Whether the bars behind the shares have their colors.
    var hasColors = true
    /// Printed in shades of gray.
    var isGray = false
    /// Rows that are there again, below the subjects.
    var again: [Row] = []
    /// Cuts the page off here.
    var edge = 590.0
    /// Another order of the pieces for each.
    var seed: UInt64 = 1
    var password: String?

    private struct Piece { let text: String, x, y, size: Double; var isCentered = false; var bar: (x: Double, width: Double, color: CGColor)? }

    static func percent(_ right: Int, of total: Int) -> String {
        let tenths = Int((Double(right) / Double(total) * 1000).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)%" : "\(tenths / 10).\(tenths % 10)%"
    }

    private func bar(_ row: Row, x: Double, y: Double, from left: Double, width: Double) -> [Piece] {
        let share = Double(row.right) / Double(row.total)
        var pieces = [Piece(text: "\(row.label) (\(row.total))", x: x + row.inset, y: y, size: 9)]
        let open = Double(row.open) / Double(row.total)
        for (number, start, part, color) in [
            (row.right, 0, share, CGColor(srgbRed: 0.44, green: 0.86, blue: 0.58, alpha: 1)), (row.open, share, open, CGColor(srgbRed: 0.95, green: 0.8, blue: 0.4, alpha: 1)),
            (row.total - row.right - row.open, share + open, 1 - share - open, CGColor(srgbRed: 0.91, green: 0.44, blue: 0.44, alpha: 1)),
        ] where number > 0 {
            pieces.append(Piece(text: Self.percent(number, of: row.total), x: left + width * (start + part / 2), y: y + 0.5, size: 8, isCentered: true, bar: hasColors ? (left + width * start, width * part, isGray ? CGColor(srgbRed: 0.7, green: 0.7, blue: 0.7, alpha: 1) : color) : nil))
        }
        return pieces
    }
    private func table(_ row: Row, y: Double) -> [Piece] {
        [Piece(text: "\(row.label) (\(row.total))", x: 39, y: y, size: 8), Piece(text: Self.percent(row.right, of: row.total), x: 481, y: y, size: 8), Piece(text: "0%", x: 520, y: y, size: 8), Piece(text: Self.percent(row.total - row.right, of: row.total), x: 548, y: y, size: 8)]
    }

    private var pages: [[Piece]] {
        var first = [
            Piece(text: "Exams", x: 34, y: 678, size: 7), Piece(text: "\(name) Score Report", x: 75, y: 678, size: 7), Piece(text: name, x: 34, y: 630, size: 19), Piece(text: "Review Exam", x: 518, y: 630, size: 10),
            Piece(text: "Score Report", x: 34, y: 600, size: 7), Piece(text: "First Attempt", x: 234, y: 600, size: 7), Piece(text: "Completed \(ago) days ago at 9:05am on \(taken)", x: 434, y: 600, size: 7),
            Piece(text: "Your Score", x: 107, y: 508, size: 8), Piece(text: "31st Percentile", x: 97, y: 446, size: 9), Piece(text: "Total", x: 117, y: 403, size: 10),
        ]
        if let total { first.append(Piece(text: "\(total)", x: 102, y: 470, size: 30)) }
        for (index, scale) in stride(from: 132, through: 118, by: -2).enumerated() { first.append(Piece(text: "\(scale)", x: 236, y: 549 - Double(index) * 16, size: 7)) }
        for (index, (top, bottom, score)) in scores.enumerated() {
            let x = 293 + Double(index) * (scores.count > 3 ? 78 : 109)
            first += [Piece(text: top, x: x, y: 408, size: 8), Piece(text: bottom, x: x, y: 400, size: 8), Piece(text: "\(score)", x: x + 7, y: 380 + Double(score - 100) * 3, size: 14), Piece(text: "40th Percentile", x: x + 36, y: 384 + Double(score - 100) * 3, size: 7)]
        }
        first += stride(from: 1, through: 45, by: 2).map { Piece(text: "\($0)", x: 82 + Double($0) * 10.5, y: 164, size: 7) }

        // A heading and its passages, which go on over the next page.
        var lines: [(String, Double, String, Bool)] = []
        for section in sections {
            lines.append((section.label, 45, "\(section.right)/\(section.total) Correct", true))
            var (left, right, number) = (section.total, passageRight[section.label] ?? section.right, 1)
            while left > 0 {
                let size = min(left, 6), good = min(right, left <= 6 ? right : max(0, size - 2))
                lines.append((number % 4 == 0 ? "Discrete Question \(number / 4)" : "Passage \(number - number / 4)", 35, "\(good)/\(size) Correct", false))
                (left, right, number) = (left - size, right - good, number + 1)
            }
        }
        var lists: [[Piece]] = []
        for (index, line) in lines.enumerated() {
            if index % 18 == 0 { lists.append([]) }
            let y = 720 - Double(index % 18) * 36
            lists[lists.count - 1] += [Piece(text: line.0, x: line.1, y: y, size: 10), Piece(text: line.2, x: line.3 ? 563 : 555, y: y + 1, size: line.3 ? 10 : 9)]
        }

        var subjectPage = [
            Piece(text: "Flagged Questions", x: 44, y: 437, size: 10), Piece(text: "Questions Where You Changed Your Answer", x: 310, y: 437, size: 10),
            Piece(text: "Correct (4)", x: 52, y: 400, size: 8), Piece(text: "Incomplete (1)", x: 143, y: 400, size: 8), Piece(text: "Incorrect (3)", x: 233, y: 400, size: 8),
            Piece(text: "Wrong-to-Right (11)", x: 327, y: 401, size: 8), Piece(text: "Wrong-to-Wrong (9)", x: 446, y: 401, size: 8), Piece(text: "Right-to-Wrong (7)", x: 327, y: 386, size: 8),
            Piece(text: "50%", x: 95, y: 353, size: 9), Piece(text: "By Subject & Topic", x: 34, y: 330, size: 10),
        ]
        for (index, row) in (subjects + again).enumerated() { subjectPage += bar(row, x: 39, y: 300 - Double(index) * min(33, 250 / Double(subjects.count + again.count)), from: 268, width: 460) }
        var levels = [
            Piece(text: "By Relationship with Passage", x: 34, y: 540, size: 10), Piece(text: "Discrete (44)", x: 79, y: 504, size: 8), Piece(text: "Pseudo-discrete (32)", x: 200, y: 504, size: 8),
            Piece(text: "Requires passage information", x: 318, y: 504, size: 8), Piece(text: "only (105)", x: 356, y: 491, size: 8), Piece(text: "Requires both passage and", x: 461, y: 504, size: 8), Piece(text: "outside information (49)", x: 466, y: 491, size: 8),
            Piece(text: "By Difficulty", x: 34, y: 298, size: 10), Piece(text: "By Content Category", x: 34, y: 103, size: 10), Piece(text: "Correct Incompl. Incorrect", x: 480, y: 103, size: 8),
        ]
        for (index, row) in difficulty.enumerated() { levels += bar(row, x: 34, y: 268 - Double(index) * 24, from: 115, width: 460) }
        var last = [Piece(text: "By Reasoning Skill", x: 34, y: 383, size: 10)]
        for (index, area) in areas.enumerated() { last += table(Row(label: "Foundational Concept \(index + 1)", total: area.0, right: area.1), y: 729 - Double(index) * 30.7) }
        for (index, row) in skills.enumerated() { last += table(row, y: 352 - Double(index) * 30.7) }

        let all = [first] + lists + [subjectPage, levels, last]
        return all.enumerated().map { index, page in
            page + [Piece(text: "Course - Score Report - \(name)", x: 18, y: 767, size: 7), Piece(text: printed, x: 542, y: 767, size: 7), Piece(text: "Page \(index + 1) of \(all.count)", x: 554, y: 42, size: 7)]
        }
    }

    func data() -> Data { Self.pdf(pages.map { page in { context in draw(page, in: context) } }, password: password) }

    private func draw(_ page: [Piece], in context: CGContext) {
        var state = seed
        // The same order every time for one seed.
        func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state >> 33 }
        let shuffled = page.map { (next(), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        for piece in shuffled {
            context.saveGState()
            // The line on top of each page isn't cut off.
            if piece.y < 760 { context.clip(to: CGRect(x: 0, y: 0, width: edge, height: 792)) }
            if let bar = piece.bar {
                context.setFillColor(bar.color)
                context.fill(CGRect(x: bar.x, y: piece.y - 4, width: bar.width, height: 14))
            }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            Self.text(piece.text, x: piece.x, y: piece.y, size: piece.size, isCentered: piece.isCentered, in: context)
            context.restoreGState()
        }
    }

    static func text(_ text: String, x: Double, y: Double, size: Double, isCentered: Bool = false, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        context.textPosition = CGPoint(x: isCentered ? x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2 : x, y: y)
        CTLineDraw(line, context)
    }

    /// Any PDF, with one closure for each page.
    static func pdf(_ pages: [(CGContext) -> Void], password: String? = nil) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let options = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0 + "-owner"] as CFDictionary }
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, options)!
        for page in pages {
            context.beginPDFPage(nil)
            page(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
