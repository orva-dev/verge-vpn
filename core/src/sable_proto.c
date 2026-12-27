#include "sable_proto.h"

#include <string.h>

/* ------------------------------------------------------------------------- */
/* Replay protection (256-packet sliding window, O(1))                       */
/* ------------------------------------------------------------------------- */

void sable_replay_reset(sable_replay_t *r) {
    memset(r, 0, sizeof(*r));
}

int sable_replay_check(const sable_replay_t *r, uint64_t seq) {
    if (!r->initialized) return 0;
    if (seq > r->max_seq) return 0;
    uint64_t diff = r->max_seq - seq;
    if (diff >= SABLE_REPLAY_WIN_BITS) return -1;
    uint64_t word = diff >> 6;
    uint64_t bit  = diff & 63u;
    return ((r->bitmap[word] >> bit) & 1ULL) ? -1 : 0;
}

void sable_replay_accept(sable_replay_t *r, uint64_t seq) {
    if (!r->initialized) {
        r->initialized = 1;
        r->max_seq = seq;
        r->bitmap[0] = 1ULL;
        r->bitmap[1] = r->bitmap[2] = r->bitmap[3] = 0;
        return;
    }
    if (seq > r->max_seq) {
        uint64_t shift = seq - r->max_seq;
        if (shift >= SABLE_REPLAY_WIN_BITS) {
            r->bitmap[0] = 1ULL;
            r->bitmap[1] = r->bitmap[2] = r->bitmap[3] = 0;
        } else {
            unsigned word_shift = (unsigned)(shift >> 6);
            unsigned bit_shift  = (unsigned)(shift & 63u);
            uint64_t nb[4] = {0, 0, 0, 0};
            for (unsigned i = 0; i < 4; i++) {
                if (i + word_shift < 4) {
                    nb[i + word_shift] |= (r->bitmap[i] << bit_shift);
                }
                if (bit_shift != 0 && i + word_shift + 1 < 4) {
                    nb[i + word_shift + 1] |= (r->bitmap[i] >> (64u - bit_shift));
                }
            }
            nb[0] |= 1ULL;
            memcpy(r->bitmap, nb, sizeof(nb));
        }
        r->max_seq = seq;
    } else {
        uint64_t diff = r->max_seq - seq;
        if (diff < SABLE_REPLAY_WIN_BITS) {
            r->bitmap[diff >> 6] |= (1ULL << (diff & 63u));
        }
    }
}

/* ------------------------------------------------------------------------- */
/* Internal KDF & obfuscation helpers                                        */
/* ------------------------------------------------------------------------- */

static void derive_obfs_key(uint8_t out[32], const uint8_t psk[32]) {
    static const uint8_t label[] = "sable-v1-obfs";
    sable_blake2s(out, 32, psk, 32, label, sizeof(label) - 1);
}

static void derive_init_key(uint8_t k_init[32], const uint8_t psk[32],
                            const uint8_t ss1[32], const uint8_t ephem_c[32],
                            const uint8_t server_pub[32]) {
    uint8_t prk[32];
    uint8_t info[13 + 32 + 32];
    sable_hkdf_extract(prk, psk, 32, ss1, 32);
    memcpy(info, "sable-v1-init", 13);
    memcpy(info + 13, ephem_c, 32);
    memcpy(info + 45, server_pub, 32);
    sable_hkdf_expand(k_init, 32, prk, info, sizeof(info));
    sable_secure_zero(prk, sizeof(prk));
}

static void derive_session_keys(const uint8_t psk[32],
                                const uint8_t ss1[32], const uint8_t ss2[32],
                                const uint8_t ss3[32], const uint8_t ss4[32],
                                const uint8_t ephem_c[32], const uint8_t ephem_s[32],
                                uint32_t client_sid, uint32_t server_sid,
                                uint8_t k_resp[32],
                                uint8_t k_c2s[32], uint8_t k_s2c[32],
                                uint8_t k_hdr_c2s[32], uint8_t k_hdr_s2c[32]) {
    uint8_t ikm[128];
    uint8_t prk[32];
    uint8_t info_resp[13 + 64];
    uint8_t info_keys[13 + 64 + 8];
    uint8_t blob[128];

    memcpy(ikm +  0, ss1, 32);
    memcpy(ikm + 32, ss2, 32);
    memcpy(ikm + 64, ss3, 32);
    memcpy(ikm + 96, ss4, 32);
    sable_hkdf_extract(prk, psk, 32, ikm, sizeof(ikm));

    memcpy(info_resp, "sable-v1-resp", 13);
    memcpy(info_resp + 13, ephem_c, 32);
    memcpy(info_resp + 45, ephem_s, 32);
    sable_hkdf_expand(k_resp, 32, prk, info_resp, sizeof(info_resp));

    memcpy(info_keys, "sable-v1-keys", 13);
    memcpy(info_keys + 13, ephem_c, 32);
    memcpy(info_keys + 45, ephem_s, 32);
    sable_store32_be(info_keys + 77, client_sid);
    sable_store32_be(info_keys + 81, server_sid);
    sable_hkdf_expand(blob, sizeof(blob), prk, info_keys, sizeof(info_keys));

    memcpy(k_c2s,     blob +  0, 32);
    memcpy(k_s2c,     blob + 32, 32);
    memcpy(k_hdr_c2s, blob + 64, 32);
    memcpy(k_hdr_s2c, blob + 96, 32);

    sable_secure_zero(ikm, sizeof(ikm));
    sable_secure_zero(prk, sizeof(prk));
    sable_secure_zero(blob, sizeof(blob));
}

static uint32_t compute_ctr_mask(const uint8_t hdr_key[32], const uint8_t tag[16]) {
    uint8_t out[4];
    sable_blake2s(out, 4, hdr_key, 32, tag, 16);
    return sable_load32_be(out);
}

static void compute_probe_tag(uint8_t tag16[16], const uint8_t psk[32],
                              const uint8_t salt[4],
                              const uint8_t *body, size_t body_len) {
    sable_blake2s_ctx ctx;
    sable_blake2s_init(&ctx, 16, psk, 32);
    sable_blake2s_update(&ctx, salt, 4);
    sable_blake2s_update(&ctx, body, body_len);
    sable_blake2s_final(&ctx, tag16);
}

static void make_salt_nonce(uint8_t nonce[12], const uint8_t salt[4]) {
    memcpy(nonce, salt, 4);
    memset(nonce + 4, 0, 8);
}

