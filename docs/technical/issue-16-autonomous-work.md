# Issue #16 / SDD-01：殖民者自主工作系统（实现说明）

**状态：** 实现完成，本地 Godot 4.7.2 实跑通过，待审查合并。  
**跟踪：** [Issue #16](https://github.com/Love-DC/Unbroken-Frontier/issues/16)（统一设计入口 [Issue #12](https://github.com/Love-DC/Unbroken-Frontier/issues/12)）  
**规格：** [SDD-01 殖民者与工作执行](../production/specs/colonist-and-work-execution.md)  
**基线：** `main` @ `26843e0c68cbb41c6dd221081b47e53319c7754b`  
**分支：** `feat/issue-16-autonomous-work`  
**代码与测试提交：** `bf432259a395564401daf8883fe2f7a82f1217f6`  
**证据目录：** [evidence/issue-16](evidence/issue-16/)（`RUN_HEAD.md` 记录精确命令与逐项结果）

> PR #9 的旧分支没有作为基础。其中的 `WorkSettings`、稳定 ID、目标预留、区块 pin 与测试思路被作为**参考**重新核对，并按当前 `main` 的统一模拟时钟（`simulation_delta`）和共享 A*（`NavigationService`/`Walkability`）重写接入。

---

## 1. 交付范围

殖民者在**没有玩家直接命令**时，按各自的工作设置自主选择并完成两类工作：

1. 地表采矿（`ChunkStreamer.mine_surface_ore()`）；
2. 研究（`ColonyState.add_research_seconds()`）。

工作设置按「殖民者 × 工作类别」存：`0=关闭`、`1=最高`、`2=高`、`3=低`、`4=最低`。两名殖民者在同一时刻各自最多持有一个工作目标。

明确不包含（与规格第 10 节一致）：搬运/仓储物流、建筑施工、生存需求、怪物 AI、行为树/任务图、多殖民地自治、通用物品实体重构、高级动态避让。

---

## 2. 代码结构

| 文件 | 角色 | 关键点 |
|---|---|---|
| `scripts/world/work_settings.gd`（新增） | 工作设置的持久化与查询 | 每 (id, job) 一档优先级；`serialize()` 排序输出；严格 `deserialize()`；PR #9 v1 索引载荷迁移 |
| `scripts/world/work_scheduler.gd`（新增） | 中央调度：预留表 + 候选排序 | `claim/release/owner_of/is_claimed_by_other`；`rank_candidates()` 按优先级再按稳定键排序；**不含**地形与寻路 |
| `scripts/dev/colony_exploration.gd` | 调度循环、候选生成、命令下发、存档接线 | `_tick_work()` → `_reconcile_assignments()` + 0.4 s 间隔的 `_dispatch_pass()` |
| `scripts/dev/colonist.gd` | 稳定 ID、工作来源标记、路径化工作命令 | `resolve_stable_id()`；`command_work_path()` 走真实 A* 路径 |
| `scripts/world/exploration_state.gd` | 已探索矿石索引 | `_ore_tiles` + `remembered_ore_tiles()`，只反映记忆 |
| `scripts/world/chunk_streamer.gd` | 工作区块 pin | `set_simulation_chunks()`；pin 区块强制加载且不卸载 |
| `scripts/world/world_save.gd` | 存档字段与校验 | `work_settings` 字段、缺失=全关、非法整档拒绝、写后回读校验 |
| `scripts/dev/exploration_hud.gd` | 可解释性面板 | 每名殖民者一行：`id M<prio> R<prio> state target progress% [reason]` |

---

## 3. 调度与预留

### 3.1 一轮调度的顺序

1. `_reconcile_assignments()`：先回收已经不该持有的预留（目标结束、目标记忆失效）。
2. 每 `WORK_DISPATCH_INTERVAL = 0.4` 模拟秒执行一次 `_dispatch_pass()`；暂停时 `simulation_delta == 0`，整段不执行。
3. 候选集每轮**重新生成**并**有上限**（采矿 32、研究 16），不缓存跨轮候选。
4. 殖民者按「自身最小优先级 → 稳定 id」排序，逐人领取；每名殖民者在一次 pass 内最多尝试 `WORK_MAX_PATH_ATTEMPTS = 6` 个候选，避免单次调度把所有时间花在寻路上。

### 3.2 目标键与预留

- 采矿键：`mine:<x>,<y>`；研究键：`research:<tech_id>`。
- 预留表值 = 稳定殖民者 id。一个键最多一名持有者；`claim()` 是原子的（已存在他人持有则失败）。
- 候选在上限之外还有一层过滤：`owner_of(key) != ""` 的键不会进入候选集，`is_claimed_by_other()` 是第二道保险。

### 3.3 两类工作参与同一次优先级比较

候选列表同时包含采矿与研究，`rank_candidates()` 用**该殖民者的两项优先级**排序：

1. `priority` 数值小者优先（1 最高、4 最低），`0` 直接过滤；
2. 同优先级按**稳定键字符串升序**决胜，因此同一场景重复运行的选择完全一致；
3. 殖民者之间先比各自的最小优先级，再比稳定 id。

这样「研究优先于采矿」不是写死的分支，而是同一张排序表的自然结果（`priority_lower_number_wins` / `priority_falls_back_to_mining` 覆盖了两个方向）。

### 3.4 目标失效回收

| 情况 | 处理 | 测试 |
|---|---|---|
| 周期正常结束（矿石采尽 / 研究完成） | `cancel_work()` + 释放预留，记录原因 | `auto_mine_produced`、`auto_research_completed` |
| 记忆里的矿已不存在 | 走到之前就释放，记失败 1 次，同一键不再被重试 | `stale_memory_claims_then_releases`、`stale_target_not_retried` |
| 玩家直接命令 | 先 `_detach_auto()` 释放预留，再执行命令 | `manual_*_overrides_auto` |
| 关闭该工作类别 | `set_work_priority(…, 0)` 立即停止并释放 | `disable_stops_running_job`、`disable_blocks_new_claim` |
| 动态阻挡 / 目标不可达 | 释放预留并记录 `target_blocked: dynamic` 等原因，不卡死 | `dynamic_block_replans_or_stops` |
| 研究台被拆除 | 提交时校验建筑 id 与交互格，失败即释放 | `_apply_research_cycle` 分支 |

失败计数 `_failed_targets[key]` 达到 `MAX_TARGET_FAILURES = 2` 后该键不再进入候选，避免永久重试同一死目标。

### 3.5 可解释性

每次拒绝都写一条原因（`_work_notes` + 环形历史 `work_note_history()`），HUD 行末显示 `[原因]`。原因只在**空闲**殖民者身上写：已经持有目标的殖民者不会被写一句 "no work available" 盖掉真实状态（这是本轮实测 HUD 时发现并修掉的问题）。

---

## 4. 数据来源的硬约束

- **采矿只能看记忆。** 候选来自 `ExplorationState.remembered_ore_tiles()`，控制器从不读迷雾外的实时资源。`fog_ore_not_scheduled` + `live_ore_not_read_behind_fog` 两项同时断言：看不见的矿不会被领取，且它的实时数量不会被调度器读走。
- **提交仍然走原接口。** 采矿 `mine_surface_ore()`、研究 `add_research_seconds()` 一行未改；调度器只负责「谁、去哪里、做哪件」，不复制资源规则。
- **工作移动走共享 A*。** `command_work_path()` 接收 `NavigationService.find_path()` 的结果，手动命令与自动调度走同一入口，工作目标不会「直线穿过」海洋或建筑（`mine_path_around_wall`、`research_path_around_wall` 用一堵墙验证绕行路径全程可走）。

---

## 5. 离屏工作与区块 pin

`ChunkStreamer.set_simulation_chunks(cells)` 把「当前有工作目标的殖民者所在区块」加入 pin 集：

- pin 区块在 `_update_ranges()` 中被强制加载，且 `_queue_erase()` 拒绝卸载；
- 镜头移开后工作继续，`_saw_pin_move()` 由殖民者移动驱动更新；
- 目标结束后 pin 集清空，区块恢复普通流送。

`offscreen_work_completes` 把相机移到 `(400,400)` 后仍观察到矿石产量增加，并记录 pin 键；`pin_released_after_work` 断言收尾后 `pinned_chunks == 0` 且殖民者所在区块已不再常驻。

---

## 6. 存档兼容策略

`work_settings` 是本轮新增的**可选顶层字段**，位于 `WorldSave` 根存档，版本仍是根 `format/version = 3`（字段是增量，不升版本）。

| 磁盘状态 | 读档行为 |
|---|---|
| 字段存在且合法 | 逐 (colonist, job) 还原；`version=3`、未知 job、越界优先级、非法 id 都算非法 |
| 字段缺失（本轮之前写出的 v3 存档） | 全部工作关闭，返回 `work_settings_absent = true`；不视为损坏 |
| 空对象 | 全部工作关闭 |
| 字段存在但非法 | **整档拒绝加载**，不猜测、不部分还原，也不覆盖原文件 |
| v1 根存档里带 `work_settings` | 判为损坏（v1 不可能有该字段） |
| PR #9 的 `{version:1, auto_mine:[场景下标]}` | 用当前场景的稳定 id 迁移；迁移不能确定时不写盘 |
| `migration_pending()` 且未迁移 | 拒绝保存，避免把待迁移的索引载荷固化成 v3 |

槽位隔离：工作设置属于槽位数据，切换槽位时 `_switch_slot_and_save()` 先读目标槽的设置、写入源槽、再采用目标槽设置并清空运行时状态；新槽位默认全关。运行时状态（预留表、失败计数、原因历史、pin 集）**从不持久化**，读档/切槽/新世界都会清空，所以不会复活没人持有的预留。

---

## 7. 测试与结果

新增两个开发场景与一个验收驱动：

- `scenes/dev/autonomous_work_test.tscn` + `scripts/dev/autonomous_work_driver.gd`
- `scenes/dev/autonomous_work_duplicate_test.tscn`（重复 ID 场景，两名殖民者都叫 `dup-worker`）

驱动有 5 个模式：`full`（正向全量）、`verify`（新进程冷启动读档）、`broken`（坏档必须拒绝启动）、`dup`（重复 ID 必须阻断调度）、`shot`（图形化 HUD 截图）。

### 7.1 逐项结果

| 套件 | 命令摘要 | 结果 | 日志 |
|---|---|---|---|
| SDD-01 全量 | `autonomous_work_test.tscn --uf-work-mode=full` | **44/44 PASS** | `sd01_full.*` |
| SDD-01 冷启动 | `… --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify` | **5/5 PASS** | `sd01_verify.*` |
| SDD-01 坏档 | `… --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken` | **4/4 PASS** | `sd01_broken.*` |
| SDD-01 重复 ID | `autonomous_work_duplicate_test.tscn --uf-work-mode=dup` | **2/2 PASS** | `sd01_dup.*` |
| HUD 截图 | 图形化 `… --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix=<dir>/sd01_` | **5/5 PASS** | `sd01_shot.*`、`sd01_*.png` |
| MVP-01 | `colony_exploration_test.tscn -- --uf-mvp-auto` | **31/31 PASS** | `mvp01_auto.*` |
| MVP-02A 持久化 | `persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | **174/174 PASS** | `mvp02a_persist.*` |
| MVP-02B 采矿 | `ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | **148/148 PASS** | `mvp02b_ore.*` |
| MVP-02C-A 研究 | `building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | **166/166 PASS** | `mvp02c_a.*` |
| 模拟时钟 | `simulation_clock_test.tscn -- --uf-clock-mode=full` | **27/27 PASS** | `clock_full.*` |
| 导航 | `navigation_test.tscn` | **31/31 PASS** | `nav_full.*` |

合计 637 项断言全通过（SDD-01 共 60 项），全部为 Godot 4.7.2 本地实跑，日志与 JSON 报告保存在证据目录。

### 7.2 验收条件对照

| SDD-01 验收条件 | 覆盖检查 |
|---|---|
| 1 无命令时自主领取 | `auto_mine_claimed`、`auto_research_claimed`、`auto_mine_uses_path_and_vision`、`auto_research_uses_path` |
| 2 关闭类别不再领取 | `mining_disable_accepted`、`disable_blocks_new_claim`、`disable_stops_running_job` |
| 3 提高优先级后下一次选择优先 | `priority_lower_number_wins`、`priority_falls_back_to_mining` |
| 4 同优先级稳定决胜 | `same_priority_stable`、`no_duplicate_claim_on_retry` |
| 5 一个目标只被一人预留 | `single_claim_single_worker` |
| 6 直接命令立即覆盖 | `manual_move_overrides_auto`、`manual_mining_overrides_auto`、`manual_research_overrides_auto` |
| 7 命令结束后重新参与自动选择 | `manual_*_overrides_auto`（含释放断言）、`pause_resume_dispatches` |
| 8 目标失效释放并给原因 | `stale_memory_claims_then_releases`、`stale_target_not_retried`、`dynamic_block_replans_or_stops` |
| 9 不可工作时不推进 | `pause_no_progress`（暂停帧 delta=0）；生存系统未实现，见 §9 |
| 10 无目标保持空闲不空转 | `defaults_nothing_happens`、`defaults_both_jobs_off` |
| 11 存档保持设置、预留不复活 | `save_writes_work_settings`、`slot_isolation`、`other_slot_keeps_its_own_settings`、`cold_start_*` |
| 12 提交校验与重复提交保护 | `auto_mine_produced`、`auto_research_completed`、`invalid_settings_fail_closed`、`_apply_*_cycle` 的提交前校验 |
| 13 本地实跑 + 既有回归 | 本文件 §7.1 全部行 |
| 14 暂停 delta=0 不推进 | `pause_no_dispatch`、`pause_no_progress`、`pause_resume_dispatches` |
| 15 目标暂时失效立即释放 | `stale_memory_claims_then_releases`、`dynamic_block_replans_or_stops` |

### 7.3 反向证据（刻意失败的运行）

`broken` 与 `invalid_settings_fail_closed` 是**故意**构造的坏输入，日志里的 `ERROR: [WorldSave:work_bad] load failed …` 是期望输出，不是环境故障：它们证明坏档被拒绝加载且磁盘文件保持字节不变。

`sd01_dup` 的 `ERROR: [ColonyExploration] duplicate colonist id(s) …` 同理，表示重复 ID 被识别并阻断调度。

`Capture not registered: 'beehave'` 是本机引擎卸载插件时的既有噪声，在基线 MVP-02B/02C-A 日志中同样存在，与本任务无关。

---

## 8. 设计取舍

1. **调度器不知道地形。** `WorkScheduler` 只做「预留 + 排序」，寻路与可达性判断留在控制器，用共享 A* 完成。这样导航接口变化不会波及调度语义，也避免了调度器成为第二个寻路入口。
2. **候选集每轮重建、有上限。** 没有跨轮候选缓存，因此不存在「缓存的候选指向已消失目标」这一类陈旧状态；上限保证一次 pass 的路径尝试有界。
3. **同优先级用稳定键而不是距离决胜。** 规格允许「移动成本」作次级键，但距离需要在排序阶段就为每个候选跑一次寻路，会把每轮调度变成 N 次 A*。本轮选择「稳定键 + 每目标最多 6 次路径尝试」：可复现、有界，且真正不可达的目标会在尝试阶段被跳过并记录原因。距离排序留作后续优化项（见 §9）。
4. **记忆是唯一可撤销的目标来源。** 采矿预留失效由「记忆不再显示该矿」触发，而不是读实时区块。这条规则让「调度器读到的」和「能撤销预留的」是同一份数据，避免两套真相。
5. **坏档不降级。** 非法 `work_settings` 整档拒绝，而不是「能读多少读多少」。工作设置是玩家意图，猜错比拒绝更糟。
6. **运行时状态一律不存。** 预留、失败计数、pin 集、当前路径都不进存档，读档后从干净状态重新调度，因此不存在「读档后两个殖民者持有同一个目标」。
7. **手动与自动共用一个工作命令入口。** `command_work_path()` 同时服务两者，避免手动命令绕过 A* 走出穿墙路径。

---

## 9. 未执行项与已知限制

1. **生存需求未接入。** 规格第 6 节的「暂时不可工作」「移动受限」状态门依赖 SDD-07，本任务不做，因此「不可工作时暂停」只验证了统一时钟暂停这一条（`pause_no_progress`）。
2. **同优先级没有按移动成本排序。** 见 §8.3，只在尝试阶段做可达性淘汰。若后续要求「最近的矿优先」，应在候选生成阶段引入有界距离估计。
3. **工作周期进度不持久化。** 与规格 7.2 一致：未完成周期的时间在中断/读档后丢弃；已提交的研究秒数照常持久化。
4. **没有真实寻路失败的重规划循环。** 动态阻挡的目标结果是「记录原因并停止」，不是「绕路继续」。重新规划留给施工/搬运接入时统一处理（`dynamic_block_replans_or_stops` 断言的正是这个语义）。
5. **只有研究台一种研究设施。** `_research_candidates()` 取最小稳定建筑 id 的研究台，不做最近台站选择；多台站/多建筑类型的成本模型未实现。
6. **野外实测只覆盖两个殖民者 + 两类工作。** 更多殖民者、更多工作提供者时，`WORK_MAX_PATH_ATTEMPTS` 等上限是否需要按人数缩放未验证。
7. **没有真正的多人/多线程调度。** 调度在主线程的模拟帧内完成，未做帧预算拆分。
8. **HUD 只做调试面板。** 面板由 `--uf-mvp-hud` 打开，不是正式 UI；改动工作设置目前靠键盘（0-4 与小键盘、Shift 切研究）。
9. **移动端/手柄/本地化未涉及。**
10. **`*.uid` 文件未纳入本 PR。** Godot 4.7 会在首次导入时生成，仓库现有约定未跟踪脚本 UID 文件，因此本任务只提交源码与场景。

---

## 10. 复现方式

```bash
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
P="E:/Unbroken-Frontier/maaack's-game-template"
E="E:/Unbroken-Frontier/docs/technical/evidence/issue-16"

# SDD-01（顺序执行：full 会写出 verify/broken 需要的槽位）
"$G" --headless --path "$P" res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full
"$G" --headless --path "$P" res://scenes/dev/autonomous_work_test.tscn -- --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify
"$G" --headless --path "$P" res://scenes/dev/autonomous_work_test.tscn -- --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken
"$G" --headless --path "$P" res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup

# HUD 截图（需要图形化运行）
"$G" --path "$P" res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix="$E/sd01_"

# 既有回归
"$G" --headless --path "$P" res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto
"$G" --headless --path "$P" res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full
"$G" --headless --path "$P" res://scenes/dev/navigation_test.tscn
```

环境：Godot Engine `v4.7.2.stable.official.ed1daf0bf`、Windows 10、AMD Radeon RX 6650 XT（OpenGL 兼容渲染器）。
