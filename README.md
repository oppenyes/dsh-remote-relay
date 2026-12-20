# dsh-remote-relay

> **零折返 · 傻瓜三步部署** —— 通过一台公网 Linux 云服务器中转，在本地电脑（Antigravity / 本地 DSH / 终端）无缝免密调度内网 Windows 工作站上的 **DeepSeek Harness (DSH)** 干活，支持**公用电脑目录锁死、会话记录完全隔离、模型自由切换（V4.1-Flash / V4-Pro）与零额度异步回调**。

---

## 为什么做这个项目？

很多高校实验室 / 公司内网都有高性能 Windows 工作站（装有 Vivado、ModelSim、CUDA、大型数据或独立 DSH 账号），但没有公网 IP，人在宿舍或家里无法直接调度。

传统手动配 SSH 反向隧道要踩一堆隐蔽大坑：
- 三台机器来回复制粘贴公钥，极易贴错或折行；
- Windows PowerShell 5.1 写文件默认带 **UTF-8 BOM**，导致 `sshd` 直接拒签 `authorized_keys`；
- Windows 管理员账号必须写 `C:\ProgramData\ssh\administrators_authorized_keys` 并收紧 `icacls`；
- 用 `SYSTEM` 跑开机隧道计划任务会触发 OpenSSH `bad permissions` 拒载私钥；
- 远端只装了 **DSH Desktop** 桌面版没装全局 `dsh` CLI；
- `dsh headless` 默认禁用桌面账号凭据、自定义写权限会报 `permission preset` 警告；
- 公用电脑上直接跑 DSH 会把会话留存在共享的 `C:\Users\<User>\.dsh\sessions`，被同事看到。

**`dsh-remote-relay` 把上述所有坑全部工程化解决，并利用中转机自动完成一次性密钥与配置交换——每台机器只需运行 1 次脚本，绝不回头！**

---

## 整体架构

```text
┌───────────────────────────┐
│  你的控制电脑 (Windows)    │
│  Antigravity / 本地 DSH   │
│  ~/.ssh/config (ProxyJump)│
└─────────────┬─────────────┘
              │ SSH 加密跳板 (仅需公网 22 端口)
              ▼
┌───────────────────────────┐
│  中转云服务器 (Linux VPS)  │  ◄── 仅 127.0.0.1:2222 回环监听
│  无需 frp / 零公网暴露端口 │      (绝不把内网 SSH/DSH 暴露到公网)
└─────────────▲─────────────┘
              │ S4U 后台守护进程 (开机自启 + 断网 10 秒自动重连)
┌─────────────┴─────────────┐
│  内网工作站 (Windows 公用) │
│  OpenSSH + DSH Headless   │
│  - 工作区锁死: <WorkDir>   │
│  - 会话隔离:   _remote/    │
└───────────────────────────┘
```

---

## 三步傻瓜部署（严格单向，每台机器只跑 1 次）

### 准备条件
1. 一台有公网 IP 的 Linux 云服务器（阿里云 / 腾讯云轻量等，安全组仅需放行 **`22/TCP`**）。
2. 一台内网 Windows 工作站（已安装 `DSH Desktop` 或全局 `dsh`，并已完成账号登录）。
3. 你的控制电脑（Windows 10/11，自带 OpenSSH Client）。

---

### 第 1 步：在【中转云服务器 Linux】运行 1 次

登录你的云服务器终端，运行：

```bash
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
bash scripts/1-setup-relay.sh
```

脚本会自动开启 `sshd` 心跳防僵尸端口（断网 45 秒自动释放），并打印你的 **`Relay IP`** 和 **`Relay User`**。记下这两个值即可，**之后再也不用登录云服务器**。

---

### 第 2 步：在【你的控制电脑 Windows】运行 1 次

打开 PowerShell，运行交互向导：

```powershell
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
powershell -ExecutionPolicy Bypass -File .\scripts\2-setup-client.ps1
```

按屏幕提示填 5 个基本信息（回车可用默认值）：
1. 云服务器公网 IP
2. 云服务器 SSH 用户名
3. 远端 Windows 工作站用户名（在工作站跑 `whoami` 查看）
4. 远端锁定的专属工作目录（如 `D:\deepseek\user\me`）
5. SSH 别名（默认 `lab-dsh`）及希望安装 Skill 的本地宿主（`Antigravity` / `本地 DSH` / 二者全装）

脚本会自动完成：
- 生成本机免密密钥，把公钥与一次性引导包上传到云服务器（仅输 1 次云服务器密码）；
- 无损写入本机 `~/.ssh/config`（带区块标记，不破坏原有配置）；
- 自动安装并渲染好 **Antigravity Skill** 和/或 **本地 DSH Skill**；
- **在末尾直接打印出第 3 步的完整单行命令**，复制带走即可。

