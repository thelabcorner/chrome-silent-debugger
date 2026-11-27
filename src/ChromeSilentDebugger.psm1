Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Flag = '--silent-debugger-extension-api'
$script:SchemaVersion = 1
$script:UserHandlerKey = 'Software\Classes\ChromeHTML\shell\open\command'
$script:MachineHandlerKey = 'ChromeHTML\shell\open\command'
$script:RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run'

function Test-CsdWindows {
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return $true }
    return [Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([Runtime.InteropServices.OSPlatform]::Windows)
}

function Test-CsdAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-CsdFlagPresent {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return [regex]::IsMatch($Text, '(?i)(^|\s)--silent-debugger-extension-api(?:\s|=|$)')
}

function Add-CsdFlagToArgs {
    param([AllowNull()][string]$Arguments)
    if (Test-CsdFlagPresent $Arguments) { return $Arguments }
    if ([string]::IsNullOrWhiteSpace($Arguments)) { return $script:Flag }
    return $Arguments.TrimEnd() + ' ' + $script:Flag
}

function Split-CsdExeCommand {
    param([Parameter(Mandatory)][string]$CommandLine)
    $m = [regex]::Match($CommandLine, '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^\s]+\.exe))(?<rest>.*)$', 'IgnoreCase')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{
        Exe    = $m.Groups['exe'].Value
        Rest   = $m.Groups['rest'].Value
        Quoted = $CommandLine.TrimStart().StartsWith('"')
    }
}

function Test-CsdChromeExeName {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.Path]::GetFileName([Environment]::ExpandEnvironmentVariables($Path)) -ieq 'chrome.exe'
}

function Add-CsdFlagToCommand {
    param([Parameter(Mandatory)][string]$CommandLine)
    if (Test-CsdFlagPresent $CommandLine) { return $CommandLine }
    $p = Split-CsdExeCommand $CommandLine
    if ($null -eq $p -or -not (Test-CsdChromeExeName $p.Exe)) {
        throw "The command does not start with chrome.exe: $CommandLine"
    }
    $exe = if ($p.Quoted) { '"' + $p.Exe + '"' } else { $p.Exe }
    return $exe + ' ' + $script:Flag + $p.Rest
}

function Get-CsdStateDir {
    $base = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = [IO.Path]::GetTempPath() }
    return Join-Path $base 'ChromeSilentDebugger'
}

function Get-CsdStatePath { Join-Path (Get-CsdStateDir) 'state.json' }

function Save-CsdState {
    param([Parameter(Mandatory)]$State)
    $dir = Get-CsdStateDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Get-CsdStatePath
    $tmp = "$path.tmp.$PID"
    $State | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $tmp -Encoding utf8
    Move-Item -LiteralPath $tmp -Destination $path -Force
}

function Get-CsdState {
    $path = Get-CsdStatePath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $state = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if ([int]$state.SchemaVersion -ne $script:SchemaVersion) {
        throw "Unsupported state schema version $($state.SchemaVersion)."
    }
    return $state
}

function Get-CsdRegValue {
    param(
        [Parameter(Mandatory)][Microsoft.Win32.RegistryHive]$Hive,
        [Parameter(Mandatory)][string]$SubKey,
        [AllowEmptyString()][string]$Name = ''
    )
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $key = $base.OpenSubKey($SubKey, $false)
        if ($null -eq $key) { return [pscustomobject]@{Exists = $false; Value = $null; Kind = $null } }
        try {
            if (@($key.GetValueNames()) -notcontains $Name) { return [pscustomobject]@{Exists = $false; Value = $null; Kind = $null } }
            $v = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            return [pscustomobject]@{Exists = $true; Value = [string]$v; Kind = $key.GetValueKind($Name).ToString() }
        } finally { $key.Dispose() }
    } finally { $base.Dispose() }
}

function Set-CsdRegValue {
    param(
        [Parameter(Mandatory)][Microsoft.Win32.RegistryHive]$Hive,
        [Parameter(Mandatory)][string]$SubKey,
        [AllowEmptyString()][string]$Name = '',
        [Parameter(Mandatory)][AllowEmptyString()][string]$Value,
        [ValidateSet('String', 'ExpandString')][string]$Kind = 'String'
    )
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $key = $base.CreateSubKey($SubKey, $true)
        try { $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]::$Kind) }
        finally { $key.Dispose() }
    } finally { $base.Dispose() }
}

function Remove-CsdRegValue {
    param(
        [Parameter(Mandatory)][Microsoft.Win32.RegistryHive]$Hive,
        [Parameter(Mandatory)][string]$SubKey,
        [AllowEmptyString()][string]$Name = ''
    )
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $key = $base.OpenSubKey($SubKey, $true)
        if ($null -eq $key) { return }
        try { $key.DeleteValue($Name, $false) } finally { $key.Dispose() }
    } finally { $base.Dispose() }
}

function Remove-CsdEmptyLeaf {
    param([Microsoft.Win32.RegistryHive]$Hive, [string]$SubKey)
    $i = $SubKey.LastIndexOf('\')
    if ($i -lt 1) { return }
    $parentPath = $SubKey.Substring(0, $i)
    $leaf = $SubKey.Substring($i + 1)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $parent = $base.OpenSubKey($parentPath, $true)
        if ($null -eq $parent) { return }
        try {
            $child = $parent.OpenSubKey($leaf, $false)
            if ($null -eq $child) { return }
            try { $empty = $child.GetSubKeyNames().Count -eq 0 -and $child.GetValueNames().Count -eq 0 }
            finally { $child.Dispose() }
            if ($empty) { $parent.DeleteSubKey($leaf, $false) }
        } finally { $parent.Dispose() }
    } finally { $base.Dispose() }
}

