# ProgressRecord Design Report: M0, research and feasibility tests

Dec 18, 2026 · Nehad

## Purpose

This report covers everything I researched and tested before building the module: for every part of the tool, which tools I looked at, which ones I tested, which one I kept and why. The overview of the whole design is in the [general Design report](ProgressRecord_Design_Report.md).

## Reading download progress

Windows has no single place that knows the progress of every download, so each source needs its own adapter. Every adapter has to deliver at least the status, the size downloaded so far, the speed and whether it is done. Name, total size, percentage, time left and pausing are optional, because not every source gives them.

| Source | What I looked at | What I tested | What I kept |
| --- | --- | --- | --- |
| BITS | The BitsTransfer cmdlets | Start, pause, resume and cancel, locally and on a VM over remoting | Get-BitsTransfer for progress, Suspend, Resume and Remove-BitsTransfer for control |
| Steam | The appmanifest\_\*.acf file per game, the download folder, the bytes steam.exe writes to disk | All three | The appmanifest for name, total size and "done", the disk writes (WriteTransferCount) for an estimated percentage |
| Windows Update | Get-DeliveryOptimizationStatus, BITS jobs of Windows Update | Both, on a VM over remoting | Get-DeliveryOptimizationStatus through a PSSession, with "done" from the status and my own speed per file |
| Browser (extra) | The file size of the .crdownload file, the browser's own download database, a browser extension | The file size and the database | The file size for size and speed, an extension for percentage later |

**Steam.** The appmanifest file looked like the obvious choice, but it only changes when a download starts, pauses or ends. At 30% it still said 0 bytes. The download folder doesn't help either, because Steam reserves the full size of the game right away (66 GB in my test). What works is the amount of data steam.exe writes to disk, which Windows keeps in WriteTransferCount of the Win32\_Process class. It went up at a steady 17 MB/s, the same as Steam showed. Compared with the total size from the appmanifest this gives an estimated percentage. Steam can't be paused from outside, but it already pauses itself during a game, so only BITS downloads get paused.

**BITS.** BITS gives everything: progress, total size, pause, resume and cancel. Over remoting I found a few things the adapter has to handle. Pausing and cancelling must happen inside Invoke-Command on the PC itself, because what comes back to the central PC is a copy of the job without a link to BITS. A job only downloads while its owner is signed in, and while it waits it shows Connecting instead of Suspended. While the size is unknown, BytesTotal is the largest UInt64 (18446744073709551615). Other programs like Edge have their own BITS jobs, so the adapter filters them.

**Windows Update.** It was added after the second feedback round, because Steam alone is odd in a classroom. Get-DeliveryOptimizationStatus shows the bytes downloaded and the file size per file, also for Store and Office updates. It is read only, so there are no pause or cancel buttons for this source. Windows Update doesn't use BITS either: during the test the only BITS job on the VM was one of Edge. On the VM the cmdlet worked over remoting, but only through a PSSession, because it has no -CimSession parameter. One read took about 50 ms. Two things in the data were misleading. The file size is not the real total, because Windows Update only downloads the parts it needs: a file of 4.8 GB was done after 134 MB. So the adapter decides "done" from the status of the files, not from the bytes. The speed that Delivery Optimization reports itself also lags behind (2 MB/s while the real speed was 17.5 MB/s), so the adapter works out its own speed per file from the bytes. Finished files stay in the list for about 3 days, and the install after the download doesn't show up at all. Windows Update had nothing new for the VM, so the download I measured was a Windows feature (a language pack) that goes through the same Windows Update client. A real monthly update is still to be checked.

**Browser.** Reading the size from the folder list (Get-ChildItem) jumps every few seconds, because Windows doesn't update it while the browser has the file open. Opening the file myself and reading its length works, and the size then goes up every second. The file is called `Unconfirmed <number>.crdownload` until it's done, so the name and total size are unknown. Brave's own download database has them, but it only writes the row when the download is finished. So the browser gives the least information, which is why it moved to the extras, with a browser extension for the percentage.

