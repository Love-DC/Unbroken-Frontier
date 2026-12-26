# 农业、畜牧与自然资源实施规格

**版本**：v1.0（技术规格；随实现反馈修订）
**基线**：`main` `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26）
**状态**：技术负责人规格草稿，待独立审查与合入；不表示已实现。
**上游已批准设计**：[农业、畜牧与自然资源 v0.1](../../game-design/agriculture-husbandry-and-natural-resources.md)、[自然资源生态循环 v1.0](../../game-design/natural-resource-ecology-v1.md)、[#1122 殖民者完整系统 v0.3（知识/技能章节）](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)、[#1110 全局经济数值基准](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)。
**关联**：[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)（唯一队列）、[#1132](https://github.com/Love-DC/Unbroken-Frontier/pull/1132)（取种认领缺陷）、[#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)（控制器收敛）、[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114)（官方内容与物品）。

本文把已批准方向映射到现有源码、唯一权威状态与可独立运行的接入路径。**未冻结的产品数值只列为待裁决，不写入实现，不作为 Ready 依据。**

## 1. 现状事实（main `3377de5d`）

| 领域 | 现有实现（唯一入口） | 与已批准设计的差距 |
|---|---|---|
| 野生植物 | `godot/scripts/world/plant_ecology.gd`：`PlantTypes` 表 2 个物种（`WILD=1` 产 `plant.material`，`BERRY_BUSH=2` 产 `food.berry`），参数 `max_biomass/mature_biomass/regrow_rate/seed_range/seed_chance` 集中；每格 `plant_type/plant_biomass/plant_flags(FLAG_ROOTS)/plant_updated` + 稀疏历史事件（`HISTORY_GRAZE=1/HARVEST=2/CLEAR=3/CORRUPTION=4/SOW_BERRY=5`） | 无作物类型、生长阶段展示语义只有成熟/未成熟、无肥力/播种日历；`can_sow_berry` 只允许浆果丛且须空、无树、无地表矿、未腐化、适宜地形 |
| 采集/清除 | `prepare_harvest→commit_harvest`（仅物品写成功才扣生物量）、`harvest(..., item_commit)` 原子产出地面堆、`clear_patch` 连根移除、`apply_corruption` 同事务清植物/树 | 采集与物品堆已有原子契约；无作物专用产物/种子产出规则 |
| 树木 | `godot/scripts/world/tree_ecology.gd` + `tree_types.gd`：独立通道、稳定 ID、`GROWTH_MATURE=70`、种源扩散、`prepare_chop→commit_chop`；存档 schema 2 + `tree_cursor` 防止卸载跳片 | 木材循环已有；不在本轮农田/畜牧范围，但共用“腐化无植物、区块持久、历史重放”约束 |
| 野生动物 | `godot/scripts/world/fauna_ecology.gd` + `fauna_types.gd`：仅 `HERBIVORE=1`；稳定 ID（`f` 命名空间 6 段）、性别/年龄/饥饿/体况/繁殖阶段持久；10 秒切片、每 chunk 最多 24 只；`baseline_animals`、`advance`、`_graze` 扣真实植物生物量、成对繁殖 `_birth`、`harvest_wild_game` 捕猎真实个体 | 只有野生繁殖与捕猎；无驯养、归属、圈栏、畜群上限、饲料配送、持续产出（蛋/奶/毛）或屠宰加工链 |
| 农田/播种标记 | `godot/scripts/world/work_settings.gd`（schema 5）：`farm_marks`、`paused_farm_tiles`（`FARM_PAUSE_SOW=1`/`FARM_PAUSE_HARVEST=2`）、`sowing_paused`、`berry_marks`；控制器 `mark_farm_rect`、`_farm_soil_ready`、`_farm_candidates`、`_sow_key="sow:x,y"` | 农田是稀疏格标记，不是区域+作物：**没有作物选择、没有田块作物 ID、没有区域对象**；`sow_berry` 只种浆果；不能播种其他作物、无再播种循环规则 |
| 取种/播种运行路径 | 控制器 `_farm_seed_trip_offer`/`_execute_fetch_seed_and_sow`/`_apply_manual_farm_seed_fetch`/`_apply_seed_fetch_cycle`/`_apply_sow_cycle`；种子即 `food.berry`（从食仓/地面/成熟灌木头取 1 枚转入随身，再在该格 `sow_berry`） | **自动取种在转移成功后 `cancel_work`+`_release_auto`，放弃 `sow:<tile>` 认领**，普通入仓候选会抢走种子（#1132 21:30/22:00 复现，19/20）。这是已定位的认领连续性缺陷 |
| 物品/内容 | `godot/data/builtin_items.json` 仅 10 项；`BuiltinItems`/`ItemTypes`；无种子、饲料、奶/蛋/毛/皮、屠宰产物、肥料 | 畜牧与作物新增物品 ID/数值/图标全部未定义（产品待定） |
| 测试与存档 | 生态：`test_plant_ecology*`、`test_fauna_*`、`test_natural_berry_regrowth` 等；农田：`test_farm_*`、`test_fetch_seed_and_sow_window`、`test_ground_seed_and_sow_window`、`test_ground_seed_reservation_window`、`test_known_farm_and_blueprint_management` 等；`WorldSave` ecology/fauna 标记与旧档校验 | 已有大量真实新档证据；但 #1132 的“取种后被入仓抢走”仍未修复 |

**结论**：现有生态底座（统一植物/动物、稳定身份、原子物品交接、区块持久化、存档拒绝半成品）足以承载农业与畜牧；当前真正缺的是 **农田作物语义**、**取种→播种认领闭合**、**家养动物归属/圈栏/产出** 与对应的数据定义。不要另建第二套植物/动物/物品账本。

## 2. 唯一权威与依赖方向

| 状态 | 唯一所有者 | 写入入口 | 禁止 |
|---|---|---|---|
| 农田/地块工作意图（哪些格是农田、分配什么作物、暂停旗标、作物≤上限） | `WorkSettings`（工作意图与标记；新字段在同一 payload 内做版本迁移） | 控制器只调用 `WorkSettings` 方法；田块标记已由 `mark_farm_rect`/`set_farm_pause` 管理 | 不得把这些意图复制进 `ColonyState` 或 `ChunkData` 当第二账本 |
| 植物/作物个体状态（物种、生物量、根系、阶段、位置） | `ChunkData` 生态通道，经 `PlantEcology` 纯函数与 `ChunkStreamer` 原子包装写入 | 采集/播种/清除/扩散/腐化全部走 `plant_ecology.gd`；地面产物走现有 `add_ground_items_at`/`remove_ground_items_at` | 不得在 `WorkSettings` 或 UI 缓存作物生长；不得新增并行作物表 |
| 动物个体状态（位置、年龄、性别、饥饿、体况、繁殖） | `ChunkData` fauna 通道（`FaunaEcology`，稳定 ID），持久化/迁移沿用 `WorldSave` 校验 | `fauna_ecology.gd` + `chunk_streamer.update_fauna`；捕猎 `harvest_wild_game` | 不得按区域人口数字补充数量；不得为每只动物创建长期 Node/AI |
| 家养归属与圈栏/畜群配置（**待实施**；设计见 §4 A3） | 仍以动物个体记录为生物事实；归属/圈栏/上限为独立“经营意图”记录，引用稳定动物 ID，**不与个体生物状态重复** | 未来 `HusbandryLedger`（或经审查并入 `ColonyState` 新通道）唯一提交；变更须与个体转移同事务/可回滚 | 不得把位置/健康/繁殖复制进归属记录；不得用名称做身份 |
| 实际库存/随身/地面堆 | `ColonyState` + 地面堆（`ChunkData` item stacks）；真实转移由现有 API 原子提交 | 产出/种子/饲料/屠宰只用真实物品转移 | 不得为种子/饲料/产出建虚拟数量或定时补货 |
| 寻路/工作/时间 | 既有 `NavigationService`、`WorkSettings`/`WorkDispatch`/`WorkExecution`、`SimulationClock`（1200 模拟秒/游戏日） | 农业居民工作复用现有工作项（foraging/生产/搬运），不新增调度器 | 不得使用真实秒、Node delta 或离线时间 |

依赖方向：控制器/场景接线 → 领域模块（`WorkSettings`/`PlantEcology`/`FaunaEcology`/未来 `Husbandry...`）→ `ChunkData`/`ColonyState` 账本；领域模块不得导入 UI/控制器/存档驱动，不得读取 Fog 实现（可见性由调用者以参数/结果过滤）。

## 3. 运行时接入路径与切片

每片单独分支/PR；切片之间的状态与存档变化必须独立验证。**“纯模块/数据表”只有在同一路径上安排了真实玩家入口后才有产品价值**，见下表接入列。

| 切片 | 目的/玩家可见结果 | 改动范围（认领时重新扫描开放 PR） | 状态 |
|---|---|---|---|
| **A0 取种→播种认领续接** | 修复 #1132：搬运与播种同开时，自动取种只扣 1 枚真实浆果并完成同格播种；暂停/失效/不可达时释放认领，种子仍是真实携带货（可入仓/可食），不复制 | `godot/scripts/dev/colony_exploration.gd`（`_apply_seed_fetch_cycle`）、`godot/scripts/world/work_dispatch.gd` 或 `work_execution.gd` 一个纯赋值入口、新增定向测试、`tools/check-colony.ps1` 名单一行 | **Ready（另开实现单）**；验收与所有权见 #1132 技术负责人评论；不新增存档字段/不改优先级/不特判搬运 |
| **A1 作物数据与农田作物类型** | 玩家能在农田上选择不同作物，按真实种子播种、生长、收获真实产物；非浆果作物有可配置阶段/成熟/再生/种子产出 | 新数据模块（如 `godot/scripts/world/crop_types.gd` + 内置数据文件，经现有内容注册/校验接入）；文档化的数据字段；纯校验 + 单测；植物层只在作物成为统一植物物种后扩展 `PlantTypes` 表 | **Blocked（产品）**：作物清单、种子/产物物品 ID、生长时间/产量/肥力/是否留种等数值未冻结；不得自行造小麦/食物 ID |
| **A2 农田区域与作物分配/再播** | 玩家框选/扩缩农田、为田块指定作物、缺种明确提示并自动取种配送；收获后按作物规则自动再播/留根再生；批量管理读取权威状态 | `WorkSettings` schema 迁移+方法、控制器现有农田标记/候选入口收口到领域模块、HUD 只读投影、真实新档验收 | **Blocked**：依赖 A1 数据定义；`work_settings.gd` 有 7 个陈旧开放 PR（认领时核对）；不改 `colony_state.gd` |
| **A3 驯养、归属与圈栏** | 玩家标记野生动物→居民携真实食物驯养→成功后归属殖民地→引导入圈栏；圈栏复用建筑围合/门；缺食告警；居民引导不传送 | `fauna_ecology.gd` 扩展个体标记（是否驯化/归属 ID）与行为阶段；新增经营意图账本（归属/圈栏范围/畜群上限）；控制器工作项复用现有工作循环；真实食物消耗走 `remove_cargo`/库存 | **Blocked（产品）**：可驯养物种、消耗食物种类与数量、成功概率/技能影响、驯养耗时、圈栏与引导规则、所有数值未定；需健康/装备/工作系统就绪 |
| **A4 持续产出、屠宰与狩猎** | 真实个体产蛋/奶/毛/肉/皮；屠宰与捕猎输出真实地面物品；狩猎复用战斗/装备与弹药 | 家养产出规则（按需由动物状态驱动，不逐帧）；屠宰经现有物品提交；狩猎复用 `harvest_wild_game` 与未来战斗伤害系统 | **Blocked**：依赖 A1/A3、物品定义、战斗与装备规格；不建独立伤害/掉落系统 |
| **A5 农业/畜牧管理与表现** | 区域/作物/进度/待播/成熟/缺种/预计产出；畜牧名册/数量/年龄性别/健康饥饿/圈栏/繁殖/缺料；批量操作；PC/触屏 | HUD 面板与只读视图模型；不改规则，不写账本 | **Blocked**：依赖 A1–A4 权威查询接口；遵循 [#1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143) 的 HUD 只读边界 |

### 3.1 A0 精确契约（可直接开工，引用 #1132 评论）

在 `_apply_seed_fetch_cycle` 转移成功（`add_cargo` 成功）后，**不**调用 `cancel_work()`/`_release_auto`；保留 `sow:<tile>` 认领与 `_auto_assignments[id]`，把工作阶段从 `sow_fetch` 续为 `sow`（清 `work_building_id`），用现有 `command_work_path` + `_plan_adjacent` 走第二段；播种仍只在 `_apply_sow_cycle` 调用一次 `sow_berry`。释放边界全部复用现有 `_fail_work_target`/`_release_auto`/`_cancel_automatic_sow` 出口。完整取消/存档/验收表见 [#1132 16:35 架构结论](https://github.com/Love-DC/Unbroken-Frontier/pull/1132) 的评论。不新增任务类型、种库、存档字段或优先级修改。

## 4. 接口与数据契约（后续切片）

### 4.1 作物（A1/A2）

拟新增领域数据（字段名在实现单冻结，示例仅说明形状，**无值为批准数值**）：

- `CropTypes` 定义：`id`、`name`、`plant_species`（必须映射到统一 `PlantTypes` 物种 ID，不建第二植被层）、`seed_item`、`harvest_item`、`harvest_count_rule`、`mature_biomass/regrow_policy`（留根再生/收获后回幼苗/需重播）、`suitability`、`stage_seconds`/`grow_rate`、`seed_return`（是否产出可再播种子）、`blocks_other_crops` 等。
- `WorkSettings` 田块记录：`farm_marks` 继续是“哪些格是农田”；新增每格分配作物稳定 ID（或区域+格覆盖，默认从区域继承）；`paused_farm_tiles` 语义不变（仅播种/仅收获/两者）。存档迁移读取旧档时缺省为现有浆果标记语义；未知作物 ID 拒绝解码并明确报错，不静默回退。
- 作物个体仍写 `ChunkData` 植物通道（`plant_type/plant_biomass/plant_flags/plant_updated` + 历史事件）；若需新增“收获后重播/阶段”策略，优先用纯函数由物种定义+现有生物量/时间推导，**不新增每帧计时器或第二进度字段**。若必须新增通道，走 `PlantEcology`/`ChunkData` schema 版本门与旧档迁移，并先经由 #1137 的“进度单位”规则（跨阈值以完成度/阶段为准，阈值仅运行时配置）。

### 4.2 畜牧（A3/A4）

- 个体生物事实继续在 `FaunaEcology` chunk 记录中：扩字段须先定义 `fauna` schema 新版本、旧档缺省（野生/未驯化）、严格解码、区块跨边界迁移保持稳定 ID；禁止改变原字段含义。
- 归属/圈栏记录：`{animal_id, owner_colony_id, pen_zone_id?, permitted?, tamed_at}` 以及圈栏范围/允许物种/畜群上限等**经营意图**。每条动物只允许一个归属；归属记录必须校验对应稳定 ID 存在，若个体死亡则清理/标记历史；个体位置/饥饿/健康不复制到该记录。圈栏空间规则复用现有建筑围合/门派生（`ColonyState.room_at`/建筑类型），不新增第二空间模型。
- 驯养与喂养是居民工作项：消耗真实食物通过现有库存/携带/工作周期提交；失败回滚原货；灌食不传送动物。屠宰/产出只经统一地面物品提交。
- 产出由个体状态驱动，按世界时间/低频事件结算；不得后台为未加载区块的动物逐只运行完整 AI；离屏必要结算按 `FaunaEcology` 既有的确定性切片/按需恢复模式扩展。

## 5. 时钟、性能、取消与存档稳定点

- 全部使用 `SimulationClock.simulation_delta` 与持久 `world_time`（1200 模拟秒/游戏日）；暂停不推进生长/繁殖/驯养/产出；退出游戏不进行离线模拟。不得读取 Node delta 或真实系统时间。
- 植物按格/切片有界更新、动物按每 chunk 切片预算（当前 `SLICE_SECONDS=10`、`MAX_SLICES_PER_TICK=2`）；新增作物/畜牧不得引入每帧全图扫描、每株/每只常驻 Node 或逐格全局查询；需要查询的区域/圈栏保持增量或有界。
- 所有工作取消/暂停/地块删除/路径拒绝/改作物必须释放认领并且**种子/饲料/产出守恒**（携带货仍是真实物品，可入仓/可食，不退还也不复制）。
- 存档：`WorkSettings` 田块/暂停/作物字段随其 schema 版本迁移；植物/动物通道随 `ChunkData`/`WorldSave` 版本门；新增/删除定义时旧档未知道具或物种的拒绝路径要明确。读档不回写玩家槽；失败的解码不得留下半写入状态。回退按切片撤销代码/数据，不反向写旧槽。
- 跨区块：农田/圈栏/动物个体跨边界保持一致；区块卸载/重载/存档重进不重置枯竭、根系、个体身份或归属（沿用 `test_natural_berry_regrowth` 等既有证据口径）。

## 6. 验收（切片级，不要求一次全做）

- **A0**：正常新档、搬运/播种均开启，食仓恰扣 1、`sow_berry` 恰成功 1、种子不被普通入仓抢走；暂停/不可达/失效/命令拒绝时种子仍是真实携带货且可入仓；读档后携带种子可再次形成播种候选；既有搬运、指定播种、`work_execution` 回归不退化。不得用关闭搬运或调优先级替代修复。
- **A1/A2（产品数值冻结后）**：新档采集/获得真实种子→选作物→播种→按模拟时间生长→收获真实产物入仓→按作物规则再播/再生；缺种有明确提示且不会空跑；暂停/取消/拆田/读档恢复后无凭空种子/产物；不同作物不共享错误进度/产出。
- **A3/A4**：真实食物驯养、归属唯一、圈栏引导不传送、缺食告警、按真实个体繁殖与产出/屠宰、资源守恒；区块重载/重启不复制动物/产物；无植物或腐化地块不能作为饲料/繁殖地（沿用生态规则）。
- 现有公共 CI 与精确 SHA 证据由实施单/总控按流程提供；本地静态规格不冒充实测。

## 7. 产品待裁决（已归档，不阻塞其他切片）

1. **作物内容**：首批作物名单（是否小麦等）、种子/产物/物品 ID、生长时间、产量、留种/再生方式、肥力/成熟度数值、哪些可由野生采集获得（#1110/#1114）。
2. **畜牧内容**：可驯养物种、饲料种类与数量、驯养概率/耗时/技能影响、圈栏/圈数/上限、繁殖周期与后代数、奶蛋毛肉皮产出速率与屠宰产出、疾病/健康关联（#1110/#1122）。
3. **农业区域语义**：作物选择是每格、区域默认还是区域+覆盖；批量扩缩行为与旧 `farm_marks` 迁移采用哪种默认（技术建议见 §4.1，产品确认后再进 Ready）。
4. **与知识/技能的关系**：种植/畜牧技能与知识门槛、经验成长（#1122 P1/P3）；在 #1122 阈值未定前不把技能加成写死。

## 8. 明确不包含

- 不以本规格新增第二套植物/动物/物品/工作调度/存档系统；不重写既有 `PlantEcology`/`FaunaEcology` 核心循环。
- 不在本轮实现水肥灌溉、病虫害、季节气候、渔业、复杂育种；不新增未批准的物种或数值。
- 不改变控制器热点文件中除 A0 外的规则分支；后续每条切片须按 #1143 的架构准入列明文件认领、旧路径删除与回归。
