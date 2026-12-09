# MVP-05-B 最终报告：木工作坊与真实木板产出（Issue #77）

## 1. 交付概况

| 项目 | 值 |
| --- | --- |
| Issue | #77（MVP-05B 木材加工与真实木板产出），父 Issue #55 |
| 分支 | `feat/issue-77-mvp05b-wood-plank` |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| **实际测试 HEAD（本轮完整矩阵）** | `3f6ad77885feb0ad66c486baf823badadca649fa`（干净 worktree `E:/UF-pr78-tail-clean`，测试前 `git status --porcelain` 为空；本轮代码与测试即该提交，文档与证据在后续提交） |
| 父提交 | `37a6614d995e1a7f80739d48bbdaecbee1318b3b`（上一轮验收文档提交）；再上一级 `a68e30b72cfb5879ff5386bc8249ff14f82aec1d`（上一轮证据提交），其父为 `2ec1828ec372e7427bdbbc7558f218bb0f756e47` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 结果 | `production_full` 138/138；跨进程 3/3 & 7/7；carrier 跨进程 14/14 & 21/21；`status_one_log` 16/16、`logistics_negative` 31/31；`multi_storage` 17/17、`storage_scan` 24/24、`workshop_fair` 24/24、`workshop_single_crate` 18/18、`workshop_overflow` 24/24、**`workshop_tail_window` 23/23**、`colonist_label` 7/7；正式入口烟测 `entry_smoke` 36/36；两档开发场景 GUI 各 30/30（建造与订单点击均 `tries=1`）；16 个既有 headless 回归中 14 个 exit 0、2 个既有基线红（见 §5）；33 个测试进程无新增失败 |
| 历史精确提交验证 | `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`（`E:/UF-pr78-final-d4` 干净 checkout，完整矩阵）以及 `b49dadbdaca39c10addaff97f7c12f497ffb2f9a`（`E:/UF-pr78-final-b49`，仅 carrier 两进程） |

代码提交：

| 提交 | 内容 |
| --- | --- |
| `c79408f` | 实现：物品 / 配方 / 建筑 / 工作身份 / schema 7 / 生产工作流 / HUD / 本地化 / 验收驱动 |
| `29422ad` | 登记表期望随 Architect 功能分类新增一行而更新（测试侧，非产品逻辑） |
| `b49dadb` | 新增非首位 carrier 的跨进程回归测试与验收脚本；**未修改任何生产代码**（当时的 carrier 测试驱动改动提交） |
| `9dda82c` | 在干净 checkout 上补跑两个 carrier 进程并提交证据；未改测试、脚本或生产代码 |
| `d4abb1c` | 修正 `production_report()` / HUD 的生产状态语义与本地化；新增单原木状态回归和 storage/workshop 物流负向测试；取料、加工、claim 与 carrier 过滤逻辑未改 |
| `1381e99` | 仅保存 `d4abb1c` 干净 checkout 上的完整矩阵证据与报告；不改产品代码、测试或脚本 |
| `26d4841` | **修复多仓库生产取料**：`_storages_holding()` 覆盖所有有原料的仓库，由现有路径测量选可达目标，保留 `produce:<workshop>` claim 与库存所有权；`PlayerText.job_label()` 增加 `produce_fetch` / `produce` 本地化文案；新增 `multi_storage` 与 `colonist_label` 回归及验收脚本条目 |
| `4702ffa` | 仓库候选饥饿修复：`_storages_in_pass_order()` 每轮轮转仓库窗口；新增 `storage_scan` 24 条断言并接入脚本 |
| `a4d0be2` / `e976b0d` | `4702ffa` 的完整矩阵证据、报告与本轮措辞修正 |
| `a51442d` | **跨工坊候选公平**：候选改为"每工坊先各得 1 条、再轮询补齐"，并让每个仓库只归属最近的开启订单的工坊；新增 `workshop_fair` 24 条断言；新增正式入口 GUI 烟测 `entry_smoke`（autoload，无参数时自毁）并接入验收脚本 |
| `a642b59` | 测试健壮性：GUI 订单点击等待两帧、未开启时重开菜单再点一次（`tries=N` 记录尝试次数）；不改任何断言 |
| `e6f3e3e` | **单仓归属与工坊窗口轮转**：`_crate_ownership()` / `_crates_of_workshop()` 让每个有料仓库（含只有一个）只归一座工坊，取代原 `_storages_for_workshop()` 的 `size <= 1` 提前返回与逐工坊重扫；`_workshops_in_pass_order()` 在可运行工坊多于可测量数量时轮转窗口且宽度不超过测量容量；新增 `workshop_single_crate` 18 条与 `workshop_overflow` 24 条断言并接入验收脚本 |
| `2ec1828` | 测试健壮性：GUI「建造」按钮点击前等待两帧、重读按钮矩形、未打开则重试一次（`tries=N`）；不改任何断言 |
| `37a6614` | 仅修正 `LOCAL_ACCEPTANCE.md` 的轮次标题与索引措辞（§2F/§2G） |
| `3f6ad77` | **每工坊每轮只出一条取料候选**：删除 `!windowed` 时把同一工坊其余仓库一并放入 tail 的展开与两轮分配，改为每工坊每 pass 一条（持料者是 produce 腿，否则是 `_storages_in_pass_order()` 轮转到的那一个仓库的 fetch 腿）；新增 `workshop_tail_window` 23 条断言与 `_place_crates_around()` 辅助；`storage_scan` 的 `scan_unreachable_prefix_was_really_measured` 随候选宽度由 `>=4` 收敛为 `>=1`。上限 8、寻路 6、预算 12 与调度器/claim/归属/转账/生产事务均未改 |

