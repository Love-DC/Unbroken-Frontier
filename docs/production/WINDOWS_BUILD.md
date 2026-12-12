# Windows 可玩版本构建

## 目标

项目使用 Godot 4.7.2。首个交付平台为 **Windows x86_64**，导出为嵌入资源包的独立 EXE，并附带构建信息 JSON。

## 本地一键构建

需要安装 Godot 4.7.2、对应的 Windows x86_64 Export Templates，以及 Git。

从仓库根目录运行 PowerShell：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-windows.ps1 `
  -GodotConsole "D:\工具\Godot_v4.7.2-stable_win64_console.exe" `
  -OutputDirectory "E:\UF-release-output"
```

将 `-GodotConsole` 替换为本机 Godot 4.7.2 **console** 可执行文件的实际路径。不要传 GUI 版 `Godot_v4.7.2-stable_win64.exe`：脚本通过原生进程退出码判断导入和导出是否成功，console 版本可提供可靠的命令行退出码。

脚本会：
1. 校验 Godot 版本、Windows x64 导出模板和 `Windows Desktop` 预设；
2. 执行资源导入并保存日志；
3. 导出 EXE，检查文件大小、Windows PE 签名及 x86_64 架构；
4. 生成 `BUILD_INFO.json` 和 `Unbroken-Frontier-win64.zip`。

输出目录内的 `logs\` 保存导入、导出日志。脚本不修改项目源码，也不把构建产物写入 Git 工作树。

## GitHub Actions 构建

`.github/workflows/windows-playable-build.yml` 在相关 PR、主分支更新及手动触发时导出 Windows x64 版本。成功后上传 `Unbroken-Frontier-win64-<commit>` 构建产物，其中包含：

- `Unbroken-Frontier.exe`：独立游戏程序；
- `BUILD_INFO.json`：引擎版本、目标平台、源代码提交和文件大小。

从对应 Actions 运行页面的 Artifacts 下载 ZIP，解压后双击 EXE。

## 交付边界

- 这是 Windows x86_64 构建；不是 macOS、Linux 或移动端版本。
- 当前未配置代码签名证书，Windows 可能显示 SmartScreen 来源提示。
- EXE 导出成功不等于游戏验收通过；仍需实际运行 GUI、从主菜单开局、完成核心玩法、退出后以新进程读档，并检查目标电脑表现。