/* ------------------------------------------------------------------------- */
/* Session lifecycle                                                         */
/* ------------------------------------------------------------------------- */

void sable_session_init(sable_session_t *s,
                        const uint8_t psk[32],
                        const uint8_t static_priv[32],
                        const uint8_t peer_static_pub[32],
                        uint16_t mtu, uint8_t obfs_mode, uint8_t pad_small) {
    memset(s, 0, sizeof(*s));
    memcpy(s->psk, psk, 32);
    derive_obfs_key(s->obfs_key, psk);
    memcpy(s->static_priv, static_priv, 32);
    sable_x25519_pubkey(s->static_pub, static_priv);
    if (peer_static_pub != NULL) {
        memcpy(s->peer_static_pub, peer_static_pub, 32);
    }
    s->mtu = (mtu >= 576 && mtu <= SABLE_MAX_MTU) ? mtu : SABLE_DEFAULT_MTU;
    s->obfs_mode = obfs_mode;
    s->pad_small = pad_small > 32 ? 32 : pad_small;
}

void sable_session_wipe(sable_session_t *s) {
    sable_secure_zero(s, sizeof(*s));
}

static void promote_keyslot(sable_session_t *s, const sable_keyslot_t *next) {
    s->prev = s->cur;
    s->cur = *next;
}

int sable_needs_rekey(const sable_session_t *s, uint64_t now_ms) {
    if (!s->cur.valid) return 1;
    if (s->cur.tx_ctr >= SABLE_REKEY_AFTER_PKTS) return 1;
    if (now_ms >= s->cur.created_ms &&
        (now_ms - s->cur.created_ms) >= (uint64_t)SABLE_REKEY_AFTER_SEC * 1000ULL) {
        return 1;
    }
    return 0;
}

/* ------------------------------------------------------------------------- */
/* 1-RTT Handshake: Client INIT -> Server RESP                               */
/* ------------------------------------------------------------------------- */

int sable_client_build_init(sable_session_t *s, uint8_t *out, size_t out_cap,
                            uint64_t now_ms, uint8_t flags) {
    uint8_t rnd[8];
    if (sable_random_bytes(rnd, sizeof(rnd)) != 0) return -1;
    size_t pad_len = rnd[0] % (SABLE_INIT_MAX_PAD + 1);
    size_t total_len = SABLE_INIT_MIN_LEN + pad_len;
    if (out_cap < total_len) return -1;

    uint8_t salt[4];
    memcpy(salt, rnd + 1, 4);
    if (s->obfs_mode == SABLE_OBFS_QUIC_HINT) {
        /* Mimic QUIC v1 short header bit pattern (0x40..0x7f) */
        salt[0] = (uint8_t)(0x40u | (salt[0] & 0x3fu));
    }

    if (sable_random_bytes(s->hs_ephem_priv, 32) != 0) return -1;
    sable_x25519_pubkey(s->hs_ephem_pub, s->hs_ephem_priv);

    if (sable_x25519(s->hs_ss1, s->hs_ephem_priv, s->peer_static_pub) != 0) return -1;
    if (sable_x25519(s->hs_ss2, s->static_priv, s->peer_static_pub) != 0) return -1;

    uint8_t sid_bytes[4];
    if (sable_random_bytes(sid_bytes, 4) != 0) return -1;
    uint32_t client_sid = sable_load32_be(sid_bytes);
    if (client_sid == 0) client_sid = 1;
    s->hs_client_sid = client_sid;
    s->hs_sent_ms = now_ms;
    s->hs_pending = 1;

    /* Prepare 48-byte plaintext */
    uint8_t pt[48];
    memcpy(pt, s->static_pub, 32);
    sable_store64_be(pt + 32, now_ms);
    sable_store32_be(pt + 40, client_sid);
    sable_store16_be(pt + 44, s->mtu);
    pt[46] = SABLE_PROTO_VER;
    pt[47] = flags;

    uint8_t k_init[32], nonce[12], aad[36];
    derive_init_key(k_init, s->psk, s->hs_ss1, s->hs_ephem_pub, s->peer_static_pub);
    make_salt_nonce(nonce, salt);
    memcpy(aad, salt, 4);
    memcpy(aad + 4, s->hs_ephem_pub, 32);

    /* Write salt */
    memcpy(out, salt, 4);
    /* Mask ephemeral pubkey to hide Curve25519 point encoding */
    sable_chacha20_xor(out + 20, s->hs_ephem_pub, 32, s->obfs_key, nonce, 0);
    /* AEAD encrypt init body */
    sable_aead_encrypt(out + 52, out + 100, pt, sizeof(pt), aad, sizeof(aad), k_init, nonce);
    /* Random trailing padding */
    if (pad_len > 0) {
        if (sable_random_bytes(out + 116, pad_len) != 0) return -1;
    }
    /* Compute O(1) probe tag over salt + entire body (including padding) */
    compute_probe_tag(out + 4, s->psk, salt, out + 20, total_len - 20);

    sable_secure_zero(pt, sizeof(pt));
    sable_secure_zero(k_init, sizeof(k_init));
    return (int)total_len;
}

int sable_server_check_init_probe(const uint8_t psk[32],
                                  const uint8_t *pkt, size_t pkt_len) {
    if (pkt_len < SABLE_INIT_MIN_LEN || pkt_len > SABLE_INIT_MAX_LEN) return -1;
    uint8_t expected[16];
    compute_probe_tag(expected, psk, pkt, pkt + 20, pkt_len - 20);
    int bad = sable_ct_memcmp(expected, pkt + 4, 16);
    sable_secure_zero(expected, sizeof(expected));
    return bad ? -1 : 0;
}

