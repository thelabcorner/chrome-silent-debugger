[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$env:CSD_TEST_EXPORT_INTERNALS = '1'
Import-Module (Join-Path $repo 'src\ChromeSilentDebugger.psm1') -Force
Remove-Item Env:CSD_TEST_EXPORT_INTERNALS -ErrorAction SilentlyContinue

$script:Passed = 0
$script:Failed = 0

function Pass([string]$Name) {
    $script:Passed++
    Write-Host "PASS  $Name"
}

function Fail([string]$Name, [string]$Message) {
    $script:Failed++
    Write-Host "FAIL  $Name`n      $Message" -ForegroundColor Red
}

function Test-Equal([string]$Name, $Actual, $Expected) {
    if ($Actual -ceq $Expected) { Pass $Name } else { Fail $Name "Expected: <$Expected> Actual: <$Actual>" }
}

function Test-True([string]$Name, [bool]$Value) {
    if ($Value) { Pass $Name } else { Fail $Name 'Expected true.' }
}

function Test-False([string]$Name, [bool]$Value) {
    if (-not $Value) { Pass $Name } else { Fail $Name 'Expected false.' }
}

function Test-Throws([string]$Name, [scriptblock]$Body) {
    try { & $Body; Fail $Name 'Expected an exception.' } catch { Pass $Name }
}

Write-Host "PowerShell $($PSVersionTable.PSVersion) on $([Environment]::OSVersion.VersionString)"
Write-Host ''

# Guard against a recurring visible console, overly frequent fallback runs,
# and accidental replacement of unrelated Windows scheduled tasks.
$guardianModule = Get-Module ChromeSilentDebugger
$ownedLegacy = [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'; Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + [string]$guardianModule.Invoke({ Get-CsdGuardianEntryPath }) + '" repair' }) }
$ownedHidden = [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'C:\Windows\System32\wscript.exe'; Arguments = '//B //Nologo "' + [string]$guardianModule.Invoke({ Get-CsdGuardianLauncherPath }) + '" watch' }) }
$unowned = [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'powershell.exe'; Arguments = '-File "C:\Elsewhere\script.ps1" repair' }) }
Test-True 'guardian: recognizes old repair task for migration' (Test-CsdGuardianTaskOwned $ownedLegacy repair)
Test-True 'guardian: recognizes windowless watcher' (Test-CsdGuardianTaskOwned $ownedHidden watch)
Test-False 'guardian: rejects unrelated task' (Test-CsdGuardianTaskOwned $unowned repair)
Test-False 'guardian: mode mismatch is rejected' (Test-CsdGuardianTaskOwned $ownedHidden repair)
$hiddenRepair = New-CsdGuardianHiddenAction -Mode repair
Test-Equal 'guardian: repair executes GUI-subsystem launcher' ([IO.Path]::GetFileName($hiddenRepair.Execute)) 'wscript.exe'
Test-True 'guardian: repair launcher has correct ownership' (Test-CsdGuardianTaskOwned ([pscustomobject]@{ Actions = @($hiddenRepair) }) repair)
$dailyTrigger = New-CsdGuardianDailyTrigger
Test-Equal 'guardian: fallback is daily, not repeated per minute' $dailyTrigger.CimClass.CimClassName 'MSFT_TaskDailyTrigger'
Test-Equal 'guardian: fallback runs every day' ([int]$dailyTrigger.DaysInterval) 1
Test-Equal 'guardian: daily trigger begins at 05:30 local time' ([DateTimeOffset]::Parse([string]$dailyTrigger.StartBoundary).ToLocalTime().ToString('HH:mm')) '05:30'
Test-True 'guardian: fallback has no repetition interval' ($null -eq $dailyTrigger.Repetition)
$launcherScript = Join-Path $repo 'src\ChromeSilentDebuggerLauncher.vbs'
Test-True 'guardian: windowless launcher is packaged' (Test-Path -LiteralPath $launcherScript)
if (Get-Command cscript.exe -ErrorAction SilentlyContinue) {
    & cscript.exe //B //Nologo $launcherScript invalid-mode | Out-Null
    Test-Equal 'guardian: launcher rejects invalid mode without opening PowerShell' $LASTEXITCODE 2
}

