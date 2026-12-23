import CryptoKit
import Foundation

/// Stages complete packages in a private directory. No source tree is published.
enum Distribution {
    /// Archive identity reported by npm pack and independently checked against the archive bytes.
    struct Artifact: Codable {
        let name: String
        let version: String
        let filename: String
        let size: Int
        let shasum: String
        let integrity: String

        /// Reject unexpected names, size drift or a mismatch in either registry digest.
        func verify(in directory: URL) throws {
            let expected = name.dropFirst().replacingOccurrences(of: "/", with: "-") + "-\(version).tgz"
            try require(filename == expected && !filename.contains("/"), "Invalid tarball filename")
            let bytes = try Data(contentsOf: directory.appendingPathComponent(filename))
            let sha512 = Data(SHA512.hash(data: bytes)).base64EncodedString()
            let sha1 = Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            try require(bytes.count == size && shasum == sha1 && integrity == "sha512-" + sha512, "Tarball changed")
        }
    }

    /// Binds the three packages to their release commit, tag and packing tool versions.
    struct Manifest: Codable {
        let source: String
        let tag: String
        let node: String
        let npm: String
        let artifacts: [Artifact]
    }

    /// A concise, operator-facing reason for stopping validation.
    struct Failure: Error, CustomStringConvertible {
        let description: String

        init(_ text: String) {
            description = text
        }
    }

    static let product = "xcode-cloud-mcp"
    static let parent = "@thatfactory/" + product
    static let architecture = ["arm64", "x64"]
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    static let manager = FileManager.default
    static let environment = ProcessInfo.processInfo.environment
    static let temporary = manager.temporaryDirectory.appendingPathComponent("npm stage " + UUID().uuidString)
    static let registry = "https://registry.npmjs.org"

    /// Dispatch local checks, packaging and publication under a common identity check.
    static func main() throws {
        defer { try? manager.removeItem(at: temporary) }
        try mkdir(temporary)
        let command = CommandLine.arguments.dropFirst().first ?? ""
        let config = try json(root.appendingPathComponent("package.json"))
        let origin = "git+https://github.com/thatfactory/\(product).git"
        guard let version = config["version"] as? String,
            version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?/#) != nil,
            config["name"] as? String == parent,
            (config["repository"] as? [String: String])?["url"] == origin,
            config["optionalDependencies"] as? [String: String]
                == Dictionary(uniqueKeysWithValues: architecture.map { (nativeName($0), version) })
        else {
            throw Failure("Invalid package identity or unpinned native packages")
        }
        let node = try run(["node", "--version"])
        let npm = try run(["npm", "--version"])
        let host = try run(["node", "-p", "process.arch"])
        try require(architecture.contains(host), "Use Node on Intel or Apple silicon macOS")
        let release = ["stage", "inspect", "publish", "registry"].contains(command)
        let output =
            release ? root.appendingPathComponent(".build/npm-release") : temporary.appendingPathComponent("out")
        let manifestURL = output.appendingPathComponent("release-artifact.json")
        let source = try run(["git", "rev-parse", "HEAD"])
        if release {
            try verifySource(source, version: version)
        }
        switch command {
        case "check", "local", "rehearse", "stage":
            try mkdir(output)
            try require(try manager.contentsOfDirectory(atPath: output.path).isEmpty, "Output directory must be empty")
            let full = command == "stage" || command == "rehearse"
            var artifacts: [Artifact] = []
            for cpu in full ? architecture : [host] {
                let folder = try build(cpu: cpu, optimized: full, version: version, config: config)
                let native = try pack(folder, name: nativeName(cpu), version: version, output: output)
                artifacts.append(native)
                if command == "local" {
                    try installLocal(output.appendingPathComponent(native.filename))
                    return
                }
            }
            artifacts.append(try packageLauncher(config, version: version, output: output))
            let manifest = Manifest(source: source, tag: version, node: node, npm: npm, artifacts: artifacts)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(manifest)
            try data.write(to: manifestURL, options: .withoutOverwriting)
            try smoke(output)
            for artifact in artifacts {
                try artifact.verify(in: output)
            }
            if release {
                try verifySource(source, version: version)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                try exportDigest(digest)
            }
        case "inspect", "publish", "registry":
            let data = try Data(contentsOf: manifestURL)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let manifest = try JSONDecoder().decode(Manifest.self, from: data)
            try require(
                environment["MANIFEST_SHA256"] == digest && manifest.tag == version && manifest.source == source
                    && manifest.node == node && manifest.npm == npm
                    && manifest.artifacts.map(\.name) == architecture.map(nativeName) + [parent]
                    && manifest.artifacts.allSatisfy { $0.version == version }, "Release manifest identity mismatch")
            for artifact in manifest.artifacts {
                try artifact.verify(in: output)
            }
            switch command {
            case "publish":
                try publish(manifest.artifacts, output: output)
            case "registry":
                for artifact in manifest.artifacts {
                    try verifyPublished(artifact)
                }
                try run(["swift", "Scripts/Smoke.swift", "registry"])
            default:
                try smoke(output)
            }
        default:
            throw Failure("Expected check, local, rehearse, stage, inspect, publish or registry")
        }
        print("Verified \(parent)@\(version) on \(host) (\(command))")
    }

