# MVP-02C-A 建筑与研究基础：实现与证据

分支：`feat/mvp-02c-a-build-research`（基线 `main`@`8d7594a`）
测试 HEAD：见 `docs/technical/evidence/mvp02c-a/RUN_HEAD.txt`
依据：Issue #6、`docs/production/specs/mvp-02c-underground-mining.md` §3.1
环境：Godot `4.7.2.stable.official.ed1daf0bf`、Windows、本机实际运行

---

## 1. 目标与范围

本阶段只交付"建筑与研究基础"，也就是 02C-B/C/D 全部行为的地基：

| 交付 | 内容 |
|---|---|
| 建筑注册 | 稳定类型名、占地形状、交互格、解锁前置，全部集中在数据表里 |
| 稳定 ID | `building:<n>`，计数器 `next_building_id` 落盘，且必须严格大于已用最大 ID |
| 放置 / 拆除 | 即时、免费（原型规则），占用冲突拒绝，拆除不回收 ID |
| 研究 | 研究台 + 两个节点，殖民者站在交互格按工作周期累计秒数 |
| 存档 | 根版本 `2 → 3`，新增 `colony_state` 字段 |
| 兼容 | `version 1` / `version 2` 旧档在内存里迁移为 v3，地表矿 / 地面堆 / 探索记忆 / 地形逐项保留 |
| 校验 | 新状态逐条校验、坏档 fail-closed 拒绝、跨进程存档回读 |

**明确不做**（本阶段不引入，也不留半成品钩子）：

- 电网、电力传导、扫描器、深钻机：类型表里只作为 `RESERVED_TYPES` 声明，放置即拒绝。
- 建材消耗与建造时间：放置立即完成，不扣任何资源。
- 完整科技树、物流、通用任务系统：只有两个研究节点，只有一个工作类型新增。
- 地下矿床数据：`underground_deposits` 字段从 v3 起就写进存档，但**必须为空数组**，02C-C 才允许填。

---

## 2. 实现事实

### 2.1 建筑类型表（`scripts/world/building_types.gd`）

纯数据，没有任何模拟逻辑：

| 类型 | 占地 | 交互偏移 | 解锁前置 | 阶段 |
|---|---|---|---|---|
| `research_bench` | `2 × 1` | `(0, +1)` | 无 | 02C-A |
| `basic_generator` / `power_conduit` / `underground_scanner` / `deep_driller` | — | — | — | 保留，不可放置 |

保留类型是**显式**的：`is_known()` 为真但 `is_placeable()` 为假，放置返回
`building type 'basic_generator' is reserved for a later stage`。这样玩家和测试都不会
得到一个"能放下但什么都不做"的惰性建筑——那种建筑以后必须做数据迁移。

`footprint_cells()` 返回 `Array[Vector2i]`（不是 `Array`）：GDScript 不允许对内置值类型做
`as Vector2i`，用 `Array` 迭代时每个元素是 `Variant`，必须靠 typed array 才能拿到真
`Vector2i`。占用检查、序列化顺序都依赖这个"固定行主序"，因此从不依赖 Dictionary 迭代顺序。

### 2.2 研究树（`scripts/world/research_tree.gd`）

| 节点 | 前置 | 需求秒数 | 显示名 |
|---|---|---|---|
| `deep_drilling` | — | 3.0 | Deep Drilling |
| `ground_penetrating_scanner` | `deep_drilling` | 4.0 | Ground-penetrating Scanner |

研究树同样是纯数据：`prereqs_met()` 只回答"前置是否都在已解锁集合里"，**不发放**任何东西。
发放与进度记账全在 `ColonyState`，保证"谁能解锁"只有一个判断点。

需求秒数是规格给定的原型值。测试**不去改这两个常量**，而是改殖民者工作周期
（`set_colonist_work_period()`），这样发布的数值不会为了跑得快而被悄悄调小。

### 2.3 殖民地状态（`scripts/world/colony_state.gd`）

`ColonyState` 是 `RefCounted`：没有节点、没有渲染、没有时钟。控制器驱动工作周期并调用它的
变更方法，它只负责"是否合法"。

**ID 规则**

- 格式 `building:<n>`，`n ≥ 1`，不接受 `building:`、`building:0`、`building:01`、`building:12x`。
- 拆除**不**回收 ID：`place → remove → place` 得到 `building:3`，不是 `building:2`。
- `next_building_id` 落盘，且必须 **严格大于** 存档里已用的最大 ID；回退即视为损坏
  （否则下一次放置会发出重复 ID）。
- 放置被拒绝时**不烧号**：`place_overlap_keeps_counter` 断言计数器仍是 2、建筑仍是 1 个。