function Get-CsdChromePath {
    param([string]$ExplicitPath)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        $p = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($ExplicitPath))
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Chrome was not found: $p" }
        if (-not (Test-CsdChromeExeName $p)) { throw "Expected chrome.exe: $p" }
        return $p
    }
    $appPath = 'Software\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe'
    foreach ($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryHive]::LocalMachine)) {
        $r = Get-CsdRegValue -Hive $hive -SubKey $appPath
        if ($r.Exists -and (Test-Path -LiteralPath $r.Value -PathType Leaf)) { return [IO.Path]::GetFullPath($r.Value) }
    }
    $c = @()
    if ($env:PROGRAMFILES) { $c += Join-Path $env:PROGRAMFILES 'Google\Chrome\Application\chrome.exe' }
    if (${env:PROGRAMFILES(X86)}) { $c += Join-Path ${env:PROGRAMFILES(X86)} 'Google\Chrome\Application\chrome.exe' }
    if ($env:LOCALAPPDATA) { $c += Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe' }
    foreach ($p in $c) { if (Test-Path -LiteralPath $p -PathType Leaf) { return [IO.Path]::GetFullPath($p) } }
    throw 'Google Chrome was not found. Use -ChromePath to select chrome.exe.'
}

function Test-CsdSamePath {
    param([string]$A, [string]$B)
    if ([string]::IsNullOrWhiteSpace($A) -or [string]::IsNullOrWhiteSpace($B)) { return $false }
    try { return [IO.Path]::GetFullPath($A).TrimEnd('\') -ieq [IO.Path]::GetFullPath($B).TrimEnd('\') }
    catch { return $A -ieq $B }
}

function Test-CsdAppShortcutArgs {
    param([AllowNull()][string]$Arguments)
    if ([string]::IsNullOrWhiteSpace($Arguments)) { return $false }
    return [regex]::IsMatch($Arguments, '(?i)(^|\s)--app(?:-id)?(?:=|\s)')
}
function Get-CsdShortcut {
    param([Parameter(Mandatory)][string]$Path)
    $w = New-Object -ComObject WScript.Shell
    try {
        $s = $w.CreateShortcut($Path)
        return [pscustomobject]@{Path = $Path; TargetPath = [string]$s.TargetPath; Arguments = [string]$s.Arguments }
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($w) }
}

function Set-CsdShortcutArgs {
    param([string]$Path, [AllowEmptyString()][string]$Arguments)
    $w = New-Object -ComObject WScript.Shell
    try { $s = $w.CreateShortcut($Path); $s.Arguments = $Arguments; $s.Save() }
    finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($w) }
}

function Get-CsdShortcutPaths {
    param([switch]$MachineScope)
    $roots = New-Object System.Collections.Generic.List[string]
    if ($env:APPDATA) {
        $roots.Add((Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'))
        $roots.Add((Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))
    }
    $desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)
    if ($desktop) { $roots.Add($desktop) }
    if ($MachineScope) {
        $commonDesktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonDesktopDirectory)
        $commonStart = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonStartMenu)
        if ($commonDesktop) { $roots.Add($commonDesktop) }
        if ($commonStart) { $roots.Add((Join-Path $commonStart 'Programs')) }
    }
    $seen = @{}
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        Get-ChildItem -LiteralPath $root -Filter '*.lnk' -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $seen.ContainsKey($_.FullName)) { $seen[$_.FullName] = $true; $_.FullName }
        }
    }
}

function Get-CsdRunEntries {
    $sub = $script:RunKey
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryView]::Default)
    try {
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return @() }
        try {
            $out = @()
            foreach ($name in $key.GetValueNames()) {
                if ($name -notmatch '^GoogleChromeAutoLaunch_') { continue }
                $out += [pscustomobject]@{Name = $name; Value = [string]$key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); Kind = $key.GetValueKind($name).ToString() }
            }
            return $out
        } finally { $key.Dispose() }
    } finally { $base.Dispose() }
}

function New-CsdMutation {
    param(
        [string]$Type,
        [string]$Path,
        [string]$Name,
        [bool]$BeforeExists,
        [AllowNull()][string]$BeforeValue,
        [AllowNull()][string]$BeforeKind,
        [AllowNull()][string]$AfterValue,
        [AllowNull()][string]$TargetPath,
        [AllowNull()][string]$SourceValue
    )

    return [pscustomobject]@{
        Type         = $Type
        Path         = $Path
        Name         = $Name
        BeforeExists = $BeforeExists
        BeforeValue  = $BeforeValue
        BeforeKind   = $BeforeKind
        AfterValue   = $AfterValue
        TargetPath   = $TargetPath
        SourceValue  = $SourceValue
        Applied      = $false
    }
}

