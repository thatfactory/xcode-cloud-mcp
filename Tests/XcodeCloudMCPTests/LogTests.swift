import Foundation
import Testing

@testable import XcodeCloudMCP

/// Uses disposable directories and synthetic archive bytes for all file operations.
struct LogTests {
    /// Exercises ZIP, gzip, plain text, malformed archives and expansion limits.
    @Test func archivesAndLimits() throws {
        let zip = try #require(
            Data(
                base64Encoded:
                    "UEsDBBQAAAAIAAKol10zmLySFwAAABUAAAAIAAAALi4vYS5sb2dLLSrKL7JSqMosKEhNUUhLzMwpLUoFAFBLAwQUAAAAAAACqJddE4a5iwQAAAAEAAAABQAAAGIuYmluAAECA1BLAQIUAxQAAAAIAAKol10zmLySFwAAABUAAAAIAAAAAAAAAAAAAACAAQAAAAAuLi9hLmxvZ1BLAQIUAxQAAAAAAAKol10ThrmLBAAAAAQAAAAFAAAAAAAAAAAAAACAAT0AAABiLmJpblBLBQYAAAAAAgACAGkAAABkAAAAAAA="
            ))
        let gzip = try #require(Data(base64Encoded: "H4sIAAAAAAAA/ytPLMrLzEu3UkjOzy0oSi0uTk0BAMKe/kUTAAAA"))
        #expect(try LogArchive(data: zip).extract("logs.zip") == "===== ../a.log =====\nerror: zipped failure")
        #expect(try LogArchive(data: gzip).extract("logs.gz") == "warning: compressed")
        #expect(try LogArchive(data: Data([0, 1, 2, 3])).extract("raw.bin") == nil)
        #expect(try LogArchive(data: Data("abc".utf8)).extract("test") == "abc")
        #expect(throws: Failure.self) { try LogArchive(data: zip, limit: 8).extract("logs.zip") }
        #expect(throws: Failure.self) { try LogArchive(data: gzip, limit: 8).extract("logs.gz") }
        for end in [0, 1, 4, 10, 20, 45, 56, 110, zip.count - 1] {
            let bytes = zip.prefix(end)
            #expect((try? LogArchive(data: bytes).extract("logs.zip")) == nil)
        }
    }

    /// Verifies both test formats and the highlight and excerpt caps.
    @Test func highlightsAndFailures() {
        let report = LogSummary([
            "caseOne() failed with:\nExpectation failed: value\nwarning: watch out\nerror: broken\ntest case Example failed"
        ]).report(2000)
        #expect(report["summary"] == ["parsedArtifactCount": 1, "errorHighlightCount": 4, "warningHighlightCount": 1])
        #expect(report["failedTests"] == [["testName": "caseOne()", "message": "Expectation failed: value"]])
        #expect(report["excerpt"].text?.contains("warning: watch out") == true)
        let issues = LogSummary([
            "Test caseTwo() recorded an issue at X.swift:4: unexpected\nTest Case '-[Module.Plan testName]' failed\nassert not nil"
        ]).report(2000)
        #expect(issues["failedTests"].items.count == 2)
        let long = (1...30).map { "error: \($0)" + String(repeating: "x", count: 254) }.joined(separator: "\n")
        let bounded = LogSummary([long]).report(100000)
        #expect(bounded["highlights"].items.count == 20)
        #expect(bounded["excerpt"].text?.count == 4000)
    }

    /// Exercises duplicate filenames, cross-origin authorization, traversal and pruning.
    @Test func privateMaterializationAndRetention() async throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: base) }
        let store = LogStore(base: base)
        let provider = Provider()
        let artifact: JSON = [
            "id": "log", "attributes": ["downloadUrl": "https://files.invalid/test", "fileName": "../a.log"],
        ]
        let saved = try await store.store(["id": "run"], artifacts: [artifact, artifact], api: provider.api)
        #expect(saved.files.count == 2)
        #expect(saved.texts == ["error: test", "error: test"])
        #expect(await provider.authorized == [false, false])
        #expect(saved.files[0]["rawPath"] != saved.files[1]["rawPath"])
        for file in saved.files {
            let raw = try #require(file["rawPath"].text)
            #expect(URL(filePath: raw).deletingLastPathComponent().path == saved.directory.path)
        }
        let root = saved.directory.deletingLastPathComponent()
        let link = root.appending(path: "link")
        try manager.createSymbolicLink(at: link, withDestinationURL: base)
        for path in ["..", "../escape", ".", "/", "link", "xcode-cloud://build-run/.."] {
            await #expect(throws: Failure.self) { try await store.cleanup(["buildRunId": .string(path)]) }
        }
        #expect(try await store.cleanup([:])["removedDirectories"] == [])
        try manager.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -172800)], ofItemAtPath: saved.directory.path)
        let removed = try await store.cleanup([:])["removedDirectories"]
        #expect(removed == [.string(saved.directory.path)])
        #expect(!manager.fileExists(atPath: saved.directory.path))
        let other = try await store.store(["id": "other"], artifacts: [], api: provider.api)
        #expect(try await store.cleanup(["buildRunId": "other"])["removed"] == true)
        #expect(!manager.fileExists(atPath: other.directory.path))
        #expect(try await store.cleanup(["buildRunId": "other"])["removed"] == false)
    }
}
