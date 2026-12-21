#requires -Version 7.0
# Isolated Windows playtest. The engine is supplied via -Godot or GODOT4.
param(
    [string]$Godot = $env:GODOT4,
    [switch]$Gui,
    [ValidateSet('All','Hud','Food','Site','Cargo','Core','Rules')]
    [string]$Suite = 'All',
    [string]$OutputRoot = (Join-Path $env:TEMP 'UF-checks')
)
$ErrorActionPreference = 'Stop'
if ($Suite -eq 'Rules' -and $Gui) { throw 'Rules is a headless-only contract check.' }
if (!$Godot) { $Godot = 'godot' }
$engine = (Get-Command $Godot -CommandType Application -ErrorAction Stop).Source
$root = Split-Path $PSScriptRoot
$project = Join-Path $root 'godot'
$run = (New-Item -ItemType Directory -Path (Join-Path $OutputRoot ([guid]::NewGuid().ToString())) -Force).FullName
$head = git -C $root rev-parse HEAD
if ($LASTEXITCODE) { throw 'Missing Git revision' }
$before = @(git -C $root status --porcelain -- godot tools)
$version = & $engine --version
if ($LASTEXITCODE -or $version -notmatch '^4\.7\.2\.') { throw "Expected Godot 4.7.2, got $version" }
Write-Host "Revision $head   Output $run"
$results = [ordered]@{ head=$head; suite=$Suite; gui=[bool]$Gui; engine=$version; changes=$before; suites=@(); ok=$false }
function Invoke-ColonyCheck([string]$Name, [string]$Profile, [string[]]$Flags, [string]$Tag) {
    $dir = (New-Item -ItemType Directory -Path (Join-Path $run $Profile) -Force).FullName
    $info = [Diagnostics.ProcessStartInfo]::new($engine)
    $info.UseShellExecute = $false
    $info.Environment['APPDATA'] = $dir
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.CreateNoWindow = $true
    foreach ($arg in (@('--path', $project) + $Flags)) { $info.ArgumentList.Add($arg) }
    $proc = [Diagnostics.Process]::Start($info)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $timeout = !$proc.WaitForExit(360000)
    if ($timeout) { $proc.Kill($true); $proc.WaitForExit() }
    $log = $stdout.Result + [Environment]::NewLine + $stderr.Result
    $log | Set-Content (Join-Path $run "$Name.log")
    $issues = @($log -split '\r?\n' | Where-Object { $_ -match '^(SCRIPT ERROR|ERROR|WARNING):' })
    # The HUD deliberately loads one nonexistent slot to check that the active clock survives.
    $missing = 'ERROR: [WorldSave:mvp03c_ux02b_missing_target] load failed: save file missing: user://saves/mvp03c_ux02b_missing_target/world.json'
    $negativeCase = $Name -eq 'hud_full' -and $log.Contains('[PASS] failed_pre_adoption_load_preserves_player_clock ') -and
        @($issues | Where-Object { $_ -ceq $missing }).Count -eq 1
    $fatal = @($issues | Where-Object {
        !($negativeCase -and $_ -ceq $missing) -and
        $_ -notmatch "^ERROR: (Capture not registered: 'beehave'\.|[0-9]+ resources still in use at exit )" -and
        $_ -notmatch '^WARNING:'
    })
    $passed = !$timeout -and $proc.ExitCode -eq 0 -and !$fatal.Count
    $total = 0
    if ($Tag) {
        $marker = if ($Tag -eq 'HUD_FULL') { 'MVP03_HUD_RESULT' } else { $Tag }
        $prefix = switch ($Tag) {
            'BUILTIN_ITEM_CONTRACT' { 'Builtin item definitions:' }
            'OFFICIAL_SAVE_CONTRACT' { 'Official mod saves:' }
            default { "[$marker]" }
        }
        $rows = @($log -split '\r?\n' | Where-Object { $_.StartsWith($prefix) })
        $pattern = if ($Tag -eq 'UF_SUITE_RESULT') {
            "^\[UF_SUITE_RESULT\] suite=$Name total=([1-9]\d*) passed=\1 failed=0 ok=true$"
        } elseif ($Tag -in 'MOD_CATALOG','UNDERGROUND_RESULT','INTEGRATION_RESULT','POWER_GRID_RESULT','POWER_GRID_INTEGRATION_RESULT') {
            "^\[$Tag\] checks=([1-9]\d*) failures=0( ok=true)?$"
        } elseif ($Tag -in 'BUILTIN_ITEM_CONTRACT','OFFICIAL_SAVE_CONTRACT') {
            '^' + [regex]::Escape($prefix) + ' ([1-9]\d*)/\1 passed
            "^\[$Tag\] ok=true passed=([1-9]\d*)/\1 mode=hud$"
        } elseif ($Tag -eq 'CARGO_RESULT') {
            "^\[CARGO_RESULT\] mode=unit ok=true passed=([1-9]\d*) failed=0 exit=0 head=$head$"
        } elseif ($Tag -eq 'READ_RESULT') {
            "^\[READ_RESULT\] ok=true passed=([1-9]\d*) failed=0 exit=0$"
        } elseif ($Tag -eq 'HUD_FULL') {
            "^\[MVP03_HUD_RESULT\] ok=true passed=([1-9]\d*)/\1 mode=full$"
        } else { "^\[$Tag\] total=([1-9]\d*) failed=0 ok=true$" }
        if ($rows.Count -eq 1 -and $rows[0] -cmatch $pattern) { $total = [int]$Matches[1] }
        else { $passed = $false }
    }
    $results.suites += [ordered]@{ name=$Name; ok=$passed; total=$total; exit=$proc.ExitCode; timeout=$timeout; diagnostics=$issues }
    $proc.Dispose()
    Write-Host "$Name  ok=$passed  checks=$total  diagnostics=$($issues.Count)"
    if (!$passed) { throw "See $run\$Name.log" }
}
try {
    # Godot can report missing generated translations on the first clean import.
    $import = @('--headless','--editor','--import')
    if (!(Test-Path (Join-Path $project '.godot/global_script_class_cache.cfg'))) {
        $envBefore = $env:APPDATA
        try {
            $env:APPDATA = $run
            & $engine --path $project @import *> (Join-Path $run 'bootstrap.log')
            if ($LASTEXITCODE) { throw 'Initial import failed' }
        } finally { $env:APPDATA = $envBefore }
    }
    Invoke-ColonyCheck 'import' 'editor' $import ''
    $common = @('--headless','--fixed-fps','30','--quit-after','16000')
    if ($Suite -eq 'Rules') {
        foreach ($name in 'builtin_items','module_catalog','official_mod_save') {
            $tag = switch ($name) {
                'builtin_items' { 'BUILTIN_ITEM_CONTRACT' }
                'module_catalog' { 'MOD_CATALOG' }
                'official_mod_save' { 'OFFICIAL_SAVE_CONTRACT' }
            }
            Invoke-ColonyCheck $name $name ($common + @('--script',"res://scripts/rules/test_$name.gd")) $tag
        }
    }
    if ($Suite -in 'All','Core') {
        foreach ($name in 'health_state','underground_ledger','power_grid','power_grid_integration','industrial_survival') {
            $tag = switch ($name) {
                'underground_ledger' { 'UNDERGROUND_RESULT' }
                'industrial_survival' { 'INTEGRATION_RESULT' }
                default { $name.ToUpperInvariant() + '_RESULT' }
            }
            Invoke-ColonyCheck $name $name ($common + @('--script',"res://scripts/world/test_$name.gd")) $tag
        }
    }
    if ($Suite -in 'All','Cargo') {
        $flags = $common + @('res://scenes/dev/cargo_unit_test.tscn','--','--uf-cargo-mode=unit',"--uf-head=$head")
        Invoke-ColonyCheck 'cargo' 'cargo' $flags 'CARGO_RESULT'
    }
    if ($Suite -in 'All','Hud') {
        # This driver loads the menu asynchronously and needs real frame timing.
        Invoke-ColonyCheck 'hud' 'hud' @('--headless','--language','en','--quit-after','8000',
            'res://scenes/dev/acceptance_test.tscn','--','--uf-accept-mode=hud','--uf-save-slot=acceptance_hud',
            "--uf-head=$head") 'MVP03_HUD_RESULT'
        $flags = @('--headless','--quit-after','10000','res://scenes/dev/player_hud_test.tscn',
            '--','--uf-hud-mode=full',"--uf-head=$head")
        Invoke-ColonyCheck 'hud_full' 'hud_full' $flags 'HUD_FULL'
        $flags = @('--headless','--quit-after','10000','res://scenes/dev/readability_test.tscn',
            '--',"--uf-head=$head")
        Invoke-ColonyCheck 'readability' 'readability' $flags 'READ_RESULT'
    }
    if ($Suite -in 'All','Food') {
        foreach ($name in 'farming','growing','cooking','dining','recovery') {
            $flags = $common + @('res://scenes/dev/food_loop_test.tscn','--',"--uf-food-mode=$name")
            Invoke-ColonyCheck $name $name $flags ($name.ToUpperInvariant() + '_RESULT')
        }
    }
    if ($Suite -in 'All','Site') {
        foreach ($name in 'site_edges','site_queue','site_prepare','site_verify') {
            $flags = $common + @('res://scenes/dev/production_test.tscn','--',"--uf-production-mode=$name","--uf-suite-id=$name")
            $profile = $name
            if ($name -eq 'site_verify') {
                $profile = 'site_prepare'
                $flags += '--uf-save-slot=mvp05b_production','--uf-autoload-save'
            }
            Invoke-ColonyCheck $name $profile $flags 'UF_SUITE_RESULT'
        }
    }
    if ($Gui) {
        foreach ($name in 'entry-smoke','entry-load-smoke') {
            $flags = @('--windowed','--resolution','1280x720','--language','zh_CN','--rendering-method','gl_compatibility',
                '--fixed-fps','30','--quit-after','16000','--',"--uf-$name","--uf-suite-id=$name",
                "--uf-entry-shot-prefix=$($run.Replace('\','/'))/")
            Invoke-ColonyCheck $name 'entry' $flags 'UF_SUITE_RESULT'
        }
        foreach ($n in 1..9) {
            $shots = @(Get-ChildItem $run -Filter "0$($n)_*.png" -File)
            if ($shots.Count -ne 1 -or !$shots[0].Length) { throw "Missing screenshot $n" }
        }
    }
    if ($head -ne (git -C $root rev-parse HEAD) -or (git -C $root status --porcelain -- godot tools)) {
        throw 'Revision changed or working files are uncommitted. See summary.json.'
    }
    $results.ok = !$before.Count
    if (!$results.ok) { throw 'Run began with uncommitted files.' }
} finally {
    $results | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $run 'summary.json')
}

        } elseif ($Tag -eq 'MVP03_HUD_RESULT') {
            "^\[$Tag\] ok=true passed=([1-9]\d*)/\1 mode=hud$"
        } elseif ($Tag -eq 'CARGO_RESULT') {
            "^\[CARGO_RESULT\] mode=unit ok=true passed=([1-9]\d*) failed=0 exit=0 head=$head$"
        } elseif ($Tag -eq 'READ_RESULT') {
            "^\[READ_RESULT\] ok=true passed=([1-9]\d*) failed=0 exit=0$"
        } elseif ($Tag -eq 'HUD_FULL') {
            "^\[MVP03_HUD_RESULT\] ok=true passed=([1-9]\d*)/\1 mode=full$"
        } else { "^\[$Tag\] total=([1-9]\d*) failed=0 ok=true$" }
        if ($rows.Count -eq 1 -and $rows[0] -cmatch $pattern) { $total = [int]$Matches[1] }
        else { $passed = $false }
    }
    $results.suites += [ordered]@{ name=$Name; ok=$passed; total=$total; exit=$proc.ExitCode; timeout=$timeout; diagnostics=$issues }
    $proc.Dispose()
    Write-Host "$Name  ok=$passed  checks=$total  diagnostics=$($issues.Count)"
    if (!$passed) { throw "See $run\$Name.log" }
}
try {
    # Godot can report missing generated translations on the first clean import.
    $import = @('--headless','--editor','--import')
    if (!(Test-Path (Join-Path $project '.godot/global_script_class_cache.cfg'))) {
        $envBefore = $env:APPDATA
        try {
            $env:APPDATA = $run
            & $engine --path $project @import *> (Join-Path $run 'bootstrap.log')
            if ($LASTEXITCODE) { throw 'Initial import failed' }
        } finally { $env:APPDATA = $envBefore }
    }
    Invoke-ColonyCheck 'import' 'editor' $import ''
    $common = @('--headless','--fixed-fps','30','--quit-after','16000')
    if ($Suite -in 'All','Core') {
        foreach ($name in 'health_state','underground_ledger','power_grid','power_grid_integration','industrial_survival') {
            $tag = switch ($name) {
                'underground_ledger' { 'UNDERGROUND_RESULT' }
                'industrial_survival' { 'INTEGRATION_RESULT' }
                default { $name.ToUpperInvariant() + '_RESULT' }
            }
            Invoke-ColonyCheck $name $name ($common + @('--script',"res://scripts/world/test_$name.gd")) $tag
        }
    }
    if ($Suite -in 'All','Cargo') {
        $flags = $common + @('res://scenes/dev/cargo_unit_test.tscn','--','--uf-cargo-mode=unit',"--uf-head=$head")
        Invoke-ColonyCheck 'cargo' 'cargo' $flags 'CARGO_RESULT'
    }
    if ($Suite -in 'All','Hud') {
        # This driver loads the menu asynchronously and needs real frame timing.
        Invoke-ColonyCheck 'hud' 'hud' @('--headless','--language','en','--quit-after','8000',
            'res://scenes/dev/acceptance_test.tscn','--','--uf-accept-mode=hud','--uf-save-slot=acceptance_hud',
            "--uf-head=$head") 'MVP03_HUD_RESULT'
        $flags = @('--headless','--quit-after','10000','res://scenes/dev/player_hud_test.tscn',
            '--','--uf-hud-mode=full',"--uf-head=$head")
        Invoke-ColonyCheck 'hud_full' 'hud_full' $flags 'HUD_FULL'
        $flags = @('--headless','--quit-after','10000','res://scenes/dev/readability_test.tscn',
            '--',"--uf-head=$head")
        Invoke-ColonyCheck 'readability' 'readability' $flags 'READ_RESULT'
    }
    if ($Suite -in 'All','Food') {
        foreach ($name in 'farming','growing','cooking','dining','recovery') {
            $flags = $common + @('res://scenes/dev/food_loop_test.tscn','--',"--uf-food-mode=$name")
            Invoke-ColonyCheck $name $name $flags ($name.ToUpperInvariant() + '_RESULT')
        }
    }
    if ($Suite -in 'All','Site') {
        foreach ($name in 'site_edges','site_queue','site_prepare','site_verify') {
            $flags = $common + @('res://scenes/dev/production_test.tscn','--',"--uf-production-mode=$name","--uf-suite-id=$name")
            $profile = $name
            if ($name -eq 'site_verify') {
                $profile = 'site_prepare'
                $flags += '--uf-save-slot=mvp05b_production','--uf-autoload-save'
            }
            Invoke-ColonyCheck $name $profile $flags 'UF_SUITE_RESULT'
        }
    }
    if ($Gui) {
        foreach ($name in 'entry-smoke','entry-load-smoke') {
            $flags = @('--windowed','--resolution','1280x720','--language','zh_CN','--rendering-method','gl_compatibility',
                '--fixed-fps','30','--quit-after','16000','--',"--uf-$name","--uf-suite-id=$name",
                "--uf-entry-shot-prefix=$($run.Replace('\','/'))/")
            Invoke-ColonyCheck $name 'entry' $flags 'UF_SUITE_RESULT'
        }
        foreach ($n in 1..9) {
            $shots = @(Get-ChildItem $run -Filter "0$($n)_*.png" -File)
            if ($shots.Count -ne 1 -or !$shots[0].Length) { throw "Missing screenshot $n" }
        }
    }
    if ($head -ne (git -C $root rev-parse HEAD) -or (git -C $root status --porcelain -- godot tools)) {
        throw 'Revision changed or working files are uncommitted. See summary.json.'
    }
    $results.ok = !$before.Count
    if (!$results.ok) { throw 'Run began with uncommitted files.' }
} finally {
    $results | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $run 'summary.json')
}
