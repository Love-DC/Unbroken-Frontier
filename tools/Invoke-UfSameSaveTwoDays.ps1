# Private Windows development runner. It never builds, uploads, or triggers CI.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedSourceSha,
    [Parameter(Mandatory)][string]$GodotArchive,
    [switch]$IncludeFirstNight,
    [switch]$IncludeDayTwo,
    [switch]$IncludePreventiveReserve
)

$ErrorActionPreference = 'Stop'
$publicEvidence = $env:GITHUB_ACTIONS -ceq 'true' -and
    $env:GITHUB_REPOSITORY -ceq 'Love-DC/CI' -and
    $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:RUNNER_OS -ceq 'Windows' -and
    $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REF -ceq 'refs/heads/evidence/uf-two-days-stage-one' -and
    $env:GITHUB_WORKFLOW_REF -ceq 'Love-DC/CI/.github/workflows/uf-two-days-stage-one.yml@refs/heads/evidence/uf-two-days-stage-one'
if (-not $IsWindows -or ($env:GITHUB_ACTIONS -eq 'true' -and
        $env:GITHUB_REPOSITORY -cne 'Love-DC/Unbroken-Frontier' -and -not $publicEvidence)) {
    throw 'Approved Windows runner context required.'
}
if ($IncludePreventiveReserve -and -not $IncludeDayTwo) { throw 'Preventive reserve requires Day Two.' }
if ($IncludeDayTwo -and (-not $IncludeFirstNight -or $env:GITHUB_ACTIONS -eq 'true')) {
    throw 'Day Two requires First Night and a private local Windows session.'
}
if ($publicEvidence) {
    if (-not $IncludeFirstNight -or -not $env:RUNNER_TEMP -or
        $GodotArchive -cne (Join-Path $env:RUNNER_TEMP 'uf-stage-one-godot.zip')) {
        throw 'Public evidence runs only the fixed Stage 1 input set.'
    }
}
$source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$head = & git -C $source rev-parse HEAD 2>$null
if ($LASTEXITCODE -ne 0 -or $head -cne $ExpectedSourceSha) { throw 'Unexpected source identity.' }
$dirty = & git -C $source status --porcelain --untracked-files=no 2>$null
if ($LASTEXITCODE -ne 0 -or $dirty) { throw 'Clean tracked exact checkout required.' }
$project = Join-Path $source 'godot'
$phaseScripts = @('test_fresh_first_meal.gd', 'test_first_meal_cold_restore.gd',
    'test_fresh_meal_ingestion.gd')
if ($IncludeFirstNight) {
    $phaseScripts += @('test_first_night_after_meal.gd', 'test_first_night_cold_resume.gd')
}
if ($IncludeDayTwo) {
    $phaseScripts += @('test_named_berry_rescue_window.gd', 'test_same_save_berry_replant.gd')
}
foreach ($entry in $phaseScripts) {
    $path = "godot/scripts/dev/$entry"
    & git -C $source cat-file -e ("{0}:{1}" -f $head, $path) 2>$null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $source $path) -PathType Leaf)) {
        throw 'Exact commit does not contain all selected stages.'
    }
}

$archive = (Resolve-Path -LiteralPath $GodotArchive).Path
$archiveSha = '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953'
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -cne $archiveSha) {
    throw 'Expected official Godot 4.7.2 Windows editor archive.'
}

