# Issue #34-A — 树木与木材资源循环：验证报告

## 1. 交付标识

| 项 | 值 |
| --- | --- |
| 基线 | `main @ 1c77a1115e6062ca56f06c98eaa0a5043d51b2da` |
| 隔离工作区 | `E:/UF-issue34A`（独立仓库，不修改 `E:/Unbroken-Frontier`） |
| 对比工作区 | `E:/UF-issue34A-base`（`git worktree --detach 1c77a111`） |
| 分支 | `feat/issue-34a-tree-wood` |
| **代码测试 HEAD** | **`7494fe09aada1b371167acf0e693d31489dd34f8`**（后续只追加证据提交，代码不再改动） |
| 分支最终 HEAD | 见 PR head（随证据提交推进） |
| 引擎 | Godot 4.7.2.stable.official.ed1daf0bf（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 总控退出码 | `SWEEP_EXIT=0`（`sweep.exit`，`sweep.log` 末行 `SWEEP PASS: all 6 stages exited 0 with checks`） |

代码提交已规范化提交消息末尾换行，使 GitHub API 重放后的远端 SHA 与本地一致。

## 2. 实现摘要（复用优先）

1. **树的表示**：`ChunkData` 增加 4 个并行通道 `tree_id / tree_growth / tree_roots / tree_updated`，每格一个条目。`tree_id=0` 表示无树；身份由 `(世界种子, 绝对世界格)` 的确定性哈希得到，不是 Node id、数组下标或加载计数。没有为树创建任何独立 Node；`TreeView` 是**一个** TileMapLayer，程序化生成 atlas。
2. **生成**：`ChunkGenerator.generate()` 在 `PlantEcology.fill_chunk()` 之后调用 `TreeEcology.fill_chunk()`。只在森林地形、未腐化地块生成；低频噪声决定斑块、整数哈希决定单格，与区块加载顺序、线程顺序、卸载和重启无关。`PlantEcology` 的植物通道与签名完全不变。
3. **生长与腐化**：`TreeEcology.catch_up()` 从树自身时间戳闭式恢复；砍伐后的树桩保留身份和 roots。`PlantEcology.apply_corruption()` 在标记腐化的**同一次调用**里清除树及 roots；`catch_up()` 修复被手工篡改的腐化格；生成器也不在腐化格生成树。
4. **物品**：新增独立类型 `ItemTypes.ID_WOOD_LOG = "wood.log"`，`plant.material` 未改作木材。`wood_output(growth)` 给出整数产量（成熟树 4–5 根）。
5. **原子砍伐**：`TreeEcology.prepare_chop()` 只做计划；`chop()` 先调用 `ChunkData.add_ground_items(..., wood.log, count)`，写入成功后再 `commit_chop()` 扣树资源。物品写入被拒时树、生长时钟和 roots 全部不变（单元用例 `atomic_reject_leaves_tree`）。
6. **殖民者工作**：新增 `WorkSettings.JOB_CHOPPING`、`Colonist.WORK_CHOP`；沿用 `_work_candidates → rank_candidates → 真实 A* 路径测量 → scheduler.claim("chop:x,y") → command_work_path → work_cycle_finished` 的完整既有链路。候选仅取可见成熟树，按到殖民者的距离排序后才受上限约束（避免按区块键排序时负坐标区块饿死正坐标区块）。
7. **持久化**：树写进既有 `ChunkData.serialize_ecology()` 的稀疏 `trees` 记录；木材写进既有 `item_stacks`；根存档新增 `tree_version=1`。无 tree marker 的旧档在加载时只重建树的确定性基线，地形/植物/矿石/探索/地面物品保持原样。严格解码拒绝「腐化格上有树」和「声明 tree_version 却没有 trees」的记录。
8. **未做**：Architect / 建筑蓝图、建材搬运存储施工、动物生态、植物生态重构、PR #37 的等待或 cherry-pick。

## 3. 单项测试报告与完整退出码

全部由 `docs/technical/evidence/issue-34a/run_issue34a.sh` 以**子进程退出码**为唯一判定；日志中的 marker 只作为证据上下文。每个阶段的 stdout/stderr/`.exit` 保存在 `sweep/`。

