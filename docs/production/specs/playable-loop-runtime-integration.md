# 可玩主循环运行时接入与系统所有权规格 v0.1

**状态：** 技术架构规格 v0.1（2026-12-27，基线 main `d98b02ce`；只定义跨系统运行时接入、状态所有权、数据/模块契约、存档边界、性能预算、自动化验收与依赖门，不改数值、不改代码，不重新设计已批准玩法）。
**负责边界：** 控制器（`colony_exploration.gd`）与 `player_hud.gd` 的职责重构及相关核心架构调整由 Codex 负责。本规格不制定、不重复其重构路线；只冻结模块侧边界、依赖门与可由其他写者独立完成的切片。实现任何涉及控制器内部规则的切片前，先满足 §4.4 的稳定接口条件。
**上位规格：** 已归档的十份实施规格与设计文档见 [SDD-INDEX](../SDD-INDEX.md)「已归档实施规格」小节；交付/在制品规则见 [开发手册](../uf-development-flow.md) 与 [#103 批准记录](https://github.com/Love-DC/Unbroken-Frontier/issues/103#issuecomment-8100053753)。

## 1. 目的与非目标

**目的**
1. 把已归档的居民生活、农业畜牧、建筑生产、科技、健康战斗、探索腐化、事件线索、知识传承等切片接到同一条**可玩的殖民地主循环**上：玩家在正常开局中能看得到、做得成、坏了能恢复、存档退出重进不丢失。
2. 明确每一类状态的**唯一所有者**、静态数据来源、模块接口（区分稳定/未稳定）、存档边界、性能预算与验收证据。
3. 给出当前波次：已合入基线、在制 PR 的精确状态与解除条件、可独立实施的 Ready 任务、以及必须保持 Blocked 的依赖。

**非目标**
- 不修改任何已批准规则或数值（#1110/#1114 及各自规格冻结的常量保持原值）。
- 不重写控制器、不新增调度器/第二账本/第二存档系统、不在 HUD 重复推导领域规则。
- 不预写未批准内容（作物、伤情、事件、知识、MOD 协议等，见各规格 §待裁决）。
- 不把无玩家入口的纯函数或临时证据 PR 计为“可玩进展”。

## 2. 基线事实（main `d98b02ce`，2026-12-26 18:50 UTC 核对）

### 2.1 最近合入与精确提交
| 内容 | 提交 / PR | 说明 |
|---|---|---|
| 交付与在制品门禁（纯文档） | `6d269d0c`（#1157） | 完成定义、Dot 端到端负责、在制上限（开发 6 / 待技术审查 3 / 待公共 CI 3） |
| D1 `ProgressUnits` 纯函数与单测 | `27e49396`（#1153，Issue #1138 关闭） | 接入 `tools/check-colony.ps1` Core 名单 |
| 工业生存夹具健康值口径 | `d98b02ce`（#1145，Issue #1135 关闭） | 期望值由 `HealthConfig`/时钟推导，不改数值 |
| 进度契约 v1.3 勘误 | `8e1b9bea`（#1156） | 全域不动点精确门为 `r >= r* = 2/(1+1e-6) ≈ 1.999998 s`；`r >= 2.0 s` 仅充分 |
| 实施规格与索引归档 | `b1e3f814` / `3d08d273` 等 | 十份规格 + 设计 + SDD-INDEX 已入 main |

### 2.2 模块现状（规模用于识别重复实现与职责归属，不是绩效指标）
| 模块 | 行数 | 当前角色 / 状态 |
|---|---:|---|
| `godot/scripts/dev/colony_exploration.gd` | 19,377 | 运行时编排大控制器；**Codex 重构负责区**；含研究结算、需求判定、战斗命令、工作派发、蓝图/施工等规则残留 |
| `godot/scripts/world/colony_state.gd` | 3,468 | 殖民地持久账本 + 门面；当前 `SCHEMA_VERSION = 10`，含 10 个按特性递增的子版本常量；#1144（S1）合入前是独占写窗口 |
| `godot/scripts/world/world_save.gd` | 1,862 | 世界根存档 `VERSION = 4`；区块/植物史/官方 MOD/有限世界/actor_locations 通道 |
| `godot/scripts/world/work_settings.gd` | 1,109 | 工作优先级/个人设置/农田标记与暂停位；`SCHEMA_VERSION = 5`，`FARM_PAUSE_SOW = 1`、`FARM_PAUSE_HARVEST = 2` |
| `godot/scripts/world/plant_ecology.gd` | 833 | 植物生态与腐化通道、历史事件类型 1–5；纯函数静态模块 |
| `godot/scripts/world/building_types.gd` | 733 | 建筑静态目录（含 `unlock` 声明，待 T3 收口） |
| `godot/scripts/world/exploration_state.gd` | 668 | 探索/可见性/地面物品查询；`STATE_VERSION = 5` |
| `godot/scripts/world/recipe_types.gd` | 214 | 配方静态目录（`_BASE` + `ActiveContent`）；`berry_meal` 输入 `food.berry: 10`（#1120/`638b4a9e`） |
| `godot/scripts/world/item_types.gd` | 138 | 物品静态目录；`FOOD_BERRY_PER_BIOMASS = 1.0`、`CARRY_CAPACITY = 60` |
| `godot/scripts/world/work_dispatch.gd` | 126 | 派工纯查询/选择（与 `work_execution.gd` 配套） |
| `godot/scripts/world/production_input.gd` | 121 | 生产取料/库存候选与确认拾取纯函数 |
| `godot/scripts/world/production_execution.gd` | 101 | 生产执行事务（`advance`/`commit`），按完工提交输出 |
| `godot/scripts/world/research_tree.gd` | 86 | 3 个科技节点 `_NODES` 门面；`SHELTERED_BENCH_FACTOR = 1.25`；T2 将切到 JSON |
| `godot/scripts/world/work_execution.gd` | 83 | 工作开始投影 `start(...) -> Start`；纯静态、无状态 |
| `godot/scripts/world/food_config.gd` | 83 | 食物常量与顺序：`INITIAL_FOOD=100`、`DRAIN_PER_COLONY_DAY=80`、`SEEK_THRESHOLD=30`、`WARNING_THRESHOLD=15` |
| `godot/scripts/world/population_roster.gd` | 70 | 人口名册；尚无知识集合（K2 未来加 `knowledge`） |
| `godot/scripts/world/progress_units.gd` | 41 | D1 已合入：`encode_ppm`/`seconds_from_ppm`/`legacy_ppm_from_seconds` |
| `godot/scripts/world/material_demand.gd` | 40 | 生产/搬运用料需求查询适配 |
| `godot/scripts/world/health_config.gd` | 16 | `INITIAL_HEALTH=100`、`STARVATION_DAMAGE_PER_COLONY_DAY=25`、`REST_RECOVERY_PER_COLONY_DAY=12`、`RECOVERY_MIN_FOOD=50` |
| `godot/systems/survival/needs_system.gd` | 9 | **占位**（仅 `INTERFACE_VERSION = 1`）；真实三通道账本由 S1 #1144 实现 |
| `godot/systems/survival/need_config.gd` | 0 | **空文件**；由 S1 填注册表 |

### 2.3 测试与 CI 事实
- 入口：`tools/uf.ps1 -Task All|Core|Food|Site|Cargo|Hud|Build` → `tools/check-colony.ps1`。Core 当前名单：`health_state, underground_ledger, power_grid, power_grid_integration, progress_units, industrial_survival`（#1154 合入后加入 `tech_catalog`），全部要求脚本位于 `godot/scripts/world/test_<name>.gd` 并匹配各自结果标记（普通套件为 `[<NAME>_RESULT] total=N failed=0 ok=true`；`underground_ledger`/`industrial_survival` 等为 `checks=… failures=0`）。
- `.github/workflows/` 有 18 个 workflow，全部按 `pull_request` 的 `paths` 白名单触发（部分带 `workflow_dispatch`）；**没有任何持久化 workflow 调用 `tools/uf.ps1 -Task Core` 或运行 `--uf-food-mode=cooking`**，也没有 workflow 覆盖 `test_seed_sow_continuation.gd`。
- `godot-day-physiology.yml` 的 paths 含 `food_loop_driver.gd`/`research_tree.gd` 等，但**不含** `recipe_types.gd`、`food_config.gd`、`item_types.gd`；其食品步骤只跑 `rates_only`。这是 #1120（`638b4a9e`，2026-12-26T08:01:13Z）把 `berry_meal` 改为 10 枚浆果后漏改 `food_loop_driver.gd::_run_cooking` 却无红灯拦截的结构原因（#1160）。

## 3. 可玩主循环与系统所有权

### 3.1 目标主循环（正常开局，不注入资源）
1. 主菜单新殖民地/读档进入世界（`WorldSave`）；2. 寻果、进食、饥饿/健康变化（`FoodConfig`/`HealthConfig` + 需求账本）；3. 标记农田、取种、到格播种（`WorkSettings` 标记 + `PlantEcology` 植物 + A0 认领续接）；4. 生长、收获、搬运、入仓/随身（`ExplorationState` 地面 + `ColonyState` 库存/携带）；5. 建造灶台/食仓并生产（`BuildingTypes`/`RecipeTypes` + 施工/生产事务）；6. 灶台消耗 10 浆果产 1 餐并真实可食（`ProductionExecution`、产品落地面/入仓）；7. 休息/睡眠/精力恢复与健康（`NeedsSystem` 目标态）；8. 研究台推进并解锁科技（`ResearchTree`/`TechCatalog` + `ColonyState` 科研账本）；9. 危机与恢复：饥饿、受伤/倒地、怪物/防御（后续 Blocked 切片）；10. 保存 → 退出 → 新进程读回：库存、随身、地面、工作/农田、生产在制、需求/健康、探索记忆、植物历史、MOD 组合一致。

### 3.2 所有权矩阵（目标态；未稳定项显式标注）
| 域 | 权威持久状态（唯一所有者） | 静态数据 / 规则来源 | 运行时接口与稳定度 | 控制器/UI 边界 |
|---|---|---|---|---|
| 居民需求与生活 | `ColonyState` 中现有需求字段；S1 后由 `NeedsSystem` 拥有三通道读写，`ColonyState` 只保留组合与薄门面（线格式不变） | `FoodConfig`、`HealthConfig`、`SimulationClock`、`NeedConfig`（S1 填充） | **未稳定**：`NeedsSystem` 当前仅占位；S1 #1144 合入后按其冻结接口 | 控制器只做输入与调用；不得再写阈值字面量或第二份食物/精力/健康计数 |
| 工作、进度与时长 | `WorkSettings`（优先级/个人配置/农田标记与暂停位，schema 5）；在制生产进度最终归 `ColonyState` D2 新 schema（ppm） | `ProgressUnits`（**稳定**，D1 已合）、`WorkSettings.KNOWN_JOBS`、`SimulationClock` | `WorkExecution.start(...)`、`WorkDispatch`、`ProductionInput`、`MaterialDemand`（**稳定静态**） | 控制器只编排与提交；所有进度单位换算必须经 `ProgressUnits`，不得私写 `ppm` 公式 |
| 农田与生态 | 地面/植物：`ChunkData` + `PlantEcology`（含腐化位、历史事件）；农田标记/暂停：`WorkSettings`；A0 不新增字段 | `PlantTypes`、`ItemTypes`、`RecipeTypes`（输入输出）；A1 后 `CropTypes`（未批准） | `PlantEcology.purify_corruption`/`cleanse_area` 为 E1 技术候选（未实现）；A0 续接经 `WorkExecution` 纯投影 | 控制器只保留取种/播种接线；A2 后农田规则迁领域模块，HUD 只读投影 |
| 物品、仓储与生产 | `ColonyState`（storage/cargo/production/ledger 事务）；地面堆归 `ExplorationState`/区块 | `ItemTypes`、`RecipeTypes`、`Builtin`/`ActiveContent` 内容门面 | `RecipeTypes.input_of/output_of/input_count/seconds_of`、`ItemTypes.*`、`ProductionExecution.advance/commit`、`ProductionInput`（**稳定**） | 产出只在完工事务提交；UI/控制器不得库存注入；物品先在真实携带/地面/仓间守恒转移 |
| 科技 | `ColonyState` 的科研进度与 `unlocked` 集合；`ResearchTree` 只做只读门面 | `builtin_techs.json` + `TechCatalog`（T1 在途 #1154），现存 `ResearchTree._NODES` 在 T1 后与 JSON 双份，T2 消除 | T1 `TechCatalog.parse/validate/validate_unlock_registry`（**已审待合**）；`ResearchTree` 静态接口保持兼容 | 控制器 `_apply_research_cycle` 只做推进/完成上报；**不得新增规则分支**（K3 也在此处只调用 `KnowledgeRules`） |
| 建筑、施工与空间 | 蓝图/在制施工/建筑实例当前在 `ColonyState` + 控制器；目标归属待 Codex 控制器收敛后定 | `BuildingTypes`（含 `unlock` 声明，T3 前与注册表双份）、`WorkSettings`/区域数据 | **未稳定**：建筑完工/施工派工是控制器重构区；R1–R3/R5 产品未冻结 | 不得另建建筑耐久/空间/前哨系统；R4 仅显示层可评估 |
| 健康、医疗与战斗 | `ColonyState` 健康/伤害/死亡（schema 8）与 `HealthConfig`；伤情通道 H2 未来新增（须等 #1144 与 D2 后） | `HealthConfig`；`injury_rules.gd`/`combat_rules.gd` 为未来规则模块（H1/H5 产品未批） | **未稳定**：现有战斗/倒地/喂食行为嵌在控制器（`combat_mode`、`_attack_route`、`_apply_attack_cycle`、`try_civilian_evade`、`issue_combat_position`、`release_combat_orders` 等） | H3/H4 规则先以纯模块与测试表达，控制器接线按单窗与 Codex 范围协调；不得写死原型阈值 |
| 探索、腐化与事件 | 探索记忆 `ExplorationState`（v5）；腐化/历史在 `PlantEcology` 与区块存档；事件/线索/目标未来归 `WorldInformation`（未实现） | `PlantTypes`、`FaunaTypes`、`PlantEcology` 常量；`EventCatalog` 未来加入 | `ExplorationState` 查询（稳定）；E1 净化接口与 `WorldInformation` 均未实现/未稳定 | 事件只在显式钩子上报（V3）；地图/线索只做只读投影，不揭雾、不泄露实时敌情 |
| 知识与传承 | 个人掌握：`PopulationRoster` 未来 `knowledge` 集合（K2）；历史发现保留在 `ColonyState.unlocked`（#1122 P3） | `KnowledgeCatalog`（K1，未批准） | 全部 Blocked（K1–K7） | HUD 只读展示，不显示综合评分/潜力预测 |

**硬规则：** 任何领域规则只在其所有者或规则模块中计算一次；控制器/UI 只读取结果或调用接口；账本变化必须经所有者事务成功返回后生效；失败不留下半更新状态。

## 4. 数据契约、模块接口与存档边界

### 4.1 账本与事务不变量（全系统）
1. **单一账本**：数量、进度、需求、健康、科研、库存以 §3.2 指定所有者为唯一事实源；读模型与测试断言都不得另存镜像状态。
2. **先转移后提交**：地面拾取/入库/取料/装料走现有真实物品事务（`remove_cargo`/库存扣减/地面提交）；失败时保留原状态与物主。A0 的 `sow:<plot>` 认领、生产在制与施工领料均遵守。
3. **产出只按提交计**：生产/烹饪的 `production_remaining` 只在完工提交时变化（`advance_production` 本身不扣批次）；只有实际落地的 `food.meal` 才算成品，已消耗原料不可隐式回滚。
4. **确定性**：同种子、同倍率、同工作设置、同操作序列得到相同状态迁移；不依赖帧率（固定 30 fps 步进）或迭代无序字典。
5. **纯投影不写账本**：`ProgressUnits`、`TechCatalog`、`WorkExecution`、`WorkDispatch`、`ProductionInput`、`MaterialDemand` 等静态模块无状态、不读写存档、不 preload 控制器/UI。

### 4.2 静态数据与交叉校验契约
- 内置内容统一经 `ActiveContent`/`Builtin` 门面读取（`RecipeTypes`/`ItemTypes`/`FoodConfig` 已如此）；新目录（`TechCatalog`，未来 `CropTypes`/`EventCatalog`/`KnowledgeCatalog`）沿用“纯静态解析 + 严格字段校验 + 未知字段/重复 ID/未知引用拒绝 + 返回只读副本”。
- 跨目录 ID 必须由测试奇偶校验固定：物品 ID（`ItemTypes`）↔ 配方输入/输出（`RecipeTypes`）↔ 建筑可执行配方（`BuildingTypes`）↔ 科技解锁建筑（`TechCatalog.validate_unlock_registry` 对 6 项科技门控建筑双向比对，不含 `research_bench`）。当前 T1 以 `ResearchTree`/`BuildingTypes` 现状快照做奇偶校验，避免静态表与运行时双份漂移。
- 既有数值是契约不是默认值：`berry_meal` 10→1 餐（6.0 s）、`CARRY_CAPACITY = 60`、`FOOD_BERRY_PER_BIOMASS = 1.0`、食物/健康常量等只能经对应规格修订后再改。

### 4.3 稳定接口清单（其他切片可直接依赖）
| 模块 | 接口（现行 main 或已审候选） | 边界条件 |
|---|---|---|
| `ProgressUnits` | `encode_ppm(progress_seconds, required_seconds, finished)`、`seconds_from_ppm(ppm, required_seconds)`、`legacy_ppm_from_seconds(...)` | 阈值 `required_seconds > 2ε` 才合法；D2 校验入口须拒绝 `0 < r <= 2ε`；`FULL_PPM = 1_000_000`，未完工上限 `999_999`；规范往返 `encode(decode(ppm)) == min(ppm, K(r))`，`K(r)=999_999 ⇔ r >= r* ≈ 1.999998 s`（v1.3） |
| `TechCatalog`（T1，候选） | `parse`/`validate`/查询/`validate_unlock_registry`；数据 `builtin_techs.json` schema 1 | 显示名以现行 `ResearchTree` 为准（`Ground-penetrating Scanner`）；设施只校验 ID 格式，建筑存在性归 T2/T3 |
| `RecipeTypes` / `ItemTypes` | `input_of/output_of/input_count/output_count/seconds_of/stage_of/alternatives_for`；`FOOD_BERRY_PER_BIOMASS`、`CARRY_CAPACITY`、`food_restore`、`is_valid_count` | 测试/运行时都从生效配方读取数量，不得写死 1 或 10（#1160 教训） |
| `ProductionExecution` / `ProductionInput` / `MaterialDemand` | 生产推进/提交、库存/随身候选与确认拾取、用料需求查询 | 只管候选与事务适配，不持有新账本 |
| `WorkExecution` / `WorkDispatch` | `start(scheduler, worker, sample, source, issue, budget) -> Start` 等纯静态投影；A0 续接纯赋值 | 不添加优先级特判或回退扫描 |
| `ExplorationState` | 地面物品/可见性/作物与动物格查询、档案状态 v5 | 跨区块读写走统一入口，维护历史一致 |
| `NeedsSystem`（S1 后） | #1134 冻结的三通道账本与 `ColonyState` 门面 | S1 合入前**不可**被新切片当作稳定接口 |

### 4.4 未稳定接口与依赖门（必须标 Blocked 或走协调窗口）
- **Codex 负责区**：控制器内工作派发/取消/路线/施工/研究/战斗/休息判定，`player_hud.gd` 读模型，以及控制器拆分后的新模块边界。本轮不制定替代重构路线；不得抢先建立平行的“统一派工/统一预留/战斗规则”模块与这些重构竞争。
- 具体未稳定入口：`colony_exploration.gd::_apply_research_cycle`（K3）、`_apply_seed_fetch_cycle`（A0 已由 Dot 在单窗内完成最小接线；后续 A2 等须等窗口）、`_evaluate_rest`/`_tick_food_state`（S2/S3）、`combat_mode`/`_attack_route`/`_apply_attack_cycle`/`try_civilian_evade`/`issue_combat_position`/`release_combat_orders`（H4/H6）、建造/蓝图完工流（R1/V3）、所有事件钩子插入点（V3）。
- 规则：新增切片若**必须**改上述入口或其规则，则标 **Blocked**，并写明“等待 Codex 公布范围/接口”或“需 #1143 单窗认领”；只依赖 §4.3 稳定接口或新增独立文件的切片可 Ready。

### 4.5 存档边界与版本门
| 存档域 | 当前版本（main） | 变更规则 | 未来占用 |
|---|---|---|---|
| `ColonyState` | `SCHEMA_VERSION = 10`（子版本：UNDERGROUND 9、CARGO 2、FOOD 4、ENERGY 5、STORAGE 6、PRODUCTION 7、HEALTH 8、LIFECYCLE 3、THREAT 10） | S1 #1144 不改线格式；D2 是下一次进度 schema 切换，必须等 S1 合入并与 #1007 串行；新通道“先到先占”，认领时在各自 Issue 记录实际编号；禁止并行两个 `colony_state.gd` 写者 | D2 在制生产 ppm + 旧档迁移；H2/K2/S4 排队 |
| `WorkSettings` | `SCHEMA_VERSION = 5` | 农田/工作配置变更需迁移与旧档缺省；A2/A3/H4 复用前先核对其 7 个旧草稿状态 | A2 作物分配等 |
| `ExplorationState` / 区块 | `STATE_VERSION = 5` | 位图/实体编码扩展严格版本门；不改变已探索记忆语义 | E6/线索投影按事件规格 |
| `WorldSave` 根 | `VERSION = 4` | 新根字段/根版本需旧版本显式拒绝与反走私；`OfficialModSave` 常量同步 | E3 世界倍率、V2 `WorldInformation` |
| 植物历史/腐化 | 事件类型 1–5（GRAZE/HARVEST/CLEAR/CORRUPTION/SOW_BERRY） | E1 新历史类型须提升历史归档版本（规格 #1148：当前 3 → 新写 4，旧 1–3 只读迁移；旧构建对未知版本/事件必须拒绝） | E1 |
| `PopulationRoster` | 成员字段现有 id/name/origin/joined_at | K2 增加严格校验 `knowledge` 集合，旧档缺省空集；需与 `ColonyState` 子 schema 同步 | K2 |

**通用规则**
1. 旧档缺省迁移只补默认值；解码失败（未知字段、超限、非法引用、非整数/非有限数）必须拒绝并保持旧状态不变。
2. 每个存档变更 PR 至少给：同进程往返、独立进程冷读、旧档样本（或构造旧版 payload）迁移、坏数据拒绝负例、回退说明；涉及读档后二次保存的再测 resave。
3. 临时只读证据 PR 的 workflow 不得被合入充当持久门禁；持久门禁必须是随代码长期存在的测试入口（见 §6）。

## 5. 性能预算与观测（工程门槛）

**硬不变量（任一实现不得违反）**
1. 不新增逐帧全图/全实体/全库存扫描；全局遍历只允许发生在玩家命令、研究/生产完成、存档/读档、或按事件边界切片执行。事件系统只显式上报，不逐帧轮询（V3）。
2. 流式区块/生态工作维持既有步长预算：单步 ≤1,024 格（#1005 缺口仍开放）；植物历史重放使用归档/检查点且分页有界（#1017/#916/#915 方向），不得每帧全量重放。
3. 工作候选/地面物资查询按区块增量或权威索引，不随已加载区块数 × 居民数做笛卡尔扫描（#893/#913 方向；控制器侧重构归 Codex，不在本轮另建第二套索引）。
4. 自动生态蔓延（E3）默认倍率 0 时**完全停止**传播计算；>0 时按固定切片推进，只看活动区块。
5. HUD/面板读模型在状态版本变化或显式间隔刷新，不每帧重算领域规则；寻路/食物候选保持一致预算（`FOOD_PATH_BUDGET = 1024`、`MAX_FOOD_CANDIDATES = 16`）。

**工程预算（待用既有夹具实测校准后写回；不冒充产品数值）**
| 场景 | 暂定验收方式 | 证据夹具 |
|---|---|---|
| 空闲/正常 2 居民首日 | 不出现新增每帧 O(作物/居民×全图) 路径；长帧不因本规格切片恶化 | `godot-day-physiology.yml`（20 分钟日长跨构建对比）、`test_day20_research_cold.gd` |
| 保存/读档 | 单次 O(存档体积 + 活动区块)；新通道不复制整图或全历史 | Core `underground_ledger`/`industrial_survival`、冷读夹具 |
| 长档/多区块 | 不新增无界历史/索引常驻内存；新增量结构须可驱逐/重建并测缓存未命中 | #916/#1017 类重载检查、现有流式夹具 |
| 性能回归定位 | 先复用 #175 的可重复基准诉求与现有长档夹具，不另建第二套基准框架；报告 p95 帧时与最慢步骤基线对照 | 基线 `d98b02ce` 实测记录（后续任务补充） |

## 6. 自动化验收契约与当前缺口

### 6.1 证据契约（依据 #103 批准规则）
- 仅承认：**精确候选提交 SHA** + 该 SHA 对应的公共 CI 运行/job 链接 + 日志中的 `tested-source=<full sha>`（或等价精确校验）与结果标记恰 1 行且 `failed=0 ok=true`、无 `SCRIPT ERROR:`/`ERROR:`/`FAIL ` 行（Godot 导入期的已知资源告警须与测试日志分开说明）。
- 本地无头/Windows 绿灯只作开发自检，不替代公共 CI；临时证据 PR（如 #1158/#1159）只读、不合入、结束后关闭；同一提交/套件不重复触发。
- 每 PR 正文/关联 Issue 最终记录：最终 main 合入 SHA、PR、公共 CI 链接、覆盖的套件/模式、未覆盖项、回退方式。

### 6.2 现有入口与典型命令
| 套件/夹具 | 入口 | 结果标记 / 说明 |
|---|---|---|
| Core（注册在 `check-colony.ps1`） | `pwsh tools/uf.ps1 -Task Core -Godot <godot 控制台>` | 逐项 `res://scripts/world/test_<name>.gd`；普通标记 `[NAME_RESULT] total=N failed=0 ok=true`；特殊标记见脚本 switch；本地 Windows 包装器在当前沙箱受限时至少用同命令直跑单脚本并如实注明 |
| Food 模式 | `godot --headless --fixed-fps 30 --quit-after 16000 --path godot res://scenes/dev/food_loop_test.tscn -- --uf-food-mode=<mode>` | 本轮已见 `cooking`（20 项）、`dining`（9）、`recovery`（15）、`rates_only`；标记 `[MODE_RESULT] total=N failed=0 ok=true` |
| 日节律跨构建 | `godot-day-physiology.yml`（候选 vs 旧基准 `638b4a9e`） | `FOOD_RATES_RESULT`/`REST_RATES_RESULT`/`HEALTH_STATE_RESULT` 与 day20 研究冷读 |
| 居民需求恢复 | `godot-resident-needs.yml` | `UF_RESIDENT_NEEDS_RESUME 22/22` |
| A0 取种续接 | `godot --headless --fixed-fps 30 --quit-after 16000 --path godot --script res://scripts/dev/test_seed_sow_continuation.gd -- <mode>`（需隔离 XDG profile；`prepare-cold`→`verify-cold` 分进程同 profile） | 11 模式，标记 `[SEED_SOW_CONTINUATION_RESULT] mode=<mode> total=N failed=0 ok=true` |
| S1 需求账本（#1144） | `res://scripts/world/test_needs_ledger.gd`（待移入）+ Core `needs_ledger` + 新 workflow | `[NEEDS_LEDGER_RESULT] total=N failed=0 ok=true` |

### 6.3 已确认缺口与动作（本轮 18:50 UTC 复核）
| 编号 | 缺口 | 影响 | 动作 |
|---|---|---|---|
| G1 | 没有任何持久化 workflow 跑 `tools/uf.ps1 -Task Core` 或 Core 名单 | `health_state`/`progress_units`/`tech_catalog`/`industrial_survival` 等只在临时证据 PR 或本地跑，合并后无自动回归 | **AUTO-1**（Ready 任务）：新增持久化 Core 公共 CI workflow，仅新增 workflow/CI 辅助文件，不改测试与游戏代码 |
| G2 | 无持久化 workflow 跑 `--uf-food-mode=cooking`；`godot-day-physiology.yml` paths 漏掉 `recipe_types.gd`/`food_config.gd`/`item_types.gd` | #1120 改配方数量后旧夹具静默过期，main 基线红 5 项（#1160） | **AUTO-2**（Ready 任务）：新增/扩展持久化烹饪回归 workflow 并补依赖路径；先合 #1161 清基线 |
| G3 | A0 测试不在任何持久化 runner；仅临时证据 PR #1159 | #1155 合入后 #1132 类缺陷无自动拦截 | 已在 #1155 评论要求本 PR 内加 `godot-seed-sow-continuation.yml`（11 模式）后再 Ready |
| G4 | 变更文件 → 必跑套件缺少显式映射 | 改共享数据/常量易漏回归 | 本规格 §6.2 + 各 PR 审查清单；新数据文件必须在 Core 或专用 workflow 有落点，否则不得合入 |
| G5 | S1 #1144 测试仍在 `scripts/dev/` 且无 runner/workflow | 需求账本关键验收无法自动执行 | 已向 #1144 发精确整改清单（移路径 + Core 名单 + `godot-needs-ledger.yml` + 精确头证据） |

## 7. 实施波次与任务状态（截至 2026-12-26 19:00 UTC）

### Wave 0：已合入 main（可玩/基础）或已归档
- 规格 10 份与索引：`b1e3f814`；交付门禁 #1157：`6d269d0c`。
- D1 `ProgressUnits` #1153：`27e49396`；工业夹具口径 #1145：`d98b02ce`；v1.3 勘误 #1156：`8e1b9bea`。
- 已解决的阻塞：#1138/D1 完成；#1135 过期断言修复；#1034 类共享名单串行开始释放（#1153 已合）。

### Wave 1：在制 PR 与解除条件
| PR | 精确头 | 技术审查 | 公共 CI 证据 | 合入前剩余 |
|---|---|---|---|---|
| #1161 烹饪夹具修复（#1160） | `d7134166` | 通过（[评论](https://github.com/Love-DC/Unbroken-Frontier/pull/1161#issuecomment-8100701674)） | [cooking 20/20](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/51990833806/job/160748430964)、[day physiology](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/51990675858/job/160747936846) | Dot 更新正文、标 Ready、独立合入 |
| #1154 T1 `TechCatalog`（#1141） | `ba11e97c` | 通过（[评论](https://github.com/Love-DC/Unbroken-Frontier/pull/1154#issuecomment-8100700911)）；本地头 134/134 | [technology job SUCCESS](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/51989711787/job/160744868580) | Dot 更新正文（当前写旧头/“Core pending”）、标 Ready、在 #1144 前合入 |
| #1155 A0 取种续接（#1149） | `9c2ae51e` | 代码静态审阅通过；证据复核通过（[评论](https://github.com/Love-DC/Unbroken-Frontier/pull/1155#issuecomment-8100703012)） | PR 3/3 checks SUCCESS；[A0 11 模式 + dining/recovery + X11 SUCCESS](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/51990081613/job/160746076911)；同头 Core 6 项绿 | 先合 #1161；合并 main 后在最终头重跑 Core+Food+A0；**补持久化 11 模式 workflow**；更新正文/标 Ready |
| #1144 S1 NeedsSystem（#1136） | `9edd16e8` | 静态审阅通过（无结构性阻断） | 仅 2 个 Player Entry job，**不算**账本验收 | 测试移到 `scripts/world/`、Core 加 `needs_ledger`、新增 `godot-needs-ledger.yml`、精确头证据（[跟踪评论](https://github.com/Love-DC/Unbroken-Frontier/pull/1144#issuecomment-8100703746)） |

### Wave 2：可独立推进（不改控制器/不碰 Codex 重构区）
- **AUTO-1（Ready）**：持久化 Core 公共 CI（仅新增 workflow/CI 文件；见 §6.3 G1）。
- **AUTO-2（Ready）**：持久化烹饪回归 + 配方依赖路径（仅 workflow 配置；见 §6.3 G2，待 #1161 合入后基线转绿）。
- **T2（Blocked→预备）**：`ResearchTree` 门面委托 `TechCatalog` 读取 `builtin_techs.json`，删 `_NODES` 双份。写范围仅 `research_tree.gd`（必要时 `tech_catalog.gd` 小修）。解除条件：#1154 合入 main **且** 旧草稿 #1034 结案/不再写入（当前仍 open，#1143 已列为待清理）；不触碰运行时数值、存档、控制器。
- **E1（技术候选，暂不 Ready）**：净化纯函数与 `cleanse_area`；无玩家入口前不算可玩，且 `plant_ecology.gd`/`chunk_streamer.gd`/`world_save.gd` 存在陈旧草稿（含 12-25 更新的 #1008），须先清冲突并配 E2 产品定义再排期。
- **R4（可评估，暂不 Ready）**：仅屋顶显示层；须先核对在途 `building_view.gd` 草稿并单独立项，不触碰 Fog/存档/数值。

### Wave 3：Blocked（依赖未稳定接口或产品决定；不得自行开工）
| 切片 | 阻塞原因 | 解除条件 |
|---|---|---|
| D2 进度 schema 切换（#1137） | `colony_state.gd` 独占窗口：S1 #1144 在制，之后与 #1007 串行 | S1 合入；认领时列出受影响旧断言并重验 |
| P0-S2/S3/S4/S5（#1134） | S1 合入 + 控制器休息/进食判定属 Codex 重构区 + S4 需 schema 窗口 + S5 产品/数值 | S1 完成、Codex 公布控制器接口、产品给饮水规则 |
| A1–A5（#1146） | 产品数值未冻结（**A1/A2/A3 内容清单），控制器/存档窗口 | #1114/产品清单批准 + 依赖模块就绪 |
| T3/T4（#1140） | T2 完成 + `building_types.gd`/`colony_state.gd` 窗口 + MOD 协议单审 | 另立接线规格 |
| H1–H6（#1147） | 伤情/治疗/装备/战斗数值与身份（#1118/#1114）未批准；H3/H4/H6 涉控制器重构区 | 产品批准 + Codex 范围/窗口 |
| E1–E6（#1148） | E1 待清草稿；E2–E5 产品数值/前哨定义；E6 依赖事件规格 | E1 认领窗口 + 产品清单 |
| V1–V7（#1150） | 首批事件内容/效果未定、`WorldInformation` 依赖存档根版本窗口、V5 依赖 #1118/#1124/#1125 | 产品首批事件清单 + 所有者先提供唯一 ID |
| K1–K7（#1151） | 知识清单/载体物品未批准；K2 `colony_state.gd` 窗口；K3 控制器研究分支 | K1 产品清单 + S1/D2 窗口 |
| R1/R2/R3/R5（#1142） | S1/控制器窗口 + 产品屋顶/支撑/透明屋顶数值 | 见原规格状态列 |

## 8. 长期治理审查（重复实现、职责、抽象、性能隐患）

| 发现 | 证据（源码/流程级） | 处置建议（不重复实施） |
|---|---|---|
| 科技定义双份 | `research_tree.gd::_NODES`（3 节点）与 `builtin_techs.json`（T1 新增）在 T1 后并存，只靠单测奇偶校验 | T2 单源化；T1 合入后不得再往 `_NODES` 加字段 |
| 建筑解锁声明分散 | `BuildingTypes` 内 `unlock` 与 `TechCatalog` 解锁注册表并存（6 项映射） | T3 收口为运行时门，需新接线规格与窗口；不要在 T1/T2 顺手改 `building_types.gd` |
| `NeedsSystem`/`NeedConfig` 目前是占位/空文件 | `godot/systems/survival/needs_system.gd` 仅 9 行、`need_config.gd` 0 行 | 属“尚未兑现的抽象”，S1 前不得被新切片依赖或增加度假接口；S1 按其规格一次做真实实现 |
| 生产/预留/派工逻辑分散且历史实现竞争 | `production_input.gd`/`material_demand.gd`/`work_execution.gd` 与控制器内派发/预留交织；旧成组 PR #878/#880/#881/#889/#890/#893/#913 等长期草稿 | 属 Codex 重构/旧 PR 消化范围；新切片只调用 §4.3 稳定纯函数，不得另建“统一派工/预留/路线”模块 |
| 存档版本常量多且分散 | `ColonyState` 10 个版本常量（SCHEMA 10 + 子版本 1–10）+ `WorkSettings` 5 + `ExplorationState` 5 + `WorldSave` 4 + 历史事件 1–5 | 不另起 schema 重写；坚持“先到先占 + 单写者 + 每次变更带旧档/坏档测试”；版本号冲突在 Issue 认领时显式记录 |
| 测试入口与源码路径耦合缺自动门禁 | 18 个 path-triggered workflow 无 Core/烹饪/A0 入口；`day-physiology` paths 漏配方数据（#1160）；#1144 测试在 `scripts/dev/` 无法被 runner 发现 | AUTO-1/AUTO-2 + #1155/#1144 持久化 workflow 要求；新测试必须“注册进 runner 或专属 workflow 并在公共 CI 有落点” |
| 性能/长档回归靠零散 PR | 已知未闭环：#1005（1,024 格预算未覆盖动物叠层）、#961（换槽批量同步生成活动区块）、#958（跨区动物争用）、#841（植物历史投影提前升格）、#175（可重复基准）；旧 perf 草稿多已冻结 | 性能治理按 §5 硬不变量接入既有夹具；不重复提交旧 perf 草稿，不在本轮新写性能框架；控制器大文件性能重构归 Codex |
| 数据驱动/MOD 接入面 | `ActiveContent` 已被 `RecipeTypes`/`ItemTypes`/`FoodConfig` 使用；新目录若直接 `FileAccess` 读 JSON 会绕过 MOD 门面 | 新内容目录一律沿用 `ActiveContent`/`Builtin` 门面与严格校验；MOD 扩展（T4/V7/K7）先单审协议再实现，旧档移除策略后置 |

## 9. 后续产品裁决：只索引，不重复提出
已归档、等待产品负责人的事项以原文为准，本轮不新增重复问题：
- 数值/世界默认与范围：[#1110](https://github.com/Love-DC/Unbroken-Frontier/issues/1110) 及其归档评论。
- 官方基础内容清单与物品/建筑数值：[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)。
- 各系统待裁决项分别见：农业 A1–A5（#1146 规格 §待裁决）、健康/战斗 H1/H3–H6（#1147）、腐化/前哨 E2–E5（#1148）、首批事件 V1/V6（#1150）、知识清单/载体 K1/K2/K6（#1151）、屋顶 R2/R3/R5（#1142）。
- 开放 PR 冻结/关闭审阅由 [#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143) 与 #103 逐批记录。

## 10. 修订记录
- **v0.1（2026-12-26T19:00Z）**：首版。基线 `d98b02ce`；汇总十份已归档规格的运行时接入契约、所有权矩阵、存档/性能/验收门槛、G1–G5 缺口与 AUTO-1/AUTO-2 任务、Wave 0–3 状态；记录 #1154 终审（`ba11e97c`）、#1161 根因（#1120 漏改夹具）、#1155 持久化入口要求、#1144 整改清单（评论链接见 §7）；声明控制器重构与核心架构由 Codex 负责，本规格不制定冲突路线。