function New-CsdPlan {
    param(
        [string]$ChromePath,
        [switch]$MachineScope,
        [switch]$FullCoverage
    )

    if ($MachineScope -and -not (Test-CsdAdmin)) {
        throw '-MachineScope requires an elevated PowerShell session.'
    }

    $mutations = New-Object System.Collections.Generic.List[object]
    foreach ($path in (Get-CsdShortcutPaths -MachineScope:$MachineScope)) {
        try {
            $shortcut = Get-CsdShortcut $path
        } catch {
            continue
        }

        if (-not (Test-CsdSamePath $shortcut.TargetPath $ChromePath)) { continue }
        if (Test-CsdAppShortcutArgs $shortcut.Arguments) { continue }
        if (Test-CsdFlagPresent $shortcut.Arguments) { continue }

        $mutation = New-CsdMutation `
            -Type 'Shortcut' `
            -Path $path `
            -Name '' `
            -BeforeExists $true `
            -BeforeValue $shortcut.Arguments `
            -BeforeKind $null `
            -AfterValue (Add-CsdFlagToArgs $shortcut.Arguments) `
            -TargetPath $shortcut.TargetPath

        $mutations.Add($mutation)
    }

    if ($FullCoverage) {
        $handler = $script:UserHandlerKey
        $userHandler = Get-CsdRegValue -Hive CurrentUser -SubKey $handler
        $effectiveHandler = if ($userHandler.Exists) {
            $userHandler
        } else {
            Get-CsdRegValue -Hive ClassesRoot -SubKey $script:MachineHandlerKey
        }

        if ($effectiveHandler.Exists -and -not (Test-CsdFlagPresent $effectiveHandler.Value)) {
            try {
                $parts = Split-CsdExeCommand $effectiveHandler.Value
                if ($null -eq $parts -or -not (Test-CsdSamePath $parts.Exe $ChromePath)) {
                    throw 'The handler targets a different Chrome executable.'
                }

                $mutation = New-CsdMutation `
                    -Type 'RegistryDefault' `
                    -Path $handler `
                    -Name '' `
                    -BeforeExists $userHandler.Exists `
                    -BeforeValue $userHandler.Value `
                    -BeforeKind $userHandler.Kind `
                    -AfterValue (Add-CsdFlagToCommand $effectiveHandler.Value) `
                    -TargetPath $ChromePath `
                    -SourceValue $effectiveHandler.Value

                $mutations.Add($mutation)
            } catch {
                Write-Warning 'Skipped the ChromeHTML handler because it did not match the selected Chrome install.'
            }
        }

        $run = $script:RunKey
        foreach ($entry in (Get-CsdRunEntries)) {
            if (Test-CsdFlagPresent $entry.Value) { continue }

            try {
                $parts = Split-CsdExeCommand $entry.Value
                if ($null -eq $parts -or -not (Test-CsdSamePath $parts.Exe $ChromePath)) { continue }
                $patched = Add-CsdFlagToCommand $entry.Value
            } catch {
                continue
            }

            $mutation = New-CsdMutation `
                -Type 'RegistryValue' `
                -Path $run `
                -Name $entry.Name `
                -BeforeExists $true `
                -BeforeValue $entry.Value `
                -BeforeKind $entry.Kind `
                -AfterValue $patched `
                -TargetPath $ChromePath

            $mutations.Add($mutation)
        }
    }

    return $mutations.ToArray()
}

function Test-CsdPrecondition {
    param($Mutation)

    switch ($Mutation.Type) {
        'Shortcut' {
            if (-not (Test-Path -LiteralPath $Mutation.Path)) { return $false }
            $shortcut = Get-CsdShortcut $Mutation.Path
            return (
                $shortcut.Arguments -ceq [string]$Mutation.BeforeValue -and
                (Test-CsdSamePath $shortcut.TargetPath $Mutation.TargetPath)
            )
        }
        'RegistryDefault' {
            $current = Get-CsdRegValue -Hive CurrentUser -SubKey $Mutation.Path
            if ([bool]$Mutation.BeforeExists -ne [bool]$current.Exists) { return $false }

            if (-not $current.Exists) {
                if (-not $Mutation.SourceValue) { return $true }
                $effective = Get-CsdRegValue -Hive ClassesRoot -SubKey $script:MachineHandlerKey
                return (
                    $effective.Exists -and
                    $effective.Value -ceq [string]$Mutation.SourceValue
                )
            }

            return $current.Value -ceq [string]$Mutation.BeforeValue
        }
        'RegistryValue' {
            $current = Get-CsdRegValue -Hive CurrentUser -SubKey $Mutation.Path -Name $Mutation.Name
            return (
                $current.Exists -and
                $current.Value -ceq [string]$Mutation.BeforeValue
            )
        }
        default {
            throw "Unknown mutation type $($Mutation.Type)."
        }
    }
}

function Set-CsdMutation {
    param($Mutation)

    if (-not (Test-CsdPrecondition $Mutation)) {
        throw "A launch surface changed before write: $($Mutation.Path)"
    }

    switch ($Mutation.Type) {
        'Shortcut' {
            Set-CsdShortcutArgs -Path $Mutation.Path -Arguments $Mutation.AfterValue
        }
        'RegistryDefault' {
            Set-CsdRegValue -Hive CurrentUser -SubKey $Mutation.Path -Value $Mutation.AfterValue -Kind String
        }
        'RegistryValue' {
            Set-CsdRegValue `
                -Hive CurrentUser `
                -SubKey $Mutation.Path `
                -Name $Mutation.Name `
                -Value $Mutation.AfterValue `
                -Kind $Mutation.BeforeKind
        }
    }
}

function Get-CsdCurrentMutationValue {
    param($M)
    switch ($M.Type) {
        'Shortcut' { if (-not(Test-Path -LiteralPath $M.Path)) { return [pscustomobject]@{Exists = $false; Value = $null } }; $s = Get-CsdShortcut $M.Path; return [pscustomobject]@{Exists = $true; Value = [string]$s.Arguments } }
        'RegistryDefault' { return Get-CsdRegValue -Hive CurrentUser -SubKey $M.Path }
        'RegistryValue' { return Get-CsdRegValue -Hive CurrentUser -SubKey $M.Path -Name $M.Name }
    }
}

function Restore-CsdMutation {
    param($M, [switch]$Force)
    $cur = Get-CsdCurrentMutationValue $M
    # Chrome may delete and replace an autorun registration with a different
    # name during an upgrade. A vanished surface needs no restoration and must
    # not make a normal uninstall fail or recreate a now-obsolete autorun key.
    if (-not $cur.Exists) { return $true }
    if ((-not $cur.Exists -or $cur.Value -cne [string]$M.AfterValue) -and -not $Force) { Write-Warning "Skipped a launch surface that changed after install: $($M.Path) $($M.Name)"; return $false }
    switch ($M.Type) {
        'Shortcut' { if (-not $cur.Exists) { return $false }; Set-CsdShortcutArgs -Path $M.Path -Arguments ([string]$M.BeforeValue) }
        'RegistryDefault' { if ([bool]$M.BeforeExists) { $kind = if ($M.BeforeKind) { $M.BeforeKind }else { 'String' }; Set-CsdRegValue -Hive CurrentUser -SubKey $M.Path -Value ([string]$M.BeforeValue) -Kind $kind }else { Remove-CsdRegValue -Hive CurrentUser -SubKey $M.Path; Remove-CsdEmptyLeaf -Hive CurrentUser -SubKey $M.Path } }
        'RegistryValue' { if ([bool]$M.BeforeExists) { $kind = if ($M.BeforeKind) { $M.BeforeKind }else { 'String' }; Set-CsdRegValue -Hive CurrentUser -SubKey $M.Path -Name $M.Name -Value ([string]$M.BeforeValue) -Kind $kind }else { Remove-CsdRegValue -Hive CurrentUser -SubKey $M.Path -Name $M.Name } }
    }
    return $true
}

function Install-Csd {
    param([string]$ChromePath, [switch]$MachineScope, [switch]$FullCoverage)
    $existing = Get-CsdState
    if ($null -ne $existing) { throw "Managed state already exists in phase '$($existing.Phase)'. Run uninstall first." }
    $plan = @(New-CsdPlan -ChromePath $ChromePath -MachineScope:$MachineScope -FullCoverage:$FullCoverage)
    if ($plan.Count -eq 0) { Write-Host 'No changes are required.'; return }
    $state = [pscustomobject]@{SchemaVersion = $script:SchemaVersion; Phase = 'Prepared'; InstalledAtUtc = [DateTime]::UtcNow.ToString('o'); ChromePath = $ChromePath; Flag = $script:Flag; MachineScope = [bool]$MachineScope; FullCoverage = [bool]$FullCoverage; Mutations = $plan }
    Save-CsdState $state
    try {
        for ($i = 0; $i -lt $state.Mutations.Count; $i++) { Set-CsdMutation $state.Mutations[$i]; $state.Mutations[$i].Applied = $true; Save-CsdState $state }
        $state.Phase = 'Installed'; Save-CsdState $state
        Write-Host "Installed on $($state.Mutations.Count) launch surface(s)."
        Write-Host 'Restart Chrome to activate the switch.'
    } catch {
        Write-Warning "Install failed. Restoring applied changes. $($_.Exception.Message)"
        $rollbackFailures = 0
        for ($i = $state.Mutations.Count - 1; $i -ge 0; $i--) {
            if (-not [bool]$state.Mutations[$i].Applied) { continue }
            try {
                [void](Restore-CsdMutation $state.Mutations[$i] -Force)
            } catch {
                $rollbackFailures++
                Write-Warning "Rollback failed for $($state.Mutations[$i].Path): $($_.Exception.Message)"
            }
        }
        $state.Phase = if ($rollbackFailures -eq 0) { 'RolledBack' }else { 'RollbackFailed' }
        Save-CsdState $state
        throw
    }
}

function Uninstall-Csd {
    param([switch]$Force)
    if ((Get-CsdGuardianTask) -or (Get-CsdGuardianWatcherTask)) {
        throw 'The repair guardian is still enabled. Run guardian-remove before uninstalling.'
    }
    $state = Get-CsdState
    if ($null -eq $state) { Write-Host 'No managed installation was found.'; return }
    if ($state.PSObject.Properties.Name -contains 'MachineScope' -and [bool]$state.MachineScope -and -not (Test-CsdAdmin)) { throw 'This install changed shared shortcuts. Run uninstall from an elevated PowerShell session.' }
    $restored = 0; $skipped = 0
    for ($i = $state.Mutations.Count - 1; $i -ge 0; $i--) {
        $m = $state.Mutations[$i]; if (-not [bool]$m.Applied) { continue }
        try { if (Restore-CsdMutation $m -Force:$Force) { $restored++ }else { $skipped++ } }catch { $skipped++; Write-Warning $_.Exception.Message }
    }
    if ($skipped -eq 0 -or $Force) { Remove-Item -LiteralPath (Get-CsdStatePath) -Force -ErrorAction SilentlyContinue }else { $state.Phase = 'PartialUninstall'; Save-CsdState $state }
    Write-Host "Restored $restored surface(s). Skipped $skipped surface(s)."
}

# Chrome can regenerate shortcuts and its GoogleChromeAutoLaunch_* registration
# after an upgrade. Installation is a snapshot; repair reconciles the currently
# present, verified Chrome launch surfaces against that snapshot. No missing
# auto-launch entries are created, and unrelated executables are never edited.
function Find-CsdMutationIndex {
    param([object[]]$Mutations, $Candidate)
    for ($i = 0; $i -lt $Mutations.Count; $i++) {
        $m = $Mutations[$i]
        if ($m.Type -ceq $Candidate.Type -and $m.Path -ieq $Candidate.Path -and $m.Name -ieq $Candidate.Name) { return $i }
    }
    return -1
}

function Repair-Csd {
    param([string]$ChromePath, [switch]$WhatIf)
    $state = Get-CsdState
    if ($null -eq $state) { throw 'No managed installation exists. Install with -FullCoverage first.' }
    if ($state.Phase -notin @('Installed', 'Repairing')) { throw "Cannot repair state in phase '$($state.Phase)'." }
    if (-not (Test-CsdSamePath $state.ChromePath $ChromePath)) { throw 'The managed installation belongs to a different Chrome executable.' }
    if ([bool]$state.MachineScope -and -not (Test-CsdAdmin)) { throw 'Machine-scope repairs require an elevated session.' }

    $plan = @(New-CsdPlan -ChromePath $ChromePath -MachineScope:([bool]$state.MachineScope) -FullCoverage:([bool]$state.FullCoverage))
    if ($WhatIf) {
        Write-Host "Repair would update $($plan.Count) launch surface(s)."
        if ($plan.Count) { $plan | Select-Object Type, Name, Path | Format-Table -AutoSize }
        return
    }

    # An interrupted repair may have written its switch but not the final
    # Applied bit. Reconcile the journal before scanning for new drift.
    $changedJournal = $false
    foreach ($m in $state.Mutations) {
        if ([bool]$m.Applied) { continue }
        $cur = Get-CsdCurrentMutationValue $m
        if ($cur.Exists -and $cur.Value -ceq [string]$m.AfterValue) {
            $m.Applied = $true
            $changedJournal = $true
        }
    }
    if ($plan.Count -eq 0 -and $state.Phase -eq 'Installed' -and -not $changedJournal) { return }

    $state.Phase = 'Repairing'
    Save-CsdState $state
    $repaired = 0
    foreach ($candidate in $plan) {
        $index = Find-CsdMutationIndex -Mutations @($state.Mutations) -Candidate $candidate
        $candidate.Applied = $false
        if ($index -ge 0) {
            # Rebase the original unflagged command to Chrome's new arguments.
            # A later uninstall then restores the CURRENT natural command,
            # rather than an obsolete command captured before the upgrade.
            $state.Mutations[$index] = $candidate
        } else {
            $state.Mutations = @($state.Mutations) + @($candidate)
        }
        Save-CsdState $state  # write-ahead: never mutate before journaling
        Set-CsdMutation $candidate
        $candidate.Applied = $true
        Save-CsdState $state
        $repaired++
    }
    $state.Phase = 'Installed'
    Save-CsdState $state
    if ($repaired) { Write-Host "Repaired $repaired Chrome launch surface(s). Chrome must restart to pick up the switch if already running without it." }
}

function Get-CsdGuardianTaskName { return 'Chrome Silent Debugger - Auto Repair' }
function Get-CsdGuardianWatcherTaskName { return 'Chrome Silent Debugger - Registry Watch' }
function Get-CsdGuardianTask {
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $null }
    return Get-ScheduledTask -TaskName (Get-CsdGuardianTaskName) -ErrorAction SilentlyContinue
}
function Get-CsdGuardianWatcherTask {
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $null }
    return Get-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) -ErrorAction SilentlyContinue
}
function Get-CsdGuardianEntryPath { return Join-Path (Get-CsdStateDir) 'guardian\ChromeSilentDebugger.ps1' }
function Get-CsdGuardianLauncherPath { return Join-Path (Get-CsdStateDir) 'guardian\ChromeSilentDebuggerLauncher.vbs' }

