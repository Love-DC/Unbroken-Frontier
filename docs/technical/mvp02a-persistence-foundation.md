# MVP-02A 区块修改持久化底座：实现与证据

状态：已实现 / 已本地实测 / 已按两轮独立审查意见修复（槽隔离、坏档静默丢弃、读档失败后写盘）
代码提交：`8772c53`（原始实现）、`624a211`（槽隔离修复 + 测试 11）、本轮（严格加载 + fail-closed + 测试 12/13，见第 9 节）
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
  - 换槽：先把**当前槽**的修改落进当前槽自己的文件（`_commit_session`），再为目标槽新建会话；目标槽已存在则先 `load_world()` 读盘，不存在则按新世界初始化。随后 `rebind_disk_provider()` 并提交目标槽。旧槽的区块不会被 stage 进新会话（详见 2.6 与第 8 节）。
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

### 2.6 存档槽隔离（审查修复）

`save_slot(other_slot)` 的语义是**切换世界**，不是“把当前世界另存一份”。实现顺序固定为：

1. `_commit_session(当前会话, 当前迷雾)`：把当前槽的修改写进**当前槽自己的** `world.json`。失败则直接返回 `false`，provider 一动不动——旧世界仍在内存与磁盘上可用。
2. 为目标槽 `new WorldSave(slot)`：
   - `has_save_file()` 为真 → `load_world()`；失败（版本不符、JSON 损坏等）→ 记录 `last_switch_error` 并返回 `false`，当前会话与区块保持原样。
   - 为假 → 目标槽是全新世界，没有任何区块与探索数据。
3. `rebind_disk_provider(目标会话)`：活动区块只从目标会话恢复或重新生成，**不会** stage 任何来自旧槽的对象。
4. `_commit_session(目标会话, 目标槽自己的 exploration)`：写目标槽。失败则把 `_session`、`_session_slot` 与 provider 全部回滚到旧会话，旧世界继续可用。
5. 成功后 `apply_exploration(目标槽的 exploration)`：内存迷雾换到目标槽的状态，后续同槽保存不会再写回旧槽的视野数据。

因此三条不变式成立：旧槽的修改只进旧槽文件、新槽只含自己的数据、任何一步失败都不改变当前世界。

### 2.7 严格加载（第二轮审查修复）

`load_world()` 先把 `modified_chunks` 的每条记录解码进**临时字典**，任一记录失败就整次加载失败：

| 拒绝条件 | 报错 |
|---|---|
| 容器不是数组 | `modified_chunks is not an array` |
| 条目不是对象 | `modified_chunks[i] is not an object` |
| 解不出 32×32 数据 | `modified_chunks[i] does not decode into a 32x32 chunk` |
| 键为空 | `modified_chunks[i] has an empty key` |
| 同键重复 | `duplicate chunk record: <key>` |

只有全部通过才 `_modified = decoded`。也就是说，一次失败的加载**不会**动到会话已有的数据——原来“先 clear 再循环”的写法会先抹掉合法数据。

`ChunkData.deserialize()` 同步严格化：`coord` 必须是长度 2 的坐标数组、`tiles_b64` 必须是字符串、解码后必须正好 1024 字节；全部校验通过后才赋值，不留下半填充实例。坐标的“精确 int32”规则见第 10 节（第三轮审查追加）。

### 2.8 读档失败 fail-closed（第二轮审查修复）

`--uf-autoload-save` 路径下，`load_world()` 失败时控制器**不进入游戏**：

1. `_load_failed = true`，`_load_failed_error` 记录原因；
2. `_session = null`，provider 置空；
3. `_streamer.set_process(false)`——不生成任何区块，避免“一个生成出来的世界看起来像读档成功”；
4. `push_error` 说明哪个槽、为什么失败。

`save_slot()` 首行检查 `save_blocked()`，阻断期间一律返回 `false`，因此不可能把生成的世界写回原槽。`load_slot()` 失败同样进入阻断态（成功则解除）。

