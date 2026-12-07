# Button labels on a narrow phone: simulator check and device plan (2026-12-07)

Records what was looked at for the rule "a button's words stay on one line" ([CONTRIBUTING.md](../../CONTRIBUTING.md), Code Style), what changed, and what still has to be seen on a device.

## What was checked

| | |
| :-- | :-- |
| Narrow phone | iPhone SE (3rd generation) simulator, iOS 27.2, 375 pt wide, default text size |
| Tablet | iPad (A16) simulator, iOS 27.2 |
| Build | Debug, `main` at `e2331f4` for "before", this change for "after" |
| Data | Nine linked spaces on two levels, generated for the check (box meshes and room models, no real scans) |

Every screen the simulator can reach was walked and screenshotted on the narrow phone, before and after: Dashboard, Capture (as far as the permission screen), Server, Scans (grid, graph, edit mode in both), a space's screen and its edit mode, the scan viewer, the combined 3D render (Maps list, Adjust panel), Settings with Developer Mode off and on, and the User Guide. The capture alignment panel cannot be reached without a camera; it was drawn off screen at 375, 402, 440 and 820 pt.

## Found and fixed

| Where | Before, at 375 pt | After |
| :-- | :-- | :-- |
| Scans tab, edit bar (Delete, Sync, Share, Process, Color) | "Process" broken over two lines as "Proce" / "ss"; the same on a 402 pt phone | One line each. The buttons are no longer equally wide: the trash icon and the short words give room to "Process" |
| A space's edit bar (Delete, Share, Process, Color) | "Process" touched both edges of its button | 8 pt clear of the edges, full size |
| A space's screen, Rescan Space and Connect Adjacent | "Connect Adjacent" ran edge to edge in its button | Inside the button with padding, slightly smaller |
| Cluster card header in the graph view (count, Render together, Color) | Render together cut off by the screen edge and Color off screen until scrolled sideways. With a cluster narrower than the screen the three were squeezed into the width and broke inside words | The count on one row, the buttons on the next, all within the screen. In edit mode Select Cluster goes under the count |
| Capture alignment panel (Cancel, Place Connector & Start Scanning) | The confirm button's words on four lines at 375 and 402 pt, two lines at 440 pt | The confirm button on its own row, one line, with Cancel under it. Side by side on iPad as before |
| Developer Mode, Active and Ghost Scan Wireframe | Nine colour names in one segmented control, cut to "Red Gr… Bl… Ye… C… M… W… Gr… Bl…" | On iPhone a menu beside the title showing the colour's dot and full name. Segmented on iPad as before |

On the iPad simulator the graph header, both edit bars and the space screen look the same before and after.

## Looked at, nothing to change

Dashboard cards with no device paired, the Server tab, the scan viewer's toolbar (icons), the Maps list and Adjust panel of the 3D render, the everyday Settings, the other Developer Mode rows, the User Guide. Two list rows wrap at a word boundary ("Keep 360° Originals on Camera", "Restore Default Developer Options"); those read naturally and were left.

## Still to be seen on a device

The simulator has no camera, no paired hardware and no real scans, so these were read in the code or drawn off screen only:

1. Capture alignment panel on an iPhone, in the Connect Adjacent flow: the two buttons stacked, the confirm button's words on one line, both easy to hit.
2. Dashboard with glasses paired (Configure, Disconnect) and with a 360° camera added (Connect or Disconnect, Test Shutter): expected to fit, not seen.
3. Capture screen overlays on an iPhone: the relocalization timeout card (Try Again, Go Back) and the stop menu.
4. Scan viewer with a timeline of two or more scans: the A/B flip controls.
5. Combined render with a correction on offer: Autocorrect all and Clear in the Maps list footer.
6. Both edit bars on the smallest iPhone in hand, with real names and counts.

## Seen, not part of this change

On the simulator's Capture tab, where camera permission is never granted, the capture controls (Analyze, the record button and its caption) are drawn over the Grant Permissions button of the permission screen. It is an overlap, not a label that fails to fit, and was left as found.
