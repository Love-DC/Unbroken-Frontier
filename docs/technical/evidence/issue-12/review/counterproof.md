# PR #15 复审修复：反证记录

目的：证明本轮新增的三条断言确实能抓住审查指出的错误行为，而不是空转。

方法：在最终代码上临时改回错误实现 → 只跑导航套件 → 保存失败日志 → 用备份文件还原 → `md5sum` 校验一致 → 再跑正式套件。正式日志只来自还原后的工作树。

命令（工作目录 `E:/Unbroken-Frontier/maaack's-game-template`，Godot `4.7.2.stable.official.ed1daf0bf`）：

```
"D:/工具/Godot_v4.7.2-stable_win64_console.exe" --headless --path . \
  res://scenes/dev/navigation_test.tscn
```

## 1. 动态阻挡键

改动：`walkability.gd` 的 `set_dynamic_blocked()` 写回旧格式
`chunk_key(tile) + ":" + x + ":" + y`，`check()` 仍用 `"%d,%d"`。

日志：`counterproof_dynamic_key.log`

```
[FAIL] dynamic_block_round_trip before=true/walkable blocked=true/walkable repeat=true cleared=true/walkable
[FAIL] diag_side_block_replans accepted=true planned_len=3 replans=0 target=(200.0, 56.0) side=true/walkable
[FAIL] diag_side_block_no_corner_cut cut=true visited=["(11, 2)", "(12, 3)", "(13, 4)"]
[FAIL] diag_side_block_fails_closed accepted=true failure= moved=9.6000
[NAV_RESULT] ok=false passed=27/31
```

读法：设置后 `check()` 仍返回 `walkable`（审查报告的现象）；动态阻挡失效也连带让三个对角用例失去前提，说明这组用例确实建立在动态阻挡生效之上。

## 2. `start == goal` 查询生命周期

改动：`navigation_service.gd` 恢复旧行为——`start == goal` 成功时跳过
`end_query()`（其余分支仍结束）。

日志：`counterproof_query_lifecycle.log`

```
[FAIL] start_equals_goal_closes_query query_open=true stats={ "open": true, "active": 0, "modified": 1, "base": 0, "dynamic": 0 }
[FAIL] start_equals_goal_no_stale_staged_terrain reason=walkable stats={ "open": true, "active": 0, "modified": 1, "base": 0, "dynamic": 0 }
[NAV_RESULT] ok=false passed=29/31
```

读法：查询保持 open，`_modified_cache` 保留上一个快照（`modified: 1`）。随后把暂存区块换成 ocean 后独立 `check()` 仍读到 `walkable`，即审查所述“跨调用保留旧快照”。

## 3. 对角边侧格复验

改动：`colonist.gd` 的 `_step_is_traversable()` 删除对角分支，只查 `here` 与
`waypoint`（恢复审查指出的旧实现）。

日志：`counterproof_diag_side.log`

```
[FAIL] diag_side_block_replans accepted=true planned_len=3 replans=0 target=(200.0, 56.0) side=false/dynamic
[FAIL] diag_side_block_no_corner_cut cut=true visited=["(11, 2)", "(12, 3)", "(13, 4)"]
[FAIL] diag_side_block_fails_closed accepted=true failure= moved=9.6000
[NAV_RESULT] ok=false passed=28/31
```

读法：侧格已被动态阻挡（`side=false/dynamic`），殖民者仍从 `(11,2)` 直接斜走到 `(12,3)`（`cut=true`），即沿旧对角边穿过不再合法的区域；同时不会重规划、也不会在目标不可达时安全停止。

## 还原校验

```
5769a9be24150be6c7c7b0c0524394f7  scripts/world/walkability.gd   = 备份
3d2a56fab962807929e5d05389e0a609  scripts/world/navigation_service.gd = 备份
6541f27a1caee7b078f064f3d92c499f  scripts/dev/colonist.gd        = 备份
```

还原后才执行正式套件，结果见上一级 `regression_summary.txt`。
