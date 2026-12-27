# Self-Hosting Verge on Your Own VPS (3-Minute Guide)

[Русская версия (`SELF_HOSTING.ru.md`)](SELF_HOSTING.ru.md)

Verge follows a **your server, your keys, zero middlemen** model. You can deploy your own TLS 1.3-camouflaged Verge server and connect from macOS in 3 minutes without Xcode or compiling the client locally.

---

## Prerequisites

1. **Any Ubuntu 22.04 or 24.04 LTS VPS** (1 vCPU, 512 MB RAM is plenty — typically \$3–5/mo).
2. **TCP port `443` open** in your VPS firewall.
3. **Pre-built macOS app** from [GitHub Releases](https://github.com/orva-dev/verge-vpn/releases) (`Verge-v1.4.0-macOS-arm64.dmg`).

---

## Step 1. Deploy on Your VPS (1 Command)

SSH into your server (`ssh root@YOUR_SERVER_IP`) and run:

```bash
git clone --branch v1.4.0 https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
sudo ./server/deploy.sh
```

`deploy.sh` automatically:
- Builds `kestrel-proxy` in pure C99 (`-O3 -flto`, installing `build-essential` if missing).
- Generates a fresh X25519 keypair + 256-bit `PSK` in `/etc/kestrel/server.env` (`chmod 600`).
- Installs domain lists (`adblock.list`, `us_isp.list`, `nl_tiktok.list`) in `/etc/kestrel/`.
- Enables TCP BBR congestion control and starts the hardened `kestrel-proxy.service`.
- Prints a ready-to-paste **`verge://...` 1-click access link** (also saved to `/etc/kestrel/client-link.txt`).

Copy the `verge://...` link from your terminal.

---

## Step 2. Connect from macOS (No Xcode Required)

1. Download **`Verge-v1.4.0-macOS-arm64.dmg`** from [GitHub Releases](https://github.com/orva-dev/verge-vpn/releases).
2. Open the `.dmg` and drag **Verge** into **Applications**.
3. First launch (unsigned open-source build):
   ```bash
   xattr -cr /Applications/Verge.app
   ```
   *(or Right-Click `Verge.app` -> Open).*
4. On the welcome screen, paste your **`verge://...`** link and click **Activate Key**.
5. Click **Connect**. Your config is stored locally at `~/Library/Application Support/Verge/live_config.json` (`chmod 600`).

> To switch servers later, go to **Settings -> Change Key** and paste a different `verge://...` link.

---

## Step 3 (Recommended). Add a Real HTTPS Decoy Website on Port `8443`

To make your VPS indistinguishable from a normal web server under active DPI probing, run Nginx with a valid TLS certificate on `127.0.0.1:8443`:

```bash
sudo apt install -y nginx certbot
```

1. Issue a Let's Encrypt certificate for your domain (`certbot certonly --standalone -d example.com`).
2. Copy [`server/nginx-stream-sni.conf.example`](../server/nginx-stream-sni.conf.example) to `/etc/nginx/sites-available/verge-decoy`, set your domain & certificate paths, enable it, and reload Nginx.
3. Unauthenticated HTTPS requests to port 443 are forwarded byte-for-byte to Nginx; authenticated Verge clients establish an encrypted tunnel on the same port.

---

## Step 4 (Optional). Chain a Residential SOCKS5 Proxy for AI Services

To route AI platforms (Claude, ChatGPT, Gemini, Antigravity) through a clean residential ISP IP:
- **In the Verge macOS/iOS app:** open **Features -> Custom Proxy over VPN -> Configure**, paste `socks5://user:pass@ip:port`, select **AI & sensitive only**, and test.
- **Or on the server:** edit `/etc/kestrel/routes.conf` (see [`server/routes.conf.example`](../server/routes.conf.example)) and run `sudo systemctl restart kestrel-proxy`.

---

## `verge://` Link Format

`verge://<base64url>` encodes a compact JSON object:

```json
{
  "psk": "<64-hex>",
  "srv_pub": "<64-hex>",
  "cli_priv": "<64-hex>",
  "server_ip": "203.0.113.10",
  "server_port": 443,
  "sni": "dl.google.com",
  "country_ru": "Нидерланды",
  "country_en": "Netherlands",
  "city_ru": "Амстердам",
  "city_en": "Amsterdam"
}
```

> **Security note:** treat your `verge://...` link like a private key and never share it publicly.
