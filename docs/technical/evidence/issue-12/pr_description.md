## SDD-09 最小导航基础 + PR #15 复审修复（关联 Issue #12）

PR：https://github.com/Love-DC/Unbroken-Frontier/pull/15 （open，关联但不关闭 Issue #12）。
分支：`feat/issue-12-navigation`；基线 `origin/main` @ `a4cdb3a`（PR #14 已合并）。
实现 / 测试 Commit：`fa6c7011f34e241c9eba72664c99e500eecdf15f`
PR 保持 open；不关闭 Issue #12，不合并，不推 main。

### 本轮复审修复（3 个 Medium）

| 审查意见 | 修复 | 回归断言 | 反证结果 |
| --- | --- | --- | --- |
| 动态阻挡写入键与读取键不一致 | `set_dynamic_blocked()` 的写/读/删统一走 `_dynamic_key()`，非法坐标直接拒绝，不新增存储 | `dynamic_block_round_trip`（设置→`walkable=false`/`reason=dynamic`，重复设置仍阻挡，解除恢复）、`dynamic_block_clear_all` | 恢复旧键 → 27/31，`blocked=true/walkable` |
| `start == goal` 未结束 Walkability query | 搜索主体拆到 `_search_path()`，`find_path()` 只保留一对 `begin_query()`/`end_query()`，覆盖所有提前返回 | `start_equals_goal_returns_start_only`、`start_equals_goal_closes_query`、`start_equals_goal_no_stale_staged_terrain` | 跳过 `end_query()` → 29/31，`query_open=true`、`modified: 1`、读到旧 `walkable` |
| 对角边执行期未复验两侧格 | `Colonist._step_is_traversable()` 对斜向边额外检查两个正交侧格，任一阻挡/不可用即经共享服务重规划，失败安全停止；正交边仍两次查询 | `diag_side_block_replans`、`_no_corner_cut`、`_reaches_goal`、`_fails_closed`、`_restored` | 移除侧格复验 → 28/31，`cut=true` 走旧对角边 |

附带：`Walkability.query_is_open()` / `query_stats()` 只读观测接口；`colony_exploration.debug_step_colonists(delta)` 测试钩子（暂停后单步推进真实 `_advance_path`）。缓存策略、A* 状态与接口均未改变。

### 原始实现内容

- 新增 `scripts/world/walkability.gd`：集中式 Walkability 查询。地形优先级「活动区块 → 已修改运行时区块（含缓存/队列）→ 当前存档已暂存修改 → 确定性生成基础地形」，不为查询加载视图；整合海洋、建筑占地与动态阻挡；建筑放置/拆除实时生效。
- 新增 `scripts/world/navigation_service.gd`：八方向有界 A*，1 / √2 成本，octile 启发式，固定邻接顺序与 `(f,h,y,x,seq)` 决胜，禁止斜穿阻挡角。结果区分 `ok` / `target_blocked` / `invalid_start` / `no_path` / `budget_exhausted` / `data_unavailable`。
- `colony_exploration.gd` 创建唯一共享服务；玩家直接移动先求路径再逐格跟随，使用 `simulation_delta`；目标失效或下一格变阻挡时重规划，失败明确停止；暂停冻结位置与路径索引。
- `colonist.gd` 新增 `command_path()`，保留 `command_move()`；采矿 / 研究仍用显式 approach cell。
- 测试场景 `scenes/dev/navigation_test.tscn` + 驱动 `scripts/dev/navigation_driver.gd`（headless 31 项 / graphical 32 项）。
- 更新 SDD 索引、差距矩阵与 SDD 状态说明。

### 测试命令与真实结果

Godot `4.7.2.stable.official.ed1daf0bf`，Windows 10；`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`。

```
"$G" --headless --path "$P" res://scenes/dev/navigation_test.tscn                 # 31/31
"$G" --path "$P" res://scenes/dev/navigation_test.tscn -- \
  --uf-nav-shot-prefix=E:/Unbroken-Frontier/docs/technical/evidence/issue-12/shot_ # 32/32
"$G" --headless --path "$P" res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full
"$G" --headless --path "$P" res://scenes/dev/simulation_clock_test.tscn -- \
  --uf-clock-mode=verify --uf-autoload-save --uf-save-slot=clock_a                 # 8/8
```

| 套件 | 结果 |
| --- | --- |
| 导航 headless / graphical | 31/31、32/32 |
| 时钟 full headless / graphical / verify | 27/27、27/27、8/8 |
| MVP-01 auto / graphical / default speed | 31/31、31/31、ok=true（均值 93.36） |
| MVP-02A / 02B | 174/174；148/148 ×2 |
| MVP-02C-A | 166/166 ×2；prepare 9/9 → verify 19/19；broken 20/20 ×9 |
| tile budget / chunk core / save ×2 / ECS ×2 | 28 / 12 / 19×2 / 17×2 |

无 `[FAIL]`；每份日志末尾带 `exit=<code> cmd=<args>` 溯源行。

关键证据（headless）：水域绕行 15 格；建筑绕行 `[(0,0),(1,-1),(2,-1),(3,-1),(4,0)]`；`no_diagonal_corner_cut cut=false`；不可达 `no_path`；预算 `expanded=5`；跨区块 `[(30,0)…(34,0)]`；负坐标 `[(-32,-32)…(-28,-28)]`；确定性 `cost=7.6569/7.6569`；已暂存修改 `(119,100) reason=ocean active=false`；暂停 20 帧位置与 `path_index` 不变；建筑放入旧路径 `replans=1 entered=false`。
本轮新增：`dynamic_block_round_trip`；`start_equals_goal` 后 `query_open=false` 且替换暂存区块读到 `ocean`；对角侧格阻挡后 `replans=1`、`cut=false`、`visited=[(11,2),(11,3),(12,4),(13,4)]`、目标不可达时 `failure=target_blocked: dynamic moved=0.0000`。

### 规格冲突与最小处理

MVP-01 原测试目标 `(792,24)` 落在海洋格 `(49,1)`，`(-600,-400)` 落在海洋格 `(-38,-25)`。SDD-09 要求海洋不可通行且目标不可通行要明确失败，因此改为相邻可通行格 `(32,0)`、`(-40,-25)` 的格心，保留跨区块 / 负坐标 / 卸载重载覆盖。

### 尚未覆盖

- 只把玩家直接移动接入导航；采矿 / 研究 approach cell、自动工作调度、施工、怪物移动尚未调用共享服务。
- 无动态单位占位/软锁、多代理总预算、跨帧分批或路径缓存。
- Seed 仍为 `ChunkCoords.SEED` 常量，未重构世界生成/存档 Seed 生命周期。
- 没有路径可视化；有意选择，避免泄露战争迷雾外信息。
- 本轮未做：多殖民者并发寻路压力测试、真机长时间运行、跨平台（Linux/macOS）运行。

### 证据位置

`docs/technical/evidence/issue-12/`：`regression_summary.txt`、逐套件 `*.log`、`navigation_report_headless.json` / `navigation_report_graphical.json`、`shot_01_navigation.png`、`RUN_HEAD.md`、`review/counterproof.md` 与三份反证日志；实现说明 `docs/technical/issue-12-navigation.md`。
