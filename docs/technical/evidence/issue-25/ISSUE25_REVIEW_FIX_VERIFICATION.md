# PR #26 / Issue #25 独立审查问题修复：实现与本地验证

**状态：** 两项审查问题已修复 · 本地已验证（**不是** CI 结果）
**分支：** `feat/issue-25-free-camera`
**上一轮验证 HEAD：** `6ec08163f7f63b0fb7f225474b4ab89364acadd1`
**本轮代码 HEAD：** `729c808`（`3c0c5b3` 修 F 聚焦，`729c808` 修回归脚本）
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`
**系统：** Windows `10.0.26300`，视口 1280×720
**GitHub Actions：** 本分支仍无 workflow run。以下全部是本机真实运行结果，不能表述为 CI 通过。

上一轮报告 `ISSUE25_CAMERA_VERIFICATION.md` 与 `cam_01…cam_11` 截图、`regression/` 原始日志全部保留未覆盖；本轮新增证据都在 `review_fix/`。

---

## 1. 结论

| 审查项 | 修复 | 验证 |
|---|---|---|
| 问题 1：`focus_selected()` 不关闭持续跟随 | `godot/scripts/dev/colony_exploration.gd` 中 `focus_selected()` 调用 `disable_camera_follow()` | 镜头专项 GUI **57/57**；负向对照（回退该行）**55/57**，恰好失败在两条跟随断言上 |
| 问题 2：`run_regression.sh` 吞掉失败退出码 | 逐套记录退出码 + 累计失败 + 末尾 `exit 1`，判定不依赖日志字符串 | 自检：全通过 → 脚本 `exit 0`；单套 `exit 7` → 脚本 `exit 1` 且汇总行列出 `FAIL nav_full exit=7`；真实 15 套 → `exit 0`、819 条断言 |

- 镜头专项 GUI：**57/57 通过**（原 48 项 + 新增 9 项，真实键盘 / 鼠标输入，非直接调用 API）。
- 15 套回归：**15/15 `exit=0`，819 条断言 0 失败**，脚本自身 `REGRESSION_EXIT=0`。
- 数据安全：两轮运行均在隔离的 Godot user data 目录（`E:/UF-iso/issue25-reviewfix`）；真实用户数据 87 个文件 md5 清单前后一致（仅快照时间戳行不同），`saves/default/world.json` 仍为 `c69b5c6ec9db58657652d5895d1f0fb5`。
- stdout/stderr：本轮回归 30 份日志的错误 / 警告集合与上一轮 28 条完全相同，**无新增**脚本解析错误或运行时错误。

---

## 2. 问题 1：F 键必须彻底一次性聚焦

### 2.1 改动

`godot/scripts/dev/colony_exploration.gd`（+5 / −2 行：一行实际逻辑 + 注释扩写，`3c0c5b3`）：

```gdscript
## One-shot re-centre on the selection (the F key). It never enables follow, and
## it clears a follow that is already running: F must be one-shot even when the
## scene or the player had continuous follow switched on, otherwise the next
## frame would drag the camera along with the colonist again.
func focus_selected() -> bool:
	if _camera == null or _selected == null:
		return false
	_camera.global_position = (_selected as Node2D).global_position
	disable_camera_follow()
	return true
