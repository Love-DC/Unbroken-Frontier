# MVP-03：环世界式交互与自主采矿

基线：`origin/main` @ `2e6a712`。分支：`feat/mvp-03-autonomous-mining`（PR #9 原地追加，不合并）。
本文件取代第一版「按 M 开关采矿」的交互说明；自主采矿的核心循环、迷雾保护与目标互斥保持不变。

## 1. 范围

只修正交互层与工作设置的表达方式：镜头与殖民者解耦、左键选择 / 右键下令、可见工作优先级面板、按稳定殖民者 ID 持久化。没有引入 AI 框架，也没有扩展到地下电网、扫描器或深钻。

## 2. 镜头控制

`colony_exploration.gd`：

- `@export var enable_camera_follow` 默认 `false`；出生与选人都不再持续跟随。选中殖民者时只有显式开启 follow 才会把镜头拉过去。
- WASD / 方向键在 `_process()` 中读出为**镜头位移向量**，经过 `pan_camera()` 只写 `Camera2D.global_position`，从不写殖民者位置或 `command_move()`。
- 鼠标滚轮 `WHEEL_UP/DOWN` 以光标下的世界点为锚缩放，范围 `[0.5, 3.0]`。
- 鼠标中键按下后拖动：屏幕像素位移除以 zoom 换算为世界位移；释放结束拖动。
- 键盘平移、滚轮、中键拖动都会调用 `disable_camera_follow()`，玩家一动镜头就解除自动跟随。
- `F` 一次性把镜头重新定位到当前选中殖民者，**不会**重新打开持续跟随。
- `pan_camera()` 是唯一的手动位移入口，测试与输入共用；`camera_position()` / `camera_zoom()` / `camera_follow_enabled()` 提供只读观测。

## 3. 殖民者选择与命令

- 左键：用事件的屏幕坐标乘以 canvas transform 的逆变换得到世界坐标，`select_colonist_nearest()` 选人。
- 右键：`command_selected_at()` 保持原有上下文行为——可见且未采空的矿格进入采矿，其余位置下达移动。
- 手动命令仍优先：`command_move()` / `command_mine()` / `command_research()` 都会清掉 `auto_mining`，自主循环只在殖民者真正空闲时接管；手动采矿也计入目标占用。
- 没有把 WASD 绑定到任何殖民者移动接口。

## 4. 工作优先级面板

`exploration_hud.gd` 里新增始终可见的右上角 `WorkPanel`（不依赖 `--uf-mvp-hud` 调试标签）：

- 每行按稳定殖民者 ID 展示：`c-01  mining: OFF/P1/P2/P3`，选中者带 `>` 标记。
- 点击行按 `OFF → 1 → 2 → 3 → OFF` 循环优先级；`Tab` 显示/隐藏面板。
- 按钮信号和自动化测试都走 `cycle_work_priority()` → `set_work_priority()`，没有第二条写路径。
- `M` 热键已移除；`toggle_selected_auto_mine()` 仅作为旧测试 API 保留，不再绑定输入。
- 当前只有 `mining` 一个 job id。payload 里按 `<殖民者ID>: {<job>: <priority>}` 保存，后续搬运 / 建造 / 研究可以复用同一面板与优先级体系，不需要再加独立快捷键或改存档版本。

## 5. 稳定 ID 与存档

`Colonist` 增加 `@export var colonist_id`，四个 dev 场景显式写入 `c-01` / `c-02`；未显式 authored 的节点回退到节点名，仍与子节点顺序无关。

`work_settings.gd` 升级为 schema v2：

- `serialize()` → `{"version":2,"jobs":["mining"],"priorities":{"c-01":{"mining":2}}}`；优先级 0 不落盘。
- `deserialize()` 严格校验 job id、ID 长度、优先级整数范围 `[0,9]`、条目数量与重复键；全部解码到临时表后才赋值，`last_error` 说明具体规则。
- schema v1 的 `{"version":1,"auto_mine":[…]}` 仍被接受为旧档：索引先保存在 `legacy_indices`，控制器在 adopt 时调用 `migrate_legacy_indices(ids)` 转成稳定 ID。旧文件不会被重写，第一次新存档即写成 v2。
- 世界存档根版本仍为 3；字段缺失时所有工作默认关闭，字段损坏时整档拒绝且原文件不变。

## 6. 原自主采矿循环（未改动的部分）

- 每 10 帧扫描空闲殖民者；目标只来自 `ExplorationState` 的已探索记忆矿，绝不读实时区块做发现；已探索但记忆为空的格同样不选。
- 目标还必须在 active 区块；一格只能由一名殖民者认领（手动采矿也占用），采空 / 失败 / 玩家改命令 / 关优先级 / 换槽 / 读档都会释放；失败目标 5 秒冷却；无目标时原地空闲。

## 7. 测试与已知限制

新增交互断言：WASD / 方向键只动镜头且殖民者不动、手动操作解除跟随、`F` 重定位但不跟随、滚轮缩放、中键拖动、左键选择、右键移动 / 采矿、工作面板可见与优先级循环、优先级恢复、场景顺序反转后优先级仍跟随 ID、优先级不抢占手动命令。

限制：目标仍需位于 active 区块；没有寻路，靠 5 秒冷却换目标；没有自动跟随开关的游戏内绑定（只有 `F` 一次性定位）；优先级只作用于已实现的采矿工作。
