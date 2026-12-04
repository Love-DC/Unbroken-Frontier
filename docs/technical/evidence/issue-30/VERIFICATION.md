# Issue #30：殖民者携带物品与原子化转移 — 验证报告

**状态：** 已实现并本机 Godot 4.7.2 实测 · 提交 PR · **未合并**，等待独立代码审查与用户批准
**代码测试 HEAD：** `36f1f4f989b51345304bb624da21c5ead7f5f0fc`（PR 复审 High 修复后）
**基线 HEAD：** `1c77a1115e6062ca56f06c98eaa0a5043d51b2da`（`main`，开工前确认）
**分支：** `feat/issue-30-colonist-cargo`，独立 worktree `E:/UF-issue30`
**引擎：** `4.7.2.stable.official.ed1daf0bf`，`D:/工具/Godot_v4.7.2-stable_win64_console.exe`，Windows 11 build 26300
**一键命令：** `PROJ=<worktree>/godot OUT=<本目录> bash docs/technical/evidence/issue-30/run_issue30.sh`
**总退出码：** `0`（`ISSUE30 SWEEP PASS: all 8 stages exited 0`）

> 本报告对应的代码 HEAD 是 `36f1f4f9`；其后只有证据与文档提交，不改任何 `godot/` 下的文件。
> 判定只看子进程退出码，从不解析日志字符串。每阶段独立保留 `stdout` / `stderr` / `.exit`，
> 并把驱动的机器可读报告 `issue30_report.json` 复制为 `<stage>_report.json`。
> 全部阶段使用一次性 `APPDATA`，真实玩家 profile 未被读写（见 §7）。
> 第三轮复审（§5.8）的日志在 `restore_round/`。

---

## 1. 交付内容

| 需求 | 落点 |
|---|---|
| 携带记录（稳定 `cargo_id` / `item_type_id` / `count` / 持有者稳定 ID） | `ColonyState` 的 cargo 台账，`cargo:<n>` 独立命名空间 |
| 不与地面 `stack_id` 混用 | 地面 ID 由目标 `ChunkData` 在放下时新建；`cargo:` 编码器显式拒绝 `s:...` 形态 |
| 持有者用稳定 ID | `holder_id` 取殖民者 `stable_id`，从不写 Node instance id 或数组下标 |
| 子 schema 增量迁移 | `ColonyState.SCHEMA_VERSION 1 → 2`，`WorldSave` 根版本保持 **v4** |
| 容量集中配置 | `ItemTypes.CARRY_CAPACITY = 60`（原型参数，注释明确非平衡数值） |
| 原子拾取 | "先改地面、再改台账"，台账拒绝则把地面**精确还原**（同一批 stack ID、同一分配器计数）；回滚也失败会如实报告 |
| 原子放下 | "先写地面、再清台账"，台账拒绝则把目标格**精确还原**，避免复制物品 |
| 实际游戏交互 | 右键拾取（走到堆旁再转移）、`G` 原地放下、殖民者头顶携带徽标、HUD 携带面板 |
| 中断/存档/恢复 | 直接命令打断、目标失效、区块卸载、跨进程重启均有用例 |
| 拒绝非法存盘 | 重复 `cargo_id`、重复持有者、空持有者、未知物品、非法数量、计数器不前进、持有者不存在 |

**未做**（明确超出 Issue #30 边界）：仓库/自动物流/建材清单/施工系统；未新增木材、树木或建筑；未改用户原始美术素材目录；未触碰 PR #35 合入的地形贴图与建筑 Sprite。

---

## 2. 数据归属与事务提交方案

