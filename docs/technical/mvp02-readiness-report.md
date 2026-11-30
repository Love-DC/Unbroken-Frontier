# MVP-02 技术摸底报告（资源获取循环：矿物探测与开采）

性质：**技术摸底，不是产品设计，也不是已批准的开发规格。**
用途：为 GPT 制定 MVP-02 开发规格提供现有工程事实依据。
范围：只读现有代码与既有测试证据，不含任何 MVP-02 实现。
代码基线：`feat/mvp-01-colonist-fog`，HEAD `a6daccca34aadc2e3b93cbf4e913eebc4cda1a3f`（MVP-01 收尾提交）。
工程根：`maaack's-game-template/`；引擎 Godot 4.7.2-stable，`gl_compatibility`。

来源标记沿用 `docs/production/WORKFLOW.md`：**用户明确确认 / 代码事实（附路径:行）/ 实测结果 / 推算 / 未验证 / GPT 提议**。

---

## 1. 下一阶段目标背景与已确认规则

候选方向：**资源获取循环，优先矿物探测与开采**（GPT 提议，未定稿）。

已确认规则来自 `docs/game-design/core-world-and-resource-rules.md`（状态：已确认，方向层面；数值未定义）：

| # | 规则 | 对工程的直接含义 |
|---|---|---|
| 1 | 世界整体充满腐化 | 目前代码中**完全没有**腐化概念（`grep corrupt/腐化` 无结果） |
| 2 | 初始之地有地理优势和部分基础资源 | 目前**没有**"初始之地"数据或标记，世界只有一个固定 `SEED` |
| 3 | 裸矿是地表有限资源，开采后不刷新 | 必须持久化"已采空"，且不能靠噪声重新生成盖回去 |
| 4 | 地下矿物储量无限，但矿物有区域分布 | 分布可由确定性噪声推导；"无限"意味着不需要存数量 |
| 5 | 初始之地必须包含基础矿物 | 需要可控的局部覆盖机制，不能纯靠全局噪声碰运气 |
| 6 | 玩家须经探测才能发现并开采地下矿 | 需要"已发现"状态，且必须能存档 |
| 7 | 资源不能凭空刷新 | 禁止任何定时补货/随机重生路径 |
| 8 | 实现尽量简单 | 不引入完整生态/地质模拟 |

**本报告不补充任何未确认数值**（矿量、密度、耗时、探测半径等全部留空，见第 10 节）。

---

## 2. 世界地形和区块生成架构

### 2.1 坐标与常量

`scripts/world/chunk_coords.gd`（class `ChunkCoords`）：

| 常量/函数 | 值/行为 |
|---|---|
| `CHUNK_SIZE` | 32（tile） |
| `TILE_SIZE` | 16（px）→ 单区块 512×512 px |
| `SEED` | `20261130`（全局唯一，硬编码） |
| `world_to_chunk()` | `floor()` 语义，负坐标安全 |
| `chunk_key(c)` | 字符串 `"x,y"`，同时是存档键与队列键 |

### 2.2 ChunkData 数据结构

`scripts/world/chunk_data.gd`（class `ChunkData`）：

```gdscript
var key: String
var coord: Vector2i
var tiles: PackedByteArray      # 固定 1024 字节，索引 = ly*32+lx
var modified: bool
```

- `get_tile(local)` / `set_tile(local, id)`：id 允许 `0..255`，越界返回 `false`/`-1`。
- `serialize()` → `{key, coord:[x,y], tiles_b64, modified}`；`tiles` 用 `Marshalls.raw_to_base64` **整块压缩**，单区块 base64 约 1368 字符（实测 `roundtrip/world.json` 中 1 个 modified chunk 存档共 47,632 字节，含 ECS 快照）。
- `deserialize()` 要求 `tiles.size() == 1024`，否则返回 `false`。

**结论（代码事实）**：区块数据目前只有"地形 id 一格一字节"这一种属性通道，没有资源、装饰、高度等第二通道。`id` 上限 255，当前只用了 0–5。

### 2.3 ChunkGenerator 生成方式

`scripts/world/chunk_generator.gd`（class `ChunkGenerator`）：

```gdscript
static func _new_noise(seed) -> FastNoiseLite:   # frequency = 0.012
static func terrain_id_for_noise(n) -> int:      # 阈值切 6 类
static func tile_id_at_world(wx, wy, seed) -> int
static func generate(coord, seed) -> Object      # 32x32 逐格写 tiles
```

