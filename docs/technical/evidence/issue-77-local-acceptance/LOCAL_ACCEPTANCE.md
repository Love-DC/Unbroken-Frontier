# MVP-05-B 本地验收记录（Issue #77）

本目录保存 MVP-05-B「木工作坊与真实木板产出」的可复现验收记录。所有 Godot 进程都在隔离
`APPDATA` 下运行（见 `runs/*/environment.txt` 的 `ISOLATION`），日常存档槽未被读写。

## 1. 环境

| 项目 | 值 |
| --- | --- |
| Godot | `4.7.2.stable.official.ed1daf0bf`（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| **实际测试 HEAD（本轮完整矩阵）** | `3f6ad77885feb0ad66c486baf823badadca649fa`，干净 worktree `E:/UF-pr78-tail-clean`，测试前 `git status --porcelain` 为空（`status-before.txt` 0 字节；运行结束时仅证据目录未跟踪 + 2 个 Godot 生成的 `.uid`，无 `M`/`D`）；见 §2H 与 `runs/head-3f6ad77885fe/` |
| 上一轮精确提交矩阵 HEAD | `2ec1828ec372e7427bdbbc7558f218bb0f756e47`，干净 worktree `E:/UF-pr78-fair5`，见 §2G 与 `runs/head-2ec1828ec372/` |
| 更早精确提交矩阵 HEAD | `a642b59417bf654a87a6005d84f769ed0df35332`，干净 worktree `E:/UF-pr78-fair-clean`，见 §2F 与 `runs/head-a642b59417bf/` |
| 更早精确提交矩阵 HEAD | `4702ffacfdd689f9c862212154441039710f235a`，干净 worktree `E:/UF-pr78-scan-clean`，见 §2E 与 `runs/head-4702ffacfdd6/` |
| 历史基准工作树 HEAD | `1381e99a243b4cb1a78a11e40cfb268e1ef3e614`，隔离 worktree `E:/UF-pr78-multistorage`，工作树含多仓库取料修复、HUD 文案修复与新增测试（即随后新提交的内容） |
| 历史精确提交矩阵 HEAD | `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`，`E:/UF-pr78-final-d4` 干净 checkout 完整矩阵 |
| 历史修复工作树 HEAD | `9dda82c61b8becb8672e2227563ae1c43559343c`，`E:/UF-pr78-hud-logistics` 工作树含随后成为 `d4abb1c` 的 HUD 状态修复与新测试改动 |
| 历史完整矩阵 HEAD | `5c96e31287d0c8c64bcb37b576d26e97c846bc90`，证据见 `runs/head-5c96e31287d0/` |
| 历史精确提交验证 HEAD | `b49dadbdaca39c10addaff97f7c12f497ffb2f9a`，全新隔离 worktree，测试前 `git status --porcelain` 为空，仅重跑两个 carrier 进程 |
| 父提交 | `3f6ad77` 的父提交为 `37a6614d995e1a7f80739d48bbdaecbee1318b3b`（上一轮验收文档提交），`37a6614` 的父提交为 `a68e30b72cfb5879ff5386bc8249ff14f82aec1d`；`a68e30b` 的父提交为 `2ec1828ec372e7427bdbbc7558f218bb0f756e47`（上一轮代码/测试与 GUI 加固），`2ec1828` 的父提交为 `e6f3e3e3db14a9d22a9d10b6d7b0a80b26ef36d8`，`e6f3e3e` 的父提交为 `22ef2e756045f7cdd7f93c7b4bc5932e6be58822`；`22ef2e7` 的父提交为 `a642b59417bf654a87a6005d84f769ed0df35332`；`a642b59` 的父提交为 `a51442d74f5439499fbae9ed7bd95eb0c0261f09`；更早基线父提交 `45ee8558e9ba19f5d714d95819e130b1d562fb47` |
| 驱动 | `godot/scripts/dev/production_driver.gd` + `godot/scenes/dev/production_test.tscn` |
| 一键复跑 | `bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

**本轮**（`3f6ad77`）每个进程的 `*.cmdline.txt` / `*.exit` / `*.stdout.log` / `*.stderr.log` /
`*.appdata.txt` 都在 `runs/head-3f6ad77885fe/` 下；`manifest.txt` 记录 HEAD、父提交与运行结束时的
工作树状态，`matrix-run-2.log` 是脚本自身的完整输出。上一轮 `2ec1828` 的证据在
`runs/head-2ec1828ec372/`；再上一轮 `a642b59` 的证据在 `runs/head-a642b59417bf/`；`4702ffa` 的证据在
`runs/head-4702ffacfdd6/`（含 `README.md`），历史基准工作树 `1381e99`
的证据在 `runs/head-1381e99a243b/`，历史精确提交矩阵在 `runs/head-d4abb1c3195f/`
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

## 2D. 该轮完整矩阵（`1381e99` 基准工作树，含多仓库修复与文案修复）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-multistorage`，从 `1381e99a243b4cb1a78a11e40cfb268e1ef3e614` 建立 |
| 工作树内容 | 含本轮多仓库取料修复（`_storages_holding` + 多候选）、`PlayerText.job_label()` 两条生产腿文案与本地化、`multi_storage` / `colonist_label` 新测试与验收脚本改动；claim key、库存所有权、转账顺序与调度器未改 |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-final-d4-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成资源，不算测试用例 |
| 该轮结果 | §2 表格全部重跑并新增两行：`multi_storage` **17/17**、`colonist_label` **7/7**，其余与历史矩阵一致（full 138、prepare/verify 3/7、carrier 14/21、status 16、logistics 31、两档 GUI 各 30、14 个相关回归全绿） |
| 基线红 | `headless_ground_items` 48/51、`headless_placement_legality` 17/25；失败断言与 `runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 及父提交对照逐项一致，**该轮无新增失败，也没有隐去这两条红** |
| 证据 | `runs/head-1381e99a243b/`，161 个文件，含每进程命令/stdout/stderr/exit/APPDATA、`manifest.txt`、两档 GUI 各 6 张截图 |
| 反向验证 | 临时把取料候选恢复为“只选最近仓库”后，`multi_storage` 从 17/17 降为 11/17（6 条失败：工人不取料、无木板）；恢复修复后回到 17/17，证明测试覆盖真实缺陷 |

`runs/head-c79408f08f9b/`、`runs/head-29422ad6a676/`、`runs/head-5c96e31287d0/` 是更早历史轮次，
另见 §2A 的精确提交 carrier 复跑、§2B 的历史修复工作树矩阵、§2C 的历史精确提交矩阵、§2D 的
`1381e99` 基准工作树矩阵、§2E 的 `4702ffa` 精确提交矩阵、§2F 的 `a642b59` 矩阵、
§2G 的上一轮 `2ec1828` 矩阵与 §2H 的本轮 `3f6ad77` 矩阵。
产品取料转账、claim 与调度结构在所有轮次之间没有变化；各轮只改取料候选生成与玩家文案。

## 2E. 该轮精确提交矩阵（`4702ffa`，干净 checkout）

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

## 2F. 上一轮精确提交矩阵（`a642b59`，干净 checkout）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-fair-clean`，detached HEAD = `a642b59417bf654a87a6005d84f769ed0df35332` |
| 父提交 | `a51442d74f5439499fbae9ed7bd95eb0c0261f09`（本轮代码与测试提交）；`a642b59` 只额外包含 GUI 菜单点击的单帧竞态加固 |
| 测试前状态 | worktree 从 `a642b59` 新建后、跑任何测试前 `git status --porcelain` 为空；`manifest.txt` 记录的是运行结束时的状态，其中没有任何 `M` / `D` / `R` 条目，只有本证据目录自身未跟踪与两个 Godot 自动生成的 `.uid`，因此被测提交的受控文件在整个运行过程中未被改动 |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-fair2-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成翻译二进制与 `.godot/imported`，不算测试用例，也不改测试期望 |
| 该轮改动 | `colony_exploration.gd`：候选改为"每工坊先各得 1 条，再轮询补齐"，并让每个仓库只归属最近的开启订单的工坊；`production_driver.gd`：新增 `workshop_fair` 24 条断言，并在 GUI 订单点击处等待两帧、未开启时重开菜单再点一次；新增 `entry_smoke.gd`（autoload，无 `--uf-entry-smoke` 时立即自毁）与 `project.godot` 的注册；验收脚本接入 `workshop_fair` 与正式入口烟测。claim key、库存所有权、取料转账顺序、存档 schema、调度器、上限 8 与路径预算 12/6 均未改 |
| 该轮结果 | `production_full` 138/138、prepare/verify 3/3 与 7/7、carrier 14/14 与 21/21、`status_one_log` 16/16、`logistics_negative` 31/31、`multi_storage` 17/17、`storage_scan` 24/24、**`workshop_fair` 24/24**、`colonist_label` 7/7、**`entry_smoke` 36/36**、两档 GUI 各 30/30、14 个相关回归套件全部 exit 0 |
| 基线红 | `headless_ground_items` **48/51**（exit 2）、`headless_placement_legality` **17/25**（exit 2）；失败断言与 `runs/head-4702ffacfdd6/`、`runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 逐项一致，本轮无新增失败，未改测试期望 |
| 证据 | `runs/head-a642b59417bf/`，197 个文件（3.2M），含每进程 `cmdline/stdout/stderr/exit/appdata`、`godot-version.txt`、`manifest.txt`、两档开发场景 GUI 各 6 张截图、正式入口烟测 8 张截图与 `README.md`；另有 `reverse-check/` 两组反向验证与 `attempt-1-gui-click-race/` 第一次验收的原始失败证据 |
| 反向验证 | ①恢复"按工坊逐个填满全局上限"后 `workshop_fair` 24 条中 4 条失败（第二座 `carried=0`、仓库仍为 1、`planks=0`，exit 1）；②保留两轮分配但去掉仓库归属后 4 条失败（两名工人抢同一箱、`produce:<first>` 被 claim 并记 1 次 failure，exit 1）。两次均已恢复修复代码后重跑正式矩阵 |

## 2G. 上一轮精确提交矩阵（`2ec1828`，干净 checkout）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-fair5`，detached HEAD = `2ec1828ec372e7427bdbbc7558f218bb0f756e47` |
| 父提交 | `e6f3e3e3db14a9d22a9d10b6d7b0a80b26ef36d8`（本轮「单仓归属 + 工坊窗口轮转」的代码与测试提交）；`2ec1828` 只额外包含 GUI 建造按钮的布局等待加固，不改产品逻辑 |
| 测试前状态 | worktree 从 `2ec1828` 新建后、跑任何测试前 `git status --porcelain` 为空；`manifest.txt` 的 `WORKTREE_STATUS` 是运行结束时的状态，其中只有本证据目录未跟踪与两个 Godot 自动生成的 `.uid`，没有任何 `M` / `D` / `R`，因此被测提交的受控文件全程未被改动 |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-fair5-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵；脚本内 `uf_import` 生成翻译二进制与 `.godot/imported`，不算测试用例，也不改测试期望 |
| 该轮改动 | `colony_exploration.gd`：删除 `_storages_for_workshop()`（其 `storages.size() <= 1` 早退是单仓重复候选的根因），改为每个配方输入做一次 `_crate_ownership()` 归属映射（`benches.size() <= 1` 时全部归该工坊，含只有一个有料仓库的情形），新增 `_crates_of_workshop()` 与 `_workshops_in_pass_order()`；可运行工坊数超过 `WORK_MAX_PATH_ATTEMPTS` 时，每轮只取宽度 6 的工坊窗口并按 `_dispatch_passes` 轮转。`production_driver.gd`：新增 `workshop_single_crate` 18 条与 `workshop_overflow` 24 条断言。验收脚本接入这两个套件。claim key、库存所有权、取料转账顺序、存档 schema、调度器、候选上限 8、路径预算 12/6 均未改 |
| 该轮结果 | `production_full` 138/138、prepare/verify 3/3 与 7/7、carrier 14/14 与 21/21、`status_one_log` 16/16、`logistics_negative` 31/31、`multi_storage` 17/17、`storage_scan` 24/24、`workshop_fair` 24/24、**`workshop_single_crate` 18/18**、**`workshop_overflow` 24/24**、`colonist_label` 7/7、`entry_smoke` 36/36、两档 GUI 各 30/30（建造按钮 `tries=1`）、`headless_cargo` 49/49 exit 0；其余 13 个相关回归套件（storage 85、haul 31、build 66、building_research 201、persistence 178、food 88、rest 83、autonomous_work 75、player_hud 43、simulation_clock 27、work_identity 120、readability 69、art_scene 60）全部 exit 0 |
| 基线红 | `headless_ground_items` **48/51**（exit 2）、`headless_placement_legality` **17/25**（exit 2）；失败断言与 `runs/head-a642b59417bf/`、`runs/head-4702ffacfdd6/`、`runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 逐项一致，本轮无新增失败，未改测试期望 |
| 证据 | `runs/head-2ec1828ec372/`，226 个文件（3.9M），含每进程 `cmdline/stdout/stderr/exit/appdata`、`godot-version.txt`、`manifest.txt`、两档开发场景 GUI 各 6 张截图、入口烟测 8 张截图与 `README.md`；另有 `reverse-check/` 三组反向验证、`attempt-1-first-matrix/` 第一次矩阵的原始失败证据、`recheck-headless_cargo.stdout.log`、`recheck-gui_900x600/shots/` 与 `plain_startup_no_smoke.{stdout,stderr}.log` |
| 反向验证 | ①去掉单仓归属（恢复 `storages.size() <= 1` 早退）：`workshop_single_crate` 18 条中 2 条失败（`single_non_owner_bench_never_offered_the_crate other_claimed=true`、`single_no_order_charged_a_failure owner=0 other=1`），exit 1；②只在可运行工坊数 ≤ 6 时轮转（等价于原前缀截断）：`workshop_overflow` 24 条中 4 条失败，168 个调度轮次内第 9 座仍 `carried=0`、仓库仍为 1、`planks=0`，exit 1；③**只轮转列表但窗口仍为 8**：同样 4 条失败，166 个调度轮次内饥饿，exit 1 —— 这一组专门复现审查提示的 `rank_candidates()` 二次排序陷阱：窗口宽度必须不超过每名工人 6 次的测量预算，仅改变 `shops` 输出顺序不足以让第 9 座进入被测量子集。三组均已恢复修复代码后重跑正式矩阵 |

第一次完整矩阵（同一提交，证据在 `attempt-1-first-matrix/`）出现过两处环境性失败，已逐项定位并
在第二次矩阵中消失：`gui_900x600` 首条 `gui_architect_opened_by_click` 的点击落在 HUD 布局完成
之前（面板 `state=closed`），随后 4 条断言连带失败，而同轮 `gui_1280x720` 30/30、隔离复跑 900 档
30/30，据此把点击改为"等两帧 → 重读按钮矩形 → 未开则再点一次"并记录 `tries=N`，不放松任何断言；
`headless_cargo` 的 `exit=124` 属进程退出挂起，自身已打印 `[CARGO_RESULT] ok=true passed=49
failed=0`，隔离复跑 `exit=0`（`recheck-headless_cargo.stdout.log`），第二次矩阵 `exit=0`。

`plain_startup_no_smoke.stderr.log` 记录了一次**不带** `--uf-entry-smoke` 的普通启动
（`--headless --quit-after 180`，走 `main_menu.tscn`）：它同样打印 `Capture not registered:
'beehave'` 与退出期的资源/ObjectDB 错误，与 `entry_smoke`、`headless_storage` 等套件 stderr 中的
同一组行完全一致。因此这些是仓库既有的日志噪声，不是本轮入口烟测引入，本轮不扩大范围处理。

## 2H. 本轮精确提交矩阵（`3f6ad77`，干净 checkout）

| 项目 | 值 |
| --- | --- |
| worktree | `E:/UF-pr78-tail-clean`，detached HEAD = `3f6ad77885feb0ad66c486baf823badadca649fa`，从 `37a6614` 新建 |
| 父提交 | `37a6614d995e1a7f80739d48bbdaecbee1318b3b`（上一轮验收文档提交）；本轮代码与测试即 `3f6ad77` 本身，运行期间未再修改 |
| 测试前状态 | `status-before.txt` 记录 `git status --porcelain` 为空（0 字节）；`manifest.txt` 的 `WORKTREE_STATUS` 是运行结束时的状态，只有本证据目录未跟踪与两个 Godot 自动生成的 `.uid`，无 `M` / `D` / `R` |
| 运行方式 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-tail-clean2-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh`，完整矩阵（第二次运行，即正式矩阵）；脚本内 `uf_import` 生成翻译二进制与 `.godot/imported`，不算测试用例 |
| 该轮改动 | `colony_exploration.gd`：`_production_candidates()` 删除"同一工坊其余仓库随 head 一起进入 tail"的展开与两轮分配，每个工坊每个 dispatch pass 只发出 1 条候选（持料者为 produce 腿，否则为 `_storages_in_pass_order()` 轮转出的那一个仓库的 fetch 腿）。`production_driver.gd`：新增 `workshop_tail_window` 23 条断言、`_place_crates_around()` 辅助，并把 `storage_scan` 的 `scan_unreachable_prefix_was_really_measured` 随候选宽度由 `>=4` 收敛为 `>=1`（语义不变）。验收脚本接入新套件。`WorkScheduler`、claim、仓库归属、库存所有权、转账顺序、生产事务、候选上限 8、寻路 6 / 预算 12 均未改 |
| 该轮结果 | `production_full` 138/138、prepare/verify 3/3 与 7/7、carrier 14/14 与 21/21、`status_one_log` 16/16、`logistics_negative` 31/31、`multi_storage` 17/17、`storage_scan` 24/24、`workshop_fair` 24/24、`workshop_single_crate` 18/18、`workshop_overflow` 24/24、**`workshop_tail_window` 23/23**、`colonist_label` 7/7、`entry_smoke` 36/36、两档 GUI 各 30/30（建造与订单点击均 `tries=1`）、`headless_cargo` 49/49 exit 0；其余 13 个既有回归套件全部 exit 0（含 `headless_rest_loop` 83/83） |
| 基线红 | `headless_ground_items` **48/51**（exit 2）、`headless_placement_legality` **17/25**（exit 2）；失败断言与 `runs/head-2ec1828ec372/`、`runs/head-a642b59417bf/`、`runs/head-4702ffacfdd6/`、`runs/head-1381e99a243b/`、`runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/` 逐项一致，本轮无新增失败，未改这两条套件的任何期望 |
| 证据 | `runs/head-3f6ad77885fe/`，188 个文件（3.3M），含每进程 `cmdline/stdout/stderr/exit/appdata`、`godot-version.txt`、`manifest.txt`、`status-before.txt`、`matrix-run-2.log`、两档开发场景 GUI 各 6 张截图、入口烟测 8 张截图与 `README.md`；另有 `reverse-check/`、`attempt-1-full-matrix/`（第一次矩阵的 `headless_rest_loop` 失败证据与 `matrix-run-1.log`）、`recheck-rest-loop/`（该套件的隔离复跑） |
| 反向验证 | 恢复旧的 tail 多仓库展开（`!windowed` 时把同一工坊其余仓库一并 append）后重跑 `workshop_tail_window`：23 条中 4 条失败 —— `tail_second_bench_fetched_its_crate carried=false claimed=false passes=263`、仓库仍为 1、`planks=0`、守恒断言随之失败，exit 1。恢复修复代码后同套件 23/23，正式矩阵再次 23/23 |

