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

- 植物状态通道（物种 / 生物量 / 根系标记 / 时间戳）、腐化通道；
- 确定性基线分布、根系驱动的再生、成熟种源向邻近空地扩散、采集与连根清除、腐化地形清除植被；
- 区块卸载/重载不丢状态、旧存档兼容、战争迷雾约束；
- 玩家可玩的采集/清除入口与 HUD 读数。

不做（明确留给后续任务）：动物与成对繁殖、复杂生态链、物品掉落与物流（SDD-02 负责采集产出的去向）、真正的腐化系统（SDD-06 负责腐化场本身）。

**与 Issue 文本的一处偏差：** Issue #21 写的是"首版只实现一种通用野生植被类型"，本实现有三种（草 / 灌木 / 树）。差别只在 `plant_types.gd` 的一张参数表：规则、通道、扩散与渲染逻辑都不区分物种，三种类型的作用是让"地形适合度""种子半径""成熟阈值"这些参数被实测区分开（例如树的种子半径 3、草 2）。如果评审要求严格对齐单一类型，把表中两项删掉并同步 `plant_view.gd` 的图集即可，不需要改规则。

## 2. 数据通道

植物状态与地形、地表矿一样，是**独立通道**，不用地形 ID 或矿石 ID 复用（对应差距矩阵 SDD-00 第 4 条）：

| 通道 | 类型 | 含义 |
|---|---|---|
| `plant_type` | `PackedByteArray` | 物种（0 无 / 1 草 / 2 灌木 / 3 树） |
| `plant_biomass` | `PackedFloat32Array` | 当前生物量；"成熟"由生物量推导，不单独存 |
| `plant_flags` | `PackedByteArray` | bit0 = 有根（`FLAG_ROOTS`） |
| `plant_updated` | `PackedFloat32Array` | 上次结算的 `world_time` |
| `plant_next_slice` | `float` | 下一次扩散切片时间；`-1` 表示"从未模拟过" |
| `corruption` | `PackedByteArray` | 该格是否腐化 |

一条硬不变量：**腐化格永远没有植物**。`fill_chunk()`、`catch_up()`、`try_establish()`、`deserialize_ecology()` 四处都独立执行它，读档时若出现"既腐化又有植物"的格子直接拒绝整份存档（`broken_corrupted_plant_rejected`）。

## 3. 确定性基线分布

`PlantEcology.fill_chunk()` 在 `ChunkGenerator.generate()` 里紧随地形与地表矿之后调用，只写植物/腐化通道，不动地形：

- 适合度表在 `plant_types.gd`：**只有草地与森林能长植物**；海洋、海滩、石地、雪地一律不长（Issue #21 验收 3，`barren_terrain_stays_bare`）；
- 低频噪声决定"哪里成片有植被"，逐格整数哈希决定"长什么"；
- 基线生物量取物种上限的 80%–100%，**不低于成熟阈值**——初始世界是已建立的植被，不是一片幼苗；
- 所有随机都来自 `hash4(seed, x, y, salt)` 的整数哈希，不用全局 RNG、不用相机状态、不依赖区块加载顺序；噪声实例在函数内新建，避免 worker 线程共享。

对应检查：`gen_same_chunk_twice`、`gen_order_independent`、`baseline_has_plants_near_origin`、`baseline_plants_on_suitable_terrain`。

## 4. 生长：根系 + 闭式结算

`catch_up(data, now)` 把整块推进到 `now`：

- 有根（`FLAG_ROOTS`）→ 按 `regrow_rate * elapsed` 恢复，封顶物种上限；无根 → 永不恢复（连根清除后彻底消失，`uprooted_does_not_regrow`）；
- 闭式而非逐帧：区块卸载、离开、再回来时按各自的 `plant_updated` 补齐，不需要中间帧；
- 暂停帧不结算：调用方只在 `simulation_delta > 0` 时 tick，`paused_clock_stops_growth` 直接验证暂停期间生物量不变；
- 腐化格若仍是植物，就地清掉（手工改档的修复路径）。

## 5. 扩散：固定切片 + 有界采样

扩散不是每帧遍历整块：

