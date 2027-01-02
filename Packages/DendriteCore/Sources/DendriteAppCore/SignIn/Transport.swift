import Foundation

/// The only way the app reaches a provider. Tests and demos inject a fake.
public protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (HTTPURLResponse, Data)
    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>)
}

/// Live transport. Refuses hosts other than OpenAI's two, and refuses redirects so a bearer token cannot be forwarded.
public final class URLSessionTransport: NSObject, Transport, URLSessionTaskDelegate {
    public static let hosts: Set<String> = ["auth.openai.com", "api.openai.com"]
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 120
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (HTTPURLResponse, Data) {
        try check(request)
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (response, data)
    }

    public func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        try check(request)
        let (bytes, response) = try await session.bytes(for: request, delegate: self)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let lines = AsyncThrowingStream<Data, any Error> { continuation in
            let reader = Task {
                do {
                    // AsyncBytes.lines drops blank lines, which separate server-sent events.
                    var line = Data()
                    for try await byte in bytes {
                        line.append(byte)
                        if byte == UInt8(ascii: "\n") { continuation.yield(line); line = Data() }
                    }
                    if !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in reader.cancel(); bytes.task.cancel() }
        }
        return (response, lines)
    }

    private func check(_ request: URLRequest) throws {
        guard request.url?.scheme == "https", let host = request.url?.host(), Self.hosts.contains(host) else { throw URLError(.unsupportedURL) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

extension Transport {
    /// Sends once and turns any problem into a `Failure` for `step`.
    public func send(_ request: URLRequest, step: Step) async throws -> (HTTPURLResponse, Data) {
        let (response, body) = try await mappingNetworkErrors(step) { try await send(request) }
        guard response.statusCode == 200 else { throw Failure(step, .provider(ProviderError(response: response, body: body))) }
        return (response, body)
    }
}

public func mappingNetworkErrors<T>(_ step: Step, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T) async throws -> T {
    do { return try await work() } catch let error as URLError {
        if error.code == .cancelled { throw CancellationError() }
        throw Failure(step, .network(error.errorCode))
    }
}

/// Splits a byte stream into server-sent event data.
public struct SSEParser {
    private var line = Data()
    private var data: [String] = []

    public mutating func feed(_ chunk: Data) -> [String] {
        var events: [String] = []
        for byte in chunk {
            guard byte == UInt8(ascii: "\n") else { line.append(byte); continue }
            if line.last == UInt8(ascii: "\r") { line.removeLast() }
            let text = String(decoding: line, as: UTF8.self)
            line.removeAll()
            if text.isEmpty {
                if !data.isEmpty { events.append(data.joined(separator: "\n")) }
                data = []
            } else if text.hasPrefix("data:") {
                let value = text.dropFirst(5)
                data.append(String(value.hasPrefix(" ") ? value.dropFirst() : value))
            }
        }
        return events
    }
}

public enum Encoding {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func form(_ fields: [(String, String)]) -> String {
        fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }
    private static func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved)! }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func dataFromBase64URL(_ text: some StringProtocol) -> Data? {
        guard !text.contains(where: { "+/=".contains($0) }) else { return nil }
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}
