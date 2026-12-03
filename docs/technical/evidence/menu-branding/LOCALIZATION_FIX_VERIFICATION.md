# PR #27 审查修正：主菜单本地化与品牌文案

**状态：** 已修正 · 本地已验证（**不是** CI 结果）
**分支：** `feat/main-menu-branding`（沿用原分支，未另开 PR）
**基线：** `main` @ `f36328463d738338444c8afe85630232208ffde0`
**上一轮提交：** `ce90ee9`（代码）、`d3046c8`（证据）
**本轮代码提交 / 验证 HEAD：** `a94bafea590e7cb6c0170a9a6eb4f09bd14ae652`
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf` / Windows `10.0.26300` / 视口 1280×720 / `gl_compatibility`
**GitHub Actions：** 本分支无 workflow run，以下全部是本机真实运行结果，不能表述为 CI 通过。

---

## 1. 审查意见与处理

| # | 审查意见 | 处理 | 证据 |
|---|---|---|---|
| 1 | 恢复了 `auto_translate_mode = 2`，绕过项目已有自动翻译 | 删除全部 9 处禁用（主菜单 4 个按钮、退出确认 2 个按钮、设置窗口根节点、致谢窗口根节点、加载界面 `Control` 层）；新增项目自有翻译包并注册到 `project.godot`，英文/简体中文/繁体中文/法文四语齐全 | `gui/ui_flow_report.json` 第 19、22–26、29–31、35、39–41、45–46 项；截图 `menu_02_zh.png`、`menu_03_zh_settings.png`、`menu_04_zh_credits.png`、`menu_05_zh_exit.png` |
| 2 | 副标题 `Colony survival prototype · MVP-02C` 是内部研发阶段信息 | 删除该文案；`SubTitleLabel` 节点保留但 `visible = false`、`text = ""`，**没有**替换成任何新编的产品定位或世界观文案 | 第 10–12 项；`menu_01_en.png` / `menu_02_zh.png` |
| 附 | 不得修改 `addons/`、不得改存档/玩法/镜头、不得另开 PR | `git diff f363284 -- godot/addons` 为空；本轮改动只涉及菜单/主题/翻译资源；分支未变 | `git show --stat a94bafe` |

---

## 2. 改动清单（+41 / −16，9 个文件）

| 文件 | 改动 |
|---|---|
| `godot/localization/unbroken_frontier.csv`（新增） | 项目文案翻译源：`Unbroken Frontier`、`Enter Colony`、`Settings`、`Confirm`、`Exit Game?`、`Really exit the game?`，四语列 `en / zh_CN / zh_TW / fr` |
| `godot/localization/unbroken_frontier.csv.import`（新增） | Godot `csv_translation` 导入配置（与模板翻译包同一导入器、同一套参数） |
| `godot/project.godot` | `internationalization/locale/translations` 追加 4 个项目翻译资源（原 4 条模板条目保留不动） |
| `godot/resources/themes/ui_font.tres`（新增） | `SystemFont` 默认字体：`Microsoft YaHei UI / Microsoft YaHei / Noto Sans SC / Noto Sans CJK SC / PingFang SC / Hiragino Sans GB / Segoe UI / sans-serif`，`allow_system_fallback = true` |
| `godot/resources/themes/unbroken_frontier.tres` | `default_font = ui_font.tres`（新增 4 行） |
| `godot/scenes/menus/main_menu/main_menu.tscn` | 删除 6 处 `auto_translate_mode = 2`；`OptionsButton` 文案 `Options` → `Settings`；`SubTitleLabel` 隐藏并清空文案；`BrandAccentRule` 上移到标题下（`offset_top 58 → 20`） |
| `godot/scenes/windows/main_menu_options_window.tscn` | 删除根节点 `auto_translate_mode = 2` |
| `godot/scenes/windows/main_menu_credits_window.tscn` | 删除根节点 `auto_translate_mode = 2` |
| `godot/scenes/loading_screens/loading_screen.tscn` | 删除 `Control` 层 `auto_translate_mode = 2` |

模板继承结构未变：`main_menu.tscn` 仍是 `instance=ExtResource("1_base")`，节点名、`unique_name_in_owner`、信号连接全部沿用；设置/致谢窗口仍由 `popup_window_scene_container` 承载；加载界面仍继承 `maaacks_scene_loader` 的 `loading_screen`。

---

## 3. 本地化是怎么接回去的

1. **翻译源与模板保持一致。** 模板把 `menus_translations.csv` 交给 Godot 的 `csv_translation` 导入器，每个语言列生成一个 `.translation`。项目包用同一机制（`godot/localization/unbroken_frontier.csv`），因此不需要改 `addons/`，也不需要手写二进制翻译文件。
2. **仓库只跟踪 CSV 与 `.import`。** `godot/.gitignore` 已忽略 `*.translation`，模板的 `.translation` 同样未入库（`git ls-files` 可验）。首次打开工程时导入器会按 CSV 重新生成，`project.godot` 里登记的 `res://localization/unbroken_frontier.<locale>.translation` 因此与模板条目行为一致。
3. **键即源文案。** Godot 的控件自动翻译用控件文案本身作 key，所以 `Enter Colony` / `Settings` / `Confirm` 这类新文案直接作为键；`Credits` / `Exit` / `Back` / `Cancel` / `Loading...` 复用模板已有的键，不重复定义。
4. **标题按专有名词保留。** 项目没有既定的中文名，翻译包里把 `Unbroken Frontier` 在四种语言下都映射为同名，既覆盖了品牌字符串、又避免编造中文产品名（审查意见同时要求「不要自行编造产品定位文案」）。
5. **补齐 CJK 字体是一个前置条件。** 实测引擎默认字体 `ThemeDB.fallback_font` 的 `has_char("退") == false`：只恢复翻译、不补字体的话，简体中文会整片渲染成方块。这里用 `SystemFont`（按名字回退到系统已装字体，不往仓库塞 17 MB 的字体二进制）作为项目主题的 `default_font`，仅作用于挂了该主题的控件（菜单、弹窗、加载界面），游戏内 HUD 与其他界面不受影响。
6. **副标题直接移除。** 审查允许「暂时不显示副标题」；本轮选择隐藏而不是改写，避免在缺少正式产品定位的情况下自造 slogan。

