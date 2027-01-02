import DendriteCore
import DendriteStoreSQLite
import SwiftUI

struct BackupView: View {
    @State private var model: BackupModel
    @State private var isChoosing = false

    init(study: StudyModel) { _model = State(initialValue: BackupModel(study: study)) }

    private static let contents = "your lessons, answers, ratings, drawings, exam mistakes, scores and reports, settings and drafts"
        + (StudyBackup.includesConversations ? ", and your conversations with your tutor" : ". Conversations with your tutor are not included")

    var body: some View {
        Form {
            if let work = model.work {
                HStack(spacing: 12) { ProgressView(); Text(work.rawValue) }
            }
            if let notice = model.notice {
                Label(notice, systemImage: model.didSave ? "checkmark.circle.fill" : "info.circle").foregroundStyle(model.didSave ? Color.ring : .sideChain).accessibilityIdentifier("backup-notice")
            }
            Section {
                Button("Save a backup…") { Task { await model.prepare() } }.disabled(model.work != nil)
                    .sheet(item: $model.document) { document in
                        SavePicker(file: document.url) { model.finishSaving(saved: $0) }.ignoresSafeArea()
                    }
            } header: { Text("Save") } footer: {
                Text("Saves one file with \(Self.contents).\n\nThe file is not encrypted. Anyone who can open it can read it, so save it somewhere private. Your ChatGPT sign-in is not included.")
            }
            Section {
                Button("Restore from a backup…") { isChoosing = true }.disabled(model.work != nil)
                    // Any file can be chosen, since a file can lose its type on the way here. Its contents decide.
                    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
                        Task { await model.open(result) }
                    }
            } header: { Text("Restore") } footer: {
                Text("Replaces everything on this iPad with the backup. You can check what’s in it first.")
            }
            if let note = BackupModel.unreadableNote(model.unreadable, "on this iPad") {
                Section { Text(note).foregroundStyle(Color.quiet).accessibilityIdentifier("unreadable-records") }
            }
        }
        .onAppear { model.countUnreadable() }
        .navigationTitle("Back up and restore").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $model.pending) { RestoreSheet(pending: $0, model: model).closesWithEscape().tint(.evergreen).preferredColorScheme(.light) }
    }
}

/// The system's save dialog. SwiftUI's `fileExporter` leaves its own copy of the file behind when the student cancels.
private struct SavePicker: UIViewControllerRepresentable {
    let file: URL
    let onEnd: (_ saved: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onEnd: (Bool) -> Void
        init(_ onEnd: @escaping (Bool) -> Void) { self.onEnd = onEnd }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onEnd(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onEnd(false) }
    }
}

/// The button stays in view below the list, however long that gets.
struct RestoreSheet: View {
    let pending: BackupModel.Pending
    let model: BackupModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This replaces everything on this iPad. What is here now is erased, not merged, and it can’t be undone. The backup doesn’t hold your ChatGPT sign-in, so your connection stays as it is.")
                }
                Section {
                    LabeledContent("Latest activity in the backup") { date(pending.backup.summary) }
                    LabeledContent("Latest activity on this iPad") { date(pending.current) }
                }
                Section {
                    Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 12) {
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            Text("Backup")
                            Text("This iPad")
                        }
                        .font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                        row("Lessons logged", \.lessons)
                        row("Answers", \.answers)
                        row("Drawings rated", \.drawings)
                        row("Fact cards rated", \.ratings)
                        row("Exam mistakes logged", \.mistakes)
                        row("Practice exams with scores", \.scoredExams)
                        row("Imported score reports", \.reports)
                        row("Tutor messages", \.messages)
                    }
                } footer: {
                    if let note = BackupModel.unreadableNote(pending.backup.summary.unreadable, "in the backup") { Text(note) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button("Replace everything on this iPad", role: .destructive) { model.restore() }
                    .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 20).padding(.vertical, 8)
                    .background(.bar).overlay(alignment: .top) { Divider() }
            }
            .navigationTitle("Restore this backup?").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    @ViewBuilder private func date(_ summary: StudySummary) -> some View {
        if let latest = summary.latestActivity {
            Text(latest.instant, format: .dateTime.year().month().day().hour().minute())
        } else {
            Text("None")
        }
    }

    private func row(_ title: String, _ count: KeyPath<StudySummary, Int>) -> some View {
        let (backup, current) = (pending.backup.summary[keyPath: count], pending.current[keyPath: count])
        return GridRow {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("\(title): \(backup) in the backup, \(current) on this iPad")
            Text(backup.formatted()).monospacedDigit().accessibilityHidden(true)
            Text(current.formatted()).monospacedDigit().foregroundStyle(Color.quiet).accessibilityHidden(true)
        }
    }
}
