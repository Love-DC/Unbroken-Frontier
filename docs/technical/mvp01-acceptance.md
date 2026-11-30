# MVP-01 验收报告：殖民者移动与战争迷雾

来源：实测结果 | 状态：已实现、已验证（含第一轮、第二轮代码审查修复与第三轮收尾）
环境：Godot 4.7.2-stable (official)，Windows（`D:/工具/Godot_v4.7.2-stable_win64_console.exe` 与图形版），渲染 gl_compatibility，Seed 20261130。
规格依据：`docs/production/specs/mvp-01-colonist-movement-and-fog.md`（提交 `98148ee`，已同步到 HEAD）。
规则依据：`docs/game-design/core-world-and-resource-rules.md`（提交 `ba99bc3`）。

## 0. Commit / PR

- 分支：`feat/mvp-01-colonist-fog`（未创建新分支、未合并 PR）。
- 初始实现：`b8396c2 feat: add MVP-01 colonist movement and fog of war`（33 个文件）、`7b01f8a docs: record MVP-01 commit and PR status in acceptance report`。
- 第一轮审查修复：`ee6d298 fix: restore fog rendering after save load and harden chunk streaming checks`。
- 第二轮审查修复：`edd8d36 docs: record PR review retrieval and fix mapping`、`867fe20 test: rerun MVP-01 review fixes and archive logs`。
- 第三轮收尾：`52361a1 fix: unify TileMap budget across chunk apply and erase`（本轮实际执行测试时对应的代码提交）。
- PR #2：保持 Draft、open、未合并。两轮审查评论均已读取：comment id `7267928033`（三条问题）与 `7268685714`（两个收尾项）。最终分支 HEAD 由 PR #2 描述给出，不在本文档自述。

## 1. 实现范围

按规格实现，未扩展玩法：殖民者占位体选择/移动、镜头跟随、三态战争迷雾、圆形视野并集、负坐标与跨区块探索、探索状态跨卸载/重载与存档持久化、旧存档兼容。未实现资源采集、生存需求、建造、动物繁殖、腐化传播、复杂寻路或视线遮挡。

## 2. 核心实现方式

- `scripts/world/exploration_state.gd`：按世界格坐标（字符串键，支持负坐标）稀疏存储已探索格与"最后看到的地形"；可见集合每帧重算、不入存档。未探索格不写入任何真实地形信息。
- `scripts/world/fog_controller.gd`：默认半径 8（可经 `--uf-mvp-vision=N` 调整）圆形视野，对所有殖民者取并集，只对状态变化格增量刷新。新增 `refresh_after_exploration_restore()`：探索状态反序列化后丢弃旧的可见缓存，按当前殖民者位置重算可见集合，并**同时重绘**新可见格（正常亮度）与旧可见格（暗色记忆地形），避免"逻辑状态正确但 TileMap 仍显示暗色"。
- `scripts/world/chunk_view.gd`：复用同一个 TileMapLayer，用 atlas 区分正常地形 / 暗色记忆地形 / 纯黑未探索；未探索格从不写真实地形。新增只读 `rendered_atlas()` / `atlas_kind()`，供回归测试断言实际渲染结果而不只看逻辑状态。
- `scripts/world/chunk_streamer.gd`：`get_terrain_at()` 只读地形查询；`is_chunk_active()` / `is_chunk_cached()` / `is_chunk_erasing()` 供卸载/重载与预算测试。第三轮把生成、缓存恢复、磁盘恢复的 apply 与卸载擦除统一为一个 FIFO 操作队列，共用 `MAX_TILE_OPERATIONS_PER_FRAME = 1024`，加载与卸载不再各有独立额度；擦除经 `ChunkView.begin_erase()` / `erase_chunk_partial()` 分帧进行，重新进入活动范围时取消擦除并复用数据全量重绘。
- `scripts/world/world_save.gd`：新增可选字段 `exploration`；VERSION 保持 1，旧存档缺失字段按空处理。
- `scripts/dev/*`：独立开发场景的交互、HUD 与自动化证据驱动。驱动通过 `command_move` 受控移动 + 合理等待来跨区块；包含存档恢复渲染断言与"具体坐标级"卸载/重载断言。第三轮新增 `tile_budget_test.tscn` / `tile_budget_driver.gd`（统一预算逐帧统计）与 `--uf-mvp-default-speed` 默认速度测试；原有 `--uf-mvp-speed=9000` 快速移动测试保留。

