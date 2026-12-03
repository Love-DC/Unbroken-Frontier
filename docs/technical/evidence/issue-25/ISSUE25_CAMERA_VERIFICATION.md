# Issue #25 独立自由镜头：实现与本地验证

**状态：** 已实现 · 本地已验证（**不是** CI 结果）
**分支：** `feat/issue-25-free-camera`
**验证 HEAD：** `9af8c445dee3743f478994ac28bd1aba7d1ba416`
**基线：** `12bac38f2a6edefa83168ac9f42cbd4f32cfafdf`（`main`，PR #22 / #24 已合入）
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`
**系统：** Windows `10.0.26300`
**日期：** 2026-12-03
**GitHub Actions：** 本分支没有对应 workflow run。下表全部是本机真实运行的结果，不能表述为 CI 通过。

---

## 1. 结论

镜头已从「跟随选中殖民者」改为独立自由镜头，默认不跟随；WASD / 方向键、中键拖动、滚轮缩放、F 单次定位全部可用，且不影响选择、移动命令、世界流送、工作调度与存档。

- 镜头专项 GUI 测试：**48/48 通过**（真实 1280×720 窗口，输入经 `Viewport.push_input()` 与 `Input.parse_input_event()` 进入真实输入管线）。
- 原有 15 套回归：**15/15 `exit=0`，819 条断言 0 失败**，15 份 stderr 无 `SCRIPT ERROR` / `Parse Error`。
- 存档安全：整套测试在隔离的 Godot user data 目录运行；真实用户数据 87 个文件前后 md5 清单一致，`saves/default/world.json` 仍为 `c69b5c6e…`。

唯一需要审查者注意的一处测试改动见第 7 节（MVP-01 证据脚本显式启用跟随，未改任何断言）。

---

## 2. 变更范围

| 文件 | 行数 | 作用 |
|---|---|---|
| `godot/scripts/dev/colony_exploration.gd` | +181 / −16 | 镜头状态、输入分发、平移 / 缩放 / 定位 API |
| `godot/scripts/dev/camera_control_driver.gd` | +663（新增） | 镜头专项 GUI 证据驱动 |
| `godot/scenes/dev/camera_control_test.tscn` | +45（新增） | 专项测试场景（与殖民地场景同结构，镜头参数用默认值） |
| `godot/scripts/dev/exploration_driver.gd` | +7 | MVP-01 证据脚本恢复「跟随」前置条件（见第 7 节） |

未改动：`godot/scripts/world/chunk_streamer.gd`、`world_save.gd`（存档格式）、`colony_world.tscn`、HUD、导航 / 工作调度 / 模拟时钟 / 雾 / 生态代码、`addons/`。

`ChunkStreamer.set_simulation_chunks()` 的 pin 机制保持原样：pin 由 `_sync_simulation_pins()` 从殖民者的移动 / 工作目标计算，从不读取镜头位置，因此镜头看向别处不会卸载正在使用的区块（第 5 节第 8、9 项实测）。

---

## 3. 实现

| Issue #25 要求 | 实现 | 位置 |
|---|---|---|
| 默认独立、不持续跟随 | `enable_camera_follow` 默认 `false`，且**只作为初始种子**；真正生效的是运行时 `_camera_follow`，没有任何自动路径会把它置 true | `_ready()` |
| WASD / 方向键平移 | `_handle_camera_keys(delta)` 每帧按 `Input.is_key_pressed()` 求和，`|v|>1` 时归一化，位移 = `camera_pan_speed * delta`（320 世界单位/秒） | `_process()` → `_handle_camera_keys()` |
| 对角归一化 | 同上，`pan.normalized()` | 同上 |
| 中键拖动平移 | 按下置 `_camera_dragging`，`InputEventMouseMotion` 时 `pan_camera(-relative / zoom)`，松开清标志 | `_unhandled_input()` |
| 滚轮以鼠标世界坐标为锚缩放 | `zoom_camera(factor, screen_pos)`：先算锚点世界坐标，改 zoom 后反解相机位置 | `zoom_camera()` |
| 缩放边界 0.5–3.0、步进 1.15 | `CAMERA_ZOOM_MIN/MAX/STEP`，`clampf` 后若与旧值近似相等则视为 no-op | 同上 |
| F 单次定位、不恢复跟随 | `focus_selected()` 只写一次相机位置，不碰 `_camera_follow` | `KEY_F` → `focus_selected()` |
| 手动平移 / 缩放取消跟随 | `pan_camera()` 与 `zoom_camera()` 都调用 `disable_camera_follow()` | 同上 |
| 左键选择 / 右键命令保持 | 原有 `select_colonist_nearest()` / `command_selected_at()` 不变 | `_unhandled_input()` |
| 中键 / 滚轮不得触发选择或命令 | 两个分支在选中判定之前 `return` | 同上 |
| 切换选中不移动镜头 | 删除了 `select_colonist()` 里的相机吸附 | `select_colonist()` |
| 保留初始相机位置 | 场景仍是 `Camera2D position = Vector2(8, 8)`，未改 | `colony_world.tscn`（未改） |

补充说明：

- 镜头移动只写 `Camera2D.global_position` / `zoom`，从不写殖民者位置或命令；`_handle_camera_keys()` 只调用 `pan_camera()`。
- 左键 / 右键改为用**事件自身的** `mb.position` 经 `screen_to_world()` 换算，而不是 `get_global_mouse_position()`。对真实输入两者等价（同一帧内鼠标位置就是事件位置），但这样注入事件与真实事件走同一条路径，且点击严格落在被投递的像素上。
- `teleport_colonist()`（测试钩子）现在只在跟随开启时才带走相机，避免调试用瞬移把视口拖走。
- `set_camera_follow(true)` 是唯一会开启持续跟随的入口，且会立即吸附一次到当前选中；供 HUD 或后续「跟随」按钮使用，本轮没有接线到 UI。
- 旧 PR #9 只移植了交互与算法形态（按键向量、`relative/zoom` 拖动、锚点缩放公式、0.5–3.0 与 1.15 步进），代码按当前控制器重写，没有 cherry-pick，也没有引入旧版控制器。

---

## 4. 验证方法

- 真实图形窗口（非 headless），viewport `1280×720`，相机为场景自带的 `Camera2D`。
- 输入真实性：驱动不调用 `pan_camera()` / `zoom_camera()` 来满足任何断言。
  - 键盘：`Input.parse_input_event(InputEventKey{keycode, physical_keycode, pressed})`。这是引擎处理真实按键的同一个入口，`Input.is_key_pressed()` 随之更新（测试内先自检了这一点）。
  - 鼠标：`Viewport.push_input(InputEventMouseButton / InputEventMouseMotion, true)`，坐标为视口像素，经 `_gui_input` → `_input` → `_unhandled_input` 的完整链路。
- 只有两处直接调用 API，且都在报告里标注：`set_camera_follow()`（第 6 项要求测试显式开启跟随，才能证明手动操作会清除它）、以及既有测试旋钮 `set_colonist_speed()` / `set_work_period()`（只缩短走路与工作周期）。
- 为了让后续检查在同一视角下进行，平移测量完成后用**真实中键拖动**把镜头拖回原位、用滚轮把 zoom 归一化到 1.0 附近（报告日志里以 `normalise:` 记录），不使用任何坐标写入。
- 隔离用户数据：Godot 4.7.2 没有 `--user-data-dir`，改为给子进程设置 `APPDATA`（`user://` 由它派生）。整套测试与 15 套回归都跑在 `/e/UF-iso/issue25-*` 下。