- 地形 6 类：`0 ocean / 1 beach / 2 grass / 3 forest / 4 stone / 5 snow`，阈值 `-0.35 / -0.10 / 0.25 / 0.50 / 0.75`。
- 每次调用**新建** `FastNoiseLite`（默认 FBm 分形），用**绝对世界坐标**采样，与区块加载顺序、邻块、全局 RNG 无关。
- 生成过程**不含任何 `randf()` / RNG**，因此天然可重复。

### 2.4 确定性与 Seed 的关系（既有实测证据）

- `scripts/world/test_chunk_core.gd::_check_determinism()` 对同一批区块生成两次并比较 `hash_tiles()`，含"生成 1000 次后再次比对"，结果为 `ok=true`（`docs/technical/evidence/mvp01/third_round/chunk_core_report.json`，12/12 PASS）。
- `_check_edges()` 用 `tile_id_at_world()` 逐边界格比对 `generate()` 结果，`edge_mismatch = 0`（同上）。

**因此：现有确定性来自"纯函数式噪声 + 绝对坐标"，不依赖任何缓存或存档。** 这是资源分布可以做到"不破坏无限生成"的关键前提。

### 2.5 流式加载 / 缓存 / 卸载 / 磁盘恢复

`scripts/world/chunk_streamer.gd`（class `ChunkStreamer`）：

| 机制 | 实现 |
|---|---|
| 加载半径 | `LOAD_RADIUS = 3`（7×7 = 49 块常驻） |
| 卸载半径 | `UNLOAD_RADIUS = 5`（滞后 2 格，避免边界抖动） |
| 缓存 | `_cached` + `_cache_order`，`CACHE_LIMIT = 256`（LRU 淘汰） |
| 后台生成 | `WorkerThreadPool.add_task(ChunkJob.run)`，`MAX_CHUNK_GENERATIONS_PER_FRAME = 1` |
| 主线程写入 | 统一 FIFO `_ops`，`_drain_one_op()` 每帧一项，`MAX_TILE_OPERATIONS_PER_FRAME = 1024` |
| 卸载 | `_queue_erase()` → `ChunkView.begin_erase()/erase_chunk_partial()` → `_finish_erase()` |
| 磁盘恢复 | `_disk_provider.has_modified_chunk(key)` → `load_modified_chunk(key)`（`chunk_streamer.gd` 第 129–134 行） |

**关键实测边界**（`docs/technical/evidence/mvp01/third_round_final/`）：预算只覆盖 ChunkStreamer 的 apply/erase；`ChunkView.refresh_tiles()`（迷雾重绘）不在预算内。

**关键缺陷（代码事实）**：`set_disk_provider()` 只有定义（`chunk_streamer.gd:78`），**全仓没有任何调用点**（`grep set_disk_provider` 只命中定义）。因此当前运行时：
- `_update_ranges()` 的磁盘恢复分支永不进入；
- `_finish_erase()` 里 `if _disk_provider != null and data.modified` 永不成立；
- `_flush_dirty()`（`chunk_streamer.gd:301`）**从未被调用**，是死代码。

即：**区块修改目前不会被写回、也不会被读回。** 这是 MVP-02 的头号前置阻塞（见第 8 节）。

### 2.6 WorldSave 能力

`scripts/world/world_save.gd`（class `WorldSave`）：

- 单文件 JSON：`user://saves/<slot>/world.json`，`FORMAT="uf_world"`，`VERSION=1`，`GENERATOR_VERSION=1`。
- `save_world(camera_chunk, world_time, ecs_snapshot, modified_chunks, exploration_data={})`：modified chunks 走 `_serialize_modified()`（按 key 排序，稳定输出）。
- `load_world()` 只校验 `format` 与 `version`，**不校验 `generator_version`**（`world_save.gd:65-69`）：写入但从不读取。
- 已支持可选字段 `exploration`，缺失按 `{}` 处理并回填 `legacy_exploration` 标记（`world_save.gd:75-82`）——这是"新增可选字段、保持 VERSION=1"的既有范式，MVP-02 可直接沿用。

### 2.7 地表/地下资源是否已有实现

**没有。** 全仓 `grep -niE "inventory|stockpile|resource_node|item_def|loot|harvest|mine|mining|ore|deposit"` 在 `scripts/` 下无任何业务命中（仅命中无关的 `store_string`、`restore` 等词）。
`data/` 目录（`items/`、`buildings/`、`tech/`、`terrain/`、`ai/trees/`）全部为空目录。
`addons/gloot/` 存在（通用库存插件），但 `project.godot` 的 `[editor_plugins] enabled` **不包含 gloot**，即装了没启用。

