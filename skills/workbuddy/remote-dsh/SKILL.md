---
name: remote-dsh
description: >-
  Delegate coding, debugging, build, simulation, or analysis tasks to a remote
  Windows workstation running headless DeepSeek Harness (DSH) over SSH relay,
  reading local private settings from %USERPROFILE%\.dsh-remote-relay\config.json
  with strict workspace & session isolation, selectable models (default
  deepseek-flash / V4.1-Flash, or deepseek-v4-pro), optional timeout watchdog,
  and remote cancel cleanup. 中文触发词：实验室 DSH、远程 DSH、甩给实验室、用实验室机器跑、省本地额度。
---

# Remote DSH Delegation (WorkBuddy Host)

Delegate tasks on a remote intranet Windows workstation to its separate DSH account via the Git-managed runner script. All private host settings (SSH alias, remote workspace path, default model) are stored locally outside Git in `%USERPROFILE%\.dsh-remote-relay\config.json`.

## Runner Location

```powershell
$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1
```

## Core Guardrails

1. **Strict Workspace & Session Isolation**:
   - Always invoke via `run-remote-dsh.ps1` (never raw `ssh` + `dsh` without the remote sandbox patch).
   - Use `-SubDir "<relative-path>"` only for subdirectories strictly inside the configured remote workspace (never `..` or drive letters).
   - Remote sessions and projection caches stay isolated under `<WorkDir>\_remote\dsh_data\`.
2. **Avoid Polling-Turn Quota Waste**:
   - Short/medium tasks (~1–5 min): execute once synchronously through PowerShell with a generous timeout so the complete output arrives in a single tool call.
   - Long builds/simulations: launch with `run_in_background: true`, redirect stdout to a temp log in `$env:TEMP`, and wait cleanly — do **not** wake up every few seconds to poll.
3. **Timeout & Remote Cleanup**:
   - Pass `-TimeoutSeconds <sec>` (e.g., `1200`) on heavy builds/simulations so hung jobs terminate cleanly on the worker.
   - If a run is cancelled locally, call `-KillActive` so no lingering headless DSH process keeps burning remote quota.

## Common Commands

```powershell
$runner = "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1"

# Inspect current local config (alias, workspace, default model)
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ShowConfig

# Short inline task
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Prompt "Read PROJECT_STATUS.md and summarize open tasks concisely."

# Multi-line or Chinese task via UTF-8 file (recommended, no BOM)
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\remote_dsh_task.txt" -Model deepseek-flash -Effort high -TimeoutSeconds 1200

# Heavy model / PTC batch mode / subdirectory
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\remote_dsh_task.txt" -Model deepseek-v4-pro -Effort max -ToolsMode ptc -SubDir "src"

# Isolated session management, emergency cancel, and git skill self-update
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -SessionId "<session-id>" -Prompt "Continue..."
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -KillActive
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -UpdateRepo
```
