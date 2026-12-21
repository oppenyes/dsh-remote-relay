<#
.SYNOPSIS
    Install or update the Git-managed `remote-dsh` Skill for WorkBuddy, Local DSH,
    and/or Antigravity on a Windows Control PC.
    - Stores all private config strictly OUTSIDE Git at %USERPROFILE%\.dsh-remote-relay\config.json
    - Creates directory Junctions into this Git repo so future `git pull` updates all hosts instantly
    - Optionally generates SSH key & appends ~/.ssh/config if -RelayHost/-RelayUser/-WorkerUser are supplied
#>
[CmdletBinding()]
param(
    [ValidateSet("workbuddy", "dsh", "antigravity", "all")]
    [string]$HostAgent = "all",
    [string]$SshAlias = "",
    [string]$WorkDir = "",
    [string]$PatchFileName = "",
    [ValidateSet("deepseek-flash", "deepseek-v4-pro")]
    [string]$DefaultModel = "deepseek-flash",
    [ValidateSet("low", "medium", "high", "max")]
    [string]$DefaultEffort = "high",
    [string]$SkillName = "remote-dsh",
    # Optional SSH bootstrap fields for a brand-new Control PC
    [string]$RelayHost = "",
    [string]$RelayUser = "",
    [int]$RelayPort = 22,
    [string]$WorkerUser = "",
    [int]$TunnelPort = 2222
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$RepoRoot     = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$GlobalCfgDir = Join-Path $env:USERPROFILE ".dsh-remote-relay"
$GlobalCfg    = Join-Path $GlobalCfgDir "config.json"
$RepoLink     = Join-Path $GlobalCfgDir "repo"

# Load existing local config as fallback defaults when re-running/updating
$existingCfg = $null
if (Test-Path $GlobalCfg) {
    try { $existingCfg = Get-Content -Path $GlobalCfg -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}

if (-not $SshAlias -and $existingCfg -and $existingCfg.sshAlias) { $SshAlias = $existingCfg.sshAlias }
if (-not $WorkDir  -and $existingCfg -and $existingCfg.workDir)  { $WorkDir  = $existingCfg.workDir }
if (-not $PatchFileName -and $existingCfg -and $existingCfg.patchFileName) { $PatchFileName = $existingCfg.patchFileName }
if (-not $RelayHost -and $existingCfg -and $existingCfg.relayHost) { $RelayHost = $existingCfg.relayHost }
if (-not $RelayUser -and $existingCfg -and $existingCfg.relayUser) { $RelayUser = $existingCfg.relayUser }
if (-not $WorkerUser -and $existingCfg -and $existingCfg.workerUser) { $WorkerUser = $existingCfg.workerUser }

if (-not $SshAlias) { $SshAlias = (Read-Host "SSH Alias for remote worker (e.g. lab-dsh)").Trim() }
if (-not $WorkDir)  { $WorkDir  = (Read-Host "Locked remote workspace path (e.g. D:\work\me)").Trim() }

$WorkDir = $WorkDir.Trim().TrimEnd("\")
if ($WorkDir -notmatch "^[A-Za-z]:\\") {
    throw "WorkDir must be an absolute Windows path (e.g. D:\work\me). Got: $WorkDir"
}
if ($SshAlias -notmatch "^[A-Za-z0-9._-]+$") {
    throw "SshAlias may only contain letters, digits, '.', '_', '-'. Got: $SshAlias"
}

function Set-DirectoryJunction([string]$LinkPath, [string]$TargetPath) {
    $parent = Split-Path -Parent $LinkPath
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    if (Test-Path -LiteralPath $LinkPath) {
        $item = Get-Item -LiteralPath $LinkPath -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            # Remove junction safely without touching target files
            cmd.exe /c "rmdir `"$LinkPath`"" | Out-Null
        } else {
            $backup = "${LinkPath}.bak_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
            Move-Item -LiteralPath $LinkPath -Destination $backup -Force
            Write-Host "  Backed up existing non-junction folder to: $backup" -ForegroundColor Yellow
        }
    }
    New-Item -ItemType Junction -Path $LinkPath -Target $TargetPath | Out-Null
}

# 1. Write private local config outside the Git repo + link ~/.dsh-remote-relay/repo
New-Item -ItemType Directory -Force -Path $GlobalCfgDir | Out-Null
Set-DirectoryJunction -LinkPath $RepoLink -TargetPath $RepoRoot

$relayAlias = "dsh-relay-$SshAlias"
$cfgObj = [ordered]@{
    sshAlias      = $SshAlias
    relayAlias    = $relayAlias
    relayHost     = $RelayHost
    relayUser     = $RelayUser
    relayPort     = $RelayPort
    tunnelPort    = $TunnelPort
    workerUser    = $WorkerUser
    workDir       = $WorkDir
    patchFileName = $PatchFileName
    defaultModel  = $DefaultModel
    defaultEffort = $DefaultEffort
}
[System.IO.File]::WriteAllText($GlobalCfg, ($cfgObj | ConvertTo-Json -Depth 4) + "`n", $Utf8NoBom)
Write-Host "OK: Private config saved outside Git at $GlobalCfg" -ForegroundColor Green
Write-Host "OK: Repo junction linked: $RepoLink -> $RepoRoot" -ForegroundColor Green

# 2. Optional SSH key + ~/.ssh/config setup for brand-new Control PCs
$PubKeyToShare = ""
if ($RelayHost -and $RelayUser -and $WorkerUser) {
    $SshDir  = Join-Path $env:USERPROFILE ".ssh"
    $KeyPath = Join-Path $SshDir "id_ed25519"
    $PubPath = "$KeyPath.pub"
    New-Item -ItemType Directory -Force -Path $SshDir | Out-Null
    if (-not (Test-Path $PubPath)) {
        cmd.exe /c "ssh-keygen -t ed25519 -N `"`" -f `"$KeyPath`""
        if ($LASTEXITCODE -ne 0) { throw "ssh-keygen failed." }
    }
    $PubKeyToShare = (Get-Content -Path $PubPath -Raw -Encoding Ascii).Trim()

    $SshConfigPath = Join-Path $SshDir "config"
    $beginMarker = "# >>> dsh-remote-relay:$SshAlias >>>"
    $endMarker   = "# <<< dsh-remote-relay:$SshAlias <<<"
    $block = @"
$beginMarker
Host $relayAlias
    HostName $RelayHost
    Port $RelayPort
    User $RelayUser
    ServerAliveInterval 30
    ServerAliveCountMax 10

Host $SshAlias
    HostName 127.0.0.1
    Port $TunnelPort
    User $WorkerUser
    ProxyJump $relayAlias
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
    Write-Host "OK: Updated $SshConfigPath with Host '$SshAlias' (via '$relayAlias')." -ForegroundColor Green
}

# 3. Link selected host agent skill directories via Junction
$hostMap = [ordered]@{
    workbuddy   = @{ destRoot = (Join-Path $env:USERPROFILE ".workbuddy\skills");     src = (Join-Path $RepoRoot "skills\workbuddy\remote-dsh") }
    dsh         = @{ destRoot = (Join-Path $env:USERPROFILE ".dsh\skills");           src = (Join-Path $RepoRoot "skills\dsh\remote-dsh") }
    antigravity = @{ destRoot = (Join-Path $env:USERPROFILE ".gemini\config\skills"); src = (Join-Path $RepoRoot "skills\antigravity\remote-dsh") }
}

$targets = if ($HostAgent -eq "all") { @("workbuddy", "dsh", "antigravity") } else { @($HostAgent) }
foreach ($h in $targets) {
    $info = $hostMap[$h]
    $link = Join-Path $info.destRoot $SkillName
    Set-DirectoryJunction -LinkPath $link -TargetPath $info.src
    Write-Host "OK: Linked [$h] skill: $link -> $($info.src)" -ForegroundColor Green
}

Write-Host ""
Write-Host "Installation complete! Future updates only need:" -ForegroundColor Cyan
Write-Host "  git -C `"$RepoLink`" pull --ff-only" -ForegroundColor White
if ($PubKeyToShare) {
    Write-Host ""
    Write-Host "If this PC is not yet authorized on your Relay & Worker, add this public key:" -ForegroundColor Yellow
    Write-Host "  $PubKeyToShare" -ForegroundColor White
}
