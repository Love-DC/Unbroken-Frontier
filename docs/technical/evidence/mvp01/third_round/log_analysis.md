# MVP-01 第三轮收尾：全量回归日志分析

时间：2026-11-30（GMT+8）
分支：`feat/mvp-01-colonist-fog`
测试对应代码提交：`52361a11bd264f6a398151c616283ea5cb3be3b2`（`fix: unify TileMap budget across chunk apply and erase`）
Godot：4.7.2-stable official，Windows，gl_compatibility
说明：本报告记录实际执行测试时的代码提交。最终分支 HEAD 由 PR #2 描述和执行报告给出，不在本文件自述。

> **复审修订（2026-11-30，代码提交 `1934351`）**：本文件描述的是 `52361a1` 那一轮全量回归。复审指出两处表述过宽/不准确，已就地修订：
> 1. 预算范围只覆盖 **ChunkStreamer 区块 apply/erase**，不含 `ChunkView.refresh_tiles()`（FogController 迷雾重绘）；
> 2. 原 `same_frame_load_and_erase` 与“分帧擦除期间重新进入”的描述不准确，改为 `same_frame_load_request_and_erase_enqueue` 与“erase 请求仍在队列时重新进入并取消”。
>
> 修订后重跑的结果见 `docs/technical/evidence/mvp01/third_round_final/log_analysis.md`（28 项、3141 帧）。本目录原始日志/JSON/截图保留未改动。

## 1. 执行命令

```text
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/colony_exploration_test.tscn" -- --uf-mvp-auto --uf-mvp-speed=9000

<GODOT_CONSOLE> --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/colony_exploration_test.tscn" -- --uf-mvp-auto --uf-mvp-speed=9000 \
  --uf-mvp-hud --uf-mvp-shot-prefix="E:/Unbroken-Frontier/docs/technical/evidence/mvp01/third_round/shot_"

<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/tile_budget_test.tscn"

<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/colony_exploration_test.tscn" -- --uf-mvp-default-speed

<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --script "res://scripts/world/test_chunk_core.gd"
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --script "res://scripts/world/test_save_roundtrip.gd" -- --backend=native
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --script "res://scripts/world/test_save_roundtrip.gd" -- --backend=vecs
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=native --verbose
<GODOT_CONSOLE> --headless --path "E:/Unbroken-Frontier/maaack's-game-template" --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=vecs --verbose
```

## 2. 成功标记与 JSON

| 日志 | 成功标记 | JSON 报告 | 检查数 |
|---|---|---|---:|
| `mvp01_headless.log` | `[MVP01_RESULT] ok=true` | `mvp01_evidence_report.json` | 31 |
| `mvp01_graphical.log` | `[MVP01_RESULT] ok=true` | `mvp01_evidence_report_graphical.json` | 38 |
| `tile_budget.log` | `[TILE_BUDGET_RESULT] ok=true` | `tile_budget_report.json` | 25 |
| `default_speed.log` | `[DEFAULT_SPEED_RESULT] ok=true` | `mvp01_default_speed_report.json` | 7 |
| `regress_chunk_core.log` | `[CHUNK_CORE_RESULT] ok=true` | `chunk_core_report.json` | 12 |
| `regress_save_native.log` | `[SAVE_RESULT] backend=native ok=true` | `save_roundtrip_report_native.json` | 12 |
| `regress_save_vecs.log` | `[SAVE_RESULT] backend=vecs ok=true` | `save_roundtrip_report_vecs.json` | 12 |
| `regress_ecs_native.log` | `[FACADE_RESULT] backend=native ok=true` | `ecs_facade_report_native.json` | 17 |
| `regress_ecs_vecs.log` | `[FACADE_RESULT] backend=vecs ok=true` | `ecs_facade_report_vecs.json` | 17 |

九个 JSON 的 `ok` 均为 `true`，无失败项；合计 171 项检查。这不代表可以忽略 ERROR，下面逐项分类。

## 3. ERROR / WARNING 分类

| 日志 | `tile budget exceeded` | SCRIPT ERROR / Parse Error | `ERROR:` 行数 | 来源 |
|---|---:|---:|---:|---|
| `mvp01_headless.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `mvp01_graphical.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `tile_budget.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `default_speed.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_chunk_core.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_save_native.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_save_vecs.log` | 0 | 0 | 69 | Beehave 1；VECS `Invalid color name` 64；`component is already registered` 4 |
| `regress_ecs_native.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_ecs_vecs.log` | 0 | 0 | 9 | Beehave 1；VECS `Invalid color name` 4；`component is already registered` 4 |

### 3.1 Beehave 退出清理 ERROR

9 个日志末尾均出现：

```text
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

它出现在成功标记与 `get_tree().quit()` 之后，由 Beehave 插件在进程退出时注销 debugger capture 触发。历史 `final_rerun/`、`review_after_fix_*` 日志中同样存在。它是真实 ERROR 行，但不是本轮断言失败，也不是区块流式加载错误。列为未解决问题，不修改插件。

### 3.2 VECS 插件恢复路径 ERROR

