# PR #71 本地验收记录（Godot 4.7.2 / Windows）

## 当前状态

**PENDING — 尚无 Godot 运行证据。** 本文件目前只定义待执行的验收范围与命令，不代表任何测试已通过。

- PR：[#71 UX-02A management entry points and colonist strip](https://github.com/Love-DC/Unbroken-Frontier/pull/71)（Draft）
- Issue：[ #70 UX-02A](https://github.com/Love-DC/Unbroken-Frontier/issues/70)
- 代码验收基线 HEAD：`a573e816cb1a5ca7f2c5e3e6e40c555f26b3a2dc`
- 分支：`feat/issue-70-ux02a-player-entry-strip`
- PR base：`main`（PR #69 已合并；本 PR 已 retarget 到当前 main）
- Godot：要求 `4.7.2.stable.official.ed1daf0bf`
- 引擎：`D:/工具/Godot_v4.7.2-stable_win64_console.exe`

当前代码验收基线包含工具栏输入隔离、响应式布局、动态殖民者条，以及 Architect 打开期间收起/关闭后恢复殖民者详情卡的修正；另已删除 UX-02A 新增代码块中重复的 `roster_visible()`，保留原有单一接口实现。此修复提交为 `a573e816...`。后续若只修改本文件或其他验收证据，必须保留本次实际被测代码 HEAD，不可将 evidence-only commit 描述成重新运行过 Godot。

## 隔离要求

使用独立 worktree，不触碰用户正常工作目录。每个 Godot 进程使用独立 APPDATA；不要继承 Windows 用户的真实 Godot 用户数据目录。

示例路径（可按本机空闲位置调整）：

```bash
BIN='D:/工具/Godot_v4.7.2-stable_win64_console.exe'
PROJ='E:/UF-PR-Validation/pr71/godot'
EV='E:/UF-PR-Validation/pr71/docs/technical/evidence/pr-71-local-acceptance'
ISO='E:/UF-PR-Validation/pr71-iso'
mkdir -p "$EV" "$ISO"
```

建议用下面的 helper 保留每个进程独立 stdout、stderr、exit code 和 APPDATA：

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

运行前记录：

```bash
git rev-parse HEAD > "$EV/checkout-head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1
```

记录实际 checkout HEAD，并确认从代码验收基线 `a573e816...` 到 checkout HEAD 的差异仅包含本验收文档和运行结果证据文件，没有运行时代码、测试驱动或资源变化。若代码/测试驱动变化，先更新基线与本文件，再重新执行完整受影响验收。

## 1. 导入与 headless 回归

先导入，再运行正式 HUD、可读性和受影响系统：

```bash
run_godot import --headless --path "$PROJ" --import
run_godot headless_player_hud --headless --path "$PROJ" res://scenes/dev/player_hud_test.tscn
run_godot headless_readability --headless --path "$PROJ" res://scenes/dev/readability_test.tscn
run_godot headless_work_identity --headless --path "$PROJ" res://scenes/dev/work_identity_test.tscn
run_godot headless_work_identity_roster --headless --path "$PROJ" res://scenes/dev/work_identity_roster_test.tscn
run_godot headless_ux01 --headless --path "$PROJ" res://scenes/dev/ux01_test.tscn
run_godot headless_camera --headless --path "$PROJ" res://scenes/dev/camera_control_test.tscn
run_godot headless_build --headless --path "$PROJ" res://scenes/dev/build_test.tscn
run_godot headless_building_research --headless --path "$PROJ" res://scenes/dev/building_research_test.tscn
run_godot headless_placement_legality --headless --path "$PROJ" res://scenes/dev/placement_legality_test.tscn
```

每个 suite 必须同时检查真实进程 exit code 与 stdout 中的断言摘要；只有日志文字不能替代 exit code。保留完整日志，不要只复制末尾摘要。

## 2. 正式 GUI：1280×720

```bash
mkdir -p "$EV/gui_1280x720/shots"
run_godot gui_1280x720 --path "$PROJ" --windowed --resolution 1280x720 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=1280x720 \
  --uf-hud-shot-prefix="$EV/gui_1280x720/shots/issue70_"
```

验收并记录：

- `[HUD_WINDOW]` 的实际 viewport 必须是 1280×720；同时记录 screen/window/viewport 三个实值。
- Build 按钮实际打开/关闭现有 Architect。
- Colonists / Work 按钮实际打开/关闭现有名册。
- 两种按钮点击均不改变世界选择或镜头，不产生底层世界输入。
- 滚轮经过管理工具栏或殖民者条不会缩放世界镜头（有单独断言）。
- 名册打开时殖民者条隐藏，名册不与工具栏重叠且完整留在 viewport 内。
- 点击 Colonist1 后选择发生变化，但 Camera2D 位置、缩放和 follow 状态不变。
- 收窄殖民者条后出现水平滚动，并能将后续殖民者条目滚动到可见区域。
- 英文与简体中文显示正确；检查截图目录中的关键 HUD 状态图，至少包含 `issue70_04_management_and_colonists.png`，并确认所有截图文件非空。

## 3. 正式 GUI：900×600

```bash
mkdir -p "$EV/gui_900x600/shots"
run_godot gui_900x600 --path "$PROJ" --windowed --resolution 900x600 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=900x600 \
  --uf-hud-shot-prefix="$EV/gui_900x600/shots/issue70_"
```

实际 viewport 必须为 900×600。重点检查：工具栏与殖民者条不遮挡右侧摘要；Architect 面板从殖民者条下方开始；打开名册时名册完整处于 viewport 内；中文文本不溢出；滚动条及命中区域可用。若系统无法提供指定尺寸，记录 screen/window/viewport 实值并判定该尺寸验收未通过，不能用启动参数替代实际尺寸。

## 4. 结果表（待填）

| 阶段 | 测试 HEAD | Godot | exit | 断言摘要 | 结论 |
| --- | --- | --- | ---: | --- | --- |
| import | — | — | — | — | PENDING |
| headless player HUD | — | — | — | — | PENDING |
| headless readability | — | — | — | — | PENDING |
| headless work identity / roster | — | — | — | — | PENDING |
| headless UX-01 | — | — | — | — | PENDING |
| headless camera | — | — | — | — | PENDING |
| headless build / research / placement | — | — | — | — | PENDING |
| GUI 1280×720 | — | — | — | — | PENDING |
| GUI 900×600 | — | — | — | — | PENDING |

## 5. 交付边界

- 只把真实执行过的 suite 标为 PASS；失败、超时、未运行分开记录。
- 截图、stdout、stderr、exit code、Godot 版本、APPDATA 路径和精确测试 HEAD 一起提交到本目录。
- 本地存档必须处于隔离 APPDATA；不得使用或覆盖用户日常存档。
- 未完成上述验收前，PR #71 必须保持 Draft；不得将 PR #69 的测试证据当成本 PR 的 UI 验收证据。


## 2026-12-08 integration gate before local acceptance

A fresh GitHub compare against current `main @ 7243441cbaa468eccc117b6fe5b3b012566a7451` shows this branch is **diverged: 25 commits ahead / 12 behind**, with merge base `fea97a06ffdd645d119b6de9013561c5a6811d70`.

The main-side changes since that merge base are documentation-only (SDD index/spec status, implementation gap review, consistency review, and 2D visual-direction decision). The PR-side changes are this acceptance handoff plus the UX-02A localization, HUD, and test-driver files. There are **no overlapping changed paths** between the two sides at this fetched state. Still, integrate the latest fetched main before runtime acceptance so the test HEAD represents the current base.

Required order:
1. Fetch again and record exact current `origin/main` and PR branch HEAD; do not assume the SHAs above remain current.
2. Create a fresh isolated worktree on `feat/issue-70-ux02a-player-entry-strip`.
3. Merge latest `origin/main` with a no-ff merge (no rebase, no force-push). Resolve only real conflicts; preserve both the UX-02A UI and all latest main documentation.
4. Record the merge commit and verify the worktree is clean.
5. Run the full Godot 4.7.2 matrix below on that exact merge commit with isolated per-process APPDATA. Do not treat the earlier source baseline `a573e816` or evidence-only commits as proof of the integrated HEAD.
6. Commit all new logs, screenshots, manifests and the final report to the PR branch. Keep PR Draft; do not merge.

