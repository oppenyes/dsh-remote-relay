<#
.SYNOPSIS
    Step 3 (Remote Windows Worker - Run in Administrator PowerShell):
    Zero back-and-forth worker setup.
    1) Pulls the one-time bootstrap bundle (client pubkey + workDir + tunnelPort) from Cloud Relay;
    2) Generates a dedicated passwordless tunnel key under <WorkDir>\_remote\, uploads its pubkey
       to the Cloud Relay, and deletes the temporary bootstrap bundle;
    3) Installs & starts Windows OpenSSH Server + firewall rule + BOM-free authorized_keys;
    4) Registers a background S4U Scheduled Task for auto-reconnecting SSH reverse tunnel;
    5) Auto-detects DSH Desktop (bundled Node + @deepseek-ai/dsh) or global dsh/npx CLI;
    6) Generates sandbox.patch.yml locking workspace writes and session history strictly inside <WorkDir>.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RelayHost,
    [Parameter(Mandatory = $true)]
    [string]$RelayUser,
    [string]$Alias = "lab-dsh",
    [int]$RelayPort = 22,
    [string]$WorkDir = "",
    [int]$TunnelPort = 0,
    [string]$ClientPubKey = "",
    [string]$DefaultModel = "",
    [string]$DefaultEffort = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# 0. Enforce Administrator elevation upfront
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "ERROR: Please right-click PowerShell and select 'Run as Administrator' before running Step 3." -ForegroundColor Red
    exit 1
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  dsh-remote-relay | Step 3: Remote Windows Worker Setup" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Current Windows User : $env:USERNAME"
Write-Host "  Cloud Relay          : $RelayUser@${RelayHost}:$RelayPort"
Write-Host "  Alias                : $Alias"
Write-Host ""

# 1. Pull bootstrap bundle from Cloud Relay (unless explicitly passed via CLI args)
if (-not $WorkDir -or -not $ClientPubKey) {
    Write-Host "[1/6] Pulling one-time bootstrap config from Cloud Relay..." -ForegroundColor Green
    Write-Host "      (Enter your Cloud Relay password ONCE if prompted.)" -ForegroundColor Yellow

    $pullCmd = "cat `"`$HOME/.dsh-relay-bootstrap/${Alias}.json`""
    $jsonRaw = (& ssh.exe -p $RelayPort -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" $pullCmd) -join "`n"
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($jsonRaw)) {
        throw "Could not fetch ~/.dsh-relay-bootstrap/${Alias}.json from $RelayUser@$RelayHost. Ensure Step 2 ran first with the same -Alias."
    }
    $boot = $jsonRaw | ConvertFrom-Json
    if (-not $WorkDir)       { $WorkDir       = $boot.workDir }
    if ($TunnelPort -le 0)   { $TunnelPort    = [int]$boot.tunnelPort }
    if (-not $ClientPubKey)  { $ClientPubKey  = $boot.clientPubKey }
    if (-not $DefaultModel)  { $DefaultModel  = $boot.defaultModel }
    if (-not $DefaultEffort) { $DefaultEffort = $boot.defaultEffort }
    Write-Host "      OK: fetched workspace='$WorkDir', tunnelPort=$TunnelPort, model='$DefaultModel'"
}

if ($TunnelPort -le 0)   { $TunnelPort = 2222 }
if (-not $DefaultModel)  { $DefaultModel = "deepseek-flash" }
if (-not $DefaultEffort) { $DefaultEffort = "high" }

$WorkDir = $WorkDir.Trim().TrimEnd("\")
$RemoteDir = Join-Path $WorkDir "_remote"
New-Item -ItemType Directory -Force -Path $RemoteDir | Out-Null

# 2. Generate dedicated tunnel key inside <WorkDir>\_remote and push to Relay + delete bootstrap file
Write-Host "[2/6] Setting up dedicated tunnel key & completing Relay key exchange..." -ForegroundColor Green
$TunnelKey  = Join-Path $RemoteDir "relay_tunnel_key"
$TunnelPub  = "$TunnelKey.pub"
$KnownHosts = Join-Path $RemoteDir "known_hosts"

if (-not (Test-Path $TunnelKey)) {
    cmd.exe /c "ssh-keygen -t ed25519 -N `"`" -f `"$TunnelKey`""
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $TunnelPub)) {
        throw "Failed to generate tunnel keypair at $TunnelKey."
    }
}

