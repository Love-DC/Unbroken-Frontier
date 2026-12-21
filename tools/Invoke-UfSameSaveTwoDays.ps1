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
if ($IncludeDayTwo -and (-not $IncludeFirstNight -or
        ($env:GITHUB_ACTIONS -eq 'true' -and (-not $publicEvidence -or -not $IncludePreventiveReserve)))) {
    throw 'Day Two requires a private Windows session or the fixed preventive-only evidence context.'
}
if ($publicEvidence) {
    if (-not $IncludeFirstNight -or -not $env:RUNNER_TEMP -or
        $GodotArchive -cne (Join-Path $env:RUNNER_TEMP 'uf-stage-one-godot.zip')) {
        throw 'Public evidence requires the fixed archive and First Night.'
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
$preventiveSiteObserved = $true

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

function Write-FirstNightDiagnostic([string]$Reason, [string]$LogPath) {
    # Match only known invariant labels and emit no text from the probe.
    $labels = @(
        'exact earlier phase saved this pantry after eating',
        'formal menu opens',
        'formal menu button ColoniesButton',
        'formal menu button Load_colony_1',
        'normal Continue enters the earlier session',
        'same real pantry and its exact starting stock survive Continue',
        'two original living founders',
        'original founder can be addressed',
        'visible legal bed footprint on the older save',
        'existing Architect bed entry',
        'actual pointer places a bed blueprint',
        'new blueprint starts with a real unsupplied wood bill',
        'normal speed and pause controls',
        'player 3x only during actual chopping, hauling and construction',
        'real timber delivery builds the exact bed',
        'actual founder card in the HUD',
        'real pointer selects the resting founder',
        'pointer offers this completed bed to this founder',
        'founder walks normally and sleeps on the newly built bed',
        'real resting in the built bed restores energy',
        'ordinary simulation wakes the same founder at the true threshold',
        'real F5 writes the same slot after natural wake'
    )
    Write-Output "UF_FIRST_NIGHT_DIAG $Reason"
    if (-not (Test-Path -LiteralPath $LogPath)) {
        Write-Output "UF_FIRST_NIGHT_LAST_PASS 0"
        return
    }
    $logLines = @(Get-Content -LiteralPath $LogPath -ErrorAction SilentlyContinue)
    $last = 0
    foreach ($label in $labels) {
        $expectedLine = '[UF_FIRST_MEAL_PASS] ' + $label
        if (@($logLines | Where-Object { $_.TrimEnd() -ceq $expectedLine }).Count -ne 1) { break }
        $last++
    }
    Write-Output "UF_FIRST_NIGHT_LAST_PASS $last"
}

function Write-EatenDiagnostic([string]$Reason, [string]$ErrorLog) {
    # The probe's checks fail fast and log only failures; infer the number
    # preceding the first failed check only from a unique literal match.
    $labels = @(
        'exact checkpoint pantry count on disk',
        'formal menu opens',
        'normal menu button ColoniesButton',
        'normal menu button Load_colony_1',
        'formal Continue opens the same save',
        'restored exact pantry and stove, no checkpoint rewrite',
        'an empty-handed living resident exists in the actual save',
        'pointer selected the actual resident',
        'right-click menu exposes eating from the exact pantry',
        'real context menu row has a hit area',
        'real pointer click assigned this pantry to this resident',
        'same resident consumed exactly one cooked meal and released the reservation',
        'actual F5 saved the exact consumed count'
    )
    Write-Output "UF_FIRST_MEAL_DIAG $Reason"
    if (-not (Test-Path -LiteralPath $ErrorLog)) { return }
    $logLines = @(Get-Content -LiteralPath $ErrorLog -ErrorAction SilentlyContinue)
    $hits = @(
        for ($i = 0; $i -lt $labels.Count; $i++) {
            $known = 'FAIL ' + $labels[$i]
            foreach ($line in $logLines) {
                if ($line -ceq $known) { $i }
            }
        }
    )
    if ($hits.Count -eq 1) { Write-Output ('UF_FIRST_MEAL_LAST_PASS {0}' -f $hits[0]) }
}

function Write-FirstNightDirectDiagnostic([string]$OutLog, [string]$ErrorLog) {
    # Accept one literal per phase from its designated stream; never mirror
    # lines, partial matches, path data, or general engine diagnostics.
    $outLines = @(Get-Content -LiteralPath $OutLog -ErrorAction SilentlyContinue)
    $errLines = @(Get-Content -LiteralPath $ErrorLog -ErrorAction SilentlyContinue)
    foreach ($phase in 1..20) {
        $pass = 'UF_FIRST_NIGHT_DIAG phase={0} result=pass' -f $phase
        $failed = 'UF_FIRST_NIGHT_DIAG phase={0} result=assertion' -f $phase
        $passCount = @($outLines | Where-Object { $_ -ceq $pass }).Count
        $failCount = @($outLines | Where-Object { $_ -ceq $failed }).Count
        if ($passCount -eq 1 -and $failCount -eq 0) { Write-Output $pass }
        if ($passCount -eq 0 -and $failCount -eq 1) { Write-Output $failed }
    }
    foreach ($stage in 1..3) {
        $matchesForStage = @(
            foreach ($flags in 0..127) {
                $known = 'UF_FIRST_NIGHT_ARCH stage={0} flags={1}' -f $stage, $flags
                foreach ($line in $outLines) {
                    if ($line -ceq $known) { $known }
                }
            }
        )
        if ($matchesForStage.Count -eq 1) { Write-Output $matchesForStage[0] }
    }
    $guard = 'UF_FIRST_NIGHT_DIAG phase=0 result=refused'
    $witness = 'UF_FIRST_NIGHT_DIAG phase=0 result=invalid_witness'
    $writeFailed = 'UF_FIRST_NIGHT_DIAG phase=21 result=write_failed'
    $guardCount = @($errLines | Where-Object { $_ -ceq $guard }).Count
    $witnessCount = @($errLines | Where-Object { $_ -ceq $witness }).Count
    if ($guardCount -eq 1 -and $witnessCount -eq 0) { Write-Output $guard }
    if ($guardCount -eq 0 -and $witnessCount -eq 1) { Write-Output $witness }
    if (@($errLines | Where-Object { $_ -ceq $writeFailed }).Count -eq 1) { Write-Output $writeFailed }
}

function Write-PreventiveReserveDiagnostic([string]$Reason, [string]$OutLog) {
    Write-Output "UF_PREVENTIVE_RESERVE_DIAG $Reason"
    $labels = @(
        'accept only the actual first-night checkpoint',
        'normal Continue enters the exact first-night slot',
        'same original pantry, bed, resident and checkpoint',
        'player finds a naturally ripe visible berry site for the reserve',
        'existing or player-marked growing zone exposes harvest-to-carry',
        'newly harvested berry cargo exists while pantry stock is unchanged',
        'manual deposit dispatches a real walk rather than immediately crediting the pantry',
        'same original pantry receives the exact new berry cargo on arrival',
        'real F5 writes exact recovered berries into the original slot and pantry',
        'write private witness for clean Continue'
    )
    $lines = @(Get-Content -LiteralPath $OutLog -ErrorAction SilentlyContinue)
    $causes = @(
        foreach ($cause in @('pointer','no_site','move_no_candidate','move_no_dispatch','move_not_arrived','actor','pantry_changed')) {
            $known = 'UF_PREVENTIVE_DIAG phase=4 result={0}' -f $cause
            foreach ($line in $lines) {
                if ($line -ceq $known) { $known }
            }
        }
    )
    if ($causes.Count -eq 1) { Write-Output $causes[0] }
    $depositCauses = @(
        foreach ($cause in @('deposit_target','deposit_offer')) {
            $known = 'UF_PREVENTIVE_DIAG phase=7 result={0}' -f $cause
            foreach ($line in $lines) {
                if ($line -ceq $known) { $known }
            }
        }
    )
    if ($depositCauses.Count -eq 1) { Write-Output $depositCauses[0] }
    for ($i = 0; $i -lt $labels.Count; $i++) {
        $pass = 'NAMED_BERRY_RESCUE PASS ' + $labels[$i]
        $failed = 'NAMED_BERRY_RESCUE FAIL ' + $labels[$i]
        $passCount = @($lines | Where-Object { $_ -ceq $pass }).Count
        $failCount = @($lines | Where-Object { $_ -ceq $failed }).Count
        if ($passCount -eq 1 -and $failCount -eq 0) {
            Write-Output ('UF_PREVENTIVE_RESERVE_ASSERT phase={0} result=pass' -f ($i + 1))
        }
        if ($passCount -eq 0 -and $failCount -eq 1) {
            Write-Output ('UF_PREVENTIVE_RESERVE_ASSERT phase={0} result=assertion' -f ($i + 1))
        }
    }
}

function Invoke-Stage([string]$Id, [string]$Arguments, [int]$Seconds, [string]$Marker) {
    $stdout = Join-Path $scratch "$Id.out"
    $stderr = Join-Path $scratch "$Id.err"
    $reason = 'launch_failed'
    try {
        $start = @{
            FilePath = $godot; WorkingDirectory = $project; ArgumentList = $Arguments
            RedirectStandardOutput = $stdout; RedirectStandardError = $stderr; PassThru = $true
        }
        $p = Start-Process @start
        if (-not $p.WaitForExit($Seconds * 1000)) {
            try { $p.Kill($true) } catch { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            $reason = 'timeout'
            throw 'timeout'
        }
        $p.Refresh()
        $reason = switch ($p.ExitCode) {
            0 { 'missing_marker' }
            1 { 'probe_failed' }
            2 { 'refused' }
            default { 'other_exit' }
        }
        if ($Id -ceq 'preventive_reserve' -and $p.ExitCode -eq 4) {
            $phaseLines = @(Get-Content -LiteralPath $stdout)
            if (@($phaseLines | Where-Object { $_ -ceq 'UF_PREVENTIVE_RESERVE_NO_SITE_OBSERVED' }).Count -eq 1 -and
                @($phaseLines | Where-Object { $_ -ceq $Marker }).Count -eq 0) {
                $script:preventiveSiteObserved = $false
                return
            }
        }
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
        if ($Id -ceq 'first_night') {
            Write-FirstNightDiagnostic $reason $stdout
            Write-FirstNightDirectDiagnostic $stdout $stderr
        }
        if ($Id -ceq 'eaten') { Write-EatenDiagnostic $reason $stderr }
        if ($Id -ceq 'preventive_reserve') { Write-PreventiveReserveDiagnostic $reason $stdout }
        if ($Id -ceq 'farm_replant' -and (Test-Path -LiteralPath $stdout -PathType Leaf)) {
            $farmLines = @(Get-Content -LiteralPath $stdout -ErrorAction SilentlyContinue)
            $fixed = @(
                foreach ($line in $farmLines) {
                    if ($line -cmatch '\A(?:UF_FARM_REPLANT_DIAG stage=(?:guard|continue|pantry|select_resident|first_plot|seed_order|seed_delivery|mature|harvest_order|harvest|second_plot_order|replant|save) last_pass=[0-6])\z') { $line }
                }
            )
            if ($fixed.Count -eq 1) { Write-Output $fixed[0] }
        }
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
        if (-not $preventiveSiteObserved) {
            if ((Read-Handoff 'first-night-bed-witness.json') -cne $bedSha -or
                (Test-Path -LiteralPath (Join-Path $app 'berry-recovery-witness.json'))) {
                throw 'No-site observation changed the save or fabricated a witness.'
            }
            Write-Output 'UF_TWO_DAY preventive_reserve=no_site_observed'
            Write-Output 'UF_TWO_DAY terminal=no_site_observed'
            exit 4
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
