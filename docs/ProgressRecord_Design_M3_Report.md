# ProgressRecord Design Report: M3, several PCs

Dec 25, 2026 · Nehad

## Purpose

This report covers M3, the step from one PC to several. The agent on my own PC (Central-PC) now follows the downloads on other PCs too, shows them in one overview, tells me which PC is online, offline or lost, and can pause, resume and cancel a download on another PC from the window. M3 was finished on 25 December 2026 with 395 Pester tests passing in CI. The overview of the whole design is in the [general Design report](ProgressRecord_Design_Report.md), and the one PC version it builds on is in the [M2 report](ProgressRecord_Design_M2_Report.md).

This report has the main choices, the smaller ones are in the [Decisions appendix](ProgressRecord_Decisions_Appendix.md). I test with a Hyper-V VM (PR-VM01). A second VM would use too much RAM now, so PR-VM01 is listed twice in the PC list when I need two other PCs. The test with two real other PCs comes at the end of the project.

## Credentials

Each other PC has its own file with the username and password, written by the command Save-ProgressRecordCredential.

| Looked at | Kept | Why |
| --- | --- | --- |
| Password in the config, Windows Credential Manager, one file per PC with Export-Clixml | One file per PC | Windows encrypts the password (DPAPI), so only my user on this PC can read it. Nothing secret is in the config or the repo, and it needs no extra module |
| Loading the files once at start-up, reading the file at every connect | Reading it at every connect | A credential that is saved again works without restarting the agent |

Without a file the agent uses its own Windows login, which is enough in a domain. A damaged file only keeps that one PC offline.

## The poller

The agent loop must keep its one second rhythm for Central-PC, even when another PC is slow or switched off. In M0 I found that one hanging PC can block a query to all PCs for over three minutes, so the poller works in the background. Every round it picks up the answers that are ready and starts a new read for each PC that is due. It never waits for another PC.

| Looked at | Kept | Why |
| --- | --- | --- |
| Wait up to 3 seconds for every PC in each round | Never wait, pick up what is ready | With PR-VM01 in the list, the part for the other PCs took about 0.5 ms per round on average |
| One Invoke-Command per PC for everything | One CimSession (speeds) and one PSSession (BITS) per PC, both kept open | BITS has no -CimSession, so it needs the PSSession. A failing BITS read never costs the speeds |
| A warm-up query per runspace, a session state with the whole module | Runspaces without the FileSystem provider, with only the functions they need | Opening a runspace went from about 3.9 seconds to 11 ms |
| A pool that shrinks when it is idle | A pool of a fixed size, 2 runspaces per PC | PowerShell closes idle runspaces after 15 minutes, and the sessions in them too |

How I found the causes of the last two is in the [Knowledge and Setup report](ProgressRecord_Knowledge_and_Setup_Report.md).

The code that runs on the other PCs is in its own folder. CI checks it with extra analyzer rules for Windows PowerShell 5.1. A test file with `??` and `Get-Uptime` showed that wrong syntax and missing cmdlets are both caught.

## Online status

Every PC is online, offline or lost. Lost means the PC stopped answering while its last answer showed an unfinished download. An offline or lost PC keeps its last known download on the screen, without a speed or buttons.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Offline
    Offline --> Online: answers
    Online --> Offline: stops answering, no unfinished download
    Online --> Lost: stops answering during a download
    Lost --> Online: answers again
