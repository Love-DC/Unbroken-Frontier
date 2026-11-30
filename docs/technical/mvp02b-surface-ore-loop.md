# MVP-02B 地表裸矿循环：实现与证据

- 分支：`feat/mvp-02b-surface-ore-loop`
- 基线：`main` = `963508717b76ac292aeae09d826f9f2a10ce5665`（MVP-02A 已合并）
- 本轮验证 HEAD：`ae2d23c9a7063ae25067ab6ef540f553b14dd2ff`（含 GPT 独立审查后的 5 个修复/测试提交）
- 环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows
- 证据目录：`docs/technical/evidence/mvp02b/`
- 规格：[`docs/production/specs/mvp-02b-surface-ore-loop.md`](../../production/specs/mvp-02b-surface-ore-loop.md)
- 决策：[`docs/game-design/decisions/mvp-02b-surface-ore-loop.md`](../../game-design/decisions/mvp-02b-surface-ore-loop.md)

本文只记录**已实现并已在本机实际运行验证**的事实。未运行的项目在第 7 节明确标注。

---

## 1. 目标与范围

实现“发现裸矿 → 选中殖民者 → 右键开采 → 移动到邻格 → 逐单位开采 → 矿格耗尽并在地面留堆 → 存盘/重启后状态不变”的最小闭环。

包含：确定性铁/铜裸矿生成、四组独立资源通道、战争迷雾下的资源记忆、殖民者直接采矿、地面资源堆、存档 `version 1 → 2` 迁移与严格加载校验。

不包含（本阶段显式不做）：地下矿床、探测/深钻、科技与电力、库存与物流、自动采矿 AI/通用任务队列、A*/碰撞、多人同格竞争。

## 2. 实现事实

### 2.1 资源数据通道（`scripts/world/chunk_data.gd`）

在 32×32 区块上新增四条与 `tiles` 平行的 `PackedByteArray`，长度全部为 `CELL_COUNT = 1024`，与地形通道完全解耦，terrain ID 与地形 atlas 未被触碰：

| 通道 | 含义 |
|---|---|
| `surface_ore_ids` | 每格裸矿矿种，`0=无 / 1=铁 / 2=铜` |
| `surface_ore_remaining` | 每格裸矿剩余量，`0..255` |
| `ground_ore_ids` | 每格地面矿物堆矿种，`0=无 / 1=铁 / 2=铜` |
| `ground_ore_counts` | 每格地面矿物堆数量，`0..255` |

- 访问器：`get_surface_ore_id/remaining`、`get_ground_ore_id/count`（越界返回 `-1`）、`has_any_resources()`。
- 写入：`set_surface_ore()`（生成/迁移/测试用直接写）、`mine_one_unit()`（唯一的玩法入口）。
- `mine_one_unit()` 在**同一次调用**里完成“矿格减 1、耗尽时矿种归 0、地面堆 +1、`modified = true`”，并在返回字典中给出新旧值与 `depleted`，避免调用方各自拼装导致不变量分裂。
- 不变量集中在 `SurfaceOre.validate_cell(ore_id, remaining, ground_id, count)`：ID 范围、数量范围、ID 与数量配对、裸矿与地面堆矿种一致（本阶段同格不支持混矿）。`deserialize()` 对四通道逐格跑这条校验，任一格非法即整条记录失败。
- `deserialize(data, with_resources = true)`：
  - 四通道**全有** → 逐格校验后采纳；
  - 四通道**部分存在** → 一律拒绝（不猜“大概是想只存一部分”）；
  - `with_resources = true` 且四通道全缺 → 拒绝（v2 记录必须带通道）；
  - `with_resources = false`（v1 迁移路径）且四通道全缺 → 接受，并把四个数组 resize 成 1024 个 0，保证“任何 ChunkData 实例的四条通道长度恒为 1024”这一不变量成立；真实数值由 `chunk_generator` 确定性重建。
