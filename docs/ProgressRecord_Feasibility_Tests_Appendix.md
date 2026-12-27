# ProgressRecord Feasibility Tests Appendix

Dec 27, 2026 · Nehad

Every test I ran, with the result and, for the early ones, the commands, so they can be run again. Tests 1 to 16 check the risky parts before building (M0). From test 17 on they are the hand checks of each milestone on Central-PC and PR-VM01. The choices that came out of them are in the [Decisions Appendix](ProgressRecord_Decisions_Appendix.md).

Run everything in PowerShell 7. Copy only the commands, not the `PS C:\...>` prompts.

## 1. Steam: what the appmanifest shows (tested)

Result: the file only changes when a download starts, pauses or ends. Good for name, total size and "done" (StateFlags 4), not for live progress. At 30% it still said 0 bytes, and StateFlags went from 1026 to 4 when the download was done. The download folder doesn't help either, because Steam reserves the full size of the game there right away (66 GB in the test).

```powershell
$m = Get-ChildItem 'C:\Program Files (x86)\Steam\steamapps\appmanifest_*.acf' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$m.Name; $m.LastWriteTime
Select-String -Path $m.FullName -Pattern '"(name|StateFlags|BytesToDownload|BytesDownloaded|BytesToStage|BytesStaged)"' | ForEach-Object Line
```

## 2. Steam: live progress from disk writes (tested)

Result: steady 17 MB/s during a 66 GB download, matched Steam. Counts only from when the script starts.

```powershell
$m = Get-ChildItem 'C:\Program Files (x86)\Steam\steamapps\appmanifest_*.acf' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$total = [int64]([regex]::Match((Get-Content $m.FullName -Raw), '"BytesToStage"\s+"(\d+)"').Groups[1].Value)
$written = { (Get-CimInstance Win32_Process -Filter "Name='steam.exe'" | Measure-Object WriteTransferCount -Sum).Sum }
$start = & $written
$last = $start
1..8 | ForEach-Object {
  Start-Sleep -Seconds 15
  $now = & $written
  '{0:HH:mm:ss}  written since start: {1:N0} MB  ({2:N1} % of {3:N0} MB)  speed: {4:N1} MB/s' -f (Get-Date), (($now - $start) / 1MB), (($now - $start) / $total * 100), ($total / 1MB), (($now - $last) / 1MB / 15)
  $last = $now
}
```

## 3. BITS: start, suspend, resume (tested)

Result: suspended at 138.6 MB, resumed from there.

Note (16 December): speedtest.tele2.net no longer answers on port 80. Use `https://proof.ovh.net/files/10Gb.dat` instead.

```powershell
Start-BitsTransfer -Source 'http://speedtest.tele2.net/1GB.zip' -Destination "$env:TEMP\test.bin" -Asynchronous
Get-BitsTransfer | Select-Object JobState, BytesTransferred, BytesTotal
Get-BitsTransfer | Suspend-BitsTransfer
Get-BitsTransfer | Resume-BitsTransfer -Asynchronous
Get-BitsTransfer | Remove-BitsTransfer
```

## 4. BITS: Windows Update jobs (tested, Windows Update uses no BITS)

Result: during the Windows Update download on PR-VM01 (part 16) the only BITS job was "Edge Component Updater". The Windows Update client does not use BITS here, so Windows Update downloads can't be paused through BITS.

Run in an admin PowerShell while Windows Update is downloading. Shows whether Windows Update uses BITS on this PC and whether its jobs can be paused.

```powershell
Get-BitsTransfer -AllUsers | Select-Object DisplayName, OwnerAccount, JobState, BytesTransferred, BytesTotal
```

## 5. Call detection: registry (tested, does not work)

Result: on Windows 11 build 26100 no app ever showed LastUsedTimeStop 0, not even during a WhatsApp call. Tested again on 17 December on build 26300 (M0 test 7): Windows has written no timestamps since 19 October, Discord has no key at all, and two watches during a Discord call stayed idle.

```powershell
$base = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
Get-ChildItem $base -Recurse | ForEach-Object {
  $p = Get-ItemProperty $_.PSPath
  if ($p.LastUsedTimeStart) {
    '{0:yyyy-MM-dd HH:mm}  {1:yyyy-MM-dd HH:mm}  {2}' -f [datetime]::FromFileTime($p.LastUsedTimeStart), [datetime]::FromFileTime($p.LastUsedTimeStop), ($_.PSChildName -split '#')[-1]
  }
}
```

## 6. Call detection: Core Audio (tested, works)

Result: showed Discord every 5 seconds in a voice channel, and nothing right after disconnecting. Discord doesn't even turn on the microphone icon in the taskbar, so this is more reliable than the registry would have been. M0 test 7 (17 December, Central-PC only): a 180 second watch with one check per second showed Discord on every check while in the voice channel, idle within a few seconds of leaving, and in use again after rejoining. Muting changed nothing, so a muted call still counts. Headset software and games never showed up. The first check takes 40 to 60 ms (Add-Type compiles the code), after that 2 to 4 ms. Same in Windows PowerShell 5.1 and PowerShell 7. Discord gets a new exe path with every version, so match by process name, not path.

