import DendriteCore
import Foundation
import Observation

/// Keeps the top-up record in its own small file on this iPad. It is in no backup, neither Dendrite's nor the iPad's,
/// so a new iPad starts with the switch off.
@MainActor @Observable
public final class TopUpLedger {
    public private(set) var record: TopUpRecord
    /// A result could not be saved. No batch starts until the app is opened again, because a limit that is not
    /// saved could be forgotten.
    public private(set) var isStuck = false
    /// `nil` keeps it in memory only.
    @ObservationIgnored private let file: URL?
    /// The file holds something older than `record`.
    @ObservationIgnored private var isBehind = false

    public init(file: URL? = nil) {
        self.file = file
        guard let file else { record = TopUpRecord(); return }
        do {
            record = try JSONDecoder().decode(TopUpRecord.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            record = TopUpRecord()
        } catch {
            (record, isBehind) = (.unreadable, true)
        }
    }

    public static func standard(in support: URL = .applicationSupportDirectory) -> TopUpLedger {
        var folder = support.appending(path: "TopUps")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Set on the folder, because each save replaces the file.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return TopUpLedger(file: folder.appending(path: "topups.json"))
    }

    /// Saves first, so a failure changes nothing.
    @discardableResult
    public func save(_ change: (inout TopUpRecord) -> Void) -> Bool {
        var updated = record
        change(&updated)
        guard updated != record || isBehind else { return true }
        do {
            let data = try JSONEncoder().encode(updated)
            #if os(macOS)
            let options: Data.WritingOptions = .atomic
            #else
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            #endif
            if let file { try data.write(to: file, options: options) }
        } catch { return false }
        (record, isBehind) = (updated, false)
        return true
    }

    /// For something that has already happened. It counts even if it cannot be saved, and every later save tries again.
    public func note(_ change: (inout TopUpRecord) -> Void) {
        guard !save(change) else { return }
        change(&record)
        (isStuck, isBehind) = (true, true)
    }
}