- 坐标校验沿用 02A 第三轮的精确 int32 语义：`_is_coord_component()` 接受 int，或有限、数学上为整、且在 int32 范围内的 float；`3.5`、`INF`、`1e10` 一律拒绝。

### 2.2 确定性生成（`scripts/world/surface_ore.gd`、`chunk_generator.gd`）

- 参数集中在 `surface_ore.gd`：`CELL_REMAINING = 3`、`GENERATOR_VERSION = 1`、`ORE_SEED_IRON = 91001`、`ORE_SEED_COPPER = 92717`、`ORE_FREQUENCY = 0.055`、`IRON_THRESHOLD = 0.58`、`COPPER_THRESHOLD = 0.62`、`INITIAL_CENTER = (0,0)`、`INITIAL_RADIUS = 16`。
- 铁/铜各用一个与地形无关的 `FastNoiseLite` 种子偏移；输出只依赖绝对世界坐标与版本号，不使用全局 RNG，不依赖区块加载顺序或线程完成顺序。
- 海洋（terrain `0`）永不出矿：`fill_chunk()` 在写入前查同一格地形。
- 初始区域保障：`ChunkGenerator.guarantee_cells()` 按固定的 `IRON_ANCHORS` / `COPPER_ANCHORS` 顺序取第一个非海洋格，得到确定性的保底矿点（实测铁 `(2,3)`、铜 `(-3,2)`）。该函数是纯函数，不共享可变缓存（生成会跑在 WorkerThreadPool 上）。
- `ChunkGenerator.generate()` 在地形填充完成后调用 `SurfaceOre.fill_chunk(...)`，地形输出逐格不变（有测试逐格比对纯函数结果与哈希）。
- 写入避免 `PackedByteArray` 的写时复制陷阱：`fill_chunk()` 在本地数组上写满后再一次性赋回。

### 2.3 独立渲染覆盖层（`scripts/world/ore_view.gd`）

- 新增独立 `TileMapLayer`（场景节点名 `OreLayer`），**不复用**地形 tileset，因此既有 atlas 编号（普通 `0..5`、未探索 `6`、暗色 `7..12`）没有位移。
- 自有 14 张瓦片：7 种正常状态（无、铁矿脉、铜矿脉、铁堆、铜堆、铁脉+铁堆、铜脉+铜堆）+ 7 张同名暗色版本（`DIM_OFFSET = 7`）。瓦片由 `Image` 在运行时绘制生成，不新增二进制美术资源，铁=冷灰、铜=橙棕色，堆画成半高的碎石形状以便与“未开采矿脉”区分。
- `_desired_atlas()` 是唯一的迷雾判断点：`UNEXPLORED` 不画、`VISIBLE` 读实时 `ChunkData`、`EXPLORED` 只读 `ExplorationState` 的记忆；任何路径都不会为了刷新记忆去查隐藏区块。
- `apply_chunk` / `refresh_tiles` / `refresh_tile` / `erase_chunk` 由 `ChunkStreamer` 与 `FogController` 驱动；`ops_since_start()` 返回 `{ore_set, ore_erased, drawn_cells}` 的生命周期累计值。
- 覆盖层写入计数由 `ChunkStreamer._record_ore_view_ops()` 负责：每帧在**队列工作之前**和**之后**各采样一次 `ops_since_start()` 的增量并累加，因此 `FogController.refresh_tiles()` 的重绘、单格采矿刷新、区块 apply / erase 全部被计入，而不是只统计 streamer 自己发起的那几次调用。计数同时给出本帧值（`ore_set_this_frame`）与累计值（`ore_set_total`），并暴露在 `get_tile_ops_stats()` 与 `get_debug_stats()` 中。

### 2.4 迷雾与资源记忆（`exploration_state.gd`、`fog_controller.gd`）

