# ProgressRecord Analysis Report

Dec 17, 2026 · Nehad

## Purpose

This report describes the infrastructure ProgressRecord works in, how downloads are handled there today and what my tests showed about it. It ends with a SWOT analysis and what that means for the design. How the tool is built and which tools I chose is in the Design report.

## The infrastructure

ProgressRecord is meant for a group of Windows PCs in one place, like a computer classroom or a small office. In this report I assume:

- Windows 10 and 11 PCs, each with its own users and programs
- a workgroup, not a domain, because a classroom or a small office often has no domain controller
- one central PC from which someone (a teacher or an admin) wants to see what is happening on the other PCs
- one local network that all PCs share, so every download uses the same internet connection

```mermaid
flowchart LR
    Internet["Internet"] --- Line["One shared internet connection"]
    Line --- LAN["Local network<br/>workgroup, no domain"]
    LAN --- Central["Central PC<br/>ProgressRecord agent, PowerShell 7"]
    Central -->|"WinRM, port 5985"| PC1["PC 1<br/>PowerShell 5.1"]
    Central -->|"WinRM, port 5985"| PC2["PC 2<br/>PowerShell 5.1"]
    Central -->|"WinRM, port 5985"| PCn["PC n<br/>PowerShell 5.1"]
    LAN --- PC1
    LAN --- PC2
    LAN --- PCn
    Central ---|"USB serial"| ESP["ESP32 display"]
```

What gets downloaded on these PCs:

- **Windows Update**, including Store and Office updates. These are on every PC and are the biggest and most regular downloads.
- **BITS jobs.** BITS is the Windows service that many programs use to download in the background. Scripts and admins can also start their own BITS jobs, for example to roll out a large file.
- **Steam and other game launchers**, on PCs where games are used, like a gaming classroom or a home setup.
- **Browser downloads**, started by the users themselves.

Existing tools like WSUS and Intune manage the updates and software the organization rolls out itself. They don't show the progress of Steam, browser downloads or BITS jobs of other programs, and they don't react to what happens on a PC, like a call or a full disk.

## How downloads work today

Every program keeps its own download progress, and shows it only in its own window. There is no common place in Windows that knows the progress of every download. My tests showed how different the sources are:

- **BITS** gives everything: bytes done, total size, pause, resume and cancel. But a job only downloads while its owner is signed in on that PC. While it waits, it shows Connecting. Other programs, like Edge, also have their own BITS jobs.
- **Steam** writes its status to an appmanifest file per game, but only when a download starts, pauses or ends. Live progress can only be estimated from the bytes steam.exe writes to disk. Steam can't be paused from outside.
- **Windows Update** reports its downloads through Delivery Optimization, with the bytes downloaded and the file size per file. It can be read, not paused. The file size is not the real total, because Windows Update only downloads the parts it needs: in my test a file of 4.8 GB was done after 134 MB. Finished files stay in the list for about 3 days, and the install after the download doesn't show up. Windows Update doesn't use BITS.
- **Browsers** write to a temporary file with no real name and no total size until the download is done.

In practice this means that someone who wants to know what is still running has to walk to every PC and open the right program. PCs stay on for hours after a download is done, or get shut down in the middle of an install. Downloads also take bandwidth during a class, a game or a call, because nothing manages them together.

## What the remoting tests showed

To follow several PCs from one place, I set up a Hyper-V VM in a workgroup next to my own PC and tested PowerShell Remoting between them. This showed what a classroom or office needs before a central PC can reach the others:

- WinRM is off by default on Windows 10 and 11. Enable-PSRemoting has to run once on every PC.
- The network on the PC has to be set to Private, otherwise Enable-PSRemoting refuses.
- In a workgroup the central PC has to trust the other PCs through TrustedHosts, and the WinRM service has to run on the central PC to change that list.
- Without a domain, the connection uses a local account on every PC.
- Remoting lands in Windows PowerShell 5.1 on the other PC, not in PowerShell 7, even when 7 is installed.
- BITS jobs of all users can be listed, paused, resumed and cancelled over remoting, as long as the commands run on the PC itself.
- A PC that is off or hangs can hold up one query to all PCs for over 3 minutes, because WinRM keeps trying to reconnect for up to 4 minutes. A new connection to a PC that is off takes 12 seconds to fail.
- Keeping a PC awake from the central PC only works with something that keeps running on that PC, like a scheduled task. A request made straight over remoting stops when the session closes.
- Reading the network and disk counters of one PC takes about 300 ms, also on the PC itself. That time goes into Windows, not the network.
- Delivery Optimization can be read over remoting, but only through a normal remote session (PSSession), not through the CIM sessions used for the speeds. Starting a Windows Update over a remote session is refused (access denied). It only worked from a task that runs as SYSTEM on the PC.

So the infrastructure needs a one-time setup per PC, and the tool has to work with what is already on every PC.

## SWOT

| Strengths | Weaknesses |
| --- | --- |
| BITS, CIM and WinRM are built into Windows and easy to control from PowerShell | Every source works differently, there is no common API |
| With remoting all PCs can be reached from one place, with one session per PC | A program only shows its progress in its own window, there is no overview across PCs |
| BITS, Steam and Delivery Optimization keep their status in jobs and files you can read from outside | WinRM is off by default, and a workgroup needs TrustedHosts and a local account per PC |
| Delivery Optimization reports Windows, Store and Office updates in one place | BITS only downloads while the owner of the job is signed in |
| Windows itself has everything to shut down a PC or keep it awake | Only BITS jobs can be paused from outside, not Steam or Windows Update |
| **Opportunities** | **Threats** |
| One overview and the same rules for all PCs and all sources together | Programs can change their files or behaviour in an update |
| Saving energy by shutting PCs down as soon as they're done | A firewall or policy of the school or company can block WinRM |
| Keeping bandwidth free during a class or a call | Someone still working on a PC can lose work at a shutdown |
| WSUS and Intune don't cover Steam, browsers or reacting to what happens on a PC | PCs that are off or unreachable give no data and can hold up a query for minutes |

## What this means for the design

- Because there is no common API, every source gets its own adapter with the same minimum fields. See the Design report.
- Because only BITS can be paused, the pause buttons and the "pause during a call" automation only work for BITS. Other sources are only followed.
- Because remoting lands in 5.1, the code that runs on the other PCs is written for 5.1, so nothing extra has to be installed per PC.
- Because PCs can be off or unreachable, every PC gets an offline status and the others keep working. Every PC is read on its own in the background, so the agent never waits for it. A PC that was online and gives no answer for 10 seconds counts as offline.
- Because a shutdown can lose work, it always has a countdown that can be cancelled and waits until the disk is quiet.
- Because a remote session has no desktop, call and game checks only run on the central PC. The other PCs get the features that make sense without someone at the central PC: following downloads, keep awake, low disk space and shutdown, with a check who is signed in first.
- Because the setup per PC is the biggest step for a new user, the README explains it step by step.

## Sources

- [BitsTransfer module](https://learn.microsoft.com/powershell/module/bitstransfer/), Microsoft Learn
- [Users and network connections (BITS)](https://learn.microsoft.com/windows/win32/bits/users-and-network-connections), Microsoft Learn
- [about\_Remote](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote), Microsoft Learn
- [about\_Remote\_Troubleshooting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote_troubleshooting), Microsoft Learn
- [Enable-PSRemoting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/enable-psremoting), Microsoft Learn
- [User Account Control and remote restrictions](https://learn.microsoft.com/troubleshoot/windows-server/windows-security/user-account-control-and-remote-restriction), Microsoft Learn
- [Win32\_Process class](https://learn.microsoft.com/windows/win32/cimwin32prov/win32-process), Microsoft Learn
- [KeyValues format](https://developer.valvesoftware.com/wiki/KeyValues), Valve Developer Community
- [Monitor Delivery Optimization](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-monitor), Microsoft Learn

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
