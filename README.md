# dsh-remote-relay

> **三端统一 Git 托管 · 零隐私泄露 · 零折返三步部署**  
> 通过一台公网 Linux 云服务器中转，在多台电脑上的 **WorkBuddy**、**本地 DSH (DeepSeek Harness)** 与 **Antigravity (反重力)** 中无缝调度内网 Windows 工作站上的远端 DSH 干活。

---

## 核心特性

- **三端 Agent 统一支持（Git 托管，一键 `git pull` 全同步）**：
  - 原生内置 [WorkBuddy](./skills/workbuddy/remote-dsh/SKILL.md)、[本地 DSH](./skills/dsh/remote-dsh/SKILL.md)、[Antigravity](./skills/antigravity/remote-dsh/SKILL.md) 三个专属 Skill，全部共享同一份核心调度引擎 [runner/run-remote-dsh.ps1](./runner/run-remote-dsh.ps1)。
  - 安装脚本采用 **Windows 目录联接（Junction）**，以后在任意电脑只需执行 `git pull`，三端 Skill 与执行脚本瞬间同步升级，无需重新安装。
- **个人隐私彻底脱离 Git 仓库**：
  - 你的云服务器 IP、用户名、SSH 别名、远端工作目录等隐私信息**只保存在本机仓库外部的 `%USERPROFILE%\.dsh-remote-relay\config.json`**，GitHub 仓库本身零个人信息、可放心公开托管。
- **新电脑“一句话交给任意 Agent 自动装”**：
  - 内置面向 AI Agent 编写的 [AGENT_INSTALL.md](./AGENT_INSTALL.md)，在新电脑上直接把一句提示词发给 WorkBuddy / DSH / Antigravity，它就会自动克隆仓库、识别自身宿主并完成 Skill 安装与连通验证。
- **公用电脑严格隔离 + 工业级避坑**：
  - 工作区写权限锁死在 `<WorkDir>`，全部远程会话与缓存严格隔离在 `<WorkDir>\_remote\dsh_data\`（不污染共享机器的 `.dsh\sessions`）；
  - 自动处理 Windows OpenSSH 无 BOM 公钥、管理员白名单 ACL、`S4U` 免密自启隧道、自动探测 `DSH Desktop` 内置 Node、动态模型切换（默认 `deepseek-flash` / V4.1-Flash，可选 `deepseek-v4-pro`）、PTC 模式、`-TimeoutSeconds` 超时杀进程树及 `-KillActive` 远程清理。

---

## 整体架构

```text
┌──────────────────────────────────────────────┐
│  任意控制电脑 (PC-A / PC-B / ...)             │
│  WorkBuddy  │  本地 DSH  │  Antigravity       │
│  (三端 Skill 经 Junction 指向本地 Git 仓库)    │
│  隐私配置独立存放: ~/.dsh-remote-relay/config │
└──────────────────────┬───────────────────────┘
                       │ SSH 加密跳板 (公网仅开 22 端口)
                       ▼
┌──────────────────────────────────────────────┐
│  中转云服务器 (Linux VPS)                     │ ◄── 仅 127.0.0.1:2222 回环监听
│  无需 frp / 零公网暴露端口                     │     (不向公网暴露内网 SSH/DSH)
└──────────────────────▲───────────────────────┘
                       │ S4U 后台守护进程 (开机自启 + 10s 自动重连)
┌──────────────────────┴───────────────────────┐
│  内网工作站 (Windows 公用电脑)                 │
│  OpenSSH Server + DSH Headless               │
│  - 工作区锁死: <WorkDir>                      │
│  - 会话隔离:   <WorkDir>\_remote\dsh_data     │
└──────────────────────────────────────────────┘
```

---

## 场景 A：新电脑一键接入（直接让 WorkBuddy / DSH / Antigravity 自己装！）

如果你的中转云服务器和远端工作站已经配好，在一台**新的控制电脑**上，只需把下面这段话直接发给 **WorkBuddy**、**本地 DSH** 或 **Antigravity** 任意一个即可（把尖括号内容换成你自己的信息）：

```text
请帮我从 https://github.com/oppenyes/dsh-remote-relay 克隆仓库到本地，阅读其中的 AGENT_INSTALL.md，
并按照说明为你自己安装 remote-dsh Skill（如果我有多端，也可设为 all）。
我的连接信息如下：
- SSH 别名：<例如 lab-dsh>
- 远端锁定工作目录：<例如 D:\work\me>
- （如果这台电脑还没配过 ~/.ssh/config 再提供下面 4 项）：
  中转云服务器 IP：<你的云IP>，云用户名：<你的云用户名>，远端 Windows 用户名：<远端用户名>，隧道端口：2222
