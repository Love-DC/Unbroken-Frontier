# PR 描述（Issue #18 / 同优先级真实路径成本排序）

分支：`feat/issue-18-path-cost-ranking` → `main`
代码与测试提交：`2449ba0`（其后仅文档提交）
基线：`main` @ `fb69f8c`（PR #17 合入后）

---

## 标题

```
feat(work): rank same-priority work by real path cost (Issue #18)
```

## 正文

实现 Issue #18：调度在同优先级下不再用稳定目标键决胜，而是用共享 `NavigationService.find_path()` 返回的真实路径成本。优先级仍是第一排序规则，成本相同回退到稳定键。

### 改了什么

- **排序三段键**：`priority` → 真实 `cost` → 稳定目标键。`WorkScheduler.sort_by_path_cost()` 负责排序数字，控制器负责测量，调度器仍然不做任何寻路。
- **测量即规划**：胜出候选携带 `plan`（path / goal / cost），`_assign_work()` 直接用它下命令，不会为分配再跑一次 A*。
- **采矿与研究统一比较**：两边成本都是「到交互格的路径成本」；采矿取 8 个相邻格中**已探测且实际最便宜**的一个。
- **交互格按真实成本选，而不是首个可达**：`_plan_adjacent()` 比较 `WORK_APPROACH_PROBES = 4` 窗口内每个探测成功的路径 cost，保留最小者及其交互格与 cost。octile 顺序只决定探测顺序。只有当剩余格的可采纳下界（octile 估计）已经 ≥ 当前最优时才提前停止——单步成本恒为 1 或 √2，因此这个停止条件是**可证明正确的**，不是「够用就好」。
- **预算耗尽 = 排序不完整，而不是「没有工作」**：当每人 6 次或每 pass 12 次 `find_path()` 预算在比较完成前耗尽时，plan 带 `exhausted`，`_measure_candidates()` 写入 `ranking incomplete: path call budget exhausted`。该标记与 HUD 单行原因**分开存放**：一次成功分配只清原因，不清标记，所以「正在干活」和「这次排序不完整」可以同时为真，且标记跨 pass 存活到下一次完整测量。未测量的候选不进入样本，**不会得到伪造的 cost**；预算拒绝的调用也不会被记成 `unreachable`。
- **优先级绝对优先**：测量在优先级层变化处停止——只要更高优先级层出现了可达候选，更低优先级的候选不再测量。
- **A\* 预算按调用计数**：单名殖民者每 pass 最多 `WORK_MAX_PATH_ATTEMPTS = 6` 次，整个 pass 最多 `WORK_DISPATCH_PATH_BUDGET = 12` 次；采矿候选的每个交互格探测各计一次。已被他人预留的目标在测量前过滤，消耗 0 次。上限值本轮未改动。
- **失败回退**：测量后若目标已被同 pass 的另一名殖民者 claim，`claim()` 失败则尝试次便宜的样本，不重新测量。
- 预留、手动抢占、提交位置校验、失败计数、区块 pin、存档结构、导航服务与资源提交逻辑**均未改动**；没有新增任务框架、跨帧队列或全局路径缓存。

### 新增/替换的断言（`full` 70 → 75，`shot` 5 → 7）