**校验清单（`deserialize()` 逐条拒绝并写明原因）**

| 类别 | 拒绝条件 |
|---|---|
| 结构 | 不是对象、缺 `schema_version`、`schema_version` 不是整数或不等于 1 |
| 计数器 | 非整数 / 负数 / 0 / 超过 `MAX_NEXT_ID`(1e6) / 不大于已用最大 ID |
| 建筑条目 | 不是对象、`id` 非字符串、ID 格式错、ID 重复、类型未知或保留、坐标非整数或超 int32 |
| 占地 | 逐格重算，任何一格与已解码建筑重叠即拒绝；占地越出 int32 拒绝 |
| 前置 | 建筑要求的研究未解锁 |
| 研究 | `unlocked` 非数组 / 含未知节点 / 重复；`progress` 非对象 / 键未知 / 值非数字 / 非有限 / 负 / 超过 1e9 |
| 研究完整性 | `progress` 缺少**任一**已知节点即拒绝：写端每个节点都写，"缺键"不等于"0 秒"，缺了只能是截断或手改 |
| 自洽 | 已解锁但累计进度 < 需求秒数（含 1e-6 容差）；已解锁但前置未解锁；**未解锁却已达到需求秒数**；**任何 `progress > 0` 的节点，其前置未全部解锁** |
| 前置进度 | `add_research_seconds()` 在 `prereqs_met()` 通过前不记账，因此"前置仍锁着、后续节点已有进度"不可能由正常游玩产生；哪怕只有 0.001 秒也拒绝 |
| 地下 | `underground_deposits` 缺失或非数组；非空（02C-A 必须为空） |
| 数量 | 建筑数超过 `MAX_BUILDINGS`(4096) |

**fail-closed 的实现方式**：`deserialize()` 先把所有内容解码到局部变量
（`decoded` / `decoded_occupancy` / `decoded_unlocked` / `decoded_progress`），全部通过后才在
最后一次性赋值。任何一步 `_reject()` 都只写 `last_error` 并返回 `false`，**已加载的殖民地状态
一动不动**。反向验证里的 `colony_reject_keeps_state` 就是盯这条。

`last_error` 不是"invalid colony state"这种笼统话，而是具体规则，例如：

```
colony_state is invalid: duplicate building id 'building:1'
colony_state is invalid: building 'building:2' footprint overlaps 'building:1' at (1,0)
colony_state is invalid: research 'ground_penetrating_scanner' is unlocked without its prerequisite
colony_state is invalid: research.progress is missing 'ground_penetrating_scanner'
colony_state is invalid: research 'deep_drilling' has full progress but is not unlocked
colony_state is invalid: research 'ground_penetrating_scanner' has progress but its prerequisite is not unlocked
colony_state is invalid: next_building_id 1 is not ahead of the highest used id 1
colony_state is invalid: underground_deposits must stay empty until MVP-02C-C
```

**序列化形状**

```json
"colony_state": {
  "schema_version": 1,
  "next_building_id": 5,
  "buildings": [{"id": "building:1", "type": "research_bench", "x": 10, "y": 10}],
  "research": {"unlocked": ["deep_drilling"], "progress": {"deep_drilling": 3.0, "...": 0.0}},
  "underground_deposits": []
}
```

`progress` 对所有已知节点都写一条（未开始写 0.0），这样"缺键"和"0 秒"不会混为一谈。**写端这么写，
读端也必须这么验**：早期实现给每个节点预填 0.0 后只遍历存档里实际存在的键，于是删掉一个键就能
静默把进度清零并通过加载。现在 `deserialize()` 显式要求每个已知节点都有键、缺失直接拒绝，并
反向校验"锁定节点不得停在完成阈值上"，两个方向都堵住。

### 2.4 存档 v3（`scripts/world/world_save.gd`）

- `VERSION = 3`，新增 `V2_VERSION = 2`，`LEGACY_VERSION = 1`；`GENERATOR_VERSION` 与
  `SURFACE_RESOURCE_GENERATOR_VERSION` **都不变**（地形与地表矿的生成规则没改）。
- `save_world(..., colony_state = null)`：传 `null` 写一份合法的空殖民地状态，因此"还没有殖民地"
  的调用方也能产出自己的校验器能接受的 v3 文件。
- 写盘后**回读校验**（`_verify_written`）：把刚写的 `colony_state` 用一个临时 `ColonyState`
  重新 `deserialize()`，并比对建筑数量。也就是说，"文件里有个字段"不算成功，"加载器会接受它"
  才算成功。
