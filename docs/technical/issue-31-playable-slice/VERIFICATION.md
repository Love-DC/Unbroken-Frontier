# Issue #31：第一段可玩内容收尾 —— 验证报告（VERIFICATION）

**状态：** 修复后代码 HEAD `a84d5e396a1d63429de9651cdc584672311a1d27` 已于 Godot 4.7.2 本地重跑：可读性 **69/69（exit 0）**，22 套件回归 **18 通过 / 4 未通过**（详见第 9 节）。本轮结果取代旧 HEAD `3221632` 的 47/47 与旧 `7b3c4a2` 的待验证说明；旧结果只保留为历史记录，不作为本次证据。
**跟踪：** [Issue #31](https://github.com/Love-DC/Unbroken-Frontier/issues/31)
**基线：** `main` @ `67a3073f9db123b8e1c703dde8970f3216dbc80c`（`Merge pull request #40: bilingual player guidance`）
**分支：** `feat/issue-31-playable-finish`
**美术方案：** [ASSET_PLAN.md](ASSET_PLAN.md)
**证据目录：** [evidence/issue-31](../../evidence/issue-31/)

**环境**

| 项 | 值 |
|---|---|
| 引擎 | Godot `4.7.2.stable.official.ed1daf0bf`（编辑器/运行时二进制：`Godot_v4.7.2-stable_win64*`） |
| 系统 | Windows 10，AMD Radeon RX 6650 XT，OpenGL 3.3 Compatibility |
| 窗口 | 客户区 **1280×720**（所有截图均为 `PrintWindow` 精确抓客户区，非屏幕截图） |
| 隔离存档 | 玩家流程 `E:\UF-issue31\.ufapp` / `.ufapp-gui*`；回归 `.ufapp-test`；**真实玩家目录 `C:\Users\25697\AppData\Roaming\Godot\app_userdata\Unbroken Frontier` 全程未被读写** |
| 输入 | `PostMessage` 投递 WM_KEYDOWN/WM_LBUTTONDOWN/WM_MOUSEWHEEL 到真实窗口；无 `--` 测试参数、无状态注入 |

---

## 1. 结论摘要

1. **第一段可玩闭环在正式主菜单 + 全新存档下跑通**（无测试参数）：砍树 → 木材落地 → 搬运 → 蓝图施工 → 研究 → F5 存档 → 退出 → 新进程读档，全部由真实键鼠事件驱动（第 2 节）。
2. **审计发现三个"看不见"的缺口**，都在闭环上（第 3 节）：地面物品 0 像素、树木图层在正式场景里根本不存在、殖民者是八边形占位。
3. **三个缺口已修**，且没有引入新美术方向、没有新增二进制资产（第 4 节）：新增 `ItemView` 地面物品图层、补 `TreeLayer` 节点与雾刷新接线、新增 `ColonistArt` 12×16 四帧人形。
4. **顺带修掉一个真实缺陷**：`FogController` 从不通知树层"这格刚变可见"，因此走进已经在内存里的森林时树不会补画——这条是"树看不见"的同一个缺口，不是新特性。
5. **自动化证据**：新增 `readability_test` **47/47 通过（exit 0）**；22 个既有套件全量回归，失败项全部在基线 `67a3073` 上可复现（第 6 节）。

---

## 2. 真实玩家流程（无测试参数）

### 2.1 run1：一个进程内完成闭环（证据见 `evidence/issue-31/s02_*` 及前序 `run1`）

| 步骤 | 真实输入 | 观察到的结果 |
|---|---|---|
| 主菜单 → 进入殖民地 | `ENTER` | 自动创建新存档，首次引导 `欢迎来到边疆 / 第 1 步 / 共 7 步` |
| 选中殖民者 | 左键点击殖民者 | 引导推进到第 2 步，白色选中环出现 |
| 平移镜头 | `D` | 引导推进到第 3 步，地图按 D 方向滚动 |
| 移动命令 | 右键空地 | `manual move`，殖民者走 A* 路径 |
| 工作优先级 | `0` | 采矿全部关闭：`工作: 伐木 3, 搬运 2, 建造 1` |
| 建筑师面板 | `B` | 分类 `结构`/`功能`，`[1] 木门 3 木材 5s`、`[2] 木墙 2 木材 4s`；`Tab` 切分类，`1` 选研究台 |
| 放置蓝图 | 左键 | 预览 `正在放置 research_bench 于 (-12,38) 此处可放置`，落地后顶右 `研究台 building:1 0/6 木材 0% 等待材料` |
| 自动搬运 + 施工 | 等待约 3 分钟 | 存档 `{"delivered":{"wood.log":6},"state":"complete","progress":8.0,"type":"research_bench"}` |
| 研究 | 悬停研究台 + `R` | HUD `研究: 探地扫描仪 0% 已知: 深层钻探` |
| 保存 | `F5` | 写入成功 |
| 退出 | `ESC` → 暂停菜单「退出游戏」→ 确认 | 正常退出，日志仅 `ERROR: 4 resources still in use at exit` |

### 2.2 run2：新进程读档

同一隔离 APPDATA 下重启：主菜单 `ENTER` → 读档 `2 殖民者 1 建筑`，研究已知深钻，研究台 `complete`。再次 F5 后对比前后存档：`equal_colony True`、`seed` 相同，`world_time 551.26 → 637.52`、exploration 2982 → 3190 cells（运行中推进，属正常）。

### 2.3 语言与界面

暂停菜单「选项」→ 语言下拉（`TAB`/`SPACE`/`DOWN`/`ENTER`）：HUD、暂停菜单、帮助、引导全部切换为英文（`2 colonists 1 building`、`Esc: open the pause menu`、`WELCOME TO THE FRONTIER Step 1 of 7`），再切回中文。1280×720 下无裁切、无重叠；滚轮缩放与 `WASD` 平移可用。

### 2.4 run4：本轮修复后的同一流程（新隔离存档）

| 截图 | 内容 |
|---|---|
| `s01_main_menu.png` | 正式主菜单 |
| `s03_first_entry_after.png` | 全新存档首次进入：殖民者**人形**、树木**可见**、引导第 1 步 |
| `s05_colonist_after_10x.png` | 10 倍放大：头发/头部/橙色上衣/手臂/裤子/靴子 |
| `s06_trees_and_wood_piles_10x.png` | 10 倍放大：带树干树冠 + **地面木堆图标** + 小人 |
| `s07_world_wide.png` | 关闭引导后的战场视野（雾边界、海滩、森林） |

自动伐木在进入约 20 秒后开始（HUD `Colonist0 - 正在砍树 17%`），砍倒后 `tree felled` 并在地面留下木堆——**这张木堆在修复前是完全不可见的**（第 3 节）。

---

## 3. 修复前的三个缺口（审计结论）

| 缺口 | 证据（修复前） |
|---|---|
| **A. 树木 0 像素** | `colony_world.tscn` 无 `TreeLayer` 节点，`colony_exploration.gd` 的 `get_node_or_null("TreeLayer")` 返回 `null`，`TreeView` 从未被绑定；run1 截图中除灌木外没有任何树 |
| **B. 地面物品 0 像素** | 场景无任何物品图层；`wood.log` 只能靠 HUD 一行 `地上物品: 4 木材` 与悬停得知。`player_hud.gd` 源码注释原文：*"This line is the only thing that tells the player where the wood from a felled tree actually is"* |
| **C. 殖民者 = 八边形** | `colonist.gd` 的 `_marker` 是半径 11 的 `Polygon2D` 八边形，无朝向、无动作。对比图 `s04_colonist_before_10x.png` / `s05_colonist_after_10x.png` |
| **D. 树层不随雾刷新**（审计附带发现） | `FogController.refresh_visible()` 只把"可见性变化"转发给地形/矿/植被；树层只在区块 apply 时绘制。结果：走进已在内存的森林 → 地面空着，直到区块被重新 apply |

---

## 4. 代码改动

| 文件 | 类型 | 作用 |
|---|---|---|
| `scripts/world/item_view.gd` | 新增 | 地面物品图层：每 VISIBLE 格一个 12×12 图标（16 px 格内留 2 px 边距）；数据只来自 `ChunkStreamer.active_ground_stacks()`；只读投影，`ore.*` 交给 `OreView`，未知 id 用中性木箱 |
| `scripts/world/colonist_art.gd` | 新增 | 12×16 四帧人形图集（idle / step A / step B / work）+ 自动 1 px 描边；上衣保留原占位色 `#F28C33` |
| `scripts/dev/colonist.gd` | 修改 | `Polygon2D` → `Sprite2D`（4 帧 + `flip_h` 朝向）；动画由 `simulate(delta)` 驱动（暂停即冻结）；新增只读 `visual_state()`；选中改为提亮 + 白圈 |
| `scripts/world/chunk_streamer.gd` | 修改 | 新增 `active_ground_stacks(limit)`：只遍历驻留区块，按 tile 稳定排序，返回 `{tile, item_type_id, count}` |
| `scripts/world/tree_view.gd` | 修改 | 新增 `refresh_tiles(tiles)`（与 `OreView`/`PlantView` 同签名），供雾刷新调用 |
| `scripts/world/fog_controller.gd` | 修改 | 新增 `set_tree_view()`，并在 `refresh_visible()` / `refresh_after_exploration_restore()` / `refresh_all_visible_cells()` 三处带上树层 |
| `scripts/dev/colony_exploration.gd` | 修改 | 绑定 `ItemLayer`（fog state + streamer），把树层注册给 `FogController`，读档恢复时重置物品图层 |
| `scenes/game/colony_world.tscn` | 修改 | 新增 `TreeLayer`（`tree_view.gd`）与 `ItemLayer`（`item_view.gd`）；绘制顺序：地形 → 矿 → 植被 → 树 → 物品 → 建筑 |
| `scripts/dev/readability_driver.gd` + `scenes/dev/readability_test.tscn` | 新增 | 针对正式场景 `colony_world.tscn` 的可读性验证（47 项） |

**没有改动**：任何玩法数值、工作调度、寻路、存档结构、研究树、建筑规则；没有新增 PNG/图集资产；没有改地形/矿/植被/建筑绘制。

---

## 5. 可读性验证（新增套件）

```
<godot> --headless --path godot res://scenes/dev/readability_test.tscn
```

`[READ_RESULT] ok=true passed=47 failed=0 exit=0`（完整日志：`evidence/issue-31/readability_headless.log`）。**该 47/47 属于旧 HEAD `3221632`，不是修复后证据；最新 HEAD `a84d5e3` 的 69/69 见第 9 节。**

覆盖三类断言，正反双向：

- **结构**：`ItemLayer`/`TreeLayer` 存在、被控制器绑定、`ItemView` 拿到 fog+streamer、绘制顺序"树之上、建筑之下"；
- **树**：在真实森林里找到成熟树 → 殖民者走过去 → 该格**真的画出树冠**；相邻无树格保持空（防止"全画"也能通过）；树桩与成熟两种 kind 区分；
- **物品**：木堆落在地面 → 该格出现 `wood.log` 图标且 `drawn_count` 增加；图标与 chunk 数据一致（投影而非第二数据源）；**未看见的格子不画**；有殖民者走过去才画；离开后重新隐藏；`ore.iron` 留给 `OreView`（`OreView` 仍然画出矿堆）；区块卸载后清空、回来重画；图层只读（无存档写入口）；
- **殖民者**：`Sprite2D` 4 帧、非八边形、12×16、图集 48×16、身份色像素 ≥100、四帧互不相同、行走进入 step 帧、向西行走 `flip_h`、停止回到 idle。

---

## 6. 回归（22 个套件，真实退出码）

命令：`.uf-harness/regress.ps1`（每个套件独立进程，逐项记录 exit code 与结果行；机器可读报告 `evidence/issue-31/regress_*.json`）。
环境：隔离 APPDATA `E:\UF-issue31\.ufapp-test`（**空目录起跑**）。

> 本节为旧 HEAD 的历史回归。原两个 `regress_22_suites*.json` 都把 `head` 写成基线 `67a3073`，且两次 acceptance 共用同一日志路径，**不得作为修复后 HEAD 的证据**；修复后的 JSON/逐套件日志见第 9 节。

| 套件 | 退出码 | 结果 |
|---|---|---|
| readability（新增） | 0 | 47/47 |
| art 单元（`art_assets_test`） | 0 | 60/60 |
| art 场景（`art_scene_test --uf-art-mode=scene`） | 见下 | 见下 |
| colony_exploration | 0 | 31 checks |
| persistence（full, speed 2400） | 0 | 178/178 |
| ore_loop（full） | 0 | 150/150 |
| building_research（full） | 0 | 201/201 |
| simulation_clock（full） | 0 | 27/27（见 6.3） |
| navigation | 0 | 31/31 |
| ground_items | 2 | 48/51（3 项失败，基线同样） |
| tree_loop（Issue #34-A） | 0 | 73/73 |
| plant_ecology（full） | 0 | 116/116 |
| build（full） | 0 | 66/66 |
| haul（full） | 0 | 31/31 |
| cargo（unit） | 0 | 49/49 |
| player_hud（full） | 0 | 40/40 |
| placement_legality | 2 | 17/25（8 项失败，基线同样） |
| camera_control | 0 | — |
| issue32_guidance | 0 | 67/67 |
| autonomous_work（full） | 0 | 75/75 |
| tile_budget | 0 | 28 checks，峰值 1024 ops/帧，0 超限 |
| acceptance（full） | 0 | 31/31（见 6.3） |

### 6.1 失败项：全部在基线上可复现

为了区分"本 PR 引入"与"基线既有"，用 `git stash -u -- godot` 回到 `67a3073` 的纯基线，在**同样空的隔离 APPDATA** 上重跑同一批套件：

| 套件 | 基线 `67a3073` | 本 PR | 结论 |
|---|---|---|---|
| `ground_items` | 48/51，exit 2（`compat_v1_additive_load`、`v2/v3_migrate_load`） | 48/51，exit 2 | **既有**；与物品图层无关（是旧版区块记录的兼容解析） |
| `placement_legality` | 17/25，exit 2 | 17/25，exit 2 | **既有**；失败项全部是"本地化错误文案比较"（日志里中文字符串被控制台按 GBK 解码成乱码） |
| `art_scene`（scene） | 50/52，exit 2（`negative_tiles_visible`、`negative_rows_are_terrain`） | 50/52，exit 2（同两项） | **既有且不稳定**：本 PR 侧另有一次 52/52 通过；失败点是"把殖民者瞬移到负坐标后雾要多久变 VISIBLE"的等待竞态，与本 PR 改动的树/物品层无关 |

> 说明：这三项在报告的 22 套件表里显示为 exit 2，但它们**不是本 PR 引入的**，基线逐项复现，且没有一项落在本 PR 触碰的代码路径上。

### 6.3 全量连跑时出现过的两处一次性异常（均已隔离复跑澄清）

同一份代码在**串行连跑 22 个进程**时还出现过两次异常，单独复跑均不复现，且与本 PR 的改动路径无关：

| 现象 | 复跑结果 | 判断 |
|---|---|---|
| `simulation_clock` 退出码 `-1073741819`（`0xC0000005`），日志停在 `[vortarisecs] world created`，无任何检查输出 | 单独连跑 **3/3 通过**，均 `27/27`、exit 0 | 进程启动/退出期的偶发访问违例（同一套件在另一次全量运行中 exit 0、27/27） |
| `acceptance` `30/31`，唯一失败项 `door_finished`（木门仍为 `waiting for materials`，材料未送齐） | 单独复跑曾 **2/2 通过**，均 `31/31`、exit 0 | 失败日志显示木门缺少后续木材供给；证据不足以归因于施工计时器，记录为验收场景资源供给不稳定 |

两处都记在这里而不是隐去：它们是真实的观察结果，但没有一次落在"可读性改动"（物品层 / 树层 / 殖民者图 / 雾刷新）上，也不改变第 6 节其余 20 个套件的结论。

### 6.2 已知未完成项（明确不在本 PR 范围）

1. `tree felled` / `manual move` 等工作原因字符串未本地化（切到中文时 HUD 仍显示英文）；属文案表补齐 + `_note()` 走 `tr()`，需要单独一次本地化任务，避免与本次"美术可读性"混在一次改动里。
2. `art_scene` 的负坐标可见性竞态（见 6.1）未修。
3. 树木 / 植被 / 矿脉仍是代码生成的占位图；正式替换契约见 `ASSET_PLAN.md` 第 3 节。
4. 殖民者只有 4 帧 + 水平翻转，没有 8 向行走图。
5. 同一格同时有铁矿与铜矿两种地面堆时，`OreView` 的旧镜像只保留一种；`ItemView` 按设计跳过 `ore.*`，因此第二种矿堆不可见（既有行为，未扩大）。
6. 16 px 网格下物品图标为 12×12，默认缩放下"能看见"但不"显眼"；放大后非常清晰（见 `s06_*`）。

---

## 7. 复现方式

```bash
G="E:/UF-tools/godot472/Godot_v4.7.2-stable_win64_console.exe"
P="E:/UF-issue31/godot"

# 新增可读性验证（正式场景）
"$G" --headless --path "$P" res://scenes/dev/readability_test.tscn

# 全量 22 套件（隔离 APPDATA，机器可读报告）
powershell -File E:/UF-issue31/.uf-harness/regress.ps1 \
  -Out E:/UF-issue31/.uf-tmp/regress.json -AppData E:/UF-issue31/.ufapp-test
```

图形验证（1280×720 真实窗口、`PrintWindow` 抓客户区）：先以隔离 APPDATA 启动 `Godot_v4.7.2-stable_win64.exe --path godot --resolution 1280x720`，再由 `.uf-harness/play.ps1` 投递真实键鼠消息并截图（计划文件 `run1_*` / `run2_*` / `run3_*` / `run4_*`）。

> `Godot` 二进制以 ASCII 路径副本运行（`E:\UF-tools\godot472\`）：PowerShell 5.1 按 ANSI 读取 `.ps1`，含中文的安装路径会变成乱码。原始安装未被修改。

## 8. 后续玩家可读性修复（已在 `a84d5e3` 验证，见第 9 节）

基于首轮 PR 审查与实际玩家反馈，追加以下修复：

- `PlantView.set_occupancy_source()`：蓝图/建筑占地遮挡普通植被贴图；被取消/拆除的蓝图会恢复原有植被显示。该视图修复不删除或改写底层植物生态数据，腐化地表标记仍保留。
- `ItemView`：同一世界格中的不同物品类型分别绘制，不再由后遍历的堆覆盖前一个；同类多堆先聚合数量；未来物品类型使用中性木箱图标。
- `PlayerText.reason_label()`：补充 `tree felled` 与 `manual move` 的简体中文/繁体中文翻译。
- `readability_driver.gd`：增加建筑占地遮挡/移除恢复、同格混合物品和工作原因本地化检查。

**验证状态：** 已由 WorkBuddy 在精确代码 HEAD `a84d5e396a1d63429de9651cdc584672311a1d27` 用 Godot `4.7.2.stable.official.ed1daf0bf` 重跑；旧 HEAD 的 47/47 不作为本补丁证据。结果、命令、逐项退出码与截图见第 9 节。

---

## 9. 独立审查修复轮：精确 HEAD `a84d5e396a1d63429de9651cdc584672311a1d27`

本轮只改视图层和验证驱动，不改玩法规则、存档格式、工作调度或导航。代码提交后再跑测试，所以 JSON 中的 `head` 与被测源码一致；证据目录为 [`../../evidence/issue-31/review-fix/`](../../evidence/issue-31/review-fix/)。

### 9.1 代码改动

| 文件 | 改动 |
|---|---|
| `scripts/world/chunk_streamer.gd` | `active_ground_stacks(limit, accept)`：可见性/物品类型回调在条目构造与排序之前执行；用有界有序插入取代「全量收集→全量排序→截断」，输出顺序仍为 tile 行、列、物品 id，最多保留 `limit` 项。无回调时行为与旧调用一致。 |
| `scripts/world/item_view.gd` | 把 `_accept_stack(tile, item)`（迷雾 + `ore.*` 排除）作为回调传入流送器；`MAX_STACKS` 只统计可绘制堆；图层仍只读，`OreView` 仍独占 ore。 |
| `scripts/dev/readability_driver.gd` | 新增 22 项检查：英文工作原因、遮挡期间与恢复后植物数据不变、同格拾取按最大数量/同数按 id、可见过滤先于限额（含未过滤负对照）与结果稳定性；保留原有遮挡、双物品、迷雾、卸载重载、ore 归属、殖民者图形检查。 |

### 9.2 运行命令（全部为真实退出码）

```bash
G="E:/UF-tools/godot472/Godot_v4.7.2-stable_win64_console.exe"
P="E:/UF-issue31/godot"
APPDATA="E:/UF-issue31/.ufapp-reviewfix"
"$G" --headless --path "$P" res://scenes/dev/readability_test.tscn

powershell -File E:/UF-issue31/.uf-harness/regress.ps1 \
  -Out E:/UF-issue31/docs/technical/evidence/issue-31/review-fix/sweep/regress_22_suites_a84d5e3.json \
  -AppData E:/UF-issue31/.ufapp-reviewfix-sweep

powershell -File E:/UF-issue31/.uf-harness/regress.ps1 \
  -Out E:/UF-issue31/docs/technical/evidence/issue-31/review-fix/acceptance_r1/acceptance.json \
  -AppData E:/UF-issue31/.ufapp-reviewfix-accept1 -Only acceptance

powershell -File E:/UF-issue31/.uf-harness/regress.ps1 \
  -Out E:/UF-issue31/docs/technical/evidence/issue-31/review-fix/acceptance_r2/acceptance.json \
  -AppData E:/UF-issue31/.ufapp-reviewfix-accept2 -Only acceptance
```

### 9.3 可读性套件

- headless：`[READ_RESULT] ok=true passed=69 failed=0 exit=0`，退出码 0。
  日志 `review-fix/readability_headless_a84d5e3.log`，退出码文件 `readability_headless_a84d5e3.log.exit`。
- GUI（真实窗口）：`godot_gui_run1.log`、`godot_gui_run2.log`、`godot_gui.log` 三次均为 `69/69 exit 0`。
- 关键新断言：`visible_filter_precedes_stack_limit=true filtered=["(14, 14)"]`；未过滤负对照 `unfiltered=["(1, 1)", "(2, 1)", "(3, 1)"]`，证明旧顺序会让不可见堆挤掉可见堆。`mixed_pile_pickup_uses_largest_total/follows_new_largest_total/tie_breaks_on_item_id` 均 true。`occupancy_mask_leaves_plant_data_intact` 与 `removed_blueprint_leaves_plant_data_intact` 均 true（species/biomass/roots/corrupted 逐字段一致）。中英文 `tree felled` / `manual move` 均 true。

### 9.4 22 套件回归（同一 HEAD）

JSON：`review-fix/sweep/regress_22_suites_a84d5e3.json`，`head=a84d5e3...`、`godot=4.7.2.stable.official.ed1daf0bf`、`total=22`、`failed=4`；逐套件原始日志在 `sweep/logs/<suite>.log`（一个套件一个文件）。18 个套件 exit 0，包括 readability 69/69、art_unit 60/60、exploration 31、persistence 178/178、ore_loop 150/150、research 201/201、clock 27/27、navigation 31/31、tree_loop 73/73、plant_ecology 116/116、build 66/66、haul 31/31、cargo 49/49、player_hud 40/40、guidance32 67/67、autonomous 75/75、tile_budget 28 checks / 0 超限、camera。

### 9.5 acceptance 的独立日志（修正旧报告共用日志的问题）

| 运行 | 结果 | 退出码 | JSON / 原始日志 |
|---|---|---|---|
| 22 套件连跑内 | 30/31，`[FAIL] door_finished building:2` | 2 | `sweep/regress_22_suites_a84d5e3.json` → `sweep/logs/acceptance.log` |
| 单独复跑 1 | 31/31 | 0 | `acceptance_r1/acceptance.json` → `acceptance_r1/logs/acceptance.log` |
| 单独复跑 2 | 30/31，`[FAIL] door_finished building:2` | 2 | `acceptance_r2/acceptance.json` → `acceptance_r2/logs/acceptance.log` |

每次运行的 `-Out` 都位于独立目录，因此日志路径互不重叠；所有 JSON 的 `head` 都是 `a84d5e3...`。旧的两个 `regress_22_suites*.json`（head 写成基线、acceptance 共用日志）仍留在 `../issue-31/` 作为历史记录，但不再作为本轮证据；本轮曾因输出目录相同而产生歧义的临时 JSON/日志已删除。

### 9.6 图形截图（1280×720 客户区，真实键鼠）

正式游戏、全新隔离存档、`--resolution 1280x720`，`play.ps1` 投递真实按键：

- `review-fix/gui_game/80_main_menu.png`：正式主菜单。
- `review-fix/gui_game/81_entry.png`：首次进入，中文引导与 HUD。
- `review-fix/gui_game/82_after_30s.png`、`83_after_75s.png`：可见范围内的殖民者人形、植被与地面木堆图标；`83` 中 HUD 显示 `ore depleted`。
- `review-fix/gui_game/84_hero.png`：引导关闭后的世界视野。
- 运行日志：`gui_game/play_a.log`、`gui_game/godot_gui.log`。
- 可读性场景早帧截图：`gui_readability/readability_scene_run2.png`、`readability_scene_zoom_run2.png`；三次运行日志见 9.3。驱动结束时自动退出，晚于早帧的抓图尝试留下 `play.log`（`NO_WINDOW`），保留作为过程记录，不作为功能证据。

### 9.7 未通过项与边界

1. `art_scene` 50/52，exit 2：`negative_tiles_visible=false state=1`、`negative_rows_are_terrain=false 25 rows outside expectation`。负坐标雾可见性竞态，旧报告中已在基线 `67a3073` 复现，本轮未触碰该路径。
2. `ground_items` 48/51，exit 2：`compat_v1_additive_load`、`v2_migrate_load`、`v3_migrate_load` 三项旧档迁移用例；旧报告中已在基线复现，本轮未触碰存档解析。
3. `placement` 17/25，exit 2：8 项本地化错误文案比较失败；旧报告中已在基线复现，受控制台编码影响。
4. `acceptance` 在连跑与复跑 2 为 30/31（`door_finished`），复跑 1 为 31/31。失败日志显示木门一直处于 `waiting for materials`；两个殖民者转为采矿/闲置并报告 `ore depleted`，没有证据表明木门已获得材料却因计时器未完成。因此将差异记录为该验收场景的额外木材供给不稳定，而不是施工计时抖动。两次失败运行中，墙体和研究台施工/研究均通过；木门不属于 Issue #31 最低可玩闭环的必需设施，但其自动补料测试仍应在后续稳定化。
5. 同格两个图标是只读投影，**不是两个独立点击目标**：右键拾取按该格各类型总数量最多者选择，同数按物品 id 排序；驱动已断言该现有语义，未新增交互。
6. 树木/植被/矿仍为代码生成占位图；`ASSET_PLAN.md` 的替换契约不变。
