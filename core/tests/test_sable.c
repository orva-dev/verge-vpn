#define _POSIX_C_SOURCE 200809L

#include "sable_crypto.h"
#include "sable_proto.h"
#include "sable_cfg.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static void hex_to_bytes(uint8_t *out, size_t n, const char *hex) {
    assert(sable_hex_decode(out, n, hex) == 0);
}

static void test_blake2s_rfc7693(void) {
    /* RFC 7693 Appendix A: BLAKE2s-256("abc") */
    uint8_t digest[32], expected[32];
    sable_blake2s(digest, 32, NULL, 0, (const uint8_t *)"abc", 3);
    hex_to_bytes(expected, 32,
                 "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982");
    assert(memcmp(digest, expected, 32) == 0);

    /* Empty input BLAKE2s-256("") */
    sable_blake2s(digest, 32, NULL, 0, NULL, 0);
    hex_to_bytes(expected, 32,
                 "69217a3079908094e11121d042354a7c1f55b6482ca1a51e1b250dfd1ed0eef9");
    assert(memcmp(digest, expected, 32) == 0);
    printf("[PASS] RFC 7693 BLAKE2s-256 test vectors\n");
}

static void test_aead_rfc8439(void) {
    /* RFC 8439 Section 2.8.2 "Sunscreen" vector */
    uint8_t key[32], nonce[12], aad[12];
    hex_to_bytes(key, 32,
        "808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f");
    hex_to_bytes(nonce, 12, "070000004041424344454647");
    hex_to_bytes(aad, 12,   "50515253c0c1c2c3c4c5c6c7");

    const char *pt_str =
        "Ladies and Gentlemen of the class of '99: "
        "If I could offer you only one tip for the future, sunscreen would be it.";
    size_t len = strlen(pt_str);
    assert(len == 114);

    uint8_t buf[128], tag[16], exp_ct[114], exp_tag[16];
    memcpy(buf, pt_str, len);

    hex_to_bytes(exp_ct, 114,
        "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6"
        "3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36"
        "92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc"
        "3ff4def08e4b7a9de576d26586cec64b6116");
    hex_to_bytes(exp_tag, 16, "1ae10b594f09e26a7e902ecbd0600691");

    /* In-place encryption */
    sable_aead_encrypt(buf, tag, buf, len, aad, sizeof(aad), key, nonce);
    assert(memcmp(buf, exp_ct, len) == 0);
    assert(memcmp(tag, exp_tag, 16) == 0);

    /* Tamper check must fail without modifying buffer */
    tag[0] ^= 0x01;
    assert(sable_aead_decrypt(buf, buf, len, tag, aad, sizeof(aad), key, nonce) == -1);
    assert(memcmp(buf, exp_ct, len) == 0);
    tag[0] ^= 0x01;

    /* Valid in-place decryption */
    assert(sable_aead_decrypt(buf, buf, len, tag, aad, sizeof(aad), key, nonce) == 0);
    assert(memcmp(buf, pt_str, len) == 0);
    printf("[PASS] RFC 8439 ChaCha20-Poly1305 AEAD test vector (in-place + tamper)\n");
}

