import Foundation

/// Projects issue, log and test responses from one resolved run.
struct Results {
    let api: CloudAPI
    let logs: LogStore

    /// Downloads logs only for tools that return saved paths or analyze failures.
    func response(_ name: String, _ input: JSON, _ run: JSON) async throws -> JSON {
        let identifier = try run["id"].identifier()
        var identity = Builds.identity(run)
        let counts: JSON =
            run["attributes"]["issueCounts"] == .null
            ? ["analyzerWarnings": 0, "errors": 0, "testFailures": 0, "warnings": 0] : run["attributes"]["issueCounts"]
        if name == "get_build_issues" { return ["buildRun": identity, "issueCounts": counts] }
        let artifacts = try await collect(identifier)
        let bundles = JSON.array(artifacts["RESULT_BUNDLE", default: []].map(metadata))
        if name == "get_test_artifacts" {
            return [
                "buildRun": identity.selecting(["id", "number", "workflowId"]), "resultBundles": bundles,
                "screenshots": .array(artifacts["SCREENSHOT", default: []].map(metadata)),
                "videos": .array(artifacts["VIDEO", default: []].map(metadata)),
                "testProducts": .array(artifacts["TEST_PRODUCTS", default: []].map(metadata)),
            ]
        }
        let rawLogs = artifacts["LOG", default: []]
        let saved = try await logs.store(run, artifacts: rawLogs, api: api)
        if name == "get_test_results" || name == "get_failed_tests" {
            identity = identity.selecting(["id", "number", "workflowId", "completionStatus"])
        }
        var result: JSON = [
            "buildRun": identity, "savedLogsDirectory": .string(saved.directory.path), "savedLogs": .array(saved.files),
        ]
        if name == "materialize_build_logs" || name == "get_build_logs" {
            result["artifacts"] = .array(rawLogs.map(metadata))
        }
        if name == "materialize_build_logs" { return result }
        let report = LogSummary(saved.texts).report(Int(input["maxCharacters"].number ?? 2000))
        result["failedTests"] = report["failedTests"]
        if name == "get_failed_tests" { return result }
        result["issueCounts"] = counts
        if name == "get_build_logs" { return result.merging(report) }
        result["resultBundles"] = bundles
        result["summary"] = report["summary"].selecting(["errorHighlightCount", "warningHighlightCount"]).merging([
            "parsedLogArtifactCount": report["summary"]["parsedArtifactCount"]
        ])
        result["highlights"] = report["highlights"]
        return result
    }

    /// Restricts artifact responses to the published file fields.
    private func metadata(_ artifact: JSON) -> JSON {
        artifact["attributes"].selecting(["fileName", "fileSize", "downloadUrl"]).merging(["id": artifact["id"]])
    }

    /// Follows every action and artifact page, combining both log file types.
    private func collect(_ identifier: String) async throws -> [String: [JSON]] {
        let actions = try await api.list("ciBuildRuns/\(identifier)/actions")
        var grouped: [String: [JSON]] = [:]
        for action in actions.data {
            let key = try action["id"].identifier()
            let artifacts = try await api.list("ciBuildActions/\(key)/artifacts")
            for artifact in artifacts.data {
                let type = artifact["attributes"]["fileType"].text ?? ""
                grouped[type == "LOG_BUNDLE" ? "LOG" : type, default: []].append(artifact)
            }
        }
        return grouped
    }
}
