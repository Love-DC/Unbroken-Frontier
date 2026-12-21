# #960 / #972 私有生态探针接入（未启用）

本文件仅是私仓维护者可直接应用的补丁方案，不改工作流、不运行 Actions。当前私有 #972 候选含 `test_queued_corruption_owner.gd`；若它尚未进入待验树，不得应用。既有 Godot 4.7.2 安装和项目资源导入不变。通过必须是私有 runner 实际执行的退出码 0、唯一精确四项全真标识，不能根据本方案宣称已验证。

**启用条件**：私仓维护者确认私有 Actions 配额/成本及 checkout 后，在仅供验收的候选或者以后合入的私有生态工作流中同步应用这两处。该工作流监听针对 main 的 PR，并在修改自身时触发；在授权前不要编辑真实 workflow 或把补丁同 #972 一起提交。没有 public CI、外流、上传步骤、授权扩展。

1. 在 `.github/workflows/godot-fauna-ecology.yml` 原 `pull_request.paths` 清单加入：
```yaml
      - "godot/scripts/world/test_queued_corruption_owner.gd"
```
2. 紧接既有 “Import project resources” 步骤之后、chronological suite 之前插入：
```yaml
      - name: Check queued chunk write ownership privately
        shell: bash
        timeout-minutes: 1
        run: |
          set -euo pipefail
          work="$(mktemp -d "${RUNNER_TEMP:?}/uf-960.XXXXXXXX")"
          trap 'rm -rf -- "$work"' EXIT
          export HOME="$work/home"
          export XDG_DATA_HOME="$work/data"
          export XDG_CONFIG_HOME="$work/config"
          export XDG_CACHE_HOME="$work/cache"
          mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
          if ! timeout --kill-after=5s 30s godot --headless --path godot \
            --script res://scripts/world/test_queued_corruption_owner.gd \
            -- --uf-960-in-memory >"$work/probe.log" 2>&1; then
            echo "UF_960_PRIVATE result=nonzero"
            exit 1
          fi
          marker='UF_960 erase=1 apply=1 pending=1 epoch=1'
          n="$(grep -Fxc -- "$marker" "$work/probe.log" || true)"
          reported="$(grep -c '^UF_960 erase=' "$work/probe.log" || true)"
          if [ "$n" != 1 ] || [ "$reported" != 1 ]; then
            echo "UF_960_PRIVATE result=missing_or_conflicting_marker"
            exit 1
          fi
          echo "UF_960_PRIVATE result=passed checks=4"
```

不把 stdout/stderr 接到当前生态报告或制品目录，trap 清理独立工作目录。四项明确限定为 in-memory：queued erase、queued apply、当前 epoch 的晚 worker、旧 epoch 隔离，不等价于冷重启磁盘验收。
