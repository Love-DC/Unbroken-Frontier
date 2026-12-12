# PR #83 最终本地验收报告（动物生态）

## 版本与范围

- PR：#83 `feat(mvp-06a): wild herbivore ecology (#82)`，仍为 Draft / Open，未合并。
- 分支：`feat/issue-82-mvp06a-herbivore-ecology`
- base：`main @ 5412859d6d496a9f635f68b71393a85499674647`
- **测试代码 HEAD：`7babb5522cba2551bec610ac93a07fbb5212f238`**
- 前置提交：`40495736a3c295d9838d32db04e8b4a1ddac9396`（夹具确定性修复）、`74011475976500c43b8d57ed9b3a92de00851a3d`（原 PR HEAD）
- Godot：`4.7.2.stable.official.ed1daf0bf`，Windows 64 位 console 可执行文件
- 运行方式：逐进程隔离 `APPDATA` / `HOME`（持久化读取测试复用同一用户目录）；截图使用 1280×720、`gl_compatibility`

## 本轮实际修复

修复全部位于测试驱动 `godot/scripts/dev/fauna_ecology_driver.gd`，未新增影子库存、未改变植物权威账本：

1. 修复 HEAD 上 `source` 在使用后才声明导致的 GDScript 解析错误；该错误使整个 `fauna_ecology_driver.gd` 无法加载，是 CI `Run chronological grazing review suite` 失败的直接原因。
2. 历史植物夹具支持按模拟时间写入清理事件；隔离的建筑/边界测试不再把 t=0 夹具与已推进的世界时钟混用。
3. 跨区块迁移测试只在 3×3 邻域保留一个目标食物格，避免邻近区块的自然植物改变迁移方向。
4. 迁移夹具随手写出的 `world.json` 现在同时复制其清单引用的植物历史分页文件；旧档迁移不再因缺失页面而拒绝加载。
5. 迁移场景中落后目的地的动物在落地后继续推进到测试终点，而不是落地即停止；据此校验其年龄、体况与原生种群回放。
6. 建筑阻挡回归改为检查“是否实际发生啃食事件”，避免把合法植物生长误判为动物越墙取食；打开转角后重新建立唯一可觅食目标，避免自然扩散回填邻格食物掩盖建造门控。

历史啃食的运行时单一账本路径在 PR 中已存在：同区块与跨区块都经 `ChunkStreamer._fauna_graze_at()` 写入带时间戳的植物历史事件，再由 `PlantHistoryView` 按时间顺序折叠回同一份 `ChunkData.plant_biomass`。本轮让对应断言在精确 HEAD 上真实通过，而不是通过新增第二份库存绕过问题。

## 测试矩阵（精确 HEAD `7babb55`）

| 检查 | 退出码 | 断言/结果 |
|---|---:|---|
| `chronology`（同区块/跨区块历史啃食回放） | 0 | 25/25 |
| `history_archive`（8,193 事件跨物理页存档） | 0 | 9/9 |
| `fauna_full`（生态、繁殖、死亡、迁移、暂停、卸载重载） | 0 | 210/210 |
| `persist_read`（新进程读档） | 0 | 7/7 |
| `migration`（旧存档迁移） | 0 | 14/14 |
| `plant_full` | 0 | 116/116 |
| `tree_loop` | 0 | 73/73 |
| `persistence` | 0 | 178/178 |
| `world_streaming` | 0 | `holes=0`，退出 0 |
| `simulation_clock` | 0 | 27/27 |
| `colony_exploration --uf-mvp-auto` | 0 | 31/31 |
| 正式场景 GUI / 战争迷雾截图 | 0 | 12/12 |

原始 stdout/stderr、退出码、报告 JSON 与截图均在本目录：

- `runs/*.log`、`runs/*.exit`：逐套件日志与退出码
- `runs/*_report.json`：对应套件报告
- `world/fauna_world_herd.png`、`world/fauna_world_herd_after_tick.png`、`world/fauna_world_fog_memory.png`：正式 `colony_world.tscn` 中的真实截图；已人工核对可见地形、动物、殖民者、HUD、时间控制、选中环与迷雾记忆变暗效果。

截图不是概念图：日志包含 `official_scene_instantiated`、`herd_drawn_on_fauna_layer`、`world_population_live=358`、`herd_cell_became_explored`、`explored_herd_is_drawn_dimmed` 等检查。

## 隔离与诊断备注

- 共享 Godot 用户目录残留旧夹具时，`plant_full` 的 `cross_history_budget_bounded_in_real_streamer` 曾出现 1 条失败；在独立 `APPDATA` 下 116/116 通过。最终证据采用隔离目录运行。
- 本账号 PAT 对 Actions API 返回 403（`Resource not accessible by personal access token`），因此无法从 API 读取云端 run 日志；以上为本机 Godot 4.7.2 实际运行证据，不冒充 GitHub Actions 结果。
- 本地主仓库存在历史遗留的坏对象告警（`cd92e0...`）；未对主工作树及其未提交修改做任何覆盖或清理，所有改动在独立 worktree `E:/UWF-pr83` 完成。

## 结论

动物生态在精确 HEAD `7babb55` 上完成完整本地验收：完整生态、时序回放、历史存档分页、跨进程读档、旧档迁移、植物/树木/区块流送/模拟时钟回归、正式场景 GUI 与战争迷雾全部通过。PR #83 仍保持 Draft/Open，等待用户最终合并决定。
