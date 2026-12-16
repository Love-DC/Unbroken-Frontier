#requires -Version 7.0
# Only inspect a single USB device. Do not print device serials or enumerate unrelated packages.
param([string]$Adb = 'adb')
$ErrorActionPreference = 'Stop'
$exe = (Get-Command $Adb -CommandType Application -ErrorAction Stop).Source
function Read-UsbProperty([string]$Property) {
    $result = & $exe -d shell getprop $Property
    if ($LASTEXITCODE -ne 0 -or !$result) { throw "Cannot read $Property" }
    return $result.Trim()
}
$state = & $exe -d get-state 2>&1 | Out-String
if ($state -match 'unauthorized') { throw 'Unlock the phone and approve the USB debugging prompt for this computer.' }
if ($state -match 'more than one') { throw 'Connect only the target USB device.' }
if ($LASTEXITCODE -ne 0 -or $state.Trim() -ne 'device') {
    throw 'No authorized USB device. Check USB debugging, cable and OEM driver.'
}
$abi = Read-UsbProperty 'ro.product.cpu.abilist'
$sdk = Read-UsbProperty 'ro.build.version.sdk'
$package = 'org.unbrokenfrontier.debug'
$paths = & $exe -d shell pm list packages $package
if ($LASTEXITCODE -ne 0) { throw 'Package query failed.' }
[pscustomobject]@{
    AndroidApi = $sdk
    ABI = $abi
    Arm64 = 'arm64-v8a' -in ($abi -split ',')
    PreviewInstalled = "package:$package" -in $paths
}
if ('arm64-v8a' -notin ($abi -split ',')) { throw 'This build requires arm64-v8a.' }
