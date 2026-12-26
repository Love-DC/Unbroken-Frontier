# UF 科技数据化与解锁注册表规格（SDD-08 对齐切片）

**版本：v1.0（2026-12-26）**  
**状态：** 技术规格 v1.1（2026-12-26 审查澄清：T1 显示字面、设施校验边界与开放 PR 统计口径；见 §10）。只定数据 schema、注册表所有权、纯函数接口、切片准入与回退；不改数值、不改代码、不改存档。  
**源码基线：** `main` `3377de5d`（2026-12-26，#1133）。  
**已批准依据：** [科技、工业与能源 v0.1](../../game-design/technology-industry-and-energy.md)（科技 JSON：稳定 ID、名称描述、前置、研究工作量、设施、可选真实材料、解锁内容、分类）；[官方基础内容 v0.1](../../game-design/official-foundation-content.md)（实施优先看已批准基础内容）；[#1114](https://github.com/Love-DC/Unbroken-Frontier/issues/1114) 07:20（建筑与空间经营 v0.2 已批准，科技解锁属其实施范围）。  
**关联：** [#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)（技术设计积压）、[#1137 进度与时长契约](work-progress-and-duration-contract.md)（研究阈值/进度单位约束）、[SDD-03 现状对齐](building-and-construction.md)、[#1138](https://github.com/Love-DC/Unbroken-Frontier/issues/1138)（`ProgressUnits` D1）。

---

## 1. 目标与非目标

**目标：** 把当前硬编码在 `ResearchTree` 的三个科技节点迁到内置 JSON 数据，并把“科技解锁了什么”（建筑、配方、能力）从散落的 `BuildingTypes.unlock`、`ColonyState.is_unlocked(TECH_STOCK_PLANNING)`、控制器常量与 HUD 名称表，收拢为一个**可查询、可校验、确定性**的解锁注册表；纯函数数据模块先行、可独立验证，不触碰 `colony_state.gd` 窗口。

**非目标（已批准但不在本规格首批切片）：**
- 不改变任何数值或行为：科技 ID、`work_seconds`（100/50/150 模拟秒）、前置、`manual_only`、`reward`、研究台 1.25 遮蔽系数、研究台研究循环、自动焦点候选全部保持不变；任何数值迁移归 #1110 切片且须在 #1137 D2 之后。
- 不实现研究队列、多设施协同研究、研究材料真实扣除、新科技节点、新配方/建筑解锁、新 UI；JSON 为这些保留字段但在 v1 校验中拒绝启用未实现语义（见 §5 `materials`）。
- 不改存档 schema：研究账本仍由 `ColonyState` 以 `research {unlocked:[], progress:{}}` 持有并校验。
- 不改 MOD 协议：`official_mods.gd` 的 `FIELDS` 与 `content` 本次不加入 `techs`；MOD 科技扩展是独立后续切片（§7 T4），须另行准入。

## 2. 当前源码事实（基线 `3377de5d`）

| 项 | 现状 | 文件 / 位置 |
|---|---|---|
| 科技节点表 | 3 节点硬编码 `_NODES`：`deep_drilling`（前置 `[]`、100 s、显示 "Deep Drilling"）、`stock_planning`（`[]`、50 s、`manual_only`、reward "Maintain a stock of at least four planks"）、`ground_penetrating_scanner`（`["deep_drilling"]`、150 s） | `godot/scripts/world/research_tree.gd`（86 行；无 JSON、无描述、无分类、无设施、无解锁清单） |
| 查询 API | `is_known`、`all_ids()`（排序）、`is_manual_only`、`reward_label`、`prereqs`（排序副本）、`required_seconds`、`display_name`（未知返回 id）、`prereqs_met(tech, unlocked)`（未知永假）；常量 `TECH_DEEP_DRILLING`、`TECH_SCANNER`、`TECH_STOCK_PLANNING`、`SHELTERED_BENCH_FACTOR=1.25` | 同上 |
| 研究状态所有权 | `ColonyState._unlocked`（集合）与 `_progress`（秒）；`is_unlocked`、`unlocked_ids`、`progress_of`、`research_fraction`、`can_research`、`available_research(include_manual=false)`、`add_research_seconds`（未知/已解锁/缺前置/非正/非有限拒绝；到线 `_unlocked[id]=true`、`_progress[id]=required`） | `godot/scripts/world/colony_state.gd` |
| 研究进度写者 | 控制器 `_apply_research_cycle`：要求科研台已完工、居民在交互格、按住/工作周期 × `research_bench_is_sheltered ? 1.25 : 1.0`，调用 `add_research_seconds`；完成清自动焦点与工作 | `godot/scripts/dev/colony_exploration.gd` |
| 科技→建筑解锁 | 6 个建筑在定义中写 `"unlock": "<tech>"`，经 `BuildingTypes.required_tech(type)` / `types_unlocked_by(tech)` 暴露；`ColonyState.can_place` 拒绝未解锁建筑；`reinforced_door`/`deep_driller` → `deep_drilling`；`copper_isolator`/`copper_sawbench`/`copper_work_lamp`/`underground_scanner` → `ground_penetrating_scanner` | `godot/scripts/world/building_types.gd`、`colony_state.gd` |
| 科技→能力解锁 | `stock_planning` 解锁木板储备：`can_start_plank_reserve` 检查 `is_unlocked(TECH_STOCK_PLANNING)`；读档 `output reserve requires researched ordinary production` 同查；控制器自动研究焦点硬编码 `TECH_STOCK_PLANNING` | `colony_state.gd`、`colony_exploration.gd` |
| 科技→配方解锁 | **无**。配方无 `unlock` 字段；`RecipeTypes` 无科技门；`RecipeTypes.seconds_of = base × ActiveContent.work_time_factor` | `godot/scripts/world/recipe_types.gd` |
| HUD 名称 | `player_text.gd` 另存 `deep_drilling/stock_planning/ground_penetrating_scanner` 英文显示名（与 `ResearchTree._NODES.display` 重复） | `godot/scripts/ui/player_text.gd` |
| 数据目录 | `godot/data/tech/` 只有 `.gitkeep`；`godot/data/builtin_items.json` 是既有 JSON 数据先例 | `godot/data/` |
| MOD 内容 | `official_mods.gd` 可声明 `plants/recipes/buildings/items/animals/visibility/work_time_factor`，无 `techs`；`ActiveContent` 无科技数组，`swap` 仅保存并切换 plants/fauna/recipes/buildings/work_time_factor/item_definitions | `godot/scripts/rules/` |
| 独立研究系统模块 | **不存在**（无 `godot/scripts/systems/` 或 `research_system.gd`）；逻辑在 `ColonyState`（账本/规则）+ 控制器（工作时间编排） | — |

**结论：** 目前“科技定义 / 解锁关系 / 显示名”分散在三处（`ResearchTree._NODES`、`BuildingTypes.unlock`、能力与 UI 硬编码），无法统一校验或由数据驱动；研究状态本身已经唯一归 `ColonyState`，本规格**不迁移、不复制**该状态。

## 3. 所有权与设计决策

| 内容 | 唯一所有者（目标） | 说明 |
|---|---|---|
| 科技节点定义（ID、名称、描述、分类、前置、工作量、设施、解锁清单） | `godot/data/tech/builtin_techs.json`，由 `TechCatalog` 解析校验 | 纯配置；不写存档、不随存档变化 |
| 解锁关系（科技 → 建筑/配方/能力） | 同一 JSON 的 `unlocks`（前向声明）；`TechCatalog` 建反向索引 | T1 仅声明+校验；T3 才成为运行时门的来源，`BuildingTypes.unlock` 等旧字段届时删除或降为只读校验快照，不得双权威 |
| 研究进度与已解锁集合 | `ColonyState`（不变） | 仍为唯一写入者；`TechCatalog` 不持有/缓存进度或解锁状态 |
| 运行时阈值（研究工作量秒） | T1/T2 仍 `ResearchTree.required_seconds`（T2 起委托 `TechCatalog.required_seconds` 读 JSON，值逐位保持 100/50/150） | 不写存档；数值调整归 #1110；受 #1137 阈值不变量 `ε < required ≤ 1e6` 约束 |
| 研究材料消耗、队列、多设施 | 未实现，不设所有者 | JSON v1 必须留空（§5），不伪造能力 |

- `TechCatalog` 为纯静态、**无状态**模块：不声明 `static var`、不缓存解析结果、不 `preload` 游戏脚本、不读写存档/场景/全局；输入 `techs` 字典只读，所有返回数组/字典为新副本（调用者修改不影响内部数据）。T1 甚至不读磁盘：`parse(text)` 接收 JSON 文本，运行时文件加载由测试或 T2 门面负责（测试可用 `FileAccess` 读常量路径）。
- **T1 与运行时并存边界：** T1 合入后 JSON 与 `TechCatalog` 尚未被运行时调用，`ResearchTree._NODES` 仍是唯一运行时来源；两者的一致性由 T1 的单测固定（ID/名称/秒数/前置/manual_only/reward/unlocks 与 `BuildingTypes` 快照逐项相等）。T2 切换时删除 `_NODES` 并由 JSON 提供数据，禁止长期双源。

## 4. 数据文件：`godot/data/tech/builtin_techs.json`（schema 1）

顶层对象（字段严格，未知字段拒绝）：

```json
{
  "schema_version": 1,
  "techs": [
    {
      "id": "deep_drilling",
      "name": "Deep Drilling",
      "description": "",
      "category": "industry",
      "prereqs": [],
      "work_seconds": 100.0,
      "facility": "research_bench",
      "materials": {},
      "manual_only": false,
      "reward": "",
      "unlocks": {
        "buildings": ["deep_driller", "reinforced_door"],
        "recipes": [],
        "capabilities": []
      }
    },
    {
      "id": "stock_planning",
      "name": "Stock Planning",
      "description": "",
      "category": "logistics",
      "prereqs": [],
      "work_seconds": 50.0,
      "facility": "research_bench",
      "materials": {},
      "manual_only": true,
      "reward": "Maintain a stock of at least four planks",
      "unlocks": { "buildings": [], "recipes": [], "capabilities": ["plank_reserve"] }
    },
    {
      "id": "ground_penetrating_scanner",
      "name": "Ground-penetrating Scanner",
      "description": "",
      "category": "exploration",
      "prereqs": ["deep_drilling"],
      "work_seconds": 150.0,
      "facility": "research_bench",
      "materials": {},
      "manual_only": false,
      "reward": "",
      "unlocks": {
        "buildings": ["copper_isolator", "copper_sawbench", "copper_work_lamp", "underground_scanner"],
        "recipes": [],
        "capabilities": []
      }
    }
  ]
}
```

字段规则（`parse` 严格校验）：

| 字段 | 必填 | 规则 |
|---|---|---|
| 顶层 `schema_version` | 是 | 整数 `1`（int 或整值 float）；其他拒绝 |
| 顶层 `techs` | 是 | 数组；元素为对象；未知顶层/节点字段拒绝 |
| `id` | 是 | 字符串，`^[a-z][a-z0-9_]*$`，长度 1..48，唯一；`name` 唯一 |
| `name` | 是 | 字符串，trim 后非空且与原文相等、无转义控制字符，长度 1..48 |
| `description` | 否（默认 `""`） | 字符串，长度 0..280 |
| `category` | 否（默认 `"general"`） | 字符串，`^[a-z][a-z0-9_]*$`，长度 1..24；仅用于显示分组，不参与玩法规则，**具体分类值未由产品冻结** |
| `prereqs` | 是（可为 `[]`） | 字符串数组，无重复、无自引用，每个元素是本文档内已知 `id`；整图必须无环（Kahn 或 DFS 检出循环拒绝）；输出语义为集合，查询返回排序副本 |
| `work_seconds` | 是 | 有限数值（int 或 float），`> PROGRESS_EPSILON (0.000001)` 且 `<= 1_000_000.0`；单位为模拟秒（与现状 `required_seconds` 一致）；当前不乘 `work_time_factor` |
| `facility` | 是 | 非空字符串，建筑类型 ID 格式同 `id`；v1 现有节点一律 `"research_bench"`。**T1 只校验 ID 格式，不校验设施是否存在于建筑目录**（冻结签名只收到科技门控建筑映射 `required_tech_by_building`，其中不含不受科技限制的 `research_bench`；纯静态模块也不依赖 `BuildingTypes`）。内置奇偶测试另断言三个节点 `facility == "research_bench"`；设施/建筑存在性校验归 T2/T3 接入建筑目录时做 |
| `materials` | 否（默认 `{}`） | 必须为空对象 `{}`（v1 拒绝任何非空内容，理由：研究材料消耗尚未实现，不能让数据宣称可用；形状预留为 `{item_id: 正整数}`） |
| `manual_only` | 否（默认 `false`） | 布尔 |
| `reward` | 否（默认 `""`） | 字符串，长度 0..120 |
| `unlocks` | 是 | 对象，键严格为 `buildings`/`recipes`/`capabilities` 三者（缺省拒绝）；各值为字符串数组，每项格式同 `id`，数组内无重复；v1 `capabilities` 仅允许冻结能力 ID `{"plank_reserve"}`；每个能力至多由一个科技声明，映射须与 `validate_unlock_registry` 的 `capability_tech` 参数一致（内置快照：`plank_reserve → stock_planning`）；`recipes` 在 v1 必须为空（无配方解锁实现）；`buildings` 在 `parse` 只校验 ID 格式/无重复，跨表对齐由 `validate_unlock_registry(techs, required_tech_by_building, …)` 校验（T1 的输入只有科技门控建筑映射，不含 `research_bench`；完整建筑目录存在性归 T2/T3） |

- **T1 建筑集合校验边界（v1.1 澄清）：** `validate_unlock_registry` 的 `required_tech_by_building` 是**科技门控建筑**的反向映射（内置快照 6 项：`deep_driller/reinforced_door → deep_drilling`，`copper_isolator/copper_sawbench/copper_work_lamp/underground_scanner → ground_penetrating_scanner`），不是完整建筑目录，也不包含 `research_bench`。T1 的双向相等校验只针对传入映射：每个科技 `unlocks.buildings` 中每个 ID 必须在该映射中且映射到本科技；映射中每个键必须在对应科技的 `unlocks.buildings` 中；映射值必须是 `techs` 已知科技。映射外的未知建筑声明因“本侧多”而失败；映射自身若含不存在的建筑 ID，T1 不另查全目录（存在性由 T2/T3 对建筑目录校验）。不得因 `research_bench` 不在映射中而报错。
- 输入数组顺序不构成语义：`all_ids`、`prereqs`、`unlocks.*`、`technologies_unlocking` 一律返回排序副本；`parse` 的规范化结果按键排序、节点按 `id` 升序排列，`JSON.stringify(parse(text).techs...)` 对同一输入稳定。
- 现有三个内置节点的名称、ID、工作量、前置、`manual_only`、`reward`、`facility` 必须逐项与现状 `ResearchTree._NODES` 相同（`building_research_driver.gd:370-372` 的既有断言继续成立）。**显示名字面以现行 `ResearchTree._NODES.display` 为准**：`Deep Drilling`、`Stock Planning`、`Ground-penetrating Scanner`（第二词 `penetrating` 小写；v1.0 示例曾误写 `Ground-Penetrating Scanner`，v1.1 已改）；任何展示文案变更不属于 T1 奇偶迁移，须在 T2/产品文案切片另议。`category` 值（industry / logistics / exploration）是**暂定显示分组**，不是产品冻结分类，后续产品定稿只改数据不改逻辑。
- `materials`、`description` 的文案、分类细化、配方解锁、额外设施均为后续数据切片；新增科技节点属于新玩法内容，须产品数据裁决，不在本规格自增。

## 5. 接口（T1 冻结；`res://scripts/world/tech_catalog.gd`，`extends RefCounted`，全静态）

```gdscript
const SCHEMA_VERSION: int = 1
const MAX_ID_LENGTH: int = 48
const MAX_WORK_SECONDS: float = 1_000_000.0
const UNLOCK_KINDS: Array = ["buildings", "recipes", "capabilities"]

# 解析并严格校验 JSON 文本。成功：{ok:true, error:"", techs: {id: 规范化副本节点}, order: [排序 id]}
# 失败：{ok:false, error:"<定位到节点/字段的消息>", techs:{}, order:[]}；不做部分接受。
static func parse(text: String) -> Dictionary

static func is_known(techs: Dictionary, tech_id: String) -> bool
static func all_ids(techs: Dictionary) -> Array            # 排序副本
static func prereqs(techs: Dictionary, tech_id: String) -> Array  # 排序副本；未知→[]
static func required_seconds(techs: Dictionary, tech_id: String) -> float  # 未知→0.0
static func display_name(techs: Dictionary, tech_id: String) -> String     # 未知→tech_id
static func description(techs: Dictionary, tech_id: String) -> String
static func is_manual_only(techs: Dictionary, tech_id: String) -> bool
static func reward_label(techs: Dictionary, tech_id: String) -> String
static func prereqs_met(techs: Dictionary, tech_id: String, unlocked: Dictionary) -> bool  # 未知→false
static func unlocks_of(techs: Dictionary, tech_id: String) -> Dictionary   # {buildings:[],recipes:[],capabilities:[]} 排序深拷贝；未知→三个空数组
static func technologies_unlocking(techs: Dictionary, kind: String, content_id: String) -> Array  # 排序科技 id；kind 非法→[]
static func unlocked_content(techs: Dictionary, unlocked: Dictionary) -> Dictionary  # 已解锁已知科技的 unlocks 并集，三类分别排序去重；忽略未知/非 true 项
# 交叉校验：required_tech_by_building {building_id: tech_id}（仅科技门控建筑；内置 6 项）、capability_tech {capability_id: tech_id}、recipe_tech {recipe_id: tech_id}
# 双向相等：科技 unlocks.buildings 的并集与 required_tech_by_building 的键集合相等且每个建筑映射到声明它的科技（任一侧多/少/映射不同都报错）；
# capabilities/recipes 同理；未知 id、空值、非字符串一律报错。T1 不查 research_bench/facility 是否在某建筑目录（设施存在性归 T2/T3）。
# 返回 {ok: bool, error: String}
static func validate_unlock_registry(techs: Dictionary, required_tech_by_building: Dictionary,
        capability_tech: Dictionary, recipe_tech: Dictionary = {}) -> Dictionary
```

## 6. 切片、文件范围与准入

| 切片 | 内容 | 允许写文件 | 状态 / 依赖 |
|---|---|---|---|
| **T1** | `TechCatalog` 纯函数（parse/校验/查询/注册表交叉校验）+ `builtin_techs.json` + 独立单测（构建 `ResearchTree`/`BuildingTypes` 现状快照做奇偶校验与正反例），注册进 Core 测试名单 | 新：`godot/scripts/world/tech_catalog.gd`、`godot/data/tech/builtin_techs.json`、`godot/scripts/world/test_tech_catalog.gd`；改：`tools/check-colony.ps1`（仅 Core `foreach` 名单加 `'tech_catalog'`） | **Ready**（见 §8）。不触碰运行时、存档、UI、控制器、`research_tree.gd`、`building_types.gd`；`check-colony.ps1` 与 #1138 均追加一个名字，后合入者按序 rebase 追加，不覆盖他人条目 |
| **T2** | `ResearchTree` 门面切到 JSON：删除 `_NODES`，`required_seconds`/`all_ids`/`prereqs`/`prereqs_met`/`is_manual_only`/`reward_label`/`display_name`/`is_known` 全部委托 `TechCatalog` 解析内置文件；常量与接口不变 | `godot/scripts/world/research_tree.gd`（+ `tech_catalog.gd` 如需小修，须在 PR 列明） | **Blocked**：依赖 T1；`research_tree.gd` 有历史草稿 #1034（12-22，38 文件）触及，须先确认该草稿不先行合入/被清理；不改数值所以不受 #1137 顺序门约束，但不得与任何数值改动混合 |
| **T3** | 解锁注册表成为运行时门：建筑/配方/能力门读注册表索引；移除/降级 `BuildingTypes.unlock` 等重复声明 | 需另立接线规格（涉及 `building_types.gd`、`colony_state.gd`、`active_content.gd`/加载门面、HUD 名称） | **Blocked**：依赖 T2、#1136 S1 窗口结束、与 #1007 串行、单独技术准入 |
| **T4** | MOD 科技扩展（manifest `techs`、`ActiveContent` 世界域 techs、保存探测回退、移除科技的旧档策略） | 另行设计 | **Not Ready**，不预写协议 |

**T1 验收：**
- 无头直跑 `--script res://scripts/world/test_tech_catalog.gd` 输出 `[TECH_CATALOG_RESULT] total=<N> failed=0 ok=true`；已加入 `tools/uf.ps1 -Task Core` 名单（`industrial_survival` 的 #1135 过期断言是已知基线，与本切片无关）。
- 内置文件解析成功且与现状奇偶一致：`all_ids() == ["deep_drilling", "ground_penetrating_scanner", "stock_planning"]`；名称（`Ground-penetrating Scanner`）、`facility == "research_bench"`、`work_seconds` 100/150/50、`prereqs`、`manual_only`、`reward` 与 `ResearchTree` 现表逐项相同；`unlocks.buildings` 与 `BuildingTypes.required_tech` 反向快照一致（两个科技共 6 个建筑）；`unlocks.capabilities == ["plank_reserve"]` 对应 `stock_planning`；`validate_unlock_registry` 对内置文件与现状快照（`required_tech_by_building` 6 项、`capability_tech = {"plank_reserve": "stock_planning"}`、`recipe_tech = {}`）返回 `ok=true`（不得因 `research_bench` 不在建筑映射而失败），并覆盖多一侧/少一侧/映射不同/未知 id 的失败例。
- 查询覆盖：`unlocked_content` 对 `{}`、`{deep_drilling}`、`{ground_penetrating_scanner}`、`{deep_drilling, ground_penetrating_scanner, stock_planning}` 的并集、去重与排序；`technologies_unlocking` 双向可查；未知科技各 API 的约定返回值；返回副本被修改后原 `techs` 不变。
- 负例（逐项至少 1 例）：非法顶层/schema、未知字段、缺必填字段、坏 ID/超长 ID、重复 ID/名称、`prereqs` 未知/自引用/重复/成环、`work_seconds` 非数/非有限/≤ `2*PROGRESS_EPSILON`/`> 1e6`、`facility` 空或坏格式（不测未知设施，T1 不查存在性）、`materials` 非空（拒绝）、`unlocks` 缺键/多键/重复项/非法 kind、`recipes` 非空、未知 capability、非字符串数组项、`schema_version` 为字符串或整值 float 的边界（`1.0` 接受，`1.5` 拒绝）。
- 无状态与纯函数：测试静态扫描 `tech_catalog.gd` 无 `static var`、`preload`、`FileAccess`、`get_node`；同一输入重复 `parse` 得到等价结果，输出顺序稳定；输入乱序节点/前置/解锁数组不影响查询结果。
- 不改 `research_tree.gd`、`colony_state.gd`、`building_types.gd`、`recipe_types.gd`、`active_content.gd`、`official_mods.gd`、`player_text.gd`、控制器、存档或既有测试；不改任何数值；测试退出码 0。

## 7. 回退

- **T1 回退：** 撤销该 PR 即删除新增文件与 `check-colony.ps1` 一行；运行时从未调用，无存档/行为影响。
- **T2 回退：** 恢复 `ResearchTree._NODES` 即回到硬编码；存档格式与数值未变，读写无迁移。
- **T3 回退：** 按届时接线规格的回退；设计上不涉及存档迁移（解锁状态仍在 `ColonyState`）。
- **T4 回退：** 另行定义。

## 8. T1 Ready 任务（可直接认领）

- **目标：** 实现 §4/§5 的 `tech_catalog.gd`、`builtin_techs.json` 与 `test_tech_catalog.gd`，按 §6 T1 验收。
- **文件白名单：** `godot/scripts/world/tech_catalog.gd`（新）、`godot/data/tech/builtin_techs.json`（新）、`godot/scripts/world/test_tech_catalog.gd`（新）、`tools/check-colony.ps1`（仅 Core 名单追加 `'tech_catalog'`）。
- **冲突核对（2026-12-26，v1.1 更新）：** 开放 PR 快照 368 个（356 草稿 + 12 非草稿）中无活跃 PR 写 `tech_catalog.gd`/`builtin_techs.json`/`data/tech/*`；`tools/check-colony.ps1` 仅历史草稿 #973 与 Ready #1138 触及，按 §6 顺序追加不覆盖；不触碰 `colony_state.gd`（#1136 S1 / #1007 窗口）。
- **回退：** 撤销分支提交即可，无运行时残留。
- **不要求：** 不修改 `ResearchTree`、不接运行时、不改存档、不跑公共 CI、不合并 main。

## 9. 证据与限制

- 事实表来自对基线 `3377de5d` 的静态核对：`research_tree.gd` 全文、`colony_state.gd` 研究段与 `can_start_plank_reserve`/读档储备门、`colony_exploration.gd` `_apply_research_cycle` 与自动焦点、`building_types.gd` `unlock`/`required_tech`、`recipe_types.gd`、`active_content.gd`、`official_mods.gd`、`player_text.gd` 研究名称、`godot/data/` 跟踪清单。
- 本规格未改代码、未运行 Godot/测试、未触发公共 CI；T1/T2/T3/T4 均未实施。
- 未冻结项：`category` 分类法（暂定显示分组）、`description` 文案、`materials` 消耗规则、配方解锁语义、多设施/队列规则、MOD 科技扩展与旧档缺科技策略；均待产品数据/后续切片，不在 T1 中发明。

## 10. 修订记录

- **v1.0（`198b4b6d`，2026-12-26）：** 初稿（T1 Ready 规格）。
- **v1.1（审查澄清，2026-12-26，回应 #1141 17:14 两处验收冲突）：**
  1. `ground_penetrating_scanner` 显示名以现行 `ResearchTree._NODES.display` 为准，示例 JSON 改为 `"Ground-penetrating Scanner"`（第二词小写）；T1 奇偶测试以 `ResearchTree.display_name()` 对照，不改玩家可见文案。
  2. 明确 T1 `validate_unlock_registry` 只按传入的科技门控建筑映射 `required_tech_by_building` 做双向相等校验，不校验 `facility`/`research_bench` 或完整建筑目录存在性；内置奇偶测试另断言 `facility == "research_bench"`；设施/建筑全目录校验归 T2/T3。
  3. `work_seconds` 下界随 #1137 v1.2 收紧为 `> 2*PROGRESS_EPSILON`；更新开放 PR 统计口径（368 个开放 = 356 草稿 + 12 非草稿）。
