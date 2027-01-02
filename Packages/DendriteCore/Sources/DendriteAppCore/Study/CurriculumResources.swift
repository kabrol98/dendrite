import Foundation

/// Where bundled curriculum JSON files live.
///
/// In the iOS app, curriculum files ship inside `Bundle.main` (with `cards/*.json` flattened at the bundle root, and
/// `questions`, `passages`, `lessons`, `ideas`, `worked-mistakes` and `teach` as subdirectories). On macOS (`swift test` and `DendriteEval`),
/// files can be loaded directly from a `curriculum/` directory on disk.
public enum CurriculumResources {
    public enum Source: Sendable, Equatable {
        case bundle(Bundle)
        case directory(URL)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _default: Source = .bundle(.main)

    /// Default source used when a loader does not receive an explicit one.
    public static var `default`: Source {
        get { lock.withLock { _default } }
        set { lock.withLock { _default = newValue } }
    }

    /// Resolves `.bundle(.main)` to the repository `curriculum/` folder on macOS when running outside an app bundle.
    private static func resolved(_ source: Source) -> Source {
        #if os(macOS)
        if case .bundle(let bundle) = source, bundle == .main,
           bundle.url(forResource: "syllabus", withExtension: "json") == nil,
           let folder = discoverDirectory() {
            return .directory(folder)
        }
        #endif
        return source
    }

    #if os(macOS)
    /// Finds a `curriculum/` directory containing `syllabus.json` from `DENDRITE_CURRICULUM_DIR`, ancestors of cwd,
    /// or the package source tree. Compiled only on macOS.
    public static func discoverDirectory() -> URL? {
        let fm = FileManager.default
        if let configured = ProcessInfo.processInfo.environment["DENDRITE_CURRICULUM_DIR"], !configured.isEmpty {
            let url = URL(filePath: configured).standardized
            if fm.fileExists(atPath: url.appending(path: "syllabus.json").path(percentEncoded: false)) { return url }
        }
        var dir = URL(filePath: fm.currentDirectoryPath).standardized
        for _ in 0..<6 {
            let candidate = dir.appending(path: "curriculum")
            if fm.fileExists(atPath: candidate.appending(path: "syllabus.json").path(percentEncoded: false)) { return candidate }
            if fm.fileExists(atPath: dir.appending(path: "syllabus.json").path(percentEncoded: false)) { return dir }
            let parent = dir.deletingLastPathComponent()
            if parent == dir { break }
            dir = parent
        }
        let repoCandidate = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .appending(path: "../../../../../curriculum")
            .standardized
        if fm.fileExists(atPath: repoCandidate.appending(path: "syllabus.json").path(percentEncoded: false)) {
            return repoCandidate
        }
        return nil
    }
    #endif

    /// URL for a single resource file, checking `cards/` as well when reading JSON from a `curriculum/` directory.
    public static func url(
        forResource name: String,
        withExtension ext: String = "json",
        subdirectory: String? = nil,
        from source: Source = CurriculumResources.default
    ) -> URL? {
        switch resolved(source) {
        case .bundle(let bundle):
            return bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
        case .directory(let root):
            let fm = FileManager.default
            let filename = ext.isEmpty ? name : "\(name).\(ext)"
            if let subdirectory {
                let candidate = root.appending(path: subdirectory).appending(path: filename)
                return fm.fileExists(atPath: candidate.path(percentEncoded: false)) ? candidate : nil
            }
            let direct = root.appending(path: filename)
            if fm.fileExists(atPath: direct.path(percentEncoded: false)) { return direct }
            if ext == "json" {
                let card = root.appending(path: "cards").appending(path: filename)
                if fm.fileExists(atPath: card.path(percentEncoded: false)) { return card }
            }
            return nil
        }
    }

    /// Reads one JSON resource file.
    public static func data(
        named name: String,
        subdirectory: String? = nil,
        from source: Source = CurriculumResources.default
    ) throws -> Data {
        guard let url = url(forResource: name, withExtension: "json", subdirectory: subdirectory, from: source) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    /// Sorted URLs of all `.json` files in a subdirectory (`questions`, `passages`, `lessons`, `ideas`).
    public static func urls(
        in subdirectory: String,
        from source: Source = CurriculumResources.default
    ) -> [URL] {
        let urls: [URL]
        switch resolved(source) {
        case .bundle(let bundle):
            urls = bundle.urls(forResourcesWithExtension: "json", subdirectory: subdirectory) ?? []
        case .directory(let root):
            let folder = root.appending(path: subdirectory)
            let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            urls = contents.filter { $0.pathExtension == "json" }
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
