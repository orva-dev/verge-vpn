#ifndef SABLE_PROTO_H
#define SABLE_PROTO_H

#include <stddef.h>
#include <stdint.h>
#include "sable_crypto.h"

/*
 * SABLE v1 Protocol Engine (Socket-Adaptive Byte-Light Encapsulation)
 *
 * Wire overhead:
 *   UDP DATA frame: 8B header + 2B inner hdr + 16B Poly1305 tag = 26 bytes
 *   TCP DATA frame: 5B TLS 1.3 AppData record hdr + 26B = 31 bytes
 */

#define SABLE_PROTO_VER        0x01
#define SABLE_MAX_MTU          1440
#define SABLE_DEFAULT_MTU      1380
#define SABLE_HEADROOM         64
#define SABLE_BUF_SIZE         2048

/* Packet frame types (encrypted inside AEAD) */
#define SABLE_FTYPE_DATA       0x01
#define SABLE_FTYPE_KEEPALIVE  0x02

/* Handshake sizes */
#define SABLE_INIT_MIN_LEN     116
#define SABLE_INIT_MAX_PAD     160
#define SABLE_INIT_MAX_LEN     (SABLE_INIT_MIN_LEN + SABLE_INIT_MAX_PAD)

#define SABLE_RESP_MIN_LEN     80
#define SABLE_RESP_MAX_PAD     160
#define SABLE_RESP_MAX_LEN     (SABLE_RESP_MIN_LEN + SABLE_RESP_MAX_PAD)

#define SABLE_DATA_HDR_LEN     8   /* dst_sid(4) + masked_ctr(4) */
#define SABLE_DATA_INNER_LEN   2   /* ftype(1) + pad_len(1) */
#define SABLE_DATA_OVERHEAD    (SABLE_DATA_HDR_LEN + SABLE_DATA_INNER_LEN + SABLE_TAG_LEN) /* 26 */
#define SABLE_TLS_REC_HDR_LEN  5   /* 17 03 03 len_hi len_lo */

/* Key rotation & session timers */
#define SABLE_REKEY_AFTER_SEC   120
#define SABLE_REJECT_AFTER_SEC  180
#define SABLE_REKEY_AFTER_PKTS  (1u << 20)   /* ~1M packets */
#define SABLE_REJECT_AFTER_PKTS (1u << 24)   /* hard cap well before 2^32 */

/* Replay window: 256 packets (4 x uint64_t = 32 bytes) */
#define SABLE_REPLAY_WIN_BITS  256u

/* Obfuscation profiles for UDP */
#define SABLE_OBFS_NONE        0
#define SABLE_OBFS_QUIC_HINT   1

/* Flags inside INIT */
#define SABLE_FLAG_REKEY       0x01
#define SABLE_FLAG_TCP         0x02

typedef struct {
    uint64_t max_seq;
    uint64_t bitmap[4];
    int      initialized;
} sable_replay_t;

typedef struct {
    int            valid;
    uint32_t       local_sid;   /* SID we expect to receive */
    uint32_t       remote_sid;  /* SID we send to peer */
    uint8_t        tx_key[32];
    uint8_t        rx_key[32];
    uint8_t        tx_hdr_key[32];
    uint8_t        rx_hdr_key[32];
    uint64_t       tx_ctr;
    uint64_t       created_ms;
    sable_replay_t replay;
} sable_keyslot_t;

typedef struct {
    /* Static identity */
    uint8_t  psk[32];
    uint8_t  obfs_key[32];      /* BLAKE2s(psk, "sable-v1-obfs") */
    uint8_t  static_priv[32];
    uint8_t  static_pub[32];
    uint8_t  peer_static_pub[32];

    /* Handshake state (pending) */
    int      hs_pending;
    uint8_t  hs_ephem_priv[32];
    uint8_t  hs_ephem_pub[32];
    uint8_t  hs_ss1[32];
    uint8_t  hs_ss2[32];
    uint32_t hs_client_sid;
    uint64_t hs_sent_ms;
    uint64_t last_init_ts;      /* Anti-replay for INIT on server */

    /* Active + previous key slots for seamless rekeying */
    sable_keyslot_t cur;
    sable_keyslot_t prev;

    uint16_t mtu;
    uint8_t  obfs_mode;
    uint8_t  pad_small;         /* Max random pad (0..32) for packets < 128B */
} sable_session_t;

/* Replay window operations (separated check & accept for AEAD security) */
void sable_replay_reset(sable_replay_t *r);
int  sable_replay_check(const sable_replay_t *r, uint64_t seq);
void sable_replay_accept(sable_replay_t *r, uint64_t seq);

/* Session lifecycle */
void sable_session_init(sable_session_t *s,
                        const uint8_t psk[32],
                        const uint8_t static_priv[32],
                        const uint8_t peer_static_pub[32],
                        uint16_t mtu, uint8_t obfs_mode, uint8_t pad_small);
