import DendriteCore
import SwiftUI

/// The whole notebook, in Progress. One note is open at a time, with why it is there and what to do about it.
struct NotebookPage: View {
    let ways: NotebookWays
    @Environment(Navigation.self) private var navigation

    private var notebook: NotebookModel { ways.notebook }
    private var section: NotebookSection? { navigation.notebook.section }

    var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                Page {
                    PageTitle(title: notebook.title, detail: "What to come back to, and ways to work on it.")
                    if notebook.isUnreadable {
                        VStack(alignment: .leading, spacing: 12) { NotebookUnread(notebook: notebook) }.card()
                    } else {
                        // Each goes through her answers, so once per update.
                        let all = notebook.notes, notes = all.in(section), overview = ways.strengths.overview
                        if !all.isEmpty { filters(all) }
                        RewatchNotice(model: ways.strengths)
                        toWorkOn(notes, all, overview, $navigation.notebook.showsMore)
                        folded("Sorted out", "You got these right again.", notes.sortedOut, overview)
                        folded("Older notes", "Set aside to make room for newer ones.", notes.older, overview)
                        Button("Add a note", systemImage: "plus") { navigation.sheet = .note(NoteDraft()) }.buttonStyle(.quiet)
                    }
                }
                .onAppear {
                    notebook.removal = nil
                    ways.strengths.appeared()
                    if navigation.notebook.isAtNote, let id = navigation.notebook.noteID { show(id, scroll) }
                    // From here on, whatever she opens leads back to the same place.
                    navigation.notebook.isAtNote = true
                }
            }
            // Under the page, not on it: wherever she has scrolled to, it's in view and covers nothing.
            NotebookRemoved(notebook: notebook)
        }
        // Removing a note, or another filter, moves the next one's buttons under the finger.
        .ignoresTapsAtFirst(notebook.removal).ignoresTapsAtFirst(section).ignoresTapsAtFirst(ways.strengths.notice)
        .task { await notebook.update() }
        .onChange(of: notebook.removal) { _, removal in if removal != nil { AccessibilityNotification.Announcement(Self.announcement).post() } }
    }

    /// The button she tapped is gone, and what VoiceOver says about the next one would cut this off.
    static var announcement: AttributedString {
        var text = AttributedString(NotebookModel.Removal.text + " Undo is below the notes.")
        text.accessibilitySpeechAnnouncementPriority = .high
        return text
    }

    /// Once the page has its size. A note past the first ten is under "More notes".
    private func show(_ id: String, _ scroll: ScrollViewProxy) {
        if let place = notebook.notes.open.firstIndex(where: { $0.id == id }), place >= NotebookModel.mostListed, section == nil { navigation.notebook.showsMore = true }
        Task { scroll.scrollTo(id, anchor: .top) }
    }

    private func filters(_ notes: NotebookModel.Notes) -> some View {
        Flow {
            filter("All", "All notes", nil)
            ForEach(NotebookSection.allCases.filter { !notes.in($0).isEmpty || $0 != .exams || $0 == section }) { filter($0.title, $0.spokenTitle, $0) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Show notes on")
    }

    private func filter(_ title: String, _ spoken: String, _ value: NotebookSection?) -> some View {
        Button(title) { navigation.notebook.section = value }.buttonStyle(.quiet(selected: section == value)).accessibilityLabel(spoken).accessibilityAddTraits(section == value ? .isSelected : [])
    }

    private func toWorkOn(_ notes: NotebookModel.Notes, _ all: NotebookModel.Notes, _ overview: TopicStrengthModel.Overview?, _ showsMore: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("To work on").font(.display(25)).accessibilityAddTraits(.isHeader)
            if notes.open.isEmpty {
                Text(all.isEmpty ? NotebookCard.empty : section == nil ? "Nothing to work on right now." : "Nothing to work on in this part right now.").foregroundStyle(Color.quiet).accessibilityIdentifier("notebook-empty")
            }
            if let session = overview?.openSession, !notes.open.isEmpty {
                Flow {
                    Text("Finish your session on \(session) to start other questions.").frame(minHeight: 44)
                    Button("Resume session") { navigation.openPractice() }.buttonStyle(.quiet)
                }
            }
            rows(Array(notes.open.prefix(NotebookModel.mostListed)), overview)
            let more = Array(notes.open.dropFirst(NotebookModel.mostListed))
            if !more.isEmpty {
                Color.line.frame(height: 1)
                DisclosureGroup("\(more.count) more \(more.count == 1 ? "note" : "notes")", isExpanded: showsMore) { rows(more, overview) }.tint(.ink).frame(minHeight: 44)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain).accessibilityIdentifier("notebook-open")
    }

    @ViewBuilder private func folded(_ title: String, _ detail: String, _ notes: [NotebookNote], _ overview: TopicStrengthModel.Overview?) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.display(25)).accessibilityAddTraits(.isHeader)
                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                rows(notes, overview)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            .accessibilityElement(children: .contain)
        }
    }

    private func rows(_ notes: [NotebookNote], _ overview: TopicStrengthModel.Overview?) -> some View {
        let all = (overview?.labeled.values.flatMap { $0 } ?? []) + (overview?.unlabeled.flatMap(\.rows) ?? []), byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        return RowStack(items: notes) { note in
            NoteRow(ways: ways, note: note, rows: byID, isOpen: navigation.notebook.noteID == note.id) { withAnimation(.snappy) { navigation.notebook.noteID = navigation.notebook.noteID == note.id ? nil : note.id } }.id(note.id)
        }
    }
}

