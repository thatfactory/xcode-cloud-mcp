import Foundation

/// Resolves primary names before aliases without exposing parsed values in errors.
struct Credentials: Sendable {
    let keyID: String
    let issuer: String
    let privateKey: String

    init(environment: [String: String], dotenv: String = "") throws {
        var values = environment
        let lines = try NSRegularExpression(
            pattern:
                #"(?m)^[ \t]*(?:export[ \t]+)?([\w.-]+)[ \t]*(?:=|:[ \t]+)[ \t]*("(?:\\.|[^"\\])*"|'[^']*'|`[^`]*`|[^\r\n#]*)"#
        )
        for match in lines.matches(in: dotenv, range: NSRange(dotenv.startIndex..., in: dotenv)) {
            let name = (dotenv as NSString).substring(with: match.range(at: 1))
            if environment[name] == nil { values[name] = (dotenv as NSString).substring(with: match.range(at: 2)) }
        }
        let names = [
            ("APPSTORE_CONNECT_API_KEY_ID", "APP_STORE_KEY_ID"),
            ("APPSTORE_CONNECT_API_ISSUER_ID", "APP_STORE_ISSUER_ID"),
            ("APPSTORE_CONNECT_API_KEY_CONTENT", "APP_STORE_PRIVATE_KEY"),
        ]
        let resolved = names.map { primary, alias in
            (values[primary] ?? values[alias] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "'\"`"))
        }
        let missing = names.indices.filter { resolved[$0].isEmpty }.map { "\(names[$0].0) or \(names[$0].1)" }
        guard missing.isEmpty else {
            throw Failure("Missing required environment variables: " + missing.joined(separator: ", "))
        }
        keyID = resolved[0]
        issuer = resolved[1]
        privateKey = resolved[2].replacingOccurrences(of: "\\n", with: "\n")
    }

    /// Uses the host working directory unless an explicit environment file was selected.
    static func load() throws -> Self {
        let environment = ProcessInfo.processInfo.environment
        let path = environment["DOTENV_CONFIG_PATH"] ?? ".env"
        return try Self(environment: environment, dotenv: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
    }
}
