# MVP-01 验收报告：殖民者移动与战争迷雾

来源：实测结果 | 状态：已实现、已验证
环境：Godot 4.7.2-stable (official)，Windows（`D:/工具/Godot_v4.7.2-stable_win64_console.exe` 与图形版），渲染 gl_compatibility，Seed 20261130。
规格依据：`docs/production/specs/mvp-01-colonist-movement-and-fog.md`（提交 `98148ee`，已同步到 HEAD）。
规则依据：`docs/game-design/core-world-and-resource-rules.md`（提交 `ba99bc3`）。

## 0. Commit / PR

- 分支：`feat/mvp-01-colonist-fog`（已推送至 origin）。
- Commit：`b8396c2 feat: add MVP-01 colonist movement and fog of war`（33 个文件）。
- PR：未自动创建——本机未安装 `gh` CLI、无 GitHub API token，凭据读取被环境安全策略拦截。手动创建入口：`https://github.com/Love-DC/Unbroken-Frontier/pull/new/feat/mvp-01-colonist-fog`。未合并任何 PR。

## 1. 实现范围

按规格实现，未扩展玩法：殖民者占位体选择/移动、镜头跟随、三态战争迷雾、圆形视野并可集、负坐标与跨区块探索、探索状态跨卸载/重载与存档持久化、旧存档兼容。未实现资源采集、生存需求、建造、动物繁殖、腐化传播、复杂寻路或视线遮挡。

## 2. 核心实现方式

- `scripts/world/exploration_state.gd`：按世界格坐标（字符串键，支持负坐标）稀疏存储已探索格与"最后看到的地形"；可见集合每帧重算、不入存档。未探索格不写入任何真实地形信息。
- `scripts/world/fog_controller.gd`：以默认半径 8（可经 `--uf-mvp-vision=N` 调整）的圆形视野，对所有殖民者取并集；只对状态变化的格子做增量刷新。
- `scripts/world/chunk_view.gd`：复用同一个 TileMapLayer，用 atlas 区分"正常地形 / 暗色记忆地形 / 纯黑未探索"。未探索格写入纯黑 atlas，从不写真实地形，杜绝泄露。迷雾为可选注入，第一阶段场景行为不变。
- `scripts/world/chunk_streamer.gd`：新增只读 `get_terrain_at()` 供视野读取，流式逻辑未改。
- `scripts/world/world_save.gd`：新增可选字段 `exploration`；VERSION 保持 1，旧存档缺失字段时按空处理，不静默破坏。
- `scripts/dev/colony_exploration.gd` + `scripts/dev/colonist.gd` + `scripts/dev/exploration_hud.gd` + `scripts/dev/exploration_driver.gd`：独立开发场景的交互、HUD 与自动化证据驱动。
- 场景：`scenes/dev/colony_exploration_test.tscn`（独立场景，未改模板主场景）。

## 3. 执行的检查及结果

| 检查 | 命令/方式 | 结果 |
|---|---|---|
| 脚本解析 | Godot headless editor import | 无 Parse Error / SCRIPT ERROR |
| Headless 自动化（20 项） | `--scene res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto` | 全部 PASS，`ok=true` |
| 图形场景自动化（25 项） | 图形版 Godot，同参数 + `--uf-mvp-hud` + `--uf-mvp-shot-prefix` | 全部 PASS，`ok=true` |
| 第一阶段回归：区块核心 | `test_chunk_core.gd` | `ok=true`（含 A2/A3 12 项） |
| 第一阶段回归：存档往返 | `test_save_roundtrip.gd`（native + vecs） | 两后端 `ok=true`（A4 12 项） |
| 第一阶段回归：ECS 门面 | `test_ecs_facade.gd --backend=native` | `ok=true`（17 项） |

自动化覆盖的具体验收点（均 PASS）：左键选择（`left_click_select`）、右键移动（`right_click_move`、`right_click_command_accepted`）、当前可见（`state_visible`）、未探索（`state_unexplored`）、已探索变暗（`state_explored_dim`）、移动揭示（`reveal_on_move`）、两人视野并集（`union_keeps_visible`、`union_multiple_colonists`）、负坐标（`negative_coords`、`negative_explored`）、卸载重载保留（`unload_reload_keeps_exploration`）、存档含探索（`save_contains_exploration`）、往返一致（`exploration_roundtrip`、`apply_exploration`）、旧存档兼容（`legacy_save_loads`、`legacy_exploration_default`）。

## 4. 运行/测试证据

目录：`docs/technical/evidence/mvp01/`

- `mvp01_evidence_report.json`：headless 运行报告（20 项全通过）。
- `mvp01_evidence_report_graphical.json`：图形场景报告（25 项全通过，含 5 张截图校验）。
- `shot_01_initial_three_states.png`：初始状态——两名殖民者半径 8 可见圆，其余纯黑未探索，HUD 显示 Vision radius 8 / Explored 314 / Visible 314。
- `shot_02_after_move_revealed.png`：移动后新区域被揭示。
- `shot_03_explored_but_dim.png`：三态同屏——明亮可见圆、暗色已探索地形、纯黑未探索区。
- `shot_04_negative_coords.png`：负坐标探索——殖民者 (-600,-400)、相机区块 (-2,-1)、可见圆正常。
- `shot_05_after_save_restore.png`：存档恢复后画面。
- `auto_headless.log` / `auto_graphical.log`：完整运行日志。
- `parse_check.log` / `parse_check2.log`：导入与解析检查。
- `regress_*.log`：第一阶段回归日志。

## 5. 未解决问题和限制

- 视野为简单圆形，无墙体/山体/树木遮挡，无复杂视线算法（规格明确排除）。
- 未做碰撞阻挡与寻路；殖民者直线移动到目标（规格明确排除）。
- 截图脚本使用固定等待帧数，自动化移动依赖 `--uf-mvp-speed` 加速；真实交互速度默认 96 px/s，未做长时间连续运行压力测试。
- "最后看到的地形"在已探索区以暗色静态记忆呈现；若玩家修改地形，已探索暗区显示的是记忆值（符合规格"保留最后一次看到的地形"）。
- 未录制视频；按规格截图证据已满足验收。
