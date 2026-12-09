# MVP-05-B 本地验收记录（Issue #77）

本目录保存 MVP-05-B「木工作坊与真实木板产出」的可复现验收记录。所有 Godot 进程都在隔离
`APPDATA` 下运行（见 `runs/*/environment.txt` 的 `ISOLATION`），日常存档槽未被读写。

## 1. 环境

| 项目 | 值 |
| --- | --- |
| Godot | `4.7.2.stable.official.ed1daf0bf`（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| **实际测试 HEAD（本轮完整矩阵）** | `4702ffacfdd689f9c862212154441039710f235a`，干净 worktree `E:/UF-pr78-scan-clean`，测试前 `git status --porcelain` 为空；见 §2E 与 `runs/head-4702ffacfdd6/` |
| 历史基准工作树 HEAD | `1381e99a243b4cb1a78a11e40cfb268e1ef3e614`，隔离 worktree `E:/UF-pr78-multistorage`，工作树含多仓库取料修复、HUD 文案修复与新增测试（即随后新提交的内容） |
| 历史精确提交矩阵 HEAD | `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`，`E:/UF-pr78-final-d4` 干净 checkout 完整矩阵 |
| 历史修复工作树 HEAD | `9dda82c61b8becb8672e2227563ae1c43559343c`，`E:/UF-pr78-hud-logistics` 工作树含随后成为 `d4abb1c` 的 HUD 状态修复与新测试改动 |
| 历史完整矩阵 HEAD | `5c96e31287d0c8c64bcb37b576d26e97c846bc90`，证据见 `runs/head-5c96e31287d0/` |
| 历史精确提交验证 HEAD | `b49dadbdaca39c10addaff97f7c12f497ffb2f9a`，全新隔离 worktree，测试前 `git status --porcelain` 为空，仅重跑两个 carrier 进程 |
| 父提交 | `4702ffa` 的父提交为 `26d4841afd89c95e3ad31f2a7ecfdebff70ad055`；`1381e99` 的父提交为 `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`；更早基线父提交 `45ee8558e9ba19f5d714d95819e130b1d562fb47` |
| 驱动 | `godot/scripts/dev/production_driver.gd` + `godot/scenes/dev/production_test.tscn` |
| 一键复跑 | `bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

**本轮**（`4702ffa`）每个进程的 `*.cmdline.txt` / `*.exit` / `*.stdout.log` / `*.stderr.log` /
`*.appdata.txt` 都在 `runs/head-4702ffacfdd6/` 下；`manifest.txt` 记录 HEAD、父提交与工作树状态。
上一轮 `1381e99` 的证据在 `runs/head-1381e99a243b/`，历史精确提交矩阵在 `runs/head-d4abb1c3195f/`
（含 `README.md`），历史修复工作树矩阵在 `runs/head-9dda82c61b8b/`，更早完整矩阵在
`runs/head-5c96e31287d0/`，父提交对照在 `runs/head-5c96e31287d0/baseline-c0dacf5-current/`，
精确提交 `b49dadb` 的干净 checkout 验证证据在 `runs/head-b49dadbdaca3/`，均未被覆盖。

## 2. 矩阵与结果（历史 `1381e99` 基准工作树完整重跑）

| 套件 | 命令要点 | 结果 |
| --- | --- | --- |
| `production_full` | `--uf-production-mode=full` | **138/138**，exit 0 |
| `production_prepare` | `--uf-production-mode=prepare --uf-save-slot=mvp05b_production` | **3/3**，exit 0 |
| `production_verify` | `--uf-production-mode=verify --uf-autoload-save --uf-save-slot=mvp05b_production` | **7/7**，exit 0 |
| `carrier_prepare` | `--uf-production-mode=carrier_prepare --uf-save-slot=mvp05b_carrier_recovery` | **14/14**，exit 0 |
| `carrier_verify` | `--uf-production-mode=carrier_verify --uf-autoload-save --uf-save-slot=mvp05b_carrier_recovery` | **21/21**，exit 0 |
| `status_one_log` | `--uf-production-mode=status_one_log` | **16/16**，exit 0 |
| `logistics_negative` | `--uf-production-mode=logistics_negative` | **31/31**，exit 0 |
| `multi_storage` | `--uf-production-mode=multi_storage` | **17/17**，exit 0，近仓阻断后走远仓 |
| `colonist_label` | `--uf-production-mode=colonist_label` | **7/7**，exit 0，选中殖民者卡片显示具体生产腿文案 |
| `gui_1280x720` | `--windowed --resolution 1280x720 --uf-production-mode=gui` | **30/30**，exit 0，viewport 1280×720 |
| `gui_900x600` | `--windowed --resolution 900x600 --uf-production-mode=gui` | **30/30**，exit 0，viewport 900×600 |
| `headless_storage` | `--uf-storage-mode=full` | 85/85 |
| `headless_haul` | 默认 full | 31/31 |
| `headless_cargo` | 默认 unit | 49/49 |
| `headless_build` | 默认 full | 66/66 |
| `headless_building_research` | `--uf-02c-mode=full` | 201/201 |
| `headless_persistence` | 默认 | 178/178 |
| `headless_food_loop` | 默认 | 88/88 |
| `headless_rest_loop` | 默认 | 83/83 |
| `headless_autonomous_work` | 默认 | 75/75 |
| `headless_player_hud` | 默认 full | 43/43 |
| `headless_simulation_clock` | 默认 | 27/27 |
| `headless_work_identity` | 默认 full | 120/120 |
| `headless_readability` | 默认 | 69/69 |
| `headless_art_scene` | 默认 | 60/60 |
| `headless_ground_items` | 默认 unit | **48/51**（既有红，见 §4） |
| `headless_placement_legality` | 默认 | **17/25**（既有红，见 §4） |

`import` 退出码 0；stderr 仅 3 条既有 `power_grid.gd` 解析错误（`is_power_conduit` /
`power_demand` / `power_supply`），该脚本不在本切片内，`main` 同样存在。

## 2A. 精确提交 `b49dadb` 干净 checkout 验证

本次只验证新增的两个跨进程测试，没有重跑上表矩阵。

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-final-b49`，detached HEAD = `b49dadbdaca39c10addaff97f7c12f497ffb2f9a` |
| 测试前状态 | `git status --porcelain` 为空（`runs/head-b49dadbdaca3/status-before.txt`，0 字节） |
| 运行方式 | 证据先在 worktree 外暂存，进程结束后复制进仓库，避免证据目录本身让 checkout 变脏 |
| 进程 A | `carrier_prepare`，14/14，`exit=0` |
| 进程 B | `carrier_verify`，21/21，`exit=0` |
| 隔离 | A/B 各自独立 APPDATA 根路径；各自 `Godot/app_userdata/Unbroken Frontier` junction 到同一个共享 userdata，存档槽 `mvp05b_carrier_recovery` |
| 证据 | `runs/head-b49dadbdaca3/`（`README.md`、`*.cmdline.txt`、`*.appdata.txt`、`*.stdout.log`、`*.stderr.log`、`*.exit`、`results-summary.txt`） |