function New-CsdGuardianHiddenAction {
    param([ValidateSet('repair', 'watch')][string]$Mode)
    $hostExe = Join-Path $env:WINDIR 'System32\wscript.exe'
    return New-ScheduledTaskAction -Execute $hostExe -Argument ('//B //Nologo "' + (Get-CsdGuardianLauncherPath) + '" ' + $Mode)
}

function New-CsdGuardianDailyTrigger {
    return New-ScheduledTaskTrigger -Daily -At ([DateTime]::Today.AddHours(5).AddMinutes(30))
}

function Test-CsdGuardianTaskOwned {
    param($Task, [ValidateSet('repair', 'watch')][string]$Mode)
    if ($null -eq $Task) { return $false }
    $entry = Get-CsdGuardianEntryPath
    $launcher = Get-CsdGuardianLauncherPath
    foreach ($a in @($Task.Actions)) {
        $exe = [IO.Path]::GetFileName([string]$a.Execute)
        $args = [string]$a.Arguments
        # Accept our earlier interactive task only for a safe in-place upgrade.
        if ($exe -ieq 'powershell.exe' -and $args -like "*-File `"$entry`" $Mode") { return $true }
        if ($exe -ieq 'wscript.exe' -and $args -like "*`"$launcher`" $Mode") { return $true }
    }
    return $false
}

function Ensure-CsdRegistryWatcher {
    # A failed watcher must not remain down after Task Scheduler exhausts its
    # built-in restart attempts. The existing periodic repair task is a cheap
    # watchdog; it never restarts a task deliberately disabled by the user.
    $task = Get-CsdGuardianWatcherTask
    if ($null -eq $task -or $task.State -ne 'Ready') { return }
    if (-not (Test-CsdGuardianTaskOwned -Task $task -Mode watch)) {
        Write-Warning 'Registry watcher task ownership mismatch; refusing to start it.'
        return
    }
    try { Start-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) }
    catch { Write-Warning "Could not restart registry watcher: $($_.Exception.Message)" }
}

