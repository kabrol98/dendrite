import SwiftUI

/// Says what is in the files and what isn't, then opens the iPad's share sheet.
struct ShareProgressView: View {
    @State private var model: ProgressShare
    @State private var preparing: Task<Void, Never>?

    init(model: @autoclosure @escaping () -> ProgressShare) { _model = State(wrappedValue: model()) }

    var body: some View {
        Form {
            Section {
                Text("If you want to show Dendrite’s maker how studying is going, this makes two files: a short summary you can read, and a data file with more detail. The data file holds each answer, with those to science passages, and each study session, timed section and logged lesson. You choose where they go. Nothing leaves this iPad until you do.")
                if model.isUnreadable {
                    Label("Some of your saved records can’t be read right now, so the files would leave them out. Nothing was deleted.", systemImage: "exclamationmark.triangle").foregroundStyle(Color.ring)
                    Button("Try again") { Task { await model.load() } }
                }
                if let notice = model.notice { Label(notice, systemImage: "info.circle").foregroundStyle(Color.ring) }
            }
            Section("Included") {
                ForEach(ProgressShare.included, id: \.text) { listed($0.text, "checkmark") }
                if let progress = model.progress {
                    NavigationLink("Read the summary") { SummaryPage(progress: progress) }
                } else if !model.isUnreadable {
                    HStack(spacing: 10) { ProgressView(); Text("Getting your records ready…") }
                }
            }
            Section("Not included") { ForEach(ProgressShare.excluded, id: \.self) { listed($0, "xmark") } }
            if let flagged = model.progress?.flagged, !flagged.isEmpty {
                Section {
                    ForEach(flagged, id: \.key) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: item.question)
                            if !model.hasUnreadableNotes {
                                TextField("Add a note (optional)", text: Binding(get: { model.note(on: item.key) }, set: { model.setNote($0, on: item.key) }), axis: .vertical)
                                    .accessibilityLabel("Note on: \(item.question)").frame(minHeight: 44).disabled(model.isPreparing)
                                if let length = model.noteLength(on: item.key) { Text(length).font(.subheadline).foregroundStyle(Color.ring) }
                            }
                        }
                    }
                } header: { Text("Marked as wrong") } footer: {
                    if model.hasUnreadableNotes {
                        Text("Your saved notes can’t be read right now, so they’re left out. They may come from a newer version of Dendrite. Nothing was changed.")
                    } else if model.noteSaveFailed {
                        Text("Your last change to a note could not be saved. It’s included if you share now. Check that the iPad has free storage.").foregroundStyle(Color.ring)
                    } else {
                        Text("Your notes are included as you write them, up to \(ProgressShare.maximumNote) characters each.")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                if model.isUnreadable { Text("You can share once all your records can be read.").font(.subheadline).foregroundStyle(Color.ring) }
                // The note itself can be out of sight.
                if model.hasLongNote { Text("A note is over \(ProgressShare.maximumNote) characters. Shorten it to share.").font(.subheadline).foregroundStyle(Color.ring) }
                Button(model.isPreparing ? "Preparing…" : "Share…") { preparing = Task { await model.prepare() } }.buttonStyle(.primary).disabled(!model.canShare)
            }
                .frame(maxWidth: .infinity).padding(.vertical, 8).background(.bar).overlay(alignment: .top) { Divider() }
        }
        .navigationTitle("Share your progress").navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .onDisappear { preparing?.cancel() }
        .sheet(item: $model.files) { files in
            ShareSheet(files: [files.summary, files.data]) { model.finish(shared: $0) }.ignoresSafeArea()
        }
    }

    /// The section's title says whether it is included, so the symbol isn't read out.
    private func listed(_ text: String, _ symbol: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
    }
}

/// The same screen, opened from the tour.
struct ShareProgressSheet: View {
    let model: ProgressShare
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ShareProgressView(model: model).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct SummaryPage: View {
    let progress: SharedProgress
    var body: some View {
        ScrollView { Text(verbatim: progress.text).textSelection(.enabled).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity).padding(24) }
            .background(Color.canvas)
            .navigationTitle("Summary").navigationBarTitleDisplayMode(.inline)
    }
}

/// The system's share sheet. `ShareLink` doesn't say when it is done, and the files are deleted then.
private struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    let onEnd: (_ shared: Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
        sheet.completionWithItemsHandler = { activity, isDone, _, _ in
            // Backing out of one app leads back to the sheet.
            if isDone || activity == nil { onEnd(isDone) }
        }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
