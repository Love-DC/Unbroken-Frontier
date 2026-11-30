# PR #2 原始审查评论（补取证据）

- 仓库：`Love-DC/Unbroken-Frontier`
- PR：`#2 feat: MVP-01 colonist movement and fog of war`
- 读取接口：`GET https://api.github.com/repos/Love-DC/Unbroken-Frontier/issues/2/comments`
- 读取认证：本机 `GITHUB_PAT` 环境变量，HTTP 200
- 读取时间：2026-11-30（ GMT+8 ）
- PR 状态确认：`draft=true`、`state=open`、`merged=false`、HEAD=`ee6d2986595d83ed653b962c66cec2353c7c7404`

## 评论原文

评论 ID：`7267928033`
作者：`Love-DC`
创建时间：`2026-11-30T03:28:48Z`

```text
## GPT 独立代码审查：暂不验收，需修正后复审

我已检查远程分支 `feat/mvp-01-colonist-fog`（HEAD `7b01f8a`）、关键脚本、自动化驱动、两份 JSON 报告和运行日志。当前 PR 保持 Draft，不合并。

### High — 加载探索数据后，当前可见区域可能不会重新绘制为正常亮度

证据：
- `scripts/dev/colony_exploration.gd::apply_exploration()` 先调用 `ExplorationState.deserialize()`，它会清空 `state._visible`，随后立即调用 `refresh_all_visible_cells()`。
- `FogController.refresh_all_visible_cells()` 此时会把所有已探索格按“已探索但不可见”绘制成暗色。
- 但 `FogController._last_visible` 没有随反序列化清空。下一帧 `refresh_visible()` 重新计算同一组可见格时，因它们仍在 `_last_visible` 中，不会进入 dirty 列表，TileMap 可能一直保持暗色，尽管逻辑状态已是 VISIBLE。

请修复恢复流程：反序列化后使可见缓存失效，并在同一恢复流程中重新计算/绘制当前视野。增加测试断言：恢复后殖民者所在格既是 `VISIBLE`，渲染也确实使用正常地形 atlas，而不是 dim atlas。仅检查 `apply_exploration == true` 不够。

### Medium — 区块卸载/重新加载断言不充分

`scripts/dev/exploration_driver.gd` 第 119–125 行只比较 `explored_after >= explored_before`。由于移动后还会揭示新格，即使之前探索过的格被丢失，计数仍可能增加，测试仍会通过。

请记录一个明确的已探索世界格，在确认它所在 chunk 已卸载后再返回，断言同一坐标仍为 EXPLORED/VISIBLE；同时检查 streamer 的 unload/load 或 cache 指标，证明确实发生了卸载与重载。

### Medium — 自动化运行日志出现大量区块 tile 预算警告

`docs/technical/evidence/mvp01/auto_headless.log` 和 `auto_graphical.log` 多次出现：
`[ChunkStreamer] tile op budget exceeded: 1024 > 0`
随后 remaining 变为负数。

调用栈指向 `ChunkStreamer._update_ranges()` 中的缓存恢复路径；自动化驱动使用 teleport 触发远距离镜头切换，可能在同一帧同步恢复多个缓存区块。该路径不是本 PR 新增的算法，但本次证据不能据此宣称运行无警告或 tile budget 得到遵守。

请二选一：
1. 自动化验证采用真实移动/分帧移动，避免测试夹具制造瞬时 teleport 负载，并补充一次默认速度下的正常移动运行证据；或
2. 若产品允许此类快速切换，则修复统一 tile 操作预算，确保 cache/disk restore 也服从预算。

### 交付要求

修复后更新自动化报告和验收文档，保留原始失败/修复证据，不要把失败结果覆盖成无痕通过。PR 继续保持 Draft，待复审通过后再转 Ready。
```

## 本轮对应关系

- High：已由 `FogController.refresh_after_exploration_restore()` 清除旧可见缓存、重算并重绘；回归项 `restore_colonist_tile_visible`、`restore_tile_rendered_normal` PASS。
- Medium 1：已用具体世界格 `(-40,-25)` 记录跨卸载/重载状态，回归项 `unload_reload_keeps_exact_tile`、`unload_reload_rendered_not_black` PASS。
- Medium 2：已在 `ChunkStreamer._can_apply_chunk()` 统一约束生成/缓存/磁盘恢复路径；修复后 headless/图形日志 `budget exceeded` 均为 0。
- 交付要求：原始失败证据保留在 `before_fix/`；修复后证据保留在主目录；PR 保持 Draft、open、未合并。

## 后续审查评论（原文）

以下三条为本轮之后依次到达的复审评论，按时间顺序归档；对应处理结果见本节末尾的"最终处理状态"。