# Flag detection and idempotence.
Test-False 'flag: null' (Test-CsdFlagPresent $null)
Test-False 'flag: empty' (Test-CsdFlagPresent '')
Test-True 'flag: exact' (Test-CsdFlagPresent '--silent-debugger-extension-api')
Test-True 'flag: after another arg' (Test-CsdFlagPresent '--foo --silent-debugger-extension-api --bar')
Test-True 'flag: value form' (Test-CsdFlagPresent '--silent-debugger-extension-api=true')
Test-False 'flag: prefix is not enough' (Test-CsdFlagPresent '--silent-debugger-extension-api-extra')
Test-False 'flag: embedded text is not enough' (Test-CsdFlagPresent 'x--silent-debugger-extension-api')
Test-False 'process: regular Chrome remains restart target' (Test-CsdAutomationChromeCommand '"C:\Program Files\Google\Chrome\Application\chrome.exe" --no-startup-window /prefetch:5')
Test-True 'process: Playwright headless Chrome excluded' (Test-CsdAutomationChromeCommand 'chrome.exe --headless --remote-debugging-pipe --user-data-dir=C:\Temp\playwright')
Test-True 'process: remote-debugging-pipe Chrome excluded' (Test-CsdAutomationChromeCommand 'chrome.exe --remote-debugging-pipe --user-data-dir=C:\Temp\automation')
Test-False 'process: lookalike headless text is not a switch' (Test-CsdAutomationChromeCommand 'chrome.exe --headless-extra')
Test-Equal 'args: empty receives flag' (Add-CsdFlagToArgs '') '--silent-debugger-extension-api'
Test-Equal 'args: preserve existing args' (Add-CsdFlagToArgs '--profile-directory="Profile 1"') '--profile-directory="Profile 1" --silent-debugger-extension-api'
Test-Equal 'args: idempotent' (Add-CsdFlagToArgs '--foo --silent-debugger-extension-api') '--foo --silent-debugger-extension-api'

# Command parsing and safe insertion.
$q = '"C:\Program Files\Google\Chrome\Application\chrome.exe" --single-argument %1'
$p = Split-CsdExeCommand $q
Test-Equal 'parse: quoted exe' $p.Exe 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Test-Equal 'parse: quoted rest exact' $p.Rest ' --single-argument %1'
Test-True 'parse: quoted marker' $p.Quoted
$u = 'C:\Chrome\chrome.exe --foo bar'
$p2 = Split-CsdExeCommand $u
Test-Equal 'parse: unquoted exe' $p2.Exe 'C:\Chrome\chrome.exe'
Test-False 'parse: unquoted marker' $p2.Quoted
Test-Equal 'command: insert after exe' (Add-CsdFlagToCommand $q) '"C:\Program Files\Google\Chrome\Application\chrome.exe" --silent-debugger-extension-api --single-argument %1'
Test-Equal 'command: keep shell placeholder' (Add-CsdFlagToCommand '"C:\Chrome\chrome.exe" -- "%1"') '"C:\Chrome\chrome.exe" --silent-debugger-extension-api -- "%1"'
Test-Equal 'command: idempotent' (Add-CsdFlagToCommand '"C:\Chrome\chrome.exe" --silent-debugger-extension-api -- "%1"') '"C:\Chrome\chrome.exe" --silent-debugger-extension-api -- "%1"'
Test-Throws 'command: reject another executable' { Add-CsdFlagToCommand '"C:\Windows\notepad.exe" "%1"' | Out-Null }
Test-Throws 'command: reject malformed text' { Add-CsdFlagToCommand 'not a command' | Out-Null }

# Do not patch Chrome application shortcuts by default.
Test-True 'shortcut: app-id is app shortcut' (Test-CsdAppShortcutArgs '--profile-directory=Default --app-id=abc')
Test-True 'shortcut: app URL is app shortcut' (Test-CsdAppShortcutArgs '--app=https://example.com/')
Test-False 'shortcut: normal profile shortcut is safe' (Test-CsdAppShortcutArgs '--profile-directory=Default')

