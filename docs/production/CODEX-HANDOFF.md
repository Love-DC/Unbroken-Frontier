# WorkBuddy 开发交接

更新时间：2026-12-13（Asia/Shanghai）

## 当前主线

- GitHub 仓库：Love-DC/Unbroken-Frontier
- `main` SHA：`d6147292f062e64ee728dcc53a05799819e3bd6c`（本地 `origin/main` 与远端 `refs/heads/main` 一致）
- 交接文档分支：`codex/handoff-and-survival-gap`，开放草稿 PR #95；最近交接更新提交 `e6b8baf5fc28fd200bbd2aefe31d3440ba6995c9`。\n- 代码修复分支：`codex/fix-rest-hud-localization`，开放草稿 PR #96；详情见本文件追加状态。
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
- 本次分支 `codex/handoff-and-survival-gap`：基于 main；尚无变更、提交或 PR。
- 当前未完成 PR/远端分支列表尚未审计；不能据此文档断言没有其他开放 PR。

## 测试结果

- 本次实际执行：`git fetch origin`、`git ls-remote origin refs/heads/main`；远端 main 与本地记录一致，SHA 为 `d6147292f062e64ee728dcc53a05799819e3bd6c`。
- 本次已在 D 盘工具目录找到 Godot 4.7.2 并执行导入及 rest 专项场景；详细命令和结果见下方追加状态。
- 项目已有 headless 专项场景，例如 `godot/scenes/dev/autonomous_work_test.tscn`、`food_loop_test.tscn`、`rest_loop_test.tscn`、`storage_test.tscn`、`production_test.tscn`、`fauna_ecology_test.tscn`；运行方法参考 `docs/technical/evidence/issue-16/RUN_HEAD.md` 和相关技术证据。
- GUI 闭环与 Godot 实机运行未在本次环境验证，不得视作通过。

## 已知差距与下一阶段建议

1. 前沿据点尚无身份与玩家运营闭环；世界探索尚未形成稳定的远距离经营反馈。
2. 怪物实体、攻击/防御与怪物死亡引发的腐化事件尚未交付。
3. 健康、伤害、死亡状态门尚未完成；当前生存实现集中在食物和休息。
4. 生产仍是少数配方的纵向切片，不能视作完整产业/生产系统。
5. 推荐下一步：从已批准的腐化/威胁方向切一个玩家可见的小闭环（可观察威胁来源、殖民者/建筑的明确响应、结果持久化），先核对 `corruption-monsters-and-defense.md` 及当前实现，再定义最小验收，不自行扩展未确认的战斗规则。
6. 同时应刷新 `docs/production/SDD-INDEX.md` 中过时的 main SHA/日期状态（其中部分段落仍引用旧 SHA）；确认差异后再单独提交文档修正。

## 产品负责人决定

- 整体产品基线已经确认；本交接没有提出新的玩法决定请求。
- 具体怪物行为、战斗参数与前沿据点运营细节若现有已确认文档未规定，应按项目流程标为提案并等待产品决定，不能把实现默认写成已确认规则。

## 2026-12-13 追加状态（Godot 本机专项核查）

- Godot 4.7.2 可执行文件位于 `D:\工具\Godot_v4.7.2-stable_win64_console.exe`。
- 已创建草稿 [PR #96](https://github.com/Love-DC/Unbroken-Frontier/pull/96)，分支 `codex/fix-rest-hud-localization`，提交 `4107eba465eac6a2b987c3c43c89702692ded7c0`：为 `BuildingTypes` 补齐 `power_supply`、`power_demand`、`is_power_conduit` 元数据查询，修复隔离 `PowerGrid` 脚本在 Godot 编辑器扫描时报的解析错误。该修复不代表电网玩法已接入或完成。
- 实测命令：`D:\工具\Godot_v4.7.2-stable_win64_console.exe --headless --editor --path godot --import`；退出码 0，导入扫描无脚本解析错误。`git diff --check` 通过。
- 导入资源后运行 `--headless --path godot res://scenes/dev/rest_loop_test.tscn`：`total=83 failed=2`。本地化三项已通过；两项初始精力断言因测试在等待区块激活时模拟继续推进，读到约 99.9989 而非 100。没有改测试或宣称该专项全绿；是否需要修复测试时序应单独审查。
- 未运行 GUI/实机闭环。
- PR #96 是本次唯一新增的代码工作；没有合并。其他开放 PR 状态未全面审计。

- 追加行为探针：Godot `--headless --path godot --script res://tmp_power_probe.gd`（临时文件，验证后删除）检查供电/负载边界，结果 `passed=true`：8 供给连接导线与 6 负载设备通电；5 供给对 6 负载设备断电。该探针使用记录级 footprint 覆盖，因为这些地下工业建筑当前仍为保留类型，尚不能从 UI 放置。

## MVP-04C health slice update

- Draft [PR #97](https://github.com/Love-DC/Unbroken-Frontier/pull/97), branch `codex/colonist-health-state`, commit `70959d81d807bac1208c78a8832977b633657b11` adds schema v8 health persistence, explicit damage, death work/movement gate, HUD health/death feedback, and save/load integration coverage.
- Health defaults are a prototype (100 max/initial; 0 is death), not final balance. No in-game threat source calls the damage entry yet; no healing/rescue or GUI verification.
- Godot 4.7.2 results: health data 15/15; controller health loop 10/10 including death save/load; cargo 49/49; food 88/88; storage 85/85; production 138/138; build 66/66; autonomous work 75/75; save roundtrip `ok=true`.
- Rest regression is 81/83: the same two setup-time energy assertions fail because the test advances simulation while waiting for chunk activation. No rest test assertion was altered to hide the failure.
