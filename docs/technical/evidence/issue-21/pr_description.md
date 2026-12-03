# PR 描述（Issue #21 / 植物生态原型）

分支：`feat/issue-21-plant-ecology` → `main`
代码与测试提交：`97cc08c`（五项审查）、`2326361`（复审剩余两项，当前 head）
基线：`main` @ `fa64a90`

关联：[Issue #21](https://github.com/Love-DC/Unbroken-Frontier/issues/21)（实施任务）、[Issue #20](https://github.com/Love-DC/Unbroken-Frontier/issues/20)（自然资源生态设计基线）、[Issue #12](https://github.com/Love-DC/Unbroken-Frontier/issues/12)（SDD 统一跟踪）

---

## 标题

```
feat(eco): deterministic plant layer with roots, dispersal and corruption (Issue #21)
```

> 过程说明：实施期间作业环境的 GitHub 连接器对 Issue 读接口返回 404（权限问题，非任务不存在），因此先按设计文档落地；
> 收尾时用仓库 PAT 读到 Issue 正文，补齐了两条硬性要求（海滩不长植物、跨区块扩散）。
> 之后按 [review 6153844802](https://github.com/Love-DC/Unbroken-Frontier/pull/22#pullrequestreview-6153844802) 的 5 条意见做了第二轮改造（`97cc08c`），再按 [review 6155327410](https://github.com/Love-DC/Unbroken-Frontier/pull/22#pullrequestreview-6155327410) 的 2 条剩余意见做了第三轮改造（`2326361`）。
> 完整证据在本 PR 正文与 `docs/technical/evidence/issue-21/` 里，回报到 Issue #21 的内容与本文字一致。
> **806 条是本地 Godot 4.7.2 实跑结果；该 PR 没有 GitHub Actions workflow run / status check，不表示 CI 通过。**

## 正文

按 [natural-resource-ecology-v1.md](../../../game-design/natural-resource-ecology-v1.md) §8 的前两步，实现**植物数据与更新底座 + 植物可玩循环**。不涉及动物、复杂生态链、物品掉落与物流。

### 改了什么

**新文件**

| 文件 | 作用 |
|---|---|
| `scripts/world/plant_types.gd` | 集中配置：一种通用野生植被（`WILD`）、上限与成熟生物量、再生速率、种子半径/几率、地形适合度、密度；表结构保留以便未来加物种 |
| `scripts/world/plant_ecology.gd` | 全部植物规则，纯函数地作用于"ChunkData 形状"的对象：腐化场、基线分布、闭式生长、有界切片扩散、采集、连根清除、原子腐化、状态签名 |
| `scripts/world/plant_view.gd` | `TileMapLayer` 覆盖层，程序化像素图集（幼株/成熟/腐化、压暗档），按迷雾三态作画（EXPLORED 读探索记忆） |
| `scenes/dev/plant_ecology_test.tscn`、`scripts/dev/plant_ecology_driver.gd` | 四个测试模式（full / legacy / broken / shot）与机器可读报告 |

**改动**

- `scripts/world/chunk_data.gd`：植物/腐化通道；`ecology_dirty` 与 `modified` 分离；`ecology_only_persisted`、`terrain_persisted`；稀疏 `serialize_ecology()` / `serialize_ecology_only()` 与**严格** `deserialize_ecology()`（拒绝重复格、越界生物量、**既腐化又有植被**）。
- `scripts/world/plant_ecology.gd`：`GENERATOR_VERSION` 1 → 2（物种与适合度表变了，旧生态存档拒绝而不是重新解释）；首次模拟从 `0` 追赶，每 tick 最多 2 片，`backlog` 上报；历史切片在各自时刻结算与建立新苗，追赶期间整块停在游标而非提前跳到 `now`。
- `scripts/world/chunk_streamer.gd`：植物覆盖层挂载与增删计数、`get_plant_at` / `harvest_plant` / `clear_plant` / `plant_cell_anywhere`（跨区块种源）、`plant_memory_code`（迷雾观测快照）、`corrupt_area`（**世界空间**，跨区块、单事务、非驻留区块立刻落盘）、`_is_dirty`（`modified || ecology_dirty`）、LRU 淘汰前的生态暂存、`drain_ecology_at`（有界追赶）。
- `scripts/world/exploration_state.gd`：`STATE_VERSION` 2 → 3，格子记录 8 字段（第 8 字段打包 `species | mature<<4 | corrupted<<5`）；`MIN_STATE_VERSION = 2`，v2 存档迁移到 v3，未来版本拒绝。
- `scripts/world/world_save.gd`：`ecology_version` + `ecology_generator_version` 两个根标记；稀疏记录（`ecology_only`）读回时用生成器重建地形；坏档错误信息分清"缺 payload / payload 非法 / 稀疏却带地形 / 地形通道坏"。
- `scripts/world/fog_controller.gd`：揭示格子时把实时植物观测写进探索记忆；三种刷新路径都重绘。
- `scripts/dev/colony_exploration.gd`：0.25 秒节流、只在 `simulation_delta > 0` 时推进的生态 tick；玩家接口 `plant_info` / `hover_plant_info` / `harvest_plant` / `clear_plant` / `corrupt_tile` / `ecology_report`；测试用 `debug_ecology_drain` 等。
- `scripts/dev/exploration_hud.gd`：标题改为 `SDD-01 Work + Plant Ecology`，新增 `-- Ecology --` 段（光标读数、本会话累计 tick/生长/新苗/腐化清除、上一 tick 详情）。
- `scenes/dev/colony_exploration_test.tscn`：加挂 `PlantLayer`，MVP-01 的图形路径同样能看到植物。

### 按审查意见做的五处改造

| # | 审查要求 | 实现要点 |
|---|---|---|
| 1 | 自然生长 / 种源扩散 / 游标要有独立的轻量持久化 | `ecology_dirty` 与 `modified` 分开；只有生态变化的区块写成**稀疏记录**（`{key, coord, ecology_only, ecology}`，不含地形），读回时地形由生成器重建。路过一片森林不再产生 4 KB 地形记录，但生态变化照样写盘。 |
| 2 | 新区块首次模拟从世界时间基线确定性追赶 | `plant_next_slice == -1` 置 0（不是 `now`）；每 tick 最多 2 片 × 20 秒，欠账用 `backlog` 如实上报，可被后续 tick 补完且不重放。 |
| 3 | 腐化范围支持跨区块边界 | `corrupt_area()` 在世界空间解析每个被覆盖的区块（活动 → LRU → 存档 → 生成），一次事务全部落下、全部标脏，非驻留区块立刻持久化，返回 `chunks` / `chunk_count` / `plants_cleared`。 |
| 4 | 植物最后观察记忆进入 `ExplorationState` 并迁移 | 探索记忆 v3 第 8 字段；`FogController` 写入实时观测；EXPLORED 从记忆读、VISIBLE 读实时；v2 迁移后植物记忆为空。 |
| 5 | 三种植被收敛为一种通用野生植被 | `PlantTypes.WILD = 1` 为唯一物种，`MAX_SPECIES = WILD`；规则代码不看物种 id，配置表保留扩展位。 |

### 复审 6155327410 的两条剩余改造

| # | 复审要求 | 实现要点 |
|---|---|---|
| 1 | 历史扩散追赶要按真实切片时间执行，且与目标 world_time 一致 | `advance_spread()` 在每片开始前 `catch_up(slice_time)`，第 k 片时刻为 `(k+1)×20s`；新苗 `plant_updated` 取该片时刻。有欠账时整块停在游标，欠账清空后才结算到目标时刻；`ChunkStreamer` 不再单独提前 `catch_up(now)`。预算 2 片/tick 与 `backlog` 不变。新增 `history_paths_identical_state`：从 t=0 持续推进到 T=200 对比首次在 T 加载并有界追赶，逐格比较类型/生物量/flags/更新时间/腐化与游标，不用 `signature()` 代替。 |
| 2 | 植物探索记忆要有真实存档往返与槽隔离 | `_test_fog_memory_file_roundtrip()`：A/B 槽同一坐标分别观察成熟植被 / 腐化地面 → `save_slot()` 落盘 → 新 `WorldSave` 实例读回打包植物码（17 / 32）→ `load_slot(A/B)` 恢复 `dim_vegetation_mature` / `dim_corrupted`。v2 迁移与未来版本拒绝测试保留。 |

### 与 Issue 文本的对照

两条曾被列为"差异"的问题都已经消失：物种数量与 Issue 一致（一种），探索记忆也做了带版本迁移的植物快照。

### 关键设计决定

1. **确定性来自整数哈希，不是 RNG**：`hash4(seed, x, y, salt)` + 每次调用新建的 `FastNoiseLite` 实例，因此 worker 线程的生成顺序、区块加载顺序、进程重启都不影响结果。
2. **生长是闭式的**：`catch_up(data, now)` 用每格自己的 `plant_updated` 补齐，卸载/重载不需要中间帧，暂停时按 `simulation_delta > 0` 直接不结算。历史追赶也复用这条闭式规则，逐片推进到各自的模拟时刻。
3. **扩散按固定 20 秒切片，且有界追赶**：一片只采样 24 格（哈希起点 + 步长 29），每块每 tick 最多补 2 片；历史切片用该片时刻建立新苗，欠账清空前不提前生长到 `now`。
4. **腐化是原子事务**：`corrupt_area()` 跨区块一次完成，`dropped: 0`（本切片没有物品交接，见 §7 边界）；此后不生长、不接受新苗、地形 ID 不变。
5. **`modified` 的语义被收紧**：生长与扩散**不**把区块标为已修改，只有采集/清除/腐化才标；生态变化走自己的稀疏通道。这既保住了 MVP-02A 的槽位隔离，又不丢自然生态。
6. **迷雾之下不泄露未来**：`EXPLORED` 只读探索记忆（压暗），`VISIBLE` 才读实时数据。

### 旧存档兼容规则

| 磁盘上的文件 | 行为 |
|---|---|
| 无生态标记（植物层之前的存档，含 v1/v2 根版本） | 接受；每块用 `ChunkGenerator.generate(coord)` 重建基线，`plant_next_slice = 0` 后 `catch_up(存档自己的 world_time)`，结果 `legacy_ecology=true` |
| 有标记且版本一致 | 每个被持久化的区块必须带可解码 `ecology` payload；稀疏记录必须不带地形 |
| 标记版本不一致 / 有标记却缺 generator 版本 / 老根版本却带标记 | 拒绝，错误信息说明原因 |
| 探索记忆 v2 | 读入并迁移到 v3，植物快照为空（不凭空捏造记忆） |

### 测试与结果（全部 Godot 4.7.2 实跑）

| 套件 | 命令要点 | 结果 |
|---|---|---|
| 生态 full | `plant_ecology_test.tscn --uf-eco-mode=full` | `103/103` |
| 生态 legacy | `--uf-eco-mode=legacy --uf-save-slot=eco_legacy --uf-autoload-save` | `12/12` |
| 生态 broken | `--uf-eco-mode=broken --uf-save-slot=eco_broken --uf-autoload-save` | `8/8` |
| 生态 shot | `--uf-eco-mode=shot --uf-eco-shot-prefix=<evidence>/eco_` | `7/7` |
| SDD-01（5 套） | full / verify / broken / dup / shot | `75/75`、`5/5`、`4/4`、`2/2`、`7/7` |
| MVP-01 | `colony_exploration_test.tscn --uf-mvp-auto` | `31 checks` |
| SimulationClock | `simulation_clock_test.tscn --uf-clock-mode=full` | `27/27` |
| Navigation | `navigation_test.tscn` | `31/31` |
| MVP-02A 持久化 | `persistence_test.tscn --uf-persist-mode=full` | `178/178` |
| MVP-02B 矿循环 | `ore_loop_test.tscn --uf-ore-mode=full` | `150/150` |
| MVP-02C-A 研究 | `building_research_test.tscn --uf-02c-mode=full` | `166/166` |

**806 条断言全部通过（以 `2326361` 重新执行全部 15 套）。** 精确命令、`exit=` 行、逐项检查见 `docs/technical/evidence/issue-21/RUN_HEAD.md` 与同目录日志。

### 证据

- `docs/technical/evidence/issue-21/RUN_HEAD.md`：命令、结果、"审查五条 + 复审两条 → 检查"对照、stderr 说明、复现注意事项
- `eco_full.json` / `eco_legacy.json` / `eco_broken.json` / `eco_shot.json`：机器可读报告
- `eco_plants.png`（成熟野生植被，HUD `wild vegetation 24/24 mature`）、`eco_harvested.png`（同格变幼株）、`eco_corrupted.png`（腐化地无植被，HUD `Corruption cleared: 12`）
- 各套件 `*.stdout.log` / `*.stderr.log`
- 技术说明：`docs/technical/issue-21-plant-ecology.md`

### 本轮回归抓到并修掉的问题

1. **稀疏记录会把已写入的地形改动静默丢弃**（`mvp02a t12_old_slot_reloads`）：`modified` 在成功写盘后被清空，第二次存档把"已编辑但看起来干净"的区块降级成无地形记录。新增 `terrain_persisted` 位，带过地形的区块永远按完整记录写；单测 `edited_chunk_is_not_downgraded` 锁死。
2. **槽位隔离断言的表述过时**（`t11_a_file_only_own_chunk`）：稀疏生态记录本来就会为"只是路过"的区块留下条目。断言改成真正的不变量——只有自己那个区块带地形，其余都是稀疏记录，读对方区块得到自己的确定性基线。
3. **探索记忆 schema 断言过期**（`mvp02b` 6 项、`mvp02c_a` 1 项）：从 v2/7 字段改成 v3/8 字段，未来版本从 3 改成 4，并补上"7 字段冒充 v3 必须拒绝"和"v2 仍可迁移"。
4. **槽位隔离读数偶发漂移**（`isolation_slot_b_state 3.07 vs 3.00`）：`start_new_world` 会 reset 时钟；现在每次 `load_slot` 后立刻暂停再等帧。
5. **腐化截图的 HUD 读数与画面不对应**：`warp_mouse` 在窗口失焦时不生效，光标可能停在别的格子上。现在明确写成 best effort，并且**没有任何断言/结论依赖光标读数**；腐化证据是 `shot_corruption_drawn` + `Corruption cleared` 计数。

### 与 Issue 验收条件的对照

| # | 验收条件 | 覆盖的检查 |
|---|---|---|
| 1 | 相同 Seed/版本/坐标得到相同分布，与生成顺序无关 | `gen_same_chunk_twice`、`gen_order_independent` |
| 2 | 植物不改动地形 hash 与矿物结果 | `corruption_does_not_touch_terrain`、`legacy_terrain_and_ore_preserved` |
| 3 | 只有适生地形能长植物；海洋/海滩/石地/雪地没有首版植被；只有一种通用植被 | `baseline_plants_on_suitable_terrain`、`barren_terrain_stays_bare`、`single_generic_species` |
| 4 | 采集减少生物量、保留根系、按时间恢复且不超上限 | `harvest_reduces_biomass`、`harvest_keeps_roots_and_patch`、`harvest_regrows_over_time`、`growth_capped_at_max` |
| 5 | 连根清除后原格不自行恢复 | `uproot_removes_patch`、`uprooted_does_not_regrow` |
| 6 | 只有附近成熟同类植株 + 适宜空地才产生幼苗；跨区块边界正确 | `establish_requires_source`、`establish_respects_seed_range`、`advance_spread_creates_seedlings`、`cross_chunk_source_accepted`、`cross_chunk_source_requires_provider`、`cross_chunk_source_is_deterministic` |
| 7 | 腐化立即清空植物/幼苗/根系，之后不再进入；可跨区块 | `corruption_clears_plant_atomically`、`corruption_blocks_growth`、`corrupted_cell_refuses_germination`、`live_invariant_no_plant_on_corruption`、`_test_corruption_area`（内部/四边/四角/未加载区块 + 全部写盘） |
| 8 | 暂停不变化，恢复后继续；新区块从世界时间基线追赶而不是跳到当前时间，历史切片按真实时间执行 | `paused_clock_stops_growth`、`spread_origin_catch_up`、`spread_is_bounded_per_tick`、`spread_backlog_drains`、`spread_slices_not_replayed`、`history_paths_identical_state`、`history_seedling_stamped_at_slice_time` |
| 9 | 卸载/重载、缓存淘汰、读档、槽切换后状态一致；自然生态也要活下来 | `fixture_chunk_unloaded`、`unloaded_chunk_staged`、`unload_reload_preserves_state`、`natural_seedling_survives_cold_start`、`natural_cursor_survives_cold_start`、`isolation_slot_a_state` / `isolation_slot_b_state` |
| 10 | 三态迷雾不泄露植物信息，且"看过的植物"在重启后仍在、跟随存档槽 | `fog_visible_draws_plant`、`fog_explored_shows_dimmed_memory`、`fog_hidden_memory_not_refreshed`、`fog_visible_refreshes_from_live`、`fog_unexplored_draws_nothing`、`fog_remembered_plant_restored`、`fog_remembered_plant_follows_slot`、`fog_file_a_written`、`fog_file_a_cold_read`、`fog_file_b_written`、`fog_file_reload_a_explored`、`fog_file_reload_b_explored`、`fog_file_b_cold_read_matches_live` |
| 11 | 旧 v3 存档迁移后建筑/矿物/地面堆/探索记忆/world_time 不变，旧区块有确定性基线 | `legacy_load_ok`、`legacy_world_time_preserved`、`legacy_ecology_rebuilt`、`legacy_plants_caught_up`、`legacy_terrain_and_ore_preserved`、`legacy_v2_loads`、`sparse_record_rebuilds_terrain` |
| 12 | Godot 4.7.2 实跑 + JSON 报告 + 截图 | 本目录全部日志/JSON/PNG |
| 13 | 原有回归全部通过 | 见上表 11 套回归 |

### 未解决 / 明确不做

1. **没有采集产出**：`harvest` 只扣生物量，掉落固定为 0；物品交接属 SDD-02。
2. **腐化场是原型**（噪声 + 距原点渐变，120 格内干净），真实腐化来源归 SDD-06；届时替换数据来源，不改植物规则。
3. **扩散的采样窗口仍是每区块 24 格**：种源可以跨边界，但一次切片只挑当前区块内的目标格，因此"每区块每秒新苗数"与面积无关。
4. **存档会略微变大**：路过的区块会留下一条只有生态 payload 的稀疏记录（几百字节），比完整记录小两个数量级，但不再是零。
5. **无性能基线**：单块 1024 格闭式结算在测试中不是瓶颈，但没有专门的帧时间测量。
6. **分布算法版本升到 2**，上一版（三物种）写出的生态存档会被拒绝而不是重新解释——格 id 的含义已经变了。
7. 与本次改动无关但仓库里已存在：`scripts/world/power_grid.gd` 调用 `BuildingTypes.power_supply/power_demand/is_power_conduit`，这三个方法不存在，该脚本无法解析（`main` 上同样如此，未触碰）。

### 审查者注意

- 生态四套用**窗口模式**跑（`shot` 必须真实渲染；`--headless` 跑 full 会挂在 HUD 路径上）。
- `legacy` / `broken` 必须带 `--uf-save-slot` + `--uf-autoload-save`，且**顺序必须是 full → legacy → broken**（full 写 fixture，legacy 会重存自己的槽位）。
- 生态槽位在 `%APPDATA%/Godot/app_userdata/Maaack's Game Template/saves/eco_*` 下，可安全删除，`full` 会重建。
- 截图里 HUD 的 `Plant under cursor` 取决于 OS 光标位置，窗口失焦时不会跟随；这不是断言，也不作为证据。
