#Requires -Version 5.1
# Functions only; importing this file never changes a password or opens MAS.
function Test-VpsPasswordsEqual([Security.SecureString]$First, [Security.SecureString]$Second) {
    if ($First.Length -ne $Second.Length) { return $false }
    $firstPointer = [IntPtr]::Zero
    $secondPointer = [IntPtr]::Zero
    try {
        $firstPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($First)
        $secondPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Second)
        $difference = 0
        for ($index = 0; $index -lt $First.Length; $index++) {
            $difference = $difference -bor ([Runtime.InteropServices.Marshal]::ReadInt16($firstPointer, $index * 2) -bxor [Runtime.InteropServices.Marshal]::ReadInt16($secondPointer, $index * 2))
        }
        return ($difference -eq 0)
    } finally {
        if ($firstPointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($firstPointer) }
        if ($secondPointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($secondPointer) }
    }
}

function Set-VpsAdministratorPassword {
    if ((Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4) {
        throw 'Local Administrator password change is unavailable on a domain controller.'
    }
    $accounts = @(Get-LocalUser -ErrorAction Stop | Where-Object { $_.SID.Value -match '-500$' })
    if ($accounts.Count -ne 1) { throw 'Could not identify the built-in local Administrator account.' }
    $account = $accounts[0]
    Write-Host "Set a new password for $env:COMPUTERNAME\$($account.Name). Characters appear as *; the old password is not needed."
    Write-Host 'Use the new password for your next RDP sign-in. Leave the first prompt blank to keep the current password.'
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $password = $null
        $confirmation = $null
        try {
            $password = Read-Host 'New Administrator password' -AsSecureString
            if ($password.Length -eq 0) {
                return [pscustomobject]@{ Status='Skipped'; Notes='Administrator password left unchanged.' }
            }
            $confirmation = Read-Host 'Enter the new password again' -AsSecureString
            if (-not (Test-VpsPasswordsEqual $password $confirmation)) {
                Write-Warning 'Passwords do not match. Try again.'
                continue
            }
            try {
                Set-LocalUser -SID $account.SID -Password $password -ErrorAction Stop
            } catch {
                # Never include submitted credentials in errors or logs.
                Write-Warning 'Windows could not set the password. Check its length, complexity and password-history requirements, then try again.'
                continue
            }
            return [pscustomobject]@{ Status='Applied'; Notes="Administrator password changed for $($account.Name). Use the new password next time you connect." }
        } finally {
            if ($null -ne $password) { $password.Dispose() }
            if ($null -ne $confirmation) { $confirmation.Dispose() }
        }
    }
    throw 'Administrator password was not changed after three attempts.'
}

function Install-VpsOneDrive([string]$WorkDirectory) {
    $installer = Join-Path $WorkDirectory 'OneDriveSetup.exe'
    DownloadSigned 'https://go.microsoft.com/fwlink/?linkid=844652' $installer 'O=Microsoft Corporation'
    $candidates = @(
        (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft OneDrive\OneDrive.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe')
    )
    $targetVersion = $null
    $targetText = [regex]::Match((Get-Item -LiteralPath $installer).VersionInfo.FileVersion, '\d+\.\d+\.\d+\.\d+').Value
    if ([version]::TryParse($targetText, [ref]$targetVersion)) {
        foreach ($candidate in $candidates) {
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
            $installedVersion = $null
            $installedText = [regex]::Match((Get-Item -LiteralPath $candidate).VersionInfo.FileVersion, '\d+\.\d+\.\d+\.\d+').Value
            if ([version]::TryParse($installedText, [ref]$installedVersion) -and $installedVersion -ge $targetVersion) {
                Write-Host "OneDrive $installedVersion is already installed; Microsoft download is $targetVersion. Existing installation kept."
                return
            }
        }
    }
    MustExitZero $installer @('/allusers','/silent') @(0,3010)
    if (@($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }).Count -eq 0) {
        throw 'OneDrive installer finished but OneDrive.exe was not found.'
    }
    Write-Host 'OneDrive installed from Microsoft. No sign-in was performed by setup.'
}

function Write-VpsActivationNote([string]$DesktopPath = [Environment]::GetFolderPath('Desktop')) {
    if (-not $DesktopPath) { throw 'Could not find the current user Desktop.' }
    New-Item -ItemType Directory -Path $DesktopPath -Force | Out-Null
    $path = Join-Path $DesktopPath 'Windows Activate.txt'
    $content = @'
Windows Activate

Open Windows PowerShell as Administrator and paste:

irm https://get.activated.win | iex

Website: https://massgrave.dev/

If Windows Server is Evaluation, choose Change Windows Edition first.
Complete any requested restart, then run the command again for activation.
Ohook is for Office, not Windows Server.
'@
    [IO.File]::WriteAllText($path, $content, (New-Object Text.UTF8Encoding($false)))
    if ([IO.File]::ReadAllText($path) -cne $content) { throw 'Activation note verification failed.' }
    return $path
}

function Open-VpsActivationMenu {
    # Run the documented Method 1 in its own interactive console. No activation switches.
    # The setup transcript and temporary package are independent of this process.
    $command = '$Host.UI.RawUI.WindowTitle = ''Microsoft Activation Scripts''; [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm https://get.activated.win | iex'
    $process = Start-Process -FilePath "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile','-NoExit','-Command',('"' + $command + '"')) -PassThru -ErrorAction Stop
    return [pscustomobject]@{ Status='Needs action'; Notes="Massgrave PowerShell window launched (process $($process.Id)). Change Windows Edition first if using Evaluation; complete any requested restart, then reopen MAS for activation. Ohook is for Office." }
}

function Get-VpsSetupSummaryLines([object[]]$Results) {
    foreach ($result in $Results) {
        switch ($result.Result) {
            'FAILED' { "FAILED: $($result.Step) could not be completed. $($result.Notes)" }
            'Skipped' { "Skipped: $($result.Notes)" }
            'Needs action' { "Needs your action: $($result.Notes)" }
            'Fallback configured' { "Done: $($result.Notes)" }
            default { "Done: $($result.Summary)" }
        }
    }
}
