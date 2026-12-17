# Requires PowerShell 7 and a source project already imported by Godot.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Godot,
    [string] $Project = (Join-Path $PSScriptRoot '../godot'),
    [ValidateRange(15, 600)] [int] $TimeoutSeconds = 120
)
$ErrorActionPreference = 'Stop'
$engine = (Get-Item -LiteralPath $Godot -ErrorAction Stop).FullName
$projectDir = (Get-Item -LiteralPath $Project -ErrorAction Stop).FullName
$temp = [System.IO.Path]::GetTempPath()
$profile = Join-Path $temp ('uf-ci-plank-' + [System.Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $profile
try {
    $local = Join-Path $profile 'local'
    $null = New-Item -ItemType Directory -Path $local
    foreach ($phase in @('prepare', 'verify')) {
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $engine
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($arg in @('--headless', '--path', $projectDir, '--fixed-fps', '60',
                '--script', 'res://scripts/dev/test_plank_restart_ci.gd', '--', $phase)) {
            $start.ArgumentList.Add($arg)
        }
        $start.Environment['UF_CI_PLANK_PROFILE'] = $profile
        if ($IsWindows) {
            $start.Environment['APPDATA'] = $profile
            $start.Environment['LOCALAPPDATA'] = $local
        } else {
            $start.Environment['XDG_DATA_HOME'] = $profile
            $start.Environment['XDG_CONFIG_HOME'] = $local
            $start.Environment['XDG_CACHE_HOME'] = $local
        }
        $process = [System.Diagnostics.Process]::Start($start)
        try {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
                $process.Kill($true)
                $process.WaitForExit()
                throw "UF_PLANK_CI phase=$phase timeout"
            }
            $out = $stdout.GetAwaiter().GetResult()
            $err = $stderr.GetAwaiter().GetResult()
            $needed = if ($phase -ceq 'prepare') { 9 } else { 7 }
            $signal = "UF_PLANK_CI phase=$phase passed=$needed total=$needed"
            $lines = @($out -split '\r?\n' | Where-Object { $_ -cmatch '^UF_PLANK_CI phase=' })
            if ($process.ExitCode -ne 0 -or $lines.Count -ne 1 -or $lines[0] -cne $signal -or
                ($out + "`n" + $err) -match '(?m)^\s*(SCRIPT ERROR|ERROR|Parse Error):') {
                throw "UF_PLANK_CI phase=$phase failed (engine exit $($process.ExitCode))"
            }
            # Only these fixed summaries are suitable for public CI metadata.
            Write-Output $signal
        } finally {
            $process.Dispose()
        }
    }
} finally {
    # Delete only the fresh per-run project user-data profile created above.
    Remove-Item -LiteralPath $profile -Recurse -Force
}