## 2. 按 Issue #77 Scope 逐条交付

| # | Scope 要点 | 落地位置 | 说明 |
| --- | --- | --- | --- |
| 1 | 新增 `wood_workshop` 建筑 | `building_types.gd` `TYPE_WOOD_WORKSHOP` | 2×1、8 `wood.log`、10s、阻挡移动、交互格南侧、`function` 分类；复用现有占位方块表现，未等新美术 |
| 2 | 新增稳定 ID `wood.plank` | `item_types.gd` `ID_WOOD_PLANK` | `is_valid_id` 接受；`player_text` 与本地化表提供名称；`item_view` 追加一列生成式图标（木板），不改动既有列顺序 |
| 3 | `wood_storage` 接受集合加入 `wood.plank`、容量不变 | `building_types.gd` `wood_storage.storage_items` | 仍为 80 单位；集中在一处，账本容量逻辑未改 |
| 4 | 一条固定配方 `wood.log → wood.plank`，数值集中、原型、无电力 | `godot/scripts/world/recipe_types.gd`（新） | `seconds: 4.0`、`input 1`、`output 1`；建筑类型只写 `production_recipe: "plank"`，控制器不硬编码配方数值 |
| 5 | 一个订单启停开关（无配方选择、无队列） | `command_set_production` + 右键 `production_toggle` | 菜单文案随状态切换「开始 / 暂停生产订单」；未完工时菜单不给开关并给出「That workshop is not finished yet」 |
| 6 | `production` 作为 WorkSettings 工作身份，旧 v5 缺行读 0 | `work_settings.gd` `JOB_PRODUCTION` + `KNOWN_JOBS` | WorkSettings schema 仍为 v5；缺失优先级按 0 处理，有专门断言 |
| 7 | 工人真实走到仓库取料入 cargo，再走到工坊工作 | `colony_exploration.gd` `_apply_production_fetch_cycle` → `produce` 段 | 先 `remove_storage` 再 `add_cargo`，失败回填仓库；随后用现有寻路走到工坊交互格。仓库减少在 cargo 增加之前发生（测试断言了顺序） |
| 8 | 周期完成时原子扣料并在地面生成真实木板 | `_apply_production_cycle` | 顺序：复核 → `advance_production` → `remove_cargo` → 地面写入 → `complete_production`；任一步拒绝都回滚到上一步状态，时钟停在完成点以便重试提交同一件 |
| 9 | 木板可被既有 hauling 回库 | 复用 `JOB_HAULING` / `_haul_candidates` 存储分支 | 无新增搬运通道；`wood.plank` 可被 MVP-05-A 取出订单取走 |
| 10 | 订单状态持久化到 ColonyState（子 schema 6→7，根 WorldSave 不动） | `colony_state.gd` `SCHEMA_VERSION = 7` | 只存 `{building, enabled, progress}`；根 `WorldSave` 结构未改 |
| 11 | 瞬时预留 / claim / 未完成周期不存档，读档释放重建；已入 cargo 的输入不复制不删除 | `colony_state.gd` 无预留字段；`production_report` 派生 | 读档后 claim 只能由活着的工人重新生成（断言 `persist_no_claim_survives_the_load` 检查 owner 必须在生产腿上）；cargo 是持久账本，读档后总物品数不变 |
| 12 | 使用现有缺美术占位 | 未新增美术资产 | 工坊用现有建筑占位块；木板用 `item_view` 的生成式图标风格 |

## 3. 设计要点

