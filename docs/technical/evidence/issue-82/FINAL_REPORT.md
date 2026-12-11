# MVP-06A 最终报告：野生食草动物生态（Issue #82）

## 1. 交付概况

| 项目 | 值 |
| --- | --- |
| Issue | #82（MVP-06A 野生食草动物生态） |
| 分支 | `feat/issue-82-mvp06a-herbivore-ecology` |
| 基线 | `main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| **代码 HEAD（测试实际运行点）** | `d6b53663f07507ba4e598a51f916e240aa4b933c` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 隔离工作区 | `E:/UF-issue82`（独立 worktree）；基线对照 `E:/UF-base`（detached `c0dacf5`） |
| 结果 | 动物新套件 133/133（102 + 7 + 12 + 12）全绿；34 个套件运行中**本分支引入的新失败 0 项**；既有基线红 2 个套件（与基线逐项一致，见 §6） |

证据目录：`docs/technical/evidence/issue-82/`。本文件是该目录的入口说明，逐条运行记录见 `LOCAL_ACCEPTANCE.md`，机器可读汇总见 `runs/suite_matrix.json`。

## 2. 代码提交

| 提交 | 内容 |
| --- | --- |
| `d6b5366` | **代码 + 测试 + 证据驱动**：`fauna_types.gd` / `fauna_ecology.gd` / `fauna_view.gd`（新建）、`chunk_data.gd` / `chunk_streamer.gd` / `world_save.gd` / `exploration_state.gd` / `fog_controller.gd` / `colony_exploration.gd` 的接入、`colony_world.tscn` 的 `FaunaLayer`、测试驱动与两个测试场景、四个既有驱动的 schema 断言同步 |

改动量：23 个文件、+4427 / −41。其中新生产代码 3 个文件 1652 行（`fauna_types.gd` 217、`fauna_ecology.gd` 1132、`fauna_view.gd` 303），既有生产文件净增 1022 行（`chunk_streamer.gd` +407、`colony_exploration.gd` +323、`chunk_data.gd` +102、`exploration_state.gd` +92、`world_save.gd` +71、`fog_controller.gd` +27），测试驱动新增 1423 + 182 行，既有四个驱动的断言同步净 +40 行，场景 +62 行。

> 证据提交（本目录）在代码 HEAD 之后单独落盘，只新增 `docs/technical/evidence/issue-82/` 下的文件，外加两个 Godot 导入阶段自动生成的 `.gd.uid` 元数据（内容只是一行脚本 UID，仓库已跟踪 400 个同类文件）。它不改动任何 `.gd` 脚本，因此 `d6b5366` 是且仅是测试实际运行的代码点：
>
> ```bash
> git diff --stat d6b5366..<证据 HEAD> -- '*.gd' '*.tscn'   # 空
> ```

## 3. 设计摘要

### 3.1 动物数据归属（没有第二套生态容器）

动物是 `ChunkData` 上的一个新通道，与植物、树木、腐化并列：

```
ecology: {
  plants: {...}, trees: {...}, corruption: {...},
  fauna: { origin: [cx, cy], next_update: <float>, animals: [ ... ] }
}
```

- 归属规则：一只动物属于**它当前所在世界格所属的区块**，并且只被该区块序列化。没有全局动物表、没有跨区块副本。
- `serialize_ecology()` 追加 `fauna` 子块；`serialize()`（物品/地形通道）与 `serialize_v3_compat()` 不含 fauna（后者通过 `strip_fauna_channel` 剥离，和 `strip_tree_channel` 同一范式）。
- 存档根新增独立标记 `fauna_version=1`；`_validate_fauna_marker()` 产出 `legacy_fauna` 三态（`true` = 旧档不允许携带该通道、`false` = 必须携带、`null` = 自动探测但半缺失拒绝）。这与树木通道已验证的三态耦合完全一致。
- 稀疏 ecology-only 记录、`ecology_dirty`、`ecology_only_persisted` 全部复用，没有新写档路径。

### 3.2 稳定身份

```
f:<species>:<birth_wx>:<birth_wy>:<birth_ms>:<ordinal>
```

- 不依赖 Node 路径、数组下标、全局随机数：四段全部来自出生事实（物种、出生区块、出生毫秒、同格同刻序号）。
- `identity_independent_of_array_index` 断言：把整个 `fauna_animals` 数组反转后 `signature()` 逐字节相同。
- 区块内上限 `MAX_ANIMALS_PER_CHUNK = 24`；超出时 `_birth` 以 `"cap"` 中止（计数进 `stats["capped"]`），不会静默覆盖或复用已有 ID。

### 3.3 进食扣减真实植物生物量

`ctx["graze_at"]` 由**拥有该区块的** streamer 提供，内部调用 `PlantEcology` 的真实扣减接口，一口 `bite_biomass = 1.0`：

- `graze_conservation_exact`：`delta=1.0000 bite=1.00`，生物量从 20.00 → 19.00，没有第二个库存、没有凭空的“食物值”。
- `graze_keeps_plant_roots`：扣减后植物仍在（`species=1`），只是生物量下降。
- `graze_biomass_never_negative`、`graze_refuses_cell_below_one_bite`（0.40 拒绝）、`graze_produces_no_item`（动物进食不产生物品堆）。
- 跨区块觅食：`ctx["plant_at"]` 是**只读**视图，可以读到未加载邻居的确定性基线，但真正的扣减只能由拥有区块的 `graze_at` 完成——因此不会出现“两个区块同时对同一株植物记账”。

### 3.4 跨区块移动是原子的

一次越界不是“从 A 删掉、稍后再往 B 加”，而是同一次同步调用内完成：

1. `ctx["can_enter"]` 门控：目标区块必须常驻（或可缓存）且未超上限，否则原地不动（原因计入 `land_failures`）。
2. `_try_step` 记下 `_from` / `_leaving` 并把个体放进 `stats["transfers"]`。
3. streamer 在**同一帧、同一个同步调用**里调 `_land_fauna_transfer`（同一个 `Dictionary`、同一个稳定 ID、`fauna_append` 到目标）或 `_return_fauna_transfer` 放回原位。

断言：`cross_chunk_transfer_happened`（`transfers=2 east=0->1 failures={}`）、`cross_chunk_no_duplicate`（west 1→0、east 0→1、世界总数不变 770）、`cross_chunk_keeps_same_id`（`f:1:63:112:0:900051`）、`cross_chunk_removed_from_source`、`cross_chunk_position_inside_owner`。

### 3.5 区块卸载后的有界懒更新（不做离线模拟）

`fauna_next_update` 是“已模拟到哪一刻”的游标，**游标即事实**：`>= 0` 表示已模拟过（空数组合法且必须持久化），`-1` 表示从未模拟（可建基线）。

- 区块重新进入时，缺口 = `now - cursor`。
- 缺口 ≤ `MAX_FINE_WINDOW = 30s`：按 `SLICE_SECONDS = 10.0` 逐片精确重放（移动、啃食、配对、出生都真实发生）。
- 缺口 > 30s：走闭式 `_coarse_catch_up`，**只**推进 `age/hunger/condition`、判死亡、中止妊娠；**不**虚构移动、啃食或出生。实测 `offline_gap_uses_bounded_catch_up (coarse=43 born=0 moved=0)`。
- 每 tick 最多 `MAX_SLICES_PER_TICK = 2` 片，`backlog` 可观测，避免一次进入卡死主线程。
- **没有**任何 `_process` 常驻 AI Node：动物是纯数据，由 `_tick_fauna(sim_delta)` 在 `sim_delta > 0` 且间隔 ≥ `ECOLOGY_TICK_INTERVAL = 0.25s` 时统一推进。

### 3.6 暂停与“不在场”

- `pause_freezes_world_time` / `pause_freezes_animal_cursor` / `pause_freezes_hunger`：暂停时世界时间、游标、饥饿值三者都不动，因为 `sim_delta == 0` 时压根不进 `_tick_fauna`。
- 退出游戏期间不存在任何模拟：没有后台线程、没有 `_notification` 补偿、没有用真实时间补算。重进时唯一的输入是存档里的 `cursor` 与当前 `world_time` 的差。

### 3.7 战争迷雾三态

`ExplorationState` 升到 `STATE_VERSION = 4`，行宽从 8 字段扩到 9 字段，第 9 字段 `fauna = species | mature<<4 | male<<5`：

| 迷雾态 | 绘制 | 数据来源 |
| --- | --- | --- |
| UNEXPLORED | 不画动物 | 不读任何东西 |
| VISIBLE | 画实时个体（幼体/雌/雄三种图块） | `FaunaView` 读 `ChunkStreamer.animal_at()` 实时状态 |
| EXPLORED | 画**记忆**，暗色 `DIM_FACTOR = 0.34` | `ExplorationState.get_remembered_fauna()`，只在 VISIBLE 期间刷新 |

关键边界：`fog_explored_has_no_live_read ({available:false, present:false})` 证明 EXPLORED 格子在区块已卸载时**读不到实时数据**，画面上的暗色个体全部来自记忆，不可能泄露隐藏动物的当前位置。`fog_explored_memory_survives_without_live_data` 进一步证明记忆在没有实时数据时依然能画。

v3（8 字段）旧记录仍可读，`explore_v3_still_migrates` 覆盖；`STATE_VERSION + 1` 的未来版本仍被拒绝。

### 3.8 表现层

`FaunaView`（`TileMapLayer`）在运行时程序化生成图集，无外部美术资产依赖。图块是 outline-first 的四足剪影：躯干 + 头部 + 耳 + 尾 + 四肢，成年体 9×5 躯干、幼体 7×4，雌/雄/幼三套配色（`0.66,0.48,0.28` / `0.47,0.33,0.20` / `0.78,0.64,0.44`）。第一版 6×6 圆角块在 GUI 里像“木头”，已重写。

## 4. 关键约束的落实

| 约束 | 落实方式 | 证据 |
| --- | --- | --- |
| 不为每只动物建常驻 AI Node | 动物是 `ChunkData` 里的数据行，统一由 `_tick_fauna` 切片推进 | `offline_gap_uses_bounded_catch_up`、`backlog` 可观测 |
| 不建第二套植物库存 | 进食走 `PlantEcology` 真实扣减 | `graze_conservation_exact`、`save_load_keeps_plant_biomass`（11.00 vs 11.00） |
| 稳定 ID 不依赖 Node 路径/下标/全局随机 | 四段出生事实 | `identity_independent_of_array_index`、`id_hash_is_identity_only` |
| 区块边界不复制不丢失 | 同帧原子 transfer + `can_enter` 门控 | `cross_chunk_no_duplicate`、`cross_chunk_removed_from_source` |
| 持久化“已耗尽、数量为零” | `fauna_next_update >= 0` 即已模拟，空组合法 | `zero_population_is_simulated`、`zero_population_payload_carries_cursor`、`zero_population_does_not_respawn`、`dead_population_does_not_refill` |
| 暂停不推进 | `sim_delta == 0` 不进 tick | `pause_freezes_*` 3 条 |
| 退出期间不模拟 | 只按存档游标与当前世界时间差补算，且有 30s 窗口上限 | `offline_gap_uses_bounded_catch_up` |
| 迷雾下不读隐藏实时状态 | EXPLORED 读记忆，`fauna_tile()` 区分“未加载”与“空格” | `fog_explored_has_no_live_read` |
| 不做捕食者/疾病/驯化/畜牧/捕猎产物/社会系统 | 未实现任何一项 | 见 §8 |
| 不以重构 ECS/ChunkStreamer/WorldSave 为前置 | 只做局部扩展：一个通道、一个子块、一个标记、若干函数 | §2 改动量 |

## 5. 13 类必测项 → 实际断言映射

全部断言来自 `runs/fauna_full.stdout.log`（102 条）、`runs/fauna_persist.stdout.log`（7 条）、`runs/fauna_migration.stdout.log`（12 条）。名称为日志原文。

| # | 必测项 | 对应断言 |
| --- | --- | --- |
| 1 | 确定性初始生成与稳定 ID | `id_shape`、`id_roundtrip`、`id_rejects_malformed`、`id_hash_is_identity_only`、`baseline_count_positive`、`baseline_is_deterministic`、`baseline_within_record_bound`、`baseline_habitat_only`、`baseline_ids_are_coordinate_stable`、`baseline_ids_unique`、`baseline_has_both_sexes`、`identity_independent_of_array_index`、`never_simulated_still_gets_baseline` |
| 2 | 觅食与植物生物量守恒 | `graze_fixture_placed`、`graze_consumes_real_biomass`、`graze_conservation_exact`、`graze_keeps_plant_roots`、`graze_biomass_never_negative`、`graze_produces_no_item`、`graze_relieves_hunger`、`graze_refuses_cell_below_one_bite` |
| 3 | 配对 / 繁殖周期 / 后代 ID / 重复繁殖限制 | `breeding_pairs_male_and_female`、`breeding_partners_are_mutual`、`breeding_no_birth_before_cycle`、`breeding_produces_offspring`、`offspring_has_independent_id`、`offspring_id_is_birth_time_stable`、`breeding_cooldown_blocks_repeat` |
| 4 | 缺食、体况恶化与死亡 | `starvation_fixture_placed`、`starvation_hunger_rises`（60.0 → 96.4）、`starvation_stops_breeding`、`breeding_aborts_without_food`、`breeding_abort_does_not_create_offspring`、`starvation_ends_in_death`（died=2）、`death_removes_the_individual`、`dead_population_does_not_refill` |
| 5 | 腐化地形限制 | `baseline_never_spawns_on_corruption`（spawned=24 on_corrupt=0）、`graze_refuses_corrupted_cell`、`corruption_clears_plant_food` |
| 6 | 跨区块移动 | `cross_chunk_neighbour_active`、`cross_chunk_gate_open`、`cross_chunk_transfer_happened`、`cross_chunk_no_duplicate`、`cross_chunk_keeps_same_id`、`cross_chunk_removed_from_source`、`cross_chunk_position_inside_owner`、`cross_chunk_record_bound_respected`、`cross_chunk_record_decodes` |
| 7 | 区块卸载 / 重载 / 缓存淘汰 | `reload_chunk_active_before`、`unload_chunk_left_active_set`、`reload_chunk_active_again`、`reload_population_present`、`reload_keeps_population_identity`、`reload_keeps_cursor`、`reload_does_not_refill`、`zero_population_is_simulated`、`zero_population_payload_carries_cursor`、`zero_population_roundtrip`、`zero_population_does_not_respawn` |
| 8 | 新进程存档读档 | `fauna_persist`：`persist_chunk_resident`、`persist_population_survived`、`persist_ids_survived`、`persist_signature_survived`、`persist_cursor_survived`、`persist_plant_biomass_survived`、`persist_slot_was_not_migrated`（跨进程：`--uf-autoload-save` 写入后新进程 `--uf-fauna-mode=persist_read` 读取 `fauna_expected.json`） |
| 9 | 旧存档迁移 | `fauna_migration`：`migration_fixture_stripped`（35 块剥离）、`migration_load_ok`、`migration_reported_legacy_fauna`、`migration_builds_deterministic_baseline`、`migration_clock_starts_at_save_time`（640.0）、`migration_keeps_plant_channel`（6264.48 vs 6264.48）、`migration_resave_has_marker`、`migration_resave_has_fauna_block` |
| 10 | 存档槽隔离 | `isolation_cold_start`、`isolation_b_save_ok`、`isolation_switches_world`（a=1 b=1） |
| 11 | VISIBLE / EXPLORED / UNEXPLORED 迷雾边界 | `fog_tile_is_visible`、`fog_visible_draws_live_animal`、`fog_visible_records_memory`、`fog_visible_removal_stops_drawing`、`fog_reinserved_draws_live`、`fog_tile_becomes_explored`、`fog_explored_chunk_unloaded`、`fog_explored_draws_memory_dimmed`、`fog_explored_has_no_live_read`、`fog_explored_memory_survives_without_live_data`、`fog_unexplored_draws_nothing` |
| 12 | 暂停与无离线模拟 | `pause_freezes_world_time`、`pause_freezes_animal_cursor`（647.3 vs 647.3）、`pause_freezes_hunger`（−1.00 vs −1.00）、`offline_gap_uses_bounded_catch_up`（coarse=43 born=0 moved=0）、`offline_gap_does_not_refill_population`、`offline_gap_changes_state_only_by_time` |
| 13 | 植物 / 树木 / 腐化 / 区块 / 存档 / 时钟回归 | `regression_plant_grows`、`regression_harvest_ok`、`regression_harvest_keeps_roots`、`regression_chop_tree_ok`、`regression_chop_yields_wood`、`regression_chunk_streaming`、`regression_clock_pause`、`regression_save_roundtrip`、`regression_load_roundtrip`；另加 §6 的全量套件矩阵 |

存档载荷完整性另有 3 条负向断言：`payload_rejects_animals_without_cursor`（有动物无游标）、`payload_rejects_fauna_under_legacy_root`（旧根夹带 fauna 块）、`payload_rejects_missing_fauna_under_current_root`（当前根缺 fauna 块）。

## 6. 全套件结果与失败区分

完整矩阵（命令、exit code、结果行、stdout 路径）见 `runs/suite_matrix.json`；人类可读版本见 `LOCAL_ACCEPTANCE.md` §2。

| 分类 | 套件 | 结果 |
| --- | --- | --- |
| 本切片新增 | `fauna_full` 102/102、`fauna_persist` 7/7、`fauna_migration` 12/12、`fauna_world_shot` 12/12 | 全部 exit 0 |
| 直接受影响回归 | `plant_full` 116/116、`tree_loop` 73/73、`persistence` 178/178、`world_streaming` holes=0、`simulation_clock` 27/27、`colony_exploration` 31/31 | 全部 exit 0 |
| 存档/探索相邻 | `work_identity` 120/120、`work_identity_roster` 26/26（`--uf-identity-mode=roster`）、`storage` 85/85、`haul` 31/31、`cargo` 49/49 | 全部 exit 0 |
| 完整回归 | `building_research` 201/201（文档化参数）、`ore_loop` 151/151（文档化参数）、`player_hud` 43/43、`ux01` 83/83、`autonomous_work` 75/75、`navigation` 31/31、`camera_control` 57/57、`rest_loop` 83/83、`food_loop` 88/88、`readability` 69/69、`tile_budget` 28/28、`art_assets` 60/60 | 全部 exit 0 |

### 6.1 本分支引入的新失败：**0 项**

`runs/suite_matrix.json` 的 `totals.unexplained_fail = 0`。矩阵里所有红行都归入下面两类之一。

### 6.2 既有基线失败（非本分支引入，已在未改动的 `c0dacf5` 上复现）

| 套件 | 结果 | 失败项 | 基线对照 |
| --- | --- | --- | --- |
| `ground_items` | 48/51，exit 2 | `compat_v1_additive_load`、`v2_migrate_load`、`v3_migrate_load`（三条 chunk 兼容性夹具在基线自身即失败） | `runs/base_ground_items.*`（`E:/UF-base` @ `c0dacf5`）= **48/51，同样 3 条，逐字相同** |
| `placement_legality` | 17/25，exit 2 | 8 条断言期望英文错误文案，而实现返回中文（`ocean_origin_rejected`、`unavailable_terrain_rejected`、`sealed_by_walls_rejected`、`bench_interact_blocked_rejected`、`preview_rejects_ocean`、`commit_rechecks_gate`、`overlap_still_rejected`、`out_of_range_still_rejected`） | `runs/base_placement_legality.*` = **17/25，同样 8 条**（`diff` 逐行一致） |

对照方法：

```bash
git worktree add E:/UF-base c0dacf5   # 未改动的基线
# 同一命令、同一 Godot，只在 --path 上换成 E:/UF-base/godot
diff <(grep -E '^\[FAIL\]' runs/ground_items.stdout.log) \
     <(grep -E '^\[FAIL\]' runs/base_ground_items.stdout.log)   # 空
