<#
.SYNOPSIS
    Generic remote DeepSeek Harness (DSH) runner over SSH ProxyJump tunnel.
    Reads deployment settings from config.json (next to this script or -ConfigFile),
    enforces strict workspace & session isolation, supports model/effort/PTC switches,
    optional remote timeout watchdog, and remote process cleanup.
#>
[CmdletBinding()]
param(
    [string]$Prompt = "",
    [string]$PromptFile = "",
    [string]$SubDir = "",
    [string]$ConfigFile = "",
    [string]$SshAlias = "",
    [string]$WorkDir = "",
    [ValidateSet("", "deepseek-flash", "deepseek-v4-pro")]
    [string]$Model = "",
    [ValidateSet("", "low", "medium", "high", "max")]
    [string]$Effort = "",
    [ValidateSet("standard", "ptc")]
    [string]$ToolsMode = "standard",
    [string]$SessionId = "",
    [int]$TimeoutSeconds = 0,
    [switch]$Json,
    [switch]$ListSessions,
    [switch]$KillActive
)

$ErrorActionPreference = "Stop"

# Resolve configuration file (defaults to ../config.json or ./config.json)
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ConfigFile) {
    $candidates = @(
        (Join-Path (Split-Path -Parent $ScriptDir) "config.json"),
        (Join-Path $ScriptDir "config.json")
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $ConfigFile = $c; break }
    }
}

$cfg = $null
if ($ConfigFile -and (Test-Path $ConfigFile)) {
    $cfg = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
}

if (-not $SshAlias) {
    $SshAlias = if ($env:DSH_RELAY_ALIAS) { $env:DSH_RELAY_ALIAS } elseif ($cfg -and $cfg.sshAlias) { $cfg.sshAlias } else { "" }
}
if (-not $WorkDir) {
    $WorkDir = if ($env:DSH_RELAY_WORKDIR) { $env:DSH_RELAY_WORKDIR } elseif ($cfg -and $cfg.workDir) { $cfg.workDir } else { "" }
}
if (-not $Model) {
    $Model = if ($env:DSH_RELAY_MODEL) { $env:DSH_RELAY_MODEL } elseif ($cfg -and $cfg.defaultModel) { $cfg.defaultModel } else { "deepseek-flash" }
}
if (-not $Effort) {
    $Effort = if ($env:DSH_RELAY_EFFORT) { $env:DSH_RELAY_EFFORT } elseif ($cfg -and $cfg.defaultEffort) { $cfg.defaultEffort } else { "high" }
}

if (-not $SshAlias -or -not $WorkDir) {
    throw "Missing SshAlias or WorkDir. Run 2-setup-client.ps1 first or pass -ConfigFile / -SshAlias / -WorkDir."
}

$WorkDirNorm = $WorkDir.Trim().TrimEnd("\")
$TargetDir = $WorkDirNorm
if ($SubDir -and $SubDir.Trim() -ne "") {
    $cleanSub = $SubDir.Trim().Replace("/", "\").Trim("\")
    if ($cleanSub -match ":" -or $cleanSub -match "(^|\\)\.\.(\\|$)" -or $cleanSub.StartsWith("\")) {
        throw "Unsafe -SubDir '$SubDir': must be a relative path strictly inside '$WorkDirNorm' without '..' or drive letters."
    }
    $TargetDir = Join-Path $WorkDirNorm $cleanSub
}

$RemoteMetaDir = Join-Path $WorkDirNorm "_remote"
$WorkB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($WorkDirNorm))

# Mode 1: List isolated sessions
if ($ListSessions) {
    $listScript = @"
`$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false)
`$workDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$WorkB64'))
`$sessRoot = Join-Path `$workDir '_remote\dsh_data\sessions'
`$cacheRoot = Join-Path `$workDir '_remote\dsh_data\storages\session_projcache\sessions'
if (-not (Test-Path `$sessRoot)) {
    Write-Output "No isolated sessions found under `$sessRoot"
    exit 0
}
Get-ChildItem `$sessRoot -Recurse -Filter 'session-*' -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 20 | ForEach-Object {
    `$id = `$_.Name
    `$title = ''
    `$metaPath = Join-Path `$cacheRoot "`$id.json"
    if (Test-Path `$metaPath) {
        try {
            `$j = Get-Content `$metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
            `$title = `$j.record.rows.title.val
        } catch {}
    }
    Write-Output ("{0} | {1} | {2}" -f `$_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), `$id, `$title)
}
exit 0
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($listScript))
    ssh -o BatchMode=yes -o ConnectTimeout=15 $SshAlias "powershell -NoProfile -OutputFormat Text -EncodedCommand $enc"
    exit $LASTEXITCODE
}

