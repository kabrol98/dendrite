import Foundation

/// The stage a request or sign-in reached. The raw value is what the diagnostic log prints.
public enum Step: String, Sendable {
    case app, discovery, registration, callback, storage, refresh, models, stream, revoke
    case tokenExchange = "token-exchange"
    case idToken = "id-token"
    case scopes
}

/// Text that is safe to put in the log because its shape was checked. It cannot be built from arbitrary text.
public struct SafeText: Equatable, Sendable, CustomStringConvertible {
    public let description: String
    private init(_ text: String) { description = text }

    /// A machine-readable code such as `invalid_grant`. Anything that could be a token, name or email is replaced.
    public static func code(_ raw: String?) -> SafeText? {
        guard let raw else { return nil }
        let words = raw.split(separator: "_", omittingEmptySubsequences: false)
        let safe = raw.utf8.count <= 64 && !words.isEmpty && words.allSatisfy { word in
            let letters = word.utf8.allSatisfy { (97...122).contains($0) }
            let short = word.utf8.count <= 3 && word.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
            return !word.isEmpty && ((letters && word.utf8.count <= 20) || short)
        }
        return SafeText(safe ? raw : "unrecognized")
    }

    /// Only the top-level name of a field this app sends.
    public static func param(_ raw: String?) -> SafeText? {
        guard let raw else { return nil }
        let field = raw.prefix { $0.isASCII && $0.isLetter }
        return SafeText(["model", "input", "text", "store", "stream", "instructions", "tools", "tool", "include", "reasoning"].contains(String(field)) ? String(field) : "unrecognized")
    }

    public static func requestID(_ raw: String?) -> SafeText? {
        guard let raw else { return nil }
        let hex = raw.hasPrefix("req_") ? raw.dropFirst(4) : raw[...]
        let safe = (16...40).contains(hex.count) && hex.allSatisfy { $0.isASCII && ($0.isHexDigit || $0 == "-") }
        return SafeText(safe ? raw : "unrecognized")
    }

    /// Public model names only. A custom name could contain account details.
    public static func model(_ raw: String) -> SafeText {
        let safe = raw.hasPrefix("gpt-") && raw.count <= 32
            && raw.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-" || $0 == ".") }
        return SafeText(safe ? raw : "unrecognized")
    }
}

/// The parts of a provider error that are safe to keep. Message text is dropped.
public struct ProviderError: Equatable, Sendable {
    public var status: Int?
    public var code: SafeText?
    public var param: SafeText?
    public var requestID: SafeText?
    /// Exact code for decisions in code. Never log or show it.
    public var rawCode: String?

    public init(status: Int?, rawCode: String?, param: String? = nil, requestID: String? = nil) {
        self.status = status
        self.rawCode = rawCode
        code = .code(rawCode)
        self.param = .param(param)
        self.requestID = .requestID(requestID)
    }

    /// Accepts OAuth `{"error": "code"}`, API `{"error": {"code": ...}}` and `{"detail": ...}` bodies.
    public init(response: HTTPURLResponse, body: Data) {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let object = json?["error"] as? [String: Any] ?? json?["detail"] as? [String: Any]
        self.init(status: response.statusCode,
                  rawCode: json?["error"] as? String ?? object?["code"] as? String ?? object?["type"] as? String,
                  param: object?["param"] as? String,
                  requestID: response.requestID)
    }
}

extension HTTPURLResponse {
    public var requestID: String? { value(forHTTPHeaderField: "openai-request-id") ?? value(forHTTPHeaderField: "x-request-id") }
}