---

## 5. 逐项验收

镜头专项报告：`camera_gui_report.json`（48 项，全部 `ok: true`）。

| # | Issue #25 验收项 | 覆盖检查 | 实测 |
|---|---|---|---|
| 1 | 进入殖民地不跟随选中殖民者 | `camera does not follow by default`；`camera keeps the scene's initial position (8,8)` | `camera_follow_enabled=false`，seed 也是 `false`；相机 `(8,8)` |
| 1 | 殖民者移动时镜头不变 | `selecting colonist 0/1 does not move the camera`；`the camera did not move while the colonist walked` | 切换选中 `(8,8)→(8,8)`；殖民者 `(24,24)→(120,56)` 全程镜头 `(8,8)` |
| 2 | WASD 与方向键都能平移 | `D pans the camera right`；`left arrow pans the camera left`；`W pans the camera up`；`down arrow pans the camera down` | D `(80.92,0)`、←`(−64.09,0)`、W `(0,−91.43)`、↓`(0,70.24)`，单轴另一分量 < 1 |
| 2 | 速度基于帧 delta | `D pan distance matches camera_pan_speed * delta` | 实测 80.92 = 320 × 0.253 s |
| 2 | 对角归一化 | `diagonal runs both axes`；`diagonal movement is normalized (not 1.41x a single axis)` | 对角 `(49.11,−49.11)`，长度 69.45；同帧数单轴 71.27 → ratio **0.975**（若未归一化会是 ≈1.41） |
| 2 | 平移不移动殖民者 / 不下命令 | `keyboard panning moves no colonist`；`keyboard panning issues no command` | 两名殖民者位置逐坐标不变；`has_move_target` / `has_work_target` 全 false |
| 3 | 中键拖动平移 | `middle drag pans the camera by the dragged world distance` | 拖 `(164,92)` → 相机位移 `(−164,−92)`，与 `−Δ/zoom` 完全一致 |
| 3 | 释放后停止 | `the camera stops when the middle button is released` | 松开后再发 3 帧 motion，相机位移 0 |
| 3 | 中键 / 滚轮不触发选择或命令 | `middle drag does not change the selection`；`middle drag issues no command`；`zooming does not change the selection`；`zooming issues no command` | 选中保持 `0`；`last_navigation` 未变 |
| 4 | 滚轮上下缩放 | `wheel up zooms in by one step`；`wheel down zooms back out by one step` | 1.0000 → 1.1500 → 1.0000 |
| 4 | 鼠标下世界坐标稳定 | `the world point under the cursor stays put when zooming in/out` | 锚点漂移 **0.00006 px**（放大）与 < 0.001 px（缩小） |
| 4 | 缩放边界 | `zoom clamps at CAMERA_ZOOM_MAX (3.0)`；`zoom clamps at CAMERA_ZOOM_MIN (0.5)` | 连续滚轮后精确停在 `3.00000` / `0.50000` |
| 5 | F 只定位一次 | `F centres the camera on the selected colonist` | 相机 `(120,56)` = 殖民者 `(120,56)` |
| 5 | F 不恢复持续跟随 | `F does not enable continuous follow`；`the colonist walks after F`；`the camera stays where F left it after the colonist walks` | 按 F 后 `camera_follow_enabled=false`；殖民者走到 `(40,120)`，镜头仍停在 `(120,56)` |
| 6 | 手动平移 / 缩放取消跟随 | `follow can be enabled explicitly`；`keyboard pan / zoom / middle drag clears the follow state` | 显式开启后吸附到殖民者；三种输入后均为 `false` |
| 7 | 左键选择、右键命令仍正常 | `left click selects colonist 0/1`；`right click still issues a move command` | `selected=0→1`；`last_navigation` `ok=true` `"path found"` |
| 8 | 镜头离开后工作仍完成 | `the colonist reached the ore and started working`；`the working chunk is pinned while the job runs`；`the camera is off the work chunk while the job runs`；`the job is still running while the camera is away`；`the off-screen mining cycle still produced ore` | 相机 chunk `(1,0)`、工作 chunk `(0,0)`（相机已离开工作区块）；离开时 `has_work_target=true`（矿还有 3 个周期）；矿石 `3 → 0` |
| 9 | 任务结束释放 pin | `finished work releases its chunk pins` | `pinned_chunk_keys()` 回到 `[]` |