第一次完整矩阵（同一提交 `3f6ad77`，隔离根 `uf78-tail-clean-iso`）除两条既有基线红外，另有
`headless_rest_loop` 的 2 条失败：`new_colonist_energy_is_100` 与 `work_report_carries_energy_and_rest`，
实测 `energy=99.9987088183334`，`is_equal_approx(…, 100.0)` 因这一丝衰减而不成立。隔离复跑结果为
"同提交先复现 1 次、随后 3/3 通过；父提交 `37a6614` 4/4 通过；第二次完整矩阵 83/83"，据此判定为
该套件对"世界创建到检查之间经过的模拟时间"的时序敏感，与本轮候选改动无关。两次矩阵的原始输出
都保留（`attempt-1-full-matrix/matrix-run-1.log`、`matrix-run-2.log`），**该套件的期望值未做任何修改**。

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

## 3D. 仓库候选轮转

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `storage_scan` | 24 | 1 个工坊 + 9 个各 2 根原木的完工仓库；按稳定 ID 排序后前 8 个仓库只阻断其唯一交互格（`find_path` 真实返回 `target_blocked`），第 9 个保持可达。测试先把调度轮次对齐到 `_dispatch_passes % 9 == 0`，使第 1 轮从第 1 个（不可达）仓库开始，因此当轮必然拿不到料；随后 `_storages_in_pass_order()` 每轮把仓库列表轮转一位，第 9 仓在被轮到的那个 pass 才被提供。实测 **14 个调度轮次**后 carried=1、9 号仓 2→1、8 个不可达仓仍各 2、failed-target=0、无物品丢失；再恰好产出 1 块木板，总量守恒（18 根原木 → 17 根 + 1 板），claim 释放 |
| `storage_scan`（预算） | 同上 | `max_pass_calls=2` 未超 `path_budget=12`；`max_path_attempts=6`、`path_budget=12`、`production_candidate_cap=8` 三条上限均与修复前一致（本轮起每工坊每轮只提供 1 条候选，因此单轮寻路次数必然远小于旧窗口的 12）；`debug_failures_for("produce:<workshop>")` 全程 0，未被不可达候选消耗 |

