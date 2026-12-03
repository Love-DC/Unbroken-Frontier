# 主菜单项目化：实现与本地验证

> **修订说明（rev 2）：** 本文档的 47/47 与 `gui/` 截图对应修订前的提交 `ce90ee9`。审查要求恢复本地化并删除研发里程碑副标题后，代码更新为 `a94bafe`，新的验证（69/69、新截图、同一批回归）见
> **`LOCALIZATION_FIX_VERIFICATION.md`**，`gui/` 下的截图与报告已由 rev 2 的实机运行结果替换。

**状态：** 已实现 · 本地已验证（**不是** CI 结果）
**分支：** `feat/main-menu-branding`
**基线：** `main` @ `f36328463d738338444c8afe85630232208ffde0`
**验证 HEAD：** `ce90ee932f70b8b6a864c546469d89f737c27d2f`
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf` / Windows `10.0.26300` / 视口 1280×720
**GitHub Actions：** 本分支无 workflow run。以下全部是本机真实运行结果，不能表述为 CI 通过。

配套审查报告：`TEMPLATE_AND_PLUGIN_AUDIT.md`（模板/插件逐项结论见该文件）。

---

## 1. 结论

| 项 | 结果 |
|---|---|
| 主菜单项目化 | 保留 `main_menu.tscn` 对模板基场景的继承、节点名与全部回调；只加主题、背景、标题字号/副标题/强调线、按钮尺寸与文案 |
| 入口流程 GUI 自动化 | **47/47 通过**（真实鼠标 `push_input` / 真实 Esc、真实场景切换） |
| 15 套回归 | **15/15 `exit=0`，819 条断言 0 失败**，脚本 `REGRESSION_EXIT=0` |
| 无驱动纯启动 | `--quit-after 240` 正常渲染主菜单并干净退出，无脚本错误 |
| 存档 | 真实用户数据 87 个文件中，`saves/**` 全部未变（`saves/default/world.json` 仍 `c69b5c6e…`）；仅 `dialogue_manager_user_config.json` 的 mtime 变化、内容 md5 不变（见 §6） |
| 插件 | 本轮**没有新增**任何插件调用；未接入原因见审查报告 §3、§5 |

改动的 6 个文件全部在 `godot/scenes`、`godot/resources`；`godot/addons/**` 零改动。

---

## 2. 实现

### 2.1 改动清单（+237 / −1）

| 文件 | 改动 |
|---|---|
| `godot/resources/themes/unbroken_frontier.tres`（新增，137 行） | 项目主题：Button 5 态样式、Label/RichTextLabel 颜色、PanelContainer 面板、ProgressBar 底/填充；深板岩背景 + 单一琥珀强调色 |
| `godot/resources/themes/backdrop_gradient.tres`（新增） | 可替换背景渐变（`GradientTexture2D`），主菜单与加载界面共用 |
| `godot/scenes/menus/main_menu/main_menu.tscn` | 根节点 `theme`；`BackgroundTextureRect.texture`（沿用模板背景槽位）；`TitleLabel` 56 px；`SubTitleLabel` 显示并给项目文案；新增 `BrandAccentRule`；按钮容器 320×248；四个按钮文案 + 关闭自动翻译；`ExitConfirmation` 440×232 + 主题 + 按钮文案 |
| `godot/scenes/windows/main_menu_options_window.tscn` | 根节点 `theme` + 关闭自动翻译（弹窗被重挂到 CanvasLayer，不继承菜单主题） |
| `godot/scenes/windows/main_menu_credits_window.tscn` | 同上 |
| `godot/scenes/loading_screens/loading_screen.tscn` | `Control` 层加主题与英文文案，`BackgroundColor` 深色，`BackgroundTextureRect` 用同一背景 |

### 2.2 没有做什么

- 没有新建主菜单脚本，没有复制模板场景，没有改节点名/信号/`unique_name_in_owner`，`MainMenu`（模板脚本）仍是行为来源。
- 没有改 `addons/`，没有删除模板示例或插件资源。
- 没有改 `project.godot` 的正式配置（验证用的临时 autoload 已还原，见 §5）。
- 没有改存档、镜头、流送、生态、雾、暂停逻辑。

---

## 3. 验证方法

### 3.1 GUI 流程驱动（临时，已删除）

`godot/verify_tmp/ui_flow.gd` 作为临时 autoload 注入，跑完删除、`project.godot` 还原。所有交互都是真实输入：

- 鼠标：`get_viewport().push_input(InputEventMouseButton/Motion, true)`，坐标取自目标控件的 `get_global_rect()`；
- 键盘：`Input.parse_input_event(InputEventKey)`（Esc 打开暂停）；
- 断言只读运行时状态：控件矩形、主题资源路径、`get_tree().paused`、`simulation_time()`、`current_scene`。

不复用上一轮的 `camera_control_test`，因为它不覆盖菜单。

### 3.2 命令

```bash
# 1) 导入（一次性）
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless --editor --quit --path godot

# 2) 入口流程（真实窗口，隔离用户数据）
APPDATA="E:/UF-iso/menu-branding" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --path godot -- \
  --uf-ui-out=<evidence>/gui --uf-ui-shots \
  --uf-ui-head=ce90ee932f70b8b6a864c546469d89f737c27d2f

# 3) 无驱动纯启动（等同按 F5 后什么都不做）
APPDATA="E:/UF-iso/menu-branding" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --path godot --quit-after 240

# 4) 15 套回归（隔离用户数据）
APPDATA="E:/UF-iso/menu-branding-reg" PROJ=E:/Unbroken-Frontier-ui/godot \
OUT=<evidence>/regression bash docs/technical/evidence/issue-25/run_regression.sh
```

`run_regression.sh` 直接复用 Issue #25 合入的版本（含退出码传播修复），未复制新脚本。

---

## 4. 结果明细（47/47）

| 分组 | 断言 | 实测 |
|---|---|---|
| 启动 | 启动场景是主菜单 | `res://scenes/menus/main_menu/main_menu.tscn` |
| 品牌 | 标题 = 项目名；字号 ≥ 56 | "Unbroken Frontier" / 56 px |
| 品牌 | 副标题可见且非空 | "Colony survival prototype · MVP-02C" |
| 品牌 | 强调线存在且为项目强调色 | `(0.878, 0.643, 0.345, 1.0)` |
| 品牌 | 主题 = 项目主题 | `res://resources/themes/unbroken_frontier.tres` |
| 品牌 | 背景槽位 = 项目渐变 | `GradientTexture2D` |
| 品牌 | 版本号仍在 | `v0.0.0`（项目未设置 `config/version`，见 §6） |
| 按钮 ×4 | 文案 + 可见 | Enter Colony / Options / Credits / Exit |
| 按钮 ×4 | 项目样式且 ≥ 300×50 | `(320, 55)` + `StyleBoxFlat` |
| 设置 | 打开、5 个页签、Back 关闭 | 5 tabs，关闭后回到菜单 |
| 致谢 | 打开、Back 关闭 | 内容来自 `ATTRIBUTION.md` 链 |
| 退出 | 弹确认、主题生效、Cancel 不退出 | `ExitConfirmationPopupParent`，440×232 |
| 场景加载 | 出现加载界面、主题生效 | `LoadingScreen` → `ColonyWorld` |
| 殖民地 | 自由镜头 API、2 名殖民者、ChunkStreamer、雾控制器、未暂停 | 全部存在 |
| 暂停 | Esc 打开、树暂停、**世界时间冻结** | `time 0.782 → 0.782`，位置不变 |
| 暂停 | 面板居中 | `[P:(512,204) S:(256,312)]`，中心 (640,360) |
| 恢复 | 关闭、树恢复、世界继续推进 | `time 0.820 → 1.489` |
| 回主菜单 | 暂停 → Main Menu → 确认 → 主菜单；主题与按钮仍在 | 通过 |

截图（`gui/`）：`menu_01_main`、`menu_02_hover`、`menu_03_options`、`menu_04_credits`、`menu_05_exit_confirm`、`loading_01`、`colony_01_boot`、`pause_01`、`colony_02_resumed`、`pause_02_main_menu_confirm`、`menu_06_returned`。

### 4.1 修改前后对比（同一台机器、同一分辨率）

| | 修改前 | 修改后 |
|---|---|---|
| 背景 | 纯 `#3D3D3D` 默认灰 | 项目渐变（深板岩 → 青灰） |
| 标题 | 48 px 默认字体 | 56 px，暖白，带副标题与琥珀强调线 |
| 按钮 | 128×31 默认灰 | 320×55，深底细边，焦点/悬停琥珀边 |
| 文案 | "Enter Colony" + 选项/致谢/退出（中英混排） | 四个按钮统一项目英文 |
| 设置/致谢 | 透明、默认字体、主菜单文字透出 | 不透明面板、项目主题、英文 |
| 加载界面 | 灰底 "加载中..." | 渐变背景、`Loading…`、琥珀进度条 |

---

## 5. 数据安全与清理

- 三次运行（GUI 流程、纯启动、回归）中，前两次与回归均设 `APPDATA` 到 `E:/UF-iso/*`；Godot 在其中生成独立的 `app_userdata/Unbroken Frontier`。
- 真实目录 `C:/Users/25697/AppData/Roaming/Godot/app_userdata/Unbroken Frontier`：87 个文件，`saves/**` 全部保持 `2026-12-03 05:55/05:56` 的旧 mtime，`saves/default/world.json` = `c69b5c6ec9db58657652d5895d1f0fb5`（与 PR #24 记录一致）。
- 唯一差异：`dialogue_manager_user_config.json` 的 mtime 变为 `2026-12-04 00:10:46`，**md5 仍为 `0d038dc87b228f87c2968e096ff2c7a4`**（内容未变）。该文件由 Dialogue Manager 编辑器插件写入，成因是首次 `--headless --editor --quit` 导入那一步没有加 `APPDATA` 隔离；不是游戏存档，也没有影响任何 `saves/**`。已在审查报告中记为流程注意点。
- 临时 autoload 与 `verify_tmp/` 已删除，`project.godot` 与 `HEAD` 一致（`git status` 仅剩证据目录）。
- 回归日志错误/警告集合与 Issue #25 轮完全相同（28 条），无新增 `SCRIPT ERROR` / `Parse Error`。

---

## 6. 未执行 / 已知限制

1. **无 CI**：本分支没有 GitHub Actions run。
2. 未在 Linux / macOS、其它 Godot 版本、其它分辨率或 DPI 缩放下复跑。
3. **暂停菜单、殖民地 HUD 仍是模板默认外观**（本轮只做入口）；暂停菜单的 3 个确认弹窗同样未套主题。审查报告 §6.2 列为下一步。
4. **未做本地化**：入口界面固定英文（`auto_translate_mode = DISABLED`），只为消除模板中文翻译与项目英文混排；正解是补项目自己的翻译资源，未在本轮做。
5. 版本号仍显示 `v0.0.0`：项目未设置 `application/config/version`，本轮未擅自定版本号。
6. 设置页 Video 的实际生效（分辨率/窗口模式落盘）未逐项验证，只验证了页签可打开与关闭。
7. 未验证「重启」暂停菜单按钮（Restart 流程）在本轮主题下的外观。

---

## 7. 证据文件

| 路径（`docs/technical/evidence/menu-branding/`） | 内容 |
|---|---|
| `LOCALIZATION_FIX_VERIFICATION.md` | **rev 2（当前）**：本地化恢复 + 副标题移除的实现与 69 项实测 |
| `TEMPLATE_AND_PLUGIN_AUDIT.md` | 模板/插件复用审查（含未接入原因与后续建议） |
| `gui/ui_flow_report.json` | 断言明细 + 截图清单 + HEAD（当前为 rev 2 的 69 项，`head=a94bafe`） |
| `gui/ui_flow.log` | 完整 stdout（含每次点击坐标与控件路径） |
| `gui/*.png` | 10 张截图（菜单 en/zh、设置、致谢、退出确认、殖民地、暂停、恢复、返回） |
| `plain_boot.log` | 无驱动启动日志（240 帧） |
| `regression_run.log` | 15 套逐项 PASS/FAIL + `REGRESSION_EXIT=0` |
| `regression/*.stdout.log`、`*.stderr.log`、`*.exit` | 每套独立输出与退出码 |
| `real_userdata_manifest_after.txt`、`real_userdata_manifest_before_i18n.txt`、`_after_i18n.txt` | 真实用户数据 87 文件 md5 清单 |
| `before_menu.log`、`before_menu.png` | 修改前的原始状态（模板默认风格）取证 |
