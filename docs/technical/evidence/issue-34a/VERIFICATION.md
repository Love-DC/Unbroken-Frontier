# Issue #34-A — 树木与木材资源循环：验证报告（审查修复轮）

## 1. 交付标识

| 项 | 值 |
| --- | --- |
| 基线 | `main @ 1c77a1115e6062ca56f06c98eaa0a5043d51b2da` |
| 隔离工作区 | `E:/UF-issue34A`（独立仓库，不修改 `E:/Unbroken-Frontier`） |
| 对比工作区 | `E:/UF-issue34A-base`（`git worktree --detach 1c77a111`） |
| 分支 | `feat/issue-34a-tree-wood`（原分支上修复，未新建 PR） |
| **代码测试 HEAD** | **`f062599f13c7083a2f545d0db9d79ad11f67b9ed`**（后续只追加证据提交，代码不再改动） |
| 引擎 | Godot 4.7.2.stable.official.ed1daf0bf（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 总控退出码 | `SWEEP_EXIT=0`（`sweep.exit`；`sweep.log` 末行 `SWEEP PASS: all 8 stages exited 0 with checks`） |

代码提交已规范化提交消息末尾换行，使 GitHub API 重放后的远端 SHA 与本地一致。

## 2. 本轮修复（对应独立审查三项）

### 2.1 树木生命周期：砍伐移除个体，只允许种源扩散

- `TreeEcology.commit_chop()` 直接 `clear_tree()`：`tree_id / tree_growth / tree_roots / tree_updated` 四个通道同时归零。**不存在树桩状态**，`REGROW_PER_SECOND` 已删除，只保留活树生长速率 `GROWTH_PER_SECOND`。
- `catch_up()` 只做两件事：活树向成熟生长；**空格**在「同区块、半径 1 内存在存活成熟树（种源）」且自身为森林、未腐化时，按时间片确定性抽签establish。没有种源就没有新树，被砍格不会凭空长回。
- 新树身份由 `seedling_id(seed, wx, wy, at)` 给出：把建立时间片折进哈希，因此既是 `(seed, 绝对格, 世界时间)` 的纯函数，又**必然不同于**被砍掉的那棵的 `stable_id`。
- 腐化格在 `fill_chunk()`、`catch_up()`、`adopt_baseline()` 三条路径上都被排除；`PlantEcology.apply_corruption()` 在同一事务里清树与 roots。
- 植物生态规则未改动：`PlantTypes` 未增加树种，植物通道与签名不变。

### 2.2 旧存档树木迁移：以存档自身保存的 corruption 与 terrain 为准

- 新增 `TreeEcology.adopt_baseline(data, baseline)`：生成器只当**模板**，逐格判定 `corruption == 0 && tile == 森林` 才采纳，其余格连同 id/growth/roots/时钟一起清空。
- `world_save.gd` 的 pre-tree 迁移分支改为调用它，不再整通道复制（旧实现会覆盖腐化格的地形判定）。
- 迁移用例（真实 WorldSave v4 文件 + 运行期腐化 + 地形改动 + 地面物品/矿/植物/探索/时间）验证：腐化格与非森林格无树、无 roots、无残留生长时钟；其余状态逐项保留。

### 2.3 树木 schema 严格校验：root 与 chunk 强耦合

最终规则（`ChunkData.deserialize_ecology()` + `WorldSave.load_world()`）：

| root `tree_version` | chunk `trees` / `tree_version` | 结果 |
| --- | --- | --- |
| 存在且 = 1（当前版本） | 两者都必须存在且合法 | 接受 |
| 存在且 = 1 | 缺任一 | **拒绝**（不再静默清空森林） |
| 存在但不等于 1 | — | **拒绝**（root 版本不匹配） |
| 不存在（pre-tree legacy） | 两者都不存在 | 接受，随后按 2.2 重建基线 |
| 不存在（pre-tree legacy） | 存在任一 | **拒绝**（旧档不可能有树通道；防止删掉 root 标记即静默复活森林） |
| 任意 | 只出现其中一个 | **拒绝**（半条记录） |
| 任意 | `tree_version` ≠ 1 | **拒绝** |
| v4 且无 `ecology_version`，但有 `tree_version` | — | **拒绝** |

负向用例先在槽里放一个哨兵区块，再加载坏档，断言 `ok=false` 且 `modified_chunk_count==1 / has_modified_chunk("7,7")` 仍成立——即**没有任何部分替换**。

### 2.4 既有迁移 fixture 的准确性修正（4 处，断言不变）