---

## 4. 验证环境与命令

```
BIN = D:/工具/Godot_v4.7.2-stable_win64_console.exe
PROJ = E:/Unbroken-Frontier-ui/godot
APPDATA = E:/UF-iso/menu-i18n-final2        # 隔离 user://，真实用户数据零写入
```

GUI 入口流程（真实窗口、真实 `push_input` 鼠标事件、真实 Esc、真实场景切换；驱动器为临时 autoload `godot/verify_tmp/ui_flow.gd`，跑完已删除、`project.godot` 已还原）：

```
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --path . \
  --resolution 1280x720 --position 40,40
```

15 套回归（沿用 Issue #25 修好的退出码语义脚本，判定只看子进程退出码）：

```
PROJ=E:/Unbroken-Frontier-ui/godot \
OUT=E:/Unbroken-Frontier-ui/docs/technical/evidence/menu-branding/regression \
APPDATA=E:/UF-iso/menu-i18n-sweep \
bash docs/technical/evidence/issue-25/run_regression.sh
```

---

## 5. 结果明细（69/69）

### 5.1 翻译接线（第 3–6 项）

| 断言 | 结果 |
|---|---|
| `project.godot` 注册了 4 条项目翻译 | 4 / 8 条（其余 4 条是模板） |
| 已加载语言 | `["en", "fr", "zh_CN", "zh_TW"]` |
| 主菜单主题 | `res://resources/themes/unbroken_frontier.tres` |
| 主题默认字体可渲染 CJK | `Microsoft YaHei`，`has_char("殖") = true` |

### 5.2 品牌区（第 7–14 项）

