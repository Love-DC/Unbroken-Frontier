# PR #39：放置合法性 + 玩家可见 Architect 面板（第二轮复审修复）

**分支：** `feat/mvp-03-build`（未合并，未创建/关闭 PR，未改 PR #38）
**本轮起始远端 HEAD：** `410e03040375052ff750ded6feac63a0fd9bed60`
**代码测试 HEAD：** `cc091fdfcee21b644202df3b980e445ba6c79709`
**证据提交 HEAD：** `bd48cdcdb1eecbc047215302d9217a20afe7ff43`
**最终远端 HEAD：** 见交付回复 / `git ls-remote refs/heads/feat/mvp-03-build`
**依据：** ChatGPT 第二轮独立复审意见；Issue #34 与
`docs/production/specs/building-and-construction.md` §4、§9

全部测试使用隔离 `APPDATA`，记录真实进程退出码（`*.exit`）、stdout/stderr、驱动结果行和 `[FAIL]` 计数；不触碰真实玩家存档。

---

## 1. 本轮修改范围

| 文件 | 改动 |
| --- | --- |
| `godot/scripts/world/colony_state.gd` | `_construction_access()` 从四邻格扩到八邻格，与实际施工 `APPROACH_ORDER` / `_plan_adjacent()` / `_is_adjacent_to()` 一致；拒绝文案改为 “no usable construction position”，不再把局部通行检查描述成全局路径保证。其余 `can_place()` 闸门未变。 |
| `godot/scripts/ui/player_hud.gd` | 正式 PlayerHUD 新增可见 `ArchitectPanel`：菜单态显示分类、数字键行、建筑名、材料费用、当前选择；放置态显示建筑类型/名称、坐标、操作说明、可放置状态以及 `status_text()` 的实际拒绝原因；关闭后隐藏。数据全部来自控制器 `architect_status()`，HUD 不保存第二份建筑状态。 |
| `godot/scripts/dev/placement_legality_driver.gd` | 专项从 23 项扩展到 25 项：封闭八邻格的负向用例，以及“四正交格封闭、对角施工位可用”的正向用例；正向用例另用真实 `NavigationService.find_path()` 证明该对角格可达。 |
| `godot/scripts/dev/acceptance_driver.gd` | 新增 `--uf-accept-mode=hud` 图形窗口流程：只用真实 B / 数字键 / 鼠标点击输入，断言读取正式 PlayerHUD 的 `visible_text()` 和面板可见性，而非 `architect_status()` 返回值；输出 `user://hud_architect_report.json`。原有 `full` / `verify` 检查项与数量不变。 |

未改 ColonyState schema v3、WorldSave 根版本、cargo、树木/木材、施工、研究实现。
没有建立新寻路系统或修改寻路算法。

---

## 2. 放置合法性专项（headless）

```bash
APPDATA="E:/UF-mvp03/.ufapp/round2-placement" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless \
  --path "E:/UF-mvp03/godot" res://scenes/dev/placement_legality_test.tscn \
  -- --uf-head=cc091fdfcee21b644202df3b980e445ba6c79709
```

- 真实退出码：`0`（`placement_legality.exit`）
- 驱动结果：`ok=true passed=25/25`，`[FAIL]` 计数 0
- 日志：`placement_legality.stdout.log` / `placement_legality.stderr.log`

关键断言：

- `sealed_by_walls_rejected`：四周 **八个** 邻格全部用已完工墙体封死，拒绝原因
  `no usable construction position around the footprint at (5,5)`。
- `diagonal_work_tile_accepted`：仅封四个正交格，保留对角工作格 `(4,4)`，蓝图允许放置。
- `diagonal_work_tile_reachable_by_navigation`：`NavigationService.find_path((3,4),(4,4))`
  返回 `status=ok`，路径 `[(3,4),(4,4)]`，并遵守禁止切角规则。
- 原有海洋/深水、地形数据不可用、合法陆地、研究台交互格、真实 `ChunkData` 腐化标记、
  2×1 footprint、预览无副作用、提交重新校验、失败前后完整状态签名不变、重叠/越界
  等 23 项继续通过。

stderr 仅有 Godot 退出时的已知 `beehave` capture / ObjectDB 噪音，无 SCRIPT ERROR。

---

## 3. 正式 PlayerHUD 真实窗口输入测试

```bash
APPDATA="E:/UF-mvp03/.ufapp/round2-hud" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
  --path "E:/UF-mvp03/godot" res://scenes/dev/acceptance_test.tscn \
  -- --uf-accept-mode=hud --uf-save-slot=mvp03_hud \
     --uf-accept-shot-prefix="E:/UF-mvp03/docs/technical/evidence/mvp-03-placement-legality/screenshots/hud/"
```