`storage_scan` 只用 `debug_block_tile` 阻断交互格，取料、行走、加工与 claim 全是真实调度路径；
没有伪造 cargo、没有第二套物流，也没有放宽候选上限或路径预算。反向验证（临时恢复稳定 ID 前缀扫描）
在同一场景下 67 个调度轮次仍未取到料（carried=0、9 号仓 2、无木板），6 条断言失败，确认该测试
覆盖真实缺陷。

## 3E. 跨工坊候选公平（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `workshop_fair` | 24 | 两座已完工工坊。第一座 8 个各 2 根原木的仓库，唯一交互格全部阻断（`find_path` 真实返回 `target_blocked`）；第二座（`building:10`）有一个可达仓库（`building:11`，1 根原木）。两座订单同时开启、只有 `Colonist0` 开 production。实测取料成功：第二座仓库 1→0，第一座 8 仓仍各 2，`produce:<first>` 从未被 claim、进度始终 0、订单仍开启；随后恰好 1 块木板，日志 17→16、木板 0→1（守恒）；两座 claim 结束后为空、`debug_failures_for()` 均为 0；每轮寻路峰值 4、`max_path_attempts=6`、`production_candidate_cap=8` 未变 |

修复前的分配是"按工坊逐个填满全局上限 8"，第一座工坊的 8 个仓库就占满全部槽位，第二座连候选
都进不去；仓库轮转只改变顺序、不改变谁先占满。现在每座可运行工坊每轮各出 1 条候选（第 1 条
来自轮转到的那一个仓库），第二座的可达仓库不会再被第一座的仓库挤掉测量机会；第一座剩余的
仓库在后续 pass 依次轮转（见 §3I）。

