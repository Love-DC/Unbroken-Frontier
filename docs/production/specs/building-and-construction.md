# SDD-03：建筑与施工（现状对齐版）

**版本：v0.2（2026-12-26）**  
**状态：** 现状对齐规格。本版按 `main` `3377de5d` 源码重写，取代 v0.1 中已过时的“MVP-02C-A 即时免费放置”“建筑记录无进度/材料/耐久”“推荐 `Planned → WaitingForMaterials → ReadyToBuild → UnderConstruction → Completed` 五态”“每个施工周期原子扣料”等陈述；v0.1 的接受规则只要仍与已批准产品规则一致即继续有效，未实现的已批准规则在第 8 节列出并归独立规格，不在此处冒充现状。  
**产品依据：** [建筑与施工 v0.1](../../game-design/building-and-construction.md)（已批准）、[科技与工业/能源 v0.1](../../game-design/technology-industry-and-energy.md)（已批准）、[官方基础内容 v0.1](../../game-design/official-foundation-content.md)（已批准）；[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114) 06:15（石工台/多输入裁决）、07:17（屋顶专项方向）、07:20（建筑与空间经营 v0.2 已批准）。  
**依赖：** SDD-01 殖民者与工作执行、SDD-02 资源与物品实体、SDD-08 研究与长期进程、SDD-09 导航与寻路；存档进度单位见 [工作进度与时长变更存档契约](work-progress-and-duration-contract.md)（D2 将 `progress` 存档语义从秒切为 ppm，运行时内存/API 不变）。  
**关联索引：** [SDD 总索引](../SDD-INDEX.md)

---

## 1. 范围与一句话现状

建筑循环已经落地为**两态蓝图/完工 + 清单送达 + 施工进度 + 独立房间/屋顶/地板派生 + 墙耐久/维修**，由 `ColonyState` 作为唯一状态所有者、`BuildingTypes` 作为类型规则表、`colony_exploration.gd` 作为输入/调度/时间协调者：

`选择类型 → can_place 校验（含地形/可达/交互格/科技）→ place_blueprint 创建蓝图 → 殖民者送达材料（deliver_material）→ 清单齐备后施工累计（advance_construction）→ 到线置 complete → 功能生效 → 拆除/损坏/维修`。

“即时免费放置”仅保留为 `place_building()` 的测试/原型/`prototype_free` 入口，不是玩法路径。

## 2. 数据模型与所有权

### 2.1 类型规则：`BuildingTypes`（`godot/scripts/world/building_types.gd`，27 个类型）

- 内置类型：`research_bench`、`wood_bed`、`wood_door`、`reinforced_door`、`wood_roof`、`thatch_roof`、`wood_floor`、`woven_fence`、`wood_wall`、`reinforced_wall`、`wood_chair`、`wood_table`、`wood_cookstove`、`wood_food_bin`、`wood_storage`、`wood_storehouse`、`wood_workshop`、`copper_sawbench`、`mineral_depot`、`iron_smelter`、`reinforced_storehouse`、`basic_generator`、`power_conduit`、`copper_isolator`、`copper_work_lamp`、`underground_scanner`、`deep_driller`。
- 每类型字段：`footprint`、`interact_offset`、`unlock`（科技 ID，查询为 `required_tech(type_id)`）、`stage`、`category`（structure/function）、`blocks_movement`、`materials`（建造清单）、`build_seconds`（施工阈值，模拟秒）、可选 `structure_hp`/`repair`/`production_recipe`/`plank_reserve`/`storage_capacity`/`storage_items`/`power_supply`/`power_demand`/`conduit`/`circuit_isolator`/`prototype_free`/`room_boundary`/`blocks_wildlife`/`door`/`visual_template`/`interaction_marker`。
- 关键只读查询：`is_known`、`is_placeable`、`is_reserved`、`footprint`/`footprint_cells`/`interact_tile`、`build_materials`、`build_seconds`、`required_tech`/`types_unlocked_by`、`is_production_type`、`storage_capacity`/`storage_accepted_items`、`is_room_boundary`、`is_door`、`is_roof`、`repair_profile`、`structure_max_health`、`is_power_*`/`power_*`。
- `_DEFINITIONS` 是动态合并 getter：在静态表上合并 `ActiveContent.recipes`/`plants`/`buildings` 产生的工坊/仓储变体；规则表不持有殖民地状态。
- 当前科技前置（`unlock` 非空）：`reinforced_door`、`deep_driller` → `deep_drilling`；`copper_sawbench`、`copper_isolator`、`copper_work_lamp`、`underground_scanner` → `ground_penetrating_scanner`。其余类型无科技前置。

