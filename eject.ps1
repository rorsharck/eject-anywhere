# Eject Anywhere: shows which programs block ejecting an external drive, closes them if you agree, then ejects it.
#   (no switch)  pick a drive and eject it (desktop shortcut)
#   -Auto        started by the scheduled task after Windows logged a blocked eject
#   -DryRun      print what it can see; closes and ejects nothing
#   -SelfTest    exit 0 (used by the installer);  -LoadOnly  define functions only (tests)
param([switch]$Auto, [switch]$DryRun, [switch]$SelfTest, [switch]$LoadOnly)
if ($SelfTest) { exit 0 }

Add-Type -TypeDefinition @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class Ej {
  [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)] static extern int CM_Locate_DevNodeW(out uint dev, string id, int flags);
  [DllImport("cfgmgr32.dll")] static extern int CM_Get_Parent(out uint parent, uint dev, int flags);
  [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)] static extern int CM_Get_Device_IDW(uint dev, StringBuilder buf, int len, int flags);
  [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)] static extern int CM_Request_Device_EjectW(uint dev, out int veto, StringBuilder name, int len, int flags);
  [DllImport("cfgmgr32.dll")] static extern int CM_Get_DevNode_Registry_PropertyW(uint dev, uint prop, IntPtr type, out uint val, ref uint len, uint flags);
  [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int MessageBoxW(IntPtr owner, string text, string title, uint type);
  // Device IDs above a disk, nearest first; removable ones are prefixed with "*"
  public static string[] Ancestors(string id) {
    var r = new List<string>(); uint d; if (CM_Locate_DevNodeW(out d, id, 0) != 0) return r.ToArray();
    uint p; while (CM_Get_Parent(out p, d, 0) == 0) {
      d = p; var sb = new StringBuilder(400); CM_Get_Device_IDW(d, sb, 400, 0);
      uint caps, len = 4; bool rem = CM_Get_DevNode_Registry_PropertyW(d, 0x10, IntPtr.Zero, out caps, ref len, 0) == 0 && (caps & 4) != 0;
      r.Add((rem ? "*" : "") + sb);
    }
    return r.ToArray();
  }
  // "" = ejected, "gone" = not connected any more, otherwise the reason
  public static string Eject(string id) {
    uint d; int r = CM_Locate_DevNodeW(out d, id, 0); if (r == 13) return "gone"; if (r != 0) return "device lookup failed, code " + r;
    int v; var sb = new StringBuilder(400); r = CM_Request_Device_EjectW(d, out v, sb, 400, 0);
    return (r == 0 && v == 0) ? "" : "code " + r + ", veto type " + v + " " + sb;
  }
  public static int ShellPid() { uint p; GetWindowThreadProcessId(GetShellWindow(), out p); return (int)p; }
  // Explorer keeps a hidden, idle progress window around, so only visible ones count
  public static bool CopyRunning() {
    IntPtr h = IntPtr.Zero;
    while ((h = FindWindowExW(IntPtr.Zero, h, "OperationStatusWindow", null)) != IntPtr.Zero) if (IsWindowVisible(h)) return true;
    return false;
  }
  // Always in front of other windows: system-modal + set-foreground + topmost
  public static int Ask(string text, uint type) { return MessageBoxW(IntPtr.Zero, text, "Eject Anywhere", type | 0x1000 | 0x10000 | 0x40000); }
}
'@

$StateFile = Join-Path $env:LOCALAPPDATA 'EjectAnywhere.last-event.txt'   # newest event already dealt with
$NotEjected = 'Not ejected. Do not unplug the drive yet.'
$Protected = 'system','idle','registry','smss','csrss','wininit','winlogon','services','lsass','svchost','dwm','fontdrvhost',
             'sihost','taskhostw','msmpeng','searchindexer','vmcompute','vmwp','vmmem','vmmemwsl','wslservice'

