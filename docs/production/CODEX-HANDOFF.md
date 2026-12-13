# WorkBuddy 开发交接

更新时间：2026-12-13（Asia/Shanghai）

## 当前主线

- GitHub 仓库：Love-DC/Unbroken-Frontier
- `main` SHA：`d6147292f062e64ee728dcc53a05799819e3bd6c`（本地 `origin/main` 与远端 `refs/heads/main` 一致）
- 交接文档分支：`codex/handoff-and-survival-gap`，开放草稿 PR #95；本次更新会增加一笔交接记录提交。
- 电网评估分支：`codex/fix-rest-hud-localization`，开放草稿 PR #96，最新提交见追加状态。
- 殖民者健康分支：`codex/colonist-health-state`，开放草稿 PR #97；未合并至 main。
- 主线最新提交：`feat(input): make player controls remappable (UX-02C)`。

## 已完成的游戏成果（主线已有）

以下为仓库规格/SDD 对主线状态的记录，本交接未重新运行这些专项测试：

- 殖民者自主工作、工作优先级、目标预留、直接命令、寻路和建造工作。
- 地面物品、采集、cargo、施工材料搬运；木材仓库与木工作坊支持 `wood.log → wood.plank` 的生产循环（PR #78）。
- 无限区块生成/加载与持久化；植物生态、战争迷雾探索；野生食草动物生态（PR #83）。
- 食物循环、精力与原地休息；研究台和基础研究；模拟时钟、暂停及速度控制（PR #87）。
- 玩家输入可重映射（当前 main 提交）。

## PR 与分支状态

- 上述主线成果对应的历史 PR 已在仓库记录为已合并：#14、#15、#17、#19、#29、#39、#44、#78、#83、#87 等；详见 `docs/production/SDD-INDEX.md`、`docs/production/specs/` 与各技术交付记录。
- 本次交接分支 `codex/handoff-and-survival-gap`：仅更新本交接文件；对应开放草稿 PR #95。
- 当前未完成 PR/远端分支列表尚未审计；不能据此文档断言没有其他开放 PR。

## 测试结果

- 本次实际执行：`git fetch origin`、`git ls-remote origin refs/heads/main`；远端 main 与本地记录一致，SHA 为 `d6147292f062e64ee728dcc53a05799819e3bd6c`。
- 本次已在 D 盘工具目录找到 Godot 4.7.2 并执行导入及 rest 专项场景；详细命令和结果见下方追加状态。
- 项目已有 headless 专项场景，例如 `godot/scenes/dev/autonomous_work_test.tscn`、`food_loop_test.tscn`、`rest_loop_test.tscn`、`storage_test.tscn`、`production_test.tscn`、`fauna_ecology_test.tscn`；运行方法参考 `docs/technical/evidence/issue-16/RUN_HEAD.md` 和相关技术证据。
- GUI 闭环与 Godot 实机运行未在本次环境验证，不得视作通过。

## 已知差距与下一阶段建议

1. 前沿据点尚无身份与玩家运营闭环；世界探索尚未形成稳定的远距离经营反馈。
2. 怪物实体、攻击/防御与怪物死亡引发的腐化事件尚未交付。
3. 健康、伤害和死亡状态门已在开放草稿 PR #97 实现，但尚未进入 main；没有正式威胁来源、治疗/救援闭环，且未做 GUI 验收。
4. 生产仍是少数配方的纵向切片，不能视作完整产业/生产系统。
5. 推荐下一步：从已批准的腐化/威胁方向切一个玩家可见的小闭环（可观察威胁来源、殖民者/建筑的明确响应、结果持久化），先核对 `corruption-monsters-and-defense.md` 及当前实现，再定义最小验收，不自行扩展未确认的战斗规则。
6. 同时应刷新 `docs/production/SDD-INDEX.md` 中过时的 main SHA/日期状态（其中部分段落仍引用旧 SHA）；确认差异后再单独提交文档修正。

## 产品负责人决定

