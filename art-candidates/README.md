# 美术候选与来源归档（2026-12-15）

> **这里全部是候选/档案材料，不是正式游戏资产。**
> 本目录位于 `godot/` 之外，没有 `.import`、`.tres`、场景或脚本引用，Godot 不会加载它。
> 按 `README.md`（接手说明）与 #56：候选美术须在独立目录 / `art/` 分支做对照，产品负责人按版本确认前，禁止把资产、导入配置或试验场景带入主线或常规包。

本目录由 2026-12-15 的本地整合任务从本机收集并归档，未修改原文件；`main` 未被改动。

## 目录清单

| 路径 | 来源 | 与 main 的关系 | 判定与建议 |
| --- | --- | --- | --- |
| `2026-12-04-preproduction-pack/` | `C:\Users\25697\Downloads\unbroken_frontier_art_preproduction_pack.zip`（解包全量，SHA-256 `c1312884e543e29a…`） | 其中 `buildings/*.png`、`buildings/manifest.json`、`terrain/terrain_atlas_16x16.png` 与 main 的 `godot/assets/art/buildings/*`、`terrain/terrain_atlas_16x16.png` **逐字节一致**；`README.txt` 与 main 的 `SOURCE_README.txt` 一致 | 已集成（#33）。此处补回原始整包，包括未入库的 `building_sprite_sheet_clean.png`、`building_assets_preview.png`、`terrain_atlas_preview.png`、`terrain_showcase_preview.png`，仅作来源存档。`small_cabin` / `workshop` / `stone_furnace` / `campfire` / `wood_floor` 在原包中即为“候选、未实例化”，保持该状态。 |
| `2026-12-06-art-update/` | `C:\Users\25697\Downloads\unbroken_frontier_art_update_2026-12-06.zip`（原样解包，SHA-256 `49642118a0f2490c…`）。工作区 `E:\Unbroken-Frontier\unbroken_frontier_art_update_2026-12-06\` 是空目录，内容以 zip 为准 | **未集成**。文件名/哈希未在 main 或任何分支历史出现 | **待产品负责人确认的候选美术**。包含 4 帧殖民者（idle / walk_a / walk_b / work，64×64×4）与 3 个物品图标（wood.log / plant.material / food.berry，64×64×3），另有原始角色源图和预览。它与 main 当前使用的 #104 手绘角色 `frontier_worker.png` 及物品绘制方式不是同一套；是否采用需先做独立 `art/` 分支实机对照与 #56 视觉确认，不应直接覆盖主线。`food.berry` 当时是“暂存”，当前 main 已有浆果物品与绘制。 |
| `raw-boards/2026-12-04-building-icons-board.png` | `C:\Users\25697\Downloads\殖民地建筑与设施图标合集.png`（SHA-256 `5704e77ce5e5278b…`） | 未入库；内容与 2026-12-04 预制作包的建筑图标板对应（棋盘格背景尚在） | 原始美术板/参考，不适合直接运行时使用；对应内容已通过预制作包集成。 |
| `raw-boards/2026-12-04-colony-building-icons-board.png` | `C:\Users\25697\Downloads\殖民地建设像素风建筑图标合集.png`（SHA-256 `efc590d3ac3903c9…`） | 未入库；16 格图标板含研究台、木仓、工坊、风力/太阳能发电机、导线、床、篝火、墙/门、石墙、扫描器、钻机、储物架、路灯，棋盘格背景尚在 | **候选参考图**。与 main 现有手绘设施图集（`frontier.png` / `homestead.png` / `timber_facilities.png` 等）风格、比例和格子定义均未对齐；未做切图、去背或导入。是否作为后续设施图标来源需产品负责人确认。 |
| `drafts/2026-12-14-worker-sheet-exp-184c8f49-superseded.png` | `C:\Users\25697\.codex\generated_images\01a2706f-e5b7-7892-afd6-04968d7bfb3c\exec-184c8f49-ceda-47ea-bacd-8244e3e58a3f.png`（SHA-256 `cba389ffd8349d3b…`） | **未集成**；属于被替代的早期候选。现行 main 的 `godot/assets/art/colonists/frontier_worker.png` 对应另一张生成图 `exec-217ed2cf-…`（SHA-256 `4a812e44…`，已入库） | 草稿档案。保留仅为追溯角色选型；不要接入运行时。 |

## 生成图片与 main 的对应关系（Codex generated_images）

`C:\Users\25697\.codex\generated_images` 下 11 张生成图中，10 张与 main 已跟踪文件哈希一致（已集成，不需要重复上传）：

- `exec-36700a3e-…` → `godot/assets/art/terrain/frontier_ground.png`
- `exec-b91436a7-…` → `godot/assets/art/plants/frontier_plants.png`
- `exec-729d14eb-…` → `godot/assets/art/ore/frontier_ore.png`
- `exec-217ed2cf-…` → `godot/assets/art/colonists/frontier_worker.png`
- `exec-1d651983-…` → `godot/assets/art/trees/woodland.png`
- `exec-38a4c38c-…` → `godot/assets/art/facilities/timber_facilities.png`
- `exec-c081aca5-…` → `godot/assets/art/facilities/frontier.png`
- `exec-a15440d9-…` → `godot/assets/art/facilities/homestead.png`
- `exec-788d9795-…` → `docs/technical/evidence/painted-ground/modules/oak.png`
- `exec-addefd86-…` → `docs/technical/evidence/painted-ground/modules/approved.png`

唯一未入库的是上面 `drafts/` 中的 `exec-184c8f49-…`。

## 墙体、门、地形、建筑、人物、设施、生成脚本

- **墙体/门**：main 已集成 `godot/assets/art/facilities/wood_tiles.png`、`door_closed.png` 及 `godot/scripts/world/timber_view.gd`；离线生成脚本 `godot/scripts/dev/oak_atlas.gd`、`slice_modules.gd`，参考源图在 `docs/technical/evidence/painted-ground/modules/`（`approved.png`、`oak.png`、`door_closed/half/open.png` 等）。本地没有发现未同步且可用的墙体/门新成果。
- **地形/植被/矿石/人物/设施图集**：主线已包含手绘试玩贴图与对应 `painted_*.gdshader`；生成/验证脚本和参考图已随提交入库。仍属试玩资源，不是最终确认美术。
- **测试场景**：`godot/scenes/dev/art_assets_test.tscn`、`art_scene_test.tscn`、`art_shot_test.tscn` 及 `godot/scripts/dev/painted_*_test.gd`、`art_integration_driver.gd` 均在 main。
- **本分支来源归档**：`docs/consolidation/evidence/788f2b1-playtest/` 是 788f2b1 的最终试玩效果截图（不是正式美术）；`docs/consolidation/archive/` 是过时/在途本地修改的补丁存档。

## 原始文件校验（SHA-256 前 16 位）

| 原文件 | 哈希 |
| --- | --- |
| `unbroken_frontier_art_preproduction_pack.zip` | `c1312884e543e29a` |
| `unbroken_frontier_art_update_2026-12-06.zip` | `49642118a0f2490c` |
| `殖民地建筑与设施图标合集.png` | `5704e77ce5e5278b` |
| `殖民地建设像素风建筑图标合集.png` | `efc590d3ac3903c9` |
| `exec-184c8f49-…png` | `cba389ffd8349d3b` |
