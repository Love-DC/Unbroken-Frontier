# Private Windows: resume the berry replant check from a real reserve
Use this developer runbook only on private Windows. Do not use a player profile or upload the save, witnesses, raw console output, or the temporary directory. The public Actions runner deletes its temporary profile: a green historical run is **evidence, not a downloadable checkpoint**.

Prerequisite: a private isolated APPDATA snapshot from a real same-colony run, after both `preventive_reserve=true` and `preventive_reserve_cold=true` and before the farm writes a new witness. Keep it from a private run; do not synthesize or edit the save or witness. Use the private exact branch/head that produced the checkpoint or a deliberately tracked test-only successor. If no such local snapshot exists, this targeted lane is blocked; do not substitute a different colony or repeat the first night merely to obtain one on public CI.

In a fresh local PowerShell shell, first set `$Snapshot` to the root of that private APPDATA snapshot, `$Godot` to the official Godot 4.7.2 Windows console executable, and change to the Godot project directory of the candidate checkout. Then run:

```powershell
$ErrorActionPreference = 'Stop'
$relative = 'Godot/app_userdata/Unbroken Frontier'
$original = Join-Path $Snapshot $relative
$witnessName = 'berry-recovery-witness.json'
$worldPath = 'saves/colony_1/world.json'
$srcWitness = Join-Path $original $witnessName
$srcWorld = Join-Path $original $worldPath
$before = (Get-FileHash -LiteralPath $srcWorld -Algorithm SHA256).Hash.ToLowerInvariant()
$w = Get-Content -Raw -LiteralPath $srcWitness | ConvertFrom-Json
if ($w.slot -cne 'colony_1' -or $w.mode -cne 'preventive_reserve' -or
    $w.sha -cne $before -or [int]$w.berries -le 0 -or
    (Test-Path -LiteralPath (Join-Path $original 'berry-farm-replant-witness.json'))) {
    throw 'Not an intact pre-farm reserve checkpoint.'
}
$tmp = Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('uf-ci-first-meal-' + [guid]::NewGuid().ToString('N'))
$local = Join-Path $tmp $relative
New-Item -ItemType Directory -Path $local | Out-Null
Get-ChildItem -LiteralPath $original -Force | Copy-Item -Destination $local -Recurse -Force
if ((Get-FileHash -LiteralPath (Join-Path $local $worldPath) -Algorithm SHA256).Hash.ToLowerInvariant() -cne $before) {
    throw 'Checkpoint copy did not match.'
}
$env:APPDATA = $tmp
$env:UF_CI_ISOLATED_PROFILE = $tmp
$env:UF_CI_FIRST_MEAL_PROFILE = $tmp
& $Godot --path . --resolution 900x600 --rendering-method gl_compatibility --script res://scripts/dev/test_same_save_berry_replant.gd -- --uf-farm-replant-same-save
if ($LASTEXITCODE -ne 0) { throw 'Farm probe failed; record the fixed stage locally.' }
$farmWitness = Join-Path $local 'berry-farm-replant-witness.json'
$farm = Get-Content -Raw -LiteralPath $farmWitness | ConvertFrom-Json
$localWorld = Join-Path $local $worldPath
$after = (Get-FileHash -LiteralPath $localWorld -Algorithm SHA256).Hash.ToLowerInvariant()
if ($farm.sha -cne $after -or $after -ceq $before) { throw 'Missing distinct farm checkpoint.' }
& $Godot --path . --resolution 900x600 --rendering-method gl_compatibility --script res://scripts/dev/test_first_night_cold_resume.gd -- --uf-two-day-cold-resume-only
if ($LASTEXITCODE -ne 0 -or
    (Get-FileHash -LiteralPath $localWorld -Algorithm SHA256).Hash.ToLowerInvariant() -cne $after -or
    (Get-FileHash -LiteralPath $srcWorld -Algorithm SHA256).Hash.ToLowerInvariant() -cne $before) {
    throw 'Cold Continue failed or modified a checkpoint.'
}
```

Look for exact `UF_FARM_REPLANT_SAME_SAVE passed=7 total=7` and `UF_TWO_DAY_COLD_RESUME stage=ok`. Report only checkout SHA, these fixed markers, or a fixed failure stage. Close this shell after the run to end the temporary environment override. For a retry, start from a new shell and fresh copy of the original checkpoint; do not reuse the mutated working copy.

This proves (if green) farming and cold Continue from that known reserve in the same colony, not a fresh current-head day-one run and not famine recovery. Keep final new-colony end-to-end acceptance separate.
