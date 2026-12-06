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
| `profiles` | 身份 id → 名字 + 策略 | id 非空、长度受限、不重复；未知字段、未知 job、越界层级、空名/多行名一律拒绝 |
| `assignments` | 稳定殖民者 id → 身份 id | 指向不存在的身份即判为损坏 |
| `priorities` | 只写开启的 job | 缺席的 job 等于 0（关闭），不是「默认开启」 |

- **名字是数据不是键**：改名只改 `name`，`id` 与全部 `assignments` 不变；复制产生新 id 与独立策略副本。
- **删除限制**：仍有成员的身份拒绝删除（返回成员数）；空身份可删；最后一个身份即使无人也不删，避免出现「无处可指派」的存档。
- **确定性序列化**：profile id 与殖民者 id 均排序输出，零值不落盘，因此同一状态写出的字节稳定。
- **`job_priority(colonist_id, job)` 保留**：内部改为「查归属 → 查身份策略」，是调度器唯一入口。
- **空载荷等于缺失载荷**：`{"profiles": {}, "assignments": {}}` 与「字段不存在」表达同一件事——没有记录过任何策略，因此同样按「每名殖民者一个全关身份」解码，而不是判为损坏。写盘的一方（`save_world()` 在没有 settings 对象时）本来就会写下这个空对象，若加载端拒绝，存档会在下一次读档时自毁。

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
[1] Colonist0   Field crew   Idle
[2] Colonist1   Field crew   Mining ore
Select at least one colonist first

WORK IDENTITIES
[1]> Field crew   2 members   hauling high, mining highest
Shared identity - edits affect every member
Job: mining

A: assign   N: new   E: rename   D: copy   X: delete
Tab: colonists / identities   Esc: close
```

| 键 | 作用 |
|---|---|
| `P` / `Esc` | 打开 / 关闭面板（打开时按键被面板独占，不会漏给世界） |
| `Tab` | 在「殖民者列表」与「身份列表」之间切换焦点 |
| `Up` / `Down` | 移动身份光标 |
| `1`–`9`（焦点在殖民者） | 勾选/取消某名殖民者，支持多选后整批指派 |
| `A` | 把已勾选的殖民者整批指派给光标身份 |
| `N` / `E` / `D` / `X` | 新建 / 改名（`LineEdit` 自由文本）/ 复制 / 删除空身份 |
| `J` | 切换正在编辑的 job |
| `0`–`4` | 设置该 job 的层级（0 = 关闭） |

既有数字热键改为编辑「选中殖民者所属身份」，并在提示里说明身份名与受影响人数（`Field crew: mining high (2 colonists)`），否则玩家会以为只改了一个人。

## 7. 本地化

`unbroken_frontier.csv` 追加 5 列（`keys,en,zh_CN,zh_TW,fr`）共 37 行：job 名、层级词（`off/highest/high/low/lowest`）、名册标题与行、成员数、共享警告、创建/改名/复制/删除反馈、删除受限提示、按键说明。全表 211 行、5 列无空格、无重复键。英文列即源文，因此不能用「翻译结果是否等于 key」判断是否缺失（见 §8 的判定方式）。

## 8. 测试与证据

驱动 `scripts/dev/work_identity_driver.gd` + 场景 `scenes/dev/work_identity_test.tscn`，五种模式：

| 模式 | 内容 | 结果 |
|---|---|---|
| `full` | 数据模型、优先级语义、共享同步、改名/复制/删除、批量指派、热键反馈、停用全成员、调级不打断、直接命令优先、需求独立、损坏输入、v1–v4 与缺失迁移、存档往返、槽位隔离、四语 UI | 109 / 109 |
| `legacy` | 新进程读取真实启动路径下的 v4 存档 | 7 / 7 |
| `broken` | 悬空归属的 v5 存档必须拒绝加载且不改写文件 | 5 / 5 |
| `process` | 新进程读回 `full` 写出的存档 | 4 / 4 |
| `gui` | 真实窗口、真实按键、四种语言截图 | 8 / 8 |

判定方式说明：英文列与源文相同，所以「`translation(key) != key`」在英文下永远不成立。本地化检查因此分两层——先按 CSV 数据核对四列都存在，再对 `zh_CN` / `zh_TW` / `fr` 断言「运行时结果等于该列且不等于源文」，英文只断言「运行时结果等于英文列」。面板文案断言先把 locale 钉到 `en` 再读，否则断言的是运行机器的语言而不是这一列。

正向控制：临时移除「停用后遍历全部成员」这一步后重跑同一套件，`disabling_a_job_stops_every_member`、`disabling_a_job_releases_each_claim`、`both_members_record_a_reason` 三项转红且其余 106 项保持绿（`total=109 failed=3`），证明这三条断言确实在验证该行为，而不是恒真。

### 8.1 既有回归

22 个既有场景套件 + food / rest 各 4 个模式（共 30 次运行），用同一份脚本、同一组命令分别在特性分支与 `0c4045b` 的干净 worktree 上跑。逐套件的 PASS / FAIL 计数**完全一致**，唯一差异是验收场景：

| 套件 | 特性分支 | 基线 `0c4045b` | 说明 |
|---|---|---|---|
| `acceptance` | 31 / 31 | 30 / 31（连跑与单独复跑各一次均 `[FAIL] door_finished`） | 该用例是既有不稳定项：Issue #31 的记录里同样是 30/31、木门卡在 `waiting for materials`，并注明单独复跑曾 31/31。本轮**不**声称修复，只如实记录两次运行结果 |
| `ore_loop` | 149 / 150 | 149 / 150 | 两边同为 `[FAIL] save_session_slot`：`DirAccess.rename_absolute` 返回 `rename error 1`，与工作身份无关，复现于基线 |
| `building_research` | 200 / 201 | 200 / 201 | 同上，同一条 `save_session_slot` |
| 其余 20 套件 | 全绿 | 全绿 | 逐项计数相同 |

`ground_items_test` / `placement_legality_test` 两边都是 `exit=2`（既有失败项），`camera_control` / `world_streaming` / `art_scene` / `readability` / `tree_loop` / `cargo` 的输出格式没有 `total=` 行，只比对退出码与 `ok=`，两边一致。

## 9. 未覆盖与已知问题

- **健康系统**：尚未实现，本轮不新建；身份策略不含 `eat` / `rest` / `health`（有断言保证）。
- **工作注记（work note）仍是英文**：`<job> disabled` 与既有的 `ore target is no longer minable`、`duplicate colonist id` 走同一条注记通道，该通道在 main 上一直是不翻译的诊断文本，多个既有套件用英文子串断言它（`work_note_contains`）。本轮沿用这一约定，**没有**单独翻译其中一句，否则 HUD 会在同一行中英混排、测试也会随运行机器的语言变化。玩家可见的提示（toast / 面板 / 身份名 / 成员数）已全部四语化。
- **无关的既有解析错误**：`scripts/world/power_grid.gd` 引用了 `BuildingTypes.power_supply / power_demand / is_power_conduit`，这些成员不存在。该脚本未被任何场景或脚本引用，属死代码，与本轮无关，**未修改**，留待单独处理。
- **`save_session_slot` 的 `rename error 1`**：`ore_loop` / `building_research` 各有一项在特性分支与基线上同样失败，不是本轮引入；未在本轮定位（怀疑与槽目录被占用有关），如实记录。
- **`is_equal_approx` 类精度问题**：食物时钟已在 Issue #49 修复；本轮未触碰需求时钟。
