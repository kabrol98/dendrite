import Foundation

/// The copyable log. Notes are compile-time text and values are numbers or `SafeText`,
/// so a token, code, URL, name or response body cannot be passed in by mistake.
final class DiagnosticLog: @unchecked Sendable {
    enum Outcome: String { case ok = "OK", fail = "FAIL", info = "INFO", cancelled = "CANCELLED" }

    private let lock = NSLock()
    private var lines: [String]
    private let defaults: UserDefaults?
    /// Set once, before anything is recorded.
    var onChange: (@Sendable () -> Void)?
    private static let key = "diagnostic-log"
    private static let limit = 400

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        lines = defaults?.stringArray(forKey: Self.key) ?? []
    }

    var text: String { lock.withLock { lines.joined(separator: "\n") } }

    func record(_ mode: Mode, _ step: Step, _ outcome: Outcome, _ note: StaticString,
                status: Int? = nil, count: Int? = nil, detail: SafeText? = nil, error: ProviderError? = nil) {
        var line = "\(Date.now.formatted(.iso8601)) \(mode.rawValue.uppercased()) \(step.rawValue) \(outcome.rawValue): \(note)"
        if let status = status ?? error?.status { line += " http=\(status)" }
        if let count { line += " n=\(count)" }
        if let detail { line += " value=\(detail)" }
        if let code = error?.code { line += " code=\(code)" }
        if let param = error?.param { line += " param=\(param)" }
        if let id = error?.requestID { line += " request=\(id)" }
        append(line)
    }

    func record(_ mode: Mode, _ failure: Failure) {
        var number: Int?
        switch failure.kind {
        case .network(let code), .storage(let code): number = code
        default: break
        }
        record(mode, failure.step, failure.kind == .userCancelled ? .cancelled : .fail, failure.logNote,
               count: number, error: failure.providerError)
    }

    func clear() { lock.withLock { lines = []; defaults?.removeObject(forKey: Self.key) } }

    private func append(_ line: String) {
        lock.withLock {
            lines = (lines + [line]).suffix(Self.limit)
            defaults?.set(lines, forKey: Self.key)
        }
        onChange?()
    }
}

enum Mode: String, CaseIterable, Identifiable, Sendable {
    case mock = "Mock", live = "Live"
    var id: Self { self }
}

/// A log bound to one mode.
struct StepLog: Sendable {
    let log: DiagnosticLog
    let mode: Mode
    func ok(_ step: Step, _ note: StaticString, status: Int? = nil, count: Int? = nil, detail: SafeText? = nil) {
        log.record(mode, step, .ok, note, status: status, count: count, detail: detail)
    }
    func info(_ step: Step, _ note: StaticString, count: Int? = nil, detail: SafeText? = nil) {
        log.record(mode, step, .info, note, count: count, detail: detail)
    }
    func fail(_ failure: Failure) { log.record(mode, failure) }
    func cancelled(_ step: Step) { log.record(mode, step, .cancelled, "stopped by the user") }
}
