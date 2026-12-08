# Unbroken Frontier 系统实施差距矩阵 v0.1

**日期：2026-12-02**  
**基线：** 当前默认分支 main 的只读源码与现有 SDD 草案。  
**状态：** 初始为源码级差距摸底；Issue #13（PR #14）、SDD-09 最小导航与 Issue #16（SDD-01 最小自主工作）已由本地 Godot 实测验证，下面对应条目已更新为已实现 / 仍有剩余差距。该矩阵仍不是独立第二会话审查。  
**统一规格索引：** [SDD-INDEX.md](../SDD-INDEX.md)  
**统一跟踪：** [Issue #12](https://github.com/Love-DC/Unbroken-Frontier/issues/12)

---

## 当前实现状态校正（2026-12-08 / main `05dea2d84c12a0e0fae948f6c7d31b323dd3e4c7`）

本文件 v0.1 的第 1–9 节保留 2026-12-02 的源码差距快照。后续 PR 已完成多轮实现，以下校正为当前有效状态；旧快照中“尚无实现”的叙述不可再当作当前 main 状态。

| 系统 | 已进入 main 的实现 | 当前剩余差距 |
|---|---|---|
| SDD-00 | PR #14：SimulationClock、统一 simulation_delta、真实 world_time 存档/读档与槽隔离 | Seed 生命周期、宏观地理、复杂实体持久化仍待后续规格 |
| SDD-09 | PR #15：共享 Walkability、有界 A*、玩家路径跟随；工作与建造已复用 | 怪物移动、更大规模多代理预算和更完整动态占位未做 |
| SDD-01 | PR #17/#19：自主采矿/研究、claim、真实路径成本排序；PR #53/#54：共享工作身份与名册 | 健康状态门、更多工作提供者、规模压力验证仍待补齐 |
| SDD-02 | PR #29：统一地面物品堆与采集产出；PR #39：cargo、拾取/放下、蓝图材料交付 | 通用存储设施、跨场景资源流和完整数量守恒/迁移审查仍需完成 |
| SDD-03 | PR #39：蓝图、材料送达、施工工作、木墙/木门/研究台完工态 | 更广建筑类型、完整地形规则、损坏/维修/摧毁尚未覆盖 |
| SDD-04 | 蓝图送达使用当前 hauling / cargo 基础 | 通用存储库存、存储筛选、生产订单与配方原子提交未实现；MVP-05 规格见 PR #57 |
| SDD-05/06 | 战争迷雾、探索记忆、植物生态与腐化地块通道 | 前沿据点、怪物实体、攻击/防御、死亡触发局部腐化未实现 |
| SDD-07 | PR #44/#51：真实浆果食物循环；PR #48：精力与原地休息 | 健康、受伤、死亡和严重需求状态门未实现 |
| SDD-08 | 基础研究节点、研究台和研究进度已存在 | 完整科技解锁与长期发展仍未形成完整系统 |

所有本表测试结论均来自对应 PR 提供的本机 Godot 4.7.2 证据，不等同于 GitHub Actions CI。当前 SDD 索引为 `docs/production/SDD-INDEX.md` v0.11。

---


## 1. 关键发现摘要

| 优先级 | 发现 | 证据 | 影响 |
|---|---|---|---|
| ~~Blocker（系统底座）~~ **已实现** | 世界时间存档字段始终写入 0.0 | Issue #13 / PR #14：`SimulationClock` + `_commit_session()` 写真实 `world_time`；冷启动 8/8 | 已解决；见 `docs/technical/evidence/issue-13/` |
| ~~High~~ **已实现** | 殖民者移动和工作直接使用自身 `_process(delta)` | Issue #13 / PR #14：`colonist.simulate(simulation_delta)`，暂停帧 no-op | 已解决；工作周期进度本身仍未持久化 |
| ~~High~~ **最小版本已实现** | 没有网格导航、障碍检查和可达性服务 | 本轮：`walkability.gd` + `navigation_service.gd` + 直接移动路径跟随；21/21 headless、22/22 graphical | 玩家移动已寻路；工作/施工/怪物接入仍待各自 SDD |
| ~~High~~ **最小版本已实现** | 殖民者没有稳定 ID、个人工作优先级和自主调度 | Issue #16：`work_settings.gd` + `work_scheduler.gd` + 调度循环；44/5/4/2 项新测试与 637 项回归断言全通过 | 自主采矿/研究闭环已打通；生存需求状态门与更多工作提供者仍待后续 SDD |
| ~~High~~ **植物切片已实现** | 没有植物/生态状态，腐化也没有独立地块通道 | Issue #21：`plant_types.gd` + `plant_ecology.gd` + `plant_view.gd`，植物与腐化为独立通道；103/12/8/7 项生态检查 + 14 套回归全通过（共 806 条断言）；自然生长/扩散游标走稀疏生态记录，腐化与世界空间扩散均支持跨区块，植物记忆进入探索记忆 v3 并有文件级往返；历史扩散按真实切片时间追赶 | 自然存量与"腐化无植物"规则已可玩；采集产出、动物、复杂生态链仍未实现 |
| High | 资源数据只支持有限的专用数组，不能直接当通用物品系统 | scripts/world/chunk_data.gd:21-24,134-142 | 地面堆目前是每格一个矿物 ID/数量通道；不能直接支持同格多类型物品、携带物、存储容器 |
| High | 建筑数据仍为即时、免费注册/放置 | scripts/world/colony_state.gd:27,100-124；building_types.gd 目前仅研究台可放置 | 没有施工蓝图、材料需求/消耗、施工进度、耐久或摧毁状态 |
| Medium | 存档版本仍是根版本 3、殖民地 schema 1 | world_save.gd:31-38、colony_state.gd:27 | 后续新增殖民者、物品、施工、腐化、怪物状态必须有增量迁移 |
| Medium | 当前研究系统是很小的原型 | ColonyState 存储节点解锁和秒数；ResearchTree 是静态节点表 | 可复用现有基础，但不能把现有两节点当作最终成长系统 |

## 2. SDD-00：世界与持久化基础

### 已有能力（可复用）

- ChunkCoords：32×32 区块，世界格/区块/局部格换算；负坐标使用 floor 语义。
- ChunkGenerator：基础地形按固定 Seed 和绝对世界坐标采样。
- ChunkJob + ChunkStreamer：后台 WorkerThreadPool 只生成纯数据，主线程应用视图；活动/缓存/待处理/队列和存档 provider 已建立。
- ChunkData：地形与资源覆盖数据分离。
- WorldSave：单槽实例、单文件 world.json、临时文件替换和回读验证、坏档严格拒绝。
- ExplorationState：UNEXPLORED/EXPLORED/VISIBLE 三态和探索记忆；可见资源快照受战争迷雾约束。

### 必须补齐

1. ~~**真实世界时间来源：** 当前 _commit_session() 在 colony_exploration.gd:512 传入常量 0.0。~~ **已由 Issue #13 / PR #14 完成**：`SimulationClock` 为唯一时间源，保存/读档/暂停共用；冷启动与槽隔离实测通过。
2. ~~**时间驱动迁移：** 当前 Colonist 的移动/工作在自身 _process(delta) 中推进。~~ **已由 PR #14 完成**：统一 `simulation_delta`，暂停帧不修改状态。
3. **Seed 生命周期：** 当前 ChunkCoords.SEED 是代码常量，存档写入 Seed 但实际生成路径默认仍使用常量；需要明确新世界 Seed、加载时 Seed 校验和兼容边界。
4. ~~**地块扩展层：** 为未来腐化状态提供独立数据通道，不能复用 terrain ID、矿石 ID 或渲染 atlas 索引。~~ **已由 Issue #21 建立**：`ChunkData` 新增植物通道（`plant_type` / `plant_biomass` / `plant_flags` / `plant_updated` / `plant_next_slice`）与 `corruption` 通道，腐化不改地形 ID、不复用矿石通道；`corruption` 目前由原型噪声场驱动，真实腐化来源仍归 SDD-06。
5. **实体持久化归属：** 当前 WorldSave 包含 chunks、exploration 和 colony_state；殖民者/怪物/地面物品实体的权威归属要逐项明确，不能散落多份重复状态。

### 初始实现边界

不重写现有 ChunkStreamer/WorldSave。先增加最小 SimulationClock 和持久化集成，并通过暂停/继续/冷启动测试证明 world_time 不再重置为零。

## 3. SDD-09：导航与寻路

### 已有能力（本轮实测）

- 世界格/区块坐标转换、确定性基础地形、活动/缓存/已暂存修改区块；
- 共享 `scripts/world/walkability.gd`：海洋、建筑占地、动态阻挡、数据优先级（活动 → 已修改运行时 → 存档暂存 → 确定性生成），不加载视图；
- 共享 `scripts/world/navigation_service.gd`：八方向有界 A*、1/√2 成本、禁斜穿角、稳定邻接与平局决胜，失败状态区分 `no_path` / `budget_exhausted` / `data_unavailable` / `target_blocked`；
- 玩家直接移动命令已改为沿世界格路径跟随，复用 `simulation_delta`；暂停冻结位置与路径进度；
- 21/21 headless、22/22 graphical；MVP-01/02 全套回归通过。

### 仍有差距

- 采矿/研究命令仍走显式 approach cell，尚未改用导航接口；
- 工作调度器、施工者、怪物尚未调用共享导航服务；
- 多殖民者总预算、动态格占用（软锁）、路径缓存和跨帧分批尚未实现；
- Seed 生命周期仍由 `ChunkCoords.SEED` 常量决定，未借本任务重构。

### 初始实现边界

已按 SDD-09 交付最小垂直切片；不建设通用交通、道路编辑器、行为树或怪物 AI。

## 4. SDD-01：殖民者与工作执行

### 已有能力

- Colonist 支持 command_move、command_mine、command_research，并新增 `command_work_path()`（真实 A* 路径的工作移动）。
- 同一殖民者一次只有一个工作目标。
- 研究/采矿周期完成后通过信号由控制器验证和提交；未完成周期不会产生资源。
- ~~殖民者节点没有稳定持久化 ID、个人工作优先级和自动工作调度。~~ **已由 Issue #16 完成**：稳定 ID（`colonist_id` → 节点名 → `colonist@<instance_id>`，重复 ID 阻断调度）、`WorkSettings`（0=关闭、1..4 优先级）、`WorkScheduler`（稳定目标键预留）、中央调度（0.4 s 间隔、有界候选与路径尝试）、直接命令抢占、离屏区块 pin、`work_settings` 存档字段与 v1 迁移。

### 已实现（Issue #16 / `bf43225`）

- 稳定殖民者 ID 与长期工作设置存档（`scripts/world/work_settings.gd`、`scripts/world/world_save.gd`）；
- 两类工作来源（地表采矿、研究）接入同一候选表与同一优先级排序，优先级真正参与比较；
- 目标预留、过期释放、失败计数与重复提交保护（`scripts/world/work_scheduler.gd`、`_reconcile_assignments()`）；
- 自动任务选择：`priority` → 真实路径成本 → 稳定键决胜（Issue #18），每次调度 pass 的 A* 调用数设上限；
- 直接命令覆盖自动工作，并在命令前释放预留；
- 采矿只读 `ExplorationState` 记忆索引，未探索资源不会被领取；
- 手动采矿/研究与自动工作共用同一张预留表（PR #17 审查修复），玩家目标不会被自动调度重复领取。

### 剩余差距

1. **与 SDD-07 的危急状态门未集成**（生存需求未实现），「暂时不可工作/移动受限」目前只有统一时钟暂停这一条被验证；
2. ~~同优先级未按移动成本排序~~ **已由 Issue #18 完成**：成本取 `NavigationService.find_path()` 的真实返回值（采矿取最便宜的相邻交互格），优先级仍是第一键，等成本再按稳定键；每名殖民者每 pass 限 6 次调用、整 pass 限 12 次，交互格探测分别计入。剩余：交互格只探测前 4 个（按 octile 估算排序），不是八格全测；
3. **路径失败只做安全终止**：重规划失败即丢弃工作目标、释放预留并在提交处再校验站位（PR #17 审查修复），手动与自动的停止原因都会以 `work stopped: <reason>` 写入 HUD，但不做多步绕路重规划；
4. **工作提供者仍只有两类**：建造、搬运、拆除等工作需要各自 SDD 接入同一调度接口；
5. **多殖民者/多提供者规模未验证**：单次调度的路径尝试上限（6）是否需要按人数缩放仍未定；
6. **工作周期进度不持久化**（符合规格 7.2，但与「复杂工作可恢复」相距较远）。

详见 `docs/technical/issue-16-autonomous-work.md` 第 8、9 节与 `docs/technical/issue-18-path-cost-ranking.md` 第 8、9 节。

### 注意

先复用当前采矿和研究两个工作来源，打通一条自动领取循环。不要先做通用任务图、复杂行为树或技能系统。

## 5. SDD-02：资源与物品实体

### 已有能力

ChunkData 当前包含四个专用数组：
- surface_ore_ids
- surface_ore_remaining
- ground_ore_ids
- ground_ore_counts

mine_one_unit() 将一个单位从同格裸矿移到该格的地面矿堆，并在同一操作中改变两组数组。

SurfaceOre.validate_cell() 明确禁止同一格混合两种矿物。当前地面堆不是通用物品实体。

植物自 Issue #21 起有独立状态通道（物种/生物量/根系/时间戳/扩散游标）与独立存档 payload，`ecology_version` + `ecology_generator_version` 两个根标记控制兼容；自然生长与扩散游标以**不含地形的稀疏记录**持久化（`ecology_only`），因此"无人区也在演化"是可持久的事实而不是靠重建基线；采集只扣生物量，**不产生任何物品**（掉落固定为 0），这正是 SDD-02 要接的缺口。

### 必须新增

- 通用稳定物品堆 ID；
- 支持同格多个 item type/多个 stack；
- 殖民者携带物和存储容器持有状态；
- 拾取/放置/存储的唯一归属与数量守恒；
- 与旧专用矿物数组的迁移策略。

### 初始实现边界

优先采用渐进迁移：先将已有铁/铜矿堆转为通用 stack 数据，逐存档版本迁移；不能一边保留两套实时权威库存，一边同步更新造成双写分叉。

## 6. SDD-03/04：建筑、施工、存储和生产

### 已有能力

- ColonyState schema v1 已保存建筑 ID/类型/坐标、占地索引及研究状态。
- BuildingTypes 目前只有 research_bench 可以放置；generator/conduit/scanner/driller 只是保留类型。
- place_building() 当前是即时、免费的原型放置。
- can_place() 当前校验类型、研究门槛、坐标和建筑重叠；没有查 terrain walkability。
- 没有通用存储容器、自动搬运和生产配方系统。

### 必须新增

- 施工规划/完工状态；
- 材料从真实地面堆/存储位置到施工点的交付；
- 施工进度与材料扣减原子提交；
- 建筑完工/可用/损坏/摧毁状态；
- 存储容量/接受物品规则；
- 搬运预留/拾取/携带/放置；
- 生产配方、投入预留、原子产出；
- 建筑占地接入导航阻挡查询。

### 依赖拆分

SDD-03 只实现施工所需的最小材料送达；SDD-04 扩展通用存储和自动搬运。这样避免施工与完整物流互相等待。

## 7. SDD-05/06：前沿、腐化和怪物

### 已有能力

- 连续区块世界、探索和战争迷雾；
- 当前没有前沿据点注册、怪物实体；
- Issue #21 提供了**原型**腐化地块通道：`ChunkData.corruption` + 每存档区块的 `corrupted` 列表 + `corrupt_area()` 在世界空间跨区块原子清除植被（活动/LRU/存档/生成四类区块统一解析，非驻留区块立即落盘）；腐化来源目前是噪声 + 距原点渐变，只用于驱动植物规则，尚不是玩法意义上的腐化系统。

### 必须新增

- 前沿据点身份及与主殖民地的联系；
- 据点周围建筑/活动资产归属；
- 怪物稳定身份、生成与死亡记录；
- 越线暴露/防守边界规则；
- 怪物感知、寻路、攻击和建筑耐久；
- 怪物死亡时的局部腐化事件；
- ~~腐化地块状态持久化~~ **已由 Issue #21 提供通道**（存档内 `ecology.corrupted`，读档严格拒绝"既腐化又有植物"）；剩余的是真实腐化来源、生产侧查询与怪物死亡腐蚀事件。

### 先做的纵向切片

一个越线前沿建筑 + 一个怪物 + 一条可达路径 + 一次攻击/摧毁 + 怪物死亡局部腐化 + 区块卸载/重载与存档验证。通过后再增加怪物种类或更多据点行为。

## 8. SDD-07/08：生存与研究成长

### 已有能力

- 最小研究节点和进度已保存在 ColonyState。
- 没有健康、食物和休息状态。

### 必须新增

- 殖民者健康/饥饿/精力状态与持久化；
- 实际食物物品的消耗和自动进食；
- 休息位置/休息工作和状态恢复；
- 生存状态对工作执行的硬门；
- 研究节点、前置/进度和能力解锁与统一工作/模拟时间集成。

先完成“食物在物品堆中 → 殖民者取食 → 物品数量扣减 → 饱食恢复”的闭环，再增加复杂需求。

## 9. 当前外部阻塞

- [Issue #10：PowerGrid evaluator 尚不可执行](https://github.com/Love-DC/Unbroken-Frontier/issues/10) 仍然 open。它证明当前 02C-B PowerGrid 基础未完成，不影响已合并的 02C-A，但不应把 02C-B 视为可用系统。
- Issue #13 / PR #14 已完成并合并到 main；本轮 SDD-09 最小实现见 [PR #15](https://github.com/Love-DC/Unbroken-Frontier/pull/15)，分支 `feat/issue-12-navigation`，关联 Issue #12 但不关闭它。
- 本轮已有 Godot 4.7.2 实跑证据：`docs/technical/evidence/issue-12/`；静态差距与实测结果已分开标注。

---

**结论：** 当前代码提供了无限区块、确定性基础地形、战争迷雾、基础资源覆盖、植物与腐化地块通道、存档底座、统一模拟时间、最小共享导航和少量建筑/研究原型。完整殖民经营所需的通用物品、施工、物流、据点、怪物/腐化和生存需求仍需逐项建立；植物的采集产出、动物与复杂生态链、导航的工作/怪物接入与多代理预算也尚未完成。