### 2.2 账本：`ColonyState`（`godot/scripts/world/colony_state.gd`）

唯一状态所有者。建筑记录（`_buildings[id]`）：

```text
{id, type, x, y, state: "blueprint" | "complete", delivered: {item_id: int}, progress: float(模拟秒),
 可选：blueprint_auto_dispatch_paused, power_disabled, power_priority, wildlife_door_open,
       pantry_meals_only, pantry_intake_paused, wood_intake_mode, output_reserve,
       meal_reserve, meal_reserve_recipe, preferred_bed_owner}
```

- `delivered` 为每种清单物品的累计接受量（≤ 清单需求，键集合必须等于清单）；不存在“每周期消耗”字段；施工不扣 `delivered`。
- `progress` 为已累计模拟秒，`advance_construction` 只累计到 `build_seconds(type)`；当前 schema 10 直接写秒；按 #1137 D2 后存档改为 ppm 完成度（本规格不改变运行时单位）。
- 派生索引不入存档：`_occupied`（所有建筑含蓝图占地）、`_floors`（`wood_floor` 层）、`_roofs`（`is_roof` 类型层，`wood_roof`/`thatch_roof`）、`_room_benefit_cache`（舒适度/遮蔽缓存）。读档时由 `_buildings` 重建。
- 生产订单账本 `_production[building_id]`（`enabled`、`progress` 秒、可选 `remaining` 1..4、`recipe`）随建筑存在而存在；建筑拆除时订单状态一并丢弃（在途输入在殖民者货物账本中，不销毁物品）。
- 耐久/摧毁：`FrontierThreats` 的 `_damage` 记录受损建筑当前 HP（缺省=`structure_max_health(type)`），随 `frontier_threats` 存档；`remove_building` 时 `forget_structure`。
- `MAX_BUILDINGS = 4096`；`MAX_ROOM_CELLS = 256`；`STATE_BLUEPRINT="blueprint"`、`STATE_COMPLETE="complete"`。

### 2.3 控制器（`colony_exploration.gd`）的职责

