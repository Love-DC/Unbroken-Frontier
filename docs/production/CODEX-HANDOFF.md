# WorkBuddy 开发交接

更新时间：2026-12-13（Asia/Shanghai）

## 当前主线

- GitHub 仓库：Love-DC/Unbroken-Frontier
- `main` SHA：`d6147292f062e64ee728dcc53a05799819e3bd6c`（本地 `origin/main` 与远端 `refs/heads/main` 一致）
- 本次工作分支：`codex/handoff-and-survival-gap`，基于上述 main；截至本交接更新尚无本分支提交或 PR。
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
- 本次未运行 Godot 自动化或 GUI 测试。当前 shell 未发现可用的 Godot 可执行文件（`where.exe godot` 无结果；常见安装路径也不存在）。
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