- **唯一权威**：`ColonyState` 持有"谁在携带什么"。殖民者节点上的 `cargo_type_id` / `cargo_count` 只是显示层，每次转移后与每次读档后都从台账重新镜像，从不落盘。
- **地面仍归 `ChunkData`**：合并与拆堆（含 255 上限的规范化布局）只在 `ChunkData` 里发生。`ChunkStreamer.add_ground_items_at()` / `remove_ground_items_at()` 只是把世界格解析成区块内局部格并刷新矿物覆盖层。
- **不分配区块**：两个 wrapper 在区块非 active 时直接拒绝。因此"在某处放下"永远不会为了接收物品而凭空生成地形；失败即事务失败，携带物原样保留。
- **事务顺序**：拾取时地面先动，因为只有 `ChunkData` 能证明"东西真的够取"，它的拒绝必须赢；台账在后，若台账拒绝则把地面还原。放下反向同理。两侧的 undo 失败都会写进返回错误，不静默吞掉。
- **回滚是"还原世界"而不是"还原数量"**：动地面之前先 `capture_ground_items_at()` 取一个格-类型组的快照（每条 stack 的 ID 与数量 + 该区块的 `item_next_ordinal`），失败时 `restore_ground_items_at()` 原样写回。单纯把数量加回去会让计数并进幸存的堆、让退役的 stack ID 永远消失、并推进分配器——总量对得上，世界已经被改写。还原入口会校验快照（必须属于该格该类型、ID 唯一、计数器不落后于自身 ID），坏快照不可能改写区块。

---

## 3. 存档与迁移

- `ColonyState.serialize()` 追加 `cargo: {next_cargo_id, held:[{cargo_id, holder_id, item_type_id, count}]}`，`held` 按持有者排序，保证确定性。
- `deserialize()` 只接受 `1..2`。`schema_version == 1` 且**带** `cargo` 字段视为损坏；`schema_version == 2` 缺 `cargo` 也视为损坏。
- 解码严格性：`cargo_id` 必须匹配 `cargo:<正整数>`（拒绝 `cargo:`、`cargo:0`、`cargo:01`、`cargo:12x`、`s:...`）；`holder_id` 非空且唯一；`item_type_id` 必须是已注册类型（`wood.log` 被拒，未提前加入）；`count` 必须是 `1..MAX_STACK_COUNT` 的整数（拒绝 0、小数、超上限）；`cargo_id` 不得重复；`next_cargo_id` 必须严格大于已用最大编号。
- **数量上界用 `MAX_STACK_COUNT` 而不是 `CARRY_CAPACITY`**：将来调低原型容量不能让旧存档变成"损坏"。运行时入口仍然按容量拒绝。
- 场景侧在三处调用 `validate_cargo_holders()`：启动绑定、`load_slot`（**在任何字段被替换之前**）、跨槽保存（**在换 Provider / 换 Session 之前**）。持有者不是本场景的殖民者时拒绝该槽，而不是把那堆物品悄悄删掉；会话中途的拒绝不影响当前世界。
- `WorldSave` 根版本未变（仍 v4），`_validate_colony_state` 只要 `ColonyState` 接受整个 payload 即可。

---

## 4. 交互与控制说明（供 Issue #32 帮助界面使用）

| 输入 | 行为 | 与既有输入的关系 |
|---|---|---|
| 左键 | 选中最近的殖民者 | 未改 |
| 右键 · 空地 | 移动 | 未改 |
| 右键 · 矿脉 | 采矿 | 未改，**优先于**物品堆 |
| 右键 · 可见地面物品堆 | 走过去并拾取（到达后才真正转移） | 新增分支，仅在"该格有可见物品且非矿脉"时触发 |
| `G` | 在选中殖民者所在格放下全部携带物 | 新增，与 `B`/`X`/`R`/`F`/`0-4` 并列，无冲突 |
| 滚轮 / 中键拖拽 / `WASD`·方向键 | 相机 | 未改 |

反馈：
- 殖民者头顶出现物品色小方块（`ore.iron` 灰蓝 / `ore.copper` 橙 / `plant.material` 绿），清空后立即消失；
- HUD 的 `-- Carry (prototype, one stack each) --` 段逐人显示 `empty` 或 `ore.iron x12 cargo:1`；
- 悬停有物品的格子时该段追加 `On ground here: ore.iron x12   RMB pick up   G drop carried`；
- 工作行给出结果文字，例如 `[dropped ore.iron x12]`、`carrying capacity full`、`target already ordered by another colonist`。

