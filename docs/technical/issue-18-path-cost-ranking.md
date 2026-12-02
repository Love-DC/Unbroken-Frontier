# Issue #18：同优先级工作按真实路径成本排序

**Issue：** [#18](https://github.com/Love-DC/Unbroken-Frontier/issues/18)（SDD-01 后续增强）  
**分支：** `feat/issue-18-path-cost-ranking` → `main`  
**基线：** `main` @ `fb69f8c`（PR #17 合入后）  
**代码与测试提交：** `2449ba0`（其后仅文档提交）  
**证据目录：** [evidence/issue-18](evidence/issue-18/)（`RUN_HEAD.md` 记录精确命令与逐项结果）

---

## 1. 问题

PR #17 合入的调度在**同优先级**下只用稳定目标键决胜：

```
priority（1 最高 .. 4 最低）→ 稳定的目标键字符串升序
```

键是 `mine:<x>,<y>` 与 `research:<tech>`，与距离无关。后果是殖民者会走很远去挖一个键更小的矿，而身旁就有同优先级的矿；采矿与研究之间的比较也只在优先级层面成立，同优先级时由键（`mine:` 永远排在 `research:` 之前）决定，而不是由「哪个更近」决定。

这既是行为缺陷（明显不合理的往返），也是 SDD-01 §9 记录的已知限制。Issue #18 要求：**同优先级候选按 `NavigationService.find_path()` 返回的真实 cost 排序，采矿与研究统一比较，优先级仍是第一排序规则，成本相同用稳定目标键决胜，并且严格限制实际 A\* 调用总数。**

## 2. 排序规则

一次调度 pass 中，每名殖民者的候选按三段键排序：

| 顺序 | 键 | 来源 |
|---|---|---|
| 1 | `priority` 数值升序（1 最高、4 最低；0 已在候选构建阶段剔除） | `WorkSettings` |
| 2 | `cost` 升序（真实路径成本） | `NavigationService.find_path()` |
| 3 | 稳定目标键字符串升序 | 候选生成 |

实现在两处，职责不混：

- `WorkScheduler.rank_candidates()`：仍产出「优先级 → 键」的**测量顺序**，并负责剔除 priority 0；
- `WorkScheduler.sort_by_path_cost()`：对**已测量**的样本按「优先级 → 成本 → 键」排序。调度器只排序数字，不做任何寻路，也不认识地形。

`priority` 是绝对的第一键，不参与与成本的折中。控制器在测量阶段就停止跨优先级比较：一旦某个优先级层出现了可达候选，更低优先级（数值更大）的候选不再测量。

## 3. 成本如何度量

成本必须与「殖民者实际要走的路」一致，所以用的是交互格，不是资源格：

- **采矿**：矿格本身不可站立，成本取该矿格 8 个相邻交互格中**可达且实际最便宜**的一个。`_plan_adjacent()` 先用 `estimate_cost()`（八方向 octile 下界，不寻路）排出探测顺序，再对前 `WORK_APPROACH_PROBES = 4` 个格逐个 `find_path()`，并**比较所有探测成功路径的真实 cost**，保留最小者及其交互格。octile 顺序只决定「先探哪个格」，不决定「选哪个格」——上一版「首个可达即返回」会把绕远路的近格当成答案。
- **研究**：成本是到研究台交互格的一条 `find_path()`。

两者都是「从殖民者当前格到交互格的路径成本」，因此可以放进同一次比较，不需要按工作类别加权或归一化。这也是「采矿与研究统一比较」能成立的前提：如果一边用直线距离、一边用路径成本，排序会偏向其中一类。

探测循环只在**可以证明没有更便宜者**时提前结束：待探格按 octile 估计升序排列，而八方向移动的单步成本恒为 `1` 或 `√2`，所以 octile 估计是真实成本的**可采纳下界**；当下一个待探格的估计已经 ≥ 当前最优成本时，剩余格不可能严格更便宜，停止是安全的。这条规则让常见情形（最近格就是最短路）仍然只花 1 次调用，同时不牺牲「比较真实成本」的正确性。

如果预算在比较完成前耗尽，返回的 plan 会带 `exhausted = true`，含义是「这是已能测量的格里最便宜的一个」，而不是「这是最便宜的格」；调用方（`_measure_candidates()`）据此把本轮排序标记为不完整，见 §4。

测量结果同时就是**分配时要用的路径**：胜出的样本携带 `plan`（path / goal / cost），`_assign_work()` 直接用它下命令，不会再跑一次 A\*。因此「为了比较成本而多花的寻路」只在真正需要比较时发生，而不是每次分配都翻倍。

## 4. A\* 预算

排序引入的新风险是「为了比较而在每个 pass 里跑一遍全图」。约束写在两个常量上，并且**计数单位是真实的 `find_path()` 调用，不是候选目标数**：

| 常量 | 值 | 含义 |
|---|---|---|
| `WORK_MAX_PATH_ATTEMPTS` | 6 | 单名殖民者一个 pass 内可消耗的寻路调用 |
| `WORK_DISPATCH_PATH_BUDGET` | 12 | 整个 pass 内所有殖民者合计的寻路调用上限 |
| `WORK_APPROACH_PROBES` | 4 | 一个采矿候选最多探测的交互格数 |

为什么必须按调用计数：一个采矿候选最坏要探测 4 个交互格，如果按「候选数」计数，6 个候选就是 24 次 A\*。改为按调用计数后，最坏情况是 `min(6, 剩余预算)` 次调用，且无论候选表多大都不会突破 12。

预算由一个 `ctx` 字典在 `_plan_adjacent()` / `_plan_direct()` / `_budgeted_find_path()` 之间传递，调用被拒绝时返回空字典，测量循环立即停止。玩家手动命令传入空 `ctx`，不受这套预算约束——那是一次显式操作，不是反复的后台扫描，语义与之前一致。

另外两条省调用的规则：

- 已被其他殖民者预留的键在测量前就被过滤（`is_claimed_by_other`），不消耗任何 A\*；
- 候选表本身仍有上限（采矿 32 / 研究 16），且 `_measure_candidates()` 在优先级层变化时提前停止。

### 4.1 预算耗尽时：保留「排序不完整」而不是假装排完

预算耗尽有两种形态，都必须被记录，而不是被当成「没有工作」或「不可达」：

1. **整轮排序被截断**：`calls_left` 或 pass 预算在还有同优先级候选未测量时耗尽，循环在该处停止；
2. **单个采矿候选的交互格比较被截断**：`_plan_adjacent()` 返回 `exhausted`，该候选本身有成本，但它不是「已证明最便宜的格」。

两种情况都会写入 `_ranking_incomplete[colonist_id] = "ranking incomplete: path call budget exhausted"`：

- 这个标记与 `_work_notes`（HUD 的单行原因）**分开存放**。分配成功会清掉 note，但不会清掉这个标记——「已经在干活」和「这次排序是部分的」可以同时成立，这正是必须保留它的原因；
- 标记在殖民者忙碌期间跨 pass 存活；等它空闲下来、下一次 pass 真正重新测量时，才在测量前清除；
- 未测量的候选**不进入样本**，因此不会被赋予任何成本，也不会参与 `sort_by_path_cost()`；它们只是被计数（`unmeasured`），并保留在同一优先级层内；
- 被预算拒绝的调用不再被记成 `unreachable: …`：候选根本没被测过，「不可达」会是假信息。

对外暴露三处，同一段文本：

| 出口 | 字段 |
|---|---|
| `work_report()` 每行 | `ranking`（空闲/已测量完成为 `""`） |
| `work_dispatch_stats()` | `ranking_incomplete`（当前持有的殖民者数）、`ranking_reason`、`unmeasured`（最近一次 pass 中因预算未测量的候选数） |
| HUD | 行尾 `[ranking incomplete: path call budget exhausted]`，并在统计行打印 `Ranking: N incomplete` |

## 5. 与预留、提交的关系

排序只改变「选谁」，不改变所有权与提交规则：

- 预留仍由 `_assign_work()` 在真正下命令前 `claim()`；测量阶段不占用任何键，所以一次 pass 不会因为比较而锁住多个目标；
- 若测量后目标已被同 pass 里的另一名殖民者拿走，`claim()` 失败，循环继续尝试**次便宜**的样本，而不是重新测量；
- 提交时的位置校验、失败计数、预留释放、手动抢占、区块 pin 全部沿用 PR #17 的逻辑，未改动。

## 6. 测试与结果

本轮 `full` 从 70 项增至 **75 项**，`shot` 从 5 项增至 **7 项**。新增/替换的 7 项：

| 断言 | 覆盖的要求 |
|---|---|
| `cost_beats_key_when_nearer` | 近处矿的键更大，仍被选中；旧规则会选键更小的远处矿 |
| `cost_orders_mining_and_research` | 同优先级下更近的研究台胜过远处矿 |
| `cost_prefers_cheaper_source_either_way` | 镜像场景：更近的矿胜过同一个研究台 |
| `priority_beats_cheaper_target` | 成本为 0 的矿（priority 2）不得压过更远的研究（priority 1） |
| `cost_tie_falls_back_to_stable_key` | 两个等成本矿选键更小者，重复调度结果一致 |
| `approach_cell_prefers_cheaper_path` | 第一个 octile 交互格 `(3,5)` 可达但要 `5.00`，随后探测的 `(3,6)` 只需 `4.00`，最终选后者（`cost=4.00`、`goal=(3,6)`） |
| `approach_probe_compares_costs` | 该选择花了 `calls=3`；「首个成功即返回」只会有 `calls=1` |
| `approach_probes_are_charged` | 一个采矿候选的探测各计一次调用：`samples=1`、`calls=3`（`calls > samples` 且 `calls <= 4`） |
| `dispatch_path_calls_bounded` | 6 个矿 + 2 名殖民者，`calls=11 <= path_budget(12)`、`samples=11` |
| `claimed_targets_cost_no_path_calls` | 目标已被他人预留时下一 pass 的 `path_calls == 0` |
| `unreachable_candidate_keeps_reason` | 八个交互格全被阻挡：不产出分配、`path_calls=4`，HUD 保留 `unreachable: target_blocked: …` |
| `ranking_incomplete_after_partial_measure` | 10 个矿、1 名殖民者：`samples=6 unmeasured=4 incomplete=1`，原因 `ranking incomplete: path call budget exhausted`；至少一个候选先被成功测量，之后预算才耗尽 |
| `assigned_keeps_ranking_incomplete` | 已分配（`cost=1.41`、`state=moving to work`）的殖民者仍保留该标记，分配不清除它 |
| `partial_ranking_stats_explicit` | `work_dispatch_stats()` 给出同一段文本与 `unmeasured`，诊断可被机器读取 |
| `shot_ranking_incomplete_visible`（shot） | 图形化运行下 HUD 行为 `moving to work mine (2,2) [ranking incomplete: path call budget exhausted]` |
| `shot_ranking_incomplete`（shot） | 截图 `sd01_ranking_incomplete.png` 是上一条的可视记录 |

（`cost_*` 系列替换了原来的 `same_priority_stable`：该断言固定的是「同优先级按键决胜」，正是 Issue #18 要改掉的规则；`unreachable_candidate_keeps_reason` 是上一轮加入的回归守卫——候选从「尝试-失败」改为「测量-跳过」后，HUD 仍必须给出不可达原因。`approach_probes_are_charged` 本轮从「字面 `calls == 2`」收敛为「`samples == 1` 且 `calls > samples` 且 `calls <= 4`」：旧写法固定的是首成功实现的巧合数值，新写法检验的才是「每次探测各计一次调用、且被探测窗口约束」。）

**断言有效性（A/B，均在 75 项全套上实跑）**：

| 反向改动 | 结果 | 失败项 |
|---|---|---|
| `_plan_adjacent()` 恢复「首个可达即返回」 | `73/75` | `approach_cell_prefers_cheaper_path`（`goal=(3,5) want=(3,6) cost=5.00`）、`approach_probe_compares_costs`（`calls=1`） |
| `_assign_work()` 在分配时清除 `_ranking_incomplete` | `72/75` | `ranking_incomplete_after_partial_measure`、`assigned_keeps_ranking_incomplete`、`partial_ranking_stats_explicit` |

上一轮「把 `sort_by_path_cost()` 换成测量顺序」的 A/B 是在当时的 **69 项**集合上跑的，结果为 `69/69`；那一轮的最终套件是 **70/70**，因为第 70 项 `unreachable_candidate_keeps_reason` 是在该 A/B 之后补的。两者不是同一集合，也不是本轮总数；本轮为 **75/75**。

完整结果（Godot `v4.7.2.stable.official.ed1daf0bf`，Windows 10）：

| 套件 | 结果 |
|---|---|
| SDD-01 full | **75/75** |
| SDD-01 cold start / broken / dup | 5/5 · 4/4 · 2/2 |
| HUD 截图（图形化） | 7/7 |
| MVP-01 | 31/31 |
| SimulationClock | 27/27 |
| Navigation | 31/31 |
| MVP-02A / 02B / 02C-A | 174/174 · 148/148 · 166/166 |

合计 **670** 项断言通过（其中 SDD-01 五套件 93 项）。

## 7. 验收条件对照

| 要求 | 实现 | 断言 |
|---|---|---|
| 同优先级按真实 path cost 排序 | `_measure_candidates()` + `sort_by_path_cost()` | `cost_beats_key_when_nearer` |
| 采矿与研究统一比较 | 两者成本都是到交互格的路径成本 | `cost_orders_mining_and_research`、`cost_prefers_cheaper_source_either_way` |
| 优先级仍是第一排序规则 | 测量在优先级层变化处停止；`sort_by_path_cost()` 首键为 priority | `priority_beats_cheaper_target`、`priority_lower_number_wins` |
| 成本相同用稳定键决胜 | 第三键为 `key` | `cost_tie_falls_back_to_stable_key` |
| 严格限制 A\* 调用总数 | 每人 6 次 / 每 pass 12 次 | `dispatch_path_calls_bounded` |
| 交互格探测分别计入预算 | `_budgeted_find_path()` 每次调用计数 | `approach_probes_are_charged` |
| 交互格按真实 cost 取最小值，而不是首个可达 | `_plan_adjacent()` 比较全部已探测成功路径，保留最小 cost 及其交互格 | `approach_cell_prefers_cheaper_path`、`approach_probe_compares_costs` |
| 预算耗尽必须标记测量不完整 | `exhausted` → `_ranking_incomplete`（与 HUD note 分离存放） | `ranking_incomplete_after_partial_measure`、`shot_ranking_incomplete_visible` |
| 已选候选不得清除预算耗尽提示 | 分配只清 note，不清 ranking 标记 | `assigned_keeps_ranking_incomplete` |
| 不得给未测量候选伪造 cost | 未测量候选不进入样本，只计数 `unmeasured` | `partial_ranking_stats_explicit` |
| 不新增通用任务框架 / 跨帧队列 / 全局路径缓存 | 无新增结构；排序在既有 pass 内完成 | 代码审查 |
| 不可达候选仍向 HUD 解释原因 | 测量阶段记录最后一次导航失败原因 | `unreachable_candidate_keeps_reason` |
| 不改动其他系统 | 只改调度测量与排序；预留/提交/存档/导航未动 | 全部回归套件 |

## 8. 设计取舍

1. **成本测量与路径规划合并成一次。** 比较成本需要 `find_path()`，分配也需要；把两者的结果复用，等于「排序几乎免费」。代价是必须先测量再 claim（顺序与旧实现相反），但这恰好也避免了「为了比较而临时锁住多个目标」。
2. **优先级层内比较，层间不比较。** 允许跨层比较会让「优先级 4 的近处矿」压过「优先级 1 的远处研究」，直接违背玩家的设置意图。因此测量在层切换处停止，即便预算还有剩余。
3. **按调用计数而非候选计数。** 采矿一个候选最多 4 次 A\*，按候选计数会低估 4 倍，且随交互格数量放宽而失真。按调用计数让上限与实现细节解耦。
4. **不为「更便宜」放宽正确性。** 路径失败的候选不进入样本，仍走既有的失败计数与原因记录；成本只在可达候选之间比较。
5. **等成本仍按键决胜。** 保留确定性：相同设置、相同地图、重复调度得到同一个目标，这是上一轮就有的可复现性保证。
6. **调度器不寻路。** `sort_by_path_cost()` 只排序数字，控制器负责测量。这样「调度器不懂地形」的边界没有被打破。
7. **只在能证明时提前停止。** 探测窗口本身是硬上限（4 个格），但窗口内的提前退出不是「够用就好」，而是依赖 octile 的可采纳性：单步成本恒为 1 或 √2，任何未探格的真实成本都不小于它的 octile 估计，所以「下一个估计 ≥ 当前最优」时停止是可证明正确的。常见情形仍是 1 次调用，绕路场景才会多探。
8. **「不完整」是与「原因」分开的状态。** 把 `ranking incomplete` 塞进 HUD 的单行原因里，会被一次成功分配顺带清掉；分开存放才能让「正在干活」和「这次排序不完整」同时为真，并且让状态在忙碌期间跨 pass 存活。

## 9. 已知限制 / 未做

1. **交互格探测窗口仍是 4 个格**（`WORK_APPROACH_PROBES`），不是八格全测。自动调度下窗口内的比较是真实的，但如果最便宜的格排在第五到第八位，本轮不会发现它。扩大到 8 会把单个采矿候选的调用上限抬到 8 次，与「严格限制调用总数」冲突；这是一个明确的窗口/成本取舍，不是「首个可达」的遗留。
2. **研究只有一座台站**（最小稳定建筑 id），所以研究候选之间的成本相同，实际比较发生在「采矿 vs 研究」之间。多台站最近台站选择属于后续工作。
3. **没有距离退避或分批测量**：每个 pass 重新测量，不缓存上一次的成本。缓存会引入「目标移动/阻挡后仍用旧成本」的陈旧状态，本轮不引入全局路径缓存。
4. **成本不参与跨 pass 决策**：殖民者已在工作时不会被更近的新目标打断（没有抢占式重排），这与 SDD-01 的「每人同时一个目标」一致。
5. **只验证两名殖民者 + 两类工作**；`WORK_DISPATCH_PATH_BUDGET = 12` 在更多殖民者下是否仍合适未验证（当前等于 2 × 每人上限）。若出现第三名殖民者，pass 预算可能在其测量前耗尽，该殖民者本轮会得到 `ranking incomplete: path call budget exhausted`（而不是假的「不可达」），下一 pass 再试。
6. **部分排序的结论可能不是全局最优。** 预算耗尽时仍会从已测样本里取最便宜者并分配——这是有意的（有活干好过空等），但诊断会同时说明排序不完整；不完整状态不会因为「已经选了」而消失，直到下一次完整测量。
7. **`unmeasured` 是「最近一次 pass」的计数，标记是跨 pass 的。** 二者语义不同，因此 HUD 只打印 `Ranking: N incomplete`，具体未测量数从 `work_dispatch_stats()` 读取；殖民者忙碌时最近一次 pass 可能没有测量动作，此时该计数为 0。

## 10. 复现方式

见 [evidence/issue-18/RUN_HEAD.md](evidence/issue-18/RUN_HEAD.md)（含精确命令、逐项结果、日志与 JSON 路径）。
