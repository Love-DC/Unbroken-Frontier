## MVP-03：殖民者自主地表采矿工作循环

基线：`main` @ `2e6a712`。分支：`feat/mvp-03-autonomous-mining`。不合并，待审查。

### 实现内容

- 殖民者可开启/关闭自主采矿；`M` 热键作用于当前选中殖民者，HUD 逐人显示 `AUTO-MINE / SEEKING / OFF` 及操作提示。
- 自主循环只从**已探索的记忆矿**中选目标，不读取实时区块做发现；未探索格与「记忆为空但实时有矿」的格都不会被选中。
- 复用既有 `command_mine()` 的移动、到达判定、工作周期和 `work_cycle_finished` 处理，没有第二套采矿逻辑。
- 一格只由一名殖民者认领（手动采矿也计入占用）；采空、失败、玩家改命令、关开关、换槽/读档都会释放认领。失败目标有 5 秒冷却；没有候选时原地空闲，不游走。
- 存档新增可选 `work_settings` 字段，**版本保持 3**：旧 v1/v2/v3 档无需迁移、读入后开关默认关闭；字段存在时严格校验，坏档整档拒绝并写明原因。
- 手动移动/手动采矿/研究命令保持原优先级与行为。

### 修改文件

代码：
- `scripts/world/work_settings.gd`（新增）
- `scripts/world/world_save.gd`（可选字段、写后回读校验、严格加载校验）
- `scripts/dev/colonist.gd`（auto 来源标记与 `command_auto_mine()`）
- `scripts/dev/colony_exploration.gd`（开关 API、认领、自主循环、M 热键、存档/换槽接线、test-only 钩子）
- `scripts/dev/exploration_hud.gd`（状态与操作提示）
- `scenes/dev/auto_mining_test.tscn`、`scripts/dev/auto_mining_driver.gd`（新增测试）

文档与证据：
- `docs/technical/mvp03-autonomous-mining.md`
- `docs/technical/evidence/mvp03/`（41 份报告/截图、日志分析、本文件）

### 测试命令与真实结果

引擎：Godot 4.7.2 stable（Windows 10）。`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`，`S=res://scenes/dev/auto_mining_test.tscn`。

```
"$G" --headless --path "$P" "$S" -- --uf-03-mode=full                # 61/61
"$G" --path "$P" "$S" -- --uf-03-mode=full --uf-mvp-hud \
  --uf-03-shot-prefix=.../shot_                                       # 63/63
"$G" --headless --path "$P" "$S" -- --uf-03-mode=prepare              # 4/4
"$G" --headless --path "$P" "$S" -- --uf-03-mode=verify \
  --uf-autoload-save --uf-save-slot=mvp03_restart                     # 7/7
"$G" --headless --path "$P" "$S" -- --uf-03-mode=broken-start \
  --uf-autoload-save --uf-save-slot=mvp03_broken                      # 5/5
```

回归（全部实跑，ok=true / 无 `[FAIL]`）：

| 套件 | 结果 |
| --- | --- |
| MVP-02C-A full headless / graphical | 166/166、166/166 |
| MVP-02C-A prepare → verify | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 20/20 ×9 |
| MVP-02B full headless / graphical | 148/148、148/148 |
| MVP-02A persistence | 174/174 |
| MVP-01 headless / graphical | 31、31 |
| Tile budget | 28，budget_exceeded=0 |
| Chunk core | 12 |
| Save roundtrip native / vecs | 19、19 |
| ECS facade native / vecs | 17、17 |

反证（临时改坏后重跑，已还原）：禁用自主循环 → 45/58（13 项失败）；改用实时区块读目标 → 58/61（迷雾三项失败，殖民者选中未观察的矿）；移除占用检查 → 60/61（两人同时采同一格）。

### Commit SHA

- 实现 + 测试 + 证据：`f83483372fa5429f4bcc8a3f05be57a7ffa91ebc`
- PR 描述与验收记录：`66cf0c6742747318d0379b79e8b2de5c5fa87b87`
- 远端 HEAD 映射：`b39f6b9`（与本地一致，git 原生传输成功）
- 详见 `docs/technical/evidence/mvp03/RUN_HEAD.txt`

### 尚存问题

- 目标必须在当前 active 区块；相机未跟随的远处已探索矿不会被选中（采矿本身也依赖 active 区块）。
- 没有寻路，直线靠近邻格；5 秒冷却后会换目标。
- 开关按殖民者场景索引保存，原型固定两人；改变顺序会错位。
- 手动移动后开关仍开启时，到达后会自动恢复采矿；要暂停请先按 `M`。
