# See-through room shell: simulator check and device plan (2026-12-07)

Records what was checked for the see-through room shell of [REQ-028](../../REQUIREMENTS.md#req-028-semantic-labeling) before any device saw it, and what a device test has to cover. The requirement stays "device test pending" until a dated file here records that test.

## What changed

In the labels-only view of the 3D preview (mesh hidden, boxes filled), a wall, floor or ceiling is filled on its room side only. From outside it keeps its outline and has no fill, so the room's contents show. A tap from outside passes over it and names what is behind it, in the outline view as well. Doors, windows, openings and objects are unchanged.

A wall's room side is the side the device stood on while scanning, with a clear line to the wall on the floor plan. A wall scanned from both sides, and a wall no capture position had a clear line to, stay filled from both sides.

## What was checked

| | |
| :-- | :-- |
| Phone | iPhone 17 simulator, 402 pt wide, iOS 27.2 |
| Build | Debug |
| Data | Nine linked box rooms on two levels, generated for the check: four walls, a floor, a door, a table and a chair each, with capture positions inside each room. No real scans, no ceilings |

## Result

| What | Seen |
| :-- | :-- |
| Room from outside, above | Near walls show as outlines only; the floor, the far walls, the door, the table and the chair show through them |
| Room from outside, at eye height | The same: the near walls are outlines, the far walls are filled |
| Room from inside | Every wall and the floor are filled. One layer of fill where there were two on the same plane, so the colour is slightly less bright than before |
| Room from below the floor | The floor is an outline only; the table, the chair and the walls' room sides show through it |
| The same views before this change | From outside the near walls cover the room in their fill and the furniture is hard to make out |
| Combined render | Nine rooms together behave as one room does: near walls of every room are outlines, and the furniture of all rooms shows |
| Tap from inside on a wall | Names the wall (unit test, drawn in the app's window) |
| Tap from outside on a wall with a table behind it | Names the table (same unit test) |

The views from known camera positions were drawn by a temporary test that is not part of this change. No screen layout changed, so no narrow-phone check was needed.

Unit tests ([RoomShellTests.swift](../../scan4d-iosTests/RoomShellTests.swift), [RoomShellSceneTests.swift](../../scan4d-iosTests/RoomShellSceneTests.swift)) cover the side rule: a rectangular room, a wall whose normal points outward, an L-shaped room, a partition scanned from both sides, two rooms back to back, a scan with no poses, stray poses beyond a wall, another storey, floors and ceilings, both layouts of `transforms.json` with a registration applied, the fill's geometry, and the whole build from a scan's files.

## Still to be seen on a device

1. **A real room.** Open a processed room scan, tap the label view button until the mesh is hidden and the boxes are filled, and orbit: from outside, each near wall is an outline and the furniture shows; from inside, the walls are filled.
2. **Every wall of the room.** No wall is filled on its outer side only. A wall that is filled from both sides in a room scanned from inside is a miss worth a note: which wall, and what stood between it and the scanning path.
3. **Walls behind furniture or in an alcove.** A wall seen only past a column, a cabinet or a corner still gets its room side.
4. **A partition.** In a scan that walked both sides of a wall, that wall is filled from both sides.
5. **Two linked rooms in the combined render.** Each room's walls open toward the viewer; the wall between the rooms does not hide either room.
6. **An older scan.** A scan saved before poses used the row layout opens the same way. A scan with no saved poses shows every wall filled from both sides, as before.
7. **Taps.** From outside, a tap on a wall's outline area names the table, chair or far wall behind it; from inside it names the wall. Check both the filled view and the outline view over the mesh.
8. **Floor from below.** Orbit under the room: the floor is an outline, and the room shows through it.
9. **Ceilings.** RoomPlan does not report ceilings, so none were drawn here. A ceiling in a room model is filled from below only; so far that is unit-tested, not seen.