标题 `Unbroken Frontier`（56 px，两种语言都不被翻译覆盖）；`SubTitleLabel` 节点仍在但 `visible = false`、`text` 为空、不含 `MVP`；琥珀强调线存在且颜色 `Color(0.878, 0.643, 0.345, 1)`。

### 5.3 菜单文案（第 15–27、47 项）

| 键 | en | zh_CN |
|---|---|---|
| `Enter Colony` | Enter Colony | 进入殖民地 |
| `Settings` | Settings | 设置 |
| `Credits` | Credits | 致谢 |
| `Exit` | Exit | 退出 |
| `Unbroken Frontier` | Unbroken Frontier | Unbroken Frontier |

四个按钮的 `auto_translate_mode` 均不再是 `DISABLED`。

### 5.4 设置 / 致谢 / 退出确认 / 加载界面（第 28–46 项）

| 断言 | 结果 |
|---|---|
| 设置窗口打开、关闭 | 通过；根节点 `auto_translate_mode = 0`（继承） |
| 设置窗口关闭按钮 | `Back` → 返回 |
| 设置页签（模板翻译） | 5 / 5 已翻译（控制 / 输入 / 音频 / 视频 / 游戏） |
| 致谢窗口关闭按钮 | `Back` → 返回 |
| 退出确认 `Cancel` / `Confirm` | 取消 / 确认 |
| 退出确认标题 | `Exit Game?` → 退出游戏？ |
| 加载界面 | zh_CN：`Loading...` → 加载中...；切回 en：恢复 `Loading...`；实机截图 `gui/loading_zh_CN.png` / `gui/loading_en.png`（`gui/loading_shot.log`） |

### 5.5 进入殖民地 / 暂停 / 恢复 / 返回主菜单（第 48–68 项）

| 断言 | 结果 |
|---|---|
| 从主菜单进入殖民地 | `ColonyWorld` 加载成功 |
| 相机 / 殖民者 / ChunkStreamer / 迷雾 | `Camera2D` 就绪；殖民者 2 名；`ChunkStreamer` 存在；迷雾 `vision_radius 8`、已探索 314 格 |
| 模拟推进 | `0.739 → 1.056` |
| Esc 打开暂停 | 暂停菜单可见且居中：位置 `(512, 204)`、尺寸 `256×312` |
| 暂停冻结 | `simulation_time` `1.064 → 1.064`，`get_tree().paused == true` |
| 恢复 | 解除暂停，`1.108 → 1.503` |
| 返回主菜单 | 暂停菜单「Main Menu」→ 确认 → 主菜单恢复，标题仍为 `Unbroken Frontier` |

### 5.6 15 套回归

`REGRESSION_EXIT=0`，15/15 `exit=0`，819 条断言 0 失败（`regression/` 下每套独立的 `.stdout.log` / `.stderr.log` / `.exit`）。

---

## 6. 数据安全

| 项 | 结果 |
|---|---|
| 真实用户数据（`%APPDATA%/Godot/app_userdata/Unbroken Frontier`） | 运行前后各 87 个文件，md5 清单**逐行相同**（`496947302212c81dbad8a0097f83e079`） |
| `saves/default/world.json` | `c69b5c6e…`（440452 B）**未变** |
| GUI 与回归的 `user://` | 分别指向 `E:/UF-iso/menu-i18n-final2`、`E:/UF-iso/menu-i18n-sweep` |
| 清单 | `real_userdata_manifest_before_i18n.txt` / `real_userdata_manifest_after_i18n.txt` |

上一轮报告里 `dialogue_manager_user_config.json` 的 mtime 变化，本轮没有复现（本轮首次导入已用隔离 `APPDATA`）。

---

## 7. 错误与警告：新增 vs 既有

`gui/ui_flow.log` 本次运行的全部告警，与上一轮（`ce90ee9`）逐条一致，**没有新增**：

