#!/usr/bin/env bash
set -euo pipefail

# PromptPanel Open-Source Sync Server — Hardened Systemd Deployment Script
# Features:
# - Dedicated unprivileged system user (promptpanel-sync)
# - Strict filesystem & kernel sandboxing (ProtectSystem=strict, ProtectHome=yes, PrivateTmp=yes, NoNewPrivileges=yes)
# - Resource isolation (MemoryMax=384M, CPUQuota=50%)
# - Token-based namespace isolation (each token gets an isolated SQLite WAL database)

SERVICE_NAME="promptpanel-sync"
INSTALL_DIR="/opt/promptpanel-sync"
DATA_DIR="/var/lib/promptpanel-sync"
CONF_DIR="/etc/promptpanel-sync"
PORT="${PP_SYNC_PORT:-18787}"
ALLOWED_TOKENS="${PP_SYNC_ALLOWED_TOKENS:-}"

if ! /usr/bin/python3 -c "from cryptography.hazmat.primitives.ciphers.aead import AESGCM" 2>/dev/null; then
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update && apt-get install -y --no-install-recommends python3-cryptography
    else
        echo "Missing Python package 'cryptography' for /usr/bin/python3. Install it and run this script again." >&2
        exit 1
    fi
fi

if ! id -u "$SERVICE_NAME" >/dev/null 2>&1; then
    useradd --system --no-create-home --home-dir "$DATA_DIR" --shell /usr/sbin/nologin "$SERVICE_NAME"
fi

mkdir -p "$INSTALL_DIR" "$DATA_DIR/namespaces" "$DATA_DIR/backups" "$CONF_DIR"
cp "$(dirname "$0")/promptpanel_sync_server.py" "$INSTALL_DIR/promptpanel_sync_server.py"
chmod 755 "$INSTALL_DIR/promptpanel_sync_server.py"
chown -R "$SERVICE_NAME:$SERVICE_NAME" "$DATA_DIR"
chmod 700 "$DATA_DIR"

ENV_FILE="$CONF_DIR/sync.env"
if [[ ! -f "$ENV_FILE" ]] || [[ -n "$ALLOWED_TOKENS" ]]; then
    (umask 077 && cat > "$ENV_FILE") <<EOF
PP_SYNC_HOST=0.0.0.0
PP_SYNC_PORT=${PORT}
PP_SYNC_DATA_DIR=${DATA_DIR}
PP_SYNC_ALLOWED_TOKENS=${ALLOWED_TOKENS}
EOF
    chown root:"$SERVICE_NAME" "$ENV_FILE"
    chmod 640 "$ENV_FILE"
fi

cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=PromptPanel Open-Source Cloud Sync Server (Isolated)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_NAME}
Group=${SERVICE_NAME}
EnvironmentFile=${ENV_FILE}
WorkingDirectory=${INSTALL_DIR}
ExecStart=/usr/bin/python3 ${INSTALL_DIR}/promptpanel_sync_server.py
Restart=always
RestartSec=2

# Security & Process Isolation
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ProtectControlGroups=yes
ProtectKernelModules=yes
ProtectKernelTunables=yes
RestrictSUIDSGID=yes
ReadWritePaths=${DATA_DIR}

# Performance & Resource Isolation
MemoryMax=384M
CPUQuota=50%
LimitNOFILE=16384

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "$SERVICE_NAME"
# restart, not "enable --now": an already running service would keep executing the old code after an upgrade
systemctl restart "$SERVICE_NAME"

if command -v ufw >/dev/null 2>&1; then
    if ufw status | grep -q "Status: active"; then
        ufw allow "${PORT}/tcp" comment "PromptPanel Cloud Sync" >/dev/null || true
    fi
fi

if ! grep -q '^PP_SYNC_ALLOWED_TOKENS=.' "$ENV_FILE"; then
    echo "WARNING: PP_SYNC_ALLOWED_TOKENS is empty, so anyone who can reach port ${PORT} may create a namespace." >&2
fi

echo "PromptPanel Sync Server deployed and running on port ${PORT}."
systemctl status "$SERVICE_NAME" --no-pager -l | head -n 15
