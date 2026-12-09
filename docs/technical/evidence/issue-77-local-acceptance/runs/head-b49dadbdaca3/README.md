# `head-b49dadbdaca3`：精确提交干净 checkout 上的 carrier 跨进程验证

## 1. 运行环境

| 项目 | 值 |
| --- | --- |
| 目标提交 | `b49dadbdaca39c10addaff97f7c12f497ffb2f9a` |
| 隔离 worktree | `E:/UF-pr78-final-b49`（detached HEAD） |
| 测试前 `git status --porcelain` | 空，见 `status-before.txt`（0 字节） |
| Godot | `4.7.2.stable.official.ed1daf0bf`，见 `godot-version.txt` |
| 场景 | `res://scenes/dev/production_test.tscn` |
| 测试存档槽 | `mvp05b_carrier_recovery` |

运行期证据先写在 worktree 外的 `E:/UF-PR-Validation/uf77-b49-final-iso-20261209-205651-673/evidence/`，
全部进程结束后再复制进本目录；这样测试开始时工作树严格干净。

## 2. 两个测试进程

进程 A（`carrier_prepare.*`）：

```text
--headless --path <worktree>/godot res://scenes/dev/production_test.tscn --
--uf-production-mode=carrier_prepare --uf-save-slot=mvp05b_carrier_recovery
--uf-suite-id=carrier_prepare
```

进程 B（`carrier_verify.*`）：

```text
--headless --path <worktree>/godot res://scenes/dev/production_test.tscn --
--uf-production-mode=carrier_verify --uf-autoload-save
--uf-save-slot=mvp05b_carrier_recovery --uf-suite-id=carrier_verify
```

两个进程由辅助脚本分别启动、真实退出后启动下一个，不是同进程模拟读档。完整命令见
`carrier_prepare.cmdline.txt` 与 `carrier_verify.cmdline.txt`。

## 3. 隔离 APPDATA 与共享存档

| 用途 | 路径 |
| --- | --- |
| 进程 A APPDATA | `E:/UF-PR-Validation/uf77-b49-final-iso-20261209-205651-673/carrier_prepare/appdata` |
| 进程 B APPDATA | `E:/UF-PR-Validation/uf77-b49-final-iso-20261209-205651-673/carrier_verify/appdata` |
| 共享 userdata | `E:/UF-PR-Validation/uf77-b49-final-iso-20261209-205651-673/shared/Unbroken Frontier` |

两个 APPDATA 根路径彼此独立；各自的 `Godot/app_userdata/Unbroken Frontier` 是指向同一个共享
userdata 目录的 junction，因此两个进程使用同一个测试存档目录。日常存档未被读写。

## 4. 首轮失败与标准资源导入

干净 checkout 不含 Godot 生成的翻译二进制和 `.godot/imported` 贴图资源。直接启动两个测试时
脚本预加载失败，进程 A / B 分别为 3/3 断言失败和 0 条断言、`exit=1`。原始 stdout/stderr、退出码
与摘要保存在 `attempt-1-no-import/`；归档 shell 步骤因环境变量过大未能移动文件，这些原始分段
从会话工具记录中逐字恢复，内容未做任何删改。

随后按此前完整验收的同一方式执行一次 Godot 标准资源导入（`setup_import.*`，`exit=0`）。
这是项目资源准备步骤，不是第三个测试用例；未修改测试期望、测试代码或生产代码。

## 5. 最终结果

| 进程 | 结果 | exit |
| --- | --- | --- |
| `carrier_prepare` | 14/14，`ok=true` | 0 |
| `carrier_verify` | 21/21，`ok=true` | 0 |

摘要见 `results-summary.txt`，逐条断言见两份 `*.stdout.log`，退出码见 `exit-codes.txt`。
本次只运行这两个测试，没有重跑完整验收矩阵；完整矩阵的历史证据仍保留在
`runs/head-5c96e31287d0/`。
