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

## 复审修复（review `6114595647`）

| 审查意见 | 改动 | 新增断言 | 反向验证 |
|---|---|---|---|
| 1. `deserialize()` 对缺键默认 0，进度静默丢失 | 要求 `progress` 含**每个**已知节点，缺失即 `research.progress is missing '<tech>'`；数值类型/有限性/范围校验保留 | `colony_missing_progress_deep_drilling`、`colony_missing_progress_ground_penetrating_scanner`，坏档 `missing-progress` | 注回旧行为后两条断言变红，坏档 8/20 |
| 2. 未校验"锁定但已满进度" | 反向一致性：未解锁且 `progress + ε >= required` 即 `research '<tech>' has full progress but is not unlocked` | `colony_locked_full_progress_rejected`、`colony_locked_over_progress_rejected`，另加 `colony_locked_near_full_accepted` / `colony_unlocked_full_accepted` 守住边界 | 同上，两条变红 |
| 3. `BuildingView` 签名不含坐标/实例，换槽不重绘 | 签名改为 `实例 id | next_id | id:type:x,y`；`set_colony()` 换实例时主动作废签名并 `queue_redraw()` | `view_signature_distinguishes_slots`、`view_a_origin`、`view_b_origin_moved`（两个真实存档：同为 `building:1`、同 `next=2`、坐标 (10,10) 与 (16,10)） | 旧签名在两个槽位上都返回 `1:2:building:1`，断言红 |
| 4. `drawn_buildings` 累加不清零 | `_draw()` 开头重置 `drawn_buildings` / `drawn_origins` | `view_forced_redraw_count`：连续两次强制重绘后仍等于当前建筑数 | 旧代码 `drawn=256 buildings=1`，断言红 |

顺带修了两处被新规则暴露出来的测试问题（都不是产品逻辑）：

- `bad-research` 坏档原来用稀疏 `progress`，收紧缺键规则后会先命中"缺键"而不是"前置未解锁"。
  已改成完整形状，保证它仍然只坏一条规则、诊断串仍然是 `without its prerequisite`。
- `prepare` 原来在区块尚未流送时就下采矿命令，属于侥幸通过。现在先等 `chunk_active` 与
  `tile_state == VISIBLE`（新增 2 条断言，7/7 → 9/9），断言本身没有放宽。

## 第四条审查线程（评论 `4741474037`）

审查指出：`add_research_seconds()` 在 `prereqs_met()` 通过前不记账，但 `deserialize()` 只检查了
"已解锁者的前置已解锁"和"未解锁者未达完成阈值"，漏掉中间状态。例如下面这份 v3 存档会被接受：

```json
{"unlocked": [], "progress": {"deep_drilling": 0.0, "ground_penetrating_scanner": 1.0}}
```

这意味着玩家完成 `deep_drilling` 后可以白拿 1 秒扫描器进度。修复：对**每个**已知节点检查
`progress > 0 → 所有 prerequisite 已解锁`，诊断串
`research '<tech>' has progress but its prerequisite is not unlocked`。现有两种诊断串保持原样，
所以 `bad-research` 等旧坏档的断言没有改名。

| 审查要求 | 改动 | 新增断言 | 反向验证 |
|---|---|---|---|
| 非零进度必须有前置 | `deserialize()` 锁定分支新增 `progress > 0` + `prereqs_met()` 检查 | `colony_locked_partial_progress_rejected`（1.0s）、`colony_locked_tiny_progress_rejected`（0.001s）、正向 `colony_unlocked_prereq_partial_progress_accepted` | 注回旧规则后两条负向断言变红，正向仍绿 |
| 独立坏档场景 | 新增 `locked-partial-progress`：`deep_drilling` 未解锁、扫描器 1.0s | `b_error_names_the_rule` 匹配专属诊断串 | 旧规则下坏档被接受，**8/20** |

## 实测结果

运行 HEAD：`b3a071d665d05e939628fdd73f2c37e45636afc2`（见 `docs/technical/evidence/mvp02c-a/RUN_HEAD.txt`）
环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows 10 / 本机实跑，非推算。

**提交 SHA 说明**：本环境 git 传输通道（SSH 22、HTTPS 443）被阻断，分支经 GitHub REST API 推送，
提交对象被重新生成。每个提交的 tree 都逐个核对与本地完全一致（内容字节级相同）：

| 本地 | 远端 | tree | 说明 |
|---|---|---|---|
| `f820de9` | `5941d3b` | `d0ad326eb7d1` | 首轮实现 |
| `8f553ac` | `b640c17` | `3c0a78f7f736` | 截图 + HUD 标题 |
| `e459cf5` | `91f8ffc` | `0b896c50cda4` | 首轮被测 HEAD |
| `1fbb95b` | `67a8c3f` | `cd3b6cffabe9` | 文档与证据 |
| `a28b402` | `b100765` | `3809e3fd463e` | SHA 映射 |
| `c90743c` | `f8d0af1` | `261506aa00dd` | 前三条复审修复（上一轮被测 HEAD） |
| `edf823e` | `bb831a1` | `cb9e47329928` | 证据与文档（docs only） |
| `b3a071d` | `fb58b34` | `466ac19e68a8` | **第四条审查意见修复，本轮被测 HEAD** |

