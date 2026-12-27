# ProgressRecord Design Report: M4, more download sources

Dec 27, 2026 · Nehad

## Purpose

This report covers M4, where Steam and Windows Update were added as download sources next to BITS. Windows Update is followed on every PC, Steam only on Central-PC. The time left now comes from the speed of the download itself. M4 was finished on 27 December 2026 with 532 Pester tests passing in CI. The overview of the whole design is in the [general Design report](ProgressRecord_Design_Report.md), and the several PCs version it builds on is in the [M3 report](ProgressRecord_Design_M3_Report.md).

This report has the main choices, the smaller ones are in the [Decisions appendix](ProgressRecord_Decisions_Appendix.md). Before building the two adapters I measured a real Steam download and a real Windows Update (feasibility test 28), because those numbers decide how the progress is worked out.

## Time left of the download itself

In M3 the time left used the network speed of the whole PC. When something else downloads on the same PC, the time left was too short. Both new adapters needed a better time left, so I built this first.

| Looked at | Kept | Why |
| --- | --- | --- |
| Network speed of the whole PC, bytes of the download itself | Bytes of the download itself over the last 30 seconds, kept per download | It doesn't count other downloads, and it works the same for BITS, Steam and Windows Update, on every PC |
| Going on after a pause, starting again | Starting again after a pause, a restart of the download or a clock set back | The time of a pause would count as a very slow download |

In a test with a 1 GB download and a second download next to it, the time left halfway was 62 seconds against 61 really needed. The old way gave 30 seconds. The big number on the detail screen stays the network speed of the PC, with its caption from M3.

## Steam

Steam keeps an appmanifest file per game, but it only changes at a start, a pause and the end. In M0 I found that the bytes steam.exe writes to the disk follow the download live. In M4 I checked this on a whole download: the writes and the total in the manifest were 0.03% apart.

| Looked at | Kept | Why |
| --- | --- | --- |
| Only the manifest, disk writes of steam.exe | BytesToStage as the total, the disk writes as the live progress, BytesStaged after a pause | The manifest lags behind during a download, at a pause it is right within 0.02% |
| StateFlags for a pause, UpdateResult | UpdateResult | StateFlags stayed the same while paused. UpdateResult became 4 at every pause and 0 at every resume |
| Every game with bytes to download, only downloads Steam started | Only downloads Steam started (flag 1024) | A game that only has an update waiting is not a download, and a shutdown when done would never happen |
| Buttons, no buttons | No buttons | Steam can't be paused cleanly from outside |
| Picking the running download again every round, keeping it until it stops | Keeping it until it stops | A game added to the queue can't take its bytes. In a test where Among Us moved in front of Brawlhalla, no bytes went to the wrong game, and the download that had to make room showed Paused |

StateFlags is a set of flags (1042 = 1024 + 16 + 2), so the adapter checks each flag on its own. Shared parts like the Steamworks redistributables are left out while a game downloads, because the total of the game already holds their bytes. The meaning of the UpdateResult values other than 0 and 4 comes from an unofficial source, so they are not proven.

## Windows Update

Windows Update doesn't use BITS. Its files can be read with Get-DeliveryOptimizationStatus, but the list has no name of the update, and the file size is not what really gets downloaded: a file of 4806 MB was finished at 130 MB.

| Looked at | Kept | Why |
| --- | --- | --- |
| One item per file, one item per PC | One "Windows Update" per PC, Store and Office left out | There is no name per update, and Store and Office use the same list |
| A total from the file size, no total | MB so far and the speed, no percentage, no time left, no buttons | The file size is not the real total |
| Done after 60 seconds of quiet, after 3 minutes | Done after 3 minutes without new bytes and without an unfinished file | The longest gap between two parts was 131 seconds |
| Reading it in the agent round, in the background | In the background, in its own runspace | M0 measured reads of up to 9 seconds |

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Downloading: new bytes
    Downloading --> Waiting: no new bytes for 10 seconds
    Waiting --> Downloading: new bytes
    Waiting --> Done: 3 minutes quiet, no unfinished file
    Done --> Waiting: next update, file without bytes yet
    Done --> Downloading: next update, counts from 0
```

The MB are the sum of the new bytes per file, because finished files drop out of the list and the same file can start again near 0. The adapter contract got an optional Close, so the agent can stop the background read when it stops.

## Over remoting

Windows Update on the other PCs is read over the PSSession that is already open from M3. Steam is only followed on Central-PC. All sources are in one list, for Central-PC and the other PCs, so a new source is one entry.

| Looked at | Kept | Why |
| --- | --- | --- |
| Reading Windows Update in every read of the PC, in the background on that PC | In the background on that PC, every read picks up the last answer | A slow read doesn't make the PC look lost and doesn't hold up a button press |
| Lost for any Windows Update item, lost only for a running download | Lost only for a running download | A PC that goes off while Windows Update only waits is just offline |

The first test with PR-VM01 counted 956 MB where Windows had 492 MB. The cause was two readers asking Delivery Optimization at the same moment. The story is in the [Knowledge and Setup report](ProgressRecord_Knowledge_and_Setup_Report.md).

## Which download the screen shows

In the done-when test a finished Windows Update on Central-PC was not on the screen. When everything was done, the window showed the first source in the list, Steam. The agent now remembers the order in which downloads finished and shows the one that finished last. A download that is missing for one round keeps its place, and at most 50 are kept. A paused or waiting download of a source without buttons comes after the others, so a game that stays paused in Steam for weeks doesn't hide a running BITS download.

## Tests

| Part | How it was tested |
| --- | --- |
| Time left | Pester tests, and by hand with a 1 GB download and a second download next to it |
| Steam | Pester tests with made-up manifests, a replay of the measured download, and by hand with two real downloads, a pause and a queue change |
| Windows Update | Pester tests, a replay of the 746 reads of the measured update (1134.5 MB, the same as a separate sum) |
| Over remoting | Pester tests, and by hand with PR-VM01 listed twice and a PC that doesn't exist, two real updates and the BITS buttons on both PCs |

The done-when test was on 27 December with the real window: Among Us on Central-PC was shown as done with 1.1 GB of 1.1 GB, and a Windows Update on PR-VM01 with 47 MB, where Windows itself said 46.6 MB. A Windows Update on Central-PC was first not on the screen after it finished (258 MB counted), which led to the fix in "Which download the screen shows". The second try was shown with 6.1 MB, the same as Windows. The pull request was reviewed by CodeRabbit, and its three small points were fixed before the merge.

Some cases were never tested for real, for example a big monthly update and an update of a game that is already installed. They are kept on a list to test when the chance comes.

## Sources

- [Monitor Delivery Optimization](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-monitor), Microsoft Learn
- [Win32_Process class](https://learn.microsoft.com/windows/win32/cimwin32prov/win32-process), Microsoft Learn
- [KeyValues format](https://developer.valvesoftware.com/wiki/KeyValues), Valve Developer Community
- [open-steamworks: AppsCommon.h](https://github.com/SteamRE/open-steamworks/blob/master/Open%20Steamworks/AppsCommon.h), SteamRE on GitHub (not official)
- [RunspacePool class](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspacepool), Microsoft Learn

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