没有做完整背包 UI（Issue 明确不要求）。

---

## 5. 测试结果

### 5.1 逐阶段（退出码是唯一判据）

| 阶段 | 命令要点 | 断言数 | 退出码 | 结果文件 |
|---|---|---|---|---|
| `unit` | `--headless cargo_test.tscn -- --uf-cargo-mode=unit` | 47 | 0 | `unit_report.json` |
| `scene` | `--uf-cargo-mode=scene --uf-save-slot=issue30_cargo` | 177 | 0 | `scene_report.json` |
| `persist_write` | `--uf-cargo-mode=persist_write --uf-save-slot=issue30_cargo` | 7 | 0 | `persist_write_report.json` |
| `persist_read` | 新进程 `--uf-cargo-mode=persist_read --uf-save-slot=issue30_cargo --uf-autoload-save` | 6 | 0 | `persist_read_report.json` |
| `shot` | 真实 1280×720 窗口 `cargo_shot_test.tscn --uf-cargo-mode=shot` | 23 | 0 | `shot_report.json` |
| `art_unit` | `--uf-art-mode=unit`（PR #35 美术资产完整性） | 60 | 0 | `art_unit.stdout.log` |
| `art_scene` | `--uf-art-mode=scene`（正式场景地形/建筑 Sprite） | 50 | 0 | `art_scene.stdout.log` |
| `regression_sweep` | 冻结的 15 套（`issue-25/run_regression.sh`） | 819 | 0 | `regression_sweep.exit` |

合计 **8 个阶段**（5 个 cargo 专项 + 2 个美术回归 + 1 套冻结回归扫描），全部退出码 `0`，`ISSUE30 SWEEP PASS: all 8 stages exited 0`。

本轮新增断言的分布：`unit` 47 条覆盖台账/容量/schema2 往返/v1 迁移/全部拒绝路径；`scene` 177 条覆盖原子转移、竞争、负坐标、跨区块、卸载重载、进程内 save→load、右键与 `G`、损坏存档拒绝、§5.2 的六组评审修复用例，以及 §5.8 的 19 条 `restore_item_group` 校验用例；`shot` 23 条覆盖真实窗口流程。

### 5.2 评审修复与其专项用例（本轮新增 92 条 scene 断言）

第一版的六项缺陷（详见提交 `4bc8830f` 的说明）各自配了正反两面的用例。**这些用例不是"跑通即通过"**：把修复逐条撤销后重跑，会有 16 条断言变红，见本节末的对照。

| 缺陷 | 修复 | 用例（节选） |
|---|---|---|
| 跨槽保存接受"持有者不存在"的目标槽 | `_switch_slot_and_save()` 在换 Provider / 换 Session **之前**校验 `target_colony` | `switch_to_ghost_slot_refused` / `switch_ghost_error_names_cargo` / `switch_ghost_keeps_slot` / `switch_ghost_keeps_cargo` / `switch_ghost_keeps_badge` / `switch_ghost_not_blocked` / `switch_ghost_original_slot_still_writable` |
| `load_slot()` 先替换世界再校验，坏档会清空当前有效世界 | 全部校验前置到候选载荷上；`apply_exploration` 前先快照 fog，失败则还原；`_refuse_load()` 只在"根本没有世界"时进入锁定态 | `ghost_holder_load_refused` / `ghost_load_keeps_slot` / `ghost_load_keeps_cargo` / `ghost_load_keeps_badge` / `ghost_load_keeps_ground` / `ghost_load_not_blocked` / `ghost_load_slot_still_writable` / `ghost_load_recovered_after_rewrite` / `ghost_load_recovered_cargo` |
| 跨槽切换与 `start_new_world()` 后徽标不刷新 | 两处末尾调用 `_sync_cargo_visuals()` | `new_world_clears_badge` / `slot_switch_back_badge_iron` / `slot_switch_alt_badge_copper` / `slot_empty_badge_cleared` / `slot_empty_no_cargo_report` / `slot_return_carries_iron` |
| `_fail_work_target()` 不释放手动预留 | 取消工作后同时 `_release_manual()` | `manual_claim_released_without_dispatch`（同步调用 `debug_fail_work_target`，不经过任何 dispatch pass）/ `manual_claim_released_after_failure` / `manual_claim_reclaimable_by_other` / `manual_claim_released_by_move` |
| 预留没有被真正测试（旧用例只用 4 个物品，一次就取完） | 地面堆 = `CARRY_CAPACITY + 30`，两名殖民者在**同一帧**先后下令 | `reservation_seed_bigger_than_one_carry` / `reservation_first_owns_target` / `reservation_second_refused` / `reservation_second_reason` / `reservation_owner_unchanged` / `reservation_refusal_keeps_ground` / `reservation_released_when_full` / `reservation_remainder_claimable` / `reservation_remainder_taken` / `reservation_final_conservation` |
| 回滚只是"把数量加回去"，不还原 stack ID 与分配器 | `ChunkData.capture_item_group()` / `restore_item_group()`，两侧事务在动地面之前先快照 | `roll_pickup_ground_exact` / `roll_pickup_stack_count_exact` / `roll_pickup_ordinal_restored` / `roll_drop_ground_exact` / `roll_drop_ordinal_restored` / `roll_drop_cargo_kept` / `roll_restore_rejects_foreign_cell` / `roll_restore_rejects_ordinal_behind` / `roll_restore_rejects_missing_id` |

