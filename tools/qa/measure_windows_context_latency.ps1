param(
  [Parameter(Mandatory=$true)][string]$Engine,
  [Parameter(Mandatory=$true)][string]$Source,
  [Parameter(Mandatory=$true)][string]$Scratch
)

$ErrorActionPreference = 'Stop'
$stage = 'boot'
$game = $null
$ok = $false
try {
  Add-Type @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class UFNativeEvidence {
  [StructLayout(LayoutKind.Sequential)]
  public struct Rect { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll", SetLastError=true)]
  public static extern bool PostMessage(IntPtr window, uint msg, UIntPtr wp, IntPtr lp);
  [DllImport("user32.dll", SetLastError=true)]
  public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
  [DllImport("user32.dll", SetLastError=true)]
  public static extern bool GetClientRect(IntPtr window, out Rect rect);
  public static long QpcMicroseconds() {
    long t = Stopwatch.GetTimestamp(), f = Stopwatch.Frequency;
    return (t / f) * 1000000L + ((t % f) * 1000000L) / f;
  }
}
'@
  if (-not [System.Diagnostics.Stopwatch]::IsHighResolution) { throw 'QPC unavailable' }
  $profile = Join-Path $Scratch ('uf-ci-context-latency-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $profile | Out-Null
  $env:APPDATA = $profile
  $env:LOCALAPPDATA = $profile
  $env:UF_CI_CONTEXT_PROFILE = $profile
  $exchange = Join-Path $profile 'Godot/app_userdata/Unbroken Frontier/latency-scratch'
  $stdout = Join-Path $profile 'game.stdout'
  $stderr = Join-Path $profile 'game.stderr'
  $projectArg = '"' + (Join-Path $Source 'godot') + '"'
  $game = Start-Process -FilePath $Engine -ArgumentList @('--audio-driver','Dummy','--rendering-method','gl_compatibility','--resolution','900x600','--path',$projectArg,'--script','res://scripts/dev/perf_probe_windows_context_latency.gd','--','--uf-context-latency') -WorkingDirectory $Source -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr

  function Wait-Read([string]$Name, [int]$Ms, [bool]$Fast = $false) {
    $file = Join-Path $exchange $Name
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($watch.ElapsedMilliseconds -lt $Ms) {
      if ([System.IO.File]::Exists($file)) { return [System.IO.File]::ReadAllText($file) }
      if ($game.HasExited) { throw 'game exited while awaiting a native observation' }
      if ($Fast) { [System.Threading.Thread]::SpinWait(1024) }
      else { [System.Threading.Thread]::Sleep(2) }
    }
    throw 'observation timeout'
  }
  function Split-Numbers([string]$Text, [int]$Expected) {
    if ($Text -cnotmatch '^\d+(?: \d+)*$') { throw 'invalid message' }
    $parts = @($Text.Split(' ') | ForEach-Object { [long]$_ })
    if ($parts.Count -ne $Expected) { throw 'invalid message length' }
    return $parts
  }
  function Measure-Offset([int]$Phase) {
    $null = Wait-Read ("cal-$Phase.ready") 5000
    [long]$lower = [long]::MinValue
    [long]$upper = [long]::MaxValue
    for ($i=0; $i -lt 9; $i++) {
      $file = Join-Path $exchange "cal-$Phase-$i.in"
      $out = "cal-$Phase-$i.out"
      [System.IO.File]::WriteAllText(($file + '.part'), '1')
      [long]$a = [UFNativeEvidence]::QpcMicroseconds()
      [System.IO.File]::Move(($file + '.part'), $file)
      $text = Wait-Read $out 2500 $true
      [long]$b = [UFNativeEvidence]::QpcMicroseconds()
      $g = @(Split-Numbers $text 1)[0]
      $lower = [Math]::Max($lower, $a - $g - 2)
      $upper = [Math]::Min($upper, $b - $g + 2)
    }
    if ($upper -lt $lower -or $upper - $lower -gt 8000) { throw 'QPC alignment uncertain' }
    return @($lower, $upper)
  }

  $stage = 'window'
  $win = @(Split-Numbers (Wait-Read 'window.ready' 70000) 2)
  $hwnd = [IntPtr]::new($win[0])
  [uint32]$observedPid = 0
  $null = [UFNativeEvidence]::GetWindowThreadProcessId($hwnd, [ref]$observedPid)
  $r = New-Object UFNativeEvidence+Rect
  $owned = ($observedPid -eq $game.Id)
  if (-not $owned -and $observedPid -eq $win[1]) {
    # The official console wrapper may spawn the paired GUI executable.
    $process = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=" + $observedPid)
    $expectedImage = $Engine.Replace('_console.exe', '.exe')
    $owned = ($process.ParentProcessId -eq $game.Id -and $process.ExecutablePath -ieq $expectedImage)
  }
  if ($observedPid -ne $win[1] -or -not $owned -or
      -not [UFNativeEvidence]::GetClientRect($hwnd, [ref]$r) -or $r.Right -ne 900 -or $r.Bottom -ne 600) {
    throw 'native client window mismatch'
  }
  $stage = 'calibration_before'
  $before = @(Measure-Offset 0)
  $results = @()
  $fixedX = 0
  $fixedY = 0
  for ($i=0; $i -lt 64; $i++) {
    $stage = 'sample_' + $i
    $sample = @(Split-Numbers (Wait-Read "sample-$i.ready" 6000) 3)
    $x, $y, $condition = $sample
    if ($i -eq 0) { $fixedX=$x; $fixedY=$y }
    $expected = [int]($i -ge 16 -and $i -lt 48)
    if ($x -ne $fixedX -or $y -ne $fixedY -or $condition -ne $expected -or
        $x -lt 220 -or $x -ge 680 -or $y -lt 125 -or $y -ge 460) { throw 'sample point mismatch' }
    # Independent jitter from normal input/paint phase, not synchronized to the
    # world clock or fauna tick. Same deterministic jitter range in both modes.
    [System.Threading.Thread]::Sleep((75 + ((119 * $i) % 380)))
    $point = [IntPtr]::new(($y -shl 16) -bor $x)
    [long]$sentBefore = [UFNativeEvidence]::QpcMicroseconds()
    $down = [UFNativeEvidence]::PostMessage($hwnd, 0x204, [UIntPtr]::new([uint32]2), $point)
    [long]$sentAfter = [UFNativeEvidence]::QpcMicroseconds()
    $up = [UFNativeEvidence]::PostMessage($hwnd, 0x205, [UIntPtr]::Zero, $point)
    if (-not $down -or -not $up -or $sentAfter - $sentBefore -gt 5000) { throw 'native posting failed or too uncertain' }
    $recv, $paint = @(Split-Numbers (Wait-Read "sample-$i.out" 6000) 2)
    if ($recv -gt $paint) { throw 'paint precedes input' }
    $results += [pscustomobject]@{ phase=$condition; a=$sentBefore; b=$sentAfter; recv=$recv; paint=$paint }
  }
  $stage = 'calibration_after'
  $after = @(Measure-Offset 1)
  $done = @(Split-Numbers (Wait-Read 'game.done' 6000) 3)
  if (!$game.WaitForExit(10000) -or $game.ExitCode -ne 0) { throw 'invalid measured run' }
  $stage = 'check_render_and_clock'
  if (@(@(Get-Content -LiteralPath $stdout) + @(Get-Content -LiteralPath $stderr) | Where-Object { $_ -match '^\s*(?:SCRIPT ERROR|ERROR|Parse Error):' }).Count -gt 0) {
    throw 'game reported errors'
  }
  $lower = [Math]::Max([long]$before[0],[long]$after[0])
  $upper = [Math]::Min([long]$before[1],[long]$after[1])
  if ($upper -lt $lower -or $upper - $lower -gt 8000) { throw 'non-overlapping clock calibration' }
  $width = $upper - $lower
  function Quantile($array, [double]$q) {
    $sort = @($array | Sort-Object)
    return [long]($sort[([Math]::Ceiling($sort.Count * $q) - 1)])
  }
  foreach ($phase in 0,1) {
    $rows = @($results | Where-Object { $_.phase -eq $phase })
    if ($rows.Count -ne 32) { throw 'invalid sample count' }
    $minTotal = @()
    $maxTotal = @()
    $receive = @()
    $paintOnly = @()
    $over100 = 0
    $maybeOver100 = 0
    foreach ($row in $rows) {
      [long]$lo = $row.paint + $lower - $row.b
      [long]$hi = $row.paint + $upper - $row.a
      [long]$irq = [long][Math]::Round($row.recv + ($lower + $upper - $row.a - $row.b)/2)
      if ($hi -lt 0 -or $irq -lt -10000) { throw 'clock or post causality mismatch' }
      $minTotal += [Math]::Max([long]0,$lo)
      $maxTotal += $hi
      $receive += [Math]::Max([long]0,$irq)
      $paintOnly += [long]($row.paint - $row.recv)
      if ($lo -ge 100000) { $over100 += 1 }
      if ($hi -ge 100000) { $maybeOver100 += 1 }
    }
    Write-Output ('UF_CONTEXT_LATENCY mode={0} samples={1} align_width_us={2} total_p50_lo_us={3} total_p50_hi_us={4} total_p95_lo_us={5} total_p95_hi_us={6} total_max_lo_us={7} total_max_hi_us={8} receive_p95_mid_us={9} paint_p95_us={10} over100_certain={11} over100_possible={12}' -f
      $phase,$rows.Count,$width,(Quantile $minTotal 0.5),(Quantile $maxTotal 0.5),(Quantile $minTotal 0.95),(Quantile $maxTotal 0.95),(Quantile $minTotal 1.0),(Quantile $maxTotal 1.0),
      (Quantile $receive 0.95),(Quantile $paintOnly 0.95),$over100,$maybeOver100)
  }
  Write-Output ('UF_CONTEXT_LATENCY workload_sim_ms={0} fauna_ticks={1} fauna_slices={2}' -f $done[0],$done[1],$done[2])
  $ok = $true
} catch {
  Write-Output "UF_CONTEXT_LATENCY_TOOL reject=$stage"
  if ($stdout -and (Test-Path -LiteralPath $stdout)) {
    $markers = @(Get-Content -LiteralPath $stdout | Where-Object { $_ -cmatch '^UF_CONTEXT_LATENCY_REJECT stage=(?:[0-4]|1[0-3])$' })
    $markers | Write-Output
  }
} finally {
  if ($null -ne $game -and -not $game.HasExited) {
    try { $game.Kill($true) } catch {}
  }
}
if (-not $ok) { exit 1 }
