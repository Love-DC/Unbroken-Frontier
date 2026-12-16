#requires -Version 7.0
# Windows disposable internal preview only. No production code signing or uploads.
param(
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][string]$BuildA,
    [Parameter(Mandatory)][string]$BuildB
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
$pythonPath = (Resolve-Path -LiteralPath $Python).Path
$a = (Resolve-Path -LiteralPath $BuildA).Path
$b = (Resolve-Path -LiteralPath $BuildB).Path
$exe = Join-Path (Split-Path $b) 'game/UnbrokenFrontier.exe'
$stage = (New-Item -ItemType Directory -Path "$root/.uf-tmp/preview-$([guid]::NewGuid())").FullName
$repo = Join-Path $stage 'source'
foreach ($name in 'community','delta') {
    & $pythonPath -B "$PSScriptRoot/uf_preview.py" pack "$root/docs/creators/$name" $exe "$stage/$name.json"
}
& $pythonPath -B "$PSScriptRoot/uf_preview.py" publish $repo $a $b --pack "$stage/community.json" --pack "$stage/delta.json"
& $pythonPath -B -m PyInstaller --windowed --onedir --name FrontierPreview --add-data "$repo/preview-root.json:." --distpath "$stage/dist" --specpath $stage --workpath "$stage/freeze" "$PSScriptRoot/uf_launcher.py"
$player = Join-Path $stage 'dist/FrontierPreview'
Copy-Item "$repo/2" "$player/feed" -Recurse
Write-Host "Preview folder: $player"
Write-Host "Test A: $repo/1"
Write-Host "Test B: $repo/2"
