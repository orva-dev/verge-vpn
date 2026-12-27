#!/usr/bin/env bash
# Run on the controller from a root-owned checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $EUID == 0 && -f .env && -f /etc/verge-control.env && -f webapp/dist/index.html ]]
[[ $PWD =~ ^[a-zA-Z0-9._/-]+$ ]]
chmod 600 /etc/verge-control.env /etc/verge-node.env
apt-get update -q
apt-get install -y python3-venv
install -d -m700 /etc/kestrel
python3 -m venv /opt/verge-control
/opt/verge-control/bin/pip install -q -r requirements.txt
/opt/verge-control/bin/python - <<'PY'
from dotenv import dotenv_values
cfg = dotenv_values('/etc/verge-control.env')
bot = dotenv_values('.env')
assert bot.get("BOT_TOKEN") and cfg.get("SUB_DOMAIN")
assert len(cfg["PROVISIONING_API_TOKEN"]) >= 32
assert len(cfg["REGISTER_TOKEN"]) >= 32
assert cfg["REGISTER_TOKEN"] != cfg["PROVISIONING_API_TOKEN"]
assert cfg["REGISTER_TOKEN"] == dotenv_values("/etc/verge-node.env")["REGISTER_TOKEN"]
assert bot.get("PROVISIONING_API_TOKEN") == cfg["PROVISIONING_API_TOKEN"]
assert bot.get("PROVISIONING_API_URL") == "http://127.0.0.1:9000"
assert bot.get("WEBAPP_URL") == "https://"+cfg["SUB_DOMAIN"]
assert bot.get("MOCK_PROVISIONING","").lower() == "false"
assert bot.get("ALLOW_DEV_AUTH","false").lower() == "false"
if cfg.get("CLOUD_PROVIDER","manual") == "manual":
    assert bot.get("PRO_ENABLED","").lower() == "false"
PY
service() {
    local name=$1 command=$2 envfile=$3
    cat >"/etc/systemd/system/verge-$name.service" <<UNIT
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
WorkingDirectory=$PWD
EnvironmentFile=$envfile
Environment=PYTHONDONTWRITEBYTECODE=1
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ExecStart=/opt/verge-control/bin/$command
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
}
service orchestrator 'uvicorn infra.orchestrator.app:app --host 127.0.0.1 --port 9000 --no-access-log' /etc/verge-control.env
service api 'uvicorn api.app:app --host 127.0.0.1 --port 8000 --no-access-log' "$PWD/.env"
service bot 'python -m bot.main' "$PWD/.env"
systemctl daemon-reload
systemctl enable --now verge-orchestrator
