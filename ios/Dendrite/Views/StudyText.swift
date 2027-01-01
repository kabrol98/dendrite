import DendriteCore
import SwiftUI

/// Text from a question or card, with units and formulas such as "45 kJ/mol", "C–C" and "2-butanone" kept on one line.
/// VoiceOver reads the text as written.
struct StudyText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text.keepingFormulasTogether).accessibilityLabel(text) }
}

extension String {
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
enum ChemicalText {
    static func typeset(_ text: String) -> String {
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

extension LocalDay {
    /// For example "January 2". Formatted without a time zone shift.
    var friendly: String {
        guard let date = try? Date(description + "T12:00:00Z", strategy: .iso8601) else { return description }
        var style = Date.FormatStyle.dateTime.month(.wide).day()
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