# Lock private key exclusively to current user (prevents Windows OpenSSH 'bad permissions')
& icacls.exe $TunnelKey /setowner "$env:USERNAME" | Out-Null
& icacls.exe $TunnelKey /inheritance:r /grant "${env:USERNAME}:F" | Out-Null

$tunnelPubText = (Get-Content -Path $TunnelPub -Raw -Encoding Ascii).Trim()
$tunnelPubB64  = [Convert]::ToBase64String($Utf8NoBom.GetBytes($tunnelPubText))
$finalizeRelayBash = @"
set -euo pipefail
mkdir -p "\$HOME/.ssh"
chmod 700 "\$HOME/.ssh"
touch "\$HOME/.ssh/authorized_keys"
chmod 600 "\$HOME/.ssh/authorized_keys"
PUB="\$(printf '%s' '$tunnelPubB64' | base64 -d)"
grep -qxF "\$PUB" "\$HOME/.ssh/authorized_keys" || printf '%s\n' "\$PUB" >> "\$HOME/.ssh/authorized_keys"
rm -f "\$HOME/.dsh-relay-bootstrap/${Alias}.json"
echo "RELAY_TUNNEL_KEY_INSTALLED_OK"
"@
$finalizeB64 = [Convert]::ToBase64String($Utf8NoBom.GetBytes($finalizeRelayBash -replace "`r`n", "`n"))

# Try tunnel key first (if re-running); fallback to normal ssh auth
& ssh.exe -p $RelayPort -i $TunnelKey -o BatchMode=yes -o "UserKnownHostsFile=$KnownHosts" -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" "printf '%s' '$finalizeB64' | base64 -d | bash" 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "      (Enter your Cloud Relay password one last time to register the tunnel key...)" -ForegroundColor Yellow
    & ssh.exe -p $RelayPort -o "UserKnownHostsFile=$KnownHosts" -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" "printf '%s' '$finalizeB64' | base64 -d | bash"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to upload tunnel public key to Cloud Relay."
    }
}

# Verify passwordless tunnel key works cleanly
& ssh.exe -p $RelayPort -i $TunnelKey -o BatchMode=yes -o "UserKnownHostsFile=$KnownHosts" -o StrictHostKeyChecking=accept-new "$RelayUser@$RelayHost" "echo TUNNEL_AUTH_OK" | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Passwordless verification with $TunnelKey failed."
}
Write-Host "      OK: tunnel key authorized on Relay and temporary bootstrap bundle deleted."

