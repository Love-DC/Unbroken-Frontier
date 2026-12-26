# UF 重构批次 0：边界、契约与验收

基线：`8fbf5aa94b9c3f6e3911ac65bcf69513101c85f5`。配套：[现有殖民地工作流](../technical/issue-748-colony-workflow.md)、[系统设计索引](SDD-INDEX.md)、[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)。

**状态：供确认。确认前不进入批次 1，不派生产代码改动，不合 #1007/#1009。** 例程和签名是行为契约，不要求机械照搬命名或另建一套运行时。开发期只用新档验收，不保留旧档、旧 ID 或双读兼容，测试不接触日常目录。

## 已核的依赖基线

| 路径 | 当前事实 | 必须消除的依赖 |
| --- | --- | --- |
| 入库 | `ColonyExploration._apply_storage_deposit_cycle` 先自行重算满仓，再调用 `ColonyState.can_accept_storage`；手动的菜单预检和到达复核跨多个方法。 | 一个只读资格结果；一次共同领域执行委托原账本原子提交；不从状态视图反算容量。 |
| 生产 | 手动指定与自动派工已经共享生产候选和最终生产回调；工作候选、取料、产出事务、菜单仍集中在控制器。 | 不另造生产事务。抽出原共用流程，控制器删除对应实现并委托。 |
| 规则 | `manual_storage_intake.gd` 已抽出手动资格/快照，不负责自动策略和写入。内容已有 `active_content.gd`、`item_definition.gd`、建筑和配方索引。 | 避免新增硬编码物品白名单、重复装配或把场景节点注入纯规则。 |
| 调度、世界、存档 | `work_scheduler.gd`、`navigation_service.gd`、`fog_controller.gd`、`chunk_streamer.gd`、`world_save.gd` 已存在；模块存在不能证明所有调用都绕开控制器或内部状态。 | 只修改对应批次实际验证到的路径；不并行改共享模块、不假宣称全仓扫过。 |

## 确认后冻结的契约

- **内容注册表**：用稳定 ID 解析物品、配方、建筑、作物，仓库接受项读取定义。新增兼容原料仅变更 JSON 和注册表装配，不改 UI、仓储和工坊代码。
- **账本**（复用 ColonyState）：只读实有/可用/预留；deposit/withdraw/transfer 按实际接受数量提交。reserve 绑定 work ID；commit/release 不得重复扣量。原子写入或保持原状。快照只声明本模块拥有的数据。UI 不持有可写账本对象。
- **领域命令**：查询和提交共享资格，返回稳定的结果和原因；到达时复核实际状态。手动/自动选工策略可分别存在。自动预留食物空间、手动互动格与可见性属于调用策略，不能复制出第二套容量或提交规则。
- **调度器**：拥有 submit/tick/cancel/query 及状态迁移。Created→Queued→Assigned→Executing；暂停可进入 Interrupted/Resuming；结束是 Completed/Failed/Cancelled。取消只走一个入口并释放该工作预留。领域仅供应开始、暂停、继续、结束、取消的业务动作。
- **世界**：可见性与能否交互由世界查询入口暴露。领域不导入迷雾实现。UI 不直接查内部 Fog；控制器只转发输入、推进时序和连接场景。
- **存档**：收集、恢复各模块快照，不修玩法、不回写历史格式。跨域逻辑进入领域用例，不放到 UI、Save 或全局 Manager。

## 白名单（生产代码批准前冻结）

| 角色 | 写范围（第一批提案） | 明确禁止 |
| --- | --- | --- |
| 主负责人 | 共享接线文件 `godot/scripts/dev/colony_exploration.gd`，按一个子域串行接线 | 一次兼任所有模块、直接改 main、顺手重构其他玩法 |
| 账本 | `godot/scripts/world/colony_state.gd` 与本域契约测试，先确认 Codex 认领 | UI、寻路、调度、账本第二数据源 |
| 仓储／生产 | `godot/scripts/world/manual_storage_intake.gd`、`production_input.gd` 及本域测试；新模块具体路径须先确认 | 控制器、账本内部、旁路扣料 |
| UI | `godot/scripts/ui/player_hud.gd`、`player_text.gd`；仅本批仓储视图 | 自算资格、直接写账本 |
| 存档 | `godot/scripts/world/world_save.gd` 与快照往返用例，先确认 Codex 认领 | 替账本修业务数据、改存档格式以外的旧路径 |
| 验收 | 批次 0 确认具体脚本路径后限对应测试；优先复用有正反场景的现成用例 | 改生产代码、发布私有源码/存档或原日志 |

