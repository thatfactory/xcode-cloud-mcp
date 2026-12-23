import Foundation
import HTTPTypes

/// Starts and locates runs within the caller's workflow scope.
struct Builds {
    let api: CloudAPI

    /// Submits one POST and returns the confirmed run identity.
    func start(_ input: JSON) async throws -> JSON {
        let workflow = try input["workflowId"].identifier("workflow")
        var relationships: JSON = ["workflow": ["data": ["type": "ciWorkflows", "id": .string(workflow)]]]
        for (key, type) in [
            ("sourceBranchOrTag", "scmGitReferences"), ("pullRequest", "scmPullRequests"), ("buildRun", "ciBuildRuns"),
        ] {
            if let value = input.fields[key + "Id"] {
                let identifier = try value.identifier(key == "buildRun" ? "build-run" : "")
                relationships[key] = ["data": ["type": .string(type), "id": .string(identifier)]]
            }
        }
        let data: JSON = [
            "type": "ciBuildRuns", "attributes": input.selecting(["clean"]), "relationships": relationships,
        ]
        let created = try await api.mutate(.post, path: "ciBuildRuns", data: data)["data"]
        guard created["id"].text != nil, created.relationship("workflow")["id"].text ?? workflow == workflow else {
            throw Failure("Unverified build response. Inspect list_build_runs before another start.")
        }
        let run = Self.identity(created, workflow: workflow).merging(
            created["attributes"].selecting(["isPullRequestBuild", "sourceCommit"]))
        return ["operation": ["type": "start_build", "applied": true], "buildRun": run]
    }

    /// Scans before filtering so a truncated no-match is distinguishable from an exhaustive scan.
    func list(_ input: JSON) async throws -> JSON {
        let workflow = try input["workflowId"].identifier("workflow")
        let maximum = Int(input["limit"].number ?? 20)
        let page = try await api.list(
            "ciWorkflows/\(workflow)/buildRuns",
            ["include": "sourceBranchOrTag", "sort": "-number", "limit": String(min(maximum, 200))], limit: maximum)
        let runs = page.data.sorted(by: Self.newer).map { run in
            Self.identity(run, workflow: workflow).merging(run["attributes"].selecting(["issueCounts"])).merging(
                Self.provenance(run, page.included))
        }
        let matching = runs.filter { run in
            if let sha = input["sourceCommitSha"].text, sha.lowercased() != run["sourceCommitSha"].text?.lowercased() {
                return false
            }
            switch input["status"] {
            case "failed": return Self.failed(run)
            case "succeeded": return run["completionStatus"] == "SUCCEEDED"
            case "pending": return run["executionProgress"] == "PENDING"
            case "running": return run["executionProgress"] == "RUNNING"
            default: return true
            }
        }
        return [
            "buildRuns": .array(matching),
            "scan": [
                "scannedCount": .int(runs.count), "hasMore": .bool(page.hasMore),
                "unverifiedSourceCount": .int(runs.count { $0["sourceCommitSha"] == .null }),
            ],
        ]
    }

    /// Rejects mixed selectors and stops at the first qualifying run within the scan limit.
    func resolve(_ input: JSON) async throws -> JSON {
        if let direct = input.fields["buildRunId"] {
            guard input["workflowId"] == .null, input["buildNumber"] == .null, input["buildSelector"] == .null else {
                throw Failure("Provide either buildRunId or workflowId with buildNumber/buildSelector, not both.")
            }
            let identifier = try direct.identifier("build-run")
            let run = try await api.read("ciBuildRuns/\(identifier)")["data"]
            guard run["id"].text == identifier else { throw Failure("Unexpected build run.") }
            return run
        }
        guard input["workflowId"] != .null else {
            throw Failure("Provide buildRunId, or workflowId with buildNumber/buildSelector.")
        }
        guard (input["buildNumber"] == .null) != (input["buildSelector"] == .null) else {
            throw Failure("Provide exactly one of buildNumber or buildSelector when workflowId is used.")
        }
        let workflow = try input["workflowId"].identifier("workflow")
        let latest = input["buildSelector"] == "latest"
        /// Checks the selected build number or failure mode against a single workflow result.
        func matches(_ run: JSON) -> Bool {
            if latest { return true }
            if input["buildSelector"] == "latestFailing" { return Self.failed(run["attributes"]) }
            return run["attributes"]["number"] == input["buildNumber"]
        }
        let page = try await api.list(
            "ciWorkflows/\(workflow)/buildRuns", ["limit": "200"], limit: latest ? 1 : 2000, until: matches)
        guard let found = page.data.first(where: matches),
            found.relationship("workflow")["id"].text ?? workflow == workflow
        else {
            throw Failure("No matching build run found for this workflow.")
        }
        return found
    }

    /// Projects only the shared build fields and preserves missing dates.
    static func identity(_ run: JSON, workflow: String? = nil) -> JSON {
        var result = run["attributes"].selecting([
            "number", "executionProgress", "completionStatus", "createdDate", "startedDate", "finishedDate",
        ])
        result["id"] = run["id"]
        if let identifier = run.relationship("workflow")["id"].text ?? workflow {
            result["workflowId"] = .string(identifier)
        }
        return result
    }

    /// Accepts only complete commit hashes and canonical references of the linked kind.
    static func provenance(_ run: JSON, _ included: [JSON]) -> JSON {
        let reference = run.relationship("sourceBranchOrTag")
        let identifier = reference["type"] == "scmGitReferences" ? reference["id"].text : nil
        let details = included.first { $0["type"] == "scmGitReferences" && $0["id"].text == identifier }?["attributes"]
        let kind = details?["kind"] ?? .null
        let prefix = kind == "BRANCH" ? "refs/heads/" : kind == "TAG" ? "refs/tags/" : ""
        let canonical = details?["canonicalName"].text ?? ""
        let verified =
            identifier != nil && !prefix.isEmpty && canonical.hasPrefix(prefix) && canonical.count > prefix.count
        let attributes = run["attributes"]
        let sha = attributes["sourceCommit"]["commitSha"].text ?? ""
        let valid = sha.wholeMatch(of: /[a-fA-F0-9]{40}|[a-fA-F0-9]{64}/) != nil
        return [
            "sourceCommitSha": valid ? .string(sha) : .null, "sourceRef": verified ? .string(canonical) : .null,
            "sourceRefId": identifier.map(JSON.string) ?? .null, "sourceRefKind": verified ? kind : .null,
            "isPullRequestBuild": attributes["isPullRequestBuild"], "startReason": attributes["startReason"],
        ]
    }

    /// Treats both test failures and infrastructure errors as failures.
    private static func failed(_ attributes: JSON) -> Bool {
        attributes["completionStatus"] == "FAILED" || attributes["completionStatus"] == "ERRORED"
    }

    /// Orders by descending run number and breaks ties with the creation date.
    private static func newer(_ first: JSON, _ second: JSON) -> Bool {
        let left = first["attributes"]
        let right = second["attributes"]
        if left["number"] != right["number"] { return left["number"].number ?? 0 > right["number"].number ?? 0 }
        return left["createdDate"].text ?? "" > right["createdDate"].text ?? ""
    }
}
