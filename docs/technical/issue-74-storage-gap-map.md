# Issue #74 — MVP-05A 存储垂直切片：代码差距映射

**基线：** `main @ 2480ff7c7a786023893544e2d97be3200519bb99`
**Godot：** `4.7.2.stable.official.ed1daf0bf`
**状态：** 实施前映射。本文只记录现有接口和最小增量边界，不代表功能已实现或已验收。

## 1. 现有接口（已从源码核对）

| 领域 | 实际接口 | 位置 | 对 MVP-05A 的含义 |
| --- | --- | --- | --- |
| 建筑类型 | `BuildingTypes.is_placeable/footprint/interact_tile/build_materials/build_seconds/types_in_category/category/blocks_movement` | `scripts/world/building_types.gd` | 增加 `wood_storage` 定义后，Architect 菜单、放置、预览、材料账单和完工判定自动复用现有路径；容量/接受物品也集中放在此表。 |
| 建筑表现 | `BuildingView._colony_signature()/_draw_building()` | `scripts/world/building_view.gd` | 无贴图类型已有 `MISSING_ART_COLOR` 占位矩形，可直接作为正式美术前的简单占位；不需要新资产管线。 |
| 建筑账本 | `ColonyState.place_blueprint/advance_construction/is_complete/delivered_of/missing_materials/deliver_material/remove_building` | `scripts/world/colony_state.gd` | 存储库存必须挂在稳定 `building_id` 上；`building.delivered` 仍是独立的施工材料归属，守恒公式必须包含它。 |
| 殖民者携带 | `ColonyState.can_accept_cargo/add_cargo/remove_cargo/cargo_of/cargo_total` | 同上 | 唯一携带账本；入库/出库都经它，失败注入复用 `_inject_transfer_fault`。 |
| 地面物品 | `ChunkData.capture_item_group/restore_item_group`、`ChunkStreamer.add/remove/capture/restore_ground_items_at/find_ground_stack` | `scripts/world/chunk_data.gd`、`chunk_streamer.gd` | 已有精确快照回滚；蓝图的 pickup/drop 已经证明 ground ↔ cargo 原子边界。 |
| 搬运工作 | `colony_exploration._haul_candidates()` + `_apply_haul_cycle()` + `_apply_pickup_cycle()` | `scripts/dev/colony_exploration.gd` | 当前只为蓝图生成 pickup/deliver 两类候选。入库是最小扩展：追加 storage deliver/pickup 候选，送达到 commit 再复核容量；蓝图路径保持原样。 |
| 寻路/调度 | `NavigationService`、`WorkScheduler.claim/release/owner_of/rank_candidates/sort_by_path_cost`、`Colonist.command_work_path` | `scripts/world/*`、`scripts/dev/colonist.gd` | Storage 入库与取货继续走同一个调度器与 A*；取货作为玩家直接命令使用同一 `command_work_path` 入口，不新增 scheduler。 |
| 存档 | `ColonyState.serialize/deserialize`（子 schema v5）、`WorldSave` 根 schema v4 | `scripts/world/colony_state.gd`、`world_save.gd` | 只升 ColonyState 子 schema 到 v6；根 v4 不变。v5 旧档加入空 storage 状态，保留 buildings/delivered/cargo/research/food/energy。 |
| GUI | `player_hud.gd` 的 Build 按钮、Architect 菜单、`context_actions_for_target`/`execute_context_action`、HUD 站点文本行 | `scripts/ui/player_hud.gd`、`scripts/world/architect_menu.gd` | 用现有菜单完成存储设施选择/放置；右击存储建筑增加一条最小“取出 1 个木料”动作；容量显示在现有站点文本区。 |

## 2. 差距与最小实现

1. **存储设施类型缺失。** 新增 `wood_storage`：function 类别、1×1 占地、交互格在南侧、原型材料 `wood.log x4`、原型工时 6s。数值集中写在 `BuildingTypes`，明确是原型值。
2. **存储账本缺失。** 在 `ColonyState` 内新增按 `building_id` 索引的整数账本，读写只经 `can_accept_storage/add_storage/remove_storage/storage_*`。v6 序列化为显式有序记录；非法数量、未知物品、未知建筑、蓝图带库存、重复归属一律拒绝加载。
3. **入库缺失。** `_haul_candidates()` 追加 storage 候选；`_apply_haul_cycle()` 按目标类型分派。送达时重新验证完工状态、接受集合、剩余容量；拒绝时殖民者保留 cargo 并释放目标，不丢物。
4. **取出缺失。** 右击存储建筑的最小动作触发两段真实 `command_work_path`：走到设施 → storage→cargo → 走到合法地面格 → cargo→ground。两段都复用现有 cycle 提交点；中途打断时货物继续由 cargo 账本持有。
5. **守恒测试缺失。** 需要覆盖 ground + cargo + storage + building.delivered 的总量；负向测试覆盖容量争用、拒绝物品、无效建筑、目标不可达、故障注入、存档往返、v5 迁移、区块卸载/重载和槽隔离。
6. **GUI 证据缺失。** 现有 haul/cargo 驱动只证施工材料搬运。新增独立 storage driver，在无头模式跑确定性断言，在真实窗口用真实鼠标/键盘完成建造、入库、容量查看和取出并截图。

## 3. 明确不做的改动

- 不新增 `production` 工作类别、`wood.plank`、配方或生产设施。
- 不新增全局库存服务、第二个调度器或 ECS。
- 不修改蓝图材料搬运及 `building.delivered` 语义。
- 不修改 WorldSave 根 schema；不为无美术资产引入新渲染管线。
- 不改写导航、施工、研究、生存需求或存档系统。

## 4. 事务边界决定

- 地面 ↔ cargo：沿用 `capture_item_group/restore_item_group` 的既有边界，不改 ChunkData。
- cargo ↔ storage：storage 是纯整数计数账本，不需要堆 ID。先写源账本、再写目标账本；目标拒绝时立即用源账本的确定性快照恢复。故障注入通过现有 `_inject_transfer_fault` 扩展，不建立通用事务框架。
- 运行时目标 claim 不保存；读档后由 cargo 和 storage 权威账本重建。