## 3. 执行的检查及结果（第三轮收尾，代码提交 `52361a1`）

| 检查 | 命令/方式 | 结果 |
|---|---|---|
| 脚本解析 | Godot headless editor import | 无 Parse Error / SCRIPT ERROR |
| Headless 自动化（31 项） | `--scene res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto --uf-mvp-speed=9000` | 31/31 PASS，`ok=true` |
| 图形场景自动化（38 项） | 图形版 Godot，同参数 + `--uf-mvp-hud` + `--uf-mvp-shot-prefix` | 38/38 PASS，`ok=true`（含 7 张截图校验） |
| 统一 TileMap 总预算（25 项） | `--scene res://scenes/dev/tile_budget_test.tscn` | 25/25 PASS；3146 帧峰值 1024、0 超限、队列清空 |
| 默认 96 px/s 移动（7 项） | `--uf-mvp-default-speed`（无 `--uf-mvp-speed`） | 7/7 PASS；实测 96.08 px/s |
| 第一阶段回归：区块核心 | `test_chunk_core.gd` | `ok=true`（12 项） |
| 第一阶段回归：存档往返 | `test_save_roundtrip.gd`（native + vecs） | 两后端 `ok=true`（各 12 项） |
| 第一阶段回归：ECS 门面 | `test_ecs_facade.gd`（native + vecs） | 两后端 `ok=true`（各 17 项） |
| tile op budget 警告 | 检查 9 份日志 | 修复前 48 / 125 条；第三轮全部 **0 条** |
| 日志错误筛查 | grep `SCRIPT ERROR`/`Parse Error`/`ERROR:` / `budget exceeded` | 0 条 `budget exceeded`、0 条 SCRIPT ERROR / Parse Error；仍有 Beehave 退出清理和 VECS 插件恢复路径 ERROR，详见 `third_round/log_analysis.md` |

九项测试合计 171 项检查，全部 PASS。逐帧预算证据：`apply_tile_ops + erase_tile_ops <= 1024` 对全部 3146 帧成立；`view_applied` 301056 + `view_erased` 200704 = 501760 = 490 个有操作帧 × 1024。

修复新增/加强的断言（均 PASS）：
- `restore_colonist_tile_visible`（state=VISIBLE）、`restore_tile_rendered_normal`（kind=normal）——存档恢复后不仅逻辑状态正确，TileMap 实际渲染为正常地形；
- `restore_tile_explored_after_leave`、`restore_tile_rendered_dim_after_leave`——离开视野后正确变暗；
- `unload_record_tile_valid`（具体世界格 `(-40,-25)`，state=VISIBLE）、`unload_record_chunk_active_before`、`unload_chunk_left_active`、`unload_count_increased`（本轮复核 7→37；此前修复运行 7→36）、`reload_chunk_active_again`、`unload_reload_keeps_exact_tile`、`unload_reload_rendered_not_black`——以具体坐标而非总数验证卸载/重载。
- `explored_tile_rendered_dim`——三态中的"已探索变暗"也改为校验实际渲染。
- 第三轮新增预算断言（25 项）：`same_frame_load_and_erase`（同帧 16 加载请求 + 7 擦除入队）、`erase_queue_active_before_reenter`（擦除队列剩余 57 项时重新进入）、`reentered_chunk_active`、`reentered_chunk_not_erasing`、`reentered_tile_repainted`（atlas=2）、`no_residual_after_unload`（atlas=-1）、`unloaded_chunk_not_active`、`queue_drained`（剩余 0），以及各场景 `budget_max_*` / `no_exceed_*`。
- 第三轮新增默认速度断言（7 项）：`default_speed_is_96`（96.0，override=false）、`command_accepted`、`started_moving`（142 帧）、`arrived_at_target`、`camera_follows`（最大偏差 0.67 px）、`fog_refreshed`（state=2）、`speed_in_default_range`（实测 96.08 px/s）。

