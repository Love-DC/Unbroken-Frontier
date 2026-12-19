# MIRA Windows 接入：仅限私有完整性预检

输入是本仓 `tools/build-windows.ps1` 的未签名原生 ZIP、该次构建记录的完整
UF 提交和独立取得的 SHA-256。不要用待验证 ZIP 自己算出的摘要替代构建证据。
请始终在私有目录操作；Windows 使用当前用户专有的父目录 ACL。
不要把游戏包、输出目录或原始日志提交到公开仓库。此处只接收私有构建脚本产生的
`UnbrokenFrontier.exe` + `UnbrokenFrontier.pck` + `PLAYTEST.txt` 格式；
仅含内嵌 PCK 的公共 CI 历史格式不是此工具的输入，也不从公有 CI 下载游戏文件。

先完成私有 Windows 构建及其启动烟测。然后在 UF 和 MIRA 的独立源码目录运行：

```powershell
# UF：private-preview 不得已存在。
python tools/mira_windows_preview.py $zip --stage private-preview --revision $sourceSha --sha256 $digest --sequence 1
# MIRA：把 $privatePreview 改为刚才结果的绝对路径。
python -m platform_core.catalog $privatePreview
```

工具复制原 ZIP 而不解包或启动，校验摘要、构建说明中的源提交、约定的
Godot 文件与 Windows x64 PE 头，拒绝三项身份成员的重复、Unix 符号链接及其他
非普通文件，再按现有 MIRA 目录 v1 生成单应用的清单树。这不是面向所有 ZIP 成员的
安装验证；MIRA 当前只有 Platform Check 的专用 ZIP 安装路径。
这些字段描述本地完整性，不证明发布者身份，不证明 ZIP 在 Windows 上真实运行，
不建立 TUF 信任根，也不能让 MIRA 启用正式安装。正式接入仍需独立批准的私有信任源、
发布者签名、Windows 安装/健康检查以及原生启动验证；原 UF 独立启动方式不变。

### 给接入审核者的文件摘要候选

在同一私有目录调用 `python tools/mira_windows_preview.py $zip --inventory --revision $sourceSha --sha256 $digest --sequence 1`。它只从匹配原构建记录的 ZIP 流列出固定 app/channel、操作方指定的发行序号、整个 ZIP／入口与所有普通随附文件（包括 PCK、说明和实际 DLL）的 SHA-256，不解包、签名、启动或写库。打印的是 `uf-windows-inventory-only` / `approved=false`，不是 MIRA 本地批准，不能从同一包取得正式发布者身份或批准摘要。不要公开原始文件名清单。正式发布仍需独立批准的 Windows 发布者证书、私有 TUF 根/发布渠道、最终制品摘要和可分发内容；如果最终签名改过 ZIP 或文件，必须重新取得真实新制品记录并核对。
