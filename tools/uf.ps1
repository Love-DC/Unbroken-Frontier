# Windows PowerShell 5.1 / pwsh entry point. No profile or persistent environment changes.
param(
    [ValidateSet('All','Core','Food','Site','Cargo','Hud','Rules','Build')]
    [string]$Task = 'All',
    [string]$Godot = $env:GODOT4,
    [switch]$Gui
)
$ErrorActionPreference = 'Stop'
if ($Task -eq 'Build' -and $Gui) { throw 'Use All -Gui before Build.' }
$ps = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
if (!$ps -and $PSVersionTable.PSVersion.Major -ge 7) { $ps = Join-Path $PSHOME 'pwsh.exe' }
if (!$ps -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
    foreach ($app in Get-AppxPackage 'OpenAI.CodexPrimaryRuntime*' | Sort-Object Version -Descending) {
        $file = Join-Path $app.InstallLocation 'dependencies\native\powershell\pwsh.exe'
        if (Test-Path -LiteralPath $file -PathType Leaf) { $ps = $file; break }
    }
}
if (!$ps) { throw 'PowerShell 7 (pwsh.exe) is required.' }
if (!$Godot) {
    $Godot = (Get-Command godot.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
}
if (!$Godot) {
    # Local tool directory. Use escaped characters so Windows PowerShell also reads UTF-8 without BOM.
    $Godot = "D:\$([char]0x5DE5)$([char]0x5177)\Godot_v4.7.2-stable_win64_console.exe"
}
if (!(Test-Path -LiteralPath $Godot -PathType Leaf)) { throw 'Supply -Godot <Godot 4.7.2 console executable> or set GODOT4.' }
if ($Task -eq 'Build') {
    & $ps -NoProfile -File (Join-Path $PSScriptRoot 'build-windows.ps1') -Godot $Godot
} else {
    $flags = @('-Suite',$Task,'-Godot',$Godot)
    if ($Gui) { $flags += '-Gui' }
    & $ps -NoProfile -File (Join-Path $PSScriptRoot 'check-colony.ps1') @flags
}
exit $LASTEXITCODE