static void test_x25519_rfc7748(void) {
    /* RFC 7748 Section 6.1 Alice & Bob ECDH */
    uint8_t a_priv[32], a_pub[32], exp_a_pub[32];
    uint8_t b_priv[32], b_pub[32], exp_b_pub[32];
    uint8_t ss_a[32], ss_b[32], exp_ss[32];

    hex_to_bytes(a_priv, 32, "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
    hex_to_bytes(exp_a_pub, 32, "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");
    hex_to_bytes(b_priv, 32, "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb");
    hex_to_bytes(exp_b_pub, 32, "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f");
    hex_to_bytes(exp_ss, 32, "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");

    sable_x25519_pubkey(a_pub, a_priv);
    sable_x25519_pubkey(b_pub, b_priv);
    assert(memcmp(a_pub, exp_a_pub, 32) == 0);
    assert(memcmp(b_pub, exp_b_pub, 32) == 0);

    assert(sable_x25519(ss_a, a_priv, b_pub) == 0);
    assert(sable_x25519(ss_b, b_priv, a_pub) == 0);
    assert(memcmp(ss_a, exp_ss, 32) == 0);
    assert(memcmp(ss_b, exp_ss, 32) == 0);

    /* RFC 7748 Section 5.2: 1000 iterations from u = 9 */
    uint8_t k[32] = {9}, u[32] = {9}, tmp[32], exp_1000[32];
    hex_to_bytes(exp_1000, 32, "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51");
    for (int i = 0; i < 1000; i++) {
        assert(sable_x25519(tmp, k, u) == 0);
        memcpy(u, k, 32);
        memcpy(k, tmp, 32);
    }
    assert(memcmp(k, exp_1000, 32) == 0);

    /* Low-order point (all zeroes) must be rejected */
    uint8_t zero[32] = {0};
    assert(sable_x25519(tmp, a_priv, zero) == -1);
    printf("[PASS] RFC 7748 X25519 test vectors (Section 6.1 + 1000 iter + low-order reject)\n");
}

static sable_session_t *single_peer_lookup(const uint8_t pub[32], void *ctx) {
    sable_session_t *s = (sable_session_t *)ctx;
    if (sable_ct_memcmp(s->peer_static_pub, pub, 32) == 0) return s;
    return NULL;
}

static void test_sable_protocol_e2e(void) {
    uint8_t psk[32], c_priv[32], c_pub[32], s_priv[32], s_pub[32];
    assert(sable_random_bytes(psk, 32) == 0);
    assert(sable_random_bytes(c_priv, 32) == 0);
    assert(sable_random_bytes(s_priv, 32) == 0);
    sable_x25519_pubkey(c_pub, c_priv);
    sable_x25519_pubkey(s_pub, s_priv);

    sable_session_t cli, srv;
    sable_session_init(&cli, psk, c_priv, s_pub, 1380, SABLE_OBFS_QUIC_HINT, 16);
    sable_session_init(&srv, psk, s_priv, c_pub, 1380, SABLE_OBFS_QUIC_HINT, 16);

    /* 1. UDP 1-RTT Handshake */
    uint8_t init_pkt[SABLE_INIT_MAX_LEN], resp_pkt[SABLE_RESP_MAX_LEN];
    int init_len = sable_client_build_init(&cli, init_pkt, sizeof(init_pkt), 10000, 0);
    assert(init_len >= SABLE_INIT_MIN_LEN && init_len <= SABLE_INIT_MAX_LEN);
    assert((init_pkt[0] & 0xc0) == 0x40); /* QUIC-hint prefix check */

    /* Corrupted probe_tag must fail O(1) check */
    init_pkt[10] ^= 0xff;
    assert(sable_server_check_init_probe(psk, init_pkt, (size_t)init_len) == -1);
    init_pkt[10] ^= 0xff;

    sable_session_t *matched = NULL;
    int resp_len = sable_server_handle_init(psk, s_priv, s_pub,
                                            init_pkt, (size_t)init_len, 10010,
                                            single_peer_lookup, &srv, &matched,
                                            resp_pkt, sizeof(resp_pkt));
    assert(resp_len >= SABLE_RESP_MIN_LEN && matched == &srv);

    /* Replay of the same INIT packet must be rejected by monotonic timestamp */
    assert(sable_server_handle_init(psk, s_priv, s_pub,
                                    init_pkt, (size_t)init_len, 10020,
                                    single_peer_lookup, &srv, &matched,
                                    resp_pkt, sizeof(resp_pkt)) == -1);

    assert(sable_client_handle_resp(&cli, resp_pkt, (size_t)resp_len, 10025) == 0);
    assert(cli.cur.valid && srv.cur.valid);
    assert(cli.cur.remote_sid == srv.cur.local_sid);
    assert(srv.cur.remote_sid == cli.cur.local_sid);
    printf("[PASS] SABLE UDP 1-RTT handshake + INIT anti-replay (init=%dB, resp=%dB)\n",
           init_len, resp_len);

    /* 2. In-place DATA transfer + Replay Window + Forge Resistance */
    uint8_t wire[SABLE_BUF_SIZE];
    uint8_t saved_pkt[SABLE_BUF_SIZE];
    size_t  saved_len = 0;

    for (int i = 0; i < 400; i++) {
        size_t ip_len = (size_t)(40 + (i % 1300));
        for (size_t j = 0; j < ip_len; j++) {
            wire[SABLE_HEADROOM + j] = (uint8_t)((i + j) & 0xff);
        }
        size_t off = 0, flen = 0;
        assert(sable_encrypt_frame_inplace(&cli, wire, sizeof(wire), ip_len,
                                           SABLE_FTYPE_DATA, 10100 + (uint64_t)i, 0,
                                           &off, &flen) == 0);
        if (i == 100) {
            memcpy(saved_pkt, wire + off, flen);
            saved_len = flen;
        }
        /* Verify forged packet with bogus high counter does NOT poison replay window */
        if (i == 150) {
            uint8_t forged[SABLE_BUF_SIZE];
            memcpy(forged, wire + off, flen);
            forged[5] ^= 0x77; /* Flip masked counter bits -> invalid AEAD */
            uint8_t ft; size_t io, il;
            assert(sable_decrypt_frame_inplace(&srv, forged, flen, 10500, &ft, &io, &il) == -1);
        }

        uint8_t ftype = 0;
        size_t ip_off = 0, dec_len = 0;
        assert(sable_decrypt_frame_inplace(&srv, wire + off, flen, 10100 + (uint64_t)i,
                                           &ftype, &ip_off, &dec_len) == 0);
        assert(ftype == SABLE_FTYPE_DATA && dec_len == ip_len);
        for (size_t j = 0; j < ip_len; j++) {
            assert(wire[off + ip_off + j] == (uint8_t)((i + j) & 0xff));
        }
    }

    /* Replayed packet #100 (now >256 packets behind #399) must be rejected */
    {
        uint8_t ftype = 0; size_t io = 0, il = 0;
        assert(sable_decrypt_frame_inplace(&srv, saved_pkt, saved_len, 11000,
                                           &ftype, &io, &il) == -1);
    }
    printf("[PASS] In-place AEAD (400 pkts) + 256-pkt replay window + forge isolation\n");

    /* 3. Seamless Key Rotation (in-flight packet encrypted under old key still accepted via prev slot) */
    uint8_t inflight[SABLE_BUF_SIZE];
    memset(inflight + SABLE_HEADROOM, 0xAB, 64);
    size_t ioff = 0, ilen = 0;
    assert(sable_encrypt_frame_inplace(&cli, inflight, sizeof(inflight), 64,
                                       SABLE_FTYPE_DATA, 130000, 0, &ioff, &ilen) == 0);

    /* Rekey at t=131s */
    assert(sable_needs_rekey(&cli, 131000) == 1);
    init_len = sable_client_build_init(&cli, init_pkt, sizeof(init_pkt), 131000, SABLE_FLAG_REKEY);
    resp_len = sable_server_handle_init(psk, s_priv, s_pub, init_pkt, (size_t)init_len,
                                        131010, single_peer_lookup, &srv, &matched,
                                        resp_pkt, sizeof(resp_pkt));
    assert(resp_len > 0);
    assert(sable_client_handle_resp(&cli, resp_pkt, (size_t)resp_len, 131020) == 0);

    /* Deliver in-flight packet encrypted with previous keyslot -> must succeed via srv.prev! */
    uint8_t ft = 0; size_t po = 0, pl = 0;
    assert(sable_decrypt_frame_inplace(&srv, inflight + ioff, ilen, 131050, &ft, &po, &pl) == 0);
    assert(pl == 64 && inflight[ioff + po] == 0xAB);

    /* After REJECT_AFTER_SEC (180s) old keyslot must expire */
    assert(sable_decrypt_frame_inplace(&srv, inflight + ioff, ilen, 300000, &ft, &po, &pl) == -1);
    printf("[PASS] Seamless key rotation (prev slot in-flight accept + 180s hard expiry)\n");

    /* 4. TCP-443 TLS 1.3 Camouflage & Active Probing Decoy Detection */
    uint8_t ch_buf[1024], sh_buf[4608], extracted_init[SABLE_INIT_MAX_LEN], extracted_resp[SABLE_RESP_MAX_LEN];
    init_len = sable_client_build_init(&cli, init_pkt, sizeof(init_pkt), 200000, SABLE_FLAG_TCP);
    int ch_len = sable_tls_wrap_client_hello(init_pkt, (size_t)init_len, "cdn.example.org",
                                             ch_buf, sizeof(ch_buf));
    assert(ch_len >= 514);
    size_t ext = 78 + sable_load16_be(ch_buf + 76) + 4;
    int ticket = 0;
    while (ext + 4 <= (size_t)ch_len) {
        int id = sable_load16_be(ch_buf + ext);
        size_t n = sable_load16_be(ch_buf + ext + 2);
        ext += 4;
        assert(ext + n <= (size_t)ch_len);
        if (id == 21) for (size_t j = 0; j < n; j++) assert(!ch_buf[ext+j]);
        if (id == 41) { assert(ext + n == (size_t)ch_len); ticket++; }
        ext += n;
    }
    assert(ticket == 1);
    assert(ch_buf[0] == 0x16 && ch_buf[1] == 0x03 && ch_buf[2] == 0x01);

    size_t raw_len = 0, consumed = 0;
    assert(sable_tls_inspect_client_hello(psk, ch_buf, (size_t)ch_len,
                                          extracted_init, sizeof(extracted_init),
                                          &raw_len, &consumed) == SABLE_TCP_IS_SABLE);
    assert(raw_len == (size_t)init_len && consumed == (size_t)ch_len);

    resp_len = sable_server_handle_init(psk, s_priv, s_pub, extracted_init, raw_len, 200010,
                                        single_peer_lookup, &srv, &matched,
                                        resp_pkt, sizeof(resp_pkt));
    assert(resp_len > 0);
    int sh_len = sable_tls_wrap_server_hello(resp_pkt, (size_t)resp_len, extracted_init + 20,
                                             sh_buf, sizeof(sh_buf));
    assert(sh_len >= resp_len + 138 + 1800 && sh_len <= resp_len + 138 + 3800);
    assert(sh_buf[76] == 0x13 && sh_buf[77] == 1);
    assert(sable_tls_unwrap_server_hello(sh_buf, (size_t)sh_len - 1,
        extracted_resp, sizeof extracted_resp, &raw_len, &consumed) == SABLE_TCP_NEED_MORE);
    assert(sable_tls_unwrap_server_hello(sh_buf, (size_t)sh_len,
                                         extracted_resp, sizeof(extracted_resp),
                                         &raw_len, &consumed) == SABLE_TCP_IS_SABLE);
    assert(sable_client_handle_resp(&cli, extracted_resp, raw_len, 200020) == 0);

    /* Active Probe #1: plain HTTP GET -> must route to DECOY */
    const char *http_probe = "GET / HTTP/1.1\r\nHost: cdn.example.org\r\n\r\n";
    assert(sable_tls_inspect_client_hello(psk, (const uint8_t *)http_probe, strlen(http_probe),
                                          extracted_init, sizeof(extracted_init),
                                          &raw_len, &consumed) == SABLE_TCP_DECOY);

    /* Active Probe #2: valid TLS ClientHello with wrong PSK -> must route to DECOY */
    ch_buf[15] ^= 0x42; /* Corrupt probe_tag inside ClientHello.random */
    assert(sable_tls_inspect_client_hello(psk, ch_buf, (size_t)ch_len,
                                          extracted_init, sizeof(extracted_init),
                                          &raw_len, &consumed) == SABLE_TCP_DECOY);
    printf("[PASS] TCP-443 TLS 1.3 camouflage + active probing decoy routing (CH=%dB, SH=%dB)\n",
           ch_len, sh_len);

    /* 5. Quick local throughput benchmark (1380B packets) */
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    const int N = 20000;
    for (int i = 0; i < N; i++) {
        size_t off = 0, flen = 0;
        sable_encrypt_frame_inplace(&cli, wire, sizeof(wire), 1380,
                                    SABLE_FTYPE_DATA, 200100, 0, &off, &flen);
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double sec = (double)(t1.tv_sec - t0.tv_sec) + (double)(t1.tv_nsec - t0.tv_nsec) * 1e-9;
    double mbps = ((double)N * 1380.0 * 8.0) / (sec * 1e6);
    printf("[BENCH] Host in-place ChaCha20-Poly1305 + BLAKE2s mask (1380B): %.1f Mbps (%.2f us/pkt)\n",
           mbps, (sec * 1e6) / (double)N);

    sable_session_wipe(&cli);
    sable_session_wipe(&srv);
}

int main(void) {
    test_blake2s_rfc7693();
    test_aead_rfc8439();
    test_x25519_rfc7748();
    test_sable_protocol_e2e();
    printf("\nALL SABLE v1 TESTS PASSED.\n");
    return 0;
}
