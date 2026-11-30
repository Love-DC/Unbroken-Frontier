# MVP-02A 区块修改持久化底座（含三轮审查修复）

分支：`feat/mvp-02a-persistence-foundation`
不合并：本 PR 由人工审核后合并，智能体不执行合并。

## 变更

| 提交 | 内容 |
|---|---|
| `8772c53` | 已修改的 `ChunkData` 在 active / cached / queued erase / queued apply / LRU 淘汰之间移动以及进程重启后都不丢失；两阶段保存 + 原子替换 + 回读校验；`generator_version` 校验 |
| `ef04b3c` | 实现说明与证据归档 |
| `691391a` | LRU 淘汰统计修正：无会话时被丢弃的修改块不再计入“未修改” |
| `7a08453` | 回归证据刷新，记录一次非确定性图形回归 |
| `624a211` | 第一轮审查修复：**槽隔离**，换槽保存不再把旧槽的区块写进新槽；新增测试 11 |
| `9a559f4` | 第二轮审查修复：**坏档严格加载**与**读档失败 fail-closed**；新增测试 12、13 与 `broken-start` 模式 |
| 本轮 | 第三轮审查修复：**坐标必须精确 int32**，小数坐标不再被静默截断；测试 13 增加小数坐标坏档与边界用例 |

## 第一轮审查：存档槽串档

`save_slot(other_slot)` 原顺序是「收集当前槽修改 → 新建目标槽会话 → 把收集到的对象 stage 进新会话 → rebind」，第 3 步把旧槽 A 的修改写进了新槽 B 并落盘。

修复后：当前槽先落进自己的文件 → 目标槽存在则读盘、否则新世界 → rebind 不 stage 任何旧槽对象 → 用目标槽自己的 exploration 提交 → 成功后才切换迷雾。切换前失败不动会话，目标提交失败回滚会话与 provider。新增 `last_switch_error()`。

**反证**：注回旧顺序后测试 11 有 6 项 FAIL（`t11_b_*` + `t11_existing_b_has_no_a_edit`），移除后 121/121。

## 第二轮审查：两条 High + 一条 Medium

### High 1 — 损坏的区块记录被静默跳过

`ChunkData.deserialize()` 对坏数据返回 `false`，`load_world()` 只是跳过这一条，仍然返回 `ok=true`，`restored_chunks` 变小。流送层随后为这一块重新生成地形，下次保存只序列化存活条目，**玩家的修改永久丢失且没有任何报错**。

修复：

- `deserialize()` 严格化：逐字段校验类型，全部通过后才赋值，签名改 `Variant`。
- `load_world()` 解码进临时字典，任一记录「不是对象 / 解不出来 / 键为空 / 键重复」即整次加载失败；**只有全部通过才替换 `_modified`**。
- 所有加载失败改走 `_load_fail()`，带槽名 `push_error`。

### High 2 — 自动读档失败后仍用空会话继续跑

`_bind_initial_session()` 在 `--uf-autoload-save` 下存了 `load_world()` 的返回值但从不检查。版本不符或 JSON 损坏时，空会话照样绑成 provider，场景按生成值开局，玩家一存就把**原档覆盖**。

修复（fail-closed）：

- 加载失败 → 不绑会话、`set_disk_provider(null)`、`_streamer.set_process(false)`、`push_error`。
- `save_slot()` 首行检查 `save_blocked()`，返回 `false` 并说明原因。
- 唯一出口是显式 `start_new_world(slot)`；`load_slot()` 失败也进入阻断态。
- 新增 `load_failed()` / `load_failed_error()` / `save_blocked()`。

### Medium — rebind 后目标槽写盘失败的回滚未测

新增测试 12：目标槽 `world.json` 换成目录（`has_save_file=false`，切换会走完 rebind 才在 commit 失败）。断言 `session_slot`、会话持有的区块、**provider 真实数据**（`(6,7)` 读回 4 而非生成值 2）、迷雾统计、目标槽未产出文件，以及解除阻断后旧槽仍可保存并重载。

