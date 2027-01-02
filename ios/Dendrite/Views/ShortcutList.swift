import SwiftUI

/// Every shortcut in the app, by page. The Study menu lists those of the page that is open, and this.
struct ShortcutList: View {
    struct Row: Identifiable { let keys, action: String; var id: String { keys + action } }
    struct Group: Identifiable { let title: String; let rows: [Row]; var id: String { title } }

    private static func group(_ title: String, _ rows: KeyValuePairs<String, String>) -> Group { Group(title: title, rows: rows.map(Row.init)) }

    /// The README has the same list, with the rules behind it.
    static let groups = [
        group("Any page", ["Command-1 to 4": "Today, Tutor, Recall, Progress", "Command-F": "Search topics", "Command-[": "Back", "Command-/": "All shortcuts", "Escape": "Close a sheet"]),
        group("Topic search", ["Up, Down": "Choose a result", "Return": "Open it", "Escape": "Leave the field"]),
        group("Questions and lessons", ["1 to 4, A to D": "Choose an answer", "Return": "Check it, then go on", "Space": "Go on", "Escape": "Finish or close"]),
        group("Science passages", ["1 to 4, A to D": "Choose an answer", "Return": "Check it, then go on", "Space": "Go on", "Up, Down": "Scroll the passage"]),
        group("Timed sections", ["1 to 4, A to D": "Choose an answer", "Return": "Next question", "P, N": "Previous, next question", "F": "Flag, or remove the flag", "L": "List of questions", "Up, Down": "Scroll the passage"]),
        group("Going over a timed section", ["P, N": "Previous, next question", "Up, Down": "Scroll the passage", "Escape": "Back to your results"]),
        group("Recall cards", ["Return": "Type, check or show the answer, then go on", "1 to 3": "Rate it", "Space": "Go on", "Escape": "Leave the field, then stop"]),
        group("Putting steps in order", ["1 to 9": "Pick a step", "Up, Down": "Move it", "Return": "Check"]),
        group("Work on a weak topic", ["1 to 3": "Send a quick reply", "Command-Return": "Send what you typed", "Return": "The main button", "Escape": "Stop a reply, then close"]),
        group("Explaining a topic", ["Command-Return": "Send what you typed", "Return": "See how it went, or leave", "Escape": "Stop a reply, then go back"]),
        group("Tutor chat", ["Tab": "Go to the text", "Command-Return": "Send or stop", "Escape": "Stop"]),
        group("Practice exam scores and reports", ["Return": "Next field", "Command-Return": "Save", "Escape": "Leave the field, then close"]),
        group("Today, Your week, topics and reports", ["Return": "The main button, or the first thing to do"]),
        group("Feature tour", ["Return": "Go on, except past the date", "Command-.": "Skip", "Command-[": "Back"]),
    ]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Self.groups) { group in
                Section(group.title) { ForEach(group.rows) { row in LabeledContent(row.action) { Text(row.keys).fontWeight(.semibold).foregroundStyle(Color.ink) } } }
            }
            .navigationTitle("Keyboard shortcuts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
