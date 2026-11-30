## 这是什么

MVP-02C-A「建筑与研究基础」，MVP-02C 的第一个可交付切片。只做地基：建筑注册与稳定 ID、放置/拆除、
研究台 + 两个研究节点、全局状态进 `colony_state`、WorldSave `v2 → v3`、旧档迁移、新增状态的严格校验。

**不含** 02C-B/C/D：没有电网、没有电力传导、没有扫描器、没有深钻机、没有地下矿床（字段存在但强制为空）、
没有建材消耗与建造时间、没有完整科技树/物流/任务系统。

## 实现要点

| 层 | 文件 | 关键约束 |
|---|---|---|
| 建筑类型表 | `scripts/world/building_types.gd` | 只有 `research_bench`（`2×1`，交互格 `(0,+1)`）可放置；其余四类进 `RESERVED_TYPES`，放置即拒绝，不做惰性占位建筑 |
| 研究树 | `scripts/world/research_tree.gd` | `deep_drilling` 3.0s（无前置）→ `ground_penetrating_scanner` 4.0s。纯数据，不发放任何东西 |
| 殖民地状态 | `scripts/world/colony_state.gd` | ID `building:<n>`、`next_building_id` 必须严格大于已用最大 ID、占地重叠拒绝、`deserialize()` 先解码到局部变量最后才赋值（fail-closed）、`last_error` 写明违反了哪条规则 |
| 存档 | `scripts/world/world_save.gd` | `VERSION = 3`；写后回读并用临时 `ColonyState` 重新解码，通过才算保存成功；v3 缺 `colony_state` = 损坏；v1/v2 带 `colony_state` = 损坏；v1/v2 在内存里迁移并补一份合法空状态 |
| 控制器 | `scripts/dev/colony_exploration.gd` | `colony` 归控制器所有（不挂在会被替换/丢弃的会话对象上）；加载成功才采纳，失败即丢弃；研究周期在**提交时**重新校验建筑/类型/交互格/前置 |
| 殖民者 | `scripts/dev/colonist.gd` | 新增 `work_kind`（`""` / `mine` / `research`）；离开研究台是**暂停**（进度保留）而不是清零 |
| 渲染 | `scripts/world/building_view.gd` | 独立 `Node2D` 覆盖层，只读状态，签名变化才重绘，`drawn_buildings` 供断言 |
| HUD | `scripts/dev/exploration_hud.gd` | 新增 `Buildings: N   Research unlocked: x/y` 与当前节点百分比；标题改为 02C-A（原样保留会让截图自相矛盾） |

存档形状：

```json
"colony_state": {
  "schema_version": 1,
  "next_building_id": 5,
  "buildings": [{"id": "building:1", "type": "research_bench", "x": 10, "y": 10}],
  "research": {"unlocked": ["deep_drilling"], "progress": {"deep_drilling": 3.0, "ground_penetrating_scanner": 0.0}},
  "underground_deposits": []
}
```

## 实测结果

运行 HEAD：`e459cf56a8c2131f0af69286fc95f5be37aa335d`（见 `docs/technical/evidence/mvp02c-a/RUN_HEAD.txt`）
环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows 10 / 本机实跑，非推算。

**提交 SHA 说明**：本环境 git 传输通道（SSH 22、HTTPS 443）被阻断，分支经 GitHub REST API 推送，
提交对象被重新生成。四个提交的 tree 已逐个核对与本地完全一致（内容字节级相同）：

| 本地 | 远端 | tree |
|---|---|---|
| `f820de9` | `5941d3b` | `d0ad326eb7d1` |
| `8f553ac` | `b640c17` | `3c0a78f7f736` |
| `e459cf5` | `91f8ffc` | `0b896c50cda4` ← **被测 HEAD** |
| `1fbb95b` | `67a8c3f` | `cd3b6cffabe9` |

