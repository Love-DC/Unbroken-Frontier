Unbroken Frontier - Art Preproduction Pack

Projection: orthogonal top-down (do not use isometric/diamond projection)
World grid tile: 16 x 16 px
Art direction: hand-painted / detailed 2D colony-builder sprites

TERRAIN
- terrain/terrain_atlas_16x16.png: current terrain atlas candidate for 16px tiles.
- terrain/terrain_atlas_preview.png and terrain_showcase_preview.png: previews.
- Preserve fog-of-war behavior in ChunkView: unexplored remains black/hidden; explored-but-hidden uses dimmed remembered terrain.

BUILDINGS
- buildings/building_sprite_sheet_clean.png: extracted sprite sheet with generated checkerboard background removed.
- Separate PNGs are provided for wood_wall, wood_door, research_bench, small_cabin, workshop, stone_furnace, campfire, wood_floor.
- manifest.json declares footprints, labels and current intended status.
- PNGs are authored at 4x tile display scale. Base tile remains 16px; e.g. 1x1 sprites are 64x64 and a 2x1 research bench is 128x64. Render at 0.25 world scale or import as 4x sprite assets while preserving the 16px world grid.

IMPORTANT
- These are first-pass candidate assets, not yet committed to the Godot repository or wired into scenes/scripts.
- Only the research bench exists as a placeable building in current main. Other building sprites are visual candidates for later implementation; do not enable non-existent gameplay simply because art is present.
- Keep art separate from gameplay state. Do not bake IDs, item counts, costs or construction states into sprite pixels.
- Build ghosts, completed states, damage, selection and fog tint should be runtime overlays/materials, not separate baked screenshots.
