# Issue #21 / plant ecology — run head

**Branch:** `feat/issue-21-plant-ecology`
**Base:** `origin/main` `fa64a90` (自然生态设计基线进入 SDD 索引)
**Code + tests commit (head of the evidence):** `60aa6cb` (`fix(eco): bare beaches and cross-chunk seed sources (#21)`)
**First implementation commit:** `42d698d` (`feat(eco): deterministic plant layer with roots, dispersal and corruption (#21)`) — 本目录的证据是 `60aa6cb` 重跑后的结果，`42d698d` 那一版是 53/8/6/7。

本目录下的每一份日志、JSON 报告与截图都由 `60aa6cb` 在干净工作区上产生。
其后只有文档提交（本文件、`pr_description.md`）。PR 上的 head 才是权威。

Engine: Godot Engine `v4.7.2.stable.official.ed1daf0bf` (Windows 10)
Binary: `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
Working directory: `E:/Unbroken-Frontier/maaack's-game-template`
Evidence dir: `E:/Unbroken-Frontier/docs/technical/evidence/issue-21`

每份 `*.stdout.log` 末尾一行是 `exit=<code> cmd=<完整命令>`。
JSON 报告由测试驱动写入 `user://plant_ecology_*_report.json`，随后复制为本目录的
`eco_*.json`（内容逐字节相同，未做编辑）。

## 精确命令与结果

顺序对前四行有意义：`full` 会写出 `legacy` / `broken` 读回的存档 fixture；
`sd01_full` 会写出 `sd01_verify` / `sd01_broken` 读回的槽位。

