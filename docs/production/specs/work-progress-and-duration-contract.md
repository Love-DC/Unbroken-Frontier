# UF 工作进度单位与时长变更存档契约（#1110 v1.3 前置）

**状态：** 技术契约 v1.3（2026-12-26，v1.3 勘误：全域不动点条件的充分/必要条件区分，`K(r)=999_999 ⇔ r ≥ r* = 2/(1+1e-6) ≈ 1.999998 s`，`r ≥ 2.0 s` 是充分条件而非必要条件；公式、接口、D1/D2 切片不变；修订记录见 §12）。只定口径、接口与切片准入，不改数值、不改代码。
**关联：** [#1110](https://github.com/Love-DC/Unbroken-Frontier/issues/1110)（全局经济数值基准 v0.1 / v1.3 裁决 / 22:30 探针）、[#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)、[#1122](https://github.com/Love-DC/Unbroken-Frontier/issues/1122) 与 [P0 规格 #1134](https://github.com/Love-DC/Unbroken-Frontier/pull/1134)（`colony_state.gd` 串行及 S4 schema 序号）、[#1007](https://github.com/Love-DC/Unbroken-Frontier/pull/1007)。
**源码基线：** `main` = `3377de5d5d255e3998f4d6de0ea8d8efcaee4df4`（2026-12-26，#1133）。

## 1. 要回答的问题

#1110 22:30 探针已证明：进行中的工单，在阈值（配方秒数、`ActiveContent.work_time_factor`、建筑 `build_seconds`、科研 `required_seconds`）改变后，存档会被下一次读档拒绝。落实 v1.3 首个时长数据切片前必须先定：进度是什么单位、阈值归谁、在途工单跨配置如何继续、回退怎么做。

## 2. 当前源码事实（基线 `3377de5d`）

| 域 | 运行时阈值（当前配置） | 存档写法 | 解码校验 | 备注 |
|---|---|---|---|---|
| 生产 | `ColonyState.production_seconds(id)` = `RecipeTypes.seconds_of(recipe)` = `base × ActiveContent.work_time_factor` | `production_report_as_array()`：`[building_id, [enabled, progress(秒), remaining?, recipe?]]`（`serialize` 写 `production.entries`） | `required := seconds_of(recipe)`；`progress > required + PROGRESS_EPSILON` 拒 `production['%s'] has an invalid progress`；随后 `minf(progress, required)` 对合法档无作用 | `work_time_factor` 0.25..4，`RecipeTypes.seconds_of` 是唯一乘法点 |
| 施工 | `BuildingTypes.build_seconds(type_id)`（不含 `work_time_factor`） | `serialize()`：`buildings[].progress`（秒） | `progress > required + eps` 拒；`complete` 须 `progress + eps ≥ required`；`blueprint` 满料时 `progress + eps ≥ required` 拒 `has finished construction but is still a blueprint` | `advance_construction` 累加原始秒并 clamp 到 `required` |
| 科研 | `ResearchTree.required_seconds(tech_id)`（不含 `work_time_factor`） | `serialize()`：`research.progress[tech]`（秒；`manual_only` 仅 >0 时写，其余必写） | `unlocked` 须 `progress + eps ≥ required` 且前置已解锁；`locked` 不得 `progress + eps ≥ required`；`progress > 0` 须前置已解锁 | `add_research_seconds` 完成时 `_unlocked[tech]=true; _progress[tech]=required` |

共同事实：

- 三域都把**原始模拟秒**写入存档；解码却拿**当前配置的阈值**做上限和状态一致性校验。阈值只增：旧档能读但已做工时被贬值为更小占比；阈值只减、或换 MOD/因子使阈值变小：读档直接拒，玩家存档变砖。
- `advance_*` 运行期写入会 clamp 到 `required`，但拒读发生在 clamp 之前；`minf` 只在异常路径出现。
- 解码对整份 `ColonyState` 要么全收要么全拒（`_reject` 保留首错，`last_error`），一个已完成的研究节点或一条到线批次就足以让整个殖民地读不回来。
- `payload_version > SCHEMA_VERSION` 被显式拒绝（`unsupported schema_version %d (this build reads %d..%d)`）；当前 `SCHEMA_VERSION = 10`，各子域以 `payload_version < *_SCHEMA_VERSION` 做“引入前禁夹带”。本契约必须沿用该门控模式。
- **访问器共用事实（审查补充）：** `production_report_as_array()` 同时是 `serialize()` 的生产行来源和运行时/测试的进度快照访问器（`godot/scripts/dev/test_cancel_personal_meal_context.gd:172,209`、`test_cook_one_inspector.gd:157,168`、`test_stockpile_stove.gd:521,530,546,554,568`）；`test_stockpile_stove.gd:568` 还断言读档后的 `production_report_as_array()` 与存档前逐项相等。因此它的返回单位属于运行时契约，不能随存档格式一起改（见 §10）。

## 3. 决策

**进度跨配置、跨版本的权威单位是“完成度”，不是秒。存档只存完成度；阈值是纯运行时配置，不进存档、不参与跨档判定。**

- 完成度以整数 ppm 存于现有 `progress` 数值槽：`0..1_000_000`，`1_000_000` 恰为达到阈值（可结算）。新格式不再写秒。
- 运行时内存、API 签名、返回单位与调用者不变（`advance_*` 入参秒、`production_seconds`/`progress_of`/`*_fraction`/`production_report_as_array()` 返回不变）；换算只在 `ColonyState` 的序列化与解码边界发生。
- 三域（生产、施工、科研）同一 schema 版本一次性切换；字段名、数组形状、行数、键集合均不变，只改 `progress` 的数值语义。新增子域常量 `PROGRESS_SCHEMA_VERSION`，同时 `SCHEMA_VERSION` 置为该值。
- `work_time_factor` 仍只在 `RecipeTypes.seconds_of` 应用，仍属运行时配置；切换/增减乘算它的 MOD 后，存档只保留完成度，不再拒读。
- **阈值不变量（审查补充；v1.2 收紧下界）：** 三域非完工路径使用的阈值 `required` 必须满足 `2 * PROGRESS_EPSILON < required <= 1_000_000.0` 秒（即 `> 0.000002 s`）。唯一例外是 `power_conduit` 的 `build_seconds = 0.0`（`prototype_free`，只走 `place_building` 直接完工，没有蓝图施工/生产/科研进度）。当前内容满足：配方 `0.1..3600 × work_time_factor 0.25..4` → `0.025..14400 s`；建筑 `2.0..14.0 s`（另 `power_conduit` 为 `0.0`）；科研 `50/100/150 s`。未来科技/配方/建筑数据校验必须强制该下界，任何定义不得产生 `(0, 2ε]` 的阈值；`(ε, 2ε]` 内解码恒为 0（无任何非完工进度可表示），故一并列为非法（理由见 §5）。

## 4. 编码（`serialize`，新 schema）

设当前阈值 `required`：生产 `production_seconds(id)`，施工 `BuildingTypes.build_seconds(type)`，科研 `ResearchTree.required_seconds(tech)`。

- 已完成记录（建筑 `state == complete`、科研 `is_unlocked(tech)`）：写 `1_000_000`。必须按状态事实判定（`state`、`is_unlocked`），不得用 `progress / required` 比例推断。`complete` 建筑即使 `required == 0.0`（`power_conduit`）也写 `1_000_000`。
- 到线待结算的生产批次（运行期 `progress + PROGRESS_EPSILON >= required`，等待控制器提交）：写 `1_000_000`。`complete_production` 仍只在既有提交路径调用，序列化不产出、不扣料。
- 其他未完成记录：`required > 0` 时
  `ppm = clampi(floori(progress / required * 1_000_000.0 + 1e-6), 0, 999_999)`；
  `required <= 0` 时写 `0`。
  `+ 1e-6` 是**往返保护偏差**（单位 ppm）：抵消“解码 `ppm/1e6 × required` → 编码 `progress/required × 1e6`”的双精度末位误差，使未完成值经一次解码→编码后成为往返不动点（`required ≥ r* ≈ 1.999998 s` 时全部 `ppm ∈ 0..999_999`，其中 `required ≥ 2.0 s` 连防满夹取本身也不发生；`2ε < required < r*` 时 `ppm ≤ K(required)`，定义见 §5），重复存读不逐次丢 1 ppm。偏差最多上浮 `1e-6 ppm × required = 1e-12 × required` 秒，在 `required ≤ 1e6 s` 下不超过 `PROGRESS_EPSILON`；结果仍夹在 `999_999`，不会把未完工写成满。
- 任何 `state == blueprint` 记录无论是否满料都不写 `1_000_000`（封顶 `999_999`）。
- 其余字段写法和既有规则完全不变：`enabled/remaining/recipe`、`delivered` 与各开关、`research.unlocked`、`manual_only` 稀疏规则、`preferred_bed_owner` 等。ppm 以 `int` 写 JSON。

## 5. 解码（新 schema）

数值校验：`progress` 必须是整数值（`_is_integral_number`，接受 JSON 整数或整值数；非整数、非数、非有限均拒），且 `0 <= ppm <= 1_000_000`。ppm 经真实 JSON 文本解析后是整值 `float`（如 `1000000.0`），必须走 `_is_integral_number` 后转 `int`，不得直接依赖 `TYPE_INT`。

逐域不变量（新格式恢复与现状同等严格，不保留为迁移而放宽的永久后门）：

- **建筑**：`complete` ⇒ 满料且 `ppm == 1_000_000`；`blueprint` ⇒ `ppm <= 999_999`（不论是否满料；`ppm == 1_000_000` 的蓝图一律拒绝：满料沿用既有 `has finished construction but is still a blueprint`，未满料给出明确的蓝图满进度错误）；`required <= 0` 的蓝图须 `ppm == 0`；`0 < required <= 2 * PROGRESS_EPSILON` 的蓝图拒绝（非法定义，违反 §3 阈值不变量）。交付表完整性、状态枚举、开关组合等原校验逐条保留。
- **生产**：每生产建筑一行、`pair.size() ∈ {2,3,4}`、布尔旗标、`remaining 1..4` 仅 `complete`、`meal_reserve` 无有限批次、`alternate recipe` 须 `is_alternate_for`、`enabled` 须建筑 `complete`——全部保留；**并保留** `required <= 0`（及 `0 < required <= 2 * PROGRESS_EPSILON`）的既有 `production['%s'] has no usable recipe` 拒绝（配方校验与因子范围当前使 `required >= 0.025`，此处为防御性不变量）；额外要求 `0 <= ppm <= 1_000_000`。`ppm == 1_000_000` 只表示“到线待提交”，解码不产出、不扣料、不自动调用 `complete_production`。
- **科研**：`unlocked` 已知且不重复；`unlocked` ⇒ `ppm == 1_000_000` 且 `prereqs_met(unlocked)`；`locked` ⇒ `ppm <= 999_999`；`ppm > 0` ⇒ `prereqs_met(unlocked)`；`!manual_only` 必有键、`manual_only` 仅 >0 才有键且解锁后必有；非完工科研记录的 `required` 须 `> 2 * PROGRESS_EPSILON`（否则按非法阈值拒绝）；全部保留。

换算回运行期秒：

```text
if ppm == 1_000_000: progress = required
elif required <= 0.0: progress = 0.0
else: progress = minf(ppm / 1_000_000.0 * required, maxf(0.0, required - 2.0 * PROGRESS_EPSILON))
```

**不变量与精确域（v1.2 修正；ε = `PROGRESS_EPSILON = 1e-6`）。** 记 `c(r) = max(0, r - 2ε)`，`K(r) = encode_ppm(c(r), r, false)`（对非完工值；`r > 2ε` 时等于 `clampi(floori((1 - 2ε/r) * 1e6 + 1e-6), 0, 999_999)`）。对每个合法阈值 `r > 2ε` 与每个 `ppm ∈ 0..999_999`，设 `p = seconds_from_ppm(ppm, r)`，下列性质**同时成立**：

1. **防满不变量**：`p + ε < r`。因 `r > 2ε` 时 `p <= r - 2ε`；`p` 的定义本身保证此点。
2. **规范不动点映射**：`encode_ppm(p, r, false) == min(ppm, K(r))`。首次解码→编码只可能把顶部 `ppm > K(r)`（即 `p` 被 `c(r)` 夹取）的值归并到 `K(r)`；`K(r)` 自身稳定（`encode(seconds_from_ppm(K(r), r), r, false) == K(r)`），再次存读逐位不变，不会逐轮继续丢失。
3. **误差界**：`0 <= ppm / 1e6 * r - p <= 2ε` 秒（夹取最多牺牲 2ε 秒，即 `2e-6 s`，不提前完成、不越过阈值）。
4. **全域不动点与夹取门槛（v1.3 勘误）**：`K(r) == 999_999`（因此对全部 `ppm` 都有 `encode(decode(ppm)) == ppm`）当且仅当 `r >= r*`，其中 `r* = 2ε × 1_000_000 / (1 + 1e-6) = 2 / (1 + 1e-6) ≈ 1.999998 s`（由 `floor((1 - 2ε/r) × 1e6 + 1e-6) >= 999_999` 解出；双精度舍入下以该式实算为准，`r = 1.999998` 时 `K = 999_999`）。`r >= 2.0 s` 是**充分条件**（此时 `c(r) = r - 2ε >= 0.999999 r`，防满夹取对 `ppm <= 999_999` 永不发生），但**不是必要条件**：`r* <= r < 2.0 s`（例 `r = 1.999999`）时顶部 ppm 解码已被 `c(r)` 夹到 `r - 2ε`，`+1e-6 ppm` 编码偏差仍把它编码回原 ppm（`K(r) = 999_999`），全部 ppm 仍为不动点。v1.2 曾写“当且仅当 `r >= 2.0 s`”，在 `[r*, 2.0)` 过强，v1.3 更正；公式与性质 1–3 均不变。
5. **部分夹取域 `2ε < r < r*`（约 `r < 1.999998 s`）**：`K(r) < 999_999`；只有顶部 `999_999 - K(r)` 个 ppm 归并到 `K(r)`，其余 `ppm <= K(r)` 逐位为不动点。例：`r = 1.0 → K = 999_998`（归并 1 个）；`r = 0.5 → 999_996`（3 个）；`r = 0.1 → 999_980`（19 个）；`r = 0.025 → 999_920`（79 个）；`r = 1.999999 → 999_999`（夹取发生但 0 个归并）。因此不能要求 `r < r*` 的全部 ppm 都满足 `encode(decode(ppm)) == ppm`；测试标准是上面的性质 1–3 与 `K(r)` 分档。
6. **非法/边界阈值 `0 < r <= 2ε`**：D2 对非完工路径必须拒绝该阈值（§3）。D1 固定边界行为：`seconds_from_ppm(ppm, r)` 对所有未完成 `ppm` 返回 `0.0`（`c(r) = 0`、`raw <= 0.999999 r < 2ε` 但 `min(raw, 0) = 0`），`K(r) = 0`；`r == 0` 仅允许已完工 `power_conduit` 走 `FULL_PPM → 0.0` 路径。

**对 12-26 探针的回应（不是公式失效，而是 v1.1 验收域写得过宽）：** `r=0.025, ppm=999999 → 解码 0.024998、再编码 999920`；`r=0.1, ppm=999998 → 解码 0.099998、再编码 999980`；二者正是性质 5 的夹取归并（分别归并到 `K(0.025)=999920`、`K(0.1)=999980`），解码值满足 `p + ε < r`，归并后固定不再漂移。`r=1.5e-6` 落在 `(ε, 2ε]`，v1.2 起属于非法阈值（性质 6），D1 只固定其边界行为为 0、D2 拒绝，不要求往返非零。运行期 `advance_*`、clamp、`PROGRESS_EPSILON` 比较和提交路径不变。

## 6. 旧档（schema ≤ 10）迁移口径

读取旧 schema（`payload_version < PROGRESS_SCHEMA_VERSION`）时先按旧结构解析（旧字段形状、类型、负值/非有限/`> MAX_PROGRESS_SECONDS`、未知 id、缺失行、前置关系等旧规则原样保留），再做一次性换算。加载不回写槽位，不保留旧阈值表，不引入第二套运行时配置。

阈值漂移与手工损坏在旧格式里不可区分；旧档取值以“不毁档、不白给产出”为准，只把与阈值漂移有关的旧拒读改为钳制/换算：

- **建筑**：`complete` ⇒ `1_000_000`（旧秒数无论高于、等于或低于当前 `required`，都尊重已完成事实；`required <= 0` 的 `power_conduit` 旧 `complete` 记录 `progress = 0.0` 同样写 `1_000_000`，解码回 `0.0`）；`blueprint` ⇒ `required > 0` 时 `min(floori(旧秒 / required * 1e6), 999_999)`（满料、未满料一律封顶 `999_999`，不产生 `1_000_000`），`required <= 0` 时 `0`。
- **生产**：`ppm = clampi(floori(旧秒 / required * 1e6), 0, 1_000_000)`；`required <= 0` 仍按旧规则拒绝。旧秒在 `(required, required + ε]` 或阈值缩小后超限的都夹到 `1_000_000`，表示到线待提交；解码不产出不扣料。
- **科研**：`unlocked` ⇒ `1_000_000`（前置未解锁仍拒）；`locked` ⇒ `min(floori(旧秒 / required * 1e6), 999_999)`；`ppm > 0` 且前置未解锁仍拒（与阈值无关）；`required <= 0` 仍按旧规则拒绝。

**受影响的旧断言（共四类，D2 须逐条列明测试与改动理由）**——只把下列与阈值漂移有关的旧拒读改为钳制/换算，其他旧断言与错误文本保持不变：

1. 旧档生产行 `progress > required + ε`（原拒 `production['%s'] has an invalid progress`）→ 夹到 `[0, 1_000_000]`；
2. 旧档建筑任意记录 `progress > required + ε`（原拒 `building '%s' has more progress than its type needs`，含 `complete` 与 `blueprint`）→ `complete` 取 `1_000_000`，`blueprint` 取 `999_999`（满料蓝图原本还可能命中 `has finished construction but is still a blueprint`，迁移后 `999_999` 同样可读）；
3. 旧档科研 `unlocked` 但 `progress + ε < required`（原拒 `research '%s' is unlocked without the required progress`）→ `1_000_000`；
4. 旧档科研未解锁但 `progress + ε >= required`（原拒 `research '%s' has full progress but is not unlocked`）→ `999_999`，仍保持未解锁。

这不是放宽新格式校验：新格式逐域不变量（§5）比旧格式更严，且迁移分支只在 `payload_version < PROGRESS_SCHEMA_VERSION` 生效，不保留任何迁移后门。

**顺序门（准入条件）：本契约的 schema 迁移切片必须先于任何“修改既有定义阈值或改变既有定义 `work_time_factor` 应用”的切片合入**（改 `seconds`、`build_seconds`、`ResearchTree` 秒数、或引入新的时长乘算语义）。schema 迁移之后阈值可随时调整，无需再迁移；新增配方/建筑/科技定义不受此门限制。

**版本序号协调：** 迁移切片合入时占用当时下一个可用 `SCHEMA_VERSION`。当前 `SCHEMA_VERSION = 10`，而 #1134 P0 规格已为 P0-S4（`needs.activities`）预留 schema 11。若本契约先合入，则占用 11，S4 顺延为 12（仅技术序号与 #1134 §5 一行文字同步，不改变 S4 任何语义或验收）；若 S4 先合入，则本契约占用 12。两者不得同时占用同一序号。

## 7. 在途工单与阈值变更语义

- 未到线工单：完成度 ppm 原样保留；换算秒随当前阈值变化，剩余工时 = `新阈值 × (1 − 完成度)`。已取料/已送达材料不动，不补扣、不退料、不复制。
- **重复存读：** 同一份新格式存档读入后再保存，对规范值逐位不变：`required ≥ r* ≈ 1.999998 s` 时全部 ppm 逐位不变（`K(r) = 999_999`；`required ≥ 2.0 s` 时解码亦不触发防满夹取）；`2ε < required < r*` 时 `ppm ≤ K(r)` 逐位不变，顶部 `ppm > K(r)` 首次读档归并到 `K(r)`（最多 `2ε` 秒，不越满），其后逐位稳定。`1_000_000` 保持 `1_000_000`。不因反复存读逐轮丢进度或提前/推迟到线。
- 到线待结算生产批次：保持 `ppm = 1_000_000`，读档后仍走既有 `advance_production → 控制器提交 → complete_production`，恰结算一次。到线后玩家暂停或关闭订单（`enabled=false`、进度停在 `required`）与旧档同义：`ppm = 1_000_000` 保留，解码回 `required`，由控制器既有提交/恢复路径处理，本契约不新增结算或扣料时机。
- 已解锁科研、已完工建筑：保持完成，不因阈值增大回退为未完成。
- 暂停、取消、拆研究台、换人、失视、中断保存：语义不变；进度账本仍只在 `ColonyState`，随殖民地不随个人。运行期观察接口（`production_report_as_array()`、`production_progress()`、`*_fraction()`）仍返回运行期秒/比例，ppm 不出现在运行时 API 中。
- `work_time_factor` 在开局/读档确定；本契约不新增会话中热切换。若未来允许热切换，按 ppm 重算秒即可，无需再改存档。
- 已知既有边界（不在本契约扩展）：备用配方 ID 被 MOD 删除/改名时，既有解码 `is_alternate_for` 拒绝仍保留；阈值变更不改变这一行为。

## 8. 回退口径

- 新 schema 存档在 schema 10 构建上被显式拒绝（`unsupported schema_version 11 (this build reads 1..10)`），不会静默误读。
- 加载不回写：玩家在新构建首次保存之前，原 schema 10 槽文件保持原样；回退 = 撤销该切片代码并继续使用原槽/原档。
- 已被新构建保存过的槽位只可由支持新 schema 的构建读取；不做双向兼容，不回写旧格式，不保留双写。
- 仅回退时长数值（新 schema 已生效时）不影响存档：阈值是运行时配置。

## 9. 非目标

不改任何数值或阈值；不改配方、建筑、科技定义；不改 `advance_*`、getter、`production_report_as_array()` 的签名与返回单位；不改控制器、调度器、HUD、生态、存档落盘流程；不触碰 #1134 P0-S1 的 `NeedsSystem` 字段与逻辑；不新增物品、账本、事件或系统；不给 `production` 行或 `research` 结构新增字段；不新增第二个运行时进度访问器。

## 10. 切片、文件范围与准入

| 切片 | 内容 | 允许写文件 | 状态 / 依赖 |
|---|---|---|---|
| **D1** | 纯函数模块 `ProgressUnits`（常量、编码、旧档换算、秒↔ppm 判定辅助）与独立测试，注册进 `tools/uf.ps1 -Task Core` 测试列表 | `godot/scripts/world/progress_units.gd`（新）、`godot/scripts/world/test_progress_units.gd`（新）、`tools/check-colony.ps1`（Core 名称列表加一项） | **Ready**：2026-12-26 核对 100 个开放 PR，无在途 PR 写这三个文件；不依赖 `colony_state.gd` 窗口 |
| **D2** | `ColonyState` 切换到新 schema：`PROGRESS_SCHEMA_VERSION`/`SCHEMA_VERSION`、三域 `serialize`、解码（含旧档迁移）、使用 D1；新增私有 `_production_save_rows()`（ppm）专供 `serialize()`；更新受影响旧断言，新增往返与迁移测试 | `godot/scripts/world/colony_state.gd` + 既有/新增 `godot/scripts/world/test_*.gd` 与 `godot/scripts/dev/test_*.gd`（认领时列明；已知受影响示例：`test_save_roundtrip.gd`、`test_stockpile_stove.gd:568`、`test_cancel_personal_meal_context.gd`、`test_cook_one_inspector.gd`） | **Blocked（串行窗口）**：依赖 D1 合入；`colony_state.gd` 先由 #1136（P0-S1）独占，S1 合入后与 #1007 串行；合入前不得有任何阈值改动切片先行 |
| **D3** | 修改既有阈值的数值/内容切片（#1110 v1.3） | 按各自设计 | D2 合入后另行评估，不在本契约内 |

### D1 接口（冻结）

```gdscript
# res://scripts/world/progress_units.gd —— extends RefCounted，全静态，无状态、无依赖、不读写文件与全局
const PPM_SCALE: int = 1_000_000
const FULL_PPM: int = 1_000_000
const NOT_FULL_MAX_PPM: int = 999_999
const PROGRESS_EPSILON: float = 0.000001

# 新格式编码：finished 为真（已完工/已解锁/到线待结算）→ FULL_PPM；
# 否则 required > 0 时 floor(progress / required * 1e6 + 1e-6) 夹到 [0, NOT_FULL_MAX_PPM]；required <= 0 → 0。
# 偏差 1e-6 ppm 是往返保护（见 §5）：encode(seconds_from_ppm(ppm, r), r, false) == min(ppm, K(r))，
# r >= r* ≈ 1.999998 时 K(r) = 999_999（全部 ppm 不动点；r >= 2.0 时防满夹取亦不发生）；2ε < r < r* 时顶部 ppm > K(r) 归并到 K(r)，其后稳定。
static func encode_ppm(progress_seconds: float, required_seconds: float, finished: bool) -> int

# 新格式解码换算：FULL_PPM → required；否则 required <= 0 或 ppm <= 0 → 0.0，否则
# min(ppm / 1e6 * required, max(0, required - 2 * PROGRESS_EPSILON))。
# 不变量前提：非完工调用方须保证 required > 2 * PROGRESS_EPSILON（本函数不校验阈值，也不抛错；
# 0 < required <= 2ε 时未完成 ppm 恒返回 0.0，D2 须拒绝该阈值）。
static func seconds_from_ppm(ppm: int, required_seconds: float) -> float

# 旧档（schema<=10）换算：finished → FULL_PPM；required <= 0 → 0（非 finished）或 FULL_PPM（finished）；
# 否则 clamp(floor(progress / required * 1e6), 0, cap)，默认 cap = NOT_FULL_MAX_PPM。
# 建筑蓝图（满料/未满料）与锁定科研都用默认 cap；只有“到线待结算”的生产批次由调用方传 cap = FULL_PPM。
static func legacy_ppm_from_seconds(progress_seconds: float, required_seconds: float, finished: bool, cap: int = NOT_FULL_MAX_PPM) -> int

# 校验：整数值（int 或有限且 f == floor(f) 的 float）且 0..FULL_PPM。
static func is_valid_ppm(value: Variant) -> bool
```

`PROGRESS_EPSILON` 由 `ProgressUnits` 暴露为 `const PROGRESS_EPSILON: float = 0.000001`；**D2 必须把 `ColonyState.PROGRESS_EPSILON` 改为引用 `ProgressUnits.PROGRESS_EPSILON`（保留名称）**，不得保留两份字面常量。

### 状态所有权与接口边界（审查补充）

| 内容 | 唯一所有者 | 其他人只能 |
|---|---|---|
| 建筑/生产/科研进度完成度 | `ColonyState` 内存记录（`_buildings[].progress`、`_production[].progress`、`_progress{}`）与 `serialize()`/解码 | 通过既有 API 读写；不得在控制器/HUD/`ProgressUnits` 缓存副本 |
| 阈值（运行时配置） | `BuildingTypes.build_seconds`、`RecipeTypes.seconds_of`（唯一乘 `work_time_factor` 处）、`ResearchTree.required_seconds` | 只读；不写存档、不复制进 `ProgressUnits` |
| 秒↔ppm 换算 | `ProgressUnits`（无状态纯函数） | 仅 `ColonyState` 序列化/解码边界调用 |
| 存档生产行 | `ColonyState._production_save_rows()`（新，ppm） | 仅 `serialize()` 调用；`production_report_as_array()` 保持返回运行期秒，服务既有调用者/测试 |

- `ProgressUnits` 不得声明 `static var`、缓存、`preload`/`load` 任何游戏脚本或 autoload，不得读写 `ActiveContent`/存档；D1 测试须静态断言该约束（源码扫描 `static var`、`preload(`、`FileAccess`、`get_node`）。
- `production_report_as_array()` 被 `serialize()` 与运行时测试共用，**D2 不得改其返回单位**；D2 新增私有 `_production_save_rows()` 产出 `[building_id, [enabled, ppm, remaining?, recipe?]]` 供 `serialize()` 使用。`production_report_as_array()` 继续返回秒。
- 读档后的运行期秒是 ppm 量化值（与原内存秒最多差 `1 ppm × required`）；跨存读断言 `production_report_as_array()` 逐项精确相等的旧测试（如 `test_stockpile_stove.gd:568`）改为比较存档行或加容差，并在 D2 PR 列出。
- 序列化写入 `int`；解码须经真实 JSON 文本往返测试（`JSON.stringify` → `JSON.parse_string`），确认整值 float（`1000000.0`）被 `_is_integral_number` 接受、`1000000.5`/字符串/负数/超限被拒。

### D1 验收

- 无头直跑 `--script res://scripts/world/test_progress_units.gd` 输出 `[PROGRESS_UNITS_RESULT] total=<N> failed=0 ok=true`，并已加入 `tools/uf.ps1 -Task Core` 的测试名单（Core 中 `industrial_survival` 的过期断言为已知基线 #1135，与本切片无关）。
- 覆盖：端到端编码/解码（0、任意中间秒、`required - 2ε`、恰 `required`、超过 `required` 的 finished 情形）；`required` 取 `0.025、0.1、0.5、1、1.5、2、4、6、10、50、100、150、3600、14400` 等量级；非完工态编码绝不产生 `FULL_PPM`；**对合法 `required > 2ε`，`seconds_from_ppm(ppm, required)` 的非完工结果严格满足 `progress + PROGRESS_EPSILON < required`，且 `0 <= ppm/1e6*required - progress <= 2ε`**；固定边界事实：`required <= 2 * PROGRESS_EPSILON` 时所有未完成 ppm 的 `seconds_from_ppm` 为 `0.0`（D2 须拒绝 `(0, 2ε]` 阈值，不依赖换算补救）。
- **规范往返与 `K(r)` 分档（v1.2 修正验收）：** 定义 `K(r) = encode_ppm(seconds_from_ppm(999_999, r), r, false)`。对所有代表阈值 `r` 与 `ppm ∈ 0..999_999`（全量或确定性等距抽样 + `K(r)` 邻域全覆盖），断言：
  1. `encode_ppm(seconds_from_ppm(ppm, r), r, false) == min(ppm, K(r))`；且 `encode_ppm(seconds_from_ppm(K(r), r), r, false) == K(r)`（再次存读稳定）。
  2. `r >= r* ≈ 1.999998` ⇒ `K(r) == 999_999` 且全部 ppm 满足 `encode(decode(ppm)) == ppm`（`r >= 2.0` 为充分子集；`1.999998 <= r < 2.0` 如 `r = 1.999999` 时 `999_999` 解码被夹到 `1.999997` 仍编码回 `999_999`）；`2ε < r < r*` ⇒ `K(r) < 999_999`，不要求顶部 `ppm > K(r)` 不变（归并到 `K(r)` 属预期）。
  3. 必须固定的探针值：`r=0.025, ppm=999999 → 解码 0.024998、再编码 999920`；`r=0.1, ppm=999998 → 解码 0.099998、再编码 999980`；`r=0.1, ppm=999980 → 999980`（不动点）；`r=1.0, K=999998`；`r=1.999999, K=999999` 且 `ppm=999999 → 解码 1.999997、再编码 999999`；`r=1.5e-6`（非法阈值）全部未完成解码 `0.0`。
  4. `encode_ppm` 对合法 `required ≤ 1e6` 的单次上浮不超过 `1e-6 ppm × required ≤ ε`；`FULL_PPM` 恒保持 `FULL_PPM`；同输入重复调用逐位一致。
- `legacy_ppm_from_seconds` 的 `finished`、`cap` 两档（默认 `NOT_FULL_MAX_PPM` 与生产到线 `FULL_PPM`）、超限钳制、`required <= 0`；`is_valid_ppm` 接受 `int`/整值 float、拒 `1000000.5`、字符串、null、负值、超 `FULL_PPM`、NaN/Inf。
- 静态约束：`ProgressUnits` 无 `static var`/`preload(`/`load(`/`FileAccess`；`test_progress_units.gd` 检查之。
- 不改 `colony_state.gd`、配方、建筑、科研、场景、存档或 HUD；测试退出码 0 并打印总检查数。

### D2 验收（认领后实施）

- 同一批测试内 JSON 往返（经 `JSON.stringify`/`JSON.parse_string`）：当前阈值写档 → 用不同阈值或 `work_time_factor`（0.25/1/2/4）读档成功，完成度不变、已到线批次仍待提交且提交恰一次、未到线工单剩余工时按新阈值计算；跨进程冷读由实施 PR 另附证据。
- **重复存读：** 保存→读取→再保存的 `JSON.stringify(serialize())` 逐字节相等；同内存状态两次保存逐字节相等；抽样覆盖未到线工单、`999_999` 边界、到线待提交生产批次、已完成建筑与已解锁科研。
- **接口：** `production_report_as_array()` 单位仍为秒、实现不改单位；`serialize()` 改用 `_production_save_rows()` 的 ppm 行；核对并列出因量化而需调整的跨存读断言（至少 `test_stockpile_stove.gd:568`）。
- **阈值不变量：** 新格式解码遇非法阈值（蓝图 `0 < required <= 2ε`、生产/科研 `required <= 2ε`、生产 `required <= 0`）拒绝并给出明确错误；`required == 0` 的已完工 `power_conduit` 仍可读（`1_000_000` → 秒 `0.0`）；`required == 2ε` 同样拒绝（非完工）。
- schema 10 旧档按 §6 迁移：四类旧拒读断言改为钳制/换算并在 PR 列出；其他旧断言与错误文本不变；损坏 ppm（负、非整、`> 1_000_000`）、新格式不变量冲突（锁定满 ppm、蓝图满 ppm、未解锁 `unlocked`、满料 `complete` 非满 ppm 等）仍拒。
- `Max`/负数/非有限旧秒数仍按原错误拒；加载路径不写槽（对比测试前后槽内容）。
- 改动仅限认领文件；回退按 §8。

## 11. 证据与限制

- 源码事实（§2）来自对基线 `3377de5d` 的静态核对：`colony_state.gd`（`serialize`、`production_report_as_array`、`advance_construction`、`advance_production`、`complete_production`、`add_research_seconds`、各解码段）、`recipe_types.gd`、`building_types.gd`、`research_tree.gd`、`active_content.gd`、`official_mods.gd`，以及 `test_cancel_personal_meal_context.gd`、`test_cook_one_inspector.gd`、`test_stockpile_stove.gd` 的调用点。
- v1.1 审查数值复核：用 Python 双精度按 §4/§5 公式抽样模拟（实际阈值 0.025..14400）发现 `floor` 编码在真实阈值上非幂等：每轮存读可丢 1 ppm（如 `r=4, ppm=129650 → 129649`；`r=0.1` 时 999998 经 18 轮降到 999980），因此加入 `+1e-6 ppm` 偏差。
- v1.2 复核（回应 12-26 17:15/17:16 探针）：对 `r ∈ {0.025,0.1,0.5,1,1.5,2,4,6,10,50,100,150,3600,14400,1e6}` 每个 `r` 全量枚举 `ppm ∈ 0..999_999` 的 Python 双精度模拟，按 §5 公式逐项断言 `encode(decode(ppm)) == min(ppm,K(r))`、`K(r)` 稳定、`decode+ε < r`、误差界 `0 <= raw-decode <= 2ε` 全部 0 反例；并确认 `K(0.025)=999920, K(0.1)=999980, K(0.5)=999996, K(1.0)=999998, K(≥2.0)=999999`。v1.1 的“抽样 267327 点 0 失败”不足以覆盖 `r<2` 的顶部夹取区，已由本版规范映射与分档验收取代。
- v1.3 勘误复核（回应 12-26 18:07 #1138 评论）：Python 双精度按 §5 公式实算：`r=1.999999 → K=999999`、`decode(999999)=1.999997 → encode=999999`、全部 1,000,000 个 ppm 均为不动点；`r=1.999998 → K=999999`、`r=1.999997 → K=999998`；二分得 `K=999999` 临界 `≈ 1.9999979999`（与解析解 `2/(1+1e-6)=1.9999980000` 一致，末位差来自浮点舍入）；对 `r=1.999999` 全量 1,000,000 个 ppm 验证 `encode(decode(ppm)) == min(ppm, K(r))`、`decode + ε < r`、`0 <= raw - decode <= 2ε` 全部 0 反例。公式、接口与 D1/D2 切片不变；仅更正“`⇔ r >= 2.0`”的过强表述。
- #1110 22:30 的 12/12 探针为既有报告结果，本规格未重跑；D1/D2 均未实施。本文档未改代码、未运行 Godot/测试、未触发公共 CI。
- 阈值数值本身（v1.3 LU→秒、科研点数等）归 #1110 产品与后续数据切片，本契约只定存储单位、迁移与回退口径。

## 12. 修订记录

- **v1（`ca383bc0`，2026-12-26）：** 初稿；ppm 单位、三域切换、旧档迁移、顺序门、D1/D2/D3 切片。
- **v1.1（审查修订，2026-12-26）：**
  1. 补阈值不变量 `ε < required ≤ 1e6`（`power_conduit = 0.0` 例外），并明确 `seconds_from_ppm` 的“非完工不判满”保证以 `required > ε` 为前提；补 `(0, ε]` 边界事实与 D2 非法阈值拒绝。
  2. 编码公式加 `+1e-6 ppm` 往返保护偏差，固定 `encode(seconds_from_ppm(ppm)) == ppm` 不动点；D1/D2 增加往返/重复存读验收。
  3. 明确 `production_report_as_array()` 是 serialize 与运行时测试共用访问器，保持秒语义；D2 另增私有 `_production_save_rows()`（ppm）；列明受影响测试与量化断言。
  4. 统一建筑蓝图不变量为 `ppm ≤ 999_999`（满料/未满料一致），旧档未满料蓝图也封顶 `999_999`；取消未满料蓝图 `1_000_000` 特例。
  5. §5 保留生产 `required <= 0` 的 `has no usable recipe` 拒绝；§6 精确列出“四类”受影响旧断言（含 `complete` 建筑超限）；§10 补状态所有权表、JSON 整值 float 往返、`ColonyState.PROGRESS_EPSILON` 必须引用 `ProgressUnits`。
- **v1.2（审查修订，2026-12-26）：**
  1. 明确防满夹取域：`seconds_from_ppm` 的 `min(ppm/1e6·r, r-2ε)` 在 `r<2.0 s` 时对顶部 `999999-K(r)` 个 ppm 归并到规范值 `K(r)`；修正 v1.1“合法 `required≤1e6` 全 ppm 不动点”的过宽表述。精确合同改为：`encode(decode(ppm)) == min(ppm,K(r))`、`K(r)` 二次往返稳定、`r>=2.0` 时 `K=999999` 全 ppm 不动点；新增 `K(0.025)=999920 / K(0.1)=999980 / K(1.0)=999998` 固定探针。
  2. 收紧阈值下界为 `required > 2ε`（`(ε,2ε]` 一并非法，D2 拒绝；D1 固定其解码恒 0 的边界行为）。
  3. §7 重复存读口径随夹取域精确化（`r<2` 顶部首次归并最多 `2ε` 秒，其后稳定，不逐轮丢）。
  4. D1 验收改为规范映射/分档/探针值，不再要求 `r<2` 全部 ppm 不动点；D2 非法阈值断言由 `≤ε` 改为 `≤2ε`。
  5. 同步 §3/§4/§5/§10 的 `K(r)` 术语与 `+1e-6 ppm` 偏差边界（`≤ε` 而非 `<ε`）。
- **v1.3（勘误，2026-12-26，回应 #1138 18:07 评论）：**
  1. 更正 v1.2 性质 4/5 与 §4/§7/§10/§11 验收中“全部 ppm 不动点 ⇔ `r >= 2.0 s`”的过强写法：`r >= 2.0 s` 是防满夹取不发生的条件，也是全部不动点的充分条件，但非必要条件；含 `+1e-6 ppm` 偏差后的精确条件为 `K(r) = 999_999 ⇔ r >= r* = 2/(1+1e-6) ≈ 1.999998 s`。`r* <= r < 2.0`（如 `r=1.999999`）顶部解码已夹取但编码回原 ppm，仍为不动点；`2ε < r < r*` 才发生归并。新增探针 `r=1.999999 → K=999999`。
  2. 不改编码/解码公式、冻结接口、阈值下界、D1/D2 文件范围与验收总数要求；D1 已实现代码（#1153）不受影响，其 `THRESHOLDS` 未含 `[r*, 2.0)` 值故现有断言仍成立（可选补 `r=1.999999` 探针）。
