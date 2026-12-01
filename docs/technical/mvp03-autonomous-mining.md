# MVP-03：自主采矿 + 环世界式交互（第三轮：审查修复）

基线：`origin/main` @ `2e6a712`。分支：`feat/mvp-03-autonomous-mining`（PR #9 原地追加，不合并）。
本文件是 PR #9 的当前实现说明；第一版的自主采矿循环与第二版的镜头 / 选择 / 命令保持不变，本轮只修三条审查意见。

## 1. 本轮修正

1. **换槽顺序**：切到另一个存档槽时，先读出目标槽、把目标槽的 v1 索引 payload 迁移成稳定 ID，**然后**才切换并写盘。原来的顺序（先保存后迁移）会把「空 priorities」写回目标文件，玩家的设置被静默清空。
2. **镜头与模拟解耦**：殖民者已有工作目标时，它所在区块和目标区块被 pin 住，镜头移开也不会卸载；工作结束后自动释放，其余区块继续跟随镜头卸载。既没有禁止移动镜头，也没有让全世界常驻。
3. **工作语义回到环世界**：只有一种工作时，界面是启用 / 关闭，不再展示三个行为完全相同的 P1/P2/P3；数据层仍保留 `<殖民者ID> → <job> → 1..4`（1 最高、0 关闭）的统一结构，等真正有第二个工作时再让调度器比较。

## 2. 工作语义

`work_settings.gd`：

- `MIN_PRIORITY = 1`、`MAX_PRIORITY = 4`；`0` 表示关闭。`ENABLED_PRIORITY = 1`，即「打开」写入最高优先级，后打开的工作不会比先打开的更次要。
- `set_enabled(id, value, job)` 是开关的唯一入口；`set_priority()` 仍接受 0..4，为将来多工作调度保留。
- `job_priority()` / `is_enabled()` / `ids_with_job()` / `ids_sorted_for_job()`（1 在前，同优先级按 ID 稳定排序，当前没有被循环使用，因为只有一个 job）。
- 面板只调用 `toggle_work_job()`，它读当前值后写 `0` 或 `ENABLED_PRIORITY`。因此「点击行」和「测试调用」走同一条写路径，不存在只改界面的假开关。

`exploration_hud.gd`：右上角 `WORK [Tab]` 面板按稳定 ID 显示 `c-01  mining: ON/OFF`，选中者带 `>`；副标题只有两行 `Click a colonist to toggle mining.` / `ON = highest (1), OFF = 0.`，并开启自动换行——面板贴右边，长句会把面板顶出屏幕（上一版截图里就被裁掉了）。`M` 热键仍然没有。

## 3. 换槽与 v1 迁移顺序

`colony_exploration.gd::_switch_slot_and_save()`：

1. 先把当前槽的改动提交到**当前槽自己的**文件；
2. 再读目标槽：存在则 `WorldSave.load_world()`，不存在则用空世界；
3. **迁移目标槽的 `WorkSettings`**（`_migrate_work_settings(target_work)` → `migrate_legacy_indices(work_colonist_ids())`），失败就整体放弃，旧会话、provider、世界都不动；
4. 迁移成功后才替换会话并写目标槽。

v1 payload 的索引在 `deserialize()` 里只落到 `legacy_indices`，此时 `priorities` 是空的；`serialize()` 只写 `priorities`，所以「先保存后迁移」等于写一个空对象覆盖原文件。为了不只靠调用顺序，`world_save.gd::save_world()` 在写盘前检查 `migration_pending()`，为真就 `_fail("work_settings still holds a legacy index payload; ...")`。两条防线都写进了测试：`migrate_save_world_fails_closed` 直接对未迁移对象调用 `save_world()` 并要求被拒。

跨进程验证：`migrate-prepare` 写一个 v1 索引档 → 绑槽 → 切槽（触发迁移）→ 留在盘上；`migrate-verify` 用 `--uf-autoload-save` 重新启动，读回的是 `c-01 enabled`、文件里是 `version 3` + 稳定 ID，设置没有丢。

## 4. 镜头与模拟解耦

`chunk_streamer.gd`：

- 新增 `_sim_chunks`（key → chunk）。`set_simulation_chunks(chunks)` 每帧整体替换，不累加。
- `_update_ranges()` 先 `_ensure_chunk_loaded()` 所有 pin 的区块（即使远在相机半径外），再跑卸载；卸载循环跳过 pinned。
- `_queue_erase()` 开头再查一次 pin，作为第二道防线——任何调用方都不能擦掉正在模拟的区块。
- pin 数量由殖民者数量决定（每人最多「脚下 + 目标」两个），不是世界尺寸，所以内存上界仍是「相机半径 + 少量 pin」。

