# Issue #52：共享殖民者工作身份系统

**状态：** 实施完成，等待独立代码审查与验收（PR 未合并）。
**Issue：** [#52：共享殖民者工作身份系统](https://github.com/Love-DC/Unbroken-Frontier/issues/52)。
**工作流规格：** [WORKFLOW.md](../production/WORKFLOW.md)。
**系统规格：** [SDD-01：殖民者与工作执行](../production/specs/colonist-and-work-execution.md)（v0.3，已合入 main，`0c4045b`）。
**基线提交：** `0c4045b13cf0ad4bf4a72e3dafebbbd9f384df97`。

---

## 1. 目标

工作策略从「每名殖民者一份优先级表」改为「一个**工作身份**一份策略，多名殖民者共享」：

- 身份可以创建、改名、复制、删除；殖民者随时整批改派，没有冷却。
- 改一份策略，全部成员立刻生效；改名不动 id，也就不动任何归属。
- 调度器一行不改：它只问 `job_priority(colonist_id, job)`，间接层完全藏在这一点后面。

这一轮不引入无需求依据的通用框架：没有职业预设、没有模板继承、没有身份层级，只有「策略 + 成员」。

## 2. 决策来源与工程事实

### 用户已批准（Issue #52）

- 一名殖民者任意时刻恰好属于一个身份；同一身份可被多名殖民者共享。
- 身份完全自定义、可任意命名；不提供固定职业预设。
- 关闭某个工作类别，立即让**全部**受影响成员停止该工作并释放占用。
- 仅调整优先级层级**不**强制打断正在进行的当前工作，新层级在下一次选择时生效。
- 直接命令优先于身份策略；吃饭、休息、健康独立于身份系统。

### 当前 main 工程事实

- SDD-01 v0.3 已合入 main（PR #53）。v0.2 中「优先级方向」的措辞与现行产品规则相反，本轮**不**按 v0.2 实现。
- `WorkScheduler` 的调用面只有 `job_priority()`；`_dispatch_pass()`、候选排序、寻路真实代价排序、预留表、provider 均无需改动。
- `world_save.gd` 的根 `version = 4` 保持不变：`work_settings` 是可选的增量顶层字段，只有它自己的子 schema 升到 5。
- 新世界由 `new_game_jobs` 生成策略（首项最高），此前该列表被逐殖民者各写一份。

## 3. 数据模型（`work_settings` 子 schema v5）

```
{
  "version": 5,
  "jobs": ["chopping", "construction", "hauling", "mining", "research"],
  "profiles": {
    "work_profile_1": {"name": "Diggers", "priorities": {"mining": 1, "hauling": 3}}
  },
  "assignments": {"Colonist0": "work_profile_1", "Colonist1": "work_profile_1"}
}
```

| 字段 | 含义 | 约束 |
|---|---|---|
| `profiles` | 身份 id → 名字 + 策略 | **必须存在**；id 非空、长度受限、不重复；未知字段、未知 job、越界层级、空名/多行名一律拒绝 |
| `assignments` | 稳定殖民者 id → 身份 id | **必须存在且必须是对象**；指向不存在的身份即判为损坏 |
| `priorities` | 只写开启的 job | 缺席的 job 等于 0（关闭），不是「默认开启」 |

- **名字是数据不是键**：改名只改 `name`，`id` 与全部 `assignments` 不变；复制产生新 id 与独立策略副本。
- **删除限制**：仍有成员的身份拒绝删除（返回成员数）；空身份可删；最后一个身份即使无人也不删，避免出现「无处可指派」的存档。
- **确定性序列化**：profile id 与殖民者 id 均排序输出，零值不落盘，因此同一状态写出的字节稳定。
- **`job_priority(colonist_id, job)` 保留**：内部改为「查归属 → 查身份策略」，是调度器唯一入口。
- **两个键缺一不可**：`_deserialize_identities()` 先分别取出 `profiles` 与 `assignments` 并校验类型，**之后**才判断「都为空」这一兼容分支。曾经的写法给 `assignments` 用了 `{}` 缺省值，于是「键不存在」和「键存在但是空」被判成同一件事：一个被截断的 v5 载荷（`{version:5, jobs:[...], profiles:{}}`）会被当成合法空档，随后 `finalize_migration()` 为当前殖民者凭空造出全关身份——损坏的当前版本存档被静默改写。缺失键、类型错误、悬空引用、截断载荷现在一律拒绝。
- **显式空载荷仍然兼容**：`{"profiles": {}, "assignments": {}}`（两个键都在、都为空）确实等于「没有记录过任何策略」，按「每名殖民者一个全关身份」解码。`save_world()` 在没有 settings 对象时写下的空对象走的就是这条路径；若把它一并拒掉，存档会在下一次读档时自毁。
- **解码失败不改状态**：所有字段先解码到临时字典，全部通过后才一次性接管；拒绝时 `profiles` / `assignments` 保持原样，`last_error` 只说明原因。

## 3.1 「新世界」的两种入口

| 入口 | 行为 |
|---|---|
| 菜单新开世界（`start_new_world`） | 用 `new_game_jobs`（首项最高）生成策略，创建**一个**共享身份 `tr("Default")` 并指派全部殖民者 |
| 切槽到一个还没有存档的槽（`_switch_slot_and_save`） | 同样是新世界，同样播种一份共享身份；否则这个槽第一次保存会撞上「迁移未完成，拒绝覆盖」的保护 |

两种入口共用 `_seed_new_game_identity()`，区别只在于传进去的是当前 session 还是目标槽的 settings 对象。`new_game_jobs` 为空时身份照样存在、策略为空——「全关」是合法起点，不是错误。

## 4. 迁移（v1 / v2 / v3 / v4 / 缺失）

| 磁盘状态 | 行为 |
|---|---|
| v4（每殖民者一份优先级表） | 每名殖民者各自得到一个**独立个人身份**，优先级逐项保留；绝不自动合并两人 |
| v3 / v2（同形状、job 列表更短） | 同上；旧档没列的 job 视为关闭 |
| v1（`auto_mine` 场景下标） | 先用当前场景的稳定 id 换算，再转成个人身份；换算未完成时拒绝写盘 |
| 字段缺失 | 视为「全关」，迁移后每名殖民者仍各得一个身份，不合并 |
| 旧档里有、场景里没有的殖民者 | 保留为**零成员身份**（名册可见、可删），不静默丢弃其优先级 |

实现细节：`deserialize()` 只解析、不猜；迁移先挂起（`pending_personal`），由控制器用 `finalize_migration(ids)` 提供当前场景的稳定 id 后**一次性**落定，随后 `validate_against(ids)` 复核「每名殖民者恰好一条有效归属」。挂起期间保存被拒绝，未完成的迁移不会固化成磁盘数据。

## 5. 编辑语义

| 编辑 | 立即效果 |
|---|---|
| 关闭某 job（层级 0） | 遍历该身份全部成员；当前正在做该 job 的成员停止、释放占用、记录原因 `<job> disabled` |
| 调整层级（1–4） | 不打断进行中的循环；新层级在下一次调度选择时生效 |
| 改派成员 | 立即用新身份策略判断当前工作是否仍然允许 |
| 直接命令（移动/手动目标） | 不受身份编辑影响；`work_source == "manual"` 时身份策略不会取消它 |
| 吃饭 / 休息 / 健康 | 不进入策略表；身份编辑不影响这些需求循环 |

「停止全部成员」是 #52 相对旧实现的实质变化：旧路径只处理被编辑的那名殖民者。指向共享身份后，只停一个人会让其余成员继续做玩家刚刚关闭的工作。

## 6. HUD 与按键

右侧名册面板（`P` 开关）在既有 `PanelContainer` + 主题上扩展，沿用既有 UI 风格，不新建 UI 框架：

```
COLONISTS   P: colonist roster
[1]   Colonist0   Field crew   Idle
[2]   Colonist1   Field crew   Mining ore
[5]>* Colonist4   Field crew   Idle
Select at least one colonist first
Up/Down: colonist   Enter: select

WORK IDENTITIES
[1]> Field crew   2 members   hauling high, mining highest
Shared identity - edits affect every member
Job: mining

A: assign   N: new   E: rename   D: copy   X: delete
Tab: colonists / identities   Esc: close
```

行首两格自带图例：第一格 `>` 是**游标**（方向键站的位置），第二格 `*` 是**已勾选**。数字键只够得着前十行，而工程允许 64 名殖民者，所以游标是完整名册的唯一入口。

### 6.1 名册滚动（审查 M1）

名册正文原本是**一个** `Label`，面板高度固定：殖民者一多，后面的行就被画到屏幕下沿之外，方向键还在动游标，玩家却在盲操作。现在正文是 `ScrollContainer` + `VBoxContainer`，**每行一个 `Label`**：

- 只有这一块这么改。新手引导、帮助、建造面板仍是单个 `Label`，`Body` 节点名对它们不变。
- 竖直滚动交给 `ScrollContainer`（`SCROLL_MODE_AUTO`），横向关闭：过长的身份名在面板右缘裁剪并加省略号（`clip_text` + `OVERRUN_TRIM_ELLIPSIS`），而不是把面板撑宽挤出屏幕。
- 面板高度从 `96..420` 提到 `96..640`：下沿仍在底部提示行（`y≈686`）之上，不遮不挤；可视区 512 px，约 19 行。
- **游标行始终可见**：`_reveal_roster_row()` 在焦点、游标或正文长度变化时记下目标行，`_apply_roster_reveal()` 只滚动「刚好露出整行」的距离；目标行已经可见时不动滚动条。焦点切到身份列表时同样按身份行滚动（大殖民地时身份区在第 30 行之后）。
- **行尾不被裁掉**：如果目标行在「列表滚到底」时仍然完整可见，就直接滚到底。否则贴边的那一行会把页脚按键提示顶到屏幕外，而页脚正是玩家此刻要看的。
- 滚动量按控件真实矩形算，不按「行高 × 行号」猜，字体或主题变化不会算错。
- 容器在同一帧的 `_process` 之后才排版，所以重现只维持两帧；`_roster_reveal_key` 让同样的状态不重复滚，**鼠标滚轮滚走的视图不会被 0.25 s 一次的刷新拽回去**。
- 打开时滚动归零，关闭时清空待滚动状态与选中项：面板关掉后不残留任何滚动/输入状态，游戏热键照常。

| 键 | 作用 |
|---|---|
| `P` / `Esc` | 打开 / 关闭面板（打开时按键被面板独占，不会漏给世界） |
| `Tab` | 在「殖民者列表」与「身份列表」之间切换焦点，并立即把焦点列表的游标行滚进视图 |
| `Up` / `Down` | 焦点在殖民者 → 移动**殖民者游标**（视图跟随）；焦点在身份 → 移动身份光标（视图跟随） |
| `Enter` / `Space`（焦点在殖民者） | 勾选/取消游标所在的殖民者，支持跨位置多选后整批指派 |
| `1`–`9`（焦点在殖民者） | 直接勾选某名殖民者，并把游标带过去（只覆盖前十行，其余靠游标） |
| `A` | 把已勾选的殖民者整批指派给光标身份（走 `assign_work_profile()`） |
| `N` / `E` / `D` / `X` | 新建 / 改名（`LineEdit` 自由文本）/ 复制 / 删除空身份 |
| `J` | 切换正在编辑的 job |
| `0`–`4` | 设置该 job 的层级（0 = 关闭） |
| 鼠标滚轮 | 只滚动视图，不改游标、不改勾选 |

既有数字热键改为编辑「选中殖民者所属身份」，并在提示里说明身份名与受影响人数（`Field crew: mining high (2 colonists)`），否则玩家会以为只改了一个人。

## 7. 本地化

`unbroken_frontier.csv` 追加 5 列（`keys,en,zh_CN,zh_TW,fr`），共 46 行：job 名、层级词（`off/highest/high/low/lowest`）、名册标题与行、成员数、共享警告、创建/改名/复制/删除反馈、删除受限提示、按键说明，以及游标提示与身份名称校验失败的玩家文案。全表 220 行、5 列无空格、无重复键。英文列即源文，因此不能用「翻译结果是否等于 key」判断是否缺失（见 §8 的判定方式）。

身份名称校验失败不在 HUD 里直接显示 `last_error`：`WorkSettings` 报的是 `work identity name is invalid` 这类开发诊断，`PlayerTextScript.identity_error()` 把可预期的几种（名称非法、身份过多、身份已不存在、仍有成员、最后一个身份不可删、层级不可用）映射成四语文案，其余一律落到中性文案，**任何情况下都不把原始诊断字符串交给玩家**。

## 8. 测试与证据

驱动 `scripts/dev/work_identity_driver.gd`，三个场景（`work_identity_test.tscn` 2 人、`work_identity_roster_test.tscn` 6 人、`work_identity_roster_many_test.tscn` 32 人），九种模式：

| 模式 | 场景 | 内容 | 结果 |
|---|---|---|---|
| `full` | 2 殖民者 | 数据模型、优先级语义、共享同步、改名/复制/删除、名称校验与四语文案、批量指派、热键反馈、停用全成员、调级不打断、直接命令优先、需求独立、损坏输入（含缺键/截断载荷）、v1–v4 与缺失迁移、存档往返、槽位隔离、四语 UI | 120 / 120 |
| `roster` | 6 殖民者 | 六人名册全列、游标到第 5/第 6 名、Enter/Space 跨位置多选、数字键仍生效、焦点切换后方向键归属、整批指派到新身份、四语提示行 | 26 / 26 |
| `legacy` | 2 殖民者 | 新进程读取真实启动路径下的 v4 存档 | 7 / 7 |
| `broken` | 2 殖民者 | 悬空归属的 v5 存档、以及缺 `assignments` 的截断 v5 存档，都必须拒绝加载且不改写文件 | 8 / 8 |
| `process` | 2 殖民者 | 新进程读回 `full` 写出的存档 | 4 / 4 |
| `gui` | 2 殖民者 | 真实窗口、真实按键、四种语言截图 | 8 / 8 |
| `roster_gui` | 6 殖民者 | 真实窗口里用 `InputEventKey` 走完整条路径：`P` 开面板、方向键到第 5 名、跨位置多选、整批指派、空名称报错四语截图 | 17 / 17 |
| `roster_large` | 32 殖民者 | 名册正文高于视口：32 行各占一行、游标从第 1 名走到第 32 名再走回、两端与中部勾选、焦点切换不清空勾选、整批指派只带走勾选的三名 | 27 / 27 |
| `roster_large_gui` | 32 殖民者 | 真实窗口里的几何证明：**行矩形必须整块落在滚动视口内**；顶部/中部/末尾截图、末尾勾选、跨位置多选、滚轮只滚视图、`Tab` 后身份行滚进视图、关闭后游戏按键恢复 | 45 / 45 |

`roster_large_gui` 不靠「滚动变量变了」「Label 里有这行字」判通过：`roster_row_is_visible()` 取该行控件在窗口里的真实 `Rect2`，要求它整体落在滚动视口 `Rect2` 之内（滚动条宽度已扣除），并额外断言面板矩形在 1280×720 窗口内、末尾行的下沿在底部提示行之上。截图只是给人看的旁证，判定来自矩形相交。

判定方式说明：英文列与源文相同，所以「`translation(key) != key`」在英文下永远不成立。本地化检查因此分两层——先按 CSV 数据核对四列都存在，再对 `zh_CN` / `zh_TW` / `fr` 断言「运行时结果等于该列且不等于源文」，英文只断言「运行时结果等于英文列」。面板文案断言先把 locale 钉到 `en` 再读，否则断言的是运行机器的语言而不是这一列。

正向控制（每一轮都是「改坏 → 跑同一套件 → 恢复」）：

| 控制的改动 | 结果 | 说明 |
|---|---|---|
| 移除「停用后遍历全部成员」 | `full` 120 → 117 绿 / 3 红 | `disabling_a_job_stops_every_member`、`disabling_a_job_releases_each_claim`、`both_members_record_a_reason` |
| `assignments` 缺省值改回 `{}`（审查 Blocker 的原状） | `full` 3 红：`every_malformed_payload_is_refused`、`truncated_v5_payload_is_refused_by_the_decoder`、`a_truncated_payload_does_not_damage_the_loaded_state`；`broken` 1 红：`truncated_v5_save_is_refused_by_the_real_load_path` | 真实读档路径上，截断存档被接受，正是审查报告的场景 |
| 方向键恒走身份光标（审查 Medium-2 的原状） | `roster` 26 → 17 绿 / 9 红 | 游标停在 0、第五名勾不上、整批指派只带走一名 |
| `identity_error()` 直接返回原始诊断（审查 Medium-3 的原状） | `full` 118 绿 / 2 红 | `the_name_error_is_never_the_raw_diagnostic`、`the_name_error_differs_between_languages` |
| **E 关掉游标自动滚动**（本轮名册滚动的原状：删掉 `_process` 里的 `_apply_roster_reveal()` 调用与 `_reveal_roster_row()` 里的即时滚动） | `roster_large` 27 → 25 绿 / 2 红；`roster_large_gui` 45 → 37 绿 / 8 红；6 人 `roster` 仍 26 / 26 全绿 | 大名单里 8 项几何断言转红：`large_gui_last_row_is_inside_the_panel`、`large_gui_last_row_sits_above_the_hint_line`、`large_gui_the_first_row_has_scrolled_away`、`large_gui_scroll_really_moved`（`offset=0 content=1112 view=512`）、`large_gui_last_row_stays_visible_after_the_tick`、`large_gui_tab_scrolls_to_the_identity_list`、`large_gui_new_identity_is_scrolled_into_view`、`the_last_row_is_visible_at_the_bottom`。6 人场景行数不足以溢出视口，故不受影响，正好证明这些断言只在「真的溢出」时才可能转红 |

### 8.1 既有回归

22 个既有场景套件 + food / rest 各 4 个模式（共 30 次运行），用同一份脚本、同一组命令分别在特性分支 `7a367e2` 与 `0c4045b` 的干净 worktree 上跑（scope=all）。原始逐套件结果见 `regressions/feature_summary.txt` / `baseline_summary.txt`，完整对照见 `regressions/compare.txt`。

**如实记录：本轮 30 项里有 3 项出现 DIFF。** 本轮唯一的运行时代码改动是 `player_hud.gd` 的名册滚动（HUD 展示层），而这三个套件根本不加载名册面板：`autonomous_work_test` 测寻路重规划、`food_loop`/`rest_loop` 测食物/精力时钟、`cargo` 是 Rust 单测。为证明这些计数差异是既有不稳定项而非本轮引入，用 `regressions/recheck_flaky.sh` 在**两棵树各多次复跑**：

| 套件 | 单次回归（特性 / 基线） | 两树多次复跑（特性 / 基线） | 结论 |
|---|---|---|---|
| `autonomous_work` | 74 / 1 · 75 / 0 | 3×75/75 · 3×75/75 | 偶发 flake（`dynamic_block_replans_or_stops`）；同一 HEAD 的 plain 回归也是 75/75 |
| `food_loop_legacy` | 4 / 1 · 5 / 0 | 2×4/1 · 2×4/1 | 两树复跑**都**红同一项 `legacy_food_migrated_on_start`（food=99.998，多推进一帧），基线单次 5/0 是同一 flake 的另一面 |
| `cargo` | exit=124 · exit=0 | 两树日志均 `[CARGO_RESULT] 49/49` | 420 s 框架超时，非失败；两树单独 900 s 重跑均 49/49（`cargo_*.log`） |

`rest_loop_full` 两树**都**是 81/2（`new_colonist_energy_is_100` / `work_report_carries_energy_and_rest`，energy=99.998），两侧失败文本一致，非 DIFF，属 Issue #49 同类的帧时序精度波动。`player_hud_test` 两树都 40/40 全绿。一句话：**27 / 30 项两树计数一致，3 项 DIFF 经复跑两树得到相同结果，没有一个「基线绿、特性红」的稳定项。**

两棵树同样失败、非本轮引入、也不声称修复的既有红：

| 套件 | 特性分支 | 基线 `0c4045b` | 说明 |
|---|---|---|---|
| `acceptance` | 30 / 31 | 30 / 31 | 两边同为 `[FAIL] door_finished`（Issue #31 既有 flake，木门卡在 `waiting for materials`） |
| `ore_loop` | 149 / 150 | 149 / 150 | 两边同为 `[FAIL] save_session_slot`：`rename error 1` |
| `building_research` | 200 / 201 | 200 / 201 | 同上，同一条 `save_session_slot` |
| `placement_legality` | 17 / 25 | 17 / 25 | 既有红，失败项与错误文本两侧逐条相同 |

`ground_items_test` 两边都是 `exit=2`（既有失败项），`camera_control` / `world_streaming` / `art_scene` / `readability` / `tree_loop` 的输出格式没有 `total=` 行，只比对退出码与 `ok=`，两边一致。

## 9. 未覆盖与已知问题

- **健康系统**：尚未实现，本轮不新建；身份策略不含 `eat` / `rest` / `health`（有断言保证）。
- **名册滚动只有滚轮与方向键**：没有 `PgUp` / `PgDn`、没有拖拽滚动条、没有分页；滚动条本身可以用鼠标拖，但那不是被测路径。要按页跳转得另加按键，本轮按「不必要不加」的要求未做。
- **大殖民地时身份区在列表末尾**：32 人时身份区落在第 33 行之后，靠 `Tab` 自动滚过去；玩家手动浏览要滚一段。这是「殖民者列表 + 身份列表同栏」的必然结果，改成双栏属于重排面板，本轮不做。
- **工作注记（work note）仍是英文**：`<job> disabled` 与既有的 `ore target is no longer minable`、`duplicate colonist id` 走同一条注记通道，该通道在 main 上一直是不翻译的诊断文本，多个既有套件用英文子串断言它（`work_note_contains`）。本轮沿用这一约定，**没有**单独翻译其中一句，否则 HUD 会在同一行中英混排、测试也会随运行机器的语言变化。玩家可见的提示（toast / 面板 / 身份名 / 成员数）已全部四语化。
- **无关的既有解析错误**：`scripts/world/power_grid.gd` 引用了 `BuildingTypes.power_supply / power_demand / is_power_conduit`，这些成员不存在。该脚本未被任何场景或脚本引用，属死代码，与本轮无关，**未修改**，留待单独处理。
- **`save_session_slot` 的 `rename error 1`**：`ore_loop` / `building_research` 各有一项在特性分支与基线上同样失败，不是本轮引入；未在本轮定位（怀疑与槽目录被占用有关），如实记录。
- **`is_equal_approx` 类精度问题**：食物时钟已在 Issue #49 修复；本轮未触碰需求时钟。
