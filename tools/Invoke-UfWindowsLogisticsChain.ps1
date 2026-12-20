$ErrorActionPreference = 'Stop'
$privateContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/Unbroken-Frontier'
$publicContext = $env:GITHUB_REPOSITORY -ceq 'Love-DC/CI' -and
    $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REF -ceq 'refs/heads/evidence/uf-logistics-chain' -and
    $env:GITHUB_WORKFLOW_REF -ceq 'Love-DC/CI/.github/workflows/uf-logistics-chain.yml@refs/heads/evidence/uf-logistics-chain'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or
    $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or (-not $privateContext -and -not $publicContext) -or
    $env:UF_EXPECTED_SHA -cnotmatch '^[0-9a-f]{40}$') {
  throw 'Approved hosted Windows context and exact source SHA required.'
}

$source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$project = Join-Path $source 'godot'
Push-Location -LiteralPath $source
try {
  $head = git rev-parse HEAD 2>$null
  if ($LASTEXITCODE -ne 0 -or $head -cne $env:UF_EXPECTED_SHA) { throw 'Checkout SHA mismatch.' }
  $tracked = git status --porcelain --untracked-files=no 2>$null
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'Expected a clean tracked checkout.' }
} finally {
  Pop-Location
}

$scratch = Join-Path $env:RUNNER_TEMP ('uf-logistics-chain-' + [guid]::NewGuid().ToString('N'))
$zip = Join-Path $scratch 'godot.zip'

function Write-Outcome($stage, $passed, $kind, $count) {
  Write-Host "UF_LOGISTICS_CHAIN phase=$stage passed=$passed class=$kind checks=$count"
}

function Invoke-Probe($stage, $prefix, $argsForGodot, $timeout, $marker, $expected) {
  $stdout = Join-Path $scratch "$stage.stdout"
  $stderr = Join-Path $scratch "$stage.stderr"
  try {
    $env:APPDATA = Join-Path $scratch ($prefix + '-' + [guid]::NewGuid().ToString('N'))
    $env:UF_CI_ISOLATED_PROFILE = $env:APPDATA
    New-Item -ItemType Directory -Path $env:APPDATA | Out-Null
    $process = Start-Process -FilePath $godot -WorkingDirectory $project -ArgumentList $argsForGodot -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  } catch {
    Write-Outcome $stage 'false' 'start' 0
    return $false
  }
  if (-not $process.WaitForExit($timeout * 1000)) {
    try { $process.Kill($true); $null = $process.WaitForExit(5000) } catch {}
    Write-Outcome $stage 'false' 'timeout' 0
    return $false
  }
  $process.Refresh()
  if ($process.ExitCode -ne 0) {
    $kind = 'assertion_or_exit'
    if ($process.ExitCode -eq 2) { $kind = 'profile_refused' }
    if (Select-String -LiteralPath $stdout,$stderr -Pattern '^SCRIPT ERROR: Parse Error:' -Quiet) { $kind = 'parse_error' }
    Write-Outcome $stage 'false' $kind 0
    return $false
  }
  if ($marker -and @(Select-String -LiteralPath $stdout -Pattern $marker).Count -ne 1) {
    Write-Outcome $stage 'false' 'marker_mismatch' 0
    return $false
  }
  Write-Outcome $stage 'true' 'ok' $expected
  return $true
}

$priorAppData = $env:APPDATA
$priorProfile = $env:UF_CI_ISOLATED_PROFILE
$setup = 'download'
try {
  New-Item -ItemType Directory -Path $scratch | Out-Null
  Invoke-WebRequest 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile $zip
  $setup = 'archive_hash'
  if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -cne
      '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953') {
    throw 'Official Godot archive hash mismatch.'
  }
  $setup = 'extract'
  Expand-Archive -LiteralPath $zip -DestinationPath $scratch
  $godot = (Get-ChildItem -LiteralPath $scratch -Filter '*_console.exe' -File -Recurse | Select-Object -First 1).FullName
  if (-not $godot) { throw 'Godot console executable missing.' }
  $setup = ''
  if (-not (Invoke-Probe 'import' 'uf-logistics-import' '--headless --editor --path . --import --quit' 180 '' 0)) {
    throw 'Private Godot import failed.'
  }
  $window = '--path . --resolution 900x600 --rendering-method gl_compatibility'
  $dispatch = Invoke-Probe 'dispatch' 'uf-material-dispatch' "$window --script res://scripts/dev/test_material_dispatch_window.gd" 150 '^UF_DISPATCH passed=8 total=8\s*$' 8
  $lifecycle = Invoke-Probe 'lifecycle' 'uf-work-lifecycle' "$window --script res://scripts/dev/test_work_lifecycle_window.gd" 150 '^UF_WORK_LIFECYCLE passed=8 total=8\s*$' 8
  $route = Invoke-Probe 'route' 'uf-route-pass' "$window --script res://scripts/dev/test_route_pass_window.gd" 150 '^UF_ROUTE_PASS passed=4 total=4\s*$' 4
  $blocked = Invoke-Probe 'route_block' 'uf-route-pass' "$window --script res://scripts/dev/test_route_pass_window.gd -- --block" 150 '^UF_ROUTE_PASS passed=4 total=4\s*$' 4
  if (-not ($dispatch -and $lifecycle -and $route -and $blocked)) { throw 'One or more evidence phases failed.' }
} catch {
  if ($setup) { Write-Outcome $setup 'false' 'setup' 0 }
  throw 'UF Windows logistics-chain evidence stopped.'
} finally {
  $env:APPDATA = $priorAppData
  $env:UF_CI_ISOLATED_PROFILE = $priorProfile
  Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
