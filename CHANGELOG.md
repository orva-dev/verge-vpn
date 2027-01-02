# Changelog

## 2.1.2 · macOS

- Give explicit upstream proxy rules precedence over public RU split routes while preserving local network exceptions.
- Adjust concurrent connection attempts after successful and failed dials. A fourth desktop worker can make progress when three attempts stall.
- Check recovery after disconnection in Linux CI and tighten the readiness check for three stalled attempts.
- Add [reproduction steps](docs/VERIFICATION.md) and bilingual getting-started guides.

## Released builds

See the [release history](https://github.com/orva-dev/verge-vpn/releases) for packaged versions and downloads.
