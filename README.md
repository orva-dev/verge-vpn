![Verge](assets/Cover-en.jpg)

English · [Русский](README.ru.md) · [Download](https://github.com/orva-dev/verge-vpn/releases/latest)

[![CI](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml) · [Apache 2.0](LICENSE) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md)

# Verge

Verge connects a Mac or iPhone to a self-hosted server. The C99 core and native Swift clients live in this repository. You can test the complete TCP path, including recovery from a dropped connection, on one machine.

> Experimental software. Verge uses a custom protocol and cryptographic implementation. We make no claim of independent audit or guaranteed anonymity. Treat every `verge://` link as a credential.

## Get started

| Goal | Start here |
| --- | --- |
| Connect an Apple Silicon Mac | [Download the DMG](https://github.com/orva-dev/verge-vpn/releases/latest), open Verge and import a profile |
| Run your own server | [Ubuntu setup](docs/SELF_HOSTING.md). Check that TCP 443 is free before running the deployment script |
| Build for iPhone | [Sign the app and packet tunnel extension](docs/IOS_SIGNING.md) |
| Test the core | Run the commands below on Linux or macOS |

Use matching release versions for deployment. When developing, build both endpoints from the same revision.

## Test without a VPS

Install Git, a C99 compiler, Make and Python 3.11 or later.

```sh
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
make -C core host test
make -C core test-transport
```

The test starts two local Kestrel processes with temporary keys, checks echoed data across 12 concurrent requests, drops the connections and times recovery. [Read the test output](docs/VERIFICATION.md)

## How a request travels

1. The client sends a request to the local Kestrel proxy. In TUN mode the HEV bridge forwards packets to that proxy.
2. For a tunneled route, Kestrel takes a warm TCP connection from the pool or opens a new one. Each stream uses a separate tunnel.
3. The server connects to the destination directly or through a configured SOCKS5 upstream. Client split routing can send selected traffic outside the tunnel.

## Project map

| Component | Code and documentation |
| --- | --- |
| SABLE sessions and Kestrel transport | [Core](core/src) · [Protocol](docs/PROTOCOL.md) · [Security model](docs/SECURITY.md) |
| Native clients | [macOS](macos) · [iOS](ios-app) · [OpenWrt](openwrt) |
| Optional services | [Bot and Mini App](README_BOT.md) · [Node provisioning](infra/DEPLOY_MONETIZATION.md) |

[Contribute](CONTRIBUTING.md) · [Report a vulnerability privately](SECURITY.md) · [Browse tests](core/tests)
