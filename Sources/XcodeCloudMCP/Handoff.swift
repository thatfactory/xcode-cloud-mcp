import Foundation

/// Resolves TestFlight builds using only relationships proven by the requested run.
struct Handoff {
    let api: CloudAPI
    private let fields = [
        "include": "app,preReleaseVersion", "fields[apps]": "bundleId",
        "fields[builds]": "version,expired,processingState,buildAudienceType,app,preReleaseVersion",
        "fields[preReleaseVersions]": "platform,version",
    ]

    /// Verifies run identity and optional branch evidence before classifying each platform.
    func lookup(_ input: JSON) async throws -> JSON {
        let identifier = try input["buildRunId"].identifier("build-run")
        let workflow = try input["workflowId"].identifier("workflow")
        let platforms = input["platforms"].items.compactMap(\.text)
        guard Set(platforms).count == platforms.count,
            (input["expectedSourceRef"] == .null) == (input["expectedSourceCommitSha"] == .null)
        else {
            throw Failure(
                "Input validation error. Use distinct platforms. Provide both expectedSourceRef and expectedSourceCommitSha for branch verification."
            )
        }
        let response = try await api.read("ciBuildRuns/\(identifier)", ["include": "workflow,sourceBranchOrTag"])
        let run = response["data"]
        guard run["type"] == "ciBuildRuns", run["id"].text == identifier else {
            throw Failure("App Store Connect returned a different build run than requested.")
        }
        guard run.relationship("workflow")["type"] == "ciWorkflows", run.relationship("workflow")["id"].text == workflow
        else { throw Failure("The build run does not link to the expected workflow.") }
        let source = try await verify(run, response["included"].items, input)
        let progress = run["attributes"]["executionProgress"]
        let completion = run["attributes"]["completionStatus"]
        let state = Self.state(progress, completion)
        let results: [JSON]
        if let (status, reason) = state {
            results = platforms.map { ["platform": .string($0), "status": status, "reasons": [reason]] }
        } else {
            let builds = try await linked(identifier, input["appId"])
            results = platforms.map { Self.assess($0, builds) }
        }
        let status: JSON =
            results.contains { $0["status"] == "blocked" }
            ? "blocked" : results.contains { $0["status"] == "pending" } ? "pending" : "ready"
        return [
            "status": status, "appId": input["appId"], "platforms": .array(results),
            "buildRun": source.merging([
                "id": .string(identifier), "workflowId": .string(workflow), "executionProgress": progress,
                "completionStatus": completion,
            ]),
        ]
    }

    // MARK: - Private
    /// Rejects PR evidence or missing branch proof when a branch was requested.
    private func verify(_ run: JSON, _ included: [JSON], _ input: JSON) async throws -> JSON {
        var source = Builds.provenance(run, included)
        let expected = input["expectedSourceRef"]
        if expected != .null {
            guard source["isPullRequestBuild"] == false, run.relationship("pullRequest") == .null,
                source["startReason"] != "PULL_REQUEST_OPEN", source["startReason"] != "PULL_REQUEST_UPDATE"
            else { throw Failure("Branch provenance requires a verified non-pull-request run.") }
            guard let sha = source["sourceCommitSha"].text,
                sha.lowercased() == input["expectedSourceCommitSha"].text?.lowercased()
            else { throw Failure("The build run does not have the expected source commit SHA.") }
        }
        if source["sourceRef"] == .null, source["sourceRefId"] != .null {
            let reference = try source["sourceRefId"].identifier()
            let detail = try await api.read("scmGitReferences/\(reference)")
            source = Builds.provenance(run, [detail["data"]])
        }
        if expected != .null && (source["sourceRefKind"] != "BRANCH" || source["sourceRef"] != expected) {
            throw Failure("The build run does not have the expected canonical source branch.")
        }
        return source
    }

    /// Returns a reason for every state except a completed successful run.
    private static func state(_ progress: JSON, _ completion: JSON) -> (JSON, JSON)? {
        switch completion {
        case "FAILED", "ERRORED": return ("blocked", "run_failed")
        case "CANCELED": return ("blocked", "run_canceled")
        case "SKIPPED": return ("blocked", "run_skipped")
        case "SUCCEEDED" where progress == "COMPLETE": return nil
        case .null where progress == "PENDING" || progress == "RUNNING": return ("pending", "run_in_progress")
        default: return ("blocked", "unknown_run_state")
        }
    }

    /// Keeps build identifiers out of pending and blocked results.
    private struct Evidence {
        /// Distinguishes missing evidence from positive proof of ineligibility.
        enum State { case eligible, ineligible, pending, unverified }
        let state: State
        let platform: String?
        let reason: JSON
        var build: JSON = .null
    }