### 反证（注入旧行为后）

```
[FAIL] t13_malformed_chunk_rejected / t13_error_names_the_entry / t13_no_partial_adoption count=1
[FAIL] t13_rejected_load_fails / t13_rejected_load_keeps_state count=1
[FAIL] t13_duplicate_rejected / t13_duplicate_error / t13_duplicate_no_adoption count=2
[MVP02A_PERSISTENCE_RESULT] ok=false passed=143/151 mode=full

[FAIL] b_autoload_failed / b_load_failed_flag / b_save_blocked / b_save_refused
[FAIL] b_no_world_streamed active=49
[FAIL] b_no_chunks_generated generated=49
[FAIL] b_original_bytes_intact sha256 unchanged
[FAIL] b_original_still_intact sha256 unchanged after recovery
[MVP02A_BROKEN_START_RESULT] ok=false passed=7/17 mode=broken-start
```

`active=49 / generated=49` 正是审查担心的场景：读档失败后照样生成 49 个区块，且原文件 SHA-256 已改变。移除注入后恢复 151/151 与 17/17。

## 第三轮审查：小数坐标被静默截断（Medium）

`ChunkData.deserialize()` 的坐标校验接受任意 `TYPE_FLOAT`，随后 `int(3.5)` 截断成 `3`：`coord: [3.5,-1]` 能加载成功并被当成 `(3,-1)`，下一次保存还会把这个错位坐标写回磁盘。

修复：新增 `_is_coord_component()`，按**精确 int32** 校验。

- 整数：必须落在 `[-2147483648, 2147483647]`（`Vector2i` 表示范围）。
- 浮点：必须有限、数学值为整数（`f == floor(f)`）、同一范围内。`1.0` 合法，`3.5` / `NaN` / `INF` / `1e30` / 越界值一律拒绝。
- 仍然“全部校验通过才赋值”，失败即 `return false`，由 `load_world()` 整档拒绝，`_modified` 保持原样。

新增 23 项检查：9 项坐标探针、4 项合法整数浮点落盘、10 项小数坐标坏档（整档失败、无部分采纳、无被截断的 `1,-2`、原有 `_modified` 的键/对象/tile 全部保留）。

**反证**：把校验临时改回旧行为（接受任意数字后截断），同一命令重跑：

```
[FAIL] t13_probe_fractional_rejected / t13_probe_nan_rejected / t13_probe_inf_rejected
[FAIL] t13_probe_above_int32_rejected / t13_probe_below_int32_rejected / t13_probe_huge_float_rejected
[FAIL] t13_fractional_rejected / t13_fractional_error_names_the_entry
[FAIL] t13_fractional_no_partial_adoption count=2
[FAIL] t13_fractional_no_truncated_chunk no chunk 1,-2
[FAIL] t13_fractional_keeps_state ["1,-2", "1,1"]
[FAIL] t13_fractional_keeps_chunk_object same object
[MVP02A_PERSISTENCE_RESULT] ok=false passed=162/174 mode=full
```

`count=2` 与 `["1,-2","1,1"]` 同时说明两件事：坏记录被当成 `(1,-2)` 采纳，实例原有的 `(5,5)` 也被覆盖。移除注入后恢复 **174/174**。

## 测试结果

