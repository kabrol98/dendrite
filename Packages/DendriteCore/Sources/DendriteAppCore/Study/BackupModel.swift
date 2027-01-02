import DendriteCore
import DendriteStoreSQLite
import Foundation
import Observation

/// A finished backup waiting to be saved. Its private copy is deleted once nothing holds it.
public struct BackupDocument: Identifiable, Sendable {
    public let folder: TemporaryFolder
    public let url: URL

    public init(folder: TemporaryFolder, name: String) {
        self.folder = folder
        url = folder.url.appending(path: name)
    }

    public var id: URL { url }
}

/// Saving a backup, and checking one before it replaces everything.
@MainActor @Observable
public final class BackupModel {
    public enum Work: String { case saving = "Preparing the backup", checking = "Checking the backup" }
    public struct Pending: Identifiable, Sendable {
        public let id = UUID()
        public let backup: StudyBackup
        /// What it would replace.
        public let current: StudySummary

        public init(backup: StudyBackup, current: StudySummary) {
            self.backup = backup
            self.current = current
        }
    }

    /// Emptied when the app opens, in case it was closed partway.
    public nonisolated static let workFolder = URL.temporaryDirectory.appending(path: "Backups")

    private let study: StudyModel
    private let folder: URL
    public private(set) var work: Work?
    public private(set) var notice: String?
    public static let savedNotice = "Backup saved. Keep a copy somewhere other than this iPad."
    public var didSave: Bool { notice == Self.savedNotice }
    /// Study session, fact card and exam mistake records on this iPad, its exam scores and its imported reports, that this version cannot read.
    public private(set) var unreadable = 0
    public var document: BackupDocument?
    public var pending: Pending?

    public init(study: StudyModel, folder: URL = workFolder) {
        self.study = study
        self.folder = folder
    }

    public func countUnreadable() { unreadable = (try? unreadableScores(study.store) + study.store.bank().unreadable + study.store.facts().unreadable + study.store.mistakeLog().unreadable + study.store.passages().unreadable) ?? 0 }

    /// One each while the practice exam scores or the imported reports can't be read.
    private func unreadableScores(_ store: any StudyStore) throws -> Int {
        try (store.setting(ExamScores.key).map { (try? ExamScores($0)) == nil ? 1 : 0 } ?? 0) + (store.setting(ExamReports.key).map { (try? ExamReports($0)) == nil ? 1 : 0 } ?? 0)
    }

    /// `nil` when there is nothing to say.
    public static func unreadableNote(_ count: Int, _ place: String) -> String? {
        if count == 0 { return nil }
        return "This version of Dendrite can’t read \(count) study \(count == 1 ? "record" : "records") \(place). "
            + "\(count == 1 ? "It’s" : "They’re") kept, but not shown. Everything else works as usual."
    }

    // MARK: Saving

    public func prepare() async {
        guard work == nil, let store = study.store as? SQLiteStudyStore else { return }
        (work, notice) = (.saving, nil)
        defer { work = nil }
        let (parent, name) = (folder, "Dendrite \(study.now().localDay).dendritebackup")
        do {
            document = try await Task.detached {
                let document = BackupDocument(folder: try TemporaryFolder(in: parent), name: name)
                try store.writeBackup(to: document.url)
                return document
            }.value
        } catch {
            notice = "The backup could not be made. Check that the iPad has free storage, then try again."
        }
    }

    public func finishSaving(saved: Bool) {
        document = nil
        notice = saved ? Self.savedNotice : nil
    }

    // MARK: Restoring

    /// Checks a private copy of the file and asks before anything changes.
    public func open(_ result: Result<URL, any Error>) async {
        guard work == nil, let store = study.store as? SQLiteStudyStore else { return }
        (work, notice) = (.checking, nil)
        defer { work = nil }
        let parent = folder
        do {
            let url = try result.get()
            pending = try await Task.detached {
                Pending(backup: try Self.read(url, in: parent), current: try store.summary())
            }.value
        } catch {
            notice = Self.message(for: error)
        }
    }

    nonisolated private static func read(_ url: URL, in parent: URL) throws -> StudyBackup {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        // Coordination downloads a file that is still in the cloud.
        var result: Result<StudyBackup, any Error>?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { url in
            result = Result { try StudyBackup(reading: url, in: parent) }
        }
        guard let result else { throw BackupError.unavailable }
        return try result.get()
    }

    public func restore() {
        guard let pending else { return }
        self.pending = nil
        do { try study.restore(pending.backup) } catch { notice = Self.message(for: error) }
        countUnreadable()
    }

    /// Shown after a restore. Someone moving from another copy of the app has to connect again.
    public static func restoredMessage(isConnected: Bool, allowsPlan: Bool = true) -> String {
        "Everything on this iPad now comes from the backup."
            + (isConnected ? allowsPlan ? "" : " To ask your tutor, tap Allow plan use in Profile." : " Your ChatGPT sign-in isn’t part of a backup. To ask your tutor, connect ChatGPT in Profile.")
    }

    public static func message(for error: any Error) -> String {
        let reason = switch error as? BackupError {
        case .newerVersion: "This backup was made by a newer version of Dendrite. Update Dendrite in TestFlight, then try again."
        case .damaged: "This isn’t a complete Dendrite backup. The file may be damaged or of another kind."
        case .tooLarge: "This file is too large to be a Dendrite backup."
        case .unavailable: "The file could not be opened. Check that it has downloaded and that the iPad has free storage, then try again."
        case nil: "The backup could not be restored. Check that the iPad has free storage, then try again."
        }
        return reason + " Nothing on this iPad changed."
    }
}
