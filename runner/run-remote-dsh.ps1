<#
.SYNOPSIS
    Shared remote DeepSeek Harness (DSH) runner over SSH ProxyJump tunnel.
    Zero personal info hardcoded — reads per-machine settings from:
      %USERPROFILE%\.dsh-remote-relay\config.json  (or -ConfigFile / CLI args / env vars)
    Supports Antigravity, local DSH, and WorkBuddy hosts via a single Git-managed script.
#>
[CmdletBinding()]
param(
    [string]$Prompt = "",
    [string]$PromptFile = "",
    [string]$SubDir = "",
    [string]$ConfigFile = "",
    [string]$SshAlias = "",
    [string]$WorkDir = "",
    [string]$PatchFileName = "",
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
    [switch]$KillActive,
    [switch]$ShowConfig,
    [switch]$UpdateRepo
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot  = Split-Path -Parent $ScriptDir
$GlobalCfgDir = Join-Path $env:USERPROFILE ".dsh-remote-relay"

# Mode 0: Pull latest skill & runner updates from GitHub
if ($UpdateRepo) {
    Write-Output "Updating git repository at $RepoRoot ..."
    & git.exe -C $RepoRoot pull --ff-only
    exit $LASTEXITCODE
}

# Resolve configuration file (user-local outside Git repo takes priority)
if (-not $ConfigFile) {
    $candidates = @(
        (Join-Path $GlobalCfgDir "config.json"),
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
if (-not $PatchFileName) {
    $PatchFileName = if ($cfg -and $cfg.patchFileName) { $cfg.patchFileName } else { "" }
}
if (-not $Model) {
    $Model = if ($env:DSH_RELAY_MODEL) { $env:DSH_RELAY_MODEL } elseif ($cfg -and $cfg.defaultModel) { $cfg.defaultModel } else { "deepseek-flash" }
}
if (-not $Effort) {
    $Effort = if ($env:DSH_RELAY_EFFORT) { $env:DSH_RELAY_EFFORT } elseif ($cfg -and $cfg.defaultEffort) { $cfg.defaultEffort } else { "high" }
}

if ($ShowConfig) {
    [ordered]@{
        repoRoot      = $RepoRoot
        configFile    = $ConfigFile
        sshAlias      = $SshAlias
        workDir       = $WorkDir
        patchFileName = $(if ($PatchFileName) { $PatchFileName } else { "(auto: sandbox.patch.yml / *sandbox*.patch.yml)" })
        defaultModel  = $Model
        defaultEffort = $Effort
    } | ConvertTo-Json -Depth 3
    exit 0
}

if (-not $SshAlias -or -not $WorkDir) {
    throw "Missing SshAlias or WorkDir. Run scripts\install-skill.ps1 to create '$GlobalCfgDir\config.json' or pass -SshAlias and -WorkDir."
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

$WorkB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($WorkDirNorm))
$PatchNameB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($PatchFileName))

# Mode 1: List isolated sessions
if ($ListSessions) {
    $listScript = @'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$workDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__WORK_B64__'))
$sessRoot = Join-Path $workDir '_remote\dsh_data\sessions'
$cacheRoot = Join-Path $workDir '_remote\dsh_data\storages\session_projcache\sessions'
if (-not (Test-Path $sessRoot)) {
    Write-Output "No isolated sessions found under $sessRoot"
    exit 0
}
Get-ChildItem $sessRoot -Recurse -Filter 'session-*' -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 20 | ForEach-Object {
    $id = $_.Name
    $title = ''
    $metaPath = Join-Path $cacheRoot "$id.json"
    if (Test-Path $metaPath) {
        try {
            $j = Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $title = $j.record.rows.title.val
        } catch {}
    }
    Write-Output ("{0} | {1} | {2}" -f $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $id, $title)
}
exit 0
'@
    $listScript = $listScript.Replace('__WORK_B64__', $WorkB64)
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($listScript))
    ssh -o BatchMode=yes -o ConnectTimeout=15 $SshAlias "powershell -NoProfile -OutputFormat Text -EncodedCommand $enc"
    exit $LASTEXITCODE
}