- 只有回读通过才 `colony_state.modified = false`；保存失败时殖民地保持 dirty，下次重试仍会写入。
- 加载侧：
  - `version not in {1, 2, 3}` → `unsupported save version: %d (supported: 1, 2, 3)`。
  - `version >= 2` 必须有 `surface_resource_generator_version`（沿用 02B）。
  - **v3 缺 `colony_state`** → 损坏，不是"老档"。缺字段绝不静默补空。
  - **v1 / v2 带 `colony_state`** → 损坏。老版本里出现新字段只可能是拼装/篡改，半采纳比拒绝更危险。
  - v1 / v2 → 迁移时在内存里补一份合法空状态，`migrated_from_version` 记录原始版本（1 或 2）。
  - 殖民地校验排在探索载荷之前，但两者都先解码到临时对象，任一失败都不替换 `_modified`。

### 2.5 控制器与殖民者命令（`colony_exploration.gd`、`colonist.gd`）

**殖民者**：新增 `work_kind`（`""` / `mine` / `research`）、`work_building_id`、`work_tech`、
`work_anchor`。研究命令要求站在研究台交互格 `RESEARCH_STATION_RADIUS = 24px` 内：

- 离开锚点 → 该帧不累计（暂停），**进度保留**，回来继续（`research_progress_kept`）。
- 走开 → 命令清空（`research_leave_cancels`），未完成的周期不发放任何东西。

**控制器**：`colony` 是控制器的成员，不属于存档会话对象。原因是会话会在切槽时被替换、在加载失败时
被整个丢弃；殖民地状态若挂在会话里，加载失败就会连带丢掉内存中的合法状态。因此：

- `_bind_initial_session()` 只在 `load_world()` 成功后才采纳 `colony`；失败即 `_enter_load_failure` 并置 `colony = null`。
- `start_new_world()` 重建空殖民地，并取消所有殖民者的工作命令。
- `load_slot()` / 切槽沿用同一规则：目标槽带着自己的殖民地状态提交。
- 工作周期结束时分流到 `_apply_mining_cycle` / `_apply_research_cycle`；研究周期在**提交时**重新
  校验建筑是否还存在、类型是否仍是研究台、殖民者是否仍在交互格、前置是否已满足、是否已经解锁。
  一个周期最多产生一次状态变更（`while work_progress >= work_period` 的积压不会重复发放）。

**热键**：`B` 放置研究台、`X` 拆除光标所在建筑、`R` 让选中殖民者研究下一个可用节点。

### 2.6 渲染与 HUD（`building_view.gd`、`exploration_hud.gd`）

`BuildingView` 是独立的 `Node2D` 覆盖层（与 02B 的 `OreLayer` 同构）：只读 `ColonyState`，
画建筑矩形 + 交互格描边，**只在状态签名变化时** `queue_redraw()`，并暴露 `drawn_buildings`
计数供测试断言"确实画了 2 个"，而不是"控制器说有 2 个"。

**签名必须能区分"看起来一样"的两个存档**。签名由三部分组成：

```
<ColonyState 实例 id> | <next_building_id> | <id>:<type>:<x>,<y> | ...
```

早期版本只有 `建筑数 : 计数器 : id 列表`，假设"坐标变化一定伴随 remove+place，因此计数器
一定前进"。这个假设在换槽时是错的：`load_slot()` 直接把整个 `ColonyState` 实例换掉，两个槽
完全可能都有 `building:1`、都 `next_building_id == 2`、都只有 1 栋建筑，只是位置不同——签名
不变，视图就不重绘，屏幕继续显示上一个槽位的建筑。现在实例 id 和坐标都在签名里，
`set_colony()` 换实例时也主动作废签名。

`drawn_buildings` / `drawn_origins` / `draw_calls` 三个测试钩子都在 `_draw()` **开头**重置，
描述的是"这一帧画了什么"，不是"这个节点一共画过多少次"。

HUD 新增一行：

```
Buildings: 2   Research unlocked: 0/2
Research: deep drilling 13%   [prototype: free build]
```

标题从 `MVP-01 Colonist & Fog` 改为 `MVP-02C-A Buildings & Research`——同一个面板从 02A 起一直
被复用，截图里顶着 MVP-01 的标题却显示建筑与研究，是自相矛盾的证据。

### 2.7 测试场景与驱动（`scenes/dev/building_research_test.tscn`、`scripts/dev/building_research_driver.gd`）

场景与 MVP-01 同构，额外挂 `BuildingLayer` 与驱动节点。驱动四种模式：