| 断言 | 覆盖 |
|---|---|
| `cost_beats_key_when_nearer` | 近处矿键更大仍胜出（`cost=1.00`） |
| `cost_orders_mining_and_research` | 同优先级更近研究台胜过远处矿（`cost=2.00`） |
| `cost_prefers_cheaper_source_either_way` | 镜像场景：更近矿胜过同一研究台（`cost=0.00`） |
| `priority_beats_cheaper_target` | 0 成本矿（priority 2）不敌更远研究（priority 1） |
| `cost_tie_falls_back_to_stable_key` | 等成本选 `mine:4,2`，重复调度一致 |
| `approach_cell_prefers_cheaper_path` | 首个 octile 交互格可达但要 `5.00`，后探的格 `4.00`，选后者（`goal=(3,6)`） |
| `approach_probe_compares_costs` | 该选择 `calls=3`；首个成功即返回只会有 `calls=1` |
| `approach_probes_are_charged` | 单候选 `samples=1`、`calls=3`（`calls > samples` 且 `<= 4`），探测各计一次 |
| `dispatch_path_calls_bounded` | 6 矿 + 2 人：`calls=11 samples=11 cap=12` |
| `claimed_targets_cost_no_path_calls` | 目标已被预留：`first_calls=1 second_calls=0` |
| `unreachable_candidate_keeps_reason` | 交互格全堵：不分配、`calls=4`，HUD 保留 `unreachable: target_blocked` |
| `ranking_incomplete_after_partial_measure` | 10 矿 1 人：`samples=6 unmeasured=4 incomplete=1`（先测到候选，再耗尽） |
| `assigned_keeps_ranking_incomplete` | 已分配的殖民者仍保留 `ranking incomplete: …`（`cost=1.41`，`moving to work`） |
| `partial_ranking_stats_explicit` | `work_dispatch_stats()` 暴露同一段文本与 `unmeasured` |
| `shot_ranking_incomplete_visible` / `shot_ranking_incomplete` | HUD 行尾显示该提示，并留下 `sd01_ranking_incomplete.png` |

原 `same_priority_stable` 被移除——它固定的正是 Issue #18 要改掉的「同优先级按键决胜」。

**A/B 验证（75 项全套）**：

| 反向改动 | 结果 | 失败项 |
|---|---|---|
| `_plan_adjacent()` 恢复「首个可达即返回」 | `73/75` | `approach_cell_prefers_cheaper_path`（`cost=5.00`、`goal=(3,5)`）、`approach_probe_compares_costs`（`calls=1`） |
| 分配时清除 `_ranking_incomplete` | `72/75` | `ranking_incomplete_after_partial_measure`、`assigned_keeps_ranking_incomplete`、`partial_ranking_stats_explicit` |

上一轮「`sort_by_path_cost()` 换成测量顺序」的 A/B 跑在当时的 69 项集合上（`69/69`），而那一轮最终套件是 70 项（第 70 项在该 A/B 之后补入）；本轮为 75 项，A/B 见上表。

### 测试结果（Godot 4.7.2 本地实跑）

| 套件 | 结果 |
|---|---|
| SDD-01 full | **75/75** |
| SDD-01 verify / broken / dup | 5/5 · 4/4 · 2/2 |
| HUD 截图（图形化） | 7/7 |
| MVP-01 / Clock / Nav | 31 · 27/27 · 31/31 |
| MVP-02A / 02B / 02C-A | 174/174 · 148/148 · 166/166 |

合计 **670** 项断言通过。命令、日志与 JSON 见 `docs/technical/evidence/issue-18/RUN_HEAD.md`；说明见 `docs/technical/issue-18-path-cost-ranking.md`。

### 未做 / 已知限制

1. 交互格探测窗口仍是 4 格，不是八格全测：最便宜的格若排在第五到第八位，本轮发现不了（扩到 8 会把单候选上限抬到 8 次调用）。窗口内的比较是真实成本比较，不是首个可达。
2. 预算耗尽时仍从已测样本里取最便宜者分配（有活干好过空等），但排序不完整状态会被保留并展示；未测量候选不计成本。
3. 研究仍只有一座台站（最小稳定建筑 id），研究候选之间成本相同，实际比较发生在「采矿 vs 研究」之间。
4. 不缓存跨 pass 成本；不引入全局路径缓存，避免陈旧成本。
5. 已在工作的殖民者不会被更近的新目标抢占式打断（沿用「每人同时一个目标」）。
6. `WORK_DISPATCH_PATH_BUDGET = 12` 只按 2 名殖民者验证（等于 2 × 每人上限）；第三名殖民者可能本轮拿不到预算，此时得到的是 `ranking incomplete: path call budget exhausted`，不是假的「不可达」。