`colony_exploration.gd::_sync_simulation_chunks()` 每帧按「有工作目标的殖民者」算出需要 pin 的区块交给 streamer；没有目标的殖民者不 pin。工作结束、关掉工作、换槽、读档都会让集合变空，区块随即回到相机规则。

测试（`worldsim_*` 共 12 项）：给 `ORE_A` 放 30 单位矿 → 自动认领 → 镜头移到 `(400,400)`（远超 `UNLOAD_RADIUS`）→ 相邻区块 `(2,2)` 确实被卸载、目标区块仍在且仍在 pin 列表、`active_chunks < 70` → 远处继续采矿、剩余量从可读值真下降（`-1` 不算下降）→ 关掉工作后 pin 释放、区块被卸载 → 存档 → 读档 → 资源量与关掉那一刻一致。

## 5. 交互（第二版，未改）

- 镜头：WASD / 方向键平移、滚轮以光标为锚缩放、中键拖动；默认不跟随，任何手动镜头操作解除跟随，`F` 一次性重定位且不重新打开跟随。镜头操作只写 `Camera2D.global_position`。
- 左键按世界坐标选人；右键沿用上下文命令（可见未采空矿 → 采矿，其余 → 移动）。手动命令优先，自主循环只在殖民者真正空闲时接管。
- 只有 `pan_camera()` 一个手动位移入口，测试与真实输入共用。

## 6. 自主采矿循环（第一版，未改）

- 每 10 帧扫描空闲殖民者；目标只来自 `ExplorationState` 的已探索记忆矿，绝不读实时区块做发现；记忆为空或未探索的格子不选。
- 目标区块必须是 active（因此远处未加载的矿不会被指派）；一格只由一名殖民者认领，手动采矿也占用；采空 / 失败 / 玩家改命令 / 关工作 / 换槽 / 读档都会释放；失败目标冷却 5 秒；无目标时原地空闲。

## 7. 存档

- 世界存档根版本仍是 `3`；`work_settings` 是可选字段，缺失表示全部关闭。
- 工作 payload 版本 `3`（本轮），解码同时接受 `2`（同为 ID 键）与 `1`（索引键，迁移一次）。
- 严格校验：未知 job、重复 job、非法 ID、非整数 / 越界优先级（0..4）、条目过多、版本不符，全部整档拒绝并给出具体诊断；拒绝时不改写原文件。

## 8. 测试

MVP-03 全套（Godot 4.7.2 stable，Windows 10）：

| 模式 | 命令 | 结果 |
| --- | --- | --- |
| full headless | `--uf-03-mode=full` | 136/136 |
| full graphical | 同上 + `--uf-mvp-hud --uf-03-shot-prefix=…` | 139/139（3 张截图断言） |
| prepare | `--uf-03-mode=prepare` | 4/4 |
| verify（跨进程） | `--uf-03-mode=verify --uf-autoload-save --uf-save-slot=mvp03_restart` | 8/8 |
| migrate-prepare | `--uf-03-mode=migrate-prepare` | 6/6 |
| migrate-verify（跨进程） | `--uf-03-mode=migrate-verify --uf-autoload-save --uf-save-slot=mvp03_migrate_old` | 6/6 |
| broken-start | `--uf-03-mode=broken-start --uf-autoload-save --uf-save-slot=mvp03_broken` | 5/5 |

准备与验证必须相邻执行：full 套件开头会清空 `mvp03_restart` 槽，中间插一次 full 会让 verify 读到不存在存档（本轮就复现过一次，随后按 prepare → verify 的顺序重跑）。

反证（临时改坏、重跑、再还原）：

- 把迁移挪到写盘之后 → `migrate_no_empty_overwrite` / `migrate_resave_keeps_setting` 失败，盘上是 `"priorities": {}`。
- 注释掉 `set_simulation_chunks()`（等价于第二版行为）→ 镜头离开后殖民者 `kind=` 变空、`claim=-1`，`worldsim_target_chunk_stays_active` / `worldsim_mining_completes_far_from_camera` 失败。
- 面板改回 `P1/P2/P3` → `work_panel_shows_on_off` 失败。

## 9. 限制

- 目标指派仍要求区块 active：远处已探索但未加载的矿不会被自动选中。pin 只保证「已接单的工作」不被镜头打断，不会扩大发现范围。
- 没有寻路，靠 5 秒冷却换目标。
- 只有 `mining` 一个 job，1..4 的排序能力还没有调度器消费；`ids_sorted_for_job()` 是为此准备的，但本轮不实现多工作调度。
- 持续跟随只有测试 API；`F` 是一次性定位。
