# 历史失败测试的基线对比（MVP-04A 复审补充）

本目录只回答一个问题：`ground_items`、`placement_legality`、`art_scene` 的失败，
究竟是本 PR 引入的，还是在未改动的基线提交上就已经存在。

> 更正说明：上一版 PR 描述曾把 `art_scene` 记为通过。用干净的用户数据目录重跑后，
> 它在基线提交上也失败 2 项。本文与 `comparison.json` 是更正后的结果。

## 运行条件

| 项目 | 值 |
|---|---|
| 引擎 | Godot 4.7.2-stable win64（console 二进制） |
| 二进制路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 基线提交 | `39377a3e212d38ac874cc45f685f32f72940071e` |
| 分支提交 | `a0db237c558fd4e9b6d30f2218313bbeb6623292` |
| 基线工作树 | `E:/UF-issue42-base`（`git worktree`，同仓库对象库） |
| 分支工作树 | `E:/UF-issue42` |

两边使用完全相同的命令行，并为每次运行指定独立 `APPDATA`，避免存档互相污染：

```
godot --headless --path godot res://scenes/dev/ground_items_test.tscn
godot --headless --path godot res://scenes/dev/placement_legality_test.tscn
godot --headless --path godot res://scenes/dev/art_scene_test.tscn -- --uf-art-mode=scene
```

日志通过直接重定向 stdout 落盘，不经 PowerShell 管道，因此不引入编码转换差异。

## 结果

| 套件 | 基线 | 分支 | 失败项一致 |
|---|---|---|---|
| `ground_items` | 48 通过 / 3 失败，退出码 2 | 48 通过 / 3 失败，退出码 2 | 是 |
| `placement_legality` | 17/25，8 失败，退出码 2 | 17/25，8 失败，退出码 2 | 是 |
| `art_scene` | 50 通过 / 2 失败，退出码 2 | 50 通过 / 2 失败，退出码 2 | 是 |

`comparison.json` 记录了逐条失败项与判定。

### `ground_items` 的 3 项

`compat_v1_additive_load`、`v2_migrate_load`、`v3_migrate_load`，错误均为
`modified_chunks[0] does not decode ...`。属于旧存档 chunk 夹具解码问题，与食物循环无关。

### `placement_legality` 的 8 项

`ocean_origin_rejected`、`unavailable_terrain_rejected`、`sealed_by_walls_rejected`、
`bench_interact_blocked_rejected`、`preview_rejects_ocean`、`commit_rechecks_gate`、
`overlap_still_rejected`、`out_of_range_still_rejected`。

原因不是逻辑错误，而是断言比对了**本地化后的**错误文案：驱动要求
`.contains("ocean or deep water")`，当前运行环境 locale 为 `zh_CN`，实际返回
`不能在 (5,5) 的海洋或深水上建造`。这也解释了为什么只比对坐标的
`ocean_error_names_the_tile` 仍然通过。

### `art_scene` 的 2 项

`negative_tiles_visible`（`state=1`，即 EXPLORED，未在等待窗口内变为 VISIBLE）与
随之失败的 `negative_rows_are_terrain`（25 行超出预期）。二者是同一原因：
负坐标格没有及时进入 VISIBLE，行扫描因此把未绘制行计为异常。基线提交上表现完全相同。

## 结论

在本分支 HEAD 与基线提交上，三套测试的失败数量、失败检查项和关键错误信息完全相同。
它们属于**既有基线问题**，不是本 PR 引入，也不在本 PR 的修复范围内。

本次没有为了让这些套件变绿而修改测试或产品代码。