# Mode 2: Kill lingering headless DSH processes scoped to this workspace's _remote patch
if ($KillActive) {
    $killScript = @'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$workDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__WORK_B64__'))
$remoteDir = Join-Path $workDir '_remote'
$escaped = [regex]::Escape($remoteDir)
$procs = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and $_.CommandLine -match $escaped -and $_.CommandLine -match 'headless' }
if (-not $procs) {
    Write-Output "No active headless DSH processes found for $workDir"
    exit 0
}
foreach ($p in $procs) {
    Write-Output ("Killing PID {0} ({1})" -f $p.ProcessId, $p.Name)
    & taskkill.exe /PID $p.ProcessId /T /F 2>&1 | Out-Null
}
exit 0
'@
    $killScript = $killScript.Replace('__WORK_B64__', $WorkB64)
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
    throw "Provide -Prompt, -PromptFile, -ListSessions, -KillActive, -ShowConfig, or -UpdateRepo."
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

$RemoteScript = @'
$ProgressPreference       = 'SilentlyContinue'
[Console]::InputEncoding  = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding           = [System.Text.UTF8Encoding]::new($false)

$workDir   = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__WORK_B64__'))
$targetDir = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__TARGET_B64__'))
$taskText  = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__PROMPT_B64__'))
$sessionId = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__SESSION_B64__'))
$patchName = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__PATCH_B64__'))

if (-not (Test-Path $targetDir)) {
    Write-Error "Target directory does not exist inside workspace: $targetDir"
    exit 2
}

$remoteDir = Join-Path $workDir '_remote'

# Resolve sandbox patch file (explicit -> sandbox.patch.yml -> any *sandbox*.patch.yml)
$patchFile = ''
if ($patchName -ne '') {
    $cand = Join-Path $remoteDir $patchName
    if (Test-Path $cand) { $patchFile = $cand }
}
if (-not $patchFile) {
    $cand = Join-Path $remoteDir 'sandbox.patch.yml'
    if (Test-Path $cand) { $patchFile = $cand }
}
if (-not $patchFile) {
    $anyPatch = Get-ChildItem $remoteDir -Filter '*sandbox*.patch.yml' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($anyPatch) { $patchFile = $anyPatch.FullName }
}
if (-not $patchFile) {
    Write-Error "No sandbox patch YAML found under $remoteDir. Run 3-setup-worker.ps1 on the worker."
    exit 3
}

# Resolve DSH runtime (dsh_runtime.json -> live auto-discovery)
$execBin = ''
$argList = @()
$runtimeFile = Join-Path $remoteDir 'dsh_runtime.json'
if (Test-Path $runtimeFile) {
    $rt = Get-Content $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($rt.mode -eq 'desktop-node') {
        $execBin = $rt.nodePath
        $argList += $rt.dshBinPath
    } elseif ($rt.mode -eq 'global-dsh') {
        $execBin = $rt.dshPath
    } else {
        $execBin = $rt.npxPath
        $argList += '@deepseek-ai/dsh'
    }
} else {
    $foundBin = ''
    $candDirs = New-Object System.Collections.Generic.List[string]
    Get-Process *dsh*, *deepseek* -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Path) { $candDirs.Add((Split-Path -Parent $_.Path)) }
    }
    foreach ($p in @(
        'D:\deepseek\DSH Desktop',
        'D:\Program\Dsh',
        'C:\Program Files\DSH Desktop',
        'C:\Program Files\DeepSeek Harness',
        (Join-Path $env:LOCALAPPDATA 'Programs\DSH Desktop'),
        (Join-Path $env:LOCALAPPDATA 'Programs\dsh-desktop')
    )) { $candDirs.Add($p) }
    foreach ($d in ($candDirs | Select-Object -Unique)) {
        $b = Join-Path $d 'resources\app\node_modules\@deepseek-ai\dsh\lib\bin.js'
        if (Test-Path $b) { $foundBin = $b; break }
    }
    $foundNode = ''
    $rtRoot = Join-Path $env:USERPROFILE '.dsh\dsh-runtimes'
    if (Test-Path $rtRoot) {
        $n = Get-ChildItem $rtRoot -Recurse -Filter 'node.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($n) { $foundNode = $n.FullName }
    }
    if (-not $foundNode) {
        $cn = Get-Command node.exe -ErrorAction SilentlyContinue
        if ($cn) { $foundNode = $cn.Source }
    }
    if ($foundBin -and $foundNode) {
        $execBin = $foundNode
        $argList += $foundBin
    } elseif (Get-Command dsh -ErrorAction SilentlyContinue) {
        $execBin = (Get-Command dsh).Source
    } elseif (Get-Command npx -ErrorAction SilentlyContinue) {
        $execBin = (Get-Command npx).Source
        $argList += '@deepseek-ai/dsh'
    } else {
        Write-Error "Could not locate DSH runtime on remote worker. Re-run 3-setup-worker.ps1."
        exit 4
    }
}