- **没有第二套库存**：木板从出生起就只存在于 `地面堆 / cargo / storage / building.delivered` 四个既有账本里，`_production` 只记录「订单开关 + 已完成秒数」。
- **没有第二套调度器**：生产目标走现有 `WorkScheduler` claim，两段工作共用同一个 key `produce:<workshop>`，因此两个工人不可能同时为同一台工坊工作，也不会把同一份输入取两次。
- **两段式而不是一次性**：取料与加工分成两条工作腿（先例是 MVP-05-A 的 `retrieve → retrieve_drop`），中途暂停或读档时输入留在 cargo，不会掉落、复制或消失。
- **失败语义按性质区分**：`_fail_work_target(..., charge)` 中，结构性失败（不在工位、仓库没了、订单已暂停、路不通）仍然计入失败上限；转账被拒绝（`produce_storage` / `produce_cargo` / `produce_input` / `produce_output`）不计入，因为账本并没有变化，订单应该能在下一次通过而不是在两次后被永久放弃。
- **守恒口径**：`地面 + cargo + storage + 蓝图 delivered` 的日志数，加上 `木板数`，在生产前后不变；已完工建筑的 `delivered` 单独作为「已被建造消耗」统计，不混进现存物品。

## 4. 已测试

| 范围 | 结果 |
| --- | --- |
| 数据层 + 账本 + schema 7 严格解码 + v6 迁移 + WorkSettings v5 | `production_full` 前 61 条 |
| 建造 → 完工 → 开单（真实搬运材料） | 9 条 |
| 生产循环、暂停/恢复、故障注入、双人争用、回库 | 60 条 |
| 同进程存档往返 | 9 条 |
| 保存 → 退出 → 新进程读档 | `production_prepare` 3/3 + `production_verify` 7/7 |
| **新增：非首位 carrier 跨进程恢复** | `carrier_prepare` 14/14 + `carrier_verify` 21/21，均 exit 0；本轮再次全绿 |
| **精确提交验证（干净 checkout）** | `b49dadb` 上 `carrier_prepare` 14/14 + `carrier_verify` 21/21，exit 0；仅这两个测试，未重跑完整矩阵 |
| **新增：单原木 HUD 状态** | `status_one_log` 16/16，exit 0；真实取料后不误报等待木材，覆盖携带中、加工中、一料一板守恒 |
| **新增：物流失效负向** | `logistics_negative` 31/31，exit 0；storage 拒绝扣料 / fetch 路线失效 / 持料后 workshop 路线失效，均可恢复且不丢料 |
| **本轮新增：多仓库取料** | `multi_storage` 17/17，exit 0；近仓路线阻断后真实调度改走远仓，近仓库存不变、远仓只扣 1、恰好 1 木板、守恒、claim 释放、failed-target 为 0 |
| **本轮新增：殖民者详情文案** | `colonist_label` 7/7，exit 0；选中殖民者卡片显示「正在为 木工作坊 取原料」与「正在 木工作坊 加工」，不是泛化 Walking/Working |
| **本轮新增：仓库候选轮转** | `storage_scan` 24/24，exit 0；9 个有料仓库、前 8 个交互格阻断，多轮真实调度后从第 9 个取料并产出 1 板；原 8 仓库存不变、可达仓只扣 1、failed-target 为 0、每轮寻路 ≤ 12 次、候选上限仍为 8 |
| **本轮新增：跨工坊候选公平** | `workshop_fair` 24/24，exit 0；两座工坊同开订单，第一座 8 个有料仓库全部阻断、第二座 1 个可达仓库。取料成功、第二仓 1→0、第一座 8 仓不变、`produce:<first>` 从未被 claim 且进度为 0、恰好 1 板、守恒、两座 claim 均释放、failed-target 均为 0、寻路峰值 4、上限仍为 8 |
| **本轮新增：单仓跨工坊归属** | `workshop_single_crate` 18/18，exit 0；两座工坊、**一个**只有 1 根原木的仓库、两名殖民者都开生产。归属方取料、非归属方从未获得该箱候选、两工人峰值携带 1、仓库 1→0、恰好 1 板、守恒、两座 claim 释放、两座 order 失败计数 0、每轮寻路峰值 1 |
| **本轮新增：工坊数量溢出** | `workshop_overflow` 24/24，exit 0；**9 座**订单开启的工坊，前 8 座仓库全部阻断、第 9 座（`building:9`，断言为 `production_ids()` 末位）可达。14 个调度轮次后第 9 座取料，仓库 1→0、8 个阻断仓不变、前 8 座从未被 claim、恰 1 板、守恒、9 个 claim 释放、失败计数全 0、上限 8 与预算 12/6 未变 |
| **本轮新增：同一工坊多仓库挤占测量窗口** | `workshop_tail_window` 23/23，exit 0；第一座工坊 6 个归属它、交互格全部阻断的仓库，第二座工坊一个归属它、可达的仓库。两座订单开启、两名殖民者都开生产：第二座 25 个调度轮次后取料、仓库 1→0、6 个阻断仓不变、第一座从未被 claim、峰值携带 1、恰 1 板、守恒 7→6+1、两座 claim 释放、失败计数 0、每轮寻路峰值 3 ≤ 12、上限 8 与寻路 6 未变 |
| **本轮新增：正式入口 GUI 烟测** | `entry_smoke` 36/36，exit 0；从 `run/main_scene` 主菜单点击进入 `colony_world.tscn`，真实构建/右键开单/取料/加工/回库，8 张截图，1280×720 viewport；助手殖民者挂空闲身份、砍伐采矿关闭，因此"恰好 1 板"由世界状态决定 |
| 真实 GUI：建造、右键开单、工人取料、地面木板、搬运回库、HUD 生产行 | 1280×720 30/30、900×600 30/30，viewport 与请求一致；storage 种子保持为 1 |
| 相关既有回归 | storage 85、haul 31、cargo 49、build 66、building_research 201、persistence 178、food 88、rest 83、autonomous_work 75、player_hud 43、simulation_clock 27、work_identity 120、readability 69、art_scene 60，全部 exit 0 |

