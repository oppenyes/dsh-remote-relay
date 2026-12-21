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

# Remote DSH Delegation (Local DSH Host)

Use this skill when the user wants you (local DSH) to hand execution off to a remote intranet Windows workstation's separate DSH account via the Git-managed runner script. All private host settings live locally outside Git in `%USERPROFILE%\.dsh-remote-relay\config.json`.

## Runner Location

```powershell
$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1
```

## Core Guardrails

1. **Strict Workspace & Session Isolation**:
   - Always invoke through `run-remote-dsh.ps1`, which enforces the worker's sandbox patch (`workspace-write` + isolated `<WorkDir>\_remote\dsh_data\`).
   - Pass `-SubDir "<relative-path>"` only for subdirectories strictly inside the configured workspace.
2. **Zero Polling-Turn Token Burn**:
   - Do **NOT** loop with short LLM turns to poll progress.
   - Run `run-remote-dsh.ps1` via `pwsh` in a single call with an adequate timeout (or via background `jobs` redirecting stdout to `$env:TEMP`) and wait cleanly for completion.
3. **Timeout, Cleanup & Self-Update**:
   - Use `-TimeoutSeconds <sec>` for long tasks to guarantee remote process-tree termination on hang.
   - If you cancel a local SSH invocation early, call `-KillActive` to stop any lingering remote headless process.
   - Pull latest skill & runner updates from GitHub anytime via `-UpdateRepo`.

## Common Commands

```powershell
$runner = "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1"

# Inspect active local configuration
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ShowConfig

# Short inline task
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Prompt "Check PROJECT_STATUS.md and summarize open tasks concisely."

# Multi-line or Chinese task via UTF-8 file in $env:TEMP (recommended)
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\remote_dsh_task.txt" -Model deepseek-flash -Effort high -TimeoutSeconds 1200

# Heavy model / PTC mode / isolated sessions / cleanup / git pull update
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\remote_dsh_task.txt" -Model deepseek-v4-pro -Effort max -ToolsMode ptc
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -SessionId "<session-id>" -Prompt "Continue..."
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -KillActive
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -UpdateRepo
```
