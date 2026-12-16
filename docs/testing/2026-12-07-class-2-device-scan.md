# Device scan: class 2 hardware (2026-12-07)

First scan on real class 2 hardware (no LiDAR) for [REQ-001b](../../REQUIREMENTS.md#req-001b-lite-mode-no-lidar), PR #149.

| | |
| :-- | :-- |
| Device | iPhone without LiDAR, iOS 27.2.1 (`hardware_class` 2, `device_class_simulated` false) |
| Build | App 0.11.0, Release configuration installed from Xcode, branch `feat/device-class-2` before the live plane view and the phantom rule |
| Room | Office: four walls, a partition about 1.2 m high, two desks, two bookcases, a small cafe table, three chairs, a half-height fridge, a half-height file cabinet; carpet tiles; acoustic-foam ceiling about 3.5 m up |
| Evidence | Diagnostics export `scan4d-diagnostics-2026-12-07T17-20-28Z.txt` and the scan's Scan4D export, held by the maintainer (not in this repo) |

| Step | Observed | Result |
| :-- | :-- | :-- |
| Capture | 71 s walk as class 2: RoomPlan not started, no depth on any frame, tracking normal throughout, 25 keyframes | Pass |
| Save | 24 planes and 5,596 feature points became 20,970 vertices and 28,542 faces; `roomplan.json` 8 surfaces, 0 objects; `saveScan` 162 ms on the main thread (class 1 iPad logs: 166 to 172 ms) | Pass |
| Preview | The 28,542-face plane model shown | Pass |
| Process | Proxy built at save. Colorize: 25 of 25 keyframes, 99.3% of vertices colored in 4.8 s, judged about 80% on target; no frame had depth, so no occlusion test ([#150](https://github.com/WiseLabCMU/scan4d-ios/issues/150)) | Pass, with that limit |
| Rescan | World map reloaded with the proxy ghost; relocalized in 3.4 s | Pass |
| Labels | Floor, walls and a door labelled. Furniture tops and the ceiling found as planes but unlabelled; no chair seats found ([#152](https://github.com/WiseLabCMU/scan4d-ios/issues/152)). Two phantom planes under the floor from the carpet tiles, now left out by the plane model | Findings; the phantom fix is in PR #149 |
| Coverage | Photo-coverage grid marked nothing (it needs depth) ([#151](https://github.com/WiseLabCMU/scan4d-ios/issues/151)) | Known limit |

The plane-by-plane analysis is in [design/device-classes.md](../design/device-classes.md#first-device-scan-2026-12-07).

Still to test: one room as class 1 and as class 2 on a LiDAR device (Capture As). This room was scanned again with the live plane view in the [second run](2026-12-07-class-2-second-run.md).