    // MARK: - Staging

    /// Stage one architecture with its ad hoc signature, resource bundles and dependency notices.
    static func build(cpu: String, optimized: Bool, version: String, config: [String: Any]) throws -> URL {
        let machine = cpu == "x64" ? "x86_64" : "arm64"
        let build = [
            "swift", "build", "--disable-automatic-resolution", "-c", optimized ? "release" : "debug",
            "--arch", machine, "--product", product,
        ]
        try run(build)
        let source = URL(fileURLWithPath: try run(build + ["--show-bin-path"]))
        let stage = temporary.appendingPathComponent(cpu)
        let binaries = stage.appendingPathComponent("bin")
        try mkdir(binaries)
        let binary = binaries.appendingPathComponent(product)
        try manager.copyItem(at: source.appendingPathComponent(product), to: binary)
        try require(try run(["lipo", "-archs", binary.path]) == machine, "Incorrect machine architecture")
        try run(["codesign", "--force", "--sign", "-", "--timestamp=none", binary.path])
        try run(["codesign", "--verify", "--strict", binary.path])
        let libraries = try run(["otool", "-L", binary.path]).split(separator: "\n").dropFirst()
        for library in libraries {
            let path = library.trimmingCharacters(in: .whitespaces)
            try require(
                path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/lib/") || path.hasPrefix("@rpath/libswift"),
                "Unexpected non-system runtime dependency")
        }
        let required = "XcodeCloudMCP_XcodeCloudMCP.bundle"
        for bundle in [required, "swift-crypto_Crypto.bundle"] {
            let input = source.appendingPathComponent(bundle)
            if bundle == required || manager.fileExists(atPath: input.path) {
                try manager.copyItem(at: input, to: binaries.appendingPathComponent(bundle))
            }
        }
        try manager.copyItem(at: root.appendingPathComponent("LICENSE"), to: stage.appendingPathComponent("LICENSE"))
        try notices(in: stage)
        let package: [String: Any] = [
            "name": nativeName(cpu), "version": version, "repository": config["repository"] as Any,
            "license": "MIT", "os": ["darwin"], "cpu": [cpu], "files": ["bin", "THIRD-PARTY-NOTICES.txt"],
            "description": "Native \(cpu) executable for \(parent) on macOS 26+",
        ]
        try writeJSON(package, to: stage.appendingPathComponent("package.json"))
        return stage
    }

    /// Include licenses and notices from every pinned Swift dependency.
    static func notices(in folder: URL) throws {
        let dependencies = try json(root.appendingPathComponent("Package.resolved"))
        guard let pins = dependencies["pins"] as? [[String: Any]] else {
            throw Failure("Missing resolved dependency list")
        }
        var text = ""
        for pin in pins {
            guard let name = pin["identity"] as? String, let location = pin["location"] as? String,
                let revision = (pin["state"] as? [String: String])?["revision"]
            else {
                throw Failure("Missing dependency identity")
            }
            let checkout = root.appendingPathComponent(".build/checkouts/\(name)")
            let files = try manager.contentsOfDirectory(atPath: checkout.path).sorted()
            try require(files.contains { $0.hasPrefix("LICENSE") }, "Missing license for \(name)")
            text += "\(location) @ \(revision)\n\n"
            for file in files where file.hasPrefix("LICENSE") || file.hasPrefix("NOTICE") {
                text += try String(contentsOf: checkout.appendingPathComponent(file), encoding: .utf8) + "\n\n"
            }
        }
        try Data(text.utf8).write(to: folder.appendingPathComponent("THIRD-PARTY-NOTICES.txt"))
    }

    /// Publish the original CLI entry point without checkout-only lifecycle scripts.
    static func packageLauncher(_ config: [String: Any], version: String, output: URL) throws -> Artifact {
        let stage = temporary.appendingPathComponent("parent")
        try mkdir(stage.appendingPathComponent("dist"))
        let published = config.filter { !["private", "scripts"].contains($0.key) }
        try writeJSON(published, to: stage.appendingPathComponent("package.json"))
        for file in ["README.md", "LICENSE"] {
            try manager.copyItem(
                at: root.appendingPathComponent(file),
                to: stage.appendingPathComponent(URL(fileURLWithPath: file).lastPathComponent))
        }
        try manager.copyItem(
            at: root.appendingPathComponent("Launcher/index.js"), to: stage.appendingPathComponent("dist/index.js"))
        return try pack(stage, name: parent, version: version, output: output)
    }