void sable_session_wipe(sable_session_t *s);

/* Client handshake: build raw INIT packet. Returns length or -1 on error. */
int sable_client_build_init(sable_session_t *s, uint8_t *out, size_t out_cap,
                            uint64_t now_ms, uint8_t flags);

/* Server handshake: verify probe_tag in O(1) without X25519. Returns 0 if valid. */
int sable_server_check_init_probe(const uint8_t psk[32],
                                  const uint8_t *pkt, size_t pkt_len);

/* Server handshake: decrypt INIT, authenticate peer (callback or single peer),
 * establish new keyslot and write raw RESP into resp_out. Returns resp_len or -1. */
typedef sable_session_t *(*sable_peer_lookup_fn)(const uint8_t client_pub[32], void *ctx);

int sable_server_handle_init(const uint8_t psk[32],
                             const uint8_t server_priv[32],
                             const uint8_t server_pub[32],
                             const uint8_t *init_pkt, size_t init_len,
                             uint64_t now_ms,
                             sable_peer_lookup_fn lookup_fn, void *lookup_ctx,
                             sable_session_t **matched_session,
                             uint8_t *resp_out, size_t resp_cap);

/* Client handshake: process RESP and promote keys. Returns 0 on success, -1 on error. */
int sable_client_handle_resp(sable_session_t *s,
                             const uint8_t *resp_pkt, size_t resp_len,
                             uint64_t now_ms);

/*
 * Zero-copy / in-place DATA framing:
 * Caller places IP packet at buf[SABLE_HEADROOM .. SABLE_HEADROOM + ip_len - 1].
 * On success, writes full SABLE frame into buf[*out_off .. *out_off + *out_len - 1].
 * Returns 0 on success, -1 if no valid keyslot or key exhausted.
 */
int sable_encrypt_frame_inplace(sable_session_t *s,
                                uint8_t *buf, size_t buf_cap,
                                size_t ip_len, uint8_t ftype,
                                uint64_t now_ms, int wrap_tls_record,
                                size_t *out_off, size_t *out_len);

/*
 * In-place DATA decryption:
 * Input frame sits at frame[0 .. frame_len - 1] (without 5B TLS record header).
 * On success, returns 0, sets *out_ftype, *out_ip_off (offset inside frame), *out_ip_len.
 * Rejects invalid tag, expired key, or replayed counter without touching replay state.
 */
int sable_decrypt_frame_inplace(sable_session_t *s,
                                uint8_t *frame, size_t frame_len,
                                uint64_t now_ms,
                                uint8_t *out_ftype,
                                size_t *out_ip_off, size_t *out_ip_len);

/* Check if rekey should be triggered */
int sable_needs_rekey(const sable_session_t *s, uint64_t now_ms);

/*
 * TCP-443 TLS 1.3 ClientHello / ServerHello Camouflage Layer
 */
#define SABLE_TCP_NEED_MORE  0
#define SABLE_TCP_IS_SABLE   1
#define SABLE_TCP_DECOY     -1

/* Wrap raw INIT into a syntactically valid TLS 1.3 ClientHello with decoy SNI */
int sable_tls_wrap_client_hello(const uint8_t *raw_init, size_t raw_init_len,
                                const char *decoy_sni,
                                uint8_t *out, size_t out_cap);

/* Inspect incoming TCP buffer on port 443.
 * Returns SABLE_TCP_IS_SABLE (extracting raw_init + *consumed_len),
 * SABLE_TCP_NEED_MORE (wait for more bytes), or SABLE_TCP_DECOY (proxy to real nginx!). */
int sable_tls_inspect_client_hello(const uint8_t psk[32],
                                   const uint8_t *tcp_buf, size_t tcp_len,
                                   uint8_t *raw_init_out, size_t raw_init_cap,
                                   size_t *raw_init_len, size_t *consumed_len);

/* Wrap raw RESP into TLS 1.3 ServerHello + ChangeCipherSpec + AppData record */
int sable_tls_wrap_server_hello(const uint8_t *raw_resp, size_t raw_resp_len,
                                const uint8_t echo_sid[32],
                                uint8_t *out, size_t out_cap);

/* Unwrap TLS 1.3 records from client TCP receive buffer to extract raw RESP.
 * Returns SABLE_TCP_IS_SABLE, SABLE_TCP_NEED_MORE, or -1 on protocol error. */
int sable_tls_unwrap_server_hello(const uint8_t *tcp_buf, size_t tcp_len,
                                  uint8_t *raw_resp_out, size_t raw_resp_cap,
                                  size_t *raw_resp_len, size_t *consumed_len);

#endif /* SABLE_PROTO_H */