- `STATE_VERSION = 2`，`LEGACY_STATE_VERSION = 1`。v1 记录 `[x, y, terrain]`，v2 记录 `[x, y, terrain, surface_ore_id, surface_ore_remaining, ground_ore_id, ground_count]`。
- `deserialize()` 一次只认一种形状：v1 恰好 3 项、v2 恰好 7 项；坐标必须是精确 int32、地形必须是 `-1` 或 `0..5`、资源四元组必须通过 `validate_cell`、坐标不得重复；**全部**校验通过后才用临时字典整体替换 `_cells` 并清空运行时 `_visible`，失败时既有状态原样保留。
- 空对象只表示“没有探索记录”；非空对象必须有合法整数 `version`。
- `fog_controller.refresh_visible()` 只在格子为 `VISIBLE` 时取实时资源并 `mark_visible(tile, terrain, ore)`；`EXPLORED` 的渲染、悬停与命令判定都只走记忆。

### 2.5 采矿命令与工作周期（`colonist.gd`、`colony_exploration.gd`、`exploration_hud.gd`）

- 右键分流：`command_selected_at(world_pos)` 返回 `"mine" / "move" / "none"`；命中可见且有储量的矿格走采矿，其余仍走 MVP-01 的移动，未探索/已探索不可见矿格**不**进入采矿分支。
- 入场格：`mine_approach_tile()` 在矿格八邻域中按欧氏距离取最近，距离相同按固定方向顺序（`APPROACH_ORDER`）破平局；殖民者停在邻格中心，不进入矿格。
- 工作：`colonist.command_mine()` 先 `command_move()` 到入场格，到达后才累计 `work_progress`，每满一个 `work_period`（默认 1.0s）发一次 `work_cycle_finished(colonist, tile)`；控制器收到信号后调用 `streamer.mine_surface_ore(tile)`，成功则刷新覆盖层与迷雾记忆。
- 中断：`cancel_work()` 清空目标与进度，不扣矿、不产出；矿格耗尽、区块不可用、目标失效时停止并清除命令。
- 工作进度是纯运行时状态，**不进存档**（符合规格 2.4）。
- HUD 增加 “Ore under cursor” 一行，数据来自 `surface_ore_info()`，该方法对非 `VISIBLE` 格返回空字典。

### 2.6 存档 `version 1 → 2` 与严格加载（`world_save.gd`）

- 根存档 `VERSION = 2`、`LEGACY_VERSION = 1`；地形 `GENERATOR_VERSION` 保持 `1`；新增独立 `SURFACE_RESOURCE_GENERATOR_VERSION = 1`。地形版本没有因为矿物算法而改动。
- 保存：`serialize()` 增加四个 `*_b64` 字段；`save_world()` 写入 `surface_resource_generator_version`，`_verify_written()` 回读校验该字段；`_normalize_exploration_for_save()` 把 v1 探索 payload 经 `ExplorationState` 迁移成 v2 后再写盘，文件里不会出现版本混杂。
- 加载：
  - `version` 必须是 `1` 或 `2`，其它值直接 `unsupported save version`；
  - v2 必须带 `surface_resource_generator_version` 且等于 1，缺失即整档失败（绝不退回重建路径，否则会把已耗尽的矿复活）；
  - 探索 payload 先用**临时** `ExplorationState` 完整预检，通过后才替换会话状态；
  - `modified_chunks` 逐条 `deserialize(item, not migrating)`，任一条失败 → 整档失败，不部分采纳；
  - v1 迁移：保留已保存的地形 tiles 与 `modified` 标记，只对缺少 `surface_ore_ids_b64` 的记录用 `ChunkGenerator.generate(coord)` 重建四条通道，返回 `migrated_from_version = 1`，下次保存写成 v2。

### 2.7 仅测试用的受控钩子

- `controller.teleport_colonist()`：测试里摆放位置用，避免用移动命令凑位置。
- `controller.debug_set_surface_ore()`：把隐藏格的真实储量改成 9，用来证明“记忆不会被隐藏区块刷新”。
- `controller.set_colonist_work_period()`：把工作周期调成 0.35s 或 6.0s，分别用于正常周期与“未完成即中断”。
- `streamer.set_drain_enabled()`（02A 已有）：冻结统一 FIFO，用于持久化用例的确定性观察。

