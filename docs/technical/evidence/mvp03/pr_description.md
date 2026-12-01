## MVP-03：自主采矿 + 环世界式交互（PR #9，原地更新，不合并）

基线：`main` @ `2e6a712`。分支：`feat/mvp-03-autonomous-mining`。PR 保持 open。

本轮不推翻已有实现，只修三条审查意见；第一版的自主采矿循环、第二版的镜头 / 选择 / 命令都保持原样。

### 本轮修正

**1. 换槽先迁移、再写盘**

`_switch_slot_and_save()` 原顺序是「保存 → 切槽 → 迁移」。v1 payload 的索引在解码时只进 `legacy_indices`，`priorities` 仍是空的，`serialize()` 于是写出 `"priorities": {}`，把刚读到的设置覆盖掉。

现在是「提交当前槽 → 读目标槽 → 迁移目标槽 → 失败则整体放弃 → 切槽 → 写盘」。另外 `WorldSave.save_world()` 在写盘前检查 `migration_pending()`，为真就 fail closed，这样任何调用方都绕不过去。

新增跨进程验证：`migrate-prepare` 造一个 v1 索引档并切槽（触发迁移），`migrate-verify` 另起进程读回，确认 `c-01` 仍是启用、文件里已是 `version 3` + 稳定 ID。

**2. 镜头离开后工作照常完成**

`chunk_streamer.gd` 增加 `_sim_chunks`（每帧整体替换的 pin 集合）：pin 的区块即使远在 `UNLOAD_RADIUS` 外也会被加载，并且跳过卸载循环；`_queue_erase()` 再挡一次，任何调用方都擦不掉正在模拟的区块。`colony_exploration.gd::_sync_simulation_chunks()` 只 pin「有工作目标」的殖民者脚下的区块和目标区块（每人最多两个），工作结束 / 关工作 / 换槽 / 读档立刻释放。

没有禁止移动镜头，也没有让世界常驻：实测镜头移到 chunk (12,12) 时 `active_chunks=16`，未被 pin 的 `(2,2)` 正常卸载。

**3. 只有采矿时用启用 / 关闭**

面板原来是 `OFF → P1 → P2 → P3 → OFF` 循环，但循环只问「这个工作开着吗」，三个优先级行为完全相同。现在每行是 `c-01  mining: ON/OFF`，点击即开关；`ON` 写优先级 `1`，`OFF` 写 `0`（环世界语义：1 最高、4 最低）。

数据层没有缩水：`WorkSettings` 仍是 `<殖民者ID> → <job> → 1..4`，`set_priority()` 接受 0..4，`ids_sorted_for_job()` 按 1 在前、同优先级按 ID 稳定排序。等到真有第二个工作时再接调度器，不提前实现。

### 修改文件

代码：
- `scripts/world/work_settings.gd`：schema 3、优先级 1..4、`set_enabled()`、`ids_sorted_for_job()`、`migrate_legacy_indices()`、`migration_pending()`、严格校验
- `scripts/dev/colony_exploration.gd`：换槽迁移顺序、`_sync_simulation_chunks()`、`toggle_work_job()`、稳定 ID 辅助
- `scripts/world/chunk_streamer.gd`：`set_simulation_chunks()` / `is_chunk_pinned()` / `simulation_chunk_keys()`，卸载与擦除都跳过 pin
- `scripts/world/world_save.gd`：写盘前拒绝未迁移 payload
- `scripts/dev/exploration_hud.gd`：ON/OFF 面板、提示换行（上一版提示被右边缘裁掉）
- `scripts/dev/auto_mining_driver.gd`：`worldsim_*`（12 项）、`migrate_*`、v2/v3 数据断言、9 组坏 payload、`migrate-prepare` / `migrate-verify` 模式

