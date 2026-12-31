# ProgressRecord

[![CI](https://github.com/NehadTbk/ProgressRecord/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/NehadTbk/ProgressRecord/actions/workflows/ci.yml)

ProgressRecord is a PowerShell automation tool for Windows that tracks downloads and installs, runs automations like auto-shutdown, and shows live progress on a physical status touch display.

> **Status:** in development. The project structure, tests and CI are set up. The module is being built step by step. The agent already follows BITS, Steam and Windows Update downloads and shows them on the virtual display, with pause, resume and cancel for BITS and a dry run mode. It also follows BITS and Windows Update on the other PCs from the config, and the display shows an overview of all PCs with the details of one PC after a click. The automations work too: keep awake, pause during a game or call, low disk space and shutdown when done.

## What it will do

- Follow downloads on several PCs from one central PC through PowerShell Remoting, with rules per PC group in a JSON config
- Download sources: BITS, Steam and Windows Update (through Delivery Optimization)
- Automations: shut down when everything is done, keep a PC awake while it downloads, pause during a game or call, warn on low disk space
- Show live progress on an ESP32 touch display and on a virtual display (WinForms), with pause, resume and cancel buttons

## Requirements

- Windows 10 or 11
- PowerShell 7.4 or newer
- Pester 5 or newer and PSScriptAnalyzer, for development

## How to use it

Do these steps on the central PC, in PowerShell 7 (`pwsh`), from the repo folder.

1. Downloaded the project as a zip? Unblock the files once, otherwise Windows can refuse to run them:

   ```powershell
   Get-ChildItem -Recurse | Unblock-File
   ```

2. Make your own config from the example:

   ```powershell
   Copy-Item .\config\settings.example.json .\config\settings.json
   ```

3. Open `config\settings.json` and change `Computers`. Keep the entry with `"IsCentral": true`, that is this PC. To follow only this PC, remove the `PR-VM01` entry and the comma before it. To follow another PC, see [Prepare another PC](#prepare-another-pc).
4. Start the agent:

   ```powershell
   Import-Module .\src\ProgressRecord\ProgressRecord.psd1
   Start-ProgressRecord -ConfigPath .\config\settings.json
   ```

   The example config has `DryRun` on. Everything is shown, but the buttons and the automations only write to the log what they would do, and the window shows DRY RUN. To make them work, set `DryRun` to `false` in the config, or add `-DryRun:$false` to the command. From then on `ShutdownWhenDone` really turns PCs off.
5. No download running? Start a test download of 1 GB in a second PowerShell window, and remove it again when you are done:

   ```powershell
   .\tools\Start-TestDownload.ps1
   .\tools\Start-TestDownload.ps1 -Remove
   ```

6. Stop the agent by closing the window or with Ctrl+C.

### The window

- The first screen shows all PCs, with their status, network speed, progress and time left.
- When every PC of a group is done with its downloads, a green line says so, for example "Office ready". A download of at least 50 MB must have finished since the agent started. A PC that is offline without a finished download is counted in it, like "Office ready, 1 PC offline". A failed download, or a PC that got lost during a download, keeps the line away. A group with only the central PC has no line.
- Click a PC for its details. Back returns to all PCs.
- Pause, Resume and Cancel work on the download on the screen. Cancel removes the download right away, without asking first. Only BITS downloads have these buttons.
- Offline means that the PC doesn't answer. Lost means that it stopped answering before its download was finished. For Windows Update that only counts while it is really downloading, not while it is waiting. The agent keeps trying to reach it.

### What you see per download source

| Source | On which PCs | Progress | Buttons |
|---|---|---|---|
| BITS | All PCs | MB, percentage and time left | Pause, Resume and Cancel |
| Steam | Only the central PC | MB on the disk, percentage and time left | None, use Steam itself |
| Windows Update | All PCs | MB and speed | None, use the Windows settings |

- Windows Update has no percentage, because Windows doesn't give the real total. All updates that download at the same time are shown as one download.
- Windows Update can say Waiting for a few minutes between two files. It says Done after 3 minutes without new bytes and without unfinished files, and that stays until the next update. An update that is paused halfway can keep saying Waiting.
- Downloads of the Microsoft Store and Office are not followed.

### Good to know

- Restart the agent after a change in the config. With a mistake in the config, the agent says what is wrong and uses the last valid config. If there is none, it doesn't start.
- The log is in `%LOCALAPPDATA%\ProgressRecord\logs`, one file per day. Look there first when something doesn't work.
- Without administrator rights you only see your own downloads on this PC. Start PowerShell as administrator to see those of all users.
- `KeepAwake` works: a PC doesn't go to sleep by itself while it downloads. The central PC also stays awake while another PC downloads. The screen can still turn off, and you can still put a PC to sleep yourself. A download that is paused, or that gets no new data for 15 minutes, doesn't keep a PC awake.
- On another PC, `KeepAwake` uses a scheduled task named `ProgressRecord KeepAwake`. The agent removes it when the download is done. If the agent is gone, the PC can go to sleep again after 15 minutes at most.
- `PauseOnGameOrCall` works on the central PC: your running BITS downloads are paused while you play a game or are in a call, and resumed 30 seconds after it. The display says what they are paused for. What you paused yourself stays paused, and what you resume during a game is left alone until that game is over. If the agent crashes, press Resume yourself.
- A game is one that runs in Steam, or a program in `GameProcesses`. Put things in Steam that are not a game in `IgnoreSteamAppIds`. A call is any program that uses your microphone, also when you are muted. Put programs that use it without a call, like a recorder, in `IgnoreMicProcesses`.
- `LowDiskSpace` works on every PC: when a drive has less free space than `MinFreeGB` while something downloads to it, you get a warning on the display and in the log, and the BITS downloads to that drive are paused. They go on when there is 2 GB more free than that. On the central PC only your own downloads are paused, and Steam and Windows Update only give the warning. That also goes for a download on another PC that Windows doesn't let the agent pause, like one of SYSTEM.
- Pausing doesn't free any space, because BITS takes the full size of a file at the start. Make space, press Resume to go on anyway, or press Cancel to get the space back.
- `ShutdownWhenDone` turns a PC off, or puts it to sleep, when its downloads are done. A download of at least 50 MB must have finished since the agent started, and the disk and network must be quiet for `DiskQuietMinutes`. Then the display counts down, with a **Keep on** button. After that button the PC stays on until another download has finished. When you cancel the last download, or when it failed, the PC stays on. With `OnFailure` on `Shutdown` a failed download doesn't matter.
- Someone signed in on another PC? With `WhenSignedIn` on `Skip` that PC waits until they sign out. With `Warn` they get a message on their screen, and after the countdown everything closes, so work that isn't saved is lost.
- The central PC goes last: it waits until the other PCs are done and turned off, and until your game or call is over. A PC that got lost during a download keeps it on until that PC answers again. It gets a normal shutdown, so a program with unsaved work can hold it back. Windows gives up after about a minute, or when you press Cancel. Then check whether the agent still runs, because Windows can already have closed it.
- `Get-Help Start-ProgressRecord -Full` shows all options.

## Project structure

| Folder | What is in it |
|---|---|
| `src/ProgressRecord` | The PowerShell module (`Public` for exported functions, `Private` for adapters, rules and display code) |
| `tests` | Pester tests |
| `tools` | Helper scripts for testing, like `Start-TestDownload.ps1` for a real test download |
| `config` | Example config files (your own `settings.json` stays out of Git) |
| `firmware` | Arduino code for the ESP32 display |
| `docs` | Documentation |
| `.github/workflows` | The CI workflow |

## Prepare another PC

The other PC needs no PowerShell 7 and no copy of ProgressRecord. Do these steps once per PC:

1. On the other PC, turn on PowerShell Remoting in Windows PowerShell as administrator:

   ```powershell
   Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private
   Enable-PSRemoting
   ```

   The first command sets the network to Private, because Enable-PSRemoting doesn't work on a Public network. Only do this on a network you trust, and skip it in a domain.
2. Choose an account with a password that is an administrator on that PC. The agent uses it to connect.
3. On the central PC, add the PC to `Computers` in `config\settings.json`, with its computer name and one of the groups in the config:

   ```json
   { "Name": "PR-VM01", "Group": "Office" }
   ```

   No `settings.json` yet? Copy `config\settings.example.json` to that name first.
4. On the central PC, save the credential of that account and add the PC to TrustedHosts, as explained in the next section.
5. Restart the agent. The PC shows up in the overview, and the log says when it is online. If it can't connect, the log says why.

## Credentials for the other PCs

The agent connects to the other PCs with a username and password that you save once per PC. Run this on the central PC, as the same user that runs the agent:

```powershell
Import-Module .\src\ProgressRecord\ProgressRecord.psd1
Save-ProgressRecordCredential -ComputerName PR-VM01
```

- The file goes in `%LOCALAPPDATA%\ProgressRecord\credentials`, never in the config or the repo.
- Windows encrypts the password. Only the user who saved it can read it back, and only on that PC. The username is readable.
- A PC without a saved credential is reached with the Windows login of the agent, which is enough in a domain.
- Run the command again after a password change.

In a workgroup, Windows only sends that password to PCs in its TrustedHosts list. Add a PC once, in PowerShell as administrator:

```powershell
Start-Service WinRM
Set-Item WSMan:\localhost\Client\TrustedHosts -Value 'PR-VM01' -Concatenate
```

## Development

Set up a new PC with the setup script. It installs PowerShell 7, Git, VS Code, Arduino IDE 2, Pester and PSScriptAnalyzer:

```powershell
powershell -ExecutionPolicy Bypass -File .\Setup-DevEnvironment.ps1
```

Run the code checks and the tests from the repo folder:

```powershell
'src', 'tests', 'tools' | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings .\PSScriptAnalyzerSettings.psd1 }
Invoke-ScriptAnalyzer -Path .\src\ProgressRecord\Private\Remote -Recurse -Settings .\PSScriptAnalyzerSettings.Remote.psd1
Invoke-Pester .\tests
```

## CI and code review

- Every push and pull request to `dev` and `main` runs PSScriptAnalyzer and the Pester tests on GitHub Actions. The badge at the top shows the result for `dev`.
- Pull requests can get a code review from CodeRabbit. Comment `@coderabbitai review` on a pull request to ask for one.

## Branches

- `dev`: all work happens here
- `main`: only finished and tested parts
