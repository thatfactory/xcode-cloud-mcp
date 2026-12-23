import AppLogger

/// Owns the package's unified logging identity and limits events to static descriptions.
enum Diagnostics {
    static let subsystem = "com.thatfactory.xcode-cloud-mcp"
    /// Prefixes each event with the documented package identity.
    static func format(_ message: StaticString) -> String { "☁️ \(message)" }
    /// Sends an outcome to unified logging without touching the stdio transport.
    static func event(_ message: StaticString, failed: Bool = false) {
        AppLogger(subsystem: subsystem, category: "server")
            .log(level: failed ? .error : .info, format(message), isPrivate: false)
    }
}
