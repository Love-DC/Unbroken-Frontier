# Unbroken Frontier — Art Update (2026-12-06)

This additive update replaces the two P0 runtime-generated art placeholders identified by `docs/technical/issue-31-playable-slice/ASSET_PLAN.md`: colonist body frames and ground-item icons. Existing terrain and building assets are intentionally unchanged.

## Confirmed art direction

- Hand-painted / detailed 2D colony-builder art.
- Orthogonal top-down projection only; keep the existing 16×16 world grid.
- Preserve the current orange colonist identity colour.
- Transparent PNG assets; no text, UI, item counts, costs or gameplay state baked into pixels.

## Contents

- `characters/colonist_sheet_4x.png` — four 64×64 source frames in one row: idle, walk A, walk B, work. Draw at 16×16 world size (scale 0.25). Horizontal flip may continue to provide left/right facing.
- `items/item_icons_4x.png` — three 64×64 source cells: `wood.log`, `plant.material`, `food.berry`. Draw each icon inside the existing 12×12 item viewport. `food.berry` is staged for MVP-04A but must not be referenced by runtime until that item is registered.
- `manifest.json` — frame/cell order, dimensions, and integration constraints.
- `source/colonist_source_original.png` — original generated character sheet retained for later retouching.

## Important boundaries

- This package is art-only. It does not change gameplay, save schemas, plant ecology, item registration, fog, chunk streaming, or the terrain/building assets.
- `plant.material` remains a non-food material. The berry item is a separate identity.
- No new building becomes placeable because an image exists.
- WorkBuddy must import the files in Godot 4.7.2, wire them into `ColonistArt` and `ItemView`, verify texture filtering/alpha/pivots, and run the affected GUI/readability tests before the assets are considered integrated.