function Say($text, $icon = 'Information', $buttons = 'OK') {
  $type = @{ Error = 0x10; Warning = 0x30; Information = 0x40 }[$icon]
  if ($buttons -eq 'YesNo') { $type = $type -bor 4 }
  if ([Ej]::Ask($text, $type) -eq 6) { 'Yes' } elseif ($buttons -eq 'YesNo') { 'No' } else { 'OK' }
}
function Request-Eject($id) { [Ej]::Eject($id) }

# External drives: any disk below a removable device, never the Windows disk.
# One entry per device, since ejecting a dock or card reader takes all its disks.
function Get-Drives {
  $info = @{}; Get-Disk -EA SilentlyContinue | ForEach-Object { $info[[int]$_.Number] = $_ }
  $all = foreach ($d in Get-CimInstance Win32_DiskDrive) {
    $up = [Ej]::Ancestors($d.PNPDeviceID)
    $target = $up | Where-Object { $_.StartsWith('*') } | Select-Object -First 1
    if (-not $target) { continue }
    $n = [int]$d.Index
    [pscustomobject]@{ Id = $target.Substring(1); Above = @($up | ForEach-Object { $_.TrimStart('*') }); Name = ($d.Model -replace ' (SCSI|USB) (Disk )?Device$', '')
      Windows = [bool]($info[$n].IsBoot -or $info[$n].IsSystem)
      Letters = @(Get-Partition -DiskNumber $n -EA SilentlyContinue | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter)" }) }
  }
  foreach ($g in @($all | Group-Object Id)) {
    if ($g.Group | Where-Object Windows) { continue }
    $letters = @($g.Group | ForEach-Object Letters)
    $label = (@($g.Group | ForEach-Object Name | Select-Object -Unique) -join ' + ')
    if ($letters.Count) { $label += " ($(($letters | ForEach-Object { "${_}:" }) -join ', '))" }
    [pscustomobject]@{ Id = $g.Name; Above = $g.Group[0].Above; Label = $label; Letters = $letters }
  }
}

# Windows' "eject was blocked" records. Read as XML, so it works in every display language.
function Get-VetoEvents([datetime]$since) {
  Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-Kernel-PnP'; Id=225; StartTime=$since } -EA SilentlyContinue | ForEach-Object {
    $f = @{}; foreach ($x in ([xml]$_.ToXml()).Event.EventData.Data) { $f[$x.Name] = $x.'#text' }
    [pscustomobject]@{ RecordId = [long]$_.RecordId; ProcessId = [int]$f.ProcessId; Device = "$($f.DeviceInstance)".Trim() }
  }
}
function Get-Blockers($events) {
  foreach ($i in @($events | ForEach-Object ProcessId | Sort-Object -Unique)) { Get-Process -Id $i -EA SilentlyContinue }
}
function Test-Protected($p) { $p.SessionId -eq 0 -or $p.Id -eq $PID -or $Protected -contains $p.ProcessName }   # session 0 = Windows services
function Get-LastHandled { $n = 0L; if (Test-Path $StateFile) { [void][long]::TryParse("$(Get-Content $StateFile -Raw)".Trim(), [ref]$n) }; $n }
function Save-LastHandled {
  $e = @(Get-VetoEvents (Get-Date).AddMinutes(-10))
  if ($e.Count) { ($e | Measure-Object RecordId -Maximum).Maximum | Set-Content $StateFile }
}

function Get-Label($p) {
  $n = if ($p.ProcessName -eq 'explorer') { 'File Explorer' } elseif ($p.Description) { $p.Description.Trim() } else { $p.ProcessName }
  if ($p.MainWindowTitle) { "$n - $($p.MainWindowTitle)" } else { "$n (background, PID $($p.Id))" }
}
function Get-List($procs) { ($procs | ForEach-Object { '   ' + [char]0x2022 + ' ' + (Get-Label $_) }) -join "`n" }

