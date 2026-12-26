# System Design Documents（SDD）索引

## 当前正式产品设计入口

- [产品设计纲领 v0.1](../game-design/product-design-principles.md)：上位原则与设计权责。
- [世界运行与玩家管理 v0.1（含迷雾最终收尾）](../game-design/uf-world-runtime-and-player-management-v0.1.md)：SDD-00/03/05/09 联读。
- [居民自主行为与工作调度 v0.1](../game-design/resident-behavior-and-work.md)：SDD-01/07 联读。
- [事件、线索、世界目标与唯一对象 v0.1](../game-design/events-clues-world-targets.md)：#1116 已批准设计；先做源码盘点，唯一实例依赖现有归属与提交契约。
- [官方基础内容规格 v0.1](../game-design/official-foundation-content.md)：#1114 已批准目标、覆盖裁决和实施依赖；不代表已上线。
- [物资、物流与生产经济 v0.1](../game-design/material-logistics-and-production.md)：SDD-02/04 联读。

- [建筑与施工系统 v0.1](../game-design/building-and-construction.md)：SDD-03 联读，依赖居民、物流及迷雾规则。

- [农业、畜牧与自然资源 v0.1](../game-design/agriculture-husbandry-and-natural-resources.md)：SDD-00/01/02/04/05 联读。

- [战斗、防御与居民健康 v0.1](../game-design/combat-defense-and-health.md)：SDD-06/07 联读，含身份防御、装备消耗及腐化战略定位。

- [世界环境、腐化与前沿经营 v0.1](../game-design/world-environment-corruption-and-frontier.md)：SDD-00/05/06 联读，含第三方环境模块验收。

- [科技、工业与能源 v0.1](../game-design/technology-industry-and-energy.md)：SDD-04/08 联读。

- [人口、社会与殖民地发展 v0.3](../game-design/population-society-and-development.md)：产品方向已批准，具体实施规格待即时模式设计。

- [地图地理与世界生成 v0.1](../game-design/world-geography-and-generation.md)：SDD-00/05/06 联读；腐化自动蔓延默认0，可调节。

