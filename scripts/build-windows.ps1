[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$GodotConsole,
    [string]$OutputDirectory = (Join-Path $env:TEMP "Unbroken-Frontier-Windows-x64")
)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$RepositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$ProjectPath = Join-Path $RepositoryRoot "godot"
$GodotConsole = (Resolve-Path -LiteralPath $GodotConsole).Path

function Invoke-Godot {
    param([string]$Label, [string[]]$Arguments, [string]$LogPath)
    Write-Host ""
    Write-Host "=== $Label ===" -ForegroundColor Cyan
    & $GodotConsole @Arguments 2>&1 | Tee-Object -FilePath $LogPath
    $NativeExitCode = $LASTEXITCODE
    if ($null -eq $NativeExitCode) {
        throw "$Label did not return a native process exit code. Use the console executable, not the GUI executable."
    }
    if ($NativeExitCode -ne 0) {
        throw "$Label failed with exit code $NativeExitCode. See $LogPath"
    }
    Write-Host "$Label passed." -ForegroundColor Green
}

function Get-GitValue {
    param([string[]]$Arguments)
    $value = & git -C $RepositoryRoot @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Git command failed: git $($Arguments -join ' ')" }
    return ([string]$value).Trim()
}

$version = & $GodotConsole --headless --version 2>&1
$versionExitCode = $LASTEXITCODE
if ($null -eq $versionExitCode -or $versionExitCode -ne 0) { throw "Unable to query Godot version. Exit code: $versionExitCode" }
$version = ([string]$version).Trim()
if (-not $version.StartsWith("4.7.2.stable")) { throw "Expected Godot 4.7.2, found '$version'." }
Write-Host "Godot: $version"

$TemplateDirectory = Join-Path $env:APPDATA "Godot\export_templates\4.7.2.stable"
$WindowsTemplate = Join-Path $TemplateDirectory "windows_release_x86_64.exe"
if (-not (Test-Path -LiteralPath $WindowsTemplate -PathType Leaf)) {
    throw "Missing Windows x86_64 release template: $WindowsTemplate. Install Godot 4.7.2 export templates."
}

$PresetPath = Join-Path $ProjectPath "export_presets.cfg"
if (-not (Test-Path -LiteralPath $PresetPath -PathType Leaf)) { throw "Missing export preset: $PresetPath" }
$PresetText = Get-Content -LiteralPath $PresetPath -Raw
if ($PresetText -notmatch 'name="Windows Desktop"' -or $PresetText -notmatch 'binary_format/architecture="x86_64"') {
    throw "The Windows Desktop x86_64 export preset is missing or misconfigured."
}

$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$LogsDirectory = Join-Path $OutputDirectory "logs"
New-Item -ItemType Directory -Force -Path $LogsDirectory | Out-Null
$ExecutablePath = Join-Path $OutputDirectory "Unbroken-Frontier.exe"
$BuildInfoPath = Join-Path $OutputDirectory "BUILD_INFO.json"
$ZipPath = Join-Path $OutputDirectory "Unbroken-Frontier-win64.zip"
Remove-Item -LiteralPath $ExecutablePath, $BuildInfoPath, $ZipPath -Force -ErrorAction SilentlyContinue

$Commit = Get-GitValue -Arguments @("rev-parse", "HEAD")
$Branch = Get-GitValue -Arguments @("branch", "--show-current")

Invoke-Godot -Label "Import project resources" -Arguments @("--headless", "--editor", "--path", $ProjectPath, "--import", "--quit") -LogPath (Join-Path $LogsDirectory "godot-import.log")
Invoke-Godot -Label "Export Windows x64 release" -Arguments @("--headless", "--path", $ProjectPath, "--export-release", "Windows Desktop", $ExecutablePath) -LogPath (Join-Path $LogsDirectory "godot-export.log")

if (-not (Test-Path -LiteralPath $ExecutablePath -PathType Leaf)) { throw "Godot reported a successful export but did not create $ExecutablePath" }
$FileInfo = Get-Item -LiteralPath $ExecutablePath
if ($FileInfo.Length -lt 1MB) { throw "Exported executable is unexpectedly small ($($FileInfo.Length) bytes)." }

$Stream = [System.IO.File]::OpenRead($ExecutablePath)
try {
    $Reader = [System.IO.BinaryReader]::new($Stream)
    $Header = $Reader.ReadBytes(64)
    if ($Header.Length -lt 64 -or $Header[0] -ne 0x4D -or $Header[1] -ne 0x5A) { throw "Export is not a Windows PE executable (missing MZ header)." }
    $PeOffset = [BitConverter]::ToInt32($Header, 0x3C)
    if ($PeOffset -lt 64 -or $PeOffset + 6 -gt $Stream.Length) { throw "Invalid PE header offset: $PeOffset" }
    $Stream.Position = $PeOffset
    $PeSignature = $Reader.ReadBytes(4)
    $Machine = $Reader.ReadUInt16()
    if ($PeSignature[0] -ne 0x50 -or $PeSignature[1] -ne 0x45 -or $PeSignature[2] -ne 0 -or $PeSignature[3] -ne 0) { throw "Export has an invalid PE signature." }
    if ($Machine -ne 0x8664) { throw ("Expected x86_64 PE machine 0x8664, got 0x{0:X4}." -f $Machine) }
}
finally { $Stream.Dispose() }

$BuildInfo = [ordered]@{
    product = "Unbroken Frontier"
    target = "Windows x86_64"
    godot = $version
    commit = $Commit
    branch = $Branch
    built_at_utc = [DateTime]::UtcNow.ToString("o")
    executable_bytes = $FileInfo.Length
    code_signed = $false
    runtime_smoke = "PE format and x86_64 architecture verified; launch the executable on Windows for GUI acceptance."
}
$BuildInfo | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $BuildInfoPath -Encoding UTF8

$ReadmePath = Join-Path $OutputDirectory "README.txt"
@"
Unbroken Frontier - Windows x64 playable preview

Run Unbroken-Frontier.exe to start the game.
The game is unsigned; Windows SmartScreen may show an origin warning.
BUILD_INFO.json records the exact source commit and engine version.
"@ | Set-Content -LiteralPath $ReadmePath -Encoding UTF8

Compress-Archive -LiteralPath @($ExecutablePath, $BuildInfoPath, $ReadmePath) -DestinationPath $ZipPath -CompressionLevel Optimal -Force
Write-Host ""
Write-Host "Windows x64 package created:" -ForegroundColor Green
Write-Host "  EXE: $ExecutablePath ($($FileInfo.Length) bytes)"
Write-Host "  ZIP: $ZipPath"
Write-Host "  Commit: $Commit"
Write-Host "  Godot: $version"
Write-Host "Import/export logs are in: $LogsDirectory"
