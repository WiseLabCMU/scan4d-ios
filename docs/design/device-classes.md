# Device classes on iOS: class 1 and class 2

The HVAC Scanner planning deck sorts phones into five device classes by what their AR platform
gives an app. Two of them are iOS:

| Class | Devices | What ARKit gives |
| :--- | :--- | :--- |
| 1. iOS with LiDAR | iPhone Pro since 12 Pro, iPad Pro since 2020 | Tracking at true scale, measured depth, a live mesh, RoomPlan |
| 2. iOS without LiDAR | Every other ARKit iPhone and iPad | Tracking at true scale and labelled planes; no depth of the room |

The Android prototype (scan4d-android, private, not in this repo) uses the same numbers for
classes 3 to 5 and records `device_class`, `hardware_class` and whether the class was
simulated; this app records the same fields.

This document records how scan4d-ios supports class 2, how a developer compares the two
classes, and what comes next. The behaviour is specified in
[REQ-001b](../../REQUIREMENTS.md#req-001b-lite-mode-no-lidar).

## Decisions (December 2026)

1. **Class 2 labels are ARKit's plane labels, in class 1's files.** ARKit classifies the
   planes it detects as wall, floor, ceiling, table, seat, door or window on any A12 or later
   device, LiDAR or not. A class 2 scan writes them into `roomplan.json` in the existing
   schema (`source: "arkit_planes"`), and the plane geometry into `mesh.obj` with
   `face_classes.bin`. No schema changed, so the preview, Process, export, sync and the
   server's readers take class 2 scans unchanged. The ARKit planes stay their own types in
   the app (`PlaneSample`, `FramedPlane`); only the export maps them onto RoomPlan's
   categories. The names this makes inaccurate (`roomplan.json` itself, `seat` written as
   `chair`, `ceiling` written as `unknown`) are tracked in
   [issue #148](https://github.com/WiseLabCMU/scan4d-ios/issues/148).
2. **The class 2 preview is the plane model, photo-colored.** Each plane's outline is
   filled with a 5 cm triangle grid, and the world map's sparse feature points are added as
   vertices no face uses, drawn as points. Strays far out from the rest of the points are
   left out (`PlaneModel.nearPoints`); `arkit_features.bin` keeps the full cloud. Process colors both from the saved photos, as it
   colors a class 1 mesh. The points show some of what the planes miss (furniture, clutter).
3. **Release builds keep requiring LiDAR.** Class 2 hardware runs local debug builds only.
   Dropping `UIRequiredDeviceCapabilities` would be hard to undo: App Store review generally
   refuses an update that adds a device requirement back.
4. **One walk per class to compare collection quality.** Developer Mode → Capture As runs a
   LiDAR device as class 2 (never the reverse). Each scan records the class it was captured
   as, and the capture screen shows a small "Depth estimate only" label on class 2, real or
   simulated.
5. **Class 2 shows its planes while recording.** Class 1 clears the coverage tint where the
   live mesh is. On class 2 each plane ARKit finds clears it instead and is outlined in its
   label's color (the palette of the class 1 room outlines); unlabelled planes use the mesh
   color. A wall still tinted is a wall ARKit has not found yet.
6. **A plane keeps the last label ARKit gave it.** ARKit drops labels between walks (see the
   [third walk](#third-walk-2026-12-07)), so a plane ARKit has left unlabelled keeps its last
   label: through a walk, and on a Rescan from the scan it extends, matched by plane id (ids
   survive in the world map). A newer label replaces an older one. The live outlines and the
   saved files both use it (`PlaneLabels`).

## What class 2 can label

| Level | Class 1 | Class 2 |
| :--- | :--- | :--- |
| Room structure | RoomPlan walls, floor, doors, windows, openings with sizes | ARKit planes labelled wall, floor, ceiling, door, window, where ARKit found a plane |
| Furniture | RoomPlan boxes for 16 object categories | Table and seat tops, written as boxes standing on the floor, when ARKit labels them |
| Per-face labels | Mesh classification on every mesh face | The plane's label on every plane face |
| Geometry for placing labels | Measured mesh | Planes plus sparse feature points |

## First device scan (2026-12-07)

An iPhone without LiDAR (`hardware_class` 2), one 71-second walk of an office with four
walls, a partition about 1.2 m high, two desks, two bookcases, a small cafe table, three
chairs, a half-height fridge and a half-height file cabinet. The floor is carpet tiles and
the ceiling acoustic foam, about 3.5 m up.

Capture, save, preview, Process (colorize) and a rescan that relocalized against the scan's
world map all worked. Tracking stayed normal throughout. ARKit found 24 planes:

| Planes | Count | What they were |
| :--- | :--- | :--- |
| Labelled floor | 1 | The floor, 15 m² |
| Labelled wall | 4 | Two room walls in part, the partition, a partition outside the open door |
| Labelled door | 1 | The open door and the whiteboard wall beside it |
| Unlabelled, horizontal | 10 | Three ceiling patches; seven furniture tops 0.61 to 1.15 m above the floor |
| Unlabelled, vertical | 7 | Furniture sides, 0.12 to 0.68 m² |
| Phantoms | 2 | A second "floor" 44 cm below the real one and a "wall" from 0.09 to 1.6 m below it |

- **Phantoms.** Both phantoms show the same carpet as the real floor, at the wrong depth: in
  the photos they land on the carpet. A repeating texture such as carpet tiles can fool
  depth estimated from the camera alone. Nothing can be seen under a floor that the camera
  saw from above, so the plane model now leaves out any plane lying mostly below the main
  floor and partly under it (`FramedPlane.isPhantom`; the rule as changed after the
  [second run](#second-device-run-2026-12-07)). A real step down lies beside the
  floor and is kept. The main floor is the largest floor plane, not the lowest, since the
  lowest is where phantoms appear.
- **Furniture.** ARKit found most of the furniture tops as planes but labelled none of them,
  and no plane at chair-seat height. So `roomplan.json` had no objects. On class 2,
  furniture is mainly a naming problem: [issue #152](https://github.com/WiseLabCMU/scan4d-ios/issues/152).
- **Walls.** About 7 m² of wall was found. The plain white walls and the window wall gave
  ARKit too little to detect.
- **Color.** Process colored 99.3% of the vertices, judged about 80% on target. No frame
  had depth, so the occlusion test was off for all of them:
  [issue #150](https://github.com/WiseLabCMU/scan4d-ios/issues/150).
- **Coverage.** The photo-coverage grid marked nothing, since it needs depth:
  [issue #151](https://github.com/WiseLabCMU/scan4d-ios/issues/151).
- **Diagnostics.** The export header now names the device class, the record-start line
  carries each capture's class, and the save logs one line per plane, so the next run
  explains itself.

## Second device run (2026-12-07)

The same iPhone, with the live plane view, the first phantom rule and the per-plane log. Two
scans: a 99-second walk of a large, cluttered room as a new scan, then the office again as a
Rescan that extended the first scan (89 seconds). Tracking stayed normal throughout.

The large room gave 13 planes:

| Planes | Count | What they were |
| :--- | :--- | :--- |
| Labelled floor | 1 | The floor, 34 m² |
| Labelled wall | 1 | 1.3 m² |
| Labelled ceiling | 1 | 1.1 m², 3.2 m up: the first ceiling label seen on class 2 |
| Unlabelled, horizontal | 7 | Two more ceiling patches at that height; five furniture tops 0.71 to 0.90 m above the floor |
| Unlabelled, vertical | 3 | 0.2 to 3.3 m² |

The Rescan kept the first scan's anchors, so the office's saved planes are both walks
together:

| Office planes | First scan | After the Rescan |
| :--- | :--- | :--- |
| Floor | 14.9 m² | 16.8 m² |
| Vertical (walls, door, unlabelled; no phantoms) | 12.2 m² | 17.4 m² |
| Horizontal, 2.9 m up or higher (ceiling) | 1.8 m² | 6.9 m² |
| Furniture tops, 0.6 to 1.2 m up | 2.4 m² | 4.1 m² |

- **Phantoms.** The phantom floor was left out. The phantom wall was kept: on this walk its
  top edge came up to 4 cm below the floor, inside the 5 cm margin the first rule asked of
  the whole plane. The rule now measures points 20 cm apart on the plane: a phantom has at
  least half of them 5 cm or more below the main floor, and at least a quarter of them both
  below it and right under it. That catches all three phantoms seen so far (98 to 100% of
  the two walls and 67% of the floor below and under) and keeps a wall whose bottom edge
  dips below the floor.
- **Stray feature points.** Two of the large room's 7,942 points were 12.7 and 49 km out,
  while 95% were within 4.1 m of the middle of the cloud. The office's points reached 36 m
  out, stretching `mesh.obj`'s bounds to 40 by 22 m around a room about 7 by 5 m. Every
  reader that frames on a mesh's bounds would frame on them. `mesh.obj` now leaves out a
  point farther from the middle than both 10 m and three times the distance 95% of the
  points are within.
- **Registration on planes.** The Rescan relocalized against the first scan's map in 2.2 s,
  and save registration matched 1 floor and 3 walls to the first scan's planes, bringing the
  RMS from 28.8 to 13.7 mm with a 6 cm, 1.6° correction. This is the first measure of
  registration on class 2 planes.
- **Labels change between walks.** On the Rescan the door plane and the partition's wall
  plane came back unlabelled, while four more planes were labelled wall. ARKit relabels a
  plane as it sees more of it. The saved label was then the one at Stop; since the third
  walk, a plane keeps its last label (decision 6).
- **Walls.** The large room's clutter hid most of its walls: about 4.6 m² of vertical plane
  in all. In the office, the second walk added about 5 m² of vertical plane and 5 m² of
  ceiling. How much of that the live plane view gave, rather than the second walk itself,
  this run cannot separate.

## Third walk (2026-12-07)

The office again, as a Rescan of the Rescan, with the revised phantom rule and the stray-point
filter: a 60-second walk, 19 keyframes, tracking normal throughout.

- **Phantoms and strays fixed.** Both phantoms were left out, and `mesh.obj` has no plane
  below the floor. 20 stray points were left out: the world map now reaches 156 m out, but
  `mesh.obj`'s bounds are 19 by 11 m, against 40 by 22 m before.
- **Registration failed: "no correspondence".** ARKit dropped labels again. Plane ids
  survive between walks, so each plane can be followed across the three office scans:

  | Plane | First scan | First Rescan | This walk |
  | :--- | :--- | :--- | :--- |
  | The large wall plane, 0.8 m up to the ceiling | wall | wall | unlabelled |
  | The partition | wall | unlabelled | unlabelled |
  | The open door and the whiteboard wall | door | unlabelled | unlabelled |

  Registration pairs labelled walls of 1 m² or more and needs two pairs. This walk had one
  (the end wall), so its files stayed in its raw frame. Removing the phantom was not the
  cause: the first Rescan would still have had two wall pairs without the two phantom walls,
  which had paired with each other. With the labels kept (decision 6), the large wall would
  have kept its label from the first Rescan and given the second pair.
- **12.5% of vertices gray.** All of them were never in view of this walk's 19 photos: a
  Rescan keeps the planes of the walks before it, while Process colors from the new walk's
  photos only. The first Rescan, a longer walk with 47 photos, left none gray.

## Known limits of class 2

- Blank painted walls, glass, and clutter in front of the walls give ARKit little to detect,
  so walls can be missing or partial. The live plane view shows the gaps while there is
  still time to fill them.
- ARKit often leaves furniture tops and the ceiling unlabelled, and finds no chair seats.
- ARKit's door and window labels on planes are less reliable than RoomPlan's; the first
  scan's door plane also took in the wall beside the door, and lost its label on the
  Rescan. A plane ARKit never labels stays unlabelled; one it labels once keeps the label
  (decision 6).
- A Rescan's Process colors only from its own photos: planes kept from earlier walks that
  the new walk did not see stay gray.
- Colorize runs without occlusion and the photo-coverage figures stay empty (no depth).
- On a LiDAR device capturing as class 2, ARKit may still use the sensor for plane
  detection, so simulated class 2 can look better than real class 2 hardware.
- Process's registration and ghost-proxy steps run on the plane model's files as on a class
  1 mesh. Registration pairs labelled walls only. One measure so far: a Rescan registered
  onto the first scan's planes at 13.7 mm RMS (1 floor, 3 walls matched); the next Rescan
  found one wall pair and did not register (third walk).

## Follow-ups

- **Name what ARKit leaves unlabelled (additive only):** the ceiling by geometry, furniture
  with an on-device detector during Process. Only planes ARKit left unlabelled; never in
  place of a plane label. [Issue #152](https://github.com/WiseLabCMU/scan4d-ios/issues/152).
- **Colorize occlusion from the plane model:**
  [issue #150](https://github.com/WiseLabCMU/scan4d-ios/issues/150).
- **Photo coverage without depth:**
  [issue #151](https://github.com/WiseLabCMU/scan4d-ios/issues/151).
- **A room shell** fitted from the planes where walls are missing, for the same additive
  rule.
- **A best-effort dense model on class 2.** A learned monocular-depth model on the device,
  fused into a mesh, to see what class 2 can produce without LiDAR.
- **Renaming** of the room-label file and categories:
  [issue #148](https://github.com/WiseLabCMU/scan4d-ios/issues/148).
- **Device test.** Real class 2 hardware: done twice
  ([first scan](../testing/2026-12-07-class-2-device-scan.md),
  [second run](../testing/2026-12-07-class-2-second-run.md)). Still to do: one room scanned
  as class 1 and as class 2 on a LiDAR device, recorded in [docs/testing/](../testing/).