## Measuring network and disk speed

| Looked at | Tested | Kept | Why |
| --- | --- | --- | --- |
| Get-Counter | Yes | No | Counter names are translated on a Dutch Windows install |
| CIM classes (Win32\_PerfFormattedData\_\*) | Yes | Yes | The class names are the same in every language |

## Detecting a call or a game

| Looked at | Tested | Kept | Why |
| --- | --- | --- | --- |
| Registry (ConsentStore\\microphone, LastUsedTimeStop) | Yes | No | On Windows 11 build 26100 no app ever showed 0, not even during a WhatsApp call. On build 26300 Windows wrote no timestamps at all |
| Core Audio (IAudioSessionManager2, through Add-Type) | Yes | Yes | Showed Discord on every check during a call (also muted) and nothing right after. Works for every program without a list, 2 to 4 ms per check |
| Steam's RunningAppID and a list of game processes | Yes | Yes | RunningAppID shows the Steam game that runs and is 0 with only the client open. The list only holds in-game processes, because launchers counted as playing |
| Windows Game Bar | Looked at | No | It treated the Riot Client as a game |

Core Audio is even more reliable than the registry would have been: Discord doesn't turn on the microphone icon in the taskbar, but it does show up as an active audio session.

Pausing during a call or game only happens on the central PC. The other PCs should not stop downloading because the person at the central PC is in a call. A remote session also has no desktop, so it can't see the audio or games of the user who is signed in on that PC.

## Reaching the other PCs

The teacher's feedback was that one PC is too little infrastructure for this course, so following several PCs is part of the MVP. I tested it with a Hyper-V VM in a workgroup.

| Choice | Looked at | Kept | Why |
| --- | --- | --- | --- |
| Test PC | Second laptop, VirtualBox, Hyper-V | Hyper-V | Built into Windows, controlled with PowerShell, and checkpoints to go back to a clean install |
| Network | Domain, workgroup | Workgroup with TrustedHosts and a local account | A classroom or office often has no domain |
| Connection | HTTP (port 5985), HTTPS with a certificate | HTTP | HTTPS is safer but needs a certificate per PC. Noted as an improvement |
| PowerShell on the other PCs | A PowerShell 7 endpoint on every PC, Windows PowerShell 5.1 | 5.1 | Remoting lands in 5.1 by default and it is on every Windows 10 and 11 PC, so nothing extra has to be installed. PSScriptAnalyzer checks the remote code for 5.1 |
| Reading Windows Update | Through the CimSessions, through a PSSession | PSSession | Get-DeliveryOptimizationStatus has no -CimSession parameter |
| Polling | One query per PC in a loop, one Get-CimInstance call with all CimSessions, Start-ThreadJob, a RunspacePool | One CimSession per PC, queried through a RunspacePool with a 3 second limit per round | One call with all sessions is fast, but one PC that is off blocks it for over 3 minutes. See below |
| Starting downloads remotely | In the MVP, as an extra | Extra | It works, but BITS only downloads while the owner is signed in on that PC |
| Keeping a PC awake | SetThreadExecutionState straight over remoting, the powercfg sleep timer, a scheduled task as SYSTEM | Scheduled task | The direct call stops when the remote session closes. powercfg changes the user's setting and stays on if the central PC crashes. The task also works when nobody is signed in and stops by itself |

The central PC itself runs PowerShell 7.