所有人只读其依赖；需要越界先停并报告。待确定的新接口或文件不算默许。批次 2 的 `work_scheduler.gd`、批次 3 的 `fog_controller.gd` 与区块等文件本批禁止改。

## 验收骨架与停止条件

1. **依赖扫描**：对新领域模块检查 preload/load/extends 明确边，不准指向 UI、控制器、Save 玩法或具体 Fog 实现；记录现有违规基线，禁新增。脚本用一条允许和一条禁止边作负/正对照；不能把字符串匹配称为识别动态调用。
2. **契约**：空仓正常入库、满仓留货、部分入库、预留不算新增实物；同一工作取消只释放一次。准备并复用 `test_full_store_retry_window.gd`、`test_manual_ingot_intake_window.gd`。候选 #1007 精确 `94773884`；#1009 `3d8438c9` 只作参考，不算当前主线。
3. **黄金路径**：同一新档两种入仓入口、同定义原料、预留→取料→出货，并在另一任务取消/释放。记录地面、随身、库存、已消耗和产出。反例是定义一变又要改菜单或账本逻辑，应判失败。早前受控仓炉实证不替代此同档验收。
4. **存档往返**：写新档、实际退出、独立重开，比较各模块快照中的库存、预留、工作和世界状态。没有合法原生入口就标明未跑；CI 无 runner 不能算失败或通过。
5. **后续批次**：第 2 批统一取消/中断/恢复/提交后，各验一个建造、居民、农业用例；第 3 批验证关闭迷雾后的采集、建造和存读档，再替换一个世界机制。各批需独立可回退。接口变更、缺覆盖或上批不绿时不越级。

## 批次 0：静态扫描结果

基线：`8fbf5aa94b9c3f6e3911ac65bcf69513101c85f5`。读取下列七个完整文件（控制器按行分段读取，同一 blob），计数为明确的 `preload("res://…")`、`load("res://…")` 和字面路径 `extends` 的引用次数（同目标多处出现分别计数）。

| 文件 | 显式路径引用 | 对批次 1 的约束 |
| --- | ---: | --- |
| `manual_storage_intake.gd` | 0 | 仓储规则候选无显式路径引用 |
| `production_input.gd` | 1 | 唯一显式依赖 work_settings.gd:5；没有 UI、控制器、存档、迷雾依赖 |
| `colony_state.gd` | 15 | 仅作基线，不扩大第一批写入范围 |
| `world_save.gd` | 18 | 仅作基线，不扩大第一批写入范围 |
| `player_hud.gd` | 7 | 仅作基线，不扩大第一批写入范围 |
| `player_text.gd` | 8 | 仅作基线，不扩大第一批写入范围 |
| `colony_exploration.gd` | 37 | UI/存档/迷雾依赖留在接线侧，不随玩法代码迁入领域模块 |

共 **86** 次字面路径引用。控制器现有接线：`fog_controller.gd:16`、`world_save.gd:22`、`player_text.gd:67`、`player_locale.gd:68`、`berry_orders.gd:412`。规则样例实跑 **4/4**：允许 work_settings；拒绝领域直接依赖 Fog、UI 或 WorldSave。这不是运行时契约测试，扫不到动态加载、全局类名引用和回调传入的对象；也没有宣布整个仓库无耦合。生产实现、Godot 行为测试、同新档验收均未开始，不进入批次 1。

## 复用验收入口，不重写夹具

- `godot/scripts/dev/production_driver.gd:971–1004` 的 `storehouse` 模式已编写“原仓供料→工坊产出→搬回原仓”的断言（夹具注入原料，不验证右键、不验证独立冷读）。入口：`godot --path godot res://scenes/dev/production_test.tscn -- --uf-production-mode=storehouse`，使用隔离的新 `user://`。
- `test_wood_storage_intake.gd:167–183` 已有原生界面和账本序列化断言；`test_single_named_plank_window.gd:209–271` 已有真正右键、缺料、扣料和产出断言。本轮仅核对用例，未运行 Godot。
- 实施时只缺一个同新档串联用例：以数据定义的新兼容料完成真实右键入仓，从该唯一原料仓扣料，产出搬回同仓，退出进程后重读同槽并比对数量。不能把几个不同夹具拼起来当通过。

