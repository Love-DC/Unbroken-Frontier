# UF 性能复验（手动、隔离、非 CI 门槛）

使用要比较的完整私有检出、Godot 4.7.2 原生窗口和已导入的项目。先记录 `git rev-parse HEAD`、`godot --version`、OS、GPU/驱动和是否软件渲染；比较两版时保持引擎、机器、渲染器、分辨率和后台负载一致。关闭干预窗口的外部输入。别带 `--headless`、`--fixed-fps` 或帧率覆盖参数。

从仓库根目录执行（Linux **X11**；每次、每脚本都分配新 profile，无需现有存档）：

```bash
for probe in perf_probe_fresh perf_probe_idle_abba; do
  profile=$(mktemp -d /tmp/uf-fresh-perf.XXXXXX) || exit 1
  XDG_DATA_HOME="$profile" timeout 90s godot --path godot --rendering-method gl_compatibility \
    --resolution 1280x720 --audio-driver Dummy \
    --script "res://scripts/dev/${probe}.gd" -- --uf-fresh-perf || exit $?
done
```

Windows 原生窗口采用相同 Godot 参数；只为子进程设置新建的绝对 `APPDATA` 和同值的 `UF_CI_FRESH_PERF_PROFILE`，末级必须为 `uf-ci-fresh-perf-<32位十六进制>`。不要复用玩家目录。脚本拒绝 headless、空缺/非隔离配置和已有 `user://saves` 的 profile（`UF_FRESH_PERF_REFUSED`、退出 2）；退出 1 是启动/校验失败，不是性能数据。90 秒超时也是无效样本。

- **路线**：正式菜单新开两人默认殖民地（seed `20261130`），1×。`perf_probe_fresh` 顺序采 6.5 秒静止、6.5 秒同区中键拖镜、11 秒向东分段中键拖镜。只有 `UF_FRESH_PERF_PHASE` 的实际跨界数为 **0 / 0 / 6**，才可与 #340 六界基线等量比较；退出 0 不保证走完指定边界。
- **静止对照**：`perf_probe_idle_abba` 同一场景和镜头，经现有时间栏保持 1× / 暂停 / 暂停 / 1×。只采用四个 `UF_IDLE_PERF_PHASE` 均有效且 `UF_IDLE_PERF_RESULT ok=true` 的结果。
- **读数**：先看每阶段墙钟 p95/p99/max、阈值帧数和有效帧数，再结合采样成本、apply/tile ops 和新增揭雾。`TIME_PROCESS` 是引擎采样指标，不是带阶段归因的 GPU 计时；`observed_worker_completion_max_ms` 是被观测到的队列到完成延迟，不是单帧或生成函数自身耗时。
- **隐私与范围**：只在私有仓库记录提交、实际引擎/渲染环境、配置及阶段汇总，不上传终端原始输出、存档、源码或资产到公共 CI。#340 的参考是 Linux X11 llvmpipe 软件渲染 1280×720，不是 Windows 或玩家设备基线。没有经重复测量验证的全局帧时门槛。

## 固定负载的区块图层归因（仅私有、开发测试）

`perf_probe_paired_chunk_layers.gd` 从正式菜单开新局，把同一个隔离存档落盘一次。两轮分别读回原文件，沿三个固定相机／视野落点重放：A 用全部真实图层，B 仅跳过植物和树木的绘制调用。植物、树木仍由实际生成器生成，并保留在区块和雾的观测里；不是关闭生态。没有改产品脚本或场景。

测量范围是图层入口的主线程墙钟时间，以及雾刷新中的逻辑与回涂，**不是游戏帧时间或 Windows 玩家设备性能**。为消除旧测量 37/35 不等量问题，这个诊断同步生成和应用每个相机落点的真实队列，不测后台线程的调度或玩家拖镜的瞬时帧尖峰。对比前必须满足：同一存档、63 个真实 apply、相同顺序的准入／生成／应用键、相同区块载荷与每个落点的实际地表 TileMap 和雾变化。A 必须实际生成植物或树木视觉格，B 必须没有对应图层调用；否则拒绝比较。单个 A/B 顺序可能含预热偏差，只用于判定该进一步追查哪个图层。

运行：Godot 4.7.2，私有源码，`--path godot --rendering-method gl_compatibility --resolution 900x600 --audio-driver Dummy --script res://scripts/dev/perf_probe_paired_chunk_layers.gd -- --uf-paired-chunk-layers`。Windows 用新空的绝对 `APPDATA=UF_CI_ISOLATED_PROFILE`，末段前缀 `uf-paired-chunk-layers-`；Linux X11 用新的 `uf-paired-chunk-layers.*` XDG profile。目录必须是隔离的，无现有存档。脚本只写入这份新开局存档。

仅在私有环境保留 CPU 汇总和开发日志，不公开存档、键、哈希、截图或完整日志。例行公共 CI 若另行需要，只允许预先批准的匹配布尔值／定长计数，不输出诊断行和时间值。尚无本探针通过的 Windows 证据。
