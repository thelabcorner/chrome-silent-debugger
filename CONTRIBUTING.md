# Contributing

Thank you for your interest in Chrome Silent Debugger.

Keep each change small. Explain the safety effect of each change.

Run both local test commands before you open a pull request.

```powershell
pwsh -NoProfile -File .\tests\Test.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test.ps1
```

Do not add a write path without rollback logic. Do not add a force operation as the default behavior. Do not patch Chrome program files.

Add tests for each new parser case and each new Windows mutation surface.

Use simple technical English in user documentation. Do not use an em dash.