多个口径必须区分，不能互相替代：

1. **本轮完整矩阵**：`3f6ad77` 的干净 checkout `E:/UF-pr78-tail-clean`（测试前 `git status`
   为空），含每工坊单候选、`workshop_tail_window`、正式入口烟测与两档 GUI；证据在
   `runs/head-3f6ad77885fe/`。同一提交的第一次矩阵（隔离根 `uf78-tail-clean-iso`）另有一次
   `headless_rest_loop` 时序偶发，其原始输出与隔离复跑保留在该目录的 `attempt-1-full-matrix/`
   与 `recheck-rest-loop/`。
2. 上一轮精确提交矩阵：`2ec1828` 的干净 checkout `E:/UF-pr78-fair5`，含单仓归属、工坊窗口轮转、
   `workshop_single_crate` / `workshop_overflow` 与正式入口烟测；证据在 `runs/head-2ec1828ec372/`。
3. 更早精确提交矩阵：`a642b59` 的干净 checkout `E:/UF-pr78-fair-clean`，含跨工坊候选公平、
   `workshop_fair` 与正式入口烟测；证据在 `runs/head-a642b59417bf/`。
4. 更早精确提交矩阵：`4702ffa` 的干净 checkout `E:/UF-pr78-scan-clean`，含仓库候选轮转修复与
   `storage_scan`；证据在 `runs/head-4702ffacfdd6/`。
5. 更早基准工作树矩阵：从 `1381e99` 建立的 `E:/UF-pr78-multistorage` 工作树（含多仓库取料修复、
   HUD 文案修复与新增测试）；证据在 `runs/head-1381e99a243b/`。
6. 历史精确提交矩阵：`d4abb1c` 的干净 checkout `E:/UF-pr78-final-d4`，证据在
   `runs/head-d4abb1c3195f/`。
7. 历史修复工作树：`E:/UF-pr78-hud-logistics` 的 `9dda82c` 工作树，证据在 `runs/head-9dda82c61b8b/`。
8. 精确提交复跑：`E:/UF-pr78-final-b49` 的干净 `b49dadb` checkout 上只验证 carrier 两进程，
   证据在 `runs/head-b49dadbdaca3/`。
9. 更早历史矩阵：`E:/UF-pr78-carrier-recovery` 上以 `5c96e31` 为基准，证据在
   `runs/head-5c96e31287d0/`。

本节表格中所有数字都来自本轮 `3f6ad77` 干净 checkout 的完整矩阵；上述历史轮次仅用于追溯。

### 新增 carrier 跨进程测试覆盖

`godot/scripts/dev/production_driver.gd` 的 `carrier_prepare` / `carrier_verify`：

- 进程 A 在全新隔离 slot 中真实放置仓库与工坊，通过普通玩家移动命令占用 `Colonist0`，让 `Colonist1` 在两人 production 优先级同为 1 时真实地从仓库取走 1 个 `wood.log` 入 cargo；保存前断言 `Colonist0` cargo 为空、storage 已减少、claim 归 `Colonist1`、失败计数为 0、物品总量守恒。
- 进程 B 用 `--uf-autoload-save --uf-save-slot=mvp05b_carrier_recovery` 在新的 Godot 进程读档；先暂停模拟检查初始状态，再恢复调度。断言订单与 cargo 恢复、两人优先级相同且 stable ID 顺序为 `Colonist0` → `Colonist1`、旧 claim 未从存档 restored、`Colonist0` 从未领取或执行 `produce`、目标 failed-target 计数全程不增加、`Colonist1` 重新获得工作并恰好消耗 1 个原木产出 1 个木板、地面/cargo/storage/delivered 总量守恒。
- 实测结果：现有 `_measure_candidates()` 中的 carrier 过滤在该跨进程边界下有效；未修改 `_assign_work()`、调度器或任何生产代码。

### 本轮修复与新增覆盖

