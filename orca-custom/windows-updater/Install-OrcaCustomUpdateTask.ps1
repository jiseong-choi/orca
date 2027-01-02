[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Bootstrap')]
    [ValidatePattern('^[0-9a-f]{40}$')][string]$BootstrapRevision,
    [Parameter(Mandatory, ParameterSetName = 'Bootstrap')]
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$BootstrapArchiveSha256
)

$ErrorActionPreference = 'Stop'
$taskName = 'Orca Custom Windows Updates'
$source = Join-Path $PSScriptRoot 'Update-OrcaCustom.ps1'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$existing = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
if ($existing) {
    if ($existing.Principal.UserId -notin @($identity.Name, $identity.User.Value)) {
        throw 'An Orca Custom update task is already registered to another account.'
    }
    if ($existing.State -eq 'Running') { throw 'The current Orca Custom update check is still running.' }
}

if ($PSCmdlet.ParameterSetName -eq 'Bootstrap') {
    $result = & $source -BootstrapRevision $BootstrapRevision -BootstrapArchiveSha256 $BootstrapArchiveSha256
    if ($result.Status -ne 'Bootstrapped') { throw 'Could not verify and register the local Custom build.' }
} else {
    & $source -Check | Out-Null
}

$directory = Join-Path $env:LOCALAPPDATA 'Orca\custom-updater'
$installedScript = Join-Path $directory 'Update-OrcaCustom.ps1'
New-Item -Path $directory -ItemType Directory -Force | Out-Null
if ((Resolve-Path -LiteralPath $source).Path -ne $installedScript) {
    $pending = "$installedScript.$PID.tmp"
    try {
        Copy-Item -LiteralPath $source -Destination $pending
        Move-Item -LiteralPath $pending -Destination $installedScript -Force
    } finally {
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending -Force }
    }
}

$powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$action = New-ScheduledTaskAction -Execute $powerShell `
    -Argument ('-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -File "{0}"' -f $installedScript)
$logon = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
$periodic = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) `
    -RepetitionInterval (New-TimeSpan -Minutes 30)
$principal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $logon,$periodic `
    -Principal $principal -Settings $settings -Force `
    -Description 'Checks the Orca Custom GitHub release at sign-in and every 30 minutes. Installs only when Orca is closed.' |
    Select-Object TaskName, State