/// "Removed", and the way to put it back. It stays until she closes it or leaves the page.
struct NotebookRemoved: View {
    let notebook: NotebookModel
    var body: some View {
        if notebook.removal != nil {
            HStack(alignment: .top, spacing: 8) {
                Flow {
                    Label(NotebookModel.Removal.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44)
                    Button("Undo", systemImage: "arrow.uturn.backward") { notebook.undoRemoval() }.buttonStyle(.quiet).accessibilityLabel("Undo removing the note")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { notebook.removal = nil } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(minWidth: 48, minHeight: 48).contentShape(.rect) }
                    .buttonStyle(.plain).hoverEffect().accessibilityLabel("Close this message")
            }
            .frame(maxWidth: 1120).padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("note-removed")
        }
    }
}

/// The topic and the sentence, as every list shows them.
struct NoteHeading: View {
    let note: NotebookNote

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Flow {
                Text(verbatim: note.about).font(.subheadline).foregroundStyle(Color.quiet)
                if note.state == .maybe || note.state == .working {
                    Text(note.state.title).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 3).background(note.state == .maybe ? Color.apricot : .lilac, in: .capsule)
                }
            }
            StudyText(note.sentence).font(.body.weight(.semibold))
        }
        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
    }
}

private struct NoteRow: View {
    let ways: NotebookWays
    let note: NotebookNote
    let rows: [String: TopicStrengthModel.Row]
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(Navigation.self) private var navigation

