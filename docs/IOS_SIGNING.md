# Signing Verge for iOS

Build with Xcode and the HevTunnel dependency as described in the project README. Run `./ios-app/scripts/build_ipa.sh --open` to produce archives without a bundled VPN credential. Import an access link after installation. The build always recompiles Kestrel for iPhone and the simulator.

| Component | Bundle ID | Capabilities |
| --- | --- | --- |
| Verge | `io.verge.kestrel` | Packet Tunnel and App Groups |
| Packet Tunnel | `io.verge.kestrel.packet-tunnel` | Packet Tunnel and App Groups |
| Widgets (full IPA only) | `io.verge.kestrel.widgets` | App Groups |

All components use `group.io.verge.kestrel`. Enable `packet-tunnel-provider` for the main app and tunnel. Use device profiles from the same team, with the signing certificate and device included. Simple omits widgets but still requires the tunnel extension.

Select a signing identity installed in the macOS keychain and supply the matching profiles. Omit the last profile for Simple.

```bash
./ios-app/scripts/sign_ipa.sh ios-app/build/open/Verge-iOS.ipa signed.ipa \
  "Signing identity" app.mobileprovision tunnel.mobileprovision widgets.mobileprovision
```

The signer checks IDs and requested entitlements before modifying the staged app. It rejects a profile reserved for another application. Reusing another app's ID can replace that app on the device. See [Apple's guide to App IDs](https://developer.apple.com/help/account/identifiers/register-an-app-id/).