| 阶段 | 命令要点 | 断言数 | 退出码 | 证据 |
| --- | --- | ---: | ---: | --- |
| `unit` | headless，纯规则 + 内存存档往返 | 24 | **0** | `sweep/unit.stdout.log`, `.exit` |
| `integration` | headless，真实调度/导航/预留/工作周期 | 15 | **0** | `sweep/integration.stdout.log`, `.exit` |
| `persist_write` | headless，真实场景砍伐并写槽 | 5 | **0** | `sweep/persist_write.stdout.log`, `.exit` |
| `persist_read` | **新 Godot 进程**，同槽读回 | 7 | **0** | `sweep/persist_read.stdout.log`, `.exit` |
| `shot` | 真实窗口 1280×720 截图 | 8 | **0** | `sweep/shot.stdout.log`, `.exit` |
| `regression` | 既有 15 套，命令参数不变 | 15/15 套 | **0** | `sweep/regression.log`, `sweep/regression/*.exit` |
| **总计** | | **59 新增断言 + 15 套回归** | **0** | `sweep.log` |

关键结果行：

```
[ISSUE34A_RESULT] mode=unit ok=true passed=24 failed=0 exit=0 head=7494fe09...
[ISSUE34A_RESULT] mode=integration ok=true passed=15 failed=0 exit=0 head=7494fe09...
[ISSUE34A_RESULT] mode=persist_write ok=true passed=5 failed=0 exit=0 head=7494fe09...
[ISSUE34A_RESULT] mode=persist_read ok=true passed=7 failed=0 exit=0 head=7494fe09...
[ISSUE34A_RESULT] mode=shot ok=true passed=8 failed=0 exit=0 head=7494fe09...
REGRESSION PASS: all 15 suites exited 0
SWEEP PASS: all 6 stages exited 0 with checks
```

覆盖点：生成确定性（正/倒序生成 5 个区块签名一致）、仅森林且非腐化、稳定身份与 `tree:wx,wy` 键、负坐标区块生成与砍伐、跨区块所有权与木材落在正确区块、砍伐产量与资源守恒、重复砍伐拒绝、写入失败注入下树完全不变、腐化清除与禁止恢复、树桩恢复、卸载重载不复活不丢木材、真实存档重启后身份/生长/木材/stack ID 一致、根 `tree_version`。

## 4. 截图（真实窗口）

| 文件 | 内容 |
| --- | --- |
| `sweep/shots/01_forest_generated.png` | 森林生成的真实画面；断言 `tree_overlay_rendered=true atlas=1` 证明可见格上确实绘制了树，而不只是数据存在 |
| `sweep/shots/02_tree_chopped.png` | 同一位置砍伐后的真实画面 |
| `sweep/shots/03_cross_chunk_tree.png` | 跨区块边界 `(32,5)` 的树与已生成木材 |

## 5. 既有生态 / 物品 / 存档回归

在**干净基线 worktree** `E:/UF-issue34A-base` 与功能分支上跑同一 `run_regression.sh`（隔离 APPDATA）。

| 套件 | 基线 exit | 功能 exit | 基线断言 | 功能断言 |
| --- | ---: | ---: | ---: | ---: |
| eco_full | 0 | 0 | 116 | 116 |
| eco_legacy | 0 | 0 | — | — |
| eco_broken | 0 | 0 | — | — |
| eco_shot | 0 | 0 | — | — |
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

- 15/15 套件退出码全 0，12 个带 marker 的套件断言数逐套相同（合计 792；`eco_legacy/eco_broken/eco_shot` 不输出该 marker，两边一致）。
- 归一化 stderr 的 ERROR/SCRIPT ERROR/WARNING 集合：基线 28 行、功能 28 行，`diff` 为空——**新增 0 条**。
- 原始日志在 `sweep/regression/` 与 `baseline/`。
- 已知遗留问题：既有 `run_regression.sh` 允许「零断言 + exit 0」蒙混；本 sweep 额外用 marker 的断言数做守卫，因此不会出现该假阳性。

## 6. 用户数据与隔离

所有 Godot 进程（包括导入、各测试阶段、截图）都在脚本开头统一导出隔离的 `APPDATA`；真实玩家档案与 `saves/default` 未被测试写入。截图与存档证据均位于隔离目录内。

## 7. 证据链接

- **PR #38**：https://github.com/Love-DC/Unbroken-Frontier/pull/38 （open / 非 Draft / mergeable clean / merged=false；base `1c77a111`；head 以 PR 页面为准，证据提交会推进该指针）
- GitHub 代码提交 `7494fe09aada1b371167acf0e693d31489dd34f8` 与本地 SHA 完全一致；后续证据提交同样逐 SHA 推送。
- 本地代码 HEAD：`7494fe09aada1b371167acf0e693d31489dd34f8`。
- 复现命令：`APPDATA=<tmp> PROJ=E:/UF-issue34A/godot OUT=<evidence>/issue-34a/sweep HEAD_VALUE=7494fe09... bash docs/technical/evidence/issue-34a/run_issue34a.sh`。
