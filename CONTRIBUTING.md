# Contributing to Scan4D iOS

This document covers **development rules and conventions** specific to `scan4d-ios`. These rules are mandatory for all contributors, including automated/agentic coding tools.

## Development Rules

### 1. AR Session Lifecycle — Keep It Warm

Use `@AppStorage` for persistent user preferences and UI toggles.

**Do NOT tear down or pause the `ARSession` just because the user navigated between tabs.** On a marginal (pre-A14) device a full camera + VIO cold start blocks the **main thread for ~13 s** — we tried teardown-for-battery and it was a hard regression (see the Performance section). Keep **one warm session** for the whole capture lifecycle.

- Battery is reclaimed by an **idle timer** (`AppConstants.arIdleTeardownSeconds`) that pauses the session **only after the user has left the capture tab and stayed away**; returning resumes in the nominal config with no main-thread stall. Rapid successive scans return before it fires and stay hot.
- Leaving the capture **tab** abandons an in-progress Extend (its ghost/world-map state is cleared in `CaptureView.onDisappear`); the user re-taps Extend to restore it. A modal sheet *over* the capture screen (e.g. Settings) does **not** leave the tab, so it stays hot — that's intentional (user may be flipping AR↔VR before recording).

### 1.5 Units & time conventions

- **Persist metric, always.** Anything written to disk, sidecars, exports, UserDefaults,
  or sent across systems is SI (meters, radians noted where used). UI may *display and
  accept* imperial, converting at the UI edge only (see the 360° Rig Height field in
  SettingsView for the pattern). Never store a value whose unit depends on a user
  preference.
- **Wall-clock time is UTC epoch milliseconds**, internally and across systems —
  sidecars, telemetry, filenames that encode time, anything another machine will parse.
  No local-timezone strings, no seconds-resolution truncation when ordering matters.
- **Monotonic timestamps stay monotonic.** ARKit frame timestamps (and anything else
  boot-relative) are valid for intra-session deltas only — never let one masquerade as
  wall-clock time in persisted data; if both are needed, store both, labeled.

### 2. Privacy Filtering Patterns

Privacy has two distinct paths — **do not conflate them**:

