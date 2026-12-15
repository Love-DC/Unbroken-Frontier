# Unbroken Frontier 本地成果整合报告 · 2026-12-15

- 仓库：`Love-DC/Unbroken-Frontier`（私有）
- 对比基线：`origin/main = 6b5c12d55caac33b9eb658f7066f0f699d633042`（2026-12-15 02:07 +0800，Merge #116）
- 整合备份分支：`codex/uf-consolidation-2026-12-15`（从上述 `origin/main` 拉出，**未改动 main**）
- GitHub 报告 Issue：https://github.com/Love-DC/Unbroken-Frontier/issues/118
- 备份 PR：https://github.com/Love-DC/Unbroken-Frontier/pull/117 （Draft）
- 备份分支：https://github.com/Love-DC/Unbroken-Frontier/tree/codex/uf-consolidation-2026-12-15
- 报告镜像：分支内 `docs/consolidation/INTEGRATION-REPORT-2026-12-15.md`；候选美术清单 `art-candidates/README.md`；补丁存档 `docs/consolidation/archive/README.md`；截图清单 `docs/consolidation/evidence/788f2b1-playtest/README.md`
- 原则：只读盘点；不删除任何本地文件、工作树或分支；不提交密钥、个人文件、缓存、存档、整包日志或构建产物；候选美术与正式资产物理隔离。

## 1. 结论摘要

1. 过去多轮成果的大部分已通过 #105、#110、#112、#116 进入 main：电力/地下扫描与钻探、健康/死亡/饥饿、前沿威胁与战斗、木板库房与蓝图供料、浆果计划采收、定量生产、手绘试玩贴图、墙体/门模块化、Windows 试玩构建与验证脚本都已在 main。
2. 本地没有发现“已提交但从未上传 GitHub”的有效功能分支。本地独有分支均为已集成重复或旧历史；真正尚未合入 main 的有效代码在远程分支上：`codex/navigation-terrain-cost`（PR #100，确认未集成，需 rebase 重测）、`codex/uf-113`（#113/#114 在途，3 个提交，尚未开 PR）、以及存在评估器重叠的 PR #92。
3. 真正未同步、有价值且不在 GitHub 的内容是：① `2026-12-06` 美术候选更新包（角色 4 帧 + 3 个物品图标 + 原始源图）；② `2026-12-04` 建筑/设施图标原始美术板与预制作整包（含未入库的拼图/预览）；③ 一张被替代的 Codex 角色草稿；④ 788f2b1 的 10 张最终试玩效果截图；⑤ 两处未提交补丁（旧分支测试适配、在途 #113 的 1 行截图钩子）。这些已全部收入本备份分支，且**没有**写入 `godot/assets`。
4. 多个仍处于 OPEN 的 PR（#94/#96/#97/#101/#102/#107/#108）的**功能内容已经进入 main**，分支头较旧。若再次合并会回退新代码，建议由维护者确认后关闭；#92 与 main 电网评估器重叠，需单独决定。

## 2. 本地工作树 / 项目副本清单（13 个 git worktree + 周边目录）

判定图例：**已集成**＝内容已在 main；**未集成**＝仍需评审/接入；**重复**＝同一变更的另一份提交；**过时**＝被后续实现取代；**在途**＝当前活跃工作。

