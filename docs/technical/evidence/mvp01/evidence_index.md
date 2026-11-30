# MVP-01 证据索引（含三轮代码审查修复与收尾）

生成环境：Godot 4.7.2-stable (official)，Windows，gl_compatibility，Seed 20261130。

## 修复后证据（主目录）

| 文件 | 内容 |
|---|---|
| `mvp01_evidence_report.json` | headless 自动化 31 项检查（全 PASS） |
| `mvp01_evidence_report_graphical.json` | 图形场景 38 项检查（全 PASS，含 7 张截图校验） |
| `review_after_fix_headless.log` | 修复后 headless 日志：0 budget 警告；1 条 Beehave 退出清理 ERROR |
| `review_after_fix_graphical.log` | 修复后图形日志：0 budget 警告；1 条 Beehave 退出清理 ERROR |
| `shot_01_initial_three_states.png` | 初始可见圆 + 纯黑未探索 + HUD |
| `shot_02_after_move_revealed.png` | 移动后新区域揭示 |
| `shot_03_explored_but_dim.png` | 三态同屏：可见 / 已探索变暗 / 未探索 |
| `shot_04_negative_coords.png` | 负坐标探索，相机区块 (-2,-1) |
| `shot_05_after_save_restore.png` | 常规存档恢复后画面 |
| `shot_06_restore_visible_normal.png` | **修复验证**：恢复后殖民者格实际渲染为正常地形 |
| `shot_07_restore_dim_after_leave.png` | **修复验证**：离开视野后原区域实际渲染为暗色 |
| `review_regress_chunk_core.log` | 第一阶段区块核心回归（12 项 PASS） |
| `review_regress_save_native.log` | 第一阶段存档回归 Native（12 项 PASS） |
| `review_regress_save_vecs.log` | 第一阶段存档回归 VECS（12 项 PASS） |
| `review_regress_ecs_native.log` | 第一阶段 ECS 门面回归 Native（17 项 PASS） |
| `review_regress_ecs_vecs.log` | 第一阶段 ECS 门面回归 VECS（17 项 PASS） |
| `parse_check.log`、`parse_check2.log` | 编辑器导入/脚本解析检查（无 Parse Error） |
| `pr2_review_comment.md` | 通过本机 Fine-grained PAT 补取的 PR #2 原始审查评论与逐项对应说明 |

## 本轮复核重跑（`final_rerun/`，不覆盖既有证据）

| 文件 | 内容 |
|---|---|
| `mvp01_headless.log` / `mvp01_evidence_report.json` | headless 自动化重跑，31 项全 PASS，`ok=true` |
| `mvp01_graphical.log` / `mvp01_evidence_report_graphical.json` | 图形自动化重跑，38 项全 PASS，`ok=true` |
| `regress_chunk_core.log` / `chunk_core_report.json` | Chunk Core 重跑，12 项 PASS |
| `regress_save_native.log` / `save_roundtrip_report_native.json` | Native 存档重跑，12 项 PASS |
| `regress_save_vecs.log` / `save_roundtrip_report_vecs.json` | VECS 存档重跑，12 项 PASS |
| `regress_ecs_native.log` / `ecs_facade_report_native.json` | Native ECS 门面重跑，17 项 PASS |
| `regress_ecs_vecs.log` / `ecs_facade_report_vecs.json` | VECS ECS 门面重跑，17 项 PASS |
| `shot_01`~`shot_07` | 本轮重新生成的 7 张图形证据截图 |
| `log_analysis.md` | 命令、成功标记、ERROR 分类、预算警告统计与目视结论 |

## 第三轮收尾（`third_round/`，测试代码提交 `52361a1`）

| 文件 | 内容 |
|---|---|
| `mvp01_headless.log` / `mvp01_evidence_report.json` | headless 重跑，31/31 PASS，`ok=true` |
| `mvp01_graphical.log` / `mvp01_evidence_report_graphical.json` | 图形重跑，38/38 PASS，7 张截图 |
| `tile_budget.log` / `tile_budget_report.json` | **新增**：统一 TileMap 预算，25/25 PASS，含 3146 帧 `per_frame` 逐帧统计 |
| `default_speed.log` / `mvp01_default_speed_report.json` | **新增**：默认 96 px/s 移动，7/7 PASS，实测 96.08 px/s |
| `regress_chunk_core.log` / `chunk_core_report.json` | Chunk Core 重跑，12/12 PASS |
| `regress_save_native.log` / `save_roundtrip_report_native.json` | Native 存档重跑，12/12 PASS |
| `regress_save_vecs.log` / `save_roundtrip_report_vecs.json` | VECS 存档重跑，12/12 PASS |
| `regress_ecs_native.log` / `ecs_facade_report_native.json` | Native ECS 门面重跑，17/17 PASS |
| `regress_ecs_vecs.log` / `ecs_facade_report_vecs.json` | VECS ECS 门面重跑，17/17 PASS |
| `shot_01`~`shot_07` | 本轮图形运行重新生成的 7 张截图 |
| `log_analysis.md` | 9 份日志的成功标记、ERROR 分类、逐帧预算统计与默认速度记录 |

## 第三轮复审收尾（`third_round_final/`，测试代码提交 `1934351`）

| 文件 | 内容 |
|---|---|
| `tile_budget.log` / `tile_budget_report.json` | 预算测试重跑，**28/28 PASS**；3141 帧峰值 1024、0 超限、队列清空；报告内含 `budget_scope` 字段说明范围 |
| `log_analysis.md` | 预算范围（ChunkStreamer apply/erase，不含 `ChunkView.refresh_tiles()`）、新增 `target_erase_queued_before_reenter` 与整块 1024 格审计结果、同帧检查更名说明 |

原始 `third_round/` 的日志、JSON、截图未覆盖未删除。

## 修复前证据（`before_fix/`，保留原始失败状态）

| 文件 | 内容 |
|---|---|
| `before_fix/auto_headless.log` / `before_fix/auto_graphical.log` | 原始运行日志，各 48 条 tile op budget 警告 |
| `before_fix/mvp01_report_regression_before_fix.json` | 加入回归断言后的失败报告：`restore_tile_rendered_normal` FAIL（kind=dim） |
| `before_fix/mvp01_evidence_report.json` / `mvp01_evidence_report_graphical.json` | 初次实现报告 |
| `before_fix/shot_01`~`shot_05` | 初次实现截图 |
| `review_before_fix_headless.log` | 复现缺陷/警告的日志（125 条预算警告，1 项渲染失败） |

结论：三轮审查意见中的问题均已处理；第三轮把卸载擦除纳入 ChunkStreamer 统一 TileMap 预算并补齐默认速度证据，复审轮修正了预算范围表述、补上目标区块 erase 队列断言。MVP-01 全部验收点通过（全量 9 项、171 项检查；复审轮预算测试 28 项），第一阶段功能无回归。逐帧证据证明 ChunkStreamer 的 `apply_tile_ops + erase_tile_ops <= 1024`（复审轮 3141 帧峰值 1024、0 超限、队列清空）。该预算不含 `ChunkView.refresh_tiles()` 的迷雾重绘写入。日志中仍有 Beehave 退出清理和 VECS 插件恢复路径 ERROR，均为历史插件问题而非 MVP-01 测试失败，详见 `third_round_final/log_analysis.md` 与 `docs/technical/mvp01-acceptance.md`。
