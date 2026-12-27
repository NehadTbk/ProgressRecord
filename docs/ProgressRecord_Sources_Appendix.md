# ProgressRecord Sources Appendix

Dec 27, 2026 · Nehad

Every source, library and tool I used in the project, grouped by topic. The reports name the sources of each part, this appendix has the full list.

## PowerShell and Windows

- [Microsoft Learn: PowerShell documentation](https://learn.microsoft.com/en-us/powershell), required course material
- [Installing PowerShell on Windows](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows), Microsoft Learn
- [about_Execution_Policies](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies), Microsoft Learn
- [Use WinGet to install and manage applications](https://learn.microsoft.com/windows/package-manager/winget/), Microsoft Learn
- [ProgressRecord class](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.progressrecord), Microsoft Learn (where the name comes from)
- [about_Remote](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote), Microsoft Learn
- [New-CimSession](https://learn.microsoft.com/powershell/module/cimcmdlets/new-cimsession), Microsoft Learn
- [Get-CimInstance](https://learn.microsoft.com/powershell/module/cimcmdlets/get-ciminstance), Microsoft Learn (-CimSession takes several sessions, -OperationTimeoutSec)
- [CIM Cmdlets: some tips and tricks](https://devblogs.microsoft.com/powershell/cim-cmdlets-some-tips-tricks/), PowerShell Team blog
- [RunspacePool class](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspacepool), Microsoft Learn (parallel queries with a time limit, M0 test 5)
- [Start-ThreadJob](https://learn.microsoft.com/powershell/module/threadjob/start-threadjob), Microsoft Learn
- [Start-ThreadJob ThrottleLimit acts as a global setting (issue 13549)](https://github.com/PowerShell/PowerShell/issues/13549), PowerShell on GitHub
- [Win32_Process class](https://learn.microsoft.com/windows/win32/cimwin32prov/win32-process), Microsoft Learn (WriteTransferCount)
- [BitsTransfer module](https://learn.microsoft.com/powershell/module/bitstransfer/), Microsoft Learn
- [Suspend-BitsTransfer](https://learn.microsoft.com/powershell/module/bitstransfer/suspend-bitstransfer), Microsoft Learn
- [Monitor Delivery Optimization](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-monitor), Microsoft Learn (fields of Get-DeliveryOptimizationStatus and Get-DeliveryOptimizationPerfSnap, M0 test 6)
- [Add-WindowsCapability](https://learn.microsoft.com/powershell/module/dism/add-windowscapability), Microsoft Learn (Features on Demand download used in M0 test 6)
- [SetThreadExecutionState](https://learn.microsoft.com/windows/win32/api/winbase/nf-winbase-setthreadexecutionstate), Microsoft Learn
- [Powercfg command-line options](https://learn.microsoft.com/windows-hardware/design/device-experiences/powercfg-command-line-options), Microsoft Learn
- [Register-ScheduledTask](https://learn.microsoft.com/powershell/module/scheduledtasks/register-scheduledtask), Microsoft Learn
- [IAudioSessionManager2 interface](https://learn.microsoft.com/windows/win32/api/audiopolicy/nn-audiopolicy-iaudiosessionmanager2), Microsoft Learn (Core Audio)
- [Add-Type](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/add-type), Microsoft Learn
- [SerialPort class](https://learn.microsoft.com/dotnet/api/system.io.ports.serialport), Microsoft Learn
- [File.Open method](https://learn.microsoft.com/dotnet/api/system.io.file.open), Microsoft Learn
- [Windows Forms](https://learn.microsoft.com/dotnet/desktop/winforms/), Microsoft Learn
- [ConcurrentQueue class](https://learn.microsoft.com/dotnet/api/system.collections.concurrent.concurrentqueue-1), Microsoft Learn (queues between the agent and the virtual display, M2)
- [Runspace.ApartmentState property](https://learn.microsoft.com/dotnet/api/system.management.automation.runspaces.runspace.apartmentstate), Microsoft Learn (STA runspace for the WinForms window, M2)
- [ScriptBlock.GetNewClosure method](https://learn.microsoft.com/dotnet/api/system.management.automation.scriptblock.getnewclosure), Microsoft Learn (memory per adapter, M2)
- [Export-Clixml](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/export-clixml), Microsoft Learn (storing credentials, one file per PC in M3.5)
- [Import-Clixml](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/import-clixml), Microsoft Learn (loading the credential files, M3.5)
- [How to: Use Data Protection](https://learn.microsoft.com/dotnet/standard/security/how-to-use-data-protection), Microsoft Learn (DPAPI: only the same user on the same PC can read the password, M3.5)
- [Test-Connection](https://learn.microsoft.com/powershell/module/microsoft.powershell.management/test-connection), Microsoft Learn

## Remoting and virtualization

- [Install Hyper-V in Windows and Windows Server](https://learn.microsoft.com/windows-server/virtualization/hyper-v/get-started/install-hyper-v), Microsoft Learn
- [New-VM](https://learn.microsoft.com/powershell/module/hyper-v/new-vm), Microsoft Learn
- [Expand-WindowsImage](https://learn.microsoft.com/powershell/module/dism/expand-windowsimage), Microsoft Learn
- [BCDBoot command-line options](https://learn.microsoft.com/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di), Microsoft Learn
- [Enable-PSRemoting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/enable-psremoting), Microsoft Learn
- [about_Remote_Troubleshooting](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote_troubleshooting) (TrustedHosts in a workgroup), Microsoft Learn
- [User Account Control and remote restrictions](https://learn.microsoft.com/troubleshoot/windows-server/windows-security/user-account-control-and-remote-restriction) (LocalAccountTokenFilterPolicy), Microsoft Learn
- [Users and network connections (BITS)](https://learn.microsoft.com/windows/win32/bits/users-and-network-connections), Microsoft Learn (BITS only downloads while the owner is signed in, remoting counts since Windows 10 1607)
- [Windows 10 Anniversary Update brings remoting support for BITS](https://powershellmagazine.com/2016/08/03/windows-10-anniversary-update-brings-remoting-support-for-bits/), PowerShell Magazine
- [Account lockout policy](https://learn.microsoft.com/en-us/windows/security/identity-protection/account-lockout-policy), Microsoft Learn (new Windows 11 installs lock an account after 10 wrong passwords in 10 minutes, so a refused login is retried slowly)
- [Windows 11 Enterprise evaluation](https://www.microsoft.com/evalcenter/download-windows-11-enterprise), Microsoft Evaluation Center (ISO for the test VM)

## Structure, quality and testing

- [How to write a PowerShell module manifest](https://learn.microsoft.com/powershell/scripting/developer/module/how-to-write-a-powershell-module-manifest), Microsoft Learn
- [Approved verbs for PowerShell commands](https://learn.microsoft.com/powershell/scripting/developer/cmdlet/approved-verbs-for-windows-powershell-commands), Microsoft Learn
- [Everything you wanted to know about ShouldProcess](https://learn.microsoft.com/powershell/scripting/learn/deep-dives/everything-about-shouldprocess), Microsoft Learn
- [PSScriptAnalyzer overview](https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview), Microsoft Learn
- [Pester installation](https://pester.dev/docs/introduction/installation), pester.dev
- [Pester mocking](https://pester.dev/docs/usage/mocking), pester.dev
- [Building and testing PowerShell](https://docs.github.com/actions/use-cases-and-examples/building-and-testing/building-and-testing-powershell), GitHub Docs
- [PowerShell in Visual Studio Code](https://code.visualstudio.com/docs/languages/powershell), Visual Studio Code docs
- [Test-Json](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/test-json), Microsoft Learn (-SchemaFile, config validation in M1)
- [JSON Schema draft 2020-12](https://json-schema.org/draft/2020-12), json-schema.org
- [CodeRabbit](https://github.com/marketplace/coderabbitai), GitHub Marketplace (free for public repos)
- [Gemini Code Assist code review](https://codeassist.google/code-review/), Google (free consumer version retired in July 2026)
- [GitHub Copilot individual plans](https://docs.github.com/en/copilot/concepts/billing/individual-plans), GitHub Docs (Copilot Student)

## Hardware and firmware

- [Arduino IDE](https://www.arduino.cc/en/software), Arduino
- [Installing the ESP32 Arduino core](https://docs.espressif.com/projects/arduino-esp32/en/latest/installing.html), Espressif
- [Boot Mode Selection](https://docs.espressif.com/projects/esptool/en/latest/esp32/advanced-topics/boot-mode-selection.html), esptool documentation, Espressif
- [CP210x USB to UART drivers](https://www.silabs.com/developer-tools/usb-to-uart-bridge-vcp-drivers), Silicon Labs
- [CH340 driver](https://www.wch-ic.com/downloads/CH341SER_EXE.html), WCH (driver of the first ESP32 board)
- [TFT_eSPI](https://github.com/Bodmer/TFT_eSPI), Bodmer
- [TFT_eSPI issue 3329](https://github.com/Bodmer/TFT_eSPI/issues/3329), library not working with esp32 Arduino core newer than 2.0.14
- [ArduinoJson](https://arduinojson.org), Benoit Blanchon

## Other tools and data

- [Doto](https://fonts.google.com/specimen/Doto), Google Fonts (dot matrix font for the virtual display style Dots, SIL Open Font License)
- [Obsidian](https://obsidian.md), Obsidian (documentation vault, Markdown and Mermaid)
- [KeyValues format](https://developer.valvesoftware.com/wiki/KeyValues), Valve Developer Community (format of the Steam appmanifest files)
- [open-steamworks: AppsCommon.h](https://github.com/SteamRE/open-steamworks/blob/master/Open%20Steamworks/AppsCommon.h), SteamRE on GitHub, community made, not from Valve (EAppUpdateError for the UpdateResult values and EAppState for the StateFlags values in the appmanifest)
- [PSSQLite](https://github.com/RamblingCookieMonster/PSSQLite), Warren Frame (Brave download database test)
- [Speedtest CLI](https://www.speedtest.net/apps/cli), Ookla
- Test files for downloads: https://proof.ovh.net/files/1Gb.dat (also 10Gb.dat), OVH, used by tools/Start-TestDownload.ps1. The M0 test files https://nbg1-speed.hetzner.com/1GB.bin and http://speedtest.tele2.net/1GB.zip no longer answer from Central-PC (December 2026)
- Own tests: [Feasibility Tests Appendix](ProgressRecord_Feasibility_Tests_Appendix.md)
