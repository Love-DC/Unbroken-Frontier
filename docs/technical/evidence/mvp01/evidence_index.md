# MVP-01 证据索引

生成环境：Godot 4.7.2-stable (official)，Windows，gl_compatibility，Seed 20261130。

| 文件 | 内容 |
|---|---|
| `mvp01_evidence_report.json` | headless 自动化 20 项检查（全 PASS） |
| `mvp01_evidence_report_graphical.json` | 图形场景 25 项检查（全 PASS，含截图校验） |
| `shot_01_initial_three_states.png` | 初始可见圆 + 纯黑未探索 + HUD |
| `shot_02_after_move_revealed.png` | 移动后新区域揭示 |
| `shot_03_explored_but_dim.png` | 三态同屏：可见 / 已探索变暗 / 未探索 |
| `shot_04_negative_coords.png` | 负坐标探索，相机区块 (-2,-1) |
| `shot_05_after_save_restore.png` | 存档恢复后画面 |
| `auto_headless.log` | headless 运行 stdout |
| `auto_graphical.log` | 图形场景运行 stdout |
| `parse_check.log`、`parse_check2.log` | 编辑器导入/脚本解析检查 |
| `regress_chunk_core.log` | 第一阶段区块核心回归 |
| `regress_save_native.log`、`regress_save_vecs.log` | 第一阶段存档回归（双后端） |
| `regress_ecs_native.log` | 第一阶段 ECS 门面回归 |

结论：MVP-01 全部验收点通过；第一阶段功能无回归。详见 `docs/technical/mvp01-acceptance.md`。
