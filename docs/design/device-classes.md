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
   vertices no face uses, drawn as points. Process colors both from the saved photos, as it
   colors a class 1 mesh. The points show some of what the planes miss (furniture, clutter).
3. **Release builds keep requiring LiDAR.** Class 2 hardware runs local debug builds only.
   Dropping `UIRequiredDeviceCapabilities` would be hard to undo: App Store review generally
   refuses an update that adds a device requirement back.
4. **One walk per class to compare collection quality.** Developer Mode → Capture As runs a
   LiDAR device as class 2 (never the reverse). Each scan records the class it was captured
   as, and the capture screen shows a small "Depth estimate only" label on class 2, real or
   simulated.

## What class 2 can label

| Level | Class 1 | Class 2 |
| :--- | :--- | :--- |
| Room structure | RoomPlan walls, floor, doors, windows, openings with sizes | ARKit planes labelled wall, floor, ceiling, door, window, where ARKit found a plane |
| Furniture | RoomPlan boxes for 16 object categories | Table and seat tops, written as boxes standing on the floor |
| Per-face labels | Mesh classification on every mesh face | The plane's label on every plane face |
| Geometry for placing labels | Measured mesh | Planes plus sparse feature points |

Known limits of class 2:

- Blank painted walls give ARKit little to detect, so walls can be missing or partial.
- ARKit's door and window labels on planes are less reliable than RoomPlan's.
- Furniture other than a table or seat top gets no label.
- On a LiDAR device capturing as class 2, ARKit may still use the sensor for plane
  detection, so simulated class 2 can look better than real class 2 hardware. Confirm
  findings on a real class 2 device with a debug build.
- Process's registration and ghost-proxy steps run on the plane model's files as on a class
  1 mesh; how well they work on planes is not yet tested on a device.

## Follow-ups

- **Labels ARKit misses (additive only).** An on-device image detector placing objects on
  the planes (the Android prototype uses EfficientDet-Lite0), or a room shell fitted from the
  planes where walls are missing. Only where they add classes or surfaces ARKit misses; they
  must not replace the plane labels.
- **A best-effort dense model on class 2.** A learned monocular-depth model on the device,
  fused into a mesh, to see what class 2 can produce without LiDAR.
- **Renaming** of the room-label file and categories:
  [issue #148](https://github.com/WiseLabCMU/scan4d-ios/issues/148).
- **Device test.** One room scanned as class 1 and as class 2 on a LiDAR device, and once on
  real class 2 hardware, recorded in [docs/testing/](../testing/).