干净 checkout 首次直接启动两个测试时，因缺少 Godot 生成的翻译二进制与 `.godot/imported`
贴图资源而失败（A 为 0/3、`exit=1`，B 为 0 条断言、`exit=1`）。原始输出保留在
`runs/head-b49dadbdaca3/attempt-1-no-import/`。随后执行一次 Godot 标准资源导入
（`setup_import.*`，`exit=0`，不是测试用例），再做上述两进程验证并全绿。没有修改测试期望、
测试代码或生产代码。

## 2B. 历史修复工作树完整矩阵（`9dda82c` 工作树）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-hud-logistics`，HEAD `9dda82c61b8becb8672e2227563ae1c43559343c` |
| 工作树内容 | 含当时的 HUD 状态修复、两个新测试模式、GUI 种子调整与验收脚本改动（即随后成为 `d4abb1c` 的提交）；取料/加工/claim/carrier 逻辑未改 |
| 证据 | `runs/head-9dda82c61b8b/`，含 `manifest.txt`、每进程命令/stdout/stderr/exit/APPDATA、两档 GUI 各 6 张截图 |
| 新增结果 | `status_one_log` 16/16、`logistics_negative` 31/31，exit 均为 0 |
| 基线红 | `headless_ground_items` 48/51、`headless_placement_legality` 17/25，与父提交对照一致，该轮无新增失败 |

