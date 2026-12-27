# ProgressRecord Knowledge and Setup Report

Dec 27, 2026 · Nehad

## Purpose

This report shows what I had to learn to build ProgressRecord, the problems I ran into and how I solved them. The last part describes the development environment, so the setup can be repeated on another PC. I keep it up to date while I work.

The numbers between brackets refer to the [Decisions](ProgressRecord_Decisions_Appendix.md) and [Feasibility tests](ProgressRecord_Feasibility_Tests_Appendix.md) appendices.

## What I had to learn

I tested the risky parts with small scripts first, before building them into the module. The commands and results are in the [Feasibility tests appendix](ProgressRecord_Feasibility_Tests_Appendix.md).

| Topic | What I learned | Where I use it |
| --- | --- | --- |
| BITS | A job only downloads while its owner is signed in. BITS gives no speed, so I work it out from the bytes. A job that comes back over remoting is only a copy, so pausing has to run on the PC itself | BITS adapter (M2), actions on other PCs (M3) |
| PowerShell Remoting | What a workgroup needs (Enable-PSRemoting, a Private network, TrustedHosts, a local account), that it lands in Windows PowerShell 5.1, and that a PSSession does one thing at a time | Following other PCs (M3) |
| CIM | The class names are the same in every Windows language, unlike the counter names of Get-Counter. One PC that hangs can block a query to all PCs for over 3 minutes | Collector (M2), poller (M3) |
| Runspaces | A window needs its own STA runspace to stay responsive. A RunspacePool reads several PCs at the same time, but it closes free runspaces, and the sessions opened in them, after 15 minutes | Virtual display (M2), poller (M3) |
| DPAPI | Export-Clixml encrypts a password so only the same user on the same PC can read it | Credentials for the other PCs (M3) |
| Delivery Optimization | Windows Update doesn't use BITS. Its progress can be read through a PSSession, but the file size it gives is not the real total, the same file can start again from 0, and two reads at the same moment can give wrong numbers | Windows Update adapter (M4) |
| Steam files | The appmanifest of a game holds its name and total, but only changes at a start, a pause and the end. StateFlags is a set of flags, and UpdateResult shows a pause. The bytes steam.exe writes to the disk follow the download live | Steam adapter (M4) |
| Core Audio (COM) | How to call a Windows interface from PowerShell with a bit of C# through Add-Type, to see which program uses the microphone | Tested in M0, for the pause during a call (M5) |
| ESP32 and serial | Wiring a screen over SPI, the boot modes of the board, and talking to it from PowerShell with the SerialPort class | Tested in M0, for the physical display (M6) |
| Pester, PSScriptAnalyzer and GitHub Actions | Testing without real downloads or PCs by using mocks, checking code for 5.1, and running it all on every push | Every milestone |

## Problems while building the agent

### Decimal commas in the logs

My PC runs Dutch Windows, so numbers in the logs came out with a decimal comma. That breaks any line that a script has to read back. I saw it first in an M0 test and fixed it when I wrote the log function: every number and time in the logs uses the invariant culture (decision 54).

### Review comments on the M1 pull request

The pull request that closed M1 got 10 review comments, and they were real problems. For example, a command that failed halfway still passed on part of its output, the error codes of programs were not checked, and a crash while saving could leave a broken copy of the config. I fixed all of them before merging, and the tests went from 81 to 97.

### Speed numbers that seemed too high

During the first collector test, `Get-NetAdapterStatistics` showed about 230 Mbps against 149 Mbps for the collector. The cause was my own test loop. Each round took 1.05 to 2 seconds instead of 1, so the difference per round was larger than I thought. Per real second the numbers were within 1% of each other (feasibility test 17).

The test servers I used in M0 no longer answered during this test, so all downloads now come from `proof.ovh.net`.

### A slow start in the pool: drive D:

The first rounds of the pool that polls the other PCs took 4 to 12 seconds, and that was still open after M0. My first guess was that every runspace loads the CIM cmdlets on first use. That was not it. Opening a runspace also checks every drive, and drive D: on Central-PC, a 930 GB partition that Windows can't read, doesn't answer. That cost about 3.9 seconds for every runspace. The pool now makes its runspaces without the FileSystem provider and loads only what it needs. Opening a runspace takes 11 ms and no warm-up is needed (decision 107, feasibility test 23).

### Runspaces that close after 15 minutes

In a review of the poller code I was told that PowerShell closes free runspaces above the minimum after 15 minutes. The CimSession and the PSSession that were opened inside such a runspace would close with it. I tested this on Central-PC with the cleanup time shortened to 8 seconds and a pool of 2. With a minimum of 1, both sessions of one runspace were closed. With a minimum of 2, all four kept working. So the pool now keeps all its runspaces open (decision 111). Later a 20 minute run with PR-VM01 stayed online the whole time, also after the real 15 minutes (feasibility test 24).

