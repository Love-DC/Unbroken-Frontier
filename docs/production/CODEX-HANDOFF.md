# WorkBuddy 开发交接

更新时间：2026-12-13（Asia/Tokyo）

## 当前主线与工作状态

- GitHub 仓库：Love-DC/Unbroken-Frontier
- 当前 `main` SHA：`65c2aed574a0f0aa1c0f5034e92adede04e6da2d`（2026-12-13 最新 GitHub 分支状态）。相较此前 `d614729`，新增内容仅为 PR #93 的 SDD 索引文档修正，不含游戏运行时代码。
- 本交接文档位于草稿 PR #95，分支 `codex/handoff-and-survival-gap`。
- 最新游戏系统工作在草稿 PR #96，分支 `codex/fix-rest-hud-localization`，HEAD `b7be5b2c783679f4df5f35b5ff06b541dbb2a941`。PR 实现 MVP-02C-B 运行时供电；该最新 HEAD 追加了严格数据校验与 14 个异常输入测试，但这 14 项尚未在 Godot 4.7.2 实跑，PR 未合并。
- 殖民者健康/死亡切片在草稿 PR #97，分支 `codex/colonist-health-state`，HEAD `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9`，尚未合并。
- 主菜单边境山谷插画与新建/继续存档提示在草稿 PR #98，分支 `codex/menu-frontier-backdrop`，HEAD `e881d6297d416fa93583f63824837c642c185a1f`，尚未合并。

## 最近状态同步（2026-12-13）

- PR #93「SDD 实现索引」已合并，提交 `65c2aed574a0f0aa1c0f5034e92adede04e6da2d`；只更新文档，无游戏代码变化。已修复木板消费者状态矛盾：方向 A 已获用户批准，PR #94 仍是实现/验收中，尚未进入 main。
- PR #94 当前 HEAD `c19b50acbd0d6b2ef1244ea5ddb94fa8e95e6c3b`，分支 `feat/issue-55-wood-storehouse-consumer`。此前 WorkBuddy 报告的 Godot 4.7.2 headless suites：storage 94/94、production 159/159、storehouse integration 18/18、building/research/save 201/201、art suites 60/60；这些结果属于该精确 HEAD。没有 GUI walkthrough；三个 GitHub Actions job 因计费/额度未启动。当前独立静态审查未发现仓储账本/容量/存档结构直接阻断，但指出 `blueprint_needs` 按物品类型全局屏蔽存储候选的行为边界，需在 GUI 流程确认不会长期暂停其他同类资源入库。PR 尚不应视为最终验收通过。
- PR #96 最新 HEAD `b7be5b2c783679f4df5f35b5ff06b541dbb2a941` 在旧版电网实现和测试基础上增加了 14 个严格输入校验负面用例（包括重复 ID 首条为蓝图、坐标/供需/导线/footprint 异常）。该 SHA 尚未由 Godot 本地运行。此前 PR 描述中的 33/33、25/25、207/207 及 GUI 冒烟记录不是对这次新增提交的验证。对应 GitHub Actions run `49111072515`、`49111072542`、`49111072653` 均没有开始 runner steps，job log 不可获取；不计为代码失败，也不计为 CI 通过。
- PR #92 仍是 evaluator-only 草稿，与 #96 复用同一电网评估基础。#96 通过精确 HEAD 回归前，不合并/关闭 #92，也不同时合入两份评估器实现。
- PR #97 HEAD `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9`；已有健康状态 15/15、健康循环 10/10 及所列受影响 headless 回归通过的记录，但尚无游戏内伤害来源、治疗/救援及 GUI walkthrough。
- PR #98 HEAD `e881d6297d416fa93583f63824837c642c185a1f`；主菜单独立 GUI 检查及资产/场景 headless 测试已有记录，但不是完整新世界可玩验收。

## 已确认的主线游戏能力

以下项目来自当前规格、技术记录及已合并 PR；本次没有重跑所有历史回归套件：

- 殖民者自主工作、优先级调度、目标预留、直接命令、寻路和施工工作。
- 地面物品、采集、搬运与 cargo；木材仓库/工作坊及 `wood.log → wood.plank` 生产链（PR #78）。
- 无限区块生成/加载与持久化、迷雾探索、植物和野生食草动物生态（PR #83 等）。
- 食物循环、精力与休息、研究台/基础研究、模拟时间、暂停和速度控制（PR #87 等）。
- 可重映射玩家控制（main 最新提交）。

## 历史实施与验证记录（按各节所述 HEAD 记录；不代表最新 HEAD 全部通过）

### MVP-02C-B 运行时电网（PR #96）

