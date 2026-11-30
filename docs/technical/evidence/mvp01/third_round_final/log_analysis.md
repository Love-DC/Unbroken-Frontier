# MVP-01 第三轮复审收尾：预算范围说明与预算测试日志分析

时间：2026-11-30（GMT+8）
分支：`feat/mvp-01-colonist-fog`
测试对应代码提交：`1934351f512b08b5b1bd2446586161829dc8c6df`（`test: assert target-chunk erase queue and scope budget report`）
上一轮全量回归代码提交：`52361a11bd264f6a398151c616283ea5cb3be3b2`
Godot：4.7.2-stable official，Windows，gl_compatibility
说明：本轮只改测试驱动与文档，游戏运行时代码（`chunk_streamer.gd` / `chunk_view.gd`）零改动，因此只重跑预算测试与解析检查。原始第三轮证据保留在 `third_round/`，未覆盖未删除。

## 1. 预算范围（准确表述）

**ChunkStreamer 区块 apply/erase 操作统一预算：1024 operations/frame。**

| 项 | 是否在本预算内 | 依据 |
|---|---|---|
| 区块生成 apply | 是 | `_queue_apply()` → `_drain_one_op()` |
| 缓存恢复 apply | 是 | 同上 |
| 磁盘恢复 apply | 是 | 同上 |
| 区块卸载 erase | 是 | `_queue_erase()` → `erase_chunk_partial()` |
| `ChunkView.refresh_tiles()`（FogController 迷雾重绘） | **否** | 独立写入路径，逐格 `set_cell`，未入队 |

`tile_budget_test.tscn` 只实例化 `TileMapLayer` + `ChunkStreamer`，**没有实例化 `FogController`**，报告里 `view_refreshed = 0` 即为证据。因此本报告不得被解读为“游戏内所有来源的 TileMap 写入全局不超过 1024/frame”，只覆盖上表前四行。

## 2. 执行命令

```text
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --editor --quit
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/tile_budget_test.tscn"
```

解析检查：无 `Parse Error` / `SCRIPT ERROR`。

## 3. 结果

```text
[TILE_BUDGET_RESULT] ok=true checks=28 max_frame_ops=1024 budget_exceeded=0 queue_remaining=0
```

28 项断言全部 PASS（原 25 项 + 新增 3 项）。日志末尾仍只有 1 条 Beehave 退出清理 `ERROR: Capture not registered: 'beehave'.`，与第三轮一致，非本轮引入。

### 3.1 新增：目标区块 erase 队列断言

```text
[PASS] target_erase_queued_before_reenter chunk=(23, 20) observed_frame=1 pending_erases=62
[PASS] reentered_chunk_active chunk=(23, 20)
[PASS] reentered_chunk_not_erasing chunk=(23, 20)
[PASS] reentered_tile_repainted atlas=2
[PASS] reentered_chunk_no_holes holes=0/1024
[PASS] reentered_chunk_atlas_matches_terrain mismatched=0/1024
```

含义：远距离移动后，目标区块 `(23,20)` 的 erase 请求确实在统一队列中（`is_chunk_erasing() == true`，同帧另有 62 项擦除待处理）；随后相机返回该区块，请求被取消，区块重新 active、不再 erasing，整块 1024 格的渲染 atlas 与地形 id 逐格一致，无空洞、无错误 atlas。

新增的全块审计依据：本场景无 `FogController`，`_atlas_for()` 直接返回地形 id，因此“渲染 atlas == `get_terrain_at()`”可作为逐格正确性判据，不再只靠一个探针格。

**粒度说明（不夸大）**：`_drain_one_op()` 每帧只处理一个 FIFO 队列项，而一个整块 erase 恰好是 1024 ops（等于整个预算），所以擦除请求一旦被执行，就在**该帧内完成**。本轮验证的是**“erase 请求仍在队列中（尚未执行）时重新进入并取消该请求”**，**没有**验证“擦除到一半再取消”——`erase_chunk_partial()` 保留的游标分支在当前调度下每次都会拿到完整 1024 预算，因此永远不会被部分消费。连续 3 次运行 `observed_frame` 均为 1，结果稳定。

### 3.2 修改：同帧检查更名

`same_frame_load_and_erase` → `same_frame_load_request_and_erase_enqueue`

```text
[PASS] same_frame_load_request_and_erase_enqueue load_requests=16 erase_enqueued=7 (same frame, serial execution)
```

准确含义：同一帧内同时出现了 16 个加载**请求**与 7 个擦除**入队**，证明调度层把两类操作放进同一个队列统一处理；**不**证明两类 TileMap 写入在同一帧执行——调度器每帧只处理一个队列项，实际 apply 与 erase 写入按帧串行。测试逻辑未变，只改名称与说明。

### 3.3 新增：整块残留断言

```text
[PASS] no_residual_after_unload atlas=-1
[PASS] no_residual_after_unload_full_chunk residual_cells=0/1024
```

## 4. 逐帧 TileMap 预算统计（ChunkStreamer apply/erase）

数据来源：`tile_budget_report.json` 的 `per_frame`（每帧真实 `_process()` 记录一次）。

| 指标 | 数值 |
|---|---:|
| 预算上限 | 1024 ops/frame |
| 记录帧数 | 3141 |
| 有操作帧数 | 480 |
| 零操作帧数 | 2661 |
| 每帧最大值 | **1024** |
| `budget exceeded` 次数 | **0** |
| `view_applied` 累计 | 295936（289 chunk × 1024） |
| `view_erased` 累计 | 195584（191 chunk × 1024） |
| 两类累计之和 | 491520 = 480 × 1024 |
| `view_refreshed`（迷雾重绘，未纳入预算） | 0 |
| 结束队列长度 | 0 |

等式 `apply_tile_ops + erase_tile_ops <= 1024` 对全部 3141 帧成立；峰值帧恰好 1024，无超限。各场景快照（initial / ordinary / fast / diagonal / multi_chunk / simultaneous / erase_reenter）结束时 `queue_remaining` 均为 0。

## 5. 覆盖场景

- 普通单区块移动、快速跳转、对角线跳转、一次移动多区块进出；
- 同帧加载请求 + 擦除入队（调度层，串行执行）；
- 目标区块 erase 请求仍在队列时重新进入并取消；
- 整块卸载后无残留（单点 + 1024 格全扫）；
- 持续运行 600 帧后队列清空、峰值不超限。

## 6. 未覆盖 / 未修复

- `ChunkView.refresh_tiles()`（FogController 迷雾重绘）不在本预算内，本轮未统计、未改动 `FogController`。
- Beehave 退出清理 ERROR、VECS `Invalid color name` / `component is already registered`：第三轮已分类记录的历史插件问题，本轮未触碰。
- 未验证“擦除到一半再取消”：当前调度下整块擦除在一帧内完成，该分支未被部分消费。
