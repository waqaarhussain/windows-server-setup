#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\install.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Installer syntax errors.' }
$function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-SetupWorker' }, $true)
if (-not $function) { throw 'Worker launcher missing.' }
$stage = Join-Path $env:TEMP ('Bootstrap Test & ' + [guid]::NewGuid().ToString('N'))
$output = Join-Path $stage 'output.txt'
$policyOutput = Join-Path $stage 'caller-policy.txt'
$license = Join-Path $stage 'Private licence & test.key'
$exe = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
$previousOutput = $env:VpsBootstrapTestOutput
$previousFailure = $env:VpsBootstrapTestFailure
New-Item -ItemType Directory -Path (Join-Path $stage 'scripts') -Force | Out-Null
try {
    # Harmless worker fixture; never execute the real server setup in CI.
    @'
param([string]$WinRARLicensePath)
@((Get-ExecutionPolicy -Scope Process), $WinRARLicensePath) | Set-Content -LiteralPath $env:VpsBootstrapTestOutput
if ($env:VpsBootstrapTestFailure -eq '1') { exit 17 }
'@ | Set-Content -LiteralPath (Join-Path $stage 'scripts/Setup-WindowsServer.ps1') -Encoding UTF8
    $env:VpsBootstrapTestOutput = $output
    $env:VpsBootstrapTestFailure = '0'
    $invoke = "Invoke-SetupWorker -Stage '$($stage.Replace("'","''"))' -LicensePath '$($license.Replace("'","''"))'"
    $payload = '$ErrorActionPreference = ''Stop''; $ProgressPreference = ''SilentlyContinue'';' + $function.Extent.Text + "`n" + $invoke + "`n(Get-ExecutionPolicy -Scope Process) | Set-Content -LiteralPath '$($policyOutput.Replace("'","''"))'"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($payload))
    & $exe -NoProfile -ExecutionPolicy Restricted -EncodedCommand $encoded
    if ($LASTEXITCODE -ne 0) { throw 'Short bootstrap failed under Restricted execution policy.' }
    $actual = @(Get-Content -LiteralPath $output)
    if ($actual[0] -ne 'Bypass' -or $actual[1] -cne $license) { throw 'Worker policy or licence path forwarding failed.' }
    if ((Get-Content -LiteralPath $policyOutput) -ne 'Restricted') { throw 'Bootstrap changed the caller execution policy.' }
    $env:VpsBootstrapTestFailure = '1'
    try {
        $ErrorActionPreference = 'Continue'
        & $exe -NoProfile -ExecutionPolicy Restricted -EncodedCommand $encoded 2>$null
        $failureExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = 'Stop' }
    if ($failureExitCode -eq 0) { throw 'Worker failure was reported as bootstrap success.' }
    # The expected failing subprocess must not become the CI step's exit status.
    $global:LASTEXITCODE = 0
    Write-Host 'PASS: in-memory launcher under Restricted policy, process-scoped Bypass, paths with spaces and ampersands, preserved caller policy and failure exit codes.'
} finally {
    $env:VpsBootstrapTestOutput = $previousOutput
    $env:VpsBootstrapTestFailure = $previousFailure
    Remove-Item -LiteralPath $stage -Recurse -Force
}
