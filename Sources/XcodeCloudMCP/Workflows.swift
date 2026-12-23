import Foundation
import HTTPTypes

/// Applies explicit workflow changes and reads the resulting configuration.
struct Workflows {
    let api: CloudAPI
    private let conditions = [
        "branch", "manualBranch", "pullRequest", "manualPullRequest", "scheduled", "tag", "manualTag",
    ]

    /// Builds a narrowly scoped PATCH and separates acceptance from read-back errors.
    func execute(_ name: String, _ input: JSON) async throws -> JSON {
        let identifier = try input["workflowId"].identifier("workflow")
        let path = "ciWorkflows/\(identifier)"
        var result: JSON = [:]
        if name != "get_workflow_details" {
            var operation: JSON = ["type": .string(name), "applied": true]
            let changes: JSON
            switch name {
            case "configure_manual_release_candidate":
                changes = preset(input)
            case "set_workflow_enabled":
                operation["enabled"] = input["enabled"]
                changes = ["isEnabled": input["enabled"]]
            case "update_workflow_actions":
                let actions = input["actions"].items.map { action($0, display: false) }
                changes = ["actions": .array(actions)]
                operation["actionCount"] = .int(actions.count)
            case "update_workflow_general", "update_workflow_start_conditions":
                let general = name == "update_workflow_general"
                let keys = general ? ["name", "description", "clean"] : conditions.map { $0 + "StartCondition" }
                changes = input.selecting(keys)
                guard !changes.fields.isEmpty else {
                    throw Failure(
                        general
                            ? "Provide at least one of name, description, or clean."
                            : "Provide at least one start condition to update.")
                }
                operation["changedFields"] = .array(keys.filter { changes.fields[$0] != nil }.map(JSON.string))
            default: throw Failure("Unsupported workflow operation.")
            }
            _ = try await api.mutate(
                .patch, path: path, data: ["type": "ciWorkflows", "id": .string(identifier), "attributes": changes])
            result["operation"] = operation
        }
        do {
            let response = try await api.read(path, ["include": "repository,xcodeVersion,macOsVersion"])
            guard response["data"]["id"].text == identifier else { throw Failure("Unexpected workflow identity.") }
            result["workflow"] = details(response["data"], included: response["included"].items)
            return result
        } catch {
            if result["operation"] != .null {
                throw Failure("Update accepted. Read-back failed. Inspect get_workflow_details before another edit.")
            }
            throw error
        }
    }

    // MARK: - Private
    /// Clears competing triggers and installs one exact-branch macOS archive action.
    private func preset(_ input: JSON) -> JSON {
        var changes: JSON = [:]
        for key in conditions { changes[key + "StartCondition"] = .null }
        changes["manualBranchStartCondition"] = [
            "source": ["isAllMatch": false, "patterns": [["pattern": input["branch"], "isPrefix": false]]]
        ]
        changes["actions"] = [
            [
                "name": "Release Candidate", "actionType": "ARCHIVE", "platform": "MACOS", "destination": "ANY_MAC",
                "scheme": input["scheme"], "buildDistributionAudience": input["buildDistributionAudience"],
                "isRequiredToPass": true,
            ]
        ]
        return changes
    }

    /// Normalizes nullable action settings and reserves the deployment label for display.
    private func action(_ input: JSON, display: Bool) -> JSON {
        var result = input.selecting(
            [
                "name", "actionType", "platform", "scheme", "destination", "buildDistributionAudience",
                "isRequiredToPass", "testConfiguration",
            ], includeMissing: true)
        if display {
            result["deploymentPreparation"] =
                switch input["buildDistributionAudience"] {
                case "INTERNAL_ONLY": "TestFlight internal testing only"
                case "APP_STORE_ELIGIBLE": "TestFlight and App Store"
                case .null: "None"
                default: "Unknown"
                }
        }
        let configuration = input["testConfiguration"]
        if configuration != .null {
            result["testConfiguration"] = [
                "kind": configuration["kind"], "testPlanName": configuration["testPlanName"],
                "testDestinations": .array(configuration["testDestinations"].items),
            ]
        }
        return result
    }

    /// Joins linked environment resources by type and ID and explains unavailable post-actions.
    private func details(_ workflow: JSON, included: [JSON]) -> JSON {
        let attributes = workflow["attributes"]
        let general = attributes.selecting(["name", "isEnabled", "clean", "containerFilePath", "lastModifiedDate"])
            .merging(attributes.selecting(["description", "isLockedForEditing"], includeMissing: true))
        var starts: JSON = [:]
        for key in conditions { starts[key] = attributes[key + "StartCondition"] }
        var environment: JSON = [:]
        for (key, type) in [
            ("repository", "scmRepositories"), ("xcodeVersion", "ciXcodeVersions"), ("macOsVersion", "ciMacOsVersions"),
        ] {
            environment[key] = .null
            guard let identifier = workflow.relationship(key)["id"].text,
                let resource = included.first(where: { $0["id"].text == identifier && $0["type"].text == type })
            else { continue }
            let keys =
                key == "repository"
                ? ["ownerName", "repositoryName", "scmProvider", "defaultBranch", "httpCloneUrl", "sshCloneUrl"]
                : ["name", "version"]
            var value = resource["attributes"].selecting(keys, includeMissing: true)
            value["id"] = .string(identifier)
            if key == "xcodeVersion" {
                value["supportedTestDestinations"] = .int(resource["attributes"]["testDestinations"].items.count)
            }
            environment[key] = value
        }
        return [
            "id": workflow["id"], "general": general, "environment": environment, "startConditions": starts,
            "actions": .array(attributes["actions"].items.map { action($0, display: true) }), "postActions": [],
            "testFlightDistribution": [
                "status": "UNSUPPORTED_BY_APPLE_API", "automaticTesterGroupAssignment": "UNKNOWN",
                "nextAction":
                    "In Xcode or App Store Connect, edit the workflow and add a TestFlight Internal Testing post-action, then select the internal tester group. Archive eligibility alone does not assign builds to testers.",
            ],
            "postActionsNote":
                "Post-actions are not exposed by Apple API; the empty list does not mean none are configured. Configure a TestFlight internal-group post-action in Xcode or App Store Connect.",
        ]
    }
}