1. **生产状态误报**：`production_report()` 不再让 HUD 只看 `input_stored`。新增 `carrier` 字段，并从
   `worker / working / fetching / cargo / storage / enabled / complete` 推导 `status`：
   `not finished / order off / no recipe / fetching input / carrying input / working /
   waiting for worker / waiting for input`。HUD 的 `_production_state_text()` 直接以该 `status` 为准，
   本地化表补齐取料、携带、等待工人、无配方四条文案。没有新增生产状态账本。
2. **物流负向覆盖**：新增 `status_one_log`（16 条）与 `logistics_negative`（31 条）。前者用真实
   storage → cargo → workshop 路径验证单根原木下不会误报“等待木材”，并覆盖携带中、加工中、
   产出守恒；后者覆盖取料前 storage 拒绝扣料、fetch 路线失效、持料后 workshop 路线失效三种情况，
   每次都验证原木不丢失/不复制、无木板、claim 不陈旧、failed-target 未永久封锁，并验证解除故障后
   能由真实调度恢复并完成一次转换。GUI storage 种子从 4 改为 1，两档 GUI 仍为 30/30。
3. **本轮：多仓库取料修复**：`colony_exploration.gd` 不再由 `_storage_holding()` 按曼哈顿距离先选
   一个仓库；改为 `_storages_holding()` 列出所有已完工且真有原料的仓库，每个仓库各生成一条
   `produce_fetch` 候选，沿用 `_measure_candidates()` 的真实路径测量选可达且代价最低者。候选仍共用
   `produce:<workshop>` claim key，取料转账、库存所有权与调度器未改，未引入新物流系统。反向验证：
   临时恢复旧的“只选最近仓库”逻辑后，`multi_storage` 从 17/17 变为 11/17 并出现 6 条失败
   （工人不取料、无木板），证明该测试确实覆盖真实缺陷；修复后恢复 17/17。
4. **本轮：殖民者详情文案**：`PlayerText.job_label()` 为 `produce_fetch` 与 `produce` 增加本地化
   文案，分别显示「正在为 %s 取原料」「正在 %s 加工」（另有英文/繁体/法文）；选中殖民者卡片不再
   落到泛化的 `Walking` / `Working`。新增 `colonist_label` 7/7 验证两条腿的实际 HUD 文本。
5. **本轮：仓库候选饥饿修复**：`MAX_PRODUCTION_CANDIDATES`（8）小于殖民地可能的仓库数量，而候选
   直接取自稳定 ID 排序，于是前 8 个仓库被阻断时每轮都重复测量同一批不可达目标，第 9 个可达仓库
   永远不进候选，生产永久停滞。新增 `_storages_in_pass_order()`：每轮调度把仓库列表按数量轮转
   一位后再套 8 条上限。候选上限、每轮路径预算、每殖民者寻路次数、真实路径测量、`produce:<workshop>`
   唯一 claim 全部不变，也没有按 ID 永久排除任何仓库；完整轮转一圈即让每个仓库都成为首候选，
   因此“某轮候选全不可达”的下一轮会继续检查尚未检查的仓库。新增 `storage_scan` 24 条断言
   （9 个有料仓库、前 8 个交互格阻断、第 9 个可达，多轮真实调度后取料并产出，原 8 仓库存不变、
   可达仓只扣实际取出量、恰好 1 板、无重复/丢失、claim 释放、failed-target 未被耗尽、每轮寻路
   调用仍 ≤ 现有限制、候选上限仍为 8）。反向验证：临时恢复稳定 ID 前缀扫描后，同一测试 67 个
   调度轮次仍未取到料（carried=0、无木板），6 条断言失败；恢复后 24/24。
6. **本轮：跨工坊候选公平**：全局上限 8 仍按工坊逐个生成时，第一座工坊的 8 个有料仓库就占满全部
   槽位，第二座工坊连候选都进不了，仓库轮转也无法改变"谁先占满"。改为两轮分配：每个可运行工坊
   先各得 1 条候选，剩余槽位再轮询补齐各自其它仓库；同时每个仓库只归属离它最近的、订单开启的
   工坊（距离只决定归属，可达性仍由 `find_path` 测量），避免两座工坊在同一轮各自 claim 同一个
   箱子、失败方白记一次 failure。上限、路径预算、每殖民者寻路次数、仓库轮转、claim key、库存
   所有权、转账顺序、存档 schema 与调度器均未改。新增 `workshop_fair` 24 条断言；反向验证两组：
   恢复旧"逐工坊占满上限"后 4 条失败（第二座永不取料、无木板），去掉仓库归属后 4 条失败
   （抢同一箱、第一座记 failure）。
