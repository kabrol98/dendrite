import DendriteCore
import SwiftUI

/// Text from a question or card, with units and formulas such as "45 kJ/mol", "C–C" and "2-butanone" kept on one line.
/// VoiceOver reads the text as written.
struct StudyText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text.keepingFormulasTogether).accessibilityLabel(text) }
}
