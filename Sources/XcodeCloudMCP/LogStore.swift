import Foundation

/// Serializes ownership of per-run log directories across concurrent tool calls.
actor LogStore {
    /// Pairs returned file metadata with text used only during analysis.
    struct Saved {
        let directory: URL
        var files: [JSON] = []
        var texts: [String] = []
    }

    private let root: URL
    private var active = Set<String>()
    private let manager = FileManager.default

    /// Keep the same host-selected temporary directory across upgrades and rollback.
    static func temporaryBase(_ environment: [String: String]) -> URL {
        for key in ["TMPDIR", "TMP", "TEMP"] {
            if let path = environment[key], !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return FileManager.default.temporaryDirectory
    }

    init(base: URL = LogStore.temporaryBase(ProcessInfo.processInfo.environment)) {
        root = base.appending(path: "xcode-cloud-mcp/build-logs", directoryHint: .isDirectory)
    }

    /// Removes one explicit directory or expired inactive directories under the owned root.
    func cleanup(_ input: JSON) throws -> JSON {
        try prepare()
        if input.fields["buildRunId"] != nil {
            let identifier = try input["buildRunId"].identifier("build-run")
            guard !active.contains(identifier) else { throw Failure("Log transfer in progress.") }
            let directory = root.appending(path: identifier)
            let removed = try remove(directory)
            return ["removedDirectory": .string(directory.path), "removed": .bool(removed)]
        }
        let retention = max(1, input["maxAgeHours"].number ?? 24) * 3600
        var removed: [JSON] = []
        for url in try manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey])
        where !active.contains(url.lastPathComponent) {
            let values = try url.resourceValues(forKeys: [
                .contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey,
            ])
            if values.isDirectory == true, values.isSymbolicLink == false, let date = values.contentModificationDate,
                -date.timeIntervalSinceNow >= retention, try remove(url)
            {
                removed.append(.string(root.appending(path: url.lastPathComponent).path))
            }
        }
        if !removed.isEmpty { Diagnostics.event("Expired log directories removed") }
        return ["rootDirectory": .string(root.path), "removedDirectories": .array(removed)]
    }

    /// Recreates the requested run directory and saves each usable artifact within the run budget.
    func store(_ run: JSON, artifacts: [JSON], api: CloudAPI) async throws -> Saved {
        let identifier = try run["id"].identifier()
        guard active.insert(identifier).inserted else { throw Failure("Log transfer in progress.") }
        defer { active.remove(identifier) }
        _ = try cleanup([:])
        let directory = root.appending(path: identifier, directoryHint: .isDirectory)
        _ = try remove(directory)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var saved = Saved(directory: directory)
        var budget = 128 * 1024 * 1024
        var textBudget = 64 * 1024 * 1024
        for artifact in artifacts {
            try Task.checkCancellation()
            let attributes = artifact["attributes"]
            guard let url = attributes["downloadUrl"].text, let filename = attributes["fileName"].text, budget > 0
            else { continue }
            do {
                let bytes = try await api.download(url, limit: min(budget, 64 * 1024 * 1024))
                try Task.checkCancellation()
                budget -= bytes.count
                let sanitized = filename.replacingOccurrences(
                    of: #"[\\/:\s\x00]+"#, with: "-", options: .regularExpression)
                guard !sanitized.isEmpty, sanitized != ".", sanitized != ".." else { continue }
                var path = directory.appending(path: sanitized)
                if manager.fileExists(atPath: path.path) {
                    path = directory.appending(path: UUID().uuidString + "-" + sanitized)
                }
                try bytes.write(to: path, options: .withoutOverwriting)
                var file: JSON = [
                    "artifactId": artifact["id"], "fileName": .string(filename), "downloadUrl": .string(url),
                    "rawPath": .string(path.path),
                ]
                let archive = LogArchive(data: bytes, limit: min(textBudget, 32 * 1024 * 1024))
                if let text = try? archive.extract(filename), text.utf8.count <= textBudget {
                    let target = path.appendingPathExtension("txt")
                    try Data(text.utf8).write(to: target, options: .withoutOverwriting)
                    textBudget -= text.utf8.count
                    file["textPath"] = .string(target.path)
                    saved.texts.append(text)
                }
                saved.files.append(file)
            } catch {
                try Task.checkCancellation()
                Diagnostics.event("Log artifact skipped", failed: true)
            }
        }
        try Task.checkCancellation()
        Diagnostics.event("Log materialization completed")
        return saved
    }

    // MARK: - Private
    /// Requires owned, private directories and rejects links before cleanup or materialization.
    private func prepare() throws {
        for directory in [root.deletingLastPathComponent(), root] {
            if !manager.fileExists(atPath: directory.path) {
                try manager.createDirectory(
                    at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            let attributes = try manager.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                attributes[.ownerAccountID] as? UInt32 == getuid()
            else { throw Failure("Unsafe log directory.") }
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }

    /// Removes only real directories and reports an absent path as a no-op.
    private func remove(_ directory: URL) throws -> Bool {
        guard manager.fileExists(atPath: directory.path) else { return false }
        let attributes = try manager.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw Failure("Unsafe log path.") }
        try manager.removeItem(at: directory)
        return true
    }
}
