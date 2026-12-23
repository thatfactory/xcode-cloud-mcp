import Foundation

/// Recognizes Swift Testing and XCTest failures in extracted artifact text.
struct LogSummary {
    private var errors = 0
    private var warnings = 0
    private var highlights: [String] = []
    private var names: [String] = []
    private var failures: [String: JSON] = [:]
    private var count = 0

    init(_ texts: [String]) {
        count = texts.count
        for text in texts {
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (index, line) in lines.enumerated() {
                let current = String(line.prefix(4096)).trimmingCharacters(in: .whitespaces)
                let next =
                    index + 1 < lines.count
                    ? String(lines[index + 1].prefix(4096)).trimmingCharacters(in: .whitespaces) : ""
                record(current, next)
                if current.contains(/(?i)error:|fatal error|failed\b|test case .* failed|uncaught/) {
                    errors += 1
                } else if current.contains(/(?i)warning:/) {
                    warnings += 1
                } else {
                    continue
                }
                if highlights.count < 20 && !highlights.contains(current) { highlights.append(current) }
            }
        }
    }

    /// Prioritizes failures with messages while limiting highlights and inline excerpts.
    func report(_ maximum: Int) -> JSON {
        let tests = names.compactMap { failures[$0] }
        let excerpt =
            names.map { name in
                if let message = failures[name]?["message"].text { return name + ": " + message }
                return name
            } + highlights
        return [
            "summary": [
                "parsedArtifactCount": .int(count), "errorHighlightCount": .int(errors),
                "warningHighlightCount": .int(warnings),
            ],
            "highlights": .array(highlights.map(JSON.string)),
            "failedTests": .array(tests.sorted { $0["message"] != .null && $1["message"] == .null }),
            "excerpt": .string(String(excerpt.joined(separator: "\n").prefix(max(500, min(maximum, 4000))))),
        ]
    }

    /// Pairs a failure marker with a matching assertion or the next useful line.
    private mutating func record(_ line: String, _ next: String) {
        let name: String
        var message: String?
        if let match = line.firstMatch(of: /(?i)([A-Za-z0-9_]+\(.*\)) failed with:?$/) {
            name = String(match.1)
            if !next.isEmpty && !next.hasPrefix("Test Case ") && !next.hasPrefix("===== ") { message = next }
        } else if let match = line.firstMatch(of: /(?i)Test ([A-Za-z0-9_]+\(.*\)) recorded an issue .*?: (.+)$/) {
            name = String(match.1)
            message = String(match.2)
        } else if let match = line.firstMatch(of: /(?i)Test Case .*?([A-Za-z0-9_]+)\]' failed/) {
            name = String(match.1) + "()"
            if next.contains(/(?i)expectation failed|assert|error:/) { message = next }
        } else {
            return
        }
        if failures[name] == nil {
            guard names.count < 500 else { return }
            names.append(name)
            failures[name] = ["testName": .string(name)]
        }
        if let message { failures[name]?["message"] = .string(message) }
    }
}
