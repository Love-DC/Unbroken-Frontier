# MVP-03 实测日志与反证分析（第三轮：审查修复）

引擎：`Godot Engine v4.7.2.stable.official.ed1daf0bf`，Windows 10。
被测工作区 HEAD / 远端映射：见 `RUN_HEAD.txt`。
所有 `ok=true` 都逐条核对过 `[PASS]/[FAIL]` 行与 JSON 报告；故意注入的错误单列在「反证」一节。

## 1. 正式结果（全部实跑）

| 套件 | 命令要点 | 结果 |
| --- | --- | --- |
| MVP-03 full headless | `auto_mining_test.tscn -- --uf-03-mode=full` | 136/136 |
| MVP-03 full graphical | 同上 + `--uf-mvp-hud --uf-03-shot-prefix` | 139/139（3 张截图断言） |
| MVP-03 prepare | `--uf-03-mode=prepare` | 4/4 |
| MVP-03 verify（跨进程） | `--uf-03-mode=verify --uf-autoload-save --uf-save-slot=mvp03_restart` | 8/8 |
| MVP-03 migrate-prepare | `--uf-03-mode=migrate-prepare` | 6/6 |
| MVP-03 migrate-verify（跨进程） | `--uf-03-mode=migrate-verify --uf-autoload-save --uf-save-slot=mvp03_migrate_old` | 6/6 |
| MVP-03 broken-start | `--uf-03-mode=broken-start --uf-autoload-save --uf-save-slot=mvp03_broken` | 5/5 |
| MVP-02C-A full headless / graphical | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | 166/166、166/166 |
| MVP-02C-A prepare → verify | 对应模式与 `mvp02c_a_restart` 槽 | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 9 种坏档各一次 | 20/20 × 9 |
| MVP-02B full headless / graphical | `--uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | 148/148、148/148 |
| MVP-02A persistence | `--uf-persist-mode=full --uf-mvp-speed=2400` | 174/174 |
| MVP-01 auto headless / graphical | `colony_exploration_test.tscn -- --uf-mvp-auto` | 31、31 |
| MVP-01 default speed | `--uf-mvp-default-speed` | ok=true，96.0 单位/秒，平均 96.06 |
| Tile budget | `tile_budget_test.tscn` | 28，max_frame_ops=1024，budget_exceeded=0 |
| Chunk core | `test_chunk_core.gd` | 12 项 ok=true |
| Save roundtrip native / vecs | `test_save_roundtrip.gd -- --backend=…` | 19 项 ×2 |
| ECS facade native / vecs | `test_ecs_facade.gd -- --backend=…` | 17 项 ×2 |

MVP-03 的 prepare / verify 必须相邻执行：full 套件开头会清空 `mvp03_restart` 槽。本轮先按「full → verify」跑过一次，verify 因存档不存在而 8 项全红（`save file missing: user://saves/mvp03_restart/world.json`），这正是顺序敏感的证据；随后按 prepare → verify 重跑通过。

## 2. 关键实测值

### 2.1 换槽迁移顺序

- `migrate_no_empty_overwrite` / `migrate_resave_keeps_setting`：切槽后盘上是 `{"jobs":["mining"],"priorities":{"c-01":{"mining":1.0}},"version":3.0}`，不是空 `priorities`。
- `migrate_save_world_fails_closed`：对未迁移的 v1 对象直接 `save_world()`，被拒，错误串 `work_settings still holds a legacy index payload; migrate it to stable ids before saving`。
- 跨进程：`migrate_verify_setting_restored` 读回 `c-01=1 c-02=0`，`migrate_verify_file_still_ids` 仍是 `version 3` + 稳定 ID。
- 同进程 verify：`verify_priority_restored` `c-01=2, c-02=0`，`verify_work_payload` `version 3`。

### 2.2 镜头与模拟解耦

镜头从 `(0,0)` 移到 `(400,400)`（camera_chunk=(12,12)，远超 `UNLOAD_RADIUS`）后：

- `worldsim_other_chunks_unload`：`chunk (2,2) active=false`——没被 pin 的区块照常卸载。
- `worldsim_target_chunk_stays_active` + `worldsim_target_chunk_pinned`：目标区块仍在 active，且在 pin 列表里。
- `worldsim_bounded_memory`：`active_chunks=16`（阈值 < 70）——是「相机半径 + pin」，不是全世界常驻。
- `worldsim_ore_readable_far` `A=28` → `worldsim_mining_completes_far_from_camera` `A=27 start=28`；读数必须是 `>= 0 且小于起始值`，`-1`（区块未加载）不算下降。
- `worldsim_mined_value_readable` 在释放 pin 的同一帧采样 `A=27`；随后 `worldsim_pins_released` `[]`、`worldsim_pin_release_unloads` `chunk active=false A=-1`。
- 存档 → `load_slot` → 镜头移回后 `worldsim_resource_persisted` `A=27 saved=27 start=28`。

### 2.3 工作语义

- `data_set_priority` `c-01=2 c-02=3`；`data_priority_1_to_4_accepted` 通过；`data_enabled_is_highest` `set_enabled -> 1`；`data_ordering_highest_first` `["c-02","c-01"]`（c-02 是 1）。
- 9 组坏 payload 全部被拒：未知 job、重复 job、`priorities` 非对象、空 ID、负数、小数、5、10、版本 9；v1 的 `auto_mine` 非数组 / 负数 / 重复 / 越界也拒。
- 面板：`work_panel_shows_on_off` `["c-01  mining: OFF >","c-02  mining: OFF"]`，`work_panel_label_on` `["c-01  mining: ON >", ...]`——只有 ON/OFF，没有 P1/P2/P3。
- `work_panel_priority_enables_worker`：用 `set_work_priority(…, 2)` 仍会让殖民者进入自主工作，说明数据层的 1..4 没被 UI 裁掉。

## 3. 反证（故意改坏后重跑，随后已还原）

1. 把迁移挪到写盘之后：`migrate_no_empty_overwrite` / `migrate_resave_keeps_setting` 失败，盘上是 `"priorities": {}`，设置被清空。
2. 让 `set_simulation_chunks()` 不再被调用（等价于第二版行为）：镜头离开后殖民者 `kind=` 为空、`claim=-1`，`worldsim_target_chunk_stays_active` / `worldsim_mining_completes_far_from_camera` 失败。
3. 面板改回显示 `P1/P2/P3`：`work_panel_shows_on_off` 失败。
4. `worldsim_resource_persisted` 的早期版本用 `== -1` 也能通过，说明「未加载」会被误当成「已采空」；改成 `>= 0 且 < before` 后，反证 2 才能稳定报红。

第一版的迷雾 / 互斥反证（禁用自主循环 45/58、实时区块读矿 58/61、移除占用检查 60/61）与第二版的交互反证结论不变，本轮 full 套件继续全绿。

## 4. 日志中的预期错误

- `ERROR: [WorldSave:mvp03_broken] load failed: work_settings is invalid: work_settings priority for 'c-01/mining' is invalid`：坏档断言故意触发。
- `ERROR: ... work_settings still holds a legacy index payload; migrate it to stable ids before saving`：`migrate_save_world_fails_closed` 故意触发。
- `ERROR: Capture not registered: 'beehave'`：插件卸载噪声，历史各阶段都有，与本次改动无关。
