# Windows 可玩版本构建

## 当前目标

项目使用 Godot 4.7.2。Windows 首个交付目标为 **Windows x86_64**，导出结果是一个嵌入资源包的独立 EXE，并附带构建信息 JSON。

## 本地导出

1. 安装与项目版本完全一致的 Godot 4.7.2。
2. 在 Godot 的 Export Templates 管理器中安装 4.7.2 导出模板。
3. 打开 `godot/project.godot`，确认导出预设中存在 `Windows Desktop`。
4. 从仓库根目录执行：

```powershell
New-Item -ItemType Directory -Force godot/build | Out-Null
& "D:/工具/Godot_v4.7.2-stable_win64.exe" --headless --editor --path godot --import --quit
& "D:/工具/Godot_v4.7.2-stable_win64.exe" --headless --path godot --export-release "Windows Desktop" "godot/build/Unbroken-Frontier.exe"
```

若 Godot 的安装路径不同，只需替换可执行文件路径。

## GitHub Actions 构建

`.github/workflows/windows-playable-build.yml` 在相关 PR、主分支更新及手动触发时导出 Windows x64 版本。成功后会上传 `Unbroken-Frontier-win64-<commit>` 构建产物，其中包含：

- `Unbroken-Frontier.exe`：可直接启动的游戏；
- `BUILD_INFO.json`：引擎版本、目标平台、代码提交和文件大小。

从对应 Actions 运行页面的 Artifacts 下载 ZIP，解压后双击 EXE。

## 交付边界

- 这是 Windows x86_64 构建；不是 macOS、Linux 或移动端版本。
- 当前未配置代码签名证书，Windows 可能显示 SmartScreen 来源提示。
- 构建成功只证明导出包已生成；仍需通过玩家入口、实际 GUI 操作、存档跨进程恢复和目标电脑运行验收，才可标记为可交付版本。
