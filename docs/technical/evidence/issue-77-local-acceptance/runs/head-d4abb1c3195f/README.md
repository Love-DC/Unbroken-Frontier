# `head-d4abb1c3195f`：PR #78 精确提交上的最终完整验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 精确提交 / 实际测试 HEAD | `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `9dda82c61b8becb8672e2227563ae1c43559343c`，见 `checkout-commit.txt` 与 `manifest.txt` 的 `PARENTS` |
| 隔离 worktree | `E:/UF-pr78-final-d4`（detached HEAD） |
| 测试开始前 `git status --porcelain` | 空（worktree 创建后未做任何改动） |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | `E:/UF-PR-Validation/uf78-final-d4-iso-230449-447`，见 `environment.txt` 的 `ISOLATION` |
| 一键复跑命令 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-final-d4-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

本轮在提交的干净 checkout 上直接按脚本运行，脚本内的 `uf_import` 负责生成本地化二进制与
`.godot/imported` 资源；测试代码、验收脚本与产品代码均未修改。每个 Godot 进程使用独立
`APPDATA`（见各自 `*.appdata.txt`），日常游戏存档未被读写。

## 2. 本轮完整矩阵结果

| 套件 | 结果 | exit |
| --- | --- | --- |
| `production_full` | 138/138 | 0 |
| `production_prepare` | 3/3 | 0 |
| `production_verify` | 7/7 | 0 |
| `carrier_prepare` | 14/14 | 0 |
| `carrier_verify` | 21/21 | 0 |
| `status_one_log`（单原木 HUD） | 16/16 | 0 |
| `logistics_negative`（物流失效恢复） | 31/31 | 0 |
| `gui_1280x720` | 30/30，viewport 1280×720 | 0 |
| `gui_900x600` | 30/30，viewport 900×600 | 0 |
| `headless_storage` / `haul` / `cargo` / `build` / `building_research` / `persistence` / `food_loop` / `rest_loop` / `autonomous_work` / `player_hud` / `simulation_clock` / `work_identity` / `readability` / `art_scene` | 全部通过 | 0 |
| `headless_ground_items` | **48/51（既有基线红）** | 2 |
| `headless_placement_legality` | **17/25（既有基线红）** | 2 |

摘要、原始 stdout/stderr、exit code、命令行与 APPDATA 路径均在本目录；两档 GUI 各 6 张截图在
`gui_1280x720/shots/` 与 `gui_900x600/shots/`。`failures.txt` 与 `manifest.txt` 只列出上述两条
既有红，没有隐藏，也没有新增失败。

## 3. 既有基线红的一致性核对

- `headless_ground_items` 三条失败断言：`compat_v1_additive_load` /
  `v2_migrate_load` / `v3_migrate_load`，与 `runs/head-9dda82c61b8b/` 及父提交 `c0dacf5`
  对照 `runs/head-5c96e31287d0/baseline-c0dacf5-current/` 逐字一致。
- `headless_placement_legality` 八条失败断言名称与上一轮排序后完全相同
  （`ocean_origin_rejected`、`unavailable_terrain_rejected`、`sealed_by_walls_rejected`、
  `bench_interact_blocked_rejected`、`preview_rejects_ocean`、`commit_rechecks_gate`、
  `overlap_still_rejected`、`out_of_range_still_rejected`），均为本地化错误文案与断言期望不一致。
- `import` 退出码 0。stderr 中有 import 首遍生成翻译二进制时的 `Cannot open file *.translation`
  报告（这些文件在本目录对应 worktree 中已存在），以及既有 `power_grid.gd` 三个
  `BuildingTypes` 静态方法解析错误；这些错误在 `main` 上同样存在，不是本轮新增测试失败。

本轮没有修改产品代码、测试期望或验收脚本，证据与报告作为独立提交推送到 PR #78 原分支。