### 2.8 地下资源适合放在哪一层

基于现有结构，三个候选层与本报告的判断（技术建议，非设计决定）：

| 候选 | 可行性 | 理由（代码依据） |
|---|---|---|
| 塞进 `ChunkData.tiles`（改地形 id） | 不推荐 | id 只有 0–255 且已被地形占用；`ChunkView._atlas_for()` 直接用 terrain 查 atlas，混用会污染迷雾渲染 |
| 新增 `ChunkData` 平行数组（`PackedByteArray`） | **推荐（地表）** | 与 `tiles` 同生命周期，`serialize()` 加一个 base64 字段即可；1024 字节/块，存档增量约 1.4 KB/块 |
| 独立稀疏字典（世界格键） | **推荐（地下发现状态）** | 与 `ExplorationState` 同范式；但注意其存档开销（第 5 节实测 51.6 B/格） |
| ECS 组件 | **不推荐** | `vecs_backend.gd::_infer_type()` 只支持 Bool/Vector2(i)/Vector3(i)/Vector4(i)/Color/Quaternion/Basis/Transform/AABB/Rect2，**没有 Int/Float/String**，数量类数据无法落地 |

### 2.9 核心问题：如何在不破坏无限生成与确定性的前提下做区域矿物分布

**可行做法（GPT 提议层面的技术方案，需 GPT 决定参数）**：把矿物分布表达为**纯函数**，而不是存下来的数据。

1. **区域（province）层**：再用一个低频 `FastNoiseLite`（不同 `seed` 偏移，例如 `SEED ^ 0x9E37`，frequency 取地形噪声的 1/4–1/8），对绝对世界坐标采样 → 得到"矿物区带"编号或权重。
2. **矿点层**：第二个中频噪声 + 阈值 → 决定该格是否有裸矿；再叠地形门控（例如只在 `stone/forest` 上出矿，避免海里出矿）。
3. **存储量**：只在 `ChunkGenerator.generate()` 内计算一次，写入 `ChunkData` 新数组，随区块走。分布本身**不落盘**，重载时由同一函数重算，必然一致。
4. **"区域不同"** 由低频噪声保证空间相关性（同片区倾向同类矿），不需要手动划区表。
5. **初始之地** 需要一个**显式的局部覆盖层**（例如以固定世界坐标为中心、固定半径内强制注入基础矿），否则纯噪声无法保证"必有基础矿"。覆盖层也必须是纯函数（固定中心 + 固定半径），才能保持确定性。
6. **版本**：一旦生成算法变化，`GENERATOR_VERSION` 必须递增，并在 `load_world()` 中**真正校验**（当前不校验）。

确定性依据：`test_chunk_core.gd` 已证明现有噪声生成在 1000 次生成后哈希不变、边界 `mismatch=0`；新增噪声只要沿用"每次调用新建实例 + 绝对坐标"的写法，就继承同一性质（**新增部分尚未实测**，标记为未验证）。

---

## 3. 资源数据现状

| 项目 | 状态 | 依据 |
|---|---|---|
| 物品定义（Item definition） | 缺失 | `data/items/` 为空；无 `ItemDef` 类 |
| 资源节点（可采集对象） | 缺失 | 无对应类/场景 |
| 库存 / 堆叠 | 缺失（有插件未启用） | `addons/gloot/` 存在；`project.godot` 未启用 |
| 采集行为 | 缺失 | `scripts/` 无 harvest/mine 逻辑 |
| 地表裸矿 | 缺失 | 同上 |
| 地下矿脉 | 缺失 | 同上 |
| 腐化 | 缺失 | `grep corrupt/腐化` 无结果 |
| 初始之地 | 缺失 | 无任何 home/starting area 数据 |

**唯一与"资源"有关的现有渲染能力**：`ChunkView` 的 atlas 方案（6 地形 + 1 纯黑 + 6 暗色 = 13 列），见 4.3。

---

## 4. 殖民者和工作交互架构

### 4.1 殖民者移动与命令接口

`scripts/dev/colonist.gd`（class `Colonist`，`Node2D`）：

| 接口 | 说明 |
|---|---|
| `@export move_speed = 96.0` | 默认 96 px/s（规格值，已实测 96.08 px/s） |
| `command_move(world_pos)` | 设 `move_target`，`has_move_target = true` |
| `stop()` | 清目标 |
| `set_move_speed(v)` | 测试辅助 |
| `world_tile()` | 由 `global_position` 换算世界格 |
| `_process(delta)` | 直线插值移动，`dist <= 1.0` 视为到达 |

