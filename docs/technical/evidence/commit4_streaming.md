# Commit 4 区块流式加载与可视化结果

来源：实测结果（Godot 4.7.2 headless + 图形窗口）
状态：已验证
Commit ID：`feat: add chunk streaming visualization`（Commit 4）
机器环境：Windows 11 专业版 10.0.26300 / Ryzen 5 5600 / RX 6650 XT / Godot 4.7.2.stable / gl_compatibility

## 实现要点

- 单个共享 `TileMapLayer`（`ChunkView`）渲染所有活动区块；占位 TileSet 在运行时由 6 个实色 16×16 图块生成，无需美术资源。
- `ChunkStreamer` 加载半径 3、卸载半径 5，LRU 上限 256，每帧最多 1 块生成、1024 tile 操作。
- 后台 `WorkerThreadPool` 只执行 `ChunkJob.run()`：创建局部 FastNoiseLite 与 ChunkData，通过 Mutex 把结果写回 Dictionary；不访问场景树、TileMapLayer 或 VECSWorld。
- 主线程 `_process` 每帧只取一个已完成结果并调用 `set_cell/erase_cell`；场景与 ECS 操作均在主线程。
- 加载优先级：内存 LRU → 磁盘修改（`WorldSave` 注入后）→ 程序生成。

## 测试命令

```
"<GODOT>" --headless --path "<P>" --scene res://scenes/dev/world_streaming_test.tscn --quit-after 2000 --verbose
"<GODOT>" --path "<P>" --scene res://scenes/dev/world_streaming_test.tscn --quit-after 2000 --verbose -- --uf-sweep=20 --uf-shot="<E>/f5_streaming.png" --uf-hud-shot="<E>/f2_hud.png" --uf-vecs-overlay
```

## 结果

| 指标 | Headless | 图形窗口 |
|---|---|---|
| 扫掠区块数 | 20 | 20 |
| 可见空洞 | 0 | 0 |
| 平均帧时间 | 6.90 ms | 6.94 ms |
| P95 | 6.90 ms | 7.24 ms |
| P99 | 7.05 ms | 8.46 ms |
| 最大帧增量 | 8.20 ms | 9.32 ms |
| 生成/加载/卸载 | 189 / 189 / 112 | 189 / 189 / 112 |
| Active / Cached / Pending | 77 / 112 / 0 | 77 / 112 / 0 |

最大帧增量 ≤16 ms 目标达成。单次后台生成耗时 `last_gen_ms=41 ms`，但发生在工作线程，未造成主线程帧尖峰。`get_debug_stats()` 已导出到 `sweep_report.json`。

截图：`f5_streaming.png`（纯地形地图）、`f2_hud.png`（左侧 VortarisECS Runtime Overlay + 右侧自研 HUD：Seed、相机块、Active/Cached/Pending、Backend、FPS、帧时间、生成/加载/卸载次数、生成耗时）。

## 未解决问题

- `VECSBackend` 的 `get_debug_stats()` 在 overlay 中显示 entities=0（本阶段 dev 场景不创建 ECS 实体，符合预期）。
- 磁盘修改数据路径尚未接入（Commit 5 注入 `WorldSave` 后验证）。
