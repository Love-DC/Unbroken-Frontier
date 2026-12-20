# 从分工到重进，先让玩家看懂谁能做完一单

[里程碑 #103](https://github.com/Love-DC/Unbroken-Frontier/issues/103) · [本次任务 #748](https://github.com/Love-DC/Unbroken-Frontier/issues/748) · 核对基线 `main@fce162a4`

工人已经拿了一份铁矿，仓里还有一份，熔炉却说缺料。此时玩家最合理的反应是再派人挖矿，实际上恢复原单就够了。这类错误会让玩家怀疑分工、仓储和生产指令有没有生效。第一步是让面板和派工按同一条规则计算原料缺口。每次选一条能复现的玩家操作，删掉重复判定，保留已经跑通的操作和结果。

## 一次开局经过哪些代码

下表省略文件名的函数都位于 [ColonyExploration](../../godot/scripts/dev/colony_exploration.gd)。场景仍负责输入、时钟、可见性和执行命令。把可独立验证的判断放进同一项目的游戏规则模块，先从生产用料开始。

| 玩家动作 | 真实调用和状态变化 | 应保留的边界 |
|---|---|---|
| 给两人分配工作，调整一项优先级 | [PlayerHUD](../../godot/scripts/ui/player_hud.gd) 调用 `assign_work_profile` 和 `set_work_profile_priority`。[WorkSettings](../../godot/scripts/world/work_settings.gd) 按稳定居民 ID 保存身份与工种，0 禁用，1 到 4 表示优先级。`_enforce_profile_policy` 处理已接的工作。 | 保留批量分配、同身份共享设置和单独点名。关掉生产不能靠身上有矿绕过。 |
| 标记树木或采集点，等人搬回仓库 | `_advance_simulation` 推进居民与 `_tick_work`。`_work_candidates` 产生目标，[WorkScheduler](../../godot/scripts/world/work_scheduler.gd) 先按工种排序，同优先级再比较实测路径。`_probe_candidate`、`_plan_dispatch_fetch` 受每人 6 次、普通派工每轮 12 次预算限制。`_assign_work` 先认领，发令失败则释放。 | 保留可见性、可达性、预算和公平轮转。采集、伐木分别由 `_apply_forage_cycle`、`_apply_chopping_cycle` 结算。地面堆、居民随身货和仓储分别记录实物，`_apply_pickup_cycle`、`_apply_haul_cycle`、`_apply_storage_deposit_cycle` 负责转移。 |
| 开一批木板或铁锭，暂停再恢复 | [RecipeTypes](../../godot/scripts/world/recipe_types.gd) 给出本批物品和数量。`_production_candidates` 选择持料者，`_crate_ownership`、`_free_stock`、`_production_stock_offer` 处理仓库归属、预留和分仓。`_apply_production_fetch_cycle` 和 `_continue_production_trip` 补齐缺口。 | 保留 #769 的同优先级续做、#779 的路线恢复和 #805 的来源失效处理。`_apply_production_cycle` 按 #765 先记录产出格原状，写产物，再扣随身原料。扣料失败恢复原格，成功才结算订单。 |
| 观察居民吃饭、睡觉和恢复 | `_tick_work` 依次处理体力、饥饿和认领校正，到派工时先 `_dispatch_food` 再 `_dispatch_pass`。[FoodConfig](../../godot/scripts/world/food_config.gd) 排列食物。`_begin_dining_trip`、`_apply_eat_cycle` 和 `_apply_stored_food_cycle` 进入实际取食流程。 | [ColonyState](../../godot/scripts/world/colony_state.gd) 负责 `eat_food` 与 `advance_energy`。保留 `_evaluate_rest`、`_try_walk_to_bed` 与 `_live_bed_recovery` 对床位、到达和房间条件的检查。 |
| 缺粮时抢收，遇袭时留人驻守 | `_tick_food_state` 在普通派工前释放需要进食者的普通自动任务。`_try_emergency_forage` 检查可见且安全的应急来源。植物和动物推进后，[FrontierThreatRuntime](../../godot/scripts/world/frontier_threat_runtime.gd) 更新威胁，`_tick_combat_orders` 处理驻守和撤退。 | 保留 #777 的两种驻守与 #788 的室内避难。普通派工排除这批人。守卫身上的物资仍属于本人，查看工坊不能取消安全命令。 |
| 保存、退出进程，再打开同一局 | `save_slot` 和 `_commit_session` 经 [WorldSave](../../godot/scripts/world/world_save.gd) 写入世界、居民、库存和工作设置。`load_slot` 在独立会话读取，`_preflight_loaded_scene` 通过后切换。`_reset_runtime_work_state` 清除瞬时任务，`_begin_actor_location_restore` 恢复位置。 | 保存原料、批次、开关和分工。重进后按现场重建候选与认领，不复用旧路、战术命令、临时预留或 HUD 文案。失败时保留原档。 |

## 物品与模块边界

[内置物品 JSON](../../godot/data/builtin_items.json) 经 [BuiltinItems](../../godot/scripts/rules/builtin_items.gd) 和 [ItemDefinition](../../godot/scripts/rules/item_definition.gd) 校验，重复 ID 直接报错。[ActiveContent](../../godot/scripts/rules/active_content.gd) 在切换世界时把当前启用的定义合入统一表。显示名、营养和配方引用使用当前记录及 [ItemTypes](../../godot/scripts/world/item_types.gd) 的查询。食用顺序、仓库接收条件和配方用途各自表达玩法规则，不能另建物品白名单。禁止旧表回退、旧 ID 别名和双读。

UF 持有世界、派工、物品、生态、存档和测试。MIRA 无须依赖这些模块。保留现有 Godot 场景和模拟时钟，按下面的玩家问题拆出小函数。删掉已有替代的判断后再考虑下一处，目录迁移不单独立项。

## 接下来三个独立 PR

### 1. 读档后看懂半批原料能否续做，本次交付

在 [分仓生产用例](../../godot/scripts/dev/test_production_split_stock.gd) 中，两份铁矿分存两仓，取第一份后暂停，存档并在新进程加载。启用原来的一件订单，工人未出发时，原来的 `_production_holder_of` 只承认整批随身货，报告还要求仓里有完整两份。派工却能用手里一份继续取另一份，最后冶炼成功。在 `fce162a4` 运行增强用例，原实现读档组为 9/11，恢复原单及解除驻守后都错误地提示缺料。此切片为 11/11。

- **替换**　删除只找整批的函数和候选循环里的第二套判断。[ProductionInput.choose_carrier](../../godot/scripts/world/production_input.gd) 返回同一个人的 ID 与缺口。先选能交整批的人，否则选单人持有量最大者，同量沿用传入顺序。停用生产、已在另一生产任务的货物不能参加。普通派工和报告共用驻守检查。查看报告不会清除避难状态。已失效的避难指令由派工清理，在清理前仍将该居民排除在供料人选之外。
- **保留**　实际取料、供电、暂停、制作中等状态优先。可用仓货只与缺口比较，仓内实有数不加随身货，可用数仍按一批封顶。候选生成继续限制同一份半批在一轮内只给一台工坊续做。报告只回答数量是否足够，不承诺路线可走或工人立即到岗。
- **验收**　暂停和重进后仍有一份随身、一份在仓，订单余一，无旧认领。恢复时显示等人，驻守或禁用生产时显示缺料，解除后可续取，取料中显示当前工人。两人各一份不能相加，第二台工坊不能借用第一台的货。查看报告不改变路径计数、认领和库存。最终铁矿归零，产出一件铁锭，原单停止。
- **回退**　单独撤销该提交。没有新增存档字段，旧行为会再次误报。用户已经完成的订单和物资变动不会因回退代码而自动撤销。

### 2. 用真实库存判断是否需要抢收或做饭

[PlayerText.stored_food_summary](../../godot/scripts/ui/player_text.gd) 把仓库总览写死为餐食与浆果两项。`FoodConfig.pantry_order` 却能让居民吃当前世界的其他食物。用 [可食用作物样例](../creators/edible-crops/garden.tableleaf.json) 和 [窗口用例](../../godot/scripts/dev/test_edible_crop_window.gd) 只留一份作物，仓库总览显示两项为零，居民随后取走作物并恢复饱食。玩家面对短缺时可能白派人去冒险。

- **替换**　删除总览的双物品计数。按当前统一表的正营养值派生可食用集合，复用 #792 对已存在物品按营养筛选的规则。餐食、浆果的优先顺序可以保留，其余按稳定 ID 排序。只有已完成仓库的实物进入合计。展示名称、数量和被预留的差额，屏幕不足时可展开。
- **验收**　只有样例作物时显示一份，进食后归零。未建成仓库、地面物和随身餐不计，生肉可烹饪但不能直接当口粮。烹饪已预留的食材仍在实有数里。切换到未启用作物的新世界后不残留旧项。复跑 900×600 窗口和两种语言，不修改饥饿速度或 #115 的平衡参数。
- **回退**　撤销总览和派生查询提交，保留现有物品表、仓库接收条件和居民已进食的结果。

### 3. 让玩家知道哪堆物资能救急，为什么工单还没动

有了 #755、#758 和 #783，部分定量单可取用特定的可见地面堆。现有报告只看随身与仓库，`_visible_loose_recipe_input` 又只说明附近有实物。把附近可见、允许取料、已被占用和可达混为一谈，会诱导玩家重复搬运或取消有效订单。先只覆盖定量冶炼，稳定后再逐配方推广。

- **替换**　让 `_shared_smelter_stockpile_offer` 和工坊检查复用 `_smelter_stockpile_sources` 对已标记、可见、物品及数量匹配的判断。给选中的工坊展示候选来源或被占用的原因，保留仓内数字的意义。来源扫描沿用半径 8、至多两个最近来源，只在检查指定工坊或原有派工窗口中做。禁止对所有工坊每帧扫地或让 HUD 发起寻路。
- **验收**　用 [定量冶炼用例](../../godot/scripts/dev/test_shared_smelter_stockpile.gd) 放两份铁矿及一份铜矿。未标记、只标铜、被另一人预留都不能扣铁。解除预留后显示来源，实际两段寻路成功才进入取料。封路、撤标、改配方、拆仓和中断重进后重验现场。失败不能漏认领、复制或吞料，成功只出一锭。普通寻路预算不增加。
- **回退**　撤销本次来源查询与展示，保留已合入的地面取料与 #765 的交付事务。下一张单只在实测需要时统一点名与公共单的取料和释放，不改所有工种。

## 合入顺序与一局验收

1. 先合入第 1 个切片并验证旧候选循环已经删除。第 2 个切片独立从最新主线开始。第 3 个切片等地面来源相关 PR 确认后对齐规则。每次单独分支和 PR，回退按依赖逆序。Windows 性能测试及其代码只在 [#745](https://github.com/Love-DC/Unbroken-Frontier/pull/745)。
2. 本次已核对主线的点名、分仓、预留、房间、驻守和避难工作。相邻认领包括 #750 的散落原木、#766 的批次停止、#773 的临时休工、#791 的食物入仓、#810 的救助及 #693 的连续开局验证。各自保留原作者的命令、测试和认领。若休工合入，先把休工与「关闭工种」分开验证，再接入自动供料资格。
3. 综合验收从正式菜单新建两人殖民地，全程同一个新档。分配伐木、搬运与生产，标树，观察原木入仓，建工坊，下定量木板单，用木板扩仓。转到第一次做饭，在取料后暂停、保存并退出进程。重进检查分工、余单和实物，再恢复，观察吃饭与入床。让库存自然降到需要干预，由玩家标记安全采集点或补做一批餐食，观察恢复。另做一次驻守、解除和复工，再次冷启动确认物资守恒。每步记下玩家看到的原因、作出的选择和结果。
4. 分支验证使用隔离的新目录。验收时保存前后按物品分别核对地面、仓库、随身、消耗和产出，预留不算实物。场景夹具不能替代上面这局连续试玩。当前切片没有改变存档结构或旧档读取边界。今后若必须改变格式，在 PR 指明最后能打开旧档的版本和新档起点，无法读取时停止，不写回或删除原档。