同时修复了候选展开带出的重复取料：原先每个工坊都会把所有有料仓库列进自己的候选，两座工坊会在
同一轮各自 claim 同一个箱子（key 不同），一人取走原木、另一人的目标随即失败并记一次 failure。
现在每个仓库只归离它最近的、订单开启的工坊；距离只决定归属，可达性仍由 `find_path` 测量，
订单关闭的工坊不占用仓库，单工坊场景行为完全不变。

## 3F. 正式游戏入口烟测（本轮新增）

| 项目 | 值 |
| --- | --- |
| 套件 | `entry_smoke`，36/36，exit 0 |
| 启动方式 | `--path godot --windowed --resolution 1280x720 -- --uf-entry-smoke`，**不指定场景**，因此走 `run/main_scene` = `res://scenes/menus/main_menu/main_menu.tscn` |
| 进入殖民地 | 真实点击「进入殖民地」按钮 → `SceneLoader` → `res://scenes/game/colony_world.tscn`，断言当前场景名为 `ColonyWorld` 且 `colony_object` 可用 |
| 建造 | 点击「建造」按钮、TAB 切到功能分类、数字键选木工作坊、世界点击放蓝图（`building:1`）；料堆数量等于建造账单（8 根），搬运与建造由既有工作身份完成，完工后工人双手为空 |
| 订单 | 右键工坊（`MOUSE_BUTTON_RIGHT`），点击上下文菜单「开始生产订单」，断言 `production_enabled` |
| 生产 | 工人取料（`carried=1`）→ 加工 → 地面木板被 ItemLayer 真实绘制；随后既有搬运把木板送回仓库（`storage_total(plank)=1`） |
| 兜底噪声 | 助手殖民者被分配到独立空闲身份，砍伐/采矿关闭；世界开始时木板数为 0，因此"恰好 1 块"由世界状态决定 |
| 守恒 | 料堆恰好 8 根：8 根付账单，仓库另放 1 根 → 生产后仅 1 块木板；日志 + 木板总数前后一致（0 → 1） |
| 证据 | `entry_smoke/shots/` 8 张截图：主菜单、进入殖民地、蓝图、完工、右键菜单、取料、地面木板、木板入库；`entry_smoke.window.txt` 记录 1280×720 viewport |