function Confirm-Close($procs, $label) {
  $extra = if ($procs | Where-Object ProcessName -eq 'explorer') { "`nFile Explorer windows will close." } else { '' }
  (Say "These programs are using $label`:`n`n$(Get-List $procs)`n`nClose them and eject the drive?`nBackground programs will be ended.$extra" 'Warning' 'YesNo') -eq 'Yes'
}

# Close programs the user agreed to close. $false = user stopped it.
function Close-Blockers($procs) {
  $open = @()
  foreach ($p in $procs) {
    if (Test-Protected $p) { continue }
    if ($p.ProcessName -eq 'explorer') {
      $shell = $p.Id -eq [Ej]::ShellPid()
      Stop-Process -Id $p.Id -Force -EA SilentlyContinue
      if ($shell) { Start-Sleep 3; if ([Ej]::ShellPid() -eq 0) { Start-Process explorer.exe } }   # bring the taskbar back
    }
    elseif (-not $p.CloseMainWindow()) { Stop-Process -Id $p.Id -Force -EA SilentlyContinue }     # no window to close
    else { $open += $p }                                 # normal close, so it can offer to save
  }
  $end = (Get-Date).AddSeconds(8)
  while ((Get-Date) -lt $end -and ($open | Where-Object { -not $_.HasExited })) { Start-Sleep -Milliseconds 200 }
  $left = @($open | Where-Object { -not $_.HasExited })
  if ($left.Count) {
    $r = Say "Still open:`n`n$(Get-List $left)`n`nIf it is asking you to save, do that first.`n`nForce it to close now? Unsaved work will be lost." 'Warning' 'YesNo'
    $left = @($left | Where-Object { -not $_.HasExited })
    if ($left.Count -and $r -ne 'Yes') { return $false }
    $left | ForEach-Object { Stop-Process -Id $_.Id -Force -EA SilentlyContinue }
  }
  Start-Sleep -Milliseconds 500
  return $true
}

# Explorer windows showing the drive, and the drive's mount in WSL (only if WSL is set up and running)
function Clear-LightHolds($letters) {
  $wsl = $false
  if (Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -EA SilentlyContinue) {
    $wsl = [bool](((wsl.exe --list --running --quiet) -join '') -replace "`0", '').Trim()
  }
  foreach ($l in $letters) {
    foreach ($w in @((New-Object -ComObject Shell.Application).Windows())) { if ($w.LocationURL -like "file:///${l}:*") { $w.Quit() } }
    if ($wsl) { wsl.exe -e grep -qi "^${l}:" /proc/mounts; if ($LASTEXITCODE -eq 0) { wsl.exe -u root umount "/mnt/$($l.ToLower())" 2>$null } }
  }
}

function Select-Drive($drives) {
  if ($drives.Count -eq 1) { return $drives[0] }
  Add-Type -AssemblyName System.Windows.Forms
  $f = New-Object System.Windows.Forms.Form -Property @{ Text='Eject Anywhere'; Width=420; Height=250; TopMost=$true; StartPosition='CenterScreen'; FormBorderStyle='FixedDialog'; MaximizeBox=$false; MinimizeBox=$false }
  $b = New-Object System.Windows.Forms.ListBox -Property @{ Left=12; Top=12; Width=380; Height=145 }
  $drives | ForEach-Object { [void]$b.Items.Add($_.Label) }; $b.SelectedIndex = 0
  $ok = New-Object System.Windows.Forms.Button -Property @{ Text='Eject'; Left=222; Top=170; Width=80; DialogResult='OK' }
  $no = New-Object System.Windows.Forms.Button -Property @{ Text='Cancel'; Left=312; Top=170; Width=80; DialogResult='Cancel' }
  $f.Controls.AddRange(@($b, $ok, $no)); $f.AcceptButton = $ok; $f.CancelButton = $no; $f.Add_Shown({ $f.Activate() })
  if ("$($f.ShowDialog())" -eq 'OK') { $drives[$b.SelectedIndex] }
}

