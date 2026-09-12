# Research notes

These notes record the technical basis for Chrome Silent Debugger.

The review date is September 12, 2026.

## Chromium behavior

Chromium implements the Chrome extension debugger API in `debugger_api.cc`.

The current Chromium source checks the browser command line for `kSilentDebuggerExtensionAPI`.

If the switch is present, Chromium does not create the debugger warning info bar.

Chromium also suppresses the warning for extensions that policy installs.

The relevant source is:

<https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/extensions/api/debugger/debugger_api.cc>

The Chromium main branch was at commit `cd54f4e6b8bdf3ef010ef5b9dc867750f99014a9` during this review.

The switch changes warning UI only. It does not grant the extension debugger permission.

## Chrome debugger permission

Chrome requires an extension to declare the `debugger` permission before it can use `chrome.debugger`.

Chrome documents strong permission warnings for this permission.

These warnings include debugger-backend access and website data access.

Chrome documents `chrome.debugger` as an alternate transport for the remote debugging protocol.

References:

- <https://developer.chrome.com/docs/extensions/reference/api/debugger>
- <https://developer.chrome.com/docs/extensions/reference/permissions-list>

## Browser agents now use this path

The debugger path is not limited to extension developers.

Current browser agents use CDP or the Chrome debugger API for browser control.

### Claude in Chrome

Anthropic lists `debugger` as a required Claude in Chrome permission.

Anthropic states that this permission lets Claude click, type, and take screenshots when the user requests browser work.

Claude Code can also use the Claude in Chrome integration.

References:

- <https://support.claude.com/en/articles/12012173-get-started-with-claude-in-chrome>
- <https://support.claude.com/en/articles/12902446-claude-in-chrome-permissions-guide>
- <https://support.claude.com/en/articles/12902428-use-claude-in-chrome-safely>

### OpenAI Codex

OpenAI documents browser use with controlled Chrome DevTools Protocol access.

OpenAI also documents an optional full CDP mode for deeper browser inspection.

Full CDP access requires explicit approval before Codex uses it on a website.

Reference:

- <https://help.openai.com/en/articles/11369540>

### OpenCode ecosystem

OpenCode browser integrations use both direct CDP and extension-based Chrome debugger designs.

One extension bridge uses `chrome.debugger` and a local native-messaging bridge.

Another browser integration connects directly to a CDP endpoint.

References:

- <https://github.com/pmgallardodev/opencode-chrome-bridge>
- <https://github.com/different-ai/opencode-browser>

These projects are examples. Chrome Silent Debugger does not depend on them.

## Why the security tradeoff is narrow

The warning info bar is a useful runtime signal.

Removing it removes one visible sign that an extension attached to the debugger.

The switch does not create the capability that the warning describes.

An extension still needs the Chrome `debugger` permission.

The user normally installs or enables the browser-agent integration before the attachment occurs.

Agent products can also add their own approval controls before browser actions.

For this intended workflow, the permanent info bar often repeats a trust choice that the user already made.

The remaining risk is important. A compromised debugger-capable extension can act without this Chrome runtime indicator.

For this reason, users must review extensions that have the debugger permission.

## Why this project uses a command-line switch

Older Chromium builds exposed a `chrome://flags` entry for silent debugger mode.

Current Chromium does not list `silent-debugger-extension-api` in `about_flags.cc` or `flag-metadata.json`.

We also tested Chrome `152.0.7977.84` with an isolated temporary profile on Windows 11.

Adding this old flag name to `browser.enabled_labs_experiments` did not add the switch to the Chrome command line.

The experiment used both of these values:

```text
silent-debugger-extension-api
silent-debugger-extension-api@1
```

Neither value activated the switch.

Current Chromium source still checks the command-line switch directly.

Therefore, this project does not edit Chrome `Local State`.

This design avoids Chrome flag-storage internals and flag-sanitization behavior.

## Why the default install is conservative

Windows can start Chrome through several surfaces.

These surfaces include shortcuts, protocol handlers, and an auto-launch Run value.

The default install changes only normal Chrome shortcuts for the current user.

The project skips Chrome app shortcuts that use `--app` or `--app-id`.

The optional `-FullCoverage` mode can also change the current-user `ChromeHTML` handler and Chrome auto-launch value.

During development, Chrome rewrote its own auto-launch Run value after startup.

This behavior makes the Run value less durable than a normal shortcut.

Therefore, the Run value is not part of the default install.

## Recovery design

The installer uses a write-ahead recovery journal.

The journal stores the exact value before each planned change.

The installer checks the value again before each write.

This compare-before-write step stops a stale plan from overwriting a new user or application change.

If an install write fails, the installer tries to restore all changes that it already applied.

Uninstall also uses ownership checks.

It restores a surface only when the current value still equals the value that this project installed.

The user can use `-Force` to override this rule.

## Restart design

The `restart` command is optional.

It asks visible Chrome windows to close normally with the Windows close message.

It does not terminate Chrome by default.

If Chrome does not exit before the timeout, the command stops.

The user must explicitly use `-Force` before the command can terminate a remaining Chrome browser process.

After a normal exit, the command starts Chrome with `--restore-last-session` and the silent debugger switch.

Chrome controls which session data it can restore.

For example, Chrome does not restore private browsing state as normal session data.

## Validation

The local test suite covers parser logic and isolated Windows mutation logic.

It does not write to the real Chrome registry keys during automated tests.

The suite runs on Windows PowerShell 5.1 and PowerShell 7.

An additional integration test starts Chrome with a new temporary user-data directory.

The integration test checks that Chrome accepts the switch on the browser process.

The test then terminates only that isolated browser process and deletes the temporary profile.

See `tests/Test.ps1` and `tests/Integration.Chrome.ps1`.

## ASD-STE100 documentation style

The README uses ASD-STE100 Simplified Technical English principles.

The current standard is Issue 9, dated January 15, 2025.

For procedures, ASD-STE100 specifies short sentences with a maximum of 20 words.

It also specifies one instruction per sentence and the imperative form for instructions.

The official FAQ also recommends short sentences, one topic per sentence, and active voice for wider technical use.

References:

- <https://www.asd-ste100.org/>
- <https://www.asd-ste100.org/STE_faq.html>
- <https://www.asd-ste100.org/assets/files/ASD-STE100_ISSUE9.pdf>

The project does not claim formal ASD-STE100 certification.

