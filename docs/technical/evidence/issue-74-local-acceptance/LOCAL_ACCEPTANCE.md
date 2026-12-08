# MVP-05A 本地存储与实体搬运 — 本地验收记录（Issue #74）

日期：2026-12-09。本文件只记录**实际执行过**的运行；没有执行的检查项不会被写成 PASS。

## 1. 基线与环境

| 项目 | 值 |
| --- | --- |
| 远程基线 `origin/main` | `2480ff7c7a786023893544e2d97be3200519bb99` |
| 分支 | `feat/issue-74-mvp05a-local-storage` |
| 实际测试 HEAD | `cb5e49589b8dce80905df566e006243c0901fdc2` |
| 该 HEAD 的父提交 | `7cb33f32c04c0a505be4aee09c01f1d8b36586fb` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 隔离工作区 | `E:/UF-PR-Validation/mvp05a-storage`（独立 worktree，日常 checkout 未改动） |
| 隔离 APPDATA | `E:/UF-PR-Validation/mvp05a-iso-070652/<suite>/appdata`，每个进程独立；prepare/verify 共用 `storage_restart` profile |
| 用户存档 | 未读写 |

证据目录：`docs/technical/evidence/issue-74-local-acceptance/runs/head-cb5e49589b8d/`。
每个进程保留 `stdout.log`、`stderr.log`、`exit`、`appdata.txt`、`cmdline.txt`；UI 运行另有 `window.txt` 与 `shots/`。

## 2. 命令模式

逻辑 suite（headless）：

```bash
APPDATA=<isolated> <BIN> --headless --path <worktree>/godot <scene> -- [args] --uf-suite-id=<name>
```

真实窗口：

```bash
APPDATA=<isolated> <BIN> --path <worktree>/godot \
  --windowed --resolution <WxH> --position 0,0 \
  res://scenes/dev/storage_test.tscn -- \
  --uf-hud-window=<WxH> --uf-hud-shot-prefix=<evidence>/gui_<WxH>/shots/issue74_ \
  --uf-storage-mode=gui --uf-suite-id=gui_<WxH>
```

跨进程存档（两个独立进程、同一个隔离 profile）：

```bash
# 1) 写档并退出
... res://scenes/dev/storage_test.tscn -- --uf-storage-mode=prepare --uf-suite-id=storage_prepare
# 2) 新进程读档
... res://scenes/dev/storage_test.tscn -- --uf-storage-mode=verify \
    --uf-autoload-save --uf-save-slot=mvp05a_storage --uf-suite-id=storage_verify
```

## 3. 结果汇总（HEAD `cb5e495`）

| Suite | exit | 断言 | 结果 | 证据文件前缀 |
| --- | --- | --- | --- | --- |
| import | 0 | — | 完成（stderr 见 §6） | `import.*` |
| storage_full | 0 | 79/79 | PASS | `storage_full.*` |
| storage_prepare | 0 | 2/2 | PASS | `storage_prepare.*` |
| storage_verify | 0 | 6/6 | PASS | `storage_verify.*` |
| gui_1280x720 | 0 | 24/24 | PASS | `gui_1280x720.*` |
| gui_900x600 | 0 | 24/24 | PASS | `gui_900x600.*` |
| headless_haul | 0 | 31/31 | PASS | `headless_haul.*` |
| headless_cargo | 0 | 49/49 | PASS | `headless_cargo.*` |
| headless_build | 0 | 66/66 | PASS | `headless_build.*` |
| headless_building_research | 0 | 201/201 | PASS | `headless_building_research.*` |
| headless_persistence | 0 | 178/178 | PASS | `headless_persistence.*` |
| headless_food_loop | 0 | 88/88 | PASS | `headless_food_loop.*` |
| headless_rest_loop | 0 | 83/83 | PASS | `headless_rest_loop.*` |
| headless_autonomous_work | 0 | 75/75 | PASS | `headless_autonomous_work.*` |
| headless_player_hud | 0 | 43/43 | PASS | `headless_player_hud.*` |
| headless_simulation_clock | 0 | 27/27 | PASS | `headless_simulation_clock.*` |
| headless_ground_items | 2 | 48/51 | FAIL（既有基线，§7） | `headless_ground_items.*` |
| headless_placement_legality | 2 | 17/25 | FAIL（既有基线，§7） | `headless_placement_legality.*` |

原始终端记录：`runs/head-cb5e49589b8d/console.log`。

## 4. storage_full 覆盖（79 条断言）

