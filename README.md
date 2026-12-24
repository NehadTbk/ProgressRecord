# ProgressRecord

[![CI](https://github.com/NehadTbk/ProgressRecord/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/NehadTbk/ProgressRecord/actions/workflows/ci.yml)

ProgressRecord is a PowerShell automation tool for Windows that tracks downloads and installs, runs automations like auto-shutdown, and shows live progress on a physical status touch display.

> **Status:** in development. The project structure, tests and CI are set up. The module is being built step by step. The agent already follows BITS downloads on this PC and shows them on the virtual display, with pause, resume and cancel and a dry run mode. It also follows the other PCs from the config, and the display shows an overview of all PCs with the details of one PC after a click.

## What it will do

- Follow downloads on several PCs from one central PC through PowerShell Remoting, with rules per PC group in a JSON config
- Download sources: BITS, Steam and Windows Update (through Delivery Optimization)
- Automations: shut down when everything is done, keep a PC awake while it downloads, pause during a game or call, warn on low disk space
- Show live progress on an ESP32 touch display and on a virtual display (WinForms), with pause, resume and cancel buttons

## Requirements

- Windows 10 or 11
- PowerShell 7.4 or newer
- Pester 5 or newer and PSScriptAnalyzer, for development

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
