import Foundation
import Network

/// Minimal HTTP/1.1 listener bound to 127.0.0.1. All callbacks run on the main queue.
/// It never restarts itself: if iPadOS kills it, the test must show that.
final class LoopbackServer {
    struct Request {
        let method: String
        let path: String
        let query: [String: String]
    }

    struct Response {
        var status = "200 OK"
        var html: String
    }

    var onState: ((NWListener.State) -> Void)?
    /// Return the response and an optional action to run once the browser has been answered.
    var onRequest: ((Request) -> (Response, ((NWError?) -> Void)?))?
    var onConnectionProblem: ((String) -> Void)?

    private let listener: NWListener
    var port: UInt16? { listener.port?.rawValue }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.stateUpdateHandler = { [weak self] in self?.onState?($0) }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            self?.receive(on: connection, buffer: Data())
        }
        listener.start(queue: .main)
    }

    func stop() { listener.cancel() }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(to: buffer[..<end.lowerBound], on: connection)
            } else if let error {
                self.onConnectionProblem?("connection failed before a full request: \(error)")
                connection.cancel()
            } else if isComplete || buffer.count > 65_536 {
                // Browsers open spare connections and close them unused; only report partial data.
                if !buffer.isEmpty { self.onConnectionProblem?("incomplete request (\(buffer.count) bytes)") }
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: Data, on connection: NWConnection) {
        let line = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")[0].split(separator: " ")
        guard line.count == 3, let url = URLComponents(string: String(line[1])) else {
            onConnectionProblem?("malformed request line")
            return connection.cancel()
        }
        let query = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let request = Request(method: String(line[0]), path: url.path, query: query)
        let (response, afterSend) = onRequest?(request) ?? (Response(status: "503 Service Unavailable", html: ""), nil)
        let body = Data(response.html.utf8)
        let header = "HTTP/1.1 \(response.status)\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { error in
            afterSend?(error)
            // Let the browser close first; tidy up if it does not.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
        })
    }

    /// Connects to `port` as a client would. Calls back once with nil on success, or the reason it failed.
    static func probe(port: UInt16, completion: @escaping (String?) -> Void) {
        let connection = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        var done = false
        func finish(_ failure: String?) {
            guard !done else { return }
            done = true
            connection.cancel()
            completion(failure)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: Data("GET /probe HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8),
                                completion: .contentProcessed { if let error = $0 { finish("\(error)") } })
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, error in
                    let ok = data.map { String(decoding: $0, as: UTF8.self).hasPrefix("HTTP/1.1 200") } ?? false
                    finish(ok ? nil : "no valid answer (\(error.map { "\($0)" } ?? "connection closed"))")
                }
            case .waiting(let error), .failed(let error): finish("\(error)")
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish("no answer within 3 s") }
    }
}