这些钩子不参与正常玩法路径，均以 `debug_` / 测试辅助命名标注。

### 2.8 加载后恢复迷雾记忆（`colony_exploration.gd`）

`WorldSave.load_world()` 会**校验**探索 payload，但校验通过不等于把记忆装回 `FogController`。这条缝在真实进程重启时被审查发现：`--uf-autoload-save` 启动后，视野只剩出生点周围，远离出生点的 EXPLORED 记忆被静默丢弃。

修复为在两条加载路径上都显式应用：

- `_bind_initial_session()`：`load_world()` 成功后立即 `apply_exploration(result.exploration)`，然后再把 session 交给 streamer；应用失败视为加载失败（`_enter_load_failure`），不启动流送。
- `load_slot(slot)`：读盘成功、`rebind_disk_provider` 之后同样应用，失败则把返回值改成 `ok=false` 并带上具体错误。

顺序很关键：必须在 streamer 开始加载区块之前应用记忆，否则首批区块的迷雾刷新会以“无记忆”的状态写一遍覆盖层。

## 3. 实测结果

### 3.1 汇总

| 套件 | 命令入口 | 结果 | 日志 |
|---|---|---|---|
| MVP-02B 全量（headless） | `ore_loop_test.tscn --uf-ore-mode=full` | **148/148 PASS** | `ore_full.stdout/stderr.log` |
| MVP-02B 全量（图形 + HUD + 截图） | 同上，去掉 `--headless`，加 `--uf-mvp-hud --uf-ore-shot-prefix=` | **151/151 PASS**（含 3 张截图检查） | `ore_full_graphical.*`、`shot_0*.png` |
| 跨进程重启-准备 | `--uf-ore-mode=prepare --uf-save-slot=mvp02b_restart` | **9/9 PASS** | `restart_prepare.*` |
| 跨进程重启-校验（新进程） | `--uf-ore-mode=verify --uf-autoload-save` | **10/10 PASS** | `restart_verify.*` |
| 坏档启动-ore | `--uf-ore-mode=broken-start --uf-broken-kind=ore` | **17/17 PASS** | `broken_start_ore.*` |
| 坏档启动-exploration | `--uf-broken-kind=exploration` | **17/17 PASS** | `broken_start_exploration.*` |
| 坏档启动-missing-channel | `--uf-broken-kind=missing-channel` | **17/17 PASS** | `broken_start_missing-channel.*` |
| 反向验证（故意注回旧行为） | 移除两处 `apply_exploration` 后重跑 full / verify | **1 FAIL + 2 FAIL**（应失败） | `counterproof_full.*`、`counterproof_verify.*` |
| MVP-02A 持久化回归 | `persistence_test.tscn --uf-persist-mode=full` | **174/174 PASS** | `persistence_full.*` |
| MVP-01 headless | `colony_exploration_test.tscn --uf-mvp-auto` | **31/31 PASS** | `mvp01_headless.*` |
| MVP-01 图形 | 同上 + `--uf-mvp-hud --uf-mvp-shot-prefix=` | **38/38 PASS**（7 张截图） | `mvp01_graphical.*` |
| TileMap 预算 | `tile_budget_test.tscn` | **28/28 PASS**，`max_frame_ops=1024`、`budget_exceeded=0` | `tile_budget.*` |
| 区块核心 | `--script res://scripts/world/test_chunk_core.gd` | **12/12 PASS** | `regress_chunk_core.*` |
| 存档往返（native / vecs） | `--script res://scripts/world/test_save_roundtrip.gd -- --backend=` | **14/14 PASS ×2** | `regress_save_*.stdout.log`、`save_roundtrip_report_*.json` |
| ECS 门面（native / vecs） | `--script res://scripts/ecs/test_ecs_facade.gd -- --backend=` | **17/17 PASS ×2** | `regress_ecs_*`、`ecs_facade_report_*.json` |