| 测试 | 命令要点 | 结果 |
|---|---|---|
| 持久化回归（13 项） | `persistence_test.tscn --uf-persist-mode=full` | **174/174 PASS**，`ok=true` |
| 真实重启 · 准备 | `--uf-persist-mode=prepare` | **4/4 PASS** |
| 真实重启 · 验证（新进程） | `--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save` | **8/8 PASS**，`disk_hits=1`，读回 5（生成值 1） |
| 坏档启动 · 畸形区块 | `--uf-persist-mode=broken-start --uf-broken-kind=chunk` | **17/17 PASS** |
| 坏档启动 · 版本不符 | 同上 `--uf-broken-kind=version` | **17/17 PASS** |
| 坏档启动 · 损坏 JSON | 同上 `--uf-broken-kind=json` | **17/17 PASS** |
| TileMap 预算回归 | `tile_budget_test.tscn` | **28/28 PASS**，峰值 1024，超限 0 |
| Chunk core | `test_chunk_core.gd` | **12/12 PASS** |
| WorldSave native / VECS | `test_save_roundtrip.gd` | **12/12 / 12/12 PASS** |
| ECS facade native / VECS | `test_ecs_facade.gd` | **17/17 / 17/17 PASS** |
| MVP-01 headless | `colony_exploration_test.tscn --uf-mvp-auto --uf-mvp-speed=9000` | **31/31 PASS** |
| MVP-01 图形 | 同上 + `--uf-mvp-hud --uf-mvp-shot-prefix=…` | **38/38 PASS**，7 张截图 |

合计 **404 项检查全部通过**。所有磁盘断言都用新建的 `WorldSave` 实例读真实 `world.json`，不以内存会话为证据。

证据为 Windows / Godot 4.7.2 **本地实测**：该 HEAD 在 GitHub 上没有 Check Run 或 Status Check，不能描述为 CI 通过。

## MVP-01 的连带适配

换槽语义收紧后，`exploration_driver.gd` 里 `save_slot("mvp01_test")` 变成“从 `default` 切到全新 `mvp01_test`”，存档里没有探索数据（干净环境下实测 `[FAIL] save_contains_exploration cells=0`）。改为保存 / 读取当前会话槽 `session_slot()`，**断言一条未改**，数量仍为 31 / 38。

## 已知限制（未在本 PR 修复）

- `load_slot(other_slot)` 切槽时不 flush 当前槽，未保存的修改会丢失；需要时调用方应先 `save_slot(当前槽)`。
- 换槽会同步重建 49 个活动区块并整体替换迷雾，存在一小段重绘窗口，未做性能优化。
- `_modified` 只增不减；长期需要按区块归档或压缩。
- 严格加载不做“尽力恢复”：一条坏记录即整档拒绝加载。收益是不会静默丢档，代价是无法部分抢救。
- 坐标按精确 int32 处理：`1.0` 合法，`3.5` / `NaN` / `INF` / 超出 int32 一律拒绝，不做截断或回绕。
- `_load_fail()` 会 `push_error`，因此“探测未创建的槽”也会留下 ERROR 行；测试中的刻意失败都带 `[EXPECTED_FAILURE_INJECTION]`。
- Beehave `Capture not registered`、VECS `Invalid color name` / `component is already registered` 为历史插件报错，数量与历史一致。
- 图形回归的 `reveal_on_move` 非确定性失败仍存在：前两轮各出现过 1 次（37/38，`target=0`），重跑即 38/38；本轮一次通过 38/38。判定为「到达」与「区块激活 + 探索写入」的时序抖动，未放宽断言、未改探索逻辑。

## 证据

目录 `docs/technical/evidence/mvp02a/`：

- `mvp02a_persistence_report.json`（174 项检查与 detail）
- `persistence_full.std{out,err}.log`、`restart_prepare.*`、`restart_verify.*`
- `mvp02a_broken_report_{chunk,version,json}.json`、`broken_start_*.*.log`
- `tile_budget.*`、`regress_chunk_core.*`、`regress_save_{native,vecs}.*`、`regress_ecs_{native,vecs}.*`
- `mvp01_headless.*`、`mvp01_graphical.*`、`shot_01`~`shot_07*.png`
- `log_analysis.md`（逐份日志计数与分类）
- `pr_description.md`（本文件）

实现说明：`docs/technical/mvp02a-persistence-foundation.md`（第 2.6 节槽隔离，第 8 节第一轮审查，第 9 节第二轮审查，第 10 节第三轮审查）。