该烟测只补"项目自己的入口能不能走到并跑通生产"这一条真实 GUI 路径，不替代开发场景的 30 条断言，
也不新增通用 GUI 框架。autoload 在无参数时 `_ready()` 立即 `queue_free()`，正常游戏行为不变。

## 3G. 单个有料仓库的归属（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `workshop_single_crate` | 18 | 两座已完工工坊（`building:1`、`building:3`）、**只有一个仓库且只有 1 根原木**；两座订单都开启，`Colonist0` 与 `Colonist1` 都开 production。测试按交互格曼哈顿距离实测归属：该箱到 `building:3` 为 8、到 `building:1` 为 10，因此 `building:3` 是唯一归属方（`single_ownership_is_unambiguous`、`single_crate_has_one_owner owner=building:3 other=building:1`）。实测 `building:3` 取到料（`fetched=true`），`building:1` **从未被提供该箱**（`other_claimed=false`），两工人峰值携带 ≤ 1、没有争抢；箱内 1 根恰好扣一次（`crate=0`），恰好产出 1 块木板，原木 1 → 0、木板 0 → 1（守恒），两座 claim 结束后均为空，`debug_failures_for("produce:<id>")` 两座都是 0；`production_candidate_cap=8`、`max_path_attempts=6`、`path_budget=12` 未变，`max_pass_calls=1`（本轮复跑一致） |
| 命名说明 | — | 断言名沿用"归属方 / 非归属方"（`owner` / `other`），不写死工坊 id：仓库位置由测试实际布置决定，归属由产品按最近交互格计算，测试只断言"恰好一座拿到该箱、另一座一次都不被提供" |

