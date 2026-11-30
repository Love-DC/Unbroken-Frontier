# MVP-01 证据索引（含第一轮代码审查修复）

生成环境：Godot 4.7.2-stable (official)，Windows，gl_compatibility，Seed 20261130。

## 修复后证据（主目录）

| 文件 | 内容 |
|---|---|
| `mvp01_evidence_report.json` | headless 自动化 31 项检查（全 PASS） |
| `mvp01_evidence_report_graphical.json` | 图形场景 38 项检查（全 PASS，含 7 张截图校验） |
| `review_after_fix_headless.log` | 修复后 headless 日志：0 budget 警告、0 ERROR |
| `review_after_fix_graphical.log` | 修复后图形日志：0 budget 警告、0 ERROR |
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

## 修复前证据（`before_fix/`，保留原始失败状态）

| 文件 | 内容 |
|---|---|
| `before_fix/auto_headless.log` / `before_fix/auto_graphical.log` | 原始运行日志，各 48 条 tile op budget 警告 |
| `before_fix/mvp01_report_regression_before_fix.json` | 加入回归断言后的失败报告：`restore_tile_rendered_normal` FAIL（kind=dim） |
| `before_fix/mvp01_evidence_report.json` / `mvp01_evidence_report_graphical.json` | 初次实现报告 |
| `before_fix/shot_01`~`shot_05` | 初次实现截图 |
| `review_before_fix_headless.log` | 复现缺陷/警告的日志（125 条预算警告，1 项渲染失败） |

结论：第一轮审查清单中的存档恢复渲染、区块卸载重载断言、tile op budget 警告均已修复；MVP-01 全部验收点通过，第一阶段功能无回归。详见 `docs/technical/mvp01-acceptance.md`。
