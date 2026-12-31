# Installs Eject Anywhere for the current user (no administrator rights needed).  -Remove uninstalls it.
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$task = 'Eject Anywhere'
$dir  = Join-Path $env:LOCALAPPDATA 'Programs\EjectAnywhere'
$link = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Eject Anywhere.lnk'
$files = 'eject.ps1', 'launcher.cs', 'install.ps1', 'EjectAnywhere.exe'

if ($Remove) {
  if (Get-ScheduledTask -TaskName $task -EA SilentlyContinue) { Unregister-ScheduledTask -TaskName $task -Confirm:$false }
  $old = @($link, (Join-Path $env:LOCALAPPDATA 'EjectAnywhere.last-event.txt')) + @($files | ForEach-Object { Join-Path $dir $_ })
  $old | Where-Object { Test-Path $_ } | Remove-Item -Force
  if ((Test-Path $dir) -and -not (Get-ChildItem $dir -Force)) { Remove-Item $dir }
  'Eject Anywhere was removed.'; return
}

New-Item -ItemType Directory -Force $dir | Out-Null
if ($PSScriptRoot -ne $dir) { 'eject.ps1', 'launcher.cs', 'install.ps1' | ForEach-Object { Copy-Item (Join-Path $PSScriptRoot $_) $dir -Force } }
Get-ChildItem $dir -File | Unblock-File

# Build the small windowless starter here, from the source you can read. If this PC blocks it, use PowerShell directly.
$exe = Join-Path $dir 'EjectAnywhere.exe'; $exeArgs = ''
try {
  if (Test-Path $exe) { Remove-Item $exe -Force }
  Add-Type -TypeDefinition (Get-Content (Join-Path $dir 'launcher.cs') -Raw) -OutputAssembly $exe -OutputType WindowsApplication
  $t = Start-Process $exe -ArgumentList '-SelfTest' -PassThru -Wait
  if ($t.ExitCode -ne 0) { throw "self-test returned $($t.ExitCode)" }
} catch {
  "Note: the windowless starter cannot run here ($_). Using PowerShell; a window may flash briefly."
  $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $exeArgs = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\eject.ps1`""
}

# Run it whenever Windows logs that removing a device was blocked. eject.ps1 ignores everything but external drives.
$query = "<QueryList><Query Id=`"0`" Path=`"System`"><Select Path=`"System`">*[System[Provider[@Name='Microsoft-Windows-Kernel-PnP'] and EventID=225]]</Select></Query></QueryList>"
$trigger = New-CimInstance -ClientOnly -CimClass (Get-CimClass MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler)
$trigger.Subscription = $query; $trigger.Enabled = $true
$action = New-ScheduledTaskAction -Execute $exe -Argument "$exeArgs -Auto".Trim() -WorkingDirectory 'C:\'
$set = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
$who = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -Force -TaskName $task -Trigger $trigger -Action $action -Settings $set -Principal $who -Description 'Offers to close the programs that block ejecting an external drive.' | Out-Null

$s = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
$s.TargetPath = $exe; $s.Arguments = $exeArgs; $s.WorkingDirectory = 'C:\'; $s.IconLocation = "$env:SystemRoot\System32\imageres.dll,30"; $s.Save()
'Eject Anywhere is installed. Eject drives from the tray as usual, or use the new desktop shortcut.'