## 白名单复核：补齐两条边界

独立复核读取了同一 main SHA 的 79 个非测试 world/ui/rules 脚本和完整控制器，未扫描全部 dev 脚本，也不是动态调用图。控制器直接调用入库资格 4 处、入库 7 处、出库 5 处；这些是线索，不意味着 7 处都属于本批手动/自动搬运路径。

1. **新兼容原料用隔离测试夹具。** 验收作者只写现有测试夹具目录和验收脚本，不改生产注册表。借现有装配入口装载测试数据；实际文件路径随实现 PR 明示。若现有入口做不到，先停并协调，不把 `active_content.gd`、`official_mods.gd` 或 `world_save.gd` 默许进写集。实际 `active_content.gd:42–56` 有全局可写注册，后两处已有临时装配和恢复的调用，不能当成纯读取。
2. **产出落地仍走原区块接口。** 控制器 17989/17996/18005 已有地面产物交接；所有权最终在 `chunk_streamer.gd` / `chunk_data.gd`。这一批复用原入口，不改区块和货物存档，不由工坊写区块内表。

### 新物品验收不能复用旧物品 ID（17:00 定时核对）

核对了 `docs/creators/example/garden.flax.json` 和 `garden.mill.json`：亚麻植物没有声明独立产物，配方消耗现有 `plant.material` 产出 `wood.plank`。主线 `building_types.gd:445–453` 也会给消耗该纤维的配方增开木仓接收项。旧园艺用例即使通过也不能证明新物品数据可贯通。新用例必须用隔离夹具的新 ID：注册、仓库声明接受、配方输入指向同一 ID。负对照保留注册与配方，仅从测试仓库接收声明移去该 ID，检查菜单和执行都拒绝且库存不变；不修改产品目录或添加特判。当前仅核对源码与示例，未执行 Godot。

### 黄金路径：复用原生木榫夹具，先验证负对照能加载

- **固定 SHA 源码已核**：`docs/creators/material-cabinet/garden.joinery.json` 注册了独立的 `game.wood_peg`、`game.joinery_kit` 和两道配方。`godot/scripts/dev/test_authored_cabinet_window.gd:169–262` 的普通模式包含原生派工、自动搬木榫入柜、第二工坊从柜取料并产生成品；`:265–335` 的 `--manual-deposit` 模式包含右键入仓、过期菜单、到达时满仓、部分入仓，起始随身货是受控注入。两个模式互相独立，不算同档闭环或冷读证据。
- **合法对照**：沿用 `test_authored_exact_retrieve_window.gd:9–25` 在隔离测试目录生成两种清单。正例 `accepts=[game.wood_peg, game.joinery_kit]`；负例 `accepts=[game.joinery_kit]`，使用另一个全新测试目录，保留两项注册及配方，只有接受项不同。原清单只有一个接受项，直接删除会变成空数组，在 `building_extension.gd:29–37` 就被拒，不能拿它证明运行时拒收。用清单结构核对两项合法长度、已注册引用、配方链、唯一差异与预期接收名单，共 5/5；未调用 Godot 加载器。
- **待实现/待实跑**：正例同一新档做真实右键入仓和独立的自动入仓，确认第二工坊只从指定柜取材，成品实际搬回同柜；另有预留后取消用例。保存后退出进程，用正例原清单重开同槽，核对数量、身份与预留。负例先证明清单正常加载，再验证定点菜单不提供动作、账本拒绝、货物和柜库存不变。既有原生方式和受控夹具分别报告，不冒充正常开局无注入的通关。

### 原子拒绝：增加货堆身份断言，不能只对总数

- **固定 SHA 源码推导**：`colony_exploration.gd:17415–17428` 当前先移走随身货，遇到 `storage_add` 注入故障再调 `add_cargo` 补偿；`colony_state.gd:1480–1523` 显示整堆移走会退役旧 ID，补回时会分配新 ID 并增加 `next_cargo_id`。这不是正常游玩已复现的问题，也和途中仓满的前置拒绝不同。
- **可执行验收目标**：在已有 `storage_driver.gd:444–462` 整堆故障用例加一次前后快照：随身货 `cargo_id`、物品 ID、数量、`next_cargo_id` 和目标柜内容都应不变；原计数断言保留。先在固定基线记录实际结果，再验证候选，不把预期差异写成跑过。仅加强验收规格，未修改测试或生产代码、未派实现、未合并。
