# ProgressRecord Design Report: M1, foundation

Dec 18, 2026 · Nehad

## Purpose

This report covers M1, the foundation of the module: the code structure and the fixed parts every download source and automation plugs into. M1 was finished on 18 December 2026 with 97 Pester tests passing in CI. The overview of the whole design is in the [general Design report](ProgressRecord_Design_Report.md).

## Config

| Looked at | Kept | Why |
| --- | --- | --- |
| .psd1 file, JSON file | JSON | One format for the agent, the settings window and the examples |
| Restart after a change, FileSystemWatcher | FileSystemWatcher, planned for M7 | Changes will then apply without restarting the agent. Until M7 the agent has to be restarted after a change. Every value is already checked, and the agent uses the last valid version if the file is broken |

## Development setup and code structure

**Docker or a setup script.** I looked at Docker to keep the environment the same on both of my PCs, but dropped it. ProgressRecord has to reach things on the PC itself: BITS jobs, CIM counters, the registry, the USB serial port, shutdown and a WinForms window. A container is cut off from all of that on purpose. Instead, `Setup-DevEnvironment.ps1` installs everything with winget. For running the Pester tests automatically, GitHub Actions on a Windows runner fits better, because the Windows cmdlets are available there.

**Project structure.** The repository follows the layout of most published PowerShell modules:

```
ProgressRecord/
  .github/workflows/      GitHub Actions, runs the tests on every push
  src/ProgressRecord/
    ProgressRecord.psd1   module manifest
    ProgressRecord.psm1   loads all files, exports only Public
    Public/               commands the user runs
    Private/
      Adapters/           one file per download source
      Rules/              one file per automation
      Display/            serial link and virtual display
  tests/                  Pester tests, one file per part
  firmware/               the ESP32 sketch
  config/                 settings.example.json
  docs/
  PSScriptAnalyzerSettings.psd1
  Setup-DevEnvironment.ps1
  README.md
```

The main choice is the split between Public and Private. Public only holds the commands a user needs, everything else is internal. Users see a short list of commands, and I can change the internals without breaking anything for them. Other conventions: one function per file named after the function, all tests in one folder with one file per part, one shared PSScriptAnalyzer settings file, and only settings.example.json in git.

**Other tools.** Pester 6 for the tests (the current release), PSScriptAnalyzer for the code rules, the execution policy on RemoteSigned instead of turning the check off, and a `dev` branch that only gets merged into `main` when a part works.

## Contracts, config, logging and CI

Before any download source or automation is built, the module gets the fixed structures everything else plugs into.

**Adapters.** Every download source is a hashtable with a Name, a Supports list, a GetProgress script block, and Pause, Resume and Cancel script blocks only for the actions in Supports. Test-AdapterContract checks it. A broken adapter gives warnings and $false, so the agent skips it and keeps running. I looked at PowerShell classes too, but a class needs a new PowerShell session after every change while developing, and classes don't come through remoting well. Every adapter returns its progress through New-ProgressItem, so every source has the same shape: Status, BytesDone, Speed and IsDone always, Name, BytesTotal, Percent and TimeLeft when the source has them.

**Rules.** Every automation is a hashtable with a Name, a Condition, an Action and an optional Revert, checked by Test-RuleContract. The condition only reads the state it gets and never reads BITS or the disk itself, so every rule can be tested in Pester with a fake state. Revert undoes the action when the condition stops being true, for example resuming downloads after a game. Actions only run through Invoke-RuleAction, which supports -WhatIf for the dry run and turns every error into a warning, so one broken rule never stops the agent.

**Config.** The JSON config is checked against a JSON Schema with Test-Json, plus a PowerShell check for what a schema can't see: every computer's group exists, names are unique and exactly one PC is the central PC. Unknown keys are refused, so a typo is caught instead of ignored. I could have done every check in PowerShell, but the settings window can reuse the schema later and the schema documents every option. The last valid config is kept in memory and as a copy next to the config file, so it survives a restart. Without any valid config the agent doesn't start.

**Logging and errors.** Everything goes through one log function, Write-ProgressRecordLog. Every entry is one line with the time, level, source, message and extra values, and times and numbers are written in the invariant culture, because my Dutch Windows writes decimal commas otherwise. There is one log file per day, and files older than 14 days are removed, except in a dry run. Writing the log never throws an error, because a broken log would stop the agent. Every adapter, rule and PC call in the agent loop runs through Invoke-Safely. Any error is logged with its source, message and line number, and the agent goes on with a default value, so one failure never stops it. A program that ends with an error code, like shutdown, also counts as a failure. The copy of the last valid config is first written to a temporary file and then swapped in, so a crash halfway never leaves a broken copy.

**CI.** GitHub Actions runs PSScriptAnalyzer and all Pester tests on a Windows runner on every push and pull request to dev and main. The setup script stays out of the analyzer, because Write-Host is fine in a console script. CI also runs when only the README changes: Actions is free for public repositories, and skipping paths would clash with the required check on main.

**Protected main branch.** All work happens on dev. A GitHub ruleset protects main: I can't push to it directly, only merge a pull request, and only when the CI is green and the branch is up to date with main. Force pushes and deleting the branch are blocked too, and there is no exception for me as the owner. That way main always holds a tested version. I didn't require an approval, because I work alone and GitHub doesn't let me approve my own pull request.

**Code review.** CodeRabbit, a review app for GitHub, reviewed the pull requests that closed M1 and M2, and I fixed the findings before merging. On the M1 pull request it gave 10 comments, and the fixes brought the tests from 81 to 97. I looked at two other reviewers first: Gemini Code Assist no longer has a free version on GitHub, and Copilot for students failed on the verification of my school email. CodeRabbit is free for public repositories. The free plan doesn't review a small project automatically and only does about one review per 30 minutes, so I start it by hand when a pull request is ready.

## Sources

- [How to write a PowerShell module manifest](https://learn.microsoft.com/powershell/scripting/developer/module/how-to-write-a-powershell-module-manifest), Microsoft Learn
- [PSScriptAnalyzer overview](https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview), Microsoft Learn
- [Building and testing PowerShell](https://docs.github.com/actions/use-cases-and-examples/building-and-testing/building-and-testing-powershell), GitHub Docs
- [CodeRabbit](https://github.com/marketplace/coderabbitai), GitHub Marketplace
- [Test-Json](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/test-json), Microsoft Learn
- [JSON Schema draft 2020-12](https://json-schema.org/draft/2020-12), json-schema.org

The full list of sources for the project is in the [Sources appendix](ProgressRecord_Sources_Appendix.md).
