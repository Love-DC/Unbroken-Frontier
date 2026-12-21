[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Godot,
    [Parameter(Mandatory)] [string]$RepositoryRoot
)

# Manual private Windows validation. No network, upload, workflow, or user-profile writes.
$ErrorActionPreference = 'Stop'
$sourceSha = '7527cbf09dcf31bf669f931c36468d07ca90a008'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'This validation launcher requires Windows.'
}
$engine = (Resolve-Path -LiteralPath $Godot).Path
$repo = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$resolved = (& git -C $repo rev-parse --verify "$sourceSha^{commit}" | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $resolved -cne $sourceSha) {
    throw 'The exact private candidate is not present in the supplied repository.'
}
$version = (& $engine --version | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -cnotmatch '^4\.7\.2\.stable(?:\.|$)') {
    throw 'Use the Godot 4.7.2 stable Windows console executable.'
}

$workspace = Join-Path ([IO.Path]::GetTempPath()) ('uf-stale-validation-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workspace | Out-Null
$zip = Join-Path $workspace 'source.zip'
& git -C $repo archive --format=zip "--output=$zip" $sourceSha godot
if ($LASTEXITCODE -ne 0) { throw 'Git could not stage the candidate.' }
Expand-Archive -LiteralPath $zip -DestinationPath $workspace
$project = Join-Path $workspace 'godot'
$oldApp = $env:APPDATA
$oldLocal = $env:LOCALAPPDATA
$oldExpected = $env:UF_CI_ISOLATED_PROFILE

function Use-FreshProfile {
    $path = Join-Path $workspace ('uf-stale-slot-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    $env:APPDATA = $path
    $env:LOCALAPPDATA = $path
    $env:UF_CI_ISOLATED_PROFILE = $path
}
function Invoke-PrivateGodot([string]$Log, [string[]]$Options) {
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $engine @Options 2>&1 | Set-Content -LiteralPath $Log -Encoding utf8
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldPreference
    }
}

try {
    Use-FreshProfile
    $importArgs = @('--headless','--audio-driver','Dummy','--path',$project,'--editor','--import')
    $importLog = Join-Path $workspace 'import.log'
    $importCode = Invoke-PrivateGodot $importLog $importArgs
    $errorPattern = '^\s*(?:SCRIPT ERROR|ERROR|Parse Error):'
    $setupErrors = @(Get-Content -LiteralPath $importLog | Where-Object { $_ -match $errorPattern })
    if ($setupErrors.Count -gt 0) {
        $localization = 'res://(?:localization/unbroken_frontier|addons/maaacks_game_template/base/translations/menus_translations)\.(?:en|fr|zh_CN|zh_TW)\.translation'
        $bootstrap = "^\s*ERROR: (?:Cannot open file '$localization'|Failed loading resource: $localization)\.$"
        if (@($setupErrors | Where-Object { $_ -cnotmatch $bootstrap }).Count -ne 0) { throw 'Import failed; inspect the private log.' }
        $importLog = Join-Path $workspace 'import-bootstrap.log'
        $importCode = Invoke-PrivateGodot $importLog $importArgs
        $setupErrors = @(Get-Content -LiteralPath $importLog | Where-Object { $_ -match $errorPattern })
    }
    if ($importCode -ne 0 -or $setupErrors.Count -ne 0) { throw 'Exact candidate import failed; inspect the private log.' }

    foreach ($check in @(
        @('uf-stale-slot','stale_write_rejected'),
        @('uf-staged-save-interruption','pre_rename_interruption_preserved'),
        @('uf-stale-slot-history','stale_history_write_rejected')
    )) {
        Use-FreshProfile
        $name = $check[0]
        $expect = 'UF_STALE_SLOT outcome=' + $check[1]
        $log = Join-Path $workspace ($name + '.log')
        $code = Invoke-PrivateGodot $log @('--headless','--audio-driver','Dummy','--path',$project,'--script','res://scripts/world/test_stale_slot_save.gd','--',('--' + $name))
        $lines = @(Get-Content -LiteralPath $log)
        $outcomes = @($lines | Where-Object { $_ -cmatch '^UF_STALE_SLOT outcome=[a-z_]+$' })
        $scriptErrors = @($lines | Where-Object { $_ -match '^\s*(?:SCRIPT ERROR|Parse Error):' })
        if ($code -ne 0 -or $scriptErrors.Count -ne 0 -or $outcomes.Count -ne 1 -or $outcomes[0] -cne $expect) {
            throw "Exact validation did not pass: $name; inspect its private log."
        }
        Write-Output $expect
    }
    Write-Output 'UF_STALE_SLOT_PRIVATE checks=3/3'
} finally {
    $env:APPDATA = $oldApp
    $env:LOCALAPPDATA = $oldLocal
    $env:UF_CI_ISOLATED_PROFILE = $oldExpected
    Write-Host "Private staged checkout and logs: $workspace"
}
