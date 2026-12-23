import Foundation
import MCP
import Testing

@testable import XcodeCloudMCP

/// Compares the SDK boundary with the previous npm release.
struct ContractTests {
    /// Checks the stable subsystem and package prefix.
    @Test func diagnostics() {
        #expect(Diagnostics.subsystem == "com.thatfactory.xcode-cloud-mcp")
        #expect(Diagnostics.format("Server stopped") == "☁️ Server stopped")
    }

    /// Compare all 18 handlers with wire payloads captured from npm 0.8.0 using these same synthetic responses.
    @Test func publishedContracts() async throws {
        let fixture = try Provider.fixture()
        let cases = fixture["cases"].items
        let tools = try XcodeCloudMCP.Server.catalog()
        #expect(cases.count == 18)
        #expect(tools.map(\.name) == cases.compactMap { $0["name"].text })
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        for scenario in cases {
            let name = try #require(scenario["name"].text)
            let provider = Provider(fixture["resources"])
            let service = CloudService(api: provider.api, logs: LogStore(base: directory))
            let server = try await XcodeCloudMCP.Server.makeServer(service: service)
            let (left, right) = InMemoryTransport.makePair()
            let client = Client(name: "contract", version: "1")
            try await server.start(transport: left)
            try await client.connect(transport: right)
            let arguments = try JSONDecoder().decode(
                [String: Value].self, from: JSONEncoder().encode(scenario["input"]))
            let reply = try await client.callTool(name: name, arguments: arguments)
            await client.disconnect()
            await server.stop()
            let text = try #require(reply.content.first?.textValue)
            try #require(!reply.isError, "\(name): \(text)")
            let normalized = text.replacingOccurrences(of: directory.path, with: "BASE")
            let actual = try JSONDecoder().decode(JSON.self, from: Data(normalized.utf8))
            #expect(actual == scenario["result"], "\(name)")
            #expect(await provider.calls == scenario["calls"].items, "\(name)")
            #expect(await provider.authorized.allSatisfy { $0 })
            if name == "get_build_run_testflight_builds" {
                #expect(try reply.structuredContent == Value(encoding: actual))
            }
        }
    }

    /// Rejects invalid selectors, action audiences and bounds before provider access.
    @Test func malformedArguments() throws {
        let cases: [(String, JSON)] = [
            ("start_build", ["workflowId": "   "]), ("start_build", ["workflowId": "flow", "clean": "true"]),
            (
                "update_workflow_actions",
                [
                    "workflowId": "flow",
                    "actions": [["name": "a", "actionType": "ARCHIVE", "buildDistributionAudience": "TYPO"]],
                ]
            ),
            (
                "configure_manual_release_candidate",
                ["workflowId": "flow", "scheme": "Demo", "branch": "main", "buildDistributionAudience": .null]
            ),
            (
                "configure_manual_release_candidate",
                ["workflowId": "flow", "scheme": " ", "branch": "main", "buildDistributionAudience": "INTERNAL_ONLY"]
            ),
            ("list_build_runs", ["workflowId": "flow", "limit": 501]),
            ("list_build_runs", ["workflowId": "flow", "sourceCommitSha": "short"]),
            ("get_build_logs", ["buildRunId": "run", "maxCharacters": 0]), ("cleanup_saved_logs", ["maxAgeHours": 721]),
            (
                "get_build_run_testflight_builds",
                ["buildRunId": "run", "workflowId": "flow", "appId": "app", "platforms": ["TVOS"]]
            ),
        ]
        for (name, input) in cases {
            let tool = try #require(try XcodeCloudMCP.Server.catalog().first { $0.name == name })
            let rule = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(tool.inputSchema))
            #expect(throws: Failure.self) { try ToolInput(schema: rule).checked(input) }
        }
    }
}