# Chrome's EnableBackgroundStartAtLogin() rewrites the GoogleChromeAutoLaunch_*
# Run value. A scheduled daily repair can lose the race with the first launch. The
# registry watcher re-arms a native notification before checking for drift, so
# an update-time rewrite can be corrected without waiting for the next poll.
# Daily repair remains a crash/login-order fallback, not a timing guarantee.
function Initialize-CsdRegistryNotifier {
    if ('CsdRegistryNotifier' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class CsdRegistryNotifier {
    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern int RegNotifyChangeKeyValue(SafeRegistryHandle key, bool subtree, int filter, IntPtr signal, bool asynchronous);
}
'@
}

function Register-CsdRegistryChange {
    param(
        [Parameter(Mandatory)][Microsoft.Win32.RegistryKey]$Key,
        [Parameter(Mandatory)][System.Threading.EventWaitHandle]$Signal
    )
    Initialize-CsdRegistryNotifier
    # REG_NOTIFY_CHANGE_LAST_SET = 0x00000004; this also covers new values.
    $status = [CsdRegistryNotifier]::RegNotifyChangeKeyValue(
        $Key.Handle, $false, 4, $Signal.SafeWaitHandle.DangerousGetHandle(), $true
    )
    if ($status -ne 0) { throw "Registry notification registration failed (Win32 $status)." }
}

function Test-CsdChromeAutorunDrift {
    param([Parameter(Mandatory)][string]$ChromePath)
    foreach ($entry in (Get-CsdRunEntries)) {
        if (Test-CsdFlagPresent $entry.Value) { continue }
        $parts = Split-CsdExeCommand $entry.Value
        if ($null -ne $parts -and (Test-CsdSamePath $parts.Exe $ChromePath)) { return $true }
    }
    return $false
}

function Watch-CsdChromeAutorun {
    param([Parameter(Mandatory)][string]$ChromePath)
    $state = Get-CsdState
    if ($null -eq $state -or $state.Phase -notin @('Installed', 'Repairing') -or -not [bool]$state.FullCoverage) {
        throw 'Install Chrome Silent Debugger with -FullCoverage before watching Chrome autorun.'
    }
    if (-not (Test-CsdSamePath $state.ChromePath $ChromePath)) { throw 'Managed Chrome path mismatch.' }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:RunKey, $false)
    if ($null -eq $key) { throw 'Windows current-user Run registry key is unavailable.' }
    $signal = New-Object System.Threading.AutoResetEvent($false)
    try {
        while ($true) {
            # Arm BEFORE inspecting the values. No mutation between inspection
            # and the next event registration can be silently missed.
            Register-CsdRegistryChange -Key $key -Signal $signal
            if (Test-CsdChromeAutorunDrift -ChromePath $ChromePath) {
                Repair-Csd -ChromePath $ChromePath
            }
            # A bounded wait also checks that the watcher is still viable;
            # Task Scheduler automatically restarts it after an error.
            [void]$signal.WaitOne(30000)
        }
    } finally {
        $signal.Dispose()
        $key.Dispose()
    }
}

