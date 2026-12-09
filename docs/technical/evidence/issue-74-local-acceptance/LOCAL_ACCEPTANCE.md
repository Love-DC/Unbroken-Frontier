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

> §1–§9 是 Issue #74 首次实现时的完整矩阵（HEAD `cb5e495`）。复审修复后的补充运行见 **§10**（HEAD `d18ff39`，证据目录 `runs/head-d18ff39fd623/`）。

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

## 10. 复审修复：v6 解码校验仓库「接受物品集合」

针对 PR #75 审查意见（[comment 7534549712](https://github.com/Love-DC/Unbroken-Frontier/pull/75#issuecomment-7534549712)）。

### 10.1 问题与改动

问题：`colony_state.gd` 的 v6 解码只检查 `ItemTypesScript.is_valid_id(item_id)`，因此一个全局有效、但该仓库类型不接受的物品（`ore.iron`、`food.berry`）可以随存档进入 `wood_storage`。运行时 `can_accept_storage()` 会拒绝这类物品，而 `can_remove_storage()` 同样按接受集合拒绝，于是形成**任何正常玩法都无法取回**的库存。

改动（唯一生产代码改动，7 行）：

```gdscript
# godot/scripts/world/colony_state.gd，v6 storage 解码内层 item row
if not BuildingTypesScript.storage_accepted_items(type_id).has(item_id):
    return _reject("storage['%s'] does not accept item '%s'" % [building_id, item_id])
```

位置在「全局 ID 有效」检查之后、「重复物品」检查之前；命中即 `return _reject(...)`，该分支发生在解码局部变量阶段，尚未写入任何成员。

### 10.2 新增测试（`storage_driver.gd` → `storage_full`）

| 断言 | 覆盖 |
| --- | --- |
| `v6_roundtrip_keeps_wood` | 正向控制：合法 `wood.log` 行仍解码成功，数量 3 |
| `unaccepted_ore_iron_rejected` | 负向：`ore.iron` 全局有效但不被接受 → 解码失败，`last_error` 含 `does not accept` |
| `unaccepted_food_berry_rejected` | 同上，第二种全局有效物品 |
| `pollution_probe_seeded` | 先把合法 v6 载荷解入同一个实例 |
| `pollution_decode_rejected` | 同一实例再解入夹带 `ore.iron` 的载荷 → 拒绝 |
| `pollution_state_unchanged` | 失败后 `serialize()` 与失败前逐字符相同，`storage_total == 3`（无部分写入） |

`storage_full` 断言数 79 → 85，其余断言保持不变。

### 10.3 反向对照（证明测试确实能捕获该缺陷）

在**同一工作树**用 `git checkout -- godot/scripts/world/colony_state.gd` 只撤掉那 7 行（保留新测试），跑同一条 `storage_full`：

```
[UF_SUITE_RESULT] suite=storage_full total=85 passed=81 failed=4 ok=false   exit=1
[FAIL] unaccepted_ore_iron_rejected
[FAIL] unaccepted_food_berry_rejected
[FAIL] pollution_decode_rejected
[FAIL] pollution_state_unchanged
```

恢复修复后同一条命令 85/85、exit 0。反向对照的完整产物在 `negative_control_without_fix/`（含 README、stdout、exit、cmdline、appdata）。

### 10.4 本轮执行（HEAD `d18ff39fd6230e4467dfd142ad58411d0b76796b`）

父提交 `cd73500536dec4a10b1866298b837c586767a2aa`；Godot `4.7.2.stable.official.ed1daf0bf`。
每个进程独立 APPDATA（本次两次运行分别落在 `E:/UF-PR-Validation/mvp05a-fix-iso-080509` 与 `...-080317`，逐进程路径见各 `*.appdata.txt`）；未读写用户存档。

| Suite | exit | 断言 | 结果 |
| --- | --- | --- | --- |
| import | 0 | — | 完成 |
| storage_full | 0 | 85/85 | PASS |
| storage_prepare | 0 | 2/2 | PASS |
| storage_verify | 0 | 6/6 | PASS |
| headless_persistence | 0 | 178/178 | PASS |
| headless_cargo | 0 | 49/49 | PASS |
| headless_haul | 0 | 31/31 | PASS |
| headless_build | 0 | 66/66 | PASS（见下） |

实测命令行（节选自 `*.cmdline.txt`）：

```bash
# 新增解码测试 + 账本 + 跨进程存档用例
--headless --path <worktree>/godot res://scenes/dev/storage_test.tscn -- --uf-storage-mode=full --uf-suite-id=storage_full
--headless --path <worktree>/godot res://scenes/dev/storage_test.tscn -- --uf-storage-mode=prepare --uf-suite-id=storage_prepare
--headless --path <worktree>/godot res://scenes/dev/storage_test.tscn -- --uf-storage-mode=verify --uf-autoload-save --uf-save-slot=mvp05a_storage --uf-suite-id=storage_verify
# 相关回归
--headless --path <worktree>/godot res://scenes/dev/persistence_test.tscn -- --uf-suite-id=headless_persistence
--headless --path <worktree>/godot res://scenes/dev/cargo_test.tscn -- --uf-suite-id=headless_cargo
--headless --path <worktree>/godot res://scenes/dev/haul_test.tscn -- --uf-suite-id=headless_haul
--headless --path <worktree>/godot res://scenes/dev/build_test.tscn -- --uf-suite-id=headless_build
```

`headless_build` 在整轮运行中一次进程启动即段错误（exit 139，stdout 只到 `world created` + 1 条 PASS，stderr 为空，与 §8 记录的引擎启动期偶发崩溃同型）；单跑 66/66 通过。现场保留在 `attempts/attempt-1-segfault-headless_build/`，原始终端记录在 `attempts/`，最终逐套件状态见 `console.log`。

### 10.5 未做的验证及理由

- **GUI 未重跑**：本次改动只影响**存档解码的拒绝路径**，GUI 走的是新建世界与实时账本 API；`storage_full` 已覆盖同一条 `ColonyState.deserialize()`。GUI 矩阵（1280×720 / 900×600）在 `cb5e495` 上已通过且未受本改动影响，故不重复整套矩阵，避免把旧截图重新包装成新证据。
- **未重跑其余 harness 套件**（research/food/rest/autonomous_work/player_hud/clock 等）：它们的存档路径由 `headless_persistence` 178 条断言统一覆盖，且本次只新增一条拒绝规则，未改动编码、迁移或任何写入路径。

### 10.6 保持不变的行为（已由断言保护）

- v5→v6 迁移：只补空账本，不改写既有字段（`v5_migrates` / `v5_migration_adds_empty_storage` / `v5_migration_keeps_other_state` 仍 PASS）。
- 合法 `wood.log` 存档：`v6_roundtrip_keeps_wood` + `persist_*` + `storage_prepare/verify` 全通过。
- 其他 ColonyState 数据（建筑、cargo、research、food、energy）：`headless_persistence` 178/178、`headless_cargo` 49/49 通过；`pollution_state_unchanged` 逐字符比对整份 `serialize()`。
- 解码失败原子性：沿用原有「解码到局部变量、最后统一赋值」结构，未做重构；`pollution_*` 三条断言把它钉住。

证据目录：`docs/technical/evidence/issue-74-local-acceptance/runs/head-d18ff39fd623/`。