| 位置 | 分支 / HEAD | 与 origin/main | 本地未提交/未跟踪 | 判定与建议 |
| --- | --- | --- | --- | --- |
| `E:\Unbroken-Frontier` | `codex/colony-logistics` @ `2bdba278` | 非祖先；+1 / -147 | 仅 1 个未跟踪临时 DLL | 该提交 `feat(logistics): supply blueprints...` 已由 #112 的 `c4164428` 收录（同变更、父提交不同），属**重复/已集成**。临时 DLL 是 Godot 调试库残留，不提交。空目录 `unbroken_frontier_art_update_2026-12-06\` 保留不动，内容以 zip 为准并已归档。 |
| `C:\Users\25697\.codex\worktrees\berry-foraging\Unbroken-Frontier` | `codex/berry-foraging` @ `36f7fd36`（= origin） | +1 / -158 | 1 个未跟踪 `.gd.uid` | PR #101；内容已由 #105 的 `3a0ea4d3` 集成（`berry_orders.gd`、`emergency_forage`、`berry_marks` 均在 main）。**已集成/分支过时**；建议关闭 PR #101。`.uid` 为 Godot 导入生成，不提交。 |
| `C:\Users\25697\.codex\worktrees\colony-playtest\Unbroken-Frontier` | `codex/colony-playtest` @ `788f2b15` | 已合入（#112 head） | 干净 | **已集成**，无待办。 |
| `C:\Users\25697\.codex\worktrees\health-validation\Unbroken-Frontier` | detached @ `a271f1d1` | +2 / -161 | 3 个未跟踪 `.gd.uid` | 旧 PR #97 验证点；健康功能已由 #110 集成，main 的 `colony_state.gd` 含 `35c132ed` 的 roster 完整性校验。**已集成/过时**。 |
| `C:\Users\25697\.codex\worktrees\menu-frontier-backdrop\Unbroken-Frontier` | `codex/menu-frontier-backdrop` @ `e881d629` | 已合入（#98） | 1 个未跟踪 `.gd.uid` | **已集成**。 |
| `C:\Users\25697\.codex\worktrees\mvp02c-c-scan\Unbroken-Frontier` | `codex/mvp02c-c-scan-discovery` @ `1fa4290f` | +6 / -161 | 干净 | 本地跟踪配置指向旧分支，tip 实际是 #96 早期提交；扫描/钻探已在 #110/#112 集成。**重复/过时**，无独有成果。 |
| `C:\Users\25697\.codex\worktrees\mvp05c-validation\Unbroken-Frontier` | `codex/mvp05c-blueprint-haul-priority` @ `c19b50ac` | +13 / -161 | 干净 | PR #94 系列本地分支；库房/蓝图供料已由 #105 的 `3a0ea4d3` 集成，main 有 `wood_storehouse` 与蓝图来源保护逻辑。**已集成/重复**。 |
| `C:\Users\25697\.codex\worktrees\navigation-terrain-cost\Unbroken-Frontier` | `codex/navigation-terrain-cost` @ `2a37459a`（= origin） | +1 / -158 | 1 个未跟踪 `.gd.uid` | PR #100。**确认未集成**（main 的 `navigation_service.gd` / `walkability.gd` 与分支不同）。有效优化，已在 GitHub；需 rebase 到最新 main、重跑基准/导航测试后评审。 |
| `C:\Users\25697\.codex\worktrees\painted-ground\Unbroken-Frontier` | `codex/painted-ground` @ `b3f5e69a` | 已合入（#112） | 干净 | **已集成**（墙体/门模块源码与图集均在 main）。 |
| `C:\Users\25697\.codex\worktrees\uf-next\Unbroken-Frontier` | `codex/uf-113` @ `a048c0d3`（= origin） | +3 / -0 | 修改 `player_hud_driver.gd`（+1 行截图钩子） | **在途**：对应 #113/#114，3 个提交已推送但尚无 PR。1 行改动已归档为补丁（`docs/consolidation/archive/uf-next-player_hud_driver-uncommitted-vs-a048c0d3.patch`），未改原工作树。 |
| `E:\UF-main-baseline` | detached @ `7fd8dacf` | 已合入；落后 158 | 1 个未跟踪 `.gd.uid` | 旧基线检出，**无新成果**，保留。 |
| `E:\UF-playable-industrial-survival` | `feat/playable-industrial-survival` @ `af5dc751` | 已合入（#110）；落后 43 | 12 个已跟踪文件修改 + 未跟踪 `docs/technical/evidence/pr110-integration/`（1.8 MB） + `.gd.uid` | HEAD 已在 main。修改是**旧基线 af5dc75 上的过时测试适配**，与 main 新代码冲突（例如回退 `animate_doors`/占用源/`_free_stock`/`_site_sources`，并把地下账本严格校验改回旧写法）。**过时**；完整 diff 已存为补丁，不应用。未跟踪证据主要是原始日志，按仓库规则不上传；5 张旧界面截图已被 788f2b1 最终截图取代。原目录保留。 |
| `E:\UF-playable-integration` | `uf/playable-integration` @ `922b4ffb` | 已合入（#105） | 干净 | **已集成**。 |