- 切片索引 = `floor(time / SPREAD_INTERVAL)`（20 秒），结果只由 `(状态, 切片索引)` 决定；
- 一个生态 tick（0.25 秒一次）每块最多补 2 个切片，欠账以 `backlog` 上报而不是静默丢弃；
- 每片只采样 24 格：由 `hash4(seed, chunk, slice)` 选起点，固定步长 29 走遍不同格，因此森林和荒漠的单片成本一样；
- 建立条件依次是：目标格未腐化 → 空闲 → 地形适合 → 范围内存在成熟种源 →  germination 掷骰成功；成功后写入幼苗生物量。

**跨区块边界：** 生态邻域是世界空间的 3×3 格，不是"区块形状"的。目标格在区块边缘时，边界外一格的成熟植株同样是合法种源，因此 `try_establish` / `_nearest_mature_source` 接受一个可选的 `provider`，由 `ChunkStreamer.plant_cell_anywhere()` 实现：先查活动区块，再查 LRU 缓存，再查存档里被修改过的记录，最后按确定性基线**只算这一格**（`tile_id_at_world` + `baseline_species_at` + 同一条生物量掷骰），而不是生成整个邻居区块。三种来源对未改动区块给出的答案完全一致，所以"谁加载了、按什么顺序加载"不会改变扩散结果（`cross_chunk_source_is_deterministic`、`provider_matches_generation`、`provider_matches_live_chunk`）。

一个刻意的设计决定：区块**第一次**被模拟时只把 `plant_next_slice` 设为 `now`，不回放历史切片。否则玩家一到达就会凭空冒出一片"本来就应该长了很多年"的植物。对应 `spread_slices_not_replayed`：先欠 3 片、补齐后再跑一次不产生任何新苗。

## 6. 采集与清除

- `harvest_plant()`：按请求量扣减生物量，保留根系与物种（`plant_updated = now`），所以会重新长回来（`harvest_regrows_over_time`、`growth_capped_at_max`）；
- `clear_plant()`：清除根系，该格永久为空（`uproot_removes_patch`、`uprooted_does_not_regrow`）；
- 两者都通过 `ChunkStreamer` 走"活动区块"访问，未加载的区块返回 `available: false`——**"没加载"不等于"没有植物"**，避免玩家在远处点到不存在的东西。

## 7. 腐化地形

`corrupt_area()` 一次事务内完成：标记 `corruption` → 清空该格植物 → 返回 `plants_cleared`。腐化后：

- 不再生长（`corruption_blocks_growth`）；
- 拒绝新种子落地（`corrupted_cell_refuses_germination`）；
- 地形 ID 不变（`corruption_does_not_touch_terrain`）——腐化只叠加在独立通道上。

本切片里的腐化场是**原型**：噪声 + 距原点渐变（120 格内干净，之后阈值从 0.93 线性降到 0.30），目的是让"腐化无植物"这条规则在真实地形上跑到。真正的腐化来源归 SDD-06，届时替换的是数据来源，不是植物规则。

## 8. 区块卸载 / 重载

- 生态状态存在 `ChunkData` 里，和地形一起随区块走；
- `update_ecology()` 只模拟**活动**区块，每次轮转 2 个，避免一帧扫全图；
- 卸载不写盘、不重置：重载走的是同一份 `ChunkData`（缓存）或磁盘记录，`plant_updated`/`plant_next_slice`/根系标记都随记录保存；
- 证据：`fixture_chunk_unloaded`（相机移开 320 格，确认区块确实离开活动集）、`unloaded_chunk_staged`、`unload_reload_preserves_state`（重载后物种与生物量逐位一致）。

## 9. 战争迷雾

渲染层 `plant_view.gd` 是 `TileMapLayer`，只按迷雾状态作画：

| 状态 | 画什么 |
|---|---|
| UNEXPLORED | 什么都不画 |
| EXPLORED | 用**视图本地记忆**里最后一次观察到的植物，压暗绘制 |
| VISIBLE | 读实时 `ChunkData` |

关键点是 EXPLORED 不读实时数据：植物在玩家离开后会继续生长，但玩家看不到，也不应该看到。`fog_hidden_memory_not_refreshed` 验证这一点——记忆里的生物量保持旧值，回来后 `fog_visible_refreshes_from_live` 才会更新。

植株精灵是程序化生成的像素图（草叶 / 灌木圆顶 / 树干+树冠，各分幼株与成熟两档，另有腐化地面图块），成熟株比幼株明显大，用来直接读出"这块被采过"。灌木和树带一圈深色描边，否则同色植被在草地上看不清。

## 10. 旧存档兼容

存档根版本仍是 3，新增两个根标记：