# 3. Install & start OpenSSH Server + write BOM-free authorized_keys
Write-Host "[3/6] Enabling Windows OpenSSH Server & authorizing Control PC key..." -ForegroundColor Green
$cap = Get-WindowsCapability -Online | Where-Object Name -like 'OpenSSH.Server*' | Select-Object -First 1
if ($cap -and $cap.State -ne 'Installed') {
    Add-WindowsCapability -Online -Name $cap.Name | Out-Null
}
Start-Service sshd
Set-Service -Name sshd -StartupType Automatic
if (-not (Get-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -DisplayName "OpenSSH Server (sshd)" -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}

function Add-UniqueAuthorizedKey([string]$AuthFile, [string]$PubLine) {
    $parent = Split-Path -Parent $AuthFile
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    $lines = @()
    if (Test-Path $AuthFile) {
        $lines = @(Get-Content -Path $AuthFile -Encoding Ascii | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    if ($lines -notcontains $PubLine) {
        $lines += $PubLine
    }
    [System.IO.File]::WriteAllText($AuthFile, ($lines -join "`n") + "`n", $Utf8NoBom)
}

# Administrators on Windows OpenSSH MUST use C:\ProgramData\ssh\administrators_authorized_keys
$adminAuthFile = "C:\ProgramData\ssh\administrators_authorized_keys"
Add-UniqueAuthorizedKey $adminAuthFile $ClientPubKey
& icacls.exe $adminAuthFile /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F" | Out-Null

# Also update user .ssh/authorized_keys in case sshd_config was customized
$userAuthFile = Join-Path $env:USERPROFILE ".ssh\authorized_keys"
Add-UniqueAuthorizedKey $userAuthFile $ClientPubKey
Write-Host "      OK: sshd running and Control PC key authorized (BOM-free)."

# 4. Register background S4U Scheduled Task for persistent reverse tunnel
Write-Host "[4/6] Registering auto-reconnecting background SSH tunnel (S4U task)..." -ForegroundColor Green
$TaskName   = "DshRelay_$Alias"
$KeepScript = Join-Path $RemoteDir "keep_ssh.ps1"
$LogFile    = Join-Path $RemoteDir "tunnel.log"

# Stop old task / lingering ssh process for this tunnel key
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
$keyEsc = [regex]::Escape($TunnelKey)
$keepEsc = [regex]::Escape($KeepScript)
Get-CimInstance Win32_Process | Where-Object {
    $_.CommandLine -and ($_.CommandLine -match $keyEsc -or $_.CommandLine -match $keepEsc)
} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

$keepContent = @"
`$KeyPath    = "$TunnelKey"
`$KnownHosts = "$KnownHosts"
`$LogPath    = "$LogFile"
while (`$true) {
    "`$(Get-Date -Format 's') connecting..." | Out-File `$LogPath -Encoding utf8 -Append
    ssh.exe -N -p $RelayPort -i `$KeyPath ``
        -o "UserKnownHostsFile=`$KnownHosts" ``
        -o "StrictHostKeyChecking=accept-new" ``
        -o "ServerAliveInterval=15" ``
        -o "ServerAliveCountMax=3" ``
        -o "ExitOnForwardFailure=yes" ``
        -R ${TunnelPort}:127.0.0.1:22 ${RelayUser}@${RelayHost} 2>> `$LogPath
    "`$(Get-Date -Format 's') exited `$LASTEXITCODE, retry in 10s" | Out-File `$LogPath -Encoding utf8 -Append
    Start-Sleep -Seconds 10
}
"@
[System.IO.File]::WriteAllText($KeepScript, $keepContent, $Utf8NoBom)

$action    = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$KeepScript`""
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType S4U -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit (New-TimeSpan -Days 0)
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

Remove-Item $LogFile -Force -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 4
$logTail = if (Test-Path $LogFile) { Get-Content $LogFile -Tail 5 } else { @() }
Write-Host "      Task '$TaskName' started. Recent tunnel.log:"
$logTail | ForEach-Object { Write-Host "        $_" -ForegroundColor Gray }

# 5. Auto-detect installed DSH runtime (DSH Desktop bundled Node+CLI, global dsh, or npx)
Write-Host "[5/6] Auto-detecting DSH runtime on this workstation..." -ForegroundColor Green

function Find-DshRuntime {
    # Priority A: Unpacked DSH Desktop (resources\app\node_modules\@deepseek-ai\dsh\lib\bin.js + bundled node.exe)
    $desktopCandidates = New-Object System.Collections.Generic.List[string]
    Get-Process *dsh*, *deepseek* -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Path) { $desktopCandidates.Add((Split-Path -Parent $_.Path)) }
    }
    foreach ($p in @(
        "D:\deepseek\DSH Desktop",
        "D:\Program\Dsh",
        "C:\Program Files\DSH Desktop",
        "C:\Program Files\DeepSeek Harness",
        (Join-Path $env:LOCALAPPDATA "Programs\DSH Desktop"),
        (Join-Path $env:LOCALAPPDATA "Programs\dsh-desktop")
    )) { $desktopCandidates.Add($p) }

    $foundBin = ""
    foreach ($dir in ($desktopCandidates | Select-Object -Unique)) {
        $cand = Join-Path $dir "resources\app\node_modules\@deepseek-ai\dsh\lib\bin.js"
        if (Test-Path $cand) { $foundBin = $cand; break }
    }

    $foundNode = ""
    $runtimeRoot = Join-Path $env:USERPROFILE ".dsh\dsh-runtimes"
    if (Test-Path $runtimeRoot) {
        $n = Get-ChildItem $runtimeRoot -Recurse -Filter "node.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($n) { $foundNode = $n.FullName }
    }
    if (-not $foundNode) {
        $cmdNode = Get-Command node.exe -ErrorAction SilentlyContinue
        if ($cmdNode) { $foundNode = $cmdNode.Source }
    }

    if ($foundBin -and $foundNode) {
        return [ordered]@{ mode = "desktop-node"; nodePath = $foundNode; dshBinPath = $foundBin }
    }

    # Priority B: Global dsh CLI
    $cmdDsh = Get-Command dsh -ErrorAction SilentlyContinue
    if ($cmdDsh) {
        return [ordered]@{ mode = "global-dsh"; dshPath = $cmdDsh.Source }
    }

    # Priority C: npx fallback
    $cmdNpx = Get-Command npx -ErrorAction SilentlyContinue
    if ($cmdNpx) {
        return [ordered]@{ mode = "npx"; npxPath = $cmdNpx.Source }
    }

    return $null
}

$rt = Find-DshRuntime
if (-not $rt) {
    Write-Host "      Could not auto-detect DSH Desktop / global dsh / npx." -ForegroundColor Yellow
    $mNode = (Read-Host "      Enter full path to node.exe").Trim().Trim('"')
    $mBin  = (Read-Host "      Enter full path to @deepseek-ai\dsh\lib\bin.js").Trim().Trim('"')
    if (-not (Test-Path $mNode) -or -not (Test-Path $mBin)) {
        throw "Provided node.exe or bin.js path does not exist."
    }
    $rt = [ordered]@{ mode = "desktop-node"; nodePath = $mNode; dshBinPath = $mBin }
}

$RuntimeFile = Join-Path $RemoteDir "dsh_runtime.json"
[System.IO.File]::WriteAllText($RuntimeFile, ($rt | ConvertTo-Json -Depth 3), $Utf8NoBom)
Write-Host "      OK: detected DSH runtime mode='$($rt.mode)' -> saved to $RuntimeFile"

# 6. Generate strict workspace + isolated session sandbox.patch.yml
Write-Host "[6/6] Writing isolated sandbox.patch.yml (workspace & session lock)..." -ForegroundColor Green
$WorkEsc     = $WorkDir.Replace("\", "\\")
$SessEsc     = (Join-Path $RemoteDir "dsh_data\sessions").Replace("\", "\\")
$StorageEsc  = (Join-Path $RemoteDir "dsh_data\storages").Replace("\", "\\")

$patchLines = @(
    '- id: credentials',
    '  disabled: false',
    '- id: authorization',
    '  disabled: false',
    '- id: deepseek-account',
    '  disabled: false',
    '  config:',
    '    desktopPlatform: win32',
    '- id: agent-default-model',
    '  config:',
    '    provider: deepseek-account',
    "    model: !!js process.env.DSH_REMOTE_MODEL ?? '$DefaultModel'",
    "    reasoningEffort: !!js process.env.DSH_REMOTE_EFFORT ?? '$DefaultEffort'",
    '- id: session-persistence-jsonl',
    '  config:',
    "    root: `"$SessEsc`"",
    '- id: storage-json',
    '  config:',
    "    root: `"$StorageEsc`"",
    '- id: sandbox-policy',
    '  config:',
    '    mode: workspace-write',
    "    workspaceRoot: `"$WorkEsc`"",
    '- id: approval',
    '  config:',
    '    policy: never',
    '- id: permission',
    '  config:',
    '    defaultPreset: remote-workspace',
    '    presets:',
    '      remote-workspace:',
    '        sandbox: workspace-write',
    '        approval: never'
) -join "`n"

$PatchFile = Join-Path $RemoteDir "sandbox.patch.yml"
[System.IO.File]::WriteAllText($PatchFile, $patchLines + "`n", $Utf8NoBom)

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Step 3 Complete! Remote Worker is live." -ForegroundColor Green
Write-Host "  - Workspace Lock : $WorkDir"
Write-Host "  - Isolated Data  : $RemoteDir\dsh_data"
Write-Host "  - Tunnel Task    : $TaskName (S4U, auto-starts on boot)"
Write-Host ""
Write-Host "  Go back to your Control PC and run:" -ForegroundColor Yellow
Write-Host "    .\scripts\verify.ps1 -Alias $Alias" -ForegroundColor White
Write-Host "============================================================" -ForegroundColor Cyan