---

### 第 3 步：在【远端 Windows 工作站】运行 1 次

在远端 Windows 上**右键以管理员身份打开 PowerShell**，克隆仓库并粘贴第 2 步打印的命令：

```powershell
git clone https://github.com/oppenyes/dsh-remote-relay.git
cd dsh-remote-relay
.\scripts\3-setup-worker.ps1 -RelayHost <云服务器IP> -RelayUser <云用户名> -Alias lab-dsh
```

脚本会自动完成全部配置（仅输 1 次云服务器密码）：
1. 从云服务器一次性拉取你的控制端公钥与工作区参数；
2. 生成独立隧道私钥、上传隧道公钥至云服务器，并**自动销毁云端临时引导包**；
3. 开启 `OpenSSH Server`、放行防火墙、无 BOM 写入管理员/用户 `authorized_keys`；
4. 用 **`S4U` 免密码后台模式** 注册开机自启隧道任务（彻底绕开 `SYSTEM` 权限报错）；
5. 自动探测已安装的 `DSH Desktop`（内置 Node + `@deepseek-ai/dsh`）或全局 `dsh` / `npx`；
6. 在 `<WorkDir>\_remote\sandbox.patch.yml` 中锁死文件写权限与独立会话目录 `<WorkDir>\_remote\dsh_data\`。

---

### 最后一步：一键端到端验收

回到**控制电脑**执行：

```powershell
.\scripts\verify.ps1 -Alias lab-dsh
```

出现 **`ALL CHECKS PASSED!`** 即表示全部打通！

---

## 日常使用指南

### 1. 在 Antigravity 或本地 DSH 中直接对话调度
部署完成后，新开对话直接用自然语言说即可（例如）：
- “用远程 DSH（`lab-dsh-remote`）帮我检查下远端目录里的 `PROJECT_STATUS.md` 并跑个测试”
- “切到 `deepseek-v4-pro` 去排查一下这个仿真报错”

### 2. 命令行直接调用（全部参数一览）

安装后的调度脚本位于 `~/.gemini/config/skills/<alias>-remote/scripts/run-remote-dsh.ps1`（或 `~/.dsh/skills/...`）：

```powershell
# 默认使用 DeepSeek-V4.1-Flash (deepseek-flash, effort=high)
.\run-remote-dsh.ps1 -Prompt "列出当前目录结构并汇报状态"

# 使用 UTF-8 文件传递长中文任务（彻底免除引号转义）+ 20 分钟超时保护
.\run-remote-dsh.ps1 -PromptFile .\task.txt -Model deepseek-flash -TimeoutSeconds 1200

# 切换高配模型 + PTC 模式 + 仅限子目录
.\run-remote-dsh.ps1 -PromptFile .\heavy.txt -Model deepseek-v4-pro -Effort max -ToolsMode ptc -SubDir "rtl"

# 查看并续接隔离在 <WorkDir>\_remote\dsh_data 的历史会话
.\run-remote-dsh.ps1 -ListSessions
.\run-remote-dsh.ps1 -SessionId "session-xxxx" -Prompt "接着上一步修复第二个报错"

# 若中途本地取消了任务，一键清理远端可能残留的 headless 进程树
.\run-remote-dsh.ps1 -KillActive
```

---

## 安全与公用电脑隐私设计

- **公网零暴露**：云服务器只开放 `22/TCP`；反向隧道强制绑定在云服务器 `127.0.0.1:<TunnelPort>`，外网无法直连，必须通过密钥认证的 `ProxyJump` 进入。
- **会话 100% 隔离**：通过 `sandbox.patch.yml` 覆写 `session-persistence-jsonl` 与 `storage-json` 根目录，全部历史对话只存于 `<WorkDir>\_remote\dsh_data\`，远端桌面版 `DSH Desktop` 看不到任何远程会话。
- **工作区写入锁死**：通过 `@deepseek-ai/dsh-sandbox-policy` 将写范围锁定在 `<WorkDir>`（脚本亦强制校验 `-SubDir` 禁止 `..` 与跨盘符）。
  > 提示：若在公用电脑上与多人共用同一 Windows 管理员账户，最高等级物理隔离建议仍是为自己新建一个独立标准 Windows 账户并仅授权 `<WorkDir>` NTFS 写权限。

---

## 一键干净卸载（远端工作站）

如不再需要远程接入，在远端工作站管理员 PowerShell 运行：

```powershell
.\scripts\uninstall-worker.ps1 -WorkDir "D:\你的工作目录" -Alias lab-dsh
```

仅移除开机隧道计划任务和 `<WorkDir>\_remote\` 目录，**不删除你的任何业务代码，也不影响系统原有 OpenSSH 服务**。

---

## License

[MIT](./LICENSE)
