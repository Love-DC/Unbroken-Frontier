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
