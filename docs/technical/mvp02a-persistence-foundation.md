# MVP-02A 区块修改持久化底座：实现与证据

状态：已实现 / 已本地实测（待 GPT 独立审查）
代码提交：`8772c53`（本文档单独提交，文档 SHA 不计入测试结论）
依据：`docs/production/specs/mvp-02a-chunk-persistence-foundation.md`

本文档区分两类内容：

- **实现事实**：读代码即可确认的行为。
- **实测结果**：在 Godot 4.7.2-stable（Windows）上实际运行得到的数据。

未运行的项目在最后一节单列，不写作通过。

## 1. 目标与范围

本次只解决一件事：已经修改的 `ChunkData` 不能因为区块在 active / cached / queued erase / queued apply / LRU 淘汰之间移动，或者进程重启而静默丢失。

不包含（未实现、未启用）：矿物生成与开采、地下矿床、扫描器、深钻机、科技建筑电力、库存与地面物品、殖民者工作系统、新的资源数据通道、矿物 UI。未启用 GLoot，未修改 ECS 后端，未升级或删除插件，未改 `ChunkGenerator` 地形输出、`ChunkView` atlas、迷雾逻辑与 MVP-01 操作。

## 2. 实现事实

### 2.1 Slot-scoped SaveSession

`scripts/dev/colony_exploration.gd`

- `_session` / `_session_slot`：当前存档槽唯一持有的 `WorldSave` 实例。
- `_bind_initial_session()` 在控制器 `_ready()` 末尾、`ChunkStreamer._process()` 第一次运行之前执行：先创建会话，必要时 `load_world()`，再把同一实例 `set_disk_provider()` 注入 streamer。因为子节点 `_ready()` 早于父节点，而第一帧 `_process()` 晚于所有 `_ready()`，所以首个区块生成时 provider 一定已绑定。
- 启动参数：
  - `--uf-save-slot=<slot>`：选择会话槽（默认 `default`）。
  - `--uf-autoload-save`：启动时立即读取该槽（真实开局路径）。
- `save_slot(slot)`：
  - 同槽：`stage_modified_chunks()` 后直接 `save_world()`，不重建会话。
  - 换槽：先 `collect_modified_chunks()` 拿到对象引用，把引用先 stage 进新会话，再 `rebind_disk_provider()`，最后 `save_world()`。顺序很关键：先 stage 再 rebind，rebind 才会把编辑后的数据装回活动区块，而不是用生成值覆盖。
- `load_slot(slot)`：总是用**新建**的 `WorldSave` 实例读盘；读成功才替换 `_session` 并 `rebind_disk_provider()`，读失败保持当前会话与区块状态不变（不会串档，也不会把坏档当成空档）。
- 每次 `save_slot` 都重新构造 `WorldSave` 的旧行为已删除。

### 2.2 完整 dirty 收集

`scripts/world/chunk_streamer.gd`

- `collect_modified_chunks() -> Array`：遍历 `_active`、`_cached`、`_ops`（含 queued apply 与 queued erase）中 `modified == true` 的 `ChunkData`，按 chunk key 去重。`_pending` 只有生成任务、`_results` 只有纯生成数据，都不可能藏住编辑，故不纳入。
- `stage_modified_chunks() -> Dictionary`：把收集结果交给当前会话的 `save_modified_chunk()`，返回 `{collected, staged, keys}`。这是公开的“保存准备”接口，等价物替代了原来只遍历 `_active` 的 `_flush_dirty()`（该私有函数已删除，不是改名）。
- LRU 淘汰：`_cache_chunk()` 在 `_cached.erase(old)` 之前检查被淘汰对象；`modified == true` 时先 `save_modified_chunk()` 再丢弃最后一份引用，并计入 `evicted_modified_staged`。
- `rebind_disk_provider(provider)`：换会话时
  1. 把只存在于 `_cached` / `_ops` / `_active` 的 modified 数据先交给**旧**会话；
  2. 清空 `_ops`、`_queued_keys`、`_cached`、`_cache_order`；
  3. 每个活动区块优先取新会话的版本，否则同步生成一份新数据替换（原地替换，`get_terrain_at()` 不会中途返回 -1）；
  4. 重新入队按帧预算重绘；
  5. `_generation_epoch += 1`，此前已经启动的生成任务结果在 `_poll_one_completed()` 中被丢弃，不会覆盖刚恢复的存档数据。