修复前的成因在 `_storages_for_workshop()`：`if storages.size() <= 1: return storages`，即只有一个
有料仓库时直接把它交给**每一个**来访工坊，跳过归属计算。于是一座工坊取走原木后，另一座工坊的
同一箱候选在下一次派工时目标已空，claim 被拒并记一次 failure。现在归属映射对任意仓库数量都执行
（`_crate_ownership()` 只在**没有任何有料仓库**时早退），同一仓库在结构上不可能同时成为两座工坊的
候选；`produce:<workshop>` claim 语义、库存所有权与转账顺序均未改。

## 3H. 工坊候选窗口轮转（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `workshop_overflow` | 24 | 9 座已完工工坊（`building:1`–`building:9`，先放工坊再放仓库以保证 id 连续），`overflow_ninth_bench_is_last_in_production_order` 实测 `production_ids()` 的字符串排序末位正是 `building:9`；前 8 座各配一个 2 根原木的仓库并阻断其唯一交互格，第 9 座的仓库（`building:18`）保持可达且归属 `building:9`。九座订单全部开启。实测 **14 个调度轮次**后第 9 座取到料（`carried=1 claimed=true`），前 8 座从未被 claim、仓库仍各为 2；第 9 座仓库 2→1，恰好 1 块木板，原木 17 → 16 + 木板 1（守恒，`overflow_no_duplicate_output`），9 个 claim 全部释放，`debug_failures_for()` 九个 key 全为 0；每轮寻路峰值 `max_pass_calls=12`、`max_path_attempts=6`、`path_budget=12`、`production_candidate_cap=8` 均未扩大 |
| 饥饿成因 | — | 旧实现按 `production_ids()` 稳定 ID 顺序填满全局上限 8，`building:9` 永远排在第 9 位而被截断。仅把 `shops` 改为轮转顺序**无效**：`WorkScheduler.rank_candidates()` 会按 `(priority, key)` 重排（`building:9` 这类字符串键排序靠前或靠后与放置顺序无关），而 `_measure_candidates()` 每名工人只测前 `WORK_MAX_PATH_ATTEMPTS`(6) 条，8 宽窗口里排在测量预算之外的那座在当轮永远不可达 |
| 修法 | — | 窗口宽度取 `WORK_MAX_PATH_ATTEMPTS`(6)，起点由 `_dispatch_passes` 推进一位（`_workshops_in_pass_order()`），因此每轮被测量的 6 座都能真正进入 8 条候选集合，第 9 座在 3 轮内必然进入窗口。候选总数仍受 8 上限约束（6 ≤ 8，自然满足），未引入新的调度框架 |

