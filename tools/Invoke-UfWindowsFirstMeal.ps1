$ErrorActionPreference = 'Stop'
$privateContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/Unbroken-Frontier'
$approvedEvidenceContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/CI' -and
    $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REF -ceq 'refs/heads/evidence/uf-first-meal-four-phases' -and
    $env:GITHUB_WORKFLOW_REF -ceq 'Love-DC/CI/.github/workflows/uf-first-meal-four-phases.yml@refs/heads/evidence/uf-first-meal-four-phases'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or
    $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or (-not $privateContext -and -not $approvedEvidenceContext) -or
    $env:UF_EXPECTED_SHA -cnotmatch '^[0-9a-f]{40}$') {
  throw 'Approved hosted Windows context and exact source SHA required.'
}
$source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
if ($env:UF_VERIFY_INGESTION -notin @('true','false')) { throw 'Expected fixed boolean ingestion mode.' }
Push-Location -LiteralPath $source
try {
  $head = (git rev-parse HEAD)
  if ($LASTEXITCODE -ne 0 -or $head -cne $env:UF_EXPECTED_SHA) { throw 'Checkout SHA mismatch.' }
  $tracked = (git status --porcelain --untracked-files=no)
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'Expected a clean tracked checkout.' }
} finally {
  Pop-Location
}
$env:APPDATA = Join-Path $env:RUNNER_TEMP ('uf-ci-first-meal-' + [guid]::NewGuid().ToString('N'))
$env:UF_CI_FIRST_MEAL_PROFILE = $env:APPDATA
$scratch = Join-Path $env:RUNNER_TEMP ('uf-first-meal-tools-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch,$env:APPDATA | Out-Null
$zip = Join-Path $scratch 'godot.zip'
$project = Join-Path $source 'godot'

function Write-FixedFailure($stage, $kind, $stdout, $stderr) {
  $checkpoint = 'none'
  $rawLogs = @($stdout, $stderr) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) }
  if ($rawLogs.Count -gt 0) {
    if (Select-String -LiteralPath $rawLogs -Pattern '^\[UF_FIRST_MEAL_PASS\] live fresh two-founder map(?:\s|$)' -Quiet) {
      $checkpoint = 'colony'
    } elseif (Select-String -LiteralPath $rawLogs -Pattern '^\[UF_FIRST_MEAL_PASS\] official menu(?:\s|$)' -Quiet) {
      $checkpoint = 'menu'
    }
    if ($kind -eq 'nonzero') {
      if (Select-String -LiteralPath $rawLogs -Pattern '^UF_FIRST_MEAL_(?:COLD_)?REFUSED\s*$' -Quiet) {
        $kind = 'profile_refused'
      } elseif (Select-String -LiteralPath $rawLogs -Pattern '^SCRIPT ERROR: Parse Error:' -Quiet) {
        $kind = 'script_parse'
      } elseif (Select-String -LiteralPath $rawLogs -Pattern '^\[UF_FIRST_MEAL_FAILED\]|^FAIL ' -Quiet) {
        $kind = 'assertion'
      }
    }
  }
  Write-Host "UF_PRIVATE_PROBE stage=$stage class=$kind checkpoint=$checkpoint"
  throw 'UF Windows evidence probe stopped.'
}

function Invoke-PrivateProbe($phase, $stage, $argsForGodot, $timeout, $marker) {
  $stdout = Join-Path $scratch "$stage.stdout"
  $stderr = Join-Path $scratch "$stage.stderr"
  try {
    $process = Start-Process -FilePath $godot -WorkingDirectory $project -ArgumentList $argsForGodot -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  } catch {
    Write-FixedFailure $stage 'start' $null $null
  }
  if (-not $process.WaitForExit($timeout * 1000)) {
    try { $process.Kill($true) } catch { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    Write-FixedFailure $stage 'timeout' $stdout $stderr
  }
  $process.Refresh()
  if ($process.ExitCode -ne 0) { Write-FixedFailure $stage 'nonzero' $stdout $stderr }
  if ($marker -and -not (Select-String -LiteralPath $stdout -Pattern $marker -Quiet)) {
    Write-FixedFailure $stage 'missing_marker' $stdout $stderr
  }
  Write-Host "$phase passed"
}

$setup = 'download'
try {
  Invoke-WebRequest 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile $zip
  # Love-DC/CI uf-windows-evidence.yml pins this exact official archive.
  $setup = 'archive_hash'
  $expected = '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953'
  if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected) {
    throw 'Official Godot editor archive failed SHA-256 verification.'
  }
  $setup = 'extract'
  Expand-Archive -Path $zip -DestinationPath $scratch
  $setup = 'editor'
  $godot = (Get-ChildItem $scratch -Filter '*_console.exe' -File -Recurse | Select-Object -First 1).FullName
  if (-not $godot) { throw 'Godot console executable not found' }
  $setup = ''
  Invoke-PrivateProbe 'import' 'import' '--headless --editor --path . --import --quit' 180 ''
  $rendered = '--path . --resolution 900x600 --rendering-method gl_compatibility'
  Invoke-PrivateProbe 'stocked meal' 'fresh_window' "$rendered --script res://scripts/dev/test_fresh_first_meal.gd -- --uf-first-meal" 660 '^UF_FIRST_MEAL_STOCKED\s*$'
  Invoke-PrivateProbe 'cold Continue' 'cold_window' "$rendered --script res://scripts/dev/test_first_meal_cold_restore.gd -- --uf-first-meal-cold-restore-only" 90 '^UF_FIRST_MEAL_COLD_RESTORE_RESULT passed=7 total=7 failed=0\s*$'
  if ($env:UF_VERIFY_INGESTION -eq 'true') {
    Invoke-PrivateProbe 'cooked meal eaten' 'eat_window' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat" 150 '^UF_FIRST_MEAL_EAT_PASSED\s*$'
    Invoke-PrivateProbe 'cold Continue after eating' 'eat_cold_window' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat-cold" 90 '^UF_FIRST_MEAL_EAT_COLD_PASSED\s*$'
  }
} catch {
  if ($setup) { Write-FixedFailure $setup 'setup' $null $null }
  throw 'UF Windows evidence probe stopped.'
} finally {
  Remove-Item -LiteralPath $env:APPDATA,$scratch -Recurse -Force -ErrorAction SilentlyContinue
}