所有 JSON 报告的 `ok=true` 与 `[FAIL]` 计数为 0 是分别核对的，见第 5 节。本轮所有数字都来自 HEAD `ae2d23c`，`RUN_HEAD.txt` 记录了运行时 `git rev-parse HEAD` 的输出。

### 3.2 关键观测值（来自实际运行，非推算）

- 保底矿点：`guarantee_cells` → `{(2,3): 1 铁, (-3,2): 2 铜}`，两格 terrain 均非 0。
- 稀疏度：初始 2×2 区块共 4096 格，含矿 32 格（`gen_ore_is_sparse`），海洋含矿 0 格（`gen_no_ore_in_ocean`）。
- 初始半径 16 内：铁 `6` 格、铜 `7` 格（`gen_initial_region_iron/copper`）。
- 地形不变：`gen_terrain_unchanged`（逐格比对纯函数 + 整体哈希）、`gen_ore_does_not_change_terrain_hash`、`save_terrain_hash_preserved` 全部通过。
- 采矿序列（`IRON_TILE`）：`3/0 → 2/1 → 1/2 → 0/3`（剩余量/地面堆数量），单位周期 0.35s（测试参数；默认 1.0s）。
- 中断：未满一个周期就改移动命令 → 剩余量仍 3、地面堆 0，命令已清除。
- 隐藏格隔离：把已探索不可见格的真实储量从 2 改成 9，记忆仍为 2，悬停无数据、不可下达采矿命令、渲染为 `dim_iron_both`；随后存盘读取该格的 exploration 记录仍是 `[x, y, terrain, 1, 2, ...]`，即**存的是记忆不是实时值**。
- 存档实况（`user://saves/mvp02b_ore/world.json`，本轮 headless 运行）：`version=2`、`surface_resource_generator_version=1`、`modified_chunks=2`、`exploration.version=2`、`cells=903`，文件 `101141` 字节（探索格数随殖民者路径在 900 上下浮动，上一次运行为 908 格 / 101626 字节）。

### 3.3 真实“保存 → 新进程 → 加载”

`prepare` 进程开采 1 个单位后写到 `mvp02b_restart`；`verify` 是**另一个进程**，带 `--uf-autoload-save` 启动，由真实的自动加载路径读盘：

- `verify_autoload_ok`、`verify_restored_chunks=2`；
- 区块激活后实时值为 `{ore_id:1, remaining:2, ground_id:1, ground_count:1}`；
- 用全新的 `WorldSave` 实例再读磁盘，得到同一组值（`verify_file_state`）；
- 重启后殖民者无工作目标、进度 0（工作进度不入档）。

**远离出生点的记忆恢复**（本轮新增，`prepare` 与 `verify` 各 5 条）：

1. `prepare` 在世界 `(128,128)`（离出生点 128 格，远超初始半径 16）取一格非海洋地形，把殖民者传送过去、等待区块激活，注入铁矿 `remaining=2`；
2. 记录该格变为 `EXPLORED` 后的记忆快照，存盘后从**文件里**读回该格记录：`[128, 128, 2, 1, 2, 0, 0]`，即 `ore_id=1`、`ore_remaining=2` 确实写进了档；
3. `verify` 新进程启动后，该格 `tile_state=1`（EXPLORED）、`get_remembered_ore` 返回 `{ore_id:1, ore_remaining:2}`，与存盘一致；
4. 把相机移到该格、等区块激活后，覆盖层渲染类型为 `dim_iron_vein`（暗色记忆），说明绘制走的是记忆而非实时数据。

### 3.4 坏档启动（3 个独立进程）

三种 v2 坏档（非法矿种 ID、探索 payload 版本 3、缺一条资源通道）都表现为：

- 自动加载返回失败、`load_failed` 与 `save_blocked` 均为真、错误信息是具体诊断字符串（如 `modified_chunks[0] does not decode into a 32x32 chunk with resources`、`exploration version 3.0 != 2`）；
- 拒绝保存且提示 `save blocked: ... call start_new_world() to abandon it`；
- 180 帧内 `active_chunks=0`、`generated=0`：没有流送、没有生成替代世界；
- 原文件 sha256 不变；
- `start_new_world()` 后恢复：`active=49`、新槽可保存，原坏档 sha256 仍不变。

