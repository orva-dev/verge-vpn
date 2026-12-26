#!/bin/bash
# Safe idempotent deployment script for Verge Kestrel v6 server on Ubuntu 22.04/24.04 VPS.
# Run as root from the cloned repository root: sudo ./server/deploy.sh
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Error: run this script as root (sudo $0)" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="$ROOT/core"
SERVER_DIR="$ROOT/server"
ETC_DIR="/etc/kestrel"
BIN_PATH="/usr/local/bin/kestrel-proxy"
UNIT_PATH="/etc/systemd/system/kestrel-proxy.service"
ENV_FILE="$ETC_DIR/server.env"
ROUTES_FILE="$ETC_DIR/routes.conf"

if ! command -v cc >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
    echo "==> Installing C99 build toolchain (build-essential)"
    apt-get update -qq && apt-get install -y -qq build-essential
fi

echo "==> [1/5] Building kestrel-proxy (pure C99, -O3 -flto)"
make -C "$CORE_DIR" clean
make -C "$CORE_DIR" kestrel-proxy-linux-x86_64
install -m 0755 "$CORE_DIR/kestrel-proxy-linux-x86_64" "$BIN_PATH"

echo "==> [2/5] Installing routing lists in $ETC_DIR"
install -d -m 0750 "$ETC_DIR"
install -m 0644 "$SERVER_DIR/adblock.list"   "$ETC_DIR/adblock.list"
install -m 0644 "$SERVER_DIR/us_isp.list"    "$ETC_DIR/us_isp.list"
install -m 0644 "$SERVER_DIR/nl_tiktok.list" "$ETC_DIR/nl_tiktok.list"

if [ ! -f "$ROUTES_FILE" ]; then
    install -m 0600 "$SERVER_DIR/routes.conf.example" "$ROUTES_FILE"
    echo "    Created $ROUTES_FILE from template (edit to add optional SOCKS5 upstreams)."
else
    echo "    Preserving existing $ROUTES_FILE."
fi

echo "==> [3/5] Checking keypair & environment file ($ENV_FILE)"
if [ ! -f "$ENV_FILE" ]; then
    SRV_OUT="$("$BIN_PATH" keygen)"
    CLI_OUT="$("$BIN_PATH" keygen)"

    SRV_PRIV="$(echo "$SRV_OUT" | awk -F= '/^private_key=/{print $2}')"
    SRV_PUB="$(echo "$SRV_OUT"  | awk -F= '/^public_key=/{print $2}')"
    PSK="$(echo "$SRV_OUT"      | awk -F= '/^psk=/{print $2}')"
    CLI_PRIV="$(echo "$CLI_OUT" | awk -F= '/^private_key=/{print $2}')"
    CLI_PUB="$(echo "$CLI_OUT"  | awk -F= '/^public_key=/{print $2}')"

    umask 077
    cat > "$ENV_FILE" << EOF
KESTREL_LISTEN_IP=0.0.0.0
KESTREL_PORT=443
KESTREL_PSK=${PSK}
KESTREL_SRV_PRIV=${SRV_PRIV}
KESTREL_CLI_PUB=${CLI_PUB}
KESTREL_DECOY_IP=127.0.0.1
KESTREL_DECOY_PORT=8443
KESTREL_ROUTES=${ROUTES_FILE}
EOF
    chmod 600 "$ENV_FILE"

    PUB_IP="$(curl -4 -fsS --max-time 4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')"
    PUB_IP="${PUB_IP:-YOUR_SERVER_IP}"
    SNI_DEF="${VERGE_SNI:-dl.google.com}"

    JSON_CFG="{\"psk\":\"${PSK}\",\"srv_pub\":\"${SRV_PUB}\",\"cli_priv\":\"${CLI_PRIV}\",\"server_ip\":\"${PUB_IP}\",\"server_port\":443,\"sni\":\"${SNI_DEF}\"}"
    VERGE_URI="verge://$(printf '%s' "$JSON_CFG" | base64 | tr -d '\n' | tr '+/' '-_' | tr -d '=')"

    cat > "$ETC_DIR/client-link.txt" << EOF
${VERGE_URI}
EOF
    chmod 600 "$ETC_DIR/client-link.txt"

    echo ""
    echo "====================================================================="
    echo " 1-CLICK ACCESS LINK (paste straight into Verge.app onboarding!):"
    echo "====================================================================="
    echo "${VERGE_URI}"
    echo ""
    echo "Saved locally on server (chmod 600): $ETC_DIR/client-link.txt"
    echo "Raw keys (for secrets/verge_live_keys.env):"
    echo "  PSK=${PSK}"
    echo "  SRV_PUB=${SRV_PUB}"
    echo "  CLI_PRIV=${CLI_PRIV}"
    echo "  SERVER_IP=${PUB_IP}"
    echo "====================================================================="
    echo ""
else
    echo "    Preserving existing $ENV_FILE (chmod 600)."
    chmod 600 "$ENV_FILE"
fi

echo "==> [4/5] Applying TCP BBR & socket buffer sysctl tuning"
cat > /etc/sysctl.d/99-verge-kestrel.conf << 'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_fastopen = 3
EOF
sysctl --system >/dev/null 2>&1 || true

echo "==> [5/5] Installing & starting systemd service"
install -m 0644 "$SERVER_DIR/kestrel-proxy.service.example" "$UNIT_PATH"
systemctl daemon-reload
systemctl enable kestrel-proxy.service
systemctl restart kestrel-proxy.service
systemctl --no-pager --lines=12 status kestrel-proxy.service
