# 探索、腐化与净化实施规格

**版本**：v1.0（技术规格）
**基线**：`main` `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26）
**状态**：技术规格草稿，待独立审查与合入；不表示已实现。
**上游已批准设计**：[世界环境、腐化与前沿经营 v0.1](../../game-design/world-environment-corruption-and-frontier.md)、[自然资源生态循环 v1.0](../../game-design/natural-resource-ecology-v1.md)、[地图地理与世界生成 v0.1](../../game-design/world-geography-and-generation.md)、[战斗、防御与居民健康 v0.1](../../game-design/combat-defense-and-health.md)、[事件、线索、世界目标与唯一对象（#1116）](https://github.com/Love-DC/Unbroken-Frontier/issues/1116)。
**依赖/关联**：[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)、[#1110](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)（腐化默认值文档冲突已归档于 17:02 评论）、[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)（内容/物品）、[#1137](https://github.com/Love-DC/Unbroken-Frontier/pull/1137)（进度单位契约）、[#1142](https://github.com/Love-DC/Unbroken-Frontier/pull/1142)（建筑空间）、[#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)（控制器收敛）。

**未批准数值（腐化强度阈值、自动蔓延倍率/速度、净化速率/成本、防护压制比例、前哨规则）只列为待裁决，不写入实现，不作为 Ready 依据。** SDD-05 中“据点核心建筑”和 SDD-06 的五阶段/数值为旧草案建议，不等于已批准；以本页引用的已批准方向为准。

## 1. 现状事实（main `3377de5d`）

### 1.1 探索与迷雾

- `godot/scripts/world/exploration_state.gd`：每格三态 `UNEXPLORED=0/EXPLORED=1/VISIBLE=2`，`STATE_VERSION=5`（兼容 v1–v4 迁移）；记忆地形、地表矿（稀疏索引）、植物/动物压缩码；`bind_visibility_provider` 把当前可见与真实提供者分离，`mark_visible/clear_visible/is_visible/is_explored/get_state/get_remembered_*` 为唯一信息层。`WorldSave` 校验并保存 exploration 通道；旧档有迁移门。
- 当前可见刷新由控制器/Fog 驱动，挡住未探索信息；`[#1119](https://github.com/Love-DC/Unbroken-Frontier/pull/1119)` 归档的事件/线索设计明确不得复制迷雾/不得泄露隐藏实时目标。
- 地下矿有独立扫描发现门（`ColonyState` 的 underground 状态 + 扫描设施），不得因区域图揭示而显示未知矿床。

### 1.2 腐化状态与现有机制

- **唯一腐化数据**：`ChunkData.corruption: PackedByteArray`（每格 0/1），随稀疏生态记录保存（`serialize_ecology` 只写有植物或腐化的格）；`TreeEcology`/`PlantEcology` 在生成、扩散、发芽、采集时读取它。腐化地块无植物/树/根系，允许建筑放置（`ColonyState.can_place` 不以腐化禁建）。
- **初始腐化**：`PlantEcology.corruption_at(wx, wy, seed, noise)` 为确定性噪声场，参数 `CLEAN_RADIUS=120`、`CORRUPTION_RAMP_DISTANCE=600`、`CORRUPTION_THRESHOLD_NEAR=0.93`、`CORRUPTION_THRESHOLD_FAR=0.30`、`CORRUPTION_FREQUENCY=0.0075`；`fill_chunk` 在生成时写入 `corruption=1` 并清空该格植物/树。`ChunkStreamer` 持有 `_generate_corruption`/生成任务标志；官方 mod `uf.corruption` 存在于内置 mod 清单。**现无自动蔓延**（初始场是静态的；没有任何随时间扩张腐化的代码）。
- **事件性腐化**：`ChunkStreamer.corrupt_area(world_tile, radius=0, now=-1)` 是唯一跨区块写入入口。流程：先解析所有受影响区块（活跃→LRU→存档→确定性生成），再逐区块调用 `PlantEcology.apply_corruption`（同一调用内置 `corruption=1`、清植物/树、记录 `HISTORY_CORRUPTION=4` 历史事件）并标记 dirty/持久化/重绘；返回 `{ok,cells,plants_cleared,trees_cleared,biomass_lost,dropped,chunks}`，**不产生掉落**。当前实现没有“部分失败回滚”分支：解析阶段失败不改数据；解析后纯 apply 预期不失败，扩展新写入入口必须维持全成功或明确拒绝。
- **怪物死亡腐化**：`FrontierThreats.hit` 在生命归零时先调用 `corrupt_area(死亡格, DEATH_RADIUS=2)`，返回成功才提交死亡与计数减少；失败则不死亡，避免“怪物活着但地形已腐化/怪物死亡但没腐化”的半状态。
- **威胁与前沿**：`FrontierThreats.exposed(tile)` 当前是原型“越线”判定（距原点欧氏距离 > `SHELTER_RADIUS=120`）；每 32×32 区域至多一个确定性怪物候选，只在居民/资产锚点附近被发现（有界 3×3 区域查询，不看相机），不按时间重刷。怪物 AI 在 `frontier_threat_runtime.gd`，死亡/受击/建筑耐久/局部腐化均有现状测试。
- **缺失**：无腐化净化写入（`purify/cleanse` 皆无）、无连续强度/五阶段（只有 0/1 位）、无自动蔓延倍率、无防护/压制/净化三类机制、无玩家前哨/前沿据点实体或归属；`PlantEcology.HISTORY_*` 只有 1–5 类（1 graze、2 harvest、3 clear、4 corruption、5 sow berry）。

## 2. 唯一权威与所有权

| 状态 | 唯一所有者 | 写入入口 | 禁止 |
|---|---|---|---|
| 地块腐化事实（0/1，未来若产品批准分级的唯一编码） | `ChunkData.corruption`（经 `ChunkStreamer` 解析/持久化、`PlantEcology` 纯规则与历史事件重放） | 生成 `fill_chunk`、跨区块 `corrupt_area`、未来 `cleanse_area`；全部在 `PlantEcology` 纯函数记录历史事件后由 `ChunkStreamer` 提交 | 不建世界级第二腐化矩阵、不为每格建 Node、不在 `ColonyState`/HUD/线索中复制腐化真值；不把 `corrupted` 写进地形 ID 覆盖基础地形/矿物/物品通道 |
| 植物/树/动物对腐化的响应（清空、禁生长、禁发芽、禁种源、动物不吃/不繁殖） | 各生态模块（`plant_ecology.gd`/`tree_ecology.gd`/`fauna_ecology.gd`） | 读 `corruption` 通道后按既有规则执行；腐化清除与植物清除须同事务（已实现）；恢复腐化**不得**自动补回植物 | 不在其他模块另写“腐化植物/腐化动物”副本；不在净化时凭空生成植物 |
| 历史/时间重放 | `PlantEcology` 历史事件 + `WorldSave` 的 plant history archive（当前 archive version 3，事件页有界压缩） | 任何腐化/植物状态变更都记录对应事件；`catch_up`/回放以相同世界时间得出相同状态 | 不绕过历史日志直接改通道（否则区块卸载重载/回放不一致） |
| 探索/记忆/信息权限 | `ExplorationState`（+ `WorldSave` 校验保存） | 仅 Fog/可见提供者流程；地图/提示只读 | 不把腐化/怪物/资源事实写进线索来绕过迷雾；地图 UI 不得读隐藏区块 |
| 威胁与防御 | `FrontierThreats`（怪物/受损建筑/局部腐化死亡回调） + `frontier_threat_runtime.gd`（AI） + `ColonyState`（建筑/耐久） | 既有入口；未来防护/压制设施经建筑/生产系统读取并写入独立设施状态 | 不建第二威胁/怪物/建筑耐久账本；不按相机/未探索区域刷新怪物 |
| 世界级腐化策略（未来：自动蔓延倍率、模块开关、难度倍率） | 待定：新世界级 `WorldSave` 根配置通道（与 `ColonyState` 殖民地账本分离） | 新档配置 + 旧档缺省（按产品裁决默认 0）；独立 schema 门与迁移 | 不放进 `WorkSettings`（工作意图）或 `ColonyState`（居民/建筑账本）；不与 `_generate_corruption` 混为同一事实 |

依赖方向：控制器/Fog 只提供可见性和时间；生态规则与腐化写入在 `PlantEcology` + `ChunkStreamer`；`WorldSave` 只做校验/序列化；HUD/地图只读投影。任何新消费者（净化设施、自动蔓延）必须通过上述唯一入口，不直接改 `PackedByteArray`。

## 3. 运行时接入路径与切片

| 切片 | 玩家可见结果 / 目的 | 范围与接口 | 状态 / 阻塞 |
|---|---|---|---|
| **E0 基线与契约（本文）** | 明确现状、所有权、保存/回退边界 | 只新增规格文档 | 本轮生成，待审查合入 |
| **E1 净化纯函数与跨区块原子接口** | 提供“腐化土地可被真实净化”的底层写入：清除腐化标记但不凭空长植物、不掉落、历史可重放、跨区块/卸载/重载/读档一致；为净化设施与事件提供唯一入口 | ① `PlantEcology` 新增 `HISTORY_PURIFY=6`（名称实现时定）、`is_history_kind`/`apply_history_event` 分支（把目标格 `corruption=0`，不写植物/树通道）、纯函数 `purify_corruption(data, center, radius, now)`（只清已腐化格、记录事件、幂等：重复净化同一格不再记事件）；② `ChunkStreamer.cleanse_area(world_tile, radius, now)` 镜像 `corrupt_area` 的解析→应用→通知→持久化→重绘流程，返回 cleared 统计；③ 存档：plant history 事件类型增多，须提升 archive 版本（当前 3；新写版本 4，旧版本 1–3 只读迁移）并在 `WorldSave` 解码/校验中加入严格门；旧构建对 v4/未知事件类型必须显式拒绝而不是误解码 | **技术候选（待规格合入后立实现单）**。文件：`plant_ecology.gd`（8 个陈旧开放 PR）、`chunk_streamer.gd`（27 个，其中 #1008 为 12-25 更新的旧草稿）、`world_save.gd`（9 个陈旧草稿）、新增定向测试、`tools/check-colony.ps1` 名单。认领前必须协调/清理旧草稿并声明窗口；不改 `colony_state.gd`。**无玩家入口前不得宣称“净化可玩”** |
| **E2 净化设施与持续成本** | 玩家建造/供电/供给净化设施，持续工作逐步降低已有腐化；成本真实消耗、不是一次性永久免费 | 复用 `BuildingTypes` 建筑定义 + `RecipeTypes`/生产或工作循环 + 电力（`power_grid.gd`）；居民在设施工作周期提交时调用 `E1.cleanse_area` 对目标区域逐步净化；耗材/电力/耗时按产品配置；取消/停电/拆除不退款也不产生净化 | **Blocked（产品）**：净化设施类型/建筑与配方 ID、作用半径/速率/耗材/电力、是否需科技解锁；依赖 E1 与建筑/配方数据化（#1139/#1142/#1114）。不得新建净化调度器或第二能源/材料账本 |
| **E3 自动蔓延倍率** | 产品允许新世界配置（及已有存档修改）自动蔓延默认 0；0 时完全停止自动传播计算且不清除已有腐化；独立于初始腐化和怪物死亡污染 | 新增世界级保存配置（新 `WorldSave` 根字段/版本，缺省 0），不放进 `ColonyState`；仅在倍率 >0 时按世界适配的固定切片/区域增量推进，复用 `corruption` 通道 + 历史事件；有界加载区域、不逐帧全图扫描、不加载未探索区块；跨区块写入走统一提交并可在卸载前持久化 | **Blocked（产品文档冲突 + 数值）**：默认值权威文本冲突已在 #1110 17:02 归档；预设倍率 0/0.25/0.5/1/2/4、基础速度、区域/地形/距离/文明压制规则均未批准；模块关闭 ≠ 倍率 0 的语义需与 `uf.corruption` 正式模块开关核对后再实施 |
| **E4 防护 / 压制 / 净化三机制** | 防护降低居民设施受影响程度、压制降低增长传播、净化逐步降低已有腐化；三者不互相替代，有持续成本 | 各自以真实建筑/电力/材料维护/工作实现；规则模块只输出影响修正，经对应系统入口生效（生态/建筑/健康等），不直写其他账本 | **Blocked**：机制定义、作用范围、比例/成本/叠加规则未批准（#1110/#1114），依赖 E2/E3 与居民健康/建筑数据化 |
| **E5 前哨与前沿经营** | 玩家可在远处用现有建筑（仓储、床铺、生产、防御等）形成前沿活动点；物品保持真实位置，无自动共享库存 | **不新建“据点建筑/独立据点系统”**（已批准设计明确复用现有设施自由组合；SDD-05 的“据点核心”仅为旧建议）。最小可做的只有：基于既有建筑/工作/搬运/防御的玩法验收；若未来要持久“据点身份/命名/危险区提示”，需单独产品定义并作为新通道评审 | **Blocked（产品）**：前哨如何被识别（玩家标记/设施组合/自动）、安全/暴露/防护如何计算、跨据点补给/运输后续设计；当前 `SHELTER_RADIUS`/怪物暴露只是原型规则，不得当作已批准边界 |
| **E6 探索发现与线索衔接** | 探索新区域获得地形/资源/地点/威胁信息；迷雾记忆保持；与事件/线索/地图目标一致 | 复用 `ExplorationState` 与地图 UI；线索/目标按事件规格（见 `events-clues-targets-and-knowledge.md`）只存已知信息 | 地图标记/线索切片在事件规格中排期；宏观地理/群系/水系等未实现部分见地图规格（待产品细化） |

### 3.1 E1 接口契约细节（供实现单冻结）

- `PlantEcology.purify_corruption(data: Object, center: Vector2i, radius: int, now: float) -> Dictionary`
  - 坐标越界格忽略；若 `now` 非有限或 `< 0` 可沿用 `apply_corruption` 的规则（无历史事件但不报错）或拒绝非有限；实现时与 `apply_corruption` 保持同一参数语义。
  - 仅当 `corruption[idx] != 0` 时改为 0 并在 `now` 有效时记录一次 `HISTORY_PURIFY`（事件记录包含格索引/时间，重放时 `apply_history_event` 只清腐化，**不写 `plant_type/plant_biomass/plant_flags/tree_*`**）。
  - 返回 `{ok:true, cells, cleared, ...}`；重复调用同区域返回 `cleared=0` 且不追加重复事件（幂等）。不得删除/创建植物、树木、地面物品或改地形/矿物。
- `ChunkStreamer.cleanse_area(world_tile, radius, now) -> Dictionary`
  - 与 `corrupt_area` 同形：先解析所有受影响区块（任一解析失败则不改任何数据），逐区块 apply、通知历史事件、持久化/标脏、刷新植物/树表现；返回 `{ok,cells,cleared,chunks,chunk_count}`；世界边界外拒绝；无掉落。
  - 不触发植物自动恢复：净化后该格若仍无种源/未成熟，则按既有生态规则保持裸地；后续只能由既有种源扩散/播种产生植物。腐化清除后的格在生成/回放/历史中必须与“从未腐化但因无种源而空”等价（除历史事件本身）。
  - 与 `corrupt_area` 交错调用按时间排序记录；同刻多事件需有确定性排序，`catch_up`/回放与实时状态一致。

## 4. 时钟、性能、存档与回退

- 所有时间使用 `SimulationClock`（1200 模拟秒/日）；`corrupt_area/cleanse_area` 的 `now` 传当前世界时间；暂停时不得由时间驱动机制推进腐化/净化/蔓延；无离线模拟。
- 性能：现有生成/年龄/扩散已按 chunk 解析与历史页有界；新增净化/蔓延不得逐帧扫描全部已加载区块或强制加载全探索区块。E1 只在显式调用时处理受影响 chunk；E3 若实施，按有界区域切片推进并持久化游标/待办（不得靠扫描世界）。
- 存档/兼容：`ChunkData.corruption` 随 ecology payload 持久化已有；新增 `HISTORY_PURIFY` 与 archive 版本门必须保证：旧档（archive v1–3/无事件）读取并正常迁移；新写档案只被新构建读取，旧构建对被升级存档显式拒绝而非误读；解码失败保持原状态、不半写入。读档不回写玩家槽。
- 回退：E1 回退代码/测试后，如玩家存档已含 `HISTORY_PURIFY`/archive v4，旧构建按“未知 schema/事件类型”拒绝；不得为了回退而静默丢弃历史或腐化状态。E2/E3 独立提交/数据可单独撤销，不反向改槽位。

## 5. 验收路径

- **E1（核心）**：单 chunk 与跨 chunk 边界（中心在边界附近）净化；多 chunk 全或不错；`cleared` 计数/无植物/无树/无地面物品生成；重复净化幂等；腐化→净化→再腐化→再净化时间序列在实时与 `catch_up` 重放一致；区块卸载/重载/进程重启/旧档往返后状态一致；旧 archive v1–3 读取回归；新版本/未知事件被拒绝（负例）；`corrupt_area`/怪物死亡腐化既有测试全过。
- **E2（产品数值冻结后）**：正常新档建造/供能/供料净化设施，腐化格逐步减少；断电/缺料/取消/拆除时无免费净化、材料与电力守恒、读档恢复进度；净化后不会凭空长出植物。
- **E3（产品裁决后）**：倍率 0 时无自动传播且不改变已有腐化（死亡污染仍有效）；非 0 时同 seed/同时间增量确定性一致、跨区块/卸载/重启连续、有界预算；模块关闭与倍率 0 的区别符合正式设计。
- 所有证据按实施单记录精确 SHA、命令与结果；本规格不做实测声明。

## 6. 产品待裁决（归档于 #1110/#1114，不阻塞其他领域）

1. 初始腐化分布与默认倍率的权威文本冲突（#1110 17:02 已归档）；自动蔓延默认值、预设倍率与速度、区域/地形/距源/文明压制规则。
2. 连续腐化强度是否做“五阶段/等级”及其阈值/表现；首版是否保持 0/1 直到产品批准（技术建议：保持 0/1，避免无迁移的等级编码）。
3. 净化设施类型、解锁科技、建筑/配方 ID、作用半径/速率/耗材/电力、是否能净化初始/深度腐化；防护/压制/净化三类机制的具体效果与叠加。
4. 前哨识别/安全边界/暴露与防护计算、跨据点补给与运输（属后续多据点/物流设计）；`SHELTER_RADIUS=120` 仅为原型。
5. 内容数值：怪物/区域刷新与腐化强度关系（当前每区域一个候选、无重生为原型）。

## 7. 明确不包含

- 不重写地形生成/区块流送/探索记忆/历史日志/怪物 AI；不提前做完整宏观地理、气候、群系、水系、天气模拟。
- 不建立第二腐化矩阵、分级体系（未批准前）、净化专用账本、前哨独立建筑系统或离屏全图 AI。
- 不在本规格新增未批准的腐化/净化数值或新物品/建筑定义。
