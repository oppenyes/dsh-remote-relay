---
name: remote-dsh
description: >-
  Delegate coding, debugging, build, simulation, or analysis tasks to a remote
  Windows workstation running headless DeepSeek Harness (DSH) over SSH relay,
  reading local private settings from %USERPROFILE%\.dsh-remote-relay\config.json
  with zero mid-run host-agent quota burn, strict workspace & session isolation,
  selectable models (default deepseek-flash / V4.1-Flash, or deepseek-v4-pro),
  optional timeout watchdog, and remote cancel cleanup. 中文触发词：实验室 DSH、远程 DSH、甩给实验室、用实验室机器跑、省本地额度。
---

# Remote DSH Delegation (Antigravity Host)

This skill delegates tasks over the configured SSH relay to a remote Windows workstation's headless DeepSeek Harness runtime. All private settings (SSH alias, remote workspace path, default model) are stored locally outside Git in `%USERPROFILE%\.dsh-remote-relay\config.json`.

## Runner Location

```powershell
$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1
```

## Core Guarantees

1. **Strict Workspace & Session Isolation**:
   - Always invoke via `run-remote-dsh.ps1`, which enforces the worker's sandbox patch (`workspace-write` + isolated `<WorkDir>\_remote\dsh_data\`).
   - Use `-SubDir "<relative-path>"` only for subfolders strictly inside the configured workspace.
2. **Zero-Token Asynchronous Waiting (Default Mandatory)**:
   - Launch `run-remote-dsh.ps1` via `run_command` with `WaitMsBeforeAsync=5000` and `NotificationTimeoutSeconds=900` (or `1800` for longer builds/simulations).
   - Once it backgrounds, briefly inform the user what was dispatched and **stop calling tools immediately** — do NOT poll with `schedule`, `manage_task`, or `ssh` loops.
   - The system automatically wakes you up when `run-remote-dsh.ps1` exits and returns stdout + `REMOTE_DSH_EXIT_CODE`.
3. **Model, Mode, Timeout, Cancel & Self-Update**:
   - Default model: configured in `config.json` (default `deepseek-flash` / `V4.1-Flash`, `-Effort high`).
   - Heavy reasoning: `-Model deepseek-v4-pro -Effort max`. Batch tools: `-ToolsMode ptc`.
   - Pass `-TimeoutSeconds <sec>` to kill hung remote process trees automatically.
   - If a background task is killed locally, run `-KillActive` to clean up any lingering remote headless process.
   - Run `-UpdateRepo` (or `git pull` in the cloned repo) to update this skill and runner across all hosts at once.

## Common Commands

```powershell
$runner = "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1"

# Inspect active local configuration
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ShowConfig

# Multi-line / Chinese task via UTF-8 scratch file (recommended)
powershell -NoProfile -ExecutionPolicy Bypass -File $runner `
  -PromptFile "<ArtifactDir>\scratch\remote_task.txt" `
  -Model deepseek-flash -Effort high -TimeoutSeconds 1200

# Isolated sessions, cancel lingering worker job, or pull latest skill updates
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -SessionId "<session-id>" -Prompt "Continue..."
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -KillActive
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -UpdateRepo
```