7. **本轮：正式入口 GUI 烟测**：新增 `entry_smoke.gd` 并由 `project.godot` 注册为 autoload，不带
   `--uf-entry-smoke` 时在 `_ready()` 立即自毁，正常游戏行为不变。烟测从 `run/main_scene` 主菜单
   真实点击进入 `colony_world.tscn`，用真实 UI 完成建造、右键开单、取料、加工与回库，36 条断言、
   8 张截图；助手殖民者挂独立空闲身份、砍伐/采矿关闭，料堆恰好等于账单，因此"恰好 1 板"由世界
   状态而非时序决定。该烟测只覆盖"项目自己的入口能走到生产"，不替代开发场景的 30 条断言。
8. **本轮：单个有料仓库的跨工坊归属**：`_storages_for_workshop()` 在 `storages.size() <= 1` 时提前
   返回，于是"一个已装货仓库 + 两座订单开启的工坊"时两座各自拿到同一个箱子，各生成一条
   `produce:<workshop>` 候选，两名工人争抢同一箱、失败方的订单白记一次 failure。改为每轮一次的
   归属映射 `_crate_ownership()`（覆盖所有有料仓库，含只有一个的情况）与 `_crates_of_workshop()`，
   每个箱子只归一座工坊；距离只决定归属，可达性仍由 `find_path` 测量；单工坊时映射为空、全部
   归该工坊，`multi_storage` / `storage_scan` 行为不变。同时把"每座工坊都重扫所有工坊 × 所有仓库"
   改为每个配方输入每轮算一次，候选生成保持有界。新增 `workshop_single_crate` 18 条断言；反向
   验证：恢复"只有一个就跳过归属"后 2 条失败（非归属工坊拿到同一箱、其 order 记 1 次 failure）。
9. **本轮：可运行工坊超过候选上限时的饥饿**：第一轮按 `production_ids()` 取前 8 座即 `break`，
   第 9 座永远进不了候选。仅轮转发出的列表不足以解决——`rank_candidates()` 会按
   `(priority, stable key)` 再排一次，`_measure_candidates()` 每个殖民者只测量前
   `WORK_MAX_PATH_ATTEMPTS`（6）条，因此 8 宽窗口里键排序最靠后的工坊永远不被测量。改为当可运行
   工坊多于测量容量时**窗口本身轮转**且宽度不超过容量（`_workshops_in_pass_order`），窗口内每座
   都会被真实测量，转一圈覆盖全部工坊；单座工坊的额外仓库只在窗口已覆盖全部工坊时才随行。
   上限 8、每殖民者 6 次寻路、每轮预算 12、真实 `find_path` 测量、仓库轮转与 `produce:<workshop>`
   claim 全部未改。新增 `workshop_overflow` 24 条断言；反向验证两组：关闭窗口轮转后 4 条失败
   （168 轮后第 9 座仍不取料、无木板），仅轮转但窗口仍为 8 宽后同样 4 条失败（166 轮），后者
   正是"只改输出顺序不足以改变被测量子集"的直接证据。

10. **本轮：同一工坊的多个仓库挤占测量窗口**：每个工坊的全部仓库候选共享 `produce:<workshop>`
    一个 key，`rank_candidates()` 按 `(priority, key)` 重排后，`_measure_candidates()` 每名殖民者只
    测前 `WORK_MAX_PATH_ATTEMPTS`（6）条；旧代码在"可运行工坊 ≤ 6"时把同一工坊其余仓库一并放进
    tail，于是 6 条同 key 候选连续占满窗口，另一座工坊唯一那条可达候选排在第 7 位、当轮完全不被
    测量——此时全局上限 8 尚未触及。现在删除 tail 展开与两轮分配，**每个工坊每个 dispatch pass
    只产生 1 条候选**，其余仓库由 `_storages_in_pass_order()` 在后续 pass 依次轮转，每个仓库仍然
    拿到自己的真实寻路。候选上限 8、每殖民者寻路 6、每轮预算 12、`WorkScheduler`、claim、仓库
    归属、库存所有权、转账顺序与生产事务全部未改。新增 `workshop_tail_window` 23 条断言；反向
    验证：恢复旧 tail 展开后 4 条失败（263 个调度轮次内第二座始终不取料、无木板），恢复后 23/23。

精确提交验证细节见 `runs/head-b49dadbdaca3/README.md`：干净 checkout 初次直接启动两个测试时，
因缺少 Godot 生成的翻译二进制与 `.godot/imported` 贴图资源而失败（原始日志保留在
`attempt-1-no-import/`）；按此前完整验收的同一方式执行一次标准资源导入后，两进程分别为
14/14 与 21/21、exit 0。未修改测试期望、测试代码或生产代码，资源导入不是第三个测试用例。

