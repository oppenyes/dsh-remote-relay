<#
.SYNOPSIS
    Step 2 (Control PC - Windows):
    One-shot client setup for a brand-new Relay + Worker pair.
    Collects minimal parameters, generates SSH key (if needed), pushes client pubkey +
    one-time bootstrap bundle to the Cloud Relay (zero manual copy-paste),
    updates ~/.ssh/config idempotently, installs Git-linked Skills for WorkBuddy / DSH / Antigravity,
    and prints the exact Step 3 command to run on the remote Windows worker.
#>
[CmdletBinding()]
param(
    [string]$RelayHost = "",
    [string]$RelayUser = "",
    [int]$RelayPort = 22,
    [string]$WorkerUser = "",
    [string]$WorkDir = "",
    [string]$Alias = "",
    [int]$TunnelPort = 2222,
    [ValidateSet("deepseek-flash", "deepseek-v4-pro")]
    [string]$DefaultModel = "deepseek-flash",
    [ValidateSet("low", "medium", "high", "max")]
    [string]$DefaultEffort = "high",
    [ValidateSet("all", "antigravity", "dsh", "workbuddy", "none")]
    [string]$InstallSkill = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$RepoRoot  = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Read-Default([string]$PromptText, [string]$DefaultVal = "", [bool]$Required = $false) {
    while ($true) {
        $label = if ($DefaultVal) { "$PromptText [$DefaultVal]" } else { $PromptText }
        $v = Read-Host $label
        if ([string]::IsNullOrWhiteSpace($v)) {
            if ($DefaultVal) { return $DefaultVal }
            if (-not $Required) { return "" }
            Write-Host "  (Required field, please enter a value.)" -ForegroundColor Yellow
            continue
        }
        return $v.Trim()
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  dsh-remote-relay | Step 2: Control PC (Client) Setup" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

if (-not $RelayHost)  { $RelayHost  = Read-Default "1) Cloud Relay Public IP / Domain" "" $true }
if (-not $RelayUser)  { $RelayUser  = Read-Default "2) Cloud Relay SSH Username (from Step 1)" "ubuntu" $true }
if (-not $WorkerUser) { $WorkerUser = Read-Default "3) Remote Windows Worker Username (run 'whoami' on worker)" "" $true }
if (-not $WorkDir)    { $WorkDir    = Read-Default "4) Isolated Workspace Directory on Worker (e.g. D:\dsh_work\me)" "" $true }
if (-not $Alias)      { $Alias      = Read-Default "5) SSH Alias for this Worker" "lab-dsh" $true }

$WorkDir = $WorkDir.Trim().TrimEnd("\")
if ($WorkDir -notmatch "^[A-Za-z]:\\") {
    throw "WorkDir must be an absolute Windows path (e.g. D:\work\me). Got: $WorkDir"
}
if ($Alias -notmatch "^[A-Za-z0-9._-]+$") {
    throw "Alias may only contain letters, digits, '.', '_', '-'. Got: $Alias"
}

if (-not $InstallSkill) {
    Write-Host ""
    Write-Host "6) Link Git-managed 'remote-dsh' Skill for:" -ForegroundColor White
    Write-Host "   [1] All (WorkBuddy + Local DSH + Antigravity) [Recommended]"
    Write-Host "   [2] Antigravity only (~/.gemini/config/skills)"
    Write-Host "   [3] Local DSH only (~/.dsh/skills)"
    Write-Host "   [4] WorkBuddy only (~/.workbuddy/skills)"
    Write-Host "   [5] Skip Skill linking (SSH + runner config only)"
    $choice = Read-Default "Select 1/2/3/4/5" "1" $true
    $InstallSkill = switch ($choice) {
        "1" { "all" }
        "2" { "antigravity" }
        "3" { "dsh" }
        "4" { "workbuddy" }
        default { "none" }
    }
}

# 1. Ensure local SSH keypair exists
Write-Host ""
Write-Host "[1/3] Checking local SSH key..." -ForegroundColor Green
$SshDir  = Join-Path $env:USERPROFILE ".ssh"
$KeyPath = Join-Path $SshDir "id_ed25519"
$PubPath = "$KeyPath.pub"
New-Item -ItemType Directory -Force -Path $SshDir | Out-Null

if (-not (Test-Path $PubPath)) {
    Write-Host "      Generating passwordless ed25519 keypair at $KeyPath ..."
    cmd.exe /c "ssh-keygen -t ed25519 -N `"`" -f `"$KeyPath`""
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $PubPath)) {
        throw "ssh-keygen failed. Ensure OpenSSH Client is installed on Windows."
    }
}
$ClientPubKey = (Get-Content -Path $PubPath -Raw -Encoding Ascii).Trim()
Write-Host "      OK: using $PubPath"

# 2. Push client pubkey + one-time bootstrap bundle to Cloud Relay in ONE SSH call
Write-Host "[2/3] Pushing public key & one-time bootstrap bundle to Cloud Relay ($RelayUser@$RelayHost)..." -ForegroundColor Green
Write-Host "      (If not yet passwordless on Relay, enter your Cloud Relay password ONCE below.)" -ForegroundColor Yellow

$bootstrapObj = [ordered]@{
    version       = 1
    alias         = $Alias
    relayHost     = $RelayHost
    relayUser     = $RelayUser
    relayPort     = $RelayPort
    tunnelPort    = $TunnelPort
    workerUser    = $WorkerUser
    workDir       = $WorkDir
    defaultModel  = $DefaultModel
    defaultEffort = $DefaultEffort
    clientPubKey  = $ClientPubKey
    createdAt     = (Get-Date).ToString("o")
}
$bootstrapJson = $bootstrapObj | ConvertTo-Json -Depth 4
$bootstrapB64  = [Convert]::ToBase64String($Utf8NoBom.GetBytes($bootstrapJson))
$pubKeyB64     = [Convert]::ToBase64String($Utf8NoBom.GetBytes($ClientPubKey))

$remoteBash = @'
set -euo pipefail
mkdir -p "$HOME/.ssh" "$HOME/.dsh-relay-bootstrap"
chmod 700 "$HOME/.ssh" "$HOME/.dsh-relay-bootstrap"
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
PUB="$(printf '%s' '__PUB_B64__' | base64 -d)"
grep -qxF "$PUB" "$HOME/.ssh/authorized_keys" || printf '%s\n' "$PUB" >> "$HOME/.ssh/authorized_keys"
printf '%s' '__BOOT_B64__' | base64 -d > "$HOME/.dsh-relay-bootstrap/__ALIAS__.json"
chmod 600 "$HOME/.dsh-relay-bootstrap/__ALIAS__.json"
echo "RELAY_BOOTSTRAP_STORED_OK"
'@
$remoteBash = $remoteBash.Replace('__PUB_B64__', $pubKeyB64).Replace('__BOOT_B64__', $bootstrapB64).Replace('__ALIAS__', $Alias) -replace "`r`n", "`n"
$remoteBashB64 = [Convert]::ToBase64String($Utf8NoBom.GetBytes($remoteBash))

& ssh.exe -p $RelayPort -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" "printf '%s' '$remoteBashB64' | base64 -d | bash"
if ($LASTEXITCODE -ne 0) {
    throw "Failed to connect to Cloud Relay $RelayUser@$RelayHost. Verify IP, username, port $RelayPort, and firewall."
}

# 3. Delegate ~/.ssh/config, private config.json, and host skill junctions to install-skill.ps1
Write-Host "[3/3] Configuring ~/.ssh/config, private config, and Skill junctions..." -ForegroundColor Green
$installScript = Join-Path $RepoRoot "scripts\install-skill.ps1"
if ($InstallSkill -eq "none") {
    # Still write ~/.ssh/config and ~/.dsh-remote-relay/config.json by linking only repo
    $GlobalCfgDir = Join-Path $env:USERPROFILE ".dsh-remote-relay"
    New-Item -ItemType Directory -Force -Path $GlobalCfgDir | Out-Null
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installScript `
        -HostAgent antigravity -SshAlias $Alias -WorkDir $WorkDir `
        -RelayHost $RelayHost -RelayUser $RelayUser -RelayPort $RelayPort `
        -WorkerUser $WorkerUser -TunnelPort $TunnelPort `
        -DefaultModel $DefaultModel -DefaultEffort $DefaultEffort | Out-Null
    cmd.exe /c "rmdir `"$env:USERPROFILE\.gemini\config\skills\remote-dsh`"" 2>$null | Out-Null
    Write-Host "      OK: SSH config & private config.json written (skill linking skipped)."
} else {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installScript `
        -HostAgent $InstallSkill -SshAlias $Alias -WorkDir $WorkDir `
        -RelayHost $RelayHost -RelayUser $RelayUser -RelayPort $RelayPort `
        -WorkerUser $WorkerUser -TunnelPort $TunnelPort `
        -DefaultModel $DefaultModel -DefaultEffort $DefaultEffort
    if ($LASTEXITCODE -ne 0) { throw "install-skill.ps1 failed." }
}

$portArg = if ($RelayPort -ne 22) { " -RelayPort $RelayPort" } else { "" }
Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Step 2 Complete! Now run THIS SINGLE COMMAND on the" -ForegroundColor Green
Write-Host "  Remote Windows Worker (in Administrator PowerShell):" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  .\scripts\3-setup-worker.ps1 -RelayHost $RelayHost -RelayUser $RelayUser -Alias $Alias$portArg" -ForegroundColor Yellow
Write-Host ""
Write-Host "  After Step 3 finishes on the worker, run here to verify:" -ForegroundColor Cyan
Write-Host "  .\scripts\verify.ps1" -ForegroundColor White
Write-Host "============================================================" -ForegroundColor Cyan
