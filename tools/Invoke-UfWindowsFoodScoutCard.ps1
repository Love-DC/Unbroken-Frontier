$ErrorActionPreference = 'Stop'
# Fixed private food-scout-card hint witness. No caller-supplied executable, path or test.
$stage = 'guard'
$kind = 'refused'
$work = $null
$profileDir = $null
$oldAppData = $env:APPDATA
$oldIsolation = $env:UF_CI_ISOLATED_PROFILE

function Invoke-FoodScoutPhase($arguments, $seconds, $marker) {
  $stdout = Join-Path $work "$stage.stdout"
  $stderr = Join-Path $work "$stage.stderr"
  $script:kind = 'start'
  $process = Start-Process -FilePath $editor -WorkingDirectory $project -ArgumentList $arguments -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  $script:kind = 'timeout'
  if (-not $process.WaitForExit($seconds * 1000)) {
    try { $process.Kill($true) } catch { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    throw 'phase timeout'
  }
  $process.Refresh()
  $script:kind = 'nonzero'
  if ($process.ExitCode -ne 0) { throw 'phase failed' }
  $script:kind = 'missing_marker'
  if ($marker -and @(Get-Content -LiteralPath $stdout | Where-Object { $_ -ceq $marker }).Count -ne 1) {
    throw 'missing marker'
  }
}

try {
  $publicEvidence = $env:GITHUB_REPOSITORY -ceq 'Love-DC/CI' -and
    $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REF -ceq 'refs/heads/evidence/uf-food-scout-card' -and
    $env:GITHUB_WORKFLOW_REF -ceq 'Love-DC/CI/.github/workflows/uf-food-scout-card.yml@refs/heads/evidence/uf-food-scout-card'
  if (-not $IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or
      $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or ($env:GITHUB_REPOSITORY -cne 'Love-DC/Unbroken-Frontier' -and -not $publicEvidence) -or
      $env:UF_EXPECTED_SHA -cnotmatch '^[0-9a-f]{40}$' -or -not [IO.Path]::IsPathFullyQualified($env:RUNNER_TEMP)) {
    throw 'refused'
  }
  $source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
  $head = git -C $source rev-parse HEAD 2>$null
  if ($LASTEXITCODE -ne 0 -or $head -cne $env:UF_EXPECTED_SHA) { throw 'refused' }
  $tracked = git -C $source status --porcelain --untracked-files=no 2>$null
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'refused' }
  $project = Join-Path $source 'godot'
  $stage = 'profile'
  $kind = 'setup'
  $work = Join-Path $env:RUNNER_TEMP ('uf-food-scout-tools-' + [guid]::NewGuid().ToString('N'))
  $profileDir = Join-Path $env:RUNNER_TEMP ('uf-food-scout-card-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $work,$profileDir | Out-Null
  $env:APPDATA = $profileDir
  $env:UF_CI_ISOLATED_PROFILE = $profileDir
  $archive = Join-Path $work 'godot.zip'
  $stage = 'download'
  Invoke-WebRequest 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile $archive -TimeoutSec 60
  $stage = 'archive_hash'
  # Exact published Windows editor archive pinned by existing UF evidence.
  if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -cne '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953') {
    throw 'archive mismatch'
  }
  $stage = 'editor'
  Expand-Archive -LiteralPath $archive -DestinationPath $work
  $editor = (Get-ChildItem -LiteralPath $work -Filter '*_console.exe' -File -Recurse | Select-Object -First 1).FullName
  if (-not $editor) { throw 'missing editor' }
  $stage = 'import'
  Invoke-FoodScoutPhase '--headless --editor --path . --import --quit' 180 ''
  $stage = 'food_scout_card_window'
  Invoke-FoodScoutPhase '--path . --rendering-method gl_compatibility --resolution 900x600 --fixed-fps 60 --script res://scripts/dev/test_food_threshold_card.gd -- --uf-food-scout-card' 150 'UF_FOOD_SCOUT_CARD passed=4 total=4'
  Write-Host 'UF_PRIVATE_FOOD_SCOUT_CARD result=passed checks=4'
} catch {
  # The phase and class values are fixed by this runner. Never replay the
  # child logs, original exception, checkout/profile paths, or a save.
  Write-Host "UF_PRIVATE_FOOD_SCOUT_CARD result=failed stage=$stage class=$kind"
  throw 'UF food-scout-card ordinary-rest witness did not complete.'
} finally {
  $env:APPDATA = $oldAppData
  $env:UF_CI_ISOLATED_PROFILE = $oldIsolation
  foreach ($path in @($profileDir, $work)) {
    if ($path -and (Test-Path -LiteralPath $path -PathType Container)) {
      Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}
