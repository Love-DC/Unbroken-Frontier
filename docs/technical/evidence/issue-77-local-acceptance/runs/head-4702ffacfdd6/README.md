# `head-4702ffacfdd6`：PR #78 仓库候选轮转修复的精确提交验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 精确提交 / 实际测试 HEAD | `4702ffacfdd689f9c862212154441039710f235a`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `26d4841afd89c95e3ad31f2a7ecfdebff70ad055`，见 `checkout-commit.txt` 与 `manifest.txt` 的 `PARENTS` |
| 隔离 worktree | `E:/UF-pr78-scan-clean`（detached HEAD） |
| 测试开始前 `git status --porcelain` | 空（worktree 创建后未做任何改动） |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | `E:/UF-PR-Validation/uf78-scan-iso-*`，见 `environment.txt` 的 `ISOLATION` |
| 一键复跑 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-scan-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

本轮在提交的干净 checkout 上直接按脚本运行：脚本内的 `uf_import` 负责生成翻译二进制与
`.godot/imported` 资源（不算测试用例，也不改测试期望）；产品代码、测试代码与验收脚本即该提交的
内容，运行期间未再修改。每个 Godot 进程使用独立 `APPDATA`（见各自 `*.appdata.txt`），日常存档未读写。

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
| `storage_scan`（本轮新增） | **24/24** | 0 |
| `colonist_label` | 7/7 | 0 |
| `gui_1280x720` | 30/30，viewport 1280×720 | 0 |
| `gui_900x600` | 30/30，viewport 900×600 | 0 |
| `headless_storage` / `haul` / `cargo` / `build` / `building_research` / `persistence` / `food_loop` / `rest_loop` / `autonomous_work` / `player_hud` / `simulation_clock` / `work_identity` / `readability` / `art_scene` | 全部通过 | 0 |
| `headless_ground_items` | **48/51（既有基线红）** | 2 |
| `headless_placement_legality` | **17/25（既有基线红）** | 2 |

每进程的命令、stdout/stderr、exit code 与 APPDATA 路径都在本目录；两档 GUI 各 6 张截图在
`gui_1280x720/shots/` 与 `gui_900x600/shots/`。`failures.txt` 与 `manifest.txt` 只列出上述两条既有红。

## 3. `storage_scan` 的实测事实

- 场景：1 个工坊 + 9 个各 2 根原木的完工仓库（地形自适应扫描放置，仓库之间至少间隔 4 格）。
- 稳定 ID 排序后，前 8 个仓库的唯一交互格被 `debug_block_tile` 阻断，第 9 个保持可达。阻断的只是
  交互格，`find_path` 真实返回 `target_blocked`，没有伪造 cargo、没有短路路径测量。
- 第 1 轮调度不会测量到第 9 个仓库：测试先用 `debug_dispatch_now` 把轮次对齐，使该轮候选窗口从
  第 2 个仓库开始，第 9 个仓库落在窗口第 8 位，超出每名工人 6 次寻路预算，因此必然拿不到料；
  窗口此后每轮轮转一位。实测 9 个调度轮次后 `carried=1`，第 9 仓 2→1，8 个不可达仓仍各 2。
- 随后恰好产出 1 块木板；总量守恒（18 根原木 → 17 根 + 1 板）；`produce:<workshop>` 释放；
  `debug_failures_for()` 全程 0；每轮寻路调用峰值 12，未超过 `path_budget=12`；
  `max_path_attempts=6`、`production_candidate_cap=8` 与修复前一致。

## 4. 反向验证（`reverse-check/`）

在修复分支上临时把候选生成恢复为“稳定 ID 前缀扫描”（即 `26d4841` 的行为）后重跑同一 `storage_scan`：

| 文件 | 内容 |
| --- | --- |
| `reverse-check/storage_scan_old_prefix_scan.stdout.log` | 旧代码下 67 个调度轮次仍未取到料：`carried=0`、第 9 仓仍为 2、`planks=0` |
| `reverse-check/storage_scan_old_prefix_scan.exit` | `1` |

失败断言：`scan_fetched_from_reachable_tail`、`scan_tail_crate_paid_exactly_one`、
`scan_carrier_holds_one_log`、`scan_produced_one_plank`、`scan_single_conversion`、
`scan_tail_crate_debited_once`（共 6 条，18/24）。恢复修复代码后该套件 24/24，
说明测试覆盖的是真实缺陷，而不是等价改写。

## 5. 既有基线红的一致性

- `headless_ground_items` 3 条失败断言：`compat_v1_additive_load` / `v2_migrate_load` / `v3_migrate_load`。
- `headless_placement_legality` 8 条失败断言名称与 `runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、
  `runs/head-9dda82c61b8b/` 完全相同。
- 父提交 `c0dacf5` 的对照日志在 `runs/head-5c96e31287d0/baseline-c0dacf5-current/`。
- `import` 退出码 0；stderr 中的 `power_grid.gd` 三条 `BuildingTypes` 静态方法解析错误在 `main` 上同样存在。