# Isolated shortcut integration test.
$temp = Join-Path ([IO.Path]::GetTempPath()) ('ChromeSilentDebugger.Tests.' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $temp | Out-Null
try {
    $fakeChrome = Join-Path $temp 'chrome.exe'
    [IO.File]::WriteAllBytes($fakeChrome, [byte[]]@(0))
    $lnk = Join-Path $temp 'Google Chrome.lnk'
    $w = New-Object -ComObject WScript.Shell
    try {
        $s = $w.CreateShortcut($lnk)
        $s.TargetPath = $fakeChrome
        $s.Arguments = '--profile-directory="Profile 1"'
        $s.WorkingDirectory = $temp
        $s.Save()
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($w) }
    $before = Get-CsdShortcut $lnk
    Test-Equal 'shortcut io: target' $before.TargetPath $fakeChrome
    Test-Equal 'shortcut io: read args' $before.Arguments '--profile-directory="Profile 1"'
    Set-CsdShortcutArgs -Path $lnk -Arguments (Add-CsdFlagToArgs $before.Arguments)
    $after = Get-CsdShortcut $lnk
    Test-True 'shortcut io: write flag' (Test-CsdFlagPresent $after.Arguments)
    Set-CsdShortcutArgs -Path $lnk -Arguments $before.Arguments
    Test-Equal 'shortcut io: exact rollback' (Get-CsdShortcut $lnk).Arguments $before.Arguments
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

# Isolated registry integration and rollback tests. No Chrome key is used.
$testKey = 'Software\ChromeSilentDebugger.Tests\' + [guid]::NewGuid().ToString('N')
try {
    $missing = Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'CaseA'
    Test-False 'registry: missing value' $missing.Exists
    Set-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'CaseA' -Value 'alpha' -Kind String
    $r = Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'CaseA'
    Test-True 'registry: write exists' $r.Exists
    Test-Equal 'registry: write exact' $r.Value 'alpha'
    Test-Equal 'registry: kind exact' $r.Kind 'String'
    Remove-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'CaseA'
    Test-False 'registry: remove' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'CaseA').Exists

    Set-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn' -Value 'before' -Kind String
    $m = New-CsdMutation -Type RegistryValue -Path $testKey -Name 'Txn' -BeforeExists $true -BeforeValue 'before' -BeforeKind 'String' -AfterValue 'after' -TargetPath $null
    Set-CsdMutation $m
    Test-Equal 'transaction: apply' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn').Value 'after'
    Test-True 'transaction: clean rollback reports success' (Restore-CsdMutation $m)
    Test-Equal 'transaction: clean rollback exact' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn').Value 'before'

    Set-CsdMutation $m
    Set-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn' -Value 'user-changed-this' -Kind String
    Test-False 'transaction: drift rollback refuses overwrite' (Restore-CsdMutation $m -WarningAction SilentlyContinue)
    Test-Equal 'transaction: drift preserved' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn').Value 'user-changed-this'
    Test-True 'transaction: force rollback succeeds' (Restore-CsdMutation $m -Force)
    Test-Equal 'transaction: force rollback exact' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'Txn').Value 'before'

    $m2 = New-CsdMutation -Type RegistryValue -Path $testKey -Name 'MissingBefore' -BeforeExists $false -BeforeValue $null -BeforeKind $null -AfterValue 'created' -TargetPath $null
    # RegistryValue mutations in the product only patch existing startup values. Test restore semantics directly.
    Set-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'MissingBefore' -Value 'created' -Kind String
    Test-True 'transaction: remove newly-created value on rollback' (Restore-CsdMutation $m2)
    Test-False 'transaction: new value removed' (Get-CsdRegValue -Hive CurrentUser -SubKey $testKey -Name 'MissingBefore').Exists
} finally {
    Remove-Item -LiteralPath ("Registry::HKEY_CURRENT_USER\$testKey") -Recurse -Force -ErrorAction SilentlyContinue
}