int sable_server_handle_init(const uint8_t psk[32],
                             const uint8_t server_priv[32],
                             const uint8_t server_pub[32],
                             const uint8_t *init_pkt, size_t init_len,
                             uint64_t now_ms,
                             sable_peer_lookup_fn lookup_fn, void *lookup_ctx,
                             sable_session_t **matched_session,
                             uint8_t *resp_out, size_t resp_cap) {
    if (sable_server_check_init_probe(psk, init_pkt, init_len) != 0) return -1;

    uint8_t obfs_key[32], nonce[12], ephem_c[32], ss1[32], k_init[32], aad[36], pt[48];
    derive_obfs_key(obfs_key, psk);
    make_salt_nonce(nonce, init_pkt);
    sable_chacha20_xor(ephem_c, init_pkt + 20, 32, obfs_key, nonce, 0);

    if (sable_x25519(ss1, server_priv, ephem_c) != 0) {
        sable_secure_zero(obfs_key, sizeof(obfs_key));
        return -1;
    }

    derive_init_key(k_init, psk, ss1, ephem_c, server_pub);
    memcpy(aad, init_pkt, 4);
    memcpy(aad + 4, ephem_c, 32);

    if (sable_aead_decrypt(pt, init_pkt + 52, 48, init_pkt + 100,
                           aad, sizeof(aad), k_init, nonce) != 0) {
        sable_secure_zero(ss1, sizeof(ss1));
        sable_secure_zero(k_init, sizeof(k_init));
        sable_secure_zero(obfs_key, sizeof(obfs_key));
        return -1;
    }
    sable_secure_zero(k_init, sizeof(k_init));

    const uint8_t *client_pub = pt;
    uint64_t init_ts          = sable_load64_be(pt + 32);
    uint32_t client_sid       = sable_load32_be(pt + 40);
    uint16_t client_mtu       = sable_load16_be(pt + 44);
    uint8_t  ver              = pt[46];
    uint8_t  flags            = pt[47];

    if (ver != SABLE_PROTO_VER || client_sid == 0) {
        sable_secure_zero(ss1, sizeof(ss1));
        sable_secure_zero(pt, sizeof(pt));
        return -1;
    }

    sable_session_t *peer = lookup_fn(client_pub, lookup_ctx);
    if (peer == NULL) {
        sable_secure_zero(ss1, sizeof(ss1));
        sable_secure_zero(pt, sizeof(pt));
        return -1;
    }

    /* Strict monotonic timestamp check blocks replayed INITs */
    if (init_ts <= peer->last_init_ts) {
        sable_secure_zero(ss1, sizeof(ss1));
        sable_secure_zero(pt, sizeof(pt));
        return -1;
    }

    uint8_t ss2[32], ss3[32], ss4[32], ephem_s_priv[32], ephem_s_pub[32];
    if (sable_x25519(ss2, server_priv, client_pub) != 0) goto fail;
    if (sable_random_bytes(ephem_s_priv, 32) != 0) goto fail;
    sable_x25519_pubkey(ephem_s_pub, ephem_s_priv);
    if (sable_x25519(ss3, ephem_s_priv, ephem_c) != 0) goto fail;
    if (sable_x25519(ss4, ephem_s_priv, client_pub) != 0) goto fail;

    uint8_t rnd[9];
    if (sable_random_bytes(rnd, sizeof(rnd)) != 0) goto fail;
    uint32_t server_sid = sable_load32_be(rnd);
    if (server_sid == 0) server_sid = 1;
    size_t pad_len = rnd[4] % (SABLE_RESP_MAX_PAD + 1);
    size_t resp_len = SABLE_RESP_MIN_LEN + pad_len;
    if (resp_cap < resp_len) goto fail;

    uint8_t salt[4];
    memcpy(salt, rnd + 5, 4);
    if (peer->obfs_mode == SABLE_OBFS_QUIC_HINT) {
        salt[0] = (uint8_t)(0x40u | (salt[0] & 0x3fu));
    }

    uint8_t k_resp[32];
    sable_keyslot_t next;
    memset(&next, 0, sizeof(next));
    next.valid      = 1;
    next.local_sid  = server_sid;
    next.remote_sid = client_sid;
    next.created_ms = now_ms;
    sable_replay_reset(&next.replay);

    derive_session_keys(psk, ss1, ss2, ss3, ss4, ephem_c, ephem_s_pub,
                        client_sid, server_sid, k_resp,
                        next.rx_key, next.tx_key,
                        next.rx_hdr_key, next.tx_hdr_key);

    /* Build RESP body (12B plaintext) */
    uint16_t agreed_mtu = client_mtu < peer->mtu ? client_mtu : peer->mtu;
    if (agreed_mtu < 576) agreed_mtu = SABLE_DEFAULT_MTU;
    uint8_t rpt[12];
    sable_store32_be(rpt + 0, server_sid);
    sable_store32_be(rpt + 4, client_sid);
    sable_store16_be(rpt + 8, agreed_mtu);
    rpt[10] = SABLE_PROTO_VER;
    rpt[11] = flags;

    uint8_t rnonce[12], raad[68];
    make_salt_nonce(rnonce, salt);
    memcpy(raad, salt, 4);
    memcpy(raad + 4, ephem_s_pub, 32);
    memcpy(raad + 36, ephem_c, 32);

    memcpy(resp_out, salt, 4);
    sable_chacha20_xor(resp_out + 20, ephem_s_pub, 32, obfs_key, rnonce, 0);
    sable_aead_encrypt(resp_out + 52, resp_out + 64, rpt, sizeof(rpt),
                       raad, sizeof(raad), k_resp, rnonce);
    if (pad_len > 0) {
        if (sable_random_bytes(resp_out + 80, pad_len) != 0) goto fail;
    }
    compute_probe_tag(resp_out + 4, psk, salt, resp_out + 20, resp_len - 20);

    peer->last_init_ts = init_ts;
    peer->mtu = agreed_mtu;
    promote_keyslot(peer, &next);
    if (matched_session != NULL) *matched_session = peer;

    sable_secure_zero(ss1, sizeof(ss1));
    sable_secure_zero(ss2, sizeof(ss2));
    sable_secure_zero(ss3, sizeof(ss3));
    sable_secure_zero(ss4, sizeof(ss4));
    sable_secure_zero(ephem_s_priv, sizeof(ephem_s_priv));
    sable_secure_zero(k_resp, sizeof(k_resp));
    sable_secure_zero(obfs_key, sizeof(obfs_key));
    sable_secure_zero(pt, sizeof(pt));
    sable_secure_zero(&next, sizeof(next));
    return (int)resp_len;

fail:
    sable_secure_zero(ss1, sizeof(ss1));
    sable_secure_zero(ss2, sizeof(ss2));
    sable_secure_zero(ss3, sizeof(ss3));
    sable_secure_zero(ss4, sizeof(ss4));
    sable_secure_zero(ephem_s_priv, sizeof(ephem_s_priv));
    sable_secure_zero(obfs_key, sizeof(obfs_key));
    sable_secure_zero(pt, sizeof(pt));
    return -1;
}