`regress_save_vecs.log` 64 条、`regress_ecs_vecs.log` 4 条 `Invalid color name`，调用栈指向 `scripts/ecs/vecs_backend.gd:214` 的 `deserialize_snapshot_json`；另有各 4 条 `component is already registered`。数量和调用栈与历史 `review_regress_save_vecs.log`、`review_regress_ecs_vecs.log` 完全一致，均非本轮引入。门面随后通过 `set_component` 路径重写类型化字段，快照往返断言仍通过。列为未解决的技术债。

### 3.3 ChunkStreamer TileMap 预算

所有 9 个日志中 `tile budget exceeded` 均为 0；没有发现漏擦除、残留 TileMap 内容、重复应用或队列未清空。详见下一节。本节结论只覆盖 **ChunkStreamer 区块 apply/erase**，不含 `ChunkView.refresh_tiles()`（FogController 迷雾重绘）。

## 4. 逐帧 TileMap 预算统计（ChunkStreamer apply/erase）

`tile_budget_report.json` 的 `per_frame` 是驱动每帧从真实 `ChunkStreamer` 读取的区块 `apply + erase` 操作数。`tile_budget_test.tscn` 未实例化 `FogController`，`view_refreshed = 0`，所以这份统计**不包含**迷雾重绘写入，不能表述为全局 TileMap 写入上限。

| 指标 | 数值 |
|---|---:|
| 预算上限 | 1024 ops/frame |
| 记录帧数 | 3146 |
| 有操作帧数 | 490 |
| 零操作帧数 | 2656 |
| 每帧最大值 | **1024** |
| `budget exceeded` 次数 | **0** |
| `view_applied` 累计 | 301056（294 chunk × 1024） |
| `view_erased` 累计 | 200704（196 chunk × 1024） |
| 两类累计之和 | 501760 = 490 × 1024 |
| 结束队列长度 | 0 |

等式 `apply_tile_ops + erase_tile_ops <= 1024` 对全部 3146 帧成立；峰值帧恰好为 1024，没有出现超限。

覆盖场景与断言（25 项全 PASS；本文件对应 `52361a1` 那一轮。下表检查项名称已按复审意见更新为现行的准确名称，新增断言见 `third_round_final/`）：

- 普通加载/卸载、快速相机跳转、对角线跳转、一次移动多区块进出；
- `same_frame_load_request_and_erase_enqueue`：同一帧 16 个加载**请求** + 7 个擦除**入队**，证明调度层把两类操作放进同一队列；因调度器每帧只处理一个队列项，实际写入按帧串行，**不**代表同帧执行；
- `target_erase_queued_before_reenter`：目标区块 `(23,20)` 的 erase 请求仍在队列中（同帧 62 项擦除待处理）时重新进入；`reentered_chunk_active`、`reentered_chunk_not_erasing`、`reentered_tile_repainted`（atlas=2）证明取消请求后整块重新绘制、无空洞、无重复应用。注：整块擦除在一帧内即完成，这里验证的是“请求仍在队列时取消”，**不是**“擦除到一半再取消”；
- `no_residual_after_unload`（atlas=-1）、`unloaded_chunk_not_active`：已完成卸载的区块无 TileMap 残留；
- `queue_drained`：持续运行 600 帧后队列清空。

## 5. 默认 96 px/s 移动

`default_speed.log` 使用 `--uf-mvp-default-speed`，未传 `--uf-mvp-speed`，未调用任何改速 helper：

| 项目 | 数值 |
|---|---|
| 默认速度 | 96.000000 px/s（断言 `default_speed_is_96` PASS，override=false） |
| 起点 | (24.0, 24.0) |
| 终点 | (118.0609, 24.0)，目标 (120.0, 24.0)，距离 1.94 ≤ 2.0 |
| 实际移动帧数 | 142 |
| 实际耗时 | 979 ms |
| 平均速度 | 96.078508 px/s |
| 相机跟随最大偏差 | 0.672478 px |
| 终点迷雾状态 | VISIBLE（2） |

7 项断言全部 PASS。原有 `--uf-mvp-speed=9000` 快速测试仍保留在 `mvp01_headless.log` / `mvp01_graphical.log`，未被替换。

## 6. 目视证据

- `shot_06_restore_visible_normal.png`：正常亮度圆形可见区 + 暗色已探索地形 + 纯黑未探索区。
- `shot_07_restore_dim_after_leave.png`：离开后原区域变暗，新位置为正常亮度可见区。
- `shot_01`~`shot_05`：三态、移动揭示、负坐标、常规存档恢复。共 7 张截图，均由本轮图形运行重新生成。

## 7. 结论

第二轮审查的两个收尾项（卸载纳入统一预算、默认速度运行证据）均已用真实运行验证；原三项修复在本轮回归中仍全部通过。日志中没有本轮引入的新 ERROR。Beehave 与 VECS 插件层 ERROR 是历史遗留，仍列为未解决问题。

边界重申：本文件的预算结论只针对 **ChunkStreamer 区块 apply/erase（1024 ops/frame）**，不含 `ChunkView.refresh_tiles()` 的迷雾重绘写入；有关修订后的测试与表述，见 `third_round_final/log_analysis.md`。
