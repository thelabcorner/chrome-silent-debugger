[CmdletBinding()]
param(
    [string]$ChromePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ChromePath)) {
    $appPathKeys = @(
        'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe'
        'Registry::HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe'
    )

    foreach ($key in $appPathKeys) {
        if (-not (Test-Path -LiteralPath $key)) {
            continue
        }

        $candidate = (Get-Item -LiteralPath $key).GetValue('')
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            $ChromePath = $candidate
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($ChromePath)) {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe')
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )

    $ChromePath = $candidates |
        Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } |
        Select-Object -First 1
}

if ([string]::IsNullOrWhiteSpace($ChromePath) -or -not (Test-Path -LiteralPath $ChromePath)) {
    Write-Output 'SKIP: Google Chrome was not found.'
    exit 0
}

$profile = Join-Path ([IO.Path]::GetTempPath()) (
    'ChromeSilentDebugger.Integration.' + [guid]::NewGuid().ToString('N')
)

$profileArgument = "--user-data-dir=$profile"
$browserProcess = $null

function Get-IsolatedBrowserProcess {
    Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.CommandLine -and
            $_.CommandLine.Contains($profileArgument) -and
            $_.CommandLine -notmatch '\s--type='
        } |
        Select-Object -First 1
}

try {
    New-Item -ItemType Directory -Path $profile -Force | Out-Null

    $arguments = @(
        $profileArgument
        '--no-first-run'
        '--disable-default-apps'
        '--headless=new'
        '--remote-debugging-port=0'
        '--silent-debugger-extension-api'
        'about:blank'
    )

    Start-Process -FilePath $ChromePath -ArgumentList $arguments | Out-Null

    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    do {
        Start-Sleep -Milliseconds 200
        $browserProcess = Get-IsolatedBrowserProcess
    } while ($null -eq $browserProcess -and [DateTime]::UtcNow -lt $deadline)

    if ($null -eq $browserProcess) {
        throw 'The isolated Chrome browser process did not start.'
    }

    if ($browserProcess.CommandLine -notmatch '(?i)(^|\s)--silent-debugger-extension-api(?:\s|=|$)') {
        throw 'Chrome started without the silent debugger switch.'
    }

    if (-not $browserProcess.CommandLine.Contains($profileArgument)) {
        throw 'The test browser did not use the isolated profile.'
    }

    $version = (Get-Item -LiteralPath $ChromePath).VersionInfo.FileVersion
    Write-Output "PASS: Chrome $version accepted the silent debugger switch in an isolated profile."
}
finally {
    if ($null -ne $browserProcess) {
        Stop-Process -Id $browserProcess.ProcessId -Force -ErrorAction SilentlyContinue
    }

    Start-Sleep -Milliseconds 500
    Remove-Item -LiteralPath $profile -Recurse -Force -ErrorAction SilentlyContinue
}
