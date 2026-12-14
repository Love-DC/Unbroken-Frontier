# 工地补给复验任务

适用于 [#103](https://github.com/Love-DC/Unbroken-Frontier/issues/103) 的木材生产与施工段。新改动涉及搬运、生产、寻路、存档或建筑菜单时，可将下面三项分别交给其他 AI 执行。

## 任务一　复验供料和跨进程续建

在仓库根目录的独立 PowerShell 进程运行。使用 Godot 4.7.2 控制台版，根据机器调整引擎路径。每轮使用新的存档目录，保留运行日志。两次存取之间不要执行其他使用同一槽位的测试。

```powershell
$g = 'D:\工具\Godot_v4.7.2-stable_win64_console.exe'
$env:APPDATA = Join-Path $env:TEMP ("uf-haul-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $env:APPDATA
git rev-parse HEAD
& $g --headless --editor --path godot --import
$scene = 'res://scenes/dev/production_test.tscn'
& $g --headless --fixed-fps 30 --path godot $scene -- --uf-production-mode=site_edges
& $g --headless --fixed-fps 30 --path godot $scene -- --uf-production-mode=site_prepare
& $g --headless --fixed-fps 30 --path godot $scene -- --uf-production-mode=site_verify --uf-save-slot=mvp05b_production --uf-autoload-save
```

每次检查退出码和 `UF_SUITE_RESULT`，要求总数大于零、全部通过、无脚本错误。单独报告退出诊断。核实两个工地只派一人领取最后一份物资，取消和拒收不丢货，近仓受阻时远仓先供一份，恢复通行后只取欠量。跨进程重载时四块木板应在搬运者身上，恢复后工地自动完工。

## 任务二　复验操作和界面

沿用任务一的环境和变量，分别以简体中文、繁体中文、英语和法语运行。替换语言和截图前缀，检查每张图的实际语言。窗口尺寸至少覆盖 1366×768 与 900×600。

```powershell
$prefix = ($env:APPDATA -replace '\\','/') + '/zh_CN-'
& $g --windowed --resolution 1366x768 --language zh_CN --fixed-fps 30 --path godot $scene -- --uf-production-mode=storehouse "--uf-hud-shot-prefix=$prefix"
```

确认建造菜单点击落地、工地显示出库和在途状态、搬运者图标与手持数量相符、完工前没有新增 200 容量、完工后可以存取。报告截字、遮挡、语言混用及复现位置。场景预置工作坊、小仓库及四根原木，生产、入库、工地取料和施工走真实模拟。

## 任务三　复验普通玩家开局

另用空白存档目录从主菜单开始，保留默认工作优先级。只用玩家操作伐木、建小仓库和工作坊、开启生产。等四块木板入库再放库房，禁止手动出库。在搬运中发移动命令，随后保存、完全退出并重进。记录仓内、地面、手持及已交付数量，确认只消耗四块木板，库房可以使用。再沿墙放置多份蓝图，封住一处通道，记录其他可达工地是否继续施工。交回提交号、操作顺序、停滞处截图和首个异常存档。