单次仓储种子改为 1 后，两档 GUI 各 30/30；GUI 中新增断言确认 cargo=1、storage=0 时 HUD 不显示
“等待木材”，并在携带中与加工中分别显示对应状态。`carrier_prepare` 14/14 与 `carrier_verify`
21/21 继续通过；未添加 `_assign_work()` guard，未改 carrier 过滤。

## 2C. 历史精确提交矩阵（`d4abb1c`，干净 checkout）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-final-d4`，detached HEAD = `d4abb1c3195f2070d4ebc05ae7c25bf098029f56` |
| 测试前状态 | `git status --porcelain` 为空（worktree 刚建立，未做任何改动） |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-final-d4-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成资源，不算测试用例 |
| 该轮结果 | §2 表格全部重跑：`production_full` 138/138、prepare/verify 3/3 & 7/7、carrier 14/14 & 21/21、`status_one_log` 16/16、`logistics_negative` 31/31、两档 GUI 各 30/30、14 个相关回归全绿 |
| 基线红 | `headless_ground_items` 48/51、`headless_placement_legality` 17/25；失败断言与 `runs/head-9dda82c61b8b/` 及父提交对照逐项一致，该轮无新增失败 |
| 证据 | `runs/head-d4abb1c3195f/`，151 个文件，含每进程命令/stdout/stderr/exit/APPDATA、`manifest.txt`、两档 GUI 各 6 张截图与 `README.md` |
| 该轮改动 | 只新增证据与更新报告；不改产品代码、测试期望、测试代码或验收脚本 |

