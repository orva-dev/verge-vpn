# Security Policy & Cryptographic Model

## Cryptographic Design

Verge v1 (SABLE v1 + Kestrel v6) is built on modern, audited RFC algorithms implemented in pure C99 with zero external runtime dependencies:

- **Key Exchange:** X25519 (RFC 7748) with constant-time Montgomery ladder and explicit low-order point rejection (all-zero shared secrets fail closed).
- **Authenticated Encryption:** ChaCha20-Poly1305 AEAD (RFC 8439) with 256-bit keys, 96-bit nonces, and 128-bit authentication tags.
- **Hash & Key Derivation:** BLAKE2s-256 (RFC 7693) and HKDF-BLAKE2s (RFC 5869) with explicit domain separation.
- **Forward Secrecy:** Ephemeral X25519 keys are generated per session/tunnel and securely wiped immediately after key derivation (`sable_secure_zero` using a `volatile` pointer barrier).
- **Pre-Shared Key (PSK) Mixing:** A 256-bit PSK is mixed into both the $O(1)$ handshake probe MAC and the HKDF salt, providing symmetric post-quantum resistance against store-now-decrypt-later adversaries.

## Threat Model & Defenses

| Threat | Mitigation in Verge |
|---|---|
| **Active Probing / DPI Fingerprinting** | TCP-443 wraps handshakes in valid TLS 1.3 ClientHello/ServerHello records and checks a 128-bit BLAKE2s `probe_tag` in $O(1)$. Unauthenticated probes are transparently relayed to a real decoy HTTPS server (`127.0.0.1:8443`). UDP drops invalid packets silently. |
| **Handshake Replay** | `sabled` enforces strictly monotonic client timestamps; `kestrel-proxy` additionally maintains a 2048-slot open-addressed replay cache of recent `probe_tag` values. |
| **Data Packet Replay / Forgery** | `sabled` uses a 256-packet sliding window checked before decryption and committed only after Poly1305 tag verification. `kestrel-proxy` uses strictly monotonic 64-bit stream counters bound to AEAD nonces. |
| **Server-Side Request Forgery (SSRF)** | `kestrel-proxy server` blocks connections to loopback (`127.0.0.0/8`, `::1`), RFC 1918 private ranges (`10/8`, `172.16/12`, `192.168/16`), link-local (`169.254/16`, `fe80::/10`), CGNAT (`100.64/10`), and `.local`/`localhost`. |
| **Memory Safety & Leaks** | Continuous CI runs `test_sable` and `kestrel-proxy` under AddressSanitizer + UndefinedBehaviorSanitizer (`-fsanitize=address,undefined`) with `-Wall -Wextra -Werror`. Sensitive session keys are wiped via `sable_secure_zero()` on close. |
| **Secret Leakage in Source Control** | No keys, server IPs, proxy credentials, or access key hashes are stored in Git. CI runs Gitleaks across full commit history on every push and pull request. |

## Operational Recommendations

1. **Key Permissions:** Keep `/etc/kestrel/server.env`, `/etc/kestrel/routes.conf`, and local `secrets/verge_live_keys.env` restricted to `chmod 600`.
2. **Unique Keys per Deployment:** Always generate fresh keys using `kestrel-proxy keygen` (or `sabled keygen`). Never reuse example keys from documentation.
3. **Decoy Website:** Point `KESTREL_DECOY_IP` / `KESTREL_DECOY_PORT` to a legitimate TLS-enabled Nginx/Caddy server with a valid certificate matching your domain.
4. **Systemd Hardening:** Use `server/kestrel-proxy.service.example`, which enforces `NoNewPrivileges=true`, `ProtectSystem=strict`, `ProtectHome=true`, and `CAP_NET_BIND_SERVICE` only.

## Reporting a Vulnerability

If you discover a cryptographic, memory-safety, or protocol vulnerability:

1. **Do not** open a public GitHub issue with exploit details.
2. Use GitHub **Private Vulnerability Reporting** (Security Advisories) in this repository.
3. Include a minimal reproduction, affected component (`core/`, `macos/`, `ios-app/`, `server/`), and impact assessment.

We aim to acknowledge reports within 48 hours and release a fix promptly once verified.
