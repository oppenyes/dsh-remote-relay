#!/usr/bin/env bash
# ==============================================================================
# Step 1 (Cloud Relay VPS - Ubuntu / Debian / CentOS / Rocky)
# One-time setup: SSH keepalive to clear stale reverse-tunnel ports + bootstrap dir.
# ==============================================================================
set -euo pipefail

echo "============================================================"
echo "  dsh-remote-relay | Step 1: Cloud Relay Server Setup"
echo "============================================================"

# 1. Configure SSH server keepalive so dropped NAT/campus tunnels free ports in <= 45s
echo "[1/3] Configuring sshd ClientAlive keepalive..."
if [ -d /etc/ssh/sshd_config.d ]; then
    sudo tee /etc/ssh/sshd_config.d/99-dsh-relay-keepalive.conf > /dev/null <<'EOF'
# Managed by dsh-remote-relay: release stale reverse SSH tunnel ports quickly
ClientAliveInterval 15
ClientAliveCountMax 3
AllowTcpForwarding yes
EOF
else
    # Fallback for older distros without sshd_config.d
    if ! grep -q "dsh-remote-relay" /etc/ssh/sshd_config 2>/dev/null; then
        sudo tee -a /etc/ssh/sshd_config > /dev/null <<'EOF'

# Managed by dsh-remote-relay
ClientAliveInterval 15
ClientAliveCountMax 3
AllowTcpForwarding yes
EOF
    fi
fi

# Test sshd config before reloading to avoid locking out SSH
if command -v sshd >/dev/null 2>&1; then
    sudo sshd -t
fi

if systemctl list-unit-files 2>/dev/null | grep -q '^ssh\.service'; then
    sudo systemctl reload ssh
elif systemctl list-unit-files 2>/dev/null | grep -q '^sshd\.service'; then
    sudo systemctl reload sshd
else
    sudo service ssh reload || sudo service sshd reload
fi
echo "      OK: sshd keepalive enabled (ClientAliveInterval=15, CountMax=3)."

# 2. Ensure ~/.ssh/authorized_keys and one-time bootstrap exchange directory exist
echo "[2/3] Preparing ~/.ssh and ~/.dsh-relay-bootstrap..."
mkdir -p "$HOME/.ssh" "$HOME/.dsh-relay-bootstrap"
chmod 700 "$HOME/.ssh" "$HOME/.dsh-relay-bootstrap"
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
echo "      OK: directories initialized with strict permissions (700/600)."

# 3. Print connection info for Step 2
echo "[3/3] Detecting relay info..."
RELAY_USER="$(whoami)"
PUBLIC_IP="$(curl -fsS --max-time 4 https://ifconfig.me 2>/dev/null || curl -fsS --max-time 4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')"

echo ""
echo "============================================================"
echo "  Step 1 Complete! Keep these 2 values for Step 2:"
echo "    Relay IP   : ${PUBLIC_IP}"
echo "    Relay User : ${RELAY_USER}"
echo ""
echo "  Security reminder:"
echo "    - Cloud firewall ONLY needs TCP port 22 open."
echo "    - Do NOT expose reverse tunnel ports (e.g. 2222) publicly;"
echo "      they bind strictly to 127.0.0.1 on this server."
echo "============================================================"