## 4. 运行/测试证据

目录：`docs/technical/evidence/mvp01/`

**修复前（原始失败证据，保留在 `before_fix/`）：**
- `before_fix/auto_headless.log` / `before_fix/auto_graphical.log`：原始日志，各含 48 条 tile op budget 警告。
- `before_fix/mvp01_report_regression_before_fix.json`：加入回归断言后的失败报告——`restore_tile_rendered_normal` FAIL（detail=`kind=dim`），逻辑状态为 VISIBLE 但实际渲染是暗色 atlas，共 31 项 1 项失败。
- `before_fix/mvp01_evidence_report.json` / `mvp01_evidence_report_graphical.json` 与 5 张原始截图：初次实现的证据。
- `review_before_fix_headless.log`：复现缺陷与警告的运行日志。

**修复后：**
- `mvp01_evidence_report.json`（headless 31 项全通过）、`mvp01_evidence_report_graphical.json`（图形 38 项全通过）。
- `review_after_fix_headless.log` / `review_after_fix_graphical.log`：修复后完整日志，0 tile budget 警告；各有 1 条 Beehave 退出清理 ERROR。
- `shot_06_restore_visible_normal.png`：存档恢复后殖民者周围正常亮度圆形可见区 + 暗色已探索区 + 纯黑未探索区。
- `shot_07_restore_dim_after_leave.png`：离开后原区域变暗、新位置正常可见。
- `shot_01`~`shot_05`：三态、移动揭示、负坐标、常规存档恢复截图（重新生成）。
- `review_regress_chunk_core.log`、`review_regress_save_native.log`、`review_regress_save_vecs.log`、`review_regress_ecs_native.log`、`review_regress_ecs_vecs.log`：第一阶段回归日志。
- `final_rerun/`：第二轮按清单重新运行的 headless、图形、五项第一阶段回归日志和 JSON；包含 7 张新截图与 `log_analysis.md`。
- `third_round/`：第三轮收尾的全部 9 份日志、9 个 JSON、7 张新截图、`log_analysis.md`；含 `tile_budget_report.json` 的 `per_frame` 逐帧统计（3146 帧）。
- `evidence_index.md`：证据索引。

## 5. 未解决问题和限制

- 视野为简单圆形，无墙体/山体/树木遮挡，无复杂视线算法（规格明确排除）。
- 未做碰撞阻挡与寻路；殖民者直线移动到目标（规格明确排除）。
- "最后看到的地形"在已探索区以暗色静态记忆呈现（符合规格）。
- 未录制视频；按规格截图证据已满足验收。
- **PR #2 两轮审查评论均已读取并比对**：comment `7267928033` 三条问题、comment `7268685714` 两个收尾项，均已逐项处理；无清单外新增项。PR 保持 Draft、open、未合并。
- 受控快速移动测试仍使用 `--uf-mvp-speed=9000` 加速短距离动作，长距离跨区块移动使用 480 px/s 受控速度并留足等待；第三轮新增独立的默认 96 px/s 短距离测试补足规格默认值证据。未做长时间连续运行压力测试。
- **插件层 ERROR 仍未解决**：所有退出日志有 `Capture not registered: 'beehave'`；VECS 存档/ECS 门面日志有 `Invalid color name` 与 `component is already registered`。两者均在修复前历史日志中已存在，不属于 MVP-01 断言失败，也未列入本轮重构范围。
- **已知遗留问题（不影响 MVP-01 验收）**：`chunk_coords.gd::chunk_center_world()` 混用 tile 与 pixel 单位，仅对 chunk (0,0) 正确。游戏运行不调用该函数（相机跟随殖民者世界坐标），本轮测试驱动显式计算像素中心绕过它；未修改以避免改动第一阶段行为。
- **新增 MCP 通道未在当前会话热加载**：用户级 MCP 配置已写入，但本次 API 读取实际使用本机 `GITHUB_PAT`；重启并信任新 MCP 服务后可直接走 MCP。
