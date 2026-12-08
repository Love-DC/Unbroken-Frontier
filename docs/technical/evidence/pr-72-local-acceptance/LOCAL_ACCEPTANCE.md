# PR #73 本地验收记录（Godot 4.7.2 / Windows）

## 当前状态

**本地验收已完成（保留一个既有基线红）。** 实际被测 HEAD `473ba239af07f67c398f2d9c2fcc2d8398e921bc`；行为倍率探针 28/28，其余 PR #73 相关 suite 与两种 GUI 尺寸均 PASS，`placement_legality` 仍为 Issue #52 已记录的 17/25 基线。详见文末「实际执行结果」。

- PR：[#73 UX-02B player pause and simulation speed](https://github.com/Love-DC/Unbroken-Frontier/pull/73)（Draft）
- Issue：[ #72 UX-02B 玩家暂停与模拟速度控制](https://github.com/Love-DC/Unbroken-Frontier/issues/72)
- 父任务：[Issue #67 UX-02](https://github.com/Love-DC/Unbroken-Frontier/issues/67)
- 被测源码与测试驱动 HEAD：`b42d6e3e2a9bb61ac375db65276e045c71b731b5`（包含本轮两处 GDScript 重复声明修复）
- PR 分支：`feat/issue-72-ux02b-time-controls`
- 本次复验的代码/测试驱动 HEAD：`b42d6e3e2a9bb61ac375db65276e045c71b731b5`。
- PR checkout HEAD：运行前由 `git rev-parse HEAD` 记录；相对上述代码/测试驱动 HEAD，预期只有 PR #71 与 PR #73 两份验收规程文档变化，不应有运行时代码、测试驱动或资源变化。
- 基础分支：`feat/issue-70-ux02a-player-entry-strip`（PR #71 当前 head `ef61128011f2149018755a3b004c089d8da7b26d`；其中源码修复在 `a573e816...`，其后只更新验收文档）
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

在 PR 分支最新 HEAD 运行测试。记录实际 checkout HEAD；并验证被测源码 HEAD `b42d6e3e...` 到 checkout HEAD 的差异只有以下两份验收文档及本轮运行结果证据文件，没有任何运行时代码、测试驱动或资源变化：`docs/technical/evidence/pr-71-local-acceptance/LOCAL_ACCEPTANCE.md`、`docs/technical/evidence/pr-72-local-acceptance/LOCAL_ACCEPTANCE.md`。执行前运行 `git diff --name-only b42d6e3e2a9bb61ac375db65276e045c71b731b5 HEAD` 复核；若出现其他源码/测试驱动/资源差异，停止本轮并更新被测源码 HEAD 与验收范围，再重新执行。测试每个 suite 后核对真实进程退出码与结构化断言摘要；仅有日志中的 PASS 文本不能代替 exit code。

## 0. 倍率行为级验收（本次补充）

现有驱动已验证倍率乘法进入唯一时钟 delta，但这不能单独证明各个时间驱动系统都按玩家倍率推进。按 Issue #72 验收要求，在现有 `player_hud_driver.gd` / 已有系统测试基础上补充小型、确定性的行为探针；不要新建通用测试框架。

### 同一真实帧时间下比较 1x / 2x / 3x

每档从相同初始状态开始，使用相同固定输入 delta 和相同帧数；每档之间重置最小测试夹具，capture-only `simulation_scale` 固定为 1.0。记录并检查：

- **模拟时间**：world_time 增量符合 1:2:3（允许浮点误差）。
- **移动**：同一殖民者在无障碍直线路径上执行相同直接移动；固定帧数后记录实际位移。2x/3x 位移应高于 1x，并在路径节点/到达离散误差范围内符合倍率趋势。
- **工作**：殖民者从有效交互格开始同一项确定性工作（优先复用现有施工/工作周期夹具）；比较固定帧数后的实际施工进度或已提交工作周期。避免把路程差异混入工作耗时。
- **需求**：复用现有食物/精力测试夹具，对比相同现实帧时间下食物消耗、精力变化；确保没有第二条墙钟时间路径。
- **生态**：固定世界 Seed 和测试植物区域，比较同样帧数之后的生物量/生态状态或等价的实际生态进度。生态按绝对 world_time 更新，测试需考虑 0.25 秒 tick 门槛，不要求每个渲染帧都变化。

所有项目允许按各自离散提交/ tick 粒度设置小容差；不能只断言 speed 字段变成 2 或 3，也不能只复核 `simulation_delta` 的乘法。

### Pause 的真实冻结行为

把当前 GUI Pause 断言从“只比较 world_time”扩展为同一受控夹具内的状态快照。暂停前记录并暂停至少 8 帧，期间以下项目都必须保持不变：

- world_time；
- 正在移动殖民者的位置；
- 正在执行工作者的工作进度/最近一次提交结果；
- 食物和精力值；
- 测试植物的生物量/生态状态。

GUI 的 Resume 仍需可点击；恢复后至少确认模拟时间及对应活动重新推进。若某项由现有 driver 难以直接读取，使用该系统已有只读报告/测试接口，不为验收额外新增生产系统 API。

新增断言应打印具体前后值和测试档位，确保失败时能区分“倍速没有传入该系统”与“状态更新粒度尚未达到阈值”。这项补充只细化 Issue #72 已写明的验收，不改变已确认的产品方向或存档语义。

---

## 1. 导入与 headless 回归

```bash
run_godot import --headless --path "$PROJ" --import
run_godot headless_player_hud --headless --path "$PROJ" res://scenes/dev/player_hud_test.tscn
run_godot headless_simulation_clock --headless --path "$PROJ" res://scenes/dev/simulation_clock_test.tscn
run_godot headless_rest_loop --headless --path "$PROJ" res://scenes/dev/rest_loop_test.tscn
run_godot headless_plant_ecology --headless --path "$PROJ" res://scenes/dev/plant_ecology_test.tscn
run_godot headless_persistence --headless --path "$PROJ" res://scenes/dev/persistence_test.tscn
run_godot headless_autonomous_work --headless --path "$PROJ" res://scenes/dev/autonomous_work_test.tscn
run_godot headless_autonomous_work_duplicate --headless --path "$PROJ" res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup
run_godot headless_work_identity --headless --path "$PROJ" res://scenes/dev/work_identity_test.tscn
run_godot headless_work_identity_roster --headless --path "$PROJ" res://scenes/dev/work_identity_roster_test.tscn
run_godot headless_ux01 --headless --path "$PROJ" res://scenes/dev/ux01_test.tscn
run_godot headless_camera --headless --path "$PROJ" res://scenes/dev/camera_control_test.tscn
run_godot headless_readability --headless --path "$PROJ" res://scenes/dev/readability_test.tscn
run_godot headless_build --headless --path "$PROJ" res://scenes/dev/build_test.tscn
run_godot headless_building_research --headless --path "$PROJ" res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a
run_godot headless_placement_legality --headless --path "$PROJ" res://scenes/dev/placement_legality_test.tscn
```

重点核对：

- 玩家速度只接受 1x、2x、3x，非法值不改变当前速度。
- `0.001 × simulation_scale 2x × player speed 3x` 在唯一 SimulationClock 路径产生 0.006 秒模拟增量；测试使用微小 delta，避免扰动后续殖民者模拟。
- 新世界、成功读档、成功切换槽位后，玩家暂停关闭、速度回到 1x。
- 新世界、成功读档/切槽不清零 capture-only `simulation_scale`；在 adoption 前被拒绝的目标读档/切槽保留当前暂停与玩家速度。进入既有 `_enter_load_failure()` 的损坏状态保护路径时，仍保留其 fail-closed 时钟重置语义。
- 存档中不新增玩家速度字段，不改变 WorldSave / ColonyState schema。
- 原 `simulation_clock`、rest-loop、生态、工作和 persistence suite 均保持通过。rest-loop 现有 capture 时间压缩不得失效。


## 上一轮诊断结果（仅作为复验背景）

上一轮在旧 checkout HEAD `db40e048c7fa70fe0bacc364a0790c79bae34f8d` 执行时，HUD/GUI 测试被两个解析错误阻断：PR #71 引入的重复 `roster_visible()`，以及 PR #73 新增的第二个 `viewport_rect` 局部声明。前者已在 PR #71 提交 `a573e816` 修复，后者已在当前代码基线 `b42d6e3e` 修复。**旧 HEAD 的 PASS 结果不能替代本次新 HEAD 的复验。**

上一轮还确认：

- `autonomous_work_duplicate` 必须使用 `--uf-work-mode=dup`；
- `building_research` 必须使用 `--uf-02c-mode=full --uf-save-slot=mvp02c_a`；
- `placement_legality` 在旧 HEAD 为 17/25，WorkBuddy 将其归类为 Issue #52 已存在的本地化断言基线（测试写死英文子串、运行时返回本地化文本）。本轮仍须记录实际结果，并与 Issue #52 基线核对；相同既有红不应被误报为 UX-02B 新回归，新增失败则必须调查；
- 导入日志曾报告 `power_grid.gd` 解析错误，WorkBuddy 将其归类为既有问题。本轮记录是否仍存在，并重点确认本次修改文件不再出现解析错误。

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
| headless autonomous work duplicate (dup mode) | — | — | — | — | PENDING |
| headless work identity | — | — | — | — | PENDING |
| headless work identity roster | — | — | — | — | PENDING |
| headless UX-01 | — | — | — | — | PENDING |
| headless camera control | — | — | — | — | PENDING |
| headless readability | — | — | — | — | PENDING |
| headless build | — | — | — | — | PENDING |
| headless building research (mvp02c_a) | — | — | — | — | PENDING |
| headless placement legality (compare Issue #52 baseline) | — | — | — | — | PENDING |
| GUI 1280×720 | — | — | — | — | PENDING |
| GUI 900×600 | — | — | — | — | PENDING |

## 5. 交付边界

- 只把实际执行过的 suite 标为 PASS；失败、超时、未运行分开记录。
- 截图、stdout、stderr、exit code、Godot 版本、APPDATA 路径和精确测试 HEAD 一起提交到本目录。
- 所有新存档与用户级 guide 文件必须处于隔离 APPDATA；不得使用或覆盖日常数据。
- 本验收完成前，PR #73 必须保持 Draft。PR #69 / #71 的测试证据不能替代本 PR 的时钟与 GUI 验收。

---

## 实际执行结果（2026-12-08）

### 基线与堆叠

- 实际测试 HEAD：`473ba239af07f67c398f2d9c2fcc2d8398e921bc`
- PR #71 集成提交：`b2b56abec542142c99bbafaca1ef7431afc5f7ee`
  - 父提交：`9e5974b8d9833fbbf346851d816f9412800fabc8`（PR #73 原 HEAD）
  - 父提交：`f578496c76a560f553f244b91b63068ec5fe7d5c`（最新 PR #71，含其验收证据）
  - 策略：`git merge --no-ff`，无冲突；PR #71 的滚轮修复、名册布局修复和验收证据均保留。
- 后续提交（均在测试 HEAD 之前）：
  - `6702f2dde7b6180e97f0ce32f59876b038183d73`：新增 `speed_behavior` 行为级测试。
  - `473ba239af07f67c398f2d9c2fcc2d8398e921bc`：修复时间控件越界/3x 不可点击，并将 headless 布局断言留给真实窗口套件。
- Godot：`4.7.2.stable.official.ed1daf0bf`
- 引擎：`D:/工具/Godot_v4.7.2-stable_win64_console.exe`
- 隔离 worktree：`E:/UF-PR-Validation/pr73-ux02`
- 每个进程独立 APPDATA：`E:/UF-PR-Validation/pr73-ux02-iso/<suite>/appdata`
- 原始 stdout/stderr/exit：`docs/technical/evidence/pr-72-local-acceptance/runs/head-473ba239af07/`
- 修复前 HEAD `6702f2d...` 的失败证据保留在同目录 `runs/head-6702f2dde7b6/`，已由本轮取代。

### 新增行为级倍率测试

命令：

```bash
<BIN> --headless --path <worktree>/godot res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-mode=speed_behavior --uf-suite-id=speed_behavior
```

`player_hud_driver.gd` 的 `speed_behavior` 模式复用同一控制器和同一测试场景，不引入新框架。三档均从相同夹具开始：80 个固定墙钟帧、每帧 0.05s、capture-only `simulation_scale=1.0`，同步推进以避免真实 `_process` 额外注入时间。实测：

| 项目 | 1x | 2x | 3x | 判定 |
| --- | ---: | ---: | ---: | --- |
| 模拟时间 | 4.000 | 8.000 | 12.000 | 1:2:3 |
| 殖民者位移 | 47.60 | 91.92 | 140.79 | 随倍率增长，终点未到达（目标 192px） |
| 采矿产出（矿点剩余减少=地面新增） | 4 | 7 | 12 | 随倍率增长；2x 差 1 周期为帧量化容差内，产出无丢失/重复 |
| 食物消耗 | 0.013889 | 0.027778 | 0.041667 | 1:2:3 |
| 精力消耗 | 0.006667 | 0.013333 | 0.020000 | 1:2:3 |
| 植物生物量增量 | 0.387 | 0.650 | 1.762 | 按模拟时间增长；受 0.25s tick 与 chunk 轮询量化 |

Pause 冻结：暂停后连续 12 帧，模拟时间、移动位置、工作进度、矿点剩余、食物、精力、生物量全部不变；Resume 后 80 帧内时间、移动、采矿、需求、生态均重新推进。该 suite 共 28 条断言，28/28 PASS，exit=0。

### 命令与结果

headless 命令统一为：

```bash
APPDATA=<isolated> <BIN> --headless --path <worktree>/godot <scene> -- [args] --uf-suite-id=<name>
```

| suite | scene / 关键参数 | exit | 断言 | 结论 |
| --- | --- | ---: | --- | --- |
| import | `--headless --path .../godot --import` | 0 | — | PASS（stderr 有既有解析错误，见下） |
| speed_behavior | `player_hud_test.tscn --uf-hud-mode=speed_behavior` | 0 | 28/28 | PASS |
| headless_player_hud | `player_hud_test.tscn` | 0 | 56/56 | PASS |
| headless_simulation_clock | `simulation_clock_test.tscn` | 0 | 27/27 | PASS |
| headless_rest_loop | `rest_loop_test.tscn` | 0 | 83/83 | PASS |
| headless_plant_ecology | `plant_ecology_test.tscn` | 0 | 116/116 | PASS |
| headless_persistence | `persistence_test.tscn` | 0 | 178/178 | PASS |
| headless_autonomous_work | `autonomous_work_test.tscn` | 0 | 75/75 | PASS |
| headless_autonomous_work_dup | `autonomous_work_duplicate_test.tscn --uf-work-mode=dup` | 0 | 2/2 | PASS |
| headless_work_identity | `work_identity_test.tscn` | 0 | 120/120 | PASS |
| headless_work_identity_roster | `work_identity_roster_test.tscn --uf-identity-mode=roster` | 0 | 26/26 | PASS |
| headless_ux01 | `ux01_test.tscn` | 0 | 83/83 | PASS |
| headless_camera | `camera_control_test.tscn` | 0 | 57/57 | PASS |
| headless_readability | `readability_test.tscn` | 0 | 69/69 | PASS |
| headless_build | `build_test.tscn` | 0 | 66/66 | PASS |
| headless_building_research | `building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a` | 0 | 201/201 | PASS |
| headless_placement_legality | `placement_legality_test.tscn` | 2 | 17/25 | FAIL（Issue #52 既有基线，见下） |
| gui_1280x720 | `player_hud_test.tscn --windowed --resolution 1280x720 --position 0,0 -- --uf-hud-window=1280x720` | 0 | 92/92 | PASS |
| gui_900x600 | 同上，`900x600` | 0 | 92/92 | PASS |

存档重置相关断言位于 `headless_player_hud` / `headless_building_research` / `headless_persistence` 内，均随对应 suite PASS；存档写入全部落在隔离 APPDATA。

### GUI 实值与截图

- 1280×720：`[HUD_WINDOW] screen=(1920, 1080) window=(1280, 720) viewport=(1280.0, 720.0) requested=(1280, 720)`
- 900×600：`[HUD_WINDOW] screen=(1920, 1080) window=(900, 600) viewport=(900.0, 600.0) requested=(900, 600)`
- 截图目录：
  - `runs/head-473ba239af07/gui_1280x720/shots/issue72_*.png`
  - `runs/head-473ba239af07/gui_900x600/shots/issue72_*.png`
- 关键截图：`issue72_04_management_and_colonists.png`、`issue72_05_time_controls_paused.png`、`issue72_06_time_controls_speed_3x.png` 均非空；时间控件完整留在 viewport 内且位于状态行上方。

### stderr 中仍存在的问题

- 所有 suite 均有 `ERROR: Capture not registered: 'beehave'.`、退出时 ObjectDB 泄漏警告与 `resources still in use at exit`；既有引擎/插件清理问题，本轮未修复。
- `import.stderr.log` 仍报告 `res://scripts/world/power_grid.gd` 的三处静态函数解析错误（既有问题），本轮未修改该脚本。
- `persistence` / `building_research` / `autonomous_work_dup` 中的 `WorldSave ... load failed`、`rename error 1`、重复 colonist id 等错误均为测试主动注入的损坏存档/失败写入/重复 id 路径，属于预期失败证据。
- 观察项（非断言失败）：GUI 截图中 `2x` 按钮显示为 `2 倍`，来自模板插件 `menus_translations.csv` 的既有翻译键，与 `1x` / `3x` 不一致；本轮未改动产品本地化表。

### 生产代码缺陷与最小修复

- 时间控件按钮行的最小宽度大于原 offset 盒，导致面板右缘溢出 1280×720 与 900×600，3x 按钮落在 viewport 外而无法点击。`player_hud.gd` 改为按实测最小尺寸定位右/下边缘并保持在 GroundLine 上方；提交 `473ba23`。
- 修复前的行为测试本身通过；未发现倍率消费者在移动、工作、需求、生态上的生产缺陷，因此没有改动模拟规则。
- headless 场景使用 64×64 合成 viewport，无法容纳任何桌面 HUD 面板；真实窗口布局断言只在两个 GUI suite 中执行，并在驱动中注明。

### 未完成/基线红

- `headless_placement_legality`：17/25、exit=2，与 `docs/technical/evidence/issue-52/regressions/baseline_summary.txt` 一致，是本轮之前已存在的本地化断言基线，不是 UX-02B 新回归；本轮未修复。
- 未合并 PR、未关闭 Issue，PR 保持 Draft。