回滚用例刻意选了"数量对得上、世界对不上"的形状：

- 拾取源是**两堆**（`255 + 5`），取 11 会把它压成一堆并退役第二个 stack ID。把 11 加回去只能得到 `255 + 5` 的新 ID，分配器还会被推进一格——`roll_pickup_ground_exact` 与 `roll_pickup_ordinal_restored` 正是在这点上区分"精确恢复"与"数量恢复"。
- 放下目标是**接近满堆**（`250`），携带 10 时写入必须"合并 5 + 新分配 5"。撤销时必须同时回滚合并与新分配的 stack 和计数器。

**反向验证（关键）**：把六项修复逐条撤销（`_release_manual`、两处 `validate_cargo_holders`、两处 `_sync_cargo_visuals`、两处 `restore_ground_items_at`）后，在同一 `APPDATA` 隔离下重跑 `scene`：

```
[CARGO_RESULT] mode=scene ok=false passed=146 failed=16 exit=2
manual_claim_released_without_dispatch  roll_pickup_ground_exact  roll_pickup_ordinal_restored
roll_drop_ordinal_restored  new_world_clears_badge  slot_switch_back_badge_iron
slot_empty_badge_cleared  switch_to_ghost_slot_refused  switch_ghost_error_names_cargo
switch_ghost_keeps_slot  switch_ghost_keeps_cargo  ghost_holder_load_refused
ghost_holder_error_names_cargo  ghost_load_keeps_cargo  ghost_load_keeps_badge
ghost_load_recovered_cargo
```

恢复修复后同一命令回到 `passed=162 failed=0 exit=0`。这条对照是本轮测试可信度的依据：只跑通过版本无法区分"测试有效"与"测试恒真"。撤销清单、命令与原始 stdout 存在 `negative_validation/`（`README.md` / `scene_reverted.stdout.log` / `scene_reverted.exit`）。

### 5.3 覆盖矩阵（Issue 要求 vs 用例）