完整矩阵与复跑方式见 `LOCAL_ACCEPTANCE.md`。**本轮完整矩阵的实际测试 HEAD 是 `3f6ad77`**
（`E:/UF-pr78-tail-clean` 干净 worktree，`HEAD=3f6ad77885feb0ad66c486baf823badadca649fa`，测试前
`git status --porcelain` 为空，Godot `4.7.2.stable.official.ed1daf0bf`），原始日志、逐进程
命令/stdout/stderr/exit/APPDATA、两档开发场景 GUI 各 6 张截图与正式入口烟测 8 张截图在
`runs/head-3f6ad77885fe/`（`README.md` 为索引；`reverse-check/` 保存恢复旧 tail 展开的反向验证；
`attempt-1-full-matrix/` 与 `recheck-rest-loop/` 保存第一次矩阵的 `headless_rest_loop` 时序偶发
原始证据与隔离复跑；`matrix-run-2.log` 为正式矩阵的脚本输出）。
上一轮 `2ec1828` 的干净 checkout 矩阵在 `runs/head-2ec1828ec372/`；`a642b59` 在
`runs/head-a642b59417bf/`；`4702ffa` 在 `runs/head-4702ffacfdd6/`；更早基准工作树矩阵在
`runs/head-1381e99a243b/`；历史精确提交矩阵在 `runs/head-d4abb1c3195f/`；历史修复工作树矩阵在
`runs/head-9dda82c61b8b/`；更早历史矩阵在 `runs/head-5c96e31287d0/`；干净 checkout 的 carrier
复跑证据在 `runs/head-b49dadbdaca3/`。各轮次不互相冒充。

## 5. 遗留问题

