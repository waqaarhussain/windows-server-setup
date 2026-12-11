#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\Configure-Extras.ps1')
. (Join-Path $PSScriptRoot '..\scripts\Complete-Setup.ps1')

# Validate actual layout XML, including the pin omitted by the earlier release.
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\scripts\Setup-WindowsServer.ps1') -Raw
$match = [regex]::Match($source, '(?s)\$xml = @''\r?\n(.*?)\r?\n''@')
[xml]$layout = $match.Groups[1].Value
$pins = @($layout.SelectNodes('//*[local-name()="TaskbarPinList"]/*'))
if ($pins.Count -ne 2 -or $pins[0].DesktopApplicationID -ne 'Microsoft.Windows.Explorer' -or $pins[1].DesktopApplicationLinkPath -notlike '*Google Chrome.lnk') {
    throw 'Taskbar layout must include File Explorer then Chrome.'
}

$desktop = Join-Path $env:TEMP ('Desktop Preferences Test ' + [guid]::NewGuid().ToString('N'))
try {
    $note = Write-VpsActivationNote -DesktopPath $desktop
    if ((Split-Path $note -Leaf) -ne 'Windows Activate.txt') { throw 'Wrong activation note filename.' }
    $content = [IO.File]::ReadAllText($note)
    if ($content -notmatch 'irm https://get\.activated\.win \| iex' -or $content -notmatch 'Change Windows Edition') { throw 'Activation note is missing the command or reboot instructions.' }
    Write-VpsActivationNote -DesktopPath $desktop | Out-Null
    if ([IO.File]::ReadAllText($note) -cne $content) { throw 'Repeated activation note writes changed the command.' }
} finally { if (Test-Path -LiteralPath $desktop) { Remove-Item -LiteralPath $desktop -Recurse -Force } }

$storage = Get-VpsStorageSensePolicyValues
if ($storage.ConfigStorageSenseGlobalCadence -ne 1 -or $storage.ConfigStorageSenseCloudContentDehydrationThreshold -ne 1) { throw 'Cloud cleanup must use daily cadence and one day of inactivity.' }
if ($storage.ConfigStorageSenseDownloadsCleanupThreshold -ne 0 -or $storage.ConfigStorageSenseRecycleBinCleanupThreshold -ne 0) { throw 'Downloads or Recycle Bin deletion was enabled.' }

# Mock all machine settings and installer operations. No OneDrive download, install or sign-in.
$script:Writes = @{}
$script:Removed = @()
$script:Installed = $false
$script:Downloads = 0
$script:Installs = 0
function Dword { param($Path,$Name,$Value) $script:Writes["$Path/$Name"] = $Value }
function Remove-ItemProperty { [CmdletBinding()]param($LiteralPath,$Name) $script:Removed += $Name }
function Test-Path {
    [CmdletBinding()]param($LiteralPath,$PathType)
    if ($LiteralPath -like '*\CldFlt') { return $true }
    if ($LiteralPath -like '*\OneDrive.exe') { return $script:Installed }
    throw "Unexpected filesystem check: $LiteralPath"
}
function DownloadSigned {
    param($url,$to,$publisherRegex)
    $script:Downloads++
    if ($url -ne 'https://go.microsoft.com/fwlink/?linkid=844652' -or $publisherRegex -ne 'O=Microsoft Corporation') { throw 'OneDrive download did not require Microsoft signature verification.' }
}
function MustExitZero {
    param($exe,$arguments,$allowed)
    if (($arguments -join ' ') -ne '/allusers /silent') { throw 'OneDrive setup is not silent per-machine installation.' }
    $script:Installs++
    $script:Installed = $true
}
Set-VpsOneDrivePreferences
$key = 'HKLM:\SOFTWARE\Policies\Microsoft\OneDrive'
foreach ($name in @('FilesOnDemandEnabled','DehydrateSyncedTeamSites','KFMBlockOptIn')) {
    if ($script:Writes["$key/$name"] -ne 1) { throw "Missing OneDrive policy: $name" }
}
if ($script:Writes["$key/DisableAutoConfig"] -ne 3 -or $script:Writes["$key/SilentAccountConfig"] -ne 0) { throw 'Automatic sign-in was not prevented.' }
if ($script:Removed -notcontains 'KFMOptInWithWizard' -or $script:Removed -notcontains 'KFMSilentOptIn') { throw 'Conflicting automatic-backup policies were not cleared.' }
if ($script:Writes['HKLM:\SYSTEM\CurrentControlSet\Services\CldFlt/Start'] -ne 2) { throw 'Files On-Demand driver startup was not enabled.' }
$script:Installed = $true
Install-VpsOneDrive -WorkDirectory $env:TEMP
if ($script:Installs -ne 0 -or $script:Downloads -ne 0) { throw 'Existing OneDrive triggered a redundant download/install.' }
$script:Installed = $false
Install-VpsOneDrive -WorkDirectory $env:TEMP
if ($script:Installs -ne 1 -or $script:Downloads -ne 1) { throw 'Missing OneDrive was not downloaded and installed.' }
Install-VpsOneDrive -WorkDirectory $env:TEMP
if ($script:Installs -ne 1 -or $script:Downloads -ne 1) { throw 'Repeated setup downloaded or reinstalled OneDrive.' }
Write-Host 'PASS: Explorer/Chrome pins, activation note, daily one-day cloud cleanup, protected folders, signed OneDrive download, no automatic sign-in and installed-client network bypass.'