int sable_client_handle_resp(sable_session_t *s,
                             const uint8_t *resp_pkt, size_t resp_len,
                             uint64_t now_ms) {
    if (!s->hs_pending) return -1;
    if (resp_len < SABLE_RESP_MIN_LEN || resp_len > SABLE_RESP_MAX_LEN) return -1;

    uint8_t expected[16];
    compute_probe_tag(expected, s->psk, resp_pkt, resp_pkt + 20, resp_len - 20);
    if (sable_ct_memcmp(expected, resp_pkt + 4, 16) != 0) {
        sable_secure_zero(expected, sizeof(expected));
        return -1;
    }

    uint8_t rnonce[12], ephem_s[32], ss3[32], ss4[32], k_resp[32];
    make_salt_nonce(rnonce, resp_pkt);
    sable_chacha20_xor(ephem_s, resp_pkt + 20, 32, s->obfs_key, rnonce, 0);

    if (sable_x25519(ss3, s->hs_ephem_priv, ephem_s) != 0) return -1;
    if (sable_x25519(ss4, s->static_priv, ephem_s) != 0) {
        sable_secure_zero(ss3, sizeof(ss3));
        return -1;
    }

    /* Derive k_resp first (server_sid not yet known -> k_resp depends only on prk, E_c, E_s) */
    uint8_t ikm[128], prk[32], info_resp[13 + 64], raad[68], rpt[12];
    memcpy(ikm +  0, s->hs_ss1, 32);
    memcpy(ikm + 32, s->hs_ss2, 32);
    memcpy(ikm + 64, ss3, 32);
    memcpy(ikm + 96, ss4, 32);
    sable_hkdf_extract(prk, s->psk, 32, ikm, sizeof(ikm));

    memcpy(info_resp, "sable-v1-resp", 13);
    memcpy(info_resp + 13, s->hs_ephem_pub, 32);
    memcpy(info_resp + 45, ephem_s, 32);
    sable_hkdf_expand(k_resp, 32, prk, info_resp, sizeof(info_resp));

    memcpy(raad, resp_pkt, 4);
    memcpy(raad + 4, ephem_s, 32);
    memcpy(raad + 36, s->hs_ephem_pub, 32);

    if (sable_aead_decrypt(rpt, resp_pkt + 52, 12, resp_pkt + 64,
                           raad, sizeof(raad), k_resp, rnonce) != 0) {
        sable_secure_zero(ikm, sizeof(ikm));
        sable_secure_zero(prk, sizeof(prk));
        sable_secure_zero(ss3, sizeof(ss3));
        sable_secure_zero(ss4, sizeof(ss4));
        sable_secure_zero(k_resp, sizeof(k_resp));
        return -1;
    }

    uint32_t server_sid      = sable_load32_be(rpt + 0);
    uint32_t echo_client_sid = sable_load32_be(rpt + 4);
    uint16_t agreed_mtu      = sable_load16_be(rpt + 8);
    uint8_t  ver             = rpt[10];

    if (ver != SABLE_PROTO_VER || server_sid == 0 || echo_client_sid != s->hs_client_sid) {
        sable_secure_zero(ikm, sizeof(ikm));
        sable_secure_zero(prk, sizeof(prk));
        sable_secure_zero(ss3, sizeof(ss3));
        sable_secure_zero(ss4, sizeof(ss4));
        return -1;
    }

    sable_keyslot_t next;
    memset(&next, 0, sizeof(next));
    next.valid      = 1;
    next.local_sid  = s->hs_client_sid;
    next.remote_sid = server_sid;
    next.created_ms = now_ms;
    sable_replay_reset(&next.replay);

    derive_session_keys(s->psk, s->hs_ss1, s->hs_ss2, ss3, ss4,
                        s->hs_ephem_pub, ephem_s,
                        s->hs_client_sid, server_sid, k_resp,
                        next.tx_key, next.rx_key,
                        next.tx_hdr_key, next.rx_hdr_key);

    if (agreed_mtu >= 576 && agreed_mtu <= SABLE_MAX_MTU) {
        s->mtu = agreed_mtu;
    }
    promote_keyslot(s, &next);

    /* Forward secrecy: erase all handshake ephemerals and shared secrets */
    s->hs_pending = 0;
    sable_secure_zero(s->hs_ephem_priv, sizeof(s->hs_ephem_priv));
    sable_secure_zero(s->hs_ss1, sizeof(s->hs_ss1));
    sable_secure_zero(s->hs_ss2, sizeof(s->hs_ss2));
    sable_secure_zero(ikm, sizeof(ikm));
    sable_secure_zero(prk, sizeof(prk));
    sable_secure_zero(ss3, sizeof(ss3));
    sable_secure_zero(ss4, sizeof(ss4));
    sable_secure_zero(k_resp, sizeof(k_resp));
    sable_secure_zero(&next, sizeof(next));
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Zero-copy / in-place DATA framing                                         */
/* ------------------------------------------------------------------------- */

int sable_encrypt_frame_inplace(sable_session_t *s,
                                uint8_t *buf, size_t buf_cap,
                                size_t ip_len, uint8_t ftype,
                                uint64_t now_ms, int wrap_tls_record,
                                size_t *out_off, size_t *out_len) {
    sable_keyslot_t *ks = &s->cur;
    if (!ks->valid) return -1;
    if (ks->tx_ctr >= SABLE_REJECT_AFTER_PKTS) return -1;
    if (now_ms >= ks->created_ms &&
        (now_ms - ks->created_ms) >= (uint64_t)SABLE_REJECT_AFTER_SEC * 1000ULL) {
        return -1;
    }

    size_t pad_len = 0;
    if (s->pad_small > 0 && ip_len < 128) {
        uint8_t r;
        if (sable_random_bytes(&r, 1) == 0) {
            pad_len = r % ((size_t)s->pad_small + 1);
        }
    }

    size_t pt_len = SABLE_DATA_INNER_LEN + ip_len + pad_len;
    size_t frame_len = SABLE_DATA_HDR_LEN + pt_len + SABLE_TAG_LEN;
    size_t prefix_len = SABLE_DATA_HDR_LEN + (wrap_tls_record ? SABLE_TLS_REC_HDR_LEN : 0);

    if (SABLE_HEADROOM < prefix_len + SABLE_DATA_INNER_LEN) return -1;
    if (SABLE_HEADROOM + ip_len + pad_len + SABLE_TAG_LEN > buf_cap) return -1;

    uint8_t *pt = buf + SABLE_HEADROOM - SABLE_DATA_INNER_LEN;
    pt[0] = ftype;
    pt[1] = (uint8_t)pad_len;
    if (pad_len > 0) {
        /* Cheap deterministic-free padding (or zeroes — encrypted by ChaCha20 anyway!) */
        memset(pt + SABLE_DATA_INNER_LEN + ip_len, 0, pad_len);
    }

    uint64_t seq = ks->tx_ctr++;
    uint8_t nonce[12];
    memset(nonce, 0, 4);
    sable_store64_be(nonce + 4, seq);

    uint8_t aad[12];
    sable_store32_be(aad + 0, ks->remote_sid);
    sable_store64_be(aad + 4, seq);

    uint8_t *tag = pt + pt_len;
    sable_aead_encrypt(pt, tag, pt, pt_len, aad, sizeof(aad), ks->tx_key, nonce);

    uint32_t mask = compute_ctr_mask(ks->tx_hdr_key, tag);
    uint8_t *hdr = pt - SABLE_DATA_HDR_LEN;
    sable_store32_be(hdr + 0, ks->remote_sid);
    sable_store32_be(hdr + 4, (uint32_t)(seq & 0xffffffffu) ^ mask);

    if (wrap_tls_record) {
        uint8_t *tls = hdr - SABLE_TLS_REC_HDR_LEN;
        tls[0] = 0x17; /* Application Data */
        tls[1] = 0x03;
        tls[2] = 0x03; /* TLS 1.2 legacy record version (RFC 8446) */
        sable_store16_be(tls + 3, (uint16_t)frame_len);
        *out_off = (size_t)(tls - buf);
        *out_len = frame_len + SABLE_TLS_REC_HDR_LEN;
    } else {
        *out_off = (size_t)(hdr - buf);
        *out_len = frame_len;
    }
    return 0;
}

static int decrypt_with_slot(sable_keyslot_t *ks,
                             uint8_t *frame, size_t frame_len,
                             uint64_t now_ms,
                             uint8_t *out_ftype,
                             size_t *out_ip_off, size_t *out_ip_len) {
    if (!ks->valid) return -1;
    if (now_ms >= ks->created_ms &&
        (now_ms - ks->created_ms) >= (uint64_t)SABLE_REJECT_AFTER_SEC * 1000ULL) {
        return -1;
    }

    uint32_t dst_sid = sable_load32_be(frame + 0);
    if (dst_sid != ks->local_sid) return -1;

    size_t ct_len = frame_len - SABLE_DATA_HDR_LEN - SABLE_TAG_LEN;
    uint8_t *ct  = frame + SABLE_DATA_HDR_LEN;
    uint8_t *tag = ct + ct_len;

    uint32_t mask = compute_ctr_mask(ks->rx_hdr_key, tag);
    uint64_t seq  = (uint64_t)(sable_load32_be(frame + 4) ^ mask);
    if (seq >= SABLE_REJECT_AFTER_PKTS) return -1;

    /* Pre-check replay window BEFORE AEAD decryption (read-only!) */
    if (sable_replay_check(&ks->replay, seq) != 0) return -1;

    uint8_t nonce[12];
    memset(nonce, 0, 4);
    sable_store64_be(nonce + 4, seq);

    uint8_t aad[12];
    sable_store32_be(aad + 0, dst_sid);
    sable_store64_be(aad + 4, seq);

    if (sable_aead_decrypt(ct, ct, ct_len, tag, aad, sizeof(aad), ks->rx_key, nonce) != 0) {
        return -1;
    }

    uint8_t ftype   = ct[0];
    uint8_t pad_len = ct[1];
    if ((size_t)pad_len + SABLE_DATA_INNER_LEN > ct_len) return -1;

    /* Commit sequence number to replay window ONLY after full authentication */
    sable_replay_accept(&ks->replay, seq);

    *out_ftype  = ftype;
    *out_ip_off = SABLE_DATA_HDR_LEN + SABLE_DATA_INNER_LEN;
    *out_ip_len = ct_len - SABLE_DATA_INNER_LEN - pad_len;
    return 0;
}

int sable_decrypt_frame_inplace(sable_session_t *s,
                                uint8_t *frame, size_t frame_len,
                                uint64_t now_ms,
                                uint8_t *out_ftype,
                                size_t *out_ip_off, size_t *out_ip_len) {
    if (frame_len < SABLE_DATA_OVERHEAD) return -1;
    if (decrypt_with_slot(&s->cur, frame, frame_len, now_ms,
                          out_ftype, out_ip_off, out_ip_len) == 0) {
        return 0;
    }
    if (decrypt_with_slot(&s->prev, frame, frame_len, now_ms,
                          out_ftype, out_ip_off, out_ip_len) == 0) {
        return 0;
    }
    return -1;
}

/* ------------------------------------------------------------------------- */
/* TCP-443 TLS 1.3 Camouflage Envelope (ClientHello / ServerHello)           */
/* ------------------------------------------------------------------------- */

int sable_tls_wrap_client_hello(const uint8_t *raw_init, size_t raw_init_len,
                                const char *decoy_sni,
                                uint8_t *out, size_t out_cap) {
    if (raw_init_len < SABLE_INIT_MIN_LEN || raw_init_len > SABLE_INIT_MAX_LEN) return -1;
    if (decoy_sni == NULL || decoy_sni[0] == '\0') decoy_sni = "www.cloudflare.com";
    size_t sni_len = strlen(decoy_sni);
    if (sni_len > 200) return -1;

    /*
     * Layout of raw_init:
     *   [0..3]   salt          -> ClientHello.random[0..3]
     *   [4..19]  probe_tag     -> ClientHello.random[4..19]
     *   [20..51] masked_ephem  -> ClientHello.session_id[0..31]
     *   [52..]   enc_body+tag+pad -> final PSK identity
     */
    size_t tail_len = raw_init_len - 52;
    uint8_t rnd12[12], fake_ks[32];
    if (sable_random_bytes(rnd12, sizeof(rnd12)) != 0) return -1;
    if (sable_random_bytes(fake_ks, sizeof(fake_ks)) != 0) return -1;

    /* Standard TLS 1.3 + 1.2 cipher suites (9 suites = 18 bytes) */
    static const uint8_t ciphers[] = {
        0x13, 0x01, /* TLS_AES_128_GCM_SHA256 */
        0x13, 0x02, /* TLS_AES_256_GCM_SHA384 */
        0x13, 0x03, /* TLS_CHACHA20_POLY1305_SHA256 */
        0xc0, 0x2b, /* ECDHE_ECDSA_WITH_AES_128_GCM_SHA256 */
        0xc0, 0x2f, /* ECDHE_RSA_WITH_AES_128_GCM_SHA256 */
        0xcc, 0xa9, /* ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256 */
        0xcc, 0xa8, /* ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256 */
        0xc0, 0x2c,
        0xc0, 0x30
    };

    /* Compute realistic iOS Safari / Chrome TLS 1.3 extension lengths */
    static const uint8_t ext_ems[] = { 0x00, 0x17, 0x00, 0x00 }; /* extended_master_secret */
    static const uint8_t ext_reneg[] = { 0xff, 0x01, 0x00, 0x01, 0x00 }; /* renegotiation_info */
    static const uint8_t ext_ecpf[] = { 0x00, 0x0b, 0x00, 0x02, 0x01, 0x00 }; /* ec_point_formats */
    static const uint8_t ext_ticket[] = { 0x00, 0x23, 0x00, 0x00 }; /* session_ticket */
    static const uint8_t ext_status[] = { 0x00, 0x05, 0x00, 0x05, 0x01, 0x00, 0x00, 0x00, 0x00 }; /* status_request */
    static const uint8_t ext_sigalgs[] = {
        0x00, 0x0d, 0x00, 0x12, 0x00, 0x10,
        0x04, 0x03, /* ecdsa_secp256r1_sha256 */
        0x08, 0x04, /* rsa_pss_rsae_sha256 */
        0x04, 0x01, /* rsa_pkcs1_sha256 */
        0x05, 0x03, /* ecdsa_secp384r1_sha384 */
        0x08, 0x05, /* rsa_pss_rsae_sha384 */
        0x05, 0x01, /* rsa_pkcs1_sha384 */
        0x08, 0x06, /* rsa_pss_rsae_sha512 */
        0x06, 0x01  /* rsa_pkcs1_sha512 */
    };
    static const uint8_t ext_psk_modes[] = { 0x00, 0x2d, 0x00, 0x02, 0x01, 0x01 }; /* psk_dhe_ke */
    static const uint8_t alpn[] = {
        0x00, 0x10, 0x00, 0x0e, 0x00, 0x0c,
        0x02, 'h', '2',
        0x08, 'h', 't', 't', 'p', '/', '1', '.', '1'
    };

    /* GREASE values are independent of the transmitted random. */
    uint8_t entropy[56];
    if (sable_random_bytes(entropy, sizeof entropy)) return -1;
    uint16_t grease[4];
    for (int i = 0; i < 4; i++)
        grease[i] = (uint16_t)(((entropy[i] & 0xf0) | 10) * 257);

    size_t exts_total = 4 + 9 + sni_len + sizeof(ext_ems) + sizeof(ext_reneg) +
                        14 + sizeof(ext_ecpf) + sizeof(ext_ticket) + sizeof(alpn) +
                        sizeof(ext_status) + sizeof(ext_sigalgs) + 11 +
                        sizeof(ext_psk_modes) + 42 + 47 + tail_len;
    size_t base = 9 + 2 + 32 + 1 + 32 + 2 + 2 + sizeof(ciphers) + 2 + 2 + exts_total;
    size_t padding = base <= 513 ? 517 - base : 0;
    exts_total += padding;
    size_t total = base + padding;
    size_t rec_len = total - 5, hs_body_len = rec_len - 4;
    if (total > out_cap || total > 1024) return -1;

    uint8_t *p = out;
    /* TLS Record Header: Handshake (0x16), Legacy TLS 1.0 (0x03 0x01) */
    *p++ = 0x16; *p++ = 0x03; *p++ = 0x01;
    sable_store16_be(p, (uint16_t)rec_len); p += 2;

    /* Handshake Header: ClientHello (0x01) */
    *p++ = 0x01;
    *p++ = (uint8_t)((hs_body_len >> 16) & 0xff);
    *p++ = (uint8_t)((hs_body_len >> 8) & 0xff);
    *p++ = (uint8_t)(hs_body_len & 0xff);

    /* Client Version: TLS 1.2 (0x03 0x03) */
    *p++ = 0x03; *p++ = 0x03;

    /* Random (32 bytes): salt[4] || probe_tag[16] || rnd12[12] */
    memcpy(p, raw_init, 20); p += 20;
    memcpy(p, rnd12, 12);    p += 12;

    /* Legacy Session ID (32 bytes): masked_ephem[32] */
    *p++ = 32;
    memcpy(p, raw_init + 20, 32); p += 32;

    /* Cipher Suites */
    sable_store16_be(p, (uint16_t)(2 + sizeof(ciphers))); p += 2;
    sable_store16_be(p, grease[0]); p += 2;
    memcpy(p, ciphers, sizeof(ciphers)); p += sizeof(ciphers);

    /* Compression Methods: 1 byte null */
    *p++ = 0x01; *p++ = 0x00;

    /* Extensions total length */
    sable_store16_be(p, (uint16_t)exts_total); p += 2;

    sable_store16_be(p, grease[1]); p += 2;
    sable_store16_be(p, 0); p += 2;
    uint8_t *extensions = p;
    /* Extension 0x0000: server_name (SNI) */
    sable_store16_be(p, 0x0000); p += 2;
    sable_store16_be(p, (uint16_t)(sni_len + 5)); p += 2;
    sable_store16_be(p, (uint16_t)(sni_len + 3)); p += 2;
    *p++ = 0x00; /* host_name */
    sable_store16_be(p, (uint16_t)sni_len); p += 2;
    memcpy(p, decoy_sni, sni_len); p += sni_len;

    memcpy(p, ext_ems, sizeof(ext_ems)); p += sizeof(ext_ems);
    memcpy(p, ext_reneg, sizeof(ext_reneg)); p += sizeof(ext_reneg);

    /* Extension 0x000a: supported_groups */
    sable_store16_be(p, 0x000a); p += 2;
    sable_store16_be(p, 10); p += 2;
    sable_store16_be(p, 8); p += 2;
    sable_store16_be(p, grease[2]); p += 2;
    sable_store16_be(p, 0x001d); p += 2; /* x25519 */
    sable_store16_be(p, 0x0017); p += 2; /* secp256r1 */
    sable_store16_be(p, 0x0018); p += 2; /* secp384r1 */

    memcpy(p, ext_ecpf, sizeof(ext_ecpf)); p += sizeof(ext_ecpf);
    memcpy(p, ext_ticket, sizeof(ext_ticket)); p += sizeof(ext_ticket);
    memcpy(p, alpn, sizeof(alpn)); p += sizeof(alpn);
    memcpy(p, ext_status, sizeof(ext_status)); p += sizeof(ext_status);
    memcpy(p, ext_sigalgs, sizeof(ext_sigalgs)); p += sizeof(ext_sigalgs);

    /* Extension 0x002b: supported_versions (TLS 1.3 + 1.2) */
    sable_store16_be(p, 0x002b); p += 2;
    sable_store16_be(p, 7); p += 2;
    *p++ = 6;
    sable_store16_be(p, grease[3]); p += 2; *p++ = 0x03; *p++ = 0x04; *p++ = 0x03; *p++ = 0x03;

    memcpy(p, ext_psk_modes, sizeof(ext_psk_modes)); p += sizeof(ext_psk_modes);

    /* Extension 0x0033: key_share (x25519) */
    sable_store16_be(p, 0x0033); p += 2;
    sable_store16_be(p, 38); p += 2;
    sable_store16_be(p, 36); p += 2;
    sable_store16_be(p, 0x001d); p += 2;
    sable_store16_be(p, 32); p += 2;
    memcpy(p, fake_ks, 32); p += 32;

    /* Shuffle complete extensions, keeping GREASE first and PSK last. */
    uint8_t copy[1024];
    size_t n = (size_t)(p - extensions), offsets[16], count = 0;
    memcpy(copy, extensions, n);
    for (size_t i = 0; i < n; i += 4 + sable_load16_be(copy + i + 2)) {
        if (count == 16) return -1;
        offsets[count++] = i;
    }
    p = extensions;
    while (count) {
        size_t j = entropy[3 + count] % count;
        uint8_t *ext = copy + offsets[j];
        size_t len = 4 + sable_load16_be(ext + 2);
        memcpy(p, ext, len); p += len;
        offsets[j] = offsets[--count];
    }
    if (padding) {
        sable_store16_be(p, 0x15); p += 2;
        sable_store16_be(p, (uint16_t)(padding - 4)); p += 2;
        memset(p, 0, padding - 4); p += padding - 4;
    }
    sable_store16_be(p, 0x29); p += 2;
    sable_store16_be(p, (uint16_t)(43 + tail_len)); p += 2;
    sable_store16_be(p, (uint16_t)(6 + tail_len)); p += 2;
    sable_store16_be(p, (uint16_t)tail_len); p += 2;
    memcpy(p, raw_init + 52, tail_len); p += tail_len;
    memcpy(p, entropy + 20, 4); p += 4;
    sable_store16_be(p, 33); p += 2;
    *p++ = 32;
    memcpy(p, entropy + 24, 32); p += 32;
    if (p != out + total) return -1;
    return (int)(p - out);
}

int sable_tls_inspect_client_hello(const uint8_t psk[32],
                                   const uint8_t *tcp_buf, size_t tcp_len,
                                   uint8_t *raw_init_out, size_t raw_init_cap,
                                   size_t *raw_init_len, size_t *consumed_len) {
    if (tcp_len < 5) return SABLE_TCP_NEED_MORE;
    /* Must start with TLS Handshake record (0x16 0x03 0x01..0x03) */
    if (tcp_buf[0] != 0x16 || tcp_buf[1] != 0x03 || tcp_buf[2] > 0x04) {
        return SABLE_TCP_DECOY;
    }
    uint16_t rec_len = sable_load16_be(tcp_buf + 3);
    if (rec_len < 44 || rec_len > 4096) return SABLE_TCP_DECOY;
    if (tcp_len < (size_t)5 + rec_len) return SABLE_TCP_NEED_MORE;

    const uint8_t *hs = tcp_buf + 5;
    if (hs[0] != 0x01) return SABLE_TCP_DECOY; /* Not ClientHello */

    size_t off = 4 + 2; /* hs_hdr(4) + legacy_ver(2) */
    if (off + 32 + 1 > rec_len) return SABLE_TCP_DECOY;
    const uint8_t *random32 = hs + off;
    off += 32;

    uint8_t sid_len = hs[off++];
    if (sid_len != 32 || off + 32 + 2 > rec_len) return SABLE_TCP_DECOY;
    const uint8_t *sid32 = hs + off;
    off += 32;

    /* Skip cipher suites */
    uint16_t cs_len = sable_load16_be(hs + off);
    off += 2;
    if (off + cs_len + 1 > rec_len) return SABLE_TCP_DECOY;
    off += cs_len;

    /* Skip compression methods */
    uint8_t cm_len = hs[off++];
    if (off + cm_len + 2 > rec_len) return SABLE_TCP_DECOY;
    off += cm_len;

    /* Walk extensions looking for the final ticket */
    uint16_t exts_len = sable_load16_be(hs + off);
    off += 2;
    if (off + exts_len != rec_len) return SABLE_TCP_DECOY;
    size_t exts_end = off + exts_len;

    const uint8_t *tail = NULL;
    size_t tail_len = 0;
    while (off + 4 <= exts_end) {
        uint16_t etype = sable_load16_be(hs + off);
        uint16_t elen  = sable_load16_be(hs + off + 2);
        off += 4;
        if (off + elen > exts_end) return SABLE_TCP_DECOY;
        if (etype == 0x0015) {
            for (size_t i = 0; i < elen; i++)
                if (hs[off+i]) return SABLE_TCP_DECOY;
        } else if (etype == 0x29) {
            if (elen < 43 || off + elen != exts_end) return SABLE_TCP_DECOY;
            tail_len = elen - 43;
            tail = hs + off + 4;
            if (sable_load16_be(hs + off) != tail_len + 6 ||
                sable_load16_be(hs + off + 2) != tail_len ||
                sable_load16_be(tail + tail_len + 4) != 33 ||
                tail[tail_len + 6] != 32) return SABLE_TCP_DECOY;
        }
        off += elen;
    }

    if (tail == NULL || 52 + tail_len < SABLE_INIT_MIN_LEN ||
        52 + tail_len > SABLE_INIT_MAX_LEN || 52 + tail_len > raw_init_cap) {
        return SABLE_TCP_DECOY;
    }

    /* Reconstruct raw INIT and check probe_tag in O(1) */
    memcpy(raw_init_out +  0, random32, 20);
    memcpy(raw_init_out + 20, sid32, 32);
    memcpy(raw_init_out + 52, tail, tail_len);
    size_t total = 52 + tail_len;

    if (sable_server_check_init_probe(psk, raw_init_out, total) != 0) {
        return SABLE_TCP_DECOY;
    }

    *raw_init_len = total;
    *consumed_len = (size_t)5 + rec_len;
    return SABLE_TCP_IS_SABLE;
}

/* RESP salt is random and covered by the probe tag. It selects the
 * complete size of the following record, including its five-byte header. */
static size_t flight_size(const uint8_t *resp) {
    return 1800 + sable_load16_be(resp) % 2001;
}

int sable_tls_wrap_server_hello(const uint8_t *raw_resp, size_t raw_resp_len,
                                const uint8_t echo_sid[32],
                                uint8_t *out, size_t out_cap) {
    /*
     * Emit RFC 8446 middlebox-compatible sequence:
     *   1. TLS ServerHello (0x16 0x03 0x03) with random32 + echoed session_id + x25519 key_share
     *   2. ChangeCipherSpec (14 03 03 00 01 01)
     *   3. ApplicationData (17 03 03 <len>) carrying raw_resp
     */
    uint8_t rnd[64];
    if (sable_random_bytes(rnd, sizeof(rnd)) != 0) return -1;

    /* Minimal valid TLS 1.3 ServerHello body = 2+32+1+32+2+1+2 + (6+40) = 118 bytes */
    size_t ext_len = 6 + 40;
    size_t sh_body = 2 + 32 + 1 + 32 + 2 + 1 + 2 + ext_len;
    size_t sh_rec  = 4 + sh_body;
    if (raw_resp_len < SABLE_RESP_MIN_LEN || raw_resp_len > SABLE_RESP_MAX_LEN) return -1;
    size_t extra = flight_size(raw_resp);
    size_t total   = (5 + sh_rec) + 6 + (5 + raw_resp_len) + extra;
    if (total > out_cap) return -1;

    uint8_t *p = out;
    /* Record 1: ServerHello */
    *p++ = 0x16; *p++ = 0x03; *p++ = 0x03;
    sable_store16_be(p, (uint16_t)sh_rec); p += 2;
    *p++ = 0x02; /* ServerHello */
    *p++ = 0x00;
    sable_store16_be(p, (uint16_t)sh_body); p += 2;
    *p++ = 0x03; *p++ = 0x03;
    memcpy(p, rnd, 32); p += 32;
    *p++ = 32;
    if (echo_sid != NULL) {
        memcpy(p, echo_sid, 32);
    } else {
        memcpy(p, rnd + 32, 32);
    }
    p += 32;
    *p++ = 0x13; *p++ = 0x01; /* TLS_AES_128_GCM_SHA256 */
    *p++ = 0x00;              /* compression */
    sable_store16_be(p, (uint16_t)ext_len); p += 2;
    /* supported_versions: TLS 1.3 */
    sable_store16_be(p, 0x002b); p += 2;
    sable_store16_be(p, 2); p += 2;
    *p++ = 0x03; *p++ = 0x04;
    /* key_share: x25519 (32B) */
    sable_store16_be(p, 0x0033); p += 2;
    sable_store16_be(p, 36); p += 2;
    sable_store16_be(p, 0x001d); p += 2;
    sable_store16_be(p, 32); p += 2;
    if (sable_random_bytes(p, 32) != 0) return -1;
    p += 32;

    /* Record 2: ChangeCipherSpec */
    static const uint8_t ccs[6] = { 0x14, 0x03, 0x03, 0x00, 0x01, 0x01 };
    memcpy(p, ccs, 6); p += 6;

    /* Record 3: ApplicationData carrying SABLE RESP */
    *p++ = 0x17; *p++ = 0x03; *p++ = 0x03;
    sable_store16_be(p, (uint16_t)raw_resp_len); p += 2;
    memcpy(p, raw_resp, raw_resp_len); p += raw_resp_len;
    *p++ = 0x17; *p++ = 3; *p++ = 3;
    sable_store16_be(p, (uint16_t)(extra - 5)); p += 2;
    if (sable_random_bytes(p, extra - 5)) return -1;
    p += extra - 5;

    return (int)(p - out);
}

int sable_tls_unwrap_server_hello(const uint8_t *tcp_buf, size_t tcp_len,
                                  uint8_t *raw_resp_out, size_t raw_resp_cap,
                                  size_t *raw_resp_len, size_t *consumed_len) {
    size_t off = 0;
    while (off + 5 <= tcp_len) {
        uint8_t rtype = tcp_buf[off];
        if (tcp_buf[off + 1] != 0x03) return -1;
        uint16_t rlen = sable_load16_be(tcp_buf + off + 3);
        if (rlen > 4096) return -1;
        if (off + 5 + rlen > tcp_len) return SABLE_TCP_NEED_MORE;

        if (rtype == 0x16 || rtype == 0x14) {
            /* Skip ServerHello & ChangeCipherSpec camouflage records */
            off += 5 + rlen;
            continue;
        }
        if (rtype == 0x17) {
            if (rlen < SABLE_RESP_MIN_LEN || rlen > SABLE_RESP_MAX_LEN || rlen > raw_resp_cap) return -1;
            size_t end = off + 5 + rlen, extra = flight_size(tcp_buf + off + 5);
            if (end + 5 > tcp_len) return SABLE_TCP_NEED_MORE;
            if (memcmp(tcp_buf + end, "\x17\x03\x03", 3) ||
                sable_load16_be(tcp_buf + end + 3) != extra - 5) return -1;
            if (end + extra > tcp_len) return SABLE_TCP_NEED_MORE;
            memcpy(raw_resp_out, tcp_buf + off + 5, rlen);
            *raw_resp_len = rlen;
            *consumed_len = end + extra;
            return SABLE_TCP_IS_SABLE;
        }
        return -1;
    }
    return SABLE_TCP_NEED_MORE;
}
