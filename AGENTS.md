# Xcode Cloud MCP

<!-- BEGIN THATFACTORY TASK CHECKOUT CONTRACT v1 -->
## Task checkout

Before starting a new implementation task, inspect the existing checkout for staged, unstaged, and untracked changes. By default, use that same checkout once it is clean. Create and switch to a task branch based on the current default-branch tip (for example, up-to-date `main` or freshly fetched `origin/main`). Create a linked Git worktree only when the owner explicitly requests one for this task. In that case, create the task branch in the requested worktree and preserve the original checkout.

If the checkout where the work must happen is dirty or another obstruction prevents a clean start, stop work on the task or goal before switching branches or editing files. Identify the affected paths or blocker and ask the owner how to proceed, including whether specific changes may be discarded. Preserve the checkout until the owner answers. Do not stash, commit, carry over, or discard existing changes, or create another checkout to bypass the decision.
<!-- END THATFACTORY TASK CHECKOUT CONTRACT v1 -->

<!-- BEGIN THATFACTORY POST-MERGE CLEANUP CONTRACT v1 -->
## Post-merge cleanup

After each in-scope PR merges, complete [post-merge cleanup](AgentGuidelines/Guidelines/Development.md#post-merge-cleanup) in every affected repository. Return the original checkout to the default branch, pull with `--ff-only` and prune stale remote-tracking refs. Delete only the verified merged local task branch. For a squash merge, first verify that the local tip matches the final PR head and that the squash commit is on the default branch.

If the checkout is dirty, another worktree uses the branch, synchronization fails or the merge is uncertain, preserve the branch and unrelated work and report the blocker. Before claiming completion, verify a clean checkout at the upstream tip, local task branch removal and remote branch absence where auto-deletion is enabled.
<!-- END THATFACTORY POST-MERGE CLEANUP CONTRACT v1 -->

## Context

Read [README](README.md), affected tool contracts, and the validation commands in `package.json`. Preserve build/workflow identity, pagination, log and artifact handling, privacy boundaries, and safe uncertain-operation recovery. Keep App Store Connect credentials, private logs, signed artifact URLs, and operational state out of source and PRs. Starting builds, editing live workflows, and publishing releases require authorization within the current task.

AppLogger uses ☁️ with subsystem `com.thatfactory.xcode-cloud-mcp`. Keep diagnostics static and provider details out of logs. Read [migration and dependencies](Documentation/Migration.md) for the validated SDK, resource and native transport boundaries.

## CI runner

Runner labels: `self-hosted`, `macOS`. Trusted repository branch pushes publish the checks for each PR head. Review external contributions before placing the exact changes on a maintainer-controlled branch. Keep approval required for all external contributors and do not approve fork workflows on the persistent runner. The npm publish job uses a GitHub-hosted runner for OIDC trusted publishing. Native Intel package verification uses hosted macOS 26 Intel runners as recorded in [.github/hosted-runner-exceptions.json](.github/hosted-runner-exceptions.json).

## Implementation flow

1. Read the applicable repository instructions and inspect the working tree. Make a focused change, review the diff, and run the relevant local checks.
2. For pull requests, follow the managed Pull Request Lifecycle below. Merge and publish only within the task or standing repository authorization and after the applicable checks pass.
3. After a merge, verify the merge commit and post-merge CI. For a direct push, verify that the intended commit reached the remote default branch. When the task includes a release, verify publication on the applicable registry or release channel.
4. Before closing the task, return the original checkout to the default branch, fast-forward it from its upstream, and prune stale remote-tracking refs. Remove only task branches confirmed merged. For a squash merge, verify that the local branch tip matches the final head of the merged PR. Confirm remote branch removal when GitHub is configured to delete merged branches. Preserve unrelated work. If the checkout is dirty, another worktree uses the branch, or the default branch cannot fast-forward, stop the affected cleanup and report the blocker.

## Codex review configuration

Automatic Codex PR review is enabled. Use all PR authors and the opening/ready trigger, keep exhaustive review off, and keep separate Security Review manual. Apply the managed lifecycle; do not request a duplicate manual review. The policy-validation hosting check is required for merge.


## MCP

Decision: Implements
Interface: XcodeCloudMCP registers list_products and the Xcode Cloud tool catalog in Sources/XcodeCloudMCP/Server.swift.

## Repository layout

The SwiftPM executable lives in Sources/XcodeCloudMCP. Tests use synthetic provider data only. The Node launcher is the npm distribution entry point. Keep stdout reserved for MCP. Run the setup validator, full policy check, runner validator, strict Swift formatting, Swift build and tests and the completion audit before handoff.

## Shared guidelines

Read only the guides relevant to the task:

- [Agent workflow](AgentGuidelines/Guidelines/AgentWorkflow.md)
- [Swift](AgentGuidelines/Guidelines/Swift/Swift.md)
- [Swift style](AgentGuidelines/Guidelines/Swift/SwiftStyle.md)
- [Swift format](AgentGuidelines/Guidelines/Swift/SwiftFormat.md)
- [Unit, integration and UI testing](AgentGuidelines/Guidelines/Testing/UnitTesting.md)
- [Documentation](AgentGuidelines/Guidelines/Documentation.md)
- [Logging](AgentGuidelines/Guidelines/Logging.md)
- [MCP interfaces](AgentGuidelines/Guidelines/MCP.md)
- [Networking](AgentGuidelines/Guidelines/Networking.md)
- [Packages](AgentGuidelines/Guidelines/Packages.md)
- [Development workflow](AgentGuidelines/Guidelines/Development.md)
- [CI/CD](AgentGuidelines/Guidelines/CICD.md)
- [Git repositories and SSH-first cloning](AgentGuidelines/Guidelines/Git/Repositories.md)
- [GitHub pull requests](AgentGuidelines/Guidelines/GitHub/PullRequests.md)
- [Xcode MCP and visual verification](AgentGuidelines/Guidelines/Xcode/MCP.md)
- [Xcode project settings](AgentGuidelines/Guidelines/Xcode/ProjectSettings.md)
- [Xcode security audits](AgentGuidelines/Guidelines/Xcode/Security.md)

<!-- BEGIN THATFACTORY RUNTIME OBSERVABILITY CONTRACT v1 -->
## Runtime Observability

Treat privacy-safe runtime observability as part of implementing or changing stateful, asynchronous, fallible, or lifecycle-oriented behavior. Identify the meaningful success, failure, cancellation, recovery, and state-transition boundaries before handoff, and emit concise AppLogger events owned by the artifact that implements them. Dependency declaration or target linkage alone does not satisfy this requirement.

Every ThatFactory package log starts with its canonical emoji and uses its own stable subsystem. Never log credentials, account or record identifiers, share URLs, captured content, images, or other user-generated values as public metadata. Keep pure values and utilities silent when they have no meaningful diagnostic event; record that deliberate decision in the implementation handoff instead of adding initializer or property-access noise. Follow [Logging](AgentGuidelines/Guidelines/Logging.md) for ownership, privacy, severity, message design, and tests.
<!-- END THATFACTORY RUNTIME OBSERVABILITY CONTRACT v1 -->

<!-- BEGIN THATFACTORY EXTERNAL DEPENDENCY CONTRACT v2 -->
## External Dependency Policy

Do not introduce third-party source or binary dependencies into ThatFactory applications, games, or reusable packages during normal development. Prefer Apple platform APIs, the Swift standard library, code owned by the current repository, or focused ThatFactory-owned packages. If reusable capability is missing, implement it natively at the appropriate boundary and consider extracting it into a first-party package instead of selecting an external library.

A third-party dependency may be added, or expanded to a new target or runtime role, only under an explicit standing approval in these guidelines or with explicit repository-owner approval for that specific use before modifying the dependency graph. Convenience, reduced implementation effort, popularity, or an agent's preference for an existing library are not sufficient justification. Do not make an external library acceptable merely by hiding it behind a first-party wrapper.

Document every approved exception in durable repository documentation in the same change. Record the dependency and source, purpose and target scope, why a native or first-party implementation is not appropriate, relevant license, security, and maintenance considerations, and the approval context. Merely mentioning or using the dependency in an execution plan, pull-request description, or transient chat is not approval. Regardless of where explicit approval occurs, reflect the exception in durable repository documentation.

Apple system frameworks and the Swift standard library are not third-party dependencies. ThatFactory-owned packages are first-party dependencies. Tooling explicitly required by the shared guidelines is allowed only for its documented tooling role and must not be linked into or shipped with product runtime targets unless separately approved and documented.

Follow [Networking](AgentGuidelines/Guidelines/Networking.md) for Apple-native networking and typed HTTP. Its narrow standing approval for Apple's `swift-http-types` applies only to the documented HTTPTypes and HTTPTypesFoundation runtime role; it does not approve other Apple open-source packages or unrelated roles. Use the guide's normal dependency documentation for that role instead of requesting a separate consumer exception.

Follow [Development workflow](AgentGuidelines/Guidelines/Development.md) for the detailed policy.
<!-- END THATFACTORY EXTERNAL DEPENDENCY CONTRACT v2 -->

<!-- BEGIN THATFACTORY DOCUMENTATION MAINTENANCE CONTRACT v1 -->
## Documentation Maintenance

Treat documentation as part of implementation, not optional follow-up. At the start of implementation, identify code-level or project-level documentation likely to describe the affected behavior; before handoff, reconcile that documentation with the final implementation.

Update documentation when a change alters durable or core feature behavior or another documented contract. Regardless of change size, if the implementation makes existing documentation inaccurate, incomplete, misleading, or obsolete, update or remove that documentation in the same change.

Do not create documentation churn for incidental implementation details that are not durable and do not affect an existing documented claim. Follow [Documentation](AgentGuidelines/Guidelines/Documentation.md) for detailed scope and the completion checklist.
<!-- END THATFACTORY DOCUMENTATION MAINTENANCE CONTRACT v1 -->

## Codex review scope

For consumer pull requests, exclude `AgentGuidelines/**` from substantive review after verifying exact tagged-tree provenance at the PR head. Use the [same-format release verification](AgentGuidelines/Guidelines/GitHub/PullRequests.md#consumer-subtree-review-scope) for the committed `VERSION`, subtree tree, and `.gitattributes` rule. If provenance cannot be verified, review the subtree contents and stop the merge. Report substantive guideline feedback against the central `agent-guidelines` pull request.
<!-- THATFACTORY CODEX REVIEW POLICY profile=full revision=5 source=fc64ca3dd581efcf3073c31dd7db10e84914bd40 -->
<!-- BEGIN THATFACTORY CODE REVIEW CONTRACT v3 -->
## Code Review Rules

Report only substantiated P0/P1 defects introduced or materially exposed by this change. Require a concrete, reachable failure in a supported use case or documented threat model, with serious impact such as a security-boundary bypass, durable data loss or corruption, a crash or deadlock in an important workflow, loss of availability, or a serious compatibility regression. An acceptance-criterion violation alone does not establish P1 severity.

For each finding, state severity, preconditions, execution path, impact, evidence, and actionable remediation. Group manifestations of one root cause. Report substantiated blockers together. Omit unsolicited P2/P3 observations, style preferences, speculative hardening, optional tests, and refactors. A clean review means no unresolved P0/P1 blockers, not perfect software.

A follow-up review covers unresolved P0/P1 findings, changes since the previous reviewed commit, and directly affected code. Do not restart a full review of unchanged code. New follow-up findings must be P0/P1 defects introduced by remediation or genuinely hidden by the previous blocker.
<!-- END THATFACTORY CODE REVIEW CONTRACT v3 -->

<!-- BEGIN THATFACTORY PR LIFECYCLE CONTRACT v5 -->
## Pull Request Lifecycle

Finish implementation, inspect the diff, and run relevant local validation before opening a ready-for-review PR. Use drafts for incomplete preparation. Keep the review head stable while the initial review runs. Select the initial Codex review method using `git rev-parse --show-object-format`. Use local Codex `/review` for SHA-256 repositories and the hosted review workflow for SHA-1 repositories.

Before each local review, resolve the user's normal persistent installation with `command -v codex`. Compare its `--version` with the latest stable Codex CLI release from `openai/codex` at review start (strip `rust-v` from the tag). If current, proceed without reinstalling. If behind, upgrade that installation through its owning package manager (`brew upgrade --cask codex` for the Homebrew cask), then resolve it again and verify an exact match. Run the review only with that verified installation. Never substitute another installation, a temporary download, a one-off package runner, a `PATH` override, or a wrapper to bypass the upgrade.

Record the executable path, installed version before and after any upgrade, stable release tag, and UTC verification time in the PR. If the package manager lags, the upgrade fails, verification is unavailable, or versions still differ, report the blocker and keep the review pending.

For local review, use a clean checkout at the exact PR head. Fetch the target branch from the base repository and verify its tip against the PR base. Explicitly select `gpt-6.2-sol` with `high` reasoning effort by default or `xhigh` when warranted. Set the session model, `review_model`, and effort for the review invocation. Run `/review` against the verified branch or use `codex review` with `--base <fetched-base-ref>` to cover the full PR diff. Record the observed model and effort, method, full base and head commit IDs, outcome, and P0/P1 dispositions in the PR. If the required settings are unavailable or unverified, leave the review pending without substituting a model. A completed, verified local review satisfies the Codex review step. Missing, failed, or stale evidence leaves it pending. Apply the existing remediation rules when the base or head changes.

For hosted review, establish configuration from repository-specific evidence and mark the PR ready before waiting. Use one automatic review as the initial review. Avoid duplicate manual requests or repeated draft/ready toggles. Verify the bot, PR, review round, and reviewed commit using PR/request-comment reactions, review submissions, inline threads, and checks. Eyes means processing. A thumbs-up means no suggestions only for its verified review round. Historical reactions, missing comments, and elapsed time never certify a newer head. Monitor at most five minutes total with bounded, non-accelerating polls. Timeout leaves a required gate unresolved.

Batch accepted P0/P1 fixes, verify them locally, rerun affected checks, and disposition and resolve every review thread. A completed initial review plus an explicitly recorded, locally verified remediation-only delta can satisfy the review gate. Keep the review record tied to the actual reviewed head. New unrelated scope belongs in another PR. Request at most one delta-scoped verification only when the owner explicitly authorizes it. Do not request reviews after every fix or casually mention the bot to start extra work. Separate Security Review is manual and requires explicit owner instruction.

Before merge, rerun the latest published review-policy check, confirm no required review is pending, no unresolved P0/P1 blocker remains, every thread is dispositioned and resolved, required checks pass on the current head, and existing human approval or merge authorization is satisfied. A bot thumbs-up is not a substitute for required GitHub approval. Opening a PR does not authorize merging it.
<!-- END THATFACTORY PR LIFECYCLE CONTRACT v5 -->
