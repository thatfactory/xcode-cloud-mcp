import CryptoKit
import Foundation

/// Serializes short-lived ES256 token creation and renewal.
actor TokenProvider {
    let credentials: Credentials
    private var cached: (value: String, expiry: Int)?
    init(_ credentials: Credentials) { self.credentials = credentials }

    /// Returns a cached token until the last minute of its twenty-minute lifetime.
    func token(now: Date = .now) throws -> String {
        let issued = Int(now.timeIntervalSince1970)
        if let cached, cached.expiry > issued + 60 { return cached.value }
        let header: JSON = ["alg": "ES256", "kid": .string(credentials.keyID), "typ": "JWT"]
        let claims: JSON = [
            "iss": .string(credentials.issuer), "iat": .int(issued), "exp": .int(issued + 1200),
            "aud": "appstoreconnect-v1",
        ]
        let payload = try [header, claims].map { try base64URL(JSONEncoder().encode($0)) }.joined(separator: ".")
        do {
            let key = try P256.Signing.PrivateKey(pemRepresentation: credentials.privateKey)
            let signature = try key.signature(for: Data(payload.utf8))
            let value = payload + "." + base64URL(signature.rawRepresentation)
            cached = (value, issued + 1200)
            return value
        } catch { throw Failure("Cannot sign an App Store Connect request. Check the API private key.") }
    }

    /// Encodes JWT segments without padding or non-URL alphabet characters.
    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