    private var notebook: NotebookModel { ways.notebook }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    NoteHeading(note: note)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).rotationEffect(.degrees(isOpen ? 180 : 0)).accessibilityHidden(true)
                }
                .padding(.vertical, 12).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).hoverEffect()
            .accessibilityElement(children: .combine).accessibilityValue(isOpen ? "Open" : "Closed").accessibilityHint(isOpen ? "Closes the note" : "Shows why it’s here and what to do")
            if isOpen { detail.padding(.bottom, 16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var detail: some View {
        let ways = ways.ways(note, rows)
        return VStack(alignment: .leading, spacing: 14) {
            why
            if note.state == .maybe {
                guess
                // She can find out by putting someone else's answer right, without saying yes first.
                if let first = ways.first, case .workedMistake = first.kind { main(first, isQuiet: true); others(Array(ways.dropFirst()), isRest: true) } else { others(ways) }
            } else {
                if let first = ways.first { main(first) }
                others(Array(ways.dropFirst()))
            }
            if let row, isOnTopic { RewatchBox(model: self.ways.strengths, row: row) }
            Flow {
                if note.state != .sortedOut { Button("Edit") { navigation.sheet = .note(notebook.draft(changing: note)) }.accessibilityLabel("Edit the note: \(note.sentence)") }
                if let entry = note.entry, entry.state != .open { Button("Open again") { notebook.reopen(entry) }.accessibilityLabel("Open again: \(note.sentence)") }
                if note.state != .maybe { Button("Delete") { notebook.remove(note) }.accessibilityLabel("Delete the note: \(note.sentence)") }
            }
            .buttonStyle(.quiet)
        }
    }

    private var row: TopicStrengthModel.Row? { note.topicID.flatMap { rows[$0] } }
    private var isOnTopic: Bool { if case .topic = note.noticed?.kind { true } else { false } }

    private var why: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isOnTopic, let row {
                StrengthLabel(strength: row.standing.strength)
                let offer = ways.gaps.offer(on: row.id)
                ForEach(offer.map { [$0.evidence, $0.exam].compactMap { $0 } } ?? row.details, id: \.self) { Text($0) }
                if case .nothing(let reason) = row.practice { Text(reason) }
            }
            ForEach(notebook.why(note), id: \.self) { Text(verbatim: $0) }
            ForEach(notebook.prompts(note), id: \.self) { prompt in Label { StudyText(prompt) } icon: { Image(systemName: "rectangle.on.rectangle") } }
        }
        .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var guess: some View {
        Flow {
            Text("Is that right?").font(.body.weight(.semibold)).frame(minHeight: 46)
            Button("Yes") { notebook.confirm(note) }.buttonStyle(.primary).accessibilityLabel("Yes, that’s me: \(note.sentence)")
            Button("Not me") { notebook.remove(note) }.buttonStyle(.quiet).accessibilityLabel("Not me: \(note.sentence)")
        }
    }

    private func main(_ way: NotebookWays.Way, isQuiet: Bool = false) -> some View {
        let button = Button(way.title) { ways.follow(way, navigation) }.disabled(way.isBlocked).accessibilityHint(way.detail)
        return VStack(alignment: .leading, spacing: 6) {
            // Beside "Yes" there is one main button already.
            if isQuiet { button.buttonStyle(.quiet) } else { button.buttonStyle(.primary) }
            Text(way.detail).font(.subheadline).foregroundStyle(Color.quiet).accessibilityHidden(true)
        }
    }

    private var showsOthers: Binding<Bool> {
        Binding { navigation.notebook.othersShown.contains(note.id) } set: { if $0 { navigation.notebook.othersShown.insert(note.id) } else { navigation.notebook.othersShown.remove(note.id) } }
    }

    @ViewBuilder private func others(_ others: [NotebookWays.Way], isRest: Bool = false) -> some View {
        if !others.isEmpty {
            DisclosureGroup(isExpanded: showsOthers) {
                RowStack(items: others) { way in
                    Button { ways.follow(way, navigation) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(way.title).font(.body.weight(.medium))
                                Text(way.detail).font(.subheadline).foregroundStyle(Color.quiet)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                        }
                        .multilineTextAlignment(.leading).padding(.vertical, 8).frame(minHeight: 48).contentShape(.rect)
                    }
                    .buttonStyle(.plain).hoverEffect().disabled(way.isBlocked).opacity(way.isBlocked ? 0.5 : 1)
                }
            } label: { Text(note.state == .maybe && !isRest ? "Ways to work on it" : "Other ways").font(.body.weight(.medium)).frame(minHeight: 44) }
            .tint(.ink)
        }
    }
}
