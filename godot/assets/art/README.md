# Art assets (Issue #33)

Imported from the ChatGPT preproduction pack `unbroken_frontier_art_preproduction_pack.zip`.
The original pack layout is preserved; the pack README is kept verbatim as
`SOURCE_README.txt`, and the per-asset declaration as `buildings/manifest.json`.

Everything here was copied byte for byte from the pack. Nothing was recoloured,
cropped, re-scaled or re-generated, and no preview sheet is used as a game asset.

## Terrain

`terrain/terrain_atlas_16x16.png` — 64x208 px, 16x16 px tiles, 4 columns x 13 rows.

| rows | content |
|---|---|
| 0-5 | ocean, beach, grass, forest, stone, snow — 4 visual variants each |
| 6 | unexplored fog mask, solid black |
| 7-12 | the same six terrains, dimmed for explored-but-hidden memory |

Import: lossless, no mipmaps, nearest filtering (1:1 pixels).
The variant per cell is chosen from the absolute world coordinate in
`ChunkView.variant_for()`, so a reloaded chunk repaints identical tiles.

## Buildings

8 PNGs, authored at 4x tile resolution (16 px world grid), transparent background,
imported lossless with mipmaps and drawn at `footprint * 16 px`.

| asset | footprint | status |
|---|---|---|
| `research_bench.png` | 2x1 (128x64) | **painted** — the only placeable building |
| `wood_wall.png` | 1x1 (64x64) | imported, registered, **not paintable** |
| `wood_door.png` | 1x1 (64x64) | imported, registered, **not paintable** |
| `small_cabin.png` | 2x2 (128x128) | candidate art only, never instantiated |
| `workshop.png` | 2x2 (128x128) | candidate art only, never instantiated |
| `stone_furnace.png` | 2x2 (128x128) | candidate art only, never instantiated |
| `campfire.png` | 1x1 (64x64) | candidate art only, never instantiated |
| `wood_floor.png` | 1x1 (64x64) | candidate art only, never instantiated |

`wood_wall` / `wood_door` are listed in `BuildingView.REGISTERED_NOT_PAINTED`:
the files ship with the game, but `BuildingTypes` has no footprint, cost or
behaviour for them, so painting them would fake a building the player cannot
build. The remaining five are pure candidates and are not referenced by any
scene or script.

Art stays separate from gameplay state: no ids, counts, costs or construction
states are baked into the pixels.