| 套件 | 结果 |
|---|---|
| 02C-A 全量（headless） | **141/141** |
| 02C-A 全量（图形 + HUD + 4 张截图） | **145/145** |
| 跨进程 prepare → verify | **7/7** → **19/19** |
| 坏档启动 ×6（missing-colony / duplicate-building / overlap / bad-research / id-rollback / deposits） | 各 **20/20**，诊断串逐一匹配 |
| MVP-02A 持久化 | **174/174** |
| MVP-02B 全量 headless / 图形 | **148/148** / **151/151** |
| MVP-01 headless / 图形 | **31/31** / **38/38** |
| tile budget | **28/28**，`budget_exceeded=0`，`max_frame_ops=1024` |
| chunk core | **12/12** |
| 存档往返 native / vecs | 各 **19/19**（新增 5 项殖民地断言） |
| ECS 门面 native / vecs | 各 **17/17** |

跨进程关键观测值：`building_ids ["building:1","building:2"]`、`next=3`、`deep_drilling 3.000s`、
`scanner available`、矿量 `remaining=2` + 地面堆 `ground_count=1`、探索 `881` 格、
`migrated_from=0`（v3 原生）、重存后 `version=3` 且 ID 不变。

## 反向验证（证明断言不是摆设）

把 `ColonyState.deserialize()` 的重叠检查与 ID 回退检查注回去（其余不动）：

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 | 特定断言变红 | **138/141**：`colony_id_rollback_rejected`、`colony_overlap_rejected`、`colony_reject_keeps_state` |
| 坏档 `overlap` | 坏档被误接受 | **8/20**：`b_error_names_the_rule expected 'overlaps' in ''` 等 12 项 |
| 坏档 `id-rollback` | 坏档被误接受 | **8/20**：`b_error_names_the_rule expected 'not ahead of the highest used id' in ''` 等 12 项 |

之后代码已完全还原（`git status` 干净）并重跑全部正式套件，上表是还原后的结果。

## 实现过程中抓到并修掉的真实缺陷

1. **拒绝加载会把当前世界锁死**（本次唯一的功能性 bug）。`load_slot()` 只要加载失败就置
   `_load_failed = true`，而 `save_slot()` 在该标志为真时拒绝写盘。玩家在 A 槽游戏中去点一个坏档 B，
   回到 A 后世界还在内存里、文件也还在盘上，但**存档被永久拦住**，只能 `start_new_world()` 放弃。
   该标志原本只服务于启动路径（那时根本没有会话）。最小修正 3 行：只有 `_session == null` 时才判定整体失败。
   新增 10 项断言覆盖（`reject_*`），其中 `reject_load_fails` 在没有这个修复时会红。
2. **`verify` 冷启动读到空矿**。新进程里区块还没流送，`surface_ore_info()` 对未加载区块返回 `{}`，
   两条断言拿到 `{}` 就"通过"了。修法是加前置等待（`verify_iron_chunk_active` /
   `verify_iron_tile_visible` 等到 `state=VISIBLE`）而不是放宽断言。
3. **`fail_*` 三连失败**。上一轮成功保存后 `world.json` 是真实文件，用目录占用它的注入方式失效，
   保存"没失败"却也没报错。修法：先删同名文件再建目录，并补 `fail_failure_injected` 断言，
   确认"注入真的发生了"。
4. **坏档诊断过于笼统**。原本只有 `colony_state is invalid`，六种坏档无法区分；改为逐条规则落
   `last_error`，驱动用 `BROKEN_ERROR_HINT` 逐一匹配（否则六种坏档都只报"something is wrong"也能全绿）。
5. **`as Vector2i` 不合法**。GDScript 不允许对内置值类型用 `as`，`footprint_cells()` 改为返回
   `Array[Vector2i]`（影响放置、重叠检查、占用重建、序列化四处）。
6. **`_colony_rejects()` 名字与语义相反**（返回 `true` 表示"被接受"），导致一条断言写反却刚好通过。
   重命名 `_colony_accepts()` 并修正断言。

## 与规格的差异 / 取舍（都在原型边界内）

