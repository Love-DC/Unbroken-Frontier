# UF 居民自主需求与生活工作循环 P0 技术规格

**状态：** 技术设计归档；P0-S1 可独立实施（§8）。仅设计，本轮未改代码、未运行 Godot/CI。
**关联：** [#1122](https://github.com/Love-DC/Unbroken-Frontier/issues/1122)（殖民者完整系统 v0.3 · P0 需求自主生活工作）、[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103) 及 [2026-12-26 技术准入补充](https://github.com/Love-DC/Unbroken-Frontier/issues/103#issuecomment-8093541820)、[居民自主行为与工作调度 v0.1](../../game-design/resident-behavior-and-work.md)、[战斗、防御与居民健康 v0.1](../../game-design/combat-defense-and-health.md)、[#1110 经济数值基准](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)。
**源码基线：** `main` = `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26 13:01 UTC，#1133）。

## 1. 范围与已批准规则

- P0 目标（#1122）：居民自主满足基本生活需求，**严重才中断普通工作**，行为结束自动回工作，保存重进可正确恢复或重建。
- 已批行为顺序：紧急生存 → 玩家直接指令 → 基本生活需求 → 继续已有合法任务 → 按工作优先级选新任务 → 娱乐/休息/自由活动；普通生活需求不打断直接指令，危及生命可中断并明确反馈；合法任务执行至完成或安全中断点。
- P0 只覆盖现有 `food / energy / health` 三通道的状态、判定、中断/恢复与存档连续性，并把结构做成新通道（饮水/排泄/清洁/体温）可复用；P1+ 属性/技能/知识/心理/人口不在内；战斗征召与医疗伤病保持现状，P2 统一。
- 数值阈值归 #1110/产品，本规格只定义档位语义、接口和映射，**不改任何数值**。P0 定义 `routine / severe / critical` 与迟滞终点；首轮映射 `routine = severe =` 现行阈值，`critical` 只保留既有含义（食物 0 越过直接指令；精力无；健康仅 0 死亡），故 S2/S3 无新数值也能行为等价；真正“日常/严重分离”待 #1110，只改配置。不新建调度器/任务生命周期/库存/健康账本/行为树/效用框架，不向 `colony_exploration.gd` 堆领域规则。

## 2. 当前源码事实（基线 `3377de5d`）

### 2.1 权威状态与真实读写路径

| 通道 | 唯一账本 | 存档（colony schema 10） | 写入口（均经 ColonyState） | 读取/判定者 |
|---|---|---|---|---|
| 食物 | `_food` (`colony_state.gd:126`) | ≥4 `food.values=[[id,v]…]` | `set_food_value:2123`、`advance_food:2161`、`eat_food:2201`、`feed_one_carried_food:1557` | `food_value:2113`、`should_seek_food:2191`、控制器 `food_state:19141`、`_food_candidates:2223`、`_dispatch_food:3048`、`_assign_food:3396`、HUD `:6113` |
| 精力 | `_energy:129` | ≥5 `energy.values` | `set_energy_value:2250`、`advance_energy:2292` | `energy_value:2239`、`should_rest:2332`、`should_end_rest:2338`、`_tick_energy:1442`、`_evaluate_rest:1476`、`energy_state:19173` |
| 健康 | `_health:132` | ≥8 `health.values` | `ensure_health_values:2373`、`apply_damage:2385`、`recover_health:2402`、`advance_survival_health:2419` | `health_value:2366`、`is_alive:2431`、`_set_colonist_dead:1266`、`apply_colonist_damage:1256` ← `frontier_threat_runtime.gd:107`、恢复床 `:1786` |

- 数值配置为三个独立单点：`FoodConfig`（100/100；80/殖民地日；`SEEK_THRESHOLD=30`、`WARNING_THRESHOLD=15`；物品回复经 `ItemTypes.food_restore`：浆果 25、熟餐 40）；`RestConfig`（100；清醒 16h 由 100 到 25，`REST_START=25`、`REST_END=85`；休息回复依次乘床 ×1.5、有顶房间 ×1.10、铺地 ×1.05）；`HealthConfig`（100；空腹伤害 25/日、休息恢复 12/日且食物 >50）。`SimulationClock.SECONDS_PER_COLONY_DAY=1200`。
- 三通道各有一套字段/ensure/set/advance/report/validate/序列化/迁移代码（`colony_state.gd:2092–2468` 约 376 行），新增需求须再复制。测试/驱动经 `debug_set_food:19164`、`debug_set_energy:19197` 写值。
- `NeedsSystem`（`godot/systems/survival/needs_system.gd`）仅 **9 行**占位（`INTERFACE_VERSION=1`），全仓无引用；`AISystem` 同为 9 行占位，`scripts/scenes` 无 Beehave 引用。**不得把占位当已有能力**。

### 2.2 运行调用链（单帧）

`_process:892` → `_advance_simulation:1022`：`sim_delta=clock.advance(delta × simulation_scale × _player_simulation_speed)` → 每个存活居民 `Colonist.simulate` → `sim_delta>0` 时 `_tick_work:1409`：

1. `_tick_energy:1442`：`_live_bed_recovery()` 派生床占用 → `colony.advance_energy(...)` → `_evaluate_rest:1476`（存活/战斗令过滤；地面休息/恢复床/选床/普通床行进分支；`is_resting` 到 ≥85 才 `_end_rest:2141`；否则仅 `should_rest`(≤25) 且无直接指令、非进食/应急采集时 `_start_rest:1561`：释放预留→`stop()`→`_try_walk_to_bed:1634` 或原地休息；床占用由活角色派生，无调度 claim）。
2. `_tick_food_state:2156`：用**扣食物前**值逐人 `advance_survival_health`，死亡走 `_set_colonist_dead`；再 `advance_food`；若 `should_seek_food`(≤30) 且正在执行自动工作且非进食/应急采集，则 `stop()`+`_release_auto("food needed")`。
3. `_reconcile_assignments:3689`：按 `has_work_target`/目标有效性释放自动/手动预留，覆盖耗尽、取消、失效、自停。
4. 每 `WORK_DISPATCH_INTERVAL=0.4` 模拟秒：`_dispatch_food:3048`+`_dispatch_pass:3924`。`_dispatch_pass` 跳过死亡与非普通自动工作；`_is_busy:4385` 把战斗令、休息、移动、工作都当忙碌；跳过 `should_seek_food`；`WorkScheduler.rank_candidates`→有界路径实测→`sort_by_path_cost`→`_assign_work:5632`→`WorkExecution.start`（`claim_trip→command_work_path→失败 rollback_trip`）。`_dispatch_food` 对乏食者按候选上限 16、探针 4、路径预算 1024 规划地面堆/仓/随身目标，`_assign_food:3396`→`command_work_path(kind="eat",source="auto")`；该命令先 `cancel_work()`（内含 `stop_rest()`），故“找到可达食物即唤醒休息者、食物优先于休息”。食物/休息不是 WorkSettings 工作类别；休息不发 claim、不发 `work_cycle_finished`。
5. 进食事务（`_apply_eat_cycle:3515`、`_apply_stored_food_cycle:3592`、`_apply_carried_food_cycle:3489`）：同一同步处理“移除真实物品→`eat_food`”，失败按捕获堆/数量/库存回滚；带餐椅先入持久化 cargo 再就座；未完成周期不保存。
6. 直接指令：`_claim_manual:3818` 抢占自动占用；`_manual_command_active:1539`；仅食物 ≤0 时 `_dispatch_food` 在**先规划并领取到真实替代食物目标**后才释放直接指令；精力不越过直接指令；战斗令存在时食物/休息都不介入；选床/恢复床/喂食仍为控制器特殊路径。

### 2.3 存档、读档与已知缺口

- `WorldSave.save_world:289` 写 `colony_state.serialize()`，回读解码校验（`_verify_written:544`）成功后才清 `colony_state.modified=false`（`:507`）；`save_slot:13486` 在加载失败、角色位置恢复中/失败时拒写，写盘失败保留 staging 可重试。
- `ColonyState.deserialize:2634` 两段式：全解局部后一次赋值；按通道 `introduced_schema` 做“引入前禁夹带、引入后必存在且逐行合法”校验（`:3018–3130`）；schema ≥8 健康要求完整名册。读档 `_prepare_colony_needs:1212` 校验 holder 属当前场景并向旧档缺失通道 `ensure_*` 填默认；被拒世界保持惰性；`_apply_colony_actor_needs:1244` 只同步存活/失能，**不恢复生活行为**。运行时 `work_source/work_kind/has_work_target/work_progress/is_resting/path/预留` 均不存档；`_reset_runtime_work_state:1336` 清调度器；位置由槽内快照在采用后恢复，恢复中/失败不模拟不派工。
- **已确认缺口**：居民在 `25<energy<85` 且 `is_resting=true` 时保存，读档 `stop()/cancel_work()` 清掉 `is_resting` 且恢复流程不写回；`_evaluate_rest` 因 `should_rest` 为假也不结束休息，居民直接回工作，丢失“休息到 85”迟滞。P0 要修。

### 2.4 P0 必须解决的结构问题

(1) 每加需求复制 ColonyState 账本/校验/迁移/序列化；(2) 阈值与中断规则散在 19,377 行控制器的多处分支；(3) 严重度/中断不统一（食物 30 停自动、0 越直接指令；精力 25 停自动无濒危档；健康只死亡；医疗单列），无法一致解释与扩展；(4) 持续闩锁不持久；(5) 占位类未接入。

## 3. 目标架构、所有权与依赖

```
colony_exploration.gd（只接线：输入、时钟、调用既有无目标/可达性执行器；不新增需求规则）
   ▼
systems/survival/need_config.gd   通道注册（引用现有配置常量，不复制数值）
systems/survival/needs_system.gd  唯一状态所有者：值/推进/结算/严格序列化解码
systems/survival/need_policy.gd   纯判定：事实 → 意图（档位/可打断级别/原因键）
   ▼ 仅依赖纯配置与物品规则
food_config·rest_config·health_config·item_types；复用 WorkScheduler·WorkExecution·NavigationService·现有进食/床/货物事务·WorldSave
```

- 领域模块禁止 import/preload/持有控制器、UI、WorldSave、Fog、Navigation、Chunk、WorkScheduler、Colonist，禁止把 ColonyState/控制器整体当参数。ColonyState 只做聚合并保存；WorldSave 只做快照/校验。
- **唯一写入者**：需求数值（及 S4 闩锁）只属 NeedsSystem，生产只经 ColonyState 门面/约定入口写；目标预留与排序只属 WorkScheduler；领取/启动/回滚只属 WorkExecution.start；物品/库存/随身货物仍属原账本同步事务；Colonist 只持瞬时执行标志；HUD 只读投影不算阈值。
- 持久化仅通道值（+S4 闩锁）；目标、路径、预留、床占用、原因均派生重建，不做第二权威。复用现有全部能力，不新建任务/物品/健康系统。

## 4. 需求模型与接口

### 4.1 NeedConfig 通道定义

字段：`id / payload_key / min / max / initial / introduced_schema / max_holders / requires_complete_roster / decay_per_second / tiers{routine_start,severe_start,critical_start(可禁用),end} / life_action / sustained`。三通道直接取现有值：food(4,64,false；30/30/0/30；eat)、energy(5,64,false；25/25/禁用/85；rest；sustained=true)、health(8,64,true；无生活行为，critical=0 仅死亡)。不新增常量副本、不做通用公式 DSL。

### 4.2 NeedsSystem（状态与结算唯一所有者）

```gdscript
class_name NeedsSystem extends RefCounted
const INTERFACE_VERSION := 2
func _init(channel_defs: Array = [])        # 缺省 NeedConfig.channels()；仅测试/扩展注入
func value(id, ch) -> float                 # 缺省 initial，只读不落行
func has_value(id, ch); func holder_ids(ch) -> Array
func report_rows(ch) -> Array; func report_dict(ch) -> Dictionary
func is_alive(id) -> bool
func ensure_holders(ids) -> int             # 合法 id 补齐全部通道 initial；返回新增数
func validate_holders(known_ids, ch) -> String
func set_value(id, ch, raw) -> bool; func eat_food(id, item) -> bool
func advance_food(delta, living_ids) -> int
func advance_energy(delta, resting_ids, living_ids, bed_ids, sheltered_ids, floored_sheltered_ids) -> int
func apply_damage(id, amount) -> float; func recover_health(id, amount) -> float
func advance_survival_health(id, delta, resting) -> float
func advance_decay(ch, delta, living_ids) -> int
func serialize() -> Dictionary              # {"food":{"values":rows},"energy":…,"health":…}
func decode(payload, schema_version) -> bool; func clear() -> void
```

- S1 逐字保持语义：非法输入不写并置 `last_error`、不抛异常；`value()` 缺省不落行；`set_value` 未知 holder 拒绝，未变返回 true 不标脏；`ensure` 幂等只增不改；`advance_food/energy` 非有限或 ≤0 返回 0，`living_ids` 非 Array 视为全体，**精确比较**判变化（保留 #49 修复）；能量只对 resting 集合乘 床×1.5/有顶×1.10/铺地×1.05 并夹 0..100；`advance_survival_health` 用**扣食物前**值：`starved=max(0,delta-food/drain)` 造成伤害，否则 `resting && food>50` 时只对食物保持 >50 的步长按恢复率加血，死亡返回 0；`eat_food` 需已有记录且 `restore_for(item)>0` 夹 100；`apply_damage` 有限正数且未死才扣；`recover_health` 不复活。
- 解码按元数据严格保持：`schema<引入版本` 出现字段必拒；`≥` 时必为 `{values:Array}`、二元行、合法 holder、不重复、有限、在范围内、≤64 条；health 从 8 强制完整名册（两段校验）；拒绝文本逐字保持；`decode` 两段式全部成功才提交。
- **dirty 唯一在 `ColonyState.modified`**：NeedsSystem 不存 dirty；S1 生产写值只经 ColonyState 门面并置 `modified`；`needs()` 只读。新通道只用 `advance_decay` 或显式倍率参数。

### 4.3 NeedPolicy（纯判定：事实 → 意图）

```gdscript
class_name NeedPolicy extends RefCounted
# {} 或 {need, action, severity:"routine"|"severe"|"critical",
#        interrupt:"none"|"auto"|"manual", value, threshold, reason}
func evaluate(values: Dictionary, facts: Dictionary) -> Dictionary
```

事实仅含确认的运行时布尔/枚举：`alive/incapacitated`、`combat_order_active`、`in_medical_recovery`、`manual_order_active`（直接移动/工作及已生效受保护直接生产令）、`has_work_target/work_source/work_kind`、`resting/active_life_need`、当前值。不做可达性/寻路/候选搜索、不读迷雾、不写状态。

| 档位 | 触发 | 允许打断 | 首轮现行映射 |
|---|---|---|---|
| critical | 危急（食物 ≤0 等） | `manual`：可越直接指令，但执行器须先锁定可行替代并反馈 | food ≤0；energy 无；health 仅死亡门 |
| severe | 严重线 | `auto`：只打断普通自动工作；不碰直接指令/医疗/战斗令 | food ≤30、energy ≤25，与现行一致 |
| routine | 日常线 | `none`：仅无进行中任务时采纳（完成当前任务后、选新任务前满足）；可替换较低优先持续生活行为 | 首轮与 severe 同值，不产生新行为；待 #1110 |

- 只取唯一主意图：先档位，再通道固定优先级（食物先于精力，沿用 SDD-07），再配置次序；`resting` 保持到 `end`（精力 85）；更高档可替代。判定层不判断“能不能到”，不可达由执行器保持原状态并报现有原因（如 `no reachable known food`）。对应行为顺序：critical=1 紧急生存；直接指令=2；routine/severe=3（severe 才中断在途普通自动工作，routine 在安全任务边界满足）；routine 下继续合法任务=4；完成后按优先级选新任务=5；娱乐不在 P0；战斗令保持不介入。

### 4.4 执行契约（不新建任务系统）

- 流程：意图 → 既有有界规划（候选/路径/床占用）→ 既有预留（WorkScheduler.claim_trip；休息/床无 claim 沿用活角色占用派生）→ 既有执行（command_work_path/start_rest 等）→ 原子提交或安全中止 → 回普通派工按身份优先级重新选任务（不保存“原任务”，不绕过优先级）。
- 执行器只服从 Policy 的意图与 `interrupt` 权限，不自比阈值；不可行时写现有原因通道并保持原状态。打断统一走 `stop()/cancel_work()` 与 `_release_auto_by_id/_release_manual`，由 `_reconcile_assignments` 收口。critical 越直接指令必须先“规划→预留→确认可行”再释放原指令。
- 物质守恒：进食等只在执行器同一同步处理“真实物品/库存/货物变更+需求提交”，失败回滚；未完成周期不保存；死亡由健康归零后的 `_set_colonist_dead` 一次清目标/预留/闩锁。

## 5. 生命周期、时间、存档与性能

- 单帧目标顺序：clock 唯一 `sim_delta`（暂停/非法=0 全链路 no-op，不 bank）→ 固定顺序推进通道（跨通道健康保持扣食物前值）→ 每存活居民一次 `evaluate` → 按权限执行 severe/critical 中断或 routine 仅空闲采纳 → `_reconcile_assignments` → 0.4 秒节拍生活派发与普通 `_dispatch_pass`（跳过需立即满足者；持续/在途生活行为视为忙碌）。
- 初始化/中断/销毁/恢复：新居民入队经 `ensure_holders`；取消/死亡/切槽按 §4.4；退出清空无外部引用。读档先在局部 NeedsSystem 解码并校验名册后整体替换；位置恢复前不模拟不派工；S1–S3 不存持续状态，读档按值重判，S4 恢复闩锁。
- 时钟/倍速：只用 `sim_delta`；30/60/120 FPS、1×/2×/3× 同模拟时间结果一致；跨档取单步后最高档，不依赖帧边界；精确比较。
- 性能（结构分析，未实测）：推进 O(存活×通道) 每帧一遍；Policy 纯阈值常数级、零寻路/零世界扫描；路径与探针预算不变（派工 12 次路径/轮，食物 16 候选/4 探针/1024）；新通道仅 O(1)/人；禁止每帧全图/建筑扫描与无界缓存；实测数据由实施 PR 固定种子基准记录。
- 存档：S1–S3 schema 10 线格式与语义不变；写盘+回读校验成功后才清 dirty；同步事务不被保存截断。**S4（schema 11）** 增 `needs.activities=[[id,need_id]…]` 显式保存 sustained 闩锁（不含目标/路径/预留/进度），空也写出；缺字段旧档=无闩锁；解码校验 holder 已持有该通道、通道已注册且 sustained、无重复；位置恢复后仅当值 `<end` 才恢复休息（床/原地按原规则），否则忽略清除。回退 S4 不承诺旧代码读 v11 开发期存档，或保留只读解码。

## 6. 异常与一致性

返回码+`last_error`，正常拒绝不 assert/push_error；非法不部分写；对外返回副本。跨账本事务（物品+需求）留在现有执行器同步原子提交/回滚，NeedsSystem 不扣物品不碰调度器；健康归零由控制器同帧统一死亡释放。战斗/征召与医疗保持现状（P2 统一）；MOD 物品回复走现有定义解析，不硬编码 ID。

## 7. 后续需求复用（饮水/排泄/清洁/体温）

| 需求 | 通道/积累 | 生活行为与目标 | 复用 | 不新增 |
|---|---|---|---|---|
| 饮水 | `water` 0–100；外部倍率 | `drink`：有界找水源/含水物→既有预留→到达复核→同步“消耗真实水（物品/建筑存量）+恢复”或公共水源无消耗 | NeedsSystem 通道/序列化/校验；Policy 档位迟滞；进食同款候选/路径/回滚/随身货物 | 第二库存/调度/控制器分支 |
| 排泄 | `bladder` 持续积累；后果归数值/健康 | `use_toilet`：设施个人占用沿用床的活角色派生占用，完成清空，无物品消耗 | 床占用派生、Policy、持续闩锁与 S4 存档行 | 独立排泄模拟器 |
| 清洁 | `hygiene`；劳动/环境变脏 | `wash`：设施/水物品，沿用进食“规划→预留→同步消耗+恢复” | 同饮水/进食 | 清洁账本/第二设施库存 |
| 体温 | `temperature` 舒适带；环境只读修正 | 可无工作意图，必要时取暖/乘凉设施意图 | NeedsSystem 通道与外部修正端口 | 温度扩散模拟（未批准不做） |

每个新需求 = 通道定义 + 必要推进/恢复函数 + 一个窄端口生活行为执行器 + 配置数值；不改 WorkScheduler/WorkDispatch，不向控制器追加规则分支。设施、消耗、阈值由产品与 #1110 另立切片。

## 8. 切片与 Ready 判断

| 切片 | 内容 | 依赖/状态 |
|---|---|---|
| **P0-S1** | NeedsSystem 三通道唯一所有权 + NeedConfig 注册 + ColonyState 组合/薄门面/线格式不变 + 单测 | **可开工** |
| P0-S2 | NeedPolicy + 控制器接入休息/睡眠判定，删 `_evaluate_rest`/`_tick_food_state` 对应阈值规则；行为等价不需新数值 | 待 S1；与在途控制器 PR 串行按认领排期，未 Ready |
| P0-S3 | 进食意图与统一中断矩阵/失败原因接入；启用 routine≠severe 需 #1110 分档数值 | 未 Ready（S2+数值） |
| P0-S4 | 持续闩锁持久化（schema 11）与读档恢复，修 §2.3 缺口 | 未 Ready（S1/S2+存档窗口协调） |
| P0-S5 | 饮水通道样板，验证扩展路径 | Blocked（产品/数值与设施规则） |

### P0-S1 详细规格

- **目标/非目标**：把三通道账本实现移入 `NeedsSystem`，ColonyState 保留既有方法为薄门面；行为、数值、schema/线格式、控制器、UI、既有测试均不变；不做 Policy、新需求、寻路/预留改动。
- **状态/事务**：删除 `ColonyState._food/_energy/_health` 及账本实现，改持 `_needs: NeedsSystem`；`serialize()` 原样输出三字段（同顺序数组、同 float）；`deserialize()` 在局部 NeedsSystem 上 `decode(payload,payload_version)`，全成才替换，失败保持旧状态/旧错误语义。门面覆盖全部现有方法（value/report/should/ensure/set/advance/eat/apply_damage/recover_health/is_alive/validate/report_as_array）；`feed_one_carried_food` 留 ColonyState 仅改内部调用；门面只转调并同步 `modified`，不含业务判断。
- **文件范围**：改 `godot/systems/survival/needs_system.gd`（替占位）、`godot/scripts/world/colony_state.gd`；新增 `godot/systems/survival/need_config.gd`、`godot/scripts/dev/test_needs_ledger.gd`。不改控制器/Colonist/WorldSave/UI/翻译/既有测试/数值/工作流。
- **依赖约束**：两领域文件显式 `preload/load/extends` 仅允许 `food_config.gd`、`rest_config.gd`、`health_config.gd`、`item_types.gd`；禁止控制器/UI/WorldSave/Fog/Navigation/Chunk/WorkScheduler/Colonist；新增文件不得被控制器引用。
- **验收**：
  1. 新测 `godot --headless --path godot --script res://scripts/dev/test_needs_ledger.gd`（输出 `[NEEDS_LEDGER_RESULT] total=N failed=0 ok=true`，退出码 0）：注册表/边界；`value()` 只读不落行；`ensure` 幂等/非法 id 跳过；未知 holder、重复、越界、NaN、类型、反夹带、缺字段、schema10 健康缺行拒绝且原状态不变；60fps 精度、能量四倍率、健康跨零与 >50 步长与现实现一致；同 fixture `serialize()` 三字段与改动前 main 基线 JSON 一致、往返字节一致；旧 schema 迁移一致；`modified`/门面返回/错误一致；注入第 4 测试通道完成存/取/校验/序列化往返。
  2. 现有回归：`tools/uf.ps1 Food`、`tools/uf.ps1 Core`；`test_day_physiology.gd`（`UF_DAY_PHYSIOLOGY 30/30`）、`test_resident_needs_resume.gd`（`UF_RESIDENT_NEEDS_RESUME 22/22`）；合并前由总控请求公共 CI，未运行项如实标注。
  3. 静态依赖扫描输出作证据。
- **回退**：单/双提交整体 revert；不改 schema/数值/控制器，无迁移与副作用，回退前后存档均可读写。
- **Ready 判断**：产品已批、规格/接口/验收/范围/回退完整；核对 10 个活跃/近期 PR（#1132 #1119 #1099 #1082 #1067 #1048 #1046 #1044 #1032 #1035）文件均不含 `colony_state.gd`；其余开放 PR 未逐一读 diff，**唯一程序性前置是 Dot/总控确认 `colony_state.gd` 无并发认领**，确认后即满足 Ready。

## 9. 在途 PR 关系（2026-12-26 核对）

- #1016/#1018/#1067 等定义账本复用、单一写入者、取消与不重建调度边界；S1 不触碰其世界/仓储/生产/存档/控制器文件。
- #1048/#1046/#1044 改 `colony_exploration.gd` 休息/派工：不阻塞 S1；S2 以合入结果为准，把受保护直接生产令映射进事实字段，不复制其分支。
- #1032（食/休配置、文案、测试）、#1035（健康速率、测试）不改 `colony_state.gd`：先合入则 S1 自动读新值，测试只钉公式/格式不硬编码旧数值；后合入经配置生效，无需改 NeedsSystem。
- #1119 等文档 PR 同改 `SDD-INDEX.md`：本规格仅新增独立文档，索引挂接后续统一；P1+ 其他状态按域另立所有者。

## 10. 证据与限制

已核对精确 main `3377de5d…`（两次一致）、README/AGENTS/uf-development-flow/#103 准入补充、#1122（0 评论）、#1016 文档、相关 PR 描述与文件列表，以及 `colony_state.gd`、`colony_exploration.gd`、`colonist.gd`、`work_scheduler.gd`、`work_dispatch.gd`、`work_execution.gd`、`world_save.gd`、`simulation_clock.gd`、`food/rest/health_config.gd`、`item_types.gd`、`population_roster.gd`、`needs_system.gd`、`ai_system.gd`、`tools/uf.ps1`、`tools/check-colony.ps1`、相关 workflow 与测试头文件。未执行代码修改、Godot 实跑、本地测试或公共 CI；等价与性能均为静态结论，需 S1 PR 实跑确认。