### 3.5 覆盖层操作计数（`ore_overlay_ops_accounted`）

`full` 结束时的观测值：

```
ore_set_this_frame=4, ore_erased_this_frame=0,
ore_set_total=17, ore_erased_total=2,
view_applied=655360, view_erased=461824, view_refreshed=1564,
max_frame_ops=1024, budget_exceeded=0
```

断言要求 `ore_set_total > 0 且 ore_erased_total > 0`，即两条路径都有真实写入被记录。此前只统计 streamer 自己发起的调用，`FogController.refresh_tiles()` 的重绘完全不计入，计数偏小且不可信。

### 3.6 反向验证：新断言确实能抓住旧行为

把两处 `apply_exploration` 临时注回旧行为（不应用存档里的探索 payload），重新运行：

| 运行 | 结果 | 失败断言 |
|---|---|---|
| `verify`（新进程 + `--uf-autoload-save`） | 8/10，`ok=false` | `verify_exploration_memory_restored {tile:(128,128), state:0, memory:{ore_id:0,...}}`、`verify_explored_ore_renders_from_memory none` |
| `full`（headless） | 147/148，`ok=false` | `load_slot_restores_exploration saved=323 restored=308` |

即：没有修复时 `(128,128)` 直接退回 `UNEXPLORED`、记忆为空、覆盖层不绘制；`load_slot` 也不会把清空后的状态补回来（只剩流送过程中新看到的 308 格，少于存档的 323 格）。日志见 `counterproof_verify.*` 与 `counterproof_full.*`。验证完成后代码已 `git checkout` 还原，随后所有正式运行都在修复后的代码上重跑。

## 4. 实现期间自查发现并修复的真实缺陷：JSON 数字类型

第一版严格校验写成 `typeof(version) != TYPE_INT`，在真实读盘路径上**会把所有正常存档判为损坏**：Godot 的 `JSON.parse_string()` 只还原出一个数字类型，`2` 读回来是 `2.0`。真实运行立刻暴露：`save_depleted_vein_in_file={}`、`migrate_load_ok` 等 17 项断言失败，日志为 `save version is not an integer`。

修复方式不是“放宽成 `int()` 截断”，而是精确整数语义：

- `WorldSave._is_version_number()`：接受 int，或有限、数学上为整、非负且在范围内的 float；`2.5`、`"2"`、`NAN` 依旧拒绝。
- `ExplorationState._is_int()`：同样接受整值 float，拒绝 `1.5` 与字符串。
- 对应测试从“float 必须被拒绝”改为两条：`explore_integral_float_accepted`（`2.0` / `1.0` 正常受理并归一为 int）与 `explore_fractional_field_rejected`（`1.5` 拒绝）、`explore_string_field_rejected`。

这条也解释了为什么 02A 阶段没暴露：02A 的探索 payload 测试直接喂内存字典，没有经过 JSON 往返。

## 5. 日志检查

按 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]` 逐份统计，全部 36 份日志（18 次运行，stdout/stderr 各一份）的 `WARNING`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded` 均为 0；`[FAIL]` 只在两份**故意的**反向验证日志里出现（1 条、2 条），其余 16 次运行均为 0。`ERROR` 只出现在四类受控位置：

| 类别 | 出现位置 | 说明 |
|---|---|---|
| `Capture not registered: 'beehave'.` | 每次进程退出各 1 条 | 插件退出清理路径，02A 已记录的历史基线，未改动插件 |
| 故意注入的保存失败 | `ore_full`、`ore_full_graphical`、`counterproof_full` 各 1 条 | stdout 先打印 `[EXPECTED_FAILURE_INJECTION] ... world.json replaced by a directory`，随后断言的正是 `save_slot == false` 且 dirty 保留 |
| 故意构造的坏档拒绝 | `ore_full` 5 条、`broken_start_*` 各 3 条、`persistence_full` 11 条 | 每条都对应“必须失败”的断言，错误串即断言依据 |
| `Invalid color name: (...)` | 仅 `regress_save_vecs` 70 条 | vecs 后端既有行为，02A 同项也是 70 条，与本次改动无关 |