只做**输入 → 命令 → 调度 → 时间推进 → 显示投影**：建筑菜单/光标/拖动/连续墙/批量取消、`_apply_construction_cycle` 等工作周期调用账本 API、`_cancel_supplied_blueprint`/`demolish_building` 的退料编排（先落地面再删记录，失败回滚地面）、`_bedroom_last_roof`/`_roof_repair_offer`/手修墙执行等 UI 编排。**不得**直接改 `_buildings` 记录或复制进度/材料规则；当前核对未发现控制器直写私有账本（建筑/仓储/工作均经 `ColonyState`/领域模块 API），若后续出现绕过实现应归入[控制器依赖专项 #1143](https://github.com/Love-DC/Unbroken-Frontier/issues/1143)。

## 3. 放置、规划与取消

### 3.1 放置门（`can_place(type_id, origin, remembered_terrain=Callable())` → `{ok, error}`）

只读、无副作用；预览与真实提交共用 `_can_place_with_entries`。顺序：

1. 失视记忆规划（`remembered_terrain` 可调用）：屋顶与 `prototype_free` 建筑禁止凭记忆放置；记忆模式仍检查记忆地形（未知/海洋/越界）但跳过现场可达/交互格检查（到现场后由 `recheck_blueprint_site` 复核）。
2. `is_reserved(type_id)` 拒绝（预留后续阶段类型）；`is_placeable` 未知/不可放置拒绝；新建规划（非就地复检）且建筑数 ≥ 4096 拒绝。
3. 科技前置：`required_tech(type_id) != ""` 且未解锁 → 拒绝 `building type '…' requires research '…'`。
4. 占地越界（int32 坐标，防回绕）与逐格检查：
   - 屋顶：该格已有其他屋顶蓝图/建筑拒绝；必须处于封闭房间（`room_at(tile).enclosed`，或同一屋顶预览的连通 memo）否则 `Build a closed room before roofing`。
   - 地板层：已有其他地板/蓝图拒绝；未完工地板不可再叠放非共享家具（共享类型：`wood_bed`、`wood_chair`、`power_conduit`）。
   - 占用层：已有其他建筑拒绝；例外：`wood_floor` 可与上述共享家具同格，或共享家具可放在已有 `wood_floor` 上。
   - 阻挡移动类型：不得覆盖任何已有（含蓝图）建筑的占地外交互格 `building_interact_tile`。
5. 地形：逐占地格经 placement provider 检查；数据不可用拒绝；世界边界拒绝；`TERRAIN_OCEAN`/`REASON_OCEAN` 拒绝；**腐化地块不构成放置禁令**（`can_place` 不读腐化）。
6. 现场可达：`_construction_access(type_id, origin)` 用占地外 8 邻域（含对角）找至少一个“可站立且未被阻挡移动蓝图占去”的格；只代表局部可用，不承诺全局路径。
7. 交互格：交互格在占地内（墙/门）无需检查；在占地外时需 `_site_tile_usable(interact)`。

### 3.2 创建与取消

- `place_blueprint(type_id, origin, remembered_terrain)`：再跑 `can_place` 后创建 `state=blueprint`、`delivered` 逐清单物品置 0、`progress=0.0`，同步 `_init_storage`/`_init_production`/占地索引/事件；返回 `{ok, id, error}`。控制器 `_confirm_pointer_blueprint`、`place_blueprint_at`/`place_blueprint_at_cursor` 只做输入与预览签名转发。
- `place_building(type_id, origin)`：即时完工入口（测试、`prototype_free`、旧回归）；`power_conduit` 的 `build_seconds=0.0` 且 `prototype_free=true`。
- 取消/拆除：`remove_building(id, destroyed=false)` 在非摧毁拆除时若仓储非空（`storage_total > 0`）**拒绝**（没有物品落地路径，不发明拆除经济）；摧毁（`destroyed=true`）连同内容丢失。控制器对已供料蓝图先写地面退款再 `remove_building`，落盘失败回滚地面；白给或吞物均不允许。研究进度与地下发现不因拆研究台/扫描仪回退。

## 4. 材料与施工

- **材料送达**：`deliver_material(building_id, item, count)` 校验存在、非完工、`count > 0`、在清单内；接受 `min(count, 剩余需求)`，返回 `{ok, accepted, error}`；未接受部分留在交付者货物中（“accepted, not consumed”）；不要求一次交齐。
- **施工门**：`advance_construction(building_id, seconds)` 先判类型/完工（完工直接 `ok=true, completed=false`、progress=阈值）、`seconds` 有限非负、`is_supplied`（清单每种物品 `delivered ≥ 需求`）；**未满料拒绝** `building '…' is still missing materials`；满料后累加 `progress`，`progress + ε < required` 则写回并返回未完成；否则 clamp 到 `required`、置 `state="complete"`、清 `blueprint_auto_dispatch_paused`/`_preferred_construction_site`、`is_power_isolator` 置 `power_disabled=true`，`_invalidate_room_benefits`，发 `building_changed`。暂停由调用方传 `seconds=0` 或不调用自然实现；时间仅来自 `SimulationClock` 的模拟秒。
- **只读观察**：`construction_fraction`（完工 1.0；未知 0.0；`required<=0` 返回 1.0）、`building_state`/`is_complete`、`building_missing_materials`/`building_delivered_materials`/`building_bill`、`is_supplied`。
- **未完工建筑不提供任何功能**：`building_working_at` 仅对完工建筑返回；科研台、工坊、仓储、发电/电网等均要求 `state == complete`（`enabled` 订单还须完工建筑）。
- 控制器工作周期（`_apply_construction_cycle` 等）负责把真实到达现场、持有/送达材料的殖民者工作时间转成 `advance_construction` 调用与送达动作；账本不自行跳时。
- 阈值：`build_seconds` 当前**不乘** `ActiveContent.work_time_factor`；数值是否调整归 #1110 后续数据切片，且须在 #1137 D2 schema 切换合入之后。

## 5. 房间、屋顶、地板与舒适度（已实现派生层）

房间不是第二份存档地图，而是对完工边界/屋顶/地板的即时派生查询：

- **边界**：`_room_boundary(tile)` = 该格有 `state == complete` 且 `BuildingTypes.is_room_boundary(type)` 的建筑（当前 `wood_door`、`reinforced_door`、`wood_wall`、`reinforced_wall`）；未完工蓝图/施工中墙门**不**隔断房间。家具不分割房间。
- **`room_at(tile, include_doorless_cells=false, include_roof_gap=false)`**：从 `tile` 四邻 BFS，遇边界停止（门不进入区域但计数）；区域超过 256 格或触及世界坐标边界 → `{enclosed:false, reason:"open_or_large"}`；起点本身是边界 → `{enclosed:false, reason:"boundary"}`。返回 `enclosed, role（mixed/bedroom/kitchen/storage/dining/general/empty，仅描述）/area/floor_count/roof_count/sheltered(roof_count==area)/beds/stoves/storage/dining_seats/doors`；`include_doorless_cells` 且无门时附 `closed_cells`；`include_roof_gap` 且恰缺一格屋顶时附 `last_roof_gap`。屋顶放置校验与屋顶补位 UI 依赖此查询，另 `preview_buildable_roof_tiles`/`preview_buildable_wall_tiles`/`preview_buildable_floor_tiles` 为只读批量预览。
- **舒适度缓存**：`bed_room_comfort(id)`：完工 `wood_bed` 所在房间 `sheltered` → 全地板 `FLOORED(2)`、否则 `SHELTERED(1)`、否则 `EXPOSED(0)`。`research_bench_is_sheltered(id)`：完工科研台，其 `building_interact_tile` 有完工屋顶，且该格 `room_at().sheltered` 且 `doors > 0`。
- **失效规则**：`_invalidate_room_benefits(type_id,id)`：边界类/屋顶/地板变动清空全部缓存；`wood_bed` 仅清该 id；`research_bench` 仅清 `"research:"+id`。缓存不入存档，读档后按需重建。
- 屋顶/地板层与占用层是独立地图层；`floor_can_share_furniture_type` 允许 `wood_bed`/`wood_chair`/`power_conduit` 与（未完工）地板同格。房间/遮蔽目前只影响床恢复与研究台研究速度（`ResearchTree.SHELTERED_BENCH_FACTOR=1.25`，由 `_apply_research_cycle` 乘算）。

## 6. 耐久、损坏与维修

- `structure_max_health(type)`：有 `structure_hp` 用定义值（`wood_wall=120`、`reinforced_wall=180`、`reinforced_door=160` 等），否则 `DEFAULT_STRUCTURE_HP=80`；`FrontierThreats` 按建筑 id 记录扣血。
- `damage_building(id, amount)` → 扣至 ≥0 并返回 `{hp, destroyed}`；HP 归 0 时 `remove_building(id, true)` 释放占地、删仓储/生产/威胁记录（摧毁连同内容丢失）。
- `repair_wall_from_cargo(id, resident, expected_cargo, expected_type)`：唯一维修入口（手修墙/其他可修建筑）；要求类型匹配、完工、居民存活、`repair_profile` 非空、需要时生产已停、`0 < hp < max`、居民手持 `cargo_id` 与物品匹配 → 先唯一一次 `remove_cargo(1)` 再 `repair_structure` 至多 `profile.max_hp`；不满足任一门槛返回 0 且不消耗。当前维修资料：`REPAIR_WOODEN_WALL={"item":"wood.log","seconds":2.0,"max_hp":60}`。维修工时累计在控制器，秒数规则属控制器编排。

## 7. 持久化与不变量（schema 10；D2 后按 #1137）

- `serialize()` 写入：`buildings`（按 id 排序；`id,type,x,y,state,delivered` 键排序、`progress`、按条件省略默认 false 的旗标与预留/膳食/床主字段）、`production.entries`（每生产建筑一行；`[enabled, progress]`、有 `remaining` 时 3 列、含 `alternate recipe` 时 4 列）与 `storage.entries` 等独立账本；`_floors/_roofs/_room_benefit_cache` 不写。
- 解码校验（`_reject` 首错全拒）：数组与行数上限、类型已注册、坐标/占地、id 唯一、`state` 枚举、`delivered` 键 ∈ 清单且整数 ≤ 需求、清单键齐全；`progress` 有限、非负、≤ `MAX_PROGRESS_SECONDS`（1e9）且 ≤ `required + ε`；`complete` 须满料且 `progress + ε ≥ required`；`blueprint` 满料时 `progress + ε < required`（`required <= 0` 除外）；`blueprint_auto_dispatch_paused` 仅蓝图；`power_*` 仅完工且类型允许；`wood_intake_mode` 枚举；`meal_reserve_recipe` 仅合规膳食；`preferred_bed_owner` 合法居民；生产行建筑存在、类型为生产类、`pair.size ∈ {2,3,4}`、布尔 `order flag`、`remaining 1..4` 仅完工、`enabled` 须建筑完工、`required > 0`、`alternate recipe` 须 `is_alternate_for`、`meal_reserve` 无有限批次等。
- 读档后由记录重建占地/楼层/屋顶索引；建筑不能因区块卸载/加载被重复放置或变为免费完工。schema 版本以 `payload_version > SCHEMA_VERSION` 显式拒绝，旧档迁移由版本分段与迁移测试保证。新增字段必须带版本门控与解码校验。
- #1137 D2 合入后：三域 `progress` 存档改为整数 ppm（`0..1_000_000`，`complete` 恒 `1_000_000`、蓝图恒 ≤ `999_999`），不变量与旧档四类钳制见该契约；在那之前本文件描述的“秒”口径仍有效。

## 8. 已批准但未实现（对照与归属，不计入现状）

| 已批准规则（来源） | 现状 | 归属 / 切片 |
|---|---|---|
| 屋顶为真实环境覆盖；默认隐藏屋顶主体，另提供完整外观与半透明覆盖检查，显示不改变迷雾/实际状态（#1114 07:17） | 仅已建屋顶数据与房间 `roof_count/sheltered`，无显示模式切换 | 建筑空间经营规格（`building-space-rooms-and-roofs.md`），显示层切片 |
| 封闭房间自动生成屋顶施工意图，居民经现有建造事务完成（#1114 07:17） | 玩家手动放置屋顶蓝图并通过 `can_place` 校验 | 同上，自动意图切片（只生成蓝图，复用本账本事务） |
| 屋顶支撑距离候选 6 格、墙/柱支撑、失撑提示后坍塌（#1114 07:17） | 无支撑模型 | 同上，需产品冻结数值后另行准入 |
| 透明屋顶 1 玻璃+1 铁锭（后期候选）；首批屋顶 1 原木/300LU、标准 2 木板/900LU（#1114 07:17 候选） | 现有 `wood_roof`=1 原木/3 s、`thatch_roof`=4 植物材料/3 s | 保留已验证成本；数值调整归 #1110 后续切片，不得在 #1137 D2 前改 |
| 建造/移除/禁止屋顶区域，手动规则优先，开放庭院保留（#1114 07:17） | 无区域规则 | 同上 |
| 石工台/石材加工与多输入生产机制（#1114 06:15） | 无石工台/石块；当前 `RecipeTypes` 强制单输入单输出 | 独立生产规格切片；原石链的正式 ID/来源仍待产品裁决（已归档 #1114） |
| 储藏室容量/温控腐败/公共卫生/空间评价等（#1114 07:20） | 仓储容量已有按类型定义；其余未实现 | 建筑空间/生态/生存各规格，候选数值未冻结 |

## 9. 验收（现状回归基准）

1. `can_place` 对重叠、海洋/世界边界、未知/预留类型、未解锁科技、无可用 8 邻施工格、交互格被堵给出对应错误；腐化格不因此拒绝；预览不改变状态。
2. 蓝图创建后不提供任何功能；材料部分送达只增加 `delivered`，不扣物品、不推进度；满料前 `advance_construction` 拒绝。
3. 满料后累计模拟秒，暂停/不调用即不推进；到线同一调用置完成、暴露功能、失效房间缓存并通知变更；完工建筑再次调用不重复结算。
4. 取消/拆除遵循退料与拒绝规则，不复制/吞掉物品；摧毁释放占地并清理生产/威胁/仓储。
5. 房间派生：未完工墙不隔断；门计入口；超 256 格/边界为 `open_or_large`；屋顶需封闭房间；`bed_room_comfort` 与 `research_bench_is_sheltered` 的 sheltered/doors 规则及缓存失效（改屋顶/墙/地板/家具后更新）正确。
6. 维修只在门槛全满足时扣 1 件对应材料并回复至多 `max_hp`、不超过上限；失败不消耗。
7. 存读往返：建筑/蓝图层、`delivered`、进度、旗标、仓储、生产行、耐久一致；损坏 ID/类型/满料/进度不变量冲突被拒绝；现有 schema 10 旧档读入行为不变。
8. 回归命令（在 worktree 运行）：`tools/uf.ps1 -Task Core|Food`；已知基线 `industrial_survival` 的过期断言（#1135）与本文件无关。本轮未运行 Godot/测试/CI，仅静态核对源码。

## 10. 明确不包含

- 屋顶/房间的自动施工、支撑结构、透明屋顶、显示模式（见第 8 节与建筑空间经营规格）；
- 通用物流/存储调度、道路网络、自动城市规划（归 SDD-04/物流规格）；
- 战斗 AI/防御塔（归 SDD-06）；独立自治多殖民地；
- 未由配方/科技规格定义的物品与配方；
- 修改任何既有数值或阈值（归 #1110 数据切片，且受 #1137 顺序门约束）。
