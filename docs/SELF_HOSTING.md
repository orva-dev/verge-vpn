# Host your own Verge server

[Русский](SELF_HOSTING.ru.md) · [Download DMG](https://github.com/orva-dev/verge-vpn/releases/download/v2.1.2/Verge-2.1.2-macOS-arm64.dmg) · [Checksums](../CHANGELOG.md)

## Before you install

Use a dedicated Ubuntu 22.04 or 24.04 server with a public IPv4 address, Git and sudo. Allow inbound TCP 443. Check for a listener first. If another service owns the port, stop here and choose another host.

```sh
sudo ss -ltnp 'sport = :443'
```

The script installs a binary and systemd unit, changes host TCP settings and restarts Kestrel. For an existing installation, back up `/etc/kestrel` securely first.

## Install

These commands use the current main branch. The installer in the v2.1.2 source archive prints keys to the terminal. Keep its output out of logs.

```sh
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
less server/deploy.sh
sudo bash server/deploy.sh
sudo systemctl is-active kestrel-proxy
```

Expect `active`. On first install the script saves a profile with mode `600`. Read it in a private terminal with session recording off.

```sh
sudo cat /etc/kestrel/client-link.txt
```

## Connect a Mac

Compare SHA-256 with the [release table](../CHANGELOG.md). Drag Verge to Applications. This build lacks Apple notarization. If macOS blocks launch, verify the source and checksum first.

Paste the link into Verge, activate the profile and connect. If this fails, run `nc -vz SERVER_IP 443` on the Mac with your server address. This checks TCP reachability only. Open a site configured to use the tunnel to test traffic.

## Optional settings

The server supports [SOCKS5 routing rules](../server/routes.conf.example) and a local HTTPS service at 127.0.0.1:8443. Test the basic connection before enabling either.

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