**Polling several PCs.** I tested this with one session to my own PC and 9 sessions to the VM, so 10 "PCs". Asking them one after the other took 6.3 seconds per round, which is too slow for an update every 2 to 5 seconds. One Get-CimInstance call with all sessions asks them at the same time and took about 750 ms. A session that stays open is about 115 ms faster per query than opening a new one every time, so the agent opens one session per PC at the start and keeps it. The problem came when I paused the VM or switched it off: that one call then waited 193 to 201 seconds, even with a timeout of 3 seconds, because WinRM keeps trying to reconnect for up to 4 minutes. During that time the display would freeze for every PC. With a RunspacePool every PC gets its own query, and the agent waits at most 3 seconds per round. With the VM paused or off, the round still ended after 3 seconds with my own PC's values in it. Thread jobs (Start-ThreadJob) would have been simpler, but in my tests the jobs never started. Two rules came out of it for the agent: a PC whose last query is still waiting gets no new one, and a PC that is offline is reconnected in the background, because opening a new session to it takes 12 seconds to fail. The old sessions came back by themselves after the VM was resumed or restarted.

## The display

| Choice | Looked at | Kept | Why |
| --- | --- | --- | --- |
| Where the logic lives | On the ESP32, on the PC | On the PC | Keeps the project focused on PowerShell. The display only draws and sends button presses |
| Board | LilyGO T-Display-S3, Arduino Uno, ESP32 NodeMCU with a 2.8" ILI9341 touch screen | ESP32 with touch screen | Bigger screen for the bars and the graph, and the buttons are drawn on the screen. An Uno has too little memory for a smooth graph |
| USB chip | CH340, CP210x | CP210x | The CH340 board needed BOOT and EN pressed for every upload. The CP210x board uploads by itself |
| Connection | WiFi, USB serial | USB serial with one JSON line per second | Simple and reliable. Tested both ways with System.IO.Ports.SerialPort. WiFi stays a later idea |
| Backup | None, a virtual display | Virtual display in WinForms | Same data as the ESP32, so I can work and test without the board, and it is the backup during the defense |

The cost of the separate touch screen is the wiring (16 jumper wires and a breadboard) and calibrating the touch. Both are described in the [Knowledge and Setup report](ProgressRecord_Knowledge_and_Setup_Report.md).

## Sources

- [BitsTransfer module](https://learn.microsoft.com/powershell/module/bitstransfer/), Microsoft Learn
- [Users and network connections (BITS)](https://learn.microsoft.com/windows/win32/bits/users-and-network-connections), Microsoft Learn
- [Win32\_Process class](https://learn.microsoft.com/windows/win32/cimwin32prov/win32-process), Microsoft Learn
- [KeyValues format](https://developer.valvesoftware.com/wiki/KeyValues), Valve Developer Community
- [File.Open method](https://learn.microsoft.com/dotnet/api/system.io.file.open), Microsoft Learn
- [PSSQLite](https://github.com/RamblingCookieMonster/PSSQLite), Warren Frame, GitHub
- [IAudioSessionManager2 interface](https://learn.microsoft.com/windows/win32/api/audiopolicy/nn-audiopolicy-iaudiosessionmanager2), Microsoft Learn
- [Add-Type](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/add-type), Microsoft Learn
- [about\_Remote\_Troubleshooting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote_troubleshooting), Microsoft Learn
- [New-CimSession](https://learn.microsoft.com/powershell/module/cimcmdlets/new-cimsession), Microsoft Learn
- [Get-CimInstance](https://learn.microsoft.com/powershell/module/cimcmdlets/get-ciminstance), Microsoft Learn
- [Monitor Delivery Optimization](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-monitor), Microsoft Learn
- [Add-WindowsCapability](https://learn.microsoft.com/powershell/module/dism/add-windowscapability), Microsoft Learn
- [RunspacePool class](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspacepool), Microsoft Learn
- [Install Hyper-V](https://learn.microsoft.com/windows-server/virtualization/hyper-v/get-started/install-hyper-v), Microsoft Learn
- [SerialPort class](https://learn.microsoft.com/dotnet/api/system.io.ports.serialport), Microsoft Learn
- [Windows Forms](https://learn.microsoft.com/dotnet/desktop/winforms/), Microsoft Learn
- [TFT\_eSPI](https://github.com/Bodmer/TFT_eSPI), Bodmer, GitHub

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