| 模式 | 作用 | 槽 |
|---|---|---|
| `full` | 166 项：注册表、放置、拆除、研究、殖民地校验（含前置部分进度）、持久化、拒绝加载、v1/v2 迁移、保存失败保持 dirty、视图换槽与重绘 | `mvp02c_a` / `mvp02c_a_migrate` / `mvp02c_a_legacy` / `mvp02c_a_fail` / `mvp02c_a_reject` / `mvp02c_a_view_a` / `mvp02c_a_view_b` |
| `prepare` | 9 项：建两个研究台、完成 `deep_drilling`、采 1 单位铁、写盘 | `mvp02c_a_restart` |
| `verify` | 独立进程 `--uf-autoload-save` 冷启动回读，并重新保存一次验证 ID 稳定 | `mvp02c_a_restart` |
| `broken-start` | 启动前写坏档，断言 fail-closed | `mvp02c_a_broken` |

`prepare` 会把预期写进 `mvp02c_a_restart_report.json.prepare`，`verify` 读这份预期再比对，
所以"两次进程之间传了什么"是文件里可查的，不是靠口头约定。

坏档不是"随便坏一下"：`BROKEN_ERROR_HINT` 给每种坏档一个**专属诊断串**，断言必须匹配到它，
否则 `b_error_names_the_rule` 失败。否则九种坏档都只报"something is wrong" 也能全绿。

---

## 3. 实测结果

### 3.1 汇总

| 套件 | 命令要点 | 结果 | 日志 |
|---|---|---|---|
| 02C-A 全量（headless） | `building_research_test.tscn --uf-02c-mode=full` | **166/166** | `c_a_full_headless.*` |
| 02C-A 全量（图形 + HUD + 截图） | 同上 + `--uf-mvp-hud` | **172/172**（多 6 项截图校验） | `c_a_full_graphical.*` |
| 跨进程 prepare | `--uf-02c-mode=prepare` | **9/9** | `c_a_restart_prepare.*` |
| 跨进程 verify | `--uf-02c-mode=verify --uf-autoload-save` | **19/19** | `c_a_restart_verify.*` |
| 坏档启动 ×9 | `--uf-02c-broken=<kind>` | 各 **20/20** | `c_a_broken_*.stdout.log` |
| MVP-02A 持久化 | `persistence_test.tscn --uf-persist-mode=full` | **174/174** | `persistence_full.*` |
| MVP-02B 全量（headless） | `ore_loop_test.tscn --uf-ore-mode=full` | **148/148** | `ore_full.*` |
| MVP-02B 全量（图形） | 同上 + HUD + 截图 | **151/151** | `ore_full_graphical.*` |
| MVP-01（headless） | `colony_exploration_test.tscn --uf-mvp-auto` | **31/31** | `mvp01_headless.*` |
| MVP-01（图形） | 同上 + HUD + 截图 | **38/38** | `mvp01_graphical.*` |
| tile budget | `tile_budget_test.tscn` | **28/28**，`budget_exceeded=0` | `tile_budget.*` |
| chunk core | `--script test_chunk_core.gd` | **12/12** | `regress_chunk_core.*` |
| 存档往返 native / vecs | `--script test_save_roundtrip.gd` | 各 **19/19**（新增 5 项殖民地断言） | `regress_save_*` |
| ECS 门面 native / vecs | `--script test_ecs_facade.gd` | 各 **17/17** | `regress_ecs_*` |

### 3.2 关键观测值（全部来自实际运行）

- 全量存档写入后根版本 `version=3`，`surface_resource_generator_version=1`（未变），
  `exploration.version=2`（未变），`colony_state.schema_version=1`。
- `colony_state.buildings` 长度 2，`next_building_id=5`（放置 1/2/3 + 重建 4 → 下一个是 5），
  与内存状态逐项一致。
- `research.progress.deep_drilling = 3.0`（钳制到需求秒数，不是 3.0+ 的浮点残渣）。
- `underground_deposits = []`。
- 视图层实测 `drawn_building_count = 2`。
- 研究周期：`credited=0.400s` = 2 × `WORK_PERIOD(0.2)`，即"整周期才记账"。
- `verify_iron_tile_visible` 在冷启动后等到 `state=2`（VISIBLE）才断言矿量，`remaining=2`、
  地面堆 `ground_count=1` —— 02B 的地表矿与地面堆跨进程完好。
- `verify_exploration_restored` 881 格探索记录恢复。

### 3.3 真实"保存 → 新进程 → 加载"

`prepare` 进程写盘（9/9），`verify` 进程冷启动 `--uf-autoload-save` 回读（19/19）：