```

`_process()` 里的跟随快照仍只在 `_camera_follow` 为真时执行，因此 F 之后下一帧不会再回贴殖民者。默认行为不变：`enable_camera_follow` 仍是 `false` 种子，运行时没有任何自动置真的路径；WASD / 中键 / 滚轮路径未改，它们本来就调 `pan_camera()` / `zoom_camera()` → `disable_camera_follow()`。

### 2.2 新增真实 GUI 用例（第 7b 节，`camera_control_driver.gd` +82 行）

刻意从「跟随已开启」的状态进入，并且先让殖民者走一段，使「镜头被带着走」在 F 之前可观测、F 之后可证伪：

| # | 步骤 | 真实输入 | 断言 | 实测 |
|---|---|---|---|---|
| 1 | 显式开启跟随 | `set_camera_follow(true)`（测试唯一直接调用的 API，审查要求如此） | follow 已开启 | `camera_follow_enabled=true` |
| 2 | 跟随先吸附到选中者 | — | 镜头 == 殖民者 | `(40.00006,120.0)` vs `(40.00006,120.0)` |
| 3 | 跟随状态下右键移动 | 真实右键 `push_input` | 命令被接受 | `ok=true`，path `(2,7)→(7,3)`，6 格 |
| 4 | 等殖民者走完 | — | 镜头确实跟着走了 | 殖民者移动 97.65，镜头移动 97.65 |
| 5 | 发送真实 F 键 | `Input.parse_input_event(KEY_F)` 按下 + 抬起 | 镜头落到殖民者 | `(120.0001,63.99997)` vs 同值 |
| 6 | — | — | **follow 已关闭** | `camera_follow_enabled=false` |
| 7 | 再右键命令移动 | 真实右键 | 命令被接受 | `ok=true`，path `(7,3)→(1,8)`，7 格 |
| 8 | 等殖民者走完 | — | 殖民者确实走开 | `(120.0001,63.99997)` → `(24.00012,136.0)` |
| 9 | — | — | **镜头仍停在 F 的位置** | `(120.0001,63.99997)` → `(120.0001,63.99997)` |

截图：`review_fix/cam_09b_focus_clears_follow.png`（F 之后、跟随已关闭）。
第 3、7 步用 `_command_walk()` 依次尝试几个偏移量直到导航接受，避免把"某个格子恰好不可走"误判成镜头问题。

### 2.3 负向对照（证明用例不是空跑）

把 `colony_exploration.gd` 临时回退到 `6ec0816`（即不含 `disable_camera_follow()`），同一份驱动跑一遍：**55/57**，失败的正好是

```
FAIL | F turns the running follow off | camera_follow_enabled=true
FAIL | the camera stays at the F focus spot after that walk | (120.0001, 63.99997) -> (24.00012, 136.0)
```

即被跟随拖到了殖民者的新位置 `(24,136)`。证据：`review_fix/negative_control/camera_gui_report.json`、`run.log`（`exit=2`）。
跑完后已 `git checkout HEAD --` 还原，工作区无残留改动。

---

## 3. 问题 2：回归脚本必须正确传播失败状态

### 3.1 改动（`docs/technical/evidence/issue-25/run_regression.sh`，+51 / −6 行，`729c808`）

1. `run()` 内 `code=$?` 立即取子进程状态；退出码写入三处：原有 `stdout.log` 尾部、新增 `<name>.exit` 文件、内存数组 `SUITE_CODES`。
2. `FAILED` / `TOTAL` 计数器累计；`run()` 以 `return 0` 结尾，避免把函数自身状态误当结果。
3. 汇总表逐套打印 `PASS/FAIL <name> exit=<code>`；`[*_RESULT]` 标记只作为**附加上下文**打印，判定只取退出码。
4. 末尾：`FAILED != 0` → `exit 1` 并打印 `REGRESSION FAIL: N of 15 suites exited non-zero`；否则 `exit 0`。
5. 15 套测试与全部命令行参数逐字未改（`eco_*` 4 套、`sd01_*` 5 套、`mvp01_auto`、`clock_full`、`nav_full`、`mvp02a_persist`、`mvp02b_ore`、`mvp02c_a`）。

`bash -n` 通过。

### 3.2 退出码自检（合成假测试，**不是** Godot 结果）

用 `BIN` 指向临时假脚本（`.workbuddy/tmp/fake_godot_{pass,fail}.sh`），只验脚本行为：

| 场景 | 假二进制行为 | 脚本实际结果 |
|---|---|---|
| 全通过 | 15 次都 `exit 0` | `REGRESSION PASS: all 15 suites exited 0`，**脚本 exit 0** |
| 单套失败 | 仅 `navigation_test` 那套 `exit 7`，其余 0 | `[FAIL] nav_full exit=7`，汇总行 `FAIL nav_full           exit=7`，`REGRESSION FAIL: 1 of 15 suites exited non-zero`，**脚本 exit 1**；`nav_full.exit` 内容为 `7`，stderr 文件保留了假脚本写入的内容 |

两份 transcript：`review_fix/regression_selfcheck_pass.log`、`review_fix/regression_selfcheck_fail.log`；说明见同目录 `regression_selfcheck_README.md`。假运行的逐套日志放在 `.workbuddy/tmp/selfcheck_*`，刻意不放进证据目录，避免与真实 Godot 证据混淆。

### 3.3 真实 15 套回归

命令（隔离用户数据）：

```bash
APPDATA="E:/UF-iso/issue25-reviewfix" \
PROJ=E:/Unbroken-Frontier-25/godot \
OUT=E:/Unbroken-Frontier-25/docs/technical/evidence/issue-25/review_fix/regression \
  bash docs/technical/evidence/issue-25/run_regression.sh
