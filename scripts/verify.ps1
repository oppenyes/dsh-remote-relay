<#
.SYNOPSIS
    End-to-end 4-stage verification from the Control PC:
    [1/4] Cloud Relay SSH + loopback tunnel port listening;
    [2/4] Passwordless ProxyJump SSH to Remote Windows Worker;
    [3/4] Remote runtime & isolation patch files present;
    [4/4] Live headless DSH invocation + isolated session check.
#>
[CmdletBinding()]
param(
    [string]$Alias = "lab-dsh",
    [switch]$SkipLiveModelTest
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ProfilePath = Join-Path $RepoRoot ".local-profiles\$Alias.local.json"
if (-not (Test-Path $ProfilePath)) {
    throw "Local profile not found: $ProfilePath. Run .\scripts\2-setup-client.ps1 first."
}
$cfg = Get-Content -Path $ProfilePath -Raw -Encoding UTF8 | ConvertFrom-Json

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  dsh-remote-relay | End-to-End Verification ($Alias)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# [1/4] Relay loopback port
Write-Host "[1/4] Checking Cloud Relay ($($cfg.relayAlias)) loopback port $($cfg.tunnelPort)..." -ForegroundColor Green
$listenOut = (& ssh.exe -o BatchMode=yes -o ConnectTimeout=10 $cfg.relayAlias "ss -tln | grep ':$($cfg.tunnelPort) ' || true") -join "`n"
if ($LASTEXITCODE -ne 0) {
    throw "Cannot reach Cloud Relay '$($cfg.relayAlias)'. Check SSH config or network."
}
if ([string]::IsNullOrWhiteSpace($listenOut)) {
    throw "Port $($cfg.tunnelPort) is NOT listening on Cloud Relay. Check Scheduled Task 'DshRelay_$Alias' and tunnel.log on the worker."
}
Write-Host "      PASS: $listenOut"

# [2/4] Passwordless SSH jump to Worker
Write-Host "[2/4] Testing ProxyJump SSH to Worker ($($cfg.sshAlias))..." -ForegroundColor Green
$hostOut = (& ssh.exe -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=12 $cfg.sshAlias "hostname") -join ""
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($hostOut)) {
    throw "ProxyJump SSH to '$($cfg.sshAlias)' failed. Verify Worker sshd & authorized_keys."
}
Write-Host "      PASS: connected to worker hostname='$($hostOut.Trim())'"

# [3/4] Remote runtime & isolation files
Write-Host "[3/4] Checking remote runtime & sandbox patch under $($cfg.workDir)\_remote..." -ForegroundColor Green
$workB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($cfg.workDir))
$chkScript = @"
`$ProgressPreference = 'SilentlyContinue'
`$w = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$workB64'))
`$ok1 = Test-Path (Join-Path `$w '_remote\dsh_runtime.json')
`$ok2 = Test-Path (Join-Path `$w '_remote\sandbox.patch.yml')
Write-Output "RUNTIME=`$ok1 PATCH=`$ok2"
if (-not (`$ok1 -and `$ok2)) { exit 1 }
"@
$enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($chkScript))
$chkOut = (& ssh.exe -o BatchMode=yes -o ConnectTimeout=12 $cfg.sshAlias "powershell -NoProfile -OutputFormat Text -EncodedCommand $enc") -join ""
if ($LASTEXITCODE -ne 0) {
    throw "Missing remote files: $chkOut"
}
Write-Host "      PASS: $($chkOut.Trim())"

# [4/4] Live headless DSH test
if ($SkipLiveModelTest) {
    Write-Host "[4/4] Skipped live headless DSH test (-SkipLiveModelTest)." -ForegroundColor Yellow
} else {
    Write-Host "[4/4] Running live headless DSH smoke test (model=$($cfg.defaultModel))..." -ForegroundColor Green
    $runner = Join-Path $RepoRoot "templates\run-remote-dsh.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -ConfigFile $ProfilePath `
        -TimeoutSeconds 90 `
        -Prompt "Do not use any tools. Reply strictly with: DSH_RELAY_VERIFY_OK"
    if ($LASTEXITCODE -ne 0) {
        throw "Live headless DSH test failed with exit code $LASTEXITCODE."
    }
    Write-Host "      Checking isolated session list:" -ForegroundColor Green
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -ConfigFile $ProfilePath -ListSessions
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  ALL CHECKS PASSED! Ready to use via Antigravity or DSH." -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Cyan
