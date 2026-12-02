# PR 描述（Issue #16 / SDD-01 自主工作）

分支：`feat/issue-16-autonomous-work` → `main`
代码与测试提交：`bf43225`（首版）+ `22cd0bc`（PR #17 第二轮修复）+ `d27ce8e`（第三轮修复，其后仅文档提交）
基线：`main` @ `26843e0c68cbb41c6dd221081b47e53319c7754b`

---

## 标题

```
feat(work): autonomous colonist work system (SDD-01, #16)
```

## 正文

---

### PR #17 审查修复（第二轮，提交 `22cd0bc`）

**1. 路径重规划失败必须终止工作**

- `Colonist._replan_path()` 失败时不再只停移动，而是丢弃 `has_work_target` 并记录 `work_abort_reason`；
- 控制器在释放预留时把该原因写进 HUD（`work stopped: target_blocked: …`），不再退化成 "work target ended"；
- 采矿提交前校验殖民者是否处于目标矿格的相邻交互格（切比雪夫距离 = 1），研究提交前校验是否站在研究台交互格；
- 因此「重规划失败 → 站着继续累计 → 远程扣矿/提交研究」这条路径被两道独立防线堵住：工作被终止，且提交再校验坐标。

**2. 手动工作目标必须排他**

- 手动采矿/研究现在用与调度器相同的稳定键进入同一张预留表（`mine:x,y` / `research:<tech>`）；
- 自动调度因此天然看不到被玩家占用的目标，B 不会被派到 A 正在手动处理的矿格或科技；
- 玩家手动命令会抢占其他殖民者的**自动**预留：对方被 `stop()`（含停止移动）并释放预留，HUD 记录 `manual order from … took the target`；
- 两个玩家的手动命令不允许共享同一目标：后到的命令被拒绝，先到的保留；
- 手动目标完成、取消、被新命令替换或被移动命令打断时释放，之后自动调度可重新领取。

**新增 12 项断言**（`full` 从 44 → 56，总断言 637 → 649）：`path_failure_stops_work`、`path_failure_keeps_reason`、`path_failure_no_remote_ore`、`remote_commit_refused`、`research_path_failure_stops_work`、`research_path_failure_no_progress`、`manual_mining_reserves_target`、`manual_mining_no_double_claim`、`manual_target_released_for_auto`、`manual_research_reserves_target`、`manual_research_released_for_auto`、`manual_preempts_auto`。

**未做**：同优先级按实际路径成本排序（已登记 Issue #18，下一阶段）；未重构 WorldSave 结构、统一导航服务、调度架构、资源提交逻辑或整段殖民者节点。


### PR #17 审查修复（第三轮，提交 `d27ce8e`）

**手动工作路径失败后 HUD 不显示导航原因**

- 自动工作：`_reconcile_assignments()` 会 `take_abort_reason()` 并把原因写进 HUD；
- 手动工作：`_release_finished_manual_claims()` 只释放预留，从不消费原因，于是玩家看到工作消失却不知道原因；
- 修复：手动释放路径同样消费 `take_abort_reason()`，文案与自动完全一致 `work stopped: <reason>`（实测为 `work stopped: target_blocked: dynamic`）；
- 未改变手动目标预留、抢占、释放规则；原因为空时行为与修复前完全一致。

**新增 6 项断言**（`full` 从 56 → 62，总断言 649 → 655）：`manual_path_failure_stops_work`、`manual_path_failure_keeps_reason`、`manual_path_failure_no_ore`、`manual_research_path_failure_stops_work`、`manual_research_path_failure_keeps_reason`、`manual_research_path_failure_no_progress`。

A/B 验证：临时移除新加入的 `take_abort_reason()` 调用后重跑，恰好只有两项 `*_keeps_reason` 失败（60/62），note 历史只剩 `no work available`，与审查描述的缺陷一致；恢复后 62/62。

---

实现 Issue #16 / SDD-01：殖民者在无玩家直接命令时，按个人工作设置自主选择并完成地表采矿与研究。

Tracking: #12。合入后请人工关闭 #16；本 PR 不自行关闭 Issue。

Base 为 `main` @ `26843e0`。未使用 PR #9 分支作为基础，只参考其思路（WorkSettings、稳定 ID、目标预留、区块 pin、测试设计），并按当前 main 的统一模拟时钟与共享导航重写接入。

---

### 实现了什么

- **稳定殖民者 ID**：`colonist_id` 显式声明 → 节点名 → `colonist@<instance_id>`；**从不使用数组下标**。重复 ID 被检测并**阻断调度**，不会把两个人合并成一个。
- **每人独立工作优先级**：`0=关闭, 1=最高, 2=高, 3=低, 4=最低`，按「殖民者 × 工作类别」存储。
- **两类工作真正参与同一次比较**：采矿与研究进入同一候选表、同一排序；`priority` 数值小者优先，同优先级按稳定目标键升序决胜（可复现）。
- **中央调度 + 稳定目标键预留**：`mine:x,y` / `research:<tech>` → 殖民者 id；一个键最多一名持有者。
- **直接命令立即抢占**：先释放自动预留再下发命令；关闭工作类别立即停止并释放。
- **复用现有提交逻辑**：`mine_surface_ore()`、`add_research_seconds()` 一行未改。
- **自主采矿只读记忆**：候选来自 `ExplorationState` 已探索矿石索引，迷雾外实时资源不会被读取或调度。
- **工作移动接入共享 A\***：手动与自动共用 `command_work_path()`，不会直线穿墙/穿海。
- **离屏工作**：`ChunkStreamer.set_simulation_chunks()` 固定工作区块，镜头移开仍可工作，结束后及时释放 pin。
- **可解释性**：HUD 每行显示 `id M<prio> R<prio> 状态 目标 进度 [失败原因]`。