唯一出口是显式 `start_new_world(slot)`：换槽、清标记、rebind、恢复 `_streamer`。没有隐式恢复路径。

## 3. 实测结果

环境：Godot 4.7.2-stable.official.ed1daf0bf，Windows，headless 与图形各按需运行。

| 测试 | 命令要点 | 结果 | 日志 |
|---|---|---|---|
| 持久化回归（13 项） | `persistence_test.tscn --uf-persist-mode=full` | **174/174 PASS**，`ok=true` | `persistence_full.stdout.log` |
| 真实重启 · 准备 | `--uf-persist-mode=prepare` | **4/4 PASS** | `restart_prepare.stdout.log` |
| 真实重启 · 验证（新进程） | `--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save` | **8/8 PASS** | `restart_verify.stdout.log` |
| 坏档启动 · 畸形区块 | `--uf-persist-mode=broken-start --uf-broken-kind=chunk --uf-save-slot=mvp02a_broken_start --uf-autoload-save` | **17/17 PASS** | `broken_start_chunk.*.log` |
| 坏档启动 · 版本不符 | 同上，`--uf-broken-kind=version` | **17/17 PASS** | `broken_start_version.*.log` |
| 坏档启动 · 损坏 JSON | 同上，`--uf-broken-kind=json` | **17/17 PASS** | `broken_start_json.*.log` |
| TileMap 预算回归 | `tile_budget_test.tscn` | **28/28 PASS**，峰值 1024，超限 0，队列 0 | `regress_tile_budget.stdout.log` |
| Chunk core | `test_chunk_core.gd` | **12/12 PASS** | `regress_chunk_core.stdout.log` |
| WorldSave native | `test_save_roundtrip.gd --backend=native` | **12/12 PASS** | `regress_save_native.stdout.log` |
| WorldSave VECS | `test_save_roundtrip.gd --backend=vecs` | **12/12 PASS** | `regress_save_vecs.stdout.log` |
| ECS facade native | `test_ecs_facade.gd --backend=native` | **17/17 PASS** | `regress_ecs_native.stdout.log` |
| ECS facade VECS | `test_ecs_facade.gd --backend=vecs` | **17/17 PASS** | `regress_ecs_vecs.stdout.log` |
| MVP-01 headless | `colony_exploration_test.tscn --uf-mvp-auto --uf-mvp-speed=9000` | **31/31 PASS** | `mvp01_headless.stdout.log` |
| MVP-01 图形 | 同上 + `--uf-mvp-hud --uf-mvp-shot-prefix=…` | **38/38 PASS**，7 张截图 | `mvp01_graphical.stdout.log` |

