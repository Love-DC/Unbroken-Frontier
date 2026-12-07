# MVP-05：本地存储与生产最小闭环

**状态：** GPT 实施提案 / Draft；用于独立审查，不代表具体建筑、配方或数值已经成为用户确认的最终平衡。
**追踪：** [Issue #55](https://github.com/Love-DC/Unbroken-Frontier/issues/55)
**原始审查基线：** `main @ aac4fc9c20de7555531aed4a97b6e0d6597bacb2`  
**当前源码快照：** `main @ 05dea2d84c12a0e0fae948f6c7d31b323dd3e4c7`
**上位设计：** [整体游戏设计基线 v1.0](../game-design/decisions/overall-game-design-v1.md)
**依赖规格：** [SDD-00 世界与模拟基础](../production/specs/world-and-simulation-foundation.md)、[SDD-01 殖民者与工作执行](../production/specs/colonist-and-work-execution.md)、[SDD-02 资源与物品实体](../production/specs/resource-and-item-system.md)、[SDD-03 建筑与施工](../production/specs/building-and-construction.md)、[SDD-04 存储、搬运与生产](../production/specs/storage-hauling-and-production.md)、[SDD-09 导航与寻路](../production/specs/colonist-navigation-and-pathfinding.md)。

---

## 1. 这一阶段要解决什么

第一段可玩切片已经能让玩家砍树、获得真实木材、搬运到建筑蓝图、完成施工并使用研究台。但当前资源流还主要围绕“把材料送到一个施工点”展开，缺少可复用的存储容器和加工生产。

MVP-05 的目标不是做一整套工厂，而是让玩家第一次管理“资源放在哪里、殖民者如何把它送到工作设施、设施如何消耗材料并产生新物品”。

**最小循环：**

`世界采集 → 地面物品 → 搬运入库 → 生产设施取料 → 加工 → 新物品落地 → 搬运到实际用途`

## 2. 当前 main 的工程事实

以下当前状态由 `main @ b9e5024c12745b58ea007113735a05c46257d387` 源码核对；最初审查基线保留在文首作为历史记录：

- `ChunkData.item_stacks` 是地面物品的唯一权威账本，支持多类型/多堆、稳定堆 ID（由 chunk、格、类型和持久化 ordinal 派生）以及存档持久化；`item_schema_version` 当前为 1。地面物品不是 UI 图标或抽象数字。
- `ColonyState` 当前子 schema 为 v5，管理建筑、研究、殖民者 cargo、food 和 energy；尚无存储容器库存或生产订单。
- `ColonyState` 的建筑记录已经持久化 `delivered` 材料账本。材料到达蓝图后由 `deliver_material()` 记入该账本；它不是可再次搬运的库存，且完工状态仍保留已交付数值。
- `WorldSave` 根 schema 当前为 v4；不要因为增加一份 ColonyState 子结构就无理由升级根 schema。
- `WorkSettings` 当前 schema 为 v5；现有工作类别为 `mining`、`research`、`chopping`、`hauling`、`construction`，基于共享身份保存优先级。
- `WorkSettings.profile_priority()` 对身份策略中缺失的 job key 返回 0；v5 工作类别列表校验会拒绝未知/重复项，但不强制旧列表必须包含未来新增的 job。因此单纯增加一个 `production` 工作类别可保持旧 v5 存档缺省关闭，不应仅为新增 key 自动 bump schema；仍需补旧档回归。
- `BuildingTypes` 当前可放置类型为 `research_bench`、`wood_wall`、`wood_door`；`basic_generator`、`power_conduit`、`underground_scanner`、`deep_driller` 仍为 reserved。
- `BuildingView.TEXTURES` 目前只绘制上述三个类型；`workshop` 和 `wood_floor` 资产已经导入，但仍列在 `REGISTERED_NOT_PAINTED`，不会自动显示。当前 `godot/assets/art/buildings` 中没有 `wood_storage` 资产。
- `ItemTypes` 当前有 `wood.log`、`food.berry`、`plant.material`、铁/铜矿等，没有木板物品。新增 `wood.plank` 需更新集中式 ID 校验与相关测试；若堆记录结构不变，不应仅因增加物品 ID 就升级 item schema。
- 现有地面↔cargo 转移已经使用 `ChunkData.capture_item_group/restore_item_group` 和 `ColonyState.add_cargo/remove_cargo` 的快照回滚模式，能作为跨账本事务的局部参考；不需要先建通用事务框架。
- 当前 SDD-04 v0.1 是通用系统草案，不是已实现的存储/生产代码，也没有定义已确认的配方或经济平衡。
- 当前 `_haul_candidates()` 只为建筑蓝图生成 pickup/deliver 任务，按 `missing_materials()` 和 `building.delivered` 工作；它不是通用仓储物流，也没有任意 storage destination 查询。MVP-05 必须对这条 provider 做最小扩展，保留现有蓝图送达路径。

因此本阶段确实新增存储与生产功能，但应复用已有稳定建筑 ID、ChunkData 地面堆、ColonyState cargo/building 记录和工作身份；不应以 ECS 迁移或重写实体层为前置条件。

## 3. MVP 提案：只做一条木材加工链

本提案选择木材，是因为树木与 `wood.log` 已经存在，能复用现有世界资源和搬运流程，避免同时引入新生态、矿种、电力或燃料系统。

### 3.1 首批对象

| 对象 | 最小职责 | 原型参数状态 |
|---|---|---|
| 木材储存设施 `wood_storage` | 储存实际搬入的物品；对外提供容量/接受物品查询 | 容量与占地待实施配置，属于 GPT 原型默认 |
| 木工作坊 `wood_workshop` | 提供木材加工工作位置，持有生产订单 | 建筑成本/工时待配置 |
| 木板 `wood.plank` | 新的真实物品类型，有稳定 ID、堆叠和存档语义 | 新物品 ID 提案 |
| 木地板 `wood_floor` | **后续实际用途候选，不属于首个存储/生产技术切片** | 建筑类型、地表覆盖语义与成本均为 GPT 提案，须单独确认 |

### 3.2 唯一生产配方

`wood.log → wood.plank`

配方的材料数量、周期和产出数量集中放在配方配置中。它们是原型调参值，不是已确认的经济平衡。第一条配方不依赖供电，避免把 MVP-02C 电力系统带入前置条件。

### 3.3 玩家体验

1. 殖民者砍倒树木，`wood.log` 以真实地面堆出现。
2. 玩家建造并完成木材储存设施。
3. 殖民者自主领取搬运工作，将附近木材实际拾取并送入可接受且未满的存储设施；这需要把当前仅针对蓝图的 hauling provider 扩展到 storage destination。
4. 玩家建造并完成木工作坊，通过一个明确的启用/停用指令开启唯一的木板配方。首版不增加配方选择器或通用生产队列；只有出现第二条真实配方需求时再评估。
5. 生产者领取生产工作后，先实际走到储存设施，取出配方所需原料放入现有 cargo，再携带原料走到工作坊；距离必须产生移动时间，不能从远处库存直接扣料。
6. 生产提交成功后，木板在工作坊旁的真实地面位置出现。
7. 首个存储/生产技术切片以木板作为真实地面物品产出，并验证它能被搬运、重新入库和存档恢复；此阶段不强行指定一个尚未定义的最终消费者。
8. “木板进入某个实际玩法用途”仍是 Issue #55 的最终闭环要求，但应作为独立的后续子切片，在确认消费者及其现有存档兼容规则后实施。不能把首个技术切片通过误报为整个 Issue #55 已完成。
9. 玩家保存并退出；新进程读档后，存储数量、地面物品、cargo、订单、施工状态与物品总量一致。

## 4. 数据归属与运行规则

### 4.1 物品只有一个权威归属

每份尚未消耗的物品在任一时刻只能有一个权威归属：
- 世界中的地面堆（由 ChunkData.item_stacks 管理）；
- 一名殖民者的携带物（由 ColonyState cargo 账本管理）；
- 一个储存设施（建议挂在 ColonyState 对应稳定 building ID 的记录下，不新增平行全局库存服务）；
- 已交付到施工蓝图的材料（当前已由 ColonyState building.delivered 账本表示；它是已提交给该施工目标的资源，不再属于可自由搬运库存）；
- 已被生产/施工等系统正式消耗，或作为一次已提交生产结果生成。

生产订单对储存物品的“预留”不是新的物品位置，也不能再复制一份 count：数量仍归储存设施所有，只需将总库存区分为 available 与 reserved；`available = stored - reserved`。生产取消/失效时释放预留，提交时才从 stored 中扣除。

不得同时在地面堆、cargo、storage 或施工交付账本各记一份同一物品，也不得在搬运开始时删除物品后丢失其唯一归属。

### 4.2 存储最小规则

- 存储附着于稳定建筑 ID；建筑未完工时不接受物品。
- 每个存储设施具有总容量和允许物品集合；第一版只需支持原型规定的木材物品。
- 满载、禁止物品、目标失效或不可达时，搬运工作必须释放运行时目标 claim 并给出玩家可读原因。容量在物品实际送达时重新校验；不提前预留空位。若另一名搬运者先占满容量，当前搬运者继续持有自己的 cargo，并重新选择其他有效存储目标；没有可用目标时按现有 cargo 规则安全放下/保留，绝不丢弃物品。只有两名搬运者竞争测试证明该规则不足时，才考虑容量预留。
- 入库/出库必须原子更新 cargo 与 storage 数量；失败时原样回滚。
- 存储数据优先挂在现有 ColonyState 的稳定建筑记录上，以 building ID 隔离；除非出现真实多类容器共享需求，不另建全局库存服务/通用 Container 框架。
- 当前 ColonyState 子 schema 为 v5；若增加持久化 storage/order 字段，按需升级 ColonyState 子 schema 并从 v5 为现有建筑补空数据。WorldSave 根 schema 当前 v4，不因嵌套子字段变化而默认升级。
- 不引入全局库存；远处存储仍然有真实坐标和寻路距离。

### 4.3 生产最小规则

- 配方绑定设施类型；只有完工且可用的设施发布生产工作。
- 同一储存物品不能被多个生产者重复预留。
- 生产者领取订单后，按真实路径走到一个满足配方的存储建筑，预留当前订单所需数量，并通过现有 cargo 账本完成 storage → cargo 转移；再携带投入走到工作坊。不能让远处 storage count 被生产设施隔空消费。
- 同一订单/同一库存量不能被多个生产者重复预留。预留是运行时 claim；正式转移到 cargo 时才从 storage 数量中扣除。若 storage → cargo 任一侧拒绝，使用快照回滚，物品仍在唯一来源。
- 生产者到达工作位置后才累计 `SimulationClock.simulation_delta`。同一设施/订单首版只允许一个工作者占用工作槽。
- 暂停、手动命令中断、设施失效或工作者不可工作时，不提交未完成周期。已经进入 cargo 的原料继续归该殖民者持有；目标仍有效时可由生产订单重新接管，否则按既有 cargo 规则继续搬运/放下，不能凭空清除。
- 周期结束时，cargo 投入扣除与产出地面堆生成必须作为同一事务提交；任何一步失败都不能丢失输入或复制输出。沿用现有 ground/cargo 快照回滚的局部模式，不引入通用事务框架。
- 产出先出现在设施附近地面，再由既有搬运工作（扩展后可送 storage 或 blueprint）移动；不直接注入 HUD 数字或全局库存。

### 4.4 加工品的实际消费者（后续子切片，不在首个生产切片中锁定）

当前不能无条件指定 `wood_floor` 为消费者：它虽有已导入资产，但尚未注册为可放置建筑，也未接入 BuildingView；若把它定义为地表覆盖层，还必须明确它与地形 tile、普通建筑 footprint、寻路阻挡、选择命中、拆除和存档的关系。只为消耗木板而临时引入一套地表覆盖语义，会扩大 MVP-05 的首个切片。

现有 `wood_wall` 是真实可建造对象，但其当前材料清单是 `wood.log: 2`。直接改为消耗 `wood.plank` 也不是无风险替换：现有蓝图记录持久化 `delivered` 数量账本，而材料需求由当前 BuildingTypes 定义计算；已保存的半成品蓝图可能仍持有 `wood.log` 交付量。若改变旧建筑配方，必须先定义旧蓝图的迁移/兼容规则，不能让已交付材料变成无法匹配的孤立账目。

因此首个存储/生产切片应先证明真实物品的生产、落地、搬运、再入库及存档守恒。后续由单独的产品/实施决策选定真实消费者（可以重新评估 `wood_floor` 或现有建造用途），明确视觉/世界语义和旧存档规则后，再完成 Issue #55 的最终“产出被实际使用”闭环。

## 5. 工作策略和旧存档

如新增 `production` 工作类别：
- 它通过现有共享工作身份/工作优先级接口启用；并同步扩展 `WorkSettings.KNOWN_JOBS`、玩家文案/名册显示和相关回归测试。
- 所有旧存档与既有身份中缺少该字段时必须按 **0（关闭）** 处理，避免升级后意外改变殖民者行为。
- 当前 WorkSettings v5 的 `profile_priority()` 对缺失 job key 返回 0，v5 解码允许旧 `jobs` 列表缺少新增项；因此**单纯增加一个新 job 不需要自动升级 WorkSettings schema**。只有新增了实际持久化字段或改变了解码契约，才再判断是否升版本。
- 新世界默认是否启用以及默认优先级由正式游戏入口的 `new_game_jobs` 单点决定；
- 不重写 WorkScheduler，不建立第二套生产专用调度器。

如扩展 ColonyState 子 schema：
- 只升级嵌套子 schema；除非根结构真的变化，不无理由升级 WorldSave 根版本；
- 从当前 v5 迁移时，为已有建筑补齐空 storage/order 状态；
- 非法数量、未知建筑归属、重复物品归属和无效配方必须 fail closed，不能静默清空库存或订单；
- 存档槽隔离、二进制进程重启与旧档迁移必须覆盖。

### 5.1 瞬时预留与保存

- 持久化存储中的物品数量始终是唯一库存数。一个生产工作者对投入的预留是运行时 claim，不是第二份物品，也不单独写入世界存档。
- 保存时，尚未从 storage 转移到 cargo 的预留可被视为释放；读档后根据仍启用的订单重新查询库存并预留。
- 已从 storage 成功转移到 colonist cargo 的投入随既有 ColonyState cargo 正常持久化。读档后若订单仍有效，生产工作候选应能识别该 colonist 持有的匹配输入并恢复其送往工作坊的任务；订单失效时，cargo 仍归殖民者，不得删除。
- 未完成的单个生产工作周期及其运行时 work claim 不持久化；订单配置和已提交的完整生产批次持久化。这样既避免保存半提交事务，也不需要把临时 reservation 状态写入存档。

## 6. 不做什么

- 不实现大型仓储区域绘制、复杂筛选语言或多级存储优先级编辑器；
- 不实现多配方工厂、流水线、传送带、管道、无人机；
- 不实现电网、燃料、温度、质量或耐久生产链；
- 不实现全局资源池或远距离自动补给；
- 不重写工作系统、ChunkStreamer、导航或整个 ColonyState；
- 不为了这个功能引入 ECS 改造。

## 7. 实施拆分

1. **短差距审查：** 对当前 `main` 核对 SDD-04 与代码接口，确定 storage/production 最小增量。
2. **存储垂直切片：** 完工建筑、存储账本、自动搬运入库/取出、容量/过滤、存档迁移与数量守恒。
3. **生产垂直切片：** 单配方、投入预留、工作周期、原子生产提交、产物落地。
4. **实际消费者子切片（后续决策）：** 明确木板的真实玩法用途、世界表现与旧蓝图材料兼容方案；产品边界确认后再接入既有 hauling/construction 或其他现有系统。
5. **最终玩家流程验收：** 从正式主菜单新世界完成“采集 → 入库 → 生产 → 产出 → 实际使用”整条链，保存、退出并由新进程读档验证。首个存储/生产技术切片的独立测试不能代替此最终验收。

每一阶段按风险运行相关专项；最终整合阶段运行完整受影响回归和真实 GUI 路径。

## 8. 验收门槛

- 没有可用存储设施时，地面物品不消失，玩家能看到原因。
- 存储容量、接受规则和距离会影响搬运选择；不可达目标不会造成永久占用。
- 两名殖民者竞争同一堆物品时不会重复搬运；两名搬运者同时面向剩余容量不足以容纳两者货物的存储设施时，交付时的容量复核必须阻止超容/负数/丢失，失败者保留 cargo 并重新寻址或安全放下。
- 入库、出库、生产扣料和产出提交都有故障注入或等价负向测试，证明数量守恒。
- 生产只能在完工设施中进行，未完成设施不发布工作。
- 暂停、命令中断、目标失效、存档和读档都不会造成物品复制/丢失。
- **首个存储/生产技术切片：** 木板作为真实 ground item 产出，能够再次搬运/入库，并在区块卸载、存档读档和槽位切换后保持唯一归属与数量守恒。
- **Issue #55 最终闭环：** 在单独确定真实消费者及必要的世界/存档语义后，证明木板确实进入并改变一个已实现的玩法系统；不得把“产出已落地”当作“已被实际使用”。
- 存储和生产内容在区块卸载/加载、存档槽切换与新进程重启后正确恢复。
- 提供正式 GUI 操作录像或截图、各测试日志、退出码、断言摘要及精确测试 HEAD。

## 9. 当前独立审查发现与未决事项

### 已确认的实现约束

1. **不能漏算已交付施工材料。** 当前 `ColonyState.deliver_material()` 把材料加入建筑的 `delivered` 字段，且注释明确为“accepted, not consumed”；`advance_construction()` 只检查材料是否齐备并推进施工，不会在施工过程中从该账本扣除。因此 MVP-05 的守恒账本必须把 `building.delivered` 视为已提交给施工目标的独立归属，不能只计算 ground + cargo + storage。
2. **新增 production job 可以向后兼容。** 当前 WorkSettings v5 的缺失 priority 是 0；旧 `jobs` 列表只做未知/重复项校验，不强制列出未来新增的全部 job。应通过旧 v5 存档回归验证，不为一个可缺省字段做无必要 schema bump。
3. **生产/存储仍需要 ColonyState 子 schema 扩展。** 当前 ColonyState v5 已经承载 buildings、research、cargo、food、energy；存储库存和生产订单可优先附着到稳定 building ID 的现有记录里，再明确从 v5 补空状态的迁移。根 WorldSave 当前 v4，只有根结构改变时才考虑升级。
4. **美术不是已完成的接线。** 当前 BuildingView 仅绘制 research_bench、wood_wall、wood_door；`workshop` 与 `wood_floor` 资产列在 REGISTERED_NOT_PAINTED，尚未被现有建筑类型使用；当前建筑资产目录没有 `wood_storage`。所以 proposed `wood_storage` 必须明确视觉资产/占位方式；不能声称这些建筑已经可用或只需改 BuildingTypes 即自动显示。

### 尚需在实施规格中收敛

- **存储账本形状：** 推荐挂在 ColonyState 对应 building record，使用一种容量单位（建议整数物品数）；暂不做存储区域。
- **搬运接口：** 当前 hauling provider 只服务蓝图材料。MVP-05 应最小泛化目标查询/提交，使它能送货到 storage，同时继续保留 blueprint pickup/deliver，不引入第二套 scheduler。
- **生产取料路径：** 生产者必须 storage → cargo → workshop 实际走路；持有货物被打断后，利用订单状态与现有 cargo 做可恢复的目标重派，不依赖持久化旧 Node/claim 引用。
- **事务边界：** 入库/出库复用当前 ground/cargo snapshot rollback 模式；storage → cargo 和 cargo → ground output 各有明确快照回滚。仅在现有边界无法保证数量守恒时才扩展必要快照，不先写通用 transaction framework。
- **保存恢复：** 生产 order/已提交批次数持久化；瞬时 storage reservation 与 work claim 不持久化，读档后重建。若 worker 已将材料拿入 cargo，cargo 必须跨进程保留，并能在订单仍有效时重派该生产任务。
- **施工消耗：** 当前 building.delivered 是持久化提交量，施工只检查齐备；本阶段不改变其现有语义。木地板作为输出用途的确切语义需要核实：若它是地表覆盖层，不能未经验证就把普通 building footprint 当作 terrain overlay。
- **生产工作入口：** 新增 `production` job 需同步 UI/priority/help/translation；旧工作身份默认关闭。不能只加 scheduler enum 而漏掉玩家配置/可读性。
- **原型资产：** 木工作坊与木地板可先核对已有已导入资产；存储建筑无现成对应资源，属于需要显式安排的视觉依赖，而不是隐藏前置。

审查结论：**目前提案方向可保留，但文档必须以当前 main 状态、上述物品归属边界和 schema 事实作为实施依据。** 本 PR 仅为 Draft 文档；未运行 Godot，不代表存储/生产功能已实现或验收。
