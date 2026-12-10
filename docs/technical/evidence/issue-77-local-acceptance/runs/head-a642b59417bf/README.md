# `head-a642b59417bf`：PR #78 跨工坊候选公平与正式入口烟测的精确提交验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 精确提交 / 实际测试 HEAD | `a642b59417bf654a87a6005d84f769ed0df35332`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `a51442d74f5439499fbae9ed7bd95eb0c0261f09`（本轮代码与测试提交），见 `checkout-commit.txt` 与 `manifest.txt` 的 `PARENTS` |
| 再上一级 | `e976b0d91123e73c174a70e69ef6c59391f90d62`（上一轮验收提交，本轮起点） |
| 隔离 worktree | `E:/UF-pr78-fair-clean`（detached HEAD） |
| 测试前 `git status --porcelain` | 空（worktree 从 `a642b59` 新建后、跑任何测试前检查） |
| 测试后工作树状态 | 见 `manifest.txt` 的 `WORKTREE_STATUS`：只有本证据目录未跟踪 + 两个 Godot 自动生成的 `.uid`，无 `M`/`D`/`R`，即被测提交的受控文件在运行期间未被改动 |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | `E:/UF-PR-Validation/uf78-fair2-iso-*`，见 `environment.txt` 的 `ISOLATION` |
| 一键复跑 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-fair2-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

在提交的干净 checkout 上直接按脚本运行：脚本内的 `uf_import` 生成翻译二进制与 `.godot/imported`
资源（不算测试用例，也不改测试期望）；产品代码、测试代码与验收脚本即该提交的内容，运行期间未再修改。
每个 Godot 进程使用独立 `APPDATA`（见各自 `*.appdata.txt`），日常存档未读写。

## 2. 本轮完整矩阵

| 套件 | 结果 | exit |
| --- | --- | --- |
| `production_full` | 138/138 | 0 |
| `production_prepare` | 3/3 | 0 |
| `production_verify` | 7/7 | 0 |
| `carrier_prepare` | 14/14 | 0 |
| `carrier_verify` | 21/21 | 0 |
| `status_one_log` | 16/16 | 0 |
| `logistics_negative` | 31/31 | 0 |
| `multi_storage` | 17/17 | 0 |
| `storage_scan` | 24/24 | 0 |
| **`workshop_fair`（本轮新增）** | **24/24** | 0 |
| `colonist_label` | 7/7 | 0 |
| **`entry_smoke`（本轮新增，正式入口）** | **36/36** | 0 |
| `gui_1280x720` | 30/30，viewport 1280×720 | 0 |
| `gui_900x600` | 30/30，viewport 900×600 | 0 |
| `headless_storage` / `haul` / `cargo` / `build` / `building_research` / `persistence` / `food_loop` / `rest_loop` / `autonomous_work` / `player_hud` / `simulation_clock` / `work_identity` / `readability` / `art_scene` | 全部通过 | 0 |
| `headless_ground_items` | **48/51（既有基线红）** | 2 |
| `headless_placement_legality` | **17/25（既有基线红）** | 2 |

每进程的命令、stdout/stderr、exit code 与 APPDATA 路径都在本目录；两档开发场景 GUI 各 6 张截图在
`gui_1280x720/shots/` 与 `gui_900x600/shots/`，正式入口烟测 8 张截图在 `entry_smoke/shots/`。
`failures.txt` 与 `manifest.txt` 只列出两条既有红。

基线红的具体失败断言与历史轮次逐项一致，本轮没有新增、也没有改期望：

- `headless_ground_items`：`compat_v1_additive_load`、`v2_migrate_load`、`v3_migrate_load`（48/51，exit 2）
- `headless_placement_legality`：`ocean_origin_rejected`、`unavailable_terrain_rejected`、
  `sealed_by_walls_rejected`、`bench_interact_blocked_rejected`、`preview_rejects_ocean`、
  `commit_rechecks_gate`、`overlap_still_rejected`、`out_of_range_still_rejected`（17/25，exit 2）

## 3. 修复内容（本轮）

### 3.1 跨工坊候选饥饿

`MAX_PRODUCTION_CANDIDATES = 8` 是全局上限，而候选原先按工坊逐个生成：第一个工坊的 8 个有料仓库
就会占满全部槽位，`out.size() >= cap` 直接 `break`，后续工坊连一次候选都拿不到。仓库轮转只改变
"先看哪个仓库"，不改变"哪个工坊先占满"。

现在的分配是两轮：

1. 每个可运行工坊先各得 **1 条**候选（有搬运者时是 `produce`，否则是该工坊第一条 `produce_fetch`）；
2. 剩余槽位按工坊 **轮询**补齐各自的其它仓库候选。

上限仍是 8，每轮 12 次 `find_path` 预算、每名殖民者 6 次、每工坊唯一的 `produce:<workshop>` claim、
每轮仓库轮转、以及"由真实路径成本择优"全部保持不变。

### 3.2 同一仓库被两个工坊重复取料

候选展开后，每个工坊都会把所有有料仓库列进自己的候选，于是两座工坊、两名工人会在同一轮各自
claim 同一个箱子（key 不同，调度器无法去重）：一人取走原木，另一人的目标随即失败，并在自己的
订单上记一次 failure。

