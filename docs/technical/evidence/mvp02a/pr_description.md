# MVP-02A 区块修改持久化底座（含槽隔离审查修复）

分支：`feat/mvp-02a-persistence-foundation`
不合并：本 PR 由人工审核后合并，智能体不执行合并。

## 变更

| 提交 | 内容 |
|---|---|
| `8772c53` | 已修改的 `ChunkData` 在 active / cached / queued erase / queued apply / LRU 淘汰之间移动以及进程重启后都不丢失；两阶段保存 + 原子替换 + 回读校验；`generator_version` 校验 |
| `ef04b3c` | 实现说明与证据归档 |
| `691391a` | LRU 淘汰统计修正：无会话时被丢弃的修改块不再计入“未修改” |
| `7a08453` | 回归证据刷新，记录一次非确定性图形回归 |
| `624a211` | **槽隔离修复**：换槽保存不再把旧槽的区块写进新槽；新增测试 11 |

## 本次审查发现的问题

`save_slot(other_slot)` 在换槽时的顺序是「收集当前槽修改 → 新建目标槽会话 → 把收集到的对象 stage 进新会话 → rebind」。第 3 步把旧槽 A 的世界修改写进了新槽 B，随后落盘，B 从此含有 A 的区块，违反槽隔离要求。

## 修复

- 当前槽先落进自己的文件（未保存的修改保留在原槽，不转移）。
- 目标槽存在则 `load_world()` 读盘，不存在则按新世界初始化（无区块、无探索数据）。
- `rebind_disk_provider()` 只从目标会话恢复或重新生成，不 stage 任何旧槽对象。
- 目标槽用自己的 exploration 提交；成功后把内存迷雾切换为目标槽状态。
- 切换前失败：当前会话与世界完全不变。目标提交失败：会话与 provider 回滚到旧槽。
- 新增 `last_switch_error()` 区分“切换失败”与“同槽保存失败”。

## 新增测试（测试 11，38 项检查）

两个独立槽 A / B 加全新槽 C：

1. 初始化 A，修改 `(1,1)` 为 5，保存 A。
2. 再改 `(1,1)` 另一格但不保存，直接 `save_slot(B)`：该修改被落进 A 的文件，B 无 `1,1`。
3. B 内存读到生成值，B 会话无 `1,1`，B 文件键为空。
4. 在 B 修改 `(2,2)` 为 3 并保存。
5. 新 `WorldSave(A)` 读盘：只有 `["1,1"]`，两格分别为 5 / 2。
6. 新 `WorldSave(B)` 读盘：只有 `["2,2"]`，`(1,1)` 为 `CHUNK_MISSING`。
7. 来回切换 A / B：A 读到 5、`(2,2)` 为生成值；切到已存在的 B 读到 3、`(1,1)` 为生成值。
8. 全新槽 C：`modified_chunk_count=0`、文件无修改块、区块为生成值。
9. 目标槽损坏（`version=99`）：切换返回 `false`、error 含 `could not be loaded`、`session_slot` 不变、世界仍可读。
10. 当前槽写盘被阻断：切换返回 `false`、error 含 `could not be saved`、`session_slot` 不变。

所有磁盘断言都用**新建的 `WorldSave` 实例**读真实 `world.json`，不以内存会话为证据。

### 测试有效性的反证

把修复前的两步（收集 → stage 进目标会话）临时注回代码后运行：

```
[FAIL] t11_b_session_has_no_a_chunk session
[FAIL] t11_b_regenerates_a_tile tile=5 generated=4 (A wrote 5)
[FAIL] t11_b_file_has_no_a_chunk ["1,1"]
[FAIL] t11_b_file_only_own_chunk ["1,1", "2,2"]
[FAIL] t11_b_file_has_no_a_tile chunk missing in B
[FAIL] t11_existing_b_has_no_a_edit tile=5 (A wrote 5)
[MVP02A_PERSISTENCE_RESULT] ok=false passed=115/121 mode=full
```

移除注入后重跑 121/121。说明该测试确实能捕获此缺陷。

## 测试结果

| 测试 | 命令要点 | 结果 |
|---|---|---|
| 持久化回归（11 项） | `persistence_test.tscn --uf-persist-mode=full` | **121/121 PASS**，`ok=true` |
| 真实重启 · 准备 | `--uf-persist-mode=prepare` | **4/4 PASS** |
| 真实重启 · 验证（新进程） | `--uf-persist-mode=verify --uf-save-slot=mvp02a_restart --uf-autoload-save` | **8/8 PASS**，`disk_hits=1`，读回 5（生成值 1） |
| TileMap 预算回归 | `tile_budget_test.tscn` | **28/28 PASS**，峰值 1024，超限 0 |
| Chunk core | `test_chunk_core.gd` | **12/12 PASS** |
| WorldSave native / VECS | `test_save_roundtrip.gd` | **12/12 / 12/12 PASS** |
| ECS facade native / VECS | `test_ecs_facade.gd` | **17/17 / 17/17 PASS** |
| MVP-01 headless | `colony_exploration_test.tscn --uf-mvp-auto --uf-mvp-speed=9000` | **31/31 PASS** |
| MVP-01 图形 | 同上 + `--uf-mvp-hud --uf-mvp-shot-prefix=…` | **38/38 PASS**，7 张截图 |

合计 **300 项检查全部通过**。

## MVP-01 的连带适配

换槽语义收紧后，`exploration_driver.gd` 里 `save_slot("mvp01_test")` 变成“从 `default` 切到全新 `mvp01_test`”，存档里没有探索数据（干净环境下实测 `[FAIL] save_contains_exploration cells=0`）。改为保存 / 读取当前会话槽 `session_slot()`，**断言一条未改**，数量仍为 31 / 38。

## 已知限制（未在本 PR 修复）

- `load_slot(other_slot)` 切槽时不 flush 当前槽，未保存的修改会丢失；需要时调用方应先 `save_slot(当前槽)`。
- 换槽会同步重建 49 个活动区块并整体替换迷雾，存在一小段重绘窗口，未做性能优化。
- `_modified` 只增不减；长期需要按区块归档或压缩。
- Beehave `Capture not registered`、VECS `Invalid color name` / `component is already registered` 为历史插件报错，数量与历史一致。
- 图形回归曾出现 1 次 `reveal_on_move` 非确定性失败（37/38），多次重跑与最终证据均为 38/38；判定为时序抖动，未放宽断言。

## 证据

目录 `docs/technical/evidence/mvp02a/`：

- `mvp02a_persistence_report.json`（121 项检查与 detail）
- `persistence_full.std{out,err}.log`、`restart_prepare.*`、`restart_verify.*`
- `mvp01_headless.*`、`mvp01_graphical.*`、`shot_01`~`shot_07*.png`
- `log_analysis.md`（逐份日志计数与分类）
- `pr_description.md`（本文件）

实现说明：`docs/technical/mvp02a-persistence-foundation.md`（第 2.6 节为槽隔离，第 8 节为本次审查修复记录）。