# Mode 2: Kill lingering headless DSH processes scoped to this workspace's sandbox patch
if ($KillActive) {
    $killScript = @"
`$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false)
`$workDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$WorkB64'))
`$patchMarker = Join-Path `$workDir '_remote\sandbox.patch.yml'
`$escaped = [regex]::Escape(`$patchMarker)
`$procs = Get-CimInstance Win32_Process | Where-Object { `$_.CommandLine -and `$_.CommandLine -match `$escaped }
if (-not `$procs) {
    Write-Output "No active headless DSH processes found for `$workDir"
    exit 0
}
foreach (`$p in `$procs) {
    Write-Output ("Killing PID {0} ({1})" -f `$p.ProcessId, `$p.Name)
    & taskkill.exe /PID `$p.ProcessId /T /F 2>&1 | Out-Null
}
exit 0
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($killScript))
    ssh -o BatchMode=yes -o ConnectTimeout=15 $SshAlias "powershell -NoProfile -OutputFormat Text -EncodedCommand $enc"
    exit $LASTEXITCODE
}

# Mode 3: Execute headless DSH task
if ($PromptFile -and $PromptFile.Trim() -ne "") {
    if (-not (Test-Path $PromptFile)) {
        throw "PromptFile not found: $PromptFile"
    }
    $Prompt = Get-Content -Path $PromptFile -Raw -Encoding UTF8
}
if (-not $Prompt -or $Prompt.Trim() -eq "") {
    throw "Provide -Prompt, -PromptFile, -ListSessions, or -KillActive."
}

$FullPrompt = @"
[Remote Workspace & Output Discipline]
- Workspace root is strictly locked to $WorkDirNorm. Do NOT read, modify, or touch any paths outside $WorkDirNorm.
- Under Windows pwsh-sandbox, if direct native CLI pipe capture fails, use cmd /c "... > _tmp.log 2>&1" inside the workspace and remove temporary logs afterward.
- Keep stdout concise: report exact files touched, key metrics, and verification exit codes without dumping huge raw logs.

$Prompt
"@

$PromptB64  = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($FullPrompt))
$TargetB64  = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($TargetDir))
$SessionB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($SessionId))
$UseJson    = if ($Json) { '$true' } else { '$false' }
$UsePtc     = if ($ToolsMode -eq "ptc") { '$true' } else { '$false' }

$RemoteScript = @"
`$ProgressPreference       = 'SilentlyContinue'
[Console]::InputEncoding  = [System.Text.UTF8Encoding]::new(`$false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false)
`$OutputEncoding           = [System.Text.UTF8Encoding]::new(`$false)

`$workDir   = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$WorkB64'))
`$targetDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$TargetB64'))
`$taskText  = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$PromptB64'))
`$sessionId = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$SessionB64'))

if (-not (Test-Path `$targetDir)) {
    Write-Error "Target directory does not exist inside workspace: `$targetDir"
    exit 2
}

`$runtimeFile = Join-Path `$workDir '_remote\dsh_runtime.json'
`$patchFile   = Join-Path `$workDir '_remote\sandbox.patch.yml'
if (-not (Test-Path `$runtimeFile) -or -not (Test-Path `$patchFile)) {
    Write-Error "Remote runtime files missing under `$workDir\_remote. Re-run 3-setup-worker.ps1 on the worker."
    exit 3
}

`$rt = Get-Content `$runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json
Set-Location `$targetDir

`$env:DSH_REMOTE_MODEL  = '$Model'
`$env:DSH_REMOTE_EFFORT = '$Effort'
if ($UsePtc) {
    `$env:DSH_TOOLS_MODE = 'ptc'
} else {
    Remove-Item Env:DSH_TOOLS_MODE -ErrorAction SilentlyContinue
}

`$execBin = ''
`$argList = @()
if (`$rt.mode -eq 'desktop-node') {
    `$execBin = `$rt.nodePath
    `$argList += `$rt.dshBinPath
} elseif (`$rt.mode -eq 'global-dsh') {
    `$execBin = `$rt.dshPath
} else {
    `$execBin = `$rt.npxPath
    `$argList += '@deepseek-ai/dsh'
}

`$argList += @('headless', '--patch', `$patchFile)
if (`$sessionId -ne '') { `$argList += @('--session-id', `$sessionId) }
if ($UseJson) { `$argList += '--json' }
`$argList += '-'

`$timeoutSec = $TimeoutSeconds
if (`$timeoutSec -gt 0) {
    `$psi = New-Object System.Diagnostics.ProcessStartInfo
    `$psi.FileName = `$execBin
    `$psi.WorkingDirectory = `$targetDir
    `$psi.UseShellExecute = `$false
    `$psi.RedirectStandardInput = `$true
    `$psi.RedirectStandardOutput = `$true
    `$psi.RedirectStandardError = `$true
    `$psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new(`$false)
    `$psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new(`$false)
    `$escapedArgs = `$argList | ForEach-Object { if (`$_ -match '[\s"]') { '"' + (`$_ -replace '"', '\"') + '"' } else { `$_ } }
    `$psi.Arguments = `$escapedArgs -join ' '

    `$proc = New-Object System.Diagnostics.Process
    `$proc.StartInfo = `$psi
    `$null = `$proc.Start()
    `$utf8Writer = New-Object System.IO.StreamWriter(`$proc.StandardInput.BaseStream, [System.Text.UTF8Encoding]::new(`$false))
    `$utf8Writer.Write(`$taskText)
    `$utf8Writer.Close()

    `$outTask = `$proc.StandardOutput.ReadToEndAsync()
    `$errTask = `$proc.StandardError.ReadToEndAsync()
    if (-not `$proc.WaitForExit(`$timeoutSec * 1000)) {
        & taskkill.exe /PID `$proc.Id /T /F 2>&1 | Out-Null
        Write-Error "REMOTE_DSH_TIMEOUT after `${timeoutSec}s (process tree terminated)."
        exit 124
    }
    `$stdoutStr = `$outTask.GetAwaiter().GetResult()
    `$stderrStr = `$errTask.GetAwaiter().GetResult()
    if (`$stderrStr) { [Console]::Error.Write(`$stderrStr) }
    if (`$stdoutStr) { [Console]::Out.Write(`$stdoutStr) }
    `$rc = `$proc.ExitCode
} else {
    `$taskText | & `$execBin @argList
    `$rc = `$LASTEXITCODE
}

Write-Output ""
Write-Output "REMOTE_DSH_EXIT_CODE=`$rc"
exit `$rc
"@

$RemoteScript | ssh -o BatchMode=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=10 $SshAlias "powershell -NoProfile -Command -"
exit $LASTEXITCODE
