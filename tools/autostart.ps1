param(
    [ValidateSet('install', 'remove', 'status')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bat = Join-Path $root 'nekobhod.bat'
$vbs = Join-Path $root 'tools\autostart-hidden.vbs'
$taskName = 'NekoBhod'

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

switch ($Action) {
    'status' {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($task) {
            Write-Host "INSTALLED $($task.State)"
            exit 0
        }
        Write-Host 'NOT INSTALLED'
        exit 1
    }
    'install' {
        if (-not (Test-Admin)) {
            Write-Host 'ERROR: administrator rights are required'
            exit 5
        }
        if (-not (Test-Path $bat)) {
            Write-Host "ERROR: $bat not found"
            exit 2
        }
        if (-not (Test-Path $vbs)) {
            Write-Host "ERROR: $vbs not found"
            exit 2
        }
        # Запуск через wscript: окно консоли при входе в Windows не появляется.
        $argLine = '//nologo "{0}"' -f $vbs
        $taskAction = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\wscript.exe') `
            -Argument $argLine -WorkingDirectory $root
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -Hidden
        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
            -LogonType Interactive -RunLevel Highest
        Register-ScheduledTask -TaskName $taskName -Action $taskAction -Trigger $trigger `
            -Settings $settings -Principal $principal -Description 'NekoBhod DPI bypass autostart' -Force | Out-Null
        Write-Host "INSTALLED $taskName"
        exit 0
    }
    'remove' {
        if (-not (Test-Admin)) {
            Write-Host 'ERROR: administrator rights are required'
            exit 5
        }
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if (-not $task) {
            Write-Host 'NOT INSTALLED'
            exit 0
        }
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Host "REMOVED $taskName"
        exit 0
    }
}
