# AI Agent Automated Installation Guide (`AGENT_INSTALL.md`)

> This guide is designed to be read and executed directly by **WorkBuddy**, **DeepSeek Harness (DSH)**, or **Antigravity** on a new Windows control PC.

## Goal

Install the Git-managed `remote-dsh` Skill for **yourself** (or all installed agents on this PC) so that:
1. All private settings (`sshAlias`, `workDir`, `relayHost`, `relayUser`, `workerUser`, etc.) are saved **strictly outside the Git repository** at `%USERPROFILE%\.dsh-remote-relay\config.json` (never committed to GitHub).
2. The installed skill directory is a **Windows Directory Junction** pointing into this Git repository, so future `git pull` commands automatically update both `SKILL.md` and `runner\run-remote-dsh.ps1` with zero re-installation.

## Step 1: Identify Which Agent Host You Are

Choose the matching `-HostAgent` value:
- If you are **WorkBuddy** -> `-HostAgent workbuddy` (installs to `%USERPROFILE%\.workbuddy\skills\remote-dsh`)
- If you are **Local DSH** -> `-HostAgent dsh` (installs to `%USERPROFILE%\.dsh\skills\remote-dsh`)
- If you are **Antigravity** -> `-HostAgent antigravity` (installs to `%USERPROFILE%\.gemini\config\skills\remote-dsh`)
- If the user asks to install for **all** agents on this PC -> `-HostAgent all`

## Step 2: Check Required Information from the User

Before running `scripts\install-skill.ps1`, ensure you have:
1. `SshAlias` (e.g. `lab-dsh` — must already exist in `%USERPROFILE%\.ssh\config`, or provide `RelayHost`, `RelayUser`, `WorkerUser`, `TunnelPort` so the script can configure `~/.ssh/config` too).
2. `WorkDir` (absolute locked workspace path on the remote Windows worker, e.g. `D:\work\me`).
3. Optional: `DefaultModel` (`deepseek-flash` default, or `deepseek-v4-pro`), `DefaultEffort` (`high` default), `PatchFileName` (leave blank for auto-detection of `sandbox.patch.yml` or any `*sandbox*.patch.yml`).

If any required field is missing, ask the user concisely before running the installer.

## Step 3: Run `scripts\install-skill.ps1`

### Case A — SSH tunnel (`<SshAlias>`) is ALREADY working on this PC
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\install-skill.ps1" `
  -HostAgent <workbuddy|dsh|antigravity|all> `
  -SshAlias "<SshAlias>" `
  -WorkDir "<WorkDir>" `
  -DefaultModel "deepseek-flash" `
  -DefaultEffort "high"
```

### Case B — Brand-new PC where `~/.ssh/config` is NOT configured yet
Add `-RelayHost`, `-RelayUser`, `-WorkerUser` (and optionally `-TunnelPort 2222 -RelayPort 22`):
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\install-skill.ps1" `
  -HostAgent <workbuddy|dsh|antigravity|all> `
  -SshAlias "<SshAlias>" `
  -WorkDir "<WorkDir>" `
  -RelayHost "<RelayIP>" `
  -RelayUser "<RelayUser>" `
  -WorkerUser "<WorkerUser>" `
  -TunnelPort 2222
```
*(The script will generate `%USERPROFILE%\.ssh\id_ed25519` if missing, safely append the `~/.ssh/config` ProxyJump block, and print the PC's public key if it still needs to be authorized on the Relay & Worker.)*

## Step 4: Verify Installation & Connectivity

Run the following two checks and report exact results to the user:
```powershell
$runner = "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ShowConfig
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ListSessions
```

- If `-ListSessions` succeeds with exit code `0`, installation is **100% complete**.
- If SSH returns `Permission denied`, show the user this PC's `%USERPROFILE%\.ssh\id_ed25519.pub` line so they can authorize it on the Relay & Worker.

## Updating Later on Any Machine

Whenever new improvements are pushed to GitHub, simply run:
```powershell
git -C "$env:USERPROFILE\.dsh-remote-relay\repo" pull --ff-only
```
Because every installed skill is linked via Junction, all hosts update immediately.