文档与证据：
- `docs/technical/mvp03-autonomous-mining.md`（按本轮实现重写）
- `docs/technical/evidence/mvp03/`：`mvp03_report_headless.json`、`mvp03_report_graphical.json`、`mvp03_prepare_report.json`、`mvp03_restart_report.json`、`mvp03_migrate_prepare_report.json`、`mvp03_migrate_verify_report.json`、`mvp03_broken_report.json`、`regression_r4_scenes.txt`、`regression_r4_graphical.txt`、`regression_r4_core.txt`、`shot_01..shot_04.png`、`log_analysis.md`、`RUN_HEAD.txt`

### 测试命令与真实结果

引擎：Godot 4.7.2 stable（Windows 10）。`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`，`S=res://scenes/dev/auto_mining_test.tscn`。

```
"$G" --headless --path "$P" "$S" -- --uf-03-mode=full                 # 136/136
"$G" --path "$P" "$S" -- --uf-03-mode=full --uf-mvp-hud \
  --uf-03-shot-prefix=.../shot_                                       # 139/139（3 张截图）
"$G" --headless --path "$P" "$S" -- --uf-03-mode=prepare               # 4/4
"$G" --path "$P" "$S" -- --uf-03-mode=verify --uf-autoload-save \
  --uf-save-slot=mvp03_restart --uf-03-shot-prefix=.../shot_           # 8/8
"$G" --headless --path "$P" "$S" -- --uf-03-mode=migrate-prepare       # 6/6
"$G" --headless --path "$P" "$S" -- --uf-03-mode=migrate-verify \
  --uf-autoload-save --uf-save-slot=mvp03_migrate_old                  # 6/6
"$G" --headless --path "$P" "$S" -- --uf-03-mode=broken-start \
  --uf-autoload-save --uf-save-slot=mvp03_broken                       # 5/5
```

prepare 与 verify 必须相邻跑：full 套件开头会清空 `mvp03_restart`。本轮先按「full → verify」跑过一次，verify 8 项全红（`save file missing`），按正确顺序重跑后 8/8。

回归（全部实跑，`ok=true`，无 `[FAIL]`）：

| 套件 | 结果 |
| --- | --- |
| MVP-02C-A full headless / graphical | 166/166、166/166 |
| MVP-02C-A prepare → verify | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 20/20 × 9 |
| MVP-02B full headless / graphical | 148/148、148/148 |
| MVP-02A persistence | 174/174 |
| MVP-01 auto headless / graphical | 31、31 |
| MVP-01 default speed | ok=true，96.0 单位/秒（实测均值 96.06） |
| Tile budget | 28，budget_exceeded=0 |
| Chunk core | 12 |
| Save roundtrip native / vecs | 19、19 |
| ECS facade native / vecs | 17、17 |

反证（临时改坏后重跑，已还原）：

- 迁移放到写盘之后 → `migrate_no_empty_overwrite` / `migrate_resave_keeps_setting` 失败，盘上是 `"priorities": {}`。
- 不调用 `set_simulation_chunks()`（回到第二版行为）→ 镜头离开后殖民者 `kind=` 空、`claim=-1`，`worldsim_target_chunk_stays_active` / `worldsim_mining_completes_far_from_camera` 失败。
- 面板改回 `P1/P2/P3` → `work_panel_shows_on_off` 失败。
- 早期 `worldsim_resource_persisted` 用 `== -1` 也能通过（把「区块未加载」当成「已采空」），改成 `>= 0 且小于起始值` 后反证才稳定报红。

### Commit SHA

- 第一版实现：`f83483372fa5429f4bcc8a3f05be57a7ffa91ebc`
- 第二版交互修正：`3587a68f831d24c3476a4df1297194b829d820cc`（代码）、`c61e05ff78755494633ec48307f2acb18f22c441`（证据）
- 本轮审查修复：`05faf16`（代码 + 证据 + 文档）
- 远端 HEAD：见 `RUN_HEAD.txt`

### 尚存问题

- 目标指派仍要求区块 active：远处已探索但未加载的矿不会被自动选中。pin 只保证已接单的工作不被镜头打断，不扩大发现范围。
- 没有寻路，靠 5 秒冷却换目标。
- 只有 `mining` 一个 job，1..4 的排序还没有调度器消费。
- 持续跟随只有测试 API；`F` 是一次性定位。
