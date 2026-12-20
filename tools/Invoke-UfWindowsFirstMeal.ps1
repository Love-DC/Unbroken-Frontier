$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or
    $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_REPOSITORY -cne 'Love-DC/Unbroken-Frontier' -or
    $env:UF_EXPECTED_SHA -cnotmatch '^[0-9a-f]{40}$env:APPDATA = Join-Path $env:RUNNER_TEMP ('uf-ci-first-meal-' + [guid]::NewGuid().ToString('N'))
$env:UF_CI_FIRST_MEAL_PROFILE = $env:APPDATA
$scratch = Join-Path $env:RUNNER_TEMP ('uf-first-meal-tools-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch,$env:APPDATA | Out-Null
$zip = Join-Path $scratch 'godot.zip'
$project = Join-Path $env:GITHUB_WORKSPACE 'godot'

function Invoke-PrivateProbe($phase, $argsForGodot, $timeout, $marker) {
  $stdout = Join-Path $scratch "$phase.stdout"
  $stderr = Join-Path $scratch "$phase.stderr"
  $process = Start-Process -FilePath $godot -WorkingDirectory $project -ArgumentList $argsForGodot -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  if (-not $process.WaitForExit($timeout * 1000)) {
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    throw "$phase timed out"
  }
  $process.Refresh()
  if ($process.ExitCode -ne 0) { throw "$phase failed (exit $($process.ExitCode))" }
  if ($marker -and -not (Select-String -Path $stdout -Pattern $marker -Quiet)) {
    throw "$phase missing required success marker"
  }
  Write-Host "$phase passed"
}

try {
  Invoke-WebRequest 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile $zip
  # Love-DC/CI uf-windows-evidence.yml pins this exact official archive.
  $expected = '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953'
  if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected) {
    throw 'Official Godot editor archive failed SHA-256 verification.'
  }
  Expand-Archive -Path $zip -DestinationPath $scratch
  $godot = (Get-ChildItem $scratch -Filter '*_console.exe' -File -Recurse | Select-Object -First 1).FullName
  if (-not $godot) { throw 'Godot console executable not found' }
  Invoke-PrivateProbe 'import' '--headless --editor --path . --import --quit' 180 ''
  $rendered = '--path . --resolution 900x600 --rendering-method gl_compatibility'
  Invoke-PrivateProbe 'stocked meal' "$rendered --script res://scripts/dev/test_fresh_first_meal.gd -- --uf-first-meal" 660 '^UF_FIRST_MEAL_STOCKED\s*$'
  Invoke-PrivateProbe 'cold Continue' "$rendered --script res://scripts/dev/test_first_meal_cold_restore.gd -- --uf-first-meal-cold-restore-only" 90 '^UF_FIRST_MEAL_COLD_RESTORE_RESULT passed=7 total=7 failed=0\s*$'
  if ($env:UF_VERIFY_INGESTION -eq 'true') {
    Invoke-PrivateProbe 'cooked meal eaten' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat" 150 '^UF_FIRST_MEAL_EAT_PASSED\s*$'
    Invoke-PrivateProbe 'cold Continue after eating' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat-cold" 90 '^UF_FIRST_MEAL_EAT_COLD_PASSED\s*$'
  }
} finally {
  Remove-Item -LiteralPath $env:APPDATA,$scratch -Recurse -Force -ErrorAction SilentlyContinue
}
) {
  throw 'Approved private hosted Windows runner and exact SHA required.'
}
if ($env:UF_VERIFY_INGESTION -notin @('true','false')) { throw 'Expected fixed boolean ingestion mode.' }
Push-Location $env:GITHUB_WORKSPACE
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
$project = Join-Path $env:GITHUB_WORKSPACE 'godot'

function Invoke-PrivateProbe($phase, $argsForGodot, $timeout, $marker) {
  $stdout = Join-Path $scratch "$phase.stdout"
  $stderr = Join-Path $scratch "$phase.stderr"
  $process = Start-Process -FilePath $godot -WorkingDirectory $project -ArgumentList $argsForGodot -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  if (-not $process.WaitForExit($timeout * 1000)) {
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    throw "$phase timed out"
  }
  $process.Refresh()
  if ($process.ExitCode -ne 0) { throw "$phase failed (exit $($process.ExitCode))" }
  if ($marker -and -not (Select-String -Path $stdout -Pattern $marker -Quiet)) {
    throw "$phase missing required success marker"
  }
  Write-Host "$phase passed"
}

try {
  Invoke-WebRequest 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile $zip
  Expand-Archive -Path $zip -DestinationPath $scratch
  $godot = (Get-ChildItem $scratch -Filter '*_console.exe' -File -Recurse | Select-Object -First 1).FullName
  if (-not $godot) { throw 'Godot console executable not found' }
  Invoke-PrivateProbe 'import' '--headless --editor --path . --import --quit' 180 ''
  $rendered = '--path . --resolution 900x600 --rendering-method gl_compatibility'
  Invoke-PrivateProbe 'stocked meal' "$rendered --script res://scripts/dev/test_fresh_first_meal.gd -- --uf-first-meal" 660 '^UF_FIRST_MEAL_STOCKED\s*$'
  Invoke-PrivateProbe 'cold Continue' "$rendered --script res://scripts/dev/test_first_meal_cold_restore.gd -- --uf-first-meal-cold-restore-only" 90 '^UF_FIRST_MEAL_COLD_RESTORE_RESULT passed=7 total=7 failed=0\s*$'
  if ($env:UF_VERIFY_INGESTION -eq 'true') {
    Invoke-PrivateProbe 'cooked meal eaten' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat" 150 '^UF_FIRST_MEAL_EAT_PASSED\s*$'
    Invoke-PrivateProbe 'cold Continue after eating' "$rendered --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat-cold" 90 '^UF_FIRST_MEAL_EAT_COLD_PASSED\s*$'
  }
} finally {
  Remove-Item -LiteralPath $env:APPDATA,$scratch -Recurse -Force -ErrorAction SilentlyContinue
}
