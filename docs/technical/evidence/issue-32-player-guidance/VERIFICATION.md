# Issue #32 — 玩家本地化、真实操作帮助、情境提示与首次引导

**规格来源：** [Issue #32 执行规格](https://github.com/Love-DC/Unbroken-Frontier/issues/32#issuecomment-7434068772)
**基线：** `main @ 708e9c283877f8446e948d61aadce1cd410312d9`
**分支：** `feat/issue-32-player-guidance`（隔离 worktree `E:\UF-issue32`）
**代码测试 HEAD：** `f52c7d6268d1248166988f215e6ca4906a50ce71`
**证据提交：** 本文件所在提交（`git log -1 --format=%H`；精确 SHA 同步记录在 PR #40 / Issue #32 交付评论）
**最终 HEAD：** 与证据提交相同；证据提交之后未再改动任何游戏代码
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`（Windows，OpenGL Compatibility）
**复审轮次：** PR #40 独立复审第一轮（3 项 P2 + 1 项证据修正）

所有测试使用独立 `APPDATA`（`E:/UF-issue32/.ufapp/f-ev-*`），不读写真实玩家目录。
每个用例都保存 `stdout` / `stderr` / 真实进程退出码文件 `*.exit`，并以退出码而非日志
中的 `PASS` 文本判定成功。

---

## 1. 最终测试结果

| # | 套件 | 模式 | 进程退出码 | 用例 | 日志 |
| --- | --- | --- | --- | --- | --- |
| 1 | Issue #32 数据层（文本、字体、帮助、引导、语言持久化、研究台提示） | headless `--uf-32-mode=full` | 0 | 67/67 | `issue32_data.stdout.log` |
| 2 | Issue #32 真实图形窗口（双语流程 + F1/Enter 往返） | 图形 `--uf-accept-mode=issue32` | 0 | 45/45 | `issue32_gui.stdout.log` |
| 3 | Game Options 语言选择（真实鼠标按键） | 图形 `--uf-accept-mode=i32options` | 0 | 9/9 | `i32_options.stdout.log` |
| 4 | 语言选择跨进程生效（新进程读配置） | headless `--uf-32-mode=read_locale` | 0 | 4/4 | `issue32_read_locale.stdout.log` |
| 5 | PlayerHUD 既有专项 | headless `--uf-hud-mode=full` | 0 | 40/40 | `player_hud.stdout.log` |
| 6 | MVP-03 图形窗口验收 | 图形 `--uf-accept-mode=full` | 0 | 42/42 | `accept_full.stdout.log` |
| 7 | MVP-03 新进程读档 | headless `--uf-accept-mode=verify --uf-autoload-save` | 0 | 9/9 | `accept_verify.stdout.log` |
| 8 | 搬运回归 | headless `--uf-haul-mode=full` | 0 | 31/31 | `haul.stdout.log` |
| 9 | 施工回归 | headless `--uf-build-mode=full` | 0 | 66/66 | `build.stdout.log` |
| 10 | 02C 建筑 / 研究回归 | headless `--uf-02c-mode=full` | 0 | 201/201 | `02c.stdout.log` |

全部套件零 `[FAIL]`。所有 `stderr` 中没有 `SCRIPT ERROR` 或 `Parse Error`。

机器可读报告（`user://*_report.json`）归档在 `reports/`：

- `issue32_report.json`（数据层，含 67 条明细）
- `issue32_gui_report.json`（双语图形流程，45 条）
- `issue32_options_report.json`（语言选择）
- `accept_report.json`（MVP-03 验收，含 42 条明细）
- `02c_report.json`（建筑 / 研究）

## 1.1 独立复审 P2 逐条对照

| 复审项 | 代码修复 | 正向 / 负向测试（全部通过） |
| --- | --- | --- |
| P2-1 引导内 F1 与文案相反 | `player_hud.gd`：`open_help_from_guide()` 保留 `_guide_step` 且不写 `seen`；`return_from_help()` 在 Enter（以及 F1 关闭）时回到原步骤 | 真实窗口：`i32_first_entry_guide_visible`、`i32_guide_f1_opens_help`（帮助可见、步骤不变、`seen=false`）、`i32_help_enter_returns_to_guide`（同一步）、`i32_guide_closes_after_enter`；数据层：`guide_f1_shows_help`、`guide_f1_keeps_step`、`guide_f1_does_not_mark_seen`、`help_enter_returns_to_guide_step`；负向：`dismiss_marks_seen` 证明只有真正关闭才写 `seen` |
| P2-2 帮助缺少 Esc 暂停 | `player_text.help_lines()` 新增 `Esc: open the pause menu`，CSV 四列补齐 | 英文 `help_lists_escape_pause`、`guide_f1_help_lists_escape_pause`；中文 `zh_help_lists_escape_pause`、`i32_zh_help`（真实窗口，含 `Esc：打开暂停菜单`） |
| P2-3 研究台/建筑提示与真实规则不符 | `colony_exploration.player_context()` 在 `VISIBLE` 之后提供 `bench_complete` 与 `research_available`；`PlayerText._bench_hint()` 按未完工 / 已完工无研究 / 已完工有研究但无选中 / 就绪四种状态输出；拆除提示脱离殖民者选择 | 数据层表 `hint_unfinished_bench_waits`（不含 R）、`hint_finished_bench_without_research`（不含 R）、`hint_bench_names_selection_prerequisite`、`hint_finished_bench_offers_research`、`hint_demolish_without_selection`、`hint_selection_still_required_for_mining`；真实世界 `unfinished_bench_context` / `unfinished_bench_hint_waits`、`finished_bench_context` / `finished_bench_hint_offers_research`、`bench_hint_names_selection_prerequisite`、`building_demolish_hint_without_colonist`、`exhausted_bench_hint_has_no_research`；可见性负向：`hidden_tile_state` / `hidden_tile_no_leak` 仍先于一切内容判断 |
| 证据：`32_02_guide_en.png` 未显示引导 | 图形驱动改为进入殖民地后先截图再执行 F1 往返；旧流程的“Enter 重开再 Enter 关闭后截图”已删除 | `i32_first_entry_guide_visible` 与截图本身均显示 `WELCOME TO THE FRONTIER / Step 1 of 7` |

## 2. 复现命令

```bash
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
P="E:/UF-issue32/godot"
D="E:/UF-issue32/docs/technical/evidence/issue-32-player-guidance"

# 1 数据层
APPDATA="E:/UF-issue32/.ufapp/f-ev-data" "$G" --headless --path "$P" \
  res://scenes/dev/issue32_guidance_test.tscn -- --uf-32-mode=full

# 2 真实图形窗口双语流程（截图前缀见第 3 节）
APPDATA="E:/UF-issue32/.ufapp/f-ev-gui" "$G" --path "$P" \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=issue32 \
  --uf-save-slot=issue32_gui --uf-accept-shot-prefix="$D/screenshots/issue32/"

# 3 Game Options 语言选择
APPDATA="E:/UF-issue32/.ufapp/f-ev-opt" "$G" --path "$P" \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=i32options \
  --uf-save-slot=issue32_options

# 4 新进程读取同一 APPDATA，验证选择在重启后仍生效
APPDATA="E:/UF-issue32/.ufapp/f-ev-opt" "$G" --headless --path "$P" \
  res://scenes/dev/issue32_guidance_test.tscn -- --uf-32-mode=read_locale

# 5 PlayerHUD 专项
APPDATA="E:/UF-issue32/.ufapp/f-ev-hud" "$G" --headless --path "$P" \
  res://scenes/dev/player_hud_test.tscn -- --uf-hud-mode=full

# 6 + 7 验收必须串行且共用同一 APPDATA
APPDATA="E:/UF-issue32/.ufapp/f-ev-accept" "$G" --path "$P" \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=full \
  --uf-save-slot=mvp03_acceptance --uf-accept-shot-prefix="$D/screenshots/acceptance/"
APPDATA="E:/UF-issue32/.ufapp/f-ev-accept" "$G" --headless --path "$P" \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=verify \
  --uf-autoload-save --uf-save-slot=mvp03_acceptance

# 8 / 9 / 10 回归
APPDATA="E:/UF-issue32/.ufapp/f-ev-regress" "$G" --headless --path "$P" \
  res://scenes/dev/haul_test.tscn -- --uf-haul-mode=full --uf-save-slot=mvp03_haul
APPDATA="E:/UF-issue32/.ufapp/f-ev-regress" "$G" --headless --path "$P" \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=full --uf-save-slot=mvp03c_build
APPDATA="E:/UF-issue32/.ufapp/f-ev-regress" "$G" --headless --path "$P" \
  res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a
```

整套批次脚本：`.workbuddy/run_evidence.sh`（工作区内，不参与提交）。

## 3. 双语真实窗口截图（1280 × 720）

`screenshots/issue32/`：

| 文件 | 内容 |
| --- | --- |
| `32_00_menu_en.png` | 英文主菜单 |
| `32_01_help_en.png` | F1 真实按键表（LMB / RMB / B / X / R / 0-4 / Shift+0-4 / H / C / G / F / WASD / F5 / F9 / **Esc** / F1）；本轮由“引导中按 F1”进入，证明 detour 打开的是帮助 |
| `32_02_guide_en.png` | 首次进入引导（真实操作步骤）。本轮改为**进入殖民地后立即截图**，画面确实显示 `WELCOME TO THE FRONTIER / Step 1 of 7` 与 `Enter: close   F1: controls` |
| `32_03_architect_en.png` | Architect 菜单：分类、数字键、名称、材料、选中标记 |
| `32_04_legal_en.png` | 合法放置：`Can place here` |
| `32_05_illegal_en.png` | 非法放置：`blocked: footprint overlaps building 'building:1'` + `Cannot place here` |
| `32_06_context_ore_en.png` | 可见矿格情境提示 |
| `32_07_hud_zh.png` | 简体中文 HUD（`2 殖民者 1 建筑`、`研究：深层钻探 0%`） |
| `32_08_help_zh.png` | 中文帮助页 |
| `32_09_architect_zh.png` | 中文 Architect 菜单（`建筑菜单 / 分类: 结构 * | 功能 / [1] 木门 3 木材 5s`） |
| `32_10_context_zh.png` | 中文情境提示 |

MVP-03 回归截图在 `screenshots/acceptance/`（11 张，`00_main_menu` 至 `09_saved`）。

中文标签使用项目主题 `resources/themes/unbroken_frontier.tres`（`ui_font.tres` 的
Microsoft YaHei / Noto Sans SC 回退）。截图为 1280 × 720 实际窗口，无乱码、无裁切；
数据层另有 `dynamic_labels_use_project_theme` 与 `project_theme_has_chinese_fallback`
两条断言直接检查这一点。

## 4. 实现摘要

| 文件 | 变更 |
| --- | --- |
| `godot/scripts/ui/player_text.gd` | 全部玩家文案改为 `TranslationServer.translate()` 键；把“右键树木=砍树”的旧说法改为伐木工作自动砍树；上下文提示覆盖菜单 / 放置 / 矿物 / 地面物品 / 研究台 / 建筑 / 树 / 空地 / 无选中；研究台提示按“未完工 / 已完工且无研究 / 已完工有研究但未选殖民者 / 就绪”分四态，拆除提示不再依赖选中；新增 `feedback()` 处理拒绝原因；帮助新增 `Esc: open the pause menu`；引导改为 7 步真实操作 |
| `godot/scripts/ui/player_locale.gd`（新） | 语言偏好读写（复用模板 `PlayerConfig`，不新建设置框架），未设置时按系统语言映射、非 zh 回退 en |
| `godot/scripts/ui/main_menu_locale.gd`（新） | 主菜单在启动时应用已保存语言并刷新按钮文案 |
| `godot/scripts/ui/player_hud.gd` | 动态 Label / Panel 绑定项目主题；提示行改为上下文提示；Toast 与拒绝原因本地化；语言切换时重建面板文本；引导内 F1 进入帮助并保留步骤（`open_help_from_guide` / `return_from_help`），Enter 回到原步骤，且不写 `seen`；新增测试钩子 `guide_marked_seen()` |
| `godot/scripts/world/colony_state.gd` | 放置拒绝原因走翻译键（类型、解锁、上限、越界、重叠、地形、施工位、交互位） |
| `godot/scripts/world/architect_mode.gd` / `architect_menu.gd` | 菜单状态、放置状态、分类 / 建筑 / 成本标签本地化 |
| `godot/scripts/dev/colony_exploration.gd` | 操作反馈（选择 / 移动 / 采矿 / 拾取 / 研究 / 建造 / 拆除 / 存取档 / 优先级 / 搬运 / 施工）本地化；`player_context()` 供情境提示，并在 `VISIBLE` 之后提供 `bench_complete` / `research_available`；引导只由真实操作推进 |
| `godot/scenes/menus/options_menu/game/game_options_menu.gd` / `.tscn` | Game Options 页新增 English / 简体中文 选择，保存并即时切换 |
| `godot/scenes/menus/main_menu/main_menu.tscn` | 挂载启动语言应用脚本 |
| `godot/localization/unbroken_frontier.csv` | 164 条玩家文案，en / zh_CN / zh_TW / fr 四列全部非空，无空白翻译 |
| `godot/scripts/dev/issue32_driver.gd` + `godot/scenes/dev/issue32_guidance_test.tscn`（新） | 数据层专项（67 + 4 条），含提示状态表与真实世界的研究台 / 拆除用例 |
| `godot/scripts/dev/acceptance_driver.gd` | 新增 `issue32`（45 条）与 `i32options`（9 条）图形流程，全部读取正式 PlayerHUD 的可见文本；`issue32` 新增引导首屏截图、F1/Enter 往返与 `seen` 负向断言；仅在该测试槽位重置隔离 profile 的引导记忆，不改游戏规则；既有 `full` / `verify` 与 `hud` 流程保持并通过 |
| `godot/scripts/dev/player_hud_driver.gd` | 英文专项固定源语言；引导断言改为新真实操作文案；`_clear_tile_near` 排除有地面物品的格子 |

未改动：输入映射、相机 / 暂停 / 存档行为、游戏规则、调度与建造逻辑、schema 版本。

## 5. 规格逐条对照

1. **分支与 worktree** — 从 `708e9c2` 建 `feat/issue-32-player-guidance`，主工作区
   `E:\Unbroken-Frontier` 未修改。
2. **全部玩家文本接入 CSV** — PlayerText / HUD / Architect / 建筑·物品·科技名 / 帮助 /
   引导 / 情境提示 / Toast 均走 `TranslationServer`；en 与 zh_CN 完整，zh_TW 与 fr 保留且
   非空；`.translation` 由导入器生成、未手改（`.gitignore` 已忽略）。
3. **Game Options 语言选择** — 用例 3 用真实鼠标打开下拉、点击 `简体中文` 行；保存到
   `player_config.cfg`；用例 4 新进程读取并确认 HUD / 帮助为中文。
4. **主题与中文渲染** — 见第 3 节与两条主题断言。
5. **帮助页为真实按键表** — `help_does_not_claim_right_click_chops` 断言帮助中不存在
   “Right click a tree”；`help_matches_real_controls` 覆盖 B / 1-9 / Tab / Enter / X / R /
   H / C / G / 0-4 / Shift+0-4 / F / F1 / Esc / F5 / F9 / WASD / 中键 / 滚轮；
   `help_lists_escape_pause` 与中文 `zh_help_lists_escape_pause` 逐语种断言 Esc 暂停菜单文案。
6. **上下文提示与可见性闸门** — `hidden_tile_state` / `hidden_tile_no_leak` 证明隐藏格不
   泄露；`player_context()` 只在 `VISIBLE` 时读取矿 / 地面物品 / 树 / 建筑，顺序与
   `command_selected_at()` 一致（矿优先于地面物品）；研究台的完工与否、是否还有可研究项
   也只在 `VISIBLE` 分支内查询。
7. **真实操作驱动引导** — `guide_after_real_select` / `guide_after_camera_move` /
   `guide_after_priority` / `guide_after_blueprint` / `guide_ore_step_skipped` 分别由真实
   输入推进；`help_does_not_advance_guide` 证明打开帮助不会推进；`guide_can_close_anytime`
   与 `help_reopens_guide` 覆盖随时关闭与从 F1 重开；`guide_f1_opens_help` /
   `help_enter_returns_to_guide_step` / `dismiss_marks_seen` 覆盖“F1 是查看帮助而不是结束
   引导，只有真正关闭才记 seen”。
8. **正式 HUD 无开发诊断** — `visible_text` 通过 `is_player_facing()`；
   `--uf-mvp-hud` 开发入口仍在 `scripts/dev/exploration_hud.gd` 中保留。

真实图形输入覆盖（用例 2）：引导首屏 → F1 打开帮助（步骤不变、`seen=false`）→ Enter 回到
同一步 → Enter 关闭；B 打开 Architect、数字键 2 进入放置、鼠标左键放置、非法原因、RMB
采矿 / 拾取 / 移动、X 拆除反馈、H / C 切换工作、G 放下或给出可读说明、镜头 D、暂停 Esc、
F5 / F9 存取档。

## 6. 已知噪音

- `stderr` 中的 `ERROR: Capture not registered: 'beehave'` 是 Beehave 插件在进程退出时
  的既有噪音，与本改动无关。
- `--headless --editor --quit` 导入日志中的 `power_grid.gd` `power_supply()` /
  `power_demand()` / `is_power_conduit()` 解析错误来自基线 `main`（`power_grid.gd` 与
  `building_types.gd` 在 `708e9c2..HEAD` 区间无改动），不影响本次任何测试套件。

## 7. 需披露：真实玩家目录被写入测试产物

调试阶段有若干次命令遗漏了 `APPDATA` 前缀，导致测试报告写入了真实用户目录
`C:\Users\25697\AppData\Roaming\Godot\app_userdata\Unbroken Frontier`。**最终证据批次
（第 1 节表格）全部使用隔离 APPDATA，上述文件不参与任何结论。** 受影响的文件（时间戳
2026-12-05 16:28–16:40）：

- `issue32_options_report.json`、`issue32_gui_report.json`、`issue32_report.json`
- `mvp03_acceptance_report.json`、`mvp02c_a_report.json`
- `player_config.cfg`（内容 `[InterfaceSettings] Language="en"`，由测试固定英文时写入）
- `saves/` 下由这些运行新建的测试槽位

这些是测试产物而非玩家存档内容，但确实写入了用户目录。清理需要用户确认后执行（按个人
文件安全规则，不在未确认时删除）。

**本轮（复审修复）声明：** 全部命令均带隔离 `APPDATA`（`E:/UF-issue32/.ufapp/f-ev-*`
或 `.ufapp/check`），未再写入上述真实目录；本轮也没有删除、读取或覆盖真实目录中的
`player_config.cfg`、历史存档或任何测试文件。上一轮遗留的测试产物仍待用户确认后清理。
