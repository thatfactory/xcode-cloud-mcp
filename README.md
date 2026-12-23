<p align="center">
  <a href="https://developer.apple.com/swift/"><img alt="Swift Version" src="https://img.shields.io/badge/Swift-6.4-ea7a50.svg?logo=swift&logoColor=white"></a>
  <a href="https://developer.apple.com/xcode/"><img alt="Xcode Version" src="https://img.shields.io/badge/Xcode-27-50ace8.svg?logo=xcode&logoColor=white"></a>
  <img alt="Platforms" src="https://img.shields.io/badge/Platforms-macOS%2026%2B-lightgrey.svg?logo=apple&logoColor=white">
  <a href="https://www.npmjs.com/package/@thatfactory/xcode-cloud-mcp"><img alt="NPM" src="https://img.shields.io/badge/NPM-ready-CB3837.svg?logo=npm&logoColor=white"></a>
  <a href="https://developers.openai.com/codex/mcp"><img alt="Codex MCP" src="https://img.shields.io/badge/Codex-MCP-1F70C1.svg?logo=icloud&logoColor=white"></a>
  <a href="https://docs.anthropic.com/en/docs/claude-code/mcp"><img alt="Claude MCP" src="https://img.shields.io/badge/Claude-MCP-D97757.svg?logo=claude&logoColor=white"></a>
  <a href="https://en.wikipedia.org/wiki/MIT_License"><img alt="License" src="https://img.shields.io/badge/License-MIT-67ac5b.svg?logo=googledocs&logoColor=white"></a>
  <a href="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/nightly.yml"><img alt="Nightly" src="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/nightly.yml/badge.svg"></a>
  <a href="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/publish.yml"><img alt="Publish" src="https://github.com/thatfactory/xcode-cloud-mcp/actions/workflows/publish.yml/badge.svg"></a>
</p>

# xcode-cloud-mcp

MCP server for discovering Xcode Cloud products, inspecting and editing workflows, starting and monitoring build runs, and retrieving build issues, logs, test summaries, and UI test artifacts through the App Store Connect API.

## Features

| Feature | Tool(s) | Example use | Example return |
| --- | --- | --- | --- |
| Discover products | `list_products` | "Show me the Xcode Cloud products available in this account." | `Demo App`, `productType: APP`, `createdDate: 2026-03-30T10:00:00Z` |
| Discover workflows | `list_workflows` | "List the workflows for product `def456`." | `Feature Branch`, `description`, `isEnabled: true`, `containerFilePath: Chauffeur.xcodeproj` |
| Inspect workflow configuration | `get_workflow_details` | "Show me the full workflow details for `abc123`, including environment and actions." | `general`, `environment`, `startConditions`, `actions`, `postActions` |
| Monitor running or recent builds | `list_build_runs` | "Show me the running builds for workflow `abc123` so I can monitor them." | `number: 93`, `executionProgress: RUNNING`, `completionStatus: null`, `startedDate: ...` |
| Resolve linked TestFlight build IDs | `get_build_run_testflight_builds` | "Verify this release run and find its iOS and tvOS builds for TestFlight." | verified run provenance and per-platform readiness |
| Start an Xcode Cloud build | `start_build` | "Start one build for workflow `abc123`." | newly created build-run ID, number, and execution state |
| Enable or disable a workflow | `set_workflow_enabled` | "Disable workflow `abc123` while we are testing new settings." | `operation.type: set_workflow_enabled`, `workflow.general.isEnabled: false` |
| Update name, description, or clean mode | `update_workflow_general` | "Rename workflow `abc123` to `Feature Branch v2` and adjust its description." | `changedFields: [name, description]`, updated `workflow.general` |
| Update start conditions explicitly | `update_workflow_start_conditions` | "Change workflow `abc123` so pull-request builds no longer auto-cancel." | updated `workflow.startConditions.pullRequest.autoCancel: false` |
| Replace the workflow action list | `update_workflow_actions` | "Remove the archive action from workflow `abc123`, then add it back once the experiment is done." | `actionCount: 4` after removal, then `actionCount: 5` after restore |
| See build health quickly | `get_build_issues` | "What went wrong in the latest failing build for workflow `abc123`?" | `issueCounts: { errors: 1, testFailures: 3, warnings: 2 }` |
| Read compact build log summaries | `get_build_logs` | "Retrieve logs of build `81` and summarize the failure." | `failedTests`, `highlights`, `excerpt`, `savedLogsDirectory` |
| Materialize logs for local grep | `materialize_build_logs` | "Download the logs for build `81` so I can grep them locally." | `savedLogsDirectory: /var/folders/...`, `savedLogs: [...]` |
| Summarize test outcomes | `get_test_results` | "Summarize the test results for the latest failing build." | `testFailures`, `issueCounts`, `summary` |
| Jump straight to failed tests | `get_failed_tests` | "What tests failed in build `81`?" | `displayExpiryDateReturnsFormattedDateWhenExpiryDateExists()`, assertion message, saved log paths |
| Retrieve UI test artifacts | `get_test_artifacts` | "Show me the screenshots and videos from the latest failing UI test run." | `screenshots`, `videos`, `resultBundles`, `downloadUrl` |
| Clean up local temp files | `cleanup_saved_logs` | "Remove saved logs older than 24 hours." | `removedDirectories: [...]`, `retainedDirectories: [...]` |