- **Live on-screen indicator:** a cheap **red-eye marker** per person, driven entirely by ARKit's already-computed `.personSegmentationWithDepth` stencil (`ARFrame.segmentationBuffer`) — **no per-frame Vision pass and no CoreImage render**. Running a per-frame `VNGeneratePersonSegmentationRequest` for a live overlay starves VIO (see Performance). The indicator uses a small retained confidence grid (`PrivacyEyeTracker`) so markers don't flicker.
- **Saved data (deferred blur):** during capture, raw (unblurred) frames are saved alongside ARKit's person segmentation masks (`masks/` directory, ~5-15KB grayscale PNGs at 256×192). Privacy blur is applied at **export time** in `ScanExportManager.applyPrivacyBlurAtExport()` — pixelating person regions in images and zeroing them in depth maps using the saved masks. This deferred approach eliminates 50-200ms/frame of privacy encode from the capture ioQueue, preventing ARFrame retention backpressure and VIO tracking loss. Raw images exist only in the app's sandboxed container.
- **THE INVARIANT — with Privacy Filter ON, no unblurred person imagery ever leaves the device.** Every path that stages captured imagery for export or upload (phone frames, proxy/glasses frames, 360° equirect stills — and any capture source you add) MUST route through the export-time privacy passes in `ScanExportManager`, and must **fail CLOSED**: imagery that cannot be verified/blurred is excluded from the export, never shipped raw. The toggle is one binary state per scan (locked during recording) and is recorded in exports as `privacy_filter`; toggle OFF is the user's informed choice to capture people (consent warning UX: see the revisit note in [docs/design/still-source-360.md](docs/design/still-source-360.md)).
- **Mesh exports:** person geometry is excluded from the exported mesh/point cloud.
- **3D anchors:** re-source `face_anchors` from the **stencil**, not a second Vision pass — one confidence-weighted, observation-gated body-center centroid **per person** (not per grid cell, or they fragment across the body). Accumulated at capture time via `PrivacyBlurUtil.personCentroids(in:)` (cheap — just a few depth reads per centroid).
- **360° stills:** `raw_data/equirect_stills/` (camera-agnostic — any equirectangular source writes here) holds raw equirects on-device; they only leave via `ScanExportManager.stageEquirectStills`, which runs the per-cube-face person pass (`EquirectPrivacyBlur` — detection on raw equirect is unreliable near the poles, so faces are resampled to pinhole views first). A 360° frame sees the whole room — including people behind the operator the phone stencil never saw — so this path is fail-closed per still (verification failure excludes the JPG + pose sidecar). Note: currently blurs regardless of the toggle; converging on toggle-governed-with-consent-warning before merge (see the design doc's revisit note). The raw stills remain commit-blocked by the privacy guard either way.

#### Debug-only file sharing (never commit)

To inspect saved scans (`Documents/Scans/…/raw_data/`) on-device via the **Files app** or **Finder** during development, you can add these keys to `Custom-Info.plist` **locally**:

```xml
<key>UIFileSharingEnabled</key>
<true/>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

They expose the app's entire Documents folder — including the raw, unblurred 360° stills above — so they are **debug-only and must never be committed or shipped in a production build**. Keep them as a local working-tree edit; when you need to commit *other* `Custom-Info.plist` changes, stage them selectively with `git add -p` so the debug keys stay out.

The same keys can also leak via **Xcode build settings**: `INFOPLIST_KEY_UIFileSharingEnabled = YES` in `project.pbxproj` writes the identical key into the generated Info.plist at build time. The hooks scan `.pbxproj` files for the key names too (verified 2026-07-30 — the plist-only check originally missed this spelling).

**Enforcement (install once after cloning):**

```bash
./scripts/install-hooks.sh
```

- `scripts/pre-commit` blocks committing those keys (checked against the *staged* plist blob, so a `git add -p` that omits the debug hunk passes) and blocks staging raw capture artifacts (`raw_data/`, `equirect_stills/`, `R#######.JPG`, `still_####.JPG`, `*.xcappdata`).
- `scripts/pre-push` re-checks the pushed branch tip as a backstop against `git commit --no-verify`.
- The same paths are also `.gitignore`d as defense-in-depth.

### Credentials never enter the repo

Keys for a vendor SDK go in `Credentials.secrets.xcconfig` at the root of the repo. Git ignores the file. To make yours, copy [Credentials.example.xcconfig](Credentials.example.xcconfig) and fill in the copy; each key becomes a build setting, and a tracked plist refers to it as `$(META_APP_ID)`. Keys reach the app only in a build that has the feature they belong to. Building without any keys always works.

The privacy guard refuses, locally and in CI:

- any `*.secrets.xcconfig` file;
- a key with a value in a tracked `.xcconfig`, or in `project.pbxproj`, where Xcode's build settings editor would put it;
- a `.plist` whose `MetaAppID` or `ClientToken` carries a value (an empty string or a `$(BUILD_SETTING)` placeholder is fine);
- a Swift file with a literal `setAppid(_:secret:)` call that is not the vendor's placeholder.

The hooks are copies, so run `./scripts/install-hooks.sh` again after pulling a change to them. A key for a new SDK needs a name the guard recognizes: one that contains `APP_ID`, `TOKEN`, `SECRET` or `API_KEY`.

### Optional features: build with or without an SDK or a whole feature

A plain build of Scan4D contains no vendor SDK, so anyone can clone, build and ship it. Whatever only some builds should have is an **optional feature**, which a build gets by name:

```bash
bundle exec fastlane beta with:meta      # TestFlight, with the Meta glasses
SCAN4D_WITH=meta xcodebuild ...          # the same for any xcodebuild command
python3 scripts/optional_features.py xcode meta    # the same in Xcode (quit it first)
```

Use this mechanism, and not a branch, a second target or a hand-edited project, when:

- a feature needs a **vendor SDK**: a closed binary, an app key, an approval step, or terms each builder has to accept. Look for an open, documented protocol first (the Ricoh Theta needs no SDK). An SDK is for what the open route cannot do;
- a **whole feature** should be left out of some builds, with or without an SDK: not ready for the App Store, or meant for one group of testers.

A setting that a user or tester may change on the device is not an optional feature. Use Settings or Developer Mode for that.

**How it works.** The `SCAN4D_WITH` environment variable is the only switch. It names features, separated by spaces. Everything else follows from it:

| Part | What it does |
| :--- | :--- |
| [OptionalFeatures/Package.swift](OptionalFeatures/Package.swift) | Links the packages of the named features into the app. Stops the build on a name it does not know |
| [Config/Scan4D.xcconfig](Config/Scan4D.xcconfig) | Turns each name into a compilation condition in capitals: `meta` is `#if META` |
| [OptionalFeatures/features.json](OptionalFeatures/features.json) | Lists each feature's frameworks and Info.plist file, and whether it may go to the App Store |
| [scripts/optional_features.py](scripts/optional_features.py) | Adds the feature's Info.plist keys and records its name in the app (a build phase), and checks that a finished app has exactly the features asked for (CI and Fastlane). Opens Xcode with features on |

**To add one:** the steps, then a [worked example](#example-a-feature-called-kitchen_sink). `meta` is the one to copy for a feature with an SDK.

1. Pick a short name of lowercase letters, digits and underscores. In capitals it becomes the Swift flag, and a flag cannot have a hyphen: `kitchen_sink`, not `kitchen-sink`.
2. Add it to `features` in `Package.swift`. With an SDK, give its products and package there, with a version range that contains the pinned version, and add the package to the Xcode project with an exact version (File > Add Package Dependencies, without adding it to a target), so `Package.resolved` and Dependabot cover it. Without an SDK, `Feature()` is enough.
3. Add it to `features.json`. Set `"appStore": false`, with a note that says why, until you have checked that it may go there.
4. Put Info.plist keys that only it needs in `OptionalFeatures/<name>/Info.plist`, not in `Custom-Info.plist`. Keys of your own go in `Credentials.example.xcconfig`, empty.
5. Put its code behind `#if NAME`: whole files where possible. Where shared code has to call it, add a stand-in that does nothing, as [MetaWearableManager+Absent.swift](scan4d-ios/MetaWearableManager+Absent.swift) does, so capture code needs no conditions.
6. Add a row to the matrix in [build.yml](.github/workflows/build.yml), and the feature to [docs/BUILDING.md](docs/BUILDING.md#optional-features).

**Rules**

- It is off unless named. Never make a feature that uses a vendor SDK part of the default build.
- Capture, saving, export and sync work without it.
- What it saved stays readable without it: file formats, schemas, settings keys and the code that exports or syncs its files are not behind the condition.
- Its buttons, settings and guide pages are behind the condition, so a build without it does not offer what it cannot do.
- Use `#if NAME`, not `#if canImport(SDK)`. When only a `canImport` answer changes, Xcode does not recompile the file, and the app ends up with the SDK but not the feature.
- Vendor binaries never enter the repo.

#### Example: a feature called `kitchen_sink`

A made-up service with its own key, which only some builds should have.

1. In `OptionalFeatures/Package.swift`, add it to `features`:

   ```swift
   "kitchen_sink": Feature()     // with an SDK: Feature(packages: [...], products: [...]), as meta has
   ```

2. In `OptionalFeatures/features.json`, add an entry. With an SDK, also list its `"frameworks"`, as `meta` does:

   ```json
   "kitchen_sink": {
     "title": "Kitchen sink",
     "infoPlist": "kitchen_sink/Info.plist",
     "appStore": false,
     "appStoreNote": "Not reviewed for the App Store yet."
   }
   ```

3. In `OptionalFeatures/kitchen_sink/Info.plist`, put the keys only it needs. Leave out the file, and `"infoPlist"` above, if there are none:

   ```xml
   <key>KitchenSinkAPIKey</key>
   <string>$(KITCHEN_SINK_API_KEY)</string>
   ```

   Add an empty `KITCHEN_SINK_API_KEY =` to `Credentials.example.xcconfig`, and your real key to your own `Credentials.secrets.xcconfig`. The app reads it with `Bundle.main.object(forInfoDictionaryKey: "KitchenSinkAPIKey")`, which is nil when no key is set.

4. Put the code in `scan4d-ios/KitchenSink.swift`, and each place that uses it, behind the flag:

   ```swift
   #if KITCHEN_SINK
   enum KitchenSink {
       static func start() { }
   }
   #endif
   ```

   ```swift
   #if KITCHEN_SINK
   KitchenSink.start()
   #endif
   ```

5. In `.github/workflows/build.yml`, add a row to the matrix, and add the feature to the table in `docs/BUILDING.md`:

   ```yaml
   - name: Compile with the kitchen sink
     with: kitchen_sink
   ```

6. Build it alone, together with the others, and not at all:

   ```bash
   SCAN4D_WITH=kitchen_sink xcodebuild -scheme scan4d-ios -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO
   SCAN4D_WITH="meta kitchen_sink" xcodebuild ...
   xcodebuild ...
   bundle exec fastlane beta with:meta,kitchen_sink
   ```

### 3. Code Style & Architecture

- **SwiftUI First:** All new views should be written using SwiftUI rather than storyboards.
- **Fewest controls: good defaults, findable overrides.** The fewest buttons make the best interface. Give a feature a default that works with no setting at all, and put any override where someone who needs it will look: Settings, or Developer Mode for tuning and bench switches. Don't add a toggle to an everyday screen (capture, a space's detail) or a per-space or per-scan preference when one default plus an app-wide override covers the need. Example: the Privacy Filter turns itself back on after a 24 h default, with a Developer Mode picker for the limit; a per-space "Always use Privacy Filter" switch was dropped as overkill (#125).
- **A button's words stay on one line.** A label broken inside a word ("Proces-s") or cut to its first letters ("Gr…") is a defect, and it shows up on the narrowest phone first. Give a button's label `fittedLabel()` ([FittedButtonRow.swift](scan4d-ios/FittedButtonRow.swift)): one line, shrinking to no less than `AppConstants.buttonLabelMinimumScale` before it truncates. `FilledActionButtonStyle` and `AdaptiveActionLabel` apply it already. A row of equal buttons is a `FittedButtonRow`, which gives up the space between buttons first, then their equal widths, and shrinks text last. A header whose buttons still do not fit moves them to a second row with `ViewThatFits` (the cluster card in `StitchGraphView`, the bar in `AlignmentOverlayView`); a segmented picker with more options than fit becomes a menu on iPhone (the wireframe colours in `SettingsView`). Look at a new button row at 375 pt wide, the iPhone SE, before calling it done.
- **SwiftUI Previews — one per view:** Every `View` should ship a `#Preview` with representative sample data. Previews are the primary way to visually review UI changes when testing across multiple physical devices isn't feasible, so a view without a working canvas preview slows that review — treat adding/updating the preview as part of the change, and keep its parameters in sync when a view's inputs change. Patterns already in use: SwiftData-backed views build an in-memory `ModelContainer` (see `ScansListView`); `@Observable` dependencies inject via `.environment` (see `AlignmentOverlayView`, `CaptureView`); presentational components pass literal sample models (see `CoachBarView`, `StillnessReticle`). When a view genuinely cannot render standalone (e.g. it needs a live `ARSession`), still add a preview as a compile/smoke check and note the limitation in a comment (see `FaceBlurOverlay`).
- **Data Model:** Follow the hierarchical `Locations` -> `Scans` data model pattern.
- **SwiftData enums:** Stored strings use raw values; expose enums via `@Transient` computed properties with legacy mapping in the getters, so adding/renaming cases never breaks existing on-device databases.
- **`@Observable` + simd:** A class using `simd_float4x4` (or similar simd types) needs an explicit `import simd` — the `@Observable` macro expands in a context where SwiftUI's implicit re-export is not sufficient.

### 4. Dependencies — Pin All Versions

**All dependencies must use exact, pegged versions** (no `^`, `~`, or `*` ranges). This prevents version drift across environments and ensures reproducible builds for security.

**Dependency rollups.** Title a PR that updates dependencies the software ships with, such as a monthly rollup, `fix(deps): ...` (for example `fix(deps): roll up the December dependency updates`), and give its commit the same subject. release-please leaves `chore` and `build` commits out of the changelog and opens no release PR for them, so a `chore(deps):` rollup never gets released. Keep `chore(deps):` for updates that ship nothing, such as development, test or CI tooling.

All GitHub Action references in `.github/workflows/` **must** be pinned to the exact commit SHA of the official release tag, with a version comment (e.g., `uses: googleapis/release-please-action@45996ed1f6d02564a971a2fa1b5860e934307cf7 # v5.0.0`). This ensures supply-chain integrity and enables Dependabot to generate human-readable SemVer PR titles.

### 5. Magic Numbers & Constants

**No magic numbers allowed inline.** Any numerical layout properties, structural modifiers (like opacities, heights, constraints), and complex configurations (duration bounds, bitrates) must be formally extracted and organized into the `AppConstants.swift` structure. This guarantees centralized governance of our UI aesthetics and networking policies.

### 6. Camera Coordinate Space & Orientations

To ensure exported data (images, depth maps, camera intrinsics, and Scan4D metadata) produces accurate results for server-side processing (e.g., COLMAP):
- ARKit and AVFoundation natively output raw buffers in **LandscapeRight**.
- **Data Export:** Exported JPEGs, PNG depth maps, and their corresponding intrinsics must remain in this native, unrotated LandscapeRight format. Do not pre-rotate images to match the UI, as this breaks the alignment between the image pixels and the intrinsic matrix parameters (`cx`, `cy`).
- **Current approach — portrait lock (REQ-026):** the capture view is **locked to portrait** (`AppDelegate.orientationLocked` + portrait-only `UISupportedInterfaceOrientations`). Because the sensor buffer is therefore always LandscapeRight, the live overlay uses a *fixed* sensor→portrait map (`(u,v) → (1-v, u)`, i.e. `UIImage(orientation: .right)`) rather than reading the live interface orientation. Three layers must agree on orientation (RealityKit scene, the SwiftUI privacy overlay, scene geometry) — the lock is what keeps them aligned. See the orientation architecture docs in `FaceBlurOverlay.swift`.
- **Future (do not do piecemeal):** when Apple forces all-orientation support on iPad (`UIRequiresFullScreen` deprecation), replace the lock with dynamic handling — read the interface orientation to compute `CGImagePropertyOrientation` for Vision and `UIImage.Orientation` for the overlay — across **all** layers and both capture modes at once. Don't hardcode a new fixed rotation to "fix" one layer; that just moves the misalignment.

## Performance & Reality-Capture Integrity (hard-won — do not regress)

These rules come directly from the `perf/vio-starvation-diagnostics` investigation. The failure mode they prevent is **ARKit VIO starvation**: when the main thread (or the camera frame pool) is blocked, ARKit stops delivering frames, dead-reckons on the IMU, and tracking diverges — visible as a 1–13 s freeze plus drifted geometry, and in the log as `ARSession ... is retaining N ARFrames`.

### Never block the main thread during capture or stop
The single root cause behind every freeze we chased. Keep heavy work off main:
- File I/O (per-frame JSON, mesh/world-map writes), JPEG/PNG encodes, and mesh export run on background queues. At stop, `pauseCapture()` (cheap, main) then flush on a utility queue.
- RealityKit/SceneKit and SwiftUI bindings **must** be touched on main — dispatch those *to* main from background work; don't move them off.
- Don't present a keyboard/alert over a still-rendering live `ARView`. We leave the capture screen first (switch to the Scans tab) so the name prompt is instant.

### The ARSession delegate must run off the main thread
Set `session.delegateQueue` to a **serial background queue** (see `Coordinator.sessionDelegateQueue`). If the delegate runs on main (the default when unset), a busy main thread stalls the frame pool. Invariants once it's off-main:
- Every RealityKit/entity/binding mutation is dispatched **to main**.
- Delegate-owned dictionaries/counters are touched **only on the delegate queue** (concurrent mutation from main crashes).

### Reuse ARKit's segmentation stencil — don't add Vision passes to hot paths
A per-frame `.accurate VNGeneratePersonSegmentationRequest` cost **180–360 ms/frame** and was the dominant capture-side starvation source. ARKit already produces `.personSegmentationWithDepth` for the depth cutout and point-cloud holes — reuse `ARFrame.segmentationBuffer` for the live indicator. Privacy blur is **deferred to export** (`ScanExportManager.applyPrivacyBlurAtExport`) — during capture, only the lightweight segmentation mask (~5-15KB) is saved alongside each frame, and person-region centroids are accumulated for 3D anchors. The expensive CIFilter pixelation + depth masking runs at export time where performance is not critical.

### Bound the capture I/O backlog
Capture coalesces: it won't enqueue a new save while a prior encode is in flight (`AppConstants.maxFramesInFlight`). Unbounded encodes pile up retained `CVPixelBuffer`s and starve the frame pool. Capture is movement-gated, so dropping a frame under load is fine — the next motion re-triggers.

### Mesh/anchor hygiene across scans
The session stays warm, so it **retains `ARMeshAnchor`s between scans**. A **new** scan's record-start must run with `.removeExistingAnchors`, or a previous scan's geometry bleeds into this scan's export (`exportMeshOBJ` enumerates the live `currentFrame.anchors`). An **extend** deliberately preserves anchors (it's re-meshing the relocalized frame).

### Never silently save a non-relocalizable scan
If `getCurrentWorldMap` fails (insufficient features / serialize error / timeout), **surface it** — prompt Try Again / Save Without Map — instead of saving with `worldMapURL == nil` and only a card badge. The pre-save `mappingStatus` gate is throttled and can disagree with the real export, so don't rely on it alone.

### No emoji in rendered UI text — use SF Symbols
Field-found 2026-08-25 (#71): the **first emoji laid out in a session** cost the main thread **~18 s**, four runs in a row. The stack was entirely Apple's — SwiftUI `Text` → CoreText's one-time init → a MobileGestalt device-capability lookup → MobileGestalt's own one-time init → a **synchronous XPC call** to a system daemon that waited out its timeout. The trigger was a `🔋` in the camera card's status line, rendered for the first time at connect — where the freeze also blocked CoreBluetooth delivery (the central runs on main) and killed the Z1's BLE link window. No glyph is worth that.
- **Rule:** anything the user sees comes from `Image(systemName:)` / `Label(_:systemImage:)`. Custom glyphs go in the asset catalog as vector PDF/SVG with *Preserve Vector Data*. Never an emoji or pictographic character in a `Text`, button title, alert, or badge.
- **Icons stay — with colour.** The point is the rendering path, not the picture. Tint a Label's icon with `.labelStyle(.tintedIcon(.orange))` (`TintedIconLabelStyle`, CoachBarView.swift); put a symbol *inside* a string with `Text(Image(systemName: "checkmark.circle.fill")).foregroundColor(.green) + Text(" on spot")`; give a transient banner an icon via `showTransientMessage(_, duration:, systemImage:, tint:)`. Colour vocabulary: green = done/good, cyan = informational/in progress, yellow = wait, orange = warning, red = lost.
- **Scope, precisely:** this is about **emoji / pictographs** (the Apple Color Emoji font cascade), not all non-ASCII. Typographic characters — `·`, `°`, `—`, `≥`, accented names — are ordinary text and fine.
- **Log strings are exempt:** `log(...)` / `PerfDiag.log(...)` lines may carry `⚠️` / `✓` — they exist for the diagnostics export, where they scan well. The events feed does render them, which is why `AppDelegate` **warms CoreText/MobileGestalt on a utility queue at launch** (`CoreText/MobileGestalt warm-up took N ms` in the log). That warm-up is the systemic fix; this rule is hygiene on top. Do not remove either.
- **Audit:** `grep -n 'Text("[^"]*[\U0001F300-\U0001FAFF\u2600-\u27BF]' scan4d-ios/*.swift` — anything it finds is a bug.

### Never benchmark a process Xcode launched
Xcode injects its Metal debugging layer (`GPUToolsCapture`, `MetalTools`) into every app it launches, and once the Mac is disconnected those tools' XPC round-trips have nobody to answer them. On 2026-09-01 the same Release build, same device, same scans measured:

| | Xcode-launched | icon-launched |
|:--|:--|:--|
| `capture view open` | **18,308 ms** | **192 ms** |
| main-thread stalls | two, ~18 s each | none |

**95x.** It cost several rounds of chasing a phantom (#71) — two *unrelated* call sites, a CoreText→MobileGestalt lookup and an `ARView.init` Metal blit, both stalling at the same fixed ~18.1 s, which is one tools timeout wearing two stacks.

- **Any timing that will be quoted in an issue** comes from a **force-quit + icon relaunch**, with Perf Diagnostics on and the device off the tether. Xcode runs are for correctness and breakpoints, never for numbers.
- A stall whose sampled backtrace contains `GPUToolsCapture` or `MetalTools` is an artifact — re-measure before filing anything.
- Diagnostics exports stamp `build:`; they do **not** record how the process was launched, so say which it was when you post a measurement.

### Debugging with PerfDiag
`PerfDiag` (in `PerfDiag.swift`) is the instrumentation for all of the above. It is a **no-op unless** Developer Mode → **Perf Diagnostics** is on, so its calls are safe to leave in hot paths. Output goes to `OSLog` (subsystem `org.arenaxr.scan4d`, category `perf`) — watch it live in Console.app/Xcode — and to `os_signpost` intervals for the Instruments timeline.
- **`MainThreadWatchdog`** logs `main-thread stall BEGIN/END (max no-frame gap Nms)` — the visible freeze. It runs **app-wide from launch** (not just in capture — the tab-tap and save-flow freezes happen outside the capture view). 2 s into a stall it **samples the main thread's backtrace** and logs one frame per line (`main-thread sample Nms into the stall`); Swift frames arrive mangled — paste into `swift demangle`. Under Xcode it stays quiet by default because lldb pauses on the sampler's signal (that pause *is* the sample: read the stack); to get log samples while tethered, run `process handle SIGUSR1 -n false -p true -s false` in lldb **and** enable Developer Mode → *Sample Stalls Under Debugger*.
- The **frame-gap logger** logs `ARKit frame gap Nms` and every tracking-state transition — the VIO-starvation smoking gun.
- The **I/O backlog counter** logs when in-flight encodes exceed the cap; GPU/voxel passes log over-budget durations (`voxel_merge`, `voxel_decay`, `privacy_blur_mask`, etc.).
- Wrap new discrete hot operations in `PerfDiag.timed("label", warnOverMs:)` rather than guessing — **measure before changing** (guessing here caused regressions).
- Add toggles to the Developer Mode section of `SettingsView` for any new isolation switch (mirror `pauseVRCompute`).
- **Every new Developer Mode option goes into `AppConstants.developerOptionDefaults`** (key and default) in the same change that adds its row, placed in the Developer Mode group it belongs to (Capture, Privacy & 360° camera, Color, Display & VR, Simulation, Processing; diagnostics sit under the Developer Mode switch), never below the final **Restore Default Developer Options** section. That list is all the restore button and turning Developer Mode off reset, and it is registered at launch, so code reading the key straight from `UserDefaults` gets the right default too. An option left out keeps its bench value outside Developer Mode. `DeveloperOptionDefaultsTests` checks that a restore brings every listed option back.

## Build & Test

### First-time setup — install the git hooks

Git does **not** install hooks on clone. After cloning (and again whenever the hooks in `scripts/` change), install them once:

```bash
./scripts/install-hooks.sh
```

This installs a `pre-commit` hook (release-please marker check + privacy guard) and a `pre-push` backstop. The privacy guard blocks committing debug-only file-sharing keys and raw capture artifacts — see [Privacy Filtering Patterns](#2-privacy-filtering-patterns).

Prefer not to re-install when the hooks change? Point git at the tracked hooks directly instead (one-time, always current):

```bash
git config core.hooksPath scripts
```

Either way, the local hooks are convenience: **CI enforces the same checks on every PR** via `scripts/check-privacy.sh` (see [.github/workflows/lint.yml](.github/workflows/lint.yml)), so a missed install or a `--no-verify` commit can't leak into `main`. Run that check yourself any time with `./scripts/check-privacy.sh`.

To build the project locally, open `scan4d-ios.xcodeproj` with Xcode.

Field-testing and debugging tools — Performance Diagnostics, the on-device
diagnostics log export, simulation toggles, the BLE probe bench, the offline
solver harness — are catalogued in [docs/developer-tools.md](docs/developer-tools.md).

The `scan4d-ios` repository uses [Release Please](https://github.com/googleapis/release-please) to automate CHANGELOG generation and semantic versioning. Your PR titles *must* follow Conventional Commit standards (e.g., `feat:`, `fix:`, `chore:`). Keep commit subjects to ~50 chars. Fastlane is used to automate TestFlight deployments via `fastlane testflight`.

> [!CAUTION]
> **Never use `BREAKING CHANGE` in commit/PR bodies or the `!` suffix on commit/PR types (e.g., `feat!:`, `fix!:`).** These tokens cause release-please to automatically bump the major version. Major version increments are reserved for the maintainer's explicit decision — contributors and agents do not decide what constitutes a breaking change for semver purposes.

> [!IMPORTANT]
> **Issue and PR References in Commit & PR Messages:**
> Only use `#NN` notation in commit messages, PR titles, and PR descriptions if they correspond to actual GitHub issues or pull requests. Do **not** use `#NN` notation for internal enumerations of planning docs or triage items (e.g., use `REQ-NNN`, `Task NN`, or plain text instead), as this creates erroneous links and may result in unintended automatic actions.

> [!IMPORTANT]
> **Icons yes, emoji no.** No emoji characters inside text: documentation, code comments, commit messages, GitHub issue/PR titles and descriptions, and rendered UI strings. Icons are welcome as graphics objects next to the text (`Image(systemName:)`, `Label`, `CoachTip.icon`); see "No emoji in rendered UI text" above for the UI rule and the reason it was measured.
> Write plain text. Emoji render inconsistently across editors, terminals, diffs, and generated release notes, and add nothing a plain word does not. This applies to all contributors, including automated/agentic coding tools. Icons in the software's own user interface are fine, but they must follow the project's existing conventions for UI icons (here: SF Symbols, see [No emoji in rendered UI text](#no-emoji-in-rendered-ui-text--use-sf-symbols)).

> [!WARNING]
> **Xcode strips `x-release-please-version` markers.** The `MARKETING_VERSION` lines in `project.pbxproj` contain `/* x-release-please-version */` inline comments that release-please uses to locate the version string. Xcode's project serializer does **not** preserve non-standard inline comments — opening the project or modifying build settings will silently strip these markers. **Before committing any `project.pbxproj` changes, verify the markers are intact:**
> ```bash
> grep "x-release-please-version" scan4d-ios.xcodeproj/project.pbxproj
> ```
> If missing, restore them: `MARKETING_VERSION = X.Y.Z; /* x-release-please-version */` (two occurrences: Debug and Release build configurations).

For CLI build and lint commands (CI / no-signing validation, SwiftLint baseline diffing), see [docs/BUILDING.md](docs/BUILDING.md). For the full release process, see [docs/RELEASE.md](docs/RELEASE.md).

### Documentation Updates for New Features

When adding a new feature, update the following docs alongside the source code:

1. **[README.md](README.md)** — Add a bullet under Features: at most two direct sentences and a link to the REQ entry. Detail goes in REQUIREMENTS.md, not the README.
2. **[REQUIREMENTS.md](REQUIREMENTS.md)** — Add a REQ-NNN entry (feature matrix row + detailed section) with source map entries, and a row in the Source File Index for each new source file.
3. **[docs/APPSTORE.md](docs/APPSTORE.md)** — Add a line to the App Store description.
4. **[docs/PRIVACY.md](docs/PRIVACY.md)** — Update if the feature touches data collection, camera usage, or personal data processing.
5. **[scan4d-ios/UserGuideView.swift](scan4d-ios/UserGuideView.swift)** — The in-app guide is documentation that lives in SwiftUI; update it with any user-facing workflow, tip, or export change.
6. **[AGENTS.md](AGENTS.md)** — Index any new doc, design note, or tool so agents and new contributors can find it.

## Stitching / Scan Linking — Implementation Contract

Hard-won invariants for the Extend Scan / map-stitching flow (REQ-003, REQ-012). Design rationale lives in [docs/design/Scan4D_Architecture.md](docs/design/Scan4D_Architecture.md).

### `PendingStitchLink` — deferred write pattern
- Never write `stitching.json` until the **target scan ID is known** (i.e., after `ScanFileManager.saveScan()` returns).
- `PendingStitchLink` holds both source AND target anchor data; only `targetScanId` is missing until save.
- `CaptureView.writeStitchingLinkIfPending(targetScanId:)` is the single write point — called from `savePendingScan()` and the extend-flow branch of `performStopRecording()`.
- Do **not** build `PendingStitchLink` at UI button-tap time (anchor data is unavailable); build it after AR relocalization confirms the boundary anchor.

### AR configuration
- Use `ARCoverageView.makeFreshConfiguration()` whenever resetting to a clean session (both extend and alignment flows).
- `sceneReconstruction` is managed by `updateUIView` based on `isRecording` state — don't set it manually in other flows; just call `run()` with the fresh config and let `updateUIView` re-enable mesh capture when recording starts.
- `ARSessionDelegate` callbacks run on ARKit's internal queue — always dispatch UI/state updates to `@MainActor` via `DispatchQueue.main.async`. (See also the off-main delegate-queue rules in the Performance section above.)

### `TrackingStatus` enum
- Use `ScanStats.trackingStatus: TrackingStatus` (not string comparisons) for tracking state in views.
- `trackingStatus.isNormal` is the canonical check for "session has full positional tracking".

### `StitchingMetadataManager` — async I/O
- `write()` and `addLink()` dispatch to a private serial `ioQueue` — do not block on their return value for correctness; use the optional `completion` handler if you need confirmation.
- `read()` and `hasLinks()` remain synchronous (files are tiny JSON) but should be loaded via `.task` into `@State` rather than called directly in a SwiftUI `body`, to avoid repeated I/O on every re-render.

### `LocationManager.bestHeading`
- Use `locationManager.bestHeading: Double?` everywhere instead of inline `trueHeading > 0 ? trueHeading : magneticHeading` — it encapsulates the true-north fallback.
