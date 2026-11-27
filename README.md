# Chrome Silent Debugger

[![CI](https://github.com/thelabcorner/chrome-silent-debugger/actions/workflows/ci.yml/badge.svg)](https://github.com/thelabcorner/chrome-silent-debugger/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE.svg)](https://learn.microsoft.com/powershell/)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4.svg)](https://www.microsoft.com/windows)
[![Chrome](https://img.shields.io/badge/Google%20Chrome-supported-4285F4.svg)](https://www.google.com/chrome/)

Remove Chrome's persistent **"is debugging your browser"** banner from trusted browser-agent workflows.

If Chrome shows a banner such as **"started debugging this browser"** when an agent uses your browser, this project removes that banner.

> [!TIP]
> **Yes. This removes the bar at the top of Chrome that says an agent "started debugging this browser."**

This tool is useful with OpenCode, Codex, Claude Code, and similar browser agents. These tools can control Chrome through the debugger API.

Chrome Silent Debugger uses Chromium's own `--silent-debugger-extension-api` switch. It does not patch `chrome.exe`. It does not change Chrome DLL files. It does not open a remote-debugging port.

> [!IMPORTANT]
> This tool removes a Chrome security indicator. Read the [Security model](#security-model) before you install it.

## Easiest install: give this prompt to your agent

You do not need to understand PowerShell or Chrome command-line switches.

Copy the prompt below into your coding agent or desktop agent.

```text
Install Chrome Silent Debugger from https://github.com/thelabcorner/chrome-silent-debugger on this Windows computer. First inspect the repository and its README. Run the test suite and an install dry run before you change anything. Use the conservative install unless my Chrome launch path requires FullCoverage. Do not patch Chrome binaries. Do not use Force. If Chrome is running, restart it only with the project's safe restart path so my existing tabs and session are restored. Verify that Chrome starts with --silent-debugger-extension-api and that the "is debugging your browser" banner is gone. Report every change you made.
```

The agent should stop if a safety check fails. It should not force-kill Chrome.

If you prefer to install it yourself, use the [manual install steps](#install).

## Why this exists

Browser agents now work inside the browser that you already use. They can use Chrome DevTools Protocol, also called CDP. Chrome extensions can use the `chrome.debugger` API as the transport for this control.

This pattern is not only for browser developers. It is now part of normal agent workflows.

For example, Claude in Chrome declares the `debugger` permission. Anthropic states that this permission lets Claude control the browser when the user asks it to do work. Claude Code can use the same Chrome integration. OpenAI also supports controlled CDP access for browser use. OpenCode browser bridges use the same class of browser control.

When an extension attaches with `chrome.debugger`, Chrome can show a persistent info bar. Chrome can label it as a debugger banner. Users often see wording such as **"is debugging your browser"** or **"started debugging this browser."** The bar appears at the top of the browser window. The bar can stay open for the complete agent task. It uses screen space in every affected window.

For many agent workflows, the user already made the trust decision. The user installed the integration. The user granted its Chrome permissions. The user then asked the agent to use the browser. A permanent bar can repeat a decision that the user already made.

Chrome Silent Debugger gives that user an explicit way to remove the bar.

## What the switch does

Chromium checks for `--silent-debugger-extension-api` when an extension attaches to a debugger target. If the switch is present, Chromium suppresses the debugger warning info bar.

The switch does not grant the `debugger` permission to an extension. The switch does not install an extension. The switch does not attach a debugger. The switch does not start a CDP server. The switch only changes the warning UI for an attachment that the extension can already make.

```mermaid
flowchart LR
    A[Trusted browser agent] --> B[Chrome extension]
    B --> C[chrome.debugger permission]
    C --> D[Debugger attach request]
    D --> E{Silent switch active?}
    E -->|No| F[Chrome shows debugger info bar]
    E -->|Yes| G[Chrome suppresses the info bar]
```

## Security model

The additional security risk is narrow, but it is real.

The debugger info bar is a visible signal. It tells you that an extension has attached to a debugger target. This tool removes that signal. If a trusted extension becomes malicious or compromised, this visual warning will not be present. The extension can still use the debugger API.

The tool does not create the debugger capability. Chrome requires an extension to declare the `debugger` permission before it can use `chrome.debugger`. Chrome lists strong permission warnings for this capability. These warnings include access to the page debugger backend and access to data on websites.

Use this tool only when you trust every installed extension that has the `debugger` permission. Review your Chrome extensions before you install the tool. Remove browser-agent extensions that you do not use.

The intended case is an explicit browser-agent workflow. The user installs or enables an agent integration. The user grants the required browser permissions. The user then asks the agent to use the browser. In this case, the persistent info bar can have low information value after the user has made the trust decision.

Do not use this tool on a shared computer when other users can install extensions. Do not use this tool on a managed computer if your organization requires the debugger indicator.

See [SECURITY.md](SECURITY.md) for the complete threat model.

## Safety design

This project uses a conservative default mode.

The default `install` action changes only Chrome shortcuts for the current Windows user. It selects shortcuts whose target is the selected `chrome.exe`. It does not change Chrome app shortcuts. It does not change protocol handlers. It does not change shared shortcuts.

`-FullCoverage` is optional. It can also change the current-user `ChromeHTML` URL handler and the Chrome auto-launch entry. **Chrome can regenerate its auto-launch entry after an update or restart**. Install the optional [auto-repair guardian](#automatic-repair-after-chrome-updates) to reconcile those changes automatically instead of repeatedly uninstalling/reinstalling this tool.

`-MachineScope` is also optional. It can change shared Chrome shortcuts. This option requires an elevated PowerShell session.

Every install uses a write-ahead recovery journal. The tool stores the exact value that existed before each write. It checks the current value again before it writes. If a write fails, it tries to restore every change that it already made.

Uninstall is also drift-safe. It restores a value only when that value still matches the value that this tool installed. If another program changed the value later, uninstall leaves that value alone. `-Force` can override this protection.

The restart action does not force-kill Chrome by default. It asks Chrome windows to close normally. It waits for Chrome to exit. If Chrome does not exit, the action stops and reports the problem. `-Force` is available, but it can lose unsaved browser state.

The restart operation excludes separate headless and remote-debugging-pipe Chrome instances, even when they execute the same `chrome.exe`. Chrome background mode may still keep the ordinary browser process alive after visible windows close. When that happens, exit Chrome from its notification-area icon before restarting; do not force-terminate unrelated browser automation sessions.

```mermaid
flowchart TD
    A[Discover selected Chrome install] --> B[Build change plan]
    B --> C[Write recovery journal]
    C --> D[Check value before write]
    D --> E[Apply one change]
    E --> F[Update journal]
    F --> G{More changes?}
    G -->|Yes| D
    G -->|No| H[Mark install complete]
    E -->|Failure| I[Restore applied changes]
```

## Requirements

You need Windows 10 or Windows 11. You need Google Chrome. You need Windows PowerShell 5.1 or PowerShell 7 or later.

The tool can auto-detect a standard Google Chrome installation. Use `-ChromePath` for Chrome Beta, Chrome Canary, or a custom install path.

## Install

Clone the repository first. Review the script before you run it.

```powershell
git clone https://github.com/thelabcorner/chrome-silent-debugger.git
cd chrome-silent-debugger
```

Check the current state.

```powershell
.\ChromeSilentDebugger.ps1 status
```

Preview the default install. `-WhatIf` does not write any state.

```powershell
.\ChromeSilentDebugger.ps1 install -WhatIf
```

Install the conservative mode.

```powershell
.\ChromeSilentDebugger.ps1 install
```

Close Chrome and open it again. Or use the optional restart action.

```powershell
.\ChromeSilentDebugger.ps1 restart
```

Then check the state again.

```powershell
.\ChromeSilentDebugger.ps1 status
```

## Full coverage mode

Use full coverage only when you need the switch on more Windows launch paths.

```powershell
.\ChromeSilentDebugger.ps1 install -FullCoverage
```

Full coverage can change these current-user surfaces:

| Surface | Default install | `-FullCoverage` |
| --- | --- | --- |
| Chrome taskbar and user shortcuts | Yes | Yes |
| Chrome app shortcuts | No | No |
| `ChromeHTML` URL handler | No | Yes |
| Chrome auto-launch Run entry | No | Yes |
| Shared desktop and Start Menu shortcuts | No | No |

Add `-MachineScope` if you also want shared shortcuts.

```powershell
.\ChromeSilentDebugger.ps1 install -FullCoverage -MachineScope
```

Run this command from an elevated PowerShell session.

## Automatic repair after Chrome updates

The original installer changes Chrome's launch surfaces **once**. Chrome owns its `GoogleChromeAutoLaunch_*` registry values and may replace them after an upgrade. A patched shortcut alone does not help if Chrome has already launched in the background from that unpatched registry entry.

For installations that use Chrome background mode or browser-agent extensions, use full coverage and enable the Windows Task Scheduler guardian:

```powershell
.\ChromeSilentDebugger.ps1 install -FullCoverage
.\ChromeSilentDebugger.ps1 guardian-install
.\ChromeSilentDebugger.ps1 status
```

If the tool already has an installed state, **do not reinstall**. Use `repair`, then `guardian-install`:

```powershell
.\ChromeSilentDebugger.ps1 repair -WhatIf
.\ChromeSilentDebugger.ps1 repair
.\ChromeSilentDebugger.ps1 guardian-install
```

The guardian installs two current-user scheduled tasks:

- **Chrome Silent Debugger - Registry Watch** stays active while the user is signed in. It uses Windows registry change notifications to detect rewrites of Chrome's `GoogleChromeAutoLaunch_*` registration promptly, without continuous polling.
- **Chrome Silent Debugger - Auto Repair** runs **once per day at 5:30 AM, local Windows time** as a recovery fallback. It also catches shortcuts and URL handlers that Windows notifications do not cover. Missed runs may be performed when the machine next becomes available.

If the watcher stops unexpectedly, the periodic task also checks its state and restarts it. A watcher deliberately disabled in Task Scheduler is left disabled.

Both tasks invoke an installed copy at `%LOCALAPPDATA%\ChromeSilentDebugger\guardian\ChromeSilentDebugger.ps1` and do not depend on the Git checkout. A small Windows Script Host launcher starts PowerShell with its window hidden (instead of a visible console that flashes every run). This requires Windows Script Host/VBScript to be enabled. The registry watcher uses one idle, hidden PowerShell process while logged in. Neither task closes or launches Chrome.

Each run checks the existing managed launch surfaces and repairs drift **only if needed**. It recognizes regenerated `GoogleChromeAutoLaunch_*` value names, preserves Chrome's other launch arguments, updates the rollback journal to the current unmodified command, and refuses to touch launch commands that target a different executable. It never creates a missing Chrome autorun entry and never forcibly restarts a running browser.

**Limits:** Windows registry notifications make update-time repair faster but do not make process creation atomic with registry repair. A rewrite followed by an immediate Chrome launch can still win a small race. Sign-in task ordering is not guaranteed, and Chrome may already be running before either task starts. No launch-time argument can be added retroactively to that browser process. The affected process needs a normal Chrome restart to pick up the flag. Eligible enterprise policy-installed extensions can avoid the banner without a startup flag, but Chrome restricts off-store force-installs on unmanaged Windows computers. This tool does not alter enterprise policies, Chrome binaries, browser profiles, or Chrome update settings.

To disable automatic repair without undoing the launch flags:

```powershell
.\ChromeSilentDebugger.ps1 guardian-remove
```

Before a full uninstall, remove the guardian first. This stops and unregisters both tasks and prevents a scheduled repair from racing the restore operation. The private installed script copy is deleted, while the journal remains for the uninstall.

## Commands

| Command | Purpose |
| --- | --- |
| `status` | Show the selected Chrome path, active browser state, and discovered launch surfaces. |
| `install` | Add the silent-debugger switch to the selected launch surfaces. |
| `uninstall` | Restore values that are still owned by this install. |
| `restart` | Ask Chrome to close normally, then start it with session restore and the silent-debugger switch. |
| `repair` | Reconcile installed launch surfaces that Chrome has overwritten; can be previewed with `-WhatIf`. |
| `guardian-install` | Register hidden watcher at sign-in and windowless daily 5:30 AM repair; repair immediately. |
| `guardian-remove` | Unregister the repair task and remove its installed copy of the script. |

Useful options:

| Option | Purpose |
| --- | --- |
| `-WhatIf` | Show the requested operation without a write. |
| `-ChromePath <path>` | Select a specific `chrome.exe`. |
| `-FullCoverage` | Include the user URL handler and Chrome auto-launch entry. |
| `-MachineScope` | Include shared Chrome shortcuts. Requires elevation. |
| `-Force` | Override drift protection during uninstall, or force a stuck restart. Use with care. |
| `-ShutdownTimeoutSeconds <5..120>` | Set the wait time for a normal Chrome shutdown. |

## Uninstall

Remove the guardian (when installed), then uninstall.

```powershell
.\ChromeSilentDebugger.ps1 guardian-remove
.\ChromeSilentDebugger.ps1 uninstall
```

The tool will not overwrite a launch surface that changed after install. It keeps the recovery journal when it skips a changed surface.

Use force only after you review the warning.

```powershell
.\ChromeSilentDebugger.ps1 uninstall -Force
```

## Recovery journal

The journal is in this directory:

```text
%LOCALAPPDATA%\ChromeSilentDebugger\state.json
```

The journal contains the exact before and after values for each managed surface. Do not edit this file while an install is active.

## Tests

The test suite has unit tests and isolated Windows integration tests. It does not modify a real Chrome registry key during the test run.

The suite tests flag parsing, command-line parsing, idempotence, shortcut I/O, and registry I/O. It also tests compare-before-write checks, rollback, drift-safe uninstall behavior, the state journal, `-WhatIf`, Chrome overwriting autorun arguments, regenerated autorun identifiers, updated argument preservation, and repeated auto-repair.

Run the suite with PowerShell 7:

```powershell
pwsh -NoProfile -File .\tests\Test.ps1
```

Run the suite with Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test.ps1
```

CI runs both PowerShell versions on `windows-latest`.

CI also starts Chrome with a new temporary profile. This test verifies that Chrome accepts the switch on the browser process.

The integration test does not use your normal Chrome profile.

For the research and validation record, read [docs/RESEARCH.md](docs/RESEARCH.md).

## Known limits

Chrome can recreate or change shortcuts during an update. Run `status` if the banner returns.

Chrome can also rewrite its auto-launch Run entry. This is why that entry is part of `-FullCoverage` and not the default install.

The first release supports Google Chrome on Windows. The command-line switch exists in Chromium. This project does not yet claim support for Edge, Brave, Vivaldi, or other Chromium browsers.

The tool does not modify Chrome's `Local State` file. Current Chrome versions can remove unknown or expired `chrome://flags` entries during flag sanitization. The tool therefore uses the supported command-line switch directly.

## Technical references

The implementation is based on public Chromium and browser-agent documentation.

- Chromium debugger implementation: <https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/extensions/api/debugger/debugger_api.cc>
- Chrome `chrome.debugger` API: <https://developer.chrome.com/docs/extensions/reference/api/debugger>
- Chrome extension permission warnings: <https://developer.chrome.com/docs/extensions/reference/permissions-list>
- Chromium flag storage design: <https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/flags_ui/flags_ui_pref_names.cc>
- OpenAI Codex browser and CDP access: <https://help.openai.com/en/articles/11369540>
- Claude in Chrome setup and debugger permission: <https://support.claude.com/en/articles/12012173-get-started-with-claude-in-chrome>
- Claude in Chrome safety guidance: <https://support.claude.com/en/articles/12902428-use-claude-in-chrome-safely>
- OpenCode Chrome Bridge example: <https://github.com/pmgallardodev/opencode-chrome-bridge>

## Documentation language

This README uses Simplified Technical English principles from ASD-STE100. It uses short instructions, direct verbs, and simple sentence structure.

This project is not affiliated with Google, Chromium, OpenAI, Anthropic, or OpenCode.

## License

MIT. See [LICENSE](LICENSE).
