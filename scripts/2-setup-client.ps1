<#
.SYNOPSIS
    Step 2 (Control PC - Windows):
    One-shot client setup. Collects minimal parameters, generates SSH key (if needed),
    pushes client pubkey + one-time bootstrap bundle to the Cloud Relay (zero manual copy-paste),
    updates ~/.ssh/config idempotently, installs local Antigravity and/or DSH skills,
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
    [ValidateSet("both", "antigravity", "dsh", "none")]
    [string]$InstallSkill = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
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
    Write-Host "6) Install local AI Agent Skill for:" -ForegroundColor White
    Write-Host "   [1] Both Antigravity & Local DSH (Recommended)"
    Write-Host "   [2] Antigravity only (~/.gemini/config/skills)"
    Write-Host "   [3] Local DSH only (~/.dsh/skills)"
    Write-Host "   [4] CLI script only (skip skill installation)"
    $choice = Read-Default "Select 1/2/3/4" "1" $true
    $InstallSkill = switch ($choice) {
        "1" { "both" }
        "2" { "antigravity" }
        "3" { "dsh" }
        default { "none" }
    }
}

$RelayAlias = "dsh-relay-$Alias"
$SkillName  = "$Alias-remote"

# 1. Ensure local SSH keypair exists
Write-Host ""
Write-Host "[1/4] Checking local SSH key..." -ForegroundColor Green
$SshDir = Join-Path $env:USERPROFILE ".ssh"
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
Write-Host "[2/4] Pushing public key & one-time bootstrap bundle to Cloud Relay ($RelayUser@$RelayHost)..." -ForegroundColor Green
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

$remoteBash = @"
set -euo pipefail
mkdir -p "\$HOME/.ssh" "\$HOME/.dsh-relay-bootstrap"
chmod 700 "\$HOME/.ssh" "\$HOME/.dsh-relay-bootstrap"
touch "\$HOME/.ssh/authorized_keys"
chmod 600 "\$HOME/.ssh/authorized_keys"
PUB="\$(printf '%s' '$pubKeyB64' | base64 -d)"
grep -qxF "\$PUB" "\$HOME/.ssh/authorized_keys" || printf '%s\n' "\$PUB" >> "\$HOME/.ssh/authorized_keys"
printf '%s' '$bootstrapB64' | base64 -d > "\$HOME/.dsh-relay-bootstrap/${Alias}.json"
chmod 600 "\$HOME/.dsh-relay-bootstrap/${Alias}.json"
echo "RELAY_BOOTSTRAP_STORED_OK"
"@
$remoteBashB64 = [Convert]::ToBase64String($Utf8NoBom.GetBytes($remoteBash -replace "`r`n", "`n"))

& ssh.exe -p $RelayPort -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" "printf '%s' '$remoteBashB64' | base64 -d | bash"
if ($LASTEXITCODE -ne 0) {
    throw "Failed to connect to Cloud Relay $RelayUser@$RelayHost. Verify IP, username, port $RelayPort, and firewall."
}

# 3. Idempotently update ~/.ssh/config
Write-Host "[3/4] Updating $SshDir\config (non-destructive managed block)..." -ForegroundColor Green
$SshConfigPath = Join-Path $SshDir "config"
$beginMarker = "# >>> dsh-remote-relay:$Alias >>>"
$endMarker   = "# <<< dsh-remote-relay:$Alias <<<"
$block = @"
$beginMarker
Host $RelayAlias
    HostName $RelayHost
    Port $RelayPort
    User $RelayUser
    ServerAliveInterval 30
    ServerAliveCountMax 10

Host $Alias
    HostName 127.0.0.1
    Port $TunnelPort
    User $WorkerUser
    ProxyJump $RelayAlias
    ServerAliveInterval 30
    ServerAliveCountMax 10
$endMarker
"@