无寻路、无碰撞、无加速度；移动是"朝目标直线走"。**这套接口可直接复用为"走到矿点旁边"的移动段。**

### 4.2 场景控制器与输入

`scripts/dev/colony_exploration.gd`（`scenes/dev/colony_exploration_test.tscn` 的根脚本）：

- `_unhandled_input()`：左键 `select_colonist_nearest()`，右键 `command_selected_move()`。
- `_process()`：`fog.refresh_visible()` + 相机跟随选中殖民者。
- 对外辅助：`tile_state()`、`rendered_atlas()`、`chunk_active()`、`save_slot()/load_slot()/apply_exploration()`、`teleport_colonist()`、`get_colonist_speed()`。
- 注意：`project.godot` 定义了 `interact`（E 键）输入动作，但**全仓没有代码读取它**（`grep interact scripts/` 无命中）。

### 4.3 交互目标 / 可操作物体

**没有。** 没有任何"可选中的世界对象"抽象：没有 `Interactable` 基类、没有目标高亮、没有射线/邻格查询。当前"选择"只针对殖民者（`distance_to < 40 px`）。

### 4.4 建造 / 采集 / 工作行为基础接口

`systems/` 下 4 个空壳，全部只有 `get_interface_version() -> 1`：

- `systems/colonist/ai_system.gd`（`AISystem`，注释写明"Beehave integration is Phase 2"）
- `systems/building/building_system.gd`（`BuildingSystem`）
- `systems/survival/needs_system.gd`（`NeedsSystem`）
- `systems/research/research_system.gd`（`ResearchSystem`）

**没有任何工作任务 / 队列 / 优先级 / 状态机实现**，也没有 Beehave 行为树实例（Beehave 仅作为编辑器插件与 autoload 存在：`BeehaveGlobalMetrics`、`BeehaveGlobalDebugger`）。

### 4.5 库存 / 物品堆叠 / 储存设施

全部缺失（见第 3 节）。GLoot 可作为后续库存候选，但未启用、未被任何代码引用（`grep gloot scripts/` 无命中）。

### 4.6 VortarisECS 与 facade 的适用性

`scripts/ecs/ecs_world.gd`（class `ECSWorld`）提供窄接口：`create_entity / destroy_entity / set_component / get_component / query_all_component / snapshot / restore / stats`。

后端：`vecs_backend.gd`（默认，`project.godot: uf/ecs/backend="vecs"`）与 `native_backend.gd`（字典实现，任意 Variant）。

**限制（代码事实）**：
- `vecs_backend.gd::_infer_type()` 无法表达 `Int` / `Float` / `String`，注册失败时 `_ensure_component()` 返回 `false` 并 `push_warning`。
- `vecs_backend.gd::get_component()` 依赖 `get_field` / `getf` / `entities_to_data()` 三条路径，且 `set_component()` 会回读比对 JSON，不一致即返回 `false`。
- 历史日志中 VECS 恢复路径有 `Invalid color name`、`component is already registered` 等插件层 ERROR（`docs/technical/evidence/mvp01/third_round/log_analysis.md` 已分类为技术债）。

**结论**：MVP-02 的矿石数量、开采进度这类整数/浮点状态**不应**塞进 ECS。ECS 目前只适合放位置/朝向这类支持类型的组件，且 MVP-01 实际上**完全没有用 ECS 承载殖民者**（殖民者是 `Node2D` + 脚本变量）。

### 4.7 复用结论

可复用：`Colonist.command_move()` / `world_tile()` + `colony_exploration.gd` 的选取与相机跟随 + `FogController.state.get_state()` 做"是否可见"门控。

需新增（最小集合）：
1. 一个"工作指令"入口（例如 `Colonist.command_work(world_tile)`），内部复用 `command_move()` 走到邻格，到达后进入"工作中"计时状态；
2. 一个目标查询/邻格判定（`world_tile()` 与目标格曼哈顿距离 ≤ 1）；
3. 一个资源查询接口（从 `ChunkStreamer`/`ChunkData` 取该格矿种与剩余量）；
4. 一个"已发现"状态查询（供 UI 与开采前置校验）。

---

## 5. 资源存档与持久化架构

### 5.1 现有存档链路

```text
ColonyExploration.save_slot(slot)
  → WorldSave.save_world(cam_chunk, 0.0, {}, [], exploration)
                            ↑                  ↑
                     ecs_snapshot 恒为 {}   modified_chunks 恒为 []
  → WorldSave.load_world() → apply_exploration(data["exploration"])
```

