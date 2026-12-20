---
name: {{SKILL_NAME}}
description: >-
  Delegate tasks in `{{WORK_DIR}}` (coding, debugging, builds, simulations, or
  analysis) to the remote Windows workstation's separate DSH account over SSH
  (`{{SSH_ALIAS}}`) with strict workspace and session isolation under
  `{{WORK_DIR}}\_remote\dsh_data`, selectable models (default
  `{{DEFAULT_MODEL}}`, or `deepseek-v4-pro`), optional timeout protection, and
  remote process cleanup.
---

# Remote DSH Delegation (for Local DSH Host)

Use this skill when the user wants you (local DSH) to delegate work to the remote workstation (`{{SSH_ALIAS}}`, workspace `{{WORK_DIR}}`) via its headless DSH runtime.

## Guardrails

1. **Workspace & Session Isolation**:
   - Strictly limit all operations to `{{WORK_DIR}}`. Always invoke via `{{SKILL_DIR}}\scripts\run-remote-dsh.ps1` so `sandbox.patch.yml` locks file writes and redirects sessions to `{{WORK_DIR}}\_remote\dsh_data\`.
   - Use `-SubDir "<relative-path>"` only for subfolders inside `{{WORK_DIR}}`.

2. **Avoid Polling-Turn Token Waste**:
   - Do **NOT** loop with short LLM turns to poll progress.
   - Run `run-remote-dsh.ps1` via `pwsh` with an appropriate timeout (and optionally `-TimeoutSeconds <sec>`) so it completes in a single call and returns full stdout + `REMOTE_DSH_EXIT_CODE`.

3. **Model, Mode & Lifecycle Controls**:
   - Default model: `-Model {{DEFAULT_MODEL}} -Effort {{DEFAULT_EFFORT}}`.
   - Heavy reasoning: `-Model deepseek-v4-pro -Effort max`.
   - Batch tool mode: `-ToolsMode ptc`.
   - If a run is cancelled locally, run `-KillActive` to ensure no lingering remote `headless` process keeps running on the worker.

## Invocation Examples

```powershell
# Inline task
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" `
  -Prompt "Check project status and summarize open tasks."

# Multi-line / Chinese task via UTF-8 file in TEMP
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" `
  -PromptFile "$env:TEMP\remote_dsh_task.txt" `
  -Model {{DEFAULT_MODEL}} `
  -Effort {{DEFAULT_EFFORT}} `
  -TimeoutSeconds 1200

# Session management & remote cleanup
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -SessionId "<session-id>" -Prompt "Continue..."
powershell -NoProfile -ExecutionPolicy Bypass -File "{{SKILL_DIR}}\scripts\run-remote-dsh.ps1" -KillActive
```