| 套件 | 结果 |
|---|---|
| 02C-A 全量（headless） | **166/166** |
| 02C-A 全量（图形 + HUD + 6 张截图） | **172/172** |
| 跨进程 prepare → verify | **9/9** → **19/19** |
| 坏档启动 ×9（新增 locked-partial-progress） | 各 **20/20**，诊断串逐一匹配 |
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

**本轮（第四条意见）**：把 `progress > 0` 的前置检查改成 `if false and ...`：

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 | 两条新负向断言变红 | **164/166**：`colony_locked_partial_progress_rejected`、`colony_locked_tiny_progress_rejected`，正向断言仍绿 |
| 坏档 `locked-partial-progress` | 坏档被误接受 | **8/20**，`b_error_names_the_rule expected 'has progress but its prerequisite is not unlocked' in ''` |

**上一轮（前三条意见）**：把"缺键视为 0 秒""锁定节点允许满进度""签名不含实例与坐标""计数不清零"四种旧行为注回去：

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 | 9 条相关断言变红 | **154/163**：4 条研究一致性 + `view_signature_distinguishes_slots`（`1:2:building:1 vs 1:2:building:1`）+ 4 条绘制计数 |
| 坏档 `missing-progress` | 坏档被误接受 | **8/20**，`b_error_names_the_rule ... in ''` |
| 坏档 `locked-full-progress` | 坏档被误接受 | **8/20**，同上 |

**上一轮**：把重叠检查与 ID 回退检查注回去：

| 运行 | 期望 | 实际 |
|---|---|---|
| 全量 | 特定断言变红 | **138/141**：`colony_id_rollback_rejected`、`colony_overlap_rejected`、`colony_reject_keeps_state` |
| 坏档 `overlap` | 坏档被误接受 | **8/20**：`b_error_names_the_rule expected 'overlaps' in ''` 等 12 项 |
| 坏档 `id-rollback` | 坏档被误接受 | **8/20**：`b_error_names_the_rule expected 'not ahead of the highest used id' in ''` 等 12 项 |

三轮之后代码均已完全还原（`git status` 干净）并重跑全部正式套件，上表是还原后的结果。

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
4. **坏档诊断过于笼统**。原本只有 `colony_state is invalid`，多种坏档无法区分；改为逐条规则落
   `last_error`，驱动用 `BROKEN_ERROR_HINT` 逐一匹配（否则九种坏档都只报"something is wrong"也能全绿）。
5. **`as Vector2i` 不合法**。GDScript 不允许对内置值类型用 `as`，`footprint_cells()` 改为返回
   `Array[Vector2i]`（影响放置、重叠检查、占用重建、序列化四处）。
6. **`_colony_rejects()` 名字与语义相反**（返回 `true` 表示"被接受"），导致一条断言写反却刚好通过。
   重命名 `_colony_accepts()` 并修正断言。
7. **坏档能"只坏一半"就通过**（复审意见 1、2）。缺一个进度键被当作 0 秒、锁定节点停在完成阈值，
   两种自相矛盾的存档都会被接受。现在两个方向都拒绝，并各配一个独立坏档进程验证诊断串。
8. **同一份画面对应两个存档**（复审意见 3、4）。旧签名只剩 ID 与计数器，两个槽位碰撞后视图不重绘；
   绘制计数只增不清，重绘两次后返回历史总数。两者都已修，并各有专门断言（见上表）。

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

# 坏档启动（kind = missing-colony | duplicate-building | overlap | bad-research | id-rollback | deposits | missing-progress | locked-full-progress | locked-partial-progress）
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

日志卫生：24 次正式运行、48 份日志中 `WARNING` / `SCRIPT ERROR` / `Parse Error` /
`budget exceeded` / `[FAIL]` 全为 0；stderr 的 `ERROR` 全部落在四类受控位置（Beehave 退出基线、
注入的保存失败、故意构造的坏档拒绝、vecs 后端既有报错），逐条对应见
`docs/technical/evidence/mvp02c-a/log_analysis.md`。

## 文档与证据

- 实现说明：`docs/technical/mvp02c-a-build-research.md`
- 证据目录：`docs/technical/evidence/mvp02c-a/`（`RUN_HEAD.txt`、21 组 stdout/stderr、
  6 份反向验证日志、全部 JSON 报告、4 张 02C-A 截图 + 回归截图、`log_analysis.md`）
