param(
    [Parameter(Mandatory = $true)][string]$GodotConsole
)
$ErrorActionPreference = 'Stop'
$GodotConsole = (Resolve-Path -LiteralPath $GodotConsole).Path
if (-not $IsWindows -or (Split-Path -Leaf $GodotConsole) -notlike '*_console.exe') { exit 2 }
$Project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Scratch = Join-Path ([IO.Path]::GetTempPath()) ('uf-batch-native-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Scratch | Out-Null
$OldApp = $env:APPDATA
$OldRoam = $env:UF_CI_ISOLATED_PROFILE
$OldLocal = $env:LOCALAPPDATA
function Run-Phase([string]$Phase, [string]$Profile, [string[]]$GameArgs, [string]$Marker = '', [int]$Expected = 0) {
    $dir = Join-Path $Scratch $Profile
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $env:APPDATA = $dir
    $env:LOCALAPPDATA = $dir
    $env:UF_CI_ISOLATED_PROFILE = $dir
    $StdOut = Join-Path $Scratch ($Phase + '.out')
    $StdErr = Join-Path $Scratch ($Phase + '.err')
    $argv = @('--path', ('"' + $Project + '"')) + $GameArgs
    $p = Start-Process -FilePath $GodotConsole -ArgumentList $argv -PassThru -RedirectStandardOutput $StdOut -RedirectStandardError $StdErr
    $timedOut = !$p.WaitForExit(180000)
    if ($timedOut) { try { $p.Kill($true); $p.WaitForExit(5000) | Out-Null } catch {} }
    $p.Refresh()
    $kind = if ($timedOut) { 'timeout' } elseif ($p.ExitCode -eq 2) { 'guard_exit2' } elseif ($p.ExitCode -eq 1) { 'exit1' } elseif ($p.ExitCode -eq 0) { 'zero' } else { 'other_nonzero' }
    $lines = @(Get-Content -LiteralPath $StdOut -ErrorAction SilentlyContinue)
    if ($Expected -gt 0) {
        $passed = [Math]::Min($Expected, @($lines | Where-Object { $_ -cmatch '^\[WOOD_DEFAULT_PASS\] ' }).Count)
        Write-Output ('UF_BATCH_NATIVE phase={0} engine={1} passed={2}/{3}' -f $Phase, $kind, $passed, $Expected)
    }
    if ($timedOut -or $p.ExitCode -ne 0 -or ($Marker -and @($lines | Where-Object { $_ -ceq $Marker }).Count -ne 1) -or ($Expected -gt 0 -and @($lines | Where-Object { $_ -cmatch '^\[WOOD_DEFAULT_PASS\] ' }).Count -ne $Expected)) {
        throw "UF Windows failed: $Phase"
    }
    Write-Output "UF Windows passed: $Phase"
}
function Run-Window([string]$Phase, [string]$Profile, [string]$Script, [string[]]$Mode, [string]$Marker, [int]$Expected) {
    Run-Phase $Phase $Profile (@('--audio-driver','Dummy','--fixed-fps','60','--resolution','900x600','--rendering-method','gl_compatibility','--script',('res://scripts/dev/' + $Script),'--') + $Mode) $Marker $Expected
}
try {
    Run-Phase 'import' 'uf-batch-native-import' @('--headless','--editor','--import')
    Run-Phase 'rules' 'uf-batch-native-rules' @('--headless','--script','res://scripts/dev/test_batch_wood_rules.gd') 'UF_BATCH_MOD_RULES 5/5'
    $Batch = 'test_batch_wood_mod.gd'
    Run-Window 'batch-on' 'uf-batch-native-on' $Batch @('--on') 'UF_PRIORITY_WOOD_PLAYER_SLICE ok=true checks=20' 20
    Run-Window 'batch-on-cold' 'uf-batch-native-on' $Batch @('--on','--cold') 'UF_PRIORITY_WOOD_PLAYER_SLICE ok=true checks=2' 2
    Run-Window 'batch-off' 'uf-batch-native-off' $Batch @('--off') 'UF_PRIORITY_WOOD_PLAYER_SLICE ok=true checks=18' 18
    Run-Window 'batch-off-cold' 'uf-batch-native-off' $Batch @('--off','--cold') 'UF_PRIORITY_WOOD_PLAYER_SLICE ok=true checks=2' 2

} finally {
    $env:APPDATA = $OldApp
    $env:LOCALAPPDATA = $OldLocal
    $env:UF_CI_ISOLATED_PROFILE = $OldRoam
    # Raw native logs/save markers remain ephemeral; report only the phase name.
    Remove-Item -LiteralPath $Scratch -Recurse -Force
}