周边非 worktree 目录（不是独立项目副本）：

- `E:\UF-git-cleanup-backup-2026-12-13\`：12-13 本地清理备份（`all-local-branches.bundle` 约 101 MB、`repair.git`、`uncommitted-files` 等；含 12-04 预制作包副本）。仅本地保全，不推送（大体积历史对象）。
- `E:\UF-PR110-runtime\`：PR #110 本地测试脚本与日志（`run_regression.py` 等），非产品代码，已被 #112/#116 验证流程取代。
- `E:\UF-checks\`：本地检查输出目录（`colony-1215-*`、`uf-next-cargo-*`、导出日志等）。最新 9 张 788f2b1 截图已选存；其余为可重生成的原始日志/重复运行产物，不提交。
- `E:\UF-Playtests\`：Windows 试玩包（`788f2b1\UnbrokenFrontier-windows-x64-*.zip` 55 MB、`9588996\` 旧包）与 `Handoff\UF-113-115.md`。属构建产物/在途交接，不提交；`788f2b1\homestead.png` 已选存。
- `E:\UF-test-appdata\`：测试存档/截图/日志（含旧 `gui-screenshots\`，部分与 main 的 `docs/production/first-playable-gui/` 重复），属测试数据，不提交。
- `E:\UF-checkpoint-fix-report\`、`E:\UF-issue82-verification\`：12-12 针对 `fix/issue-82-checkpoint-chronology` 与分析分支的本地报告，相关生态功能已由 #83 主线实现取代；历史资料，保留不上传。
- 用户目录中的项目相关材料：`C:\Users\25697\Downloads\` 的 2 个美术 zip 与 2 张图标板 PNG（已归档到分支）；`C:\Users\25697\.codex\generated_images\` 11 张生成图（10 张哈希等于 main 已跟踪文件，1 张草稿已归档）；`C:\Users\25697\.codex\visualizations\` 的殖民者选型对比/动作帧预览为派生图，无新增原始资产；`C:\Users\25697\WorkBuddy\spaces\2026_12_08_23-45-37\` 为空。

## 3. 分支与 PR 对照

### 3.1 已集成到 main 的分支 / PR（无需再合并）

| PR / 分支 | Head | 集成位置 | 说明与建议 |
| --- | --- | --- | --- |
| #102 `fix/main-power-grid-metadata-compat` | `d4a97e6e` | #105 的 `3658f6cf`（cherry-pick） | 全部提交与 main 等价；**建议关闭 PR #102**。 |
| #105 `uf/playable-integration` | `922b4ffb` | 合并提交 `83f8f40f` | 已关闭/已合并；包含 #102、#94、#101 的整合与 GUI 证据。 |
| #98 `codex/menu-frontier-backdrop` | `e881d629` | main（`b46a9edb`） | 已合并；主菜单插画与入口改造在 main。 |
| #110 `feat/playable-industrial-survival` | `af5dc751` | 经 #112 进入 main | 工业生存、健康、地下扫描/钻探、前沿威胁/战斗；后续实现以 main 为准。 |
| #112 `codex/colony-playtest` | `788f2b15` | 合并提交 `8256a209` | 手绘试玩贴图、定量生产、物流供料、Windows 交付；已合并。 |
| #116 `codex/uf-next` | `d57255d1` | 合并提交 `6b5c12d5` | README 接手入口、`tools/uf.ps1`、分项检查；当前 main 头。 |
| #101 `codex/berry-foraging` | `36f7fd36` | #105 的 `3a0ea4d3` | 功能在 main（`berry_orders.gd`、`emergency_forage`）；PR 仍 OPEN，**建议关闭**。 |
| #94 `feat/issue-55-wood-storehouse-consumer` | `8713d50c` | #105 的 `3a0ea4d3` | 木板库房与蓝图供料保护在 main（`wood_storehouse`、`_free_stock`、蓝图来源保护）；PR 仍 OPEN，**建议关闭**。 |
| #96 `codex/fix-rest-hud-localization` | `8483ff49` | #110 的 `integrate(power)` 系列 | 电网与生命周期校验在 main 的 `power_grid.gd`（含 `state` 合法性检查）；PR 仍 OPEN，**建议关闭**。 |
| #97 `codex/colonist-health-state` | `3e319e1b` | #110 的 `integrate(health)` 系列 | 健康账本与 roster 完整性校验在 main 的 `colony_state.gd`；PR 仍 OPEN，**建议关闭**。 |
| #107 `feat/industrial-power-main-integration` | `62d9514f` | #110 集成 | `power_grid.gd` / `test_power_grid.gd` 与 main 一致；PR 仍 OPEN，**建议关闭**。 |
| #108 `feat/health-playable-integration` | `28333b9f` | #110 集成 | 健康功能已入 main，分支落后且文件已被 main 扩展；PR 仍 OPEN，**建议关闭**。 |
| #104 / #106 / #109 | 各自分支 | 经 #112 / 主线合入 | 已关闭合并；手绘场景、Windows 包、地下矿藏分别在 main。 |
| `build/windows-playtest-package` | `d846de79` | main 祖先 | 已包含。 |
| `feat/underground-geology-ledger` | `65634e42` | main 祖先 | 已包含。 |
| `feat/mvp-02c-b-power-grid` | `d5cb3fb4` | — | 旧电力原型分支，已被 #96/#110 取代；**过时**。 |
| `feat/issue-31-windows-playable-build` | `b929a87a` | — | 旧 `scripts/build-windows.ps1` 路线，已被 #106 的 `tools/build-windows.ps1` 与构建流程取代；**过时**。 |
| `fix/issue-82-fauna-checkpoint-alignment` | `7ab00e53` | — | #82 的早期对齐/修复分支；功能已由 #83 主线实现（`772c9036` 等）取代；**过时**。 |

### 3.2 未合入且仍需处理

| PR / 分支 | Head | 与 main 差异 | 判定与建议 |
| --- | --- | --- | --- |
| #100 `codex/navigation-terrain-cost` | `2a37459a` | +1 / -158；改 `navigation_service.gd`、`walkability.gd`、`chunk_generator.gd`，新增 `navigation_benchmark.gd`、`navigation_driver.gd` | **有效、未集成**。已在 GitHub，不是本地丢失风险。需 rebase 最新 main（main 已改用字符串 key 的寻路实现，直接合并会冲突/回退），重跑 benchmark 与导航套件，再由维护者评审。 |
| #92 `fix/issue-10-power-grid-evaluator` | `6f76967b` | +13 / -161；保留 `power_grid_driver.gd` + `power_grid_test.tscn`，`power_grid.gd` 与 `building_types.gd` 与 main 大幅分叉（352+/244-） | **未解决的重叠/重复冲突**。main 的 `power_grid.gd` 已通过 #96/#110 演进并带更严格校验；#92 是 evaluator-only 路线，含独立驱动/场景，不能与 main 同时合入。建议二选一：关闭 #92 并把独有测试移植到 main 测试；或保留 #92 的独立 driver 场景但移除对 `power_grid.gd`/`building_types.gd` 的旧版改动。需维护者决定。 |
| `codex/uf-113`（本地 `codex/uf-113`） | `a048c0d3` | +3 / -0 | **在途**：实现 #113 HUD 分列熟食/浆果、#114 部分库存缺料提示，并有测试提交；已推送 GitHub，尚无 PR。按 #103 队列由执行者继续开 PR。 |
| #58 / #61 / #63 / #68（`docs/*`） | `f5ae7a6e` / `ee8a49d5` / `725481bc` / `59927a70` | 均落后 main | 文档/规格提案，内容已在 GitHub，非本地丢失风险；待产品/维护者评审，**保留开放**。 |
| #79 / #80 / #81（`design/*`、`proposal/*`） | `e6912083` / `ed09fb8a` / `3057b6c1` | 均落后 main | 研究/路线图/战斗设计提案，已在 GitHub；待决策，**保留开放**。 |

### 3.3 仅本地、未推送的分支（全部为重复或过时；均未删除）

| 本地分支 | Head | 判定 |
| --- | --- | --- |
| `codex/colony-logistics` | `2bdba278` | 已由 main `c4164428` 收录（重复/已集成）。 |
| `codex/mvp05c-blueprint-haul-priority` | `c19b50ac` | PR #94 前段，已由 #105 集成（重复）。 |
| `codex/mvp02c-c-scan-discovery` | `1fa4290f` | 指向旧 #96 提交，无独有内容（重复/过时）。 |
| `codex/handoff-and-survival-gap` | `6a8551c4` | 12-13 旧交接文档分支（+17/-161），已被 main README / #116 取代。 |
| `codex/verified-colony-integration` | `51d8cd6c` | 10-14 旧隔离集成分支（+36/-155），已被 #105/#112 取代；局部证据未单独上传，保留本地。 |
| `feat/issue-30-colonist-cargo` | `522c3aef` | 12-05 旧分支（落后 351），搬运/cargo 已长期在 main。 |
| `feat/issue-33-terrain-art` | `c7ccbfbb` | 12-04 旧分支（落后 353），地形/建筑美术早已由 #33/#35 合入 main。 |
| `feat/mvp-02c-a-build-research` | `540f3ba6` | 11-30 旧分支（落后 439），建造/研究已由后续 PR 合入。 |
| `feat/mvp-03-autonomous-mining` | `36ba9056` | 12-01 旧分支（落后 436），自治工作/采矿已由后续 PR 合入。 |
| `fix/issue-82-checkpoint-chronology` | `ec067b61` | 12-12 本地生态修复调查分支（+169/-165，高度分叉），已被 #83 主线取代；含 E:\UF-checkpoint-fix-report、E:\UF-issue82-verification 本地报告，均保留不上传。 |

本地 `main` ref 仍指向 `d614729`（落后 origin/main 161 个提交）；本次以 fetch 后的 `origin/main` 为唯一基线，未改动 GitHub main。（整合完成后可安全快进本地 main ref。）

## 4. 未提交修改 / 未跟踪 / 未推送盘点

| 位置 | 内容 | 分类 | 处理 |
| --- | --- | --- | --- |
| `E:\Unbroken-Frontier\godot\addons\vortarisecs\bin\~vortarisecs.windows.template_debug.x86_64.dll~RFbc6927.TMP` | Godot 调试插件临时文件 | 构建/缓存产物 | 不提交；保留原文件。 |
| `E:\Unbroken-Frontier\unbroken_frontier_art_update_2026-12-06\` | 空目录 | 空壳（内容来自 Downloads zip） | 保留目录；zip 内容已归档到 `art-candidates/2026-12-06-art-update/`。 |
| `E:\UF-playable-industrial-survival`（12 文件修改） | `unbroken_frontier.csv`、`acceptance_driver.gd`、`cargo_driver.gd`、`colony_exploration.gd`、`entry_smoke.gd`、`food_loop_driver.gd`、`ground_items_driver.gd`、`placement_legality_driver.gd`、`plant_ecology_driver.gd`、`rest_loop_driver.gd`、`tree_loop_driver.gd`、`underground_ledger.gd` | 旧基线测试适配，已过时且与 main 冲突 | 已导出为 `docs/consolidation/archive/uf-playable-industrial-survival-uncommitted-vs-af5dc75.patch`（64 KB，12 文件）；**仅存档，不应用**。 |
| 同上未跟踪 `docs/technical/evidence/pr110-integration/` | 1.8 MB：145 个 `.log`、136 个 `.exit`、`regression_results.json`（113 次运行 87 过 26 失败，旧 af5dc75 基线）、5 张旧界面截图 | 过时原始运行证据 | 不提交（仓库要求不传整包日志）；原目录保留。5 张旧截图已被 788f2b1 最终效果截图取代。 |
| `uf-next` worktree `player_hud_driver.gd` | +1 行 `await _shot("10_food_storage_summary_zh")` | 在途 #113 验证钩子 | 已导出为 `docs/consolidation/archive/uf-next-player_hud_driver-uncommitted-vs-a048c0d3.patch`；未改原工作树。 |
| 各 Codex/本地 worktree 的 `.gd.uid` 未跟踪文件 | 约 20 个 Godot 自动生成导入 UID（如 `plant_history_archive_source.gd.uid`、`health_loop_driver.gd.uid` 等） | 导入缓存/生成文件 | 不提交；部分分支（#116）已统一跟踪自身 UID，其余保留本地。 |

没有发现需要上传的未推送提交：本地独有分支（3.3）均无独有有效成果；两处未提交改动已按补丁归档。

## 5. 美术原始文件、生成脚本、测试场景与效果截图

### 5.1 已在 main 的正式（试玩占位）/生成资产

- **早期预制作包（#33）**：`godot/assets/art/buildings/{campfire,research_bench,small_cabin,stone_furnace,wood_door,wood_floor,wood_wall,workshop}.png`、`buildings/manifest.json`、`terrain/terrain_atlas_16x16.png`、`README.md`、`SOURCE_README.txt`。已逐字节核对与 2026-12-04 原包一致；`small_cabin/workshop/stone_furnace/campfire/wood_floor/wood_wall/wood_door` 在文档中仍为候选/未实例化，只有研究台可放置（后续建筑系统另有扩展）。
- **手绘试玩贴图（#98/#104/#112）**：`facilities/{frontier,homestead,timber_facilities,wood_tiles,stone_tiles,door_closed}.png` 与配套 `.tres`；`terrain/frontier_ground.png`；`trees/woodland.png`；`plants/frontier_plants.png`；`ore/frontier_ore.png`；`colonists/frontier_worker.png`；`ui/frontier_menu_backdrop.svg`；以及 `painted_ground/painted_ore/painted_plants/woodland/worker_light` 等着色器。按 README，#56 未最终确认前它们仍是试玩资源，不是最终美术。
- **墙体/门**：模块化木墙/滑门已在 main：`timber_view.gd`、离线生成脚本 `godot/scripts/dev/oak_atlas.gd`、`slice_modules.gd`，源图与对照板在 `docs/technical/evidence/painted-ground/modules/{approved,oak,door_closed,door_half,door_open,...}.png`；`wood_tiles.png`、`door_closed.png` 已接入。**没有发现未同步的墙体/门新成果。**
- **生成/验证脚本与测试场景**：`godot/scripts/dev/{oak_atlas,slice_modules,painted_ground_test,painted_ore_test,painted_plants_test,painted_worker_test,art_integration_driver,forest_building_test}.gd`；场景 `godot/scenes/dev/{art_assets_test,art_scene_test,art_shot_test}.tscn`；均在 main。
- **Codex 生成图对应**：`generated_images` 11 张中 10 张哈希等于 main 已跟踪文件（地形/树木/人物/矿石/植被/设施图集、`oak.png`、`approved.png`），详见 `art-candidates/README.md`；仅 `exec-184c8f49` 未入库，是旧角色草稿。

### 5.2 未集成候选美术（已上传到本分支 `art-candidates/`，与游戏隔离）

| 候选 | 路径 | 状态 / 冲突 / 建议 |
| --- | --- | --- |
| 2026-12-06 美术更新包 | `art-candidates/2026-12-06-art-update/`（`characters/colonist_sheet_4x.png`、`items/item_icons_4x.png`、`source/colonist_source_original.png`、`preview.jpg`、`manifest.json`、`VALIDATION.json`、`README.md`） | **未集成**；不在 main 或分支历史。角色 4 帧（idle/walk_a/walk_b/work，64×64）与 3 个物品图标（wood.log / plant.material / food.berry）。当前 main 使用 #104 手绘 `frontier_worker.png` 及 `ItemView` 现有绘制；风格、帧定义、比例需产品负责人确认后才可开独立 `art/` 分支实机对照（#56），严禁直接替换 `godot/assets`。 |
| 2026-12-04 建筑图标原始板 | `art-candidates/raw-boards/2026-12-04-building-icons-board.png` | 原文件名 `殖民地建筑与设施图标合集.png`；棋盘格背景尚在；内容对应已集成的预制作包，归档作来源。 |
| 2026-12-04 16 格殖民地建筑/设施图标板 | `art-candidates/raw-boards/2026-12-04-colony-building-icons-board.png` | 原文件名 `殖民地建设像素风建筑图标合集.png`；含研究台、木仓、工坊、风光/光伏发电、导线、床、篝火、墙/门、石墙、扫描器、钻机、储物架、路灯等 16 格；棋盘格背景、未切图。**候选参考**，与现行手绘设施图集未对齐；是否作为后续图标来源需确认。 |
| 2026-12-04 预制作整包 | `art-candidates/2026-12-04-preproduction-pack/` | 正式游戏资产已在 main（#33）；此处补回未入库的 `building_sprite_sheet_clean.png`、`building_assets_preview.png`、`terrain_atlas_preview.png`、`terrain_showcase_preview.png` 与原 README/manifest，作完整来源存档。 |
| 2026-12-14 角色草稿 | `art-candidates/drafts/2026-12-14-worker-sheet-exp-184c8f49-superseded.png` | 未入库；被 main 的 `frontier_worker.png`（`exec-217ed2cf`）取代；仅作草稿档案，不接入。 |

### 5.3 效果截图与证据

- **本次补存（此前不在 GitHub）**：`docs/consolidation/evidence/788f2b1-playtest/`，共 10 张：`01_main_menu` 至 `09_saved_colony_after_new_process_load`（来自 `E:\UF-checks\colony-1215-012521-840\`，2026-12-15 01:25，788f2b1 构建）及 `homestead_788f2b1.png`（来自 `E:\UF-Playtests\788f2b1\`）。主线的 `docs/production/first-playable-gui/` 为 #105 时期旧截图（哈希不同），未覆盖。
- **main 已有证据**：`docs/technical/evidence/painted-ground/`（18+ 张手绘场景、光照明暗、模块与森林对照图）、`docs/production/first-playable-gui/`（11 张）、各 issue 的验收截图；生成脚本与场景见 5.1。
- **本地运行目录**：`E:\UF-checks\`、`E:\UF-Playtests\`、`E:\UF-test-appdata\gui-screenshots\` 中其余截图均为旧/重复运行产物（部分与 main `first-playable-gui` 哈希一致），不提交；`E:\UF-Playtests\788f2b1` 的 55 MB Windows ZIP 属构建产物，不提交。

## 6. 未解决的冲突与风险

1. **无活动 Git 合并冲突**：本备份分支从 `origin/main` 干净拉出，工作区仅新增归档文件，未触及运行时代码。
2. **PR #92 与 main 电网评估器重叠**（主要未决技术冲突）：两套 `power_grid.gd`/测试来源不同；main 已含 #96/#110 的更严格校验，不能同时合入。需决定关闭 #92 并移植其独有 driver/测试，或让 #92 仅保留独立测试且去掉旧版核心文件改动。
3. **7 个已集成但仍 OPEN 的 PR**（#94/#96/#97/#101/#102/#107/#108）：分支 head 较旧、落后 main 147–161 个提交；误合会回退大量新功能/引入回归。建议维护者确认后关闭（本次未关闭任何 PR）。
4. **PR #100 需 rebase**：基于旧寻路实现（+1/-158），与 main 新的字符串 key 寻路差异较大；直接合入会冲突或行为退化，须重跑 benchmark/导航测试。
5. **旧 worktree 补丁与 main 冲突**：`E:\UF-playable-industrial-survival` 的 12 文件修改回退了 main 的新功能与安全校验，**禁止应用**；仅作补丁存档。
6. **美术方向冲突**：2026-12-06 角色/物品候选与 main 已采用的 #104 手绘风格不是同一套；16 格设施图标板与现行图集也未对齐。未确认前均不得进入 `godot/assets` 或常规包。
7. **本地 main ref 滞后**：仅本地 `main` 停在 `d614729`（落后 161），`origin/main` 已是最新 `6b5c12d`；不影响 GitHub main。

## 7. 需用户 / 产品负责人确认的事项

1. **2026-12-06 美术更新包**（`art-candidates/2026-12-06-art-update/`）：是否采用为下一版角色/物品候选并开独立 `art/` 分支做 Godot 实机对照（#56）？若采用，需明确它与当前 #104 手绘 `frontier_worker.png`、物品图标体系的关系（替换、并存还是仅参考）。
2. **16 格殖民地建筑/设施图标板**（`art-candidates/raw-boards/2026-12-04-colony-building-icons-board.png`）：是否保留为后续设施/建筑图标候选来源（需切图、去背、统一比例并与 `frontier.png` / `homestead.png` / `timber_facilities.png` 对照）？还是仅作历史来源、不再推进？
3. **正式美术确认**：main 当前手绘贴图（地形、植被、矿石、角色、设施、墙/门）仍按 README/#56 视为**试玩占位**，是否确认继续沿用当前版本作为试玩基线、另起正式美术迭代？在确认前不能把它们当最终资产。
4. **PR 清理与 #92 处置**（维护决策，建议确认）：是否关闭已集成的 #94/#96/#97/#101/#102/#107/#108；#92 选择“关闭并移植独有测试”还是“保留独立 driver 场景、去掉旧核心改动”；#100 是否安排 rebase 评审；#113/#114 在途分支是否继续开 PR。

## 8. 本次备份分支内容（`codex/uf-consolidation-2026-12-15`）

- 基线：`origin/main @ 6b5c12d55caac33b9eb658f7066f0f699d633042`；未修改 main、未覆盖任何现有分支、未删除任何本地文件/工作树/分支。
- 新增：
  - `art-candidates/`（2.8 MB 预制作整包 + 0.8 MB 12-06 更新包 + 4.5 MB 原始图标板 + 1.7 MB 草稿 + README）
  - `docs/consolidation/evidence/788f2b1-playtest/`（10 张最终试玩截图 + README）
  - `docs/consolidation/archive/`（2 个补丁 + README）
  - `docs/consolidation/INTEGRATION-REPORT-2026-12-15.md`（本报告）
- 不含：密钥、个人文件、缓存、`.godot`、存档、整包日志、Windows 构建 ZIP、101 MB 历史 bundle。
- 原文件与备份分支均保留；原始来源与 SHA-256 见 `art-candidates/README.md`。
