# Private, manually driven Windows playcheck; never uploads evidence.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildZip,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedZipSha256
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Use PowerShell 7.4+ on a normal Windows desktop.' }
$archive = (Resolve-Path -LiteralPath $BuildZip).Path
$actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
if ($actualHash -ine $ExpectedZipSha256) { throw 'Windows ZIP SHA-256 mismatch.' }

# Never reuse a save directory or an old evidence run.
$root = Join-Path ([IO.Path]::GetTempPath()) ('uf-windows-playcheck-' + [Guid]::NewGuid().ToString('N'))
$game = Join-Path $root 'game'
$roaming = Join-Path $root 'roaming'
$local = Join-Path $root 'local'
New-Item -ItemType Directory -Path $root,$roaming,$local | Out-Null
Expand-Archive -LiteralPath $archive -DestinationPath $game
$exe = Join-Path $game 'UnbrokenFrontier.exe'
$pck = Join-Path $game 'UnbrokenFrontier.pck'
foreach ($file in @($exe, $pck)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Expected the private UF build-windows.ps1 ZIP layout.' }
}
Write-Host "Private evidence directory: $root"
# This separately shareable summary contains no observations, paths, IDs or logs.
$publicSummary = [ordered]@{
    schema = 1
    evidence_kind = 'manual-rendered-windows'
    status = 'incomplete'
    trusted_zip_sha256 = $actualHash.ToLowerInvariant()
    visible_game_window_verified = $false
    normal_production_operator_confirmed = $false
    isolated_f5_save_verified = $false
    independent_menu_continue_operator_confirmed = $false
}
$summary = [ordered]@{
    evidence_kind = 'manual-rendered-windows'
    status = 'incomplete'
    package_sha256 = $actualHash
    executable_sha256 = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    windows = [System.Environment]::OSVersion.Version.ToString()
    first_pid = $null
    continue_pid = $null
    first_observation = $null
    continue_observation = $null
    saved_world_sha256 = $null
}

function Start-RenderedGame([string]$Phase) {
    $log = Join-Path $root "$Phase.log"
    # The child environment is explicit; this shell's environment never changes.
    $overrides = @{ APPDATA = $roaming; LOCALAPPDATA = $local }
    $process = Start-Process -FilePath $exe -WorkingDirectory $game -Environment $overrides -ArgumentList @(
        '--resolution', '1280x720', '--log-file', ('"' + $log + '"')
    ) -PassThru
    $limit = (Get-Date).AddSeconds(45)
    try {
        do {
            $process.Refresh()
            if ($process.HasExited) { throw "Game exited before opening a window ($Phase)." }
            if ($process.MainWindowHandle -ne [IntPtr]::Zero) { return $process }
            Start-Sleep -Milliseconds 200
        } while ((Get-Date) -lt $limit)
        throw "No game window detected ($Phase)."
    } catch {
        if (-not $process.HasExited) { Stop-Process -InputObject $process -ErrorAction SilentlyContinue }
        $process.Dispose()
        throw
    }
}

function End-ObservedGame($Process, [string]$Phase) {
    if (-not $Process.WaitForExit(10000)) {
        throw "Close the game window normally before recording $Phase. Evidence remains incomplete."
    }
    if ($Process.ExitCode -ne 0) { throw "Game did not exit cleanly ($Phase)." }
}

try {
    $first = Start-RenderedGame '01-fresh'
    try {
        $summary.first_pid = $first.Id
        $publicSummary.visible_game_window_verified = $true
        Write-Host 'NORMAL MENU: New Colony. Play without fixture flags or cheats.'
        Write-Host 'Build storage and workshop with regular orders; produce and store a plank.'
        Write-Host 'Press F5 in the game window and confirm the save, then quit the game normally.'
        $summary.first_observation = Read-Host 'After exit, record map/slot, workshop location and stored plank count (blank = incomplete)'
        if ([string]::IsNullOrWhiteSpace($summary.first_observation)) { throw 'First-process observation missing.' }
        End-ObservedGame $first 'fresh colony'
        if ((Read-Host 'Enter PRODUCED only if normal commands made and stored planks and you pressed F5') -cne 'PRODUCED') {
            throw 'Operator did not confirm normal production and F5.'
        }
        $publicSummary.normal_production_operator_confirmed = $true
    } finally { $first.Dispose() }

    $save = @(Get-ChildItem -LiteralPath $roaming,$local -Recurse -File -Filter 'world.json' |
        Where-Object { $_.Length -gt 0 })
    if ($save.Count -ne 1) { throw 'Expected exactly one new world.json in the isolated profile.' }
    $summary.saved_world_sha256 = (Get-FileHash -LiteralPath $save[0].FullName -Algorithm SHA256).Hash
    $publicSummary.isolated_f5_save_verified = $true

    $second = Start-RenderedGame '02-continue'
    try {
        $summary.continue_pid = $second.Id
        if ($second.Id -eq $summary.first_pid) { throw 'Could not distinguish the two process IDs.' }
        Write-Host 'FRESH PROCESS: choose Continue on the main menu, not New Colony or F9.'
        Write-Host 'Verify the same workshop location and deposited plank count, then quit normally.'
        $summary.continue_observation = Read-Host 'After exit, record the actual loaded world, workshop and plank count'
        if ([string]::IsNullOrWhiteSpace($summary.continue_observation)) { throw 'Continue observation missing.' }
        End-ObservedGame $second 'Continue'
        if ((Read-Host 'Enter MATCH only if menu Continue restored the saved world, workshop, and plank count') -cne 'MATCH') {
            throw 'Operator did not confirm the restored state.'
        }
    } finally { $second.Dispose() }
    $summary.status = 'operator-confirmed'
    $publicSummary.independent_menu_continue_operator_confirmed = $true
    $publicSummary.status = 'operator-confirmed'
} finally {
    $summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'playcheck.json') -Encoding utf8
    $publicSummary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'shareable-summary.json') -Encoding utf8
    Write-Host 'Only shareable-summary.json is suitable for issue reporting. Other files remain private.'
}
