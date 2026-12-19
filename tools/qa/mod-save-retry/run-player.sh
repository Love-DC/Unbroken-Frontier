#!/bin/bash
set -euo pipefail
if [ "$#" -ne 2 ]; then echo "Usage: $0 GODOT-BINARY ISOLATED-CHECKOUT/godot"; exit 2; fi
umask 077
BIN=$(realpath "$1")
GAME=$(realpath "$2")
PACK=$(dirname "$(realpath "$0")")/../finite-world/legacy-fixture
export XDG_DATA_HOME="$(mktemp -d /tmp/uf-mod-retry-XXXXXX)"
export XDG_CACHE_HOME="$XDG_DATA_HOME/cache" XDG_CONFIG_HOME="$XDG_DATA_HOME/config"
APP="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
export UF_MOD_RETRY_PROFILE="$APP"
mkdir -p "$APP/saves/colony_4" "$APP/mods"
cp -- "$PACK/world.json" "$APP/saves/colony_4/world.json"
cp -- "$PACK/fixture.workrate.json" "$APP/mods/fixture.workrate.json"
printf 'UF MOD retry QA v1\n%s\n' "$APP" > "$APP/.uf-mod-retry-input"
echo "Disposable profile: $XDG_DATA_HOME"
"$BIN" --headless --editor --import --path "$GAME" > "$XDG_DATA_HOME/import.log" 2>&1
"$BIN" --audio-driver Dummy --max-fps 60 --rendering-method gl_compatibility --resolution 900x600 --path "$GAME" --script res://scripts/dev/test_mod_save_retry_window.gd -- --verify-v5 2>&1 | tee "$XDG_DATA_HOME/player.log"