```

### 6.3 参数不符导致的红（不是缺陷）

| 套件 | 裸命令结果 | 说明 | 文档化命令结果 |
| --- | --- | --- | --- |
| `ore_loop` | 150/151，exit 1 | `--uf-save-slot` 默认 `default`，会话存档槽冲突 → `save_session_slot` | `--uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` → **151/151，exit 0** |
| `building_research` | 200/201，exit 1 | 同上，`--uf-02c-mode` 需 `full` 与独立槽位 | `--uf-02c-mode=full --uf-save-slot=mvp02c_a` → **201/201，exit 0** |
| `work_identity_roster` | — | 必须 `--uf-identity-mode=roster`，否则整套 identity 断言被跑一遍 | `--uf-identity-mode=roster` → **26/26，exit 0** |

**未对任何进退版断言做放宽。** 本轮对既有测试的改动只有三类，且都朝更严或等价方向：

1. 把硬编码的探索 schema 版本数字换成引用 `ExplorationState.STATE_VERSION`（`ore_loop_driver`、`building_research_driver`），并**新增** `explore_v3_still_migrates` 让 v3 记录仍必须可读。
2. 给旧夹具补第 9 字段 `fauna=0` 以符合新 schema（`plant_ecology_driver` 的迷雾记忆夹具）——8 字段 v3 行仍单独被 `explore_v3_still_migrates` 覆盖。
3. `persistence_driver` 的坐标探针在改写 `coord` 时同步改写 fauna 块的 `origin` 回声，使它继续测量“坐标解析”而不是“fauna 完整性”。

## 7. 正式世界场景 GUI 证据

驱动 `res://scenes/dev/fauna_world_shot.tscn` **直接实例化 `res://scenes/game/colony_world.tscn` 作为唯一子节点**（不是另搭一个简化场景），断言 `official_scene_instantiated` / `official_scene_binds_fauna_layer (FaunaLayer)` / `official_scene_binds_player_hud (HUD)`，然后把两名殖民者站到真实兽群旁 2 格、铺 13×13 食物、以 3× 缩放截图。

