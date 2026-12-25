# 创作者仓储：原木专箱

[样例 garden.log_crate.json](garden.log_crate.json) 用 `wood_storage` 模板增加一个独立显示的专箱。固定 1×1、南侧交互、阻挡寻路、4 根原木造价和 80 单位库存。受支持的字段只有稳定两段 `id`、显示 `name`、`template` 与 `accepts`；`accepts` 只能是原木 `wood.log` 和木板 `wood.plank` 的去重非空子集。示例专箱只收原木；原生木材仓库仍收两者。没有自定义容量、图形、碰撞、配方或脚本。
 
把样例 JSON 放入 `user://mods/`，在「MOD 管理」启用后新建殖民地；旧档的仓储和 MOD 组合不自动改变。在已使用专箱的存档中，请保留原始 ID、版本和文件内容。若游戏提示缺包或版本、摘要不同，恢复存档原来使用的样例文件再继续；不要改存档或清空箱子来跳过校验。
 
## 独立测试


Install garden.log_crate.json under a disposable game profile's user://mods, and set the separate test profile.json to {"garden.log_crate":true}. Use Godot 4.7.2 Linux X11 and the opt-in test_creator_storage_window.gd with -- --creator-player-flow --creator-create, then from a new engine process -- --creator-player-flow --creator-reload. Set XDG_DATA_HOME to a fresh Linux directory created with `mktemp -d /tmp/uf-creator-storage-XXXXXX`; set UF_CREATOR_FLOW_PROFILE to the isolated profile's actual game user:// directory. Three real blueprints are created in the game: the sample crate, an existing workshop, and a native wood store. No supplied resources. The stock test checks a real plank in the native store, no plank in the dedicated crate, and real raw logs in the crate.

The test_creator_storage_contract.gd driver checks the data/Architect scope and a copied earlier delta fixture (with its unchanged community packs and native wood storage). Use UF_STORAGE_REGRESSION equal to the disposable XDG_DATA_HOME prefix; for the missing-module check use the just-created isolated profile and pass -- --missing after exiting the graphical processes. It removes and restores only the isolated test manifest; the save must not change.

Not ordinary Windows, Android, standalone art, or CI acceptance. Do not run any test on real player save profiles.
