# Finding a space in a stitched map: simulator check and device plan (2026-12-07)

Records what was checked for [REQ-042](../../REQUIREMENTS.md#req-042-finding-a-space-in-a-stitched-map) before any device saw it, and what a device test has to cover. The device test is recorded in the [2026-12-07 closure](2026-12-07-device-test-closure.md).

## What was checked

| | |
| :-- | :-- |
| Phones | iPhone SE (3rd generation) simulator, 375 pt wide, and iPhone 17 simulator, 402 pt wide, iOS 27.2, default text size |
| Tablet | iPad (A16) simulator, iOS 27.2 |
| Build | Debug, this change on top of the button label fix ([2026-12-07 record](2026-12-07-button-labels-narrow-phone.md)) |
| Data | Nine linked spaces on two levels, generated for the check: box meshes and room models, joins between neighbours, one stair space joining the levels. No real scans |

## Result

| What | Seen on the simulators |
| :-- | :-- |
| Scans tab button | Steps grid, graph, map and back; the tab reopens in the view last used |
| Floor map | Two plans, Level 2 above Level 1, lined up as the levels are. Every room in its place and colour, a dot on each join, an arrow on both levels where the stair space joins them |
| Room names | On one line and whole, including in a room narrower than its name; a name next to a level arrow sits under the arrow; no name leaves the plan |
| Tap on a room | Opens that space. In edit mode it selects the space, and the bulk bar acts on it |
| Map header at 375 pt | The count on one row, Render together and Color on the next |
| Combined render | A tap on a mesh, on a floating name or on a Maps list row picks the space: the others dim, the list scrolls to its row, the Open bar shows above the list. Open closes the render and shows the space. The bar fits at 375 pt and on iPad |
| Connected spaces | A space's screen lists its neighbours with their map colours; a tap goes to the neighbour, and Back returns |
| Names | Unit tests only: numbering, the digit rule, the one-time renumbering, typed names left alone ([AdjacentSpaceNameTests.swift](../../scan4d-iosTests/AdjacentSpaceNameTests.swift)) |

Unit tests for the names, the colours and the plan geometry pass.

## The device checks

Written as the plan for the device test; reported as passed in the [closure](2026-12-07-device-test-closure.md).

1. **Renumbering on upgrade.** On a device that has spaces named "Adjacent to ...", install this build over the old one: each such space shows its map's numbered name, a space someone renamed keeps its name, and a second launch changes nothing. With a Scan4D server set, the next sync shows the new names there.
2. **New names.** Connect Adjacent from a space, and Save & Scan Adjacent from a running scan: the new space is "<first space> N" with the next free number.
3. **Floor map against a real building.** Rooms sit where they are and at the right size; compare with Render together for the same map. A space with no room model yet shows as a dashed square.
4. **Levels.** In a building with stairs, the storeys come out as separate plans, a half landing does not join them, and the arrows sit at the stairs.
5. **A large map.** With a few dozen linked spaces: how long the map takes to appear, whether names stay readable at the fitted scale, pinch and scroll together.
6. **Taps on small rooms.** A closet or corridor beside a large room opens the room that was meant.
7. **Combined render with real meshes.** A tap on a mesh picks its space; with room labels drawn, a tap on a label box still identifies the label. Open goes to the picked space.
8. **Connected spaces with real previews.** The row's thumbnails load, and the colours match the floor map.
