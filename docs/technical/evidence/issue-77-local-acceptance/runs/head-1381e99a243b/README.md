# `head-1381e99a243b`：多仓库取料与殖民者详情文案修复的完整验收

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 起始 HEAD / 实际测试基准 | `1381e99a243b4cb1a78a11e40cfb268e1ef3e614`，见 `head.txt` / `checkout-head.txt` |
| 父提交 | `d4abb1c3195f2070d4ebc05ae7c25bf098029f56`，见 `checkout-commit.txt` 与 `manifest.txt` 的 `PARENTS` |
| 隔离 worktree | `E:/UF-pr78-multistorage`（detached HEAD，从上述提交建立） |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 隔离根 | 见 `environment.txt` 的 `ISOLATION`（`E:/UF-PR-Validation/uf78-final-d4-iso-*`） |
| 运行命令 | `UF_ISOLATION_ROOT=E:/UF-PR-Validation/uf78-final-d4-iso bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

测试工作树包含本轮两项修复与两个新测试模式（即随后新提交的内容）：生产取料候选改为覆盖所有
有原料的仓库、`PlayerText.job_label()` 增加两条生产腿文案、`multi_storage` / `colonist_label`
回归及验收脚本条目。每个 Godot 进程使用独立 `APPDATA`（见各自 `*.appdata.txt`），日常存档未读写。

## 2. 本轮结果

| 套件 | 结果 | exit |
| --- | --- | --- |
| `production_full` | 138/138 | 0 |
| `production_prepare` / `production_verify` | 3/3、7/7 | 0 |
| `carrier_prepare` / `carrier_verify` | 14/14、21/21 | 0 |
| `status_one_log` | 16/16 | 0 |
| `logistics_negative` | 31/31 | 0 |
| **`multi_storage`（本轮新增）** | **17/17** | 0 |
| **`colonist_label`（本轮新增）** | **7/7** | 0 |
| `gui_1280x720` / `gui_900x600` | 各 30/30，viewport 与请求一致 | 0 |
| 其余 14 个相关回归 | 全部通过 | 0 |
| `headless_ground_items` | **48/51（既有基线红）** | 2 |
| `headless_placement_legality` | **17/25（既有基线红）** | 2 |

`failures.txt` 与 `manifest.txt` 只列出两条既有基线红，没有隐藏。三条 `ground_items` 失败断言
与八条 `placement_legality` 失败名称都与 `runs/head-d4abb1c3195f/`、`runs/head-9dda82c61b8b/`
逐项一致。两档 GUI 各 6 张截图在 `gui_1280x720/shots/` 与 `gui_900x600/shots/`。

## 3. 缺陷覆盖证明（反向验证）

为确认 `multi_storage` 覆盖的是真实缺陷而非纸面断言，曾在临时副本里把取料候选恢复为旧的
“只按曼哈顿距离选最近仓库”逻辑：该套件从 17/17 变为 11/17，出现 6 条失败，实测为
`carried=0 near=2 far=2`、`planks=0`（近仓路线被阻断后生产完全停滞）。恢复修复后回到 17/17。
反向验证的临时改动未进入最终工作树或提交。

`import` 退出码 0；stderr 保留既有 `power_grid.gd` 三个 `BuildingTypes` 静态方法解析错误，
不属于本切片，`main` 同样存在。
