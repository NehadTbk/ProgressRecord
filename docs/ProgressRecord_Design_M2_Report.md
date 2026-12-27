# ProgressRecord Design Report: M2, one PC end to end

Dec 19, 2026 · Nehad

## Purpose

This report covers M2, the first version that works from download to screen on one PC. A BITS download on my own PC shows up in the virtual display and can be paused, resumed and cancelled from it. M2 was finished on 19 December 2026 with 217 Pester tests passing in CI. The overview of the whole design is in the [general Design report](ProgressRecord_Design_Report.md), and the foundation it builds on is in the [M1 report](ProgressRecord_Design_M1_Report.md).

This report has the main choices, the smaller ones are in the [Decisions appendix](ProgressRecord_Decisions_Appendix.md).

## Collector

The collector measures the network and disk speed of a PC every second and keeps the last 60 network speeds.

| Looked at | Kept | Why |
| --- | --- | --- |
| Win32_PerfRawData with my own math, Win32_PerfFormattedData | Formatted classes | Both gave the same 149 Mbps during a test download, and the formatted classes need no extra math |
| Sum of all network adapters, only the busiest one, sum without virtual adapters | Sum without virtual adapters | Hyper-V switches and VPN tunnels carry the same traffic as the real adapter, so it would be counted twice. My PC has two VPN adapters and a Hyper-V switch |
| Time left from the current speed, from the average of the last 30 seconds | The average | The time left doesn't jump around |

I checked the collector against Get-NetAdapterStatistics during a 1 GB download, and both gave about 149 Mbps. The formatted classes miss very short bursts of 1 to 2 seconds, which doesn't matter for downloads.

## BITS adapter

The BITS adapter is the first real adapter on the adapter contract from M1. It is split into small functions that read the jobs, turn a job into a progress item, and pause, resume or cancel a job. The parts that touch BITS are written for Windows PowerShell 5.1, so the same code can run on the other PCs in M3.

| Looked at | Kept | Why |
| --- | --- | --- |
| Finding a download by its name | By its id (the JobId of BITS) | Names don't have to be unique, so a button could reach the wrong download |
| Reading a speed from BITS | The change in bytes since the last read, divided by the time | BITS gives no speed |
| Showing every job BITS knows | A finished job only when the adapter saw it unfinished before | Old finished jobs of other programs, like Edge updates, stay hidden |
| Refusing to start without admin | Following only the jobs of the current user | The agent also works in a normal window. As admin it follows every user |

## Agent loop and the JSON line

Start-ProgressRecord is the first public command. Every second it runs one round: measure the speeds, read the downloads, build the JSON line, send it to the display and handle the buttons. Every step runs through Invoke-Safely from M1, so a broken adapter or display never stops the loop. The loop only waits for what is left of the second, so a slow round doesn't push the next one back.

```json
{"net":149.6,"peak":149.8,"disk":1.7,"dlDone":125.2,"dlTotal":1024.0,"install":-1,"eta":51,"status":"downloading","name":"PR-test","id":"7125c1fa-...","actions":["Pause","Cancel"],"dryRun":false}
```

The keys have a fixed order and numbers always have a decimal point, so the ESP32 can read the same line later. An unknown value is -1, like PercentComplete in a ProgressRecord.

| Looked at | Kept | Why |
| --- | --- | --- |
| Totals of all downloads, one focus download | One: the unfinished download with the most bytes left | The buttons need one target |
| Letting the display decide which buttons to show | The agent sends only the buttons that make sense now | The display stays simple, all logic is in PowerShell |
| Button presses without an id, with the id of the download on the screen | With the id | The focus can change between the click and the next round. A press for another download is ignored and logged |

A display is a hashtable with Name, Send and Receive. The console, the virtual display and later the ESP32 have the same shape, so the agent doesn't know which one it talks to.

## Virtual display

The virtual display is a WinForms window with the speeds, the download and install bars, the time left, a 60 second graph and the buttons.

| Looked at | Kept | Why |
| --- | --- | --- |
| The window in the agent's own runspace, its own STA runspace | Own STA runspace | A CIM query takes about 300 ms. In the same runspace the window would freeze while the agent waits |
| The window reads the agent's objects, the window only reads the JSON line | Only the JSON line | Whatever the window shows right, the ESP32 can show too, because it gets the same line |

```mermaid
flowchart LR
    CIM["CIM counters"] -->|speeds| Agent
    BITS["BITS"] -->|progress| Agent
    subgraph PS["One PowerShell process"]
        Agent["Agent loop<br/>one round per second"]
        Window["Window<br/>own STA runspace"]
        Agent -->|"queue 1: JSON lines"| Window
        Window -->|"queue 2: button presses with the id"| Agent
    end
    Agent -->|"pause, resume, cancel"| BITS
```

The window talks to the agent through two thread-safe queues, one for the JSON lines and one for the button presses. One function turns a JSON line into what the window shows, so Pester can test what is on the screen without opening the window. My first test of the window showed that an error opens the WinForms "unhandled exception" dialog, which blocks the window. Now the error is logged, and one that can't be handled closes the window cleanly.

## Dry run

Pause, resume and cancel only go through one function, Invoke-AdapterAction. With -WhatIf it only logs "Dry run, would Pause". Start-ProgressRecord -DryRun overrides the setting in the config, and -WhatIf also means dry run, as PowerShell users expect. Building this found a bug in the agent loop: before it, the buttons acted for real even in a dry run.

## Tests

| Part | How it was tested |
| --- | --- |
| Collector | Pester tests with mocked CIM, by hand against Get-NetAdapterStatistics during a 1 GB download |
| BITS adapter | Pester tests with mocked BITS cmdlets, by hand: read, pause, resume, cancel and an unknown job |
| Agent loop | Pester tests with fake adapters and displays, by hand: 8 rounds during a download, one correct line per round |
| Virtual display | Pester tests of the view function, by hand with a real download: buttons, Ctrl+C and closing the window |
| Dry run | Pester tests, by hand: in a dry run the download kept going, in a real run every button worked |

One round takes about 550 ms on my PC, almost all of it the two CIM queries. That is why several PCs in one round need the RunspacePool from the M0 tests. The pull request into main was reviewed and all findings were fixed before the merge. One of them was the id in the button presses.

## Sources

- [Get-CimInstance](https://learn.microsoft.com/powershell/module/cimcmdlets/get-ciminstance), Microsoft Learn
- [BitsTransfer module](https://learn.microsoft.com/powershell/module/bitstransfer/), Microsoft Learn
- [Everything you wanted to know about ShouldProcess](https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-shouldprocess), Microsoft Learn
- [Windows Forms](https://learn.microsoft.com/dotnet/desktop/winforms/), Microsoft Learn
- [ConcurrentQueue class](https://learn.microsoft.com/dotnet/api/system.collections.concurrent.concurrentqueue-1), Microsoft Learn
- [Runspace.ApartmentState property](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspace.apartmentstate), Microsoft Learn
- [ScriptBlock.GetNewClosure method](https://learn.microsoft.com/dotnet/api/system.management.automation.scriptblock.getnewclosure), Microsoft Learn
- [ProgressRecord class](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.progressrecord), Microsoft Learn

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