    /// Compare the exact tar archive against the staged files and the product allowlist.
    static func pack(_ folder: URL, name: String, version: String, output: URL) throws -> Artifact {
        let report = try run(
            ["npm", "pack", "--json", "--ignore-scripts", "--pack-destination", output.path], at: folder)
        let artifacts = try JSONDecoder().decode([Artifact].self, from: Data(report.utf8))
        guard artifacts.count == 1, let artifact = artifacts.first, artifact.name == name, artifact.version == version
        else {
            throw Failure("Unexpected npm pack result")
        }
        try artifact.verify(in: output)
        let tarball = output.appendingPathComponent(artifact.filename)
        let entries = try run(["tar", "-tzf", tarball.path]).split(separator: "\n").map(String.init)
        var expected: Set<String> = []
        for item in try manager.subpathsOfDirectory(atPath: folder.path) {
            let file = folder.appendingPathComponent(item)
            let type = try file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            try require(type.isSymbolicLink != true, "Symbolic link in npm package")
            if type.isDirectory == true {
                continue
            }
            try require(type.isRegularFile == true && allowed(item, native: name != parent), "Unexpected file: \(item)")
            expected.insert("package/" + item)
        }
        try require(entries.count == expected.count && Set(entries) == expected, "Unexpected tarball entries")
        try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: tarball.path)
        print("\(artifact.filename) \(artifact.integrity)")
        return artifact
    }

    /// Restrict the tarball to reviewed entry points, bundle contents and notices.
    static func allowed(_ path: String, native: Bool) -> Bool {
        if ["package.json", "LICENSE"].contains(path) {
            return true
        }
        if !native {
            return ["README.md", "dist/index.js"].contains(path)
        }
        if ["bin/\(product)", "THIRD-PARTY-NOTICES.txt"].contains(path) {
            return true
        }
        guard let content = path.components(separatedBy: ".bundle/Contents/").dropFirst().first else {
            return false
        }
        if [
            "Info.plist", "_CodeSignature/CodeSignature", "_CodeSignature/CodeDirectory",
            "_CodeSignature/CodeRequirements",
            "_CodeSignature/CodeResources", "Resources/PrivacyInfo.xcprivacy",
        ].contains(content) {
            return true
        }
        guard content.hasPrefix("Resources/") else {
            return false
        }
        return resource(String(content.dropFirst("Resources/".count)))
    }

    /// Explicitly enumerate product resources so unrelated project data cannot ship.
    static func resource(_ path: String) -> Bool {
        [
            "Tools.json"
        ].contains(path)
    }

    /// Prepare the ignored checkout entry point for direct Node callers.
    static func installLocal(_ tarball: URL) throws {
        let directory = root.appendingPathComponent("dist")
        try mkdir(directory)
        try require(
            directory.resolvingSymlinksInPath().path
                == root.resolvingSymlinksInPath().appendingPathComponent("dist").path, "Unsafe dist path")
        try run([
            "npm", "install", "--no-audit", "--no-fund", "--offline", "--ignore-scripts", "--no-save", "--prefix",
            directory.path, tarball.path,
        ])
        let launcher = directory.appendingPathComponent("index.js")
        try Data(contentsOf: root.appendingPathComponent("Launcher/index.js")).write(to: launcher, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
    }

    // MARK: - Release

    /// Check the selected Git commit and, for publication, its release tag and main ancestry.
    static func verifySource(_ source: String, version: String) throws {
        let expected = environment["SOURCE_SHA"]
        let tag = environment["RELEASE_TAG"]
        try require(source == expected && tag == version, "Release commit or tag mismatch")
        try require(try run(["git", "status", "--porcelain"]).isEmpty, "Release checkout must be clean")
        if environment["REHEARSAL"] != "true" {
            try require(
                try run(["git", "rev-parse", "--verify", "refs/tags/\(version)^{commit}"]) == source, "Tag moved")
            try run(["git", "merge-base", "--is-ancestor", source, "origin/main"])
        }
    }

    /// Pass the manifest digest separately from the uploaded artifact.
    static func exportDigest(_ digest: String) throws {
        guard let path = environment["GITHUB_OUTPUT"] else {
            throw Failure("Missing workflow output")
        }
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data("digest=\(digest)\n".utf8))
    }

    /// Publish only inspected, absent versions, reconciling immutable candidates on retries.
    static func publish(_ artifacts: [Artifact], output: URL) throws {
        try require(
            environment["GITHUB_ACTIONS"] == "true" && environment["REHEARSAL"] == "false"
                && environment["GITHUB_REPOSITORY"] == "thatfactory/" + product,
            "Publishing requires a verified release workflow")
        let client = try run(["npm", "--version"]).split(separator: ".").compactMap { Int($0) }
        try require(
            client.count == 3 && !client.lexicographicallyPrecedes([11, 5, 1]), "Upgrade npm for trusted publishing")
        let retry = (Int(environment["GITHUB_RUN_ATTEMPT"] ?? "") ?? 1) > 1
        var remaining: [Artifact] = []
        for artifact in artifacts {
            let path = artifact.name.replacingOccurrences(of: "/", with: "%2F")
            let status = try run([
                "curl", "--silent", "--show-error", "--max-time", "30", "--output", "/dev/null", "--write-out",
                "%{http_code}", "\(registry)/\(path)/\(artifact.version)",
            ])
            if status == "200" && retry {
                try verifyPublished(artifact)
                print("Verified existing candidate \(artifact.name)@\(artifact.version)")
            } else {
                try require(status == "404", "Expected an unpublished version of \(artifact.name), HTTP \(status)")
                remaining.append(artifact)
            }
        }
        // Native packages come first. Never publish a parent with unresolved dependencies.
        for artifact in remaining {
            try artifact.verify(in: output)
            try run([
                "npm", "publish", output.appendingPathComponent(artifact.filename).path, "--tag", "candidate",
                "--access", "public", "--provenance", "--ignore-scripts", "--registry", registry,
            ])
            try verifyPublished(artifact)
        }
    }

    /// Wait for the candidate tag, registry hashes and provenance to agree.
    static func verifyPublished(_ artifact: Artifact) throws {
        let path = artifact.name.replacingOccurrences(of: "/", with: "%2F")
        // npm may accept an upload several minutes before the signed candidate becomes visible.
        let attempts = 33
        for attempt in 1...attempts {
            let response = try run(["curl", "--silent", "--show-error", "--max-time", "30", "\(registry)/\(path)"])
            if let data = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any],
                let versions = data["versions"] as? [String: [String: Any]],
                let published = versions[artifact.version],
                let details = published["dist"] as? [String: Any],
                let tags = data["dist-tags"] as? [String: String], tags["candidate"] == artifact.version,
                let attestations = details["attestations"] as? [String: Any],
                let provenance = attestations["provenance"] as? [String: String], provenance["predicateType"] != nil
            {
                try require(
                    details["integrity"] as? String == artifact.integrity
                        && details["shasum"] as? String == artifact.shasum,
                    "Published bytes differ from the inspected artifact")
                return
            }
            if attempt < attempts {
                Thread.sleep(forTimeInterval: 15)
            }
        }
        throw Failure("Confirm registry state and provenance for \(artifact.name) before any retry")
    }

    // MARK: - Utilities

    /// Invoke the isolated host on these exact tarballs.
    static func smoke(_ directory: URL) throws {
        try run(["swift", "Scripts/Smoke.swift", directory.path])
    }

    /// Use the public npm architecture suffix, including x64 for Intel.
    static func nativeName(_ cpu: String) -> String {
        parent + "-darwin-" + cpu
    }

    /// Require a top-level object before extracting release metadata.
    static func json(_ file: URL) throws -> [String: Any] {
        guard let result = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
            throw Failure("Invalid JSON")
        }
        return result
    }

    /// Write reproducible public package metadata without the source lockfile.
    static func writeJSON(_ value: [String: Any], to file: URL) throws {
        try JSONSerialization.data(
            withJSONObject: value, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        )
        .write(to: file)
    }

    /// Create owner-only staging directories outside the published file list.
    static func mkdir(_ url: URL) throws {
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Stop on a failed invariant without logging process arguments or provider data.
    static func require(_ success: Bool, _ message: String) throws {
        guard success else {
            throw Failure(message)
        }
    }

    /// Execute a fixed argument vector without a shell and capture standard output.
    @discardableResult
    static func run(_ arguments: [String], at directory: URL = root) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let response = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            if arguments.starts(with: ["swift", "build"]) {
                FileHandle.standardError.write(data)
            }
            throw Failure("\(arguments[0]) failed with exit status \(process.terminationStatus)")
        }
        return response.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

do {
    try Distribution.main()
} catch {
    FileHandle.standardError.write(Data("Distribution failed: \(error)\n".utf8))
    exit(1)
}