# State journal is isolated by a temporary LOCALAPPDATA value.
$oldLocal = $env:LOCALAPPDATA
$stateTemp = Join-Path ([IO.Path]::GetTempPath()) ('ChromeSilentDebugger.State.' + [guid]::NewGuid().ToString('N'))
try {
    $env:LOCALAPPDATA = $stateTemp
    Test-Equal 'state: initially absent' (Get-CsdState) $null
    $state = [pscustomobject]@{SchemaVersion = 1; Phase = 'Installed'; Mutations = @() }
    Save-CsdState $state
    $loaded = Get-CsdState
    Test-Equal 'state: phase round trip' $loaded.Phase 'Installed'
    Test-True 'state: file exists' (Test-Path (Join-Path $stateTemp 'ChromeSilentDebugger\state.json'))
} finally {
    $env:LOCALAPPDATA = $oldLocal
    Remove-Item -LiteralPath $stateTemp -Recurse -Force -ErrorAction SilentlyContinue
}

# Additional parser and transaction edge cases.
Test-Equal 'args: whitespace only' (Add-CsdFlagToArgs '   ') '--silent-debugger-extension-api'
Test-True 'flag: case insensitive' (Test-CsdFlagPresent '--SILENT-DEBUGGER-EXTENSION-API')
Test-False 'flag: quoted lookalike is not enough' (Test-CsdFlagPresent '"--silent-debugger-extension-api-x"')
Test-Equal 'command: no args' (Add-CsdFlagToCommand '"C:\Chrome\chrome.exe"') '"C:\Chrome\chrome.exe" --silent-debugger-extension-api'
Test-Equal 'command: preserve prefetch' (Add-CsdFlagToCommand '"C:\Chrome\chrome.exe" --no-startup-window /prefetch:5') '"C:\Chrome\chrome.exe" --silent-debugger-extension-api --no-startup-window /prefetch:5'
Test-Throws 'command: exe suffix lookalike rejected' { Add-CsdFlagToCommand '"C:\Chrome\notchrome.exe" --foo' | Out-Null }
Test-False 'shortcut: app-like text in value is not switch' (Test-CsdAppShortcutArgs '--name=my--app-id-text')
Test-True 'shortcut: spaced app switch' (Test-CsdAppShortcutArgs '--app https://example.com')

# Event-driven update detection. Exercise actual Windows registry change
# notifications without touching Chrome's own Run key or browser processes.
$watchKeyName = 'Software\ChromeSilentDebugger.Tests\' + [guid]::NewGuid().ToString('N')
$watchModule = Get-Module ChromeSilentDebugger
$originalWatchRunKey = [string]$watchModule.Invoke({ $script:RunKey })
$watchKey = $null
$watchSignal = $null
try {
    $watchKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($watchKeyName)
    $watchSignal = New-Object System.Threading.AutoResetEvent($false)
    Register-CsdRegistryChange -Key $watchKey -Signal $watchSignal
    Test-False 'watch: no notification before mutation' $watchSignal.WaitOne(0)
    Set-CsdRegValue -Hive CurrentUser -SubKey $watchKeyName -Name 'GoogleChromeAutoLaunch_Unit' -Value '"C:\Chrome\chrome.exe" --no-startup-window' -Kind String
    Test-True 'watch: event fires for new autorun' $watchSignal.WaitOne(1000)
    Register-CsdRegistryChange -Key $watchKey -Signal $watchSignal
    Set-CsdRegValue -Hive CurrentUser -SubKey $watchKeyName -Name 'GoogleChromeAutoLaunch_Unit' -Value '"C:\Chrome\chrome.exe" --silent-debugger-extension-api --no-startup-window' -Kind String
    Test-True 'watch: rearmed notification detects overwrite' $watchSignal.WaitOne(1000)
    $watchModule.Invoke({ param($k) $script:RunKey = $k }, $watchKeyName) | Out-Null
    Test-False 'watch: flagged command is healthy' (Test-CsdChromeAutorunDrift 'C:\Chrome\chrome.exe')
    Set-CsdRegValue -Hive CurrentUser -SubKey $watchKeyName -Name 'GoogleChromeAutoLaunch_Unit' -Value '"C:\Chrome\chrome.exe" --no-startup-window' -Kind String
    Test-True 'watch: dropped flag is drift' (Test-CsdChromeAutorunDrift 'C:\Chrome\chrome.exe')
    Test-False 'watch: other Chrome path ignored' (Test-CsdChromeAutorunDrift 'C:\Other\chrome.exe')
} finally {
    $watchModule.Invoke({ param($k) $script:RunKey = $k }, $originalWatchRunKey) | Out-Null
    if ($watchSignal) { $watchSignal.Dispose() }
    if ($watchKey) { $watchKey.Dispose() }
    Remove-Item -LiteralPath ("Registry::HKEY_CURRENT_USER\$watchKeyName") -Recurse -Force -ErrorAction SilentlyContinue
}