```powershell
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace MicCheck {
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator {}
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { void EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices); }
[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceCollection { void GetCount(out int count); void Item(int index, out IMMDevice device); }
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { void Activate(ref Guid iid, int clsCtx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionManager2 { void x1(); void x2(); void GetSessionEnumerator(out IAudioSessionEnumerator e); }
[ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionEnumerator { void GetCount(out int count); void GetSession(int index, [MarshalAs(UnmanagedType.IUnknown)] out object s); }
[ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionControl2 { void GetState(out int state); void a(); void b(); void c(); void d(); void e(); void f(); void g(); void h(); void i(); void j(); void GetProcessId(out uint pid); }
public static class Mic {
  public static uint[] ActivePids() {
    var list = new List<uint>();
    var en = (IMMDeviceEnumerator)new MMDeviceEnumerator();
    IMMDeviceCollection col; en.EnumAudioEndpoints(1, 1, out col);
    int n; col.GetCount(out n);
    Guid iid = typeof(IAudioSessionManager2).GUID;
    for (int i = 0; i < n; i++) {
      IMMDevice dev; col.Item(i, out dev);
      object o; dev.Activate(ref iid, 23, IntPtr.Zero, out o);
      IAudioSessionEnumerator se; ((IAudioSessionManager2)o).GetSessionEnumerator(out se);
      int c; se.GetCount(out c);
      for (int k = 0; k < c; k++) {
        object s; se.GetSession(k, out s);
        var ctl = (IAudioSessionControl2)s;
        int state; ctl.GetState(out state);
        uint pid; ctl.GetProcessId(out pid);
        if (state == 1) list.Add(pid);
      }
    }
    return list.ToArray();
  }
}}
'@

1..12 | ForEach-Object {
  $names = [MicCheck.Mic]::ActivePids() | ForEach-Object { (Get-Process -Id $_ -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique
  '{0:HH:mm:ss}  {1}' -f (Get-Date), $(if ($names) { $names -join ', ' } else { 'no app using the mic' })
  Start-Sleep -Seconds 5
}
```

## 7. Browser downloads (tested, works with limits, now an extra)

Result: reading the size from the folder list jumps every few seconds, because Windows doesn't update it while the browser has the file open. Opening the file and reading its length works: the size went up every second at 15 to 20 MB/s. The file stays "Unconfirmed <number>.crdownload" until it's done, so the real name and total size are only known at the end. Tested in Chromium browsers (Chrome, Edge and Brave) with a 1 GB test file, not in Firefox. Brave's own download database (the History file, SQLite, read with PSSQLite from a copy) has the real name and total size, but it only writes the row when the download is done, also with "Ask where to save each file" turned off. So it gives no percentage either.

