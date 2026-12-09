# `head-3f6ad77885fe`：PR #78 每工坊每轮只出一条取料候选的精确提交验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 精确提交 / 实际测试 HEAD | `3f6ad77885feb0ad66c486baf823badadca649fa`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `37a6614d995e1a7f80739d48bbdaecbee1318b3b`（上一轮验收文档提交），见 `manifest.txt` 的 `PARENTS` |
| 隔离 worktree | `E:/UF-pr78-tail-clean`（detached HEAD，从 `3f6ad77` 新建） |
| 测试前 `git status --porcelain` | 空（`status-before.txt`，0 字节；新建 worktree 后、跑任何测试前检查） |
| 运行结束时工作树状态 | 见 `manifest.txt` 的 `WORKTREE_STATUS`：只有本证据目录未跟踪 + 两个 Godot 自动生成的 `.uid`，无 `M`/`D`/`R` |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | `E:/UF-PR-Validation/uf78-tail-clean2-iso-*`（第二次矩阵），见 `environment.txt` 的 `ISOLATION` |
| 一键复跑 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-tail-clean2-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

脚本内的 `uf_import` 生成翻译二进制与 `.godot/imported` 资源（不算测试用例，也不改测试期望）；
产品代码、测试代码与验收脚本即该提交的内容，运行期间未再修改。每个 Godot 进程使用独立
`APPDATA`（见各自 `*.appdata.txt`），日常存档未读写。`matrix-run-2.log` 是脚本自身的完整输出。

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
| `workshop_single_crate` | 18/18 | 0 |
| `workshop_overflow` | 24/24 | 0 |
| **`workshop_tail_window`（本轮新增）** | **23/23** | 0 |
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

### 3.1 同一工坊的多个仓库候选挤占测量窗口

每个工坊的所有仓库候选共享 `produce:<workshop>` 这一个 key，而 `WorkScheduler.rank_candidates()`
按 `(priority, key)` 再排一次序、`_measure_candidates()` 每名殖民者只对该优先级的前
`WORK_MAX_PATH_ATTEMPTS`（6）条做真实寻路。旧代码在"可运行工坊数 ≤ 6"（`!windowed`）时会把同一
工坊的其余仓库作为 tail 一起发出，于是六条同 key 候选连续占满测量窗口：另一座工坊只有一条可达
仓库，却排在第 7 位，**整个当轮都不会被测量**——此时全局上限 8 根本没被触及。

现在**每个工坊每个 dispatch pass 只产生一条候选**（有搬运者持料时是 produce 腿，否则是由
`_storages_in_pass_order()` 轮转出来的那一个仓库的 fetch 腿），tail 多仓库展开已删除。被删掉的
tail 所承担的公平性交给已有的仓库轮转：每个仓库仍会拿到自己的真实寻路，只是发生在后续的
dispatch pass。

### 3.2 未改动的边界

候选上限 8、每殖民者寻路测量上限 6、每轮全局路径预算 12 全部保持原值；`WorkScheduler`、claim key
`produce:<workshop>`、仓库归属（`_crate_ownership` / `_crates_of_workshop`）、库存所有权、取料
转账顺序、生产事务、存档 schema、工坊窗口轮转（`_workshops_in_pass_order`）均未修改。

### 3.3 `storage_scan` 的一条断言随候选宽度收敛

`scan_unreachable_prefix_was_really_measured` 原先断言一轮内至少发生 4 次寻路——那是旧窗口宽度的
产物。每轮只出一条候选后，饥饿轮次只会花 1 次寻路，因此该断言改为 `max_pass_calls >= 1`，
语义不变：不可达前缀确实被交给了真实 `find_path()` 去测量，而不是被启发式跳过。这是本分支自己
新增套件的断言，**两条既有基线红（`headless_ground_items` 48/51、`headless_placement_legality`
17/25）的期望值没有任何改动**。

## 4. `workshop_tail_window` 的实测事实

- 场景：第一座工坊 `building:1`（北侧区域）拥有 **6 个**明确归属它的有料仓库，每个 1 根原木，
  6 个交互格全部 `debug_block_tile` 阻断；第二座工坊 `building:8`（南侧独立区域）拥有一个归属它、
  可达的仓库 `building:9`（1 根原木）。两座订单都开启，`Colonist0` 与 `Colonist1` 都开 production。