| 告警/错误 | 是否新增 | 说明 |
|---|---|---|
| `This control can grab focus only when screen reader is active`（`scenes/credits/scrollable_credits.gd:15`） | 否 | 既有的无障碍提示，模板/项目自写脚本在非读屏环境抓焦点 |
| `Adding 'MainMenuConfirmation' as child to 'PauseMenu' will make owner inconsistent` | 否 | 模板暂停菜单创建确认弹窗的既有告警 |
| `Capture not registered: 'beehave'`（退出时） | 否 | Beehave 插件调试器在退出时的既有提示 |
| `2 ObjectDB instances were leaked at exit` | 否 | 与上一轮完全相同的退出统计 |
| `power_grid.gd` 找不到 `BuildingTypes.power_*` 的解析错误 | 否（且本轮 GUI 运行未出现） | 既有缺陷，只在编辑器全量导入时打印，与本轮改动无关 |

本次为消除驱动器自身引入的干扰，加载界面实例以 `PROCESS_MODE_DISABLED` 挂载后检查（否则 `SceneLoader` 会打印一条 `scene path is empty`，那是测试脚手架造成的，不属于产品行为）。

---

## 8. 未执行 / 已知限制

1. **致谢正文仍是英文。** `scrollable_credits` 的正文是项目自写的授权说明，翻译它等于重做一份内容文档，本轮只保证菜单chrome（标题栏、返回按钮）本地化。
2. **设置页里的输入动作名仍是英文**（`Move Forward`、`Jump`…）。这些来自 InputMap 的 action 名，属于输入映射而非菜单文案，模板也未提供对应键。
3. **暂停菜单没有套项目主题**（模板默认外观）。上一轮审查报告已把它列为后续建议，本轮不扩大范围。
4. **`SystemFont` 依赖操作系统已安装字体。** 本机解析到 `Microsoft YaHei`；若目标机器没有任何列出的字体，会回退到引擎默认字体（中文将无字形）。要彻底消除这个依赖，需要把 CJK 字体作为二进制资产入库（约 17 MB），属于产品决策。
5. **`.translation` 不入库。** 与模板一致：首次打开工程时由 CSV 导入生成；纯运行时（未导入）环境中，模板与项目翻译资源都不可用，这是既有工程约定。
6. 本轮没有新增自动化测试套件，GUI 断言由临时驱动器完成（同上轮做法）；未跑 CI。

---

## 9. 证据清单（`docs/technical/evidence/menu-branding/`）

| 文件 | 内容 |
|---|---|
| `gui/ui_flow_report.json` | 69 项断言明细 + `head=a94bafea590e7cb6c0170a9a6eb4f09bd14ae652` + 引擎/系统语言 |
| `gui/ui_flow.log` | 本次真实运行完整输出（含 §7 的告警） |
| `gui/menu_01_en.png` / `menu_02_zh.png` | 主菜单英文 / 简体中文实机截图 |
| `gui/menu_03_zh_settings.png` / `menu_04_zh_credits.png` | 设置（页签+返回）/ 致谢在 zh_CN 下 |
| `gui/menu_05_zh_exit.png` | 退出确认在 zh_CN 下（退出游戏？/ 确实要退出游戏吗？/ 取消 / 确认） |
| `gui/colony_01_en.png` / `colony_02_resumed_en.png` | 进入殖民地 / 恢复后 |
| `gui/loading_zh_CN.png` / `loading_en.png` + `loading_shot.log` | 加载界面在 zh_CN / en 下的实机截图（模板 `Loading...` 键走翻译） |
| `gui/pause_01_en.png` / `pause_02_main_menu_confirm.png` | 暂停（居中）/ 返回主菜单确认 |
| `gui/menu_06_returned_en.png` | 回到主菜单 |
| `regression_run.log` + `regression/` | 15 套回归汇总与每套独立 stdout/stderr/exit |
| `real_userdata_manifest_before_i18n.txt` / `_after_i18n.txt` | 真实用户数据前后指纹 |
| `before_menu.png` | 上一轮之前（模板默认风格）的对照截图 |