- 新增可放置的发电机、导线、地下扫描器和深钻机原型；免费、即时和无燃料都明确标为临时原型规则。
- 扫描器/钻机沿用 `deep_drilling → ground_penetrating_scanner` 研究链门控。当前工程参数为发电机供给 12、扫描器负载 6、钻机负载 8，仅供原型测试，不是最终平衡。
- 已完成建筑的位置和四向导线连接决定电网；蓝图不供电也不耗电；断开的消费者不供电；网络总供给不足时该网络所有消费者关闭。拓扑不写入存档，读档后从建筑重新计算。
- 建筑检查器显示供电状态/网络负载，新增原型建筑的向量图标与建筑菜单条目。
- 独立的 `PowerGrid` 评估器和新整合测试已一并包含。PR #92 仍是开放的 evaluator-only 草稿，和本 PR 的评估器基础有重叠；合并前需由维护者决定如何消除重复历史/提交。PR #96 的头分支基于 main，没有依赖未合并分支。

本轮在 Godot 4.7.2 做了真实 GUI 冒烟检查：打开殖民地中的 Architect 功能分类，看到发电机/钻机/扫描器及临时免费/无燃料提示；进入发电机放置模式并观察占地冲突反馈。只验证了该短路径，不是完整新手流程、供电网络验收或长时间游玩。

观察到成功放置后，放置模式仍留在原位置，因此预览会紧接着显示该格被新建筑占用。已为成功放置增加本地化确认 toast；没有在 GUI 中复验 toast，只通过真实 `_input` / `_unhandled_input` 控制器路径测试。

### MVP-05C 木材库房与施工物流修复（PR #94）

- 在 PR #94 的独立 worktree 与 Godot 4.7.2 验证了木板建材高容量仓库：`wood_storehouse` 为 2×1、4 木板、10 秒、200 容量；既有 `wood_storage` 规则保持不变。
- 完整循环实际通过：工作坊生产木板 → 自动搬入小仓库 → 玩家命令取出 → 殖民者送到库房蓝图 → 完成施工 → 完工库房接收地面物资并允许取回。
- 验证发现蓝图缺少某类建材时，同类型地面物品同时被列为仓储存入候选；近处仓库会不断把建材运走，导致蓝图永久等待。现已在 PR #94 的 `feat/issue-55-wood-storehouse-consumer` 分支中暂缓这些物品的仓储候选，直到相应蓝图材料需求满足。
- PR #94 当前头 SHA 为 `c19b50acbd0d6b2ef1244ea5ddb94fa8e95e6c3b`，改动已推送。该头的 GitHub Actions 有三项 job 因账号付款失败或 spending limit 被阻止启动；这是 CI 计费阻断，不是代码测试失败。恢复 Actions 计费后需要重跑。此轮没有做 GUI 验收。

### 主菜单边境山谷插画（PR #98）

- 新增可缩放的原创 SVG 山谷/边境定居点主菜单背景，将现有菜单列放在左侧；入口、设置、致谢、退出确认与现有本地化流程未改。
- 在本机 Godot 4.7.2 GUI 的 1280×720 窗口实际检查主菜单：插画可见，标题与菜单按钮保持清晰。仅检查主菜单，不代表新殖民地完整游玩验收。
- 新增的 Enter Colony 按钮根据活动 `--uf-save-slot`（默认槽 `default`）是否已有 world.json 显示 Start Colony / Continue Colony，提供四语文案；进入场景和既有自动读档行为没有改变。
- PR #98 头 SHA `e881d6297d416fa93583f63824837c642c185a1f`，以 `main` 为基线，独立 Draft PR；没有修改玩法规则。

## 未合并 PR 与分支