$preKey = 'Software\ChromeSilentDebugger.Tests\' + [guid]::NewGuid().ToString('N')
try {
    Set-CsdRegValue -Hive CurrentUser -SubKey $preKey -Name 'P' -Value 'original' -Kind String
    $pm = New-CsdMutation -Type RegistryValue -Path $preKey -Name 'P' -BeforeExists $true -BeforeValue 'original' -BeforeKind 'String' -AfterValue 'patched' -TargetPath $null
    Set-CsdRegValue -Hive CurrentUser -SubKey $preKey -Name 'P' -Value 'changed-before-apply' -Kind String
    Test-Throws 'transaction: compare-before-write blocks stale plan' { Set-CsdMutation $pm }
    Test-Equal 'transaction: stale plan did not overwrite' (Get-CsdRegValue -Hive CurrentUser -SubKey $preKey -Name 'P').Value 'changed-before-apply'

    $dm = New-CsdMutation -Type RegistryDefault -Path $preKey -Name '' -BeforeExists $true -BeforeValue 'before-default' -BeforeKind 'String' -AfterValue 'after-default' -TargetPath $null
    Set-CsdRegValue -Hive CurrentUser -SubKey $preKey -Value 'before-default' -Kind String
    Set-CsdMutation $dm
    Test-Equal 'transaction: default apply' (Get-CsdRegValue -Hive CurrentUser -SubKey $preKey).Value 'after-default'
    Test-True 'transaction: default rollback' (Restore-CsdMutation $dm)
    Test-Equal 'transaction: default rollback exact' (Get-CsdRegValue -Hive CurrentUser -SubKey $preKey).Value 'before-default'
} finally {
    Remove-Item -LiteralPath ("Registry::HKEY_CURRENT_USER\$preKey") -Recurse -Force -ErrorAction SilentlyContinue
}

