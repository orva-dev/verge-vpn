# Verge v1 Protocol Specification (SABLE v1 + Kestrel v6)

Verge v1 combines two zero-dependency C99 layers:

1. **SABLE v1 (`sable_crypto`, `sable_proto`)** — an authenticated, forward-secret, low-overhead cryptographic tunnel protocol with active-probing resistance and TLS 1.3 camouflage.
2. **Kestrel v6 (`kestrel_proxy`)** — an ultra-low-latency TCP stream proxy built on SABLE v1 with pre-warmed tunnel pooling, 0-RTT fast CONNECT, raw-IP SNI/Host sniffing for L3 TUN, and encrypted residential SOCKS5 chaining.

---

## 1. Cryptographic Primitives (`core/src/sable_crypto.c`)

All primitives are implemented in pure portable C99 with zero external dependencies, strict alignment safety, and big-endian / little-endian compatibility (`x86_64`, `arm64`, `mips_24kc` big-endian):

| Primitive | Standard | Parameters | Notes |
|---|---|---|---|
| **Key Exchange** | X25519 (RFC 7748) | 32-byte scalars & points | Constant-time Montgomery ladder; rejects all-zero low-order shared secrets |
| **AEAD** | ChaCha20-Poly1305 (RFC 8439) | 256-bit key, 96-bit nonce, 128-bit tag | Supports zero-copy in-place encrypt/decrypt; 32-bit radix-$2^{26}$ Poly1305 |
| **Hash / MAC** | BLAKE2s (RFC 7693) | 128-bit / 256-bit digest | Native 32-bit word arithmetic (fast on MIPS32 & ARM/x86) |
| **KDF** | HKDF-BLAKE2s (RFC 5869) | Extract + Expand over HMAC-BLAKE2s-256 | Domain-separated info labels (`sable-v1-init`, `sable-v1-resp`, `sable-v1-keys`) |
| **Constant-Time Ops** | Custom | `sable_ct_memcmp`, `sable_ct_is_zero`, `sable_secure_zero` | Prevents timing side channels and compiler dead-store elimination |

Every primitive is verified against official RFC 7693, RFC 8439, and RFC 7748 test vectors in [`core/tests/test_sable.c`](../core/tests/test_sable.c).

---

## 2. SABLE v1 1-RTT Authenticated Handshake (`core/src/sable_proto.c`)

Each peer holds a static X25519 keypair $(S_{\text{priv}}, S_{\text{pub}})$ and shares a 32-byte Pre-Shared Key $\text{PSK}$ (providing post-quantum symmetric hardening and $O(1)$ probe filtering).

### 2.1 Obfuscation Key Derivation
$$K_{\text{obfs}} = \text{BLAKE2s}_{256}(\text{key}=\text{PSK},\ \text{msg}=\texttt{"sable-v1-obfs"})$$

### 2.2 Client `INIT` Packet (116..276 bytes)

The client generates an ephemeral X25519 keypair $(E_c, e_c)$, a 4-byte random `salt` (with optional QUIC short-header bit pattern `0x40..0x7F` for UDP), a random non-zero 32-bit `client_sid`, and random trailing padding (`0..160` bytes):

- $ss_1 = \text{X25519}(e_c, S_{\text{srv}})$
- $ss_2 = \text{X25519}(s_c, S_{\text{srv}})$
- $K_{\text{init}} = \text{HKDF-Expand}(\text{HKDF-Extract}(\text{PSK}, ss_1),\ \texttt{"sable-v1-init"} \parallel E_c \parallel S_{\text{srv}},\ 32)$
- $\text{nonce} = \text{salt} \parallel 0^8$
- $\text{masked\_ephem} = E_c \oplus \text{ChaCha20}(K_{\text{obfs}}, \text{nonce}, \text{ctr}=0)$
- $\text{plaintext}_{48} = S_{\text{cli}}[32] \parallel \text{timestamp\_ms}[8] \parallel \text{client\_sid}[4] \parallel \text{mtu}[2] \parallel \text{ver}(1) \parallel \text{flags}(1)$
- $(\text{ct}_{48}, \text{tag}_{16}) = \text{AEAD-Enc}(K_{\text{init}}, \text{nonce}, \text{pt}_{48}, \text{aad}=\text{salt} \parallel E_c)$
- $\text{probe\_tag}_{16} = \text{BLAKE2s}_{128}(\text{key}=\text{PSK},\ \text{msg}=\text{salt} \parallel \text{masked\_ephem} \parallel \text{ct}_{48} \parallel \text{tag}_{16} \parallel \text{pad})$

