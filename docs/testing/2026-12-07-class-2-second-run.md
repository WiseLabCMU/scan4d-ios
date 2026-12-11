# Device scans: class 2 hardware, second run and third walk (2026-12-07)

Second run on real class 2 hardware (no LiDAR) for [REQ-001b](../../REQUIREMENTS.md#req-001b-lite-mode-no-lidar), PR #149, after the [first scan](2026-12-07-class-2-device-scan.md).

| | |
| :-- | :-- |
| Device | The same iPhone without LiDAR, iOS 27.2.1 (`hardware_class` 2, `device_class_simulated` false) |
| Build | App 0.11.0, Release configuration installed from Xcode, branch `feat/device-class-2` with the live plane view, the first phantom rule and the per-plane log |
| Scans | A large, cluttered room (a new scan, 99 s walk); then the office from the first scan again, as a Rescan that extended that scan (89 s walk) |
| Evidence | Diagnostics export `scan4d-diagnostics-2026-12-07T19-07-06Z.txt` and the office rescan's Scan4D export, held by the maintainer (not in this repo) |

| Step | Observed | Result |
| :-- | :-- | :-- |
| Capture | Both walks as class 2: RoomPlan not started, no depth on any frame, tracking normal throughout; 40 and 47 keyframes | Pass |
| Save | Large room: 13 planes and 7,942 feature points became 25,973 vertices and 34,612 faces; `roomplan.json` 3 surfaces, 0 objects; `saveScan` 139 ms on the main thread. Office rescan: 34 planes (the first scan's carried forward) and 10,378 points became 30,574 vertices and 37,326 faces; 9 surfaces, 0 objects | Pass |
| Rescan | Relocalized against the first scan's world map in 2.2 s. Save registration matched 1 floor and 3 walls to the first scan's planes: RMS 28.8 mm before, 13.7 mm after, a 6 cm and 1.6° correction applied | Pass |
| Process | Colorize: large room 25,971 of 25,973 vertices in 7.4 s; office 30,563 of 30,574 in 9.1 s; no occlusion test ([#150](https://github.com/WiseLabCMU/scan4d-ios/issues/150)) | Pass, with that limit |
| Phantom rule | Office: the phantom floor (44 cm down) was left out. The phantom wall was kept: on this walk its top edge was 4 cm below the floor, inside the 5 cm margin the rule asked of the whole plane. The rule now asks it of half the plane | Fixed in PR #149 |
| Feature points | Large room: two points, 12.7 and 49 km out, went into `mesh.obj` as vertices. Office: points up to 36 m out stretched `mesh.obj`'s bounds to 40 by 22 m around a room about 7 by 5 m. Such strays are now left out of `mesh.obj` | Fixed in PR #149 |
| Labels | Large room: floor, one wall and one ceiling plane, the first ceiling label seen on class 2. Office: the door plane and the partition's wall plane came back unlabelled, and four more planes were labelled wall. Furniture tops unlabelled in both ([#152](https://github.com/WiseLabCMU/scan4d-ios/issues/152)) | Findings |
| Walls | Large room: about 4.6 m² of vertical plane in all; the clutter hid most of the walls. Office: vertical planes grew from 12.2 to 17.4 m² with the second walk | Findings |

## Third walk: the office Rescan again

| | |
| :-- | :-- |
| Build | As above, plus the revised phantom rule and the stray-point filter |
| Scan | The office again, as a Rescan that extended the first Rescan (60 s walk) |
| Evidence | Diagnostics export `scan4d-diagnostics-2026-12-07T21-49-13Z.txt` and the scan's Scan4D export, held by the maintainer (not in this repo) |

| Step | Observed | Result |
| :-- | :-- | :-- |
| Capture | As class 2, tracking normal throughout, 19 keyframes; relocalized against the first Rescan's map in 3.5 s | Pass |
| Save | 39 planes and 13,854 feature points became 38,427 vertices and 45,532 faces; 7 surfaces, 0 objects; `saveScan` 104 ms on the main thread | Pass |
| Phantom rule | Both phantoms left out (the wall, its top 5 cm below the floor, and the floor 44 cm down); no plane below the floor in `mesh.obj` | Pass |
| Feature points | 20 strays left out of `mesh.obj` (the world map now reaches 156 m out); `mesh.obj`'s bounds 19 by 11 m | Pass |
| Registration | "No correspondence": the large wall plane (0.8 m up to the ceiling) came back unlabelled, leaving one wall pair where two are needed; this scan stayed in its raw frame | Fail; labels now kept, in PR #149 |
| Process | Colorize: 33,612 of 38,427 vertices in 3.5 s; the 12.5% left gray were never in view of this walk's photos (planes kept from earlier walks) | Pass, with that limit |

The plane-by-plane analysis is in [design/device-classes.md](../design/device-classes.md#second-device-run-2026-12-07) and [its third walk](../design/device-classes.md#third-walk-2026-12-07).

Still to test: one room as class 1 and as class 2 on a LiDAR device (Capture As).