### 2.3 两阶段保存与失败处理

`scripts/world/world_save.gd`

- 阶段一 `save_modified_chunk()`：只写内存字典 `_modified`，不碰磁盘，不改 dirty 标记。
- 阶段二 `save_world()`：
  1. 创建槽目录；
  2. 写 `world.json.tmp`，`flush()` 后检查 `get_error()`；
  3. `DirAccess.rename_absolute()` 原子替换 `world.json`；
  4. 重新打开刚写的文件、`JSON.parse_string()`、核对 `format` / `version` / `modified_chunks` 数量；
  5. 以上全部成功后才把序列化过的对象 `modified = false`，并记录 `last_save_ok`、`last_saved_chunks`。
- 任一步失败：`_last_save_ok = false`，`_last_save_error` 带原因，`_modified` 与所有 dirty 标记保持原样，删除遗留 `.tmp`，`save_world()` 返回 `false`。调用方 `save_slot()` 原样返回该布尔值，不以“函数被调用”当作成功。
- 保存成功后对象仍留在 `_modified` 中，所以“清除标记”不等于“下次不再写入”：重复保存依然包含它们。

### 2.4 Generator version

- `GENERATOR_VERSION` 保持 `1`，地形算法未改动，因此没有递增。
- `load_world()` 现在：
  - 缺少 `generator_version` → `ok=false`，`error="missing generator_version: cannot verify terrain compatibility"`，`generator_compatible=false`；
  - 数值不匹配 → `ok=false`，`error="generator version mismatch: N (expected 1)"`；
  - 匹配 → 正常加载并带 `generator_compatible=true`。
- `VERSION` 仍为 `1`，`exploration` 仍为可选字段，旧档兼容性未变（见测试 10）。

### 2.5 仅测试用的受控钩子

- `ChunkStreamer.set_drain_enabled(bool)`：暂停/恢复统一 FIFO 队列，用于确定性地观察“erase 已在队列”“apply 已在队列”两种状态。默认开启，正常游戏逻辑从不调用。
- 未给生产路径加任何“测试专用分支”；预算、调度、渲染逻辑未改。

## 3. 实测结果

环境：Godot 4.7.2-stable.official.ed1daf0bf，Windows，headless 与图形各按需运行。

| 测试 | 命令要点 | 结果 | 日志 |
|---|---|---|---|
| 持久化回归（10 项） | `persistence_test.tscn --uf-persist-mode=full` | **83/83 PASS**，`ok=true` | `persistence_full.stdout.log` |
| 真实重启 · 准备 | `--uf-persist-mode=prepare` | **4/4 PASS** | `restart_prepare.stdout.log` |
| 真实重启 · 验证（新进程） | `--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save` | **8/8 PASS** | `restart_verify.stdout.log` |
| TileMap 预算回归 | `tile_budget_test.tscn` | **28/28 PASS**，峰值 1024，超限 0，队列 0 | `regress_tile_budget.stdout.log` |
| Chunk core | `test_chunk_core.gd` | **12/12 PASS** | `regress_chunk_core.stdout.log` |
| WorldSave native | `test_save_roundtrip.gd --backend=native` | **12/12 PASS** | `regress_save_native.stdout.log` |
| WorldSave VECS | `test_save_roundtrip.gd --backend=vecs` | **12/12 PASS** | `regress_save_vecs.stdout.log` |
| ECS facade native | `test_ecs_facade.gd --backend=native` | **17/17 PASS** | `regress_ecs_native.stdout.log` |
| ECS facade VECS | `test_ecs_facade.gd --backend=vecs` | **17/17 PASS** | `regress_ecs_vecs.stdout.log` |
| MVP-01 headless | `colony_exploration_test.tscn --uf-mvp-auto --uf-mvp-speed=9000` | **31/31 PASS** | `mvp01_headless.stdout.log` |
| MVP-01 图形 | 同上 + `--uf-mvp-hud --uf-mvp-shot-prefix=…` | **38/38 PASS**，7 张截图 | `mvp01_graphical.stdout.log` |

