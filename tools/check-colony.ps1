#requires -Version 7.0
# Isolated Windows playtest. The engine is supplied via -Godot or GODOT4.
param(
    [string]$Godot = $env:GODOT4,
    [switch]$Gui,
    [string]$OutputRoot = (Join-Path $env:TEMP 'UF-checks')
)
$ErrorActionPreference = 'Stop'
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
$results = [ordered]@{ head=$head; engine=$version; changes=$before; suites=@(); ok=$false }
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
    $fatal = @($issues | Where-Object {
        $_ -notmatch "^ERROR: (Capture not registered: 'beehave'\.|[0-9]+ resources still in use at exit )" -and
        $_ -notmatch '^WARNING:'
    })
    $passed = !$timeout -and $proc.ExitCode -eq 0 -and !$fatal.Count
    $total = 0
    if ($Tag) {
        $rows = @($log -split '\r?\n' | Where-Object { $_.StartsWith("[$Tag]") })
        $pattern = if ($Tag -eq 'UF_SUITE_RESULT') {
            "^\[UF_SUITE_RESULT\] suite=$Name total=([1-9]\d*) passed=\1 failed=0 ok=true$"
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
    foreach ($name in 'farming','growing','cooking','dining') {
        $flags = $common + @('res://scenes/dev/food_loop_test.tscn','--',"--uf-food-mode=$name")
        Invoke-ColonyCheck $name $name $flags ($name.ToUpperInvariant() + '_RESULT')
    }
    foreach ($name in 'site_edges','site_queue','site_prepare','site_verify') {
        $flags = $common + @('res://scenes/dev/production_test.tscn','--',"--uf-production-mode=$name","--uf-suite-id=$name")
        $profile = $name
        if ($name -eq 'site_verify') {
            $profile = 'site_prepare'
            $flags += '--uf-save-slot=mvp05b_production','--uf-autoload-save'
        }
        Invoke-ColonyCheck $name $profile $flags 'UF_SUITE_RESULT'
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