```

| Looked at | Kept | Why |
| --- | --- | --- |
| Offline after 3 missed rounds | Offline after 10 seconds without an answer | A fixed time doesn't depend on the read interval |
| One time limit for everything | 10 seconds for a read, 30 for the first read after connecting, 60 for connecting | Windows can need about 8 seconds to load its speed counters, and New-CimSession took up to 42 seconds to fail |
| Always connecting again every 30 seconds | Every 30 seconds, but after a refused login every 15 minutes, or right away when the credential is saved again | New Windows 11 installs lock an account after 10 wrong passwords in 10 minutes |
| The Windows error text | The error code | Windows texts are translated, error codes are not. The log tells name not found, no answer and login refused apart, and says how to fix it |

In the tests PR-VM01 showed as offline about 16 to 18 seconds after pausing it or switching it off. It was back online 11 to 12 seconds after resuming, and about 156 seconds after a cold start, because Windows was still starting up.

## Actions on other PCs

Pause, resume and cancel on another PC go through the same function as on Central-PC, so the dry run works the same way. My tests showed that a PSSession does one thing at a time: a second command on a busy session fails with "The session availability is Busy". So every PC has a queue. An action waits for the read that is running and goes before the next one. The diagram shows a normal read first, and then a press on Pause.

```mermaid
sequenceDiagram
    participant A as Agent loop<br/>(Central-PC)
    participant P as Background pool
    participant V as PR-VM01
    A->>P: Start a read
    P->>V: Ask speeds and BITS jobs
    Note over A: Goes on with its own<br/>rounds, never waits
    V-->>P: Answer
    A->>P: Pick up the answer in the next round
    Note over A: Pause is pressed and<br/>waits in the queue of PR-VM01
    A->>P: Send the pause when no read is running
    P->>V: Pause the BITS job
    V-->>P: Done
    A->>P: Read again right away
```

| Looked at | Kept | Why |
| --- | --- | --- |
| A second PSSession only for actions | One session with a queue | A second session is another connection to open, watch and close per PC, to win about a second |
| Keeping a press until the PC is back | Drop it after 10 seconds, or when the PC stops answering | A cancel could otherwise happen an hour after the press |
| Trying an action again | Try it once | The action may have worked already. The next read shows it |

In the test with PR-VM01 every action showed "done" in the log 1.0 to 1.4 seconds after the press.

## Overview and detail screen

The virtual display opens on an overview with one row per PC. A click on a row shows the details of that PC, and the Back button returns to the overview. I kept the design minimal for now.

The JSON line keeps its old keys, which are now about the chosen PC. Two keys are new: `pc` (its name) and `pcs` (a short summary of every PC). The display sends one new command, `SHOW <pc>`. The ESP32 can ignore keys it doesn't know, so the same line can go to it later.

| Looked at | Kept | Why |
| --- | --- | --- |
| The busiest PC as the first detail | Central-PC before a click | The busiest PC can change every second and the screen would jump |
| Finding the PC from the download id | The buttons act on the chosen PC, and the id must still be its current download | A press always belongs to what is on the screen |
| Stopping the agent when a round fails | Log it and go on, and every step catches its own errors | One error shouldn't end the agent. A review showed that a waiting Cancel could otherwise run minutes later |

## Tests

| Part | How it was tested |
| --- | --- |
| PC list and credentials | Pester tests, and by hand: no file, a good file and a damaged file |
| Poller and status | Pester tests with sessions and the pool mocked, by hand with PR-VM01 listed twice: a 20 minute run, pausing it and switching it off |
| Actions | Pester tests, by hand with a 10 GB download on PR-VM01 |
| Overview | Pester tests of the view and the JSON line, the window code with five made-up PCs, and by hand with the real window |

The full test by hand was on 25 December, with a 10 GB download on both PCs and the real window. Pause, resume and cancel worked on both PCs. PR-VM01 became lost 10 seconds after I switched it off and came back online by itself. The agent stopped cleanly when I closed the window after 835 rounds. PSScriptAnalyzer finds nothing.

The tests with the 10 GB download also showed two problems: the agent stopped on downloads over 2 GB, and a pause seemed not to work. Both are solved and described in the [Knowledge and Setup report](ProgressRecord_Knowledge_and_Setup_Report.md). Showing the speed of the download itself is left for later.

## Sources

- [New-CimSession](https://learn.microsoft.com/powershell/module/cimcmdlets/new-cimsession), Microsoft Learn
- [RunspacePool class](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspacepool), Microsoft Learn
- [Export-Clixml](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/export-clixml), Microsoft Learn
- [Import-Clixml](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/import-clixml), Microsoft Learn
- [How to: Use Data Protection](https://learn.microsoft.com/dotnet/standard/security/how-to-use-data-protection), Microsoft Learn
- [about_Remote_Troubleshooting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote_troubleshooting), Microsoft Learn
- [Enable-PSRemoting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/enable-psremoting), Microsoft Learn
- [Account lockout policy](https://learn.microsoft.com/en-us/windows/security/identity-protection/account-lockout-policy), Microsoft Learn

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
