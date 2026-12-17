[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Source,
  [Parameter(Mandatory)][string]$Work,
  [Parameter(Mandatory)][string]$Engine
)

$ErrorActionPreference = 'Stop'
$project = Join-Path $Source 'godot'
$lock = @{
  'godot/scripts/dev/colony_exploration.gd' = '4543ce8d7a5d8009844e289db921b81351d0d7b2'
  'godot/scripts/dev/test_emergency_berry_far_side.gd' = 'c781881937ff6cbacce535282ee71af2582afff8'
  'godot/scripts/dev/test_bed_incumbent.gd' = '82ec291265c7dc3bfaa721a1b4527893197d057d'
  'godot/scripts/dev/test_fog_sample_equivalence.gd' = '0c6bf34a50772f9141f97fafaafa3751382511e5'
  'godot/scripts/dev/test_load_slot_transaction.gd' = '20e611adb7922f1aba5272569092016c2bce1ba8'
  'godot/scripts/dev/finite_test_profile_guard.gd' = '5615bcd3a54f488abd37a08564e5e0f87c0e876a'
  'godot/scripts/world/chunk_streamer.gd' = '9440164732e20787a13edfc880eaf5c252f367df'
  'godot/scripts/world/fog_controller.gd' = '482ed7692c55b929ee4fab3f09420d5783310d7c'
  'godot/scripts/world/test_fog_module.gd' = 'edc104b5fdb88277ffa8ba47e06a0380ef910494'
  'tools/build-windows.ps1' = '50b13fb026c96c9cae218a53ce947bdffd0f8aa7'
}
foreach ($entry in $lock.GetEnumerator()) {
  $actual = & git -C $Source hash-object -- $entry.Key 2>$null
  if ($LASTEXITCODE -ne 0 -or $actual -cne $entry.Value) { throw 'UF_SEMANTIC_LOCK_CI result=failed' }
}
$tests = @(
  @{id='01'; prefix='uf-emergency-berry-far-side.'; fps='30'; script='res://scripts/dev/test_emergency_berry_far_side.gd'; marker='UF_EMERGENCY_BERRY_FAR_SIDE mode=open passed=9 total=9'; count=9; extra=@('--uf-emergency-berry-far-side', 'open')}
  @{id='02'; prefix='uf-emergency-berry-far-side.'; fps='30'; script='res://scripts/dev/test_emergency_berry_far_side.gd'; marker='UF_EMERGENCY_BERRY_FAR_SIDE mode=sealed passed=10 total=10'; count=10; extra=@('--uf-emergency-berry-far-side', 'sealed')}
  @{id='03'; prefix='uf-emergency-berry-far-side.'; fps='30'; script='res://scripts/dev/test_emergency_berry_far_side.gd'; marker='UF_EMERGENCY_BERRY_FAR_SIDE mode=reserved passed=10 total=10'; count=10; extra=@('--uf-emergency-berry-far-side', 'reserved')}
  @{id='04'; prefix='uf-bed-incumbent.'; fps='30'; script='res://scripts/dev/test_bed_incumbent.gd'; marker='UF_BED_INCUMBENT mode=leave passed=14 total=14'; count=14; extra=@('--uf-bed-incumbent', 'leave')}
  @{id='05'; prefix='uf-bed-incumbent.'; fps='30'; script='res://scripts/dev/test_bed_incumbent.gd'; marker='UF_BED_INCUMBENT mode=death passed=14 total=14'; count=14; extra=@('--uf-bed-incumbent', 'death')}
  @{id='06'; prefix='uf-fog-semantic.'; fps='60'; script='res://scripts/dev/test_fog_sample_equivalence.gd'; marker='Fog sample equivalence: 11/11'; count=11; extra=@('--uf-fog-sample-eq')}
  @{id='07'; prefix='uf-fog-semantic.'; fps='60'; script='res://scripts/world/test_fog_module.gd'; marker='Fog module: 45/45'; count=45; extra=@()}
  @{id='08'; prefix='uf-load-rollback-test.'; fps='60'; script='res://scripts/dev/test_load_slot_transaction.gd'; marker='Load-slot transaction: 14/14'; count=14; extra=@()}
)
$failed = $false
foreach ($test in $tests) {
  $profile = Join-Path $Work ($test.prefix + [Guid]::NewGuid().ToString('N'))
  $local = Join-Path $Work ('local-' + [Guid]::NewGuid().ToString('N'))
  $process = $null
  try {
    New-Item -ItemType Directory -Path $profile, $local *> $null
    foreach ($leaf in @($profile, $local)) {
      $cursor = Get-Item -LiteralPath $leaf
      while ($null -ne $cursor) {
        if ($cursor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw 'profile ancestry refused' }
        $cursor = $cursor.Parent
      }
    }
    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Engine
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.Environment['APPDATA'] = $profile
    $start.Environment['LOCALAPPDATA'] = $local
    $start.Environment['UF_CI_SEMANTIC_PROFILE'] = $profile
    $null = $start.Environment.Remove('XDG_DATA_HOME')
    $args = @('--headless', '--fixed-fps', $test.fps, '--path', $project, '--script', $test.script)
    if ($test.extra.Count -gt 0) { $args += @('--') + @($test.extra) }
    foreach ($arg in $args) { $start.ArgumentList.Add($arg) }
    $process = [System.Diagnostics.Process]::Start($start)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(65000)) {
      try { $process.Kill($true) } catch {}
      throw 'timed out'
    }
    $out = $stdout.GetAwaiter().GetResult()
    $err = $stderr.GetAwaiter().GetResult()
    $prefix = if ($test.id -in @('01', '02', '03')) { 'UF_EMERGENCY_BERRY_FAR_SIDE ' }
      elseif ($test.id -in @('04', '05')) { 'UF_BED_INCUMBENT ' }
      elseif ($test.id -ceq '06') { 'Fog sample equivalence:' }
      elseif ($test.id -ceq '07') { 'Fog module:' }
      else { 'Load-slot transaction:' }
    $markers = @($out -split '\r?\n' | Where-Object { $_.StartsWith($prefix) })
    if ($process.ExitCode -ne 0 -or $markers.Count -ne 1 -or $markers[0] -cne $test.marker -or
        ($out + "`n" + $err) -match '(?m)^\s*(SCRIPT ERROR|Parse Error):') {
      throw 'focused check failed'
    }
    Write-Output ("UF_SEMANTIC_CI phase={0} result=passed checks={1}" -f $test.id, $test.count)
  } catch {
    $failed = $true
    Write-Output ("UF_SEMANTIC_CI phase={0} result=failed" -f $test.id)
  } finally {
    if ($null -ne $process) { $process.Dispose() }
  }
}
if ($failed) { Write-Output 'UF_SEMANTIC_CI result=failed' }
else { Write-Output 'UF_SEMANTIC_CI result=passed' }