```
verify_autoload_ok        true
verify_building_ids       ["building:1", "building:2"] == prepare 记录的期望
verify_next_id            next=3
verify_research_unlocked  ["deep_drilling"]
verify_research_seconds   3.000
verify_scanner_available  ["ground_penetrating_scanner"]
verify_ore_remaining      ore_id=1 remaining=2 ground_id=1 ground_count=1
verify_exploration_restored 881
verify_migrated_from      v3 native load（没有再次迁移）
verify_resave_version     version=3
verify_resave_ids_unchanged  ids stable
```

`verify_no_work_in_progress` 断言冷启动后殖民者没有残留工作命令：命令是运行时状态，不该跨进程复活。

### 3.4 会话内的坏档：拒绝加载不伤当前世界

`broken-start` 覆盖的是"启动时就坏"。玩家中途选一个坏档走的是另一条分支（`load_slot()`），
全量套件里用 10 项断言覆盖：把当前槽的存档复制成"重复建筑 ID"的坏档写入 `mvp02c_a_reject`，
再让控制器去加载它。

```
reject_load_fails              refused: colony_state is invalid: duplicate building id 'building:1'
reject_load_names_rule         the same rule name, not a generic failure
reject_slot_not_rewritten      sha256 unchanged (fail-closed does not "repair")
reject_session_slot_kept       mvp02c_a
reject_buildings_kept          ["building:1", "building:4"]
reject_next_id_kept            next=5
reject_research_kept           ["deep_drilling", "ground_penetrating_scanner"]
reject_session_still_saves     true
```

这一组断言在实现过程中抓到了一个真实缺陷，见第 4 节第 7 条。

### 3.5 九种坏档启动（9 个独立进程，各 20/20）

| `--uf-02c-broken=` | 实际诊断串 |
|---|---|
| `missing-colony` | `missing colony_state in a version 3 save` |
| `duplicate-building` | `colony_state is invalid: duplicate building id 'building:1'` |
| `overlap` | `colony_state is invalid: building 'building:2' footprint overlaps 'building:1' at (1,0)` |
| `bad-research` | `colony_state is invalid: research 'ground_penetrating_scanner' is unlocked without its prerequisite` |
| `id-rollback` | `colony_state is invalid: next_building_id 1 is not ahead of the highest used id 1` |
| `deposits` | `colony_state is invalid: underground_deposits must stay empty until MVP-02C-C` |
| `missing-progress` | `colony_state is invalid: research.progress is missing 'ground_penetrating_scanner'` |
| `locked-full-progress` | `colony_state is invalid: research 'deep_drilling' has full progress but is not unlocked` |
| `locked-partial-progress` | `colony_state is invalid: research 'ground_penetrating_scanner' has progress but its prerequisite is not unlocked` |

后三种是复审补齐的：`missing-progress` 是删掉一个进度键的截断存档，`locked-full-progress`
是锁定节点停在完成阈值上，`locked-partial-progress` 是第四条意见的场景——`deep_drilling`
未解锁而扫描器已有 1.0 秒进度。三者都是运行时无法产生、只能手改的状态。

每种都断言同一组行为：自动加载失败、控制器进入 load-failure、殖民地被丢弃、没有区块被流送/生成、
保存被拒绝且拒绝原因可读、原始文件字节未被改写（sha256 不变）、注入修复后可恢复。

### 3.6 反向验证：新断言确实能抓住旧行为

**本轮（第四条复审意见）：前置部分进度规则注回旧行为**

把 `progress > 0` 的前置检查改成 `if false and ...`，其余代码不动：

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 `full` | 新断言变红 | **164/166**，红的是 `colony_locked_partial_progress_rejected`、`colony_locked_tiny_progress_rejected`；正向 `colony_unlocked_prereq_partial_progress_accepted` 仍绿 |
| 坏档 `locked-partial-progress` | 坏档被误接受 | **8/20**，`b_error_names_the_rule expected 'has progress but its prerequisite is not unlocked' in ''` 等 12 项失败 |

日志：`counterproof_r3_full.*`、`counterproof_r3_broken_locked-partial.*`。两个负向断言分别用
1.0 秒和 0.001 秒，确认规则针对"任何非零进度"，而不是某个碰巧低于完成阈值的数字。

**上一轮（前三条复审意见）：四种旧行为注回去**

| 注入的旧行为 | 期望 | 实际 |
|---|---|---|
| 缺键视为 0 秒 | `colony_missing_progress_*` 变红 | 两条都红 |
| 锁定节点允许满进度 | `colony_locked_full_progress_rejected` / `_over_progress_` 变红 | 都红 |
| 签名不含实例与坐标 | `view_signature_distinguishes_slots` 变红 | 红，detail 是 `1:2:building:1 vs 1:2:building:1` |
| `_draw()` 不清零计数 | `view_forced_redraw_count` 变红 | 红，`drawn=256 buildings=1` |

