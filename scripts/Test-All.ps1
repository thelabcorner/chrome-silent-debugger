[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$test = Join-Path $repo 'tests\Test.ps1'

Write-Host 'PowerShell 7'
& pwsh -NoLogo -NoProfile -File $test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host ''
Write-Host 'Windows PowerShell 5.1'
& powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $test
exit $LASTEXITCODE