### 评论 `7268685714`（2026-11-30T04:20:25Z，第二轮复审）

```text
## 第二轮独立复审：原三项修复基本成立，仍有两个收尾项

我已检查当前 PR head `867fe20` 的脚本、自动化驱动、最终 JSON、7 份新运行日志、日志分类和验收文档。

### 已确认修复

1. **存档恢复后的渲染**：`refresh_after_exploration_restore()` 清空旧的 `_last_visible`，重算视野，并重绘当前可见格与旧可见格。新测试同时检查逻辑状态和实际 atlas（normal / dim）。这一修复的代码路径与测试断言对应，原先的 High 问题已解决。
2. **准确的卸载/重载断言**：现在检查明确坐标 `(-40,-25)`、所属 chunk `(-2,-1)` 的 active → inactive / unload count 增加 → active，并再次检查同一格状态与渲染。相比仅比较探索总量，证据有效得多。
3. **缓存/磁盘/生成区块应用预算**：新增 `_can_apply_chunk()`，目前每帧最多应用一块（1024 tiles）；本轮日志未发现 `budget exceeded`。原始日志已保留。

### 仍需收尾

**Medium — tile 操作预算当前没有覆盖区块卸载**

`ChunkStreamer._unload()` 仍然直接调用 `ChunkView.erase_chunk()`；后者对一个 chunk 循环执行 1024 次 `erase_cell()`。一次 `_update_ranges()` 可以卸载多个 active chunk，而 `_tile_ops_last_frame` 目前只统计 `apply_chunk()`，不统计 erase 操作。

因此，7 份日志中 0 条 `budget exceeded` 只能证明 chunk 应用路径没有超预算，不能证明总 TileMap 操作遵守 1024/frame。请至少增加 erase 操作计数与对角线/快速移动场景验证；若确实能超过预算，再把卸载纳入分帧队列。验收报告不要把 apply-only 统计表述为所有 tile ops 的统一预算。

**Low — 缺少默认殖民者速度的运行证据**

本轮命令行仍使用 `--uf-mvp-speed=9000`，日志分析说明长途动作改为 480 px/s。当前没有一项独立断言证明默认 `move_speed=96 px/s` 下，殖民者能正常接收命令、移动并更新镜头/视野。请增加一次短距离默认速度测试，或在实际图形运行中明确记录默认速度行为。

另外，`docs/technical/mvp01-acceptance.md` 中记录的 PR head 仍是 `ee6d298`，而当前 PR head 已是 `867fe20`；PR 描述的旧测试数也仍为 20/25，应同步成最新状态。

### PR 处理

PR #2 目前仍为 Draft、open、未合并。原三项审查问题可标记为已解决；上述收尾项完成或明确记录为已知限制后，再进行最终验收。不要合并。
```

### 评论 `7269025996`（2026-11-30T04:43:27Z，第三轮复审）