Build lookup is workflow-scoped. Retrieval tools accept a direct `buildRunId`, or a `workflowId` plus `buildNumber`, or a `workflowId` plus `buildSelector: "latest" | "latestFailing"`.

`list_products` and `list_workflows` automatically paginate through all results.

`list_build_runs` supports `status: "all" | "failed" | "succeeded" | "running" | "pending"` and an optional exact `sourceCommitSha` filter. The limit (default 20, maximum 500) bounds the runs scanned before filtering. Each result includes the full source commit SHA, canonical source ref and its resource ID when available, the PR flag, and the start reason. For a SHA lookup with no results, check `scan.hasMore` for older runs and `scan.unverifiedSourceCount` for scanned runs whose SHA was unavailable. If several runs match, use the intended exact run ID for the handoff.

## Build Start Behavior

`start_build` starts exactly one build run through Apple's public `POST /v1/ciBuildRuns` endpoint. `workflowId` is required. The optional `sourceBranchOrTagId` and `pullRequestId` values are App Store Connect resource IDs, not branch names, tag names, or pull-request numbers; `buildRunId` may be a bare resource ID or an `xcode-cloud://build-run/...` URI. The optional `clean` value applies only to the new run and does not modify the workflow.

The operation is externally side-effecting and non-idempotent: repeating the same invocation can create another build. The server sends one POST and does not automatically retry an ambiguous failure; inspect `list_build_runs` before deciding whether to try again.

Apple's public App Store Connect API does not expose an operation for canceling an individual Xcode Cloud build run. This server therefore provides no cancellation tool and does not disable or otherwise mutate a workflow as a cancellation surrogate.

## Requirements

- macOS 26 or later on Apple silicon or Intel
- Node.js `20+` with optional dependencies enabled for npm installation
- App Store Connect API credentials with access to Xcode Cloud

### Upgrading from 0.8.0

Version `0.9.0` ships prebuilt Swift executables. Keep the existing command, working directory and environment. For a pinned host use `npx -y @thatfactory/xcode-cloud-mcp@0.9.0` and restart the host. A direct `node dist/index.js` invocation still works in an installed package or after a local build. Internal JavaScript module imports and TypeScript declarations are retired. No other CLI flags are required. The server reads newline-delimited MCP messages on stdin, reserves stdout for responses and exits when the host closes the input stream. Wait for the response to each outstanding request before closing stdin.

