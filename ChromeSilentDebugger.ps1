[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Position = 0)]
    [ValidateSet('status', 'install', 'uninstall', 'restart', 'repair', 'watch', 'guardian-install', 'guardian-remove')]
    [string]$Action = 'status',

    [string]$ChromePath,

    [switch]$MachineScope,

    [switch]$FullCoverage,

    [switch]$Force,

    [ValidateRange(5, 120)]
    [int]$ShutdownTimeoutSeconds = 25
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$modulePath = Join-Path $PSScriptRoot 'src\ChromeSilentDebugger.psm1'
Import-Module $modulePath -Force

try {
    Invoke-ChromeSilentDebugger @PSBoundParameters
} catch {
    Write-Error $_
    exit 1
}
