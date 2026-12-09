# `head-2ec1828ec372`：PR #78 单仓归属与工坊窗口轮转的精确提交验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 精确提交 / 实际测试 HEAD | `2ec1828ec372e7427bdbbc7558f218bb0f756e47`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `e6f3e3e3db14a9d22a9d10b6d7b0a80b26ef36d8`（本轮代码与测试提交），见 `manifest.txt` 的 `PARENTS` |
| 再上一级 | `22ef2e756045f7cdd7f93c7b4bc5932e6be58822`（上一轮验收提交，本轮起点） |
| 隔离 worktree | `E:/UF-pr78-fair5`（detached HEAD） |
| 测试前 `git status --porcelain` | 空（worktree 从 `2ec1828` 新建后、跑任何测试前检查） |
| 运行结束时工作树状态 | 见 `manifest.txt` 的 `WORKTREE_STATUS`：只有本证据目录未跟踪 + 两个 Godot 自动生成的 `.uid`，无 `M`/`D`/`R` |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | `E:/UF-PR-Validation/uf78-fair5-iso-*`，见 `environment.txt` 的 `ISOLATION` |
| 一键复跑 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-fair5-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

脚本内的 `uf_import` 生成翻译二进制与 `.godot/imported` 资源（不算测试用例，也不改测试期望）；
产品代码、测试代码与验收脚本即该提交的内容，运行期间未再修改。每个 Godot 进程使用独立
`APPDATA`（见各自 `*.appdata.txt`），日常存档未读写。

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
| `workshop_fair` | 24/24 | 0 |
| **`workshop_single_crate`（本轮新增）** | **18/18** | 0 |
| **`workshop_overflow`（本轮新增）** | **24/24** | 0 |
| `colonist_label` | 7/7 | 0 |
| `entry_smoke`（正式入口） | 36/36 | 0 |
| `gui_1280x720` | 30/30，viewport 1280×720 | 0 |
| `gui_900x600` | 30/30，viewport 900×600 | 0 |
| `headless_storage` / `haul` / `cargo` / `build` / `building_research` / `persistence` / `food_loop` / `rest_loop` / `autonomous_work` / `player_hud` / `simulation_clock` / `work_identity` / `readability` / `art_scene` | 全部通过 | 0 |
| `headless_ground_items` | **48/51（既有基线红）** | 2 |
| `headless_placement_legality` | **17/25（既有基线红）** | 2 |

两档 GUI 的 `gui_architect_opened_by_click` 与 `gui_order_started_by_menu` 均为 `tries=1`。
`manifest.txt` 的 `FAILURES` 只列出两条既有基线红。

## 3. 本轮修复

### 3.1 单个有料仓库仍被两座工坊同时提供

`_storages_for_workshop()` 在 `storages.size() <= 1` 时直接返回，于是"同一种原料只有一个已装货
仓库、但有两座订单开启的工坊"时，两座工坊各自拿到同一个单元素数组，各生成一条
`produce:<workshop>` 候选：两名工人走向同一个箱子，一人取走原木，另一人的订单记一次 failure。

现在归属是一个**每轮一次**的映射（`_crate_ownership`），覆盖所有有料仓库，包括只有一个的情况；
`_crates_of_workshop()` 再把仓库分给唯一一座工坊。距离只决定归属（平局按稳定 id），可达性仍由
现有 `find_path` 测量。单工坊（`benches.size() <= 1`）时映射为空，全部仓库归该工坊，`multi_storage`
与 `storage_scan` 行为完全不变。

### 3.2 可运行工坊超过 8 座时尾部工坊永久饥饿

第一轮按 `production_ids()` 顺序取前 8 座就 `break`，第 9 座永远进不了候选。而且**只轮转发出的
列表并不解决问题**：`rank_candidates()` 会按 `(priority, stable key)` 再排一次，`_measure_candidates()`
每个殖民者只测量该优先级的前 `WORK_MAX_PATH_ATTEMPTS`（6）条，所以一个 8 宽的窗口里"键排序最靠后"
的工坊永远不会被测量。

现在当可运行工坊多于一个殖民者能测量的数量时，**窗口本身轮转**且宽度不超过测量容量
（`_workshops_in_pass_order`），因此窗口里的每一座都会真正被寻路测量，转一圈覆盖所有工坊；
单座工坊的额外仓库只在窗口已覆盖全部工坊时才随行（否则它们会占掉别的工坊需要的可测量槽位）。

### 3.3 候选生成保持有界

仓库归属改为每个配方输入每轮算一次（`_crate_ownership`），取代原先"每座工坊都重扫所有工坊 ×
所有仓库"的 O(工坊²×仓库) 行为；工坊集合先做一次廉价筛选，再做轮转；不为公平性物化所有未使用
候选——窗口内每座工坊只出一条 head 候选。未引入新的调度框架。

## 4. `workshop_single_crate` 的实测事实

- 场景：两座完工工坊、**一个**只有 1 根原木的仓库、两名殖民者都开启生产。
- 归属按最近工坊规则判定为 `building:3`（距离 8），另一座为 `building:1`（距离 10），无平局。
- 实测：归属方拿到并执行取料（`owner_claimed=true`），非归属方**从未**获得该箱候选
  （`other_claimed=false`），两工人峰值携带 1（`max_carried=1`），仓库 1→0，恰好 1 块木板，
  日志总量 1→0（守恒），两座 claim 均释放，两座 order 的失败计数均为 0，每轮寻路峰值 1 ≤ 12。