For Windows, Linux, older macOS, or rollback, pin `npx -y @thatfactory/xcode-cloud-mcp@0.8.0` and restart. Do not retry a build or workflow edit after losing a response. Reconcile with `list_build_runs` or `get_workflow_details` first. See the [migration notes](https://github.com/thatfactory/xcode-cloud-mcp/blob/main/Documentation/Migration.md) for compatibility limits and rollback evidence.

## Environment Variables

Process variables override matching keys in `.env` in the working directory. Set `DOTENV_CONFIG_PATH` to use a specific file. Only launch the server in a trusted working directory. Primary names take precedence over aliases.

- `APPSTORE_CONNECT_API_KEY_ID`
- `APPSTORE_CONNECT_API_ISSUER_ID`
- `APPSTORE_CONNECT_API_KEY_CONTENT`

Compatibility aliases:

- `APP_STORE_KEY_ID`
- `APP_STORE_ISSUER_ID`
- `APP_STORE_PRIVATE_KEY`

The private key can be passed as literal multi-line PEM content or as a string with escaped `\n`.

## Claude Setup

```bash
claude mcp add xcode-cloud \
  --env APPSTORE_CONNECT_API_KEY_ID="$APPSTORE_CONNECT_API_KEY_ID" \
  --env APPSTORE_CONNECT_API_ISSUER_ID="$APPSTORE_CONNECT_API_ISSUER_ID" \
  --env APPSTORE_CONNECT_API_KEY_CONTENT="$APPSTORE_CONNECT_API_KEY_CONTENT" \
  -- npx -y @thatfactory/xcode-cloud-mcp
```

## Codex Setup

```bash
codex mcp add xcode-cloud \
  --env APPSTORE_CONNECT_API_KEY_ID="$APPSTORE_CONNECT_API_KEY_ID" \
  --env APPSTORE_CONNECT_API_ISSUER_ID="$APPSTORE_CONNECT_API_ISSUER_ID" \
  --env APPSTORE_CONNECT_API_KEY_CONTENT="$APPSTORE_CONNECT_API_KEY_CONTENT" \
  -- npx -y @thatfactory/xcode-cloud-mcp
```

## Available Tools

- `list_products()`
- `list_workflows(productId)`
- `get_workflow_details(workflowId)`
- `list_build_runs(workflowId, limit?, status?, sourceCommitSha?)`
- `get_build_run_testflight_builds(buildRunId, workflowId, appId, platforms, expectedSourceRef?, expectedSourceCommitSha?)`
- `start_build(workflowId, clean?, sourceBranchOrTagId?, pullRequestId?, buildRunId?)`
- `set_workflow_enabled(workflowId, enabled)`
- `update_workflow_general(workflowId, name?, description?, clean?)`
- `update_workflow_start_conditions(workflowId, branchStartCondition?, manualBranchStartCondition?, pullRequestStartCondition?, manualPullRequestStartCondition?, scheduledStartCondition?, tagStartCondition?, manualTagStartCondition?)`
- `update_workflow_actions(workflowId, actions)`
- `configure_manual_release_candidate(workflowId, scheme, branch, buildDistributionAudience)`
- `get_build_issues(buildRunId? workflowId? buildNumber? buildSelector?)`
- `get_build_logs(buildRunId? workflowId? buildNumber? buildSelector?, maxCharacters?)`
- `materialize_build_logs(buildRunId? workflowId? buildNumber? buildSelector?)`
- `get_test_results(buildRunId? workflowId? buildNumber? buildSelector?)`
- `get_failed_tests(buildRunId? workflowId? buildNumber? buildSelector?)`
- `get_test_artifacts(buildRunId? workflowId? buildNumber? buildSelector?)`
- `cleanup_saved_logs(buildRunId?, maxAgeHours?)`

## Log Retrieval Behavior

`get_build_logs` keeps the MCP response compact on purpose:

- it downloads and extracts text-like build log artifacts to a temporary local directory
- it returns `savedLogsDirectory` and `savedLogs` so local agents can inspect the extracted files with `rg`, `grep`, or `cat`
- it returns a compact `failedTests` summary, `highlights`, and a capped `excerpt`
- even if a caller passes a very large `maxCharacters`, the inline excerpt is clamped to avoid oversized MCP responses

Recommended agent workflow:

1. Call `get_failed_tests` or `get_build_logs`.
2. Read `savedLogsDirectory`.
3. Use `rg` inside that directory to inspect the exact failing test or assertion.
4. If needed, call `cleanup_saved_logs` when the investigation is done.

Temporary logs are written under the system temp directory in a path like:

```text
/tmp/xcode-cloud-mcp/build-logs/<buildRunId>
```

On macOS this typically resolves to a path under `/var/folders/.../T/`.

Cleanup policy:

- each new call for the same `buildRunId` deletes and recreates that build-specific temp directory first
- older build directories are pruned automatically when they are older than 24 hours
- you can also call `cleanup_saved_logs` directly for one `buildRunId` or for all directories older than a chosen retention window

## Example Prompts

```text
Retrieve logs of the latest failing build for workflow abc123.
```

```text
Retrieve logs of build 81, then inspect the returned savedLogsDirectory and grep for Expectation failed.
```

```text
Get the failed tests for build 81, then open the saved logs directory and inspect the failing test in context.
```

```text
Retrieve logs of build number 42 for workflow abc123.
```

```text
Show me the latest failing UI test artifacts for workflow abc123.
```

```text
List the workflows for product def456 and then summarize the latest build.
```

```text
Show me the full workflow details for workflow abc123, including environment, start conditions, actions, and whether it is enabled.
```

```text
Disable workflow abc123, remove the archive action, then restore the original action list after the experiment.
```

## Workflow Details Behavior

`get_workflow_details` returns the live workflow configuration exposed by App Store Connect, grouped into:

- `general`
- `environment`
- `startConditions`
- `actions`
- `postActions`

Notes:

- `environment` includes repository, `xcodeVersion`, and `macOsVersion` when App Store Connect returns them.
- `actions` includes action type, scheme, platform, destination, required-to-pass state, and test-plan details when present.
- `postActions` is currently returned as an empty array with a note because Apple does not expose workflow post-actions in its public API. This does not mean no post-actions are configured; `testFlightDistribution` reports `UNSUPPORTED_BY_APPLE_API` and an actionable next step.

## Workflow Update Behavior

The workflow update tools are intentionally explicit:

- `set_workflow_enabled` only toggles `isEnabled`
- `update_workflow_general` only changes `name`, `description`, and `clean`
- `update_workflow_start_conditions` only changes the start-condition objects you pass
- `update_workflow_actions` replaces the full `actions` array, so callers should fetch the current workflow first and then send the final desired action list

Important restriction:

- if the workflow has `Restrict Editing` enabled in Xcode Cloud, edits can fail even when the App Store Connect API key has `App Manager` access
- for MCP edits to work reliably, disable the `Restrict Editing` checkbox for that workflow before using the write tools
- if Apple still rejects the request after that, use a stronger API key role such as `Admin`

### Manual TestFlight release candidates

`configure_manual_release_candidate` converts an existing workflow to one macOS archive action (`ARCHIVE`, `MACOS`, `ANY_MAC`) with manual starts from an exact branch. It replaces the entire action list and all seven start conditions in one PATCH, clearing automatic branch, pull-request, tag, and scheduled starts plus manual tag and pull-request starts. Fetch `get_workflow_details` first if you need to retain the original configuration. The preset preserves the workflow's enabled state, name, environment, and clean-build setting; enable a disabled workflow separately when ready.

```json
{
  "workflowId": "abc123",
  "scheme": "Headroom",
  "branch": "main",
  "buildDistributionAudience": "APP_STORE_ELIGIBLE"
}
```

The audience is required and cannot be null in this preset:

- `APP_STORE_ELIGIBLE`: Deployment Preparation = TestFlight and App Store.
- `INTERNAL_ONLY`: Deployment Preparation = TestFlight internal testing only.

The general `update_workflow_actions` tool accepts only these two audience values or null/omission (Deployment Preparation = None). Use the preset when requesting a TestFlight release candidate: null/omission is rejected before any API mutation. Workflow details retain the raw `buildDistributionAudience` and add the human-readable `deploymentPreparation` value for each action.

Creating an archive, making it eligible for TestFlight, and assigning its processed build to tester groups are separate steps. This preset configures eligibility; it does not itself start a build, guarantee successful upload/processing, or assign testers. Call `start_build` explicitly to create a build run. To distribute automatically, edit the workflow in Xcode or App Store Connect, add a TestFlight Internal Testing post-action, and select the internal group.

Apple's [OpenAPI specification](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip), version 4.4.1, inspected on 2026-09-07, exposes no post-action field or relationship in `CiWorkflow`, `CiWorkflowCreateRequest`, or `CiWorkflowUpdateRequest`, and no workflow post-action endpoint. Consequently, workflow responses explicitly report `testFlightDistribution.status: "UNSUPPORTED_BY_APPLE_API"` and group assignment as `UNKNOWN`; the legacy empty `postActions` array is not evidence that no post-actions exist. See Apple's [BuildAudienceType](https://developer.apple.com/documentation/appstoreconnectapi/buildaudiencetype) and [TestFlight distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-xcode-cloud-builds-through-testflight).

### Read-only TestFlight handoff

Call `get_build_run_testflight_builds` with an exact Xcode Cloud run ID, its expected workflow ID, the App Store Connect app resource ID, and one or more distinct Apple platform values (`IOS`, `TV_OS`, `MAC_OS`, `VISION_OS`). Run and workflow IDs may also use their `xcode-cloud://` URI forms. For automated handoff, provide both `expectedSourceRef` (for example, `refs/heads/main`) and `expectedSourceCommitSha` (the full Git SHA). With those inputs the tool verifies the branch and revision and rejects pull-request runs.

The tool verifies the run and workflow, reads the run's linked builds, and verifies each build against its App Store Connect app and prerelease version. When the run returns a build ID without its metadata, the tool reads that exact build ID for the missing evidence. The response includes run provenance and the following statuses.

- `ready` means the run succeeded and each requested platform has exactly one verified, valid, unexpired, externally eligible build. Each platform includes `build.id`, marketing version, build number, processing state, audience, and expiration state.
- `pending` means the run is still active, a requested platform has no linked build yet, or a relevant build is processing. Read again after the upload or processing progresses.
- `blocked` reports per-platform reasons such as a failed or canceled run, app mismatch, internal-only or expired build, missing or unknown evidence, or ambiguous eligible builds. A run, workflow, or requested source mismatch produces an MCP error.

A successful archive can precede upload and processing in App Store Connect. When the overall status is `ready`, pass the exact `build.id` values to [app-store-connect-mcp](https://github.com/thatfactory/app-store-connect-mcp) or another consumer that rechecks eligibility before TestFlight distribution. Beta review and group assignment are separate App Store Connect operations.


## Local development

Use Swift 6.4 with Xcode 27 and Node 24 for development. The npm packages require no compiler during installation.

```sh
npm ci --offline --omit=optional --ignore-scripts
AgentGuidelines/Scripts/validate_consumer_setup.swift
AgentGuidelines/Scripts/validate_ci_runners.swift
AgentGuidelines/Scripts/sync_codex_review_policy.swift check --consumer-root . --profile full
AgentGuidelines/Scripts/swift_format.sh format-and-lint Package.swift Sources Tests Scripts
swift build --disable-automatic-resolution
npm run check
npm run build
```

`npm run check` runs Swift Testing and exercises the packed launcher. `npm run build` stages a development install for `node dist/index.js`. See [distribution](Documentation/Distribution.md) for the offline release rehearsal and publication gates.
