import Foundation
import Security

public struct SigningKeys: Decodable, Sendable {
    public struct Key: Decodable, Sendable { public let kty: String; public let kid: String?; public let use: String?; public let alg: String?; public let n: String?; public let e: String? }
    public let keys: [Key]
}

/// Checks from OpenAI's website guide: RS256 signature against the published keys, issuer, audience, expiry, nonce, subject.
public struct IDTokenVerifier: Sendable {
    public let issuer: String
    public let clientID: String
    public let nonce: String
    /// The allowance used in OpenAI's examples.
    public static let leeway: TimeInterval = 5

    /// Returns the verified subject.
    public func verify(_ token: String, keys: SigningKeys, now: Date) throws -> String {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let header = Self.object(parts[0]), let signature = Encoding.dataFromBase64URL(parts[2]),
              header["alg"] as? String == "RS256", header["crit"] == nil,
              let kid = header["kid"] as? String, !kid.isEmpty else { throw Failure(.idToken, .badTokenFormat) }
        guard let key = keys.keys.first(where: { $0.kid == kid && $0.kty == "RSA" && ($0.use ?? "sig") == "sig" && ($0.alg ?? "RS256") == "RS256" }) else {
            throw Failure(.idToken, .unknownKey)
        }
        guard let publicKey = Self.publicKey(key),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil) else {
            throw Failure(.idToken, .badSignature)
        }

        guard let claims = Self.object(parts[1]), Self.number(claims["iat"]) != nil, let expiry = Self.number(claims["exp"]) else {
            throw Failure(.idToken, .badTokenFormat)
        }
        guard claims["iss"] as? String == issuer else { throw Failure(.idToken, .wrongTokenIssuer) }
        let audience = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
        guard audience.contains(clientID), audience.count == 1 || claims["azp"] as? String == clientID else {
            throw Failure(.idToken, .wrongAudience)
        }
        guard now.timeIntervalSince1970 < expiry + Self.leeway else { throw Failure(.idToken, .expired) }
        guard claims["nonce"] as? String == nonce else { throw Failure(.idToken, .wrongNonce) }
        if let sid = claims["sid"], (sid as? String)?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            throw Failure(.idToken, .badTokenFormat)
        }
        guard let subject = claims["sub"] as? String, !subject.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw Failure(.idToken, .missingSubject)
        }
        return subject
    }

    private static func object(_ part: Substring) -> [String: Any]? {
        Encoding.dataFromBase64URL(part).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// Builds the PKCS#1 `SEQUENCE { INTEGER n, INTEGER e }` that Security expects.
    private static func publicKey(_ key: SigningKeys.Key) -> SecKey? {
        guard let n = key.n.flatMap({ Encoding.dataFromBase64URL($0) }), let e = key.e.flatMap({ Encoding.dataFromBase64URL($0) }),
              n.count >= 256, !e.isEmpty else { return nil }
        let der = tag(0x30, integer(n) + integer(e))
        return SecKeyCreateWithData(der as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
    }
    private static func integer(_ bytes: Data) -> Data {
        let trimmed = Data(bytes.drop { $0 == 0 })
        return tag(0x02, (trimmed.first ?? 0x80) >= 0x80 ? Data([0]) + trimmed : trimmed)
    }
    private static func tag(_ tag: UInt8, _ content: Data) -> Data {
        let count = content.count
        let length: [UInt8] = count < 0x80 ? [UInt8(count)] : count < 0x100 ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 0xFF)]
        return Data([tag] + length) + content
    }
}
