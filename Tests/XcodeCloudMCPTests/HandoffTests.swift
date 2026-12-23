import Foundation
import Testing

@testable import XcodeCloudMCP

/// Checks that only proven TestFlight builds can be handed to the next tool.
struct HandoffTests {
    private let runPath = "ciBuildRuns/run"
    private let linkedPath = "ciBuildRuns/run/builds"
    private let input: JSON = [
        "buildRunId": "run", "workflowId": "flow", "appId": "app", "platforms": ["IOS"],
        "expectedSourceRef": "refs/heads/main", "expectedSourceCommitSha": .string(String(repeating: "a", count: 40)),
    ]

    /// Rejects identity or provenance mismatches before fetching linked builds.
    @Test(arguments: [
        "wrongRun", "wrongWorkflow", "wrongSha", "wrongRef", "wrongKind", "pullRequest", "missingFlag",
        "pullRequestRelationship", "pullRequestTrigger",
    ])
    func rejectBeforeBuilds(_ scenario: String) async throws {
        var resources = try Provider.fixture()["resources"]
        switch scenario {
        case "wrongRun": resources[runPath]["data"]["id"] = "other"
        case "wrongWorkflow": resources[runPath]["data"]["relationships"]["workflow"]["data"]["id"] = "other"
        case "wrongSha":
            resources[runPath]["data"]["attributes"]["sourceCommit"]["commitSha"] = .string(
                String(repeating: "b", count: 40))
        case "wrongRef", "wrongKind":
            var reference = try #require(resources[runPath]["included"].items.first)
            reference["attributes"]["canonicalName"] = scenario == "wrongRef" ? "refs/heads/another" : "refs/tags/main"
            reference["attributes"]["kind"] = scenario == "wrongRef" ? "BRANCH" : "TAG"
            resources[runPath]["included"] = [reference]
        case "pullRequest": resources[runPath]["data"]["attributes"]["isPullRequestBuild"] = true
        case "missingFlag": resources[runPath]["data"]["attributes"]["isPullRequestBuild"] = .null
        case "pullRequestRelationship":
            resources[runPath]["data"]["relationships"]["pullRequest"]["data"] = ["id": "pr"]
        default: resources[runPath]["data"]["attributes"]["startReason"] = "PULL_REQUEST_UPDATE"
        }
        let provider = Provider(resources)
        await #expect(throws: Failure.self) { try await Handoff(api: provider.api).lookup(input) }
        #expect(await provider.calls.count == 1)
    }

    /// Distinguishes active runs from terminal failures.
    @Test(arguments: ["run_failed", "run_canceled", "run_skipped", "unknown_run_state", "run_in_progress"])
    func runState(_ reason: String) async throws {
        var resources = try Provider.fixture()["resources"]
        let states: [String: JSON] = [
            "run_failed": "FAILED", "run_canceled": "CANCELED", "run_skipped": "SKIPPED", "unknown_run_state": "NEW",
        ]
        resources[runPath]["data"]["attributes"]["completionStatus"] = states[reason] ?? .null
        if reason == "run_in_progress" { resources[runPath]["data"]["attributes"]["executionProgress"] = "RUNNING" }
        let provider = Provider(resources)
        let result = try await Handoff(api: provider.api).lookup(input)
        #expect(result["status"] == (reason == "run_in_progress" ? "pending" : "blocked"))
        #expect(result["platforms"].items.first?["reasons"] == [.string(reason)])
        #expect(await provider.calls.count == 1)
    }

    /// Rejects uncertain or ineligible builds without disclosing their identifiers.
    @Test(arguments: [
        "build_not_linked", "build_processing", "internal_only", "expired", "unknown_build_state", "wrong_app",
        "unverified_prerelease_version", "ambiguous_builds", "build_processing_failed", "unverified_app",
    ])
    func eligibility(_ reason: String) async throws {
        var resources = try Provider.fixture()["resources"]
        var build = try #require(resources[linkedPath]["data"].items.first)
        switch reason {
        case "build_processing": build["attributes"]["processingState"] = "PROCESSING"
        case "internal_only": build["attributes"]["buildAudienceType"] = "INTERNAL_ONLY"
        case "expired": build["attributes"]["expired"] = true
        case "unknown_build_state": build["attributes"]["buildAudienceType"] = .null
        case "wrong_app": build["relationships"]["app"]["data"]["id"] = "other"
        case "unverified_prerelease_version": build["relationships"]["preReleaseVersion"]["data"]["id"] = "other"
        case "build_processing_failed": build["attributes"]["processingState"] = "INVALID"
        case "unverified_app": build["relationships"]["app"] = .null
        default: break
        }
        resources[linkedPath]["data"] = [build]
        resources["builds/build"] = ["data": build, "included": resources[linkedPath]["included"]]
        if reason == "ambiguous_builds" { resources[linkedPath]["data"] = [build, build.merging(["id": "second"])] }
        if reason == "build_not_linked" { resources[linkedPath]["data"] = [] }
        let result = try await Handoff(api: Provider(resources).api).lookup(input)
        let platform = try #require(result["platforms"].items.first)
        #expect(platform["reasons"] == [.string(reason)])
        #expect(platform["build"] == .null)
        #expect(
            result["status"] == (["build_processing", "build_not_linked"].contains(reason) ? "pending" : "blocked"))
    }

    /// Accepts exact fallback detail and rejects unrelated build responses.
    @Test func hydrateOnlyLinkedIdentities() async throws {
        var resources = try Provider.fixture()["resources"]
        let build = try #require(resources[linkedPath]["data"].items.first)
        resources["scmGitReferences/source"] = ["data": try #require(resources[runPath]["included"].items.first)]
        resources[runPath]["included"] = []
        resources[linkedPath]["data"] = [["type": "builds", "id": "build"]]
        resources["builds/build"] = ["data": build, "included": resources[linkedPath]["included"]]
        let result = try await Handoff(api: Provider(resources).api).lookup(input)
        #expect(result["status"] == "ready")
        resources["builds/build"]["data"]["id"] = "other"
        let provider = Provider(resources)
        await #expect(throws: Failure.self) { try await Handoff(api: provider.api).lookup(input) }
    }
}
