import Foundation

/// Dispatches validated tool calls without coupling the domain services to MCP types.
struct CloudService: Sendable {
    let api: CloudAPI
    var logs = LogStore()

    /// Routes by exact registered tool name and rejects unsupported operations.
    func call(_ name: String, _ input: JSON) async throws -> JSON {
        try Task.checkCancellation()
        switch name {
        case "list_products":
            let page = try await api.list("ciProducts", ["limit": "200"])
            return [
                "products": .array(
                    page.data.map {
                        $0["attributes"].selecting(["name", "productType", "createdDate"]).merging(["id": $0["id"]])
                    })
            ]
        case "list_workflows":
            let product = try input["productId"].identifier("product")
            let page = try await api.list("ciProducts/\(product)/workflows", ["limit": "200"])
            return [
                "workflows": .array(
                    page.data.map {
                        $0["attributes"].selecting([
                            "name", "description", "isEnabled", "clean", "containerFilePath", "lastModifiedDate",
                        ]).merging(["id": $0["id"]])
                    })
            ]
        case "get_workflow_details", "set_workflow_enabled", "configure_manual_release_candidate",
            "update_workflow_actions", "update_workflow_general", "update_workflow_start_conditions":
            return try await Workflows(api: api).execute(name, input)
        case "start_build": return try await Builds(api: api).start(input)
        case "list_build_runs": return try await Builds(api: api).list(input)
        case "get_build_run_testflight_builds": return try await Handoff(api: api).lookup(input)
        case "cleanup_saved_logs": return try await logs.cleanup(input)
        case "get_build_issues", "get_build_logs", "materialize_build_logs", "get_test_results", "get_failed_tests",
            "get_test_artifacts":
            let build = try await Builds(api: api).resolve(input)
            return try await Results(api: api, logs: logs).response(name, input, build)
        default: throw Failure("Unsupported tool.")
        }
    }
}