全量 **154/163**（9 条红），两个新坏档各 **8/20**（坏档被接受，诊断串为空）。
日志：`counterproof_r2_full.*`、`counterproof_r2_broken_*.{stdout,stderr}.log`。

`1:2:building:1 vs 1:2:building:1` 这一行就是审查意见的复现：两个存档 ID、计数完全相同，
旧签名给出同一个字符串，视图于是不会重绘。

**上一轮：重叠与 ID 回退**

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 `full` | 特定断言变红 | **138/141**，红的是 `colony_id_rollback_rejected`、`colony_overlap_rejected`、`colony_reject_keeps_state` |
| 坏档 `overlap` | 坏档被误接受 | **8/20**，`b_error_names_the_rule expected 'overlaps' in ''` 等 12 项失败 |
| 坏档 `id-rollback` | 坏档被误接受 | **8/20**，`b_error_names_the_rule expected 'not ahead of the highest used id' in ''` 等 12 项失败 |

日志：`counterproof_full.*`、`counterproof_broken_overlap.*`、`counterproof_broken_id-rollback.*`
（跑在上一轮提交上，两条规则本轮未改）。之后代码已完全还原（`git status` 干净）并重跑全部
正式套件，上面的表格是还原后的结果。

---

## 4. 实现期间自查发现并修复的真实缺陷

1. **`as Vector2i` 不合法**。第一版 `footprint_cells()` 返回 `Array`，调用处写
   `var tile: Vector2i = cell as Vector2i`，Godot 直接报解析错误：内置值类型不能用 `as`。
   改成返回 `Array[Vector2i]`，调用处 `var tile: Vector2i = cell`。这条影响放置、重叠检查、
   占用重建和序列化四处。
2. **对非协程函数 `await`**。驱动里对 `_run_placement_checks()` 等原本不含 `await` 的函数加了
   `await`，运行时告警/行为不确定。改为只在真正含 `await` 的函数上保留。
3. **`_colony_rejects()` 名字和语义相反**（返回 `true` 表示"被接受"），导致
   `colony_partial_progress_accepted` 断言写反且刚好通过。重命名为 `_colony_accepts()` 并修正断言。
4. **`verify` 冷启动后读不到矿**。`verify_ore_remaining` / `verify_ore_pile` 拿到 `{}`：新进程里
   区块还没流送，`surface_ore_info()` 对未加载区块返回空字典。修法不是放宽断言，而是加两个前置
   等待：`verify_iron_chunk_active`（等区块 active）、`verify_iron_tile_visible`（等 tile 可见）。
   顺带证明"冷启动立即断言精确值"本身就是错的测法。
5. **`fail_*` 三连失败**。上一轮成功保存后 `world.json` 是真实文件，
   `DirAccess.make_dir_recursive_absolute()` 无法占用它，注入失败没发生。修法：先
   `FileAccess.file_exists` 则 `remove_absolute`，再建目录，并补 `fail_failure_injected` 断言
   确认"注入真的发生了"，避免"没注入也没报错"蒙混过关。
6. **坏档诊断过于笼统**。最初只有 `colony_state is invalid`，六种坏档无法区分。改为
   `ColonyState.deserialize()` 记录 `last_error` 具体规则、`world_save.gd` 拼进错误，
   驱动用 `BROKEN_ERROR_HINT` 逐种匹配。
7. **拒绝加载会把当前世界锁死（真 bug，已修）**。补"会话内加载坏档"这组断言时，
   `reject_session_still_saves` 直接变红：

   ```
   [FAIL] reject_session_still_saves
   ```

   原因是 `load_slot()` 只要加载失败就置 `_load_failed = true`，而 `save_slot()` 在这个标志
   为真时拒绝写盘。于是玩家在 A 槽玩着，去点了一个坏档 B，回到 A 之后——世界还在内存里、
   文件也还在盘上，但存档被永久拦住，只能 `start_new_world()` 放弃。

   这个标志原本的意图是**启动路径**的保护（"手里这个世界不是盘上那个世界时不要写，否则会用
   生成的空世界覆盖读不出来的存档"），在启动路径上完全正确：那时根本没有会话。中途加载失败
   不属于这种情况，内存里的会话就是盘上的会话。最小修正：

   ```gdscript
   if not bool(result.get("ok", false)):
       if _session == null:          # 只有无路可退时才判定整体失败
           _load_failed = true
           _load_failed_error = str(result.get("error", "unknown error"))
       return result
   ```

   改动 3 行，不触碰 `_bind_initial_session` / `_enter_load_failure` / `save_slot` 的任何逻辑；
   九种坏档启动（`_session == null`）仍然全部 fail-closed，20/20 不变。