```

> Agent 会自动执行 `scripts\install-skill.ps1`，把隐私配置写入 `%USERPROFILE%\.dsh-remote-relay\config.json`（不进 Git），建好对应宿主的 Skill 软链并测试连通性。

---

## 场景 B：从零搭建整套中转链路（三步零折返，每台机器只跑 1 次）

### 第 1 步：在【中转云服务器 Linux】运行 1 次

```bash
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
bash scripts/1-setup-relay.sh
```
安全组仅需放行 `22/TCP`。记下输出的 `Relay IP` 和 `Relay User`，之后无需再登录云服务器。

### 第 2 步：在【控制电脑 Windows】运行 1 次

```powershell
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
powershell -ExecutionPolicy Bypass -File .\scripts\2-setup-client.ps1
```
按提示填 5 项信息并选择要挂载的宿主（默认全选 **WorkBuddy + 本地 DSH + Antigravity**）。脚本会自动把公钥与一次性引导包上传至云服务器，并在最后打印第 3 步的单行命令。

### 第 3 步：在【远端 Windows 工作站（管理员 PowerShell）】运行 1 次

```powershell
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
.\scripts\3-setup-worker.ps1 -RelayHost <云服务器IP> -RelayUser <云用户名> -Alias <别名>
```
脚本会自动拉取引导包、反推隧道公钥并销毁云端临时文件、开启 `sshd`、注册 `S4U` 开机后台隧道、探测 DSH 运行时并写入隔离补丁 `sandbox.patch.yml`。

### 端到端一键验收（回到控制电脑）

```powershell
.\scripts\verify.ps1
```

---

## 多台电脑同步更新 Skill

当 GitHub 仓库更新了 `SKILL.md` 或 `runner/run-remote-dsh.ps1` 后，在任意已部署的电脑上执行**任意一句**即可全端生效（所有宿主通过 Junction 自动同步，且绝不覆盖本机私有 `config.json`）：

```powershell
git -C "$env:USERPROFILE\.dsh-remote-relay\repo" pull --ff-only
```
或直接让任意 Agent 执行：
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1" -UpdateRepo
```

---

## 常用命令行参数一览

```powershell
$runner = "$env:USERPROFILE\.dsh-remote-relay\repo\runner\run-remote-dsh.ps1"

# 查看本机生效的私有配置（不修改 Git）
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ShowConfig

# 默认模型 (deepseek-flash / V4.1-Flash, high) 执行任务
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Prompt "汇总当前工程进度"

# 长中文任务走 UTF-8 文件 + 20 分钟远端超时保护
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\task.txt" -TimeoutSeconds 1200

# 切换 V4-Pro 高配模型 + PTC 批量模式 + 仅操作子目录
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -PromptFile "$env:TEMP\task.txt" -Model deepseek-v4-pro -Effort max -ToolsMode ptc -SubDir "src"

# 查看/续接隔离会话，或强杀远端残留 headless 进程
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -ListSessions
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -SessionId "session-xxxx" -Prompt "继续..."
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -KillActive
```

---

## 一键干净卸载（远端工作站）

```powershell
.\scripts\uninstall-worker.ps1 -WorkDir "D:\你的工作目录" -Alias lab-dsh
```
仅移除后台隧道任务和 `<WorkDir>\_remote\`，不删业务代码，不改动系统原有 OpenSSH 服务。

---

## License

[MIT](./LICENSE)
