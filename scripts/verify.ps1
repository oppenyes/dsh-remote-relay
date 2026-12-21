<#
.SYNOPSIS
    End-to-end 4-stage verification from the Control PC.
    Reads private local settings from %USERPROFILE%\.dsh-remote-relay\config.json (or -ConfigFile).
#>
[CmdletBinding()]
param(
    [string]$ConfigFile = "",
    [switch]$SkipLiveModelTest
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $ConfigFile) {
    $ConfigFile = Join-Path $env:USERPROFILE ".dsh-remote-relay\config.json"
}
if (-not (Test-Path $ConfigFile)) {
    throw "Local config not found: $ConfigFile. Run .\scripts\2-setup-client.ps1 or .\scripts\install-skill.ps1 first."
}
$cfg = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  dsh-remote-relay | End-to-End Verification ($($cfg.sshAlias))" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# [1/4] Relay loopback port (optional if relayAlias is configured)
if ($cfg.relayAlias -and $cfg.tunnelPort) {
    Write-Host "[1/4] Checking Cloud Relay ($($cfg.relayAlias)) loopback port $($cfg.tunnelPort)..." -ForegroundColor Green
    $listenOut = (& ssh.exe -o BatchMode=yes -o ConnectTimeout=10 $cfg.relayAlias "ss -tln | grep ':$($cfg.tunnelPort) ' || true") -join "`n"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "      WARN: Could not directly query relayAlias '$($cfg.relayAlias)'; proceeding to test '$($cfg.sshAlias)'." -ForegroundColor Yellow
    } elseif ([string]::IsNullOrWhiteSpace($listenOut)) {
        throw "Port $($cfg.tunnelPort) is NOT listening on Cloud Relay. Check worker tunnel task & tunnel.log."
    } else {
        Write-Host "      PASS: $listenOut"
    }
} else {
    Write-Host "[1/4] Skipping direct relay check (using pre-configured SSH alias '$($cfg.sshAlias)')." -ForegroundColor Gray
}

# [2/4] Passwordless SSH jump to Worker
Write-Host "[2/4] Testing SSH connectivity to Worker ($($cfg.sshAlias))..." -ForegroundColor Green
$hostOut = (& ssh.exe -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=12 $cfg.sshAlias "hostname") -join ""
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($hostOut)) {
    throw "SSH to '$($cfg.sshAlias)' failed. Verify Worker sshd & authorized_keys."
}
Write-Host "      PASS: connected to worker hostname='$($hostOut.Trim())'"

# [3/4] Remote isolation patch presence
Write-Host "[3/4] Checking remote sandbox patch under $($cfg.workDir)\_remote..." -ForegroundColor Green
$workB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($cfg.workDir))
$chkScript = @'
$ProgressPreference = 'SilentlyContinue'
$w = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__WORK_B64__'))
$r = Join-Path $w '_remote'
$patches = @(Get-ChildItem $r -Filter '*sandbox*.patch.yml' -ErrorAction SilentlyContinue)
Write-Output ("PATCH_COUNT=" + $patches.Count + " FILES=" + (($patches | ForEach-Object { $_.Name }) -join ','))
if ($patches.Count -eq 0) { exit 1 }
'@
$chkScript = $chkScript.Replace('__WORK_B64__', $workB64)
$enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($chkScript))
$chkOut = (& ssh.exe -o BatchMode=yes -o ConnectTimeout=12 $cfg.sshAlias "powershell -NoProfile -OutputFormat Text -EncodedCommand $enc") -join ""
if ($LASTEXITCODE -ne 0) {
    throw "Missing remote sandbox patch: $chkOut"
}
Write-Host "      PASS: $($chkOut.Trim())"

# [4/4] Live headless DSH test
if ($SkipLiveModelTest) {
    Write-Host "[4/4] Skipped live headless DSH test (-SkipLiveModelTest)." -ForegroundColor Yellow
} else {
    Write-Host "[4/4] Running live headless DSH smoke test (model=$($cfg.defaultModel))..." -ForegroundColor Green
    $runner = Join-Path $RepoRoot "runner\run-remote-dsh.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -ConfigFile $ConfigFile `
        -TimeoutSeconds 90 `
        -Prompt "Do not use any tools. Reply strictly with: DSH_RELAY_VERIFY_OK"
    if ($LASTEXITCODE -ne 0) {
        throw "Live headless DSH test failed with exit code $LASTEXITCODE."
    }
    Write-Host "      Checking isolated session list:" -ForegroundColor Green
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -ConfigFile $ConfigFile -ListSessions
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  ALL CHECKS PASSED! Ready for WorkBuddy / DSH / Antigravity." -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Cyan