## 5. `workshop_overflow` 的实测事实

- 场景：9 座订单开启的完工工坊。**先放 9 座工坊、再放 9 个仓库**，因此工坊 id 为
  `building:1..9`，而 `production_ids()` 按字符串排序，`building:9` 正是**末位**（测试断言
  `overflow_ninth_bench_is_last_in_production_order`）。前 8 座的仓库各 2 根且交互格全部阻断，
  第 9 座（`building:9`）的仓库 1 根且可达，位于独立的南侧区域，阻断格无法参与切断其路线。
- 实测：第 9 座在 **14 个调度轮次**后取料（`carried=1 claimed=true`），仓库 1→0，8 个阻断仓仍各 2，
  前 8 座的 key 从未被 claim（`prefix_claimed=false`），恰 1 板，守恒 17→16+1，9 个 claim 全部释放，
  9 座失败计数全 0，`cap=8`、`max_path_attempts=6`、`path_budget=12` 未变，每轮寻路峰值 12 ≤ 预算。

## 6. 反向验证（`reverse-check/`）

| 文件 | 临时改动 | 结果 |
| --- | --- | --- |
| `workshop_single_crate_skip_one_crate.*` | 恢复"只有一个仓库就跳过归属" | 18 条中 2 条失败：非归属工坊拿到同一箱（`other_claimed=true`），且其 order 被记 1 次 failure（`other=1`）；`.exit=1` |
| `workshop_overflow_no_rotation.*` | 关闭工坊窗口轮转（退回固定前缀） | 24 条中 4 条失败：168 轮后第 9 座仍 `carried=0`、仓库仍 1、无木板；`.exit=1` |
| `workshop_overflow_rotation_only.*` | 保留轮转但窗口宽度仍为 8 | 24 条中 4 条失败：166 轮后同样饥饿；`.exit=1`。这组证明"仅改变 `shops` 输出顺序"不足以让末位工坊进入被测量子集 |

三组都在临时改动后运行，随后恢复修复代码并重跑正式矩阵（上表即恢复后的结果）。

## 7. 第一次矩阵（`attempt-1-first-matrix/`）与本轮的两处偶发

第一次完整矩阵在代码提交 `e6f3e3e` 上运行时有两处异常，均已隔离复跑并保留原始日志：

1. **`gui_900x600` 5 条失败**，起点是 `gui_architect_opened_by_click`（面板 `active=false`），后续
   4 条连带失败。同一提交隔离复跑 30/30；同一轮 `gui_1280x720` 30/30。判断为世界启动后 HUD 下一帧
   才完成布局、首帧点击落在按钮接受输入之前。处理为**不改断言**：点击前等两帧、重读按钮矩形、
   未打开则再点一次并记录 `tries=N`（提交 `2ec1828`）。本轮正式矩阵两档均为 `tries=1`。
   原始失败进程的命令/stdout/stderr/exit/window/manifest 与当时截图保留在本目录。
2. **`headless_cargo` exit=124**（超时），但该进程自身已打印
   `[CARGO_RESULT] mode=unit ok=true passed=49 failed=0`，属退出挂起而非断言失败；隔离复跑
   exit=0、49/49（`recheck-headless_cargo.stdout.log`）。本轮正式矩阵该套件 exit=0。

## 8. 正式入口烟测的 stderr 噪声（本轮核查）

`entry_smoke.stderr.log` 含 `ERROR: Capture not registered: 'beehave'.`、`ObjectDB instances were
leaked at exit`、`resources still in use at exit`。本轮新增对照：**不带** `--uf-entry-smoke` 的普通
启动（`--headless --quit-after 180` 直接启动 `res://scenes/menus/main_menu/main_menu.tscn`）
同样打印 `Capture not registered: 'beehave'`（`plain_startup_no_smoke.stderr.log`），且上一轮
`headless_storage`（完全不用入口烟测）也有同一组错误。因此这是既有引擎/插件层噪声，不是本轮引入的
回归，本轮不扩大范围处理。

## 9. 文件索引

| 路径 | 内容 |
| --- | --- |
| `environment.txt` | HEAD、Godot 版本、证据目录、隔离根 |
| `manifest.txt` | HEAD、父提交、运行结束时的工作树状态、失败套件清单 |
| `*.cmdline.txt`、`*.stdout.log`、`*.stderr.log`、`*.exit`、`*.appdata.txt` | 每个进程的命令、输出、退出码、独立 APPDATA |
| `entry_smoke.window.txt` | `[ENTRY_WINDOW]` screen/window/viewport |
| `entry_smoke/shots/` | 正式入口 8 张截图 |
| `gui_*/shots/` | 开发场景两档分辨率各 6 张截图 |
| `reverse-check/` | 三组反向验证的 stdout/stderr/exit |
| `attempt-1-first-matrix/` | 第一次矩阵中 `gui_900x600` 与 `headless_cargo` 的原始证据与当时 manifest、截图 |
| `recheck-headless_cargo.stdout.log` | `headless_cargo` 隔离复跑输出（exit 0、49/49） |
| `recheck-gui_900x600/shots/` | `gui_900x600` 隔离复跑截图（30/30） |
| `plain_startup_no_smoke.*` | 不带测试标志的普通启动 stdout/stderr，用于确认 beehave 噪声 |
