#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\Complete-Setup.ps1')

# Mock every interactive and privileged operation. No actual accounts are changed.
$script:Inputs = [Collections.Generic.Queue[string]]::new()
$script:Writes = 0
$script:RejectPassword = $false
function Get-CimInstance { param($ClassName) [pscustomobject]@{ DomainRole=3 } }
function Get-LocalUser {
    [CmdletBinding()]param()
    @(
        [pscustomobject]@{ Name='RenamedAdmin'; SID=[pscustomobject]@{ Value='S-1-5-21-111-222-333-500' } },
        [pscustomobject]@{ Name='OtherUser'; SID=[pscustomobject]@{ Value='S-1-5-21-111-222-333-1001' } }
    )
}
function Read-Host {
    param($Prompt,[switch]$AsSecureString)
    if (-not $AsSecureString) { throw 'Password prompt is not masked.' }
    if ($script:Inputs.Count -eq 0) { throw 'Unexpected password prompt.' }
    $secure = [Security.SecureString]::new()
    foreach ($character in $script:Inputs.Dequeue().ToCharArray()) { $secure.AppendChar($character) }
    return ,$secure
}
function Set-LocalUser {
    [CmdletBinding()]param($SID,[Security.SecureString]$Password)
    if ($SID.Value -notmatch '-500$') { throw 'Wrong account was targeted.' }
    if ($script:RejectPassword) { throw 'Synthetic Windows password-policy rejection.' }
    $script:Writes++
}
$script:Inputs.Enqueue('TestPassword!123')
$script:Inputs.Enqueue('testPassword!123')
$script:Inputs.Enqueue('NewPassword!456')
$script:Inputs.Enqueue('NewPassword!456')
$result = Set-VpsAdministratorPassword
if ($result.Status -ne 'Applied' -or $script:Writes -ne 1 -or $script:Inputs.Count -ne 0) {
    throw 'Case-sensitive confirmation or renamed Administrator selection failed.'
}
$script:Inputs.Enqueue('')
$result = Set-VpsAdministratorPassword
if ($result.Status -ne 'Skipped' -or $script:Writes -ne 1) { throw 'Blank input changed the password.' }
$script:RejectPassword = $true
foreach ($attempt in 1..3) {
    $script:Inputs.Enqueue('RejectedPassword!789')
    $script:Inputs.Enqueue('RejectedPassword!789')
}
$rejected = $false
try { Set-VpsAdministratorPassword | Out-Null } catch { $rejected = $true }
if (-not $rejected -or $script:Writes -ne 1) { throw 'Password-policy rejection was reported as success.' }

$lines = @(Get-VpsSetupSummaryLines @(
    [pscustomobject]@{ Step='Power'; Result='Applied'; Summary='High Performance power plan set.'; Notes='' },
    [pscustomobject]@{ Step='Sharing'; Result='FAILED'; Summary='Sharing enabled.'; Notes='Test failure' },
    [pscustomobject]@{ Step='Password'; Result='Skipped'; Summary='Password changed.'; Notes='Password left unchanged.' },
    [pscustomobject]@{ Step='Browser'; Result='Needs action'; Summary='Browser changed.'; Notes='Select Chrome manually.' },
    [pscustomobject]@{ Step='Cleanup'; Result='Fallback configured'; Summary='Storage Sense enabled.'; Notes='Daily Disk Cleanup scheduled.' }
))
if ($lines[0] -ne 'Done: High Performance power plan set.' -or $lines[1] -notlike 'FAILED:*Test failure') { throw 'Summary lost success/failure details.' }
if (($lines -join "`n") -match 'Sharing enabled|Password changed|Browser changed|Storage Sense enabled') { throw 'Summary claimed an unsuccessful operation was completed.' }

function Start-Process {
    [CmdletBinding()]param($FilePath,$ArgumentList,[switch]$PassThru)
    if ($FilePath -notlike '*powershell.exe' -or $ArgumentList -notcontains '-NoExit') { throw 'MAS console is not interactive.' }
    $command = $ArgumentList[-1]
    if ($command -notmatch 'irm https://get\.activated\.win \| iex' -or $command -match '/Ohook|/Z-Windows|/HWID|Set-Edition') { throw 'MAS is not using the documented manual menu.' }
    [pscustomobject]@{ Id=1234 }
}
$result = Open-VpsActivationMenu
if ($result.Status -ne 'Needs action') { throw 'Launching MAS was reported as completed activation.' }
Write-Host 'PASS: masked password confirmation/retry/skip, password-policy failure, renamed Administrator, honest summaries and manual MAS launch.'