Wire layout of raw `INIT`:
```
[0..3]    salt (4B)
[4..19]   probe_tag (16B)       <- O(1) constant-time check before any X25519 work
[20..51]  masked_ephem (32B)    <- hides Curve25519 point structure
[52..99]  enc_body (48B)
[100..115] aead_tag (16B)
[116..]   random_pad (0..160B)
```

### 2.3 Server `RESP` Packet (80..240 bytes) & Key Schedule

On receiving `INIT`:
1. Server verifies `probe_tag` in $O(1)$ without executing X25519. Invalid packets are **silently dropped** (UDP) or **transparently proxied to the decoy HTTPS backend** (TCP-443).
2. Server unmasks $E_c$, computes $ss_1$, decrypts `enc_body`, authenticates $S_{\text{cli}}$ against the allowlist, and checks strict monotonic timestamp anti-replay (`init_ts > last_init_ts`, plus 2048-slot recent `probe_tag` hash table in `kestrel-proxy`).
3. Server generates ephemeral $(E_s, e_s)$ and computes four DH outputs (Noise IK-style):
   - $ss_1 = \text{X25519}(s_{\text{srv}}, E_c)$
   - $ss_2 = \text{X25519}(s_{\text{srv}}, S_{\text{cli}})$
   - $ss_3 = \text{X25519}(e_s, E_c)$
   - $ss_4 = \text{X25519}(e_s, S_{\text{cli}})$
4. Session keys are derived via HKDF-BLAKE2s:
   - $\text{PRK} = \text{HKDF-Extract}(\text{PSK},\ ss_1 \parallel ss_2 \parallel ss_3 \parallel ss_4)$
   - $K_{\text{resp}} = \text{HKDF-Expand}(\text{PRK},\ \texttt{"sable-v1-resp"} \parallel E_c \parallel E_s,\ 32)$
   - $(K_{c\to s}, K_{s\to c}, K_{\text{hdr},c\to s}, K_{\text{hdr},s\to c}) = \text{HKDF-Expand}(\text{PRK},\ \texttt{"sable-v1-keys"} \parallel E_c \parallel E_s \parallel \text{client\_sid} \parallel \text{server\_sid},\ 128)$
5. Server encrypts the 12-byte response (`server_sid`, `client_sid`, `agreed_mtu`, `ver`, `flags`), masks $E_s$, adds random padding (`0..160` bytes), appends `probe_tag`, and wipes all ephemeral secrets from memory.

---

## 3. TLS 1.3 Camouflage Envelope (TCP Port 443)

When running over TCP-443 (`kestrel-proxy` or `sabled` TCP fallback), `INIT` and `RESP` are embedded inside syntactically valid TLS 1.3 handshake records (RFC 8446):

- **ClientHello (`0x16 0x03 0x01 ...`)**:
  - `ClientHello.random[0..19]` carries `salt[4] || probe_tag[16]` (followed by 12 random bytes).
  - `ClientHello.legacy_session_id[0..31]` carries `masked_ephem[32]`.
  - Standard TLS 1.3 cipher suites, SNI (`decoy_sni`), `supported_versions` (`0x0304`), `supported_groups` (`x25519`, `secp256r1`), `key_share`, and ALPN (`h2`, `http/1.1`).
  - TLS extension `0x0015` (RFC 7685 `padding`) carries `enc_body || aead_tag || random_pad`.
- **ServerHello**:
  - TLS 1.3 `ServerHello` (`0x16 0x03 0x03`) echoing `legacy_session_id` + `ChangeCipherSpec` (`0x14 0x03 0x03 0x00 0x01 0x01`) + `ApplicationData` (`0x17 0x03 0x03`) containing `RESP`.
