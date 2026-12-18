#!/bin/bash
set -euo pipefail
if [ "$#" -ne 2 ]; then echo "Usage: $0 PATH/TO/GODOT ABSOLUTE/CHECKOUT/godot"; exit 2; fi
BIN=$(realpath "$1")
GAME=$(realpath "$2")
PACK=$(dirname "$(realpath "$0")")
export XDG_DATA_HOME="$(mktemp -d /tmp/uf-finite-release-player.XXXXXX)"
export XDG_CACHE_HOME="$XDG_DATA_HOME/cache" XDG_CONFIG_HOME="$XDG_DATA_HOME/config"
export UF_QA_CAPTURE="$XDG_DATA_HOME"
"$BIN" --headless --editor --import --path "$GAME" > "$XDG_DATA_HOME/import.log" 2>&1
APP="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
mkdir -p "$APP/saves/colony_4" "$APP/mods"
export UF_FINITE_QA_USER_DIR="$APP"
printf "UF finite player QA v1\n%s\n" "$APP" > "$APP/.uf-finite-release-input"
cp "$PACK/legacy-fixture/world.json" "$APP/saves/colony_4/"
cp "$PACK/legacy-fixture/fixture.workrate.json" "$APP/mods/"
echo "Disposable data and captures: $XDG_DATA_HOME"
for mode in write cold legacy; do
 "$BIN" --audio-driver Dummy --max-fps 60 --rendering-method gl_compatibility --resolution 900x600 --path "$GAME" --script res://scripts/dev/test_finite_release_player.gd -- --"$mode" 2>&1 | tee "$XDG_DATA_HOME/$mode.log"
done
