param(
    [Parameter(Mandatory = $true)][string]$GodotConsole,
    [switch]$Edges
)
$ErrorActionPreference = 'Stop'
$GodotConsole = (Resolve-Path -LiteralPath $GodotConsole).Path
if (-not $IsWindows -or (Split-Path -Leaf $GodotConsole) -notlike '*_console.exe') { exit 2 }
$Project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Scratch = Join-Path ([IO.Path]::GetTempPath()) ('uf-batch-native-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Scratch | Out-Null
$OldApp = $env:APPDATA
$OldRoam = $env:UF_CI_ISOLATED_PROFILE
function Run-Phase([string]$Phase, [string]$Profile, [string[]]$GameArgs, [string]$Marker = '') {
    $dir = Join-Path $Scratch $Profile
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $env:APPDATA = $dir
    $env:UF_CI_ISOLATED_PROFILE = $dir
    $StdOut = Join-Path $Scratch ($Phase + '.out')
    $StdErr = Join-Path $Scratch ($Phase + '.err')
    $argv = @('--path', ('"' + $Project + '"')) + $GameArgs
    $p = Start-Process -FilePath $GodotConsole -ArgumentList $argv -PassThru -RedirectStandardOutput $StdOut -RedirectStandardError $StdErr
    if (-not $p.WaitForExit(180000)) {
        taskkill /T /F /PID $p.Id | Out-Null
        throw "UF Windows timeout: $Phase"
    }
    if ($p.ExitCode -ne 0 -or ($Marker -and -not (Select-String -LiteralPath $StdOut -SimpleMatch -Quiet -Pattern $Marker))) {
        throw "UF Windows failed: $Phase"
    }
    Write-Output "UF Windows passed: $Phase"
}
function Run-Window([string]$Phase, [string]$Profile, [string]$Script, [string[]]$Mode, [string]$Marker) {
    Run-Phase $Phase $Profile (@('--resolution','900x600','--windowed','--rendering-method','gl_compatibility','--script',('res://scripts/dev/' + $Script),'--') + $Mode) $Marker
}
try {
    Run-Phase 'import' 'uf-batch-native-import' @('--headless','--editor','--import')
    Run-Phase 'rules' 'uf-batch-native-rules' @('--headless','--script','res://scripts/dev/test_batch_wood_rules.gd') 'UF_BATCH_MOD_RULES 5/5'
    $Batch = 'test_batch_wood_mod.gd'
    $Berry = 'test_berry_stockpile_player.gd'
    Run-Window 'batch-on' 'uf-batch-native-on' $Batch @('--on') 'ok=true checks=20'
    Run-Window 'batch-on-cold' 'uf-batch-native-on' $Batch @('--on','--cold') 'ok=true checks=2'
    Run-Window 'batch-off' 'uf-batch-native-off' $Batch @('--off') 'ok=true checks=18'
    Run-Window 'batch-off-cold' 'uf-batch-native-off' $Batch @('--off','--cold') 'ok=true checks=2'
    Run-Window 'berry-zone' 'uf-stockpile-zone-berry' $Berry @() 'UF_BERRY_ZONE passed=8 total=8'
    Run-Window 'berry-zone-cold' 'uf-stockpile-zone-berry' $Berry @('--read') 'UF_BERRY_ZONE passed=3 total=3'
    $Zone = 'test_stockpile_zone.gd'
    Run-Window 'zone-drag-feedback' 'uf-stockpile-zone-drag' $Zone @() 'UF_STOCKPILE_ZONE passed=14 total=14'
    Run-Window 'zone-drag-cold' 'uf-stockpile-zone-drag' $Zone @('--read') 'UF_STOCKPILE_ZONE passed=4 total=4'
    if ($Edges) {
        foreach ($edge in @('full','cancel','compete')) {
            Run-Window ('batch-' + $edge) ('uf-batch-native-' + $edge) $Batch @('--' + $edge) 'ok=true checks=20'
        }
        Run-Window 'berry-mixed-race' 'uf-stockpile-zone-berry' $Berry @('--mixed-race') 'UF_BERRY_ZONE passed=7 total=7'
    }
} finally {
    $env:APPDATA = $OldApp
    $env:UF_CI_ISOLATED_PROFILE = $OldRoam
    # Raw native logs/save markers remain ephemeral; report only the phase name.
    Remove-Item -LiteralPath $Scratch -Recurse -Force
}
