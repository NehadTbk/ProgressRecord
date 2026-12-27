# ProgressRecord Design Report

Dec 27, 2026 · Nehad

## Purpose

This report explains how ProgressRecord is built and why. It gives the problem, the solution and a summary of every choice. The details per milestone are in separate reports:

- [M0 report](ProgressRecord_Design_M0_Report.md): research and feasibility tests, the tools I looked at, tested and kept for every part of the tool
- [M1 report](ProgressRecord_Design_M1_Report.md): the foundation of the module (code structure, contracts, config, logging, CI)
- [M2 report](ProgressRecord_Design_M2_Report.md): one PC end to end (collector, BITS adapter, agent loop, JSON line, virtual display, dry run)
- [M3 report](ProgressRecord_Design_M3_Report.md): several PCs (list of PCs and credentials, the poller, online status, actions on other PCs, the overview screen)
- [M4 report](ProgressRecord_Design_M4_Report.md): more download sources (time left of the download itself, Steam, Windows Update, Windows Update on the other PCs)
- A new report is added when each next milestone is done

The full list of choices is in the [Decisions appendix](ProgressRecord_Decisions_Appendix.md), and the commands and results of every test are in the [Feasibility tests appendix](ProgressRecord_Feasibility_Tests_Appendix.md).

## Where to find what

This table shows for every criterion of the rubric where the proof is.

| Criterion | Where to find it | What it shows |
| --- | --- | --- |
| Analysis | [Analysis report](ProgressRecord_Analysis_Report.md) | The infrastructure of a classroom or small office, how downloads work there today, the remoting tests and a SWOT |
| Design | This report, the milestone reports, the [Decisions](ProgressRecord_Decisions_Appendix.md) and [Feasibility tests](ProgressRecord_Feasibility_Tests_Appendix.md) appendices | What I looked at, tested and kept for every part, and why |
| Knowledge acquisition | [Knowledge and Setup report](ProgressRecord_Knowledge_and_Setup_Report.md), [M4 report](ProgressRecord_Design_M4_Report.md) (measuring Steam and Windows Update first) | What I had to learn, the problems I ran into and how I solved them, and how I measured an unknown source before building on it |
| Usability | README (How to use it), [M2 report](ProgressRecord_Design_M2_Report.md) (virtual display, dry run), [M3 report](ProgressRecord_Design_M3_Report.md) (overview screen), [M4 report](ProgressRecord_Design_M4_Report.md) (time left of the download itself) | One command to start, one window with all PCs and buttons, a time left that isn't fooled by other downloads, and log messages that say how to fix a connection |
| Robust | [M1 report](ProgressRecord_Design_M1_Report.md) (config, logging and errors), [M3 report](ProgressRecord_Design_M3_Report.md) (online status, actions), [M4 report](ProgressRecord_Design_M4_Report.md) (slow and wrong reads of Windows Update) | A wrong config is refused, one failure never stops the agent, a PC that is off never holds up the others, and a slow or wrong read of a source is caught |
| Extensibility | [M1 report](ProgressRecord_Design_M1_Report.md) (adapters and rules), [M2 report](ProgressRecord_Design_M2_Report.md) (BITS adapter, display), [M4 report](ProgressRecord_Design_M4_Report.md) (Steam and Windows Update adapters, one list of sources) | A new source or automation is one new file, a new source is one entry in the list of sources, and another PC is one entry in the config |
| Best practices / structure | [M1 report](ProgressRecord_Design_M1_Report.md) (project structure, CI, protected main branch, code review), the code in `src` | Public and Private functions, one function per file, PSScriptAnalyzer on every push, a protected main branch, and pull requests reviewed by CodeRabbit |
| Testing | The `tests` folder, [M1 report](ProgressRecord_Design_M1_Report.md) (CI), the Tests part of the M2, M3 and M4 reports | Pester tests with mocks that run on every push and must be green before a merge into main, and tests by hand on Central-PC and PR-VM01 |

## The problem in short

The progress of a download is hidden in the program doing it (Steam, Windows Update, BITS, ...). Every program shows it in its own way, and there is no overview across several PCs. In a classroom or office that means walking to every PC to see what is still running, PCs that stay on for hours after a download or shut down in the middle of an install, and downloads that take bandwidth during a class or a call. The Analysis report describes this infrastructure in more detail, with a SWOT analysis.

## The solution

One central PC runs a PowerShell agent that follows the downloads on several PCs through PowerShell Remoting. It shows the progress live on a small ESP32 touch screen and on a virtual display (a WinForms window), and it runs automations, like shutting a PC down when everything is done or pausing downloads during a game or call.

The agent is built from four parts:

- **Collector:** network and disk speed per PC, the peak speed, and the bytes of every download over the last 30 seconds for its time left.
- **Adapters:** one per download source. Every adapter offers the same functions (get progress, pause, resume, cancel) and says which ones it supports. An adapter that keeps something open, like a background read, also has a Close.
- **Rule engine:** every automation is a condition ("microphone in use", "all downloads done") and an action ("pause", "shut down"). The rules are read from the JSON config.
- **Display link:** sends one JSON line per second to the ESP32 over USB serial and reads the touch buttons back.

