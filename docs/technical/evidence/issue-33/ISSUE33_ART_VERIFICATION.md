# Issue #33 真实地表 TileSet 与建筑 Sprite 接入：实现与本地验证

**状态：** 已实现 · 本地已验证（**不是** CI 结果）
**分支：** `feat/issue-33-terrain-art`
**验证 HEAD：** `8e5887567de116dfdb784213a4921cd9861c4b4d`
**基线：** `4c966b72f2616bdccae04638622f3c6e82310c57`（`main`，PR #29 已合入）
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`
**系统：** Windows 11 专业版 build 26300
**日期：** 2026-12-04
**GitHub Actions：** 本分支没有对应 workflow run。下表全部是本机真实运行结果，不能表述为 CI 通过。

---

## 1. 结论

正式殖民地场景已经把运行时纯色占位图换成美术预生产包的真实素材，玩法与存档格式未动。

- 素材完整性（headless）：**60/60 通过** —— atlas 几何、迷雾行纯黑、暗化行逐行更暗、8 个建筑 PNG 尺寸与 alpha、manifest 与实际文件一致。
- 正式场景 `colony_world.tscn`（headless）：**50/50 通过** —— 地形行走真实行、迷雾三态、区块卸载/重载变体一致、负坐标稳定、研究台为真实 Sprite。
- 真实图形窗口（主菜单 → 进入殖民地）：**11/11 通过**，5 张 1280×720 截图。
- 原有 15 套回归：**15/15 `exit=0`，819 条断言 0 失败**，逐套件断言数与 `main` 基线**完全一致**（第 7 节）。
- 错误/警告集与 `main` 基线**逐条相同**，没有新增 `SCRIPT ERROR` / `Parse Error` / 资源加载失败（第 7 节）。
- 存档安全：整套 sweep 的**每一个阶段**都跑在隔离的 `APPDATA` 下；真实用户数据 91 个文件前后 md5 清单**完全一致**，`saves/default/world.json` 仍为 `c69b5c6e…`。

木墙、木门按 Issue 要求**只导入、不开放**：贴图与 manifest 就位，`BuildingView` 将其登记为"不可放置"，殖民地场景里没有任何 UI 或命令能把它们画出来（`wood_wall_not_placeable`、`wood_door_not_placeable` 为通过状态）。

---

## 2. 变更范围

| 文件 | 行数 | 作用 |
|---|---|---|
| `godot/scripts/world/chunk_view.gd` | +114 / −33 | 真实 4×13 atlas 取代运行时纯色 atlas；确定性变体；迷雾行语义保持 |
| `godot/scripts/world/building_view.gd` | +107 / −25 | 研究台改用真实 Sprite；交互格描边画在 Sprite 之上；登记未开放建筑 |
| `godot/scenes/game/colony_world.tscn` | +5 / −1 | 补上原本**不存在**的 `BuildingLayer` 节点 |
| `godot/scripts/dev/colony_exploration.gd` | +27 / −0 | 建筑层只读访问器（供验证驱动使用） |
| `godot/scripts/dev/art_integration_driver.gd` | +664（新增） | `unit` / `scene` / `shot` 三模式证据驱动 |
| `godot/scenes/dev/art_assets_test.tscn` 等 3 个 | +21（新增） | 分别承载三种模式 |
| `godot/assets/art/**` | 24 个文件（新增） | atlas + 8 个建筑 PNG + `.import` + `manifest.json` + 溯源说明 |
| `docs/technical/evidence/issue-33/run_issue33.sh` | +97（新增） | 四阶段证据 sweep |

未改动：`world_save.gd`（存档格式）、`chunk_streamer.gd`、`fog_state` / 迷雾数据、地形 id 与生成器、工作调度、模拟时钟、导航、生态、`addons/`、任何 `saves/` 结构。

---

## 3. 素材清单

来源：`unbroken_frontier_art_preproduction_pack`，已原样拷入 `godot/assets/art/`，附 `SOURCE_README.txt` 记录出处、`README.md` 记录接入约定、`buildings/manifest.json` 作为尺寸/占地的唯一事实来源。

### 3.1 地表 atlas

| 文件 | 像素 | 网格 | 说明 |
|---|---|---|---|
| `terrain/terrain_atlas_16x16.png` | 64×208 | 4 列 × 13 行，单元格 16×16 | RGBA8，无 mipmap，`TEXTURE_FILTER_NEAREST` |

行布局：

| 行 | 内容 |
|---|---|
| 0–5 | ocean / beach / grass / forest / stone / snow，每行 4 个视觉变体 |
| 6 | 未探索**纯黑**（无变体，全部 4 格同色） |
| 7–12 | 与 0–5 同地形的**暗化**版本（已探索但当前不可见） |

### 3.2 建筑

| id | 中文 | 占地 | PNG | 状态 |
|---|---|---|---|---|
| `research_bench` | 研究台 | 2×1 | 128×64 | **已接入**，正式场景可放置 |
| `wood_wall` | 木墙 | 1×1 | 64×64 | 已导入、已登记，**不开放** |
| `wood_door` | 木门 | 1×1 | 64×64 | 已导入、已登记，**不开放** |
| `wood_floor` | 木地板 | 1×1 | 64×64 | 已导入，未接入 |
| `campfire` | 营火 | 1×1 | 64×64 | 已导入，未接入 |
| `small_cabin` | 小型木屋 | 2×2 | 128×128 | 概念素材 |
| `workshop` | 木工工坊 | 2×2 | 128×128 | 概念素材 |
| `stone_furnace` | 石炉 | 2×2 | 128×128 | 概念素材 |

8 个 PNG 全部为 RGBA8（带 alpha 通道），四角透明，`.import` 开启 mipmap 以适配缩放；atlas 保持 1:1 不做 mipmap。

---

## 4. 实现要点

### 4.1 单一 atlas 源，行语义取代颜色表

`ChunkView` 现在只有一个 `TileSetAtlasSource`，`texture_region_size = 16×16`，启动时把 **4×13 = 52** 个格子全部 `create_tile()`，因此 `set_cell()` 永远不会因为"某格不存在"而静默失败。

写入路径统一走 `_atlas_cell(world_tile, terrain) -> Vector2i(variant, row)`：

| 迷雾状态 | 返回 |
|---|---|
| 无迷雾数据 | `(variant, terrain)` |
| 未探索 | `(0, 6)` —— 固定取黑格，**不携带任何地形信息** |
| 已探索、当前不可见 | `(variant, 7 + remembered_terrain)` —— 用"记忆中的地形"，而非当前地形 |
| 可见 | `(variant, terrain)` |

原来的 `TERRAIN_COLORS` 颜色表不再参与绘制（保留为对照注释）。旧的 `rendered_atlas()` 等只读检查 API 仍然返回**行号**，而行号与原调色板 id 一一对应（0–5 地形、6 未探索、7–12 暗化），所以既有回归断言无需改动即可继续成立。

### 4.2 同格变体确定性

```gdscript
static func variant_for(world_tile: Vector2i) -> int:
	var seed: int = ((world_tile.x & 0xFFFF) << 16) | (world_tile.y & 0xFFFF)
	return _mix32(seed) % ATLAS_COLUMNS
```

- 只依赖**绝对世界坐标**，不依赖区块索引、帧号、遍历顺序、RNG。
- `x`、`y` 先掩成 16 位再拼成 32 位，负坐标因此有稳定表示（不会因符号扩展导致不同机器不一致）。
- 过一遍 Murmur3 风格 finaliser（`_mix32`）。这一层是必要的：单纯的 `x*A ^ y*B` 会让低两位与区块偏移相关，相邻区块会重复同一套变体图案（`variant_not_chunk_local` 检查项即针对此）。
- 结果落在 `0..3`，覆盖全部 4 个变体（`variant_covers_four`）。

因为函数是纯函数，**卸载后重新加载的区块会重绘完全相同的 Sprite**，`negative_reload_stable`、`reload_variants_identical` 均通过。

### 4.3 建筑层

`building_view.gd` 从"画矩形"改为真实 Sprite：

- `texture_for(type_id)` 返回预载贴图；`has_texture()` / `texture_path_for()` 供驱动断言"用的是真实资源而非回退矩形"（`bench_not_fallback_rect`）。
- `_draw_building()` 用 `draw_texture_rect` 按 4× 缩放绘制，锚点在建筑底部中心，与占地矩形对齐（`bench_drawn_at_origin`、`bench_rect_matches_footprint`、`bench_texture_is_4x`）。
- 研究台的交互格在 Sprite **之后**绘制青色描边，所以描边不会被贴图盖住（`bench_sprite_does_not_cover_interact`）。
- `REGISTERED_NOT_PAINTED` 里放 `wood_wall` / `wood_door`，只用于 manifest 一致性和"不可放置"断言，没有任何绘制路径。
- 缺少贴图的建筑类型仍走 `MISSING_ART_COLOR` 占位，避免后续建筑接入时无声消失。

关键点：**正式场景 `colony_world.tscn` 原本没有 `BuildingLayer` 节点**，建筑层只存在于开发测试场景里。本次把它补进了正式场景（`scene_has_building_layer`），否则殖民地场景不可能显示任何建筑。

---

## 5. 验证环境

| 项 | 值 |
|---|---|
| HEAD | `8e5887567de116dfdb784213a4921cd9861c4b4d` |
| 分支 | `feat/issue-33-terrain-art`（基于 `4c966b72`） |
| 工作副本 | `E:/Unbroken-Frontier-33`（独立 `git worktree`，不触碰主工作区未提交改动） |
| 引擎 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 隔离 | 每个阶段 `APPDATA=E:/UF-iso/issue33-fixed/appdata`（回归再单独落到 `.../regression`） |
| 脚本 | `docs/technical/evidence/issue-33/run_issue33.sh` |
| 原始产物 | `docs/technical/evidence/issue-33/issue33/`（每阶段 `.stdout.log` / `.stderr.log` / `.exit`） |
| 汇总日志 | `docs/technical/evidence/issue-33/run.log` |

判定契约：**只看子进程退出码**，从不解析日志里的标记字符串。每个阶段的退出码单独落盘为 `<name>.exit`，`run.log` 末尾的 `SWEEP_EXIT` 是脚本自身的退出码。

### 复现

```bash
cd <checkout>
ISO="E:/UF-iso/issue33-fixed" \
BIN="D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
bash docs/technical/evidence/issue-33/run_issue33.sh
```

注意：全新的 `git worktree` 没有 `.godot` 导入缓存，必须先跑一次
`godot --headless --editor --quit --path godot` 完成资源导入，否则 headless 场景会因为翻译/贴图资源未导入而空输出退出。

---

## 6. 分阶段结果

| 阶段 | 模式 | 窗口 | 断言 | 失败 | 退出码 | 产物 |
|---|---|---|---|---|---|---|
| `art_unit` | headless | 无 | 60 | 0 | `0` | `issue33/art_unit.stdout.log` |
| `art_scene` | headless | 无 | 50 | 0 | `0` | `issue33/art_scene.stdout.log` |
| `art_shot` | 真实窗口 | 1280×720 | 11 | 0 | `0` | `issue33/art_shot.stdout.log` + 5 张 PNG |
| `regression` | 混合 | 部分 | 819 | 0 | `0` | `issue33/regression/` |

`run.log` 结尾：

```
--- summary (verdict = child exit code, not log text) ---
PASS art_scene    exit=0
PASS art_shot     exit=0
PASS art_unit     exit=0
PASS regression   exit=0
ISSUE33 SWEEP PASS: all 4 stages exited 0 (head=8e5887567de116dfdb784213a4921cd9861c4b4d)
SWEEP_EXIT=0
```

三个美术阶段的 `[ART_RESULT]`：

```
[ART_RESULT] mode=unit  ok=true passed=60 failed=0 exit=0 head=8e588756…
[ART_RESULT] mode=scene ok=true passed=50 failed=0 exit=0 head=8e588756…
[ART_RESULT] mode=shot  ok=true passed=11 failed=0 exit=0 head=8e588756…
```

### 6.1 素材完整性（60 项）

`atlas_path`、`atlas_size_4x13_tiles`、`atlas_grid_constants`、`atlas_all_cells_opaque`、`atlas_fog_row_pure_black`、`atlas_terrain_row_{0..5}_variants`、`atlas_dim_row_{0..5}_darker`、`manifest_parses`、`manifest_asset_count`、`manifest_tile_size`、`manifest_ids_match_files`、每个建筑 4 项（`building_file_*` / `building_size_*` / `building_alpha_*` / `building_corners_clear_*`）× 8、`variant_deterministic`、`variant_in_range`、`variant_covers_four`、`variant_not_chunk_local`、`view_uses_real_art`、`tileset_has_all_cells`、`tileset_tile_size`。

### 6.2 正式场景（50 项）

- 场景结构：`scene_world_present`、`scene_terrain_layer`、`scene_has_building_layer`、`scene_terrain_uses_art`、`scene_tilemap_nearest_filter`、`scene_chunks_painted`。
- 可见态：`visible_tile_has_terrain`、`visible_row_is_terrain`、`visible_variant_matches_formula`、`visible_coords_shape`、`visible_kind_normal`。
- 未探索态：`unexplored_tile_painted`、`unexplored_tile_is_black`、`unexplored_row_is_fog_row`、`unexplored_kind`、`unexplored_has_no_variant`、`unexplored_hides_terrain_id`（未探索格既不携带变体、也不泄露地形 id）。
- 记忆态：`explored_state_is_dim_source`、`explored_row_is_dim_row`、`explored_kind_dim`、`explored_variant_stable`、`explored_uses_remembered_terrain`。
- 卸载/重载：`reload_sample_available`、`reload_chunk_unloaded`、`reload_chunk_reloaded`、`reload_variants_identical`。
- 负坐标：`negative_tiles_painted`、`negative_tiles_visible`、`negative_tiles_checked`、`negative_rows_are_terrain`、`negative_variants_follow_formula`、`negative_reload_stable`。
- 建筑：`only_bench_placeable`、`wood_wall_not_placeable`、`wood_door_not_placeable`、`building_layer_is_sprite_view`、`bench_has_texture`、`bench_texture_path`、`bench_not_fallback_rect`、`candidates_registered_not_painted`、`bench_place_ok`、`bench_drawn`、`bench_drawn_with_sprite`、`bench_sprite_path_used`、`bench_drawn_at_origin`、`bench_rect_matches_footprint`、`bench_texture_is_4x`、`bench_interact_tile_south`、`bench_sprite_does_not_cover_interact`。

### 6.3 真实窗口（11 项）

`shot_01_main_menu`、`shot_menu_loaded`、`shot_menu_entry_button`、`shot_entered_colony`、`shot_world_has_art`、`shot_02_colony_terrain`、`shot_03_terrain_closeup`、`shot_04_fog_edge`、`shot_bench_placed`（`{"ok": true, "id": "building:1"}`）、`shot_bench_sprite`（`sprites=1`）、`shot_05_research_bench`。

走的是真实入口：加载 `main_menu.tscn` → 按 `NewGameButton` → `change_scene_to_file` 到 `colony_world.tscn`，不是直接加载殖民地场景。

---

## 7. 与 `main` 基线对比

基线在独立 worktree `E:/UF-baseline-33`（`--detach 4c966b72`，先 `--headless --editor --quit` 完成导入）上跑同一套 `run_regression.sh`，产物在 `docs/technical/evidence/issue-33/baseline/`。

| 套件 | 基线断言 | 本分支断言 | 基线 exit | 本分支 exit |
|---|---|---|---|---|
| `eco_full` | 116 | 116 | 0 | 0 |
| `eco_legacy` | 12 | 12 | 0 | 0 |
| `eco_broken` | 8 | 8 | 0 | 0 |
| `eco_shot` | 7 | 7 | 0 | 0 |
| `sd01_full` | 75 | 75 | 0 | 0 |
| `sd01_verify` | 5 | 5 | 0 | 0 |
| `sd01_broken` | 4 | 4 | 0 | 0 |
| `sd01_dup` | 2 | 2 | 0 | 0 |
| `sd01_shot` | 7 | 7 | 0 | 0 |
| `mvp01_auto` | 31 | 31 | 0 | 0 |
| `clock_full` | 27 | 27 | 0 | 0 |
| `nav_full` | 31 | 31 | 0 | 0 |
| `mvp02a_persist` | 178 | 178 | 0 | 0 |
| `mvp02b_ore` | 150 | 150 | 0 | 0 |
| `mvp02c_a` | 166 | 166 | 0 | 0 |
| **合计** | **819** | **819** | 15×0 | 15×0 |

### 7.1 错误/警告集

把两侧所有 `stderr.log` 中的 `^ERROR` / `^WARNING` 行归一化（数字替换为 `N`）后逐条比对：

- **新增 0 条**。
- 两侧都有的 `ERROR: Capture not registered: 'beehave'.`（每套 1 条，共 15 条）来自 Beehave 插件的历史噪声，与本次改动无关。
- 其余 `ERROR: [WorldSave:…] load failed: …` 全部是**负向用例的预期输出**（损坏存档、严格模式拒绝、rename 失败等），两侧完全一致。

即：本次改动**没有引入任何新的错误或警告**。

---

## 8. 截图

5 张，真实 1280×720 窗口，`docs/technical/evidence/issue-33/issue33/shots/`：

| 文件 | 内容 |
|---|---|
| `01_main_menu.png` | 主菜单（真实入口） |
| `02_colony_terrain.png` | 从主菜单进入殖民地后的第一帧：真实草地/沙地贴图，四周未探索纯黑 |
| `03_terrain_closeup.png` | 地表近景：草地、沙地碎石、灌木/岩石小图，均为手绘贴图，无纯色块、无缺失纹理 |
| `04_fog_edge.png` | 迷雾三态同框：左侧明亮可见、右侧**同贴图但整体压暗**的记忆区、外围纯黑未探索区 |
| `05_research_bench.png` | 研究台真实 Sprite（128×64）+ 右下交互格青色描边；同框可见三态边界 |

第 4、5 张是本 Issue 最关键的视觉证据：暗化区明显保留原地形纹理细节（灌木、碎石都还在），只是整体变暗，而不是退化成一块纯色 —— 这正是"已探索记忆暗化"应有的表现。

---

## 9. 数据安全

| 项 | 结果 |
|---|---|
| 真实 user data 文件数 | 运行前 91 / 运行后 91 |
| 全量 md5 清单 | `real_userdata_before.txt` 与 `real_userdata_after.txt` **逐行相同**（`diff` 无输出） |
| `saves/default/world.json` | `c69b5c6ec9db58657652d5895d1f0fb5`（前后一致） |
| `logs/` | 前后一致，未被轮转 |

这一点是**修过一次的问题**：早先版本的 `run_issue33.sh` 只给回归阶段设了隔离 `APPDATA`，三个美术阶段仍用真实用户目录，导致 Godot 自身的 `logs/godot.log` 轮转动了真实玩家档案。修复方式是让 `APPDATA` 在脚本开头统一 `export`，对**所有**阶段生效；上面的对比是修复后重跑的结果。

主工作区 `E:/Unbroken-Frontier` 的 4 个未提交改动（`project.godot`、两个主题 `.tres`、`main_menu.tscn`）自始至终没有被触碰 —— 所有工作都在独立 worktree 内完成。

---

## 10. 已知限制与审查注意点

1. **`TERRAIN_COLORS` 仍然保留在 `chunk_view.gd` 里**，注释标明"仅作对照、不参与绘制"。它不产生任何渲染或行为影响，如果审查者倾向删除，可以直接删掉这 6 行常量。
2. **`_build_placeholder_tileset()` 保留为 `_build_tileset()` 的别名**。函数名已经名不副实（不再有 placeholder），保留是为了不打断可能存在的旧调用点。建议后续统一改名。
3. **`wood_floor` / `campfire` 已导入但未接入渲染**，`small_cabin` / `workshop` / `stone_furnace` 是概念素材。它们都在 manifest 里标注了状态，不会在场景中出现。
4. **变体只作用于地形行**。未探索行固定取 `(0, 6)`：黑格没有 4 个变体，也不应该按坐标抖动 —— 否则黑格边缘会出现肉眼可见的"棋盘"。
5. **atlas 无 mipmap，建筑 PNG 有 mipmap**。这是刻意的：地形按 1:1 像素对齐绘制，开 mipmap 会在缩小视图下糊掉像素边缘；建筑会被缩放，需要 mipmap 抗锯齿。
6. **`art_scene` 的加载/重载测试借用真实 `ChunkView` 实例**，通过 `unload_chunk` → `apply_chunk` 复现，不是另起一套模拟实现。
7. **本分支没有 CI 结果**。上表全部是本机真实进程的退出码与断言计数，不应表述为"CI 通过"。
8. **回归脚本的已知盲点（本次意外撞到，`main` 上同样存在，与本 PR 无关）**：一个套件可以在**零断言**的情况下 `exit=0`，被判定为 PASS。证据收集期间有一次基线运行在资源导入完成前就启动，`eco_full` 只打印了引擎横幅、没有任何断言，却仍然 `exit=0`；而 `eco_full` 同时是 `eco_legacy` / `eco_broken` 的夹具写入方（`user://saves/eco_legacy`、`eco_broken`、`eco_sparse` 等），夹具没生成，后两个套件随即 `exit=1`，报 `save file missing`。这是既有测试基建的脆弱点，本 PR 没有触碰生态与存档代码。本报告采用的基线是**导入完成后串行执行**的干净运行（15/15 `exit=0`、819 断言、生态夹具齐全）。建议后续给 `run_regression.sh` 加一条"断言数 > 0"的下限检查，让静默空跑的套件不再蒙混过关。

---

## 11. 远端分支镜像说明

本机到 `github.com:443` 的 HTTPS 被本地代理以 `CONNECT tunnel failed, response 502` 拒绝，`git push` 无法直接完成（`api.github.com` 是通的）。因此本分支的提交是用 GitHub Git Data API 逐个重放的：blob 字节取自本地对象库（`git cat-file blob`），mode 取自 `git ls-tree`，作者/提交者/时间/提交信息原样带入。仅含文档的补充提交（包括本节本身）用同样方式重放，不再单列。

结果是 **tree 逐字节相同、提交信息相同、父提交相同，但提交对象 SHA 不同**——GitHub 把提交者时间归一化成 `+0000`，而本地提交是 `+0800`，同一时刻、不同时区串，因此 SHA 必然不同。下表是两个实质提交的对应关系：

| 角色 | 本地 SHA（本报告所有测试都在此） | 远端 SHA（PR 分支） | tree |
|---|---|---|---|
| 代码提交 | `8e5887567de116dfdb784213a4921cd9861c4b4d` | `1aeeb117985dd103e35c8807439a7804aee9172d` | `41ffd53e…` **相同** |
| 证据提交 | `20d1db8dc939d31b24e6f4c5c1828decf0a760eb` | `fb90adcfdfc9cfde70bd94c345db9297c2ce95e6` | `c1fd515c…` **相同** |

复查方式：远端分支的 tree 与本报告第 2 节列出的文件集合完全一致；`git cat-file blob` 的字节、路径 mode 都与本地相同。审查者如需以本地 SHA 复现，直接在 `8e58875` 上跑第 5 节的命令即可。

---

## 12. 产物索引


```
docs/technical/evidence/issue-33/
├── ISSUE33_ART_VERIFICATION.md      # 本文件
├── run_issue33.sh                   # 四阶段 sweep（本次修复后）
├── run.log                          # sweep 汇总 + SWEEP_EXIT
├── real_userdata_before.txt         # 真实用户数据 md5（91 行）
├── real_userdata_after.txt          # 同上，与 before 逐行相同
├── issue33/                         # 本分支产物
│   ├── art_unit.{stdout,stderr}.log + .exit   (60 项)
│   ├── art_scene.{stdout,stderr}.log + .exit  (50 项)
│   ├── art_shot.{stdout,stderr}.log + .exit   (11 项)
│   ├── regression/                  # 15 套 × (stdout, stderr, exit)
│   ├── regression.log
│   └── shots/                       # 01..05 PNG
└── baseline/                        # main @ 4c966b72 基线
    ├── regression/                  # 15 套 × (stdout, stderr, exit)
    └── regression.log
```