（`scripts/dev/colony_exploration.gd:120-142`）

即：**当前存档只真正保存了 `exploration`**，ECS 快照与 modified chunks 都传空。世界地形本身不存（由噪声重算）。

### 5.2 裸矿开采后如何避免区块重载时重新出现

必须满足三件事，现有工程三件都缺：

| 要求 | 现状 |
|---|---|
| 采空要写进 `ChunkData`（`set_tile` 或新数组 + `modified=true`） | 有 `modified` 标志，但无资源通道 |
| 卸载时把 `modified` 数据交给 `WorldSave` | `_finish_erase()` 有此逻辑，但 `_disk_provider` 从未注入 → 不执行 |
| 重载时优先读磁盘修改而非噪声 | `_update_ranges()` 有此分支，同样因 provider 为空永不进入 |

**结论**：只要不修 2.5 节的两处接线，任何"采空"都会在区块卸载→重载后复原。这是 MVP-02 必须先解决的 Blocker。

### 5.3 地下探测结果如何保存

推荐沿用 `ExplorationState` 的"稀疏集合 + 可选字段"范式，但**按区块粒度压缩**：

- `ExplorationState` 实测开销：`mvp01_test/world.json` 共 246,665 字节 / 4,776 已探索格 ≈ **51.6 字节/格**（`JSON.stringify(..., "  ")` 每格独占多行所致）。
- 若按同范式记录"已探测矿格"，100 个区块全探测 = 102,400 格 ≈ **5.3 MB**（推算，按 51.6 B/格）。
- 改为**每区块 1024 bit 位图**（128 字节）+ base64（约 172 字符），100 个区块 ≈ **17 KB**。相差约 300 倍。

因此建议：**探测/发现状态用 chunk 键 + 位图**，而不是逐格字符串键。

### 5.4 无限储量如何表示

"无限"= **不存数量**。只需存：
- 该格是否已发现（位图）；
- 该格当前是否正在被开采 / 已开采出的累计产出（可选，且只对少数活跃格）。

区域归属由噪声推导（2.9），因此在任何时刻都能重算出"这格是什么矿"，无需持久化。

### 5.5 区块卸载/重载是否会丢失资源变化

会。依据 5.2：`_disk_provider == null` 时，`_finish_erase()` 直接走 `_cache_chunk()`，`ChunkData` 仅存活于内存 LRU（`CACHE_LIMIT=256`）。缓存被挤出或进程退出后，修改丢失。

另有一条独立风险：即使注入了 provider，**只在卸载时**才 `save_modified_chunk()`；玩家在区块仍 active 时退出，`_flush_dirty()` 又从未被调用 → 修改丢失。

### 5.6 WorldSave 是否适合保存资源发现状态

适合，理由：
- 已有"新增可选字段 + VERSION 不变"的兼容范式（`exploration`，`world_save.gd:75-82`）；
- 单文件 JSON，字段扩展不影响旧存档读取；
- `_serialize_modified()` 按 key 排序，输出稳定，便于 diff/断言。

不适合的部分：**逐格字符串键**（体积，见 5.3）；以及当前 `load_world()` 不校验 `generator_version`（算法一变，旧档与新世界静默错配）。

### 5.7 最小可行保存建议（不实现，仅建议）

1. `ChunkData` 增加 `resource_id: PackedByteArray(1024)` 与 `resource_amount: PackedByteArray(1024)`（1 字节足够，上限 255），`serialize()` 增加两个 base64 字段，`deserialize()` 缺失时按 0 填充（旧档兼容）。
2. 新增 `mineral_discovery` 可选字段：`{ "version":1, "chunks": { "x,y": "<base64 128B>" } }`。
3. `WorldSave.save_world()` 增加 `mineral_data: Dictionary = {}` 形参；`load_world()` 回填 `{}` 并给 `legacy_mineral` 标记。
4. 注入 provider：`colony_exploration.gd` 里 `_streamer.set_disk_provider(save_obj)`，并在 `save_slot()` 前调用一次"把所有 active modified chunk 交给 provider"的方法（把现成的 `_flush_dirty()` 改成 public `flush_dirty()` 并真正调用）。
5. `GENERATOR_VERSION` 递增并在 `load_world()` 校验，不匹配时返回明确错误码（而不是静默载入）。

---

## 6. 可以复用的现有系统

