# Build a standalone Windows x64 playtest ZIP from a clean checkout.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string]$Godot
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$project = Join-Path $root 'godot'
$engine = (Resolve-Path -LiteralPath $Godot).Path

$sha = & git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Cannot determine source commit.' }
$dirty = & git -C $root status --porcelain
if ($LASTEXITCODE -ne 0 -or $dirty) {
    throw 'Build from a clean Git worktree; do not discard local work.'
}
$version = (& $engine --version | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -notmatch '^4\.7\.2\.stable(?:\.|$)') {
    throw "Expected Godot 4.7.2 stable; received: $version"
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$out = Join-Path $root ('.uf-tmp/windows-' + $sha.Substring(0,12) + '-' + $stamp)
$stage = Join-Path $out 'game'
New-Item -ItemType Directory -Path $stage | Out-Null
$importLog = Join-Path $out 'import.log'
$exportLog = Join-Path $out 'export.log'
$exe = Join-Path $stage 'UnbrokenFrontier.exe'
$pck = Join-Path $stage 'UnbrokenFrontier.pck'

# Cold editor import can read translation references before CSV emits the
# .translation files. Retry once only if *every* error is an exact known case.
function Invoke-UfColdImport {
    param(
        [Parameter(Mandatory)][scriptblock]$ImportOnce,
        [Parameter(Mandatory)][string]$BootstrapLog,
        [Parameter(Mandatory)][string]$FinalLog
    )
    $errorPattern = '^\s*(SCRIPT ERROR|ERROR|Parse Error):'
    $translationPath = 'res://(?:localization/unbroken_frontier|addons/maaacks_game_template/base/translations/menus_translations)\.(?:en|fr|zh_CN|zh_TW)\.translation'
    $coldTranslationError = "^\s*ERROR: (?:Cannot open file '$translationPath'|Failed loading resource: $translationPath)\.$"
    if ((& $ImportOnce $BootstrapLog) -ne 0) { throw "Godot import failed. See $BootstrapLog" }
    $bootstrapErrors = @(Select-String -LiteralPath $BootstrapLog -Pattern $errorPattern)
    if ($bootstrapErrors.Count -eq 0) {
        Move-Item -LiteralPath $BootstrapLog -Destination $FinalLog
        return
    }
    if ($bootstrapErrors | Where-Object { $_.Line -cnotmatch $coldTranslationError }) {
        throw "Godot import logged unexpected errors. See $BootstrapLog"
    }
    Write-Output 'UF_WINDOWS_COLD_RETRY known_translation_only=true'
    if ((& $ImportOnce $FinalLog) -ne 0) { throw "Godot import retry failed. See $FinalLog and $BootstrapLog" }
    if (Select-String -LiteralPath $FinalLog -Pattern $errorPattern -Quiet) {
        throw "Godot import retry logged errors. See $FinalLog and $BootstrapLog"
    }
}
$bootstrapLog = Join-Path $out 'import-bootstrap.log'
Invoke-UfColdImport -BootstrapLog $bootstrapLog -FinalLog $importLog -ImportOnce {
    param([string]$LogPath)
    & $engine --headless --path $project --editor --import --log-file $LogPath | Out-Host
    return $LASTEXITCODE
}
& $engine --headless --path $project --export-release 'Windows Desktop' $exe --log-file $exportLog
if ($LASTEXITCODE -ne 0) { throw "Godot export failed. See $exportLog" }
if (Select-String -LiteralPath $exportLog -Pattern '^\s*(SCRIPT ERROR|ERROR|Parse Error):' -Quiet) {
    throw "Godot export logged errors. See $exportLog"
}
foreach ($file in @($exe, $pck)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Get-Item -LiteralPath $file).Length -eq 0) {
        throw "Missing or empty output: $file"
    }
}