### The agent stopped on downloads over 2 GB

During the test of the buttons for PR-VM01 I used a 10 GB download for the first time, and the agent stopped. With more than 2147483647 bytes left, `[math]::Max(0, ...)` picks the Int32 version, and the number doesn't fit. The bug was in the code since M2, but every test download before was 1 GB. I fixed it and kept the 10 GB file for the tests (feasibility test 25).

### A pause that seemed not to work

In the full M3 test I paused the download on Central-PC while PR-VM01 was downloading, and the speed stayed at about 136 Mbps. The log and the status showed that the pause did work. The speed is that of the whole PC, and PR-VM01 uses the network card of Central-PC through the Default Switch. I added the caption "Network speed of this PC" to the window, so the number can't be read as the speed of the download (decision 137, feasibility test 27).

### Windows Update counted twice

In the first test of Windows Update on PR-VM01 I listed PR-VM01 twice, like in M3. The two entries showed 956 and 1046 MB, while my own recording of the same update had 492 MB. Each entry reads Delivery Optimization on its own, so two reads often came at the same moment. Then Windows can give 0 bytes for a file, or fail with "Retreiving file information failed" (the typo is from Windows). The adapter took the 0 as a file that started over, so when the real number came back, all its bytes were counted a second time.

A file can really start over from 0, I saw that in the M4 measurements, so I couldn't just ignore every drop. Now a sudden 0 is skipped and a failed read is tried 3 times. In 600 live reads with 10 wrong zeros, none was counted. A review found one more case: a wrong 0 in the very first read could make up a download that never happened. That is fixed too (decisions 162 and 163, feasibility test 32).

### A finished update that didn't show

In the done-when test of M4 I downloaded a Windows Update on Central-PC and didn't see it in the window. The log showed that the agent had counted 258 MB and marked it Done. When every download is finished, the window picked the first source in the list, and that was Steam with a game from an earlier test. The agent now remembers in which order downloads finished and shows the one that finished last. A second try was shown with 6.1 MB, the same as Windows itself (decision 164, feasibility test 33).

## Problems with the display hardware

### Uploading to the ESP32

Every upload to the first board (with a CH340 USB chip) failed with "Wrong boot mode detected (0x13)", unless I held the BOOT button. I ruled out the causes one by one:

- **The wiring:** GPIO 2 helps to choose the boot mode and my plan used it for the screen, so I moved that line to GPIO 27. No change.
- **The driver:** it was the official one from WCH.
- **The board:** a second board from the same pack, with nothing connected, gave the same error.
- **The upload tool:** an older esp32 package (2.0.17) with an older version of the tool gave the same error too.

That left the reset circuit of this type of board. I ordered a board with a CP210x chip, and that one uploads without pressing anything. I stayed on package 2.0.17, because there are open reports of TFT\_eSPI crashing with newer versions.

### A white screen

The first time I uploaded an example, the backlight came on but the screen stayed white. That means the screen gets power but no data. A photo of the header showed why: the wires had shifted one pin along the row, so DC was not connected at all. I made a wiring diagram with the real pin positions, rewired with one wire per pin, and the example worked.

### Touch

The touch chip shares three lines with the screen (D18, D19 and D23), and only one wire fits on each pin. A breadboard joins those lines, the other wires go directly from pin to pin, 16 wires in total. After the first calibration the dots appeared next to where I pressed. I ran it again, pressed exactly on the tips of the arrows, and saved the numbers for the firmware: calData = { 286, 3597, 245, 3492, 7 }. They only count for rotation 1 (landscape).

### Talking to the board from PowerShell

This was the riskiest part of the plan, so I tested it with a small sketch that sends back every line it gets, and sends PAUSE when the BOOT button is pressed. The first try failed with "Access to the path 'COM3' is denied", because Arduino IDE still had the port open and only one program can use it at a time. After closing Arduino IDE it worked in both directions:

```powershell
$port = [System.IO.Ports.SerialPort]::new('COM3', 115200)
$port.NewLine = "`n"
$port.Open()
Start-Sleep -Seconds 2
$port.WriteLine('{"net":133.9,"status":"downloading"}')
Start-Sleep -Milliseconds 200
$port.ReadExisting()   # got: {"net":133.9,"status":"downloading"}
# BOOT pressed
$port.ReadExisting()   # PAUSE
$port.Close()
```

## Problems with the test VM

To test remoting I needed a second PC, so I set up a Hyper-V VM called PR-VM01 with Windows 11 Enterprise (evaluation) in a workgroup.

- **Turning on Hyper-V** with `Enable-WindowsOptionalFeature` failed in PowerShell 7 with "Class not registered". The DISM cmdlets only load in Windows PowerShell 5.1, so I did this part in 5.1 as admin.
- **Starting from the ISO** needs a key press, but the keyboard didn't reach the VM at that moment. I wrote Windows straight onto the virtual disk with `Expand-WindowsImage` and made it bootable with `bcdboot`.
- **Adding PR-VM01 to TrustedHosts** gave "The client cannot connect to the destination". The `WSMan:` drive needs the WinRM service, which is off by default on Windows 11. After `Start-Service WinRM` it worked. My own PC doesn't need Enable-PSRemoting, because no other PC connects to it.
- **Managing the VM** needed an admin window every time, until I added my user to the local Hyper-V Administrators group.

## Development environment

My main PC runs Windows 11 (build 26100).

| Tool | Version | What I use it for |
| --- | --- | --- |
| PowerShell 7 | 7.6.7 | The agent on the central PC |
| Git and GitHub Desktop | Git 2.55.0 | Commits and pushes |
| VS Code | | Writing code, with the PowerShell and Pester Tests extensions |
| Pester | 6.2.0 | Unit tests |
| PSScriptAnalyzer | | Code rules, also for the 5.1 code |
| Arduino IDE 2 | esp32 package 2.0.17, TFT\_eSPI 2.5.43 | Firmware of the display |
| Hyper-V | | PR-VM01, the second PC for the remoting tests |
| Obsidian | | Notes and reports in plain Markdown, with Mermaid diagrams that GitHub also shows |

**PowerShell 7 or 5.1.** I chose 7 because it is faster and still gets updates. First I checked whether the two parts I can't do without also work there, and both did:

```powershell
Import-Module BitsTransfer
[System.IO.Ports.SerialPort]::GetPortNames()
```

**Execution policy.** I set it to RemoteSigned for my own user. That runs my own scripts but still blocks unsigned scripts from the internet, so it is safer than turning the check off.

**Pester.** Windows comes with the old version 3.4.0. I installed version 6 next to it for PowerShell 7, and PowerShell loads the newest one.

**First test.** Before building anything I made the project structure and one smoke test that imports the module. The first run said `Tests Passed: 0`, because I hadn't saved the file yet in VS Code. After that it passed, which showed that Pester, the manifest and the loader work together.

### Setup script for another PC

I also work on a second PC, so I wrote `Setup-DevEnvironment.ps1` in the root of the repository. It installs PowerShell 7, Git, VS Code and Arduino IDE 2 with winget and skips anything that is already installed. Then it sets the execution policy, installs Pester and PSScriptAnalyzer and adds the VS Code extensions. After cloning the repository I only have to run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Setup-DevEnvironment.ps1
```

`-ExecutionPolicy Bypass` is only needed for this first run, because a fresh PC doesn't allow scripts yet. With `-SkipArduino` it leaves out Arduino IDE on a PC where the display will never be connected.

## Sources

- [Installing PowerShell on Windows](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows), Microsoft Learn
- [about\_Execution\_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies), Microsoft Learn
- [Use WinGet to install and manage applications](https://learn.microsoft.com/windows/package-manager/winget/), Microsoft Learn
- [PowerShell in Visual Studio Code](https://code.visualstudio.com/docs/languages/powershell), Visual Studio Code docs
- [Pester installation](https://pester.dev/docs/introduction/installation), pester.dev
- [PSScriptAnalyzer overview](https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview), Microsoft Learn
- [Arduino IDE download](https://www.arduino.cc/en/software), Arduino
- [Installing the ESP32 Arduino core](https://docs.espressif.com/projects/arduino-esp32/en/latest/installing.html), Espressif
- [Boot Mode Selection](https://docs.espressif.com/projects/esptool/en/latest/esp32/advanced-topics/boot-mode-selection.html), esptool documentation, Espressif
- [CH340 driver](https://www.wch-ic.com/downloads/CH341SER_EXE.html), WCH
- [CP210x driver](https://www.silabs.com/developer-tools/usb-to-uart-bridge-vcp-drivers), Silicon Labs
- [TFT\_eSPI](https://github.com/Bodmer/TFT_eSPI), Bodmer, GitHub
- [ArduinoJson](https://arduinojson.org), Benoit Blanchon
- [SerialPort class](https://learn.microsoft.com/dotnet/api/system.io.ports.serialport), Microsoft Learn
- [Library not working with esp32 Arduino core > 2.0.14 (issue 3329)](https://github.com/Bodmer/TFT_eSPI/issues/3329), TFT\_eSPI, GitHub
- [Obsidian](https://obsidian.md), Obsidian

The sources for remoting, CIM, runspaces, DPAPI and the other topics of the agent are in the Design reports. The full list for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