### 调度与预留（要点）

1. `_reconcile_assignments()` 先回收不该持有的预留（目标结束 / 记忆已失效）；
2. 每 `0.4` 模拟秒一次 `_dispatch_pass()`，暂停时 `simulation_delta == 0` 整段不执行；
3. 候选集每轮重建且有上限（采矿 32 / 研究 16），每人每轮最多 6 次路径尝试；
4. 失败计数达到 2 的目标不再进入候选，避免死目标无限重试；
5. 记忆失效的采矿目标在走到之前就撤销，并计一次失败。

### 存档兼容

`work_settings` 是 `WorldSave` 的**可选顶层字段**（根版本仍为 3，不升版本）：

| 磁盘状态 | 行为 |
|---|---|
| 存在且合法 | 逐 (id, job) 还原 |
| 缺失（旧 v3 存档） | 全部关闭，`work_settings_absent=true` |
| 空对象 | 全部关闭 |
| 存在但非法 | **整档拒绝加载**，不猜测、不覆盖原文件 |
| v1 根存档带该字段 | 视为损坏 |
| PR #9 `{version:1, auto_mine:[idx]}` | 用稳定 id 迁移；无法确定则拒绝保存 |

运行时状态（预留表、失败计数、pin 集、当前路径）**从不持久化**，读档/切槽/新世界都会清空，因此不会复活无人持有的预留。

### 测试结果（Godot 4.7.2 本地实跑）

| 套件 | 结果 |
|---|---|
| SDD-01 full | **62/62** |
| SDD-01 冷启动 verify（独立进程） | **5/5** |
| SDD-01 坏档 broken（独立进程） | **4/4** |
| SDD-01 重复 ID dup | **2/2** |
| HUD 截图 shot（图形化） | **5/5** |
| MVP-01 | 31/31 |
| MVP-02A | 174/174 |
| MVP-02B | 148/148 |
| MVP-02C-A | 166/166 |
| SimulationClock | 27/27 |
| Navigation | 31/31 |

合计 **655** 项断言全部通过。精确命令、逐项结果与日志见 `docs/technical/evidence/issue-16/RUN_HEAD.md`；HUD 截图为同目录 `sd01_dispatch.png`、`sd01_working.png`、`sd01_mining_off.png`。

环境：`Godot v4.7.2.stable.official.ed1daf0bf`，Windows 10，AMD RX 6650 XT（OpenGL 兼容渲染器）。

### 实现说明与取舍

详见 `docs/technical/issue-16-autonomous-work.md`：

- 调度器**不知道地形**，只做预留与排序；寻路留在控制器走共享 A*，避免第二个寻路入口。
- 同优先级用**稳定键**而非距离决胜：距离排序需要在排序阶段为每个候选跑一次寻路，会把每轮调度变成 N 次 A*。可复现 + 有界优先，距离排序留作后续优化。
- 「记忆」既是唯一目标来源，也是唯一能撤销预留的依据，避免两套真相。
- 坏档不降级：工作设置代表玩家意图，猜错比拒绝更糟。

### 未执行项 / 已知限制

1. **SDD-07 生存需求未接入**，「暂时不可工作」无法验证；目前只验证暂停（delta=0）不推进。
2. 同优先级未按移动成本排序。
3. 动态阻挡只做**安全停止 + 原因记录**，不做绕路重规划循环。
4. 工作周期进度不持久化（符合规格 7.2）。
5. 研究设施只有研究台一种，取最小稳定建筑 id，不做最近台站选择。
6. 仅两名殖民者 + 两类工作规模验证；路径尝试上限是否需按人数缩放未定。
7. HUD 是 `--uf-mvp-hud` 调试面板，不是正式 UI；键盘 0-4 修改优先级。
8. `*.uid` 未纳入本 PR（仓库现有约定未跟踪脚本 UID）。

### 环境问题与本轮修掉的测试缺陷

- `shot` 模式在图形化运行时最初拿不到矿石：`_fresh()` 只等流送队列清空，但**队列清空 ≠ 区块已 active**，写入会被静默丢弃。已改为等待 fixture 区块 active；`_plant_ore_observed()` 也改为强制刷新迷雾并等待记忆与实时格一致。这是环境差异，不是产品缺陷。
- 实测 HUD 时发现：正在工作的殖民者仍显示 `[no work available]`（候选表只含「空闲目标」，被自己预留的目标不在其中）。已修：忙碌殖民者不再被写入该原因。

不合并、不推 main、不关闭 Issue #12 / #16。