function Install-CsdGuardian {
    param([string]$ChromePath)
    if (-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'Windows Task Scheduler commands are unavailable.' }
    if (-not (Get-Command wscript.exe -ErrorAction SilentlyContinue)) { throw 'Windows Script Host is required for windowless guardian tasks.' }
    $state = Get-CsdState
    if ($null -eq $state -or $state.Phase -notin @('Installed', 'Repairing')) { throw 'Install Chrome Silent Debugger with -FullCoverage before enabling automatic repair.' }
    if (-not [bool]$state.FullCoverage) { throw 'The installed state does not cover Chrome autorun. Reinstall with -FullCoverage before enabling the guardian.' }
    Repair-Csd -ChromePath $ChromePath

    $entry = Get-CsdGuardianEntryPath
    $launcher = Get-CsdGuardianLauncherPath
    $existing = Get-CsdGuardianTask
    $existingWatcher = Get-CsdGuardianWatcherTask
    if ($existing) {
        if (-not (Test-CsdGuardianTaskOwned -Task $existing -Mode repair)) { throw 'Refusing to replace an unrelated scheduled task with the guardian name.' }
    }
    if ($existingWatcher) {
        if (-not (Test-CsdGuardianTaskOwned -Task $existingWatcher -Mode watch)) { throw 'Refusing to replace an unrelated registry watcher task.' }
        if ($existingWatcher.State -eq 'Running') {
            Stop-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName)
        }
    }
    $dir = Split-Path -Parent $entry
    $src = Split-Path -Parent $PSScriptRoot
    New-Item -ItemType Directory -Path (Join-Path $dir 'src') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $src 'ChromeSilentDebugger.ps1') -Destination $entry -Force
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ChromeSilentDebugger.psm1') -Destination (Join-Path $dir 'src\ChromeSilentDebugger.psm1') -Force
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ChromeSilentDebuggerLauncher.vbs') -Destination $launcher -Force

    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    # wscript.exe is a GUI-subsystem process: it starts PowerShell with SW_HIDE
    # without showing the initial console window even for a single frame.
    $action = New-CsdGuardianHiddenAction -Mode repair
    $watchAction = New-CsdGuardianHiddenAction -Mode watch
    # The watcher handles updates immediately; fallback reconciliation need
    # only run once daily, during typical sleeping hours (local Windows time).
    $triggers = @(New-CsdGuardianDailyTrigger)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName (Get-CsdGuardianTaskName) -Action $action -Trigger $triggers -Principal $principal -Settings $settings -Description 'Reapply silent Chrome debugging launch flags after Chrome rewrites startup entries. Does not restart browsers.' -Force | Out-Null
    Enable-ScheduledTask -TaskName (Get-CsdGuardianTaskName) | Out-Null
    $watchSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) -Action $watchAction -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) -Principal $principal -Settings $watchSettings -Description 'Event-driven Chrome autorun registry change monitor. Never closes or relaunches Chrome.' -Force | Out-Null
    Enable-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) | Out-Null
    Start-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName)
    Write-Host 'Chrome launch repair enabled (windowless registry watcher plus daily 05:30 local-time recovery check; no browser restarts).'
}