现在每个仓库只归 **离它最近的、订单开启的工坊**（曼哈顿距离只用于决定归属，平局按稳定 id）。
可达性仍由既有 `find_path` 测量决定；工坊订单关闭时不会占用任何仓库。一个工坊 + 多仓库的
`multi_storage` / `storage_scan` 行为完全不变（只有一个工坊时不做归属切分）。

### 3.3 正式入口 GUI 烟测

新增 `godot/scripts/dev/entry_smoke.gd`，并在 `project.godot` 注册为 autoload；不带
`--uf-entry-smoke` 时它在 `_ready()` 立即 `queue_free()`，正常游戏节点树与行为不变。

烟测走的是项目自己的主场景，而不是开发场景：

1. 启动 `res://scenes/menus/main_menu/main_menu.tscn`（`run/main_scene`）；
2. 真实点击「进入殖民地」按钮，经 `SceneLoader` 进入 `res://scenes/game/colony_world.tscn`；
3. 真实点击「建造」按钮、Architect 菜单数字键选木工作坊、世界点击放蓝图；搬运与建造由既有工作
   身份完成（料堆数量恰好等于建造账单，避免工人手里留下结转原木）；
4. 右键工坊，点击上下文菜单「开始生产订单」；
5. 观察工人取料、加工，木板落到地面并由既有搬运送回仓库；
6. 助手殖民者被分配到独立空闲身份，砍伐/采矿关闭，因此"恰好 1 块木板"是世界状态而不是时序运气；
7. 独立 APPDATA、临时存档；保留启动命令、stdout/stderr/exit、窗口尺寸与 8 张截图。

## 4. `workshop_fair` 的实测事实

- 场景：两座已完工木工作坊。第一座有 8 个各 2 根原木的仓库，唯一交互格全部 `debug_block_tile`
  阻断（`find_path` 真实返回 `target_blocked`）；第二座（`building:10`）有一个可达仓库
  （`building:11`，1 根原木）。
- 两座订单同时开启，`production` 只对 `Colonist0` 开启。实测 `carried=1` 后：第二座仓库 1→0，
  第一座 8 个仓库仍各 2，`produce:<first>` 从未被 claim、`production_progress` 始终 0，
  第一座订单仍保持开启。
- 随后恰好 1 块木板，日志总量 17→16，木板 0→1（守恒）；两座 claim 结束后均为空，
  `debug_failures_for()` 两座均为 0。
- 每轮寻路峰值 12（= `path_budget`），`max_path_attempts=6`、`production_candidate_cap=8` 未变。

## 5. 反向验证（`reverse-check/`）

| 文件 | 临时改动 | 结果 |
| --- | --- | --- |
| `reverse-check/workshop_fair_old_global_cap.stdout.log` / `.exit` | 恢复为按工坊逐个填满全局上限（`e976b0d` 的行为） | 24 条中 4 条失败：第二座永不取料（`carried=0`）、仓库仍为 1、`planks=0`；`.exit`=1 |
| `reverse-check/workshop_fair_no_crate_grouping.stdout.log` / `.exit` | 保留两轮分配，但去掉"仓库归属最近工坊" | 24 条中 4 条失败：两名工人抢同一箱，`carried=0`、`produce:<first>` 被 claim、第一座记 1 次 failure；`.exit`=1 |

两次反向验证后均已恢复修复代码（工作树干净），上面的正式矩阵是恢复后的结果。

## 6. 关于第一次验收（`attempt-1-gui-click-race/`）

第一次完整验收在代码提交 `a51442d` 上运行时，`gui_1280x720` 的 `gui_order_started_by_menu` 失败
（订单未开启，后续 7 条断言连带失败），同一提交在隔离复跑与"入口烟测 → GUI"同序复跑中均 30/30
通过。原因是上下文菜单在打开后的下一帧才完成布局，单击可能落在行接受输入之前——属于单帧竞态，
不是产品行为变化。

处理方式：不改断言，只在 `production_driver.gd` 的该次点击前等待两帧，并在未开启时重开一次菜单
再点一次（`tries=N` 记录实际尝试次数）。`a642b59` 即包含该改动；本目录的正式矩阵在该提交上取得，
两档 GUI 均为 `tries=1`。第一次失败进程的原始 `cmdline/stdout/stderr/exit/appdata/window` 与当时的
`manifest.txt` 保留在 `attempt-1-gui-click-race/`，未被覆盖。

## 7. 文件索引

| 路径 | 内容 |
| --- | --- |
| `environment.txt` | HEAD、Godot 版本、证据目录、隔离根 |
| `manifest.txt` | HEAD、父提交、运行结束时的工作树状态、失败套件清单 |
| `*/cmdline.txt`、`*.stdout.log`、`*.stderr.log`、`*.exit`、`*.appdata.txt` | 每个进程的命令、输出、退出码、独立 APPDATA |
| `entry_smoke.window.txt` | `[ENTRY_WINDOW] screen/window/viewport` |
| `entry_smoke/shots/` | 正式入口 8 张截图（主菜单 → 殖民地 → 蓝图 → 完工 → 菜单 → 取料 → 木板 → 入库） |
| `gui_*/shots/` | 开发场景两档分辨率各 6 张截图 |
| `reverse-check/` | 两组反向验证日志 |
| `attempt-1-gui-click-race/` | 第一次验收中 `gui_1280x720` 的原始失败证据 |