明细见 `docs/technical/evidence/mvp02b/log_analysis.md`。

## 6. 未解决的问题与限制

1. **`OreLayer` 的写入只做计数，不纳入 1024 ops/帧预算。** 覆盖层在区块应用时一次性绘制该区块的矿物格（最多 1024 格，实际通常个位数），不做分帧限流。本轮已让写入量可观测（`ore_set_total` / `ore_erased_total` / 本帧值），但 `tile_budget_test` 仍只对 `ChunkStreamer` 的地形写入设阈值。当前密度下未观测到掉帧（图形运行 FPS 39–56），这是一条未量化的假设，不是已知的达标结论。
2. **没有碰撞与寻路。** 入场格可能落在未来不可通行地形上；本阶段殖民者直线移动，规格明确不宣称障碍规避。
3. **探索 payload 体积线性增长。** v2 每格 7 个数字，约 900 格探索记录已占存档约 88KB（总 101KB）。本阶段不做压缩，后续若探索范围很大需要重新设计（例如分块存储或位压缩）。
4. **同格混矿不支持。** 一格只能有一种矿种 + 同矿种地面堆，`validate_cell` 会拒绝“铁矿脉 + 铜堆”。
5. **记忆可过期**是设计选择：`EXPLORED` 格不刷新，玩家看到的是最后观察值，规格允许。
6. **工作进度不入档**：未完成周期在重启后直接丢失（规格要求），但也意味着“保存后立刻退出”会白干一个周期。

## 7. 未运行的项目

- 未做长时间 soak（>10 分钟连续采矿/移动）与内存增长测量。
- 未做多线程竞争压力测试（区块生成在工作线程，但本次只验证了确定性，没有构造高并发重复生成的竞态用例）。
- 未测量 `OreLayer` 在极高矿密度（人为注入整块全矿）下的绘制耗时。
- 未在非 Windows 平台运行（Linux/macOS 未验证）。
- 未做美术资源替换：当前铁/铜/堆都是运行时绘制的占位图形。

## 8. 证据清单

`docs/technical/evidence/mvp02b/`：

- 运行日志：`ore_full.*`、`ore_full_graphical.*`、`restart_prepare.*`、`restart_verify.*`、`broken_start_{ore,exploration,missing-channel}.*`、`persistence_full.*`、`mvp01_headless.*`、`mvp01_graphical.*`、`tile_budget.*`、`regress_{chunk_core,save_native,save_vecs,ecs_native,ecs_vecs}.*`（每项 stdout / stderr 分离）
- 反向验证日志：`counterproof_full.*`、`counterproof_verify.*`（故意注回旧行为，`[FAIL]` 是预期结果）
- HEAD 绑定：`RUN_HEAD.txt`（运行前 `git rev-parse HEAD` → `ae2d23c9a7063ae25067ab6ef540f553b14dd2ff`）
- JSON 报告：`mvp02b_ore_report_headless.json`、`mvp02b_ore_report_graphical.json`、`mvp02b_restart_report.json.prepare/.verify`、`mvp02b_broken_report_*.json`、`mvp02a_persistence_report.json`、`mvp01_evidence_report_{headless,graphical}.json`、`tile_budget_report.json`、`chunk_core_report.json`、`save_roundtrip_report_{native,vecs}.json`、`ecs_facade_report_{native,vecs}.json`
- 截图：`shot_01_depleted_pile_after_reload.png`（耗尽后地面堆，重载后仍为堆）、`shot_02_ore_cluster_visible.png`（视野内矿簇与殖民者）、`shot_03_dim_surface_ore_memory.png`（已探索不可见的暗色记忆）、`mvp01_graphical_0*.png`（MVP-01 三态与负坐标回归）