function Remove-CsdGuardian {
    $watcher = Get-CsdGuardianWatcherTask
    if ($watcher) {
        if (-not (Test-CsdGuardianTaskOwned -Task $watcher -Mode watch)) { throw 'Registry watcher task is owned by another process. Refusing to remove it.' }
        Stop-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName (Get-CsdGuardianWatcherTaskName) -Confirm:$false
    }
    $existing = Get-CsdGuardianTask
    if ($existing) {
        if (-not (Test-CsdGuardianTaskOwned -Task $existing -Mode repair)) { throw 'Guardian task name is owned by another task. Refusing to remove it.' }
        Unregister-ScheduledTask -TaskName (Get-CsdGuardianTaskName) -Confirm:$false
    }
    $dir = Split-Path -Parent (Get-CsdGuardianEntryPath)
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    Write-Host 'Automatic repair disabled.'
}

function Ensure-CsdWindowApi {
    if ('CsdWindowApi' -as [type]) { return }
    $src = @(
        'using System;',
        'using System.Runtime.InteropServices;',
        'public static class CsdWindowApi {',
        ' public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);',
        ' [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lp);',
        ' [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);',
        ' [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);',
        ' [DllImport("user32.dll", SetLastError=true)] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);',
        '}'
    ) -join [Environment]::NewLine
    Add-Type -TypeDefinition $src
}

function Get-CsdBrowserProcesses {
    param([string]$ChromePath)
    $out = @()
    Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not $_.ExecutablePath) { return }
        if (-not(Test-CsdSamePath $_.ExecutablePath $ChromePath)) { return }
        if ($_.CommandLine -match '(?i)\s--type=') { return }
        # Separate automation/browser instances may execute from the SAME
        # chrome.exe. Never close a Playwright headless or pipe-debugging
        # process when restarting the human's normal Chrome profile.
        if (Test-CsdAutomationChromeCommand $_.CommandLine) { return }
        $out += $_
    }
    return $out
}