| 要求 | 用例名（节选） |
|---|---|
| 全量拾取 | `full_pickup_ok` / `full_pickup_ground_empty` / `full_pickup_carried` |
| 部分拾取 | `partial_pickup_takes_capacity` / `partial_pickup_leaves_rest` / `partial_pickup_capacity_reported` |
| 容量限制 | `pickup_at_capacity_refused` / `pickup_at_capacity_ground_untouched` / `ceiling_add_rejected` |
| 第二类型拒绝 | `pickup_second_type_refused` / `pickup_second_type_ground_untouched` |
| 正常放下 | `drop_ok` / `drop_clears_cargo` / `drop_restores_ground` / `drop_with_nothing_refused` |
| 两名殖民者竞争 | `competition_first_wins` / `competition_second_gets_nothing` / `competition_no_duplication` / `competition_started_empty` |
| 拾取失败注入 | `pickup_in_inactive_chunk_refused`（区块非 active） |
| 放下失败注入 | `drop_in_inactive_chunk_refused` / `failed_drop_keeps_cargo` |
| 总量守恒 | `conservation_after_pickup` / `conservation_after_drop` / `interaction_conservation` / `shot_conserved` |
| 负坐标 | `negative_tile_chunk_is_negative` / `negative_pickup_ok` / `negative_drop_ok` / `negative_roundtrip_amount` |
| 跨区块 | `cross_chunk_active` / `cross_chunk_pickup_ok` / `cross_chunk_drop_ok` / `cross_chunk_conserved` |
| 区块卸载重载 | `chunk_unloaded_cargo_kept` / `chunk_reloaded` / `reload_keeps_ground_stack` / `cargo_survives_chunk_unload` |
| ColonyState v1 迁移 | `v1_payload_accepted` / `v1_migrates_to_empty_cargo` / `v1_rewrites_as_schema_2` / `v1_with_cargo_rejected` |
| 跨进程存档恢复 | `pw_*` 写入 / `pr_carried` / `pr_cargo_id_stable` / `pr_ground_restored` / `pr_badge_restored` / `pr_autoloaded_at_startup` |
| 被直接命令打断 | `direct_move_cancels_pickup_only` / `interrupted_work_not_working` |
| 拒绝非法记录 | `duplicate_cargo_id_rejected` / `duplicate_holder_rejected` / `zero_count_rejected` / `fractional_count_rejected` / `over_stack_count_rejected` / `unknown_item_type_rejected` / `ground_stack_id_rejected` / `empty_holder_rejected` / `counter_not_ahead_rejected` / `malformed_cargo_id_rejected` |
| 读档不可静默丢物品 | `ghost_holder_load_refused` / `ghost_holder_error_names_cargo` / `ghost_load_keeps_cargo` / `ghost_load_keeps_badge` / `ghost_load_keeps_ground` |
| 坏档加载失败不破坏当前世界 | `ghost_load_keeps_slot` / `ghost_load_not_blocked` / `ghost_load_slot_still_writable` / `ghost_load_recovered_after_rewrite` |
| 跨槽切换前校验持有者 | `switch_to_ghost_slot_refused` / `switch_ghost_keeps_slot` / `switch_ghost_original_slot_still_writable` |
| 徽标跨槽同步 | `slot_switch_back_badge_iron` / `slot_switch_alt_badge_copper` / `slot_empty_badge_cleared` / `new_world_clears_badge` |
| 手动工作预留释放 | `manual_claim_released_without_dispatch` / `manual_claim_released_after_failure` / `manual_claim_reclaimable_by_other` |
| 真实预留竞争（超单人容量） | `reservation_seed_bigger_than_one_carry` / `reservation_second_refused` / `reservation_released_when_full` / `reservation_remainder_taken` / `reservation_final_conservation` |
| 原子回滚失败注入 | `roll_pickup_*` / `roll_drop_*`（含 stack ID 与分配器计数精确恢复）|
| 真实图形窗口拾取/移动/放下 | `shot_clicked_selection` / `shot_right_click_picked_up` / `shot_colonist_walked` / `shot_key_g_dropped` / `shot_pickup_again` |

### 5.4 真实窗口（GUI）证据

`shot_01_main_menu.png` → `shot_02_ground_stack.png` → `shot_03_carrying.png` → `shot_04_dropped.png` → `shot_05_carrying_again.png`

流程全部经真实输入通道：主菜单按 `NewGameButton` 进入正式殖民地场景；左键点选殖民者（`get_selected_index()==0`）；右键点物品格派发拾取；殖民者实际走位 `(24,24) → (56,24)` 后携带量 12；`G` 放下后地面恢复 12 且 HUD 显示 `[dropped ore.iron x12]`；再次右键可重新拾起。截图里可直接看到头顶徽标与 HUD 携带段。