# WhatIf must not write a state journal.
$oldLocal2 = $env:LOCALAPPDATA
$whatIfTemp = Join-Path ([IO.Path]::GetTempPath()) ('ChromeSilentDebugger.WhatIf.' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $whatIfTemp | Out-Null
try {
    $env:LOCALAPPDATA = $whatIfTemp
    $fake = Join-Path $whatIfTemp 'chrome.exe'
    [IO.File]::WriteAllBytes($fake, [byte[]]@(0))
    $plan = @(New-CsdPlan -ChromePath $fake)
    Test-Equal 'plan: no matching surfaces returns empty array' $plan.Count 0
    Invoke-ChromeSilentDebugger -Action install -ChromePath $fake -WhatIf | Out-Null
    Test-Equal 'whatif: no state journal' (Get-CsdState) $null
} finally {
    $env:LOCALAPPDATA = $oldLocal2
    Remove-Item -LiteralPath $whatIfTemp -Recurse -Force -ErrorAction SilentlyContinue
}

# Full repair lifecycle against an isolated HKCU test key and fake chrome.exe.
# Regression: a Chrome update replaces the managed autorun command; the
# recurring guardian must rebase the journal, not demand an uninstall.
$repairRoot = Join-Path ([IO.Path]::GetTempPath()) ('ChromeSilentDebugger.Repair.' + [guid]::NewGuid().ToString('N'))
$repairKey = 'Software\ChromeSilentDebugger.Tests\' + [guid]::NewGuid().ToString('N')
$repairModule = Get-Module ChromeSilentDebugger
$originalRunKey = [string]$repairModule.Invoke({ $script:RunKey })
$originalLocalAppData = $env:LOCALAPPDATA
New-Item -ItemType Directory -Force -Path $repairRoot | Out-Null
try {
    $env:LOCALAPPDATA = $repairRoot
    $repairModule.Invoke({ param($key) $script:RunKey = $key }, $repairKey) | Out-Null
    $fakeChrome = Join-Path $repairRoot 'chrome.exe'
    [IO.File]::WriteAllBytes($fakeChrome, [byte[]]@(0))
    $name = 'GoogleChromeAutoLaunch_RepairTest'
    $original = '"' + $fakeChrome + '" --no-startup-window /prefetch:5'
    $flagged = Add-CsdFlagToCommand $original
    $managed = New-CsdMutation -Type RegistryValue -Path $repairKey -Name $name -BeforeExists $true -BeforeValue $original -BeforeKind String -AfterValue $flagged -TargetPath $fakeChrome
    $managed.Applied = $true
    Save-CsdState ([pscustomobject]@{
        SchemaVersion = 1; Phase = 'Installed'; ChromePath = $fakeChrome
        MachineScope = $false; FullCoverage = $true; Mutations = @($managed)
    })
    # First simulate the exact regression that happened on this computer.
    Set-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name -Value $original -Kind String
    Repair-Csd -ChromePath $fakeChrome
    Test-Equal 'repair: restores autorun flag' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name).Value $flagged
    Test-Equal 'repair: no duplicate state' @( (Get-CsdState).Mutations ).Count 1
    Repair-Csd -ChromePath $fakeChrome
    Test-Equal 'repair: repeated check idempotent' @( (Get-CsdState).Mutations ).Count 1

    # New arguments added by Chrome must be preserved and become the new
    # rollback baseline after repair.
    $upgraded = '"' + $fakeChrome + '" --no-startup-window /prefetch:5 --new-chrome-arg'
    Set-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name -Value $upgraded -Kind String
    Repair-Csd -ChromePath $fakeChrome
    Test-Equal 'repair: preserves updated Chrome arguments' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name).Value (Add-CsdFlagToCommand $upgraded)
    Test-Equal 'repair: rebases uninstall baseline' (Get-CsdState).Mutations[0].BeforeValue $upgraded

    $newName = 'GoogleChromeAutoLaunch_NewChromeId'
    $otherName = 'GoogleChromeAutoLaunch_Unrelated'
    Set-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $newName -Value $original -Kind String
    Set-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $otherName -Value '"C:\Windows\notepad.exe" --no-startup-window' -Kind String
    Repair-Csd -ChromePath $fakeChrome -WhatIf | Out-Null
    Test-Equal 'repair: dry run does not mutate' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $newName).Value $original
    Repair-Csd -ChromePath $fakeChrome
    Test-Equal 'repair: detects renamed autorun value' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $newName).Value $flagged
    Test-Equal 'repair: journals additional autorun value' @( (Get-CsdState).Mutations ).Count 2
    Test-Equal 'repair: leaves unrelated executable alone' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $otherName).Value '"C:\Windows\notepad.exe" --no-startup-window'

    Remove-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name
    Repair-Csd -ChromePath $fakeChrome
    Test-False 'repair: does not recreate removed autorun' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name).Exists
    Test-Equal 'repair: pending journal clean' (Get-CsdState).Phase 'Installed'
    Test-True 'uninstall: vanished managed autorun is benign' (Restore-CsdMutation (Get-CsdState).Mutations[0])
    Test-False 'uninstall: obsolete autorun not resurrected' (Get-CsdRegValue -Hive CurrentUser -SubKey $repairKey -Name $name).Exists
} finally {
    $repairModule.Invoke({ param($key) $script:RunKey = $key }, $originalRunKey) | Out-Null
    $env:LOCALAPPDATA = $originalLocalAppData
    Remove-Item -LiteralPath ("Registry::HKEY_CURRENT_USER\$repairKey") -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $repairRoot -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "Result: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) { exit 1 }
exit 0




