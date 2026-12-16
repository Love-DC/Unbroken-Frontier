# Windows 内测发行与创作包

本页对应 [#223](https://github.com/Love-DC/Unbroken-Frontier/pull/223)。基线为 #184 的 1736ff25，#198 和 #201 两个依赖有原提交标记。由 Dot 在合入时去重。只用于可信团队本地内测，不上传内测包。

## 玩家如何试用

1. 保留整个 FrontierPreview 目录和其中的 feed、_internal。打开 FrontierPreview.exe，点「检查更新」。默认读取随附测试源。校验阶段使用内置的测试公钥，不要求联网、安装 Python、安装第三方管理器或管理员权限。
2. 选择游戏，点「安装或更新所选项」。等到「启动检查通过」再点「启动游戏」。
3. 在主菜单选择「MOD 管理」。community 是金灯莓组合，delta 是潮汐竹组合。点「安装或更新并重启」会结束菜单进程，交给仍在等待的启动器。验证成功后自动打开新进程。未安装的组合显示版本和字节数。已安装的组合可在启动器内切换，原版选项回到默认 MOD 目录。
4. 「回到上次配置」在最近两份已通过启动检查的配置之间切换，配置含程序和所选组合。切换组合也占用一次历史。旧组合另保存在下拉列表中。已安装游戏和组合可离线使用。旧档需要原有清单，缺少时先切回保存时的组合。不要在内测里使用唯一的正式存档。

默认目录为 `%LOCALAPPDATA%/UF-Preview`。独立的 player/Unbroken Frontier Playtest 存放存档和数据包。与平时直接运行 Godot 或游戏的存档隔离。不同批次重新生成测试根，使用不同的 `--home`。测试元数据 7 天过期，过期后不能新装或更新。已安装的版本不需要刷新元数据才能启动。

## 可复现构建

Windows 11 x64，Python 3.13，PowerShell 7，Godot 4.7.2 和对应 Windows 导出模板。先在独立、干净的构建目录用既有 tools/build-windows.ps1 分别生成两份 ZIP。需保留第二份 ZIP 旁的 game 目录。此处 A 使用 a56d4171，B 使用 466c54fb。两者都有菜单健康检查，只有 B 支持游戏内下载请求。

```powershell
python -m venv .uf-tmp/dist-env
$py = '.uf-tmp/dist-env/Scripts/python.exe'
& $py -m pip install -r tools/requirements-preview.txt
# $a 和 $b 分别为两个 build-windows.ps1 打印的 ZIP 路径
pwsh -File tools/build-preview.ps1 -Python $py -BuildA $a -BuildB $b
# $saves 为含真实测试槽位的 saves 目录，工具复制到新临时目录
& $py -B tools/check_delivery.py $a $b $saves
```

构建脚本打印试玩目录及 A、B 两个源。默认内置 B。测试 A → B 时用新的 home，在启动器「浏览」选择 A 先安装，再选择 B。发布脚本只在内存创建临时 Ed25519 密钥，跨批次不可延续。工具输出中的 preview-root.json 只含公开信息。仅将其随可信启动器提供，切勿从待验证的下载站点初始化信任。

## 创作者

沿用[创作指南](creators/README.md)。组合目录只放 profile.json 和启用模块的 JSON，文件名与 id 一致。依赖一起打包。下例将自己的目录交给实际发行版解析，输出一个数据文件。发布命令为每个游戏版本生成独立的 metadata 与 targets 目录，源根可使用本地目录或测试 HTTPS 地址。游戏和每个组合在本批按顺序编号。包发行号和模块自身 version 独立。

```powershell
$exe = Join-Path (Split-Path $b) 'game/UnbrokenFrontier.exe'
& $py -B tools/uf_preview.py pack docs/creators/delta $exe .uf-tmp/bamboo.json
& $py -B tools/uf_preview.py publish .uf-tmp/sample-source $a $b --pack .uf-tmp/bamboo.json
```

文件存在时拒绝覆盖。只接受数据模块，内容校验沿用游戏 OfficialMods.resolve。组合中的必需依赖必须齐全，未做跨作者组合的在线依赖求解。发行工具不向外部平台投稿。

## 可验证的边界

- 复用 [python-tuf](https://theupdateframework.readthedocs.io/en/latest/api/tuf.ngclient.updater.html) 的签名、时效、根轮换、目标下载与哈希验证。缓存独立，回滚程序不降低已接受的发行号。HTTPS 按一致快照哈希路径取包。内测仅接收 preview，未启用正式通道。
- 参考 [Velopack](https://docs.velopack.io/) 的独立桌面更新流程。目前项目已有 ZIP、TUF 和完整版本目录，采用相同更新入口，避免再维护另一份发行清单。数据组合参考 [Factorio 模块结构](https://wiki.factorio.com/Tutorial:Mod_structure) 中的版本和依赖声明，沿用本仓库 JSON 契约。
- 只展开四个白名单文件，限制源包和展开大小。按哈希存放完整版本，启动前重新核对文件。全程用 Windows 文件锁串行化启动器。临时 APPDATA 内的真实菜单必须返回本次随机标识和成功的组合解析。落盘后通过 os.replace 替换唯一指针。失败候选和旧版本目前需要保留空间，尚无自动清理。检测范围截至主菜单，不能保证游戏中途崩溃或新格式存档可降级。
- 开发者测试根只证明本轮目录源与目标一致。没有 Windows Authenticode 允许发布者校验、生产根保管、外部分发、补丁差分、断点续传和正式发布。内测工具及依赖的第三方许可和随包声明须在正式分发前复核。
- Android 仍沿用 #191 的 ARM64 调试导出和 #194 的签名配对验收。独立启动器仅适用于 Windows。不得把 Windows 指针回滚套用到 APK。Android 需将校验通过的同包名、同签名且版本递增的 APK 交给 [PackageInstaller](https://developer.android.com/reference/android/content/pm/PackageInstaller)，遵守系统确认和安装限制。未接入设备安装和移动端下载。

## Android 调试包与 Windows 共用内测清单

使用 Python 3.13。以下命令沿用 #194 的 Linux Google Build Tools。每个 Windows ZIP 对应同次发布的一个 #191 APK。填写 APK 自身的 versionCode，不能用 TUF 发行号替代。输入的调试包必须由同一独立测试证书签名。

```sh
python tools/uf_preview.py publish trial a.zip b.zip --android a.apk 101 --android b.apk 102
python tools/check_android_tuf.py --repo trial/2 --cache client-cache \
  --root trial/preview-root.json --current a.apk --installed-sequence 1 \
  --build-tools "$ANDROID_BUILD_TOOLS" --signer "$TEST_CERT_SHA256"
```

示例的根来自本机签发步骤，实际接收时只信任独立获取的根及证书指纹。每个客户端保留自己的缓存。签发器只封装输入，交付前必须另跑第二条命令。它先核对签名链、平台、发行号、调试包名、版本字段和 APK 字节，再将已验证的预期值交给 #194。Google 工具缺失时会拒绝。7 项 Android 清单专项使用合成字节，不能替代真实 APK 配对结果。

Windows 连接单台已授权手机后，可用 `pwsh -NoProfile -File tools/check-android-usb.ps1 -Adb 路径/adb.exe` 检查系统 API、架构和项目调试包是否已安装。仅选择 USB 设备，不安装、不卸载、不清除数据，输出不包含序列号。文件传输模式和 USB 调试授权须分别确认。

## 验收记录

Windows 实测 #198/#201 共 15 项，#204 独立事务 10 项。真实导出后使用一次性本机 HTTPS 服务器，临时证书只提供给测试子进程。旧签名重放、下载被修改、Windows 句柄占用指针、非法依赖与坏 PCK 都保留原指针。另测离线回滚与还原、组合跨版本切换和真实测试档副本全部文件的 SHA-256。校验存档字节不代表玩家已在两个版本分别进入世界。

实窗使用打包后的启动器，从内置源安装并启动 B。主菜单选择 delta，自动退出并拉起新进程。再次打开 MOD 管理，五个模块已勾选，官方战争迷雾关闭，替代视距 8 格，工时倍率 0.8。退出后启动器显示 delta@2。此项与本机 HTTPS 测试分开执行。