Start a big download in the browser first (for example https://nbg1-speed.hetzner.com/1GB.bin), then run this right away.

```powershell
$dl = Join-Path $env:USERPROFILE 'Downloads'
$start = Get-Date
$last = @{}
1..40 | ForEach-Object {
  $files = Get-ChildItem $dl -File | Where-Object { $_.Extension -in '.crdownload', '.part' }
  $line = if ($files) {
    ($files | ForEach-Object {
      try {
        $fs = [System.IO.File]::Open($_.FullName, 'Open', 'Read', 'ReadWrite, Delete')
        $size = $fs.Length; $fs.Close(); $how = 'open'
      } catch { $size = $_.Length; $how = 'list' }
      $speed = if ($last.ContainsKey($_.Name)) { ($size - $last[$_.Name]) / 1MB } else { 0 }
      $last[$_.Name] = $size
      '{0}  {1:N0} MB  {2:N1} MB/s  ({3})' -f $_.Name, ($size / 1MB), $speed, $how
    }) -join ' | '
  } else { 'no browser download running' }
  '{0:HH:mm:ss}  {1}' -f (Get-Date), $line
  Start-Sleep -Seconds 1
}
Get-ChildItem $dl -File | Where-Object LastWriteTime -gt $start | Select-Object Name, @{n='MB';e={[math]::Round($_.Length/1MB)}}
```

## 8. Game detection (tested, works)

Result (M0 test 8, 17 December, Central-PC only): Steam's RunningAppID went from 0 to 2186680 (Warhammer 40,000: Rogue Trader) when the game started and back to 0 when it closed. With only the Steam client open it stays 0. The name is in `HKCU:\Software\Valve\Steam\Apps\<id>\Name`. One check takes about 7 ms. The process list works too (about 6 ms), but only with in-game processes: the Riot launchers (RiotClientServices, Riot Client, LeagueClient, LeagueClientUx) and vgc counted as playing while just sitting in the client. A real Valorant or League match was not seen yet. Windows Game Bar also treated the Riot Client as a game, so it is not a reliable signal. Both checks react within a second, in 5.1 and 7.

Two options. Run while a game is open.

```powershell
# Option A: Steam stores the running game here (0 = no Steam game running)
(Get-ItemProperty 'HKCU:\Software\Valve\Steam').RunningAppID

# Option B: a list of game programs from the settings, checked against running processes
$games = 'VALORANT-Win64-Shipping', 'League of Legends', 't6zm'
Get-Process -Name $games -ErrorAction SilentlyContinue | Select-Object ProcessName, Id
```

## 9. Serial link with the ESP32 (tested, works)

Close Arduino IDE first. The board echoed the line and sent PAUSE on the BOOT button. The sketch is in environment-setup-guide.md, Part 3.

```powershell
$port = [System.IO.Ports.SerialPort]::new('COM3', 115200)
$port.NewLine = "`n"
$port.Open()
Start-Sleep -Seconds 2
$port.WriteLine('{"net":133.9,"status":"downloading"}')
Start-Sleep -Milliseconds 200
$port.ReadExisting()
$port.ReadExisting()
$port.Close()
```

## 10. Internet speed and ping (tested, works)

Result on 9 November: down 140 Mbps, up 14 Mbps, ping 13 ms. That matches the 15 to 20 MB/s seen in the Steam and browser tests, so those downloads were using the full connection. The speed test fills the connection for about 20 seconds and uses a few hundred MB, so only run it when nothing is downloading. Ping is small enough to run every few seconds.

```powershell
# Ping, live
1..10 | ForEach-Object {
  $p = Test-Connection 1.1.1.1 -Count 1
  '{0:HH:mm:ss}  ping {1} ms' -f (Get-Date), $p.Latency
  Start-Sleep -Seconds 2
}

# Speed test with the Ookla Speedtest CLI (install once: winget install Ookla.Speedtest.CLI)
$r = speedtest --accept-license --accept-gdpr -f json | ConvertFrom-Json
'down {0:N0} Mbps  up {1:N0} Mbps  ping {2:N0} ms' -f ($r.download.bandwidth * 8 / 1e6), ($r.upload.bandwidth * 8 / 1e6), $r.ping.latency
```

## 11. Remoting between my PC and a VM in a workgroup (tested, works)

Result: Invoke-Command from my PC returned PR-VM01 and PowerShell 5.1. Needed on the VM: network set to Private and Enable-PSRemoting (which also set LocalAccountTokenFilterPolicy itself). Needed on my PC: the WinRM service running, otherwise TrustedHosts can't be changed, and the VM in TrustedHosts. Without TrustedHosts the error is "ServerNotTrusted". Remoting lands in Windows PowerShell 5.1 on the VM, not PowerShell 7.

```powershell
Start-Service WinRM
Set-Item WSMan:\localhost\Client\TrustedHosts -Value 'PR-VM01' -Concatenate -Force
$cred = Get-Credential PR-VM01\prtest
Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock { $env:COMPUTERNAME; $PSVersionTable.PSVersion }
```

## 12. BITS on the VM over remoting (tested, works)

Result: from my PC, through Invoke-Command, I could list the VM's BITS jobs with Get-BitsTransfer -AllUsers, pause and resume a job, start a new job and cancel jobs with Remove-BitsTransfer. All of it works in Windows PowerShell 5.1 on the VM.

What to keep in mind:

- BITS only downloads while the owner of the job is signed in on that PC. After signing out both jobs stood still, after signing in again they went on by themselves.
- A job that waits for its owner shows `Connecting`, not `Suspended`.
- `BytesTotal` is 18446744073709551615 (the largest UInt64) while the size is not known yet.
- Other programs have their own BITS jobs too ("Edge Component Updater" showed up), so the adapter has to filter.
- Pause, resume and cancel have to run inside the script block. What comes back to my PC is a copy of the job without a link to BITS.
- Starting a job over remoting works, and it keeps going after the remote session closes, as long as the owner is signed in.

```powershell
Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock {
    Get-BitsTransfer -AllUsers | Select-Object DisplayName, OwnerAccount, JobState, BytesTransferred, BytesTotal
}
Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock {
    Get-BitsTransfer -AllUsers | Where-Object DisplayName -eq 'PR-test' | Suspend-BitsTransfer | Out-Null
}
Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock {
    Get-BitsTransfer -AllUsers | Where-Object DisplayName -eq 'PR-test' | Remove-BitsTransfer
}
```

## 13. PowerShell 7: BitsTransfer and SerialPort (tested, works)

Result: both ran without an error in PowerShell 7. `Import-Module BitsTransfer` prints nothing when it works, and the port list was empty because no board was plugged in yet, but the SerialPort class is there. So the central PC can run on PowerShell 7.

```powershell
Import-Module BitsTransfer
[System.IO.Ports.SerialPort]::GetPortNames()
```

## 14. Keeping a PC awake over remoting (tested, works)

Result: a Hyper-V VM supports no sleep state at all (`powercfg /a` says the firmware supports none), so I checked with `powercfg /requests`, the list Windows looks at before it goes to sleep. Calling SetThreadExecutionState straight in Invoke-Command works, but only while the script block runs: the request belongs to wsmprovhost.exe and is gone when the session closes. A scheduled task that runs as SYSTEM and holds the request for a set number of minutes kept blocking sleep after the session closed and with nobody signed in. Stop-ScheduledTask removed it right away. `powercfg /change standby-timeout-ac 0` also works over remoting, but it changes the user's own setting. A `[DRIVER] Legacy Kernel Caller` line shows up while the Hyper-V Enhanced session (Remote Desktop) is open. That one is not from the test. Still to check once on a real PC in M5, because the VM can't really sleep.

```powershell
$keepAwake = @'
param([int]$Minutes = 15)
Add-Type -Namespace PR -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
# 2147483649 = ES_CONTINUOUS + ES_SYSTEM_REQUIRED, 2147483648 = ES_CONTINUOUS only (clears the block)
[PR.Power]::SetThreadExecutionState(2147483649) | Out-Null
Start-Sleep -Seconds ($Minutes * 60)
[PR.Power]::SetThreadExecutionState(2147483648) | Out-Null
'@

Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock {
    $dir = 'C:\ProgramData\ProgressRecord'
    New-Item $dir -ItemType Directory -Force | Out-Null
    Set-Content -Path "$dir\KeepAwake.ps1" -Value $using:keepAwake
    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\KeepAwake.ps1`" -Minutes 15"
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
    Register-ScheduledTask -TaskName 'ProgressRecord KeepAwake' -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName 'ProgressRecord KeepAwake'
}

Invoke-Command -ComputerName PR-VM01 -Credential $cred -ScriptBlock {
    (Get-ScheduledTask -TaskName 'ProgressRecord KeepAwake').State
    powercfg /requests
}
```

## 15. Several CimSessions in parallel (tested, works with a RunspacePool)

Result: one `Get-CimInstance -CimSession` call with all sessions asks them at the same time: 10 "PCs" (Central-PC plus 9 sessions to PR-VM01) in about 750 ms, one after the other took 6.3 seconds. One query takes about 260 to 300 ms, also on Central-PC itself, so the time goes into Windows building the PerfFormatted data, not the network. A session kept open is about 115 ms faster per query than a new one. But one PC that hangs (Suspend-VM) or is off (Stop-VM) holds up that call for **193 to 201 seconds**, because WinRM keeps reconnecting for up to 4 minutes and ignores `-OperationTimeoutSec`. With a RunspacePool, every PC gets its own query and Central-PC waits at most 3 seconds per round: with PR-VM01 paused or off the round ended after 3 seconds with Central-PC's answers in it. Old sessions work again after a pause and after a restart. A new session to a PC that is off takes 12 seconds to fail. `Start-ThreadJob` and `ForEach-Object -Parallel` did not work here (jobs stayed NotStarted). The first 8 pool rounds took 4 to 12 seconds, then about 640 ms. The cause was found in test 23.

What to keep in mind for M3:

- Don't send a new query to a PC whose last query is still waiting, otherwise the pool runs out of runspaces (rounds went up to 20 seconds).
- Retry an offline PC in the background, because `New-CimSession` to it takes 12 seconds.
- The local session leaves `PSComputerName` empty, the collector fills in the name.
- One round gives more than one line per PC (one per network card and per disk, plus `_Total`).

```powershell
$classes  = 'Win32_PerfFormattedData_Tcpip_NetworkInterface', 'Win32_PerfFormattedData_PerfDisk_PhysicalDisk'
$sessions = @(New-CimSession)
1..9 | ForEach-Object { $sessions += New-CimSession -ComputerName PR-VM01 -Credential $cred }

$pool = [RunspaceFactory]::CreateRunspacePool(10, 20)
$pool.Open()
$query = { param($session, $classList) foreach ($c in $classList) { Get-CimInstance -CimSession $session -ClassName $c -WarningAction SilentlyContinue } }.ToString()

$sw = [Diagnostics.Stopwatch]::StartNew()
$work = foreach ($s in $sessions) {
    $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
    [void]$ps.AddScript($query).AddArgument($s).AddArgument($classes)
    [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke() }
}
$answers = foreach ($w in $work) {
    $left = [int][math]::Max(0, 3000 - $sw.ElapsedMilliseconds)
    if ($w.Handle.AsyncWaitHandle.WaitOne($left)) { $w.PS.EndInvoke($w.Handle); $w.PS.Dispose() }
}
$answers | Group-Object PSComputerName | Select-Object Name, Count
```

## 16. Windows Update through Delivery Optimization (tested, works over a PSSession)

Result: `Get-DeliveryOptimizationStatus` shows every file of a Windows Update download on PR-VM01, also over remoting, but only through a PSSession: the cmdlet is a function in a manifest module (DeliveryOptimization 1.0.3.0) with no `-CimSession` parameter, so the collector's CimSessions can't be used for it. Windows Update files have the caller "WU Client Download". One read takes about 50 ms while files download (average 119 ms, a few spikes up to 9 s) and a steady 550 ms when the list is empty. Windows Update had nothing new on PR-VM01, so the measured download was a Features on Demand install (`Add-WindowsCapability`) started as a SYSTEM task, which goes through the same Windows Update client. A real cumulative update is still to be measured, before or during M4.

What to keep in mind for M4:

- `FileSize` is not the real total. Two files of 4.8 GB went Complete at 128 to 134 MB, because Windows Update only fetches the parts it needs. So "done" comes from `Status` (every file Complete or Caching), not from bytes against `FileSize`.
- `DownlinkUsageBps` from `Get-DeliveryOptimizationPerfSnap` lags: 2.03 MB/s while the bytes said 17.5 MB/s. The speed is worked out per `FileId` from the change in `TotalBytesDownloaded`, because files also drop out of the list during a download.
- Finished files stay in the list for about 3 days as Caching. Only files that are Downloading or still move count as a running download.
- The install phase is not in Delivery Optimization.
- Starting a Windows Update over a plain remote session is refused (0x80070005 access denied). It only worked from a scheduled task that runs as SYSTEM.
- `New-PSSession` failed twice because the name PR-VM01 did not resolve for a few seconds.

```powershell
$s = New-PSSession -ComputerName PR-VM01 -Credential $cred
Invoke-Command -Session $s -ScriptBlock {
    Get-DeliveryOptimizationStatus |
        Where-Object PredefinedCallerApplication -eq 'WU Client Download' |
        Select-Object FileId, Status, FileSize, TotalBytesDownloaded
}
Remove-PSSession $s
```

## 17. Collector against Get-NetAdapterStatistics (19 Dec 2026, tested, works)

Test: a BITS download of a 1 GB test file on Central-PC, with the collector running next to a loop on `Get-NetAdapterStatistics`.

Result: the collector showed 148 to 150 Mbps every second. `Get-NetAdapterStatistics` first seemed higher (about 230), but each test round took 1.05 to 2 seconds, not 1. Per real second it gave about 149 Mbps, within 1%. The raw counters also gave 149 Mbps. Short bursts of 1 to 2 seconds without a download were not seen by the formatted counter, which does not matter for downloads. Disk write speed jumps between 0 and 59 MB/s because BITS writes in chunks.

Keep in mind: the Hetzner (nbg1-speed.hetzner.com) and tele2 test servers from M0 no longer answer from Central-PC. `https://proof.ovh.net/files/1Gb.dat` works and is the new test file.

## 18. BITS adapter on Central-PC (19 Dec 2026, tested, works)

Test: the OVH 1 GB test download on Central-PC, PowerShell not as admin, so the adapter followed only the user's own jobs and logged that once.

Result:

- Read: Downloading at 6 to 17 MB/s with the right percentage.
- Pause: Paused at 0 MB/s, BITS shows Suspended.
- Resume: Downloading again.
- Cancel: the job and the file are removed.
- Pause on a removed job: a clear error, "No BITS job with id ...".

## 19. Agent loop on Central-PC (19 Dec 2026, tested, works)

Test: `Start-ProgressRecord` with 8 rounds during the OVH 1 GB test download on Central-PC.

Result: one correct JSON line per round, MB going up and eta counting down (53, 52, 51...). The log shows "Agent started" and "Agent stopped Rounds=8".

Timing: one round takes about 550 ms, almost all of it the collector's two CIM queries (about 530 ms). Reading BITS takes about 16 ms. The first round takes about 1.5 s (CIM warming up). Reading and checking the config takes about 85 ms.

Keep in mind for M3: several PCs in one round need the RunspacePool (test 15).

## 20. Virtual display on Central-PC (19 Dec 2026, tested, works)

Test: a real BITS download of the OVH 1 GB test file on Central-PC, dry run off, agent started with the virtual display.

Result:

- The window showed the speed, peak, disk, download bar, time left and graph and stayed responsive.
- Pause, Resume and Cancel in the window reached BITS (log: "Pause done", "Resume done", "Cancel done"). After Cancel the BITS job and the file were gone and the window showed "No downloads".
- Ctrl+C in the agent window: "Agent stopped Rounds=47", the window closed, no errors.
- Closing the window with the X: "The display was closed", then "Agent stopped Rounds=33".
- 191 Pester tests pass and PSScriptAnalyzer is clean.

## 21. Dry run on Central-PC (19 Dec 2026, tested, works)

Test: the OVH 1 GB test file on Central-PC, started with `tools/Start-TestDownload.ps1`.

Result:

- Dry run (-DryRun): the window showed DRY RUN. Pause and Cancel (each clicked twice) only logged "Dry run, would Pause" and "Dry run, would Cancel". The download kept going to the end.
- Real run: Pause, Resume and Cancel from the window gave "Pause done", "Resume done" and "Cancel done". Afterwards there was no PR-test job and no file.
- `Start-ProgressRecord -WhatIf` with the real collector and a real download (console display): about 148 Mbps, bytes and time left updating, dryRun true.
- 207 Pester tests pass and PSScriptAnalyzer is clean on src, tests and tools.

## 22. Credential files (21 Dec 2026, tested, works)

Test: Save-ProgressRecordCredential and the start of the agent in a separate test profile folder on Central-PC, with a made-up credential.

Result:

- Missing file: the agent uses the Windows login it runs under and keeps running.
- Good file: the credential loads, the username is readable in the file, the password is not.
- Damaged file: a clear error in the log at start-up, the agent keeps running.
- 17 new Pester tests (242 in total) pass and PSScriptAnalyzer is clean.

Still open: connecting to PR-VM01 with a saved credential (done in test 23).

## 23. Poller with PR-VM01 (21 Dec 2026, tested, works)

Test: Central-PC and PR-VM01 polled together by the agent, with a real 1 GB BITS download on PR-VM01. Checkpoint "before M3" made on PR-VM01 first.

Result:

- Slow first pool rounds (open point of test 15): found. Opening a runspace checks every drive, and drive D: on Central-PC (a 930 GB partition with no file system visible to Windows) doesn't answer, which cost about 3.9 seconds per runspace. The pool opened them one by one. Without the FileSystem provider it takes 11 ms, so no warm-up is needed.
- The download on PR-VM01 was followed from Central-PC for about 50 seconds. BITS speed was 15 to 17 MB/s against 129 to 150 Mbps on the network, which fits. The bytes were 17 to 31 MB behind a direct read on PR-VM01, because an answer is picked up in the next round.
- The part for the other PCs took 2.7 ms per round on average and 50 ms at most. No read errors. Round times were measured by hand, the agent doesn't log them.
- With PR-VM01 paused, the rounds kept going and the late warning came after 3 seconds. After a stop while it was paused, pwsh took about 20 seconds to exit (to look at in M3.4).
- The username prtest works without the PC name.
- 288 Pester tests pass and PSScriptAnalyzer is clean (also with the 5.1 settings).

Still open: the very first round for Central-PC took about 8 seconds in this check. It was also seen in M3.1, the cause isn't found yet, and each separate part takes under 1 second.

Follow-up on 23 Dec 2026 (commit d945b16, 289 Pester tests, CI green):

- Runspaces and sessions: pool of 2 with the cleanup time shortened to 8 seconds, one local CimSession and one local PSSession (New-PSSession -UseWindowsPowerShell, so not over WinRM) per runspace. With a minimum of 1, both sessions of one runspace were closed. With a minimum of 2, all four kept working. Not yet tested with PR-VM01 or with the real 15 minutes (planned in the M3.4 hand check).
- Remove-CimSession from another runspace gives "Could not find CimSession" and the session keeps working. Dispose() does close it. To be used in M3.4.
- The slow first round for Central-PC (about 8 seconds): the time is in the first network speed read (7362 ms in one start, 309 ms in the next start right after it). Probably Windows loading its performance counters, not proven. Left as it is.
- The slow exit after a stop: with PR-VM01 off, pwsh closed within 40 ms after the script ended. Still to measure with PR-VM01 paused.

## 24. Online status and reconnecting with PR-VM01 (24 Dec 2026, tested, works)

Test: Central-PC with PR-VM01 listed as two PCs (a second VM would use too much RAM), with the hand check script `C:\ProgressRecord-test\Invoke-HandCheck.ps1` (scenarios Normal, Pause, Off, StopWhilePaused, Cleanup, results in `C:\ProgressRecord-test\results`). No download was running.

Result:

- Error codes measured: 0x803381b9 name not found (PC off), 0x80338126 no answer (PC starting up), 0x80070005 and 5 login refused (with a made-up user).
- 20 minute run: online the whole time, no errors, also after the 15 minute cleanup of test 23. The part for the other PCs took 0.5 ms per round on average and 36 ms at most.
- PR-VM01 paused: offline about 18 seconds later, online 12 seconds after resuming.
- PR-VM01 switched off hard: offline about 16 seconds later, online about 156 seconds after Start-VM (Windows was starting up). The other PC took at most 25 ms per round.
- Stopping the agent while PR-VM01 is paused: the poller stops in 1 second, PowerShell closes about 14 seconds later. Left as it is.
- A second command on a PSSession that is busy reading fails with "The session availability is Busy". Actions therefore have to wait for the running read (M3.3).
- About one round in six on Central-PC takes about 1.2 seconds instead of 0.7, because its own disk speed read takes 0.9 seconds. Not caused by M3.4. Drive D: could be the cause, not proven.
- 336 Pester tests pass and PSScriptAnalyzer is clean.

Not tested yet: "lost" with a real download. That is part of the full M3 test.

## 25. Actions on another PC and the time left over 2 GB (24 Dec 2026, tested, works)

Test: Central-PC with PR-VM01 (Windows PowerShell 5.1, prtest signed in), a 10 GB test download, hand check script `C:\ProgressRecord-test\Invoke-HandCheck.ps1` with the new scenario Actions.

Result:

- Pause, resume and cancel through the agent: "done" in the log 1.0 to 1.4 seconds after the press, visible in the state after 3.6, 2.6 and 3.6 seconds. A second press of the same action was ignored each time.
- PR-VM01 paused during a download: lost about 16 seconds later, online again 11 seconds after resuming, and the download went on. This was the open point of test 24.
- Central-PC took at most 86 ms per round for the other PC.
- Bug found: with more than 2147483647 bytes left the agent stopped, because `[math]::Max(0, ...)` picks the Int32 version. It had been in the code since M2 and wasn't seen because every test download was 1 GB. Fixed in commit 19d91d3 ("Fix the time left of downloads over 2 GB").
- 368 Pester tests pass and PSScriptAnalyzer is clean.

## 26. Overview of all PCs, checks without the visible window (24 Dec 2026, checked, hand check in test 27)

Test: the real window code ran outside the visible screen with five made-up PCs, with the clicks done in code. The real agent also ran a few rounds with PR-VM01 switched off.

Result:

- The overview and the detail screen show the right rows per PC, and a click on a row selects that PC.
- With PR-VM01 off it showed as offline and the agent kept going.
- 395 Pester tests pass and PSScriptAnalyzer is clean (commit 2cb00d6).
- The JSON line keeps its old keys, now about the chosen PC (Central-PC before a click). New: `pc` (its name) and `pcs`, per PC: name, group, status, net, dlDone, dlTotal, eta, in config order. New command from the display: `SHOW <pc>`.

The visible window and its buttons were checked by hand in test 27.

## 27. Full M3 test with the real window (25 Dec 2026, tested, works)

Test: 25 December, 20:41 to 20:56. I used the real window (not a dry run) with a 10 GB test download on Central-PC and on PR-VM01, started by the scenario Window of `C:\ProgressRecord-test\Invoke-HandCheck.ps1` (`-Scenario Window -StopVM`).

Result:

- Pause, Resume and Cancel worked on both PCs. On PR-VM01 each took about 1.4 seconds from sent to done.
- PR-VM01 switched off hard: a warning after 3 seconds without an answer and "Lost" after 10 seconds. After starting it again it came back online by itself.
- 835 rounds. The agent stopped cleanly when I closed the window. The only errors in the log are the two expected "Could not connect" messages while PR-VM01 was off.
- Both test downloads were gone afterwards and PR-VM01 was off.
- 395 Pester tests pass and PSScriptAnalyzer finds nothing.

Finding: Pause on Central-PC seemed not to work while PR-VM01 was downloading. The pause did work (log and status), but the speed stayed at about 136 Mbps. The network speed is that of the whole PC, and PR-VM01 uses the network card of Central-PC through the Default Switch. The pause showed as working once the PR-VM01 download was cancelled. This explanation comes from the log, the screenshot and the network setup. I added the caption "Network speed of this PC" above the big number (commit 28e760d). Showing the speed of the download itself is left for later (decision 137).

## 28. Steam and Windows Update measured before the M4 adapters (25 Dec 2026, tested)

Test: two measurements before building the Steam and Windows Update adapters, with scripts in `C:\ProgressRecord-test` (no code in the repo).

### A. Steam download on Central-PC

Script `Watch-SteamDownload.ps1`, log `results\20261225-224629-steam`. I downloaded Call of Duty: Black Ops II - Multiplayer and paused it twice. The script read every second.

Result:

- Bytes written by steam.exe during the download: 3,104,563,725. BytesToStage in the manifest: 3,103,596,402. That is 0.03% apart, so the disk writes are a good measure of the progress.
- While downloading there was no second without new bytes. Averages per 10 seconds were mostly 10 to 17 MB/s.
- StateFlags stayed 1042 while downloading and while paused, so it doesn't show a pause. UpdateResult does: 4 at both pauses, 0 at both resumes. When the download was done, StateFlags was 4.
- At a pause Steam writes BytesStaged. At the first pause it was within 0.02% of the script's count, so counting can go on from there after a resume.
- During the download BytesStaged lags behind (325 MB in the manifest while about 366 MB was written). An agent that starts halfway can't get the real number from the manifest.
- StateFlags is a set of flags (1042 = 1024 + 16 + 2), so it has to be checked per flag. The base game (a second manifest of the same download) had 1094 and no byte counts.
- Reading the 11 manifests took 1 to 2 ms after the first time. Win32_Process for steam.exe took about 30 ms.

### B. Windows Update on PR-VM01

Scripts `Invoke-UpdateSearch.ps1`, `Start-FeatureDownload.ps1` and `Watch-UpdateDownload.ps1`, log `results\20261225-224635-update`. PR-VM01 runs Windows 26H2 (build 26300.10251) and was read over one PSSession every 2 seconds. Checkpoint "before M4" was made first, with PR-VM01 off.

Result:

- No cumulative update was waiting. The only update left was a Defender update (KB2267602) with a 0.46 MB file, already Complete at the first read that showed it.
- So I installed four Features on Demand with a SYSTEM task, like in test 16: German Language.Basic and Language.Speech, and the RSAT tools for Active Directory and Group Policy.
- FileSize is right for small files but not for the two big ones: a file of 4806 MB was finished at 130 MB and one of 534 MB at 114 MB (MB = 1,000,000 bytes). The same as in test 16, so FileSize can't be used as the total.
- Two new files showed Complete with 0 bytes for 6 seconds before they started. Complete with 0 bytes doesn't mean finished.
- The same FileId can come back later and start again at or near 0 bytes, so the speed per file has to handle a count that drops.
- Up to 131 seconds passed between two parts without any file downloading. "Done" therefore needs 3 minutes of quiet, not 60 seconds.
- Finished files left the list after about 60 seconds when they were Complete. Two files were Caching at the end and stayed. In test 16 the finished files stayed as Caching.
- 746 reads: median 44 ms, at most 677 ms. The peaks of 9 seconds from test 16 didn't come back.

PR-VM01 is off again and still has the four features. The checkpoint "before M4" undoes that.

Not measured: a cumulative update, an update of a game that is already installed, a Steam download on PR-VM01.

What it means for the adapters (still to be decided in M4.1 and M4.2): Steam takes the pause from UpdateResult and counts on from BytesStaged after a pause. Windows Update shows no total and no percentage, and is done after 3 minutes of quiet.

## 29. Time left of the download itself on Central-PC (25 Dec 2026, tested, works)

Test: a 1 GB BITS download on Central-PC with a second download (curl) next to it from 15 seconds on. Script `Test-TimeLeft.ps1`, log `results\20261225-231232-timeleft`, both in `C:\ProgressRecord-test`.

Result:

- About halfway the display showed 62 seconds left, the download really needed 61 seconds. The old way (network speed of the whole PC) gave 30 seconds.
- In the first 30 seconds or so after the second download starts, the number still adjusts (for example 59 seconds shown, 120 needed), because nobody can know then that the speed will halve.
- The download finished in 123 rounds.
- 410 Pester tests pass and PSScriptAnalyzer finds nothing (commit fc4114d).

Not tested for real yet: another PC, and a pause and resume. Those are part of the full M4 test.

## 30. Steam adapter on Central-PC (26 Dec 2026, tested, works)

Test: two real Steam downloads on Central-PC, Brawlhalla (1.59 GB on disk) and Among Us (1.17 GB on disk). The agent ran with its window in dry run. Logs in `C:\ProgressRecord-test\results`: `20261226-211608-steam-items` (what the adapter gave) and the `-steam` folder of the same time (what Steam did).

Result:

- Brawlhalla paused at 21:18:03 and resumed 14 seconds later. Among Us went in front at 21:18:44, Brawlhalla came back in front at 21:19:06 and was done at 21:20:04. Among Us went on by itself and was done at 21:20:35.
- The adapter saw every change. At each stop its count was 6 to 12 MB below the number Steam saved, about one second of downloading. No bytes went to the wrong game.
- A download that has to make room for another one gets UpdateResult 4, the same as a pause, so both show Paused.
- 359 rounds, and the agent stopped normally when I closed the window.
- Replay of the download from test 28 (`Test-SteamReplay.ps1`): both pauses, both resumes and the end are right. An agent that starts halfway is 5.6 to 6.5 MB too high.
- 458 Pester tests pass and PSScriptAnalyzer finds nothing (commit c6e615f).

Not tested for real: starting the agent halfway, a new game with shared parts, an update of an installed game, UpdateResult values other than 0 and 4.

Known limit: Workshop items that download during a game count for that game until the next pause or the end.

## 31. Windows Update adapter on Central-PC, replay of test 28 (26 Dec 2026, tested, works)

Test: the 746 reads of the Features on Demand download from test 28 (PR-VM01, 25 Dec) played back through the Windows Update adapter, and the agent run on Central-PC with and without the adapter.

Result:

- The adapter counted 1134.5 MB, the same as a separate sum over the raw data.
- Done came once, 3 minutes after the last bytes.
- The agent round stays just over 0.6 seconds, with and without the adapter, because the read runs in the background.
- Found in the code review and fixed: on a PC without the Delivery Optimization command the log showed a confusing error instead of the real reason. There is a test for it now.
- 501 Pester tests pass and PSScriptAnalyzer finds nothing (commit 9a7a554).

Not tested yet (planned for M4.3): a live update through the agent, updates paused in Settings halfway (it may keep saying Waiting), and whether Defender updates show up as a short Windows Update. A cumulative update was never measured.

Known limits: a file that downloads completely between two reads and is Caching right away is missed. If a read hangs completely, Windows Update is only followed again after a restart of the agent. BITS and Steam keep working then.

## 32. Windows Update on PR-VM01 through the agent (27 Dec 2026, tested, works)

Test: Central-PC with PR-VM01 listed twice plus a PC that doesn't exist. Features on Demand were installed on PR-VM01 as real Windows Update downloads.

Result:

- Download 1 (Language.Basic fr-FR and Rsat.Dns.Tools): the two entries showed 956 and 1046 MB, while the raw recording, which started later, had 492 MB. Cause: when two readers read Delivery Optimization at the same moment, Windows can give 0 bytes for a file, or fail with "Retreiving file information failed". The 0 looked like a restart of the file, so all its bytes were counted again. Fix: a 0 is skipped and a failed read is tried 3 times.
- Download 2 (Rsat.DHCP.Tools and Language.TextToSpeech fr-FR): 3.7 + 38.0 MB and 41.8 MB, the raw sum is 41.6 MB. This ran on an earlier version of the fix.
- The final version of the fix: unit tests, a replay of the recording from test 28 (1134.5 MB, the same as the separate sum) and 600 live reads with 10 wrong zeros, none counted. It has not followed a new real download yet.
- While PR-VM01 was installing, a read took longer than 3 seconds 4 times per entry. Both entries stayed online.
- BITS buttons by hand on both PCs: 3 times pause, 2 times resume and 1 cancel on each, all without errors. On PR-VM01 1 to 2 seconds each.
- Found in the code review and fixed: a wrong 0 in the first read could make up a download that never happened.
- 526 Pester tests pass and PSScriptAnalyzer finds nothing (commit 89a44c7).

Known limit: a Windows Update read that hangs forever keeps that download hidden, on another PC until it connects again, on Central-PC until the agent restarts.

PR-VM01 now has Language.Basic fr-FR, Rsat.Dns.Tools, Rsat.DHCP.Tools and Language.TextToSpeech fr-FR installed. The checkpoint "before M4" undoes that.

## 33. M4 done-when test (27 Dec 2026, tested, works)

Test: the real agent with its window in dry run, Central-PC and PR-VM01.

Result:

- Steam on Central-PC: Among Us shown as Done with 1.1 GB of 1.1 GB, the same as the manifest of Steam.
- Windows Update on PR-VM01: French speech recognition shown as Done with 47 MB. The raw recording says 46.6 MB. This was also the first new real download for the final 0 bytes fix of test 32, but the recorder saw no wrong zeros during it.
- PR-VM01 didn't answer for about 30 seconds during that install. It was shown as lost and came back online by itself after 34 seconds. The cause is not proven, Central-PC was low on memory at the time.
- Windows Update on Central-PC, first try with the DNS tools: I didn't see it. The agent had counted 258 MB and marked it Done. When everything was finished, the window picked the first source in the list (Steam) instead of the download that finished last. Whether it was on the screen during the download is not proven. Fix: the agent remembers in which order downloads finished (commit 34d855b).
- Second try with the DHCP tools: shown with 6.1 MB, the same as the raw numbers of Windows, and Done 3 minutes after the last bytes. Among Us was no longer in that window, so the order "Steam first, Windows Update later" is only tested with Pester.
- 529 Pester tests pass and PSScriptAnalyzer finds nothing. README updated for Steam and Windows Update (commit ef905ba).

Not tested for real: an update paused in Settings halfway, Defender updates, a cumulative update. For Steam: an agent that starts halfway, a game with shared parts, an update of an installed game.
