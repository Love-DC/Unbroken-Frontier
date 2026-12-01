# Issue #12 / SDD-09：最小共享导航与路径跟随

基线：`origin/main` @ `a4cdb3a9746bd7954e6825207f08e80508bede93`（已含 PR #14 的统一模拟时钟）。
分支：`feat/issue-12-navigation`。[PR #15](https://github.com/Love-DC/Unbroken-Frontier/pull/15) 关联 Issue #12，但不关闭它；不推 main、不合并。
范围：共享 Walkability、有界 A*、玩家直接移动路径跟随；不做工作调度、施工、物流、怪物 AI 或通用导航框架。

## 1. 新增能力与实现

### 1.1 `scripts/world/walkability.gd`

集中式可通行查询，唯一阻挡判定来源。地形数据优先级：

1. `ChunkStreamer` 活动区块（最新未保存修改）；
2. streamer 收集的已修改运行时区块（活动 / 缓存 / 队列）；
3. 当前 `WorldSave` session 中已暂存、尚未加载进视图的修改区块；
4. 由 Seed + 绝对世界坐标确定性生成的基础地形（按区块生成并缓存，仅本次查询内有效）。

这些查询都不会要求 streamer 把区块加载进 TileMap。阻挡类型：

- 海洋：不可通行；
- 建筑占地：通过 `ColonyState.building_at_tile()` 实时查询，放置/拆除立即生效；
- 动态阻挡：`set_dynamic_blocked()` / `clear_dynamic_blocks()`，写入、读取、删除共用 `_dynamic_key()`；供未来单位软占用等使用。PR #15 复审修复了写入键与读取键不一致的问题（见第 5 节）。
- 数据不可用：返回 `available=false`，A* 会给出独立失败状态，绝不当成可通行。

本次其他地形统一按成本 1 处理，不自行发明复杂地形成本。Seed 仍使用当前存档实际采用的 `ChunkCoords.SEED` 常量，见“未解决问题”。

### 1.2 `scripts/world/navigation_service.gd`

八方向网格 A*：

- 绝对世界格坐标；水平/垂直成本 1，斜向 √2；octile 启发式；
- 固定邻接顺序（先正交后对角），二叉堆按 `(f, h, y, x, seq)` 决胜，不依赖 Dictionary 遍历；
- 斜向移动要求两侧正交格都可通行，禁止 corner cutting；
- 每次搜索有节点展开预算与路径长度上限；默认 4096 / 8192，测试可覆盖；
- 结果明确区分 `ok`、`target_blocked`、`invalid_start`、`no_path`、`budget_exhausted`、`data_unavailable`、`invalid_request`，并附带 `expanded`、`cost`、`elapsed_ms`、`reason`；
- 每次 `find_path()` 只有一对 `begin_query()` / `end_query()`：内部搜索拆到 `_search_path()`，由入口统一开闭，因此 `start == goal` 的快速成功与所有失败分支都不会漏掉结束（见第 5 节）；
- 不读雾状态、不写 TileMap、不暴露资源或地形明细，因此不会通过路径查询泄露战争迷雾外的信息。

### 1.3 殖民者路径跟随

- `Colonist.command_path(tiles, final_pos, goal_tile, budget)` 接收服务返回的世界格路径；保留 `command_move()` 作为低层直接命令。
- `simulate(delta)` 仍只消费 SDD-00 的 `simulation_delta`；暂停帧沿用 PR #14 的 `delta <= 0` 早退，位置、路径索引、移动目标、工作目标与进度全部不变。
- 每帧检查当前格与下一格是否仍可通行；若下一步是斜向，还要求该对角边两侧的正交格都可通行（与 A* 的 no-corner-cut 规则一致），否则调用控制器 `find_path()` 重新规划。重规划失败会停止本次移动并写入可读 `path_failure`，不会穿墙、瞬移或无限重试。正交移动不额外增加查询。
- `tile_walkability()` 的 `available` 与 `walkable` 分开判断：动态数据不可用时不视为可通行。
- 到达最后格后落到玩家点击的精确像素位置，保持 MVP-01 对终点位置的断言语义。
- 采矿 / 研究命令仍使用显式 approach cell，本次未改工作周期行为。

### 1.4 控制器接线

`colony_exploration.gd` 创建并每帧绑定唯一 `walkability` / `navigation` 服务；`command_selected_move()` 先求路径，再交给选中的殖民者；对外暴露 `find_path()`、`is_tile_walkable()`、`tile_walkability()`、`colonist_navigation_state()`、`last_navigation()` 与测试用的 `debug_stage_terrain()`、`debug_step_colonists()`（暂停后按显式 delta 单步推进，用于“路径执行期间世界变化”的可复现测试）。

### 1.5 与既有测试的规格冲突（已按最小方案解决）

MVP-01 原测试把移动目标设在 `(792,24)`，即海洋格 `(49,1)`；负坐标目标 `(-600,-400)` 落在海洋格 `(-38,-25)`。SDD-09 明确要求海洋不可通行、目标不可通行时明确失败，因此本轮将这两个测试目标改为相邻可通行格 `(32,0)` 的格心与 `(-40,-25)` 的格心，保留跨区块 / 负坐标 / 卸载重载覆盖。原坐标与地形值可在本目录的测试日志和 `ChunkGenerator.tile_id_at_world()` 复核。

## 2. 测试

新增 `scenes/dev/navigation_test.tscn` + `scripts/dev/navigation_driver.gd`，headless 31 项、graphical 32 项（含截图）：

1. 开阔网格直达、水平成本为 1；
2. 水域墙绕行且不进入水格；
3. 建筑占地绕行；
4. 相邻阻挡格之间不斜穿；
5. 完全不可达返回 `no_path`；
6. 小预算返回 `budget_exhausted`，不伪装成无路；
7. 跨越 32×32 区块边界；
8. 负世界坐标寻路；
9. 相同地图重复寻路的路径、成本、展开数一致；
10. 唯一通道数据不可用时返回 `data_unavailable`；
11. 存档已暂存修改优先于重新生成（区块未激活）；
12. 查询不揭示未探索格，结果不含地形/资源字段；
13. 玩家直接移动沿路径、暂停冻结位置与路径索引、恢复后到达；
14. 建筑放到旧路径上会触发重规划且不进入建筑格；拆除后恢复可通行；
15. 海洋目标被拒绝且不瞬移；
16. 动态阻挡往返：设置后 `walkable=false` / `reason=dynamic`，重复设置仍阻挡，解除后恢复；`clear_dynamic_blocks()` 确实清空（PR #15 复审）；
17. `find_path(tile, tile)` 只返回起点，且查询已关闭（`query_is_open()==false`）；随后替换未激活区块的暂存地形，独立查询读到新值而不是旧缓存（PR #15 复审）；
18. 对角边执行期复验：暂停后发令，把该对角边的一个侧格设为动态阻挡，单步推进后必须重规划，且首次移动目标不再是原对角格（PR #15 复审）；
19. 沿重规划路径抵达终点，全程未出现 `origin → mid` 的旧对角跳转；恢复阻挡后该格重新可通行（PR #15 复审）；
20. 侧格被阻挡且目标同时不可达时安全停止：位置不动、`path_failure` 以 `target_blocked` 开头（PR #15 复审）。

反证三组见 `evidence/issue-12/counterproof.md`：允许斜穿 → 19/21；直接移动绕过导航 → 17/21；忽略已暂存修改 → 20/21。PR #15 复审修复的三组反证见 `evidence/issue-12/review/counterproof.md`：恢复错误动态键 → 27/31；遗漏 `end_query()` → 29/31；移除侧格复验 → 28/31。均在还原后重跑正式套件。

## 3. 实测结果

环境：Godot Engine v4.7.2 stable（`ed1daf0bf`），Windows 10；二进制 `D:/工具/Godot_v4.7.2-stable_win64_console.exe`；工作目录 `E:/Unbroken-Frontier/maaack's-game-template`。最终运行提交见 `evidence/issue-12/RUN_HEAD.md`。

| 测试 | 结果 |
| --- | --- |
| 导航 full headless / graphical | 31/31、32/32 |
| 时钟 full headless / graphical | 27/27、27/27 |
| 时钟冷启动独立进程 | 8/8 |
| MVP-01 auto / graphical / default speed | 31/31、31/31、ok=true（均值约 93.4） |
| MVP-02A / 02B | 174/174；148/148 ×2 |
| MVP-02C-A | 166/166 ×2；prepare 9/9 → verify 19/19；broken 20/20 ×9 |
| tile budget / chunk core / save ×2 / ECS ×2 | 28 / 12 / 19×2 / 17×2 |

全部 `ok=true`，无 `[FAIL]`。原始 stdout/stderr、JSON 报告、截图与摘要在 `docs/technical/evidence/issue-12/`。

关键路径证据（headless）：

```text
ocean_detour                 len=15，路径不含 ocean
building_detour              [(0,0),(1,-1),(2,-1),(3,-1),(4,0)]
no_diagonal_corner_cut       cut=false
unreachable                  status=no_path
budget                       status=budget_exhausted expanded=5
cross-chunk                  [(30,0),(31,0),(32,0),(33,0),(34,0)]
negative                     [(-32,-32),...,(-28,-28)]
determinism                  expanded=7/7 cost=7.6569/7.6569
modified chunk               tile=(119,100) reason=ocean active=false
direct move                  path_active=true path_length=9
pause                        pos=(28.4232,24.0) 20 帧不变，index=1→1
building revalidation        replans=1 entered=false
```

## 4. PR #15 复审修复

复审提出三个 Medium 问题，均已在本分支修复，并各配一条能抓住错误行为的回归。

### 4.1 动态阻挡键不一致（`walkability.gd`）

- 现象：`set_dynamic_blocked()` 用 `chunk_key(tile) + ":" + x + ":" + y` 写入，`check()` 用 `"%d,%d"` 读取，设置后查询仍可通行，`false` 也删不掉。
- 修复：写入、读取、删除统一走 `_dynamic_key(tile)`；非法坐标直接拒绝并写 `last_error`；不新增第二套存储。
- 回归：`dynamic_block_round_trip`（设置 → `walkable=false` / `reason=dynamic`；重复设置仍阻挡；解除后恢复 `walkable`）、`dynamic_block_clear_all`（两块 → `clear_dynamic_blocks()` → 计数 0 且都恢复）。
- 反证：恢复旧键格式 → `dynamic_block_round_trip` 失败（`blocked=true/walkable`），27/31。

### 4.2 `start == goal` 泄漏查询生命周期（`navigation_service.gd`）

- 现象：`find_path()` 已 `begin_query()`，`start == goal` 直接返回，`_query_open` 永久为真；后续独立 `check()` 不再走 standalone 开闭，`_modified_cache` / `_base_cache` 跨调用保留旧快照。
- 修复：把搜索主体拆到 `_search_path()`，只由 `find_path()` 成对调用 `begin_query()` / `end_query()`；所有提前返回（目标阻挡、起点非法、`start == goal`、预算耗尽、无路、数据不可用、成功）都共用这一对括号，不再分散调用。
- 回归：`start_equals_goal_returns_start_only`、`start_equals_goal_closes_query`、`start_equals_goal_no_stale_staged_terrain`（替换未激活区块的暂存对象为 ocean，独立查询必须读到 `ocean`，且 `query_stats()` 的 `modified`/`base` 归零）。
- 反证：只对 `start == goal` 跳过 `end_query()` → 两条生命周期断言失败（`query_open=true`、`modified: 1`、读到 `walkable`），29/31。
- 附带增加两个只读观测接口 `query_is_open()` / `query_stats()`，不改变缓存策略。

### 4.3 对角边执行期未复验侧格（`colonist.gd`）

- 现象：`_advance_path()` 只查 `here` 与 `waypoint`；A* 规划时合法的对角边，如果在执行期间侧格被建筑或动态阻挡占住，殖民者仍会沿旧对角边穿过。
- 修复：新增 `_step_is_traversable()`。斜向边额外检查 `(waypoint.x, here.y)` 与 `(here.x, waypoint.y)`，任一不可通行或数据不可用即调用共享服务的 `_replan_path()`；重规划失败则停止并保留可读 `path_failure`。正交边仍是原来两次查询，不增加开销。暂停语义未变（`delta <= 0` 早退）。
- 回归：`diag_side_block_replans`（重规划后首个移动目标不再是原对角格）、`diag_side_block_no_corner_cut`（全程无 `origin → mid` 跳转）、`diag_side_block_reaches_goal`、`diag_side_block_restored`、`diag_side_block_fails_closed`（目标同时不可达时位置不动、`path_failure` 以 `target_blocked` 开头）。
- 测试手段：暂停世界后用 `debug_step_colonists(delta)` 单步推进真实的 `_advance_path`，避免依赖真实帧时序。
- 反证：移除侧格复验 → 前三条失败（`cut=true`，`visited=["(11,2)","(12,3)","(13,4)"]`），28/31。

### 4.4 本轮实测

| 套件 | 结果 |
| --- | --- |
| 导航 headless / graphical | 31/31、32/32 |
| 三组反证 | 27/31、29/31、28/31（均失败于目标断言，已还原） |

新增断言明细（headless）：

```text
dynamic_block_round_trip        before=true/walkable blocked=false/dynamic repeat=false cleared=true/walkable
dynamic_block_clear_all         count=2->0
start_equals_goal               status=ok path=[(192,192)]
start_equals_goal_closes_query  query_open=false
stale staged chunk              reason=ocean (modified/base=0)
diag_side_block_replans         planned_len=3 replans=1 side=false/dynamic
diag_side_block_no_corner_cut   cut=false visited=["(11,2)","(11,3)","(12,4)","(13,4)"]
diag_side_block_fails_closed    failure=target_blocked: dynamic moved=0.0000
```

## 5. 未解决问题

- 只把玩家直接移动接入导航；采矿 / 研究 approach cell、工作调度、施工、怪物移动尚未调用共享服务。
- 没有动态单位格占用/软锁、多殖民者总预算、跨帧分批、路径缓存；N 个殖民者同时寻路仍是 N 次独立 A*。
- 世界 Seed 仍是 `ChunkCoords.SEED` 代码常量，历史存档没有独立 Seed 选择/校验；本任务未重构世界生成系统。
- 动态阻挡采用“下次到格/每帧检查下一格”模型；建筑在路径后方变化不会回溯已走过的格，但不会让殖民者走进已阻挡的下一格。
- 没有寻路可视化；这是有意选择，避免把未探索地形画成路径提示。
