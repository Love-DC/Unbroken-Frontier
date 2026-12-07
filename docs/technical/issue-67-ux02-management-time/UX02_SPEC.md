# UX-02：常驻管理入口、殖民者选择条与时间控制（Draft）

**状态：** GPT 技术/交互提案，等待独立审查；不代表用户已逐项确认布局或速度数值。  
**追踪：** [Issue #67](https://github.com/Love-DC/Unbroken-Frontier/issues/67) · [总体验 Issue #62](https://github.com/Love-DC/Unbroken-Frontier/issues/62)  
**代码基线：** `main @ 05dea2d84c12a0e0fae948f6c7d31b323dd3e4c7`  
**前置：** PR #65 已合并；Issue #50 的实现/测试在 Draft PR #66，运行验收尚未完成。

---

## 1. 目标与边界

UX-01 已解决“点中什么、对象是什么、右键能做什么”的基础操作。UX-02 只解决下一层问题：**玩家如何随时找到主要管理入口、选择殖民者，以及控制模拟暂停/速度。**

优先复用现有功能，不新增工作调度、研究规则或存档系统。具体按钮布局和倍速档位均为提案。

## 2. 当前 main 的真实实现

| 领域 | 已有实现 | 真实缺口 |
|---|---|---|
| Player HUD | 顶部殖民地/研究摘要、殖民者卡片、施工信息、InspectPanel、上下文菜单、帮助 | 没有常驻主管理工具栏 |
| 建造 | `ArchitectMode`、分类菜单、预览和放置合法性；`toggle_architect()` | 正式入口主要是 B，没有始终可见按钮 |
| 殖民者/工作 | `toggle_roster()` 的 P 面板；显示殖民者、活动、共享工作身份与优先级；支持名册内选择和批量身份分配 | 没有常驻殖民者选择条；P 入口不易发现 |
| 研究 | `research_summary()` 提供已解锁、当前可研究项和进度；顶部摘要展示当前信息；完成的研究台右键菜单可开始下一个研究，R 是快捷键 | 没有独立研究管理面板；不能把“入口缺失”误写成“研究系统缺失” |
| 暂停 | `SimulationClock.set_paused()` / `ColonyExploration.set_simulation_paused()` 已存在；Esc 暂停菜单通过 `SceneTree.paused` 整体暂停 | 没有游戏内常驻时间控制；两条暂停路径目前没有统一的玩家控制 UI |
| 倍速 | `simulation_scale` 在控制器中默认 1.0，`_advance_simulation()` 把缩放后的 delta 交给同一个 SimulationClock | 只由 `--uf-sim-scale` 捕获/测试参数设置；没有玩家 API、档位或按钮 |
| 输入 | `project.godot` 有模板 InputMap 和通用重绑定页面 | 正式玩法大量在 `_input()` / `_unhandled_input()` 中直接比较 keycode；镜头也直接轮询物理键位，重绑定不一定作用于实际玩法 |

### 重要工程事实

- SimulationClock 是唯一模拟时间源。殖民者移动、工作、进食/休息和生态推进使用同一个 `simulation_delta`。
- `set_simulation_paused(true)` 会令该帧模拟 delta 为 0；控制器和 HUD 仍继续处理帧，因此适合游戏内暂停按钮。
- Esc 暂停菜单的 `pauses_game = true` 会暂停整个 SceneTree；菜单自身使用 Always process。它应该继续作为系统暂停菜单，不应被游戏内倍速按钮替代。
- `world_time` 当前是累计模拟秒数，不是已定义的日历/昼夜 UI。UX-02 不应凭空添加日期、时钟或昼夜周期。
- 名册已具备状态和共享工作身份的权威数据；新选择条应消费现有 `colonist_ids()` / `work_report()`，不另存一份殖民者状态。
- 研究当前通过已完成研究台的上下文动作开始；本阶段不得将研究面板变成一套新的研究选择/排队规则。

## 3. 建议的玩家界面

### 3.1 常驻管理入口

建议在正式 HUD 增加一条紧凑工具栏，至少提供：

- **Build**：打开/关闭现有 Architect 面板；
- **Colonists / Work**：打开/关闭现有名册；
- **Research**：显示当前研究概览与可用研究状态；
- **Time**：暂停/恢复和速度档位。

按钮只负责打开现有界面或调用现有控制器接口，不把业务逻辑复制到 HUD。不要为了未来功能显示 Schedule、Animals、World 等空壳按钮。

**Research 的建议范围：** 现有顶部研究摘要可作为入口的数据来源。若单独研究面板只是重复一行文字，就不要增加；只有当它能清楚呈现当前进度、已解锁和待研究状态时才独立成面板。开始研究仍发生在已完成研究台的上下文命令，不新增研究目标选择系统。

工具栏的最终屏幕位置不在本稿锁定。实现规格应提出一个紧凑方案，并同时检查 1280×720 与 900×600，避免遮挡世界、检查卡片、施工信息和上下文提示。

### 3.2 殖民者选择条

增加一条轻量的常驻殖民者条：

- 每个当前殖民者一项，显示短名称/身份标记和简短活动状态；
- 明确标记当前选中者；
- 点击只调用现有选择接口；**选择不得自动移动自由镜头**；
- 保留 F 的一次性聚焦行为，不将选择条变成持续跟随；
- 活动状态来自 `work_report()` / `PlayerText.job_label()`，食物与精力仍来自现有权威行；
- 殖民者数量增长时允许滚动/裁切，不为当前两个初始殖民者硬编码两个按钮；
- 选择条不提供新的工作身份编辑能力，编辑仍进入现有 Colonists/Work 面板。

### 3.3 时间控制

建议的最小 UI：

- Pause / Resume；
- 当前速度档位；
- 倍速档位按钮或循环按钮。

**候选档位提案：** Pause、1x、2x、3x。它们是保守的初始候选，不是用户已确认数值；应先用现有模拟系统做性能与行为测试，再锁定。

实现边界：

1. 控制器公开有限档位接口（例如 `set_simulation_speed()`），拒绝任意负值、零倍速和无上限浮点输入；不把测试用命令行 scale 暴露给玩家。
2. 速度缩放继续在单一模拟 delta 路径应用；不修改 `Engine.time_scale`，不增加第二个时钟。
3. 游戏内 Pause 按钮调用现有 `set_simulation_paused()`，不暂停整个 SceneTree；确保 HUD 仍能显示 Resume 并响应按钮。
4. Esc 仍打开系统暂停菜单，保留当前整体暂停语义。
5. 新世界、成功读档和成功切换存档槽后，**玩家速度选择**都回到 1x；速度选择属于玩家运行时 UI 状态，不写入世界存档。
6. 成功载入另一世界后，SimulationClock 的游戏内暂停标志必须回到运行态；暂停不写入世界存档。这里不覆盖 Esc 菜单的 SceneTree 整体暂停：系统菜单关闭后仍按原有逻辑恢复游戏。当前 `start_new_world()` 已调用 clock.reset()；当前 `load_slot()` / `_switch_slot_and_save()` 会恢复 world_time，但没有自行清除 clock.paused。UX-02 实现必须只在目标世界成功 adoption 后重置**玩家暂停状态与玩家速度**；失败读档/切槽不得改变当前世界的暂停与速度。
7. 当前控制器的 `simulation_scale` 和 `--uf-sim-scale` 是**仅供自动化/截图流程使用的 capture multiplier**，不是玩家速度，也不能直接改作玩家速度状态。现有 `rest_loop` GUI 捕获会显式设置它来压缩长周期；若在读档/切槽时重置这个字段，会改变测试场景的时间行为。UX-02B 应新增独立的玩家速度状态/API（例如 `simulation_speed` / `set_simulation_speed()`），玩家速度在世界 adoption 时回到 1x；capture multiplier 继续独立应用于单一模拟 delta 路径，且不暴露给玩家、不写入存档。
8. 本阶段不显示“第几天/几点/昼夜”这样的新世界时间信息。

快捷键（例如 Space 暂停）暂为提案。必须先核对 `ui_accept` 等现有按键冲突，并确保只在正常游戏输入上下文生效；按钮是不可缺少的操作入口。

## 4. 输入映射统一

复用 Godot InputMap 和项目已有 Options 重绑定页面，不另造一套设置框架。

需要迁移到 InputMap 的玩家操作至少包括：

- 镜头平移；
- Architect 开关、拆除、研究台开始研究；
- Colonists/Work 面板开关；
- 殖民者聚焦；
- 搬运/施工开关；
- 保存/读取、丢弃携带物；
- 工作优先级快捷键及 Shift 修饰语；
- 帮助/引导入口；
- 新增的暂停控制。

要求：

- 玩家行为由 action 驱动，不再在运行代码中只写死一个物理 keycode；
- 默认绑定保持当前已形成的操作习惯，除非发现明确冲突；
- 帮助提示与按钮快捷键标签从同一 action 读取，不重复维护一份文本映射；
- 更改绑定后新键生效、旧键不再触发同一行为；
- Context Menu、Architect、Roster、Rename、Help 等输入所有权仍按各自模态规则隔离；快捷键不能穿透打开的面板误触发世界命令。

## 5. 明确不做

- 不重做整个 HUD，不新增全局 UI 框架；
- 不修改殖民者工作调度、共享身份、研究解锁、建造、寻路或命令语义；
- 不添加世界框选、多选和 Shift 命令队列（属于 UX-03）；
- 不添加 Schedule、Animals 或其他尚未实现的管理系统；
- 不将模拟速度写进世界存档；
- 不使用 Engine.time_scale 或离线模拟；
- 不因倍速测试未发现问题而预先引入复杂子步进框架。

## 6. 验收要求

### 管理入口与选择条

- Build、Colonists/Work 的常驻按钮能打开/关闭既有面板，功能结果与 B/P 完全一致。
- Research 信息来自同一个 `research_summary()`，不显示过期或伪造状态。
- 选择条能显示当前殖民者和真实活动状态；点击切换选择；镜头位置保持不变。
- 1280×720 与 900×600 不发生关键面板互相覆盖；英文和简体中文文本不溢出。
- 按钮左键操作不穿透到世界，不触发选择、移动、缩放或其他快捷命令。

### 时间控制

- Pause 后连续多帧：`world_time`、殖民者位置、工作进度、食物/精力和生态状态不推进。
- 暂停时 UI 仍能操作 Resume；恢复后按当前档位继续推进。
- 1x/2x/3x 的模拟时间、移动距离、工作进度和需求变化符合倍率关系（允许帧量化容差）；不得重复提交一个工作周期。
- 高倍率下路径移动不跳过路径节点、不穿越阻挡；生态更新不漏算资源变化。
- 保存/读档恢复世界时间和世界状态，但玩家速度回到 1x；成功载入/切换世界后游戏内 Clock 不保持前一世界的 paused 标志。
- 测试/截图使用的 `--uf-sim-scale` capture multiplier 与玩家速度状态相互独立；存档/读档/切槽不会意外清除 capture 测试倍率。
- 在 Clock Pause 状态下切换存档，载入成功后恢复模拟运行；Esc 菜单暂停时游戏整体停止，返回后保留载入后的速度档（1x）且仍遵守系统菜单的 SceneTree 恢复流程，不与游戏内 Pause 混淆。

### InputMap

- 对至少一个镜头动作、一个面板动作、一个工作动作和暂停动作执行实际重绑定测试；
- 修改后的输入进入真实游戏输入路径；旧键失效；
- 模态面板打开时无底层玩法动作泄漏。

### 证据

- Godot 4.7.2；
- 真实正式场景 GUI，至少 1280×720，另测 900×600；
- en 与 zh_CN；
- 独立 APPDATA / 存档目录；
- 精确 tested HEAD、命令、日志、退出码、关键状态截图；
- 既有 HUD、工作、研究、暂停、存档和镜头回归。

## 7.1 现有代码落点与测试复用

以下是根据当前 main 源码确认的最小实现落点，避免另建管理层：

| 变更 | 应复用的代码 | 不应新增的重复状态 |
|---|---|---|
| 管理工具栏 | `PlayerHUD._ready()` 中现有程序化控件创建；`ColonyExploration.toggle_architect()`；`PlayerHUD.toggle_roster()` | 不复制 ArchitectMode 或 WorkSettings 逻辑 |
| 殖民者条 | `colonist_ids()`、`selected_colonist_id()`、`selected_colonist_index()`、`select_colonist()`、`work_report()` | 不在 HUD 保存第二份选择/活动状态；选择不改变 Camera2D |
| Research 信息 | `research_summary()`、`PlayerText.research_line()`、已有研究台上下文动作 | 不增加研究树、科技目标选择或队列 |
| 时间控制 | `set_simulation_paused()`、`is_simulation_paused()`、新增玩家速度状态/API、capture-only `simulation_scale`、`_advance_simulation()` | 只保留一个模拟 delta；玩家速度不写入存档；capture multiplier 不进入玩家 UI |
| 输入重绑定 | `project.godot` InputMap、现有 Options Input Actions Tree、`AppSettings` | 不新增一套平行的按键设置文件 |

`PlayerHUD` 目前在代码中创建 Label、PanelContainer 和真实 Button（上下文菜单）；UX-02 可以沿用同一程序化 UI 与主题，不必改造正式场景树或引入 UI 框架。

### 已存在、可直接扩展的回归入口

- `scenes/dev/player_hud_test.tscn`：玩家 HUD 与正式场景文字/面板回归。
- `scenes/dev/readability_test.tscn`：英文、简体中文和正式场景可读性。
- `scenes/dev/work_identity_test.tscn` / `work_identity_roster_test.tscn`：共享工作身份、名册和批量分配。
- `scenes/dev/building_research_test.tscn`：研究台、研究动作与建筑交互。
- `scenes/dev/simulation_clock_test.tscn`：现有 Clock 全量套件 27 项，以及独立进程读档验证 8 项（见 Issue #13 证据）；应在此基础上增加玩家速度档位和倍率一致性断言。
- `scenes/dev/rest_loop_test.tscn`、`food_loop_test.tscn`：暂停时生存需求不推进。
- `scenes/dev/navigation_test.tscn`、`camera_control_test.tscn`：路径暂停/恢复和自由镜头行为。

不要为了 UX-02 重写上述测试入口。扩展最直接相关的 driver，并对不受影响的系统做必要回归即可。

## 7. 推荐实现拆分

避免一个 PR 同时改布局、全部输入和模拟速度：

1. **UX-02A：可见管理入口 + 殖民者选择条。** 复用 Build、Roster 和 work_report；Research 保持现有摘要与研究台上下文动作，除非独立面板被证明有明显价值。
2. **UX-02B：玩家时间控制。** 在唯一 SimulationClock 路径增加有限档位和暂停 UI；独立测试高倍率与暂停语义。
3. **UX-02C：InputMap 接线。** 迁移现有硬编码玩法快捷键，复用 Options 重绑定页，单独做输入所有权回归。

拆分是工程建议；具体顺序和速度数值在用户确认前仍为提案。

## 8. 决策边界

**用户已确认：** PC 操作体系以 RimWorld 为主要交互参考；UX-02 属于 Issue #62 的后续阶段方向。  
**工程事实：** 本稿第 2 节所列方法、状态和输入路径来自当前 main 源码。  
**GPT 提案：** 工具栏组织、选择条呈现、Research 概览方式、速度候选及实施拆分。  
**待实测：** 最终屏幕位置、状态密度、速度倍率、不同分辨率布局、输入重绑定可用性。

本规格只用于评审，不表示任何 UX-02 运行时代码已实现或 GUI 已验证。


## 9. 当前实现状态补充（2026-12-08）

当前 `main` 快照仍未包含 UX-02A / UX-02B 的运行时代码；它们分别在以下开放 Draft PR 中开发：

- **UX-02A / Issue #70 / PR #71**：已经实现 Build、Colonists / Work 常驻入口和动态殖民者选择条；源码已静态复审，但在正确修复 GDScript 重复方法后的代码基线上，尚无 Godot 4.7.2 运行验收。
- **UX-02B / Issue #72 / PR #73**：已经实现独立玩家速度状态、暂停/恢复控件和单一 SimulationClock delta 乘算；尚需行为级倍率测试，分别证明移动、工作、需求和生态按 1x/2x/3x 推进，以及 Pause 冻结这些状态。现有单纯 delta 算术断言不足以替代这些验收。
- **UX-02C**：InputMap 接线仍独立规划，未在上述两个 PR 中实现。
- **UX-01 手动移动 HUD 验收尾项 / PR #66**：属于 UX-01 的独立待验收问题，不得将它与 UX-02A/02B 的实现或验收混为一谈。

上述实现状态是工程进度记录，不表示 Draft PR 已合并或 GUI 已通过；本节也不改变本规格中的候选速度数值、布局和其他提案状态。
