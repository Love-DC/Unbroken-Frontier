$ErrorActionPreference = 'Stop'
# Fixed private first-night witness. No caller-supplied executable, path or test.
$stage = 'guard'
$kind = 'refused'
$work = $null
$profileDir = $null
$oldAppData = $env:APPDATA
$oldIsolation = $env:UF_CI_ISOLATED_PROFILE

function Write-FixedBedDetail($stdout, $stderr) {
  if ($stage -cne 'bed_window') { return }
  $logs = @(@($stdout, $stderr) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
  if ($logs.Count -eq 0) { return }
  $reason = 'unknown'
  if (Select-String -LiteralPath $logs -Pattern '^UF_BED_ACTION_REFUSED:' -Quiet -ErrorAction SilentlyContinue) {
    $reason = 'profile_refused'
  } elseif (Select-String -LiteralPath $logs -Pattern '^SCRIPT ERROR: Parse Error:' -Quiet -ErrorAction SilentlyContinue) {
    $reason = 'script_parse'
  }
  $matchesInFixture = @(Select-String -LiteralPath $stdout -Pattern '^\[(PASS|FAIL)\] ' -ErrorAction SilentlyContinue)
  $passed = 0
  $firstFailed = 0
  $total = 0
  foreach ($hit in $matchesInFixture | Select-Object -First 24) {
    $total++
    if ($hit.Matches[0].Groups[1].Value -ceq 'PASS') {
      $passed++
    } elseif ($firstFailed -eq 0) {
      $firstFailed = $total
    }
  }
  if ($reason -ceq 'unknown' -and $firstFailed -gt 0) { $reason = 'assertion' }
  if ($reason -ceq 'unknown' -and $total -gt 0 -and $total -lt 23) { $reason = 'incomplete' }
  Write-Host "UF_PRIVATE_BED_DETAIL reason=$reason passed=$passed total=$total first_failed=$firstFailed"
  if ($reason -ceq 'script_parse') {
    # Report a source line only from the fixed private fixture, not any
    # compiler text or arbitrary dependency file path.
    $fixtureLine = @(Select-String -LiteralPath $logs -Pattern '^\s+at: GDScript::reload \(res://scripts/dev/test_chosen_bed_rest\.gd:([1-9][0-9]{0,2})\)\s*$' -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($fixtureLine.Count -eq 1) {
      $line = [int]$fixtureLine[0].Matches[0].Groups[1].Value
      if ($line -ge 1 -and $line -le 300) { Write-Host "UF_PRIVATE_BED_PARSE fixture_line=$line" }
    }
  }
}

function Invoke-BedPhase($arguments, $seconds, $marker) {
  $stdout = Join-Path $work "$stage.stdout"
  $stderr = Join-Path $work "$stage.stderr"
  $script:kind = 'start'
  $process = Start-Process -FilePath $editor -WorkingDirectory $project -ArgumentList $arguments -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  $script:kind = 'timeout'
  if (-not $process.WaitForExit($seconds * 1000)) {
    try { $process.Kill($true) } catch { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    Write-FixedBedDetail $stdout $stderr
    throw 'phase timeout'
  }
  $process.Refresh()
  $script:kind = 'nonzero'
  if ($process.ExitCode -ne 0) {
    Write-FixedBedDetail $stdout $stderr
    throw 'phase failed'
  }
  $script:kind = 'missing_marker'
  if ($marker -and -not (Select-String -LiteralPath $stdout -Pattern $marker -Quiet)) {
    Write-FixedBedDetail $stdout $stderr
    throw 'missing marker'
  }
}

try {
  $privateContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/Unbroken-Frontier'
  $approvedEvidenceContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/CI' -and
      $env:GITHUB_EVENT_NAME -ceq 'push' -and
      $env:GITHUB_REF -ceq 'refs/heads/evidence/uf-first-night-bed' -and
      $env:GITHUB_WORKFLOW_REF -ceq 'Love-DC/CI/.github/workflows/uf-first-night-bed.yml@refs/heads/evidence/uf-first-night-bed'
  if (-not $IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or
      $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or (-not $privateContext -and -not $approvedEvidenceContext) -or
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
  $work = Join-Path $env:RUNNER_TEMP ('uf-bed-tools-' + [guid]::NewGuid().ToString('N'))
  $profileDir = Join-Path $env:RUNNER_TEMP ('uf-bed-order-' + [guid]::NewGuid().ToString('N'))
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
  Invoke-BedPhase '--headless --editor --path . --import --quit' 180 ''
  $stage = 'bed_window'
  Invoke-BedPhase '--path . --rendering-method gl_compatibility --resolution 900x600 --fixed-fps 60 --script res://scripts/dev/test_chosen_bed_rest.gd -- --uf-bed-order-sleep-wake' 150 '^BED_ACTION result 23/23\s*$'
  Write-Host 'UF_PRIVATE_BED result=passed checks=23'
} catch {
  # The phase and class values are fixed by this runner. Never replay the
  # child logs, original exception, checkout/profile paths, or a save.
  Write-Host "UF_PRIVATE_BED result=failed stage=$stage class=$kind"
  throw 'UF first-night witness did not complete.'
} finally {
  $env:APPDATA = $oldAppData
  $env:UF_CI_ISOLATED_PROFILE = $oldIsolation
  foreach ($path in @($profileDir, $work)) {
    if ($path -and (Test-Path -LiteralPath $path -PathType Container)) {
      Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}
