# SDD-09 导航：反证记录

以下三次均为**临时改坏代码 → 重跑 `--uf-clock-mode` 等价的导航 headless 套件 → 立即还原**。正式日志与 JSON 只来自还原后的最终代码。

## 1. 去掉斜穿角落检查

临时把 A* 中 `delta.x != 0 and delta.y != 0` 的双正交格检查改成 `pass`，允许从 `(0,0)` 直接斜穿到 `(1,1)`，即使 `(1,0)` 与 `(0,1)` 都是阻挡。

结果（`counterproof_corner_cut.log`）：

```text
[FAIL] no_diagonal_corner_cut status=ok cut=true path=[(0, 0), (1, 1), (2, 2), (3, 3)]
[FAIL] unreachable_returns_no_path status=ok reason=path found
[NAV_RESULT] ok=false passed=19/21
```

结论：`no_diagonal_corner_cut` 确实覆盖 no-corner-cutting 规则；已还原。

## 2. 玩家直接移动退回直线命令

临时把 `command_selected_move()` 改回直接调用 `colonist.command_move(world_pos)`，绕过共享导航。

结果（`counterproof_direct_move.log`）：

```text
[FAIL] blocked_goal_refused_without_teleport accepted=true status= pos=(24.0, 24.0)
[FAIL] direct_move_uses_navigation_path accepted=true ... path_active=false ...
[FAIL] pause_freezes_path_and_position pos=(152.0, 24.0)->(152.0, 24.0) index=0->0
[FAIL] building_change_revalidates_old_path replans=0 failure= entered=true ...
[NAV_RESULT] ok=false passed=17/21
```

结论：测试能抓到“绕过导航”“无路径状态缺失”“路径不重新验证”和“穿墙进入建筑格”；已还原。

## 3. 忽略存档已暂存的修改区块

临时删掉 Walkability 中“当前存档 session 的 modified chunk”优先级分支，让未加载区块只回到确定性生成地形。

结果（`counterproof_modified_priority.log`）：

```text
[FAIL] modified_chunk_overrides_generated_terrain tile=(119, 100) reason=walkable active=false
[NAV_RESULT] ok=false passed=20/21
```

结论：`modified_chunk_overrides_generated_terrain` 证明已修改世界数据优先于重新生成；已还原。
