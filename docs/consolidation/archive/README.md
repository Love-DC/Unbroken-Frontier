# 未提交修改补丁存档（历史/在途，不要直接合入 main）

这些补丁由 2026-12-15 整合盘点从本地工作树原样导出。导出后未改动原工作树；补丁**没有**应用到本分支或 main。

## `uf-playable-industrial-survival-uncommitted-vs-af5dc75.patch`

- 来源：`E:\UF-playable-industrial-survival`（分支 `feat/playable-industrial-survival`，HEAD `af5dc751`，已合入 main）
- 内容：12 个已跟踪文件的未暂存修改（`git diff`），另有未跟踪的 `.uid` 与 `docs/technical/evidence/pr110-integration/` 未纳入
- 性质：12-15 00:44–01:04 在**旧基线 af5dc75** 上为跑通测试做的本地适配尝试（测试夹具复制 plant-history 页、schema 10 断言、按真实按钮选建筑、locale 固定、植物生态断言调整等）
- 判定：**过时/与 main 冲突，不应应用**。#112 的 `788f2b1` 已在更新基线上完成整合与验收，main 的 `colony_exploration.gd`、`underground_ledger.gd`、`entry_smoke.gd`、`player_hud_driver.gd` 等已明显更新；该补丁整体回退了 main 的新代码（例如去掉 `animate_doors`/占用源、`_free_stock`/`_site_sources`，并撤销地下账本的严格校验）
- 对应未跟踪证据 `docs/technical/evidence/pr110-integration/`（1.8 MB 原始日志 + 5 张旧界面截图）同样被 #112/#116 取代，按仓库“不要传整包日志”的约定未上传；原文件保留在本地

## `uf-next-player_hud_driver-uncommitted-vs-a048c0d3.patch`

- 来源：`C:\Users\25697\.codex\worktrees\uf-next\Unbroken-Frontier`（分支 `codex/uf-113`，HEAD `a048c0d3`，即 #113/#114 的在途分支）
- 内容：`godot/scripts/dev/player_hud_driver.gd` 新增 1 行 `await _shot("10_food_storage_summary_zh")`
- 判定：**在途验证小改动**，不属于 main 的已集成内容；保留为补丁供该分支后续决定是否提交，未改动原工作树