- **研究进度按整周期记账**（`work_period` 到达才 +period），沿用 02B 采矿的周期模型；HUD 百分比因此是台阶式的。
- **离开研究台是暂停而非清零**：规格未明确，选择"暂停 + 保留进度"，同时"走开就取消命令"仍然成立。
- **`underground_deposits` 提前进 v3**：02C-C 一旦加字段就要再升版本；代价是现在必须断言它为空，
  既写 `[]` 又拒绝非空，避免变成"先占位以后随便填"的暗门。
- **`RESERVED_TYPES` 不做占位建筑**：占位建筑会产生需要迁移的存档数据。

## 剩余风险与未解决的问题

1. 放置无碰撞、无地形限制：可以放在水里、山体上。02C-B 的建筑一旦依赖地形，占用表需要加地形维度。
2. 拆除不退款、不返还建材（当前无建材系统）。
3. 一个殖民者只有一个工作目标，研究/采矿互斥；多个殖民者可以同时累积同一节点，但没有分配或抢占逻辑。
4. `MAX_BUILDINGS=4096` 只是校验闸门，未测 4096 个建筑的存档体积、绘制耗时与加载时间；
   `_occupied` 每次变更 O(n) 重建，未做基准。
5. 研究树是常量字典，"前置 + 秒数"两个维度，没有成本/分支/并发限制；加节点必须改代码。
6. HUD 的 `C0/C1` 仍是世界像素坐标而非格坐标（02A 遗留），本次未改以免扩大范围。

## 未运行的项目

长时间 soak、4096 建筑极端压测、多殖民者争抢同一节点的高并发压测、非 Windows 平台、
最终美术资源替换、手柄/鼠标真实交互（当前放置与命令靠热键 + 测试钩子驱动）。

## 复现命令

```bash
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
P="E:/Unbroken-Frontier/maaack's-game-template"
E="E:/Unbroken-Frontier/docs/technical/evidence/mvp02c-a"
S="res://scenes/dev/building_research_test.tscn"

# 02C-A 全量（headless / 图形）
"$G" --headless --path "$P" "$S" -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400
"$G" --path "$P" "$S" -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400 \
  --uf-mvp-hud --uf-02c-shot-prefix="$E/shot_"

# 跨进程重启
"$G" --headless --path "$P" "$S" -- --uf-02c-mode=prepare --uf-save-slot=mvp02c_a_restart --uf-mvp-speed=2400
"$G" --headless --path "$P" "$S" -- --uf-02c-mode=verify --uf-autoload-save --uf-save-slot=mvp02c_a_restart --uf-mvp-speed=2400

# 坏档启动（kind = missing-colony | duplicate-building | overlap | bad-research | id-rollback | deposits）
"$G" --headless --path "$P" "$S" -- --uf-02c-mode=broken-start --uf-autoload-save \
  --uf-save-slot=mvp02c_a_broken --uf-02c-broken=overlap --uf-mvp-speed=2400

# 回归
"$G" --headless --path "$P" res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/tile_budget_test.tscn -- --uf-mvp-speed=2400
"$G" --headless --path "$P" --script res://scripts/world/test_chunk_core.gd
"$G" --headless --path "$P" --script res://scripts/world/test_save_roundtrip.gd -- --backend=native
"$G" --headless --path "$P" --script res://scripts/ecs/test_ecs_facade.gd -- --backend=native
```

日志卫生：21 次正式运行、42 份日志中 `WARNING` / `SCRIPT ERROR` / `Parse Error` /
`budget exceeded` / `[FAIL]` 全为 0；stderr 的 `ERROR` 全部落在四类受控位置（Beehave 退出基线、
注入的保存失败、故意构造的坏档拒绝、vecs 后端既有报错），逐条对应见
`docs/technical/evidence/mvp02c-a/log_analysis.md`。

## 文档与证据

- 实现说明：`docs/technical/mvp02c-a-build-research.md`
- 证据目录：`docs/technical/evidence/mvp02c-a/`（`RUN_HEAD.txt`、21 组 stdout/stderr、
  6 份反向验证日志、全部 JSON 报告、4 张 02C-A 截图 + 回归截图、`log_analysis.md`）