public struct Failure: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case userCancelled, listenerStopped, listenerUnavailable, browserUnavailable
        case missingState, wrongState, wrongIssuer, invalidCallback, missingClientID, wrongClientID
        case denied(ProviderError)
        case badSignature, unknownKey, badTokenFormat, wrongTokenIssuer, wrongAudience, expired, wrongNonce, missingSubject
        case wrongAccount, noPlanAccess, notSignedIn, revoked
        case storage(Int)
        case provider(ProviderError)
        case network(Int)
        case malformed, interrupted, refused, busy, noSuitableModel
        case incomplete(SafeText?)
    }
    public let step: Step
    public let kind: Kind

    public init(_ step: Step, _ kind: Kind) {
        self.step = step
        self.kind = kind
    }

    public var logNote: StaticString {
        switch kind {
        case .userCancelled: "sheet closed before any callback; listener was still answering"
        case .listenerStopped: "callback listener stopped answering"
        case .listenerUnavailable: "callback listener could not start"
        case .browserUnavailable: "sign-in sheet could not open"
        case .missingState: "callback had no state"
        case .wrongState: "callback state did not match"
        case .wrongIssuer: "callback issuer did not match"
        case .invalidCallback: "callback had no code or repeated a parameter"
        case .missingClientID: "callback had no issued client ID"
        case .wrongClientID: "callback client ID differs from the saved one"
        case .denied: "authorization returned an error"
        case .badSignature: "signature is not valid"
        case .unknownKey: "signing key is not published"
        case .badTokenFormat: "token format or algorithm is not accepted"
        case .wrongTokenIssuer: "issuer did not match"
        case .wrongAudience: "audience did not match"
        case .expired: "expired; check the iPad clock"
        case .wrongNonce: "nonce did not match"
        case .missingSubject: "subject missing"
        case .wrongAccount: "a different account signed in; saved access unchanged"
        case .noPlanAccess: "plan usage not granted"
        case .notSignedIn: "not signed in"
        case .revoked: "access ended; stored tokens cleared"
        case .storage: "Keychain error"
        case .provider: "provider returned an error"
        case .network: "network error"
        case .malformed: "response was not in the documented format"
        case .interrupted: "ended before response.completed"
        case .refused: "model refused"
        case .busy: "another request was running"
        case .noSuitableModel: "no listed model is good enough for this"
        case .incomplete: "response.incomplete"
        }
    }

    public var providerError: ProviderError? {
        switch kind {
        case .provider(let error), .denied(let error): error
        case .incomplete(let reason): reason.map { ProviderError(status: nil, rawCode: $0.description) }
        default: nil
        }
    }

    /// What to tell the user. Contains no provider text.
    public var message: String {
        switch kind {
        case .userCancelled: return "Sign-in was closed before it finished. Nothing was saved from this attempt. If the page showed an error, note it, then try again."
        case .listenerStopped: return "The app stopped listening for the sign-in result, usually because it was in the background too long. Tap to sign in again."
        case .listenerUnavailable, .browserUnavailable: return "The sign-in sheet could not start. Try again."
        case .missingState, .wrongState, .wrongIssuer, .invalidCallback, .wrongClientID: return "The sign-in result failed a safety check and was rejected. Try again."
        case .missingClientID: return "Registration did not finish: no client ID was returned."
        case .denied(let error) where error.rawCode == "access_denied": return "Permission was declined. You can try again."
        case .denied: return "The sign-in page returned an error."
        case .badSignature, .unknownKey, .badTokenFormat, .wrongTokenIssuer, .wrongAudience, .wrongNonce, .missingSubject: return "The identity token failed verification. Nothing was saved."
        case .expired: return "The identity token has expired. Check the iPad's date and time, then try again."
        case .wrongAccount: return "A different ChatGPT account signed in. The saved account was left unchanged."
        case .noPlanAccess: return "Signed in, but ChatGPT plan use was not granted."
        case .notSignedIn: return "Sign in first."
        case .revoked: return "Access was revoked or has expired. Stored tokens were cleared. Sign in again."
        case .storage: return "The Keychain could not be read or written. Unlock the iPad and try again."
        case .network(let code) where code == URLError.notConnectedToInternet.rawValue: return "The iPad is offline. Nothing was retried."
        case .network: return "The network request failed. Nothing was retried."
        case .malformed: return "The response was not in the documented format."
        case .interrupted: return "The response stopped early, so it is incomplete. Nothing was retried."
        case .refused: return "The model declined to answer."
        case .busy: return "Another request is still running. Try again when it finishes."
        case .noSuitableModel: return "None of the models your ChatGPT plan offers here can do this."
        case .incomplete: return "The provider ended the response before it was complete."
        case .provider(let error):
            switch error.rawCode {
            case "subscription_sharing_usage_limit_exceeded": return "A plan or app usage limit was reached. Check Manage usage. There is no paid fallback."
            case "subscription_sharing_user_not_eligible": return "ChatGPT plan use is not available for this account."
            case "subscription_sharing_unsupported_capability": return "This request type or model is not supported with plan usage."
            default: return "The provider returned an error" + (error.status.map { " (HTTP \($0))" } ?? "") + ". Nothing was retried."
            }
        }
    }
}
