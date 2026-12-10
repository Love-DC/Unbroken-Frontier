# Issue #77 — MVP-05B 木材加工：代码差距映射

**基线：** `main @ c0dacf5c4838b441abddaefabef8f8e48f1cf32c`（PR #75 合并后）
**Godot：** `4.7.2.stable.official.ed1daf0bf`
**状态：** 实施前映射。记录当前接口、需要补的最小增量与明确不做的部分；本文不把计划写成已实现。

## 1. 现有接口（已从源码核对）

| 领域 | 实际接口 | 位置 | 对 MVP-05B 的含义 |
| --- | --- | --- | --- |
| 物品注册 | `ItemTypes.is_valid_id`、`ID_WOOD_LOG`、`MAX_STACK_COUNT`、`CARRY_CAPACITY` | `scripts/world/item_types.gd` | 增加一个稳定 ID `wood.plank`；`is_valid_id` 是 cargo/ground/storage 三处的共同校验点，改一处即可让新物品合法。 |
| 建筑类型 | `BuildingTypes._DEFINITIONS`、`is_storage_type`、`storage_capacity`、`storage_accepted_items`、`types_in_category` | `scripts/world/building_types.gd` | 工坊按现有 `_DEFINITIONS` 增加一条，Architect 菜单、预览、账单、工时、占位表现自动复用；`wood_storage.storage_items` 追加 `wood.plank` 即可允许产出回库。 |
| 建筑表现 | `BuildingView` 的 `MISSING_ART_COLOR` 占位分支 | `scripts/world/building_view.gd` | 没有贴图的类型已画占位矩形，不新增美术资产。 |
| 建筑账本 | `ColonyState.place_blueprint/advance_construction/is_complete/delivered_of/missing_materials/deliver_material/remove_building` | `scripts/world/colony_state.gd` | 工坊订单状态必须挂稳定 `building_id`；`building.delivered` 仍是施工已提交量，守恒公式要含它。 |
| 库存账本 | `can_accept_storage/add_storage/remove_storage/storage_of/storage_total/storage_remaining/storage_accepted_items` | 同上（schema v6） | 取料 `storage→cargo` 与回库 `ground→storage` 都只经这些方法，不新增库存层。 |
| 携带账本 | `can_accept_cargo/add_cargo/remove_cargo/cargo_of/carried_count` | 同上 | 生产投入在 `storage→cargo` 后由既有 cargo 持久化；读档后仍属于该殖民者。 |
| 地面物品 | `ChunkStreamer.add/remove/capture/restore_ground_items_at`、`find_ground_stack` | `scripts/world/chunk_streamer.gd`、`chunk_data.gd` | 产出落到地面后即可被既有 hauling 候选发现；产出提交失败时需要 `restore_ground_items_at` 语义的本地回滚。 |
| 工作类别 | `WorkSettings.KNOWN_JOBS`、`job_priority`、`set_profile_priority`、`_validate_job_list` | `scripts/world/work_settings.gd` | 新增 `production` 只是向 `KNOWN_JOBS` 追加一个 id：缺失的 priority 读作 0，旧 v5 档不会意外开工，payload 形状不变。 |
| 调度 | `WorkScheduler.claim/release/owner_of/is_claimed_by_other/rank_candidates` | `scripts/world/work_scheduler.gd` | 一个工坊一个 key（`produce:<id>`）即可串行化「取料腿 + 生产腿」，不需要第二套预留表。 |
| 工作执行 | `Colonist.command_work_path(tiles, final_pos, goal, kind, work_tile, building_id, tech_id, budget, source)`、`work_kind/work_building_id/work_tech`、`work_cycle_finished` | `scripts/dev/colonist.gd` | 两段式工作已有先例（`retrieve` → `retrieve_drop`）；生产复用同一入口，`work_building_id` 记工坊，取料腿靠 `work_tile` 反查仓库。 |
| 搬运提供者 | `_haul_candidates()`、`_apply_haul_cycle()`、`_apply_storage_deposit_cycle()` | `scripts/dev/colony_exploration.gd` | 产出回库走现有 storage deliver 分支，不需要新物流。 |
| 存档 | `ColonyState.serialize/deserialize`（子 schema v6）、`WorldSave` 根 v4 | `scripts/world/colony_state.gd`、`world_save.gd` | 只把子 schema 升到 v7；根 v4 不变；v6 迁移只补「订单关闭」的生产记录。 |
| GUI | `context_actions_for_target`/`execute_context_action`、`player_hud._sites_text()`、`PlayerText.JOB_ORDER` | `scripts/ui/player_hud.gd`、`scripts/dev/colony_exploration.gd` | 订单开关用现有右键动作；生产进度进现有站点文本区；工作优先级用现有 J 循环（`JOB_ORDER`）即可开启。 |

## 2. 差距与最小实现