| 系统 | 文件 / 类 / 函数 | 复用方式 | 成熟度 |
|---|---|---|---|
| 区块坐标与键 | `chunk_coords.gd`：`world_to_chunk()`、`chunk_key()`、`chunk_to_world_origin()` | 矿点定位、存档键、位图索引 | 已验证（负坐标、边界） |
| 确定性地形生成 | `chunk_generator.gd`：`_new_noise()`、`terrain_id_for_noise()`、`generate()` | 追加矿物噪声层，沿用同一写法 | 已验证（哈希一致、边界 mismatch=0） |
| 区块数据容器 | `chunk_data.gd`：`get_tile/set_tile`、`serialize/deserialize`（base64） | 追加资源数组与字段 | 已验证（存档往返 12/12） |
| 流式加载与预算 | `chunk_streamer.gd`：`_update_ranges()`、`_ops` FIFO、`_drain_one_op()`、`get_terrain_at()` | 增加 `get_resource_at()` 只读查询 | 已验证（3141 帧峰值 1024、0 超限） |
| 世界存档 | `world_save.gd`：`save_world/load_world`、可选字段范式 | 追加 `mineral_discovery` | 已验证（Native/VECS 各 12/12） |
| 探索状态范式 | `exploration_state.gd`：稀疏 `_cells`、`serialize()` | 改造成按区块位图的发现状态 | 已验证（往返/旧档兼容） |
| 迷雾可见性 | `fog_controller.gd`：`refresh_visible()`、`state.get_state()` | 作为"能否探测/开采"的门控 | 已验证（三态、并集、恢复重绘） |
| 殖民者移动 | `colonist.gd`：`command_move()`、`world_tile()`、`move_speed=96` | 走到矿点旁 | 已验证（默认 96.08 px/s） |
| 选取/相机/输入 | `colony_exploration.gd`：`select_colonist_nearest()`、`command_selected_move()`、`_unhandled_input()` | 增加"选中矿格/下达开采指令" | 已验证（headless 31 项） |
| 证据/自动化范式 | `scripts/dev/*_driver.gd` + `scenes/dev/*_test.tscn` + JSON 报告 | 新测试照此挂载 | 已验证（9 套测试） |

---

## 7. 需要扩展和新增的系统

### 7.1 需要小幅扩展

| 系统 | 文件 | 扩展点 | 风险 |
|---|---|---|---|
| 生成器 | `chunk_generator.gd` | 增加 1–2 个噪声实例与 `generate()` 内资源写入 | 每块 +2 噪声 ≈ 生成耗时上升（当前后台 41 ms/块，**未实测**） |
| 区块数据 | `chunk_data.gd` | 2 个 `PackedByteArray` + 2 个序列化字段 | `deserialize()` 需容忍缺失字段，否则旧档 modified chunk 读不进来 |
| 流式器 | `chunk_streamer.gd` | `get_resource_at()`、`set_resource()`、`flush_dirty()`（public）、真正注入 provider | 改 `_apply_chunk` 路径需守住 1024 预算 |
| 存档 | `world_save.gd` | 新可选字段 + `generator_version` 校验 | 校验加严会让旧档报错，需明确策略 |
| 渲染 | `chunk_view.gd` | 矿点 atlas / 叠加层 | `UNEXPLORED_ATLAS=6`、`DIM_OFFSET=7` 是**位置依赖**常量，插列会整体错位 |
| 殖民者 | `colonist.gd` | `command_work()` + 工作状态（idle/moving/working） | 现在只有 `has_move_target` 一个布尔状态 |
| 场景控制器 | `colony_exploration.gd` | 右键语义分流（移动 / 开采）、目标提示 | 右键当前只有"移动"一种含义 |

### 7.2 完全缺失，需要新建

1. **矿物定义表**（`data/` 下，当前为空）：矿种 id、显示名、颜色、产地层（地表/地下）。
2. **资源查询层**（`ChunkStreamer` 之上的只读包装，或 `ChunkData` 上的字段）：回答"这格有什么矿、还剩多少"。
3. **发现/探测状态**（`MineralDiscoveryState`，按区块位图）。
4. **开采行为**：工作计时、产出结算、采空置零。
5. **库存/物品**（或明确 MVP-02 阶段"采集后直接计数"的极简替代）。
6. **UI**：矿点标记、剩余量、发现提示（当前 HUD 只显示坐标/区块/迷雾统计，`exploration_hud.gd`）。
7. **自动化测试**：确定性（同坐标两次生成矿种一致）、采空持久化（卸载→重载仍为 0）、探测门槛（未发现不可采）。

---

## 8. 主要技术风险

按严重度排序，均附代码依据。