严格化后，几个既有套件用**当前**序列化器合成旧档，会写出「旧版本 root + 带树通道的 chunk」这种历史构建不可能产生的文件。修正的是 fixture 形状，不是断言：

- `ChunkData.serialize_v3_compat()`：v2/v3 记录在 Issue #34 之前不存在树通道，改为经 `TreeEcology.strip_tree_channel()` 输出。
- `TreeEcology.strip_tree_channel(record)`：新增，迁移 fixture 用它表达真实旧档形状。
- `persistence_driver._raw_world()`：v1 根下逐条剥离树通道。
- `plant_ecology_driver` 的 v3 稀疏 fixture：同样改用它。

15 套回归的断言名与结果**逐条未变**（见 §5 的 819/819 对比）。

## 3. 单项测试报告与完整退出码

全部由 `docs/technical/evidence/issue-34a/run_issue34a.sh` 以**子进程退出码**为唯一判定；日志中的 marker 只作为证据上下文。

| 阶段 | 内容 | 断言数 | 退出码 | 证据 |
| --- | --- | ---: | ---: | --- |
| `unit` | 规则、生命周期、守恒、稀疏记录、chunk 级 schema | 36 | **0** | `sweep/unit.stdout.log`, `.exit` |
| `integration` | 真实调度/导航/预留/工作周期、跨区块、卸载重载 | 15 | **0** | `sweep/integration.stdout.log`, `.exit` |
| `persist_write` | 真实场景砍伐并写槽 | 5 | **0** | `sweep/persist_write.stdout.log`, `.exit` |
| `migration` | 真实 v4 档 → pre-tree 旧档迁移（腐化 + 地形 + 全状态） | 25 | **0** | `sweep/migration.stdout.log`, `.exit` |
| `schema` | 6 个坏档 + 1 个合法档，断言无部分替换 | 26 | **0** | `sweep/schema.stdout.log`, `.exit` |
| `persist_read` | **新 Godot 进程**，同槽读回 | 7 | **0** | `sweep/persist_read.stdout.log`, `.exit` |
| `shot` | 真实窗口 1280×720 截图 | 10 | **0** | `sweep/shot.stdout.log`, `.exit` |
| `regression` | 既有 15 套，命令参数不变 | 15/15 套 | **0** | `sweep/regression.log`, `sweep/regression/*.exit` |
| **总计** | | **124 新增断言 + 15 套回归** | **0** | `sweep.log` |

### 3.1 审查要求 → 断言对照

| 审查要求 | 断言 |
| --- | --- |
| 砍伐后原 tree_id 消失 | `chop_removes_tree_identity`、`felled_id_disappears`、`colonist_removed_tree`、`restart_keeps_cut_clear` |
| 推进任意模拟时间都不会使原树重新出现 | `no_time_refreshes_felled_tree`（t = 1 / 20 / 120 / 100000 s 后按 id 全表搜索）、`unload_reload_keeps_cut_clear`、`second_chop_refused` |
| 有有效种源时才允许产生新树 | `no_seed_source_no_tree`（无种源空地永不生树）、`seed_source_establishes_tree`、`establishment_slice_found` |
| 新树具有正确稳定身份 | `new_tree_has_stable_identity`、`new_tree_differs_from_old_identity` |
| 腐化地块永久不能恢复树木 | `corruption_clears_trees`、`corruption_permanently_blocks_trees`、`migration_corruption_stays_tree_free` |
| 迁移遵守存档 corruption | `migration_saved_corruption_intact`、`migration_no_residual_on_blocked_cells`、`migration_corruption_stays_tree_free` |
| 迁移遵守存档 terrain | `migration_saved_terrain_intact`、`migration_no_residual_on_blocked_cells` |
| 旧档其他状态不丢 | `migration_ground_items_preserved`、`migration_ore_preserved`、`migration_plant_preserved`、`migration_exploration_preserved`、`migration_world_time_preserved` |
| root/chunk 版本耦合与坏档拒绝 | `schema_reject_missing_trees / only_tree_version / only_trees / chunk_version_mismatch / legacy_root_with_trees / root_version_mismatch / tree_without_ecology_marker` |
| 坏档不部分替换世界状态 | 每个 `schema_no_partial_*`（7 条） |
| 新进程读回、卸载重载、负坐标 | `restart_*`、`unload_reload_*`、`negative_chunk_trees`、`negative_chunk_chop` |

关键结果行（`head=` 为代码测试 HEAD 前 8 位）：