# Reject outputs for another platform or architecture before packaging.
$stream = [System.IO.File]::OpenRead($exe)
try {
    $reader = [System.IO.BinaryReader]::new($stream)
    if ($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) {
        throw 'Exported game is not a Windows PE executable.'
    }
    $stream.Position = 0x3C
    $header = $reader.ReadInt32()
    if ($header -lt 64 -or $header -gt ($stream.Length - 6)) {
        throw 'Invalid Windows PE header offset.'
    }
    $stream.Position = $header
    if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) {
        throw 'Exported game is not a Windows x64 PE executable.'
    }
} finally {
    $stream.Dispose()
}

@"
Unbroken Frontier - Windows x64 internal playtest
Source: $sha
Godot: $version
Extract the entire archive, then run UnbrokenFrontier.exe.
Keep UnbrokenFrontier.pck next to the executable.
This build is unsigned and is not a public release.
"@ | Set-Content -LiteralPath (Join-Path $stage 'PLAYTEST.txt') -Encoding UTF8
$zip = Join-Path $out ('UnbrokenFrontier-windows-x64-' + $sha.Substring(0,12) + '.zip')
$pendingZip = Join-Path $out 'pending.zip'
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $pendingZip
# Test the player delivery from a fresh extraction, with no access to the
# player's regular Godot save directory. Retain the smoke log on failure.
$smoke = Join-Path $out 'smoke-extracted'
$smokeData = Join-Path $out 'smoke-appdata'
$smokeLog = Join-Path $out 'smoke.log'
Expand-Archive -LiteralPath $pendingZip -DestinationPath $smoke
foreach ($name in @('UnbrokenFrontier.exe', 'UnbrokenFrontier.pck', 'PLAYTEST.txt')) {
    $extracted = Join-Path $smoke $name
    if (-not (Test-Path -LiteralPath $extracted -PathType Leaf) -or
        (Get-FileHash -LiteralPath $extracted).Hash -ne (Get-FileHash -LiteralPath (Join-Path $stage $name)).Hash) {
        throw "Missing or changed file after extracting the playtest ZIP: $name"
    }
}
New-Item -ItemType Directory -Path $smokeData | Out-Null
$previousAppData = $env:APPDATA
try {
    $env:APPDATA = $smokeData
    $process = Start-Process -FilePath (Join-Path $smoke 'UnbrokenFrontier.exe') -WorkingDirectory $smoke -ArgumentList @('--headless', '--quit-after', '120', '--log-file', ('"' + $smokeLog + '"')) -PassThru
    try {
        if (-not $process.WaitForExit(90000)) {
            throw "Packaged game did not exit within 90 seconds. See $smokeLog"
        }
        if ($process.ExitCode -ne 0) {
            throw "Packaged game exited with code $($process.ExitCode). See $smokeLog"
        }
    } finally {
        if (-not $process.HasExited) {
            $process.Kill()
            $process.WaitForExit()
        }
        $process.Dispose()
    }
    if (-not (Test-Path -LiteralPath $smokeLog -PathType Leaf) -or
        -not (Select-String -LiteralPath $smokeLog -Pattern 'Godot Engine v4\.7\.2\.stable' -Quiet) -or
        (Select-String -LiteralPath $smokeLog -Pattern '^\s*(SCRIPT ERROR|ERROR|Parse Error):' -Quiet)) {
        throw "Packaged game did not produce a clean Godot startup log. See $smokeLog"
    }
} finally {
    $env:APPDATA = $previousAppData
}
Move-Item -LiteralPath $pendingZip -Destination $zip
$hash = Get-FileHash -LiteralPath $zip -Algorithm SHA256
($hash.Hash + '  ' + (Split-Path -Leaf $zip)) | Set-Content -LiteralPath ($zip + '.sha256') -Encoding ASCII
Write-Output "Package: $zip"
Write-Output "SHA256: $($hash.Hash)"
Write-Output "Logs: $importLog ; $exportLog ; $smokeLog"
Write-Output 'Windows x64 export and extracted executable startup passed; GUI playthrough and save/reload still require verification.'
