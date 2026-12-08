# PR #66 main 集成后最终本地验收报告 — 测试 HEAD `2f78aefa31b50cd522310ea6d7162bdb6990ff51`

## 结论：PASS（main 集成后通过验收标准）

本轮将最新 `origin/main` 以 merge 方式合入 PR #66 分支，并在合并后的精确 HEAD 上用 Godot 4.7.2 完成本地实测。所有结果绑定测试 HEAD `2f78aef...`，与历史基线 `fce9415` 的 PASS 明确区分；`head-fce9415/` 证据未被覆盖或删除。

## 集成信息

| 项目 | 值 |
| --- | --- |
| 合入的 main | `7243441cbaa468eccc117b6fe5b3b012566a7451`（fetch 后核对，与任务一致，未假定停留） |
| merge 前 PR HEAD | `16a372013e88ab3ffe7fb1128142e27aa4946dc9`（fetch 后核对，与任务一致） |
| merge commit（最终测试 HEAD） | `2f78aefa31b50cd522310ea6d7162bdb6990ff51` |
| merge 双亲 | `16a3720...` + `7243441...` |
| merge base | `b9e5024c12745b58ea007113735a05c46257d387` |
| 冲突 | **无冲突**（PR 与 main 相对 merge base 改动文件无重叠；`git merge` 自动完成） |
| 合并方式 | `git merge --no-ff`（未 rebase、未 force-push） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 隔离 worktree | `E:/UF-PR-Validation/pr66-merge`（未用损坏的 `E:/Unbroken-Frontier`） |
| 隔离 APPDATA | `E:/UF-PR-Validation/pr66-merge-iso/<阶段>/appdata`（每进程独立） |

### #50 关键行为在合并结果中核实保留

- `player_text.gd:115/138`：`state == "moving" or state == "manual moving"` → `_t("Walking")`。
- `player_text.gd:146/170`：`manual moving` 作为玩家命令单独处理，`colonist_detail()` 返回 `Manual move`。
- 自动工作移动显示具体工作名：测试驱动 `building_record()` 补齐 `building_type`，与正式 HUD 路径一致。
- main 中其他 HUD、UX 和游戏逻辑均保留（merge 无冲突、无手工回退）。

## 结果明细（退出码 + 结构化断言双重判定）

| 阶段 | exit | 结构化断言摘要 | 结果 |
| --- | ---: | --- | --- |
| 资源导入 | 0 | 导入完成；stderr 非空，见「stderr 遗留诊断」 | PASS（诊断非阻断） |
| headless `player_hud_test.tscn` | 0 | `[MVP03_HUD_RESULT] ok=true passed=44/44 mode=full` | PASS |
| headless `readability_test.tscn` | 0 | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |
| GUI `player_hud_test.tscn` 1280×720 | 0 | `[MVP03_HUD_RESULT] ok=true passed=58/58 mode=full` | PASS |

不以日志 PASS 字样单独判定；四项均同时核对真实 exit code 与结构化断言摘要。

## GUI 真实 viewport

`[HUD_WINDOW] screen=(1920, 1080) window=(1280, 720) viewport=(1280.0, 720.0) requested=(1280, 720)`

实际 viewport 为 **1280×720**（非仅凭启动参数）。

## 真实鼠标输入验证

GUI 由 viewport 输入事件发送真实左键/右键，未直接调用 `command_selected_move()`：

| 检查 | 断言 | 结果 |
| --- | --- | --- |
| 左键选择殖民者 | `issue50_real_left_click_selects_colonist selected=0` | PASS |
| 右键下达移动命令 | `issue50_real_right_click_starts_manual_move state=manual moving` | PASS |
| 移动中 Walking + Manual move | `issue50_gui_shows_walking_and_manual_move`（`Colonist0 - Walking`、`Manual move`） | PASS |
| 抵达后恢复 Idle | `issue50_manual_move_returns_to_idle reached=true state=idle` | PASS |
| 自动工作仍显示具体工作名 | `automatic_work_movement_keeps_specific_job display=Building Wood Wall` | PASS |

## 四张截图核验

全部生成、非空、真实分辨率 1280×720，关键画面已查看且与断言一致：

| 文件 | 尺寸 | 字节数 | 画面确认 |
| --- | --- | ---: | --- |
| `issue50_selected_before_move.png` | 1280×720 | 201987 | 已生成 |
| `issue50_automatic_work_moving.png` | 1280×720 | 131238 | 已查看：`Colonist0 - Building Wood Wall` |
| `issue50_manual_moving.png` | 1280×720 | 204980 | 已查看：`Colonist0 - Walking` + `Manual move` |
| `issue50_manual_move_idle.png` | 1280×720 | 191937 | 已查看：`Colonist0 - Idle`，无 `Walking` |

## stderr 遗留诊断（如实记录，非干净）

所有 stderr 完整保存在对应 `*.stderr.log`，未删改：

- **导入**（`import.stderr.log`，128 行）：多条 `Cannot open file / Failed loading resource` 指向 `res://addons/maaacks_game_template/.../menus_translations.{en,fr,zh_CN,zh_TW}.translation` 与 `res://localization/unbroken_frontier.{en,zh_CN,zh_TW,fr}.translation`；以及历史遗留的 `power_grid.gd:53-55` 三条 `BuildingTypes.power_supply()/power_demand()/is_power_conduit()` 解析错误；末尾有 `Canceling suspended execution of "_check_all_registered_plugins" due to a script reload` 警告。均为历史遗留/插件资源问题，不影响导入 exit=0 与后续测试。
- **headless 与 GUI**（各 6 行）：`ERROR: Capture not registered: 'beehave'.`、`WARNING: N ObjectDB instances were leaked at exit`、`ERROR: 3/4 resources still in use at exit`。属退出期诊断，非断言失败。

## 边界声明

- 未修改 main；未合并 PR #66；PR 保持 Draft/open。
- 未覆盖正常工作目录或用户正常存档；所有 Godot 进程使用隔离 APPDATA，路径记录在各自 manifest。
- 未删除历史失败记录与 `head-fce9415/` 证据。
- 未把旧基线 `fce9415` 的结果冒充本次 main 集成后的结果；本轮全部结果绑定 `2f78aef...`。
