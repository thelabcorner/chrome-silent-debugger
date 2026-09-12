# Security Policy

## Scope

Chrome Silent Debugger removes the persistent warning info bar for `chrome.debugger` attachments.

This change removes a security signal. It does not grant a new Chrome permission. It does not install an extension. It does not open a remote-debugging port.

## Threat model

An installed extension with the `debugger` permission can have strong access to a browser tab. Chrome can use the debugger info bar as an active visual signal for this access.

When this project enables silent debugger mode, that signal is not present. A malicious or compromised debugger extension can therefore act without that specific runtime indicator.

Chrome still controls extension installation and extension permissions. This project does not bypass those controls.

## Safe use

Use the project only with browser extensions that you trust.

Review extensions that have the `debugger` permission. Remove extensions that you do not need.

Use the default install mode when possible. Use `-FullCoverage` only when you need the extra launch surfaces.

Use `-WhatIf` before install on a machine that has custom Chrome launch settings.

Do not use `-Force` unless you understand the value that the tool will replace or the browser state that can be lost.

## File and registry safety

The project does not modify `chrome.exe` or Chrome DLL files.

The default install changes only selected current-user Chrome shortcuts.

The optional full coverage mode can change the current-user `ChromeHTML` handler and a Chrome auto-launch value.

The tool records exact before and after values in a recovery journal. The tool checks values before each write. Uninstall does not overwrite a value that changed after install unless the user specifies `-Force`.

## Report a security issue

Do not publish an exploit as a public issue before maintainers have time to review it.

Use GitHub private vulnerability reporting when it is available for this repository.