以下三条来自 PR #7 的复审（review `6114595647`），都在本 PR 内修完：

8. **缺键被当成 0 秒（复审意见 1）**。`deserialize()` 原本给每个已知节点预填 0.0，然后只遍历
   存档里**实际存在**的键。于是把 `research.progress.deep_drilling` 删掉，加载会当成"0 秒"
   并通过——研究进度静默丢失。这与本文件"每个已知节点都写，缺键与 0 秒不同"的序列化约定冲突。
   修法：遍历已知节点，缺任一个键即

   ```
   research.progress is missing '<tech>'
   ```

   并保留原有的类型 / 有限性 / 范围校验。断言按节点逐个生成
   （`colony_missing_progress_deep_drilling`、`colony_missing_progress_ground_penetrating_scanner`），
   只守第一个 ID 的"规则"不算规则。

9. **锁定节点可以停在完成阈值（复审意见 1 的另一半）**。原来只校验"已解锁 ⇒ 进度足够"，
   没有反向校验。现在对未解锁节点加一条：

   ```
   research '<tech>' has full progress but is not unlocked
   ```

   两个方向的边界都有正向邻居断言兜底（`colony_locked_near_full_accepted` 2.999s、
   `colony_unlocked_full_accepted` 恰好 3.0s + 已解锁），避免"看起来不对就拒绝"。

10. **换槽时视图不重绘（复审意见 2）**。签名原本是 `建筑数 : 计数器 : id 列表`，注释里写着
    "坐标变化一定伴随 remove+place，计数器一定前进"。换槽推翻了这个假设：`load_slot()` 直接
    替换整个 `ColonyState` 实例，两个槽可以都有 `building:1`、都 `next_building_id=2`、都只有
    1 栋建筑，只是位置不同——签名相同，于是屏幕继续画上一个槽位的建筑。修法是两件事：

    ```gdscript
    # 签名包含实例身份 + 类型 + 坐标
    return "%d|%d|%s" % [int(_colony.get_instance_id()), next_building_id, "|".join(parts)]

    # 换实例时主动作废签名
    if colony == _colony:
        return
    _colony = colony
    _signature = ""
    queue_redraw()
    ```

    回归测试用两个真实存档（各 1 栋 `building:1`、各 `next=2`，坐标 (10,10) 与 (16,10)），
    切换后断言画面原点跟着变，并单独断言两个签名字符串不同——因为"换槽时中间有空档帧顺带
    重绘"会让纯行为断言在旧代码上也能通过，只有签名断言能钉住这个 bug（见 3.6）。

11. **`drawn_buildings` 只增不清（复审意见 3）**。注释说它表示"最近一次 `_draw()` 画了几个"，
    实现却在累加，拆建或重载触发多次重绘后返回的是历史总数（反向验证里涨到 256）。现在
    `_draw()` 开头重置 `drawn_buildings` / `drawn_origins`，并新增"连续两次强制重绘后仍等于
    当前建筑数"的断言。

12. **前置未解锁却已有部分进度（第四条复审意见）**。前一轮只堵了"已解锁者前置缺失"和
    "未解锁者满进度"，漏掉中间地带：`{"unlocked": [], "progress": {"deep_drilling": 0.0,
    "ground_penetrating_scanner": 1.0}}` 会被接受。运行时 `add_research_seconds()` 在
    `prereqs_met()` 失败时根本不记账，所以这不是合法存档。现在校验循环对**所有**节点检查
    `progress > 0 → 前置全解锁`，并保留两个旧分支各自的诊断串不串味（已解锁者仍报
    `unlocked without its prerequisite`，满进度但未解锁仍报 `has full progress but is not
    unlocked`）。正向边界同步补上：前置已解锁后，扫描器带 1.0 秒进度必须能存能读。

---

## 5. 日志检查

24 次运行、48 份日志，逐份统计见 `docs/technical/evidence/mvp02c-a/log_analysis.md`。
摘要：所有 stdout 的 `ERROR` / `WARNING` / `SCRIPT ERROR` / `Parse Error` / `budget exceeded` /
`[FAIL]` 全为 0（`counterproof_*` 日志的 `[FAIL]` 是预期的）。stderr 的 `ERROR` 全部落在
四类受控位置：Beehave 退出基线、故意注入的保存失败、故意构造的坏档拒绝、vecs 后端既有报错。

---

