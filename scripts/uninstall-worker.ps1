<#
.SYNOPSIS
    Cleanly removes the background SSH tunnel task and _remote metadata folder
    on the Remote Windows Worker without touching any user code files or OpenSSH Server.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$WorkDir,
    [string]$Alias = "lab-dsh"
)

$ErrorActionPreference = "Stop"
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: Run in Administrator PowerShell." -ForegroundColor Red
    exit 1
}

$WorkDir   = $WorkDir.Trim().TrimEnd("\")
$RemoteDir = Join-Path $WorkDir "_remote"
$TaskName  = "DshRelay_$Alias"

Write-Host "Stopping & unregistering Scheduled Task '$TaskName'..." -ForegroundColor Yellow
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

$remoteEsc = [regex]::Escape($RemoteDir)
Get-CimInstance Win32_Process | Where-Object {
    $_.CommandLine -and $_.CommandLine -match $remoteEsc
} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if (Test-Path $RemoteDir) {
    Write-Host "Removing '$RemoteDir' (tunnel key, logs, isolated dsh_data)..." -ForegroundColor Yellow
    Remove-Item -Path $RemoteDir -Recurse -Force
}

Write-Host "Done. User files inside '$WorkDir' and system OpenSSH Server were left untouched." -ForegroundColor Green