| 断言名前缀 | 条数 | 覆盖内容 |
| --- | --- | --- |
| `type_` / `accepted_set_` | 3 | `wood_storage` 可放置、被识别为 storage、只接受 `wood.log` |
| `ledger_` | 11 | 建库即建账；拒绝未知物品/0/负数/未知建筑；容量夹紧；超量取出拒绝；全部取出 |
| `stocked_` | 1 | 有库存的仓库拒绝拆除（不销毁真实物品） |
| `inbound_` | 9 | 殖民者从地面堆取货、走进仓库、地面清空、蓝图账本不受影响、容量可见 |
| `capacity_` / `full_` | 6 | 提交时共享容量、部分接收、满仓拒绝但保留 cargo、总数守恒 |
| `fault_` | 9 | 两侧事务各自回滚：`cargo_remove` / `storage_add` / 取出侧 `cargo_add` |
| `retrieve_` | 9 | 命令受理、实体取货、库存减少、落地、守恒、claim 释放 |
| `invalid_` | 3 | 建筑被删后拒绝入库，货物留在身上 |
| `unreachable_` | 2 | 八向封死时不接受取出命令，不会瞬移 |
| `persist_` | 5 | 存档→读档后库存与携带复原，总量守恒 |
| `chunk_` | 6 | 区块卸载、重载后地面与库存一致 |
| `alt_` / `switch_` / `slot_` | 4 | 另一个存档槽独立，切回后恢复本槽 |
| `blueprint_` | 3 | 蓝图材料投递照旧，且不计入 storage |
| `v5_` / `v6_` | 5 | v5→v6 只补空账本；v6 往返；v5 夹带 storage 被拒 |
| `unknown_` / `negative_` / `duplicate_` | 3 | 未知 owner、负数、重复 owner 一律拒绝 |
| 合计 | 79 | |

`storage_verify`（新进程）断言：autoload ok、原生 schema v6、期望值可取、库存 11、携带 4、总量 15。

GUI 24 条断言覆盖：真实 viewport 尺寸、Build 按钮点击、Architect 菜单（Tab + 键 2 选仓库）、真实鼠标放置蓝图、按键 B 关闭 Architect、材料搬运+施工完工、地面原木被搬进仓库、容量文本可读、右键上下文菜单出现「取出 1 个木料」、实体取货、落地、总量守恒。

## 5. GUI 实测尺寸

| Suite | screen | window | viewport | 截图 |
| --- | --- | --- | --- | --- |
| gui_1280x720 | 1920×1080 | 1280×720 | 1280×720 | `gui_1280x720/shots/issue74_01..06_*.png` |
| gui_900x600 | 1920×1080 | 900×600 | 900×600 | `gui_900x600/shots/issue74_01..06_*.png` |

截图（两档同名）：

1. `01_storage_blueprint_placed` — 真实点击放置后的蓝图
2. `02_storage_completed` — 材料搬运与施工完成后
3. `03_storage_contents_and_capacity` — 入库后，右上「木材仓库 building:1 N/80 已存 剩余 N」
4. `04_retrieve_context_menu` — 右键菜单「取出 1 个木料 / 拆除」
5. `05_colonist_carrying_retrieved_log` — 殖民者扛着取出的原木
6. `06_retrieved_log_on_ground` — 原木落地

1280×720 下容量行显示为 `木材仓库 building:1 8/80 已存 剩余 72`；900×600 下完整可见、无截断。

## 6. stderr 现状（如实记录）

| 进程 | 内容 |
| --- | --- |
| import | `power_grid.gd` 三处既有解析错误（`power_supply` / `power_demand` / `is_power_conduit` 不在 `BuildingTypes` 中）。该脚本不属于本切片，main 上同样存在。 |
| storage_full / prepare / verify | `ERROR: Capture not registered: 'beehave'.`；退出时 `ObjectDB instances were leaked`、`resources still in use` 警告（引擎退出清理，既有现象）。 |
| GUI 两档 | 与上面相同的 capture / 退出清理警告；无脚本错误、无解析错误。 |

没有任何一条 storage 断言失败被隐藏：失败会同时体现在 stdout 的 `[FAIL]`、`UF_SUITE_RESULT failed=` 与进程 exit code。

## 7. 既有基线失败（不是本分支引入）

在**未改动的 main 工作区** `E:/UF-PR-Validation/mvp05a-main`（HEAD `2480ff7`）上执行同样命令：

| Suite | main 结果 | 本分支结果 |
| --- | --- | --- |
| ground_items | 48/51，exit 2 | 48/51，exit 2（同 3 条 `compat_v1_additive_load` / `v2_migrate_load` / `v3_migrate_load`） |
| placement_legality | 17/25，exit 2 | 17/25，exit 2 |
| building_research | 201/201 | 201/201（更新登记表期望后） |

对照日志：`baseline-main/`（含 `main_ground_items.*`、`main_placement.*`、`main_research.*`、`environment.txt`）。

## 8. 一次瞬时崩溃（已复现为通过）

第一次完整运行时，`headless_autonomous_work` 在打印 `world created` 后立即段错误（exit 139，无任何断言、无脚本错误）；单独重跑 75/75 通过，随后整轮重跑也 75/75 通过。保留原始终端记录：`runs/head-cb5e49589b8d/attempts/attempt-1-segfault-autonomous-work.console.log`。判定为引擎启动期偶发崩溃，与本切片的代码路径无关，但如实记录。

## 9. 未覆盖 / 限制

- 未实现生产设施、配方、`wood.plank`、production 工作类别（Issue #74 明确不在本切片）。
- 存储只有 `wood.log`；容量 80 为原型值，写在建筑类型表内。
- 仓库美术为占位方块，未新增美术资产。
- 有库存的仓库拒绝拆除；「拆除时掉落」不在本切片内，属于后续设计。
- 900×600 下殖民者条与左上管理按钮存在重叠，这是 main 上既有的 HUD 布局问题（同 PR #71 验收截图一致），本切片未修改。
