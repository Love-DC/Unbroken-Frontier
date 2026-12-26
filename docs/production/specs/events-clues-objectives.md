# 事件、线索与世界目标实施规格

**版本**：v1.0（技术规格草稿）
**基线**：`main` `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26）
**状态**：技术规格，待独立审查与合入；不代表已实现。未批准的事件文本、效果数值、冷却/概率、线索精度规则只列入待裁决，不进入实现。
**上游已批准依据**：[事件、线索、世界目标与唯一对象 v0.1（#1116，2026-12-26 批准）](../../game-design/events-clues-world-targets.md)（由 [#1119](https://github.com/Love-DC/Unbroken-Frontier/pull/1119) 归档）；[世界地理与世界生成 v0.1](../../game-design/world-geography-and-generation.md)；[世界探索与前沿前哨草案](world-exploration-and-frontier-outposts.md) 为旧草案，仅作背景。
**关联**：[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)、[#1110](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)、[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)、[#1116](https://github.com/Love-DC/Unbroken-Frontier/issues/1116)、[#1117](https://github.com/Love-DC/Unbroken-Frontier/issues/1117)（人皇幡）、[#1118](https://github.com/Love-DC/Unbroken-Frontier/issues/1118)（装备实例）、[#1119](https://github.com/Love-DC/Unbroken-Frontier/pull/1119)、[#1122](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)、[#1124](https://github.com/Love-DC/Unbroken-Frontier/issues/1124)、[#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)。

## 1. 现状事实（main `3377de5d`）

| 项 | 现状 | 位置 |
|---|---|---|
| 事件定义/目录 | **不存在**。无事件 JSON、无 `EventCatalog`；`godot/data/` 仅 `builtin_items.json`（10 个物品）与空的 `godot/data/tech/` | `godot/data/` |
| 事件/线索/目标持久状态 | **不存在**。`ColonyState` 根字段为建筑/研究/库存/需求/生产/地下/威胁等；`WorldSave` 根字段为 `format/version/seed/chunk_size/tile_size/camera_chunk/world_time/ecs_snapshot/modified_chunks/exploration/colony_state/work_settings` 及生态/动物/物品/植物历史标记与 mod/finite 通道；`ExplorationState` 只存每格三态与地形/矿/植物/动物记忆 | `world_save.gd`、`colony_state.gd`、`exploration_state.gd` |
| 通知 | 仅单条瞬态 toast：控制器 `show_toast(text, seconds=2.5)` 写入 `_toast_text/_toast_left`，HUD `toast_text()` 读；**不存档、不排队、无历史、无选择** | `colony_exploration.gd:13411`、`player_hud.gd:1664` |
| 首次发现提示 | `FrontierThreatRuntime._announced` 内存字典，首次看见怪物时 toast "Corruption monster spotted"；重载后重新提示，不构成持久记录 | `frontier_threat_runtime.gd:9,70` |
| 可复用的模拟信号 | 模拟时钟（`SimulationClock`，1 日=1200s，1 小时=50s）；建筑完工/蓝图状态（`ColonyState`）；研究完成（`add_research_seconds`）；居民死亡/移除（`_set_colonist_dead`、`PopulationRoster` 仅创始人迁移与显式 `add_member`）；怪物引入（`FrontierThreats.introduce`）；生产/库存/需求阈值；生态植物/动物；`OfficialMods` 内容声明 | 各模块 |
| 可见性权威 | `ExplorationState` 三态 + `bind_visibility_provider` + `fog`；记忆地形/矿/植物/动物只读投影；线索/目标**不得**写入可见性 | `exploration_state.gd`、`colony_exploration.gd` |
| 稳定身份 | 居民：字符串 `stable_id`，`PopulationRoster` 持久化 `id/name/origin/joined_at`；建筑：`building:<int>`；动物：`FaunaEcology.animal_id`（区块生态记录内）；区域：`FrontierThreats.region_id="corrupt:<gx>,<gy>"`（32×32）；静态地点=地块坐标 | `population_roster.gd`、`colony_state.gd`、`fauna_ecology.gd`、`frontier_threats.gd` |
| **缺失的稳定身份** | 物品只有“类型+数量”堆（地面/携带/库存），无实例 ID（#1118 装备实例未实现）；植物无单株身份；势力/外部聚居地无数据模型（#1124/#1125 未实现）；废墟/遗迹无独立生成物与记录；天气/气候无实现 | — |
| 存档版本门 | `WorldSave.VERSION=4`、`MOD_WORLD_VERSION=5`、`FINITE_WORLD_VERSION=6`；根字段按版本严格校验、标记字段防走私；任何新根通道都必须提升根版本并同步 `OfficialModSave` 常量 | `world_save.gd`、`official_mods.gd`/`official_mod_save.gd` |

**结论**：主线没有任何事件/线索/目标实现，也没有可“借用”的存档字段；不能把事件状态塞进 `ColonyState` 研究/库存、`WorkSettings` 或 `ExplorationState` 记忆，否则会形成第二套账本或污染可见性。本规格必须先定义数据所有权与一个新世界级通道，再谈触发器与界面。

## 2. 所有权与唯一权威

| 内容 | 唯一所有者 | 写入入口 | 禁止 |
|---|---|---|---|
| 事件定义（ID、触发、条件、权重、冷却、次数、目标、文本、选择、效果、模块依赖） | 静态数据 `godot/data/events/builtin_events.json`（未来模块经 `OfficialMods` 的 `events` 声明）；纯静态 `EventCatalog` 只解析/校验、不持有运行时状态 | 数据发布；运行时只读 | 不在 `ColonyState`/控制器/UI 硬编码事件表；不把数值写进存档 |
| 事件运行状态（已触发次数、下次可触发的模拟时间、待处理选择、已选结果、发生序号） | 新世界级模块 `WorldInformation`（`godot/scripts/world/world_information.gd`，占位名可按审查调整）中的 `events` 区；由 `WorldSave` 新根通道持久化 | 仅 `WorldInformation` 的显式方法（触发提交、选择提交、过期清理）；世界级非 `ColonyState` 子字段 | 不建第二套任务/事件状态在控制器或 HUD；不以墙钟或帧数做冷却；不把“待处理选择”只存内存 |
| 线索（精度、来源、时间、目标稳定引用、最后已知位置、确认程度、是否过时） | 同一 `WorldInformation` 的 `clues` 区 | 事件效果/发现流程只通过 `WorldInformation` 提交；线索不自动改写可见性 | 不复制 `ExplorationState` 的迷雾/记忆；不把未观察的实时敌人位置写进线索；不因线索加载而生成/揭示区块 |
| 世界目标（玩家标记的地点/物品/生物/势力/区域/临时活动；追踪/隐藏/筛选） | 同一 `WorldInformation` 的 `objectives` 区 | 玩家操作 → `WorldInformation` 方法（不强制接取、不挂钩奖励） | 不建第二套任务/奖励系统；不因目标存在而改变模拟（例如不保证生成目标） |
| 对象身份与事实 | **原所有者**：居民=`PopulationRoster`/稳定 ID；建筑=`ColonyState`；动物=`FaunaEcology`；物品=既有堆提交合同（实例身份待 #1118/#1114）；地形/矿/遗迹=世界生成+区块数据 | 线索/目标只保存“引用（类型+稳定 ID/坐标+命名空间）”，不保存对象副本；对象消失则引用标记失效 | 不建全局“对象注册表”复制对象状态；不因发现事件重复生成同一对象；跨区块/交易/装备/死亡不换身份（D 切片另行验证） |
| 通知与选择界面 | 只读投影：HUD 从 `WorldInformation` 读取待处理选择与记录，并复用既有 `show_toast` 做普通通知 | UI 只发“选择提交”命令；重要选择暂停由 UI 调既有 `SimulationClock.set_paused` | 不在 HUD 建第二份事件状态；普通通知不打断；关闭通知≠关闭模拟（设计原文）；暂停策略未批准前不默认暂停 |
| 效果执行 | 复用既有真实模块入口（`ColonyState` 公开方法、工作/建造/研究/库存/需求、威胁、消息）；按白名单逐项接通 | `WorldInformation` 校验后调用允许的 effect 处理器 | 效果不得直接改存档字段/私有字典、不得凭空删资源或按财富刷袭击；未知效果类型解析期与提交期均明确报错、不得静默忽略 |
| 事件随机性 | 由 `WorldInformation` 以世界种子 + 事件 ID + 发生序号派生确定性流（不存随机数状态；序号持久化） | 同上 | 不用全局随机、不按帧采样、不因读档/重载重掷概率 |

依赖方向：`EventCatalog`（纯数据规则）← `WorldInformation`（状态/提交）← 现有模拟钩子（只上报“发生了什么”）与 HUD（只读投影+命令）。事件效果只调用现有模块公开接口，不反向依赖控制器/UI。

## 3. 运行时接入切片（从纯规则到完整玩家体验）

| 切片 | 内容 | 文件/入口 | 准入 |
|---|---|---|---|
| **V0 基线契约** | 本规格：现状、所有权、切片、验收、待裁决 | 仅本文档 | 当前（与 #1119 文档 PR 一致；不改其文件） |
| **V1 事件定义 schema + `EventCatalog`** | `godot/data/events/builtin_events.json`（schema 1）+ 新纯静态 `event_catalog.gd`（无状态、无 preload 游戏脚本、不读存档）+ 单测（字段严格、重复 ID 拒绝、未知字段/未知效果/未知模块依赖拒绝、返回只读副本）。先不发布依赖未成熟模块的样板事件，避免伪造 | 新文件；测试可登记 runner | **Blocked 产品**：首批事件内容/文本/效果/触发条件未定；但 schema 与校验可以先实现等价于 #1140 T1（若产品给最小占位也不得伪造实际事件） |
| **V2 `WorldInformation` 状态与存档通道** | `WorldInformation`：`events`（runs/next_eligible/pending_choice/chosen/occurrence）、`clues`、`objectives` 三段；严格 `serialize/deserialize`、未知字段/超限/非法 ID/非法引用类型拒绝、坏数据不改旧状态；`WorldSave` 新根通道（新根版本 + `OfficialModSave` 同步常量）与旧档缺省空状态迁移；反走私（旧版本不得携带新字段） | 新模块 + `world_save.gd` + `official_mod_save.gd` | **Blocked**：V1 字段定稿 + 存档版本窗口；`world_save.gd` 当前 9 个旧草稿（无活跃），实施前认领并核对 |
| **V3 最小事件运行时** | 显式钩子上报枚举事件（时间/日切换、建筑完工、研究完成、居民死亡、怪物引入、需求阈值穿越等）；`WorldInformation` 做确定性条件/权重/冷却/次数判定；产生通知与待处理选择；一次性/重复触发受定义约束；选择提交幂等（重复提交同一选择无第二次效果，冲突选择拒绝并保留原选择）；不逐帧扫描、不看未探索区块、不按相机加载 | 事件钩子调用点应尽量落在领域模块/时钟边界；若必须在控制器插入的小适配器，只做“上报事实”，规则在 `EventCatalog`/`WorldInformation`；控制器改动按 #1143 单窗认领 | **Blocked**：V2 + 各钩子所在文件窗口 + 效果处理器存在性；效果只能引用已实现模块 |
| **V4 线索与世界目标 | 线索写入/精度降级/过时/重发现；目标创建/筛选/隐藏/追踪；地图只按 `ExplorationState` 与线索精度投影，不揭雾、不泄露实时敌情；移动目标（动物/居民）刷新引用为“最后已知位置”并在证据过期时标过时；重发现同一对象只更新同一线索引用 | `WorldInformation` + 地图/目标 UI 读模型 | **Blocked**：V3 + UI 入口与触屏交互设计；不与 #1142 地图/空间 UI 重叠 |
| **V5 唯一对象身份（D）** | 为各类目标定义稳定引用格式（`resident:<id>`、`building:<id>`、`animal:<id>`、`tile:<x>,<y>`、`region:<gx>,<gy>` 为现有；物品实例、势力、遗迹待其所有者先提供稳定 ID）；发现/交易/装备/掉落/死亡/卸载重载不复制、不丢失；与既有事务提交同一对象 | 依赖 **#1118**（装备实例）、**#1114**（物品定义扩展，若需要载体物品）、**#1124/#1125**（势力）、世界生成（废墟/遗迹地点） | **Blocked**：这些依赖未实现；V5 不在本规格偷建第二套对象注册表 |
| **V6 首批样板事件** | 幡影入梦（依赖 #1117）、商人传闻（依赖势力/外部往来 #1124）、发现废墟（依赖废墟生成）、流浪者求助（依赖招募/人口加入机制）、寒潮预警（依赖天气/气候）、腐化异象（依赖腐化强度/蔓延）；**依赖未成熟不实现、不伪造** | JSON + 内容测试 | **Blocked**：逐项依赖；产品排定首批 |
| **V7 MOD 事件扩展** | `OfficialMods` 内容增加 `events`（模块独立控制），未装模块的事件不触发；关闭通知仍运行模拟 | `official_mods.gd`、内容加载 | **Blocked**：MOD 协议变更单独审查与版本门 |

## 4. 时钟、性能、存档与回退

- 触发判定只发生在离散信号或时间边界（按 1 秒/日边界、建筑/研究/死亡/发现提交点），**不做逐帧全表扫描**，不遍历未加载区块；每事件定义的触发条件必须是有界检查。
- 模拟暂停时不触发计时型事件；相同模拟总时长在不同 FPS/倍速下结果一致（冷却/下次时间用 `SimulationClock` 模拟秒，不用 engine 帧 delta 或系统时间）。
- 待处理选择存于 `WorldInformation` 并随存档往返；读档后未处理事件仍可处理；不因读档重掷概率（序号 + 种子派生）；已完成选择幂等。
- 旧档（无 `information` 字段）加载为空状态（未触发任何事件、无线索/目标）；当前根版本文件中缺字段/类型错/未知效果一律拒绝整份文件（沿用 `WorldSave` 严格模式）；新根版本号先到先占、与 `OfficialModSave`/finite 通道同步。
- 每个切片独立提交、可单独回退；回退不得破坏旧档；未完成 V1/V2 前不新增存档字段。

## 5. 验收（对应 #1116）

1. **V1**：双次包含/重复 ID/未知字段/未知效果类型/未声明模块依赖全部拒绝并报明确错误；合法 JSON 解析结果与输入隔离（修改返回值不影响缓存）。
2. **V3**：一次性事件只发生一次；冷却到期前不再触发；次数上限生效；同一选择重复提交不重复结算、冲突选择被拒且保留已选；待处理选择保存→重进→选择→再保存结果一致；同模拟时长不同 FPS/倍速触发结果一致；暂停期间不触发。
3. **V4**：线索不改变 `ExplorationState` 可见性/记忆（测试对比写线索前后状态字节）；对未观察目标不输出实时位置；移动目标过期后标记过时，重新发现更新同一引用；目标不强制接取、不产生额外奖励。
4. **V5**（依赖实现后）：跨区块、交易、装备、死亡掉落、存档重进后同一对象引用不复制不丢失；装备实例与掉落遵循既有事务。
5. **V6**：关闭对应 MOD 不影响基础循环（基础资源/生存/生产/研究正常）；未依赖模块关闭时相关事件不触发且不报错；独立创作者仅凭文档能配置一个无依赖小事件并通过 V1 校验。
6. **入口**：PC 鼠标与触屏均可打开事件记录、处理待处理选择、在地图上筛选/隐藏/追踪目标；入口未实现前不得宣称该切片可玩。
7. 每项测试需精确 SHA 与真实运行证据；未运行标记为未运行，不以本地/单测代替所需公共 CI。

## 6. 产品待裁决（不自行决定）

1. 首批事件的文本、触发条件、冷却/次数/权重、效果清单与数值；哪些事件允许暂停、哪些只通知。
2. 效果白名单范围与上限（资源增减、关系、状态、引导、自动结算的允许集合）；不得凭空删资源/按财富刷袭击为硬约束，但具体效果类型需批准。
3. 线索“传闻/方向/区域/位置/实际确认”的精度规则、降级/过时判定、地图展示与触屏交互；确认线索是否允许指向未探索地块（本规格默认不揭雾，仅能确认已观察信息或区域/方向描述）。
4. 世界目标类型与追踪/筛选规则；是否/如何关联奖励（设计明确不强制接取或额外奖励）。
5. 唯一对象身份 D 的前置：物品实例 ID（#1118/#1114）、势力与外部往来（#1124/#1125）、废墟/遗迹如何进入世界生成与生态/区块记录。
6. 模块依赖与“关闭通知不关闭真实模拟”的具体语义（通知开关、事件模拟开关、MOD 开关分别影响什么）。
7. 事件/线索通道的存档版本排期，与其它 `WorldSave` 根版本变更串行。

## 7. 明确不包含

- 不建第二套任务/委托/奖励系统；不建第二个迷雾/地图记忆；不建全局对象注册表或复制对象事实。
- 不实现首批样板事件内容，不预造人皇幡/商人/废墟/寒潮/腐化异象依赖；不将依赖未成熟的事件标为 Ready。
- 不改调度、预留、寻路、生态、生产、研究进度语义；不向 `colony_exploration.gd` 或 HUD 堆事件规则；不修改存档现有字段；不新增未批准数值/文本/ID。
- 不做跨据点/外交/经济模拟（属 #1124/#1125）；不做语音/过场演出；不做离线事件。