## 6. 与规格的差异与取舍

1. **研究进度按"整周期"记账，不是连续累加**。规格只要求"殖民者通过直接命令完成研究"，实现选择
   沿用 02B 采矿的周期模型（`work_period` 到达才 +period）。好处是同一套殖民者状态机，坏处是
   进度呈现为 0.2s 的台阶；HUD 百分比因此是离散的。
2. **离开研究台是暂停而非清零**。规格未明确。选择"暂停 + 保留"，因为清零会让玩家在殖民者被
   其他命令打断时损失全部进度，与"直接命令"的直觉冲突；同时"走开就取消命令"仍然成立。
3. **`underground_deposits` 提前写进 v3**。02C-A 用不到它，但 02C-C 一旦加字段就要再升版本。
   代价是现在必须断言它为空：既写 `[]` 又拒绝非空，才不会变成"先放个字段以后随便填"的暗门。
4. **`RESERVED_TYPES` 不用占位建筑**。规格列了五类建筑，本阶段只实现研究台。保留类型选择
   "声明但拒绝放置"，而不是放一个无行为的占位建筑：后者会产生需要迁移的存档数据。
5. **HUD 标题改为 02C-A**。这是唯一一处纯外观改动，理由是截图证据自洽性（见 2.6）。

---

## 7. 未解决的问题与限制

1. **放置无碰撞、无地形限制**：可以放在水里、山体上、悬崖外。规格未要求，但 02C-B 的建筑必须
   处理地形时才需要正视，届时占用表要加地形维度。
2. **拆除不退款、不返还建材**：当前无建材系统，属于 02C-B 的范围。
3. **同一殖民者只有一个工作目标**：研究/采矿互斥，切换会取消前一个命令并保留其进度。没有队列，
   也没有"多个殖民者同时研究同一节点"的加速——第二个殖民者的周期会正常累加（进度是共享的
   秒数），但没有任何分配或抢占逻辑。
4. **殖民地状态没有体量上限的实测**：`MAX_BUILDINGS=4096` 只是校验闸门，未测 4096 个建筑的
   存档体积、绘制耗时与加载时间。
5. **`_occupied` 未序列化**，每次变更重建。4096 个建筑时是 O(n) 重建，未做基准测试。
6. **研究树只有"前置 + 秒数"两个维度**，没有成本、没有分支、没有并发限制；`ResearchTree` 的
   `_NODES` 是常量字典，加节点必须改代码，不是数据驱动。
7. **HUD 的 `C0/C1` 坐标仍是世界像素**，不是格坐标（02A 遗留），本次未改以免扩大范围。

---

## 8. 未运行的项目

- 长时间 soak（连续放置/拆除/研究数小时）。
- 4096 建筑的极端存档与绘制压测。
- 多殖民者同时研究同一节点的高并发争抢压测（当前只有 2 个殖民者、2 个研究台的功能性覆盖）。
- 非 Windows 平台、最终美术资源替换。
- 手柄/鼠标驱动的真实交互（当前放置与命令靠热键 + 测试钩子驱动）。

---

## 9. 证据清单

`docs/technical/evidence/mvp02c-a/`：

- `RUN_HEAD.txt`：被测 HEAD（含远端 API 推送后的 SHA 映射）。
- 24 份 `*.stdout.log` / `*.stderr.log` 成对日志 + `counterproof_*` 14 份。
- 报告 JSON：`mvp02c_a_report_headless.json`、`mvp02c_a_report_graphical.json`、
  `mvp02c_a_restart_report.json.prepare` / `.verify`、`mvp02c_a_broken_report_<kind>.json` ×9、
  `mvp02a_persistence_report.json`、`mvp02b_ore_report_headless.json`、
  `mvp02b_ore_report_graphical.json`、`mvp01_evidence_report_headless.json`、
  `mvp01_evidence_report_graphical.json`、`tile_budget_report.json`、`chunk_core_report.json`、
  `save_roundtrip_report_native.json` / `_vecs.json`、`ecs_facade_report_native.json` / `_vecs.json`。
- 截图：`shot_00_empty_colony.png`、`shot_01_two_benches_placed.png`、
  `shot_02_research_in_progress.png`、`shot_03_both_research_unlocked.png`、
  `shot_04_view_slot_a.png` / `shot_05_view_slot_b.png`（同一 `building:1`、同一计数器，
  两个槽位各一张，建筑位置明显不同）；回归截图 `mvp01_graphical_01..07`、`mvp02b_01..03`。
- `log_analysis.md`：逐份计数与错误分类。
- `pr_description.md`：PR 正文（命令、结果、风险）。
