import Foundation
import Network
import Observation

/// Whether the iPad has a network. Only sending a message to the tutor needs one.
@MainActor @Observable
public final class Connectivity {
    public private(set) var isOffline: Bool
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var isStarted = false

    public init(isOffline: Bool = false) { self.isOffline = isOffline }

    /// Reads the state of the iPad's own connection. It sends nothing.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-offline") { isOffline = true; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let isOffline = path.status != .satisfied
            Task { @MainActor in self?.isOffline = isOffline }
        }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}
