import CryptoKit
import Foundation
import Testing

@testable import XcodeCloudMCP

/// Exercises configuration and token handling using freshly generated keys.
struct AuthenticationTests {
    /// Checks primary key precedence, quoted multiline input and missing credentials.
    @Test func aliasesAndEnvironmentFile() throws {
        let env = [
            "APP_STORE_KEY_ID": "alias", "APP_STORE_ISSUER_ID": "issuer", "APP_STORE_PRIVATE_KEY": "\"line1\\nline2\"",
        ]
        let credentials = try Credentials(environment: env)
        #expect(credentials.keyID == "alias")
        #expect(credentials.issuer == "issuer")
        #expect(credentials.privateKey == "line1\nline2")
        let primary = try Credentials(
            environment: env,
            dotenv:
                "export APPSTORE_CONNECT_API_KEY_ID='preferred' # example\nAPPSTORE_CONNECT_API_KEY_CONTENT=\"abc\ndef\""
        )
        #expect(primary.keyID == "preferred")
        #expect(primary.privateKey == "abc\ndef")
        #expect(throws: Failure.self) { try Credentials(environment: [:]) }
    }

    /// Verifies the raw signature and renewal threshold against a synthetic clock.
    @Test func jwtUsesRawES256AndRotates() async throws {
        let key = P256.Signing.PrivateKey()
        let credentials = try Credentials(environment: [
            "APPSTORE_CONNECT_API_KEY_ID": "key", "APPSTORE_CONNECT_API_ISSUER_ID": "issuer",
            "APPSTORE_CONNECT_API_KEY_CONTENT": key.pemRepresentation,
        ])
        let provider = TokenProvider(credentials)
        let token = try await provider.token(now: Date(timeIntervalSince1970: 100))
        let parts = token.split(separator: ".")
        try #require(parts.count == 3)
        /// Converts one unpadded JWT segment back to bytes for independent inspection.
        func decode(_ value: Substring) throws -> Data {
            var padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while !padded.count.isMultiple(of: 4) { padded += "=" }
            return try #require(Data(base64Encoded: padded))
        }
        let header = try JSONDecoder().decode(JSON.self, from: decode(parts[0]))
        let claims = try JSONDecoder().decode(JSON.self, from: decode(parts[1]))
        #expect(header == ["alg": "ES256", "kid": "key", "typ": "JWT"])
        #expect(claims == ["iss": "issuer", "iat": 100, "exp": 1300, "aud": "appstoreconnect-v1"])
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2]))
        #expect(key.publicKey.isValidSignature(signature, for: Data(parts.prefix(2).joined(separator: ".").utf8)))
        #expect(try await provider.token(now: Date(timeIntervalSince1970: 1239)) == token)
        #expect(try await provider.token(now: Date(timeIntervalSince1970: 1240)) != token)
    }
}
