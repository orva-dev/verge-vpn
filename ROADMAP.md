# Roadmap

These are proposed milestones. Check [releases](https://github.com/orva-dev/verge-vpn/releases) for shipped builds.

| Priority | Work | Acceptance check |
| --- | --- | --- |
| 1 | Diagnose slow startup | Distinguish server reachability, tunnel readiness and first successful request in redacted diagnostics |
| 2 | Verify system routing | Exercise local and remote targets with the system proxy on and off, then verify route restoration after disconnect |
| 3 | Test network changes | Record reconnection after Mac sleep and iPhone Wi-Fi to cellular handoff on physical devices |
| 4 | Compare performance | Publish repeatable cold-start and throughput results with a direct baseline, versions and sample counts |

To contribute, pick one case and describe the fixture in an issue. See [existing test coverage](docs/VERIFICATION.md) and [contribution guidelines](CONTRIBUTING.md).