### 5.5 原有 15 套回归（逐套核对，不只看 exit code）

在**干净基线 worktree**（`git worktree add --detach <path> 1c77a1115e6062ca56f06c98eaa0a5043d51b2da`；本轮用 `E:/UF-base30`，验证后已移除）与本分支各跑一次同一脚本、同一参数、各自独立 `APPDATA`，逐套比对断言数与退出码：

```
suite              base   branch base_exit branch_exit
clock_full         27     27     0      0
eco_broken         8      8      0      0
eco_full           116    116    0      0
eco_legacy         12     12     0      0
eco_shot           7      7      0      0
mvp01_auto         31     31     0      0
mvp02a_persist     178    178    0      0
mvp02b_ore         150    150    0      0
mvp02c_a           166    166    0      0
nav_full           31     31     0      0
sd01_broken        4      4      0      0
sd01_dup           2      2      0      0
sd01_full          75     75     0      0
sd01_shot          7      7      0      0
sd01_verify        5      5      0      0
TOTAL 819 / 819
```

15 套断言数逐套相同、退出码全 0、无一套为 0 断言。基线与本分支的完整 stdout/stderr 分别在 `regression-baseline/` 与 `regression/`。

> 说明：`--uf-save-slot` 属于 `OS.get_cmdline_user_args()`，必须放在 `--` 之后。放在 `--` 之前时场景会退回到默认槽 `default`，跨槽保存按设计不会带走过殖民地与区块数据——`scene_bound_to_slot` / `pw_scene_bound_to_slot` 两条断言专门防止这种"测错路径还以为通过"的情况。

### 5.6 PR #35 美术资源未被破坏

本次改动涉及 `colony_exploration.gd`（正式殖民地场景脚本）与 HUD，因此额外把 Issue #33 的两套美术回归纳入 sweep：

| 套件 | 断言 | 退出码 |
|---|---|---|
| `art_unit`（atlas 几何、迷雾行、变体、PNG 尺寸/alpha、manifest） | 60 | 0 |
| `art_scene`（正式场景地形行、迷雾语义、卸载重载变体稳定、负坐标、研究台 Sprite） | 50 | 0 |

两套均在**代码 HEAD `4bc8830f` 上全绿**，且 `godot/assets/art/**` 在本次 diff 中零改动。真实窗口截图 `shot_02`～`shot_05` 里也能直接看到真实地表 atlas 与地表装饰仍在正常渲染。

### 5.7 回归框架

**未修改**公共回归框架（`issue-25/run_regression.sh` 原样调用）。零断言误判问题由 Issue #36 独立修复，本 PR 不顺手重构。

唯一一处被迫的既有测试改动：`building_research_driver.gd` 的 `colony_bad_schema_rejected` 原本传字面量 `2`，`SCHEMA_VERSION` 升到 2 后该负向用例会静默变成正向。改为 `ColonyStateScript.SCHEMA_VERSION + 1` 并加注释。断言总数不变。

### 5.8 PR 复审 High 修复：`restore_item_group()` 全量校验快照

复审指出 `restore_item_group()` 会接受"看似合法、实则破坏世界"的快照。它是转移事务的撤回半边，所以**不可信的快照必须让区块保持字节级不变**，绝不能部分写入。修复把严格加载器与运行时写入路径的每一条不变量都前置到写 `item_stacks` 之前（`36f1f4f9`）：

