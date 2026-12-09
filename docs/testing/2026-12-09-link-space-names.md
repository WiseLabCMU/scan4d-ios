# Link names for adjacent spaces: device plan (2026-12-09)

A space made by Connect Adjacent or Pin & Extend is now named after its map's first space plus "(link N)": "agr office v1 (link 2)", "Lab (link 3)". The build before wrote a bare number ("agr office v1 (2)", "Lab 2"), which read like a file downloaded twice. At the first launch of this build, each linked space with the old name of its own map takes the new form and keeps its number. The rules are in [REQ-042](../../REQUIREMENTS.md#req-042-finding-a-space-in-a-stitched-map), Names.

## What was checked

| | |
| :-- | :-- |
| Unit tests | `AdjacentSpaceNameTests` (new form, reading all three forms, the one-time rename and its order with the "Adjacent to ..." sweep), with the whole `scan4d-iosTests` suite, on the iPhone 18 Pro simulator, iOS 27.0 |
| Build | Debug, this change |

## Still to be seen on a device

Install over the current build on a device that already has linked spaces with bare-numbered names, without deleting the app, so the rename runs on real data.

1. **Old names change once.** Before installing, note the names of one stitched map (for example "agr office v1", "agr office v1 (2)", "agr office v1 (3)"). After the first launch they read "agr office v1", "agr office v1 (link 2)", "agr office v1 (link 3)": same numbers, first space unchanged.
2. **Typed names stay.** A space you named yourself, in the same map or elsewhere, keeps its name. Rename one linked space by hand to "agr office v1 (4)", quit and relaunch: it stays as typed, because the rename runs only once.
3. **New spaces.** Save & Scan Adjacent, or Connect Adjacent Space from a space of that map: the new space is "agr office v1 (link 4)", the next free number.
4. **Where names show.** Grid tile, floor map room label, combined render's Maps list and Open bar, the Connected spaces row and a space's title: each reads well, and a cut name keeps its "(link N)" end.
5. **Name order.** Sort the grid by Name: "(link 2)" comes before "(link 10)".
6. **Server.** After the next sync, the Scan4D server lists the new names, as after a rename by hand.
