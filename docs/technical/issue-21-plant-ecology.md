# Issue #21：植物生态原型（数据 + 可玩循环）

**Issue：** [#21](https://github.com/Love-DC/Unbroken-Frontier/issues/21)（自然资源生态实施切片）  
**上游设计：** [natural-resource-ecology-v1.md](../game-design/natural-resource-ecology-v1.md)（Issue #20）、[整体游戏设计基线 v1.0](../game-design/decisions/overall-game-design-v1.md)  
**分支：** `feat/issue-21-plant-ecology` → `main`  
**基线：** `main` @ `fa64a90`  
**证据目录：** [evidence/issue-21](evidence/issue-21/)（`RUN_HEAD.md` 记录精确命令与逐项结果）

---

## 1. 范围

本次只做设计文档 §8 的前两步：**植物数据与更新底座 + 植物可玩循环**。

做：

- 植物状态通道（物种 / 生物量 / 根系标记 / 时间戳 / 扩散游标）、腐化通道；
- 确定性基线分布、根系驱动的再生、成熟种源向邻近空地扩散（**可跨区块边界**）、采集与连根清除、腐化地形清除植被（**可跨区块边界**）；
- 自然生长 / 种源扩散 / 扩散游标的**轻量持久化**（稀疏记录，不复制地形）；
- 植物最后观察记忆进入 `ExplorationState` 并完成版本迁移；
- 区块卸载/重载、旧存档兼容、战争迷雾约束；
- 玩家可玩的采集/清除入口与 HUD 读数。

不做（明确留给后续任务）：动物与成对繁殖、复杂生态链、物品掉落与物流（SDD-02 负责采集产出的去向）、真正的腐化系统（SDD-06 负责腐化场本身）。

**物种数量：一种。** Issue #21 写的是"首版只实现一种通用野生植被类型"，本实现严格对齐：`PlantTypes.WILD = 1` 是唯一物种，`MAX_SPECIES = WILD`。所有规则（生长、扩散、腐化、渲染）都不看物种 id，配置仍然以"表"的形式组织——新增物种只需要往 `table()` 里加一项并同步图集，不需要动规则代码。

## 2. 数据通道

植物状态与地形、地表矿一样，是**独立通道**，不用地形 ID 或矿石 ID 复用（对应差距矩阵 SDD-00 第 4 条）：

| 通道 | 类型 | 含义 |
|---|---|---|
| `plant_type` | `PackedByteArray` | 物种（`0` 无 / `1` 野生植被） |
| `plant_biomass` | `PackedFloat32Array` | 当前生物量；"成熟"由生物量推导，不单独存 |
| `plant_flags` | `PackedByteArray` | bit0 = 有根（`FLAG_ROOTS`） |
| `plant_updated` | `PackedFloat32Array` | 上次结算的 `world_time` |
| `plant_next_slice` | `float` | 下一次扩散切片时间；`-1` 表示"从未模拟过" |
| `corruption` | `PackedByteArray` | 该格是否腐化 |

三个脏标记，语义严格分开（这是审查意见 1 的落点）：

| 标记 | 含义 | 谁置位 |
|---|---|---|
| `modified` | 地形/矿石/地面堆与基线不同，**必须整条记录**写盘 | 采集、连根清除、腐化、`set_tile` 等玩家操作 |
| `ecology_dirty` | 生态通道与基线不同（自然生长、扩散、游标推进） | `catch_up` / `advance_spread` / `try_establish` |
| `ecology_only_persisted` | 该区块的生态已经以"无地形"的稀疏记录写过盘 | 存档器写完后 |

一条硬不变量：**腐化格永远没有植物**。`fill_chunk()`、`catch_up()`、`try_establish()`、`deserialize_ecology()` 四处都独立执行它，读档时若出现"既腐化又有植物"的格子直接拒绝整份存档（`broken_corrupted_plant_rejected`）。

## 3. 确定性基线分布

`PlantEcology.fill_chunk()` 在 `ChunkGenerator.generate()` 里紧随地形与地表矿之后调用，只写植物/腐化通道，不动地形：

- 适合度表在 `plant_types.gd`：**只有草地与森林能长植物**；海洋、海滩、石地、雪地一律不长（Issue #21 验收 3，`barren_terrain_stays_bare`）；
- 低频噪声决定"哪里成片有植被"，逐格整数哈希决定"长多密"，物种恒为 `WILD`；
- 基线生物量取物种上限的 80%–100%，**不低于成熟阈值**——初始世界是已建立的植被，不是一片幼苗；
- 所有随机都来自 `hash4(seed, x, y, salt)` 的整数哈希，不用全局 RNG、不用相机状态、不依赖区块加载顺序；噪声实例在函数内新建，避免 worker 线程共享。

对应检查：`gen_same_chunk_twice`、`gen_order_independent`、`baseline_has_plants_near_origin`、`baseline_plants_on_suitable_terrain`、`barren_terrain_stays_bare`、`single_generic_species`。

## 4. 生长：根系 + 闭式结算

`catch_up(data, now)` 把整块推进到 `now`：

- 有根（`FLAG_ROOTS`）→ 按 `regrow_rate * elapsed` 恢复，封顶物种上限；无根 → 永不恢复（连根清除后彻底消失，`uprooted_does_not_regrow`）；
- 闭式而非逐帧：区块卸载、离开、再回来时按各自的 `plant_updated` 补齐，不需要中间帧；
- 暂停帧不结算：调用方只在 `simulation_delta > 0` 时 tick，`paused_clock_stops_growth` 直接验证暂停期间生物量不变；
- 腐化格若仍是植物，就地清掉（手工改档的修复路径）。

自然生长只置 `ecology_dirty`，**不置 `modified`**：玩家路过一片森林不应该让每个区块变成存档候选（这正是 MVP-02A 槽位隔离被破坏的原因），但生态变化本身仍然会被持久化（第 10 节）。

## 5. 扩散：固定切片 + 有界追赶

扩散不是每帧遍历整块：

- 切片索引 = `floor(time / SPREAD_INTERVAL)`（20 秒），结果只由 `(状态, 切片索引)` 决定；
- 一个生态 tick（0.25 秒一次）每块最多补 `MAX_SPREAD_SLICES_PER_TICK = 2` 个切片，欠账以 `backlog` 上报而不是静默丢弃；
- 每片只采样 24 格：由 `hash4(seed, chunk, slice)` 选起点，固定步长 29 走遍不同格，因此森林和荒漠的单片成本一样；
- 建立条件依次是：目标格未腐化 → 空闲 → 地形适合 → 范围内存在成熟种源 → germination 掷骰成功；成功后写入幼苗生物量。

**第一次模拟不跳到当前时刻（审查意见 2）。** `plant_next_slice == -1` 表示"从未模拟过"。新区块被第一次 tick 时，游标被置为 **`0.0`**（世界时间基线）而不是 `now`，然后按上面的预算逐片追赶：一个 200 秒的存档里，新区块要补 10 片，每 tick 最多 2 片，`backlog` 把余量如实报出来。因此"世界已经演化了多久"决定"新进入模拟范围的区块要补多少历史"，而不是"玩家一到就凭空出现一片长成的植物"。对应检查：

| 检查 | 断言 |
|---|---|
| `spread_origin_catch_up` | 首次 tick 后游标为 20 秒（从 0 起算的第 1 片），不是 `now` |
| `spread_is_bounded_per_tick` | 一次 tick 最多补 2 片，剩下的以 `backlog = 8` 上报 |
| `spread_backlog_drains` | 反复 tick 可把 10 片全部补完（`drained == 10`），且不重复 |
| `spread_slices_not_replayed` | 补齐后再跑一次不产生新苗 |
| `spread_time_independent` | 同一份状态无论分几次 tick，结果一致 |

**历史切片按真实时间执行（复审 6155327410 意见 1）。** 只把游标从 0 推到目标时刻还不够：第 k 片在 `t=(k+1)×20s` 执行，新苗的 `plant_updated` 必须是该切片时刻，而且后续切片要看到此前切片已经长成的植株。现在 `advance_spread()` 自己负责生长：每片开始前把整块结算到该片时刻再掷骰；存在欠账时整块停在游标时刻（不提前长到 `now`），欠账清空后才结算到目标世界时间。`ChunkStreamer` 不再单独提前调用 `catch_up(now)`，否则补算中的历史切片会看到"未来"的植物。预算仍是每 tick 2 片，`backlog` 不变。

`history_paths_identical_state` 做真正的确定性对照：路径 A 从 t=0 起按 20 秒边界持续推进到 T=200；路径 B 让同一区块首次在 T=200 加载，用同一个有界 helper 排空 backlog。逐格比较 `plant_type` / `plant_biomass` / `plant_flags` / `plant_updated` / `corruption`，另比 `plant_next_slice`；不用 `signature()` 代替，因为它不包含更新时间和游标。`history_seedling_stamped_at_slice_time` 确认历史切片产生的幼苗既有早于 T 的时间戳，也已经长过幼苗初始生物量。

**跨区块边界：** 生态邻域是世界空间的，不是"区块形状"的。目标格在区块边缘时，边界外一格的成熟植株同样是合法种源，因此 `try_establish` / `_nearest_mature_source` 接受一个可选的 `provider`，由 `ChunkStreamer.plant_cell_anywhere()` 实现：先查活动区块，再查 LRU 缓存，再查存档里被修改过的记录，最后按确定性基线**只算这一格**（`tile_id_at_world` + 基线物种 + 同一条生物量掷骰），而不是生成整个邻居区块。四种来源对未改动区块给出的答案完全一致（`cross_chunk_source_accepted`、`cross_chunk_source_requires_provider`、`cross_chunk_source_is_deterministic`、`provider_matches_generation`、`provider_matches_live_chunk`）。

## 6. 采集与清除

- `harvest_plant()`：按请求量扣减生物量，保留根系与物种（`plant_updated = now`），所以会重新长回来（`harvest_regrows_over_time`、`growth_capped_at_max`）；
- `clear_plant()`：清除根系，该格永久为空（`uproot_removes_patch`、`uprooted_does_not_regrow`）；
- 两者都通过 `ChunkStreamer` 走"活动区块"访问，未加载的区块返回 `available: false`——**"没加载"不等于"没有植物"**，避免玩家在远处点到不存在的东西；
- 两者都是玩家操作，置 `modified` 与 `ecology_dirty`，因此一定写盘。

## 7. 腐化地形（可跨区块）

`corrupt_area(world_tile, radius)` 是**世界空间**的原子事务（审查意见 3）：

1. 按半径圈出所有被覆盖的格子，按区块分组；
2. 每个区块用 `_resolve_chunk_data()` 解析：活动区块 → LRU 缓存 → 存档 session → `ChunkGenerator.generate()`（最后一档意味着腐化可以把一个从未加载过的区块拉进来，结果与之后真正加载它时逐位一致）；
3. 在同一次调用里对所有区块落腐化、清植物，统计 `plants_cleared` / `biomass_lost`；
4. 非驻留区块立刻 `_persist_ecology_chunk()` 写盘，驻留区块置 `modified + ecology_dirty`，随后重绘受影响格。

返回 `{"ok", "cells", "plants_cleared", "biomass_lost", "dropped": 0, "chunks", "chunk_count"}`。`dropped` 恒为 0：本切片没有物品交接（§7 边界），掉落属于 SDD-02。

腐化后：不再生长（`corruption_blocks_growth`）、拒绝新种子落地（`corrupted_cell_refuses_germination`）、地形 ID 不变（`corruption_does_not_touch_terrain`）。

跨区块覆盖由 `_test_corruption_area` 直测：区块内部、四条边、四个角、以及**一个未被加载的区块**各一次，每次都断言（a）范围内每一格都腐化、（b）范围内没有一格还有植物、（c）所有受影响区块都被标脏、（d）非驻留区块的记录已经写进存档（`corruption_persisted_in_every_chunk`）。

本切片里的腐化场是**原型**：噪声 + 距原点渐变（120 格内干净，之后阈值从 0.93 线性降到 0.30），目的是让"腐化无植物"这条规则在真实地形上跑到。真正的腐化来源归 SDD-06，届时替换的是数据来源，不是植物规则。

## 8. 区块卸载 / 重载

- 生态状态存在 `ChunkData` 里，和地形一起随区块走；
- `update_ecology()` 只模拟**活动**区块，每次轮转 2 个，避免一帧扫全图；
- 卸载本身不写盘、不重置：重载走的是同一份 `ChunkData`（缓存）或磁盘记录，`plant_updated`/`plant_next_slice`/根系标记都随记录保存；
- **LRU 淘汰时**，若该区块只有生态变化（`ecology_dirty` 且未 `modified`），淘汰前用稀疏记录写盘（`eviction_stats()` 里的 `evicted_ecology_staged` 可见），因此"路过就被挤出缓存"不会丢掉扩散结果；
- 证据：`fixture_chunk_unloaded`（相机移开 320 格，确认区块确实离开活动集）、`unloaded_chunk_staged`、`unload_reload_preserves_state`（重载后物种与生物量逐位一致）、`natural_seedling_survives_cold_start`、`natural_cursor_survives_cold_start`。

## 9. 战争迷雾

渲染层 `plant_view.gd` 是 `TileMapLayer`，只按迷雾状态作画：

| 状态 | 画什么 |
|---|---|
| UNEXPLORED | 什么都不画 |
| EXPLORED | 读 `ExplorationState` 里**持久化的植物快照**，压暗绘制 |
| VISIBLE | 读实时 `ChunkData` |

关键点是 EXPLORED 不读实时数据：植物在玩家离开后会继续生长，但玩家看不到，也不应该看到。`fog_hidden_memory_not_refreshed` 验证这一点——记忆里的生物量保持旧值，回来后 `fog_visible_refreshes_from_live` 才会更新。

**植物记忆进入探索记忆（审查意见 4）。** 之前 EXPLORED 用的是 `PlantView` 自己的字典，进程重启即清空。现在：

- `ExplorationState.STATE_VERSION` 2 → 3，每个格子从 7 字段扩到 8 字段，第 8 字段是一个打包整数：`species & 0x0F`、`0x10` = 成熟、`0x20` = 腐化；
- `mark_visible(tile, terrain, ore, plant_code)` 由 `FogController` 在揭示格子时传入实时观测（`ChunkStreamer.plant_memory_code()`）；
- `MIN_STATE_VERSION = 2`：v2 存档照常读入并在内存里迁移（植物快照全部为 0），v1 仍走原有的 v1→v3 迁移；未来版本（4）拒绝；
- 因此"看过但当前不可见"的植物在冷启动后依然是暗色图块，且**跟着存档槽走**——`fog_remembered_plant_restored`（重载后渲染仍是 `dim_vegetation_mature`）、`fog_remembered_plant_follows_slot`（A 槽看过成熟株、B 槽没看过，切回 B 不出现）、`fog_v2_payload_has_no_plants`（v2 迁移后植物记忆为空，不会凭空捏造）。

**文件级往返（复审 6155327410 意见 2）。** 上面的检查只把手工 payload 交给 `apply_exploration()`，不能证明落盘与槽隔离。`_test_fog_memory_file_roundtrip()` 改走真实路径：让迷雾在 A 槽观察同一坐标上的成熟野生植株、在 B 槽观察腐化地面，`save_slot()` 分别写盘；新的 `WorldSave` 实例从文件读回 payload 并核对打包的植物码（17 / 32）；再 `load_slot(A)` / `load_slot(B)`，核对 EXPLORED 图块分别恢复成 `dim_vegetation_mature` / `dim_corrupted`，且当前记忆码与 B 槽文件一致。对应检查：`fog_file_a_written`、`fog_file_a_cold_read`、`fog_file_b_written`、`fog_file_slots_have_different_memory`、`fog_file_reload_a_explored`、`fog_file_reload_b_explored`、`fog_file_b_cold_read_matches_live`。v2 → v3 迁移与未来版本拒绝检查保持原样。

植株精灵是程序化生成的像素图：幼株 / 成熟 / 腐化地面三档图块，另有压暗副本，成熟株比幼株明显大，用来直接读出"这块被采过"。

## 10. 持久化：三种记录

存档根版本仍是 3，新增两个根标记：`ecology_version`（payload schema，当前 1）与 `ecology_generator_version`（分布算法，当前 2）。

每个被持久化的区块有三种落盘形态：

| 形态 | 何时使用 | 内容 |
|---|---|---|
| 完整记录 | 区块有地形/矿石改动 | 地形四通道 + 生态 payload + `modified: true` |
| 稀疏记录 | 区块只有生态变化（自然生长 / 扩散 / 游标） | `{key, coord, ecology_only: true, ecology, modified: false}`，**没有地形** |
| 不写 | 两者都没有 | — |

读稀疏记录时用 `ChunkGenerator.generate(coord)` 重建地形，再用 `deserialize_ecology()` 覆盖生态通道——地形是坐标的纯函数，所以"不存地形"不丢信息。`WorldSave` 会拒绝"声称稀疏却带了地形"的记录（`broken_sparse_with_terrain_rejected`）和"没有 payload 的稀疏记录"（`broken_sparse_payload_rejected`）。

**一个必须防住的坑：**`modified` 在一次成功写盘后会被清掉，如果只看 `modified`，同一个已编辑区块的**第二次**存档就会被降级成"无地形"的稀疏记录，磁盘上的改动悄悄消失（MVP-02A 的回滚测试正是这么抓到它的，`t12_old_slot_reloads`）。因此 `ChunkData` 多了 `terrain_persisted`：只要这个区块曾经带地形写过盘，之后永远按完整记录写。对应回归 `edited_chunk_is_not_downgraded` / `ambient_chunk_stays_sparse`。

`world_save.gd` 的四条路径：

| 磁盘上的文件 | 行为 |
|---|---|
| 无标记（植物层之前写的，含 v1/v2 老根版本） | 接受；每块按 `ChunkGenerator.generate(coord)` 重建基线，`plant_next_slice = 0` 后 `catch_up(存档的 world_time)` 补到存档时刻 |
| 有标记且版本一致 | 每个被修改的区块必须带可解码 `ecology` payload，缺一个就整份拒绝 |
| 生态 schema / generator 版本不匹配、有标记却缺少 generator 版本 | 拒绝并说明原因（"不能悄悄改变已存在的世界"） |
| 根版本低于 3 却带生态标记 | 拒绝（老格式不可能有生态数据） |

`legacy_ecology` 字段把"这是重建出来的"告诉调用方，重存后文件就带完整标记。对应 `legacy_*` 12 项与 `broken_*` 8 项检查。

**槽位隔离：**生态记录跟着存档槽走。`_test_slot_isolation` 让 A 槽在同一个坐标放一株满生物量植株、B 槽放一株幼苗，A→B→A 之后两槽各自恢复自己的值（`isolation_slot_a_state` / `isolation_slot_b_state`）。

## 11. 玩家循环

`colony_exploration.gd` 暴露的接口（HUD 与测试共用）：

| 接口 | 用途 |
|---|---|
| `plant_info(tile)` / `hover_plant_info()` | 光标下的植物或腐化地读数 |
| `harvest_plant(tile, amount)` | 采集（保留根） |
| `clear_plant(tile)` | 连根清除 |
| `corrupt_tile(tile, radius)` | 原型腐化，用于验证"腐化清除植被" |
| `ecology_report()` / `plant_view_stats()` | 本 tick 的统计与渲染计数 |
| `debug_ecology_drain(seconds)` | 测试/证据用：按有界预算把扩散欠账补完 |

HUD 新增 `-- Ecology --` 段：光标读数、本会话累计的 tick / 生长 / 新苗 / 腐化清除数、上一 tick 的区块数、生长数、新苗数、欠账。

## 12. 测试与证据

四个模式，全部真机 Godot 4.7.2 运行（命令与逐项结果见 `evidence/issue-21/RUN_HEAD.md`）：

| 模式 | 内容 | 结果 |
|---|---|---|
| `full` | 生成确定性（含"贫瘠地形不长植物"、单物种）、生长/采集/清除、扩散（原点追赶 + 有界欠账 + 跨区块种源 + **历史时间确定性对照**）、**跨区块腐化**、持久化（完整/稀疏/自然生态冷启动/槽位隔离）、**探索记忆的文件级往返与槽位隔离**、迷雾三态、不变量 | 103/103 |
| `legacy` | 无标记的旧存档（v3 与 v2 根版本）冷启动重建基线并补齐到存档时刻；稀疏记录读回；原有地形与矿石/地面堆通道逐字节不变 | 12/12 |
| `broken` | 坏档必须被拒绝：缺 ecology payload、既腐化又植被、未来 schema 版本、缺 generator 版本、稀疏记录带地形/缺 payload | 8/8 |
| `shot` | 图形证据：成熟野生植被 → 采集后幼株 → 腐化地面无植被 | 7/7 |

截图：`eco_plants.png`（HUD `Plant under cursor: wild vegetation 24/24 mature`）、`eco_harvested.png`（同格变幼株）、`eco_corrupted.png`（深色腐化块，无植被；HUD `Corruption cleared: 12`）。

回归：SDD-01 五套、MVP-01、SimulationClock、Navigation、MVP-02A / 02B / 02C-A 全部重跑，结果记录在同一份 `RUN_HEAD.md`。

## 13. 已知限制

1. **没有采集产出**。`harvest` 只改生物量，掉落数量固定为 0，物品交接属于 SDD-02；这是设计文档 §7 划的边界，不是遗漏。
2. **腐化场是原型**。噪声 + 距离渐变只用来驱动植物规则，SDD-06 会替换它。
3. **扩散的采样窗口是每区块 24 格**：种源可以跨边界（§5），但一次切片只挑当前区块内的目标格，所以"每区块每秒新苗数"与面积无关。要按面积平均需要改采样策略，规则不变。
4. **生态 tick 有预算**。每次只轮转 2 个区块，远大于活动集的欠账会持续累积（`backlog` 会显示），当前原型下尚未观察到实际积压。
5. **未做性能剖析**。单块 1024 格的闭式结算在测试里没有成为瓶颈，但没有专门的帧时间基线。
6. **生态记录会让存档变大**。一个"路过"的区块会留下一条只有生态 payload 的稀疏记录（几百字节量级），比完整记录小两个数量级，但不再是"零"。若以后要做存档压缩，这里是明确的目标。
7. **分布算法版本已升到 2**，因此上一版（三物种）写出的生态存档会被拒绝而不是重新解释——三物种的格 id 与单物种不再指同一件事。
