# 知识、研究获取与传承实施规格（#1122 P3 技术切片）

**版本**：v1.0（技术规格草稿）
**基线**：`main` `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26）
**状态**：技术规格，待独立审查与合入；不代表已实现。知识清单/领域门槛、学习与教学时长、效果阈值、载体物品与初始掌握等未批准内容只列入待裁决，不进入实现。
**上游已批准依据**：[殖民者完整系统 v0.3 与知识传承（#1122，2026-12-26 批准）](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)（知识段：公共已知/个人领域知识/资料载体/特殊掌握分离；知识决定理解，技能决定执行；不逐科技保存个人进度；阅读、教学、实践、研究、实物、传承共用规则；唯一掌握者离开且无资料可能失去实施能力，历史发现保留；研究进度归具体知识；技术可通过资料/贸易/研究获得；实际生产仍需技能设备材料环境）；[人口、社会与殖民地发展 v0.3](../../game-design/population-society-and-development.md)（技能是能力、身份是玩家配置、任务为当前行为；稀有能力成长）。
**关联**：[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)、[#1122](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)、[#1134](https://github.com/Love-DC/Unbroken-Frontier/pull/1134)（P0 需求与生活循环）、[#1140](https://github.com/Love-DC/Unbroken-Frontier/pull/1140)（科技数据化与解锁注册表，T1=#1141）、[#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)（控制器收敛）、[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)、[#1118](https://github.com/Love-DC/Unbroken-Frontier/issues/1118)（装备实例）、[#1124](https://github.com/Love-DC/Unbroken-Frontier/issues/1124)（多据点/外部势力）。

## 1. 现状事实（main `3377de5d`）

| 项 | 现状 | 位置 |
|---|---|---|
| 科技/知识定义 | 仅 `ResearchTree._NODES` 3 个硬编码科技节点（`deep_drilling` 100s、`stock_planning` 50s `manual_only`、`ground_penetrating_scanner` 150s 前置 `deep_drilling`）；无领域、无知识 ID、无资料载体的概念；`godot/data/tech/` 为空，无知识 JSON | `research_tree.gd`、`godot/data/tech/` |
| 已解锁/研究进度 | `ColonyState` 的 `research { unlocked: [tech_id...], progress: {tech_id: seconds} }` 随殖民地 payload 持久化；严格校验未知 tech、重复、越界、缺前置、缺进度、非前置有进度；`add_research_seconds` 完成后 `_unlocked[id]=true`；`available_research`/`can_research`/`research_fraction` 只读 | `colony_state.gd:1260–1310, 2559, 2868–2930` |
| 研究执行 | 控制器 `_apply_research_cycle`：科研台已完工、居民位于交互格、工作周期 × `research_bench_is_sheltered ? 1.25 : 1.0` 后调 `add_research_seconds`；完成后清自动焦点、取消工作并释放自动认领；`research_bench` 建筑与遮蔽系数已实现（数字归 #1110/#1137） | `colony_exploration.gd:12420–12490`、`building_types.gd`、`colony_state.gd:611` |
| 科技数据化 | #1140 规格：T1（Json `builtin_techs.json`+纯静态 `TechCatalog`，任务 #1141）→ T2（`ResearchTree` 门面切换）→ T3（运行时解锁门）→ T4（MOD 科技扩展）均未合入；**解锁关系仍唯一归科技侧** | `research-tech-data-and-unlock-registry.md` |
| 居民/个人属性 | `PopulationRoster` 每人仅 `id/name/origin/joined_at`，随 colony payload `population` 持久化，创始人按场景稳定 ID 迁移；无技能、无知识、无属性、无教学；`colonist.gd` 无 skill/knowledge 字段 | `population_roster.gd`、`colony_state.gd:2476–2489, 3308–3310` |
| 资料/实物载体 | 物品只有类型+数量堆（地面/携带/库存），无实例 ID、无“文档/蓝图”物品；`builtin_items.json` 10 个基础物品；装备实例与词条属 #1118 未实现 | `item_types.gd`、`godot/data/builtin_items.json` |
| 外部获取/贸易 | 无交易、无外部势力、无派遣/招募；#1124/#1125 未实现 | — |
| 技能与练习 | 无技能数值；P1（身体属性/技能/特质 UI）与 P4（心理/社会）均未实现；工作身份是 `WorkSettings` 的玩家可配置工作优先级，不是能力 | `work_settings.gd`、#1122 |
| 存档门 | `ColonyState.SCHEMA_VERSION=10`（子协议严格）；`WorldSave` 根版本 4/5/6；任何新增字段需提升子 schema 并保持旧档迁移（旧档不得携带新字段） | `colony_state.gd`、`world_save.gd` |

**结论**：主线只有“殖民地级、按科技 ID 的已解锁集合 + 研究秒数”，既不是个人知识，也不是领域知识或资料载体；`research.unlocked` 已自然承担“历史发现保留”的角色。本规格不复制这份状态，而是补上“谁知道/什么载体知道/谁能实施”的独立事实层。

## 2. 所有权与唯一权威

| 内容 | 唯一所有者 | 写入入口 | 禁止 |
|---|---|---|---|
| 知识定义（ID、名称、领域：生存/农业/动物学/材料/建筑/机械/电气/医学/战术/特殊、前置知识、关联科技 ID[可选]、载体物品 ID[可选]、来源标签） | 静态数据 `godot/data/knowledge/builtin_knowledge.json` + 纯静态 `KnowledgeCatalog`（只解析/校验/查询） | 数据发布；运行时只读 | 不把解锁关系写进知识目录（解锁仍唯一归 `TechCatalog`/`BuildingTypes`/`ColonyState`）；不在控制器/UI 硬编码知识表；不设第二套解锁注册表 |
| 历史发现/研究进度/已解锁科技 | **`ColonyState` 研究账本不变**（`unlocked`、`progress`、`ResearchTree`/T2 门面） | 既有 `add_research_seconds`（研究台循环） | 不另存“已发现知识历史”；`unlocked` 永久保留即“历史发现保留”；知识可失传≠技术发现被抹除 |
| 个人知识掌握（谁知道哪些知识；不含逐科技学习进度） | 既有居民持久记录 `PopulationRoster` 成员的 `knowledge` 集合（随 colony payload `population`）；由领域规则模块提交 | 学习/教学/研究/实物等真实活动完成后经规则校验写入；居民移除/死亡即不再提供掌握者 | 不建第二份居民名册；不保存每居民每科技的数值进度（设计明确“不逐科技保存个人进度”）；不把知识存进 HUD/控制器字段；技能数值不在此（属 #1122 P1/P4） |
| 资料载体（文档/蓝图/实物记录的公共知识） | 既有真实物品堆：`ItemTypes` 物品定义声明 `carrier_knowledge_id`（或知识目录的 `carriers` 清单，取一处为权威并校验一致）；载体存在于既有库存/地面/携带堆 | 既有 `add_storage/remove_storage/add_cargo/capture_ground_items_at/...` 事务，不建第二库存 | 不为知识另建账本/虚拟库存；不凭空生成载体；载体物品未定义前不实现阅读 |
| 特殊掌握（遗物/人皇幡类独特实物的专属效果） | 载体所属的所有者：装备实例（#1118/#1117）与真实物品；知识层只声明“需要该实例 ID 存在并处于可用位置” | 待 #1118 实例身份与 #1117 设计 | 不在知识层复制实例状态；不在实例未实现前伪造人皇幡知识效果 |
| 实施能力（谁能执行某知识） | **纯投影** `KnowledgeRules`：任一在场且存活居民掌握该知识，或任一可访问载体存在，或该知识已属公共已知（按产品规则）；不存档、不缓存为第二事实 | 只读查询；生产/建造/研究的门控调用它 | 不把“能力”存成独立状态；不因唯一掌握者离开而删除历史发现（`unlocked`） |
| 获取活动（阅读、教学、实践、研究、实物） | 复用既有活动/工作循环与预留：阅读=在载体处的工作周期；教学=在场双方 + 时间；实践=实际工作（需 P1/P4 技能）；研究=既有科研台循环；实物=交互/装备。规则只决定“完成后授予什么” | 既有 `WorkScheduler`/`WorkExecution`/工作周期；新增的只是规则函数 | 不新建第二调度器/任务系统；不绕过真实物品/时间消耗；不改既有研究进度/解锁语义 |
| 技能（执行效率/资格） | #1122 P1/P4（尚未实施）；本规格只通过知识 ID→所需技能 ID 做只读前置声明 | — | 不在本规格定义技能数值、经验公式、等级或上限 |

依赖方向：`KnowledgeCatalog`（静态）← `KnowledgeRules`（纯函数）← 居民/物品/科研/工作等既有模块提供事实与活动入口；UI 只读投影。`KnowledgeRules` 不得 preload 控制器/UI/WorldSave。

## 3. 运行时接入切片（从数据到玩家体验）

| 切片 | 内容 | 文件/入口 | 准入 |
|---|---|---|---|
| **K0 基线契约** | 本规格：事实、所有权、切片、验收、待裁决 | 仅本文档 | 当前 |
| **K1 知识与载体目录** | `builtin_knowledge.json`（schema 1）+ 纯静态 `knowledge_catalog.gd` + 单测：字段严格、重复 ID/未知前置/未知领域/未知科技/未知载体/循环前置拒绝；与 `TechCatalog` 的单向引用校验（知识可选 `tech_id`，不反向复制 unlocks）；返回只读副本 | 新文件；测试登记 runner（同 #1141 先例） | **Blocked 产品**：知识清单、领域归属、与 3 个现有科技节点的关联、载体物品定义未批准；schema/校验器可按 #1140 T1 先例实现，但不得编造知识条目充数 |
| **K2 个人掌握持久化** | `PopulationRoster` 成员增加严格校验的 `knowledge` 集合（string 数组，去重、必须是已知知识 ID、容量上限）；旧档缺省为空集合迁移；`ColonyState` 子 schema 提升与旧档防走私（旧 schema 不得携带该字段）；规则模块 `knowledge_rules.gd` 提供授予/移除/查询纯函数（不改既有 `research`、`_unlocked`） | `population_roster.gd`、`colony_state.gd`（研究账本与人口 payload 同文件；与 #1144/#1007 后窗口及 #1134 S4 schema 协调）、新 `knowledge_rules.gd` | **Blocked**：K1 + 单一写入者窗口（`colony_state.gd` 正被 #1144/#1007 占用；schema 10→11 先到先占）；需产品确认初始创始人是否默认掌握任何知识（默认没有，不臆造） |
| **K3 获取活动：研究/阅读/教学** | 研究：在既有 `_apply_research_cycle` 完成分支（`add_research_seconds` 首次解锁某科技）后，按知识目录 `tech_id` 映射把关联知识授予研究员（只授一次、可重复研究不重复）；**不改研究秒数/进度/解锁校验**。阅读：在有真实载体的建筑/地面旁新增工作周期（复用 `command_work_path`/工作循环/预留），完成后授予阅读者该知识；不消耗载体（是否可复制/消耗待产品）。教学：施教者与学习者同在且施教者掌握，经过产品规定时长后授予；复用在场/工作周期，不建新调度器 | 研究完成分支所在控制器（#1143 单窗）；新增阅读/教学工作 kind 需纳入 `colonist.gd` 允许 kind 列表与工作周期分发——均为控制器/角色热文件，先拆规则与测试，再按窗口接入 | **Blocked**：K2 + 技能/身份（施教资格若需要）+ 工作窗口；阅读/教学时长与条件待产品；不得向控制器新增纯规则分支，规则入 `knowledge_rules.gd`，控制器只做输入/调用/展示 |
| **K4 实施能力与失传** | `KnowledgeRules.can_implement(knowledge_id, holder_ids, carrier_present, public_known)`：唯一掌握者死亡/离开且无载体→能力失效，但 `ColonyState.unlocked` 历史发现仍在；重新获得载体或教学后恢复；门控点（具体哪些配方/建筑/生产/研究需要知识）待产品；提供实际门控前不改变现有玩法 | `knowledge_rules.gd` 纯函数；运行时门控接 `ColonyState`/生产/建造时另立实施单并走架构准入 | **Blocked**：K1/K2 + 产品“哪些行为需要何知识、失传后禁止什么、公共已知如何成立”；不改变现有科技解锁门（T3 归 #1140） |
| **K5 居民/知识 UI** | 居民详情显示领域知识/来源/缺失提示（只读投影）；居民名册支持按知识筛选/排序；不显示综合评分或潜力预测（设计禁止）；触屏/PC 入口 | HUD 读模型；`player_hud.gd` 旧草稿多，先只读模型与测试 | **Blocked**：K2/K3 + UI 窗口与设计门槛（颜色为候选：灰白绿蓝紫金，强度与稀有度分离） |
| **K6 资料载体物品与外部获取** | 载体物品定义入 `builtin_items.json`/`ItemTypes`（#1114）；若需“每本载不同知识/耐久/唯一性”则依赖 #1118 实例；贸易/派遣获得知识与载体的来源属 #1124/#1125；特殊掌握/遗物属 #1117 | 依赖方先提供物品/实例/势力模型 | **Blocked**：上述依赖未实现；本规格不预建贸易/实例系统 |
| **K7 MOD 知识扩展** | `OfficialMods` 内容增加 `knowledge`（及载体物品声明）需独立审查；关闭 MOD 不影响基础循环 | 协议变更 | **Blocked**：MOD 协议与版本门 |

## 4. 时钟、性能、存档与回退

- 知识没有独立逐帧 tick：只在真实活动完成（研究完成、阅读/教学工作周期提交、实践结算）时提交一次；不在每帧扫描居民/库存；查询能力为 O(掌握者数+载体数)，由调用方提供集合，不在纯函数里访问场景/磁盘。
- 计时用 `SimulationClock` 模拟秒与既有工作周期；暂停时不推进；同模拟时长不同 FPS/倍速结果一致。
- 个人掌握随 `population` 写入 colony 子 schema；旧档无字段→空集合（不自动赋予创始人知识，不凭空产生掌握者）；未知知识 ID/重复/非字符串/非法名册引用拒绝整份解码；不得把 `knowledge` 走私到旧 schema。`research` 账本格式与校验不变。
- 每个切片独立提交、可单独回退；回退不删除既有 `research.unlocked/progress`；K2 回退后旧构建遇到新字段按既有“未知/未预期字段”严格拒绝或按版本门处理（先到先占版本号，不静默丢字段）。
- 控制器工作 kind/周期接入若需改 `colony_exploration.gd`/`colonist.gd`，按 #1143 单窗认领并保持规则在 `knowledge_rules.gd`；不做大规模重构。

## 5. 验收

1. **K1**：合法目录解析与只读隔离；重复 ID、未知领域、未知前置、循环前置、未知 `tech_id`、未知载体、未知字段全部拒绝并给出明确错误；不修改/不复制 `TechCatalog` 解锁数据（对比 `TechCatalog` 输出不变）。
2. **K2**：添加/移除知识、去重、上限、非法 ID 拒绝；colony 序列化→反序列化集合一致；schema 旧档解码为空集合且旧 schema 携带字段被拒；失败解码保留原状态；居民死亡/移除后 `holder_ids` 不再包含该居民（不保留幽灵掌握）。
3. **K3**：研究完成时关联知识恰授予一次（重复调用 `add_research_seconds`/已完成节点不重复授予、研究秒数与解锁结果不变）；阅读：载体在真实库存/地面时工作周期完成授予，失败/取消/载体消失不授予且不扣物；教学：施教者不掌握或离开/中断则不授予，完成后学习者获得；暂停/读档中不推进。
4. **K4**：唯一掌握者死亡且无载体→`can_implement=false` 而 `unlocked` 仍保留；加入载体或新居民学习→恢复 true；重复教学不重复；所有判定为纯函数、可单测。
5. **K5**（依赖 UI）：居民面板只显示权威知识；触屏/PC 都可打开；不出现综合评分/预测。**K6/K7**：依赖实现后按对应设计验收，关闭 MOD 基础循环正常。
6. 每项需精确头实跑证据；未运行不得标通过。回归：`health_state`/`underground_ledger`/研究相关既有测试与 #1134 S1 账本测试不退化（属于 ColonyState/人口读写路径）。

## 6. 产品待裁决（不自行决定）

1. 知识清单与领域（生存/农业/动物学/材料/建筑/机械/电气/医学/战术/特殊）、中文/英文名称与描述；与现有 3 个科技节点的对应关系；知识前置关系。
2. “公共已知”的定义与范围（开局已知？研究解锁即公共已知？殖民地/世界/势力范围？），以及哪些知识可失传（若视为公共已知则不会失传）。
3. 阅读/教学/实践/研究/实物各自的条件、时长、是否需要技能/设施、是否消耗或复制载体、学习效率与兴趣/指导影响（需 P1/P4 数值）。
4. 哪些配方/建筑/生产/研究需要哪项知识；失传后具体禁止哪些行为；无知识时能否由更高技能/材料替代。
5. 创始人/新居民初始知识（默认空或背景决定）；招募/教学/贸易来源；遗忘规则（本规格默认不遗忘，仅随掌握者离开/死亡失去）。
6. 资料载体物品类别、堆叠/实例需求、物品定义归属（#1114/#1118）与贸易/外部获取（#1124/#1125）。
7. 特殊掌握（如人皇幡/遗物）与知识/技能/装备的边界（#1117/#1118）。
8. 统一数值：#1110 给出技能/学习/研究时长后，本规格只引用不重定义。

## 7. 明确不包含

- 不实现技能系统、属性/特质/心理/人口年龄/义体（#1122 P1/P4/P5/P6 各自切片）；不在本规格定义技能数值/经验公式/职业系统。
- 不迁移科技数据或改解锁门（归 #1140 T1–T4）；不把 `research` 账本迁出 `ColonyState`；不删除或替代 `ResearchTree` 现有接口。
- 不建第二套居民名册/知识进度账本/虚拟库存/调度器；不保存逐科技逐居民数值进度；不复制 `unlocked` 历史。
- 不实现阅读/教学的控制器热路径、UI 或内容条目，不在依赖未成熟时伪造载体/贸易/遗物知识；不改数值/ID/文本。
