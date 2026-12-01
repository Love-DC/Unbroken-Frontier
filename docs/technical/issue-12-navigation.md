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
- 动态阻挡：提供 `set_dynamic_blocked()`，供未来单位软占用等使用；
- 数据不可用：返回 `available=false`，A* 会给出独立失败状态，绝不当成可通行。

本次其他地形统一按成本 1 处理，不自行发明复杂地形成本。Seed 仍使用当前存档实际采用的 `ChunkCoords.SEED` 常量，见“未解决问题”。

### 1.2 `scripts/world/navigation_service.gd`

八方向网格 A*：

- 绝对世界格坐标；水平/垂直成本 1，斜向 √2；octile 启发式；
- 固定邻接顺序（先正交后对角），二叉堆按 `(f, h, y, x, seq)` 决胜，不依赖 Dictionary 遍历；
- 斜向移动要求两侧正交格都可通行，禁止 corner cutting；
- 每次搜索有节点展开预算与路径长度上限；默认 4096 / 8192，测试可覆盖；
- 结果明确区分 `ok`、`target_blocked`、`invalid_start`、`no_path`、`budget_exhausted`、`data_unavailable`、`invalid_request`，并附带 `expanded`、`cost`、`elapsed_ms`、`reason`；
- 不读雾状态、不写 TileMap、不暴露资源或地形明细，因此不会通过路径查询泄露战争迷雾外的信息。

### 1.3 殖民者路径跟随

- `Colonist.command_path(tiles, final_pos, goal_tile, budget)` 接收服务返回的世界格路径；保留 `command_move()` 作为低层直接命令。
- `simulate(delta)` 仍只消费 SDD-00 的 `simulation_delta`；暂停帧沿用 PR #14 的 `delta <= 0` 早退，位置、路径索引、移动目标、工作目标与进度全部不变。
- 每帧检查当前格与下一格是否仍可通行；变化后调用控制器 `find_path()` 重新规划。重规划失败会停止本次移动并写入可读 `path_failure`，不会穿墙、瞬移或无限重试。
- 到达最后格后落到玩家点击的精确像素位置，保持 MVP-01 对终点位置的断言语义。
- 采矿 / 研究命令仍使用显式 approach cell，本次未改工作周期行为。

### 1.4 控制器接线

`colony_exploration.gd` 创建并每帧绑定唯一 `walkability` / `navigation` 服务；`command_selected_move()` 先求路径，再交给选中的殖民者；对外暴露 `find_path()`、`is_tile_walkable()`、`tile_walkability()`、`colonist_navigation_state()`、`last_navigation()` 与测试用的 `debug_stage_terrain()`。

### 1.5 与既有测试的规格冲突（已按最小方案解决）

MVP-01 原测试把移动目标设在 `(792,24)`，即海洋格 `(49,1)`；负坐标目标 `(-600,-400)` 落在海洋格 `(-38,-25)`。SDD-09 明确要求海洋不可通行、目标不可通行时明确失败，因此本轮将这两个测试目标改为相邻可通行格 `(32,0)` 的格心与 `(-40,-25)` 的格心，保留跨区块 / 负坐标 / 卸载重载覆盖。原坐标与地形值可在本目录的测试日志和 `ChunkGenerator.tile_id_at_world()` 复核。

## 2. 测试

新增 `scenes/dev/navigation_test.tscn` + `scripts/dev/navigation_driver.gd`，headless 21 项、graphical 22 项（含截图）：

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
15. 海洋目标被拒绝且不瞬移。

反证三组见 `evidence/issue-12/counterproof.md`：允许斜穿 → 19/21；直接移动绕过导航 → 17/21；忽略已暂存修改 → 20/21。均还原后重跑正式套件。

## 3. 实测结果

环境：Godot Engine v4.7.2 stable（`ed1daf0bf`），Windows 10；二进制 `D:/工具/Godot_v4.7.2-stable_win64_console.exe`；工作目录 `E:/Unbroken-Frontier/maaack's-game-template`。最终运行提交见 `evidence/issue-12/RUN_HEAD.md`。

| 测试 | 结果 |
| --- | --- |
| 导航 full headless / graphical | 21/21、22/22 |
| 时钟 full headless / graphical | 27/27、27/27 |
| 时钟冷启动独立进程 | 8/8 |
| MVP-01 auto / graphical / default speed | 31/31、31/31、ok=true（均值约 93.3） |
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

## 4. 未解决问题

- 只把玩家直接移动接入导航；采矿 / 研究 approach cell、工作调度、施工、怪物移动尚未调用共享服务。
- 没有动态单位格占用/软锁、多殖民者总预算、跨帧分批、路径缓存；N 个殖民者同时寻路仍是 N 次独立 A*。
- 世界 Seed 仍是 `ChunkCoords.SEED` 代码常量，历史存档没有独立 Seed 选择/校验；本任务未重构世界生成系统。
- 动态阻挡采用“下次到格/每帧检查下一格”模型；建筑在路径后方变化不会回溯已走过的格，但不会让殖民者走进已阻挡的下一格。
- 没有寻路可视化；这是有意选择，避免把未探索地形画成路径提示。
