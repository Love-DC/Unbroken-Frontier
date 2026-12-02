# PR 描述（Issue #18 / 同优先级真实路径成本排序）

分支：`feat/issue-18-path-cost-ranking` → `main`
代码与测试提交：`1c64705`（其后仅文档提交）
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
- **采矿与研究统一比较**：两边成本都是「到交互格的路径成本」（采矿取 8 个相邻格中可达且最便宜的一个），同量纲，可放进同一次比较；不是一边直线距离、一边路径成本。
- **优先级绝对优先**：测量在优先级层变化处停止——只要更高优先级层出现了可达候选，更低优先级的候选不再测量，更便宜的次优先工作不会压过高优先级工作。
- **A\* 预算按调用计数**：单名殖民者每 pass 最多 `WORK_MAX_PATH_ATTEMPTS = 6` 次 `find_path()`，整个 pass 最多 `WORK_DISPATCH_PATH_BUDGET = 12` 次；采矿候选的每个交互格探测各计一次（最多 `WORK_APPROACH_PROBES = 4`）。已被他人预留的目标在测量前过滤，消耗 0 次。
- **失败回退**：测量后若目标已被同 pass 的另一名殖民者 claim，`claim()` 失败则尝试次便宜的样本，不重新测量。
- 预留、手动抢占、提交位置校验、失败计数、区块 pin、存档结构、导航服务与资源提交逻辑**均未改动**；没有新增任务框架、跨帧队列或全局路径缓存。

### 新增/替换的断言（`full` 62 → 70）

| 断言 | 覆盖 |
|---|---|
| `cost_beats_key_when_nearer` | 近处矿键更大仍胜出（`cost=1.00`） |
| `cost_orders_mining_and_research` | 同优先级更近研究台胜过远处矿（`cost=2.00`） |
| `cost_prefers_cheaper_source_either_way` | 镜像场景：更近矿胜过同一研究台（`cost=0.00`） |
| `priority_beats_cheaper_target` | 0 成本矿（priority 2）不敌更远研究（priority 1） |
| `cost_tie_falls_back_to_stable_key` | 等成本选 `mine:4,2`，重复调度一致 |
| `approach_probes_are_charged` | 单候选首个交互格被挡：`calls=2 samples=1` |
| `dispatch_path_calls_bounded` | 6 矿 + 2 人：`calls=11 samples=11 cap=12` |
| `claimed_targets_cost_no_path_calls` | 目标已被预留：`first_calls=1 second_calls=0` |
| `unreachable_candidate_keeps_reason` | 交互格全堵：不分配、`calls=4`，HUD 保留 `unreachable: target_blocked` |

原 `same_priority_stable` 被移除——它固定的正是 Issue #18 要改掉的「同优先级按键决胜」。

**A/B 验证**：把 `sort_by_path_cost()` 换成直接返回测量顺序（旧键排序），恰好三项成本断言失败（`cost_beats_key_when_nearer`、`cost_orders_mining_and_research`、`cost_prefers_cheaper_source_either_way`）；恢复后 70/70。

### 测试结果（Godot 4.7.2 本地实跑）

| 套件 | 结果 |
|---|---|
| SDD-01 full | **70/70** |
| SDD-01 verify / broken / dup | 5/5 · 4/4 · 2/2 |
| HUD 截图（图形化） | 5/5 |
| MVP-01 / Clock / Nav | 31 · 27/27 · 31/31 |
| MVP-02A / 02B / 02C-A | 174/174 · 148/148 · 166/166 |

合计 **663** 项断言通过。命令、日志与 JSON 见 `docs/technical/evidence/issue-18/RUN_HEAD.md`；说明见 `docs/technical/issue-18-path-cost-ranking.md`。

### 未做 / 已知限制

1. 交互格只探测按 octile 估算排序的前 4 个，不是八格全测的最小值（全测会把单候选上限抬到 8 次调用，与「严格限制调用总数」冲突）。
2. 研究仍只有一座台站（最小稳定建筑 id），研究候选之间成本相同，实际比较发生在「采矿 vs 研究」之间。
3. 不缓存跨 pass 成本；不引入全局路径缓存，避免陈旧成本。
4. 已在工作的殖民者不会被更近的新目标抢占式打断（沿用「每人同时一个目标」）。
5. `WORK_DISPATCH_PATH_BUDGET = 12` 只按 2 名殖民者验证（等于 2 × 每人上限）。
