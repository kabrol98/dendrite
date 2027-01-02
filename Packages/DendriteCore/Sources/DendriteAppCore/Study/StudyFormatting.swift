import DendriteCore
import Foundation

public extension String {
    /// The same characters, plus invisible joiners. For display only: never store it or compare answers with it.
    var keepingFormulasTogether: String {
        var text = self
        for (pattern, template) in Self.joins {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text
    }

    private static let joins = [
        // A slash: kJ/mol, 1/2.
        (#"(?<=\S)/(?=\S)"#, "/\u{2060}"),
        // A dash with a number, a symbol or at most two letters on either side: 2-butanone, C–C, sodium-23. "Long-term" can still break.
        (#"(?<![\p{L}]{3})([-–−])(?=\S)"#, "$1\u{2060}"),
        (#"([-–−])(?=[^\s\p{L}\x{2060}]|\p{L}{1,2}(?!\p{L}))"#, "$1\u{2060}"),
        // A number and its unit.
        (#"(?<=\d) (?=(?:[kKMmcnµμ]?(?:J|Pa|L|M|mol|m|g|V|A|Hz|N|s|W|T|C|eV)|K|kcal|atm|Ω|°C|min)(?![\p{L}\d]))"#, "\u{00A0}"),
    ]
}

/// Sets the deck's plain-text formulas with subscripts and signs, such as "-CH2-COO-" as "–CH₂–COO⁻".
public enum ChemicalText {
    public static func typeset(_ text: String) -> String {
        var result = text
        for (pattern, replacement) in [
            (#"(COO|O)-(?![A-Za-z])"#, "$1⁻"), (#"(NH[23]?)\+"#, "$1⁺"), (#"(?<=[CNO]H)2|(?<=\))2"#, "₂"), (#"(?<=[CNO]H)3|(?<=\))3"#, "₃"),
            (#"(?<= )-(?=\d)"#, "−"), (#"(?<=[()₂₃ ])-(?=[A-Z(])|(?<=[A-Z])-(?=[CNOS]H|CO)"#, "–"),
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }
}

public extension LocalDay {
    /// For example "January 2". Formatted without a time zone shift.
    var friendly: String {
        guard let date = try? Date(description + "T12:00:00Z", strategy: .iso8601) else { return description }
        var style = Date.FormatStyle.dateTime.month(.wide).day()
        style.timeZone = .gmt
        return date.formatted(style)
    }

    /// Noon here on this day, for date pickers.
    var noon: Date {
        let parts = description.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }
    /// "Saturday"
    var weekday: String { noon.formatted(.dateTime.weekday(.wide)) }
    /// "Saturday, January 2"
    var withWeekday: String { noon.formatted(.dateTime.weekday(.wide).month(.wide).day()) }
    /// "Jan 2"
    var short: String { noon.formatted(.dateTime.month(.abbreviated).day()) }
}

public extension PracticeSession {
    /// A check-up can be finished on a later day than it was started, and then counts as taken on that one.
    var reportDay: LocalDay { ((isCheckUp ? ended : nil) ?? started).localDay }
}

public extension SessionReport {
    /// Labels, because an option can be a whole sentence with its own capital and full stop.
    static func answerText(_ item: SessionReport.Item) -> String { answerText(to: item.question.content, item.optionID, item.result) }

    static func answerText(to content: SessionQuestion, _ optionID: String, _ result: SessionReport.Result?) -> String {
        result == .seen ? "Your answer, after seeing it that day: \(content.options.first { $0.id == optionID }?.text ?? "")"
            : answerText(to: content, optionID, wasHinted: result == .helped)
    }

    static func answerText(to content: SessionQuestion, _ optionID: String, wasHinted: Bool) -> String {
        func text(_ id: String) -> String { content.options.first { $0.id == id }?.text ?? "" }
        let key = text(content.keyID)
        guard optionID == content.keyID else { return "Your answer: \(text(optionID))\nCorrect answer: \(key)" }
        return "Your answer\(wasHinted ? ", after a hint" : ""): \(key)"
    }
}

public extension RecallCard {
    /// Names the card once it has been answered.
    var summary: String {
        switch kind {
        case .fact(let card): card.prompt
        case .aminoAcid(let question): question.summary
        case .sideChain(let acid): "Draw \(acid.name.lowercased())"
        case .group(let group): "\(group.name.capitalizedFirst): \(ChemicalText.typeset(group.recognize))"
        case .groupDrawing(let group): "Draw \(group.name.lowercasedFirst)"
        case .molecule(let molecule): "Groups in \(molecule.name.lowercasedFirst)"
        case .equation(let equation, let form): "\(equation.name): \(form == .solve ? "a problem" : "the equation")"
        case .pathwayOrder(let pathway): "Steps of \(pathway.name.lowercasedFirst)"
        case .pathwayStep(let question): (question.form == .enzyme ? "Enzyme: " : "Controls: ") + (question.step.reaction ?? question.step.event)
        }
    }
}

private extension AminoAcidDeck.Question {
    /// What was asked, with the first accepted answer.
    var summary: String {
        let answer = item.acceptedAnswers.first ?? ""
        return switch prompt {
        case .structure: "Structure of \(answer.lowercased())"
        case .code(let code): "\(code): \(answer)"
        case .name(let name): "\(name): \(answer)"
        }
    }
}

public extension EquationDeck.Step.Kind {
    var title: String {
        switch self {
        case .equation: "Equation"
        case .rearrange: "Rearranged"
        case .convert: "Converted"
        case .substitute: "With the numbers"
        case .result: "Result"
        }
    }
}

public extension PathwayDeck.Ordering {
    /// Places, counting from 1, whose step can change places with the next.
    static func swaps(in steps: [PathwayDeck.Step]) -> [Int] { steps.indices.dropLast().filter { steps[$0].place == steps[$0 + 1].place }.map { $0 + 1 } }
    var swaps: [Int] { Self.swaps(in: solution) }
}

public extension PathwayDeck.Step {
    /// How a typed order names it.
    var shortID: String { id.split(separator: ".").last.map(String.init) ?? id }
}

public extension PathwayDeck.Question {
    /// "Which enzyme does this?"
    var asked: String {
        if form == .enzyme { return "Which enzyme does this?" }
        if step.activators.isEmpty { return "What slows this down?" }
        return step.inhibitors.isEmpty ? "What speeds this up?" : "What speeds this up, and what slows it down?"
    }
}

public extension TopicStrength {
    var title: String {
        switch self {
        case .notEnough: "Not enough yet"
        case .needsWork: "Needs work"
        case .gettingThere: "Getting there"
        case .rightSoFar: "Right so far"
        case .strong: "Strong"
        }
    }
}

public extension TopicStrengthModel.Overview {
    var emptyNote: String {
        if waiting > 0 { return "\(waiting) \(waiting == 1 ? "topic" : "topics") to work on, with nothing to practice right now. See all topics for details." }
        if labeled.isEmpty { return "Nothing yet. A topic gets a label after \(TopicStrengths.minimumAnswers) answers without help." }
        return "Nothing stands out right now."
    }
}

public extension ExamScores {
    /// Everything a section's chart shows, for VoiceOver.
    func spoken(_ section: ExamSection) -> String {
        let points = points(section)
        guard !points.isEmpty else { return "\(section.title). No score entered." }
        return "\(section.title). " + points.map { "\($0.exam.name), \($0.exam.day.short): \($0.score)." }.joined(separator: " ") + (change(section).map { " \($0)." } ?? "")
    }
}

public enum EraseWarning {
    public static let contents: [(name: String, tables: Set<String>)] = [
        ("lessons and topics", ["topics", "edges"]),
        ("answers and drawings", ["study_events", "attempts", "review_cards"]),
        ("study sessions, passages, timed sections and added questions", ["bank_sessions", "bank_uses", "bank_questions", "passage_sessions", "passage_uses", "passage_marks"]),
        ("fact card reviews", ["fact_reviews"]),
        ("anything you hid or skipped", ["bank_flags", "passage_flags", "fact_marks"]),
        ("logged exam mistakes", ["mistake_exams", "mistake_entries"]),
        ("conversations", ["messages"]),
        // The exam plan with its goals and the scores are settings too.
        ("practice exams, their scores and reports, goals, drafts and settings", ["settings"]),
    ]
    public static var text: String {
        "Save a backup first if you might want this back. Erasing can’t be undone. It removes from this iPad your \(contents.map(\.name).joined(separator: ", ")). “Add new questions automatically” turns off. ChatGPT stays connected."
    }
}

public extension BankQuestion.Origin {
    /// Follows a question's other labels. Empty for the ones that ship with the app.
    var label: String { self == .generated ? " · Made with ChatGPT" : "" }
}

/// Where a dragged step belongs. Steps differ in height, so it is worked out from those.
public enum StepOrder {
    public static let spacing = 10.0

    public static func middle(_ index: Int, _ heights: [Double]) -> Double { heights.prefix(index).reduce(0) { $0 + $1 + spacing } + heights[index] / 2 }

    /// The place for the step at `index` when its middle is at `center`. It changes places with a step once it has passed that
    /// one's middle, and after that the two don't swap back unless it returns.
    public static func place(_ index: Int, center: Double, _ heights: [Double]) -> Int {
        var (index, heights) = (index, heights)
        while index + 1 < heights.count, center > middle(index + 1, heights) { heights.swapAt(index, index + 1); index += 1 }
        while index > 0, center < middle(index - 1, heights) { heights.swapAt(index, index - 1); index -= 1 }
        return index
    }
}
