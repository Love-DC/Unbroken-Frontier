# System Design Documents（SDD）索引

**版本：v0.10**  
**状态：建立中；整体产品基线 v1.0 已批准；此表追踪系统规格，不代表所有规格已完成。**  
**上位设计：** [整体游戏设计基线](../game-design/overall-game-design.md)  
**缺口审查：** [整体设计缺口审查与 SDD 推进路线](../game-design/design-gap-review-and-sdd-roadmap.md)  
**生产流程：** [WORKFLOW.md](WORKFLOW.md)  
**统一跟踪：** [Issue #12：完成系统 SDD 基线](https://github.com/Love-DC/Unbroken-Frontier/issues/12)  
**首项实施：** [Issue #13：统一模拟时钟与 world_time 存档](https://github.com/Love-DC/Unbroken-Frontier/issues/13)  
**一致性审查：** [SDD 一致性审查 v0.1](reviews/sdd-consistency-review-v0.1.md)  
**实现差距矩阵：** [系统实施差距矩阵 v0.1](reviews/implementation-gap-matrix-v0.1.md)  
**首项实施交付：** Issue #13 / PR #14 已合并，统一模拟时钟与真实 `world_time` 存档已实现并验证。  
**第二项实施交付：** [PR #15](https://github.com/Love-DC/Unbroken-Frontier/pull/15) 的 SDD-09 最小导航基础已实现：共享 Walkability + 有界 A* + 玩家直接移动路径跟随；测试证据见 `docs/technical/evidence/issue-12/`。
**第三项实施交付：** [Issue #16](https://github.com/Love-DC/Unbroken-Frontier/issues/16) 的 SDD-01 最小自主工作版本已实现：稳定殖民者 ID、个人工作优先级、中央调度与目标预留、直接命令抢占、离屏工作区块 pin、`work_settings` 存档通道；说明见 [issue-16-autonomous-work.md](../technical/issue-16-autonomous-work.md)，测试证据见 `docs/technical/evidence/issue-16/`。
**第四项实施交付：** [Issue #18](https://github.com/Love-DC/Unbroken-Frontier/issues/18) 为 SDD-01 调度补上同优先级真实路径成本排序：优先级仍为第一键，成本来自共享 `NavigationService.find_path()`，采矿与研究统一比较，A\* 调用按次数设上限；说明见 [issue-18-path-cost-ranking.md](../technical/issue-18-path-cost-ranking.md)，测试证据见 `docs/technical/evidence/issue-18/`。
**自然资源设计基线：** [Issue #20](https://github.com/Love-DC/Unbroken-Frontier/issues/20) 已定义植物根系恢复、邻近种源扩散、腐化地形无植物与动物成对繁殖；设计文档见 [natural-resource-ecology-v1.md](../game-design/natural-resource-ecology-v1.md)。
**SDD-02 Phase 1 实施规格：** [Issue #28](https://github.com/Love-DC/Unbroken-Frontier/issues/28) 已实现并通过 [PR #29](https://github.com/Love-DC/Unbroken-Frontier/pull/29) 合并：统一地面物品堆、采集产出、v4 存档迁移与回归验证；详细规格见 [sdd-02-phase1-ground-items.md](specs/sdd-02-phase1-ground-items.md)。当前主线已具备地面物品权威数据，携带/拾取/放下仍待 SDD-02 Phase 2（Issue #30）。\n**第五项实施交付（自然资源·植物切片）：** [Issue #21](https://github.com/Love-DC/Unbroken-Frontier/issues/21) 已实现植物数据与可玩循环：一种通用野生植被的确定性基线分布、根系驱动的再生、成熟种源有界扩散（种源可跨区块边界，新区块从世界时间基线按有界 backlog 追赶，历史切片按各自真实时刻建立与生长）、采集/连根清除、腐化地形跨区块原子清除植被、**自然生长与扩散游标以稀疏记录独立持久化**（不复制地形、也不把区块标为地形改动，因此槽位隔离仍然成立）、区块卸载/重载保持状态、无标记旧存档重建基线、**植物最后观察记忆进入探索记忆 v3 并完成版本迁移（含真实存档往返与槽隔离验证）**、战争迷雾下的植物渲染；说明见 [issue-21-plant-ecology.md](../technical/issue-21-plant-ecology.md)，测试证据见 `docs/technical/evidence/issue-21/`。动物与成对繁殖、采集产出与物品物流仍未被实现，分别归 SDD-06 之后的任务与 [SDD-02](specs/resource-and-item-system.md)。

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
| 1 | 导航与寻路 | **SDD-09 v0.1 草案已提交**；最小版本已实现并实测 | 共享 Walkability、八方向有界 A*、建筑/海洋阻挡、跨区块与负坐标寻路、直接移动路径跟随 | 工作/施工/怪物系统接入同一接口；动态格占用、多代理预算与完整可达性缓存仍待后续任务 |
| 2 | 殖民者与工作执行 | **SDD-01 v0.3 草案已提交**；Issue #16 自主工作与 Issue #18 路径成本排序已实现并实测；共享工作身份与名册管理待实施（Issue #52） | 稳定 ID、个人工作优先级（0..4，1 最高/4 最低）、中央调度与目标预留、按真实路径成本排序的五类普通工作、直接命令抢占、离屏区块 pin、`work_settings` 存档；SDD-01 v0.3 定义共享身份配置与批量分配 | [Issue #52：共享殖民者工作身份与名册管理](https://github.com/Love-DC/Unbroken-Frontier/issues/52)；生存需求状态门（SDD-07）与后续工作提供者扩展仍待实施；详见 [实现说明](../technical/issue-16-autonomous-work.md) 与 [成本排序说明](../technical/issue-18-path-cost-ranking.md) |
| 3 | 资源与物品实体 | **SDD v0.1 草案已提交**；Phase 1（Issue #28 / PR #29）已实现并合并，Phase 2 携带/转移（Issue #30）待实施 | 植物负责自然存量：确定性分布、根系再生、种源扩散、采集/清除与腐化清除；采集产出、地面物品、携带和存储仍归 SDD-02 | 先完成 [Phase 1：统一地面物品堆与采集产出](specs/sdd-02-phase1-ground-items.md)，再做携带/拾取/放下和存储；动物与复杂生态链另行安排 |
| 4 | 建筑与施工 | 仅有基础 | MVP-02C-A 有建筑注册、放置/拆除基础；尚不等于完整施工系统 | 建筑占地/地形合法性、建造规划、材料消耗、施工工作、损坏/拆除 |
| 5 | 存储、搬运与生产 | **SDD v0.1 草案已提交**；无完整物流/生产闭环 | 现有矿物产出以可见地面堆表示；无完整库存/搬运/生产闭环 | 按 [SDD-04](specs/storage-hauling-and-production.md) 审查物品交易和生产提交的数量守恒 |
| 6 | 探索、区域与前沿经营 | **SDD v0.1 草案已提交**；核心范围已确认 | MVP-01 战争迷雾和探索记忆；无限世界区块基础 | 按 [SDD-05](specs/world-exploration-and-frontier-outposts.md) 审查据点标识、补给和远程经营边界 |
| 7 | 腐化、怪物与防御 | **SDD v0.1 草案已提交**；腐化核心规则已确认 | 腐化限制发展/探索；怪物威胁越线据点/建筑群；死亡造成持续局部地形腐化 | 按 [SDD-06](specs/corruption-monsters-and-defense.md) 审查越线暴露规则、怪物行为和地形效果接口 |
| 8 | 殖民者生存需求 | **SDD v0.1 草案已提交**；需求范围已确认，数值为推荐默认 | 当前没有完整需求系统 | 按 [SDD-07](specs/colonist-survival-needs.md) 审查进食/休息与物资/工作接口 |
| 9 | 研究与长期发展 | **SDD v0.1 草案已提交**；现有实现仅为研究基础 | MVP-02C-A 有最小研究节点/进度基础；并非最终成长系统 | 按 [SDD-08](specs/research-and-long-term-progression.md) 对照现有 ResearchTree/存档并审查成长边界 |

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
