[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$Godot,
  [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedSha
)
$ErrorActionPreference = 'Stop'
$stage = 'preflight'
$work = $null
$oldAppData = $env:APPDATA
$oldProfile = $env:UF_CI_ISOLATED_PROFILE

function Invoke-InputProbe([string]$Phase, [string]$Profile, [string]$Options,
    [int]$LimitMs, [string]$Marker) {
  $stdout = Join-Path $work "$Phase.stdout"
  $stderr = Join-Path $work "$Phase.stderr"
  $env:APPDATA = $Profile
  $env:UF_CI_ISOLATED_PROFILE = $Profile
  $child = Start-Process -FilePath $engine -WorkingDirectory $project -ArgumentList $Options -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
  if (-not $child.WaitForExit($LimitMs)) {
    try { $child.Kill($true); $null = $child.WaitForExit(5000) } catch {}
    throw 'probe timeout'
  }
  $child.Refresh()
  if ($child.ExitCode -ne 0) { throw 'nonzero probe exit' }
  if ($Marker -and @(Get-Content -LiteralPath $stdout | Where-Object { $_ -ceq $Marker }).Count -ne 1) {
    throw 'missing exact marker'
  }
}

try {
  if (-not $IsWindows) { throw 'Windows required' }
  $source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
  $project = Join-Path $source 'godot'
  $engine = (Resolve-Path -LiteralPath $Godot).Path
  if ((Split-Path -Leaf $engine) -cnotmatch '_console\.exe$') { throw 'console engine required' }
  $actualSha = (& git -C $source rev-parse HEAD 2>$null | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or $actualSha -cne $ExpectedSha) { throw 'wrong head' }
  $dirty = @(& git -C $source status --porcelain --untracked-files=no 2>$null)
  if ($LASTEXITCODE -ne 0 -or $dirty.Count -ne 0) { throw 'tracked checkout not clean' }
  $version = (& $engine --version 2>$null | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or $version -cnotmatch '^4\.7\.2\.stable(?:\.|$)') { throw 'unexpected version' }

  $stage = 'profile'
  $work = Join-Path ([IO.Path]::GetTempPath()) ('uf-research-guide-input-' + [guid]::NewGuid().ToString('N'))
  $importProfile = Join-Path $work 'import'
  $windowProfile = Join-Path $work ('uf-architect-rmb-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $importProfile,$windowProfile | Out-Null

  $stage = 'import'
  Invoke-InputProbe 'import' $importProfile '--headless --editor --path . --import --quit' 180000 ''
  $stage = 'window'
  Invoke-InputProbe 'window' $windowProfile '--path . --resolution 900x600 --rendering-method gl_compatibility --language zh_CN --script res://scripts/dev/test_architect_rmb_back.gd -- --research-guide-rmb' 150000 'UF_ARCH_BACK passed=17 total=17'
  Write-Output 'UF_RESEARCH_GUIDE_INPUT result=passed checks=17'
} catch {
  Write-Output ('UF_RESEARCH_GUIDE_INPUT result=failed stage=' + $stage)
  exit 1
} finally {
  $env:APPDATA = $oldAppData
  $env:UF_CI_ISOLATED_PROFILE = $oldProfile
  if ($null -ne $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