### R1（Blocker）磁盘 provider 从未注入，任何区块修改都不会持久化

- `chunk_streamer.gd:78` 定义 `set_disk_provider()`；`grep -rn set_disk_provider` 全仓只有这一处定义。
- 后果链：`_update_ranges()` 的磁盘恢复分支（第 129 行）永不进入 → 重载走噪声；`_finish_erase()` 的 `save_modified_chunk`（第 259 行）永不执行 → 采空不落盘。
- 影响：MVP-02 的核心承诺"裸矿开采后不刷新"**在当前架构下必然不成立**，必须先补这条接线，否则测出来的"持久化通过"都是假的。

### R2（High）`_flush_dirty()` 是死代码，活跃区块的修改会丢

- `chunk_streamer.gd:301` 定义，无调用点。
- 场景：玩家挖完矿，没走远（区块仍 active），直接存档退出 → `modified` 数据只存在于内存 `_active`，`save_world()` 收到的 `modified_chunks` 还是 `[]`（`colony_exploration.gd:127`）。

### R3（High）`generator_version` 写了不校验

- `world_save.gd:34` 写入，`load_world()`（第 65–69 行）只比对 `version`。
- 影响：一旦为矿物改动生成算法（必然要改），旧存档会静默载入到"地形变了但探索记录还是旧的"世界，且没有任何报错。

### R4（Medium）探索/发现类数据的存档体积

- 实测 51.6 字节/已探索格（246,665 B / 4,776 格）。若矿物发现状态沿用逐格字符串键，100 块 ≈ 5.3 MB（推算）。
- 现有 `ExplorationState` 本身已无上限增长（`_cells` 只增不减，无剪枝）。

### R5（Medium）`ChunkView` 的 atlas 索引是位置耦合的

- `chunk_view.gd`：`TERRAIN_COLORS`(6) → `UNEXPLORED_ATLAS = 6` → `DIM_OFFSET = 7`。
- `atlas_kind()` 用 `atlas == 6` / `7 <= atlas < 13` 判定；MVP-01 的所有渲染断言（`rendered_atlas()`）都基于这套编号。
- 插入矿点图块若放在中间，会让"未探索/暗色"编号整体偏移，**直接打破既有 38 项图形断言**。应追加在末尾（≥13）而非插入。

### R6（Medium）VECS 无法承载数量型数据

- `vecs_backend.gd::_infer_type()` 无 Int/Float/String → 矿石数量/进度不能作为组件。
- 且 `set_component()` 带"回读比对"（第 141 行），类型不符直接返回 `false`。

### R7（Medium）区块生命周期的三种"假成功"陷阱

1. 在 `_update_ranges()` 里直接改 `_active[key]` 数据但不置 `modified` → 存档永远看不到；
2. 采空用"改噪声结果"实现 → 重载后复活；
3. 只在测试里调 `teleport` 而不真正卸载 → 缓存掩盖了磁盘链路缺失（MVP-01 已踩过同类坑，见 `exploration_driver.gd` 的受控移动改造）。

### R8（Low）`chunk_center_world()` 单位混用

- `chunk_coords.gd:25-27` 把 tile 与 px 混算，仅对 `(0,0)` 正确；游戏运行时不调用，测试已显式绕开。与 MVP-02 无直接关系，但新增"以区块为中心"的逻辑时不要复用它。

### R9（Low）交互输入存在但未接线

- `project.godot` 定义了 `interact`（E）；无代码读取。若 MVP-02 想用键盘交互，需要新建输入处理，别误以为已有。

---

## 9. 推荐的最小实现路径

按"先让存档说真话，再让矿存在"排序。每步都可独立验收。

**Step 0 — 修持久化底座（不涉及玩法，先做）**
1. `colony_exploration.gd` 里把 `WorldSave` 注入 `ChunkStreamer.set_disk_provider()`；
2. `ChunkStreamer._flush_dirty()` 改为 public `flush_dirty()`，在 `save_slot()` 前调用；
3. `save_world()` 的 `modified_chunks` 参数改为传 provider 已收集的修改块。
   验收：改一格地形 → 走远卸载 → 走回 → 该格仍是改后值；中途存档退出再进也一样。

**Step 1 — 地表裸矿（纯函数生成 + 可采空）**
4. `ChunkGenerator` 增加矿点噪声（低频 province + 中频 deposit），写入 `ChunkData.resource_id`；
5. `ChunkView` 在 atlas **末尾**追加矿点图块，`_atlas_for()` 增加"有矿且可见"分支；
6. `ChunkStreamer.get_resource_at()` 只读查询 + `set_resource_amount()`（置 0 时 `modified=true`）。
   验收：同一世界坐标两次生成矿种一致；采空后卸载重载仍为空。