- 归属断言：6 个阻断仓库的最近工坊全部是 `building:1`；`building:9` 的最近工坊是 `building:8`
  （`building:8 vs building:8`，无平局）。
- 实测：`building:8` 在 **25 个调度轮次**后取料（`carried=true claimed=true`），`building:1` 的 key
  从未被 claim（`first_claimed=false`），两工人峰值携带 1，仓库 `building:9` 1→0，6 个阻断仓仍各 1，
  恰好 1 块木板，原木 7→6（守恒 7 → 6 + 1 板），两座 claim 释放，两座失败计数 0，
  `cap=8`、`max_path_attempts=6`、`path_budget=12` 未变，每轮寻路峰值 3 ≤ 12。
- `tail_both_candidates_were_measured max_pass_calls=3` 说明可达仓库与同类候选都真正做了寻路测量，
  不是靠"这一轮恰好没别的工坊"通过。

## 5. 反向验证（`reverse-check/`）

| 文件 | 临时改动 | 结果 |
| --- | --- | --- |
| `workshop_tail_window.*` | 恢复旧的 tail 多仓库展开（`!windowed` 时把同一工坊其余仓库一并 append） | 23 条中 4 条失败：263 个调度轮次内第二座 `carried=false claimed=false`、仓库仍为 1、`planks=0`，守恒断言随之失败；`.exit=1` |

改回修复代码后同一套件重跑 23/23，正式矩阵（`matrix-run-2.log`）再次 23/23。

## 6. 第一次矩阵（`attempt-1-full-matrix/`）与 `headless_rest_loop` 的偶发

第一次完整矩阵（同一提交 `3f6ad77`）在 `headless_rest_loop` 上有 2 条失败，其余套件与第二次矩阵
一致：

- 失败断言：`new_colonist_energy_is_100` 与 `work_report_carries_energy_and_rest`，实测
  `energy=99.9987088183334`，`is_equal_approx` 对 100.0 的比较因这一丝衰减而不成立。
- 隔离复跑：同一提交上先复现 1 次（`recheck-rest-loop/isolated-fail-3f6ad77.*`，exit 1），随后
  **同提交 3/3 通过**（`ab-mine-1..3.*`），父提交 `37a6614` 亦 **4/4 通过**
  （`tail6-rest-parent.*`、`ab-parent-1..3.*`）。第二次完整矩阵该套件 83/83、exit 0。
- 结论：这是该套件对"世界创建到检查之间经过的模拟时间"的时序敏感（能量按模拟小时衰减，
  创建后若多跑若干帧就会掉出 `is_equal_approx` 的容差），与本轮候选改动无关；本轮据此判定为
  环境时序偶发，**未修改该套件任何期望值**，两次矩阵的原始输出都保留（`attempt-1-full-matrix/matrix-run-1.log`
  与 `matrix-run-2.log`）。

## 7. 文件索引

| 路径 | 内容 |
| --- | --- |
| `environment.txt` | HEAD、Godot 版本、证据目录、隔离根 |
| `manifest.txt` | HEAD、父提交、运行结束时工作树状态、失败套件清单 |
| `status-before.txt` | 测试前工作树状态（空） |
| `matrix-run-2.log` | 第二次（正式）完整矩阵的脚本输出 |
| `*.cmdline.txt`、`*.stdout.log`、`*.stderr.log`、`*.exit`、`*.appdata.txt` | 每个进程的命令、输出、退出码、独立 APPDATA |
| `gui_*/shots/` | 开发场景两档分辨率各 6 张截图 |
| `entry_smoke/shots/` | 正式入口 8 张截图 |
| `entry_smoke.window.txt` | `[ENTRY_WINDOW]` screen/window/viewport |
| `reverse-check/` | 恢复旧 tail 展开后的失败输出（stdout/stderr/exit） |
| `attempt-1-full-matrix/` | 第一次矩阵中 `headless_rest_loop` 的原始证据、当时的 `manifest.txt` / `failures.txt` 与 `matrix-run-1.log` |
| `recheck-rest-loop/` | `headless_rest_loop` 的隔离复跑（同提交 1 次失败 + 3 次通过、父提交 4 次通过） |
