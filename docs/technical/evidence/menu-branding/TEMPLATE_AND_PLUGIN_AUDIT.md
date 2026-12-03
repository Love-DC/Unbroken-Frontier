# 模板与插件复用审查（Maaack Game Template + 已装插件）

**审查对象：** `Love-DC/Unbroken-Frontier` @ `f363284`（`main`）
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf` / Windows `10.0.26300`
**方法：** 读代码 + 跑游戏实测。判断「是否被实际调用」只认三条证据之一：场景里的节点/资源引用、`*.gd` 里的符号引用、运行时日志与截图。仅 `plugin.cfg` 存在或 `[editor_plugins]` 列出，一律记为「已启用但未接入」。

---

## 1. 结论

1. 模板的**结构性能力已经用上了**：主菜单、设置、暂停、确认弹窗、场景加载、致谢滚动、输入重映射、键盘导航，都是模板的类与场景，项目只做继承/复制后的小改。没有发现需要「重写」的部分。
2. 「F5 后还是模板默认风格」的真正原因**不是模板限制**，而是项目从未提供主题：`project.godot` 没有 `gui/theme/custom`，主菜单没有 `theme`，`BackgroundTextureRect` 为空，标题用 48 px 默认字体，按钮只有 128 px 宽。模板把这些都留成了可配置槽位。
3. 8 个插件里**只有 Maaack Scene Loader 被真正调用**；VortarisECS 通过 `ECSWorld` 外观接线但还没有承载玩法；其余 6 个（Beehave / GLoot / Phantom Camera / Dialogue Manager / Music Controller / UI Sound Controller）处于「已安装、多数已启用、零调用」状态。
4. 音频两个插件空转的原因是**项目里没有任何音频资源**（`*.ogg` / `*.wav` / `*.mp3` 计数为 0），不是接线错误。
5. 本轮只做入口视觉与文案的项目化，没有新增插件调用，也没有删除任何模板/插件资源。

---

## 2. 模板审查

### 2.1 主菜单

| 项 | 事实 |
|---|---|
| 项目场景 | `godot/scenes/menus/main_menu/main_menu.tscn`，`instance=` 继承 `addons/maaacks_game_template/base/nodes/menus/main_menu/main_menu.tscn` |
| 继承来的脚本 | `MainMenu`（`main_menu.gd`）：按钮回调、`_open_sub_menu()`、退出确认、`load_game_scene()` 优先走 `SceneLoader` |
| 继承来的节点 | `BackgroundMusicPlayer`、`BackgroundTextureRect`、`MenuContainer`（Title/SubTitle/MenuButtons）、`VersionMargin`、`ExitConfirmation`、`CaptureFocus`、`ConfigNameLabel`、`ConfigVersionLabel` |
| 项目已改 | `game_scene_path` → 殖民地场景；`NewGameButton.text` → "Enter Colony"；`SubTitleLabel.visible = false` |
| 可直接复用但此前未接入 | ① `SubTitleLabel` 槽位；② `BackgroundTextureRect` 背景槽位（一直是空纹理，所以只剩纯色）；③ `signal_game_start` / `signal_game_exit` 事件钩子；④ `ending_scene_path` 结尾场景槽位（空） |
| 本轮接入 | ①②（项目副标题 + 主题背景），未改任何节点名、信号或回调 |

### 2.2 设置菜单

| 项 | 事实 |
|---|---|
| 项目场景 | `godot/scenes/menus/options_menu/master_options_menu_with_tabs.tscn`，继承模板 `base/nodes/menus/options_menu/...`；5 个页签：Controls / Inputs / Audio / Video / Game |
| 脚本 | 继承 `paginated_tab_container.gd`，依赖模板 `AppSettings` 读取动作列表 |
| 子页 | `scenes/menus/options_menu/{audio,game,input,video}/*` 均为模板示例场景的副本（`clean_copy_examples` 产物），再继承模板基场景 |
| 运行时实测 | 5 个页签可切换，键位重映射页列出动作与键位（`push_input` 点击可聚焦输入框），Reset/Back 可用 |
| 项目已改 | Game 页在 PR #24 中被清空为扩展点（模板原页需要 demo 专用 `GameState`），见 `game_options_menu.gd` 注释 |
| 可直接复用但尚未接入 | Video 页的窗口模式/分辨率选项（模板已实现，未验证到本项目分辨率策略）；输入灵敏度页（`show_input_sensitivity` 开关） |
| 缺陷（既有） | 未套主题时整页透明，主菜单标题会透出来；本轮通过给窗口加主题解决 |

### 2.3 暂停菜单

| 项 | 事实 |
|---|---|
| 项目场景 | `godot/scenes/windows/pause_menu.tscn`，继承模板 `popup_window_panel.tscn` |
| 打开方式 | 模板 `pause_menu_controller.gd` 监听 `ui_cancel`，实例化后挂到当前场景 |
| 按钮 | Resume / Restart / Options / Main Menu / Exit Game，三个确认弹窗（重启、回主菜单、退出） |
| 项目已改 | 标题 "Paused"、隐藏 Body、`main_menu_scene_path` 走 ProjectSettings、`_popup_open_coroutine()` 等一帧后重新居中（PR #24 D1 修复） |
| 实测 | Esc 打开、树暂停、世界时间冻结、Resume 恢复、Main Menu → 确认 → 回到主菜单，全部通过 |
| 可直接复用但尚未接入 | `pauses_game`、`makes_mouse_visible`、`exclusive` 都已在用；未用的是模板的「Restart」确认链路（按钮在，未单独验证重启后的世界状态） |
| 未做 | 暂停菜单仍使用模板默认外观与模板中文翻译（本轮范围外，见 §7） |

### 2.4 场景切换与加载界面

| 项 | 事实 |
|---|---|
| 加载器 | `SceneLoader` autoload（`maaacks_scene_loader`），`loading_scene_path = res://scenes/loading_screens/loading_screen.tscn` |
| 项目场景 | `loading_screen.tscn` 继承模板 `LoadingScreen`（`CanvasLayer`），项目脚本只有 `extends LoadingScreen` 一行 |
| 调用点 | 主菜单 `load_game_scene()`；暂停菜单 `_load_scene()`（回主菜单）；两者都先取 `get_tree().root.get_node_or_null("SceneLoader")` |
| 实测 | 点击 Enter Colony 后 `current_scene` 先变 `LoadingScreen` 再变 `ColonyWorld`，日志可见线程加载与进度条更新 |
| 可直接复用但尚未接入 | `loading_screen_with_shader_caching.tscn`（着色器预编译版）、`level_loading_screen.tscn`（分段加载）、`LoadingScreen` 的卡顿提示与错误弹窗 |
| 本轮接入 | 给 `Control` 层加项目主题、项目背景与英文进度文案（此前是灰底 "加载中..."） |

### 2.5 音频控制

| 项 | 事实 |
|---|---|
| 总线 | `default_bus_layout.tres`：Master / Music / SFX |
| 插件 | `MusicController` autoload（`maaacks_music_controller`） |
| 调用 | 主菜单 `BackgroundMusicPlayer`（`AudioStreamPlayer`，`autoplay = true`，`bus = Music`），但 `stream` 为空 |
| 资源 | 全项目 `*.ogg` / `*.wav` / `*.mp3` = **0** |
| 结论 | 接线存在、静默运行。`MusicController` 的跨场景续播/淡入淡出能力完全没有被使用，因为没有任何曲目可播 |

### 2.6 UI 音效

| 项 | 事实 |
|---|---|
| 插件 | `UISoundController` autoload（`maaacks_ui_sound_controller`），`persistent = true`，默认扫描整棵树 |
| 配置 | Button / TabBar / Slider / LineEdit / ItemList 的 15 个 `AudioStream` 槽位全为空 |
| 结论 | 启用但零效果。补资源即可生效，无需改代码；当前不应假装「已接入」 |

### 2.7 输入与通用 UI

| 项 | 事实 |
|---|---|
| 输入动作 | `project.godot` 定义 `ui_accept/ui_cancel/ui_page_*` 覆盖 + `move_forward/backward/left/right/jump/interact`（键鼠 + 手柄） |
| 模板输入 UI | 设置里的 Controls 页直接读 `AppSettings.get_action_names()` 生成重映射表；实测可列出 `Move Forward → W` 等 6 个动作 |
| 键盘导航 | 主菜单 `MenuButtonsBoxContainer` 挂模板 `capture_focus.gd`；`_input` 里 `ui_accept` 在无焦点时给第一个按钮聚焦 |
| 通用 UI | `PopupWindowPanel` / `WindowPanel` / `ConfirmationPopupWindowPanel` / `popup_parent.tscn`（把弹窗重挂到 CanvasLayer） |
| 注意 | 弹窗一旦被重挂到 CanvasLayer 就**不再继承**上层 Control 的主题——这是设置/致谢/确认弹窗此前透明且字体默认的原因，本轮在每个弹窗根节点单独挂主题 |

---

## 3. 插件审查

判定口径：**已安装** = `addons/<name>` 存在；**已启用** = 在 `project.godot [editor_plugins] enabled` 中；**已调用** = 游戏代码/场景里能在运行时触达。

| 插件 | 已安装 | 已启用 | 游戏代码实际调用 | 重复实现 | 当前是否需要 | 建议 |
|---|---|---|---|---|---|---|
| VortarisECS | 是（GDExtension + Win/Linux/macOS 二进制） | 是 | 经 `ECSWorld` → `VECSBackend`（`Engine.get_singleton("VECS")`）间接使用；`uf/ecs/backend="vecs"` | 无（`native_backend.gd` 是显式降级实现，不算重复） | 计划中：玩法系统目前是占位类 | 保持接线，不新增调用；等玩法人流真的走 ECS 时再扩展 |
| Beehave | 是 | 是（`BeehaveGlobalMetrics` / `BeehaveGlobalDebugger` autoload 常驻） | 无。`systems/colonist/ai_system.gd` 是 `INTERFACE_VERSION` 占位 | 是（`colonist.gd` 里的手写状态机承担了 AI） | 否 | 等需要「选择/顺序/装饰」组合行为时再接入；接入时把 `ai_system.gd` 变成树宿主 |
| GLoot | 是 | **否**（不在 enabled 列表） | 无 | 无（尚无物品系统） | 否 | 保持禁用。做库存 MVP 时再启用，避免与自建 item/stack 结构重复 |
| Phantom Camera | 是 | 是（`PhantomCameraManager` autoload） | 无。殖民地用普通 `Camera2D` + Issue #25 自写自由镜头 | 是（自由镜头平移/缩放/跟随由 `colony_exploration.gd` 实现） | 否 | 暂不接入。若将来要「镜头区域/跟随目标/转场」，再用它替换自写镜头状态，二者不要并存 |
| Dialogue Manager | 是 | 是（`DialogueManager` autoload） | 无。项目里 `.dialogue` 文件数 = 0 | 无 | 否 | 叙事 MVP 时再启用；先有对话内容再谈 UI |
| Maaack Scene Loader | 是 | 是（`SceneLoader` autoload） | **是**：主菜单进入殖民地、暂停菜单回主菜单、加载界面 | 无 | 是 | 维持现状；可选启用 shader caching 版加载界面 |
| Maaack Music Controller | 是 | 是（`MusicController` autoload） | 无（无曲目、无调用） | 无 | 否（缺资源） | 有第一首 BGM 时接：`MusicController` 管跨场景，主菜单的 `BackgroundMusicPlayer` 交给它接管 |
| Maaack UI Sound Controller | 是 | 是（`UISoundController` autoload） | 无（15 个音效槽位全空） | 无 | 否（缺资源） | 有 3 个按钮音（hover/focus/press）时填 autoload 上的槽位即可，无需改代码 |
| Plugin Updater（附带） | 是 | 是 | 无（编辑器工具） | — | 维护用 | 保持启用，用于模板/插件升级 |
| Clean Copy Examples（附带） | 是（非 plugin.cfg 插件） | 配置在 `[clean_copy_examples]` | 无（编辑器工具） | — | 维护用 | 升级模板示例时使用 |

### 3.1 逐项补充

**VortarisECS**
- `addons/vortarisecs/vortarisecs.gdextension` 声明 `compatibility_minimum = "4.7"`，Windows 调试/发布 DLL 均在仓库内，`[vortarisecs] world created` 在每次启动日志里出现，说明扩展确实加载。
- `scripts/ecs/ecs_world.gd` 是唯一门面；`vecs_backend.gd` 对未验证 API 一律 `has_method()` 守卫并降级到 `native_backend.gd`。
- 现存调用方：`scripts/world/test_save_roundtrip.gd` 与各 dev 驱动；玩法系统（`systems/*`）仍是占位。
- 存档里已写入 `ecs_backend` 与 `ecs_snapshot`（当前为空对象）。**接入 ECS 会改变存档内容**，属于独立的 MVP 工作，不应混在界面任务里。

**Beehave**
- 两个 autoload 常驻会占用极小的启动开销，但没有树在跑。
- 若接入：把 `AISystem` 换成持有 `BeehaveTree` 的节点宿主，行为树资源放 `systems/colonist/`，不要与 `colonist.gd` 的现有状态并存。

**GLoot**
- 未启用，因此不占启动开销；仓库保留满足「不删除插件资源」的要求。

**Phantom Camera**
- 与 Issue #25 的自由镜头是**能力重叠**：PhantomCamera2D 的 `follow`/`limit`/`tween` 正好覆盖「跟随/边界/转场」，但当前的自由镜头已经通过 57 项 GUI 断言并与存档、流送解耦。贸然替换会牵动镜头 API、测试与 HUD。
- 建议：等确实需要「多镜头、过场、镜头区域」时再评估，届时保留 `pan_camera/zoom_camera/focus_selected` 三个公开入口，内部换实现，测试不必重写。

**Dialogue Manager / Music / UI Sound**
- 三者都是「资源驱动」：没有内容就没有行为。代码侧已就位（autoload），接入成本近似为 0，但当前没有资源，强行接入只会引入空转。

---

## 4. 重复实现清单

| 能力 | 项目自写 | 插件/模板已有 | 处理 |
|---|---|---|---|
| 主菜单/设置/暂停/确认弹窗 | 无（仅继承与小改） | Maaack Game Template | 复用 |
| 场景切换 + 加载界面 | 无 | Maaack Scene Loader | 复用 |
| 输入重映射 UI | 无 | 模板 InputOptionsMenu + `AppSettings` | 复用 |
| 镜头平移/缩放/跟随 | `colony_exploration.gd`（Issue #25） | Phantom Camera | 并存，暂不合并（见 §3.1） |
| 殖民者 AI | `colonist.gd` 手写状态机 | Beehave | 并存，待 AI 复杂化再迁移 |
| 物品/库存 | 无 | GLoot | 尚无需求，保持禁用 |
| ECS 后端 | `native_backend.gd` 降级实现 | VortarisECS | 显式降级路径，保留 |
| 音频播放 | 主菜单 `BackgroundMusicPlayer`（空流） | Music Controller | 有曲目后交给 MusicController |

---

## 5. 为什么现在不接入其余插件

1. **没有内容驱动**：音乐/音效/对话/库存四个插件都缺资源或玩法入口，接入后只有空转，无法验证收益。
2. **会改存档或玩法契约**：VECS 全面接管会改 `ecs_snapshot`；Phantom Camera 接管会改镜头状态机；两者都应作为独立 PR，附回归与存档兼容说明。
3. **本轮约束**：任务要求「不要为了使用插件而强行接入暂时不需要的功能」「不要为了代码整洁重写已有功能」，因此只做入口视觉与文案。

---

## 6. 后续建议（按性价比排序）

1. **BGM + 3 个 UI 音效**（成本最低）：补资源 → 主菜单交给 `MusicController` → `UISoundController` 填按钮槽位。两个 autoload 已就位。
2. **暂停菜单套同一主题**：与主菜单同源，1 个场景加 `theme`，需同时给 3 个确认弹窗挂主题（否则重挂 CanvasLayer 后又变默认样式）。
3. **加载界面用 shader caching 版**：进入殖民地前的首帧抖动可减少。
4. **对话/库存**：等对应 MVP 有内容再说，避免与自建数据结构重叠。
5. **ECS 迁移**：单独立项，先补 `ecs_snapshot` 的读写与回滚测试。
6. **项目本地化**：已在审查修正中完成 —— 移除全部 `auto_translate_mode = DISABLED`，新增项目翻译包 `godot/localization/unbroken_frontier.csv`（en / zh_CN / zh_TW / fr）并注册到 `project.godot`，同时给项目主题补了 CJK 可用的 `SystemFont`。做法与实测见 `LOCALIZATION_FIX_VERIFICATION.md`。

---

## 7. 本轮的边界与已知取舍

- **只做入口**：主菜单、设置窗口、致谢窗口、退出确认、加载界面。暂停菜单与殖民地 HUD 仍是默认外观，明确留给下一步。
- **文案语言**：~~入口界面固定英文~~ → 审查修正后入口界面恢复模板的多语言机制：菜单按钮、退出确认、设置/致谢窗口、加载界面都走自动翻译，项目文案由 `godot/localization/unbroken_frontier.csv` 提供（en / zh_CN / zh_TW / fr）。游戏内 HUD 与致谢正文仍是英文（未在翻译包范围内），见 `LOCALIZATION_FIX_VERIFICATION.md` §8。
- **视觉**：没有画新美术。背景是一张可替换的渐变（`resources/themes/backdrop_gradient.tres`），主菜单仍保留模板的 `BackgroundTextureRect` 作为将来 key art 的唯一落点。
- **未改动**：`addons/` 下任何文件、存档格式、殖民地/镜头/生态/雾/流送代码。`project.godot` 的唯一持久改动是追加 4 条项目翻译资源（临时验证 autoload 已还原）。
