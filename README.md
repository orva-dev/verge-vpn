<p align="center">
  <img src="assets/readme-hero.png" alt="Verge - Zero-dependency C99 Encrypted Tunnel Stack" width="100%" />
</p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/Language-English-29B368?style=for-the-badge" alt="English" /></a>
  <a href="README.ru.md"><img src="https://img.shields.io/badge/Язык-Русский-1C2824?style=for-the-badge" alt="Русская версия" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-2589F5?style=for-the-badge" alt="Apache-2.0 License" /></a>
  <a href="https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/orva-dev/verge-vpn/ci.yml?branch=main&style=for-the-badge&label=CI" alt="CI Status" /></a>
  <a href="https://github.com/orva-dev/verge-vpn/releases"><img src="https://img.shields.io/github/v/release/orva-dev/verge-vpn?style=for-the-badge&color=E09B24" alt="Latest Release" /></a>
</p>

<p align="center">
  <strong>Verge</strong> is an open-source, zero-dependency C99 encrypted tunnel stack (<strong>SABLE v1</strong> + <strong>Kestrel v6</strong>)<br/>
  paired with native <strong>macOS</strong> and <strong>iOS</strong> clients, hardened VPS deployment, and <strong>OpenWrt</strong> router support.
</p>

<p align="center">
  <a href="#connect-your-own-server-3-minutes"><strong>3-Min Setup (verge://)</strong></a> &nbsp;·&nbsp;
  <a href="#highlights">Highlights</a> &nbsp;·&nbsp;
  <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
  <a href="#liquid-glass-themes">Themes &amp; DMG</a> &nbsp;·&nbsp;
  <a href="#quick-start">Build from Source</a> &nbsp;·&nbsp;
  <a href="#benchmarks--footprint">Benchmarks</a> &nbsp;·&nbsp;
  <a href="#documentation">Docs</a>
</p>

**Developers** · [Bot & Mini App](README_BOT.md) · [Node provisioning](infra/DEPLOY_MONETIZATION.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

> Test with a client and server built from the same commit. The protocol on `main` has changed since v1.4.0. Treat `verge://` access links as passwords.

---

## Connect Your Own Server (3 Minutes)

No Xcode or client compilation needed - download the pre-built macOS `.dmg` and connect it to your own Ubuntu VPS with a single `verge://` link:

1. **Deploy on any Ubuntu 22.04 / 24.04 VPS (TCP 443 open):**
   ```bash
   git clone --branch v1.4.0 https://github.com/orva-dev/verge-vpn.git && cd verge-vpn && sudo ./server/deploy.sh
   ```
   The script compiles `kestrel-proxy`, generates fresh X25519 + PSK keys, enables BBR, starts the systemd service, and prints a ready-to-paste **`verge://...`** access link.
2. **Install Verge on macOS:** download **`Verge-v1.4.0-macOS-arm64.dmg`** from [GitHub Releases](https://github.com/orva-dev/verge-vpn/releases), drag **Verge** into **Applications**, and paste your **`verge://...`** link on the welcome screen.
3. **Read the full guide:** [Self-Hosting Guide (`docs/SELF_HOSTING.md`)](docs/SELF_HOSTING.md) - includes Nginx HTTPS decoy setup and optional residential SOCKS5 chaining for AI services.

> Want to preview the macOS UI first without a VPS? Grab **`Verge-Promo-v1.4.0-macOS-arm64.dmg`** from Releases and use demo key `VRG-DEMO-2026-KEY1`.

---

## Highlights

| Capability | Implementation |
| :--- | :--- |
| **Pure C99 Crypto Core** | X25519 (RFC 7748), ChaCha20-Poly1305 AEAD (RFC 8439), BLAKE2s-256 (RFC 7693), and HKDF-BLAKE2s (RFC 5869) implemented from scratch with constant-time primitives and zero external libraries. |
| **TLS 1.3 Camouflage & Decoy** | TCP-443 wraps 1-RTT handshakes in valid TLS 1.3 `ClientHello`/`ServerHello` records with an $O(1)$ BLAKE2s `probe_tag`. Active probes and browsers are transparently proxied byte-for-byte to a real HTTPS decoy server. |
| **0-RTT Pre-Warmed Pool** | `Kestrel v6` maintains pre-handshaked encrypted tunnels and piggybacks the app's first payload (`0xFD` Fast CONNECT) in a single encrypted record. |
| **All-Apps L3 TUN + SNI Sniffing** | Routes every macOS/iOS app through `utun` (`hev-socks5-tunnel`) without FakeIP DNS poisoning; sniffs TLS SNI & HTTP `Host` in zero-allocation C99 for per-domain AdBlock, Smart Split Routing, and residential SOCKS5 chaining (`0xFC`). |
| **1-Click `verge://` Self-Hosting** | `server/deploy.sh` generates a Base64URL `verge://...` link with your VPS keys; paste it straight into `Verge.app` to connect without recompiling. |
| **Native Apple Clients** | Hardware-accelerated SwiftUI + AppKit macOS app (Menu Bar tray, Atlantic & Eurasia Earth projections, Radial Speed Gauge, Retina DMG installer) and iOS `NEPacketTunnelProvider` + Dynamic Island Live Activity tailored for the 50 MB Jetsam cap. |
| **OpenWrt Router Support** | Minimal big-endian `mips_24kc` `sabled` client paired with `dnsmasq-full` `nftset` policy routing (zero `geosite.dat` / `geoip.dat` bloat). |

---

## Architecture

```mermaid
flowchart LR
    Apps["macOS / iOS Apps"] --> TUN["utun / hev-socks5-tunnel"]
    TUN --> Kestrel["Kestrel v6 Client (Pure C99)<br/>SNI Sniff · AdBlock · 0-RTT Pool"]
    Kestrel -->|Local / Split Domains| DirectLocal["Direct (Physical NIC)"]
    Kestrel -->|TLS 1.3 Camouflage :443<br/>X25519 + ChaCha20-Poly1305| VPS["Kestrel v6 Server (VPS :443)<br/>O(1) probe_tag + Replay Guard"]
    Probe["Active Probe / Browser"] --> VPS
    VPS -->|Invalid probe_tag| Decoy["Decoy HTTPS (Nginx 127.0.0.1:8443)"]
    VPS -->|Global Traffic| Internet["Direct Internet Egress"]
    VPS -->|0xFC / AI & Media Rules| Upstream["Residential US ISP / EU SOCKS5 Pool"]
```

---

## Liquid Glass Themes

Verge ships with three native Apple Icon Composer (`.icon`) Liquid Glass themes - dynamically updating the macOS Dock icon, Menu Bar status badge, and iOS Home Screen alternate icon - plus a Retina macOS `.dmg` installer with custom volume icon and gradient drag-to-Applications layout.

<table>
  <tr>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_emerald.png" width="96" alt="Verge Emerald" /><br/>
      <strong>Emerald</strong><br/>
      <code>#69F0A8</code> · <code>#29B368</code> · <code>#177844</code>
    </td>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_cobalt.png" width="96" alt="Verge Cobalt" /><br/>
      <strong>Cobalt</strong><br/>
      <code>#66D9FF</code> · <code>#2589F5</code> · <code>#134A9E</code>
    </td>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_amber.png" width="96" alt="Verge Solar Amber" /><br/>
      <strong>Solar Amber</strong><br/>
      <code>#FFD466</code> · <code>#E09B24</code> · <code>#8A560B</code>
    </td>
  </tr>
</table>

---

## Quick Start

### 1. Build & Verify the C99 Core (macOS / Linux)

```bash
# Compile sabled and kestrel-proxy (-std=c99 -Wall -Wextra -Werror -O3)
make -C core host

# Run official RFC 7693 / 8439 / 7748 vectors, E2E handshake, replay, decoy & throughput benchmark
make -C core test

# Run AddressSanitizer + UndefinedBehaviorSanitizer checks
make -C core test-san
```

### 2. Build the macOS App & Retina DMG Installer (Zero Secrets Required)

Anyone can compile and test the full macOS UI immediately via **Verge Promo** (demo access key: `VRG-DEMO-2026-KEY1`):

```bash
./macos/build_apps.sh --promo-only
./macos/create_dmg.sh "build/Verge Promo.app" "dist/Verge-Promo-v1.4.0-macOS-arm64.dmg" "Verge Promo" "v1.4 · Demo"
open "dist/Verge-Promo-v1.4.0-macOS-arm64.dmg"
```

Or build the full open-source self-host client (`Verge.app` with `kestrel-proxy` bundled, zero hardcoded secrets):
```bash
./scripts/fetch_hev_tunnel.sh   # optional: enables All-Apps L3 TUN mode
./macos/build_apps.sh --open-live
./macos/create_dmg.sh "build/Verge.app" "dist/Verge-v1.4.0-macOS-arm64.dmg" "Verge" "v1.4"
```

<details>
<summary><strong>3. Deploy on Your Own Ubuntu 22.04 / 24.04 VPS &amp; Build Live Verge.app</strong></summary>

#### On your VPS
```bash
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
sudo ./server/deploy.sh
```
`deploy.sh` compiles `kestrel-proxy`, installs domain lists into `/etc/kestrel/`, generates a fresh X25519 keypair + PSK (`chmod 600 /etc/kestrel/server.env`), enables TCP BBR, and starts `kestrel-proxy.service`. Point `127.0.0.1:8443` to a real TLS Nginx/Caddy decoy using [`server/nginx-stream-sni.conf.example`](server/nginx-stream-sni.conf.example).

#### On your Mac
```bash
# Optional: compile hev-socks5-tunnel from upstream source for All-Apps L3 TUN mode
./scripts/fetch_hev_tunnel.sh

# Configure keys locally (gitignored)
cp secrets/verge_live_keys.env.example secrets/verge_live_keys.env
# Fill in PSK, SRV_PUB, CLI_PRIV, SERVER_IP, and ACCESS_KEY_SHA256

# Build Live Verge.app + Retina DMG installer
./macos/build_apps.sh
./macos/create_dmg.sh "build/Verge.app" "dist/Verge-macOS-arm64.dmg" "Verge" "v1.3"
```

</details>

<details>
<summary><strong>4. Build iOS XCFrameworks &amp; OpenWrt MIPS Binary</strong></summary>

#### iOS (`NEPacketTunnelProvider`)
```bash
# Builds KestrelCore.xcframework (-DKESTREL_IOS_EMBEDDED) + HevTunnel.xcframework
./ios-app/scripts/build_xcframework.sh

# Builds ready-to-sign Verge-iOS.ipa and Verge-iOS-Simple.ipa (reads secrets/verge_live_keys.env)
./ios-app/scripts/build_ipa.sh
```

#### OpenWrt (`mips_24kc` big-endian)
```bash
make -C core openwrt-mips OPENWRT_SDK=/path/to/openwrt-sdk-ath79-generic
```
See [`openwrt/sabled.init`](openwrt/sabled.init) and [`openwrt/setup-routing.sh`](openwrt/setup-routing.sh) for `procd` + `nftset` selective routing setup.

</details>

---

## Benchmarks & Footprint

| Metric | Measured / Target | Notes |
| :--- | :--- | :--- |
| **In-place AEAD throughput** | `make -C core test` | Local benchmark on 1380-byte frames. Results depend on CPU and compiler. |
| **Wire Overhead** | **`26 B`** (UDP) / **`31 B`** (TCP-443) | Includes 5-byte TLS 1.3 `ApplicationData` record header on TCP |
| **Runtime Dependencies (`core/`)** | **`0`** external libraries | Standard POSIX `libc` + `pthreads` only |
| **iOS Extension Memory Profile** | **`<= 18 MB`** RSS target | `-DKESTREL_IOS_EMBEDDED`: 4-slot pool, 128 max conns, 64–96 KB stacks (50 MB Jetsam cap) |
| **Sanitizer Verification** | **0 errors / 0 warnings** | `-std=c99 -Wall -Wextra -Werror -fsanitize=address,undefined` in CI (Linux & macOS) |

---

## Repository Layout

```text
Verge/
├── .github/workflows/       # CI (Linux + macOS C99/ASan/SwiftUI/Gitleaks) & Release (DMG + Linux binaries)
├── core/                    # Pure C99 crypto, SABLE v1 protocol, Kestrel v6 proxy, sabled daemon & RFC tests
├── macos/                   # Native macOS SwiftUI + AppKit client, build_apps.sh & Retina create_dmg.sh
├── ios-app/                 # Native iOS SwiftUI app, NEPacketTunnelProvider, WidgetKit & Live Activity
├── bot/ + api/              # Telegram bot and Mini App API
├── webapp/                  # React and TypeScript Mini App
├── infra/                   # Provisioning service and node agent
├── tests/                   # Python integration and unit tests
├── server/                  # Ubuntu VPS deploy.sh, systemd units, Nginx decoy & routing templates
├── openwrt/                 # OpenWrt procd init script, nftables selective routing & config examples
├── scripts/                 # Upstream builder for hev-socks5-tunnel (macos All-Apps L3 TUN)
├── secrets/                 # Example env template (verge_live_keys.env.example - real secrets gitignored)
├── assets/                  # Liquid Glass Apple Icon Composer (.icon) kits & README hero banner generator
└── docs/                    # Protocol spec, security model, iOS architecture & release checklist
```

---

## Documentation

| Document | Contents |
| :--- | :--- |
| [Self-Hosting Guide (`docs/SELF_HOSTING.md`)](docs/SELF_HOSTING.md) | 3-minute Ubuntu VPS deployment, `verge://` 1-click links, Nginx HTTPS decoy, and AI SOCKS5 chaining |
| [Protocol Specification (`docs/PROTOCOL.md`)](docs/PROTOCOL.md) | Wire layouts, 1-RTT X25519 Noise-style handshake, TLS 1.3 camouflage, and Kestrel v6 opcodes (`0xFD`, `0xFC`) |
| [Security Policy](docs/SECURITY.md) | Cryptographic model, active-probing & replay defenses, SSRF blocklist, and vulnerability disclosure |
| [iOS Architecture Plan](docs/IOS_APP_PLAN.md) | In-process `libkestrel_ios.a` + `libhev-socks5-tunnel.a`, Jetsam memory budget, Dynamic Island & Widgets |
| [CI/CD & Deploy Plan](docs/GITHUB_DEPLOY_PLAN.md) | Zero-leak policy, GitHub Actions pipeline, and release checklist |

---

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