| 校验项 | 拒绝的输入 | 用例 |
|---|---|---|
| 字段集合恰为 4 个 | 多一个 `note` 键 | `restore_rejects_extra_fields` |
| `count` ∈ `1..MAX_STACK_COUNT` 且为整数 | `256` / `0` / 小数 | `restore_rejects_over_cap_count` / `restore_rejects_zero_count` |
| `stack_id` 命名空间合法 | `x:...` | `restore_rejects_unknown_namespace` |
| `stack_id` 内嵌 chunk/cell/type 身份与组一致 | 指向别格 / 别区块 / 别类型 | `restore_rejects_id_naming_another_cell` / `..._another_chunk` / `..._another_type` |
| 组内唯一 | 同一 id 出现两次 | `restore_rejects_duplicate_id_in_capture` |
| 与区块其它组不冲突 | 占用邻居组的 id | `restore_rejects_id_owned_by_another_group` |
| 规范化 255 拆分 | `200 + 60` | `restore_rejects_non_canonical_split` |
| 分配器领先自身 id | `next_ordinal = 1` | `restore_rejects_ordinal_behind_own_ids` |
| 分配器不回退到区块已有 id 之后 | 空组 + `next_ordinal = 1` | `restore_rejects_allocator_rewind` |
| 正向对照 | 未改动的原始快照 | `restore_accepts_its_own_capture` / `restore_keeps_other_group` |

**失败不改世界是被断言的，不是被假定的。** 每个负向用例都走同一个探针 `_restore_probe()`：先对**整个区块**取一份库存指纹（逐组逐 stack 的 id/type/count 按序拼接 + `item_next_ordinal`），调用后重新取一次，两次必须完全相等。日志里 `changed=false` 就是这条断言的输出，因此它覆盖的是"整块库存 + 分配器"，不只是目标格：

```
restore_rejects_over_cap_count=true    malformed capture: illegal count changed=false
restore_rejects_non_canonical_split=true  capture is not a canonical stack split
restore_rejects_allocator_rewind=true  capture ordinal would rewind the allocator
```

夹具刻意不是"单堆"：目标格是 `255 + 2`（满堆 + 余数，正好是规范化形状），旁边另有一组 3 个铜矿。所以"只恢复目标格"与"破坏邻居组"是两件可分辨的事，`restore_keeps_other_group`（`copper=3`）单独钉住后者。

本轮实测（全部在代码 HEAD `36f1f4f9` 上，日志在 `restore_round/`）：

| 阶段 | 断言 | 退出码 | 说明 |
|---|---|---:|---|
| `unit` | 47 | 0 | 台账/容量/schema 往返/v1 迁移 |
| `scene` | **177** | 0 | 含新增 19 条 restore 用例（162 → 177） |
| `persist_write` | 7 | 0 | |
| `persist_read` | 6 | 0 | 新进程读回地面 5 / 徽标一致 |
| `mvp02b_ore` | 150 | 0 | 必要回归：地面物品与采矿循环 |
| `mvp02a_persist` | 178 | 0 | 必要回归：存档全流程 |

`mvp02b_ore` / `mvp02a_persist` 的 stderr `ERROR` 行数与基线逐条相同（7 = 7、11 = 11），未引入新告警。按"不做无谓重型重跑"的要求，本轮**没有**重跑 15 套全量扫描与 `shot` 真实窗口套件：改动只落在 `ChunkData.restore_item_group()` 与其测试驱动，未触碰场景/HUD/美术，上一次全量结果（§5.5、§5.6）仍然有效。

---

## 6. 已知限制

1. 每名殖民者只持有一个活动物品堆，且只支持一种类型；携带中右键另一种物品会被拒绝，必须先放下。
2. 容量 `60` 是原型参数，不是平衡数值；`ItemTypes.CARRY_CAPACITY` 单点可调。
3. 同一格既有矿脉又有地面物品时，右键优先采矿。
4. 拾取/放下都要求目标区块已加载；相机不在附近不会为了接单而生成地形。
5. 没有完整背包 UI，只有徽标 + HUD 文本。
6. 读档失败（例如持有者不存在）**只在启动阶段**进入"拒绝一切写入"状态，必须显式 `start_new_world()` 才能脱离；会话中途读档失败只把该槽位拒绝掉，当前世界、携带物、徽标与存档能力全部保留（本轮已修，见 §5.2）。本 PR 未改启动阶段的既有策略，只是让它覆盖 cargo。
7. 既有噪声（非本次引入）：`power_grid.gd` 引用 `BuildingTypes` 上不存在的 `power_supply()` / `power_demand()` / `is_power_conduit()`，基线 `1c77a111` 同样报错。

---