    /// Hydrates sparse records once per linked ID and checks exact detail identity.
    private func linked(_ identifier: String, _ app: JSON) async throws -> [Evidence] {
        let page = try await api.list(
            "ciBuildRuns/\(identifier)/builds", fields.merging(["limit": "200"]) { _, new in new })
        var hydrated: [String: Evidence] = [:]
        var results: [Evidence] = []
        for build in page.data {
            var evidence = Self.evidence(build, app, page.included)
            if evidence.state == .unverified, build["type"] == "builds", let key = build["id"].text, !key.isEmpty {
                if let cached = hydrated[key] {
                    evidence = cached
                } else {
                    let detail = try await api.read("builds/\(try build["id"].identifier())", fields)
                    guard detail["data"]["type"] == "builds", detail["data"]["id"].text == key else {
                        throw Failure("App Store Connect returned a different build than the run linked.")
                    }
                    evidence = Self.evidence(detail["data"], app, detail["included"].items)
                    hydrated[key] = evidence
                }
            }
            results.append(evidence)
        }
        return results
    }

    /// Requires a matching app and prerelease platform plus valid, unexpired, external eligibility.
    private static func evidence(_ build: JSON, _ expected: JSON, _ resources: [JSON]) -> Evidence {
        guard build["type"] == "builds", build["id"].text?.isEmpty == false else {
            return Evidence(state: .unverified, platform: nil, reason: "unverified_build")
        }
        let release = build.relationship("preReleaseVersion")
        let version =
            resources.first {
                release["type"] == "preReleaseVersions" && $0["type"] == release["type"] && $0["id"] == release["id"]
            }?["attributes"] ?? .null
        let platform: String? = ["IOS", "MAC_OS", "VISION_OS", "TV_OS"].first { version["platform"].text == $0 }
        /// Captures a reason and its platform without leaking an ineligible build identifier.
        func result(_ state: Evidence.State, _ reason: JSON) -> Evidence {
            Evidence(state: state, platform: platform, reason: reason)
        }
        let app = build.relationship("app")
        guard app["type"] == "apps", app["id"].text?.isEmpty == false else {
            return result(.unverified, "unverified_app")
        }
        guard app["id"] == expected else { return result(.ineligible, "wrong_app") }
        guard platform != nil, version["version"].text?.isEmpty == false else {
            return result(.unverified, "unverified_prerelease_version")
        }
        let attributes = build["attributes"]
        if attributes["expired"] == true { return result(.ineligible, "expired") }
        if attributes["buildAudienceType"] == "INTERNAL_ONLY" { return result(.ineligible, "internal_only") }
        let processing = attributes["processingState"]
        if processing == "PROCESSING" { return result(.pending, "build_processing") }
        if processing == "INVALID" || processing == "FAILED" { return result(.ineligible, "build_processing_failed") }
        guard processing == "VALID", attributes["buildAudienceType"] == "APP_STORE_ELIGIBLE",
            attributes["expired"] == false, attributes["version"].text?.isEmpty == false
        else { return result(.unverified, "unknown_build_state") }
        return Evidence(
            state: .eligible, platform: platform, reason: .null,
            build: [
                "id": build["id"], "platform": version["platform"], "marketingVersion": version["version"],
                "buildNumber": attributes["version"], "processingState": processing,
                "buildAudienceType": "APP_STORE_ELIGIBLE", "expired": false,
            ])
    }

    /// Combines all relevant evidence and requires a unique eligible build.
    private static func assess(_ platform: String, _ builds: [Evidence]) -> JSON {
        let relevant = builds.filter { $0.platform == nil || $0.platform == platform }
        var eligible: [String: JSON] = [:]
        var reasons: [JSON] = []
        for evidence in relevant {
            if let key = evidence.build["id"].text {
                eligible[key] = evidence.build
            } else if !reasons.contains(evidence.reason) {
                reasons.append(evidence.reason)
            }
        }
        if eligible.count > 1 { reasons.append("ambiguous_builds") }
        var result: JSON = ["platform": .string(platform), "reasons": .array(reasons)]
        if eligible.count > 1 || relevant.contains(where: { $0.state == .unverified }) {
            result["status"] = "blocked"
        } else if relevant.contains(where: { $0.state == .pending }) {
            result["status"] = "pending"
        } else if let build = eligible.values.first {
            result["status"] = "ready"
            result["build"] = build
        } else if !reasons.isEmpty {
            result["status"] = "blocked"
        } else {
            result["status"] = "pending"
            result["reasons"] = ["build_not_linked"]
        }
        return result
    }
}
