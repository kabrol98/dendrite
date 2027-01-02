import Foundation
import Network

/// Minimal HTTP listener bound to 127.0.0.1. It never restarts itself; the caller must notice if it dies.
@MainActor
public final class LoopbackServer {
    public struct Response {
        public var status = "200 OK"
        public var html = ""
        public var location: String?
    }
    public typealias Handler = (_ path: String, _ query: [URLQueryItem]) -> (Response, afterSend: (() -> Void)?)

    public var onReady: ((UInt16) -> Void)?
    /// Called if the listener fails or closes without `stop()`.
    public var onDeath: (() -> Void)?
    public var handler: Handler?

    private let listener: NWListener
    private var stopped = false
    public static let alivePath = "/alive"

    public init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    public func start() {
        listener.stateUpdateHandler = { @Sendable [weak self] state in
            MainActor.assumeIsolated { self?.changed(state) }
        }
        listener.newConnectionHandler = { @Sendable [weak self] connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { self?.receive(on: connection, buffer: Data()) }
        }
        listener.start(queue: .main)
    }

    public func stop() {
        stopped = true
        listener.cancel()
    }

    /// Test hook: closes the listener the way the system would.
    public func simulateDeath() { listener.cancel() }

    private func changed(_ state: NWListener.State) {
        guard !stopped else { return }
        switch state {
        case .ready: if let port = listener.port?.rawValue { onReady?(port) }
        case .failed, .waiting, .cancelled: onDeath?()
        default: break
        }
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { @Sendable [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                let buffer = buffer + (data ?? Data())
                if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    self.respond(to: buffer[..<end.lowerBound], on: connection)
                } else if error != nil || isComplete || buffer.count > 65_536 {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            }
        }
    }

    private func respond(to head: Data, on connection: NWConnection) {
        let line = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")[0].split(separator: " ")
        var response = Response(status: "404 Not Found", html: "")
        var afterSend: (() -> Void)?
        if line.count == 3, line[0] == "GET", var url = URLComponents(string: String(line[1])) {
            // Form encoding writes a space as "+".
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
            if url.path == Self.alivePath {
                response = Response(html: "ok")
            } else if let result = handler?(url.path, url.queryItems ?? []) {
                (response, afterSend) = result
            }
        }
        let body = Data(response.html.utf8)
        let header = "HTTP/1.1 \(response.status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\n"
            + (response.location.map { "Location: \($0)\r\n" } ?? "") + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { @Sendable _ in
            // Let the browser close first; tidy up if it does not.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
        })
        afterSend?()
    }

    /// Sends a GET to a port on this iPad. Returns the status, or nil if the connection failed or nothing answered in time.
    /// Without a `timeout` it waits until the connection answers or fails.
    public static func get(port: UInt16, target: String, timeout: Duration? = .seconds(3)) async -> Int? {
        let connection = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { connection.cancel() }
        return await withCheckedContinuation { continuation in
            let answer = Once(continuation)
            connection.stateUpdateHandler = { @Sendable state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        connection.send(content: Data("GET \(target) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), completion: .idempotent)
                        connection.receive(minimumIncompleteLength: 12, maximumLength: 65_536) { @Sendable data, _, _, _ in
                            let words = data.map { String(decoding: $0.prefix(12), as: UTF8.self).split(separator: " ") } ?? []
                            MainActor.assumeIsolated { answer.finish(words.count == 2 ? Int(words[1]) : nil) }
                        }
                    case .waiting, .failed, .cancelled: answer.finish(nil)
                    default: break
                    }
                }
            }
            connection.start(queue: .main)
            guard let timeout else { return }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                answer.finish(nil)
            }
        }
    }

    @MainActor private final class Once {
        private var waiting: CheckedContinuation<Int?, Never>?
        init(_ waiting: CheckedContinuation<Int?, Never>) { self.waiting = waiting }
        func finish(_ status: Int?) {
            waiting?.resume(returning: status)
            waiting = nil
        }
    }

    public static func isAlive(port: UInt16, timeout: Duration = .seconds(3)) async -> Bool {
        // A second try covers a timer that ran out while the app was suspended.
        if await get(port: port, target: alivePath, timeout: timeout) == 200 { return true }
        return await get(port: port, target: alivePath, timeout: timeout) == 200
    }
}