合计 404 项检查全部通过（174+4+8+17+17+17+28+12+12+12+17+17+31+38）。第三轮新增 23 项（持久化 151→174：坐标校验探针 9、合法整数浮点加载 4、小数坐标坏档 10）；其余套件在同一 HEAD 上重跑，数量与上轮一致。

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
| 11 | 存档槽隔离（A/B/C + 两条失败路径） | A 写入 `(1,1)` 的 5 并保存；再改一格 `(1,1)` 局部 `(4,4)` 为 2 **但不保存**，随后 `save_slot(B)`：该未保存修改被落进 A 的文件（`file_tile=2`），B 的会话无 `1,1`、内存读到生成值 4（A 写的是 5）、B 文件键为空。B 改写 `(2,2)` 为 3 并保存后：新 `WorldSave(A)` 只有 `["1,1"]` 且两格分别为 5/2，新 `WorldSave(B)` 只有 `["2,2"]` 且 `(1,1)` 为 CHUNK_MISSING。来回切换 A/B：A 内存读到 5、`(2,2)` 为生成值；切到已存在的 B 读到 3、`(1,1)` 为生成值。全新 C：`modified_chunk_count=0`、文件无修改块、`(1,1)` 为生成值。目标槽 `version=99`：切换返回 `false`、error 含 `could not be loaded`、`session_slot` 不变、世界仍可读。当前槽写盘被阻断：切换返回 `false`、error 含 `could not be saved`、`session_slot` 不变 |
| 12 | 目标槽写盘失败回滚（provider 已切换） | X 槽写 `(3,1)` 局部 `(6,7)`=4 并保存；把 Y 槽 `world.json` 换成目录（`has_save_file=false`，看起来是全新槽），`save_slot(Y)`：返回 `false`、error 含 `could not be saved`、`session_slot` 回到 X、会话仍持有该块；等 120 帧后 `(6,7)` 读到 **4**（证明 provider 已回滚到 X 的会话，不是重新生成的值 2）；迷雾统计与切换前逐字节相同；Y 没有写出文件；解除阻断后 `save_slot(X)` 成功且新实例读回 4 |
| 13 | 严格加载（畸形/重复/小数坐标） | 坐标探针：`[1,-2]`、`[1.0,-2.0]`、int32 边界 `[2147483647,-2147483648]` 接受；`[3.5,-1]`、`NaN`、`INF`、`[2147483648,0]`、`[-2147483649,0]`、`[1e30,0]` 全部拒绝。坐标写成 `[1.0,2.0]` 的存档正常加载（键 `1,2`，tile=6）。健康档 2 条记录 → 加载成功、`modified_chunk_count=2`、tile=7；正常头部 + 1 条畸形记录 → 加载失败、error 含 `modified_chunks[1]`、`modified_chunk_count=0`（不采纳部分会话）；对同一实例再加载仍失败且**已 stage 的 1 条仍在**（不先清后验）；同一坐标两条记录 → 失败、error 含 `duplicate chunk record`、`count=0`；坐标为 `[1.5,-2]` 的存档 → 整档失败、error 含 `modified_chunks[1]`、没有产生被截断的 `1,-2` 区块、原已 stage 的 `5,5`（tile=9）对象与键列表原样保留 |

### 3.2 真实“保存 → 新进程 → 加载”流程

1. 进程 A（`--uf-persist-mode=prepare`）：区块 `(0,0)` 局部格 `(10,10)` 生成值 1，改为 5，保存到 `mvp02a_restart`，文件中读回 5。
2. 进程 A 退出。
3. 进程 B（`--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save`）：在 `_ready()` 阶段（任何区块生成之前）读盘成功，`restored_chunks=1`；首个区块生成走 provider，`disk_hits=1`；`(0,0)` 的 `(10,10)` 读回 **5**，生成值为 1，`tile != generated`。

该流程直接证明 provider 在首次区块加载前已绑定。

### 3.3 坏档启动的实测（三个独立进程）

每种坏档都用一个新进程跑真实启动路径（`--uf-autoload-save`），不靠测试专用入口。驱动作为子节点，`_ready()` 早于控制器，所以坏档在自动读档之前就写好，读到的确实是磁盘上的坏文件。

| 坏档种类 | 加载报错 | `active_chunks` | 存档文件 SHA-256 |
|---|---|---|---|
| 正常头部 + 1 条畸形记录 | `modified_chunks[1] does not decode into a 32x32 chunk` | 0 | 不变 |
| `generator_version = 999` | `generator version mismatch: 999 (expected 1)` | 0 | 不变 |
| 非 JSON 文本 | `save file is not valid JSON` | 0 | 不变 |

三者都验证了：`load_failed=true`、`save_blocked=true`、`save_slot()` 返回 `false` 且 error 含 `save blocked`、等待 180 帧后 `active_chunks=0` 且 `generated=0`（没有偷偷生成一个世界）、原文件 SHA-256 与字节数完全不变。随后显式 `start_new_world("mvp02a_recovered")` 才解除阻断：世界恢复流送（`active_chunks>0`）、`save_slot` 成功、**原始坏档的 SHA-256 仍然不变**。

## 4. 日志检查

