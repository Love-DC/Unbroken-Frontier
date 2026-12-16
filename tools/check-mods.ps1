#requires -Version 7.0
# Each invocation gets a unique profile, including the second-process reload.
param(
    [Parameter(Mandatory)][string]$Pack,
    [string]$Godot = $env:GODOT4,
    [switch]$Window,
    [switch]$Production,
    [switch]$Identity,
    [switch]$PlayerFlow
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows -and !$IsLinux) {
    throw 'Creator checks currently support Windows and Linux; refusing to use an unverified profile layout.'
}
if ($PlayerFlow -and (!$Window -or $Production -or $Identity)) {
    throw '-PlayerFlow requires -Window and cannot be combined with fixture phases.'
}
if (!$Godot) { $Godot = 'godot' }
$engine = (Get-Command $Godot -CommandType Application -ErrorAction Stop).Source
$root = Split-Path $PSScriptRoot
$project = Join-Path $root 'godot'
if (!(Test-Path -LiteralPath (Join-Path $project '.godot/global_script_class_cache.cfg'))) {
    throw 'Import the project first: godot --headless --editor --path godot --import'
}
if (!(Test-Path -LiteralPath (Join-Path $Pack 'profile.json') -PathType Leaf)) {
    throw 'Choose a pack directory containing profile.json.'
}
$run = (New-Item -ItemType Directory -Path (Join-Path $root ".uf-tmp/mods-$([guid]::NewGuid())")).FullName
$userData = if ($IsWindows) { 'Godot/app_userdata/Unbroken Frontier' } else { 'godot/app_userdata/Unbroken Frontier' }
$user = Join-Path $run $userData
$mods = (New-Item -ItemType Directory -Path (Join-Path $user 'mods') -Force).FullName
foreach ($file in Get-ChildItem -LiteralPath $Pack -File -Filter '*.json') {
    if ($file.LinkType -or $file.Length -gt 65536) { throw "Refusing link or large file $($file.Name)" }
    $target = if ($file.Name -ceq 'profile.json') { $user } else { $mods }
    Copy-Item -LiteralPath $file.FullName -Destination $target
}
Write-Host "Test profile $run"
$phases = @('create','reload')
if ($Production) { $phases += 'production' }
if ($Identity) { $phases += 'identity-write','identity-missing','identity-read' }
foreach ($phase in $phases) {
    Write-Host "[MOD_START] $phase"
    $info = [Diagnostics.ProcessStartInfo]::new($engine)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    if ($IsWindows) { $info.Environment['APPDATA'] = $run }
    else { $info.Environment['XDG_DATA_HOME'] = $run }
    if ($PlayerFlow) { $info.Environment['UF_CREATOR_FLOW_PROFILE'] = $user }
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $flags = @('--path', $project, '--resolution', '1280x720')
    if (!$Window) { $flags += '--headless' }
    $driver = 'res://scripts/rules/test_creator_pack.gd'
    if ($phase.StartsWith('identity-')) {
        $driver = 'res://scripts/rules/test_crop_identity.gd'
        # Only rename our disposable test copy. Verify byte-for-byte that the
        # missing pack never caused a rewrite of either saved colony.
        if ($phase -eq 'identity-missing') {
            $worlds = @('identity_a','identity_b') | ForEach-Object { Join-Path $user "saves/$_/world.json" }
            $original = (Get-FileHash -LiteralPath $worlds).Hash
            Rename-Item -LiteralPath (Join-Path $mods 'marsh.green.json') -NewName 'green.absent'
        }
        if ($phase -eq 'identity-read') {
            Rename-Item -LiteralPath (Join-Path $mods 'green.absent') -NewName 'marsh.green.json'
            if (Compare-Object $original (Get-FileHash -LiteralPath $worlds).Hash) { throw 'Original save changed' }
        }
    }
    if ($phase -eq 'production') {
        Write-Host 'Running the colony simulation. Harvest, hauling and orders can take several minutes.'
        $driver = 'res://scripts/dev/test_recipe_production.gd'
        $flags += @('--fixed-fps','30')
    }
    $mode = @('--script', $driver, '--', "--creator-$phase")
    if ($PlayerFlow) { $mode += '--creator-player-flow' }
    foreach ($arg in ($flags + $mode)) {
        $info.ArgumentList.Add($arg)
    }
    $process = [Diagnostics.Process]::Start($info)
    $out = $process.StandardOutput.ReadToEndAsync()
    $err = $process.StandardError.ReadToEndAsync()
    $timeout = if ($PlayerFlow -and $phase -eq 'create') { 1500000 } elseif ($phase -eq 'production') { 300000 } else { 150000 }
    $expired = !$process.WaitForExit($timeout)
    if ($expired) {
        # A process can finish between the deadline and Kill. Keep the evidence either way.
        try { $process.Kill($true) }
        catch [InvalidOperationException] { if (!$process.HasExited) { throw } }
        [void]$process.WaitForExit(5000)
    }
    $logPath = Join-Path $run "$phase.log"
    $readers = [Threading.Tasks.Task[]]@($out, $err)
    $drained = [Threading.Tasks.Task]::WaitAll($readers, 5000)
    $stdout = if ($out.IsCompletedSuccessfully) { $out.Result } else { '[MOD_LOG] stdout did not close' }
    $stderr = if ($err.IsCompletedSuccessfully) { $err.Result } else { '[MOD_LOG] stderr did not close' }
    $log = $stdout + [Environment]::NewLine + $stderr
    if ($expired) { $log += [Environment]::NewLine + "[MOD_TIMEOUT] $phase after ${timeout}ms" }
    $log | Set-Content -LiteralPath $logPath
    if ($expired -or !$drained) {
        $process.Dispose()
        if ($expired) { throw "Timeout in $phase. See $logPath" }
        throw "Log capture did not finish in $phase. See $logPath"
    }
    $lines = $log -split '\r?\n'
    $lines | Where-Object { $_ -match '^\[MOD' -and $_ -notmatch '^\[MOD_(PASS|FAILED)' } | Select-Object -First 28
    $lines | Where-Object { $_ -match '^\[MOD_(PASS|FAILED)|ERROR|^ +at:' } | Select-Object -Last 16
    if ($process.ExitCode -ne 0 -or $log -match '(?m)^(SCRIPT ERROR|ERROR):' -or
        $log -notmatch "(?m)^\[MOD_PASS\] $phase checks=[1-9]\d*\s*$") {
        throw "Pack failed. See $run/$phase.log"
    }
    $process.Dispose()
}
