# Device-test closure: REQ-042 (2026-12-07)

Closes the "device test pending" status on the requirement that shipped in PR #155:

| Requirement | Result | Recorded by |
| :-- | :-- | :-- |
| REQ-042 Finding a Space in a Stitched Map | Passed | maintainer report, 2026-12-07 |

The report covers the eight device checks listed in the [simulator record](2026-12-07-space-finders-simulator.md): renumbering on upgrade, new names from both link flows, the floor map against a real building, levels, a large map, taps on small rooms, the combined render with real meshes, and the Connected spaces row with real previews. All were reported as working on the maintainer's hardware, on the PR's branch before it was merged.

Device, iOS version, build number and the per-step observations were not recorded for this round. The next closure should follow the [2026-07-30 plan](2026-07-30-360-branch-test-plan.md) format: device and iOS version, build, each step with its observed result, and the diagnostics export that backs it.

Not covered by this closure: the six device checks of the button label fix (PR #153), listed in its [record](2026-12-07-button-labels-narrow-phone.md).