Set-Location $targetDir

$env:DSH_REMOTE_MODEL  = '__MODEL__'
$env:DSH_REMOTE_EFFORT = '__EFFORT__'
if (__USE_PTC__) {
    $env:DSH_TOOLS_MODE = 'ptc'
} else {
    Remove-Item Env:DSH_TOOLS_MODE -ErrorAction SilentlyContinue
}

$argList += @('headless', '--patch', $patchFile)
if ($sessionId -ne '') { $argList += @('--session-id', $sessionId) }
if (__USE_JSON__) { $argList += '--json' }
$argList += '-'

$timeoutSec = __TIMEOUT__
if ($timeoutSec -gt 0) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $execBin
    $psi.WorkingDirectory = $targetDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $escapedArgs = $argList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }
    $psi.Arguments = $escapedArgs -join ' '

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $null = $proc.Start()
    $utf8Writer = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, [System.Text.UTF8Encoding]::new($false))
    $utf8Writer.Write($taskText)
    $utf8Writer.Close()

    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($timeoutSec * 1000)) {
        & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null
        Write-Error "REMOTE_DSH_TIMEOUT after ${timeoutSec}s (process tree terminated)."
        exit 124
    }
    $stdoutStr = $outTask.GetAwaiter().GetResult()
    $stderrStr = $errTask.GetAwaiter().GetResult()
    if ($stderrStr) { [Console]::Error.Write($stderrStr) }
    if ($stdoutStr) { [Console]::Out.Write($stdoutStr) }
    $rc = $proc.ExitCode
} else {
    $taskText | & $execBin @argList
    $rc = $LASTEXITCODE
}

Write-Output ""
Write-Output "REMOTE_DSH_EXIT_CODE=$rc"
exit $rc
'@

$RemoteScript = $RemoteScript.Replace('__WORK_B64__', $WorkB64)
$RemoteScript = $RemoteScript.Replace('__TARGET_B64__', $TargetB64)
$RemoteScript = $RemoteScript.Replace('__PROMPT_B64__', $PromptB64)
$RemoteScript = $RemoteScript.Replace('__SESSION_B64__', $SessionB64)
$RemoteScript = $RemoteScript.Replace('__PATCH_B64__', $PatchNameB64)
$RemoteScript = $RemoteScript.Replace('__MODEL__', $Model)
$RemoteScript = $RemoteScript.Replace('__EFFORT__', $Effort)
$RemoteScript = $RemoteScript.Replace('__USE_PTC__', $UsePtc)
$RemoteScript = $RemoteScript.Replace('__USE_JSON__', $UseJson)
$RemoteScript = $RemoteScript.Replace('__TIMEOUT__', "$TimeoutSeconds")

$RemoteScript | ssh -o BatchMode=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=10 $SshAlias "powershell -NoProfile -Command -"
exit $LASTEXITCODE
