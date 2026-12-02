# Issue #18：同优先级工作按真实路径成本排序

**Issue：** [#18](https://github.com/Love-DC/Unbroken-Frontier/issues/18)（SDD-01 后续增强）  
**分支：** `feat/issue-18-path-cost-ranking` → `main`  
**基线：** `main` @ `fb69f8c`（PR #17 合入后）  
**代码与测试提交：** `1c64705`（其后仅文档提交）  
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

- **采矿**：矿格本身不可站立，成本取该矿格 8 个相邻交互格中**可达且最便宜**的一个。`_plan_adjacent()` 先用 `estimate_cost()`（八方向 octile 下界，不寻路）排序，再对前 `WORK_APPROACH_PROBES = 4` 个格逐个 `find_path()`，取第一个成功者。这里的成本与「走过去要多久」同量纲。
- **研究**：成本是到研究台交互格的一条 `find_path()`。

两者都是「从殖民者当前格到交互格的路径成本」，因此可以放进同一次比较，不需要按工作类别加权或归一化。这也是「采矿与研究统一比较」能成立的前提：如果一边用直线距离、一边用路径成本，排序会偏向其中一类。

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

## 5. 与预留、提交的关系

排序只改变「选谁」，不改变所有权与提交规则：

- 预留仍由 `_assign_work()` 在真正下命令前 `claim()`；测量阶段不占用任何键，所以一次 pass 不会因为比较而锁住多个目标；
- 若测量后目标已被同 pass 里的另一名殖民者拿走，`claim()` 失败，循环继续尝试**次便宜**的样本，而不是重新测量；
- 提交时的位置校验、失败计数、预留释放、手动抢占、区块 pin 全部沿用 PR #17 的逻辑，未改动。

## 6. 测试与结果

本轮 `full` 从 62 项增至 **70 项**。新增/替换的 10 项：

| 断言 | 覆盖的要求 |
|---|---|
| `cost_beats_key_when_nearer` | 近处矿的键更大，仍被选中；旧规则会选键更小的远处矿 |
| `cost_orders_mining_and_research` | 同优先级下更近的研究台胜过远处矿 |
| `cost_prefers_cheaper_source_either_way` | 镜像场景：更近的矿胜过同一个研究台 |
| `priority_beats_cheaper_target` | 成本为 0 的矿（priority 2）不得压过更远的研究（priority 1） |
| `cost_tie_falls_back_to_stable_key` | 两个等成本矿选键更小者，重复调度结果一致 |
| `approach_probes_are_charged` | 一个采矿候选、首个交互格被阻挡：`path_calls == 2`、`cost_samples == 1`，证明探测按调用计数 |
| `dispatch_path_calls_bounded` | 6 个矿 + 2 名殖民者，`path_calls <= path_budget(12)`、`samples <= calls` |
| `claimed_targets_cost_no_path_calls` | 目标已被他人预留时下一 pass 的 `path_calls == 0` |
| `unreachable_candidate_keeps_reason` | 八个交互格全被阻挡：不产出分配、`path_calls == 4`，HUD 保留 `unreachable: target_blocked: …` |

（`cost_*` 系列替换了原来的 `same_priority_stable`：该断言固定的是「同优先级按键决胜」，正是 Issue #18 要改掉的规则；`unreachable_candidate_keeps_reason` 则是本轮改动带来的回归守卫——候选从「尝试-失败」改为「测量-跳过」后，HUD 仍必须给出不可达原因。）

**断言有效性（A/B）**：把 `sort_by_path_cost()` 换成直接返回测量顺序（即旧的键排序），`full` 变为 `65/68`，失败的恰好是 `cost_beats_key_when_nearer`、`cost_orders_mining_and_research`、`cost_prefers_cheaper_source_either_way`，日志中 `near_owner=` / `mining_owner=worker-a` 显示旧规则确实选了远处矿。恢复后 `70/70`。

完整结果（Godot `v4.7.2.stable.official.ed1daf0bf`，Windows 10）：

| 套件 | 结果 |
|---|---|
| SDD-01 full | **70/70** |
| SDD-01 cold start / broken / dup | 5/5 · 4/4 · 2/2 |
| HUD 截图（图形化） | 5/5 |
| MVP-01 | 31/31 |
| SimulationClock | 27/27 |
| Navigation | 31/31 |
| MVP-02A / 02B / 02C-A | 174/174 · 148/148 · 166/166 |

合计 **663** 项断言通过。

## 7. 验收条件对照

| 要求 | 实现 | 断言 |
|---|---|---|
| 同优先级按真实 path cost 排序 | `_measure_candidates()` + `sort_by_path_cost()` | `cost_beats_key_when_nearer` |
| 采矿与研究统一比较 | 两者成本都是到交互格的路径成本 | `cost_orders_mining_and_research`、`cost_prefers_cheaper_source_either_way` |
| 优先级仍是第一排序规则 | 测量在优先级层变化处停止；`sort_by_path_cost()` 首键为 priority | `priority_beats_cheaper_target`、`priority_lower_number_wins` |
| 成本相同用稳定键决胜 | 第三键为 `key` | `cost_tie_falls_back_to_stable_key` |
| 严格限制 A\* 调用总数 | 每人 6 次 / 每 pass 12 次 | `dispatch_path_calls_bounded` |
| 交互格探测分别计入预算 | `_budgeted_find_path()` 每次调用计数 | `approach_probes_are_charged` |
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

## 9. 已知限制 / 未做

1. **交互格探测仍是「按估算排序后取首个可达」**，不是八个格全测后的最小值。全测会把单个采矿候选的成本从最多 4 次提高到最多 8 次调用，与「严格限制调用总数」冲突。
2. **研究只有一座台站**（最小稳定建筑 id），所以研究候选之间的成本相同，实际比较发生在「采矿 vs 研究」之间。多台站最近台站选择属于后续工作。
3. **没有距离退避或分批测量**：每个 pass 重新测量，不缓存上一次的成本。缓存会引入「目标移动/阻挡后仍用旧成本」的陈旧状态，本轮不引入全局路径缓存。
4. **成本不参与跨 pass 决策**：殖民者已在工作时不会被更近的新目标打断（没有抢占式重排），这与 SDD-01 的「每人同时一个目标」一致。
5. **只验证两名殖民者 + 两类工作**；`WORK_DISPATCH_PATH_BUDGET = 12` 在更多殖民者下是否仍合适未验证（当前等于 2 × 每人上限）。若出现第三名殖民者，pass 预算可能在其测量前耗尽，该 colonist 本轮会得到 `unreachable: path call budget exhausted`，下一 pass 再试。

## 10. 复现方式

见 [evidence/issue-18/RUN_HEAD.md](evidence/issue-18/RUN_HEAD.md)（含精确命令、逐项结果、日志与 JSON 路径）。