| # | 套件 | 命令 | 结果 | 日志 |
|---|---|---|---|---|
| 1 | 生态 full | `--path . res://scenes/dev/plant_ecology_test.tscn -- --uf-eco-mode=full --uf-mvp-hud` | `ok=true total=59 failed=0` | `eco_full.*`、`eco_full.json` |
| 2 | 生态 legacy（旧存档） | `… plant_ecology_test.tscn -- --uf-eco-mode=legacy --uf-mvp-hud --uf-save-slot=eco_legacy --uf-autoload-save` | `ok=true total=9 failed=0` | `eco_legacy.*`、`eco_legacy.json` |
| 3 | 生态 broken（坏档） | `… plant_ecology_test.tscn -- --uf-eco-mode=broken --uf-mvp-hud --uf-save-slot=eco_broken --uf-autoload-save` | `ok=true total=6 failed=0` | `eco_broken.*`、`eco_broken.json` |
| 4 | 生态 shot（图形证据） | `… plant_ecology_test.tscn -- --uf-eco-mode=shot --uf-mvp-hud --uf-eco-shot-prefix=<evidence dir>/eco_` | `ok=true total=7 failed=0` | `eco_shot.*`、`eco_shot.json`、`eco_plants.png`、`eco_harvested.png`、`eco_corrupted.png` |
| 5 | SDD-01 full | `--headless --path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full` | `ok=true passed=75/75` | `sd01_full.*` |
| 6 | SDD-01 冷启动 | `… autonomous_work_test.tscn -- --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify` | `ok=true passed=5/5` | `sd01_verify.*` |
| 7 | SDD-01 坏槽位 | `… autonomous_work_test.tscn -- --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken` | `ok=true passed=4/4` | `sd01_broken.*` |
| 8 | SDD-01 重复 ID | `… res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup` | `ok=true passed=2/2` | `sd01_dup.*` |
| 9 | SDD-01 HUD 截图 | `… autonomous_work_test.tscn -- --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix=<evidence dir>/sd01_` | `ok=true passed=7/7` | `sd01_shot.*`、`sd01_*.png` |
| 10 | MVP-01 | `--headless --path . res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto` | `ok=true checks=31` | `mvp01_auto.*` |
| 11 | SimulationClock | `--headless --path . res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full` | `ok=true passed=27/27` | `clock_full.*` |
| 12 | Navigation | `--headless --path . res://scenes/dev/navigation_test.tscn --` | `ok=true passed=31/31` | `nav_full.*` |
| 13 | MVP-02A 持久化 | `--headless --path . res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | `ok=true passed=174/174` | `mvp02a_persist.*` |
| 14 | MVP-02B 矿循环 | `--headless --path . res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | `ok=true passed=148/148` | `mvp02b_ore.*` |
| 15 | MVP-02C-A 研究 | `--headless --path . res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | `ok=true passed=166/166` | `mvp02c_a.*` |

合计 **751 条断言全部通过**：生态 81（59+9+6+7）、SDD-01 93（75+5+4+2+7）、其余 577。

## 生态四套各自证明了什么

| 套件 | 覆盖 |
|---|---|
| `full`（59） | 生成确定性与顺序无关、基线落在适合地形、**贫瘠地形（海洋/海滩/石地/雪地）一株不长**、腐化远处存在且无植被、采集保留根并再生到上限、无根不恢复、腐化原子清除并阻断生长与新苗、扩散必须有成熟种源且在种子半径内、**种源可以来自隔壁区块（有/无 provider 对比、结果可复现）**、**provider 与生成结果和实时数据分别一致**、扩散切片不重放、存档写读、区块卸载/重载保持、迷雾三态渲染、以及"没有一格既腐化又有植被"的全局不变量；末尾写出 legacy/broken 的存档 fixture，并检查 6 份 fixture 确实写成功 |
| `legacy`（9） | 无标记的 v3 与 v2 根版本存档都能加载；世界时间从存档的 500 秒续起；基线被重建并补齐到存档时刻（生物量达到上限）；**迁移只碰植物通道，地形与矿石/地面堆逐字节不变**；重存后文件带完整生态标记 |
| `broken`（6） | 声明了生态版本却缺少 payload 的区块被拒绝且错误指向具体区块与通道；坏档阻断保存；既腐化又植被的格子被拒绝；未来 schema 版本被拒绝；缺少 generator 版本被拒绝 |
| `shot`（7） | 成熟树 → 采集后同一格变幼树（HUD 读数 `tree 40/40 mature` → `tree 0/40 young`）→ 腐化地面无植被（HUD 读数 `corrupted ground (no vegetation)`，本 tick 清除 5 株） |

## 拿到 Issue 正文后补的两处（同一提交内）

实施期间本环境的连接器读不到 Issue #21（404），只能依据设计文档落地。收尾时用仓库 PAT 读到正文，发现两条硬性要求没有被第一版覆盖，于是在同一提交里补齐并重跑全部证据：

| 要求 | 第一版 | 现在 |
|---|---|---|
| 验收 3："海洋、海滩、石地和雪地不生成首版植被" | 海滩密度 0.10、草在海滩适合度 0.45，海滩是会长植物的 | 适合度表只保留草地与森林；新增 `barren_terrain_stays_bare` 在 5×5 区块上逐格核对 |
| §2.3："跨区块边界必须正确" | 种源只在本区块内查找，边界外一格的成熟植株被忽略 | `try_establish` / `_nearest_mature_source` 接受 provider，由 `ChunkStreamer.plant_cell_anywhere()` 解析边界外格子（活动 → 缓存 → 存档 → 单格确定性基线），四种来源对未改动区块给出同一答案 |

API 不可用期间的所有中间结论都保留在下面这一节里，没有因为补这两处而删除。

## 本轮回归抓到的两个真实问题

两个都不是测试写错，而是实现或调用方式的问题，记录在这里因为它们正是回归的价值所在。

| 现象 | 原因 | 处理 |
|---|---|---|
| `mvp02a t11_a_file_only_own_chunk` 失败：A 槽位的存档里多出 6 个它不该有的区块（含 B 槽位的 `2,2`） | `catch_up()` / `try_establish()` 把"温和发展"也算作 `ChunkData.modified`，于是玩家只是路过就让一堆区块变成存档候选，跨过槽位切换后写进了错误的文件 | 生态的温和发展不再置 `modified`；只有采集/连根清除/腐化这类玩家操作才置位。**代价**：从未被玩家改动过的区块，其扩散幼苗不写盘，重载后回到确定性基线（已写入技术说明的已知限制） |
| 手工只跑 `--uf-eco-mode=legacy` 时，本该 8 项的套件出现 2 项失败 | `legacy` / `broken` 走的是真实启动读档路径，缺少 `--uf-save-slot` + `--uf-autoload-save` 时场景会静默开一个空世界，断言就在"什么都没测"的状态下失败 | 两个模式现在先检查 `session_autoload_result`，缺失时只报一条 `eco_*_autoload_missing` 并给出完整命令，而不是给出一串误导性的失败 |

`world_save.gd` 的坏档错误信息也在这轮里被改准了：以前任何解码失败都说
"does not decode … with resources"，现在会分清

- `modified_chunks[0] is missing its ecology payload`（声明了生态版本却没有 payload）
- `modified_chunks[0] ecology payload is invalid`（payload 存在但非法，例如既腐化又植被）
- `modified_chunks[0] does not decode into a 32x32 chunk with resources`（地形/矿石通道坏了）

## stderr 说明

- `eco_full` / `eco_legacy` / `eco_shot` / `mvp01_auto` / `nav_full` / `sd01_verify` / `sd01_shot`
  只有 `ERROR: Capture not registered: 'beehave'.` —— 引擎/插件退出期噪声，与本任务无关。
- `eco_broken`
  `[WorldSave:eco_broken] load failed: modified_chunks[0] is missing its ecology payload`、
  `[WorldSave:eco_bad_mixed] … ecology payload is invalid`、
  `[WorldSave:eco_bad_version] … ecology version mismatch: 99`、
  `[WorldSave:eco_bad_generator] … missing ecology_generator_version`
  全部是**故意**构造的坏档，套件断言的就是这些拒绝。
- `clock_full`、`mvp02a_persist`、`mvp02b_ore`、`mvp02c_a`、`sd01_full`、`sd01_broken`、`sd01_dup`
  各自负向 fixture 的正常 `push_error`。

## 复现注意事项

- `legacy` / `broken` **必须**带 `--uf-save-slot` 与 `--uf-autoload-save`；缺参数会得到一条明确的
  `eco_*_autoload_missing` 失败，而不是静默通过。
- `shot` 需要真实渲染窗口，headless 无法截图；`eco_*` 四套本身都可以 headless 跑，只是本项目
  一直用窗口模式跑生态套件（截图与 HUD 读数在同一份日志里）。
- 生态 fixture（`eco_legacy` / `eco_broken` / `eco_bad_*` / `eco_legacy_v2`）每次跑 `full` 都会重写；
  `legacy` 模式最后会重存 `eco_legacy`，所以**顺序必须是 full → legacy → broken**。
- 所有槽位在 `%APPDATA%/Godot/app_userdata/Maaack's Game Template/saves/` 下。
