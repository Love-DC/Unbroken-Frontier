# 居民健康、医疗与战斗防御实施规格

**版本**：v1.0（技术规格）
**基线**：`main` `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26）
**状态**：技术规格草稿，待独立审查与合入；不表示已实现。
**上游已批准设计**：[战斗、防御与居民健康 v0.1](../../game-design/combat-defense-and-health.md)、[殖民者完整系统 v0.3（身体/伤病/心理）](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)、[世界环境、腐化与前沿经营 v0.1](../../game-design/world-environment-corruption-and-frontier.md)、[自然资源生态循环 v1.0](../../game-design/natural-resource-ecology-v1.md)。
**依赖/关联**：[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)、[#1144](https://github.com/Love-DC/Unbroken-Frontier/pull/1144)（P0-S1 账本迁移，审查中）、[#1137](https://github.com/Love-DC/Unbroken-Frontier/pull/1137)（进度/时长契约）、[#1118](https://github.com/Love-DC/Unbroken-Frontier/issues/1118)（装备实例）、[#1116](https://github.com/Love-DC/Unbroken-Frontier/issues/1116)（唯一对象）、[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)（物品内容）、[#1110](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)（数值）、[#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)（控制器收敛）。

**未冻结的数值、伤情定义、武器/药品内容只列为待裁决，不写入实现，不作为 Ready 依据。** 尤其不要把现有原型常量（`FrontierThreats`/`HealthConfig`）当作批准数值。

## 1. 现状事实（main `3377de5d`）

### 1.1 健康账本

| 项目 | 现状 |
|---|---|
| 账本与所有权 | `godot/scripts/world/colony_state.gd` 私有 `_health: Dictionary`（稳定居民 ID → `0..100`），存档 schema **8**（`HEALTH_SCHEMA_VERSION=8`），`ColonyState.serialize/decode` 严格校验：重复 ID/未知 ID/非法数/超上限拒绝；当前 schema 要求名册每个居民都有显式行（`_health_requires_complete_roster` 防漏存复活）。健康 `0` 即死亡。 |
| 公共 API | `health_value`、`ensure_health_values`、`apply_damage`、`recover_health`、`advance_survival_health`、`health_holder_ids/report/health_report_as_array/validate_health_holders`、`is_alive`。死亡不能靠 `recover_health` 复活。 |
| 常量 | `HealthConfig`：`INITIAL_HEALTH=100`、饥饿伤害 25/殖民地日、休息恢复 12/殖民地日（仅当饱食 > 50）；`FoodConfig`：80 饱食/殖民地日；`RestConfig`：休息阈值 25/85、床/遮蔽/地板恢复倍率、`SimulationClock` 1200 模拟秒/日（20 分钟）。 |
| 已接入伤害源 | ① 饥饿：`advance_survival_health` 按步内饥饿时长扣真实伤害，休息且有食物时恢复；② 威胁怪物：`FrontierThreatRuntime.tick`（1 秒节拍）相邻攻击调用控制器 `apply_colonist_damage` → `ColonyState.apply_damage`，0 血后控制器 `_set_colonist_dead` 停休息、释放自动/手动工作与战斗命令并标 `incapacitated`；③ 没有其他伤害/治疗物品调用。 |
| 已知边界/修复在途 | `advance_survival_health` 一个长步内若既有可恢复休息段又有饥饿段，现实现先处理饥饿并提前返回（#166 讨论；影响被 `--uf-sim-scale` 调试长步放大，正常 1/2/3× 前台未证）；**#1144（P0-S1，草案/审查中）**将 food/energy/health 三个账本实现移入 `godot/systems/survival/needs_system.gd`（`NeedConfig` 定义通道），`ColonyState` 公共 API 与 schema 10 线格式保持不变。本规格之后的健康扩展必须等 #1144 合入后基于新所有权实施，不得同时改旧内联实现。 |

### 1.2 战斗、征召与怪物

| 项目 | 现状 |
|---|---|
| 怪物 | `godot/scripts/world/frontier_threats.gd`：`REGION_SIZE=32`、`SHELTER_RADIUS=120`、`SENSE_RADIUS=14`、`MONSTER_HP=48`、`MONSTER_DAMAGE=8`、`COLONIST_DAMAGE=12`、`DEATH_RADIUS=2`、`TICK_SECONDS=1.0`。每 32×32 区域至多一个候选（确定性哈希），位于距原点 >120 且腐化/非海格；发现只由居民/资产锚点触发（有界区域查询，不读相机）；不按时间重生。死亡时经 `ColonyState.damage_monster(id, amount, _corrupt_monster_death)` 在**局部腐化提交成功后才提交死亡**（`FrontierThreats.hit`）。 |
| 怪物 AI | `godot/scripts/world/frontier_threat_runtime.gd`：`tick(controller, delta)` 1 秒节拍；按优先级（建筑、攻击者/邻近、普通居民）选择有界目标；相邻攻击建筑/居民；门作为障碍在相邻格受击；目标消失回家；居民邻近触发 `try_civilian_evade`；视野内首次发现发一次性提示。目标排序稳定（priority/distance/id/坐标）。**依赖控制器回调**（`is_tile_walkable`、`find_path`、`apply_*_damage`、`strike_monster` 等）。 |
| 建筑耐久 | `FrontierThreats` 存受损建筑 `damage`；`ColonyState.building_health`、`damage_building`、`repair_wall_from_cargo`、`remove_building(id, destroyed)`；`BuildingTypes` 的 `structure_hp`/`repair`（木墙维修 1 原木/2 秒/60 HP）；摧毁时 `remove_building(destroyed=true)` 清占用/库存/生产并保留历史。控制器 `_wall_repair_*` 负责维修命令/累计秒编排。 |
| 征召/指令 | 控制器会话级 `_combat_orders`（不入档）：`draft`（临时姿态）、`attack`（`command_selected_attack` 对可见怪物下达追击，`_apply_attack_cycle` 每工作周期造成固定 12 伤害）、位置指令 `rally`/`hold`/`retreat`（`issue_combat_position` 经右键待定模式）、`release_combat_orders`；居民相邻自动自卫（`strike_monster`）；`incapacitated` 居民不接工作。无编队、无遇敌策略配置、无武器/护甲/弹药、无远程攻击。 |
| 缺失 | 无伤情/流血/感染/重伤/失能（除死亡）、无药品/治疗/手术/救援搬运、无医疗优先级/床位/药品权限、无装备物品及实例身份/耐久、无战斗身份配置（遇敌策略/职责/允许装备/活动范围）、无防御建筑（陷阱/掩体/炮塔/掩体）、无“以护甲/伤害类型结算”的规则源。`builtin_items.json` 仅 10 项，无武器/弹药/药品/护甲。 |

## 2. 唯一权威与状态所有权

| 状态 | 唯一所有者 | 写入方式 | 禁止 |
|---|---|---|---|
| 生命值（标量 0–100，死亡判定） | 当前 `ColonyState._health`（schema 8）；**#1144 合入后**为 `NeedsSystem` 的 `health` 通道，`ColonyState` facade 保留既有公开方法 | 仅 `apply_damage`/`recover_health`/`advance_survival_health`（及后续同账本事务方法）修改；伤害/恢复/死亡返回实际变动 | 不得另建 HP/伤势数值副本；不得由 HUD、视图、伤害表现或怪物模块直接写字典；不得用布尔 `incapacitated` 反推生命值 |
| 伤情/病症条件（未来 `InjuryLedger`，若产品批准） | 新独立通道，建议随 `ColonyState`/`NeedsSystem` 账本嵌入同一存档，**不另建第二套生命值** | 伤情只声明原因/严重度/流血/处理状态；所有数值影响必须通过 `apply_damage`/`recover_health` 提交；初始伤害与伤情记录必须同一事务；死亡时清除该居民伤情或由唯一死亡路径统一清理 | 不得让伤情单独保存血量副本；不得由 UI 直接添加/移除伤情；不得把 `incapacitated` 另存为持久第二状态（运行期投影可由死亡/伤情/健康派生并在读档时重算） |
| 治疗/药品/床位/优先级 | 药品为真实物品（库存/携带/地面堆）；医疗工作意图与优先级归 `WorkSettings` 或未来医疗配置（需产品/架构冻结）；床位复用现有建筑 | 药品只经现有物品转移扣除；实际恢复只调用 `recover_health`；医疗工作复用既有工作调度 | 不新增药品账本、医疗调度器、第二床位/房间模型 |
| 战斗命令/目标 | 会话态 `_combat_orders`（不入档，读档后清空）；未来战斗身份（遇敌策略/职责/装备许可/活动范围）是持久玩家配置，应扩展既有共享身份/工作档案（`WorkSettings` 已有 `create/rename/duplicate_work_profile`），不新建职业系统 | 控制器只做输入→命令意图、时间驱动与通知；合法性判定/目标选择规则移入领域模块（见 §3 H4） | 不得把身份写成职业锁定/第二套工作优先级；不得在控制器顶层新增远程/护甲分支 |
| 建筑结构耐久与损坏 | `ColonyState` + `FrontierThreats`（已有），摧毁经 `remove_building` | 伤害/维修只走现有账本方法 | 防御建筑不得另造耐久账本或独立摧毁路径 |
| 装备/武器/护甲/弹药耐久（未来） | **依赖物品实例/唯一身份**：真实物品仍是唯一数量账本；实例记录绑定唯一持有者（地面堆/库存/随身/装备槽），不得与堆叠数量重复计数 | 使用/射击/受击时在已提交动作中扣耐久/弹药并绑定真实物品转移；维修消耗真实材料 | 不得在装备为堆叠加“隐形耐久”；不得为武器/弹药另建库存或自动补弹；不得按真实帧或闲置时间普遍磨损 |

所有金额/耗时/间隔使用模拟秒（`SimulationClock` 持有世界时间；1200 模拟秒/日），暂停时不推进，没有离线模拟。战斗/怪物 AI 以 1 秒节拍和每工作周期结算，禁止逐帧全图扫描或每只怪物独立持久 Node。

## 3. 运行时接入路径与切片

| 切片 | 玩家可见结果 / 目的 | 范围与接口 | 状态 / 依赖 |
|---|---|---|---|
| **H0 基线冻结与 S1 对接** | 保持现有生命值/饥饿/休息/怪物/修墙行为不回归 | 等待 #1144 合入；本规格所有健康扩展以 `ColonyState` 现存 facade 为准，若实现落到 `NeedsSystem` 也保留 facade | **进行中（#1144 审查）**；不合入前不新增 `colony_state.gd` 认领 |
| **H1 伤情规则纯模块（建议 `godot/systems/health/injury_rules.gd`）** | 定义/校验伤情种类（如轻伤/重伤/流血/失能，名称/阈值待产品）到“能行动否/如何随时间变化/治疗需什么/优先级”的纯决策 | 无状态静态函数 + 数据定义；不读写账本、不导入控制器/UI/存档；输出计划给运行时执行；单测覆盖边界/确定性/上限 | **Blocked（产品 P2）**：伤情清单、阈值、流血/恢复速率、药品消耗、优先级枚举未批准；没有批准清单前不得写死 `collapsed_hp<=20` 等原型常量 |
| **H2 伤情账本 + 储存/校验（`ColonyState` 既有序列化）** | 伤情跨读档/区块/跨进程保持；死亡、伤情、生命值在保存解码中一致；不复活、不产生第二生命值 | 在 #1144 之后新增通道与迁移（新 schema 号先到先占；必须排在 #1137 D2/相关 schema 变更之后或按当时 main 协调，不预设编号）；旧档缺省为无伤情；严格解码引用名册/上限/跨字段不变量；与动作事务共同提交 | **Blocked**：依赖 H1 数据与 #1144 合入；触及 `colony_state.gd` → 等 S1 释放并服从 #1137/#1134 顺序门；控制器不改 |
| **H3 治疗/救援工作与医疗运行** | 玩家/自动可把伤者送治、用药、休息恢复；可行动者自行前往；倒地者由居民搬运/前往救援（沿用既有移动、工作、库存）；药品真实消耗；无药有有限基础救治 | 新增医疗工作规则/候选（可挂现有工作项 `WorkSettings`/`WorkDispatch`/`WorkExecution`，控制器只编排）；使用现有建筑/床位/仓库/地面物品；伤情与治疗提交走 H2 事务；`incapacitated` 只作为运行投影 | **Blocked**：H2 + 医疗产品数值 + 控制器收敛窗口；禁止新调度器；当前 #698/#810/#852/#884 倒地/喂食链应先收敛（见 #1143 批次核对） |
| **H4 战斗身份与命令规则抽离** | 玩家配置遇敌策略/职责/装备许可/活动范围；征召/攻击/驻守/撤退/阵型读取同一规则；普通居民默认避险；恢复原工作 | 将 `combat_mode`/`_attack_route`/`_apply_attack_cycle`/`try_civilian_evade`/`issue_combat_position`/`release_combat_orders` 中规则判定迁入领域模块（如 `combat_orders_rules.gd`/`combat_rules.gd`），控制器保留输入、命令提交与展示；身份扩展复用共享工作档案，持久化归 `WorkSettings`（schema 迁移） | **Blocked**：产品身份预设/策略枚举（#1122 P1、战斗设计）、控制器收敛波次；不与 S1 冲突但 `colony_exploration.gd` 需窗口 |
| **H5 装备/武器/弹药/耐久与伤害结算** | 可制作/拾取/穿戴/卸下真实武器防具弹药；攻击按武器属性/间隔/命中/伤害类型与护甲结算；弹药真实消耗；损耗/维修/报废；低级武器可维修且成本低 | 物品 JSON 扩展与实例/唯一身份（#1116 D、#1118）；攻击伤害统一走 `combat_rules.gd`（纯函数，输入武器/护甲/距离/状态）；弹药在攻击事务中从真实库存/随身扣；耐久只在驱动使用后扣 | **Blocked**：依赖 #1116 D 唯一身份事务、#1118 装备实例与物品数据、#1114 物品 ID/数值；不得先做无身份耐久或第二弹药账本 |
| **H6 防御建筑/设施** | 掩体/路障/陷阱/自动设施复用建筑与耐久规则；怪物/敌对目标统一受击；维修/拆除保留现有契约 | 建筑类型/材料/耐久/产出进 `BuildingTypes` 与建筑数据规格（#1139/#1142）；自动攻击用独立领域规则读建筑状态、经统一伤害 API 提交；不新增塔防框架 | **Blocked**：产品数值、装备/伤害规则（H5）、建筑空间/数据化窗口；不得新建建筑耐久系统 |

### 3.1 接口要点（供后续实施单冻结）

- **伤害/死亡**：`apply_damage` 仍是唯一扣血入口；任何模块不得直接操作生命值。伤情模块仅通过纯规则提供 `{damage, condition_changes}` 计划，由账本事务一次提交（先校验 alive/预算/上限，再改生命值/伤情，失败无变更）。
- **身份**：不变量 `health_value == 0 ⇔ dead`（沿用现有 `is_alive`）；`incapacitated` 为运行派生（死亡/伤情/工作状态），不写入存档作为第二事实；读档/新角色生成从唯一账本重建。
- **状态机**（若采用伤情，仅为草案、需产品确认）：`健康 → 轻伤/流血 → 重伤/倒地 → 治疗中/恢复 → 死亡`；阶段变化全由 `InjuryRules` 的纯函数依据健康值与条件记录计算，不新增挂起计时器；时间推进使用模拟秒。
- **战斗规则**：目标合法性（可见、合法任务、稳定 ID）、攻击准备/间隔/射程/伤害/护甲减免、弹药与耐久扣减都在纯规则函数里；控制器只调用并广播结果（复用既有 `show_toast`/视图投影）。迷雾约束：只允许合法可见目标被指定；攻击移动不得读取未探索敌人位置（沿用 `tile_state==VISIBLE` 与路径预算）。
- **防御建筑**：结构 HP 上限、伤害类型修正、修复材料/秒数均为 `BuildingTypes` 数据字段；当前 `repair_wall_from_cargo` 的携带扣件/原子性保持不变。

## 4. 存档、时钟、取消与回退

- 存档：现有 `health` 通道 schema 8 保持；#1144 后线格式/schema 10 不变；新增伤情/身份字段各自做版本门，缺失时默认“无伤情/旧身份行为”，非法/未知类型拒绝而不是重置。读档不回写槽位；失败解码不改变当前运行状态。
- 死亡是单向状态：已死亡居民不能通过读档、治疗、伤情清理或编辑而复活；死亡者名册/健康记录必须完整保存（沿用 #1144 的完整名册校验）。
- 取消/中断：治疗/搬运/攻击被暂停、解除征召、目标死亡或消失、路径拒绝时，按既有工作契约释放认领、保留真实携带物、不重复扣药/弹药；过期菜单/回调不得作用于新目标（沿用现有 `offer` 快照复核模式）。
- 性能：怪物目标/路径查询已有界（每 tick 有目标数上限、区域缓存、`find_path` 预算）；新伤情/医疗/战斗不得引入逐帧全图扫描、每居民每帧空间查询或开放世界无界遍历；AI 以 1 秒/工作周期/切片节拍推进；离屏/未加载区块不跑完整 AI。
- 回退：H1/H4 纯规则与测试可仅撤该提交；H2 伤情通道若已写入新存档需保留旧档兼容策略（旧构建读到未知 schema 按既有约定拒绝而非误读）；装备/身份数据变更按独立切片回退，不回写玩家旧槽。

## 5. 验收路径（按切片，最终指向完整玩家体验）

1. **H0 回归**：既有 health 33/33、survival/physiology、threats、power、恢复睡眠等测试通过；`ColonyState` API 与存档字节不变。
2. **H1**：纯规则单测：健康→伤情→治疗→恢复/死亡全边界、乱序/负值/未知定义拒绝、确定性、通用性（居民/动物共用基础规则）。
3. **H2/H3 全链路（新档真实操作）**：受伤（怪物/饥饿/真实危害）→伤情可见→居民救援/治疗（药品真实消耗、无药有限救治）→恢复/失能→重新工作；保存退出再进恢复同一伤情/生命值；死亡不复活；取消/中断不复制药品、不丢携带物。
4. **H4/H5/H6**：正常新档取得真实武器/弹药/防具→配置战斗身份→征召/驻守/攻击移动→按规则命中/消耗/伤害/护甲→损耗维修或报废→死亡掉落真实物品；关闭腐化模块仍可普通战斗；真实存档往返；既有居民工作/需求回归不退化。
5. **性能/迷雾**：无未探索目标泄露；有界查询/路径预算；固定节拍/倍速不改变规则结果（同一模拟时长不同倍速/FPS 等价）。

## 6. 产品待裁决（归档，不阻塞其他领域）

1. **伤情/医疗规则与数值**：伤情种类/阈值（如 collapse 阈值、流血速率）、治疗/手术/用药效果与耗时、无药基础救治范围、医疗优先级/药品权限默认、死亡判定（当前 0 HP 唯一，是否有其他不可逆条件）。
2. **战斗规则与数值**：武器/护甲/弹药分类与物品 ID、伤害类型/护甲公式、射程/间隔/命中/装填时间、耐久/维修成本/报废、身份预设与默认遇敌策略、征召/阵型/驻守规则、自动防御设施数值。（#1118/#1114/#1110）
3. **身体属性与技能/心理**：#1122 的六项素质、伤病对应功能、技能成长/学习效率、心理压力等阈值与公式；不得在本规格擅自固定。
4. **与知识/装备/腐化的关系**：战斗技能如何影响命中/伤害（纯规则输入项需产品确认）；装备实例唯一身份（#1116 D）与掉落/死亡转移；腐化对健康/怪物难度的影响倍率（#1110）。

## 7. 明确不包含

- 不建立第二套生命/伤害/战斗/医疗账本或医疗调度器；不重写 `NeedsSystem`/`WorkDispatch`/`ColonyState` 核心；不在本规格固定任何未批准数值或新增内容 ID。
- 不做精细器官/骨骼/神经模拟、弹道物理、复杂武器配件、完整塔防/大规模战争模拟、离线敌人模拟或每帧全图 AI。
- 不把旧草稿 #698/#810/#852/#884 的倒地区间原型（`0<HP<=20` 等）当批准规则；在 H1/H2 产品与账本确定前不基于旧基线合并。