```
[ISSUE34A_RESULT] mode=unit ok=true passed=36 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=integration ok=true passed=15 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=persist_write ok=true passed=5 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=migration ok=true passed=25 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=schema ok=true passed=26 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=persist_read ok=true passed=7 failed=0 exit=0 head=f062599f
[ISSUE34A_RESULT] mode=shot ok=true passed=10 failed=0 exit=0 head=f062599f
REGRESSION PASS: all 15 suites exited 0
SWEEP PASS: all 8 stages exited 0 with checks
```

## 4. 截图（真实窗口，1280×720）

| 文件 | 内容 |
| --- | --- |
| `sweep/shots/01_forest_generated.png` | 相机 4× 近景对准待砍伐的那棵树；`tree_overlay_rendered=true atlas=1` |
| `sweep/shots/02_tree_chopped.png` | 同一位置砍伐后；`shot_tree_overlay_erased=true rendered=-1`、`shot_wood_on_ground=true wood.log=4` |
| `sweep/shots/03_cross_chunk_tree.png` | 跨区块边界 `(32,5)` 的树 |
| `sweep/shots/pixel_diff.txt` | 01 与 02 的逐像素对比：`changed_pixels=2080`，包围盒 `614,330–665,385`（4× 缩放下即**恰好一格**），中心 `640,352` 正是视口中心 |

即：两张真实画面之间唯一变化的区域，就是被砍掉的那一格；树精灵消失与地面木材产出来自同一次提交。

## 5. 既有生态 / 物品 / 存档回归

干净基线 worktree `E:/UF-issue34A-base` 与功能分支使用同一 `run_regression.sh`、同一隔离 APPDATA 策略。

| 套件 | 基线 exit | 功能 exit | 基线断言 | 功能断言 |
| --- | ---: | ---: | ---: | ---: |
| eco_full | 0 | 0 | 116 | 116 |
| eco_legacy | 0 | 0 | 12 | 12 |
| eco_broken | 0 | 0 | 8 | 8 |
| eco_shot | 0 | 0 | 7 | 7 |
| sd01_full | 0 | 0 | 75 | 75 |
| sd01_verify | 0 | 0 | 5 | 5 |
| sd01_broken | 0 | 0 | 4 | 4 |
| sd01_dup | 0 | 0 | 2 | 2 |
| sd01_shot | 0 | 0 | 7 | 7 |
| mvp01_auto | 0 | 0 | 31 | 31 |
| clock_full | 0 | 0 | 27 | 27 |
| nav_full | 0 | 0 | 31 | 31 |
| mvp02a_persist | 0 | 0 | 178 | 178 |
| mvp02b_ore | 0 | 0 | 150 | 150 |
| mvp02c_a | 0 | 0 | 166 | 166 |

- 15/15 退出码全 0；按「断言名 + 结果」做集合比对：**基线 819 条、功能 819 条，差集为空、翻转 0 条**。
- 归一化 stderr 的 ERROR/SCRIPT ERROR/WARNING 集合：基线 28 行、功能 28 行，`diff` 为空——**新增 0 条**。
- 原始日志在 `sweep/regression/` 与 `baseline/`（`baseline/base_head.txt` = `1c77a111`）。

## 6. 用户数据与隔离

所有 Godot 进程（导入、各测试阶段、截图）统一导出隔离 `APPDATA`；真实玩家档案与 `saves/default` 未被写入。主工作区 `E:/Unbroken-Frontier` 未被修改。

## 7. 证据链接

- **PR #38**（原 PR，未新建、未合并）：https://github.com/Love-DC/Unbroken-Frontier/pull/38
- 代码提交：`f062599f13c7083a2f545d0db9d79ad11f67b9ed`（与 GitHub 远端 SHA 逐字节一致；分支后续提交只改 `docs/technical/evidence/issue-34a/`）
- 复现：`APPDATA=<tmp> PROJ=E:/UF-issue34A/godot OUT=<evidence>/sweep HEAD_VALUE=f062599f... bash docs/technical/evidence/issue-34a/run_issue34a.sh`

## 8. 已知环境事实（与本次改动无关）

- 其中一次 `mvp02a_persist` 在引擎启动后、执行首条断言前以 `exit=139`（SIGSEGV）退出，stderr 为空；同一命令紧接重跑 3 次均 `178/178`，最终 sweep 亦通过。判定为引擎级偶发崩溃，非代码回归。
- `godot/scripts/world/power_grid.gd` 在基线上就有 `BuildingTypes.is_power_conduit()/power_demand()/power_supply()` 未定义的解析错误（导入日志可见），本轮未触碰该模块。