第 8 项的相机位移全部来自真实输入（按住 D 60 帧 + 两次 300 px 中键拖动），不是 `debug_move_camera()`。

---

## 6. 原有 15 套回归

同一份 `run_regression.sh`（本目录），隔离 `APPDATA=/e/UF-iso/issue25-sweep3`，HEAD `9af8c44`。

| 套件 | 退出码 | 断言 / 结果 | stderr `SCRIPT ERROR` |
|---|---|---|---|
| 生态 full | 0 | `[ECO_RESULT] total=116 failed=0 ok=true` | 0 |
| 生态 legacy | 0 | `[ECO_LEGACY] total=12 failed=0 ok=true` | 0 |
| 生态 broken | 0 | `[ECO_BROKEN] total=8 failed=0 ok=true` | 0 |
| 生态 shot | 0 | `[ECO_SHOT] total=7 failed=0 ok=true` | 0 |
| SDD-01 full | 0 | `[WORK_RESULT] ok=true passed=75/75 mode=full` | 0 |
| SDD-01 verify | 0 | `[WORK_RESULT] ok=true passed=5/5 mode=verify` | 0 |
| SDD-01 broken | 0 | `[WORK_RESULT] ok=true passed=4/4 mode=broken` | 0 |
| SDD-01 duplicate | 0 | `[WORK_RESULT] ok=true passed=2/2 mode=dup` | 0 |
| SDD-01 shot | 0 | `[WORK_RESULT] ok=true passed=7/7 mode=shot` | 0 |
| MVP-01 | 0 | `[MVP01_RESULT] ok=true checks=31` | 0 |
| SimulationClock | 0 | `[CLOCK_RESULT] ok=true passed=27/27 mode=full` | 0 |
| Navigation | 0 | `[NAV_RESULT] ok=true passed=31/31` | 0 |
| MVP-02A | 0 | `[MVP02A_PERSISTENCE_RESULT] ok=true passed=178/178 mode=full` | 0 |
| MVP-02B | 0 | `[MVP02B_ORE_RESULT] ok=true passed=150/150 mode=full` | 0 |
| MVP-02C-A | 0 | `[MVP02C_A_RESULT] ok=true passed=166/166 mode=full` | 0 |

