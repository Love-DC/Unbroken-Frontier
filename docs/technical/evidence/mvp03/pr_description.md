## MVP-03：环世界式交互 + 自主采矿（原地更新 PR #9）

基线：`main` @ `2e6a712`。分支：`feat/mvp-03-autonomous-mining`。PR #9 保持 open，不合并。
本轮不是推翻原有自主采矿，而是把玩家交互改成可玩的殖民地管理模式。

### 实现内容

- **镜头**：WASD / 方向键平移、滚轮以光标为锚缩放、中键拖动；默认不跟随，手动操作立即解除跟随，`F` 一次性重定位到选中殖民者。镜头操作不写殖民者位置，也不下发移动命令。
- **选择 / 命令**：左键按世界坐标选择殖民者；右键继续使用原有上下文逻辑（可见矿 → 采矿，其余 → 移动）。手动命令仍优先于自主工作。
- **工作面板**：右上角始终可见 `WORK PRIORITIES [Tab]`，按稳定殖民者 ID 逐行显示采矿优先级，点击循环 `OFF → 1 → 2 → 3 → OFF`。`M` 热键移除；仅实现 mining，但 payload 按 `<id>: {<job>: priority}` 组织，后续工作可沿用。
- **稳定 ID 持久化**：`Colonist.colonist_id` 在场景中显式写为 `c-01`/`c-02`，缺省回退节点名；`WorkSettings` schema v2 保存优先级字典，旧 v1 索引 payload 在 adopt 时按 ID 表迁移一次。世界存档版本仍为 3，缺字段默认全关，坏字段整档拒绝。
- **保持不变**：自主循环只从已探索记忆矿选目标，不读实时区块；目标必须在 active 区块；一格只由一人认领；采空 / 失效 / 手动接管会释放并冷却 5 秒；无目标时原地空闲。

### 修改文件

代码：
- `scripts/dev/colony_exploration.gd`（镜头状态机、事件映射、工作优先级 API、稳定 ID 迁移、test-only 输入注入）
- `scripts/dev/exploration_hud.gd`（工作面板、优先级按钮、HUD 控制说明）
- `scripts/world/work_settings.gd`（schema v2、按 ID 优先级、v1 迁移、严格校验）
- `scripts/dev/colonist.gd`（`colonist_id` / `stable_id()`）
- `scripts/dev/auto_mining_driver.gd`、`scripts/dev/exploration_driver.gd`（新增交互断言、旧 unload 段显式 follow、速度段改为相机独立）
- `scenes/dev/auto_mining_test.tscn`、`building_research_test.tscn`、`colony_exploration_test.tscn`、`ore_loop_test.tscn`（显式稳定 ID）
- `scripts/world/world_save.gd` 沿用第一版的可选字段与校验接线，本轮未改其行为

文档与证据：
- `docs/technical/mvp03-autonomous-mining.md`（重写交互说明）
- `docs/technical/evidence/mvp03/`（报告 JSON、截图 `shot_00..shot_04`、三份运行日志、本文件、`RUN_HEAD.txt`）

### 测试命令与真实结果

引擎：Godot 4.7.2 stable（Windows 10）。`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`，`S=res://scenes/dev/auto_mining_test.tscn`。

```
"$G" --headless --path "$P" "$S" -- --uf-03-mode=full                # 97/97
"$G" --path "$P" "$S" -- --uf-03-mode=full --uf-mvp-hud \
  --uf-03-shot-prefix=.../shot_                                       # 100/100（3 张截图）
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
| MVP-01 auto headless / graphical | 31、31 |
| MVP-01 default speed | ok=true，相机独立于殖民者 max_gap=111.2 |
| Tile budget | 28，budget_exceeded=0 |
| Chunk core | 12 |
| Save roundtrip native / vecs | 19、19 |
| ECS facade native / vecs | 17、17 |

反证（临时改坏后重跑，已还原）：禁用 WASD 处理 → 94/97（三项相机断言失败）；改用场景索引当身份 → 91/97（面板行、选择、顺序反转、v1 迁移失败）；优先级不驱动自主循环 → 80/97（面板与采矿核心断言失败）。第一版的迷雾 / 互斥反证结论不变，本轮 full 套件继续全绿。

### Commit SHA

- 第一版实现：`f83483372fa5429f4bcc8a3f05be57a7ffa91ebc`
- 第一版 PR 文档 / HEAD 映射：`66cf0c6742747318d0379b79e8b2de5c5fa87b87`、`b39f6b9`、`1c6d973`
- 本轮交互修正：`3587a68f831d24c3476a4df1297194b829d820cc`（代码）、`c61e05ff78755494633ec48307f2acb18f22c441`（证据）、`411e94291bb5f2a8c26d3989af1ff81dd967802d`（HEAD 映射，远端 HEAD 与本地一致）。

### 尚存问题

- 目标必须在当前 active 区块；远离镜头的已探索矿不会被自动选中。
- 没有寻路，靠 5 秒冷却换目标。
- 优先级目前只有 mining 一项，搬运 / 建造 / 研究尚未接入面板。
- 持续跟随只有测试 API，没有游戏内开关；`F` 是一次性定位。