以上均为已批准设计，不等于实施完成。实时执行以 [#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103) 及关联 Issue/PR、最新 main 和精确 CI 为准。下方 12-13 实施矩阵仅为历史快照，不作当前完成度依据。新设计按[长期调度规范](uf-development-flow.md)归档排队，不抢占在途工作。

## 已归档实施规格（2026-12-26 正式合入，均基于 `3377de5d` 静态核对）

- [居民自主需求与生活工作循环 P0](specs/colonist-needs-and-life-work-p0.md)：P0-S1 账本迁移实施任务 [#1136](https://github.com/Love-DC/Unbroken-Frontier/issues/1136)（Dot 在途 PR [#1144](https://github.com/Love-DC/Unbroken-Frontier/pull/1144)）。
- [工作进度单位与时长变更存档契约](specs/work-progress-and-duration-contract.md) v1.2：D1 `ProgressUnits` 任务 [#1138](https://github.com/Love-DC/Unbroken-Frontier/issues/1138)；D2 等 `colony_state.gd` 串行窗口。
- [科技数据化与解锁注册表](specs/research-tech-data-and-unlock-registry.md) v1.1：T1 `TechCatalog` 任务 [#1141](https://github.com/Love-DC/Unbroken-Frontier/issues/1141)；T2/T3/T4 Blocked。
- [建筑与施工现状对齐](specs/building-and-construction.md) v0.2：SDD-03 现状基线。
- [建筑空间经营（房间、屋顶与室内外）](specs/building-space-rooms-and-roofs.md)：R0–R5；R1/R2/R3/R5 Blocked，R4 仅显示层可先评估。
- [农业畜牧与自然资源](specs/agriculture-husbandry-and-natural-resources.md)：A0 取种认领续接任务 [#1149](https://github.com/Love-DC/Unbroken-Frontier/issues/1149) Ready；A1–A5 Blocked。
- [居民健康、医疗、战斗与防御](specs/health-medicine-combat-and-defense.md)：H0 对接 #1144；H1 伤情纯规则等 Blocked；旧倒地喂食链收敛，不单独合入。
- [探索、腐化与净化](specs/exploration-corruption-cleansing-and-frontier.md)：E0 基线；E1 净化纯函数与 `cleanse_area` 接口（无玩家入口前不算可玩）；E2–E6 Blocked。
- [事件、线索与世界目标](specs/events-clues-objectives.md)：`EventCatalog` + 单一世界级 `WorldInformation`；V1–V7 依赖产品内容/唯一对象身份。
- [知识、技能与科研传承](specs/knowledge-skills-and-research-transmission.md)：#1122 P3 口径（历史发现保留、个人掌握、资料载体、能力投影）；K1–K7 依赖产品清单/窗口。
- [控制器依赖专项 #1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143) 与 [#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103) 记录开放 PR 分流、波次任务与产品待裁决归档；无玩家入口的纯函数切片不单独计为可玩进展。
- [可玩主循环运行时接入与系统所有权规格](specs/playable-loop-runtime-integration.md) v0.1（2026-12-27，基线 `d98b02ce`）：跨系统状态所有权、数据/模块接口、存档版本门、性能预算、自动化验收缺口（AUTO-1/AUTO-2）与 Wave 0–3 依赖表；控制器重构与核心架构归 Codex，本规格只定模块边界与 Blocked 条件。


**已批准经济规则：** [物资、物流与生产经济 v0.1](../game-design/material-logistics-and-production.md)；与 SDD-02 / SDD-04 联读，不表示已经上线。

**已批准产品规则：** [居民自主行为与工作调度 v0.1](../game-design/resident-behavior-and-work.md)；与 SDD-01 / SDD-07 联读，不代表相关能力已实现。

**版本：v0.14**  
**状态：建立中；整体产品基线 v1.0 已批准；本索引按 2026-12-13 的 main `d6147292f062e64ee728dcc53a05799819e3bd6c` 实现刷新。各系统仍以明确切片和验收证据为准。  
**上位设计：** [整体游戏设计基线](../game-design/overall-game-design.md)  
**缺口审查：** [整体设计缺口审查与 SDD 推进路线](../game-design/design-gap-review-and-sdd-roadmap.md)  
**生产流程：** [WORKFLOW.md](WORKFLOW.md)  
**统一跟踪：** [Issue #12：完成系统 SDD 基线](https://github.com/Love-DC/Unbroken-Frontier/issues/12)  
**首项实施：** [Issue #13：统一模拟时钟与 world_time 存档](https://github.com/Love-DC/Unbroken-Frontier/issues/13)  
**一致性审查：** [SDD 一致性审查 v0.1](reviews/sdd-consistency-review-v0.1.md)  
**实现差距矩阵：** [系统实施差距矩阵 v0.1](reviews/implementation-gap-matrix-v0.1.md)  
**首项实施交付：** Issue #13 / PR #14 已合并，统一模拟时钟与真实 `world_time` 存档已实现并验证。  
**第二项实施交付：** [PR #15](https://github.com/Love-DC/Unbroken-Frontier/pull/15) 的 SDD-09 最小导航基础已于 2026-12-01 合并：共享 Walkability + 有界 A* + 玩家直接移动路径跟随；随后 SDD-01 的自主采矿/研究与建造工作也复用该路径服务。怪物导航、多代理规模与更完整工作接入仍待各自系统验证。测试证据见 `docs/technical/evidence/issue-12/`。
**第三项实施交付：** [Issue #16](https://github.com/Love-DC/Unbroken-Frontier/issues/16) 的 SDD-01 最小自主工作版本已实现并合并：稳定殖民者 ID、普通工作优先级、中央调度与目标预留、直接命令抢占、离屏工作区块 pin、`work_settings` 持久化；同优先级真实 A* 路径成本排序由 [Issue #18 / PR #19](https://github.com/Love-DC/Unbroken-Frontier/pull/19) 补齐。说明见 `docs/technical/issue-16-autonomous-work.md` 与 `docs/technical/issue-18-path-cost-ranking.md`，测试证据见 `docs/technical/evidence/issue-16/`、`issue-18/`。
**第四项实施交付：** [Issue #18](https://github.com/Love-DC/Unbroken-Frontier/issues/18) 为 SDD-01 调度补上同优先级真实路径成本排序并已合并：优先级仍为第一键，成本来自共享 `NavigationService.find_path()`，采矿与研究统一比较，A\* 调用按次数设上限。测试证据见 `docs/technical/evidence/issue-18/`。
**自然资源设计基线：** [Issue #20](https://github.com/Love-DC/Unbroken-Frontier/issues/20) 已定义植物根系恢复、邻近种源扩散、腐化地形无植物与动物成对繁殖；设计文档见 [natural-resource-ecology-v1.md](../game-design/natural-resource-ecology-v1.md)。
**SDD-02 Phase 1 实施规格：** [Issue #28](https://github.com/Love-DC/Unbroken-Frontier/issues/28) 已实现并通过 [PR #29](https://github.com/Love-DC/Unbroken-Frontier/pull/29) 合并：统一地面物品堆、采集产出、v4 存档迁移与回归验证；详细规格见 [sdd-02-phase1-ground-items.md](specs/sdd-02-phase1-ground-items.md)。当前主线已具备地面物品权威数据，并通过 PR #39 完成殖民者 cargo、拾取/放下和蓝图材料搬运；通用木材仓库、木工作坊与单配方木板生产已由 Issue #77 / PR #78 合并；其他容器类型、更多配方和更广泛物品物流仍待后续切片。
**第五项实施交付（自然资源·植物切片）：** [Issue #21](https://github.com/Love-DC/Unbroken-Frontier/issues/21) 已实现植物数据与可玩循环：一种通用野生植被的确定性基线分布、根系驱动的再生、成熟种源有界扩散（种源可跨区块边界，新区块从世界时间基线按有界 backlog 追赶，历史切片按各自真实时刻建立与生长）、采集/连根清除、腐化地形跨区块原子清除植被、**自然生长与扩散游标以稀疏记录独立持久化**（不复制地形、也不把区块标为地形改动，因此槽位隔离仍然成立）、区块卸载/重载保持状态、无标记旧存档重建基线、**植物最后观察记忆进入探索记忆 v3 并完成版本迁移（含真实存档往返与槽隔离验证）**、战争迷雾下的植物渲染；说明见 [issue-21-plant-ecology.md](../technical/issue-21-plant-ecology.md)，测试证据见 `docs/technical/evidence/issue-21/`。动物与成对繁殖、采集产出与物品物流仍未被实现，分别归 SDD-06 之后的任务与 [SDD-02](specs/resource-and-item-system.md)。

## 当前实施状态补充（2026-12-13 / main `d6147292f062e64ee728dcc53a05799819e3bd6c`）

- **SDD-00**：SimulationClock、真实 world_time 保存/读档、槽隔离已由 Issue #13 / PR #14 合并；旧的固定写入 0.0 问题已解决。
- **SDD-09**：共享 Walkability 与有界 A* 已由 PR #15 合并；玩家移动、自动采矿/研究及建造交互路径已使用。怪物移动与更大规模代理预算未做。
- **SDD-01**：自主采矿/研究与真实路径成本排序由 PR #17/#19 合并；共享工作身份、批量分配和名册由 PR #53/#54 合并。
- **SDD-02**：统一地面 item stack / 采集产出由 PR #29 合并；cargo、拾取/放下和施工材料搬运已有实现。木材仓库与木工作坊已由 PR #78 合并，`wood.log → wood.plank` 使用真实搬运、cargo、生产订单与入库流程。
- **SDD-03**：MVP-03 已实现蓝图、材料送达、施工和少量完工建筑；不是完整建筑/损坏系统。
- **SDD-04**：最小纵向切片已实现：木材仓库库存、木工作坊订单、原木取料、殖民者 cargo、加工产出木板、地面物品与回库入仓。木板首个实际消费者方向 A（高容量本地储存设施）已由 #105/#112 集成为 `wood_storehouse`；见 [存储规格 3.4](specs/storage-hauling-and-production.md#34-木材库房原型mvp-05c)。仍缺多类容器、更多生产配方、完整存储目的地筛选策略及扩展型生产内容；不得将一个配方误称为完整生产系统。
- **SDD-05/06**：战争迷雾/探索、植物生态、持久化野生食草动物（PR #83，已合并）和腐化地块技术通道已有；前沿据点身份与玩家运营闭环、怪物实体、攻击/防御和怪物死亡腐化事件仍未交付。
- **SDD-07**：MVP-04A 食物、MVP-04B 精力/原地休息与 MVP-04C 健康/伤害/死亡状态门已实现（#110/#112）；见 [MVP-04C 说明](../technical/mvp04c-health-state.md)。可调用的威胁伤害来源、治疗与最终数值平衡未做。
- **SDD-08**：基础研究节点、研究台与进度已有；完整长期成长仍未设计/实现。
- **UX-02C 操作映射（PR #91，已合入当前 main）**：玩家操作实际接入 InputMap；Settings → Controls 的键位重映射会影响游戏操作，帮助、首次引导、Architect 状态和名册提示读取当前绑定。Architect/名册内部导航键仍按规格保持固定，不能把这项交付描述成“所有 UI 键均可重绑”。验证见 [CI run #49035242624](https://github.com/Love-DC/CI/actions/runs/49035242624)；主线 Windows 构建与当前 HUD/相机验证见 [CI run #49036185417](https://github.com/Love-DC/CI/actions/runs/49036185417)。
- **02C-B 电力拓扑（Issue #10）**：纯数据评估器、原型发电/导线/扫描器/深钻机、研究门控与运行时电网已由 #110/#112 集成；见 [PowerGrid 说明](../technical/issue-10-power-grid-evaluator.md) 与独立场景测试 `godot/scenes/dev/power_grid_test.tscn`。PR #92 仅移植其独立测试后关闭，不再恢复旧评估器核心。
- **MVP-05 木板消费者（Issue #55）**：方向 A 已实现并集成为高容量木材库房 `wood_storehouse`（2×1、4 `wood.plank`、10 秒、200 单位容量，均为首轮原型值），由 #105/#112 进入 main；见 [存储规格 3.4](specs/storage-hauling-and-production.md#34-木材库房原型mvp-05c)。

本节为 2026-12-13 历史 main 快照；下方历史交付记录与总表不代表所有系统已完整实现。Issue #12 继续跟踪跨 SDD 一致性与剩余差距。

## 状态定义

- **未开始：** 尚无该系统的正式 SDD。
- **草拟中：** 正在建立范围、行为和验收条件。
- **待产品确认：** 技术上可写规格，但某项会改变玩家体验的规则尚未批准。
- **可实施：** 产品行为与验收边界足够清楚，可交给 WorkBuddy。
- **已实现 / 已验证：** 以具体 PR、Commit 和实测证据为准。

现有 MVP 开发规格只证明对应切片的实施要求，不自动等于完整系统 SDD。

## SDD 总表

| 顺序 | 系统 | 当前状态 | 现有资料 / 事实 | 下一项交付 |
|---|---|---|---|---|
| 0 | 无限世界地图与持久化基础 | **SDD v0.2 草案已提交**；统一模拟时钟与 world_time 已实现并合并 | 32×32 区块、绝对世界坐标确定性地形生成、区块流送、区块修改持久化、探索记忆、单文件存档、SimulationClock | 宏观地理、Seed 生命周期、实体生命周期和扩展地块层仍待后续任务 |
| 1 | 导航与寻路 | **SDD-09 v0.1 草案已提交**；最小版本已实现并实测 | 共享 Walkability、八方向有界 A*、建筑/海洋阻挡、跨区块与负坐标寻路、直接移动路径跟随 | 玩家移动、自动工作与施工交互路径已复用共享导航；怪物接入、动态代理占位、多代理预算与完整可达性缓存仍待后续任务 |
| 2 | 殖民者与工作执行 | **SDD-01 v0.3 已实现主要基础切片**：Issue #16/#18 与共享工作身份 Issue #52 已合并（PR #17/#19/#54） | 稳定 ID、共享工作身份/名册、0..4 优先级、中央调度与目标 claim、真实路径成本排序、直接命令抢占、离屏区块 pin、WorkSettings v5 迁移；施工/搬运及食物/休息已有特定提供者或活动接入；MVP-04C 健康/死亡状态门已集成 | 更多工作提供者与大规模多殖民者压力验证仍待完成；见 [实现说明](../technical/issue-16-autonomous-work.md)、[成本排序说明](../technical/issue-18-path-cost-ranking.md) 与 SDD-07 |
| 3 | 资源与物品实体 | **SDD-02 v0.1 系统草案；地面物品、cargo 与基础物流已实现**：PR #29 / #39 等合并 | 稳定地面 item stack、多物品堆、采集产出、殖民者 cargo、拾取/放下、蓝图材料交付与木材生产物品账本已有实现 | 扩大物品种类、更多资源来源/去向、动物产出，以及跨系统数量守恒与物流边界验证 |
| 4 | 建筑与施工 | **MVP-03 最小建造循环已实现**：PR #39 合并 | Architect 蓝图、木墙/木门/研究台、材料送达、施工进度与完工行为、建筑阻挡/通行和存档已有真实场景实现 | 更多建筑类别、完整地形/占地规则、损坏/维修/摧毁与更完整施工系统仍待 SDD-03 / SDD-06 定义 |
| 5 | 存储、搬运与生产 | **最小可玩切片与木材库房已合并**：Issue #77 / PR #78；MVP-05C 经 #105/#112 | 木材仓库 + 木工作坊生产木板；高容量木材库房 `wood_storehouse`（4 木板、2×1、200 容量）复用搬运与存档 | 更多存储类型、容器过滤/优先级、更多配方与生产链；完整 SDD-04 仍待推进 |
| 6 | 探索、区域与前沿经营 | **SDD v0.1 草案已提交**；战争迷雾、探索记忆与野生食草动物已进入主线 | MVP-01 战争迷雾和探索记忆；无限世界区块基础；PR #83 合并：稳定个体身份、真实植物取食、繁殖/饥饿/死亡、跨区块迁徙、历史回放与分页存档，动物显示遵循探索记忆 | 按 [SDD-05](specs/world-exploration-and-frontier-outposts.md) 审查据点标识、补给和远程经营边界；野生动物已有实现，不代表前沿经营闭环已完成 |
| 7 | 腐化、怪物与防御 | **腐化地块技术原型已实现；怪物/防御未实现** | 植物生态使用独立腐化数据通道，可跨区块清除植物并持久化；真实腐化事件来源、怪物实体、攻击和建筑损毁尚未接入 | 以 SDD-06 定义的越线前沿建筑 + 单个怪物 + 攻击/摧毁 + 死亡局部腐化做最小纵向切片 |
| 8 | 殖民者生存需求 | **食物、精力/休息与健康/死亡状态门最小切片已实现**：PR #44、#48，#110/#112 | 浆果进食、食物/精力账本、原地休息；MVP-04C 健康账本、明确伤害入口与死亡工作门已持久化 | 真实伤害来源、治疗/重伤处理、严重需求与复杂食物/休息行为仍待 SDD-07 |
| 9 | 研究与长期发展 | **研究台/基础研究节点与进度已实现；长期发展仍为草案** | 已完工研究台可通过现有工作系统研究，进度和当前最小研究节点持久化；没有完整科技树或长期发展内容 | 审查后续研究解锁和长期成长边界，不把当前研究基础误称为完整 SDD-08 |

## 依赖顺序

已建立十份系统规格草案：
- [SDD-00：无限世界地图与持久化基础](specs/world-and-simulation-foundation.md)——先对照现有实现做差距映射，不要求推倒重写。
- [SDD-09：殖民者导航与寻路](specs/colonist-navigation-and-pathfinding.md)——补齐移动、可达性和动态阻挡接口。
- [SDD-01：殖民者与工作执行](specs/colonist-and-work-execution.md)——落实已批准的自主劳动管理模式。
- [SDD-02：资源与物品实体](specs/resource-and-item-system.md)——统一资源位置、数量守恒和搬运状态。
- [SDD-03：建筑与施工](specs/building-and-construction.md)——定义施工规划、材料消耗、施工工作和建筑状态。
- [SDD-04：存储、搬运与生产](specs/storage-hauling-and-production.md)——定义本地物资搬运、存储和生产闭环。
- [SDD-05：世界探索、区域与前沿经营](specs/world-exploration-and-frontier-outposts.md)——连接连续世界、探索和主殖民地外的前沿活动。
- [SDD-06：腐化、怪物威胁与防御](specs/corruption-monsters-and-defense.md)——落实已批准的腐化玩法职责及局部地形效果。
- [SDD-07：殖民者基础生存需求](specs/colonist-survival-needs.md)——定义健康、食物和休息的最小循环。
- [SDD-08：研究与长期发展](specs/research-and-long-term-progression.md)——定义能力解锁与无强制结局的成长边界。

建议的规格与实现顺序：

1. **世界与模拟基础（SDD-00）**：为坐标、时间、确定性和存档建立共同约定。
2. **导航与寻路（SDD-09）**：为移动、可达性、工作目标选择和怪物移动提供共用能力。
3. **殖民者与工作执行（SDD-01）**：将目前的移动/直接工作扩展为一致的自主工作模型。
4. **资源与物品实体（SDD-02）**：统一采集、搬运、存储和生产所使用的物资表示。
5. **建筑与施工（SDD-03）**：让建筑成为资源和殖民者劳动的真实结果。
6. **存储、搬运与生产（SDD-04）**：形成基地内的完整资源闭环。
7. **探索、区域与前沿经营（SDD-05）**：将本地经营连接到更远世界。
8. **腐化、怪物与防御（SDD-06）**：将已批准的腐化方向落实为可玩的扩张压力。
9. **生存需求（SDD-07）**：加入健康、食物和休息的最小生存循环。
10. **研究与长期发展（SDD-08）**：补齐能力成长与开放式长期经营。

系统规格可以并行研究，但下游系统不能自行假设上游系统尚未定义的接口和规则。

## 已确认的产品基线

见 [整体游戏设计基线 v1.0 决策](../game-design/decisions/overall-game-design-v1.md)。殖民者自主劳动、健康/食物/休息三项基础需求，以及主殖民地 + 前沿据点的首版模式已获用户批准。后续需由 SDD 定义具体执行规则、数值、持久化和验收，不再重复询问这些方向。

## SDD 交付质量要求

每份 SDD 必须至少有：系统职责/非目标、规则来源和确认状态、玩家操作、自动行为、状态与持久化、边界/失败/恢复行为、跨系统依赖、验收条件、测试场景和未验证项。测试要求必须可执行；不能用“看起来正常”代替验收。

开发规格应使用明确路径命名，例如 `docs/production/specs/world-and-simulation-foundation.md`，并从本索引关联。任何 SDD 的“可实施”状态都必须绑定对应产品决定和验收条件。