# Returns 0 = ejected or nothing to do, 1 = not ejected
function Invoke-SafeEject([bool]$fromTray) {
  $agreed = @(); $events = @(); $why = ''
  if ($fromTray) {
    $last = Get-LastHandled
    $events = @(Get-VetoEvents (Get-Date).AddSeconds(-60) | Where-Object { $_.RecordId -gt $last })
    if (-not $events.Count) { return 0 }                 # already dealt with
    $id = ($events | Sort-Object RecordId | Select-Object -Last 1).Device
    $events = @($events | Where-Object Device -eq $id)
    $drive = @(Get-Drives | Where-Object { $_.Above -contains $id })[0]
    if (-not $drive) { return 0 }                        # not an external drive (e.g. a driver update): leave it alone
  } else {
    $drives = @(Get-Drives)
    if (-not $drives.Count) { [void](Say 'No external drive is connected, or it is already ejected.'); return 0 }
    $drive = Select-Drive $drives
    if (-not $drive) { return 1 }
    $id = $drive.Id
  }
  if ([Ej]::CopyRunning()) { [void](Say "A file copy or delete is running. Let it finish, then try again.`n`n$NotEjected" 'Warning'); return 1 }
  for ($try = 0; $try -le 5; $try++) {
    if ($try -gt 0 -or -not $fromTray) {                 # from the tray, Windows has already made the first try
      $t0 = Get-Date
      $why = Request-Eject $id
      if ($why -eq '')     { [void](Say "$($drive.Label) ejected successfully.`n`nIt is safe to unplug."); return 0 }
      if ($why -eq 'gone') { [void](Say "$($drive.Label) is already ejected or not connected."); return 0 }
      if ($try -eq 5) { break }
      for ($k = 0; $k -lt 10; $k++) { Start-Sleep -Milliseconds 200; $events = @(Get-VetoEvents $t0 | Where-Object Device -eq $id); if ($events.Count) { break } }
    }
    $can = @(Get-Blockers $events | Where-Object { -not (Test-Protected $_) })
    $new = @($can | Where-Object { $agreed -notcontains $_.ProcessName })
    if ($new.Count) {
      if (-not (Confirm-Close $new $drive.Label)) { return 1 }   # user said no: nothing closed
      $agreed += $new | ForEach-Object ProcessName
    }
    if ($can.Count -and -not (Close-Blockers $can)) { [void](Say $NotEjected 'Warning'); return 1 }
    if ($try -eq 0) { Clear-LightHolds $drive.Letters }
  }
  $b = @(Get-Blockers $events)
  $who = if ($b.Count) { ($b | ForEach-Object { "$($_.ProcessName) (PID $($_.Id))" }) -join ', ' } else { 'Windows did not say' }
  [void](Say "$NotEjected`n`nBlocked by: $who`n$why`n`nIt may be a Windows service or a program running as administrator. If nothing else works, shut the PC down and unplug the drive then." 'Error'); return 1
}

if ($LoadOnly) { return }
if ($DryRun) {
  'External drives:'; Get-Drives | ForEach-Object { "  $($_.Label)  [$($_.Id)]" }
  "File copy window open: $([Ej]::CopyRunning())"
  'Blocked ejects in the last 24 h:'; Get-VetoEvents (Get-Date).AddDays(-1) | ForEach-Object { "  record $($_.RecordId), PID $($_.ProcessId), $($_.Device)" }
  exit 0
}

# One copy at a time: this script's own blocked attempts also trigger the scheduled task
$isFirst = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\EjectAnywhere', [ref]$isFirst)
if (-not $isFirst) { exit 0 }
$code = 1
try { $code = Invoke-SafeEject ([bool]$Auto) }
catch { [void](Say "$NotEjected`n`n$_" 'Error') }
finally { Save-LastHandled }
exit $code
