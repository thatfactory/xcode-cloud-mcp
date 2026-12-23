# Native npm distribution

## Installation

The Swift release `0.9.0` targets macOS 26 or later on Apple silicon and Intel. Keep `@thatfactory/xcode-cloud-mcp@0.8.0` pinned on earlier macOS versions, Linux, Windows and other hosts where the prior version worked. The previous Node minimum of 20 still applies. Restart the MCP host after changing a pin. No Swift compiler, Xcode project build or postinstall download is needed to run the installed server.

Install the parent package with optional dependencies enabled. The stdio command remains `xcode-cloud-mcp`. The package's `dist/index.js` entry point is a small distribution launcher. Its only responsibility is to select the matching, exact-version native package and start the executable with the original arguments, environment, working directory and standard streams. With Node's `execve` the native executable replaces the launcher process. Earlier Node versions use a child process with signal forwarding. TypeScript modules and programmatic imports are no longer shipped.

| Node architecture | Required optional package |
| --- | --- |
| `arm64` | `@thatfactory/xcode-cloud-mcp-darwin-arm64@0.9.0` |
| `x64` | `@thatfactory/xcode-cloud-mcp-darwin-x64@0.9.0` |

If launch reports a missing package, reinstall the parent using `npm install --include=optional @thatfactory/xcode-cloud-mcp@0.9.0` with the same Node architecture as the host. A translated Intel Node installation selects the Intel executable.

## Local verification

The checkout is private to npm to prevent publishing a source tree. Its lockfile records the platform versions and selectors before those versions have registry integrity values. The native tarballs for local checks come directly from SwiftPM. The delivery script writes a public parent manifest without source-only scripts into an isolated folder.

```sh
npm ci --offline --omit=optional --ignore-scripts
AgentGuidelines/Scripts/swift_format.sh format-and-lint Package.swift Sources Tests Scripts
npm run check
npm run release:offline
```

With a resolved Swift dependency cache, these checks require no registry access. `npm run build` prepares a local checkout for direct `node dist/index.js` calls. Use `npm run smoke` for the installed debug package. `npm run release:offline` builds both release architectures and tests the installation for the active Node architecture. The smoke host checks signals, process shutdown, paths with spaces, installation with and without scripts enabled, global installation, pinned npx, direct launch, MCP discovery and synthetic calls. Missing and mismatched native packages must fail with actionable stderr.

## Publishing

1. Confirm scope ownership and availability of both native names. Before relying on OIDC, complete any owner-authenticated first publication needed to register each name under a separate bootstrap version and tag. Configure and verify [npm trusted publishing](https://docs.npmjs.com/trusted-publishers/) for all three packages with repository `thatfactory/xcode-cloud-mcp`, workflow `publish.yml` and no environment restriction. Enable direct publishing. Dist-tag changes require separate permission or a signed-in maintainer with 2FA. Keep tokens out of CI.
2. Keep the parent, both optional versions, lockfile, server version, release notes and host examples in sync. Check that the release versions are unused and the official MCP SDK tag and revision still match the committed resolution. Before releasing, run the workflow with a blank `tag` on a trusted branch to rehearse packaging without publication.
3. After approval, green checks, merge and successful main CI, create the matching tag without a `v` prefix and publish a regular GitHub release. This starts publication under the `candidate` tag. The self-hosted Mac checks the tag, release, source revision and main ancestry, runs tests and builds each executable once. The native package includes the ad hoc signed executable, SwiftPM resource bundles and dependency license notices. Ad hoc signing provides local integrity checks only. This channel relies on npm provenance and registry integrity for publisher identity. It makes no Developer ID or notarization claim.
4. The build records the source commit, version, tool versions, file sizes, SHA-1 and SHA-512 digests and binds the manifest SHA-256 to a job output. Native Intel verification downloads those exact tarballs. The OIDC job checks the manifest, source, versions and bytes again, then publishes and checks the native packages before the parent. It never builds the server. Check both post-publication installation jobs and the exact tarball integrity and provenance before promotion.
5. Verify the pinned host configuration against `0.9.0` without live mutations. Record the current `latest` value before moving it. Promote only after all checks pass.

```sh
npm view @thatfactory/xcode-cloud-mcp dist-tags
npm view @thatfactory/xcode-cloud-mcp@0.9.0 dist.integrity dist.attestations
npm dist-tag add @thatfactory/xcode-cloud-mcp@0.9.0 latest
npm view @thatfactory/xcode-cloud-mcp dist-tags.latest
```

## Interrupted publication and rollback

After each upload the publisher checks npm immediately and then every 15 seconds for up to 32 more checks. This allows eight minutes of waiting per package for registry visibility and provenance. Only registry reads repeat. A digest mismatch stops publication immediately. If verification times out, wait for the accepted upload to appear and reconcile it before resuming the failed job.

After an interruption, preserve the original workflow artifact. Inspect all three registry versions, `candidate` tags and integrity values against its `release-artifact.json`. Use **Re-run failed jobs** in the original run to reuse those tarballs. Initial publication requires HTTP 404 for every target version. A retry skips only a matching published candidate with matching integrity and provenance and publishes only absent versions. A discrepancy or missing artifact requires investigation. Never overwrite or unpublish a version. A fresh dispatch with a nonempty tag requires selecting that same already-published release tag as the workflow ref and is only suitable before any npm package for it was published.

The rollback version is `@thatfactory/xcode-cloud-mcp@0.8.0`. Its recorded integrity is `sha512-yyRXw+ScuxC6gTFPeLuwypkZRvMXINd+sFPjvnMacwuHDg+4fpJ8XhYb5BCdG6DWpWO+BB0orGnLVMnMfejtIA==`. Check the current tag and registry hash first. Restore `latest` with `npm dist-tag add @thatfactory/xcode-cloud-mcp@0.8.0 latest`, verify the result, repin affected hosts and restart. Reconcile any pending start through build listing and inspect live workflow state before considering a new write. Never repeat an ambiguous request.