合计 **819 条断言，0 失败**，15/15 `exit=0`。断言数量、参数、预期值均未改动，没有跳过任何用例。

---

## 7. 需要审查者注意：MVP-01 证据脚本的前置条件

`godot/scripts/dev/exploration_driver.gd` 增加了一行 `set_camera_follow(true)`（外加说明注释）。

**原因：** MVP-01 套件用「把 1 号殖民者走远再走回」来制造区块卸载 / 重载，并在同一段里断言两名殖民者的视野并集。这套证据是在「镜头跟随选中殖民者」的旧默认下录制的：视口跟着殖民者移动，`ChunkStreamer` 才会把旧区块卸载。

**实测（不加这一行、其余完全不变）：**

- `unload_chunk_left_active`：`chunk=(-2,-1)` 仍 active。
- `unload_count_increased`：`before=0 after=0` —— 整轮 `unloaded` 计数为 0，因为镜头没动过，流送半径没变。
- `union_keeps_visible`：该断言依赖 1 号殖民者回到起点后与原殖民地格相距 ≤ 8 格，恰好压在视野半径边界上，停止位置差一格就会变成 EXPLORED（本次复现中一次 `union_tile=1`）。

**处理：** 用本轮新增的公开 API `set_camera_follow(true)` 恢复该套件原本的镜头前置条件。检查名、检查数量（31）、断言、参数与预期值均未修改；改后 31/31 通过。

**没有改产品代码来迁就测试**：默认仍是不跟随，专项测试第 1、5 项与第 8、9 项验证了独立镜头下殖民者照常移动、离屏工作照常完成、pin 照常释放。

---

## 8. 存档安全

