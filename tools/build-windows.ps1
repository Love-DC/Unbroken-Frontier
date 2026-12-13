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
if ($LASTEXITCODE -ne 0 -or -not $version) {
    throw 'Cannot determine Godot version.'
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$out = Join-Path $root ('.uf-tmp/windows-' + $sha.Substring(0,12) + '-' + $stamp)
$stage = Join-Path $out 'game'
New-Item -ItemType Directory -Path $stage | Out-Null
$importLog = Join-Path $out 'import.log'
$exportLog = Join-Path $out 'export.log'
$exe = Join-Path $stage 'UnbrokenFrontier.exe'
$pck = Join-Path $stage 'UnbrokenFrontier.pck'

& $engine --headless --path $project --editor --import --log-file $importLog
if ($LASTEXITCODE -ne 0) { throw "Godot import failed. See $importLog" }
if (Select-String -LiteralPath $importLog -Pattern '^\s*(SCRIPT ERROR|ERROR|Parse Error):' -Quiet) {
    throw "Godot import logged errors. See $importLog"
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

@"
Unbroken Frontier - Windows x64 internal playtest
Source: $sha
Godot: $version
Extract the entire archive, then run UnbrokenFrontier.exe.
Keep UnbrokenFrontier.pck next to the executable.
This build is unsigned and is not a public release.
"@ | Set-Content -LiteralPath (Join-Path $stage 'PLAYTEST.txt') -Encoding UTF8
$zip = Join-Path $out ('UnbrokenFrontier-windows-x64-' + $sha.Substring(0,12) + '.zip')
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
$hash = Get-FileHash -LiteralPath $zip -Algorithm SHA256
($hash.Hash + '  ' + (Split-Path -Leaf $zip)) | Set-Content -LiteralPath ($zip + '.sha256') -Encoding ASCII
Write-Output "Package: $zip"
Write-Output "SHA256: $($hash.Hash)"
Write-Output "Logs: $importLog ; $exportLog"
Write-Output 'Export complete; executable gameplay verification is still required.'