$existing = if (Test-Path $SshConfigPath) { Get-Content -Path $SshConfigPath -Raw -Encoding UTF8 } else { "" }
$pattern = "(?s)" + [regex]::Escape($beginMarker) + ".*?" + [regex]::Escape($endMarker)
if ($existing -match $pattern) {
    $updated = [regex]::Replace($existing, $pattern, $block)
} else {
    $sep = if ($existing -and -not $existing.EndsWith("`n")) { "`n`n" } elseif ($existing) { "`n" } else { "" }
    $updated = $existing + $sep + $block + "`n"
}
[System.IO.File]::WriteAllText($SshConfigPath, $updated, $Utf8NoBom)
Write-Host "      OK: SSH aliases '$RelayAlias' and '$Alias' written."

# 4. Install local runner config + selected AI Agent Skills
Write-Host "[4/4] Installing local runner & selected Skills ($InstallSkill)..." -ForegroundColor Green

$localCfgObj = [ordered]@{
    sshAlias      = $Alias
    relayAlias    = $RelayAlias
    relayHost     = $RelayHost
    relayUser     = $RelayUser
    relayPort     = $RelayPort
    tunnelPort    = $TunnelPort
    workerUser    = $WorkerUser
    workDir       = $WorkDir
    defaultModel  = $DefaultModel
    defaultEffort = $DefaultEffort
}
$localCfgJson = $localCfgObj | ConvertTo-Json -Depth 4

# Always store a local profile copy in repo/local-profiles for verify.ps1
$profilesDir = Join-Path $RepoRoot ".local-profiles"
New-Item -ItemType Directory -Force -Path $profilesDir | Out-Null
[System.IO.File]::WriteAllText((Join-Path $profilesDir "$Alias.local.json"), $localCfgJson, $Utf8NoBom)

function Install-SkillBundle([string]$BaseSkillRoot, [string]$TemplateFile) {
    $destDir    = Join-Path $BaseSkillRoot $SkillName
    $scriptsDir = Join-Path $destDir "scripts"
    New-Item -ItemType Directory -Force -Path $scriptsDir | Out-Null

    Copy-Item (Join-Path $RepoRoot "templates\run-remote-dsh.ps1") (Join-Path $scriptsDir "run-remote-dsh.ps1") -Force
    [System.IO.File]::WriteAllText((Join-Path $destDir "config.json"), $localCfgJson, $Utf8NoBom)

    $tpl = Get-Content -Path (Join-Path $RepoRoot "templates\$TemplateFile") -Raw -Encoding UTF8
    $rendered = $tpl.Replace("{{SKILL_NAME}}", $SkillName)
    $rendered = $rendered.Replace("{{SSH_ALIAS}}", $Alias)
    $rendered = $rendered.Replace("{{WORK_DIR}}", $WorkDir)
    $rendered = $rendered.Replace("{{DEFAULT_MODEL}}", $DefaultModel)
    $rendered = $rendered.Replace("{{DEFAULT_EFFORT}}", $DefaultEffort)
    $rendered = $rendered.Replace("{{SKILL_DIR}}", $destDir)
    [System.IO.File]::WriteAllText((Join-Path $destDir "SKILL.md"), $rendered, $Utf8NoBom)
    Write-Host "      Installed Skill: $destDir"
}

if ($InstallSkill -eq "both" -or $InstallSkill -eq "antigravity") {
    Install-SkillBundle (Join-Path $env:USERPROFILE ".gemini\config\skills") "SKILL.antigravity.md"
}
if ($InstallSkill -eq "both" -or $InstallSkill -eq "dsh") {
    Install-SkillBundle (Join-Path $env:USERPROFILE ".dsh\skills") "SKILL.dsh.md"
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
Write-Host "  (Worker setup will automatically pull your pubkey & workspace settings" -ForegroundColor Gray
Write-Host "   from the Cloud Relay, upload its tunnel key, and delete the temp file.)" -ForegroundColor Gray
Write-Host ""
Write-Host "  After Step 3 finishes on the worker, run here to verify everything:" -ForegroundColor Cyan
Write-Host "  .\scripts\verify.ps1 -Alias $Alias" -ForegroundColor White
Write-Host "============================================================" -ForegroundColor Cyan