`stdout` 与 `stderr` 分开保存（`*.stdout.log` / `*.stderr.log`），逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`。

| 类别 | 数量 | 说明 |
|---|---|---|
| `budget exceeded` | 0 | 全部 15 份日志 0 条 |
| `SCRIPT ERROR` / `Parse Error` | 0 | 全部日志 0 条 |
| `WARNING:` | 0 | 全部日志 0 条 |
| Beehave `Capture not registered: 'beehave'.` | 每次运行 1 条 | 插件退出清理路径，修复前历史日志同样存在，非本次引入 |
| `WorldSave` 保存失败（故意注入） | 5 条（仅持久化回归） | 测试 8 的当前槽阻断、测试 11 的当前槽阻断、测试 12 的目标槽阻断；三处 stdout 均有 `[EXPECTED_FAILURE_INJECTION]` |
| `WorldSave` 加载失败（故意注入） | 5 处注入 / 7 行（仅持久化回归） | 测试 9 的 missing + stale、测试 11 的目标槽 `version=99`、测试 13 的畸形（2 行）/重复/小数坐标；均有 `[EXPECTED_FAILURE_INJECTION]` 标记 |
| 坏档启动的加载失败 | 每份 1~2 条 | `WorldSave` 报告原因，`ColonyExploration` 报告拒绝启动；`json` 档额外 1 条引擎层 `Parse JSON failed`。三份日志均由 `--uf-broken-kind` 刻意制造 |
| VECS `Invalid color name` / `component … is already registered` | 存档 69 条、ECS 门面 8 条（各另有 1 条 beehave，合计 70 / 9） | 与 MVP-01 第三轮历史日志数量完全一致（`third_round/regress_save_vecs.log` 同为 69 条），属插件层历史问题，本轮重跑后数量不变 |

`ok=true` 与日志错误分别核对：本次新增代码没有产生任何非预期的 `ERROR` / `WARNING`；上述三类均已逐条确认来源。

## 5. 未解决的问题与限制

0. **`load_slot()` 切槽时不 flush 当前槽**：`load_slot(other_slot)` 直接丢弃当前槽尚未落盘的修改（rebind 只会把它们交给即将被替换的旧会话，而不写盘）。这与 `save_slot()` 的“先落盘再切换”不同，是加载语义下保留的既有行为，未在本次修改；若需要“加载前自动保存”，应显式先调用 `save_slot(当前槽)`。
1. **Beehave 退出报错未修**：`Capture not registered: 'beehave'.` 仍在每次退出出现，属插件清理逻辑，与本任务无关，未修改。
2. **VECS 插件层报错未修**：`Invalid color name`、`component is already registered` 仍在 VECS 路径出现，数量与历史一致；roundtrip 断言仍全通过。
3. **`ChunkCoords.chunk_center_world()` 单位混用未修**：tile 与 pixel 混算，仅对 (0,0) 正确。游戏运行时不调用；测试显式按像素计算相机中心规避。
4. **切换存档槽会重建活动区块**：`rebind_disk_provider()` 会同步生成 49 个区块并重新入队重绘（约 49 帧）。这是保证不串档的代价；换槽后有一小段重绘窗口，未做性能优化。切换成功后内存迷雾会整体替换为目标槽的状态（`apply_exploration`），画面同样需要一帧重新铺格。
5. **`save_world()` 增加一次回读校验**：显式保存时多一次文件读 + JSON 解析（当前存档约 1.8 KB～250 KB），未测大存档下的耗时。
6. **未做长时间连续保存压力测试**：只验证了单次与多轮保存正确性。
7. **`_modified` 只增不减**：只要某区块被修改过，其数据会一直留在会话内存中。MVP-02A 可接受，长期需要按区块归档或压缩。
8. **MVP-01 图形回归的非确定性失败仍存在**：第二轮修复期间又出现过 1 次 `reveal_on_move target=0`（37/38，`ok=false`），同一命令立即重跑即 `38/38`、`ok=true`（本文档采用后一次作为证据）。表现与首轮一致：图形模式下殖民者已到达目标、但该格仍读到 `UNEXPLORED`，属「到达」与「区块激活 + 探索写入」之间的时序抖动；headless 路径从未复现。本轮**未**放宽断言、**未**改动探索逻辑。若后续能稳定复现，需要在 `tile_state` 对尚未完成激活的区块回落到探索记录，或让断言等待区块激活完成。
9. **严格加载不做“尽力恢复”**：只要 `modified_chunks` 里有一条记录无法解码或键重复，整次加载失败。代价是一条坏记录会让整个存档无法加载；收益是不会出现“少了几块但仍返回成功”的静默丢档。若将来需要抢救式恢复，应做成显式的独立工具，而不是把行为放回默认加载路径。坐标同样按“精确 int32”处理：`1.0` 这类数学整数浮点仍接受，`3.5`、`NaN`、`INF`、超出 int32 的值一律拒绝，不做截断或回绕。
10. **加载失败现在是 `push_error` 级别**：`WorldSave._load_fail()` 会对任何失败原因 `push_error`，因此日志里能直接看到“哪个槽、为什么”。副作用是正常流程中“槽还没建”的探测也会留下 ERROR 行；测试里所有刻意制造的加载失败都带 `[EXPECTED_FAILURE_INJECTION]` 标记。

## 6. 未运行的项目

- 未运行长时间浸泡测试（连续移动数十分钟）。
- 未在 Linux / macOS 上运行（仅 Windows）。
- 未做存档体量增长基准（只记录了概念性大小）。
- 未验证多进程同时写同一存档槽的并发行为。

## 7. 证据清单

目录：`docs/technical/evidence/mvp02a/`

| 文件 | 内容 |
|---|---|
| `mvp02a_persistence_report.json` | 174 项检查与全部 detail |
| `persistence_full.stdout.log` / `.stderr.log` | 13 项持久化测试完整输出 |
| `mvp02a_restart_report_prepare.json`、`restart_prepare.*.log` | 重启验证第一阶段 |
| `mvp02a_restart_report_verify.json`、`restart_verify.*.log` | 重启验证第二阶段（新进程） |
| `mvp02a_broken_report_{chunk,version,json}.json`、`broken_start_*.*.log` | 三种坏档启动验证（各 17 项） |
| `tile_budget_report.json`、`regress_tile_budget.*.log` | 预算回归 28 项 + 逐帧统计 |
| `chunk_core_report.json`、`regress_chunk_core.*.log` | 区块核心回归 |
| `save_roundtrip_report_native.json` / `_vecs.json`、`regress_save_*.*.log` | 存档往返回归 |
| `ecs_facade_report_native.json` / `_vecs.json`、`regress_ecs_*.*.log` | ECS 门面回归 |
| `mvp01_headless.*.log`、`mvp01_graphical.*.log`、`mvp01_evidence_report_graphical.json` | MVP-01 回归 |
| `shot_01`~`shot_07*.png` | 本轮图形回归重新生成的 7 张截图 |
| `log_analysis.md` | 逐份日志的计数与分类说明 |

## 8. 审查发现：存档槽串档与修复

### 8.1 问题

GPT 独立审查指出 `save_slot(slot)` 在换槽时的顺序如下：

1. 从当前 `ChunkStreamer` 收集修改区块；
2. 为 `slot` 新建 `WorldSave`；
3. 把第 1 步收集到的对象 `stage_chunks()` 进**新**会话；
4. `rebind_disk_provider(新会话)`。

第 3 步把旧槽 A 的世界修改直接写进了新槽 B 的会话，随后 `save_world()` 落盘，B 从此含有 A 的区块。这违反 MVP-02A 的槽隔离要求。

成因：旧实现把“另存为”和“切换世界”当成同一件事，认为必须先 stage 才能让 rebind 装回编辑后的数据；实际上 rebind 只需要从**目标会话**恢复，不需要旧会话的对象。

### 8.2 修复

按 2.6 的五步顺序重写 `_switch_slot_and_save()`：

- 当前槽先落进自己的文件（未保存的修改不会丢，也不会流到别处）；
- 目标槽存在则读盘、不存在则新世界；
- 不在任何位置 stage 旧槽对象；
- 目标提交失败时回滚会话与 provider；
- 成功后把内存迷雾切换为目标槽的数据。

新增 `last_switch_error()`，让调用方能区分“切换失败”与“同槽保存失败”。

### 8.3 测试有效性的验证

为确认新测试真能捕获该缺陷，而不仅仅是“改完恰好通过”，把修复前的两步（收集 → stage 进目标会话）临时注回代码并运行：

```
[FAIL] t11_b_session_has_no_a_chunk session
[FAIL] t11_b_regenerates_a_tile tile=5 generated=4 (A wrote 5)
[FAIL] t11_b_file_has_no_a_chunk ["1,1"]
[FAIL] t11_b_file_only_own_chunk ["1,1", "2,2"]
[FAIL] t11_b_file_has_no_a_tile chunk missing in B
[FAIL] t11_existing_b_has_no_a_edit tile=5 (A wrote 5)
[MVP02A_PERSISTENCE_RESULT] ok=false passed=115/121 mode=full
```

6 项失败全部集中在“B 里出现了 A 的 `1,1`”，与审查描述的现象一致。移除注入后重跑即 121/121。

### 8.4 对 MVP-01 回归的连带适配

`save_slot()` 换槽语义收紧后，`exploration_driver.gd` 里原本 `save_slot("mvp01_test")` 的写法变成了“从 `default` 槽切换到全新 `mvp01_test`”，存档里自然没有探索数据（干净环境下实测 `[FAIL] save_contains_exploration cells=0`）。

适配方式：保存 / 读取往返改用当前会话槽 `session_slot()`，**断言一条未改**、数量仍为 31 / 38。这是测试代码的槽选择调整，不是放宽校验。

验证数据：headless 31/31 `ok=true`；图形 38/38 `ok=true`，7 张截图重新生成。

## 9. 第二轮审查：坏档被静默丢弃 / 读档失败后仍写盘

审查针对 HEAD `b5f4917`，结论“暂不建议验收；修复后复审”，两条 High + 一条 Medium。三条都已修复。

### 9.1 High：损坏的区块记录被静默跳过

**问题**：`load_world()` 里 `ChunkData.deserialize()` 对坏数据返回 `false`，但循环只是跳过这一条，`ok` 仍为 `true`、`restored_chunks` 变小。流送层随后为这一块重新生成程序化地形；下次保存只序列化存活下来的条目，玩家原本的修改**永久消失**，而日志里一行错误都没有。

**修复**：

- `ChunkData.deserialize(data: Variant)` 改为严格解码：逐字段校验类型（`coord` 必须是长度 2 的数字数组、`tiles_b64` 必须是字符串、解码后必须正好 `1024` 字节），**全部通过后才赋值**，不再留下半填充实例。
- `load_world()` 先把记录解码进临时字典 `decoded`，任何一条“不是对象 / 解不出来 / 键为空 / 键重复”都直接返回失败；**只有全部校验通过才 `_modified = decoded`**。原来先 `_modified.clear()` 再循环的写法删除——那会让一次失败的加载抹掉会话已有的合法数据。
- 所有加载失败改走 `_load_fail()`，带槽名 `push_error`，不再无声返回。

### 9.2 High：自动读档失败后仍用空会话继续跑

**问题**：`_bind_initial_session()` 在 `--uf-autoload-save` 下把 `load_world()` 的返回值存进 `session_autoload_result` 后**从不检查**。版本不匹配或 JSON 损坏时，空会话照样被绑定为 provider，场景按生成值开局；玩家随手存一次，**原档就被一个生成出来的世界覆盖**。

**修复（fail-closed）**：

- 加载失败 → `_enter_load_failure()`：置 `_load_failed`、`_session = null`、`set_disk_provider(null)`、**`_streamer.set_process(false)`**，并 `push_error` 说明原因。不绑会话、不生成世界，玩家看到的是明确的失败而不是一个“看起来正常”的新世界。
- `save_slot()` 首行检查 `save_blocked()`，直接返回 `false`，error 为 `save blocked: slot could not be loaded (…); call start_new_world() to abandon it`。
- 唯一出口是显式的 `start_new_world(slot)`：换新槽、清失败标记、rebind、恢复 `_streamer` 处理。没有隐式恢复路径。
- `load_slot()` 失败也会置 `_load_failed`（成功则清除），避免“失败之后下一次保存又写回去”。
- 新增 `load_failed()` / `load_failed_error()` / `save_blocked()` 供 HUD 与测试读取。

### 9.3 Medium：provider 切换后目标槽写盘失败的回滚未被测试覆盖

**修复**：新增测试 12。把目标槽的 `world.json` 换成目录——`has_save_file()` 仍为 `false`，所以切换会完整走到 rebind 之后才在 commit 处失败。断言不只检查 `session_slot()` 字符串，而是验证**真实状态**：

- `chunk_tile(3,1 的 (6,7))` 必须读回 **4**（旧槽会话里的值），而不是重新生成的值 2 —— 证明 provider 真的回滚了；
- `session_has_chunk` 仍为真；
- `get_fog_stats()` 与切换前 `JSON.stringify` 完全一致；
- 目标槽没有产出文件；
- 解除阻断后旧槽仍能保存，新 `WorldSave` 实例读回 4。

### 9.4 测试有效性验证（反向注入）

修复完不算数，要证明测试能抓住原 bug。把旧行为临时写回代码后：

```
[FAIL] t13_malformed_chunk_rejected
[FAIL] t13_error_names_the_entry
[FAIL] t13_no_partial_adoption count=1
[FAIL] t13_rejected_load_fails
[FAIL] t13_rejected_load_keeps_state count=1
[FAIL] t13_duplicate_rejected
[FAIL] t13_duplicate_error
[FAIL] t13_duplicate_no_adoption count=2
[MVP02A_PERSISTENCE_RESULT] ok=false passed=143/151 mode=full
```

坏档启动（畸形区块档）：

```
[FAIL] b_autoload_failed
[FAIL] b_load_failed_flag
[FAIL] b_save_blocked
[FAIL] b_save_refused
[FAIL] b_no_world_streamed active=49
[FAIL] b_no_chunks_generated generated=49
[FAIL] b_original_bytes_intact sha256 unchanged
[FAIL] b_original_still_intact sha256 unchanged after recovery
[MVP02A_BROKEN_START_RESULT] ok=false passed=7/17 mode=broken-start
```

`active=49` 与 `generated=49` 就是审查担心的场景：读档失败后照样生成了 49 个区块，并且原文件的 SHA-256 变了——真被覆盖了。移除注入后恢复 151/151 与 17/17。

### 9.5 本轮改动文件

| 文件 | 改动 |
|---|---|
| `scripts/world/chunk_data.gd` | `deserialize()` 严格化、先校验后赋值、签名改 `Variant` |
| `scripts/world/world_save.gd` | `load_world()` 临时字典 + 整档拒绝；新增 `_load_fail()`；所有失败路径带槽名 `push_error` |
| `scripts/dev/colony_exploration.gd` | fail-closed：`_enter_load_failure()`、`save_blocked()`、`load_failed()`、`start_new_world()`；`save_slot`/`load_slot` 接入 |
| `scripts/dev/persistence_driver.gd` | 新增测试 12（回滚）、13（严格加载）、`broken-start` 模式（3 种坏档） |

## 10. 第三轮审查：小数坐标被静默截断

审查针对 HEAD `ca141c2`，结论为一条 Medium。已修复。

### 10.1 问题

`ChunkData.deserialize()` 用 `_is_number()` 同时接受 `TYPE_INT` 和 `TYPE_FLOAT`，随后直接 `int(pair[0])` 构造 `Vector2i`。因此损坏记录 `coord: [3.5, -1]` 能通过校验并被改写成 `(3, -1)`；`load_world()` 返回成功，下一次保存把**错位的区块坐标**写回磁盘。这与“畸形记录必须整档拒绝”的 fail-closed 目标不符。

### 10.2 修复

`chunk_data.gd` 把 `_is_number()` 换成 `_is_coord_component()`，按精确 int32 校验：

- `TYPE_INT`：必须落在 `[-2147483648, 2147483647]`（`Vector2i` 的 int32 表示范围）。
- `TYPE_FLOAT`：必须 `is_finite()`、数学值为整数（`f == floor(f)`）、且落在同一范围。因此 `1.0` 仍然合法，`3.5`、`NaN`、`INF`、`1e30` 一律拒绝。
- 校验失败即 `return false`，`coord` / `key` / `tiles` / `modified` 的赋值仍在全部校验之后，实例不会被半填充。

`load_world()` 无需改动：`deserialize()` 返回 `false` 时已经走整档拒绝路径，`_modified` 保持原样。

### 10.3 测试 13 新增用例

不只看“会不会失败”，同时证明合法数据没有被打死：

| 组 | 断言 |
|---|---|
| 直接探针（9 项） | `[1,-2]`、`[1.0,-2.0]`、int32 边界 `[2147483647,-2147483648]` 接受；`[3.5,-1]`、`NaN`、`INF`、`[2147483648,0]`、`[-2147483649,0]`、`[1e30,0]` 拒绝 |
| 合法整数浮点落盘（4 项） | 坐标写成 `[1.0,2.0]` 的存档加载成功，键为 `1,2`，读回 tile=6 |
| 小数坐标坏档（10 项） | `[1.5,-2]` 与一条健康记录同档：整档失败、error 指向 `modified_chunks[1]`、`count` 保持 1（不采纳）、没有生成被截断的 `1,-2`、实例原有 `_modified` 的键列表与对象不变、该对象 tile 仍为 9 |

“保留原有 `_modified`”是先用 `save_modified_chunk()` 放一个 `(5,5)` 的块（tile=9）进会话，再触发失败加载，然后比对键列表、对象引用与 tile 值——不是只看计数。

### 10.4 测试有效性验证（反向注入）

把 `_is_coord_component()` 临时改回旧行为（`TYPE_INT || TYPE_FLOAT`，随后 `int()` 截断），同一命令重跑：

```
[FAIL] t13_probe_fractional_rejected [3.5, -1] rejected
[FAIL] t13_probe_nan_rejected NaN rejected
[FAIL] t13_probe_inf_rejected INF rejected
[FAIL] t13_probe_above_int32_rejected 2147483648 rejected
[FAIL] t13_probe_below_int32_rejected -2147483649 rejected
[FAIL] t13_probe_huge_float_rejected 1e30 rejected
[FAIL] t13_fractional_rejected
[FAIL] t13_fractional_error_names_the_entry
[FAIL] t13_fractional_no_partial_adoption count=2
[FAIL] t13_fractional_no_truncated_chunk no chunk 1,-2
[FAIL] t13_fractional_keeps_state ["1,-2", "1,1"]
[FAIL] t13_fractional_keeps_chunk_object same object
[MVP02A_PERSISTENCE_RESULT] ok=false passed=162/174 mode=full
```

`count=2` 与 `["1,-2","1,1"]` 正是审查指出的两件事：坏记录被当成 `(1,-2)` 采纳，同时实例原有的 `(5,5)` 被覆盖掉。移除注入后恢复 **174/174**。

### 10.5 本轮改动文件

| 文件 | 改动 |
|---|---|
| `scripts/world/chunk_data.gd` | 新增 `COORD_MIN` / `COORD_MAX`；`_is_number()` → `_is_coord_component()`，拒绝非整数、非有限、越界坐标 |
| `scripts/dev/persistence_driver.gd` | 新增 `_deserialize_with_coord()` 探针；测试 13 增加小数坐标坏档、合法整数浮点落盘、保留 `_modified` 与坐标边界用例（+23 项） |
