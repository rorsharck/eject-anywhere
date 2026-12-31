# Eject Anywhere

**Find out what is blocking your USB drive, close it, and eject, all from one dialog.**

![Platform: Windows](https://img.shields.io/badge/platform-Windows-blue) ![License: MIT](https://img.shields.io/badge/license-MIT-green) ![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE)

Windows tells you *"This device is currently in use"* but often not by what. Eject Anywhere names the programs and offers to close them:

```text
┌─ Eject Anywhere ─────────────────────────────────┐
│  These programs are using Samsung PSSD T7 (D:):  │
│                                                  │
│     • Adobe Acrobat - report.pdf                 │
│                                                  │
│  Close them and eject the drive?                 │
│  Background programs will be ended.              │
│                                  [ Yes ] [ No ]  │
└──────────────────────────────────────────────────┘
```

## Contents

- [Features](#features)
- [Install](#install)
- [Use](#use)
- [What it closes](#what-it-closes)
- [How it works](#how-it-works)
- [Limits](#limits)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [License](#license)

## Features

- **Works with the normal tray eject.** If Windows is blocked, the dialog opens by itself.
- **Desktop shortcut.** Eject with a double-click, and pick a drive if several are connected.
- **Made for any external drive:** USB sticks, SSDs, hard disks and card readers. It skips the disk Windows runs from.
- **Asks first.** Nothing is closed until you click Yes.
- **No administrator rights, network access or background process.**

## Install

1. [Download the ZIP](https://github.com/rorsharck/eject-anywhere/archive/refs/heads/main.zip) and extract it.
2. Double-click `Install.cmd`.

Windows may warn you because the files came from the internet. The scripts are short and readable, so you can check them first. Once installed, you can delete the extracted folder.

## Use

**From the tray:** eject the drive as usual. If a program blocks it, the dialog appears a few seconds later, in front of your other windows.

**From the desktop:** double-click **Eject Anywhere**.

| You click | What happens |
|---|---|
| **Yes** | The listed programs are closed and the drive is ejected. Wait for *"It is safe to unplug"*. |
| **No** | Nothing is closed and the drive stays connected. |

## What it closes

| Blocking program | After you click Yes |
|---|---|
| Has a window | Closed normally, so it can ask you to save. If it is still open after 8 seconds, you are asked before it is forced. |
| Has no window | Ended. **Anything it had not saved is lost.** |
| File Explorer | Ended. The taskbar may disappear for a few seconds. |
| Windows services and system processes | Never closed. You are told what is blocking. |

It refuses to start while a File Explorer copy window is open. It cannot see copies made by other tools, so read the list before clicking Yes.

## How it works

1. When a program blocks an eject, Windows records it in the System event log (Kernel-PnP, event 225).
2. A scheduled task starts `eject.ps1` when that event appears.
3. The script checks that the device is an external drive, then shows you the blocking programs.
4. If you agree, it closes them and ejects the drive with the standard Windows call, `CM_Request_Device_EjectW`. It never forces a drive off.

| File | Purpose |
|---|---|
| `eject.ps1` | The tool itself |
| `install.ps1` | Adds or removes the scheduled task and the shortcut |
| `launcher.cs` | Starts the script without a console window; built on your PC during install |
| `Install.cmd`, `Uninstall.cmd` | Double-click wrappers for `install.ps1` |

It is installed in `%LOCALAPPDATA%\Programs\EjectAnywhere`.

## Limits

- Windows still shows its own "in use" message first.
- It cannot close programs that run as administrator.
- Windows may not log every blocked eject, for example some started by right-clicking a drive in File Explorer. Use the desktop shortcut then.
- It handles one dialog at a time. Answer it before ejecting another drive.
- **Tested so far:** one Windows 11 PC with a Samsung T7 SSD. Windows 10, other drives and the drive picker have not been tested yet. Please [open an issue](https://github.com/rorsharck/eject-anywhere/issues) to report how it goes.

## Troubleshooting

**No dialog appears.** Try the desktop shortcut. To see what the tool detects without closing or ejecting anything, run this in the extracted folder:

```powershell
powershell -ExecutionPolicy Bypass -File eject.ps1 -DryRun
```

**It says the drive was not ejected.** Do not unplug it. The message names what is blocking, if Windows reported it. If you cannot close that program, shut the PC down and unplug the drive then.

The `-DryRun` output includes device serial numbers. Remove them before posting it in an issue.

## Uninstall

Double-click `Uninstall.cmd`. If you deleted the folder, download it again or run:

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\EjectAnywhere\install.ps1" -Remove
```

## License

[MIT](LICENSE). Provided without warranty.
