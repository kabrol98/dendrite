import DendriteCore
import SwiftUI

/// The first card in Progress: where the notes are, a few of them, and the way to the rest.
struct NotebookCard: View {
    let ways: NotebookWays
    @Environment(Navigation.self) private var navigation
    static let empty = "Nothing noted yet. As you answer questions and cards, what to work on shows up here. You can also write a note yourself."

    private var notebook: NotebookModel { ways.notebook }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: notebook.title).font(.display(25)).accessibilityAddTraits(.isHeader)
                Text("What to come back to, and ways to work on it.").foregroundStyle(Color.quiet)
            }
            if let open = ways.gaps.open { GapContinue(gaps: ways.gaps, guided: ways.gaps.guided, session: open) }
            if notebook.isUnreadable {
                NotebookUnread(notebook: notebook)
            } else {
                // Goes through her answers, so once per update.
                let notes = notebook.notes
                if notes.isEmpty { Text(Self.empty).accessibilityIdentifier("notebook-empty") } else {
                    NotebookMap(notebook: notebook, notes: notes)
                    if notes.open.isEmpty { Text("Nothing to work on right now.") }
                    RowStack(items: Array(notes.open.prefix(NotebookModel.mostOnCard))) { note in
                        Button { navigation.openNotebook(note.id) } label: {
                            HStack(spacing: 12) {
                                NoteHeading(note: note)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                            }
                            .padding(.vertical, 10).frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain).hoverEffect().accessibilityElement(children: .combine)
                    }
                }
                Flow {
                    if !notes.isEmpty { Button("Open notebook") { navigation.openNotebook() }.buttonStyle(.primary) }
                    Button("Add a note", systemImage: "plus") { navigation.sheet = .note(NoteDraft()) }.buttonStyle(.quiet)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .task { await notebook.update() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("notebook-card")
    }
}

/// A dot for each note, by section. VoiceOver reads each row as a sentence.
private struct NotebookMap: View {
    let notebook: NotebookModel
    let notes: NotebookModel.Notes
    private static let most = 12
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(NotebookSection.allCases) { section in
                let dots = notebook.onMap(notes, section)
                if section != .exams || !dots.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        if !textSize.isAccessibilitySize { HStack(spacing: 12) { name(section).frame(width: 190, alignment: .leading); row(dots).fixedSize(); Spacer(minLength: 0) } }
                        VStack(alignment: .leading, spacing: 4) { name(section); row(dots) }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(section, dots))
                }
            }
            Flow {
                key(.noticed, "Noticed")
                key(.working, "Working on it")
                key(.sortedOut, "Sorted out")
            }
            .accessibilityHidden(true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }

    static func spoken(_ section: NotebookSection, _ notes: [NotebookNote]) -> String {
        func count(_ states: [NotebookNote.State], _ name: String) -> String? {
            let count = notes.count { states.contains($0.state) }
            return count == 0 ? nil : "\(count) \(name)"
        }
        let parts = [count([.maybe, .noticed], "noticed"), count([.working], "being worked on"), count([.sortedOut], "sorted out")].compactMap { $0 }
        return "\(section.spokenTitle): \(parts.isEmpty ? "nothing noted" : parts.joined(separator: ", "))"
    }

    private func name(_ section: NotebookSection) -> some View { Text(section.title).font(.subheadline.weight(.semibold)) }

    @ViewBuilder private func row(_ notes: [NotebookNote]) -> some View {
        if notes.isEmpty { Text("Nothing noted").font(.subheadline).foregroundStyle(Color.quiet) } else {
            Flow(spacing: 6) {
                ForEach(notes.prefix(Self.most)) { NoteDot(state: $0.state) }
                if notes.count > Self.most { Text("+\(notes.count - Self.most)").font(.footnote.weight(.semibold)) }
            }
        }
    }

    private func key(_ state: NotebookNote.State, _ title: String) -> some View {
        HStack(spacing: 6) { NoteDot(state: state); Text(title).font(.footnote).foregroundStyle(Color.quiet) }
    }
}

/// Empty, half or full, so it can be told without color.
struct NoteDot: View {
    let state: NotebookNote.State
    @ScaledMetric(relativeTo: .subheadline) private var size = 15.0
    var body: some View {
        Image(systemName: state == .sortedOut ? "circle.fill" : state == .working ? "circle.bottomhalf.filled" : "circle").resizable().frame(width: size, height: size).foregroundStyle(Color.ring)
    }
}

/// One line on a topic's Tutor page, while the topic is in the notebook.
struct NotebookLine: View {
    let notebook: NotebookModel
    let topicID: String
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let note = notebook.note(on: topicID) {
            let text = Text("\(Text(verbatim: "In \(notebook.title):").bold()) \(note.sentence.keepingFormulasTogether)").fixedSize(horizontal: false, vertical: true)
            let button = Button("Open notebook") { navigation.openNotebook(note.id) }.buttonStyle(.quiet)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { text.frame(minWidth: 280, maxWidth: .infinity, alignment: .leading); button.fixedSize() }
                VStack(alignment: .leading, spacing: 10) { text; button }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 18))
            .accessibilityElement(children: .contain).accessibilityIdentifier("notebook-line")
        }
    }
}

/// The app's own suggestion for today, when no note of hers comes back: a guess to answer, or a few cards to recall.
struct WeekSuggestionRow: View {
    let week: WeekModel
    @Environment(Navigation.self) private var navigation

    private var notebook: NotebookModel { week.gaps.notebook }

    var body: some View {
        if let suggestion = week.suggestion {
            HStack(alignment: .top, spacing: 8) {
                if suggestion.isDone {
                    LinkRow(title: "From \(notebook.title)", detail: "Done", icon: "checkmark", color: .chosen) { navigation.openNotebook(suggestion.note?.id) }
                } else if let note = suggestion.note, suggestion.cards.isEmpty {
                    HStack(alignment: .top, spacing: 15) {
                        IconTile(icon: "bookmark", color: .apricot)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: "From \(notebook.title)").font(.subheadline).foregroundStyle(Color.quiet)
                            NoteHeading(note: note)
                            Flow {
                                Button("Yes") { notebook.confirm(note) }.buttonStyle(.primary).accessibilityLabel("Yes, that’s me: \(note.sentence)")
                                Button("Not me") { notebook.remove(note) }.buttonStyle(.quiet).accessibilityLabel("Not me: \(note.sentence)")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                } else if let note = suggestion.note {
                    LinkRow(title: suggestion.cards.count == 1 ? "Recall a card you keep forgetting" : "Recall \(suggestion.cards.count) cards you keep forgetting", detail: "\(note.about) · From \(notebook.title)", icon: "bookmark", color: .lilac) {
                        week.openCards(suggestion.cards, on: note.topicID ?? "", navigation)
                    }
                }
                if !suggestion.isDone {
                    Menu {
                        Button("Not today", systemImage: "forward.end") { notebook.noSuggestionToday() }
                    } label: {
                        Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).hoverEffect().accessibilityLabel("Skip the note from \(notebook.title)")
                }
            }
            .ignoresTapsAtFirst(suggestion.isDone)
            .accessibilityElement(children: .contain).accessibilityIdentifier("week-suggestion")
        }
    }
}
