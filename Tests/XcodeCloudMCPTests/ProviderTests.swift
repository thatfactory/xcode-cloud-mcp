import Foundation
import HTTPTypes
import Testing

@testable import XcodeCloudMCP

/// Exercises bounded reads, scoped writes and uncertain delivery without Apple access.
struct ProviderTests {
    /// Simulates lost confirmation and reconciles with a single read.
    @Test func ambiguousBuildStartAndRecovery() async throws {
        let resources = try Provider.fixture()["resources"]
        let provider = Provider(resources.merging(["ciBuildRuns": .null]))
        let builds = Builds(api: provider.api)
        do {
            _ = try await builds.start(["workflowId": "xcode-cloud://workflow/flow"])
            Issue.record("Lost response must remain uncertain")
        } catch let failure as Failure {
            #expect(failure.message.contains("list_build_runs"))
        }
        let calls = await provider.calls
        #expect(calls.count == 1)
        #expect(calls.first?["method"] == "POST")
        #expect(calls.first?["body"]["data"]["attributes"] == [:])
        #expect(calls.first?["body"]["data"]["relationships"].fields.count == 1)
        let recovery = try await builds.list(["workflowId": "flow"])
        #expect(recovery["buildRuns"].items.first?["id"] == "run")
        #expect(await provider.calls.map { $0["method"] } == ["POST", "GET"])
    }

    /// Verifies that signed storage redirects receive no bearer credentials.
    @Test func artifactRedirect() async throws {
        let api = CloudAPI(
            token: { "fixture" },
            send: { request, _, limit in
                if request.authority == CloudAPI.origin {
                    #expect(request.headerFields[.authorization] == "Bearer fixture")
                    return (
                        HTTPResponse(status: .found, headerFields: [.location: "https://files.invalid/data"]), Data([0])
                    )
                }
                #expect(request.authority == "files.invalid")
                #expect(request.headerFields[.authorization] == nil)
                #expect(limit == 9)
                return (HTTPResponse(status: .ok), Data([1]))
            })
        #expect(try await api.download("https://api.appstoreconnect.apple.com/v1/artifact", limit: 10) == Data([1]))
        await #expect(throws: Failure.self) { try await api.download("http://files.invalid", limit: 10) }
    }

    /// Checks HTTP failures, unexpected media types and cancellation.
    @Test func providerErrorsAreRedacted() async throws {
        let api = CloudAPI(
            token: { "synthetic" },
            send: { _, _, _ in
                (HTTPResponse(status: .forbidden), Data("private response".utf8))
            })
        await #expect(throws: Failure("API Error (403).")) { try await api.read("ciProducts") }
        await #expect(throws: Failure("API Error (403). Inspect list_build_runs before another start.")) {
            try await Builds(api: api).start(["workflowId": "flow"])
        }
        let wrongType = CloudAPI(token: { "synthetic" }, send: { _, _, _ in (HTTPResponse(status: .ok), Data()) })
        await #expect(throws: Failure.self) { try await wrongType.read("ciProducts") }
        let cancelled = CloudAPI(token: { "synthetic" }, send: { _, _, _ in throw CancellationError() })
        await #expect(throws: CancellationError.self) { try await cancelled.list("ciProducts") }
    }

    /// Exercises early stopping, origin checks and cycles.
    @Test func paginationBoundsAndOrigin() async throws {
        let first: JSON = [
            "data": [["id": "1"], ["id": "2"]], "links": ["next": "https://api.appstoreconnect.apple.com/v1/next"],
        ]
        let provider = Provider(["items": first, "next": ["data": [["id": "3"]]]])
        let all = try await provider.api.list("items")
        #expect(all.data.count == 3)
        #expect(!all.hasMore)
        let page = try await provider.api.list("items", limit: 1)
        #expect(page.data.count == 1)
        #expect(page.hasMore)
        #expect(await provider.calls.count == 3)
        for link in [
            "https://outside.invalid/v1/next", "http://api.appstoreconnect.apple.com/v1/next",
            "https://api.appstoreconnect.apple.com:444/v1/next", "https://api.appstoreconnect.apple.com/v1/items",
        ] {
            let unexpected = Provider(["items": ["data": [], "links": ["next": .string(link)]]])
            await #expect(throws: Failure.self) { try await unexpected.api.list("items") }
            #expect(await unexpected.calls.count == 1)
        }
    }

    /// Covers exclusive locator forms and truncated source scans.
    @Test func locatorsAndSourceFilters() async throws {
        let path = "ciWorkflows/flow/buildRuns"
        let run = try Provider.fixture()["resources"]["ciBuildRuns/run"]["data"]
        let failed = run.merging(["id": "failure", "attributes": ["number": 40, "completionStatus": "ERRORED"]])
        let provider = Provider([path: ["data": [run, failed]], "ciBuildRuns/run": ["data": run]])
        let builds = Builds(api: provider.api)
        for invalid: JSON in [
            [:], ["workflowId": "flow"], ["workflowId": "flow", "buildSelector": "latest", "buildNumber": 40],
            ["buildRunId": "run", "workflowId": "flow"], ["buildRunId": "../abc"],
        ] {
            await #expect(throws: Failure.self) { try await builds.resolve(invalid) }
        }
        #expect(await provider.calls.isEmpty)
        #expect(try await builds.resolve(["buildRunId": "xcode-cloud://build-run/run"]) == run)
        #expect(try await builds.resolve(["workflowId": "flow", "buildNumber": 40]) == failed)
        #expect(try await builds.resolve(["workflowId": "flow", "buildSelector": "latestFailing"]) == failed)
        #expect(try await builds.resolve(["workflowId": "flow", "buildSelector": "latest"]) == run)
        let filtered = try await builds.list(["workflowId": "flow", "status": "failed"])
        #expect(filtered["buildRuns"].items.count == 1)
        #expect(filtered["scan"]["unverifiedSourceCount"] == 1)
        let bounded = try await builds.list([
            "workflowId": "flow", "limit": 1, "sourceCommitSha": .string(String(repeating: "b", count: 40)),
        ])
        #expect(bounded["scan"]["hasMore"] == true)
        #expect(bounded["buildRuns"] == [])
    }

    /// Requires explicit changes and verifies the manual release preset.
    @Test func workflowEditsStayScoped() async throws {
        let resources = try Provider.fixture()["resources"]
        let provider = Provider(resources)
        let tools = Workflows(api: provider.api)
        for name in ["update_workflow_start_conditions", "update_workflow_general"] {
            await #expect(throws: Failure.self) { try await tools.execute(name, ["workflowId": "flow"]) }
        }
        #expect(await provider.calls.isEmpty)
        _ = try await tools.execute(
            "configure_manual_release_candidate",
            ["workflowId": "flow", "branch": "release", "scheme": "Demo", "buildDistributionAudience": "INTERNAL_ONLY"])
        let changes = try #require(await provider.calls.first?["body"]["data"]["attributes"])
        #expect(changes.fields.count == 8)
        #expect(changes.fields["clean"] == nil)
        #expect(changes.fields["isEnabled"] == nil)
        #expect(changes["actions"].items.first?["buildDistributionAudience"] == "INTERNAL_ONLY")
        #expect(
            changes["manualBranchStartCondition"]["source"]["patterns"] == [["pattern": "release", "isPrefix": false]])
        #expect(await provider.calls.map { $0["method"] } == ["PATCH", "GET"])
    }
}