1. **物品缺失**：`wood.plank` 不在 `is_valid_id`。→ 增加常量并加入校验。
2. **生产设施缺失**：没有可放置的加工建筑。→ 增加 `wood_workshop`（function、2×1、交互格在南侧、原型材料 `wood.log ×8`、原型工时 10s、`blocks_movement`）。
3. **仓库不接受产出**：`wood_storage.storage_items` 只有 `wood.log`。→ 追加 `wood.plank`，容量仍集中在类型表、数值不变。
4. **配方缺失**：没有配方数据表。→ 新增 `scripts/world/recipe_types.gd`（纯数据，一条 `plank` 配方：1 log → 1 plank，原型 4s，无电力依赖），数值集中且标注为原型。
5. **工作类别缺失**：`KNOWN_JOBS` 没有 `production`。→ 追加；旧档缺失即 0（关闭）。
6. **订单状态无归属**：没有任何建筑级订单字段。→ `ColonyState` v7 新增按 `building_id` 的 `production` 记录（`enabled` + `progress`），严格解码；v6→v7 迁移只补 `enabled=false`。
7. **生产工作流缺失**：没有取料/生产候选。→ `_production_candidates()` 产出两类候选（取料腿 `produce_fetch`、生产腿 `produce`），两者共用 `produce:<id>` claim，保证同一工坊同时只有一个工作者。
8. **原子产出缺失**：没有 cargo→ground 的生产提交。→ 在 `_apply_production_cycle` 内按「扣 cargo → 落地面 → 重置进度」顺序提交，任一步失败按相反顺序恢复；故障注入复用 `_inject_transfer_fault`。
9. **测试与证据缺失**：→ 新增 `production_driver.gd` + `production_test.tscn`，覆盖 Issue #77 列出的全部用例，并跑既有 storage/cargo/haul/build/persistence/GUI 回归。

## 3. 明确不做的改动

- 不做木板的真实玩法消费者（建造/科技/其他配方），那是父 Issue #55 的后续切片。
- 不做多配方、生产队列、批量编辑、电力/燃料、自动化或工厂框架。
- 不改 `wood_wall` / `wood_door` 材料需求，不改旧蓝图迁移。
- 不把 `wood_floor` 改成地形覆盖。
- 不新增平行库存、第二套调度器、ECS 或通用事务框架。
- 不改 WorldSave 根 schema；不新增美术资产。

## 4. 事务与持久化边界

- `storage → cargo`：先扣 storage，再写 cargo；cargo 拒绝时用已知数量回填 storage（与 MVP-05A 的取出腿同构）。
- `cargo → ground`：先扣 cargo，再 `add_ground_items_at`；地面拒绝时把输入放回 cargo，进度停在完成点，下次重试幂等，不会重复产出。
- 订单与已提交生产进度写入 ColonyState；工作者 claim、未完成的工人工作周期、以及尚未转出 storage 的投入预留都是运行时状态，不存档，读档后按订单与库存重建。
- 已经转到 cargo 的投入属于该殖民者，读档后仍可从 cargo 继续生产或由玩家放下，不复制、不删除。

## 5. 守恒口径

`地面 + cargo + storage + building.delivered` 在搬运、取料、入库前后不变；唯一允许的转换是显式生产：`-input` 从 cargo 扣除的同时 `+output` 落在地面，且两者成对提交。

## 6. 实施结果对照（落地后回填）

| 差距项 | 落地位置 | 验收断言 |
| --- | --- | --- |
| 1 物品 | `item_types.gd` `ID_WOOD_PLANK` | `plank_is_a_real_item_id`、`plank_id_is_stable` |
| 2 设施 | `building_types.gd` `TYPE_WOOD_WORKSHOP` | `workshop_is_placeable`、`workshop_is_function_category`、`workshop_blocks_movement`、`workshop_bill_is_logs_only` |
| 3 仓库接受集合 | `wood_storage.storage_items = ["wood.log", "wood.plank"]` | `storage_still_accepts_log_and_plank`、`storage_capacity_unchanged` |
| 4 配方 | `recipe_types.gd`（`RECIPE_PLANK`，4.0s） | `recipe_is_known`、`recipe_input_is_one_log`、`recipe_output_is_one_plank`、`recipe_has_a_prototype_duration` |
| 5 工作类别 | `work_settings.gd` `JOB_PRODUCTION` | `production_is_a_known_job`、`legacy_v5_production_is_zero` |
| 6 订单归属 | `colony_state.gd` schema 7 `_production` | `ledger_*` 21 条 + `v7_*` 16 条 + `v6_*` 5 条 |
| 7 工作流 | `colony_exploration.gd` `_production_candidates` / `_work_candidates` / `_dispatch_pass` / `_assign_work` | `loop_*` 16 条、`contention_*` 7 条 |
| 8 原子产出 | `_apply_production_cycle` + `_add_ground_items` | `fault_*` 14 条 |
| 9 测试与证据 | `production_driver.gd`、`production_test.tscn`、`evidence/issue-77-local-acceptance/` | 138/138 + GUI 27/27 ×2 + 跨进程 3/3 & 7/7 |

与上面 §3「明确不做」保持一致：没有新增多配方、电力、队列、平行库存或第二套调度器；`WorldSave` 根 schema 未改，没有新增美术资产。
