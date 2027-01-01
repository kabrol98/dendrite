import SwiftUI

/// Says what is in the files and what isn't, then opens the iPad's share sheet.
struct ShareProgressView: View {
    @State private var model: ProgressShare

    init(model: @autoclosure @escaping () -> ProgressShare) { _model = State(wrappedValue: model()) }

    var body: some View {
        Form {
            Section {
                Text("If you want to show Dendrite’s maker how studying is going, this makes two files: a summary you can read, and a data file with the same records. You choose where they go. Nothing leaves this iPad until you do.")
                if let notice = model.notice { Label(notice, systemImage: "info.circle").foregroundStyle(Color.ring) }
            }
            Section("Included") {
                ForEach(ProgressShare.included, id: \.self) { listed($0, "checkmark") }
                NavigationLink("Read the summary") { SummaryPage(text: model.progress.text) }
            }
            Section("Not included") { ForEach(ProgressShare.excluded, id: \.self) { listed($0, "xmark") } }
            if !model.progress.flagged.isEmpty {
                Section {
                    ForEach(model.progress.flagged) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: item.question)
                            TextField("Add a note (optional)", text: Binding(get: { model.note(on: item.id) }, set: { model.setNote($0, on: item.id) }), axis: .vertical)
                                .accessibilityLabel("Note on: \(item.question)").frame(minHeight: 44)
                        }
                    }
                } header: { Text("Marked as wrong") } footer: { Text("Your notes are included as you write them.") }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Share…") { model.prepare() }.buttonStyle(.primary)
                .frame(maxWidth: .infinity).padding(.vertical, 8).background(.bar).overlay(alignment: .top) { Divider() }
        }
        .navigationTitle("Share your progress").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.refresh() }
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
    let text: String
    var body: some View {
        ScrollView { Text(verbatim: text).textSelection(.enabled).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity).padding(24) }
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