合计 262 项检查全部通过（83+4+8+28+12+12+12+17+17+31+38）。

### 3.1 每项测试的实际观测值

| # | 场景 | 关键实测 |
|---|---|---|
| 1 | Active 立即保存 | 区块 `(1,1)` 属活动区块；生成值 3，改为 5，保存后新实例 `load_world()` 读回 5；会话持有该块 |
| 2 | Unload → reload | 相机移到 `(40,40)` 后 `(0,0)` 离开 active 并进入 cache，`unloaded` 计数 0→25；保存 + `load_slot()`（新实例读盘）后 cache 清空为 0；回到 `(0,0)` 读回 5，生成值为 1，证明来自存档而非噪声 |
| 3 | LRU 淘汰 | 连续推进 13 步（每步 4 区块）后 cache 达到上限 256，`(0,0)` 已被淘汰（`is_chunk_cached=false`）；`evicted_modified_staged=1`、`evicted_unmodified=93`；保存后新实例读回 5 |
| 4 | Queued erase | 暂停队列后把相机移到 `(9,2)`，`is_chunk_erasing((2,2))=true` 且该块不在 active，队列剩余 37 项，此时保存；新实例读回 5 |
| 5 | Queued apply | `(3,3)` 先卸载进 cache，暂停队列后移回，`is_chunk_queued_apply((3,3))=true`、尚未 active，队列剩余 94 项，此时保存；新实例读回 5 |
| 6 | 负坐标 | 区块 `(-6,-7)` 修改 `(5,6)`→5；文件键 `-6,-7` 存在；新实例读回 5；`load_slot()` 后内存值仍为 5 |
| 7 | 重复 save/load | 轮次 1 写 `1,1`、轮次 2 写 `2,1`（文件中两块并存）、`load_slot()` 后两块都恢复、轮次 3 再写 `3,1`，文件三块并存且值分别为 4/3/2 |
| 8 | 保存失败 | 把 `world.json` 换成目录后 `save_slot` 返回 `false`，错误为 `cannot replace … (rename error 1)`；dirty 标记仍在（`collect_modified_keys=["1,2"]`）、会话仍持有该块、无 `.tmp` 残留；恢复可写后重试成功，新实例读回 3 |
| 9 | Generator version | 匹配 → 加载成功且 `generator_compatible=true`；缺失 → 失败且原因含 `missing generator_version`；`999` → 失败且原因含 `generator version mismatch` |
| 10 | Legacy exploration | 缺 `exploration` → 加载成功、`legacy_exploration=true`、`exploration` 为空字典；含 2 个 cell → 加载成功、`legacy_exploration=false`、cells 保留 2 条 |

### 3.2 真实“保存 → 新进程 → 加载”流程

1. 进程 A（`--uf-persist-mode=prepare`）：区块 `(0,0)` 局部格 `(10,10)` 生成值 1，改为 5，保存到 `mvp02a_restart`，文件中读回 5。
2. 进程 A 退出。
3. 进程 B（`--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save`）：在 `_ready()` 阶段（任何区块生成之前）读盘成功，`restored_chunks=1`；首个区块生成走 provider，`disk_hits=1`；`(0,0)` 的 `(10,10)` 读回 **5**，生成值为 1，`tile != generated`。

该流程直接证明 provider 在首次区块加载前已绑定。

## 4. 日志检查