- 所有运行（镜头专项 + 15 套回归）都在隔离目录：`APPDATA=/e/UF-iso/issue25-appdata`（专项）、`/e/UF-iso/issue25-sweep3`（回归）。
- 回归中 `persistence_test --uf-persist-mode=full` 仍会覆盖 `user://saves/default`（既有测试卫生问题，本轮按要求不改持久化系统）；它只写到了隔离目录，隔离目录里确实出现了被改写的 `saves/default`。
- 真实用户目录 `%APPDATA%/Godot/app_userdata/Unbroken Frontier`：运行前 87 个文件、md5 清单 `d3645963feba91c97a4103e11020ec9e`；运行后逐字节一致，`saves/default/world.json` 仍是 `c69b5c6ec9db58657652d5895d1f0fb5`。
- 未新增任何存档字段，未改存档格式。

---

## 9. 未覆盖 / 既有问题

**未覆盖：**

- 手柄 / 摇杆平移、键盘快捷键重绑定、UI 中的「跟随」开关（`set_camera_follow()` 已可用，但本轮没有接到 HUD）。
- 导出包、多分辨率 / DPI 缩放、窗口缩放下的缩放锚点（只测了 1280×720、`canvas_items` 默认拉伸）。
- 长时间连续平移下的区块流送压力测试（本轮只验证了「离开工作区块后工作仍完成」）。
- 触控板 / 高精度滚动（Godot 把触控板滚动映射为 `MOUSE_BUTTON_WHEEL_*`，未单独验证）。

**既有问题（与本 PR 无关，未处理）：**

- `godot/scripts/world/power_grid.gd` 引用 `BuildingTypes.power_supply()` / `power_demand()` / `is_power_conduit()`，这三个函数在基线 `12bac38` 的 `building_types.gd` 中不存在（属于未合并的 `feat/mvp-02c-b-power-grid`）。全仓没有任何场景或脚本引用 `power_grid.gd`，因此每次导入会打印 3 条 `Parse Error`，但不影响运行。基线提交同样如此。
- `persistence_test --uf-persist-mode=full` 默认写 `user://saves/default`，建议后续改为独立槽位（本轮未改）。

---

## 10. 复现命令

```bash
# 0) 准备（Godot 4.7.2）
cd E:/Unbroken-Frontier-25/godot

# 1) 导入（隔离 user data）
APPDATA=E:/UF-iso/issue25-appdata \
  "D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless --editor --quit --path .

# 2) 镜头专项（真实窗口 + 截图 + 机器可读报告）
APPDATA=E:/UF-iso/issue25-appdata \
  "D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
  --path . res://scenes/dev/camera_control_test.tscn -- \
  --uf-cam-out=E:/Unbroken-Frontier-25/docs/technical/evidence/issue-25 \
  --uf-cam-shots \
  --uf-cam-head=9af8c445dee3743f478994ac28bd1aba7d1ba416 \
  --uf-save-slot=camera_ctl

# 3) 15 套回归（隔离 user data）
PROJ=E:/Unbroken-Frontier-25/godot \
OUT=E:/Unbroken-Frontier-25/docs/technical/evidence/issue-25/regression \
APPDATA=E:/UF-iso/issue25-sweep3 \
  bash docs/technical/evidence/issue-25/run_regression.sh
```

---

## 11. 证据清单

| 文件 | 内容 |
|---|---|
| `camera_gui_report.json` | 48 项检查的机器可读结果（含 HEAD、引擎、系统、viewport、耗时） |
| `camera_gui_run.log` | 同一次运行的完整 stdout（含每次点击坐标、平移距离、缩放值、锚点漂移） |
| `cam_01_initial.png` … `cam_11_after_work.png` | 初始视角、选中、行走后、平移、拖动、缩放、3.0 / 0.5 边界、F 定位、离屏工作、工作结束 |
| `import.log` | 清理 `.godot` 后的导入日志（仅剩既有 `power_grid.gd` 的 3 条 Parse Error） |
| `run_regression.sh` | 本轮使用的回归脚本（可复用，路径可用环境变量覆盖） |
| `regression/*.stdout.log` / `*.stderr.log` | 15 套回归的原始输出与退出码 |
| `regression/eco_*.png` / `sd01_*.png` | 生态与工作套件自带的截图 |
