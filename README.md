![Verge](assets/Cover-en.jpg)

[![CI](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml) · [Apache 2.0](LICENSE) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md)

# Verge

A self-hosted VPN with native Swift clients and a C99 networking core. On macOS, route traffic through a system proxy or a TUN interface.

[**Download Verge 2.1.2 for Mac**](https://github.com/orva-dev/verge-vpn/releases/download/v2.1.2/Verge-2.1.2-macOS-arm64.dmg) · [Verify SHA-256](CHANGELOG.md) · [Русский](README.ru.md)

macOS 14+ · Apple Silicon · 8 MB · Ad-hoc signed, without Apple notarization

## First connection

1. Drag Verge from the DMG to Applications.
2. Paste your `verge://` link and activate the profile. Need a link? [Set up your Ubuntu server](docs/SELF_HOSTING.md).
3. Connect. Leave the optional SOCKS5 upstream off for this first check.

> Experimental protocol with a custom cryptographic implementation. Your link contains a private key. Keep it out of bug reports. [Security model](docs/SECURITY.md)

## Test without a VPS

Install Git, a C99 compiler, Make and Python 3.11 or later.

```sh
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
make -C core host test
make -C core test-transport
```

The test starts two local Kestrel processes with temporary keys, checks echoed data across 12 concurrent requests, drops the connections and times recovery. [Read the test output](docs/VERIFICATION.md)

## Request path

```mermaid
flowchart LR
  A["App"] -->|TUN / proxy| B["Kestrel"]
  B -->|SABLE / TCP| C["Your server"]
  C --> D["Destination"]
  C --> E["SOCKS5"] --> D
  B -. Split route .-> D
```

The dotted path shows traffic that split routing sends outside the VPN. The server can use an optional SOCKS5 upstream.

## Project map

| Component | Code and documentation |
| --- | --- |
| SABLE sessions and Kestrel transport | [Core](core/src) · [Protocol](docs/PROTOCOL.md) · [Security model](docs/SECURITY.md) |
| Native clients | [macOS](macos) · [iOS](ios-app) · [OpenWrt](openwrt) |
| Optional services | [Bot and Mini App](README_BOT.md) · [Node provisioning](infra/DEPLOY_MONETIZATION.md) |

[Contribute](CONTRIBUTING.md) · [Report a vulnerability privately](SECURITY.md) · [Browse tests](core/tests)

[Build for iPhone](docs/IOS_SIGNING.md) · [Release checks](.github/workflows/release-integrity.yml)
