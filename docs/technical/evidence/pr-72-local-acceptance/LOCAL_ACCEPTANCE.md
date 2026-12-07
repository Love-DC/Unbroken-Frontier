# PR #73 本地验收记录（Godot 4.7.2 / Windows）

## 当前状态

**PENDING — 尚无 Godot 运行证据。** 下列命令与断言定义待执行验收，不代表任何测试已经通过。

- PR：[#73 UX-02B player pause and simulation speed](https://github.com/Love-DC/Unbroken-Frontier/pull/73)（Draft）
- Issue：[ #72 UX-02B 玩家暂停与模拟速度控制](https://github.com/Love-DC/Unbroken-Frontier/issues/72)
- 父任务：[Issue #67 UX-02](https://github.com/Love-DC/Unbroken-Frontier/issues/67)
- 被测源码与测试驱动 HEAD：`f93446574184a30bf627f68e5042dbd6f514d4db`
- PR 分支：`feat/issue-72-ux02b-time-controls`
- 创建本验收规程时的 PR HEAD：`b892b387396a460e802ed2cd5a26399d9bda5d4f`；该 HEAD 相对被测源码 HEAD 只有本验收文档的证据性修改，无运行时代码/测试驱动变化。
- 基础分支：`feat/issue-70-ux02a-player-entry-strip`（堆叠于 PR #71；#71 合并后再将 #73 retarget 到 #71 的目标分支）
- Godot：要求 `4.7.2.stable.official.ed1daf0bf`
- 引擎：`D:/工具/Godot_v4.7.2-stable_win64_console.exe`
- HUD 测试场景：`res://scenes/dev/player_hud_test.tscn`

若后续只修改验收文档，保留本次实际被测代码 HEAD；若修改任何运行时代码或测试驱动，必须更新代码基线并重新执行全部受影响的验收。

## 隔离要求

使用独立 worktree，不触碰用户正常工作目录。每个 Godot 进程使用独立 APPDATA；不得读取或覆盖用户日常 Godot 用户数据与存档。

示例路径（可按本机空闲位置调整）：

```bash
BIN='D:/工具/Godot_v4.7.2-stable_win64_console.exe'
PROJ='E:/UF-PR-Validation/pr72/godot'
EV='E:/UF-PR-Validation/pr72/docs/technical/evidence/pr-72-local-acceptance'
ISO='E:/UF-PR-Validation/pr72-iso'
mkdir -p "$EV" "$ISO"
```

每个进程保留独立 stdout、stderr、exit code 和 APPDATA：

```bash
run_godot() {
  local name="$1"
  shift
  local profile="$ISO/$name/appdata"
  mkdir -p "$profile"
  local code=0
  APPDATA="$profile" "$BIN" "$@" \
    > "$EV/$name.stdout.log" \
    2> "$EV/$name.stderr.log" || code=$?
  printf '%s\n' "$code" > "$EV/$name.exit"
  return 0
}
```

执行前记录：

```bash
git rev-parse HEAD > "$EV/checkout-head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1
```

在 PR 分支最新 HEAD 运行测试。记录实际 checkout HEAD；并验证被测源码 HEAD 到 checkout HEAD 的差异只有本验收文档及运行结果证据文件，没有任何运行时代码、测试驱动或资源变化。若出现源码/测试驱动差异，停止本轮并更新被测源码 HEAD 与验收范围，再重新执行。当前已知 `f934465...` 到 `b892b38...` 只有本验收文档变化。测试每个 suite 后核对真实进程退出码与结构化断言摘要；仅有日志中的 PASS 文本不能代替 exit code。

## 1. 导入与 headless 回归

```bash
run_godot import --headless --path "$PROJ" --import
run_godot headless_player_hud --headless --path "$PROJ" res://scenes/dev/player_hud_test.tscn
run_godot headless_simulation_clock --headless --path "$PROJ" res://scenes/dev/simulation_clock_test.tscn
run_godot headless_rest_loop --headless --path "$PROJ" res://scenes/dev/rest_loop_test.tscn
run_godot headless_plant_ecology --headless --path "$PROJ" res://scenes/dev/plant_ecology_test.tscn
run_godot headless_persistence --headless --path "$PROJ" res://scenes/dev/persistence_test.tscn
run_godot headless_autonomous_work --headless --path "$PROJ" res://scenes/dev/autonomous_work_test.tscn
run_godot headless_autonomous_work_duplicate --headless --path "$PROJ" res://scenes/dev/autonomous_work_duplicate_test.tscn
run_godot headless_work_identity --headless --path "$PROJ" res://scenes/dev/work_identity_test.tscn
run_godot headless_work_identity_roster --headless --path "$PROJ" res://scenes/dev/work_identity_roster_test.tscn
run_godot headless_ux01 --headless --path "$PROJ" res://scenes/dev/ux01_test.tscn
run_godot headless_camera --headless --path "$PROJ" res://scenes/dev/camera_control_test.tscn
```

重点核对：

- 玩家速度只接受 1x、2x、3x，非法值不改变当前速度。
- `0.001 × simulation_scale 2x × player speed 3x` 在唯一 SimulationClock 路径产生 0.006 秒模拟增量；测试使用微小 delta，避免扰动后续殖民者模拟。
- 新世界、成功读档、成功切换槽位后，玩家暂停关闭、速度回到 1x。
- 新世界、成功读档/切槽不清零 capture-only `simulation_scale`；在 adoption 前被拒绝的目标读档/切槽保留当前暂停与玩家速度。进入既有 `_enter_load_failure()` 的损坏状态保护路径时，仍保留其 fail-closed 时钟重置语义。
- 存档中不新增玩家速度字段，不改变 WorldSave / ColonyState schema。
- 原 `simulation_clock`、rest-loop、生态、工作和 persistence suite 均保持通过。rest-loop 现有 capture 时间压缩不得失效。

## 2. 正式 GUI：1280×720

```bash
mkdir -p "$EV/gui_1280x720/shots"
run_godot gui_1280x720 --path "$PROJ" --windowed --resolution 1280x720 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=1280x720 \
  --uf-hud-shot-prefix="$EV/gui_1280x720/shots/issue72_"
```

验收并记录：

- `[HUD_WINDOW]` 实际 viewport 必须为 1280×720，同时记录 screen/window/viewport 实值。
- Pause 点击后 SimulationClock 停止推进；SceneTree 不被暂停；连续至少 8 帧 world_time 保持不变。点击 Resume 后 world_time 必须继续增长。
- 暂停期间 1x/2x/3x 控件仍可操作；Resume 能恢复模拟。
- 滚轮经过时间控件不会缩放世界镜头。
- 时间控件在 viewport 内，且不与 GroundLine / HintLine 重叠。
- 时间控件在首次引导和名册打开期间隐藏，不覆盖现有模态 UI。
- 英文与简体中文 Pause / Resume 文案正确。
- 至少检查截图：
  - `issue72_04_management_and_colonists.png`
  - `issue72_05_time_controls_paused.png`
  - `issue72_06_time_controls_speed_3x.png`
  并确认文件非空且画面清晰。

## 3. 正式 GUI：900×600

```bash
mkdir -p "$EV/gui_900x600/shots"
run_godot gui_900x600 --path "$PROJ" --windowed --resolution 900x600 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=900x600 \
  --uf-hud-shot-prefix="$EV/gui_900x600/shots/issue72_"
```

实际 viewport 必须为 900×600。复核第 2 节的暂停交互、控件点击与滚轮输入隔离、底部状态行间距、名册/首次引导显隐和中文文案。重点看时间控件是否完整留在 viewport 中、是否挤压或遮挡 GroundLine / HintLine。系统无法提供指定尺寸时，记录实际 screen/window/viewport 并将该尺寸判为未通过，不能用启动参数代替真实 viewport。

## 4. 结果表（待填）

| 阶段 | 测试 HEAD | Godot | exit | 断言摘要 | 结论 |
| --- | --- | --- | ---: | --- | --- |
| import | — | — | — | — | PENDING |
| headless player HUD | — | — | — | — | PENDING |
| headless SimulationClock | — | — | — | — | PENDING |
| headless rest-loop | — | — | — | — | PENDING |
| headless plant ecology | — | — | — | — | PENDING |
| headless persistence | — | — | — | — | PENDING |
| headless autonomous work | — | — | — | — | PENDING |
| headless work identity / roster | — | — | — | — | PENDING |
| headless UX-01 / camera | — | — | — | — | PENDING |
| GUI 1280×720 | — | — | — | — | PENDING |
| GUI 900×600 | — | — | — | — | PENDING |

## 5. 交付边界

- 只把实际执行过的 suite 标为 PASS；失败、超时、未运行分开记录。
- 截图、stdout、stderr、exit code、Godot 版本、APPDATA 路径和精确测试 HEAD 一起提交到本目录。
- 所有新存档与用户级 guide 文件必须处于隔离 APPDATA；不得使用或覆盖日常数据。
- 本验收完成前，PR #72 必须保持 Draft。PR #69 / #71 的测试证据不能替代本 PR 的时钟与 GUI 验收。
