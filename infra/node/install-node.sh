#!/usr/bin/env bash
# Fresh Ubuntu amd64. Never replace keys or an existing stream configuration.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $EUID == 0 && $(uname -m) == x86_64 ]]
set -a
source /etc/verge-node.env
set +a
: "${NODE_ID:?}" "${REGION:?}" "${CONTROL_IP:?}" "${SUB_DOMAIN:?}" "${REGISTER_TOKEN:?}"
: "${VERGE_SNI:?}" "${REALITY_SNI:?}" "${XRAY_VERSION:?}" "${XRAY_SHA256:?}"
[[ $XRAY_SHA256 =~ ^[a-fA-F0-9]{64}$ && $XRAY_VERSION =~ ^v[0-9.]+$ ]]
[[ $VERGE_SNI != "$REALITY_SNI" && $SUB_DOMAIN != "$REALITY_SNI" && $SUB_DOMAIN != "$VERGE_SNI" ]]
for host in "$SUB_DOMAIN" "$VERGE_SNI" "$REALITY_SNI"; do [[ $host =~ ^[a-zA-Z0-9.-]+$ ]]; done
if [[ -e /etc/kestrel/proxy.env || -e /etc/kestrel/clients.conf || -e /etc/nginx/verge-stream.conf ]] ||
   ss -Htl 'sport = :443' | grep -q .; then
    echo "Existing node or port 443 in use. Migrate separately." >&2
    exit 1
fi
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y build-essential nginx libnginx-mod-stream gettext-base certbot ufw python3-venv unzip curl openssl
export SERVER_IP=${SERVER_IP:-$(curl -4fsS --retry 3 https://api.ipify.org)}
python3 -c 'import ipaddress,os; [ipaddress.IPv4Address(os.environ[k]) for k in ("SERVER_IP","CONTROL_IP")]'
make -C core kestrel-proxy
install -m755 core/kestrel-proxy /usr/local/bin/
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/Xray-linux-64.zip" -o "$tmp/x.zip"
echo "$XRAY_SHA256  $tmp/x.zip" | sha256sum -c -
unzip -q "$tmp/x.zip" xray -d "$tmp"
install -m755 "$tmp/xray" /usr/local/bin/
install -d -m700 /etc/kestrel
install -d /opt/verge-agent
install -m644 infra/node/node-agent/agent.py /opt/verge-agent/
python3 -m venv /opt/verge-agent/venv
/opt/verge-agent/venv/bin/pip install -q 'fastapi>=0.115' 'pydantic>=2.6' 'uvicorn>=0.32' 'cryptography>=43'
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow from "$CONTROL_IP" to any port 9443 proto tcp
ufw default deny incoming
ufw --force enable
modprobe tcp_bbr || true
printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' >/etc/sysctl.d/90-verge.conf
sysctl -p /etc/sysctl.d/90-verge.conf
domain=${DECOY_DOMAIN:-$SERVER_IP.sslip.io}
[[ $domain =~ ^[a-zA-Z0-9.-]+$ ]]
if [[ $SERVER_IP == "$CONTROL_IP" ]]; then domain=$SUB_DOMAIN; fi
certbot certonly --webroot -w /var/www/html --non-interactive --agree-tos --register-unsafely-without-email -d "$domain"
install -d /etc/letsencrypt/renewal-hooks/deploy
printf '#!/bin/sh\nsystemctl reload nginx\n' >/etc/letsencrypt/renewal-hooks/deploy/verge-nginx
chmod 755 /etc/letsencrypt/renewal-hooks/deploy/verge-nginx
envsubst '${VERGE_SNI} ${REALITY_SNI}' <infra/node/nginx-stream.conf.template >/etc/nginx/verge-stream.conf
printf '\ninclude /etc/nginx/verge-stream.conf;\n' >>/etc/nginx/nginx.conf
cat >/etc/nginx/conf.d/verge.conf <<NGINX
server {
    listen 127.0.0.1:8443 ssl http2;
    server_name $domain;
    ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    root /var/www/html;
    index index.html index.nginx-debian.html;
    access_log off;
    error_log /dev/null crit;
NGINX
if [[ $SERVER_IP == "$CONTROL_IP" ]]; then
    cat >>/etc/nginx/conf.d/verge.conf <<'NGINX'
    location /s/ { proxy_pass http://127.0.0.1:9000; }
    location = /internal/nodes/register { proxy_pass http://127.0.0.1:9000; }
    location / { proxy_pass http://127.0.0.1:8000; }
NGINX
fi
echo '}' >>/etc/nginx/conf.d/verge.conf
nginx -t
systemctl reload nginx
(
    umask 077
    openssl req -x509 -newkey rsa:2048 -nodes -days 730 -subj "/CN=$SERVER_IP" \
        -addext "subjectAltName=IP:$SERVER_IP" -keyout /etc/kestrel/agent.key -out /etc/kestrel/agent.crt
    /opt/verge-agent/venv/bin/python infra/node/configure.py
)
cat >/etc/systemd/system/kestrel-proxy.service <<'UNIT'
[Unit]
After=network-online.target
[Service]
EnvironmentFile=/etc/kestrel/proxy.env
ExecStart=/usr/local/bin/kestrel-proxy server 127.0.0.1 10443 - - - 127.0.0.1 8443
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
[Install]
WantedBy=multi-user.target
UNIT
cat >/etc/systemd/system/xray.service <<'UNIT'
[Unit]
After=network-online.target
[Service]
ExecStart=/usr/local/bin/xray run -config /etc/kestrel/xray.json
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
[Install]
WantedBy=multi-user.target
UNIT
cat >/etc/systemd/system/verge-node-agent.service <<'UNIT'
[Unit]
After=network-online.target kestrel-proxy.service
Requires=kestrel-proxy.service
[Service]
EnvironmentFile=/etc/kestrel/agent.env
WorkingDirectory=/opt/verge-agent
UMask=0077
ExecStart=/opt/verge-agent/venv/bin/uvicorn agent:app --host 0.0.0.0 --port 9443 --no-access-log --ssl-keyfile /etc/kestrel/agent.key --ssl-certfile /etc/kestrel/agent.crt
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now kestrel-proxy verge-node-agent nginx
systemctl enable xray
source /etc/kestrel/agent.env
printf 'Authorization: Bearer %s\n' "$AGENT_TOKEN" | curl --retry 10 --retry-connrefused -fsS \
    --cacert /etc/kestrel/agent.crt -H @- "https://$SERVER_IP:9443/health"
systemctl is-active --quiet xray
endpoint=https://$SUB_DOMAIN
if [[ $SERVER_IP == "$CONTROL_IP" ]]; then endpoint=http://127.0.0.1:9000; fi
printf 'Authorization: Bearer %s\n' "$REGISTER_TOKEN" | curl -fsS --retry 5 --retry-connrefused \
    -H @- -H 'Content-Type: application/json' --data-binary @/etc/kestrel/registration.json "$endpoint/internal/nodes/register"