$temp = [System.IO.Path]::GetTempPath()
$profile = Join-Path $temp ('uf-ci-first-meal-' + [guid]::NewGuid().ToString('N'))
$scratch = Join-Path $temp ('uf-two-day-tools-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $profile 'Godot/app_userdata/Unbroken Frontier'
$world = Join-Path $app 'saves/colony_1/world.json'
$rendered = '--path . --resolution 900x600 --rendering-method gl_compatibility'
$oldAppData = $env:APPDATA
$oldGuard = $env:UF_CI_FIRST_MEAL_PROFILE
$oldIsolation = $env:UF_CI_ISOLATED_PROFILE
$overnightObserved = $true

function Read-Handoff([string]$WitnessName) {
    $path = Join-Path $app $WitnessName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
        -not (Test-Path -LiteralPath $world -PathType Leaf)) { throw 'Checkpoint missing.' }
    $w = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable
    if ($w.slot -cne 'colony_1' -or $w.sha -cnotmatch '^[0-9a-f]{64}$') { throw 'Checkpoint identity invalid.' }
    $actual = (Get-FileHash -LiteralPath $world -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($w.sha -cne $actual) { throw 'Checkpoint does not describe current slot bytes.' }
    return $actual
}

function Invoke-Stage([string]$Id, [string]$Arguments, [int]$Seconds, [string]$Marker) {
    $stdout = Join-Path $scratch "$Id.out"
    $stderr = Join-Path $scratch "$Id.err"
    try {
        $start = @{
            FilePath = $godot; WorkingDirectory = $project; ArgumentList = $Arguments
            RedirectStandardOutput = $stdout; RedirectStandardError = $stderr; PassThru = $true
        }
        $p = Start-Process @start
        if (-not $p.WaitForExit($Seconds * 1000)) {
            try { $p.Kill($true) } catch { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            throw 'timeout'
        }
        $p.Refresh()
        if ($Id -ceq 'overnight_recovery' -and $p.ExitCode -eq 3 -and
            @(Get-Content -LiteralPath $stdout | Where-Object { $_ -ceq 'UF_OVERNIGHT_RECOVERY_NOT_OBSERVED' }).Count -eq 1) {
            $script:overnightObserved = $false
            Write-Output 'UF_TWO_DAY overnight_recovery=not_observed'
            return
        }
        if ($p.ExitCode -ne 0 -or ($Marker -and
            @(Get-Content -LiteralPath $stdout | Where-Object { $_ -ceq $Marker }).Count -ne 1)) {
            throw 'not passed'
        }
    } catch {
        Write-Output "UF_TWO_DAY $Id=false"
        throw 'Selected native stage did not pass.'
    }
    Write-Output "UF_TWO_DAY $Id=true"
}

try {
    New-Item -ItemType Directory -Path $profile,$scratch | Out-Null
    $env:APPDATA = $profile
    $env:UF_CI_FIRST_MEAL_PROFILE = $profile
    if ($IncludeDayTwo) { $env:UF_CI_ISOLATED_PROFILE = $profile }
    Expand-Archive -LiteralPath $archive -DestinationPath $scratch
    $candidate = @(Get-ChildItem -LiteralPath $scratch -Filter '*_console.exe' -File -Recurse)
    if ($candidate.Count -ne 1) { throw 'Unexpected official archive layout.' }
    $godot = $candidate[0].FullName
    Invoke-Stage 'import' '--headless --editor --path . --import --quit' 180 ''
    Invoke-Stage 'stocked' "$rendered --script res://scripts/dev/test_fresh_first_meal.gd -- --uf-first-meal" 660 'UF_FIRST_MEAL_STOCKED'
    Invoke-Stage 'stocked_cold' "$rendered --script res://scripts/dev/test_first_meal_cold_restore.gd -- --uf-first-meal-cold-restore-only" 90 'UF_FIRST_MEAL_COLD_RESTORE_RESULT passed=7 total=7 failed=0'
    Invoke-Stage 'eaten' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat" 150 'UF_FIRST_MEAL_EAT_PASSED'
    $mealSha = Read-Handoff 'first-meal-eaten-witness.json'
    Invoke-Stage 'eaten_cold' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat-cold" 90 'UF_FIRST_MEAL_EAT_COLD_PASSED'
    if ((Read-Handoff 'first-meal-eaten-witness.json') -cne $mealSha) {
        throw 'Read-only restart rewrote the meal checkpoint.'
    }
    if ($IncludeFirstNight) {
        Invoke-Stage 'first_night' "$rendered --script res://scripts/dev/test_first_night_after_meal.gd -- --uf-first-night-after-meal" 360 'UF_FIRST_NIGHT_AFTER_MEAL_PASSED'
        $bedSha = Read-Handoff 'first-night-bed-witness.json'
        if ($bedSha -ceq $mealSha) {
            throw 'First night did not produce a new checkpoint.'
        }
        if ((Get-Content -Raw -LiteralPath (Join-Path $app 'first-meal-eaten-witness.json') |
            ConvertFrom-Json -AsHashtable).sha -cne $mealSha) {
            throw 'First night rewrote the predecessor witness.'
        }
        Write-Output 'UF_TWO_DAY bed_checkpoint=true'
        Invoke-Stage 'first_night_cold' "$rendered --script res://scripts/dev/test_first_night_cold_resume.gd -- --uf-first-night-cold-resume-only" 90 'UF_FIRST_NIGHT_COLD_RESUME stage=ok'
        if ((Read-Handoff 'first-night-bed-witness.json') -cne $bedSha) {
            throw 'Read-only restart rewrote the first-night checkpoint.'
        }
        Write-Output 'UF_TWO_DAY bed_checkpoint_read_only=true'
    }
    if ($IncludeDayTwo) {
        if ($IncludePreventiveReserve) {
            Invoke-Stage 'preventive_reserve' "$rendered --script res://scripts/dev/test_named_berry_rescue_window.gd -- --uf-preventive-reserve" 180 'UF_PREVENTIVE_RESERVE passed=10 total=10'
        } else {
            Invoke-Stage 'overnight_recovery' "$rendered --script res://scripts/dev/test_named_berry_rescue_window.gd -- --uf-overnight-recovery" 180 'UF_OVERNIGHT_RECOVERY passed=11 total=11'
        }
        if (-not $overnightObserved) {
            if ((Read-Handoff 'first-night-bed-witness.json') -cne $bedSha -or
                (Test-Path -LiteralPath (Join-Path $app 'berry-recovery-witness.json'))) {
                throw 'Unobserved shortage changed the save or fabricated a witness.'
            }
            Write-Output 'UF_TWO_DAY terminal=not_observed'
            exit 3
        }
        $recoverySha = Read-Handoff 'berry-recovery-witness.json'
        if ($recoverySha -ceq $bedSha) { throw 'Reserve or recovery did not produce a new checkpoint.' }
        if ($IncludePreventiveReserve) {
            $w = Get-Content -Raw -LiteralPath (Join-Path $app 'berry-recovery-witness.json') | ConvertFrom-Json -AsHashtable
            if ($w.mode -cne 'preventive_reserve' -or $w.verified_first_night -eq $true) { throw 'Wrong reserve provenance.' }
            Invoke-Stage 'preventive_reserve_cold' "$rendered --script res://scripts/dev/test_named_berry_rescue_window.gd -- --cold-replenishment" 90 'UF_PANTRY_REPLENISHMENT_COLD passed=4 total=4'
            if ((Read-Handoff 'berry-recovery-witness.json') -cne $recoverySha) { throw 'Cold restart rewrote reserve.' }
        }
        Invoke-Stage 'farm_replant' "$rendered --script res://scripts/dev/test_same_save_berry_replant.gd -- --uf-farm-replant-same-save" 420 'UF_FARM_REPLANT_SAME_SAVE passed=7 total=7'
        $farmSha = Read-Handoff 'berry-farm-replant-witness.json'
        if ($farmSha -ceq $recoverySha) { throw 'Farming did not produce a new checkpoint.' }
        Invoke-Stage 'two_day_cold' "$rendered --script res://scripts/dev/test_first_night_cold_resume.gd -- --uf-two-day-cold-resume-only" 90 'UF_TWO_DAY_COLD_RESUME stage=ok'
        if ((Read-Handoff 'berry-farm-replant-witness.json') -cne $farmSha) {
            throw 'Read-only restart rewrote the Day Two checkpoint.'
        }
    }
    Write-Output 'UF_TWO_DAY terminal=true'
} catch {
    Write-Output 'UF_TWO_DAY terminal=false'
    throw 'Native Stage 1 runner stopped.'
} finally {
    $env:APPDATA = $oldAppData
    $env:UF_CI_FIRST_MEAL_PROFILE = $oldGuard
    if ($IncludeDayTwo) { $env:UF_CI_ISOLATED_PROFILE = $oldIsolation }
    Remove-Item -LiteralPath $profile,$scratch -Recurse -Force -ErrorAction SilentlyContinue
}