## 2D. 本轮完整矩阵（`1381e99` 基准工作树，含多仓库修复与文案修复）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-multistorage`，从 `1381e99a243b4cb1a78a11e40cfb268e1ef3e614` 建立 |
| 工作树内容 | 含本轮多仓库取料修复（`_storages_holding` + 多候选）、`PlayerText.job_label()` 两条生产腿文案与本地化、`multi_storage` / `colonist_label` 新测试与验收脚本改动；claim key、库存所有权、转账顺序与调度器未改 |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-final-d4-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成资源，不算测试用例 |
| 本轮结果 | §2 表格全部重跑并新增两行：`multi_storage` **17/17**、`colonist_label` **7/7**，其余与历史矩阵一致（full 138、prepare/verify 3/7、carrier 14/21、status 16、logistics 31、两档 GUI 各 30、14 个相关回归全绿） |
| 基线红 | `headless_ground_items` 48/51、`headless_placement_legality` 17/25；失败断言与 `runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 及父提交对照逐项一致，**本轮无新增失败，也没有隐去这两条红** |
| 证据 | `runs/head-1381e99a243b/`，161 个文件，含每进程命令/stdout/stderr/exit/APPDATA、`manifest.txt`、两档 GUI 各 6 张截图 |
| 反向验证 | 临时把取料候选恢复为“只选最近仓库”后，`multi_storage` 从 17/17 降为 11/17（6 条失败：工人不取料、无木板）；恢复修复后回到 17/17，证明测试覆盖真实缺陷 |

`runs/head-c79408f08f9b/`、`runs/head-29422ad6a676/`、`runs/head-5c96e31287d0/` 是更早历史轮次，
另见 §2A 的精确提交 carrier 复跑、§2B 的历史修复工作树矩阵、§2C 的历史精确提交矩阵、§2D 的
`1381e99` 基准工作树矩阵与 §2E 的本轮精确提交矩阵。
产品取料转账、claim 与调度结构在所有轮次之间没有变化；各轮只改取料候选生成与玩家文案。

## 2E. 本轮精确提交矩阵（`4702ffa`，干净 checkout）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-scan-clean`，detached HEAD = `4702ffacfdd689f9c862212154441039710f235a` |
| 父提交 | `26d4841afd89c95e3ad31f2a7ecfdebff70ad055`（上一轮多仓库取料修复） |
| 测试前状态 | `git status --porcelain` 为空（worktree 刚建立，未做任何改动） |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-scan-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成翻译二进制与 `.godot/imported`，不算测试用例，也不改测试期望 |
| 该轮改动 | `colony_exploration.gd` 新增 `_storages_in_pass_order()`：取料候选每轮按仓库数轮转一位再套 8 条上限；`work_dispatch_stats()` 增加只读字段 `production_candidate_cap`；`production_driver.gd` 新增 `storage_scan` 24 条断言并接入验收脚本。claim key、库存所有权、取料转账顺序、存档 schema、调度器与路径预算均未改 |
| 该轮结果 | `production_full` 138/138、prepare/verify 3/3 与 7/7、carrier 14/14 与 21/21、`status_one_log` 16/16、`logistics_negative` 31/31、`multi_storage` 17/17、**`storage_scan` 24/24**、`colonist_label` 7/7、两档 GUI 各 30/30、14 个相关回归套件全部 exit 0 |
| 基线红 | `headless_ground_items` **48/51**（exit 2）、`headless_placement_legality` **17/25**（exit 2）；失败断言与 `runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 及父提交对照逐项一致，本轮无新增失败，未改测试期望 |
| 证据 | `runs/head-4702ffacfdd6/`，166 个文件，含每进程 `cmdline/stdout/stderr/exit/appdata`、`godot-version.txt`、`manifest.txt`（HEAD、父提交、工作树状态）、两档 GUI 各 6 张截图与 `README.md`；另有 `reverse-check/` 反向验证日志 |
| 反向验证 | 在 `E:/UF-pr78-fair-storage` 上临时把候选生成恢复为稳定 ID 前缀扫描后重跑同一 `storage_scan`：67 个调度轮次内 carried 始终为 0、9 号仓库存仍为 2、无木板，`scan_fetched_from_reachable_tail` 等 6 条断言失败（`reverse-check/storage_scan_old_prefix_scan.stdout.log`、`.exit` = 1）；恢复修复代码后 24/24 |

## 3. `production_full` 覆盖的 138 条断言

| 分组 | 条数 | 内容 |
| --- | --- | --- |
| 数据层 | 17 | `wood.plank` 稳定 ID、工坊可建造/功能分类/阻挡移动/生产类型、配方归属与数值、仓库接受集合与容量不变、`production` 是已知工作身份 |
| 账本（ColonyState） | 21 | 订单记录随建筑创建、默认关闭、配方/时长查询、未开单不推进、秒数记账与钳制、幂等完成、只在产出后复位、蓝图不能开单、非生产建筑拒绝、拆除清理 |
| schema 7 严格解码 | 16 | 往返、拒绝未知 owner / 非 bool 标记 / 负进度 / 越界进度 / 缺行 / 重复行 / **蓝图带运行中订单**、污染探测不变、v6 迁移补齐关闭记录、v6 夹带 `production` 拒绝 |
| WorkSettings v5 | 7 | 旧档缺 `production` 读作 0，其余优先级不变，序列化列出该工作，往返保持 0 |
| 建造路径 | 9 | 蓝图阶段不能开单、上下文菜单不给开关、真实搬运建造、完工后菜单出现开关、命令开单、报表可读 |
| 生产循环 | 16 | 从仓库取料入 cargo（仓库先减少）、claim 持有、两段工作身份、地面出现木板、时钟复位、一料一板、守恒、持续生产、料空即停、无多余产出 |
| 暂停 | 12 | 工作途中暂停：订单关、cargo 不减、工人停、claim 释放、时钟冻结在 0.12s、零产出、守恒；恢复后完成同一件；真实上下文菜单暂停 |
| 故障注入 | 14 | 取料搬运 `produce_storage` / `produce_cargo`、扣料 `produce_input`、产出写入 `produce_output`：每次拒绝都回到上一步状态，重试只提交一次 |
| 争用 | 7 | 两工人一工位：同一输入不被复制、峰值携带 ≤ 1、恰好两板、仓库清空、`work_report` 暴露 `production` 优先级 |
| 回库 | 7 | 地面木板被既有搬运入库、地面清空、守恒、`wood.plank` 可被 MVP-05-A 取出订单取走 |
| 存档 | 9 | 进度推进后保存、读档后订单与进度恢复、claim 只由活着的工人生成（不是从存档还原）、守恒且不复制 cargo |
| GUI 坐标 | 2 | 屏幕/世界往返（每次 GUI 点击前） |

## 3A. carrier 跨进程恢复测试（本轮新增）

| 阶段 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `carrier_prepare` | 14 | 两人 production 优先级均为 1；`Colonist0` 先于 `Colonist1`；`Colonist0` 用真实移动命令保持忙碌；`Colonist1` 真实从 storage 取走 1 个 `wood.log`；保存时 `Colonist0` cargo=0、`Colonist1` cargo=1、storage=0、claim=`Colonist1`、failed-target=0、原木总量=1、木板总量=0 |
| `carrier_verify` | 21 | 新进程读档后订单/cargo/优先级恢复，初始 claim 为空（无旧 claim 依赖）；`Colonist0` 被先评估但未领取 produce，`Colonist1` 重新获得 claim 并完成生产；failed-target 全程保持 0；最终原木 0、木板 1、总量守恒；`Colonist0` 始终 cargo=0 |

测试直接复用现有只读接口 `debug_failures_for("produce:<id>")` 与 `debug_claim_owner()`，未为失败计数新增调试框架。实测未触发生产代码修改：`_measure_candidates()` 的 carrier 过滤在跨进程读档边界下有效。该结果与 §2A 在精确提交 `b49dadb` 干净 checkout 上的复跑一致，本轮再次全绿。

## 3B. 单原木状态与物流负向测试（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `status_one_log` | 16 | 完成 storage/workshop 后只放 1 根原木；真实调度取料后 cargo=1、storage=0；`production_report().status` 不返回 `waiting for input`，HUD 不显示“等待木材”；随后依次观察到 `carrying input`、`working` 且进度 > 0；最终原木 0、木板 1、总量守恒 |
| `logistics_negative` | 31 | ① `produce_storage` 拒绝扣料：原木仍 1、cargo=0、无木板、claim 不陈旧、failed-target<3、清除故障后产出 1 板；② fetch 路线被动态阻挡且工人保持工作离开站点：claim 释放、原木仍在 storage、无木板、恢复路线后产出；③ 持料后 workshop 路线被阻挡：cargo 仍 1、无木板、claim 释放、恢复后该 cargo 恰好产出 1 板 |

三组负向场景都通过现有 `debug_inject_transfer_fault` / `debug_block_tile` /
`debug_move_colonist_keep_work` / `debug_dispatch_now` 完成，没有引入新的通用故障注入系统，
也没有伪造 cargo。`production_report()` 与 HUD 现在都从派生的 `status` 读取，
`carrier / worker / fetching / input_stored` 仍保留供既有断言使用。

## 3C. 多仓库取料与殖民者详情文案（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `multi_storage` | 17 | 工坊 + 两个各 2 根原木的仓库；近仓交互格曼哈顿距离 4、远仓 10；阻断近仓交互格及周围 8 格后，真实调度仍取到料：carried=1、近仓仍 2、远仓变 1；failed-target=0；随后恰好产出 1 板、远仓仍 1、近仓仍 2、总量守恒（基线 4 根原木 → 3 根原木 + 1 板）、claim 释放 |
| `colonist_label` | 7 | 真实取料过程中选中殖民者，卡片依次显示「正在为 木工作坊 取原料」与「正在 木工作坊 加工」，不是泛化 `Walking` / `Working`；两条腿都被观察到，生产最终仍产出 1 板 |

`multi_storage` 通过现有 `debug_block_tile` / `_site_tiles` 制造近仓路线不可达，取料转账与 claim
仍是真实路径；没有伪造 cargo、没有新增故障注入框架。反向验证（临时恢复“只选最近仓库”）使该套件
从 17/17 变为 11/17，确认它覆盖真实缺陷。`colonist_label` 直接读取 HUD 的 `_colonist_text()`，
文案经本地化表翻译，四种语言均提供词条。

## 3D. 仓库候选轮转（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `storage_scan` | 24 | 1 个工坊 + 9 个各 2 根原木的完工仓库；按稳定 ID 排序后前 8 个仓库只阻断其唯一交互格（`find_path` 真实返回 `target_blocked`），第 9 个保持可达。测试先对齐调度轮次，使第 1 轮候选窗口从第 2 个仓库开始、第 9 仓排在第 8 位，超出每名工人 6 次寻路预算而未被测量，因此该轮必然拿不到料；随后窗口每轮轮转一位。实测 9 个调度轮次后 carried=1、9 号仓 2→1、8 个不可达仓仍各 2、failed-target=0、无物品丢失；再恰好产出 1 块木板，总量守恒（18 根原木 → 17 根 + 1 板），claim 释放 |
| `storage_scan`（预算） | 同上 | `max_pass_calls=12` 未超 `path_budget=12`；`max_path_attempts=6`、`path_budget=12`、`production_candidate_cap=8` 三条上限均与修复前一致；`debug_failures_for("produce:<workshop>")` 全程 0，未被不可达候选消耗 |

`storage_scan` 只用 `debug_block_tile` 阻断交互格，取料、行走、加工与 claim 全是真实调度路径；
没有伪造 cargo、没有第二套物流，也没有放宽候选上限或路径预算。反向验证（临时恢复稳定 ID 前缀扫描）
在同一场景下 67 个调度轮次仍未取到料（carried=0、9 号仓 2、无木板），6 条断言失败，确认该测试
覆盖真实缺陷。

## 4. 已知红（基线一致，非本切片引入）

| 套件 | 本分支 | 父提交 `c0dacf5` | 说明 |
| --- | --- | --- | --- |
| `headless_ground_items` | 48/51 | 48/51 | 3 条 chunk 兼容性断言，基线一致 |
| `headless_placement_legality` | 17/25 | 17/25 | 8 条本地化错误文案断言（Issue #52 基线） |

父提交列在同一 Godot 4.7.2 环境下重新实测，失败断言与 PR HEAD 一一对应。对照日志：
`runs/head-5c96e31287d0/baseline-c0dacf5-current/`（父提交 `c0dacf5` 上的同两条套件输出）。
历史 `9dda82c` 完整矩阵得到 48/51 与 17/25，原始日志在 `runs/head-9dda82c61b8b/`；
历史 `d4abb1c` 干净 checkout 完整重跑同样得到 48/51 与 17/25，原始日志在 `runs/head-d4abb1c3195f/`；
`1381e99` 基准工作树完整矩阵再次得到 48/51 与 17/25，原始日志在 `runs/head-1381e99a243b/`；
**本轮 `4702ffa` 干净 checkout 完整矩阵仍是 48/51 与 17/25**，三条 `ground_items` 失败断言
与八条 `placement_legality` 失败名称都与历史轮次逐项一致，原始日志在 `runs/head-4702ffacfdd6/`。
各轮都没有新增失败，也没有把基线红写成全绿。

## 5. 截图

`gui_1280x720/shots/` 与 `gui_900x600/shots/` 各 6 张，均由正式入口驱动：

1. `01_workshop_blueprint_placed` — 通过「建造」按钮 + Architect 菜单数字键放置蓝图
2. `02_workshop_completed` — 真实搬运材料后完工
3. `03_production_context_menu` — 右键工坊，菜单出现「开始生产订单 / 拆除」
4. `04_worker_carrying_log_to_workshop` — 工人背着 1 个木料走向工坊
5. `05_plank_on_the_ground` — 工坊旁地面上出现木板图标，HUD 生产行显示 `加工中 x/4.0 秒`
6. `06_plank_in_storage` — 既有搬运把木板送回仓库，HUD 容量行随之变化

## 6. 复跑方式

```bash
bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh
```

脚本使用 `E:/UF-PR-Validation/ux02-helpers.sh` 的 `uf_init / uf_import / uf_suite / uf_raw /
uf_gui / uf_finalize`，每个进程独立 `APPDATA`，证据目录按 `head-<sha>` 命名。全新 checkout 必须先
执行 `uf_import`（或等价的 `godot --headless --path godot --import`）生成翻译与贴图资源，否则测试
会在脚本预加载阶段失败；这与 carrier 逻辑无关。本轮脚本内已包含 `uf_import`，见
`runs/head-4702ffacfdd6/import.*`；退出码 0，全部测试正常完成。
