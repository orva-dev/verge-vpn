# Releases

## macOS downloads

Apple Silicon builds. The [download check](https://github.com/orva-dev/verge-vpn/actions/runs/53314194211) fetched each file and compared its size and SHA-256 with GitHub metadata. This checks file integrity. It does not verify the publisher's identity.

| Version | Download | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| [v2.1.2](https://github.com/orva-dev/verge-vpn/releases/tag/v2.1.2) | [DMG](https://github.com/orva-dev/verge-vpn/releases/download/v2.1.2/Verge-2.1.2-macOS-arm64.dmg) | 8382823 | `325a2689603d97dbd801d5230f85c7f5409786415adf0e593aa96b4cb427696a` |
| [v2.1.1](https://github.com/orva-dev/verge-vpn/releases/tag/v2.1.1) | [DMG](https://github.com/orva-dev/verge-vpn/releases/download/v2.1.1/Verge-2.1.1-macOS-arm64.dmg) | 8382731 | `4d7442e6428c7ab3d4609bad44cc184d03984549445872b687a6e4fc47c8d0ef` |
| [v2.0](https://github.com/orva-dev/verge-vpn/releases/tag/v2.0) | [DMG](https://github.com/orva-dev/verge-vpn/releases/download/v2.0/Verge-2.0-macOS-arm64.dmg) | 8387634 | `ebfa47fdbb577781b3c576bde0343f65569f51cda2df3dab9f623c5d6ac7b86a` |

```sh
cd ~/Downloads
shasum -a 256 Verge-2.1.2-macOS-arm64.dmg
```

## Unreleased

- The server installer now saves the initial profile privately instead of printing credentials. Existing profiles remain in place on redeploy.
- Added a regression test for profile permissions and deployment output.

## 2.1.2 · macOS

- Give explicit upstream proxy rules precedence over public RU split routes while preserving local network exceptions.
- Adjust concurrent connection attempts after successful and failed dials. A fourth desktop worker can make progress when three attempts stall.
- Check recovery after disconnection in Linux CI and tighten the readiness check for three stalled attempts.
- Add [reproduction steps](docs/VERIFICATION.md) and bilingual getting-started guides.

