# PR 描述（Issue #21 / 植物生态原型）

分支：`feat/issue-21-plant-ecology` → `main`
代码与测试提交：`42d698d`（其后仅文档提交）
基线：`main` @ `fa64a90`

关联：[Issue #21](https://github.com/Love-DC/Unbroken-Frontier/issues/21)（实施任务）、[Issue #20](https://github.com/Love-DC/Unbroken-Frontier/issues/20)（自然资源生态设计基线）、[Issue #12](https://github.com/Love-DC/Unbroken-Frontier/issues/12)（SDD 统一跟踪）

---

## 标题

```
feat(eco): deterministic plant layer with roots, dispersal and corruption (Issue #21)
```

> 说明：本次作业环境里的 GitHub 连接器对 Issue #21 及本仓库的 Issue/PR 读接口返回 404（权限问题，非任务不存在），
> 因此**完整证据都放在本 PR 正文与 `docs/technical/evidence/issue-21/` 里**，Issue 上的回报内容与本文字一致。

## 正文

按 [natural-resource-ecology-v1.md](../../../game-design/natural-resource-ecology-v1.md) §8 的前两步，实现**植物数据与更新底座 + 植物可玩循环**。不涉及动物、复杂生态链、物品掉落与物流。

### 改了什么

**新文件**

| 文件 | 作用 |
|---|---|
| `scripts/world/plant_types.gd` | 集中配置：物种（草/灌木/树）、上限与成熟生物量、再生速率、种子半径/几率、地形适合度、密度与权重 |
| `scripts/world/plant_ecology.gd` | 全部植物规则，纯函数地作用于"ChunkData 形状"的对象：腐化场、基线分布、闭式生长、切片扩散、采集、连根清除、原子腐化、状态签名 |
| `scripts/world/plant_view.gd` | `TileMapLayer` 覆盖层，程序化像素图集（幼株/成熟/腐化、压暗档），按迷雾三态作画 |
| `scenes/dev/plant_ecology_test.tscn`、`scripts/dev/plant_ecology_driver.gd` | 四个测试模式（full / legacy / broken / shot）与机器可读报告 |

**改动**

- `scripts/world/chunk_data.gd`：新增 `plant_type` / `plant_biomass` / `plant_flags` / `plant_updated` / `plant_next_slice` / `corruption` 通道；新增稀疏 `serialize_ecology()` 与**严格** `deserialize_ecology()`（拒绝重复格、越界生物量、**既腐化又有植被**）。
- `scripts/world/chunk_generator.gd`：地形与地表矿之后调用 `PlantEcology.fill_chunk()`，只写生态通道。
- `scripts/world/chunk_streamer.gd`：植物覆盖层挂载与增删计数、`get_plant_at` / `harvest_plant` / `clear_plant` / `corrupt_area`、每 tick 轮转 2 个区块的 `update_ecology()`（以及仅供测试/证据使用的 `update_ecology_all()`）、`ecology_stats()`。
- `scripts/world/world_save.gd`：`ecology_version` + `ecology_generator_version` 两个根标记；读档按标记决定"重建基线"还是"必须有 payload"；坏档错误信息现在能指出是**缺 payload**、**payload 非法**还是**地形/矿石通道坏了**。
- `scripts/world/fog_controller.gd`：把迷雾状态同步给植物层并在三种刷新路径上重绘。
- `scripts/dev/colony_exploration.gd`：0.25 秒节流、只在 `simulation_delta > 0` 时推进的生态 tick；玩家接口 `plant_info` / `hover_plant_info` / `harvest_plant` / `clear_plant` / `corrupt_tile` / `ecology_report`。
- `scripts/dev/exploration_hud.gd`：标题改为 `SDD-01 Work + Plant Ecology`，新增 `-- Ecology --` 段（光标读数、本会话累计 tick/生长/新苗/腐化清除、上一 tick 详情）。
- `scenes/dev/colony_exploration_test.tscn`：加挂 `PlantLayer`，MVP-01 的图形路径同样能看到植物。

### 关键设计决定

1. **确定性来自整数哈希，不是 RNG**：`hash4(seed, x, y, salt)` + 每次调用新建的 `FastNoiseLite` 实例，因此 worker 线程的生成顺序、区块加载顺序、进程重启都不影响结果（`gen_same_chunk_twice`、`gen_order_independent`）。
2. **生长是闭式的**：`catch_up(data, now)` 用每格自己的 `plant_updated` 补齐，卸载/重载不需要中间帧，暂停时按 `simulation_delta > 0` 直接不结算（`paused_clock_stops_growth`）。
3. **扩散按固定 20 秒切片，且有界**：一片只采样 24 格（哈希起点 + 步长 29），每块每 tick 最多补 2 片，欠账以 `backlog` 上报。区块第一次被模拟时只把 `plant_next_slice` 设为当前时刻、**不回放历史**，否则玩家一到就凭空长出"本来该长很多年"的植物（`spread_slices_not_replayed`）。
4. **腐化是原子事务**：`corrupt_area()` 在同一次调用里标记腐化并清空植物，`dropped: 0`（本切片没有物品交接，见 §7 边界）；此后不生长、不接受新苗、地形 ID 不变。
5. **`modified` 的语义被收紧**：生长与扩散**不**把区块标为已修改，只有采集/清除/腐化才标。这一条是被回归逼出来的（见下文），它保证"路过一片森林"不会让每个区块变成存档候选，也保住了 MVP-02A 的槽位隔离。
6. **迷雾之下不泄露未来**：`EXPLORED` 只用视图本地记忆（压暗），`VISIBLE` 才读实时数据。植物在玩家离开后继续生长，但玩家看不到（`fog_hidden_memory_not_refreshed`）。

### 旧存档兼容规则

| 磁盘上的文件 | 行为 |
|---|---|
| 无生态标记（植物层之前的存档，含 v1/v2 根版本） | 接受；每块用 `ChunkGenerator.generate(coord)` 重建基线，再 `catch_up(存档自己的 world_time)`，结果 `legacy_ecology=true` |
| 有标记且版本一致 | 每个被修改的区块必须带可解码 `ecology` payload，缺一个就整份拒绝 |
| 标记版本不一致 / 有标记却缺 generator 版本 | 拒绝，错误信息说明原因 |

### 测试与结果（全部 Godot 4.7.2 实跑）

| 套件 | 命令要点 | 结果 |
|---|---|---|
| 生态 full | `plant_ecology_test.tscn --uf-eco-mode=full` | `53/53` |
| 生态 legacy | `--uf-eco-mode=legacy --uf-save-slot=eco_legacy --uf-autoload-save` | `8/8` |
| 生态 broken | `--uf-eco-mode=broken --uf-save-slot=eco_broken --uf-autoload-save` | `6/6` |
| 生态 shot | `--uf-eco-mode=shot --uf-eco-shot-prefix=<evidence>/eco_` | `7/7` |
| SDD-01（5 套） | full / verify / broken / dup / shot | `75/75`、`5/5`、`4/4`、`2/2`、`7/7` |
| MVP-01 | `colony_exploration_test.tscn --uf-mvp-auto` | `31 checks` |
| SimulationClock | `simulation_clock_test.tscn --uf-clock-mode=full` | `27/27` |
| Navigation | `navigation_test.tscn` | `31/31` |
| MVP-02A 持久化 | `persistence_test.tscn --uf-persist-mode=full` | `174/174` |
| MVP-02B 矿循环 | `ore_loop_test.tscn --uf-ore-mode=full` | `148/148` |
| MVP-02C-A 研究 | `building_research_test.tscn --uf-02c-mode=full` | `166/166` |

**744 条断言全部通过。** 精确命令、`exit=` 行、逐项检查见 `docs/technical/evidence/issue-21/RUN_HEAD.md` 与同目录日志。

### 证据

- `docs/technical/evidence/issue-21/RUN_HEAD.md`：命令、结果、stderr 说明、复现注意事项
- `eco_full.json` / `eco_legacy.json` / `eco_broken.json` / `eco_shot.json`：机器可读报告
- `eco_plants.png`（成熟树，HUD `tree 40/40 mature`）、`eco_harvested.png`（同格变幼树，`tree 0/40 young`）、`eco_corrupted.png`（腐化地无植被，`corrupted ground (no vegetation)`，本 tick 清除 5 株）
- 各套件 `*.stdout.log` / `*.stderr.log`
- 技术说明：`docs/technical/issue-21-plant-ecology.md`

### 回归抓到的问题（本轮修掉）

1. `mvp02a t11_a_file_only_own_chunk` 失败：`catch_up()` 把温和发展也算作 `modified`，A 槽位存档多出 6 个不该有的区块（含 B 的 `2,2`）。改为只有玩家操作才置 `modified`。**代价**：从未被玩家改动过的区块，其扩散幼苗不写盘，重载后回到确定性基线——已写入技术说明的已知限制。
2. 只跑 `--uf-eco-mode=legacy` 而不带 `--uf-save-slot`/`--uf-autoload-save` 时，套件会静默开空世界并给出误导性失败。现在两个模式先检查 `session_autoload_result`，缺失时只报一条 `eco_*_autoload_missing` 并打印完整命令。

### 未解决 / 明确不做

1. **没有采集产出**：`harvest` 只扣生物量，掉落固定为 0；物品交接属 SDD-02。
2. **腐化场是原型**（噪声 + 距原点渐变，120 格内干净），真实腐化来源归 SDD-06；届时替换数据来源，不改植物规则。
3. **扩散不跨区块**：种子只在同一区块内寻找成熟种源，区块边界上生态会"停住"。
4. **未改动区块的扩散结果不持久化**（见上）。
5. **无性能基线**：单块 1024 格闭式结算在测试中不是瓶颈，但没有专门的帧时间测量。
6. 与本次改动无关但仓库里已存在：`scripts/world/power_grid.gd` 调用 `BuildingTypes.power_supply/power_demand/is_power_conduit`，这三个方法不存在，该脚本无法解析（`main` 上同样如此，未触碰）。

### 审查者注意

- `legacy` / `broken` 必须带 `--uf-save-slot` + `--uf-autoload-save`，且**顺序必须是 full → legacy → broken**（full 写 fixture，legacy 会重存自己的槽位）。
- `shot` 需要真实渲染窗口，headless 截不到图。
- 生态槽位在 `%APPDATA%/Godot/app_userdata/Maaack's Game Template/saves/eco_*` 下，可安全删除，`full` 会重建。
