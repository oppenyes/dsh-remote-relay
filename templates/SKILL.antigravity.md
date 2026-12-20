---
name: {{SKILL_NAME}}
description: >-
  Delegate coding, debugging, simulation, or analysis tasks on the remote
  Windows workstation (SSH alias `{{SSH_ALIAS}}`, strictly confined to
  `{{WORK_DIR}}`) to its headless DeepSeek Harness (DSH) runtime with zero
  mid-run host-agent quota burn, isolated session storage under
  `{{WORK_DIR}}\_remote\dsh_data`, selectable models (default
  `{{DEFAULT_MODEL}}`, or `deepseek-v4-pro`), optional timeout watchdog, and
  remote cancel support.
---

# Remote DSH Delegation (`{{SSH_ALIAS}}` / `{{WORK_DIR}}`)

This skill delegates tasks over the persistent SSH relay `{{SSH_ALIAS}}` to the remote Windows workstation's headless DeepSeek Harness runtime.

## Core Guarantees

1. **Strict Workspace Isolation (`{{WORK_DIR}}` only)**:
   - Never access, read, or write outside `{{WORK_DIR}}`.
   - Always invoke via [run-remote-dsh.ps1](./scripts/run-remote-dsh.ps1), which enforces `{{WORK_DIR}}\_remote\sandbox.patch.yml` (`workspace-write` rooted at `{{WORK_DIR}}`).
   - Pass `-SubDir "<relative-path>"` only for subfolders strictly inside `{{WORK_DIR}}`.

2. **Strict Session Privacy**:
   - All remote session history and projection caches are redirected to `{{WORK_DIR}}\_remote\dsh_data\`, leaving shared system/user `.dsh\sessions` untouched.

3. **Zero-Token Asynchronous Waiting (Default Mandatory)**:
   - Launch [run-remote-dsh.ps1](./scripts/run-remote-dsh.ps1) via `run_command` with `WaitMsBeforeAsync=5000` and `NotificationTimeoutSeconds=900` (or `1800` for longer builds/simulations).
   - Once it backgrounds, briefly inform the user what was dispatched and **stop calling tools immediately**—do NOT poll with `schedule`, `manage_task`, or `ssh` loops.
   - The system automatically wakes you up when `run-remote-dsh.ps1` exits and returns stdout + `REMOTE_DSH_EXIT_CODE`.

4. **Model, Mode, Timeout & Cancel Controls**:
   - Default model: `{{DEFAULT_MODEL}}` (`-Effort {{DEFAULT_EFFORT}}`).
   - Heavy model: pass `-Model deepseek-v4-pro -Effort max`.
   - Batch tool mode: pass `-ToolsMode ptc`.
   - Safety timeout: pass `-TimeoutSeconds <seconds>` to automatically terminate the remote process tree if it hangs.
   - Emergency cancel: run `-KillActive` to clean up any lingering remote headless DSH process scoped to `{{WORK_DIR}}`.

## Invocation Examples

```powershell
# Short inline prompt
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" `
  -Prompt "Summarize current repository status concisely."

# Multi-line / Chinese prompt via UTF-8 file (recommended)
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" `
  -PromptFile "<ArtifactDir>\scratch\remote_task.txt" `
  -Model {{DEFAULT_MODEL}} `
  -Effort {{DEFAULT_EFFORT}} `
  -TimeoutSeconds 1200

# List or resume isolated sessions / kill lingering process
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -SessionId "<session-id>" -Prompt "Continue..."
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -KillActive
```