- **Data Records**:
  - All subsequent frames use standard TLS 1.3 `ApplicationData` record headers (`17 03 03 len_hi len_lo`), bound as AAD to ChaCha20-Poly1305.

Any non-Verge connection (browsers, curl, active DPI probes, or clients with a wrong PSK) fails the $O(1)$ `probe_tag` verification and is forwarded byte-for-byte — including its untouched original ClientHello — to the local decoy HTTPS server (`127.0.0.1:8443`).

---

## 4. Data Framing & Key Rotation

### 4.1 L3 TUN Mode (`sabled`)
- **Wire overhead:** 26 bytes on UDP (`dst_sid[4] + masked_ctr[4] + inner_hdr[2] + tag[16]`), 31 bytes on TCP (+5B TLS record header).
- Counter obfuscation: `masked_ctr = seq ^ BLAKE2s_32(K_hdr, aead_tag)`.
- 256-packet sliding replay window (`sable_replay_t`), committed **only** after AEAD tag verification succeeds.
- Seamless key rotation every `120s` or `2^20` packets, with hard rejection at `180s` or `2^24` packets; dual keyslots (`cur` + `prev`) prevent packet drops during rotation.

### 4.2 Kestrel v6 Stream Mode (`kestrel-proxy`)
- **Record framing:** `17 03 03 len_be16` + ChaCha20-Poly1305 ciphertext (up to 16,000B plaintext per RFC 8446 record) + 16B tag. Nonce is `0x00000000 || seq_be64` (strictly monotonic, hard limit $2^{62}$).
- **Coalesced I/O:** Up to 4 records (64 KB desktop / 32 KB iOS) batched per `send()` syscall to maximize throughput and reduce context switches.
- **Warm tunnel pool** - The desktop client starts with four slots and can grow to ten under load. Three workers start up to 50 ms apart. iOS uses four slots and three workers. Other embedded clients use four slots and one worker. Idle sockets expire after 180 seconds and carry encrypted keepalives at intervals of 18 to 45 seconds.
- **Startup and recovery** - The desktop and iOS clients try the configured endpoint first unless the operator selects a preferred mobile profile. Workers perform independent handshakes without holding the route lock. A stale failure cannot override a newer successful selection. All attempts use a fresh authenticated session. A socket enters the pool only after response verification. Revision 213 uses the existing v6 wire format.
- **Timing** - The standalone client reports `first_ready_ms` from client initialization to the first verified socket in the pool. This excludes process launch, OS routing, upstream proxy negotiation and website response time. `handshakes_failed` counts failed opens, including `tcp_failed`. `pool_misses` counts initially empty lookups. A waiting request may subsequently contribute a hit.
- **Regression test** - Run `make -C core test-transport` with Python 3.9+ for a loopback echo test with up to three stalled handshakes, twelve concurrent requests and a simulated disconnect. No external service or production profile is required.
- **0-RTT Fast CONNECT (`0xFD`) & Piggybacking:** Local SOCKS5/HTTP proxy responds immediately, sniffs the app's first bytes (e.g. TLS ClientHello) within a short window, and sends `[0xFD][host_len][host][port_be16][initial_payload]` in a single encrypted record over a pooled tunnel.
- **Encrypted Custom SOCKS5 Chain (`0xFC`):** Sends `[0xFC][target_host][target_port][proxy_host][proxy_port][user][pass][initial_payload]` inside the encrypted Verge tunnel so the edge VPS dials the user's residential SOCKS5 proxy (with server-side authenticated SOCKS5 connection pooling).
- **Raw-IP SNI & HTTP Host Sniffing:** When traffic arrives from L3 `utun` (`hev-socks5-tunnel`) as raw destination IPv4/IPv6 addresses, Kestrel extracts TLS ClientHello SNI or HTTP `Host:` in zero-allocation C99 before routing — enabling full AdBlock, Smart Split Routing, and AI-domain proxy chaining across every macOS/iOS app without FakeIP DNS poisoning.