- 整体产品基线已经确认；本交接没有提出新的玩法决定请求。
- 具体怪物行为、战斗参数与前沿据点运营细节若现有已确认文档未规定，应按项目流程标为提案并等待产品决定，不能把实现默认写成已确认规则。

## 2026-12-13 追加状态（Godot 本机专项核查）

- Godot 4.7.2 可执行文件位于 `D:\工具\Godot_v4.7.2-stable_win64_console.exe`。
- 已创建草稿 [PR #96](https://github.com/Love-DC/Unbroken-Frontier/pull/96)，分支 `codex/fix-rest-hud-localization`，最新分支提交 `96692ca366556e0197b776ce961c0d71e71afff3`；回归套件实测代码 HEAD 为 `e36442c39da78fbb63f1912b312235419b3d3017`。该 PR 为 `BuildingTypes` 补齐 `power_supply`、`power_demand`、`is_power_conduit` 元数据查询，并补齐 Issue #10 对应的永久回归套件；不代表电网玩法已接入或完成。
- 实测命令：`D:\工具\Godot_v4.7.2-stable_win64_console.exe --headless --editor --path godot --import`；退出码 0，导入扫描无脚本解析错误。`git diff --check` 通过。
- 导入资源后运行 `--headless --path godot res://scenes/dev/rest_loop_test.tscn`：`total=83 failed=2`。本地化三项已通过；两项初始精力断言因测试在等待区块激活时模拟继续推进，读到约 99.9989 而非 100。没有改测试或宣称该专项全绿；是否需要修复测试时序应单独审查。
- 未运行 GUI/实机闭环。
- PR #96 是本次唯一新增的代码工作；没有合并。其他开放 PR 状态未全面审计。

- 追加行为探针：Godot `--headless --path godot --script res://tmp_power_probe.gd`（临时文件，验证后删除）检查供电/负载边界，结果 `passed=true`：8 供给连接导线与 6 负载设备通电；5 供给对 6 负载设备断电。该探针使用记录级 footprint 覆盖，因为这些地下工业建筑当前仍为保留类型，尚不能从 UI 放置。
- 本次新增正式命令：`D:\工具\Godot_v4.7.2-stable_win64_console.exe --headless --path godot --script res://scripts/world/test_power_grid.gd`；结果 30 checks、0 failures、进程退出码 0。Godot 退出时仍打印 `Capture not registered: 'beehave'` 调试器提示；未做 GUI/交互运行。具体范围见 `docs/technical/issue-10-power-grid-evaluator.md`。
- 在 PR #96 分支执行 Godot 4.7.2 headless editor scan，进程退出码 0，未报脚本解析错误；扫描另警告 `plant_history_archive_source.gd` 缺少 UID 并从缓存重建，自动生成文件未纳入 PR。
- PR #96 的 PR 描述已记录实测提交 SHA 与限制：不包含电网生产/采矿接入、电池、燃料、动态优先级、屋顶规则或最终平衡值；四类保留建筑仍不可放置。

## MVP-04C health slice update

- Draft [PR #97](https://github.com/Love-DC/Unbroken-Frontier/pull/97), branch `codex/colonist-health-state`, latest commit `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9` adds schema v8 health persistence, explicit damage, death work/movement gate, HUD health/death feedback, save/load integration coverage, and stabilizes rest-test fixture setup.
- Health defaults are a prototype (100 max/initial; 0 is death), not final balance. No in-game threat source calls the damage entry yet; no healing/rescue or GUI verification.
- Godot 4.7.2 results: health data 15/15; controller health loop 10/10 including death save/load; cargo 49/49; food 88/88; storage 85/85; production 138/138; build 66/66; autonomous work 75/75; save roundtrip `ok=true`.
- Rest regression is now 83/83 on two consecutive runs. The driver pauses simulation while waiting for initial chunk activation, then resumes before assertions; the exact 100-energy assertions remain unchanged. Before the fix, the two failures reproduced at 99.99878.
- Health integration 10/10 was rerun after the rest fixture change. No GUI flow was run.
