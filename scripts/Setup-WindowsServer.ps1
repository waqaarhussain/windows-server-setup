#Requires -Version 5.1
[CmdletBinding()]
param([string]$WinRARLicensePath)

# Windows VPS Setup Toolkit - Server 2022 Desktop Experience (build 20348)
# Run in an interactive, elevated Windows PowerShell 5.1 session.
# WinRAR licensing uses an optional local rarreg.key file; no licence is embedded.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'Configure-Extras.ps1')
. (Join-Path $PSScriptRoot 'Complete-Setup.ps1')

if ($PSVersionTable.PSEdition -ne 'Desktop' -or -not [Environment]::Is64BitProcess) { throw 'Use 64-bit Windows PowerShell 5.1.' }
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run PowerShell as Administrator.' }
if ($identity.IsSystem) { throw 'Run as the interactive Administrator account, not SYSTEM.' }
$os = Get-CimInstance Win32_OperatingSystem
if ($os.BuildNumber -ne '20348') { throw "This script targets Windows Server 2022 (build 20348); detected $($os.Caption) / $($os.BuildNumber)." }
if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').InstallationType -eq 'Server Core') { throw 'Desktop Experience is required.' }
if ($WinRARLicensePath -and -not (Test-Path -LiteralPath $WinRARLicensePath -PathType Leaf)) { throw 'The supplied WinRAR licence file does not exist.' }
$root = Join-Path $env:ProgramData 'WindowsVPSSetup'
$logDir = Join-Path $root 'Logs'
New-Item -ItemType Directory -Path $root,$logDir -Force | Out-Null
$logPath = Join-Path $logDir ('Setup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
Start-Transcript -Path $logPath | Out-Null
$workDir = Join-Path $env:TEMP ('WindowsVPSSetup-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workDir -Force | Out-Null
$results = [Collections.Generic.List[object]]::new()
function Step([string]$name, [scriptblock]$do, [string]$summary) {
    Write-Host "`n>> $name" -ForegroundColor Cyan
    $script:stepResult = 'Applied'
    $script:stepNotes = 'See log'
    try {
        & $do
        $results.Add([pscustomobject]@{Step=$name;Result=$script:stepResult;Notes=$script:stepNotes;Summary=$summary})
        $colour = if ($script:stepResult -eq 'Applied') { 'Green' } else { 'Yellow' }
        Write-Host "$($script:stepResult) (check results and UI after sign-in)" -ForegroundColor $colour
    }
    catch { $results.Add([pscustomobject]@{Step=$name;Result='FAILED';Notes=$_.Exception.Message;Summary=$summary}); Write-Warning "$name : $($_.Exception.Message)" }
}
function DownloadSigned([string]$url,[string]$to,[string]$publisherRegex) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Host "Downloading $(Split-Path $to -Leaf)..."
    Invoke-WebRequest -Uri $url -OutFile $to -UseBasicParsing -MaximumRedirection 5 -TimeoutSec 300
    Write-Host 'Download finished. Checking the vendor signature; Windows certificate checks may take a moment.'
    $sig = Get-AuthenticodeSignature -FilePath $to
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch $publisherRegex) {
        throw "Unexpected or invalid vendor signature for $to ($($sig.Status), $($sig.SignerCertificate.Subject))"
    }
}
function MustExitZero([string]$exe,[string[]]$arguments,[int[]]$allowed=@(0)) {
    Write-Host "Running $(Split-Path $exe -Leaf); waiting for it to finish..."
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -Wait -PassThru
    if ($p.ExitCode -notin $allowed) { throw "$exe exited with $($p.ExitCode)" }
}
try {
    Write-Host "Windows VPS Setup | $($os.Caption) ($($os.BuildNumber)) | $env:USERNAME" -ForegroundColor Cyan
    Step '0. Administrator password' {
        $state = Set-VpsAdministratorPassword
        $script:stepResult = $state.Status
        $script:stepNotes = $state.Notes
        Write-Host $state.Notes
    } 'Local Administrator password changed. Use the new password next time you connect.'
    Step '0a. Save Windows activation command on Desktop' {
        $note = Write-VpsActivationNote
        Write-Host "Activation command saved: $note"
    } 'Windows Activate.txt saved on your Desktop with the Massgrave command for use after a restart.'
    Step '0b. Stop Server Manager opening at sign-in' {
        Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Server\ServerManager' 'DoNotOpenAtLogon' 1
    } 'Server Manager automatic opening at sign-in disabled.'
    Step '1. Chrome Stable (English)' {
        $file = Join-Path $workDir 'chrome.msi'
        DownloadSigned 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' $file 'Google'
        MustExitZero 'msiexec.exe' @('/i',"`"$file`"",'/qn','/norestart') @(0,3010)
        if (-not (Test-Path "${env:ProgramFiles}\Google\Chrome\Application\chrome.exe")) { throw 'Chrome executable not found' }
    } 'Google Chrome installed.'
    Step '2. WinRAR Stable (English), optional local licence' {
        $html = (Invoke-WebRequest 'https://www.rarlab.com/download.htm' -UseBasicParsing).Content
        $start = $html.IndexOf('English WinRAR and RAR release', [StringComparison]::OrdinalIgnoreCase)
        if ($start -lt 0) { throw 'Could not identify stable WinRAR section; refusing beta download' }
        $stableSection = $html.Substring($start, [Math]::Min(15000, $html.Length - $start))
        $m = [regex]::Match($stableSection,'(?i)(?:https?://(?:www\.)?rarlab\.com/)?rar/winrar-x64-(\d{3,4})\.exe')
        if (-not $m.Success) { throw 'Could not extract English stable x64 WinRAR link; site markup changed' }
        $file = Join-Path $workDir 'winrar.exe'
        DownloadSigned "https://www.rarlab.com/rar/winrar-x64-$($m.Groups[1].Value).exe" $file 'win\.rar|RARLAB'
        MustExitZero $file @('/S')
        $dir = Join-Path $env:ProgramFiles 'WinRAR'
        if (-not (Test-Path (Join-Path $dir 'WinRAR.exe'))) { throw 'WinRAR executable not found' }
        if ($WinRARLicensePath) {
            Copy-Item -LiteralPath $WinRARLicensePath -Destination (Join-Path $dir 'rarreg.key') -Force
            if ((Get-FileHash -LiteralPath $WinRARLicensePath).Hash -ne (Get-FileHash -LiteralPath (Join-Path $dir 'rarreg.key')).Hash) {
                throw 'WinRAR licence copy verification failed'
            }
            Write-Host 'Local WinRAR licence copied and verified.'
        } else {
            Write-Host 'No local licence supplied. WinRAR installed; any existing licence is preserved.' -ForegroundColor Yellow
        }
    } 'WinRAR installed; any supplied licence copied and checked.'
    Step '2a. OneDrive with online-only defaults and manual sign-in' {
        Set-VpsOneDrivePreferences
        Install-VpsOneDrive -WorkDirectory $workDir
    } 'OneDrive installed or existing installation kept; Files On-Demand enabled, automatic sign-in and new folder backup blocked.'
    Step '3. Disable IE Enhanced Security Configuration (Server)' {
        foreach ($part in @('{A509B1A7-37EF-4b3f-8CFC-4F3A74704073}','{A509B1A8-37EF-4b3f-8CFC-4F3A74704073}')) {
            $key = "HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\$part"
            if (Test-Path $key) { Set-ItemProperty -Path $key -Name IsInstalled -Value 0 }
        }
    } 'Internet Explorer enhanced security disabled.'
    Step '4. UK time zone' {
        Set-TimeZone -Id 'GMT Standard Time'
        if ((Get-TimeZone).Id -ne 'GMT Standard Time') { throw 'UK time zone was not applied' }
    } 'UK time zone set.'
    Step '5. Show system tray icons (legacy Explorer setting)' {
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'EnableAutoTray' 0
    } 'Preference to show all system tray icons saved.'
    Step '6. Automatic fix for blurry applications (user preference)' {
        Dword 'HKCU:\Control Panel\Desktop' 'EnablePerProcessSystemDPI' 1
        Dword 'HKCU:\Control Panel\Desktop' 'DisableAutomaticDpiScaling' 0
    } 'Blurry-app scaling preferences saved.'
    Step '7. High Performance power plan' {
        $guid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
        $plans = (powercfg.exe /L | Out-String)
        if ($plans -notmatch [regex]::Escape($guid)) {
            $created = (powercfg.exe /duplicatescheme $guid | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "Failed to duplicate High Performance plan: $created" }
            $match = [regex]::Match($created,'[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}')
            if (-not $match.Success) { throw 'New power scheme identifier missing' }
            $guid = $match.Value
        }
        powercfg.exe /S $guid
        if ($LASTEXITCODE -ne 0) { throw 'Could not activate High Performance power plan' }
    } 'High Performance power plan set.'
    Step '8. Never turn off display or sleep (AC/DC)' {
        foreach ($arg in @('monitor-timeout-ac','monitor-timeout-dc','standby-timeout-ac','standby-timeout-dc')) {
            powercfg.exe /change $arg 0
            if ($LASTEXITCODE -ne 0) { throw "powercfg failed: $arg" }
        }
    } 'Screen timeout and sleep set to Never.'
    Step '9. Start menu: full app list, no recent apps, no Jump Lists' {
        $advanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Dword $advanced 'Start_ShowApps' 1
        Dword $advanced 'Start_TrackDocs' 0
        Dword $advanced 'Start_TrackProgs' 0
        Dword $advanced 'Start_UseFullScreen' 0
        Dword $advanced 'Start_NotifyNewApps' 0
        Dword $advanced 'Start_ShowRecentlyAddedApps' 0
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent' 0
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowFrequent' 0
        # Enforce no Recently added section after sign-in. The Settings control becomes greyed out.
        Dword 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'HideRecentlyAddedApps' 1
    } 'Start menu app list enabled; recent apps and items hidden.'
    Step '10. Empty Start tiles using Server 2022 layout policy' {
        $layout = Join-Path $root 'Layout.xml'
        $policyBackup = Join-Path $root 'ExplorerPolicy-before-setup.reg'
        if ((Test-Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer') -and -not (Test-Path $policyBackup)) {
            & reg.exe export 'HKCU\Software\Policies\Microsoft\Windows\Explorer' $policyBackup /y | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'Could not back up existing Explorer policy' }
        }
        $chrome = Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'
        if (-not (Test-Path $chrome)) { throw 'Chrome required for layout' }
        $shortcutPath = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Google Chrome.lnk'
        $wsh = New-Object -ComObject WScript.Shell
        $lnk = $wsh.CreateShortcut($shortcutPath)
        $lnk.TargetPath = $chrome
        $lnk.Save()
        $xml = @'
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification" xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout" xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout" xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">
  <LayoutOptions StartTileGroupCellWidth="6" />
  <DefaultLayoutOverride>
    <StartLayoutCollection>
      <defaultlayout:StartLayout GroupCellWidth="6" />
    </StartLayoutCollection>
  </DefaultLayoutOverride>
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
        <taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer" />
        <taskbar:DesktopApp DesktopApplicationLinkPath="%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Google Chrome.lnk" />
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
'@
        [xml]$parsed = $xml
        [IO.File]::WriteAllText($layout,$xml,(New-Object Text.UTF8Encoding($false)))
        $policy = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
        Ensure-SetupRegistryKey -Path $policy
        New-ItemProperty -Path $policy -Name StartLayoutFile -Value $layout -PropertyType String -Force | Out-Null
        Dword $policy 'LockedStartLayout' 1
    } 'Empty Start tile layout saved; sign out and back in to apply it.'
    Step '11-12. File Explorer and Chrome taskbar layout' {
        if (-not (Test-Path -LiteralPath (Join-Path $root 'Layout.xml'))) { throw 'Taskbar layout was not created.' }
        Write-Host 'File Explorer and Chrome included in the taskbar layout. Sign out and back in to apply it; existing user pins may remain.' -ForegroundColor Yellow
    } 'File Explorer and Chrome included in the taskbar layout; sign out and back in to apply it.'
    Step '13. Network discovery and file/printer sharing for active network profiles' {
        Enable-VpsNetworkSharing
    } 'Network discovery and file/printer sharing enabled for active network profiles.'
    Step '14. Disable app and toast notifications' {
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications' 'ToastEnabled' 0
        Dword 'HKCU:\Software\Policies\Microsoft\Windows\CurrentVersion\PushNotifications' 'NoToastApplicationNotification' 1
        Dword 'HKCU:\Software\Policies\Microsoft\Windows\CurrentVersion\PushNotifications' 'NoToastApplicationNotificationOnLockScreen' 1
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' 'SubscribedContent-338389Enabled' 0
        Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' 'SubscribedContent-310093Enabled' 0
    } 'App and toast notification preferences disabled.'
    Step '15. Chrome default browser' {
        $state = Set-VpsChromeDefaults -Root $root
        $script:stepResult = $state.Status
        $script:stepNotes = $state.Notes
        Write-Host $state.Notes -ForegroundColor Yellow
    } 'Google Chrome is the current HTTP/HTTPS browser; defaults for new profiles also saved.'
    Step '16. Disable optional consumer startup services' {
        Disable-VpsOptionalServices -Root $root
    } 'Optional consumer services checked and disabled where safe; missing or busy services skipped.'
    Step '17. Daily Storage Sense and Windows update/temp cleanup' {
        $state = Enable-VpsStorageCleanup -Root $root -SourceDirectory $PSScriptRoot
        if (-not $state.StorageSenseAvailable) {
            $script:stepResult = 'Fallback configured'
            $script:stepNotes = 'Daily Windows Disk Cleanup configured. Storage Sense unavailable on this image: automatic one-day OneDrive online-only cleanup could not be enabled. Use OneDrive Free up space manually.'
        } else {
            $script:stepNotes = 'Daily Storage Sense enabled; unused OneDrive files return to online-only after one day when it next runs. Windows cleanup task at 03:30 local time.'
        }
    } 'Daily Storage Sense enabled; unused OneDrive files return to online-only after one day on the next run. Windows update/temp cleanup scheduled for 03:30.'
    Step '18. Open Massgrave menu for manual activation' {
        $state = Open-VpsActivationMenu
        $script:stepResult = $state.Status
        $script:stepNotes = $state.Notes
    } 'Massgrave window launched for manual edition conversion and activation.'
    Write-Host "`nWHAT WAS DONE" -ForegroundColor Cyan
    foreach ($line in Get-VpsSetupSummaryLines -Results $results.ToArray()) {
        $colour = if ($line.StartsWith('FAILED:')) { 'Red' } elseif ($line.StartsWith('Needs your action:') -or $line.StartsWith('Skipped:')) { 'Yellow' } else { 'Green' }
        Write-Host $line -ForegroundColor $colour
    }
    $failed = @($results | Where-Object { $_.Result -eq 'FAILED' })
    if ($failed.Count -gt 0) {
        Write-Host "`nFAILURE DETAILS" -ForegroundColor Red
        $failed | Format-List -Property @('Step','Notes')
    }
    Write-Host "Log: $logPath"
    Write-Host 'Sign out and sign in for Start policy to apply; some settings require reboot.' -ForegroundColor Yellow
    Write-Host 'Taskbar layout includes File Explorer and Chrome; existing user pins may remain.' -ForegroundColor Yellow
    Write-Host 'Sharing includes active Public profiles; existing rule address/port/endpoint filters are preserved.' -ForegroundColor Yellow
    if (@($results | Where-Object { $_.Step -eq '15. Chrome default browser' -and $_.Result -eq 'Needs action' }).Count -gt 0) {
        Write-Host 'ACTION: In Default apps, select Google Chrome under Web browser.' -ForegroundColor Yellow
    }
    $results | Export-Csv -LiteralPath (Join-Path $logDir ('Results-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.csv')) -NoTypeInformation
    if (@($results | Where-Object { $_.Result -eq 'FAILED' }).Count -gt 0) {
        throw 'One or more setup steps failed. Review the results and log above.'
    }
} finally {
    Stop-Transcript | Out-Null
    Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
}