**Step 2 — 探测（地下）**
7. 新增 `MineralDiscoveryState`（按区块位图 + 世界坐标推导矿种）；
8. 探测入口：殖民者站立/邻近格 → 标记该区块已发现（具体触发方式由 GPT 决定）；
9. 存档新增可选字段 `mineral_discovery`。
   验收：未探测前查询返回"未知"；探测后重载仍为"已发现"。

**Step 3 — 开采交互**
10. `Colonist.command_work(world_tile)`：`command_move()` 到邻格 → 计时 → 产出；
11. 右键语义：目标格有可采矿 → 下达开采；否则移动；
12. HUD 显示矿种/剩余量/工作中状态。
   验收：默认 96 px/s 走到矿旁 → 计时结束 → 资源量减少/采空 → 存档保持。

**Step 4 — 库存（可后置）**
13. 二选一：极简"全局资源计数"（推荐先做，1 个 Dictionary + 存档字段），或启用 GLoot 做格子库存（成本高，需要 UI 与物品定义）。
   建议 GPT 明确 MVP-02 是否要求"物品实体化"，否则先做计数。

**不建议现在引入**：ECS 工作任务系统、A* 寻路、Beehave 行为树、动物/植物生态、腐化传播模拟、多线程区块内资源结算、GLoot 完整库存 UI。

---

## 10. 尚待 GPT 设计决策的问题

以下全部**未确认**，本报告不代替决策：

1. **裸矿的表现形式**：占用地形格（替换为"矿石地形"）还是在地形之上叠加图块？影响 `ChunkData` 是"再开一个数组"还是"改 `tiles` 值"。
2. **地表矿与地形的耦合**：是否只在 `stone/forest` 出现？
3. **单块裸矿储量与开采耗时**：数值全部未定（影响 `resource_amount` 用 1 字节是否够）。
4. **地下矿"无限"的具体含义**：每格无限产出？每格有限但区域可再发现新格？是否需要产出速率上限？
5. **探测方式**：主动指令（殖民者到某处"探测"，耗时/耗资源）还是被动（走近自动发现）？探测粒度是格还是区块？
6. **区域矿物种类数量**：几种矿？是否每种矿一个 province 噪声？
7. **初始之地**：中心坐标与半径如何确定（固定世界原点？种子派生？），"基础矿物"清单是什么？是否需要覆盖层强制注入？
8. **旧存档策略**：生成算法变更后，旧档是拒绝加载、还是标记"地形已过期"继续玩？
9. **库存形态**：MVP-02 只要"资源计数"，还是需要物品实体/堆叠/储存建筑？
10. **多殖民者并发**：是否允许多人同时开采同一格？需要抢占/排队规则吗？
11. **UI 范围**：矿点是否需要在地图上持久标记（这会产生额外存档字段）？
12. **腐化与矿物是否相关**（例如腐化区矿物变异）——当前代码零实现，若要耦合需另立规格。

---

## 附：本次摸底的实际核查记录

| 检查 | 方式 | 结果 |
|---|---|---|
| 资源/库存/矿物代码是否存在 | `grep -niE "inventory|stockpile|resource_node|item_def|loot|harvest|mine|ore|deposit" scripts/` | 无业务命中 |
| 磁盘 provider 是否接线 | `grep -rn "set_disk_provider\|WorldSave" scripts/ scenes/` | 仅定义，无调用 |
| `_flush_dirty` 调用点 | `grep -rn "_flush_dirty" scripts/` | 仅定义（`chunk_streamer.gd:301`） |
| 系统空壳内容 | 读取 `systems/**/*.gd` 4 个文件 | 均只有 `get_interface_version()` |
| 数据目录 | `ls data/*` | `items/buildings/tech/terrain/ai/trees` 全为空 |
| 存档实测 | 读取 `user://saves/*/world.json` | `mvp01_test` 246,665 B / 4,776 格；`roundtrip` 47,632 B / 1 修改块 |
| 交互输入 | `grep -rn "interact" scripts/` | 无命中（仅在 `project.godot` 定义） |
| GLoot | `project.godot [editor_plugins] enabled` | 未包含 `addons/gloot` |
| 腐化 / 初始之地 | `grep -rniE "corrupt|腐化|initial_area|home_area" scripts/` | 无命中 |

本报告未修改任何游戏代码，未新增 MVP-02 逻辑，未创建新分支。
