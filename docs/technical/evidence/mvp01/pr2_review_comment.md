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