```mermaid
flowchart LR
    CIM["CIM counters<br/>network, disk speed"]
    subgraph Sources["Download sources"]
        Steam
        BITS
        DO["Windows Update<br/>Delivery Optimization"]
    end
    PCs["Other PCs<br/>CIM sessions and PSSessions"]
    subgraph Agent["PowerShell agent"]
        Collector["Collector<br/>speeds, peak, time left per download"]
        Adapters["Adapters<br/>one per source: progress, pause, cancel"]
        Rules["Rule engine<br/>condition plus action, one file per rule"]
        Link["Display link<br/>JSON line per second, USB serial"]
    end
    UI["Settings UI<br/>tray window, planned (M7)"] --> Config["Config file<br/>JSON, live reload planned (M7)"]
    ESP["ESP32 display<br/>screen with touch buttons"]
    Virtual["Virtual display<br/>WinForms, same view"]

    CIM --> Collector
    PCs --> Collector
    PCs --> Adapters
    Sources --> Adapters
    Collector --> Rules
    Adapters --> Rules
    Rules -->|pause, cancel| Adapters
    Config --> Rules
    Rules -->|display data| Link
    Link <-->|data out, buttons back| ESP
    Link <--> Virtual
```

A new download source or a new automation is one new file, because every adapter and every rule follows the same structure. Both can be tested on their own in Pester, with mocked sources and fake conditions.

## Ideas I dropped

My first idea was a tool to build flows from blocks and start them with a button. I dropped it because the scope was hard to limit, it needed a lot of UI work, and flows that control other apps break on timing and focus. The block idea came back in ProgressRecord as the adapters and rules.

Other things I tested and didn't keep are in the M0 report: the Steam appmanifest for live progress, Get-Counter, the registry for call detection, the folder list for browser downloads and the CH340 board.

## Summary

| Part | Kept | Rejected after testing | Details |
| --- | --- | --- | --- |
| Progress | BITS cmdlets, Steam disk writes plus appmanifest, Delivery Optimization through a PSSession, file size for browsers | Steam appmanifest for live progress, folder list size, browser database, BITS for Windows Update, Delivery Optimization's own speed | [M0 report](ProgressRecord_Design_M0_Report.md) |
| Speeds | CIM classes | Get-Counter | [M0 report](ProgressRecord_Design_M0_Report.md) |
| Calls and games | Core Audio, Steam RunningAppID plus a list of game processes | Registry (ConsentStore), launchers on the game list, Game Bar | [M0 report](ProgressRecord_Design_M0_Report.md) |
| Other PCs | Workgroup remoting over HTTP, 5.1 on the other PCs, PowerShell 7 centrally, scheduled task to keep a PC awake, CimSessions in a RunspacePool | powercfg sleep timer, one Get-CimInstance call for all PCs, Start-ThreadJob | [M0 report](ProgressRecord_Design_M0_Report.md) |
| Display | ESP32 with CP210x and touch screen, USB serial, virtual display | CH340 board | [M0 report](ProgressRecord_Design_M0_Report.md) |
| Setup | Setup script, GitHub Actions on Windows | Docker (not tested, can't reach the hardware) | [M1 report](ProgressRecord_Design_M1_Report.md) |
| Foundation | Hashtable adapters and rules with check functions, JSON Schema plus PowerShell checks, last valid config on disk, one log function, Invoke-Safely, CI with PSScriptAnalyzer and Pester | PowerShell classes, only PowerShell checks for the config | [M1 report](ProgressRecord_Design_M1_Report.md) |
| One PC end to end | Formatted CIM classes, network in Mbps and disk in MB/s, virtual adapters left out, BITS adapter split into small functions, one focus download, JSON line with the buttons and the download id, display shape with Send and Receive, window in its own STA runspace that only reads the JSON line, one function for every adapter action with -WhatIf | Raw counters with own math, sum of all adapters, totals of all downloads, all 60 values in every line, the window in the agent's runspace, refusing to start without admin | [M2 report](ProgressRecord_Design_M2_Report.md) |
| Several PCs | One file per PC with the credential (DPAPI), a poller that never waits for another PC, a CimSession and a PSSession per PC, runspaces without the FileSystem provider that stay open, status online, offline or lost, an action queue per PC, an overview with the details after a click | Password in the config, waiting up to 3 seconds per round, one Invoke-Command per PC, a second PSSession for actions, offline after 3 missed rounds, the busiest PC as the first detail | [M3 report](ProgressRecord_Design_M3_Report.md) |
| More download sources | Time left from the bytes of the download itself, Steam from the disk writes of steam.exe with the manifest at a pause, UpdateResult for a pause, Windows Update as one item per PC with MB and speed, done after 3 minutes of quiet, slow reads in the background, one list of sources, Steam only on Central-PC, the download that finished last on the screen | Network speed of the whole PC for the time left, only the manifest, StateFlags for a pause, a total from the file size, done after 60 seconds, reading Windows Update in the agent round | [M4 report](ProgressRecord_Design_M4_Report.md) |

## Sources

The sources for each part are listed in the milestone reports. The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