| 截图 | 内容 | 断言 |
| --- | --- | --- |
| `runs/fw_world_herd.png` | 真实世界中兽群在殖民者身旁活动（1280×720） | `herd_found_in_resident_chunk`（找的是半径 4 内 ≥3 只的真实个体簇）、`herd_drawn_on_fauna_layer`（9 个图块） |
| `runs/fw_world_herd_after_tick.png` | 同一兽群推进 8 个世界 tick 后（位置已改变） | `world_tick_ran (8)`、`world_population_live (358)` |
| `runs/fw_world_fog_memory.png` | 离开后该区块变 EXPLORED，兽群以暗色**记忆**绘制，全部实时数据不可读 | `herd_cell_became_explored (state=1)`、`explored_herd_is_drawn_dimmed (dim_female)` |

## 8. 未测试 / 明确不做

- 捕食者、疾病、驯化、畜牧、捕猎产物、动物社会系统：Issue #82 明确排除，未实现任何一项。
- 动物移动的路径寻路：只做“可走格 + 占用 + 距离优先”的局部步进，没有接 `NavigationService`；跨区块越界是逐格检查而不是长路径规划。
- 动物与殖民者/建筑的碰撞阻挡：动物不阻挡殖民者移动（避免改动既有寻路契约）。
- 动物 GUI 交互（点击查看个体详情、追踪面板）：未做。
- 性能压测：只在 49 个常驻区块、约 777 只动物的规模上验证 `backlog=0`、每 tick 最多 2 片；未做极端密度压测。
- 动物美术资产：运行时程序化生成图块，没有新增美术文件（`art_assets` 60/60 未涉及新资产）。

## 9. 边界与合规

- PR 以 Draft 提交，**不合并**、不转 Ready，等待独立审查与验收。
- 未修改 `main`、未关闭 Issue #82。
- 未重构 ECS / `ChunkStreamer` / `WorldSave`：只增加一个 `ChunkData` 通道、一个 ecology 子块、一个存档根标记、一个 `TileMapLayer`、一组 `ChunkStreamer` 门控函数。
- 所有 Godot 进程使用独立 APPDATA / 独立工作区，日常存档未被读写。