1. **既有基线红（非本分支引入）**
   - `headless_ground_items`：48/51，3 条 chunk 兼容性断言（`compat_v1_additive_load` / `v2_migrate_load` / `v3_migrate_load`）。
   - `headless_placement_legality`：17/25，8 条本地化错误文案断言（Issue #52 基线）。
   - 本轮在 `3f6ad77` 干净 worktree 上再次得到完全相同的 48/51（`failed=3`）与 17/25；三条 `ground_items` 失败断言与八条 `placement_legality` 失败名称都与 `runs/head-2ec1828ec372/`、`runs/head-a642b59417bf/`、`runs/head-4702ffacfdd6/`、`runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 逐项一致。父提交 `c0dacf5` 上用同一 Godot 4.7.2 与独立 APPDATA 的对照日志见 `runs/head-5c96e31287d0/baseline-c0dacf5-current/`。本轮原始失败日志与 `failures.txt` 在 `runs/head-3f6ad77885fe/`，不是新增失败，也没有隐去，验收脚本对这两项的期望值未做任何放宽。
2. **`headless_rest_loop` 的时序偶发（本轮第一次矩阵，已排除为环境因素）**：第一次矩阵中 `new_colonist_energy_is_100` 与 `work_report_carries_energy_and_rest` 失败，实测 `energy=99.9987088183334`，对 100.0 的 `is_equal_approx` 因这一丝衰减不成立。隔离复跑：同提交先复现 1 次（exit 1），随后 **3/3 通过**；父提交 `37a6614` **4/4 通过**；第二次完整矩阵 **83/83、exit 0**。判定为该套件对"世界创建到检查之间经过的模拟时间"敏感，与本轮候选改动无关；**该套件的期望值未做任何修改**，两次矩阵输出与复跑日志全部保留在 `runs/head-3f6ad77885fe/`（`attempt-1-full-matrix/`、`recheck-rest-loop/`）。
3. **既有 import 期解析错误**：`power_grid.gd` 三个 `BuildingTypes` 静态方法缺失；不属于本切片，`main` 同样存在，import 退出码仍为 0。本轮 `runs/head-3f6ad77885fe/import.stderr.log` 同样保留这 7 条错误，所有测试仍通过。
4. **既有入口/退出期日志噪声**：`entry_smoke.stderr.log` 里的 `Capture not registered: 'beehave'`、`ObjectDB instances were leaked at exit`、`resources still in use at exit` 并非入口烟测引入。上一轮已用不带 `--uf-entry-smoke` 的普通启动对照确认（`runs/head-2ec1828ec372/plain_startup_no_smoke.stderr.log`），本轮 `runs/head-3f6ad77885fe/entry_smoke.stderr.log` 与 `headless_storage` 等进程仍是同一组错误。属引擎/插件层既有噪声，本轮未扩大范围处理。
5. **GUI 点击与进程退出的偶发（历史）**：上一轮第一次矩阵中 `gui_900x600` 曾在 `gui_architect_opened_by_click` 失败、`headless_cargo` 曾因退出挂起被记为 124；前者已在不改断言的前提下加固（`2ec1828`），后者在隔离复跑与本轮均 exit 0。本轮两档 GUI 均 30/30 且 `tries=1`。历史原始证据保留在 `runs/head-2ec1828ec372/attempt-1-first-matrix/`。
6. **HUD 900×600 既有重叠**：殖民者条与左上「建造 / 殖民者・工作」按钮重叠，`main` 上同样存在（PR #71 验收截图一致），本切片未改动。
7. **视觉细节**：木板图标是生成式占位（12×12，与既有木料/植物/浆果同风格），且可能被选中环或工人精灵部分遮挡；`gui_plank_is_painted` 断言保证它确实被绘制在可见地面上。
8. **产物落点**：优先选工坊周围「可行走 + 无建筑 + 无人站立」的第一格，全部不满足时回退到交互格。没有做「产物堆叠上限」，同一格继续产出会累加数量。

## 6. 边界与合规

- 未合并 PR、未修改 `main`、未关闭父 Issue #55。
- 未改写既有系统：建筑类型表、`ColonyState`、`ChunkData`、cargo、`WorkScheduler`、`NavigationService`、`WorkSettings` 全部复用；新增的是一个建筑类型、一张纯数据配方表、一个子记录、一个工作类别和一组控制器分支。
- 未使用 PR #57 的分支或源码快照，全部从 `c0dacf5` 重新实现。
- 所有 Godot 进程使用独立 `APPDATA` 与独立存档槽，日常存档未被读写。
- carrier 回归通过后，按约定**没有**增加 `_assign_work()` guard、没有重构调度器、没有改动 `_measure_candidates()` 的 carrier 过滤；物流负向测试证明现有 claim/cargo 机制可安全恢复。
- `d4abb1c` 只修正了 `production_report()` 的状态推导、HUD 文案与本地化，并新增测试/验收改动；**没有改动取料、加工、claim、调度或 carrier 过滤等生产工作逻辑**。
- 本轮（`3f6ad77`）只改**候选的条数**：`_production_candidates()` 删除"同一工坊其余仓库随 head 一起
  进入 tail"的展开与随之而来的两轮分配，改为每个工坊每个 dispatch pass 只发出 1 条候选（持料者是
  produce 腿，否则是 `_storages_in_pass_order()` 按 `_dispatch_passes` 轮转出的那一个仓库的 fetch
  腿）。被删掉的 tail 承担的公平性由已有的仓库轮转接续。候选上限 8、每殖民者每轮 6 次寻路、每轮
  总预算 12、真实 `find_path` 测量、工坊窗口轮转、`produce:<workshop>` claim key、仓库归属、库存
  所有权、转账顺序、生产事务、存档 schema 与 `WorkScheduler` 均未改动；没有改 `_assign_work()`
  guard，没有改 `_measure_candidates()` 的 carrier 过滤，没有引入新的通用调度框架，也没有为公平性
  物化所有未使用候选。唯一一条测试期望调整是本分支自己的 `storage_scan`：每轮只来一条候选后，
  `scan_unreachable_prefix_was_really_measured` 的下界由"一轮内 4 次寻路"收敛为"至少 1 次"，语义
  不变（不可达前缀确实被真实寻路测量），两条既有基线红的期望值一个字都没有改。
- 上一轮（`e6f3e3e` / `2ec1828`）只改取料候选的**归属与窗口**：仓库归属改为每轮一次的
  `_crate_ownership()`（覆盖含单个仓库在内的全部有料仓库）+ `_crates_of_workshop()`，取代原先在
  `storages.size() <= 1` 时提前返回的 `_storages_for_workshop()` 与逐工坊重扫；可运行工坊多于
  测量容量时用 `_workshops_in_pass_order()` 轮转窗口且宽度不超过 `WORK_MAX_PATH_ATTEMPTS`。
  候选上限 8、每殖民者每轮 6 次寻路、每轮总预算 12、真实 `find_path` 测量、仓库轮转、
  `produce:<workshop>` claim key、库存所有权、转账顺序、存档 schema 与 `WorkScheduler` 均未改动；
  没有改 `_assign_work()` guard，没有改 `_measure_candidates()` 的 carrier 过滤，没有引入新的
  通用调度框架，也没有为公平性物化所有未使用候选。
- 本轮新增的 `entry_smoke.gd` 由 `project.godot` 的 `[autoload]` 注册，但只有传入 `--uf-entry-smoke`
  才运行，否则在 `_ready()` 立即 `queue_free()`；正常启动主场景、正常游戏流程与既有开发场景测试
  路径的行为均未改变（两档开发场景 GUI 仍各 30/30）。
- `a642b59` 与 `2ec1828` 只改测试驱动的点击时序（等待两帧、必要时重开/重试一次，记录 `tries=N`），
  没有放宽、改写或删除任何断言，断言总数不变（GUI 两档仍各 30 条）。
- 未新建 PR、未合并 PR、未将 PR 转为 Ready for review，未关闭 Issue #77 或父 Issue #55，未实施木板消费者。