## 7. 真实玩家数据安全

- 八个阶段全部通过 `APPDATA=<一次性目录>` 运行，Godot 由此派生 `user://`，与真实 profile 完全隔离；`persist_write` / `persist_read` 共享同一个一次性目录（跨进程读档必须如此），其余阶段各自独立。
- 真实目录 `%APPDATA%/Godot/app_userdata/Unbroken Frontier` 在整轮 sweep 前后各取一次 MD5 清单：

```
files before = 91
files after  = 91
diff before after -> 无差异
```

- `real_userdata_manifest_before.txt` / `real_userdata_manifest_after.txt` 为原始证据。

---

## 8. 改动文件

| 文件 | 修改 |
|---|---|
| `godot/scripts/world/item_types.gd` | 新增 `CARRY_CAPACITY`（原型参数） |
| `godot/scripts/world/colony_state.gd` | cargo 台账 API；`SCHEMA_VERSION 1→2`；`cargo` 子载荷序列化/严格解码；`validate_cargo_holders()` |
| `godot/scripts/world/chunk_data.gd` | `capture_item_group()` / `restore_item_group()`：一个格-类型组的精确快照与还原（含 stack ID 校验与分配器计数） |
| `godot/scripts/world/chunk_streamer.gd` | `add_ground_items_at()` / `remove_ground_items_at()` / `capture_ground_items_at()` / `restore_ground_items_at()`，只在 active 区块上工作 |
| `godot/scripts/dev/colonist.gd` | `WORK_PICKUP` 工作种类；显示层携带徽标 `set_cargo_visual()` |
| `godot/scripts/dev/colony_exploration.gd` | `pickup_from_tile()` / `drop_cargo_for()` 原子转移（含精确快照回滚）；`command_selected_pickup()` / `command_selected_drop()`；右键分发分支；`G` 热键；工作周期提交；启动/读档/跨槽保存三处持有者校验；`_fail_work_target()` 释放手动预留；跨槽切换与 `start_new_world()` 同步徽标；`load_slot()` 校验前置；`cargo_report()` 等只读访问器与测试注入钩子 |
| `godot/scripts/dev/exploration_hud.gd` | `-- Carry --` 段与悬停提示 |
| `godot/scripts/dev/building_research_driver.gd` | 坏 schema 用例改为相对常量（见 §5.7） |
| `godot/scripts/dev/cargo_driver.gd` | 新增验证驱动（5 模式，含评审修复的 92 条 scene 断言） |
| `godot/scenes/dev/cargo_test.tscn` / `cargo_shot_test.tscn` | 新增测试场景 |
| `docs/technical/evidence/issue-30/**` | 本报告、一键脚本、各阶段日志与报告、截图、回归对比、真实数据清单 |

---

## 9. 提交列表

| 提交 | 内容 |
|---|---|
| `ed293b38b73ad8b521b4209e5ebed0f971e3be78` | 实现：cargo 台账、schema 2、原子拾取/放下、交互与 HUD、验证驱动与场景 |
| `d3dc97fe0b3149b77f48b0a8931502fd7f81c2e9` | 测试：新增"携带记录持有者不存在"的读档拒绝用例 |
| `4bc8830fb232f22c097f9314973d490fac05c8ed` | 评审修复：跨槽/读档校验前置、徽标同步、手动预留释放、精确快照回滚、92 条专项断言 |
| `36f1f4f989b51345304bb624da21c5ead7f5f0fc` | PR 复审 High 修复：`restore_item_group()` 全量校验快照（字段集合/数量上限/id 命名空间与身份/组内与区块唯一/规范化拆分/分配器领先与不回退），19 条断言（**代码测试 HEAD**） |
| 本报告所在提交 | 仅证据与文档，不改 `godot/` |

> 说明：因本机代理封禁 `github.com:443` 且 SSH 22 被拒，分支是通过 GitHub Git Data API 物化的。
> API 会把提交消息末尾的换行去掉，因此本地提交对象按该规范形式重建，三个提交的 SHA 与远端**逐一相同**（`MATCH`）。