```text
## 第三轮独立复审：核心修复成立，验收表述还需精确化

我已复核当前 PR HEAD `30445f3485209ed5262836fd9f00d64fa6272317`、`ChunkStreamer` / `ChunkView` / `FogController` 代码、预算测试场景、逐帧 JSON、默认速度报告和验收文档。

### 已确认

1. **ChunkStreamer apply / erase 共用预算**：apply 与 erase 通过同一 FIFO 队列调度；`_tile_ops_last_frame` 同时累计两种操作。逐帧 JSON 共 3146 帧，直方图为 2656 帧 0 次、490 帧 1024 次，最大 1024，合计 501760，与 `view_applied + view_erased` 相符，超限 0，队列清空。该部分实现与证据一致。
2. **默认移动速度**：报告显示默认值 96 px/s、无 speed override，实测 96.0785 px/s；命令接受、移动完成、相机跟随和 fog 刷新断言均通过。
3. **原 MVP-01 回归**：Headless 31/31、Graphical 38/38，默认速度 7/7、预算 25/25 和五项既有回归共 171 项检查，报告均为 PASS。日志中 Beehave / VECS 插件层 ERROR 已如实记录，未被说成已修复。

### 需要修正文档 / 测试语义的事项

**1. 明确预算边界，避免称为"所有 TileMap 写入"的全局预算。**

当前预算测试场景 `tile_budget_test.tscn` 只有 Camera2D、ChunkView、ChunkStreamer 和 BudgetDriver，不包含 FogController。与此同时，`ChunkView.refresh_tiles()` 仍会独立执行 TileMap 写入；`ops_since_start()` 虽然提供 `refreshed` 计数，但逐帧预算数组只记录 ChunkStreamer 的 apply + erase，未纳入 fog refresh。

因此，本轮证据足以证明 **ChunkStreamer 区块 apply / erase 的统一预算**，但不能证明所有来源的 TileMap 写入（包括 fog refresh）全局不超过 1024/frame。请在验收文档、日志分析和 PR 描述中明确预算范围，不要使用会让人误解为全局所有 TileMap 写入的表述。本轮不要求擅自扩大到 FogController，除非现有正式规格确实要求全局预算。

**2. 修正 erase/re-enter 测试的断言表述。**

当前驱动只检查 `queued_erase > 0`，还没有确认目标 chunk 在重入前确实位于 erase 队列中。请在移动回目标区块前增加目标级断言：`is_chunk_erasing(target_chunk) == true`；重入后再断言它不再 erasing 且重新 active。

另需注意：`_drain_one_op()` 每帧只处理一个队列项，而一个 chunk 恰好是 1024 个 tile ops，所以现有调度下每个 erase 队列项会在一个帧内完整擦除；当前测试证明的是"尚未执行的排队 erase 被取消/重入"，并没有证明"擦除进行到一半时被取消"。请将测试注释和报告改成实际覆盖的情形，不要声称已经验证了部分擦除中断。无需为此扩大调度架构。

**3. 修正 same-frame 测试名称/描述。**

`same_frame_load_and_erase` 目前证明的是同帧出现 load requests 和 erase enqueue（16 / 7），不是同帧实际执行了两类 TileMap 写入。因为当前 FIFO 每帧只 drain 一个队列项，两类实际写操作是按帧串行执行的。请在测试说明中明确这是"同帧请求入队 + 统一队列串行执行"，不要写成两类 TileMap 写操作同帧同时执行。

**4. PR 描述仍需更新。**

PR body 仍是旧版 Headless 20、Graphical 25、5 张截图。请同步到本轮实际结果，并记录测试代码 SHA `52361a11bd264f6a398151c616283ea5cb3be3b2`、最终 PR HEAD `30445f3485209ed5262836fd9f00d64fa6272317`，以及上述预算范围说明。

### PR 处理

目前 PR 仍保持 Draft / Open / 未合并。上述是验收文档和证据语义的准确性收尾，不是要求重做已经通过的全部测试。修正并推送后请反馈最新 HEAD；不要合并，也不要转 Ready。
```

### 评论 `7269400233`（2026-11-30T05:09:09Z，终审：文档一致性）

```text
## 最后一处文档一致性问题

本轮复审收尾的测试驱动与第三轮日志分析已正确说明：当前调度器每帧只处理一个 FIFO 队列项，一个 chunk 恰好 1024 cells，erase 操作使用完整 1024 budget，因此目标区块的 erase 在被执行时会于单帧完成；本次重入测试证明的是 **erase 请求尚在队列中时被取消**，没有证明"擦除到一半再取消"。

但仍有两处旧表述未同步：

1. `docs/technical/mvp01-acceptance.md` 的核心实现方式仍写着擦除通过 `erase_chunk_partial()` "分帧进行"。
2. `maaack's-game-template/scripts/world/chunk_streamer.gd` 文件头注释仍写着 erase "continued on later frames"，以及 re-enter 会重绘"partially erased cells"。

请仅修正文档/注释措辞，准确说明：
- erase 请求进入统一 FIFO 队列；
- 当前调度每帧处理一个队列项，完整区块 erase 的 1024 ops 在一个帧内完成；
- 若尚未执行的 erase 请求仍在队列中，chunk 重新进入时可取消该请求并复用数据；
- 当前测试未验证部分擦除中断。

不需要改运行逻辑，不需要重新运行全部回归。完成后提交并推送；PR 描述中已列明本轮 28 项预算测试和当前 HEAD `2f076ddc2ffcb5b004ecf4018e7f9260609ab196`，保持 Draft / Open / 未合并。
```

## 最终处理状态

| 评论 | 关注点 | 处理结果 | 证据 |
|---|---|---|---|
| `7267928033` | 恢复后渲染、卸载重载断言、预算警告 | 已修复 | `review_after_fix_*`、`third_round/` |
| `7268685714` | erase 纳入预算、默认 96 px/s 证据、文档 HEAD 过时 | 已修复（`52361a1` 统一 FIFO 预算；默认速度 7/7） | `third_round/` |
| `7269025996` | 预算范围表述、目标区块 erase 断言、同帧命名 | 已修正（`1934351`） | `third_round_final/` |
| `7269400233` | `chunk_streamer.gd` 与验收文档残留"分帧擦除/续擦"措辞 | 已修正（注释与文档，不改运行逻辑） | 本轮提交 |

一致性核对：测试代码 SHA `1934351`（28 项预算测试）→ 文档提交 HEAD `2f076dd` → 本轮仅注释/文档修订。PR #2 全程保持 Draft / open / 未合并，未创建新分支。
