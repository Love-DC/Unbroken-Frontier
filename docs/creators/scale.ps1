#requires -Version 7.0
# Generate public JSON only. Never touch installed mods or saves.
param([string]$Godot = $env:GODOT4)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot/../.."
$pack = (New-Item -ItemType Directory -Path "$root/.uf-tmp/scale-$([guid]::NewGuid())" -Force).FullName
Copy-Item "$PSScriptRoot/delta/*.json" -Destination $pack
$profile = Get-Content "$pack/profile.json" -Raw | ConvertFrom-Json -AsHashtable
# 5 Delta modules + 27 more. Two original recipes + 510 unique workshops.
foreach ($i in 1..27) {
    $id = "scale.mill$i"
    $profile[$id] = $true
    $count = if ($i -eq 27) { 16 } else { 19 }
    $rows = foreach ($j in 1..$count) {
        @{
            id = "${id}_$j"
            name = "Mill $i-$j"
            input = @{ 'wood.log' = 2 }
            output = @{ 'wood.plank' = 1 }
            seconds = 6
        }
    }
    @{
        schema = 1
        id = $id
        version = 1
        default_enabled = $false
        provider = 'content'
        recipes = $rows
    } | ConvertTo-Json -Depth 6 | Set-Content "$pack/$id.json"
}
$profile | ConvertTo-Json | Set-Content "$pack/profile.json"
Write-Host "Generated $pack"
& "$root/tools/check-mods.ps1" -Pack $pack -Godot $Godot
