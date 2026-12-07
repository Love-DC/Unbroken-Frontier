# Unbroken Frontier — Visual Development Brief

**Status:** GPT visual-development proposal for the approved 2D route; sub-style recommendation remains subject to product-owner confirmation.  
**Research baseline:** `main @ 05dea2d84c12a0e0fae948f6c7d31b323dd3e4c7` (checked 2026-12-08).
**Current visual-direction decision:** [Issue #31 latest user decision — remain on 2D](https://github.com/Love-DC/Unbroken-Frontier/issues/31#issuecomment-7460565522).  
**Related:** [Issue #31](https://github.com/Love-DC/Unbroken-Frontier/issues/31) · [ART_DIRECTION_RESEARCH.md](ART_DIRECTION_RESEARCH.md) · [PR #45](https://github.com/Love-DC/Unbroken-Frontier/pull/45)

This document turns the cross-genre reference research into a practical visual-development brief. It is not an asset-production task list and does not change the approved rendering direction.

---

## 1. Decision boundary

### Confirmed project facts and user direction

- The game is an open-ended, infinite-map colony-management game, primarily for PC and mobile.
- The world simulation, tile coordinates, chunk streaming, fog, pathfinding and saves are currently built around a square orthogonal grid.
- The active Godot scene is a 2D `Node2D` world with a `Camera2D`, `TileMapLayer` terrain, separate overlay layers for ore / plants / trees, and separate item / building / colonist / UI layers.
- World tiles currently use a 16-world-unit grid. The terrain atlas is 16×16 px per tile and `ChunkView` sets nearest-neighbour filtering.
- The current product decision (Issue #31, latest 2026-12-07 decision record) is to continue with high-readability, hand-painted orthogonal top-down 2D; 2.5D is deferred until player feedback or playtesting identifies a concrete limitation worth its added cost.
- The user likes a dusk atmosphere, but the world must not be limited to an orange filter.
- The user wants a systemic art upgrade, with one asset category presented and approved before moving on to the next category.

### Proposal only

- Visual language candidate: **Painterly Stylized Naturalism / 风格化绘画自然主义**.
- Mood identity: **暮色边疆 / A Frontier at Dusk**.
- Current rendering route: high-quality orthogonal 2D. Compare visual languages and asset treatments within this 2D route; do not treat 2.5D as a current A/B candidate.
- No 2.5D migration, camera projection change, grid change, art import change or asset replacement is approved by this document.

The distinction matters: an artistic direction describes what the player sees; a rendering route describes how the engine produces it. They must not be decided as if they were the same choice.

---

## 2. What the reference research actually teaches us

### Firewatch: translate a visual idea into a real navigable world

The original visual idea came from Olly Moss's painting, but Campo Santo did not simply paste its colours onto a 3D world. Jane Ng's GDC talk describes the production challenge: a small world-art team, a large contiguous environment and extensive foliage; visual direction, world design and efficient production had to work together. The team eventually found that a representative vertical slice answered questions a greybox could not, including whether distances, exploration and landmarks felt right.  
Source: [Jane Ng — Making the World of Firewatch (GDC 2016 slides)](https://media.gdcvault.com/gdc2016/Presentations/Ng_Jane_MakingTheWorld.pdf)

**Lesson for Unbroken Frontier:** a mood painting is not the deliverable. We need to prove that the look survives the actual colony camera, player interaction, zoom range, fog and world streaming.

### The Wild at Heart: atmosphere can come from a coherent emotional idea

The art director described the look as being driven by mood and a personal visual voice, aiming for a comfortable yet haunting feeling. The world also contains objects that imply forgotten lives and small stories.  
Source: [Game Developer — Turning personal art into The Wild at Heart](https://www.gamedeveloper.com/design/turning-personal-art-into-wild-at-heart)

**Lesson:** environment art should suggest that the world existed before the player arrived. Ruins, abandoned tools, old paths, weathering and natural growth can tell stories without adding narrative UI or new gameplay systems.

### DREDGE: find a few visual anchors, then make the rest consistent

The lead artist described how two in-game anchors — a distinctive angular cloud treatment and a painted character — helped establish the style for the rest of the assets. The team also used rough prototypes and map-level planning to establish how environments, monsters and player routes belonged together.  
Sources: [DREDGE developer interview](https://boilingsteam.com/interview-with-dredge-developers-at-the-tgs2023/) · [Unity — Crafting DREDGE's cozy atmospheric horror](https://activation.unity3d.com/resources/crafting-dredge-cozy-atmospheric-horror)

**Lesson:** we need a small number of approved benchmark assets and an in-game benchmark scene. Do not independently invent a new style for every tree, rock, building and colonist.

### RimWorld visual mods: consistency and readability are part of the art

Vanilla Textures Expanded replaced more than 450 objects while deliberately preserving the familiar visual identity. Majestic Foliage addressed not only tree textures but also their scale, draw order and transparency so large canopies did not make the colony hard to read.  
Sources: [Vanilla Textures Expanded](https://steamcommunity.com/sharedfiles/filedetails/?id=2016436324) · [Majestic Foliage Framework](https://steamcommunity.com/sharedfiles/filedetails/?id=2899647123)

**Lesson:** an art upgrade must define the rules for the whole asset family, including layering, occlusion, selection, growth stages, and zoom—not just texture quality.

### Production principle

The GDC art-direction framework describes visual identity as broader than key art: it joins artistic, creative, technical and presentation considerations. Its pre-production material also emphasizes evaluation points and living documentation before full production.  
Sources: [GDC — Building a Visual Identity](https://www.gdcvault.com/play/1028731/Art-Direction-Summit-Building-a) · [GDC — Pre-Production: The Lies We Tell](https://gdcvault.com/play/1034593/Art-Direction-Summit-Pre-Production)

---

## 3. The proposed visual identity

### One-sentence art statement

**A hand-crafted frontier world where lush, tactile nature surrounds small pockets of human warmth, while the lands beyond the colony grow quiet, vast and unsettling.**

### Four visual pillars

1. **Natural richness** — landscapes feel composed from real materials and ecological forms, not a repeated checkerboard of coloured tiles.
2. **Human warmth** — the settlement is visibly made, used and maintained by people; wood, stone, light, smoke and work traces give it a lived-in character.
3. **Vast quietness** — the world has room to breathe. Distant landforms, tree masses, fog and restrained detail communicate scale without filling every cell with decoration.
4. **Corruption as absence and disturbance** — corrupted ground is recognizably part of this world but has lost its natural vitality. Its shape, colour and material response should contrast with healthy ecology without becoming a generic purple glow effect.

### What it should not become

- Photorealistic assets reduced to tiny unreadable sprites.
- Generic low-poly mobile-game art with smooth plastic surfaces.
- Pixel-art simply because the simulation uses a grid.
- A permanent orange sunset filter.
- A dense carpet of decorative clutter that hides work targets and resources.
- A set of unrelated styles pasted together from reference games.

---

## 4. Shape language and material language

These are proposed visual rules for exploration, not final asset specifications.

| Subject | Shape language | Material treatment | Readability priority |
|---|---|---|---|
| Terrain | Broad, irregular natural patches; soft but deliberate transitions | Layered earth, grass, stone and sand marks; controlled variation | Terrain type and walkable boundary |
| Forest | Distinct canopy silhouettes; varied size and density; clustered rather than evenly spaced | Layered leaf masses, directional highlights, darker undersides, visible trunks where appropriate | Forest boundary, tree target, colonist visibility |
| Shrubs / plants | Asymmetric clumps with clear growth silhouettes | Leaf clusters and small ground shadows; restrained highlights | Plant species/state where gameplay requires it |
| Rocks / ore | Strong mass silhouette, broken facets, mineral-specific accents | Stone planes, veins and material variation | Resource type and mineable location |
| Colonists | Human silhouette with readable head / torso / limbs and strong clothing blocks | Cloth, leather and simple equipment; avoid tiny detail that disappears at game zoom | Identity, facing, movement and work state |
| Buildings | Hand-built structural rhythm; visible roof / wall / opening hierarchy | Timber grain, joints, stone courses, metal fittings, wear | Footprint, entrance, blueprint / construction / finished state |
| Ground items | Compact icon-like silhouettes with a stable base | Wood fibres, berry colour, metal highlights | Item type, stack location and selection |
| Corruption | Uneven damaged edges, dead patches and broken natural forms | Dry, desaturated earth; bruised plum / charcoal / sickly mineral notes | Corruption boundary and its difference from ordinary terrain |

### Detail hierarchy

- **Large shapes** establish the biome and the settlement silhouette.
- **Medium forms** establish individual trees, rocks, buildings and resource patches.
- **Small details** add material quality and storytelling.
- Tiny texture noise must never be used as a substitute for a convincing large shape.

### Edge and texture rule

The terrain should read as a continuous surface, not a grid of isolated squares. A production terrain set should therefore be designed as a family:

1. base surfaces for each terrain type;
2. edge and corner transitions between compatible terrain types;
3. a limited number of deterministic surface variants;
4. occasional decals / clumps / stones / leaf litter that break repetition without obscuring gameplay.

The exact tile/atlas representation should be selected after seeing it in the current 16-unit grid. A single seamless concept image is not sufficient evidence that the implementation tiles cleanly.

---

## 5. Colour and atmosphere system

### Dusk as a signature condition, not the only condition

The preferred target moment is late afternoon moving toward dusk. Firewatch is a strong reference for a warm-light / cool-shadow relationship; DREDGE provides a useful reference for how a small pool of local light can make a settlement or dock feel safe against a more uncertain environment; borrow the colour and composition idea, not its 3D rendering route. Neither should be copied literally.

| Condition | Main relationship | Intended feeling |
|---|---|---|
| Clear daylight | Natural greens / earth neutrals, readable neutral light | Open, calm, abundant |
| Golden dusk | Warm amber sunlight against cooler blue-green shadows | Nostalgia, shelter, frontier calm |
| Overcast / rain | Softer contrast, cooler material response, wet highlights | Quiet, exposed, tactile |
| Night | Low ambient value with local warm lights; preserve gameplay silhouettes | Shelter, vulnerability, intimacy |
| Corruption | Reduced saturation, bruised cool hues and drained soil colour | Ecological loss, unease, danger |

Do not lock exact RGB/HEX values yet. They must be chosen from an actual in-engine colour script and tested against the colonist, wood, terrain and resource silhouettes.

### Colour hierarchy

- Terrain carries the broad regional colour.
- Foliage carries most of the natural variation.
- Buildings carry warmer and more neutral human-made materials.
- Colonists and selected objects receive a controlled accent colour so the player can find them.
- Corruption is distinct by both colour and form; never rely on hue alone.

---

## 6. Target scene for visual development

### Scene name: Forest-edge settlement at golden dusk

This is the proposed benchmark scene because it can expose most of the project's visual risks in one compact, representative slice.

**Required visible ingredients:**

- a grassland clearing with readable transitions into woodland;
- one shoreline or water edge and one rocky outcrop;
- dense and sparse vegetation zones;
- one small wood-built colony area, using only building types already represented in the current project;
- two or more colonists with visibly different positions / activities;
- a visible tree, stump or wood pile to communicate the existing wood loop;
- one ground-item location;
- a small corrupted patch at the edge of the healthy environment;
- a warm late-day sky / ambient environment and a local settlement light if the chosen rendering route supports it.

No new gameplay feature is implied by this scene. It is a visual test arrangement using existing world concepts and assets.

### Composition rules

- The colony is the visual anchor, but it must not dominate the entire scene.
- Forest masses frame the settlement and establish the scale of the world.
- The shoreline or rocky outcrop provides a contrasting shape and material.
- Corruption appears as an identifiable boundary, not as a random purple stain.
- Important interactive elements have a clear silhouette and enough visual separation from the ground.
- No essential resource, colonist or construction state should disappear under decorative foliage.

### Three camera reads

The exact zoom values should be taken from the running game rather than invented in this document.

| View | Required reading |
|---|---|
| Close | Material quality, tree structure, building craft, item shape and colonist action |
| Normal play | Colonists, resource locations, building state, vegetation density and corruption edge are immediately distinguishable |
| Far | Colony footprint, forest masses, water, rock and corrupted region remain recognizable as large shapes |

The normal-play view is the highest-priority acceptance view. The close view must not be optimized at the expense of normal-play clarity.

---

## 7. Compare visual languages within the approved 2D route

The current production baseline is high-readability orthogonal top-down 2D. The meaningful comparison is between 2D art treatments, using the same scene composition, logical grid, camera and gameplay interactions.

### A. Painterly stylized naturalism

- Hand-painted surface texture with material-specific brushwork rather than uniformly noisy overlays.
- Natural but designed silhouettes for trees, shrubs, rocks, ground clutter and terrain edges.
- Controlled value grouping: broad biome shapes first, object silhouettes second, small material details last.
- Soft local shadows and restrained 2D lighting to add separation without hiding gameplay information.

### B. Storybook painted illustration

- More expressive hand-drawn silhouettes, softer brush edges and stronger colour grouping.
- Slightly simplified materials with a warmer, more authored emotional character.
- Use as a visual influence for characters, foliage and settlement life; keep interactive boundaries crisp.

### C. Graphic stylized naturalism

- Strong object silhouettes, deliberate material planes and limited texture detail.
- Clear separation between terrain, foliage, colonists, items and buildings.
- Use as a control for normal/far zoom readability and for UI-adjacent objects.

### Recommended working direction (GPT proposal)

Start with A as the primary candidate, while borrowing B's warmth and C's clarity. This is a proposal for the first art pilot, not an additional confirmed product decision. Test it with actual sprite assets in the formal game scene before expanding the art family.

The current 2D route can use Godot 4.7's CanvasModulate, PointLight2D, DirectionalLight2D and LightOccluder2D where useful. Lighting remains subordinate to silhouette readability and fog-of-war visibility.  
Official documentation: [Godot 4.7 — 2D lights and shadows](https://docs.godotengine.org/en/4.7/tutorials/2d/2d_lights_and_shadows.html)

### Zoom and production criteria

| Criterion | Required result |
|---|---|
| Normal management zoom | Colonists, item types, building state, resources and corruption boundary are immediately legible |
| Close zoom | Brushwork, material, foliage structure and character action reward inspection without revealing sprite seams |
| Far zoom | Biome masses, forest edges, colony footprint and corruption remain recognizable; small details simplify rather than turn into noise |
| Fog / occlusion | Unexplored information never leaks; trees and objects do not hide essential interaction targets |
| Asset reuse | Every sprite has a stable pivot, transparent safety margin, world-space size and documented import settings |
| Mobile cost | Texture memory, overdraw, filtering and redraw cost remain bounded on the actual target device |

A 2.5D route is not part of this production task. Revisit it only if later player feedback or playtesting identifies a specific visual limitation the 2D route cannot reasonably solve.

## 8. Current project implications

Code and asset metadata checked on main show several specific constraints:

- `colony_world.tscn` currently has a `Node2D` root and `Camera2D`; world terrain and major overlays are `TileMapLayer` nodes.
- `ChunkView` loads a 64×208 terrain atlas with 16×16 tiles, four variants per terrain row, and nearest-neighbour filtering.
- The current tree and plant views generate their atlases in code. Those images are deliberately simple placeholders, not the final visual direction.
- Buildings have separate PNG source art, but the current documented import/render sizing differs from the terrain atlas path.
- `PlayerHUD` is a CanvasLayer and should remain visually independent from the world-rendering experiment.
- The current visual representation is distributed across existing TileMapLayer and Node2D views; production assets should integrate with these existing view layers rather than introduce a new rendering backend.

### The resolution issue

A 16-unit logical tile does not require the final art to be authored at 16×16 source pixels. The source resolution, on-screen display size and texture filtering are separate decisions.

Before choosing a final sprite resolution, test:
- how many screen pixels one logical cell occupies at each normal zoom;
- whether fine brush texture survives zoom-out or becomes noise;
- whether mipmaps / filtering soften important silhouettes;
- how much texture memory a complete biome family consumes.

This is a key issue to resolve before producing a full terrain atlas. Do not upscale the current 16×16 atlas and call it high-resolution art.

---

## 9. Proposed review gates

### Gate 1 — Direction approval

Deliver:
- a compact reference board grouped by purpose, not by game title;
- one sentence of creative vision and four visual pillars;
- a clear list of inclusions and exclusions;
- three visual benchmark descriptions: healthy nature, warm settlement, corrupted frontier.

Pass condition: the proposed identity is understood and accepted before asset production expands.

### Gate 2 — Visual target

Deliver the same benchmark scene in two distinct 2D art treatments, keeping the orthographic projection, logical grid, camera, gameplay content and composition fixed:
- **A — Painterly Stylized Naturalism:** the leading proposal, with hand-painted material texture and natural, authored silhouettes.
- **C — Graphic Stylized Naturalism:** a readability-control alternative, using stronger shape grouping, clearer material planes and more restrained texture detail.

The comparison is within the user-confirmed 2D route; it is not a 2D-versus-2.5D test. Use the same scene content, object positions, zooms and gameplay information in both treatments. Do not present unrelated images as an A/B comparison. The sub-style is still a proposal and this gate is not authorized until the product owner chooses to review the actual samples.

Pass condition:
- the normal-play view is readable;
- the close view shows convincing material quality;
- the far view has clear regional composition;
- important gameplay silhouettes remain legible;
- no new gameplay system is implied by decorative elements.

### Gate 3 — In-engine validation

Use a disposable art-test scene or isolated worktree, not mainline changes. Validate:
- the exact camera and zoom range used in the game;
- grid alignment and world picking;
- tree / building / colonist occlusion;
- chunk edge continuity and chunk load / unload;
- representative dense foliage;
- real-time performance at the target PC and a representative mobile device.

No performance result is to be claimed until WorkBuddy records actual measurements on the target hardware.

Pass condition: the selected rendering treatment demonstrates a clear overall benefit without unacceptable gameplay, performance or implementation cost.

### Gate 4 — Art Bible

Only after Gate 2 and Gate 3, publish the production standard:
- colour scripts and value hierarchy;
- shape language and silhouettes;
- terrain / foliage / building / colonist / item style sheets;
- scale and source-resolution rules;
- material and texture rules;
- animation and lighting standards;
- occlusion, selection and readability rules;
- import settings and accepted file formats;
- named benchmark assets used for future consistency checks.

### Gate 5 — Category-by-category production

Produce one category at a time. Recommended order:

1. **Terrain surface family** — base materials, edges / corners, transitions and restrained surface variation.
2. **Vegetation family** — one tree species, shrub and ground cover, including scale and occlusion behaviour.
3. **Colonist** — one approved human style, silhouette, facing and basic work / walk states.
4. **Core buildings** — one wood structure family, with blueprint / construction / finished state treatments.
5. **Ground resources and items** — one coherent icon / world-object treatment.
6. **Corruption and environment effects** — ground damage, particles, lighting response and ambient effects.
7. **UI polish** — only after world colours and scale are stable.

The sequence can change if an in-engine test proves a different category is the stronger visual anchor, but each category must be reviewed in the full scene before expanding.

---

## 10. First production-quality benchmark assets

Do not attempt a full asset pack. The first art sample should be deliberately small and representative:

- one grass surface;
- one grass-to-stone or grass-to-shore transition;
- one base forest floor;
- one mature tree silhouette;
- one small shrub;
- one natural rock;
- one wood building segment;
- one colonist;
- one corrupted ground sample.

The visual target is not complete until these samples work together in the actual game camera. Individual transparent PNG previews are only secondary checks.

---

## 11. What remains unresolved

These are legitimate future decisions, but none needs to be pushed onto the user as a technical questionnaire:

- precise camera elevation and zoom range;
- differences between the approved 2D visual-language candidates;
- final source resolutions and filtering;
- precise palette values;
- final material / brush treatment;
- production format and atlas organization.

GPT should investigate and recommend these from working comparisons and measured evidence. Only a genuine product-direction change or a major irreversible cost should be escalated for explicit approval.

---

## 12. Reference sources

- [Jane Ng — Making the World of Firewatch (GDC 2016 slides)](https://media.gdcvault.com/gdc2016/Presentations/Ng_Jane_MakingTheWorld.pdf)
- [Game Developer — Turning personal art into The Wild at Heart](https://www.gamedeveloper.com/design/turning-personal-art-into-wild-at-heart)
- [DREDGE developer interview — visual anchor assets and map planning](https://boilingsteam.com/interview-with-dredge-developers-at-the-tgs2023/)
- [Unity — Crafting DREDGE's cozy atmospheric horror](https://activation.unity3d.com/resources/crafting-dredge-cozy-atmospheric-horror)
- [GDC — Building a Visual Identity: An Art Direction Framework](https://www.gdcvault.com/play/1028731/Art-Direction-Summit-Building-a)
- [GDC — Pre-Production: The Lies We Tell](https://gdcvault.com/play/1034593/Art-Direction-Summit-Pre-Production)
- [RimWorld — Vanilla Textures Expanded](https://steamcommunity.com/sharedfiles/filedetails/?id=2016436324)
- [RimWorld — Majestic Foliage Framework](https://steamcommunity.com/sharedfiles/filedetails/?id=2899647123)
- [Godot 4.7 — 2D lights and shadows](https://docs.godotengine.org/en/4.7/tutorials/2d/2d_lights_and_shadows.html)
- [Godot 4.7 — Mesh LOD](https://docs.godotengine.org/en/4.7/tutorials/3d/mesh_lod.html)
- [Godot — Optimizing 3D performance](https://docs.godotengine.org/en/stable/tutorials/performance/optimizing_3d_performance.html)

---

**Status reminder:** this brief is a proposal. It does not alter the existing Issue #31 art-direction decision or approve a rendering migration. The next meaningful approval target is the visual direction and the same-scene visual target—not an individual sprite pack.
