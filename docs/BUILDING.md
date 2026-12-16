# Building & Linting

CLI build, lint, and CI-validation workflows for Scan4D (scan4d-ios). For local development you can also just open `scan4d-ios.xcodeproj` in Xcode.

## Prerequisites
- Xcode 26.6 or later (the project's last upgrade check is 26.6, the deployment target is iOS 18.0, CI compiles on 26.6, and Xcode 27 is in use on lab Macs).
- Xcode must be the active developer toolchain (not just CLI tools):
  ```bash
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  ```
- SwiftLint installed via Homebrew: `brew install swiftlint`
- Git hooks (one-time, after cloning) — install the pre-commit hook (release-please marker check + privacy guard) and the pre-push backstop:
  ```bash
  ./scripts/install-hooks.sh
  ```
  It blocks a commit if Xcode's project serializer has silently stripped the `x-release-please-version` markers from `project.pbxproj`. Xcode rewrites that file whenever you open the project or change a build setting, so it's easy to stage a reserialized version with the markers gone — the hook catches it before it lands. See [CONTRIBUTING.md](../CONTRIBUTING.md) for why the markers matter.

## Renamed from wisescan-ios

The repository, Xcode project, targets, schemes, source folders and Swift module were renamed from wisescan-ios to scan4d-ios in November 2026. The App Store bundle ID and the `wisescandat` URL scheme keep the old name (see [RELEASE.md](RELEASE.md#app-identity)), so a build installs over an older one with all data kept. For an existing clone:

- GitHub redirects the old URLs, but point the clone at the new one: `git remote set-url origin https://github.com/WiseLabCMU/scan4d-ios.git`.
- Open `scan4d-ios.xcodeproj` and pick the `scan4d-ios` scheme. Derived data for the old name stays under `~/Library/Developer/Xcode/DerivedData/wisescan-ios-*` and can be deleted.
- A branch started before the rename: merge main into it. The rename landed as a commit of moves only, so git carries the branch's edits to the moved files. Files the branch added under the old folders are moved into the new ones and reported as conflicts to confirm (`git add` each at its new path); files the branch deleted are reported as deleted by the branch (`git rm` each). Then change `@testable import wisescan_ios` to `scan4d_ios` in any test file the branch added.

## Build (CLI)
```bash
# Device validation (CI / no signing)
xcodebuild -scheme scan4d-ios -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO

# Simulator (local iteration) — list available destinations first
xcodebuild -scheme scan4d-ios -showdestinations | grep 'platform:iOS Simulator'
# Then use a destination from the list, e.g.:
xcodebuild -scheme scan4d-ios -destination 'platform=iOS Simulator,name=iPad Air 13-inch (M4)' build
```
- `generic/platform=iOS` compiles for arm64 — correct for iPad Pro, no device-specific flag needed
- `CODE_SIGNING_ALLOWED=NO` skips provisioning profiles (CI/local validation only)
- For actual device deploy, use Xcode with automatic signing
- Simulator names change across Xcode versions — always verify with `-showdestinations` before scripting builds

## Optional features

A plain build contains no vendor SDK. Features that need one, or that only some builds should have, are added by name:

| Name | Adds | App Store |
| :--- | :--- | :--- |
| `meta` | Meta glasses as a proxy camera, with Meta's Wearables SDK ([setup](#meta-wearables-setup)) | Not allowed yet ([RELEASE.md](RELEASE.md#6-app-store-submission--privacy-docs)) |

```bash
# Command line: any xcodebuild command, with the names separated by spaces
SCAN4D_WITH=meta xcodebuild -scheme scan4d-ios -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO

# Xcode: quit it first, because it takes the names only when it starts
python3 scripts/optional_features.py xcode meta

# Fastlane: with: is the only thing it looks at, and several names are separated by commas
bundle exec fastlane build with:meta
```

- Set the name in the environment as shown, not as a build setting (`xcodebuild SCAN4D_WITH=meta`): the package that links the SDK reads only the environment, and the build stops.
- In Xcode the names last until you quit it. Opening it the usual way gives a plain build again, and you can switch back and forth in one build folder. Setting only the variable (`open --env SCAN4D_WITH=meta`) is not enough: Xcode gives it to packages but not to build settings, and the build stops.
- Every checkout downloads Meta's package, because the project pins its version. It goes into the app only with `meta`.
- To see what an app contains: `python3 scripts/optional_features.py check <path to .app or .ipa> meta`. Leave out the name for a plain build. The diagnostics log names them too.
- Your own keys go in `Credentials.secrets.xcconfig`, which git ignores: `cp Credentials.example.xcconfig Credentials.secrets.xcconfig`, then fill it in.

How it works and how to add a feature: [CONTRIBUTING.md](../CONTRIBUTING.md#optional-features-build-with-or-without-an-sdk-or-a-whole-feature).

## Test
```bash
# Unit tests (scan4d-iosTests) on a simulator; pick a destination from -showdestinations
xcodebuild -scheme scan4d-ios -destination 'platform=iOS Simulator,name=iPad Air 13-inch (M4)' test
# One test class
xcodebuild -scheme scan4d-ios -destination 'platform=iOS Simulator,name=iPad Air 13-inch (M4)' -only-testing:scan4d-iosTests/FeaturePointCloudFileTests test
# Compile the test target without running it (what CI's compile job does not do)
xcodebuild -scheme scan4d-ios -destination 'generic/platform=iOS' build-for-testing CODE_SIGNING_ALLOWED=NO
```
- Unit tests live in `scan4d-iosTests/` (pure logic: gates, file formats, registration, stitching, control plane); UI tests in `scan4d-iosUITests/`.
- CI does not run the tests yet; run them before opening a PR that touches a tested subsystem.

## CI
Every pull request to `main` runs three workflows in `.github/workflows/`:
- `build.yml` compiles the app, unsigned, for `generic/platform=iOS` on a `macos-26` runner with Xcode 26.6: once as a plain build and once with each [optional feature](#optional-features). It checks that each app has exactly the features asked for, and uploads the xcodebuild log on failure. It is a compile gate only: no tests, no simulator.
- `lint.yml` verifies the `x-release-please-version` markers in `project.pbxproj` and runs `scripts/check-privacy.sh`, the same checks as the local hooks.
- `release-please.yml` maintains the release PR and CHANGELOG from Conventional Commits.

The runner's Xcode lags the lab Macs: code that type-checks on 26.6 has been rejected by Xcode 27 and the reverse is possible. A clean-worktree build on the toolchain you ship with is the only check for that.

## Lint
```bash
swiftlint lint --quiet scan4d-ios/
```
- SwiftLint requires SourceKit from the full Xcode SDK — will crash if `xcode-select` points to CommandLineTools
- Many pre-existing errors exist in `main` (short identifiers in math code, long functions in `FrameCaptureSession`, `MeshPreviewView`, etc.) — when reviewing a branch, diff errors against the `main` baseline:
  ```bash
  # Get baseline
  git stash && swiftlint lint --quiet scan4d-ios/ 2>&1 | grep ": error:" | sort > /tmp/main_errors.txt && git stash pop
  # Get branch errors
  swiftlint lint --quiet scan4d-ios/ 2>&1 | grep ": error:" | sort > /tmp/branch_errors.txt
  # Show only new errors
  comm -23 /tmp/branch_errors.txt /tmp/main_errors.txt
  ```
- Files with pre-existing violations suppressed via file-level `// swiftlint:disable` comments: `FrameCaptureSession.swift`, `ARCoverageView.swift`, `CaptureView.swift`

## Meta Wearables setup

Testing with Meta Ray-Ban glasses (proxy mode, REQ-017) needs a build with the [optional feature](#optional-features) `meta` and a few manual steps. For problems after setup, see [TROUBLESHOOTING.md](TROUBLESHOOTING.md#meta-ray-ban-wearables).

1. **Swift package**
   The project already pins the `meta-wearables-dat-ios` package (`https://github.com/facebook/meta-wearables-dat-ios`), and Xcode resolves it when the project opens. Change the version only in Xcode (`File > Packages`): a text edit to `project.pbxproj` for it can corrupt the file. A new major version also needs the range in `OptionalFeatures/Package.swift` changed.

2. **Meta credentials (usually not needed)**
   Skip this while everyone who uses the glasses has developer mode on in the Meta AI app (step 3), on TestFlight too: that works without them. They are needed once someone uses the glasses without developer mode: testers invited through a Meta release channel now, and the public if Meta allows App Store publishing later. Register your app in the Meta Wearables Developer Center and put its values in `Credentials.secrets.xcconfig` as `META_APP_ID`, `META_CLIENT_TOKEN` and `META_TEAM_ID` ([Optional features](#optional-features)).

3. **Developer mode in the Meta AI app**
   A build without a Meta app ID can use the glasses only through developer mode. That covers TestFlight builds as well as local ones, unless the machine that made the build had the ID in its `Credentials.secrets.xcconfig`. Since December 9, 2026, Meta requires a verified developer account and a designated Meta account before developer mode turns on ([Meta's verification guide](https://wearables.developer.meta.com/docs/develop/verification/)).
   - **Verify**, in the [Wearables Developer Center](https://wearables.developer.meta.com) under Team > Verification. Business verification is done once by an organization admin, covers the whole team and allows up to 10 test accounts. Identity verification covers one developer and that developer's own Meta account; each teammate who needs developer mode does their own.
   - **Designate the Meta account** used in the Meta AI app on the test iPhone:
     - Business verification: Team > Members > Team accounts > Add account. Enter the account's email, select Get link, and send the link to the person who signs in to that account.
     - Identity verification: Team > Members, then Connect on your own row. Enter the account's email, select Get link, then open the link while signed in to that account and accept.
   - **Turn developer mode on:** update the Meta AI app (formerly Meta View) to v300 or later and sign in with the designated account. Go to Settings > App Info, tap the App version number five times, and turn on the Developer Mode toggle that appears.
   - **Connect:** when you tap Connect in Scan4D, it deep-links to the Meta AI app; tap Allow on the developer prompt to authorize the local stream.

   Testers can do without developer mode and verification only through a [Meta release channel](https://wearables.developer.meta.com/docs/develop/dat/set-up-release-channels), which needs a verified organization and a build that carries the registered Meta app ID (step 2). We have not tried this with TestFlight yet ([#166](https://github.com/WiseLabCMU/scan4d-ios/issues/166)).

4. **Checks**
   - **Compilation:** the project compiles cleanly with the package linked.
   - **Pairing:** `DashboardView` lists the glasses once the Meta AI app reports them available.
   - **Hardware trigger:** pressing the capture button on the glasses starts a frame drop into a proxy package (`scan4d_metadata.json`), and the glasses' LED lights.

## Release & TestFlight
See [RELEASE.md](RELEASE.md) — release-please versioning and Fastlane TestFlight distribution.