- [PR #95](https://github.com/Love-DC/Unbroken-Frontier/pull/95) — `codex/handoff-and-survival-gap`：本交接文档，Draft。
- [PR #96](https://github.com/Love-DC/Unbroken-Frontier/pull/96) — `codex/fix-rest-hud-localization`：MVP-02C-B 运行时电网及放置成功反馈，Draft，HEAD `b7be5b2c783679f4df5f35b5ff06b541dbb2a941`；该 HEAD 新增的 14 个严格输入校验用例尚未实跑。
- [PR #97](https://github.com/Love-DC/Unbroken-Frontier/pull/97) — `codex/colonist-health-state`：存档健康与死亡门控、休息场景时序修复，Draft，HEAD `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9`。
- [PR #98](https://github.com/Love-DC/Unbroken-Frontier/pull/98) — `codex/menu-frontier-backdrop`：主菜单边境山谷插画与左侧菜单布局，Draft，HEAD `e881d6297d416fa93583f63824837c642c185a1f`。
- [PR #92](https://github.com/Love-DC/Unbroken-Frontier/pull/92) — 电网纯评估器修复，Draft；其范围与 #96 的评估器基础重叠，当前未合并。
- [PR #94](https://github.com/Love-DC/Unbroken-Frontier/pull/94) — 木板建材高容量仓库及蓝图建材搬运优先修复，开放且非 Draft；分支 `feat/issue-55-wood-storehouse-consumer`，HEAD `c19b50acbd0d6b2ef1244ea5ddb94fa8e95e6c3b`；未合并。PR #94 的 base 仍是 `d614729`，main 后续只增加 PR #93 文档提交。
- 其他仍开放的设计/规格 PR 包括 #81、#80、#79、#68、#63、#61、#58；它们不是本轮代码成果，需查看各自 PR 当前审查状态。

## 本轮测试与结果

使用本机 Godot 4.7.2：`D:\工具\Godot_v4.7.2-stable_win64_console.exe`。

- `--headless --path godot --script res://scripts/world/test_power_grid.gd`：33/33 检查通过，进程退出码 0（这是追加 `b7be5b2` 严格输入校验用例之前的历史结果，不验证当前 PR #96 HEAD）。
- `--headless --path godot --script res://scripts/world/test_power_grid_integration.gd`：25/25 检查通过，进程退出码 0。
- `--headless --path godot res://scenes/dev/building_research_test.tscn -- --uf-save-slot=mvp02c_a`：207/207 检查通过，进程退出码 0；包含直接鼠标事件有效放置、成功 toast、重叠拒绝，以及建筑、研究、存档/读档和 Architect 蓝图行为（同样是 `b7be5b2` 之前的历史结果，不验证当前 PR #96 HEAD）。
- PR #94 的 Godot 4.7.2 独立 worktree headless 验证（HEAD `c19b50acbd0d6b2ef1244ea5ddb94fa8e95e6c3b`）：`storage_test.tscn` 94/94、`production_test.tscn` 159/159、`production_test.tscn -- --uf-production-mode=storehouse` 18/18、`building_research_test.tscn -- --uf-save-slot=mvp02c_a` 201/201、`art_assets_test.tscn` 60/60、`art_scene_test.tscn` 60/60；每项退出码均为 0。production 驱动 `--check-only` 解析检查通过。
- 上述 Godot 进程还打印既有 `Capture not registered: 'beehave'` 调试器消息以及对象/资源退出清理提示；这些警告未影响套件断言或退出码，仍应单独调查。
- PR #94 的 GitHub Actions 针对当前 HEAD `c19b50acbd0d6b2ef1244ea5ddb94fa8e95e6c3b` 返回：fauna ecology regression、fresh player entry/new-process save-load、HUD/readability 三个 job 均因账号近期付款失败或 spending limit 需要提高而未启动。注解没有测试日志；不能把它们记作代码回归，也不能记为 CI 通过。
- PR #94 验证过程中，曾因给 `building_research_test` 传入错误的临时存档槽名而得到 200/201；按套件要求改用 `mvp02c_a` 后 201/201。全新 detached worktree 首次运行需先完成 Godot 导入；导入前的失败不代表代码测试结果。
- PR #97 精确头 `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9`：健康状态 15/15、健康循环 10/10、休息 83/83、食物 88/88、货物 49/49（带 `--quit-after 300`）、仓储 85/85、生产 138/138、建造 66/66、自主工作 75/75、存档往返成功、建筑/研究 201/201；命令均退出码 0。
- PR #97 的 Actions 中 fresh-player/new-process save-load 与 HUD/readability 两项因 GitHub 账号付款失败/spending limit 未启动；没有测试日志，不能记为代码失败或 CI 通过。
- PR #97 worktree 的首次 Godot 编辑器导入虽然退出码为 0，但日志显示当前 main 基线的 `power_grid.gd` 引用 `BuildingTypes.power_supply`、`power_demand`、`is_power_conduit`，而 `building_types.gd` 中没有这些成员，导致解析错误；这些文件未由 #97 修改。故该次导入不算干净通过，独立健康及回归 headless 套件仍按上列结果运行通过。
- PR #98 精确头 `e881d6297d416fa93583f63824837c642c185a1f`：隔离无存档目录与含存档标记文件目录分别运行 `--headless --path godot res://scenes/dev/art_assets_test.tscn`，各 66/66、退出码 0；分别校验本地化 Start Colony 与 Continue Colony、菜单场景、1600×900 SVG 及 UI 层级。存档标记目录只用于检查按钮文案，未启动/读入该测试 world.json。
- 同一精确头在临时 `APPDATA` 的 `--headless --path godot res://scenes/dev/art_scene_test.tscn -- --uf-art-mode=shot` 6/6、退出码 0，覆盖菜单→开始殖民地→世界场景与研究台展示；这是 headless 冒烟而非 GUI。真实 GUI 主菜单 1280×720 截图已目视检查，中文设置下显示“开始殖民地”。
- 文案回归首次运行在 CSV 新译文导入前因陈旧 `.translation` 缓存有 1 项失败；按 Godot 工作流完成 CSV 重导入后，两种存档状态均 66/66。重导入命令仍报告 main 基线电网解析错误，但进程退出码 0。
- PR #98 首次 headless 导入退出码 0，但包含同一组未解决的 main 电网类型解析与缺失编译翻译资源错误；不计为干净导入。艺术回归进程退出仍有既有 `Capture not registered: 'beehave'` 与资源清理警告。
- PR #98 的 GitHub Actions Player Entry/Persistence 与 HUD/Readability 检查 runs `49082031628` / `49082031566` 显示 failure；两项均没有 job steps、日志或 artifacts，日志获取返回 404。重跑后新 job attempts 仍为 failure 且仍无步骤/日志/工件。原因无法从 GitHub 当前可用记录判定；不得记成断言失败，也不能记成 CI 通过，等待可读取日志或 CI 服务诊断后重跑。
- `git diff --cached --check`：通过；代码已提交并推送到 PR #96。
- 两个独立电网 headless 脚本退出时都会打印已有的 Godot 调试器信息 `Capture not registered: 'beehave'`，但退出码为 0。建筑套件还会执行刻意构造的存档写入失败场景，并在退出时报对象/资源清理提示；断言仍为 207/207、退出码 0。
- 编辑器扫描命令退出码为 0，但日志显示另一个本地 Godot 进程占用/阻止复制 Vortaris GDExtension 调试库，导致插件库无法加载；因此该扫描结果不算干净通过。独立 headless 套件实际运行并通过。
- Godot GUI 只完成上文所述的建筑菜单/放置反馈冒烟检查；没有验证完整游戏流程、发电到负载的 GUI 操作、长时间运行或独立进程读档。

PR #97 精确头 `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9` 在独立 worktree 用 Godot 4.7.2 完成 headless 验证：健康状态脚本 15/15、健康循环 10/10、休息循环 83/83、食物循环 88/88、货物 49/49、仓储 85/85、生产 138/138、建造 66/66、自主工作 75/75、存档往返 `[SAVE_RESULT] ok=true`、建筑/研究 201/201；以上命令最终退出码均为 0。货物套件使用 `--quit-after 300` 收尾；不把先前未加时限、打印结果后卡住的运行记为通过。PR 仍没有威胁来源、治疗/救援闭环或 GUI 验收。

## 已知问题与验证边界

- #96 只完成供电阶段 B。地下扫描发现行为仍是阶段 C，矿藏抽取/钻探仍是阶段 D；当前没有燃料、建筑资源成本、电池、优先级调度或最终供需平衡。
- 本轮没有做完整新世界 GUI 测试、存档跨进程续玩测试或长时间性能测试。
- #97 的死亡状态目前没有游戏内威胁来源触发，也没有治疗或救援流程。
- #97 首次编辑器导入存在与其健康改动无关的主线电网类型解析错误；需在核对 #96/#92 集成后重跑干净导入。
- Godot headless 退出诊断 `Capture not registered: 'beehave'` 尚未追根修复；需要分离确认它与本次脚本是否相关。
- 画面中的地下工业建筑仍使用临时向量图形，不是最终美术。
- #98 只补主菜单背景插画，游戏世界中的完整美术风格、殖民地界面、动画与最终资产质量仍需持续开发；本轮未做主菜单到新殖民地的 GUI 全流程。

## 下一阶段最值得推进

1. 继续按 `docs/production/specs/mvp-02c-underground-mining.md` 实现 MVP-02C-C 的扫描发现闭环；先检查当前扫描/迷雾/资源模型，确保不重复已有机制，并覆盖研究、供电、发现结果和保存/读档。
2. 在 #96 合并前处理与开放 PR #92 的评估器重叠，确保审查人能清楚判断最终保留的代码和测试。
3. 随后推进阶段 D 的矿藏抽取与资源物流，再把供电、扫描、钻探与殖民者工作调度合到一个可玩的循环。
4. 在新阶段开始前，先处理 PR #95/#96/#97/#92/#94 的合并顺序和 stale-base 检查；本交接不代表任何 PR 已合并。

## 需要产品负责人决定的事项

- 原型参数变为正式玩法前，需要确定能源平衡、发电机燃料、建造成本与是否加入蓄电/优先级机制；当前都没有定案。
- 扫描发现的具体可见信息、探索范围和反馈节奏若在 MVP-02C 规格中没有明确规定，应先提案，不要直接把数值写成已确认规则。
- PR #92 与 #96 的重叠如何整合需要维护决策；不要为了清理而悄悄关闭或合并 PR。
- 战斗/怪物行为、前沿据点身份与运营仍按现有提案与产品流程处理；未确认的规则不能作为已批准设计实现。