function Test-CsdAutomationChromeCommand {
    param([AllowNull()][string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    return [regex]::IsMatch($CommandLine, '(?i)(?:^|\s)--(?:headless(?:=[^\s]+)?|remote-debugging-pipe)(?=\s|$)')
}

function Close-CsdChromeWindows {
    param([string]$ChromePath)
    Ensure-CsdWindowApi
    $ids = @{}; foreach ($p in (Get-CsdBrowserProcesses $ChromePath)) { $ids[[int]$p.ProcessId] = $true }
    if ($ids.Count -eq 0) { return 0 }
    $script:CsdWindowCount = 0
    $cb = [CsdWindowApi+EnumWindowsProc] { param([IntPtr]$h, [IntPtr]$lp); if (-not[CsdWindowApi]::IsWindowVisible($h)) { return $true }; [uint32]$owner = 0; [void][CsdWindowApi]::GetWindowThreadProcessId($h, [ref]$owner); if ($ids.ContainsKey([int]$owner)) { [void][CsdWindowApi]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); $script:CsdWindowCount++ }; return $true }
    [void][CsdWindowApi]::EnumWindows($cb, [IntPtr]::Zero)
    $n = $script:CsdWindowCount; Remove-Variable CsdWindowCount -Scope Script -ErrorAction SilentlyContinue; return $n
}

function Restart-Csd {
    param([string]$ChromePath, [int]$ShutdownTimeoutSeconds, [switch]$Force)
    $before = @(Get-CsdBrowserProcesses $ChromePath)
    if ($before.Count -gt 0) {
        $closed = Close-CsdChromeWindows $ChromePath; Write-Host "Requested a normal close for $closed visible Chrome window(s)."
        $deadline = [DateTime]::UtcNow.AddSeconds($ShutdownTimeoutSeconds); $remaining = $before
        do { Start-Sleep -Milliseconds 250; $remaining = @(Get-CsdBrowserProcesses $ChromePath); if ($remaining.Count -eq 0) { break } }while ([DateTime]::UtcNow -lt $deadline)
        if ($remaining.Count -gt 0) {
            if (-not $Force) { throw "Chrome did not exit in $ShutdownTimeoutSeconds seconds. No process was killed. Resolve any close prompt or exit Chrome manually." }
            Write-Warning 'Force mode can lose unsaved browser state.'
            foreach ($p in $remaining) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep -Milliseconds 800
        }
    }
    Start-Process -FilePath $ChromePath -ArgumentList @($script:Flag, '--restore-last-session')
    Start-Sleep -Milliseconds 1000
    $now = @(Get-CsdBrowserProcesses $ChromePath)
    if ($now.Count -eq 0) { throw 'Chrome did not restart.' }
    $ok = $false; foreach ($p in $now) { if (Test-CsdFlagPresent $p.CommandLine) { $ok = $true; break } }
    if (-not $ok) { throw 'Chrome restarted, but the switch is missing from the browser process.' }
    Write-Host 'Chrome restarted with session restore and silent debugger mode.'
}

function Show-CsdStatus {
    param([string]$ChromePath, [switch]$MachineScope)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($path in (Get-CsdShortcutPaths -MachineScope:$MachineScope)) { try { $s = Get-CsdShortcut $path }catch { continue }; if (Test-CsdSamePath $s.TargetPath $ChromePath) { $rows.Add([pscustomobject]@{Surface = 'Shortcut'; Location = $path; Silent = (Test-CsdFlagPresent $s.Arguments) }) } }
    $handler = $script:UserHandlerKey; $u = Get-CsdRegValue -Hive CurrentUser -SubKey $handler; $e = if ($u.Exists) { $u }else { Get-CsdRegValue -Hive ClassesRoot -SubKey $script:MachineHandlerKey }; if ($e.Exists) { $rows.Add([pscustomobject]@{Surface = 'URL handler'; Location = 'ChromeHTML'; Silent = (Test-CsdFlagPresent $e.Value) }) }
    foreach ($r in (Get-CsdRunEntries)) { $rows.Add([pscustomobject]@{Surface = 'Startup'; Location = $r.Name; Silent = (Test-CsdFlagPresent $r.Value) }) }
    $procs = @(Get-CsdBrowserProcesses $ChromePath)
    $unflagged = @($procs | Where-Object { -not (Test-CsdFlagPresent $_.CommandLine) })
    $running = $procs.Count -gt 0 -and $unflagged.Count -eq 0
    $state = Get-CsdState
    $guardian = Get-CsdGuardianTask
    $watcher = Get-CsdGuardianWatcherTask
    Write-Host "Chrome: $ChromePath"; Write-Host "Running browser process count: $($procs.Count)"; Write-Host "Running browser switch active on all processes: $running"; Write-Host "Existing browser processes needing restart: $($unflagged.Count)"; Write-Host "Managed state: $(if($state){$state.Phase}else{'none'})"; Write-Host "Auto-repair guardian: $(if($guardian){$guardian.State}else{'not installed'})"; Write-Host "Event-driven registry watcher: $(if($watcher){$watcher.State}else{'not installed'})"
    if ($rows.Count -gt 0) { $rows | Sort-Object Surface, Location | Format-Table Surface, Silent, Location -AutoSize }else { Write-Host 'No launch surfaces were found.' }
}

function Invoke-ChromeSilentDebugger {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [ValidateSet('status', 'install', 'uninstall', 'restart', 'repair', 'watch', 'guardian-install', 'guardian-remove')][string]$Action = 'status',
        [string]$ChromePath,
        [switch]$MachineScope,
        [switch]$FullCoverage,
        [switch]$Force,
        [ValidateRange(5, 120)][int]$ShutdownTimeoutSeconds = 25
    )
    if (-not(Test-CsdWindows)) { throw 'This release supports Windows only.' }
    $chrome = Get-CsdChromePath $ChromePath
    switch ($Action) {
        'status' { Show-CsdStatus -ChromePath $chrome -MachineScope:$MachineScope }
        'install' {
            if ($WhatIfPreference) {
                $preview = @(New-CsdPlan -ChromePath $chrome -MachineScope:$MachineScope -FullCoverage:$FullCoverage)
                Write-Host "Planned change count: $($preview.Count)"
                if ($preview.Count -gt 0) { $preview | Select-Object Type, Name, Path | Format-Table -AutoSize }
            }
            if ($PSCmdlet.ShouldProcess('Chrome launch surfaces', "add $script:Flag")) { Install-Csd -ChromePath $chrome -MachineScope:$MachineScope -FullCoverage:$FullCoverage }
        }
        'uninstall' { if ($PSCmdlet.ShouldProcess('managed launch surfaces', 'restore saved values')) { Uninstall-Csd -Force:$Force } }
        'restart' { if ($PSCmdlet.ShouldProcess('Google Chrome', 'gracefully restart with session restore')) { Restart-Csd -ChromePath $chrome -ShutdownTimeoutSeconds $ShutdownTimeoutSeconds -Force:$Force } }
        'repair' { if ($PSCmdlet.ShouldProcess('managed Chrome launch surfaces', 'repair drift')) { Repair-Csd -ChromePath $chrome; Ensure-CsdRegistryWatcher } else { Repair-Csd -ChromePath $chrome -WhatIf } }
        'watch' { if ($PSCmdlet.ShouldProcess('current-user Chrome autorun registration', 'watch registry changes')) { Watch-CsdChromeAutorun -ChromePath $chrome } }
        'guardian-install' { if ($PSCmdlet.ShouldProcess('Windows Task Scheduler', 'enable recurring Chrome launch repair')) { Install-CsdGuardian -ChromePath $chrome } }
        'guardian-remove' { if ($PSCmdlet.ShouldProcess('Windows Task Scheduler', 'remove recurring Chrome launch repair')) { Remove-CsdGuardian } }
    }
}

$publicFunctions = @('Invoke-ChromeSilentDebugger')

if ($env:CSD_TEST_EXPORT_INTERNALS -eq '1') {
    $publicFunctions += @(
        'Test-CsdFlagPresent'
        'Add-CsdFlagToArgs'
        'Split-CsdExeCommand'
        'Add-CsdFlagToCommand'
        'Test-CsdAppShortcutArgs'
        'Get-CsdChromePath'
        'Get-CsdRegValue'
        'Set-CsdRegValue'
        'Remove-CsdRegValue'
        'Get-CsdShortcut'
        'Set-CsdShortcutArgs'
        'New-CsdPlan'
        'New-CsdMutation'
        'Set-CsdMutation'
        'Restore-CsdMutation'
        'Get-CsdState'
        'Save-CsdState'
        'Test-CsdAutomationChromeCommand'
        'Find-CsdMutationIndex'
        'Repair-Csd'
        'Initialize-CsdRegistryNotifier'
        'Register-CsdRegistryChange'
        'Test-CsdChromeAutorunDrift'
        'Test-CsdGuardianTaskOwned'
        'New-CsdGuardianHiddenAction'
        'New-CsdGuardianDailyTrigger'
    )
}

Export-ModuleMember -Function $publicFunctions












