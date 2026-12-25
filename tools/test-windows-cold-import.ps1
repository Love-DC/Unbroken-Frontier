# Requires pwsh, no Godot or game assets. Invokes the real builder function.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Builder)
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Builder).Path,[ref]$tokens,[ref]$errors)
if ($errors.Count -gt 0) { throw 'Builder contains PowerShell syntax errors.' }
$fn = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Invoke-UfColdImport'
},$false)
if ($null -eq $fn) { throw 'Missing real builder import function.' }
. ([scriptblock]::Create($fn.Extent.Text))
$root = Join-Path ([IO.Path]::GetTempPath()) ('uf-cold-import-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -Path $root -ItemType Directory | Out-Null
$known = "ERROR: Cannot open file 'res://localization/unbroken_frontier.fr.translation'."
$knownOther = 'ERROR: Failed loading resource: res://addons/maaacks_game_template/base/translations/menus_translations.zh_TW.translation.'
$c = @(
    @{ Name='clean'; Lines=@('Godot ready'); Attempts=1; Pass=$true },
    @{ Name='known only'; Lines=@($known,$knownOther); Retry=@('Godot ready'); Attempts=2; Pass=$true },
    @{ Name='unknown translation'; Lines=@($known.Replace('.fr.', '.de.')); Attempts=1; Pass=$false },
    @{ Name='unknown resource'; Lines=@($known.Replace('.translation', '.svg')); Attempts=1; Pass=$false },
    @{ Name='mixed script error'; Lines=@($known, 'SCRIPT ERROR: Parse Error: synthetic failure'); Attempts=1; Pass=$false },
    @{ Name='mixed unknown error'; Lines=@($known, 'ERROR: synthetic failure'); Attempts=1; Pass=$false },
    @{ Name='first import nonzero'; Lines=@($known); FirstExit=1; Attempts=1; Pass=$false },
    @{ Name='known error still present on retry'; Lines=@($known); Retry=@($knownOther); Attempts=2; Pass=$false },
    @{ Name='unknown error on retry'; Lines=@($known); Retry=@('ERROR: synthetic failure'); Attempts=2; Pass=$false },
    @{ Name='retry nonzero'; Lines=@($known); Retry=@('Godot ready'); RetryExit=1; Attempts=2; Pass=$false }
)
try {
    foreach ($case in $c) {
        $bootstrap = Join-Path $root 'bootstrap.log'
        $final = Join-Path $root 'final.log'
        $state = @{ Attempts=0 }
        $fake = {
            param($log)
            $state.Attempts++
            if ($state.Attempts -eq 1) {
                Set-Content -LiteralPath $log -Value $case.Lines
                return [int]$case.FirstExit
            }
            Set-Content -LiteralPath $log -Value $case.Retry
            return [int]$case.RetryExit
        }.GetNewClosure()
        $pass = $true
        try { Invoke-UfColdImport -ImportOnce $fake -BootstrapLog $bootstrap -FinalLog $final } catch { $pass = $false }
        if ($case.Pass -ne $pass -or $case.Attempts -ne $state.Attempts) { throw "Unexpected behavior: $($case.Name)" }
        if ($pass -and !(Test-Path -LiteralPath $final -PathType Leaf)) { throw 'Missing final import log.' }
        Remove-Item -LiteralPath $bootstrap,$final -Force -ErrorAction SilentlyContinue
    }
    Write-Output "Cold import fixture PASS ($($c.Count) cases)"
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
