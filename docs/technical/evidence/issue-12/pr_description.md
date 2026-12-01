## SDD-09 最小导航基础（关联 Issue #12）

PR：https://github.com/Love-DC/Unbroken-Frontier/pull/15 （open，关联但不关闭 Issue #12）。
分支：`feat/issue-12-navigation`；基线 `origin/main` @ `a4cdb3a`（PR #14 已合并）。
实现 / 测试 Commit：`e750c8b300177d30b91e1e5c1d0bfbe55a40fb62`。
PR 保持 open；不关闭 Issue #12，不合并，不推 main。

### 实现内容

- 新增 `scripts/world/walkability.gd`：集中式 Walkability 查询。地形数据优先级为「活动区块 → 已修改运行时区块（含缓存/队列）→ 当前存档已暂存修改 → 确定性生成基础地形」，不为查询而加载视图；整合海洋、建筑占地和动态阻挡；建筑放置/拆除实时生效。
- 新增 `scripts/world/navigation_service.gd`：八方向有界 A*，水平/垂直 1、斜向 √2，octile 启发式，固定邻接顺序与 `(f,h,y,x,seq)` 决胜，禁止斜穿两个阻挡格角落。结果明确区分 `ok` / `target_blocked` / `invalid_start` / `no_path` / `budget_exhausted` / `data_unavailable`，并报告展开数、成本、耗时。
- `colony_exploration.gd` 创建唯一共享服务；玩家直接移动先求路径再交给殖民者逐格跟随，使用 SDD-00 的 `simulation_delta`。目标失效或下一格变为阻挡时重新规划；失败则明确停止，不穿墙、不瞬移、不无限重试。暂停冻结位置与路径索引。
- `colonist.gd` 新增 `command_path()`；保留 `command_move()` 低层接口。采矿 / 研究仍使用显式 approach cell，工作周期行为未变。
- 新增 `scenes/dev/navigation_test.tscn` + `scripts/dev/navigation_driver.gd`（headless 21 项 / graphical 22 项）。
- 更新 SDD 索引、实施差距矩阵及相关 SDD 状态说明；Issue #13 / PR #14 已完成。

### 测试命令与真实结果

Godot `4.7.2.stable.official.ed1daf0bf`，Windows 10；`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`。

```
"$G" --headless --path "$P" res://scenes/dev/navigation_test.tscn              # 21/21
"$G" --path "$P" res://scenes/dev/navigation_test.tscn -- \
  --uf-nav-shot-prefix=E:/Unbroken-Frontier/docs/technical/evidence/issue-12/shot_   # 22/22
"$G" --headless --path "$P" res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full   # 27/27
"$G" --path "$P" res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full              # 27/27
"$G" --headless --path "$P" res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=verify \
  --uf-autoload-save --uf-save-slot=clock_a                                      # 8/8
```

回归全部 green：MVP-01 31/31 headless + 31/31 graphical + default speed ok；MVP-02A 174/174；MVP-02B 148/148 ×2；MVP-02C-A 166/166 ×2 + prepare 9/9 → verify 19/19 + broken 20/20 ×9；tile budget 28、chunk core 12、save 19×2、ECS 17×2。无 `[FAIL]`。

关键证据：水域绕行 15 格且不进水；建筑绕行 `[(0,0),(1,-1),(2,-1),(3,-1),(4,0)]`；`no_diagonal_corner_cut cut=false`；不可达 `status=no_path`；预算耗尽 `expanded=5`；跨区块 `[(30,0),(31,0),(32,0),(33,0),(34,0)]`；负坐标 `[(-32,-32),...,(-28,-28)]`；重复寻路 `expanded=7/7, cost=7.6569/7.6569`；修改区块 `(119,100)` 在未激活时返回 `ocean`；暂停 20 帧 `pos=(28.4232,24.0)` 与 `index=1` 不变；建筑放入旧路径后 `replans=1 entered=false`。

反证（临时改坏、重跑、还原，见 `counterproof.md`）：允许斜穿 → 19/21；直接移动绕过导航 → 17/21（含 `entered=true` 穿墙）；忽略存档暂存修改 → 20/21。

### 规格冲突与最小处理

MVP-01 原测试目标 `(792,24)` 落在海洋格 `(49,1)`，`(-600,-400)` 落在海洋格 `(-38,-25)`。SDD-09 要求海洋不可通行且目标不可通行要明确失败，因此把两处目标改为相邻可通行格 `(32,0)` 与 `(-40,-25)` 的格心，保留跨区块 / 负坐标 / 卸载重载覆盖。证据见 `nav_full_headless.log` 与本 PR 的说明文档。

### 尚未覆盖

- 只把玩家直接移动接入导航；采矿 / 研究 approach cell、自动工作调度、施工、怪物移动尚未调用共享服务。
- 无动态单位占位/软锁、多代理总预算、跨帧分批或路径缓存。
- Seed 仍为 `ChunkCoords.SEED` 常量，未重构世界生成/存档 Seed 生命周期。
- 没有路径可视化；这是有意选择，避免泄露战争迷雾外信息。