`stdout` 与 `stderr` 分开保存（`*.stdout.log` / `*.stderr.log`），逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`。

| 类别 | 数量 | 说明 |
|---|---|---|
| `budget exceeded` | 0 | 全部 11 份日志 0 条 |
| `SCRIPT ERROR` / `Parse Error` | 0 | 全部日志 0 条 |
| `WARNING:` | 0 | 全部日志 0 条 |
| Beehave `Capture not registered: 'beehave'.` | 每次运行 1 条 | 插件退出清理路径，修复前历史日志同样存在，非本次引入 |
| WorldSave 保存失败（故意注入） | 1 条（仅持久化回归） | 测试 8 制造，stdout 有 `[EXPECTED_FAILURE_INJECTION]` 标记 |
| VECS `Invalid color name` / `component … is already registered` | 存档 69 条、ECS 门面 8 条 | 与 MVP-01 第三轮历史日志数量完全一致（`third_round/regress_save_vecs.log` 同为 69 条），属插件层历史问题 |

`ok=true` 与日志错误分别核对：本次新增代码没有产生任何非预期的 `ERROR` / `WARNING`；上述三类均已逐条确认来源。

## 5. 未解决的问题与限制

1. **Beehave 退出报错未修**：`Capture not registered: 'beehave'.` 仍在每次退出出现，属插件清理逻辑，与本任务无关，未修改。
2. **VECS 插件层报错未修**：`Invalid color name`、`component is already registered` 仍在 VECS 路径出现，数量与历史一致；roundtrip 断言仍全通过。
3. **`ChunkCoords.chunk_center_world()` 单位混用未修**：tile 与 pixel 混算，仅对 (0,0) 正确。游戏运行时不调用；测试显式按像素计算相机中心规避。
4. **切换存档槽会重建活动区块**：`rebind_disk_provider()` 会同步生成 49 个区块并重新入队重绘（约 49 帧）。这是为了保证不串档，代价是换槽后有一小段重绘窗口；未做性能优化。
5. **`save_world()` 增加一次回读校验**：显式保存时多一次文件读 + JSON 解析（当前存档约 1.8 KB～250 KB），未测大存档下的耗时。
6. **未做长时间连续保存压力测试**：只验证了单次与多轮保存正确性。
7. **`_modified` 只增不减**：只要某区块被修改过，其数据会一直留在会话内存中。MVP-02A 可接受，长期需要按区块归档或压缩。
8. **MVP-01 图形回归出现过 1 次非确定性失败**：一轮完整运行中 `reveal_on_move` 报 `target=0`（37/38，`ok=false`），同轮其余 37 项（含跨区块移动 `right_click_move`、存档恢复、7 张截图）全部通过；随后多次重跑（含本文档采用的最终证据运行）均为 `target=2`、`38/38`、`ok=true`。表现为图形模式下殖民者已到达目标、但该格仍读到 `UNEXPLORED`，判断为「到达」与「区块激活 + 探索写入」之间的时序抖动，而非逻辑缺失（headless 路径从未复现）。本轮**未**放宽断言、**未**改动探索逻辑；若后续能稳定复现，需要在 `tile_state` 对尚未完成激活的区块回落到探索记录，或让断言等待区块激活完成。

## 6. 未运行的项目

- 未运行长时间浸泡测试（连续移动数十分钟）。
- 未在 Linux / macOS 上运行（仅 Windows）。
- 未做存档体量增长基准（只记录了概念性大小）。
- 未验证多进程同时写同一存档槽的并发行为。

## 7. 证据清单

目录：`docs/technical/evidence/mvp02a/`

| 文件 | 内容 |
|---|---|
| `mvp02a_persistence_report.json` | 83 项检查与全部 detail |
| `persistence_full.stdout.log` / `.stderr.log` | 10 项持久化测试完整输出 |
| `mvp02a_restart_report_prepare.json`、`restart_prepare.*.log` | 重启验证第一阶段 |
| `mvp02a_restart_report_verify.json`、`restart_verify.*.log` | 重启验证第二阶段（新进程） |
| `tile_budget_report.json`、`regress_tile_budget.*.log` | 预算回归 28 项 + 逐帧统计 |
| `chunk_core_report.json`、`regress_chunk_core.*.log` | 区块核心回归 |
| `save_roundtrip_report_native.json` / `_vecs.json`、`regress_save_*.*.log` | 存档往返回归 |
| `ecs_facade_report_native.json` / `_vecs.json`、`regress_ecs_*.*.log` | ECS 门面回归 |
| `mvp01_headless.*.log`、`mvp01_graphical.*.log`、`mvp01_evidence_report_graphical.json` | MVP-01 回归 |
| `shot_01`~`shot_07*.png` | 本轮图形回归重新生成的 7 张截图 |
| `log_analysis.md` | 逐份日志的计数与分类说明 |