- `ecology_version`（payload schema 版本，当前 1）
- `ecology_generator_version`（分布算法版本，当前 1）

`world_save.gd` 的三条路径：

| 磁盘上的文件 | 行为 |
|---|---|
| 无标记（植物层之前写的，含 v1/v2 老根版本） | 接受；每块按 `ChunkGenerator.generate(coord)` 重建基线，再 `catch_up(存档的 world_time)` 补到当前时刻 |
| 有标记且版本一致 | 每个被修改的区块必须带可解码的 `ecology` payload，缺一个就整份拒绝 |
| 标记版本不一致 / 有标记却缺少 generator 版本 | 拒绝并说明原因（"不能悄悄改变已存在的世界"） |

`legacy_ecology` 字段把"这是重建出来的"告诉调用方，重存后文件就带完整标记。对应 `legacy_*` 8 项与 `broken_*` 6 项检查。

**写盘边界：**"已修改"沿用既有语义——与确定性生成不同、需要持久化的区块。生长与扩散**不会**把区块标为已修改，否则玩家路过一片森林就会让每个区块变成存档候选，破坏 MVP-02A 的槽位隔离（该回归正是这么抓到问题的）。采集、连根清除、腐化属于玩家操作，会标为已修改并写盘。

代价是：一块从未被玩家动过的区块，其扩散出的幼苗在重载后不会被保留（区块按确定性基线重建）。这是当前存档架构（只存改动区块）的直接结果，已记入"已知限制"。

## 11. 玩家循环

`colony_exploration.gd` 暴露的接口（HUD 与测试共用）：

| 接口 | 用途 |
|---|---|
| `plant_info(tile)` / `hover_plant_info()` | 光标下的植物或腐化地读数 |
| `harvest_plant(tile, amount)` | 采集（保留根） |
| `clear_plant(tile)` | 连根清除 |
| `corrupt_tile(tile, radius)` | 原型腐化，用于验证"腐化清除植被" |
| `ecology_report()` / `plant_view_stats()` | 本 tick 的统计与渲染计数 |

HUD 新增 `-- Ecology --` 段：光标读数、本会话累计的 tick / 生长 / 新苗 / 腐化清除数、上一 tick 的区块数、生长数、新苗数、欠账。

## 12. 测试与证据

四个模式，全部真机 Godot 4.7.2 运行（命令与逐项结果见 `evidence/issue-21/RUN_HEAD.md`）：

| 模式 | 内容 | 结果 |
|---|---|---|
| `full` | 生成确定性（含"贫瘠地形不长植物"）、生长/采集/清除、扩散（含跨区块边界）、持久化与卸载重载、迷雾、不变量，并写出其他模式要读的存档 fixture | 59/59 |
| `legacy` | 无标记的旧存档（v3 与 v2 根版本）冷启动重建基线并补齐到存档时刻；原有地形与矿石/地面堆通道逐字节不变 | 9/9 |
| `broken` | 坏档必须被拒绝：缺 ecology payload、既腐化又植被、未来 schema 版本、缺 generator 版本 | 6/6 |
| `shot` | 图形证据：成熟树 → 采集后幼树 → 腐化地面无植被 | 7/7 |

截图：`eco_plants.png`、`eco_harvested.png`、`eco_corrupted.png`（HUD 同步给出数据侧读数，图和数能对上）。

回归：SDD-01 五套、MVP-01、SimulationClock、Navigation、MVP-02A / 02B / 02C-A 全部重跑，结果记录在同一份 `RUN_HEAD.md`。

## 13. 已知限制

1. **没有采集产出**。`harvest` 只改生物量，掉落数量固定为 0，物品交接属于 SDD-02；这是设计文档 §7 划的边界，不是遗漏。
2. **腐化场是原型**。噪声 + 距离渐变只用来驱动植物规则，SDD-06 会替换它。
3. **生态 tick 有预算**。每次只轮转 2 个区块，远大于活动集的欠账会持续累积（`backlog` 会显示），当前原型下尚未观察到实际积压。
4. **未做性能剖析**。单块 1024 格的闭式结算在测试里没有成为瓶颈，但没有专门的帧时间基线。
5. **未改动区块的扩散结果不写盘**。只存在改动区块的存档架构决定了这一点；重载后这类区块回到确定性基线。若以后要让"无人区也在演化"成为可持久的事实，需要给生态单独的增量通道，而不是把区块整体标脏。