`storage_scan`（§3D）验证的是**仓库**轮转，`workshop_fair`（§3E）验证的是**工坊之间**的候选分配，
本轮 `workshop_overflow` 补的是"工坊数本身超过测量预算"这一层，三者正交且都只用现有
`debug_block_tile` / `debug_dispatch_now` / 只读报表接口，不伪造 cargo，不放宽预算。

## 3I. 每工坊每轮一条"取料候选"（本轮新增）

| 套件 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `workshop_tail_window` | 23 | 第一座工坊 `building:1`（北侧）拥有 **6 个**归属它的有料仓库，各 1 根原木，6 个交互格全部 `debug_block_tile` 阻断；第二座工坊 `building:8`（南侧独立区域）拥有归属它、可达的仓库 `building:9`（1 根原木）。两座订单开启、两名殖民者都开 production。归属断言实测 6 个阻断仓的最近工坊都是 `building:1`、`building:9` 的最近工坊是 `building:8`（无平局）。实测 `building:8` 在 **25 个调度轮次**后取料（`carried=true claimed=true`），`building:1` 的 key 从未被 claim，两工人峰值携带 1，`building:9` 1→0，6 个阻断仓仍各 1，恰好 1 块木板，原木 7 → 6（守恒 7 → 6 + 1 板），两座 claim 释放、两座失败计数 0，`cap=8` / `max_path_attempts=6` / `path_budget=12` 未变，`max_pass_calls=3` |
| 缺陷成因 | — | 同一工坊的全部仓库候选共享 `produce:<workshop>` 一个 key。`rank_candidates()` 按 `(priority, key)` 重排后，`_measure_candidates()` 每名殖民者只测前 `WORK_MAX_PATH_ATTEMPTS`(6) 条，于是 6 条同 key 候选连续占满测量窗口，另一座工坊唯一那条可达候选排在第 7 位、当轮**完全不被测量**；此时全局上限 8 尚未触及，与"工坊数超过 8 座"是两件不同的事 |
| 修法 | — | `!windowed` 时的 tail 多仓库展开与两轮分配一并删除：每个工坊每个 dispatch pass 只产生 1 条候选（持料者是 produce 腿，否则是由 `_storages_in_pass_order()` 按 `_dispatch_passes` 轮转出的那一个仓库的 fetch 腿）。被删掉的 tail 承担的公平性由已有的仓库轮转接续：每个仓库仍会得到自己的真实寻路，只是发生在后续 pass。候选上限 8、测量上限 6、预算 12 全部未动，未改调度器、claim、归属、库存所有权、转账顺序与生产事务 |
| 反向验证 | — | 恢复旧展开后 23 条中 4 条失败：263 个调度轮次内第二座始终 `carried=false claimed=false`、仓库仍为 1、`planks=0`、守恒断言随之失败，exit 1（`reverse-check/workshop_tail_window.*`）；恢复修复后 23/23 |

`storage_scan`（§3D）验证**同一工坊内**的仓库轮转、`workshop_fair`（§3E）与 `workshop_overflow`（§3H）
验证**工坊之间**与**工坊数超预算**的分配，本轮补的是"单个工坊的仓库数本身就能吃满测量窗口"这一层。
三者都只用现有 `debug_block_tile` / `debug_dispatch_now` / 只读报表接口，不伪造 cargo，不放宽预算。