```

`review_fix/regression_run.log` 头部记录 `HEAD=729c80885300ad329774d85b73aa2e67327433f7`、`engine=4.7.2.stable.official.ed1daf0bf`；尾部 `REGRESSION PASS: all 15 suites exited 0`、`REGRESSION_EXIT=0`。断言合计：

| 套件 | 断言 | 套件 | 断言 |
|---|---|---|---|
| `eco_full` | 116 | `mvp01_auto` | 31 |
| `eco_legacy` | 12 | `clock_full` | 27 |
| `eco_broken` | 8 | `nav_full` | 31 |
| `eco_shot` | 7 | `mvp02a_persist` | 178 |
| `sd01_full` | 75 | `mvp02b_ore` | 150 |
| `sd01_verify` | 5 | `mvp02c_a` | 166 |
| `sd01_broken` | 4 | | |
| `sd01_dup` | 2 | | |
| `sd01_shot` | 7 | **合计** | **819，0 失败** |

---

## 4. 镜头专项 GUI 测试（重跑）

```bash
APPDATA="E:/UF-iso/issue25-reviewfix" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --path . \
  res://scenes/dev/camera_control_test.tscn -- \
  --uf-cam-out=E:/Unbroken-Frontier-25/docs/technical/evidence/issue-25/review_fix \
  --uf-cam-shots --uf-cam-head=729c808
```

`review_fix/camera_gui_report.json`：`total=57`、`passed=57`、`failures=[]`、`duration_ms=12474`、`head=729c808`、`engine=4.7.2-stable (official)`。原有 48 项全部保持通过（默认不跟随、D 平移、对角 `39.46 / −39.46`、中键 `(164,92)→(−164,−92)`、缩放锚点漂移 0.0001 px、3.0/0.5 边界、F 后殖民者 `(120,56)→(40,120)` 镜头不动、离屏工作 ore `3→0` 且 pin 释放为 `[]`）。截图 `cam_01…cam_11` + 新增 `cam_09b`。

日志尾部仍有 `ERROR: Capture not registered: 'beehave'.` —— 上一轮日志同样存在，属既有退出期提示，与本轮改动无关。

---

## 5. 数据安全

- 两次运行都设置 `APPDATA=E:/UF-iso/issue25-reviewfix`；Godot 在其中生成了 `Godot/app_userdata/Unbroken Frontier/…`，说明 `user://` 确实被重定向。
- 真实目录 `C:/Users/25697/AppData/Roaming/Godot/app_userdata/Unbroken Frontier`：
  - 运行中快照 `real_userdata_manifest_during.txt`（87 文件）与运行后 `real_userdata_manifest_after.txt`（87 文件）逐文件 md5 相同，唯一差异是文件头的时间戳行；
  - 目录内最新 mtime 仍是 `2026-12-03 20:31:13`，早于本轮 23:00 之后的全部运行；
  - `saves/default/world.json` = `c69b5c6ec9db58657652d5895d1f0fb5`，与 PR #24 轮记录的默认存档一致。
- 本轮未修改存档格式、`chunk_streamer.gd` 的 pin 机制、`addons/`。

---

## 6. 未执行 / 未覆盖

1. **没有 CI**：本分支无 workflow run，`gh` 亦不可用；以上均为本机 Windows + 真实 GPU 结果。
2. 未在 Linux / macOS、未在 4.6 或其它 Godot 版本复跑。
3. 镜头专项测试依赖真实渲染窗口（`--uf-cam-shots` 截图需要 `frame_post_draw`），未做 headless 版本。
4. 负向对照只回退了 `focus_selected()` 一处，用来证明用例有效性，不作为回归证据保存到 `regression/`。
5. 既有、未处理项（与本次审查无关）：`godot/scripts/world/power_grid.gd` 引用尚未合入分支的 `BuildingTypes.power_*`，全仓无引用；MVP-01 证据脚本仍需显式 `set_camera_follow(true)` 才能在独立镜头下制造区块卸载。

---

## 7. 证据文件

| 路径（`docs/technical/evidence/issue-25/review_fix/`） | 内容 |
|---|---|
| `camera_gui_report.json` | 57 项断言明细、引擎 / 视口 / HEAD |
| `camera_gui_run.log` | 完整 stdout（含每次点击、拖拽、缩放坐标） |
| `cam_09b_focus_clears_follow.png` | 新增 F 场景截图 |
| `cam_01…cam_11_*.png` | 重跑的原有 11 张截图 |
| `negative_control/` | 回退修复后的对照运行（`exit=2`，2 条跟随断言失败） |
| `regression_run.log` | 15 套逐项 PASS/FAIL、汇总、`REGRESSION_EXIT=0` |
| `regression/*.stdout.log`、`*.stderr.log`、`*.exit` | 每套独立输出与退出码 |
| `regression_selfcheck_pass.log` / `_fail.log` / `_README.md` | 脚本退出码传播自检（合成，非 Godot） |
| `real_userdata_manifest_during.txt` / `_after.txt` | 真实用户数据 87 文件 md5 清单 |

上一轮证据（未改动）：`../ISSUE25_CAMERA_VERIFICATION.md`、`../camera_gui_report.json`、`../cam_01…cam_11`、`../regression/`。
