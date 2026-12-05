# PR #39：蓝图放置合法性修复验证

**分支：** `feat/mvp-03-build`（未合并，未创建/关闭 PR）
**修复前远端 HEAD：** `f851b102b6102655867153507d80c1eca8500ace`
**代码测试 HEAD：** `ff1a8c029fc7118833c0e18b12b82e4bf7cc31eb`
**证据提交 HEAD：** `c54022e313432e9c7d2d3edce094544660640c27`
**最终分支 HEAD：** 以本轮推送回执 / `git ls-remote` 为准（见交付回复）
**依据：** Issue #34 与 `docs/production/specs/building-and-construction.md` §4、§9
**验收方式：** 全部使用独立 `APPDATA`；记录真实进程退出码，并同时记录驱动自报 PASS 数。

---

## 1. 修改范围

| 文件 | 改动 |
| --- | --- |
| `godot/scripts/world/colony_state.gd` | `can_place()` 接入可选只读地点提供者；逐个 footprint 格检查水域/数据可用性；检查至少一处可施工邻格；检查声明在占地外的功能交互格完工后仍可用；提前做 int32 footprint 边界检查，避免 `Vector2i` 溢出。新增 `set_placement_provider()`，不参与序列化。 |
| `godot/scripts/dev/colony_exploration.gd` | 在 `_ready()` 与每帧导航绑定中把共享 `Walkability` 注入当前 colony；预览与点击提交都经同一 `ColonyState.can_place()`。 |
| `godot/scripts/dev/placement_legality_driver.gd` | 新增 23 项放置合法性专项驱动。 |
| `godot/scenes/dev/placement_legality_test.tscn` | 新增专项测试场景。 |

未改 ColonyState schema v3、WorldSave 根版本、cargo 台账、树木/木材、施工、研究流程。
腐化标记不被当作放置禁令；地形只禁止 `chunk_generator.TERRAIN_OCEAN`（本原型的水域/深水通道）。

---

## 2. 放置合法性专项（headless）

```bash
APPDATA="E:/UF-mvp03/.ufapp/placement-final" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless \
  --path "E:/UF-mvp03/godot" \
  res://scenes/dev/placement_legality_test.tscn \
  -- --uf-head=ff1a8c029fc7118833c0e18b12b82e4bf7cc31eb
```

- 进程退出码：`0`（`placement_legality.exit`）
- 驱动结果：`ok=true passed=23/23`，`[FAIL]` 计数 0
- 日志：`placement_legality.stdout.log` / `placement_legality.stderr.log`

覆盖项：

1. 海洋原点拒绝，错误同时指出具体坐标 `(5,5)`。
2. 地形数据不可用时拒绝（fail closed）。
3. 合法陆地允许放置。
4. 四周被已完工墙体封死时拒绝，错误为 “no reachable construction position”。
5. 研究台交互格被已完工墙体占用时拒绝，错误为 “functional interaction tile”。
6. 交互格畅通的研究台允许放置。
7. 真实 `ChunkData` corruption 标记为 1 的陆地仍允许建造（不因腐化被一律拒绝）。
8. 2×1 footprint 中只有第二格是海洋时拒绝，错误指出 `(21,10)`。
9. 预览合法 → 提交成功；预览非法 → 提交返回同一错误。
10. 预览前后、失败提交前后的 `building_ids`、完整建筑记录、`next_building_id`、
    占用格签名和 `modified` 完全一致。
11. 预览后地形改变，点击提交会重新执行闸门并拒绝（不是复用旧预览）。
12. 原有重叠拒绝、`Vector2i` 边界越界拒绝、普通陆地放置仍通过。

stderr 只有 Godot 退出时的已知 `beehave` capture / ObjectDB 噪音，无 SCRIPT ERROR 或断言失败。

---

## 3. MVP-03 真实图形窗口验收

`full` 与 `verify` 串行执行且共用 `APPDATA=E:/UF-mvp03/.ufapp/placement-accept`。

```bash
APPDATA="E:/UF-mvp03/.ufapp/placement-accept" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
  --path "E:/UF-mvp03/godot" res://scenes/dev/acceptance_test.tscn \
  -- --uf-accept-mode=full --uf-save-slot=mvp03_acceptance \
     --uf-accept-shot-prefix="E:/UF-mvp03/docs/technical/evidence/mvp-03-placement-legality/screenshots/acceptance/"
```

- 进程退出码：`0`（`accept_graphical.exit`）
- 驱动结果：`ok=true passed=42/42`，`[FAIL]` 计数 0
- 日志：`accept_graphical.stdout.log` / `accept_graphical.stderr.log`
- 截图：`screenshots/acceptance/`，11 张 PNG（主菜单、首次进入、伐木、地面木材、
  蓝图、材料送达、墙完工、门完工、研究台完工、研究进行中、存档）

```bash
APPDATA="E:/UF-mvp03/.ufapp/placement-accept" \
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless \
  --path "E:/UF-mvp03/godot" res://scenes/dev/acceptance_test.tscn \
  -- --uf-accept-mode=verify --uf-autoload-save --uf-save-slot=mvp03_acceptance
```

- 新进程退出码：`0`（`accept_verify.exit`）
- 驱动结果：`ok=true passed=9/9`，`[FAIL]` 计数 0
- 日志：`accept_verify.stdout.log` / `accept_verify.stderr.log`

---

## 4. 定向回归（headless，独立 APPDATA）

`APPDATA=E:/UF-mvp03/.ufapp/placement-regress`

| 测试 | 命令参数 | 真实退出码 | 驱动结果 |
| --- | --- | --- | --- |
| 搬运 | `haul_test.tscn --uf-haul-mode=full --uf-save-slot=mvp03_haul` | 0 | `ok=true passed=31/31` |
| 施工 | `build_test.tscn --uf-build-mode=full --uf-save-slot=mvp03c_build` | 0 | `ok=true passed=66/66` |
| 02C 建筑/研究 | `building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a` | 0 | `ok=true passed=201/201` |

对应日志：`haul.stdout.log` / `haul.stderr.log` / `haul.exit`、
`build.stdout.log` / `build.stderr.log` / `build.exit`、
`02c_build_research.stdout.log` / `02c_build_research.stderr.log` / `02c_build_research.exit`。
三项 `[FAIL]` 计数均为 0。

02C 驱动的 stderr 含故意加载坏存档的预期负向堆栈（与历史证据一致）；
其余 stderr 仅 Godot 退出噪音。02C 驱动自身退出码固定为 0，因此同时核验其
`ok=true passed=201/201` 结果行与 `[FAIL]` 计数。

按要求未重跑全部 819 条历史回归；本轮是局部放置闸门修复，未触碰物品事务、
树木/木材、搬运、施工和研究实现。

---

## 5. 结论

- 同一 `ColonyState.can_place()` 闸门被预览和点击提交共用；提交时重新读取当前地形/通行状态。
- 水域、无施工位、功能交互位被封死、越界和重叠均给出具体拒绝原因。
- 腐化陆地仍可建造；合法放置、施工、搬运、研究、图形窗口与读档全部保持通过。
- 所有测试在隔离 APPDATA 下完成，未触碰真实玩家存档。