因为每轮只来一条候选，`storage_scan` 的 `scan_unreachable_prefix_was_really_measured` 由"一轮内至少
4 次寻路"收敛为"至少 1 次寻路"——那是旧窗口宽度留下的数字，语义仍是"不可达前缀确实被真实
`find_path()` 测量、而非被启发式跳过"。该套件其余 23 条断言未动。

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
**上一轮 `4702ffa` 干净 checkout 完整矩阵仍是 48/51 与 17/25**，三条 `ground_items` 失败断言
与八条 `placement_legality` 失败名称都与历史轮次逐项一致，原始日志在 `runs/head-4702ffacfdd6/`。
**上一轮 `a642b59` 干净 worktree 完整矩阵同样是 48/51 与 17/25**，失败断言仍逐项一致，原始日志在
`runs/head-a642b59417bf/`。**上一轮 `2ec1828` 干净 worktree 完整矩阵同样是 48/51（exit 2）与 17/25（exit 2）**，失败断言仍逐项
一致，原始日志在 `runs/head-2ec1828ec372/`。**本轮 `3f6ad77` 干净 worktree 完整矩阵同样是
48/51（exit 2）与 17/25（exit 2）**，三条 `ground_items` 与八条 `placement_legality` 失败名称与历史
轮次逐项一致，原始日志在 `runs/head-3f6ad77885fe/`，`manifest.txt` 的 `FAILURES` 段只有这两项。
各轮都没有新增失败，也没有把基线红写成全绿。

本轮第一次矩阵另有一条**非基线**的偶发失败 `headless_rest_loop`（`energy=99.9987088183334` 对 100.0
的 `is_equal_approx`），隔离复跑同提交先复现 1 次、随后 3/3 通过，父提交 `37a6614` 4/4 通过，第二次
矩阵 83/83；判定为时序偶发，未改该套件期望，原始输出全部保留（§2H）。

## 5. 截图

两档开发场景 GUI（`gui_1280x720/shots/`、`gui_900x600/shots/`）各 6 张，均由真实鼠标/键盘输入驱动：

1. `01_workshop_blueprint_placed` — 通过「建造」按钮 + Architect 菜单数字键放置蓝图
2. `02_workshop_completed` — 真实搬运材料后完工
3. `03_production_context_menu` — 右键工坊，菜单出现「开始生产订单 / 拆除」
4. `04_worker_carrying_log_to_workshop` — 工人背着 1 个木料走向工坊
5. `05_plank_on_the_ground` — 工坊旁地面上出现木板图标，HUD 生产行显示 `加工中 x/4.0 秒`
6. `06_plank_in_storage` — 既有搬运把木板送回仓库，HUD 容量行随之变化

正式游戏入口烟测（`entry_smoke/shots/`）8 张，从项目主场景启动：

1. `01_main_menu` — 项目主场景主菜单（`run/main_scene`）
2. `02_colony_world_from_menu` — 点击「进入殖民地」后的 `colony_world.tscn`
3. `03_workshop_blueprint_placed` — 真实构建菜单放置的木工作坊蓝图
4. `04_workshop_completed` — 既有搬运/建造完成
5. `05_production_context_menu` — 右键菜单「开始生产订单」
6. `06_worker_carrying_log` — 工人取料返回
7. `07_plank_on_the_ground` — 地面木板，选中卡片显示 `produced 1 wood.plank at building:1`
8. `08_plank_in_storage` — 木板入库，右上角仓储行 `1/80 已存`

本轮 `3f6ad77` 的截图在 `runs/head-3f6ad77885fe/gui_1280x720/shots/` 与 `gui_900x600/shots/`，
命名与上面一致，入口烟测 8 张在 `entry_smoke/shots/`。上一轮 `2ec1828` 的同类截图仍保留在
`runs/head-2ec1828ec372/`（含 `attempt-1-first-matrix/gui_900x600/shots/` 与
`recheck-gui_900x600/shots/`，用于对照"按钮存在但菜单未开"与"菜单正常展开"两种画面）。

## 6. 复跑方式

```bash
bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh
```

脚本使用 `E:/UF-PR-Validation/ux02-helpers.sh` 的 `uf_init / uf_import / uf_suite / uf_raw /
uf_gui / uf_finalize`，每个进程独立 `APPDATA`，证据目录按 `head-<sha>` 命名。正式入口烟测用
`uf_raw` 直接启动主场景（没有场景参数，因此走 `run/main_scene`），其结果行与其它套件一样由
`[UF_SUITE_RESULT]` 汇总。全新 checkout 必须先执行 `uf_import`（或等价的
`godot --headless --path godot --import`）生成翻译与贴图资源，否则测试会在脚本预加载阶段失败；
这与 carrier 逻辑无关。本轮脚本内已包含 `uf_import`，见 `runs/head-3f6ad77885fe/import.*`；
退出码 0，全部测试正常完成。脚本在 `workshop_overflow` 之后追加了 `workshop_tail_window`，
使用同一隔离根即可完整复现 §2H 的矩阵；`matrix-run-2.log` 是本次运行的脚本原始输出。