- 真实退出码：`0`（`hud_architect.exit`）
- 驱动结果：`ok=true passed=24/24`，`[FAIL]` 计数 0
- 日志：`hud_architect.stdout.log` / `hud_architect.stderr.log`
- 截图：`screenshots/hud/`，5 张 PNG（菜单、放置、合法位置、非法原因、关闭）

所有流程步骤由真实输入触发（B、数字键 2、鼠标移动、左键点击、再次 B）；没有用
`choose_building()` / `place_blueprint_at()` 等业务 API 代替玩家输入。断言读取的是
PlayerHUD 节点自身 `visible_text()` 和面板可见性。

玩家实际可见文本摘录：

```text
ARCHITECT MENU
Categories: Structure * | Function
[1] Wood Door   3 wood.log  5s   < selected
[2] Wood Wall   2 wood.log  4s
Selected: Wood Door (structure)
Structure > Wood Door   [1..2]  Tab: category  B: close
1-9 pick   Tab category   Enter choose   B/Esc close
```

```text
PLACING Wood Wall (wood_wall)
Placing wood_wall at (0,1)   blocked: footprint overlaps building 'building:1' at (0,1)
Cannot place here
LMB: place   RMB/Esc: back   B: close
```

覆盖：B 打开、分类与数字键行、名称和材料费用、选择标记、键位说明、数字键进入放置、
坐标与操作说明、合法状态、真实点击落蓝图、重叠时显示具体拒绝原因、再次 B 隐藏面板；
菜单文本通过 `PlayerTextScript.is_player_facing()` 检查，不含开发者诊断数字。

---

## 4. MVP-03 真实图形窗口验收（保持 42/42）

`full` 与 `verify` **串行**且共用 `APPDATA=E:/UF-mvp03/.ufapp/round2-accept-clean`；
该目录内可找到 `mvp03_acceptance_report.json` 与
`saves/mvp03_acceptance/world.json`，证明读档来自同一进程链。

```bash
APPDATA="E:/UF-mvp03/.ufapp/round2-accept-clean" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
  --path "E:/UF-mvp03/godot" res://scenes/dev/acceptance_test.tscn \
  -- --uf-accept-mode=full --uf-save-slot=mvp03_acceptance \
     --uf-accept-shot-prefix="E:/UF-mvp03/docs/technical/evidence/mvp-03-placement-legality/screenshots/acceptance/"

APPDATA="E:/UF-mvp03/.ufapp/round2-accept-clean" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless \
  --path "E:/UF-mvp03/godot" res://scenes/dev/acceptance_test.tscn \
  -- --uf-accept-mode=verify --uf-autoload-save --uf-save-slot=mvp03_acceptance
```

- `full`：真实退出码 `0`，`ok=true passed=42/42`，`[FAIL]` 0
  （`accept_graphical.exit` / `.stdout.log` / `.stderr.log`）
- `verify`：新进程真实退出码 `0`，`ok=true passed=9/9`，`[FAIL]` 0
  （`accept_verify.exit` / `.stdout.log` / `.stderr.log`）
- 截图：`screenshots/acceptance/`，11 张 PNG。

新增的 HUD 面板在默认关闭状态不显示，因此未改变原 42 项与 9 项检查。

---

## 5. 定向回归（headless，独立 APPDATA）

`APPDATA=E:/UF-mvp03/.ufapp/round2-regress`

| 测试 | 命令参数 | 真实退出码 | 驱动结果 |
| --- | --- | --- | --- |
| 搬运 | `haul_test.tscn --uf-haul-mode=full --uf-save-slot=mvp03_haul` | 0 | `ok=true passed=31/31` |
| 施工 | `build_test.tscn --uf-build-mode=full --uf-save-slot=mvp03c_build` | 0 | `ok=true passed=66/66` |
| 02C 建筑/研究 | `building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a` | 0 | `ok=true passed=201/201` |

日志：`haul.*`、`build.*`、`02c_build_research.*`，三项 `[FAIL]` 计数均为 0。
02C 驱动自身退出码恒为 0，故同时核验 `ok=true passed=201/201` 结果行与零 `[FAIL]`。
stderr 仅 Godot 退出噪音与 02C 故意加载坏存档的预期负向堆栈，无 SCRIPT ERROR。

本轮是局部复审修复，按任务书未重跑全部 819 条历史回归。

---

## 6. 结论

- 玩家现在能从正式 HUD 看到建筑分类、数字键对应建筑、材料费用、选择状态、
  放置坐标、操作说明和具体拒绝原因；文本来自既有 `architect_status()` /
  `status_text()`，没有第二套状态数据。
- 放置合法性检查与实际施工系统的八邻格工作位一致；对角工作位可用且经真实
  `NavigationService` 验证可达时允许放置，八格全封时拒绝。
- 图形窗口 42/42、新进程读档 9/9、搬运 31/31、施工 66/66、02C 201/201、
  专项 25/25 与 HUD 24/24 全部以真实退出码 0 通过；证据只在隔离 APPDATA 下产生。
