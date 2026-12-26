#ifndef SABLE_CRYPTO_H
#define SABLE_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

/*
 * SABLE v1 Cryptographic Core
 * Pure C99, zero external dependencies, endian-safe (mips_24kc big-endian & x86_64/arm64 LE),
 * constant-time primitives:
 *   - BLAKE2s-256 (RFC 7693) — 32-bit native for MIPS 24Kc
 *   - HKDF-BLAKE2s (RFC 5869 over BLAKE2s-256)
 *   - ChaCha20 + Poly1305 AEAD (RFC 8439, 32-bit radix-2^26 Poly1305)
 *   - X25519 ECDH (RFC 7748, constant-time Montgomery ladder)
 */

#define SABLE_KEY_LEN   32
#define SABLE_HASH_LEN  32
#define SABLE_TAG_LEN   16
#define SABLE_NONCE_LEN 12

/* Endian- and alignment-safe load/store helpers (MIPS strict alignment safe) */
static inline uint16_t sable_load16_be(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline void sable_store16_be(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xff);
}

static inline uint32_t sable_load32_le(const uint8_t *p) {
    return ((uint32_t)p[0]) |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static inline void sable_store32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xff);
    p[1] = (uint8_t)((v >> 8) & 0xff);
    p[2] = (uint8_t)((v >> 16) & 0xff);
    p[3] = (uint8_t)((v >> 24) & 0xff);
}

static inline uint32_t sable_load32_be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           ((uint32_t)p[3]);
}

static inline void sable_store32_be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xff);
    p[1] = (uint8_t)((v >> 16) & 0xff);
    p[2] = (uint8_t)((v >> 8) & 0xff);
    p[3] = (uint8_t)(v & 0xff);
}

static inline uint64_t sable_load64_be(const uint8_t *p) {
    return ((uint64_t)sable_load32_be(p) << 32) | (uint64_t)sable_load32_be(p + 4);
}

static inline void sable_store64_be(uint8_t *p, uint64_t v) {
    sable_store32_be(p, (uint32_t)(v >> 32));
    sable_store32_be(p + 4, (uint32_t)(v & 0xffffffffu));
}

static inline void sable_store64_le(uint8_t *p, uint64_t v) {
    sable_store32_le(p, (uint32_t)(v & 0xffffffffu));
    sable_store32_le(p + 4, (uint32_t)(v >> 32));
}

/* Constant-time utilities */
void sable_secure_zero(void *ptr, size_t len);
int  sable_ct_memcmp(const void *a, const void *b, size_t len);
int  sable_ct_is_zero(const uint8_t *buf, size_t len);

/* OS CSPRNG (/dev/urandom or getrandom) */
int  sable_random_bytes(uint8_t *out, size_t len);

/* BLAKE2s (RFC 7693) */
typedef struct {
    uint32_t h[8];
    uint32_t t[2];
    uint8_t  buf[64];
    size_t   buflen;
    size_t   outlen;
} sable_blake2s_ctx;

void sable_blake2s_init(sable_blake2s_ctx *ctx, size_t outlen,
                        const uint8_t *key, size_t keylen);
void sable_blake2s_update(sable_blake2s_ctx *ctx, const uint8_t *in, size_t inlen);
void sable_blake2s_final(sable_blake2s_ctx *ctx, uint8_t *out);
void sable_blake2s(uint8_t *out, size_t outlen,
                   const uint8_t *key, size_t keylen,
                   const uint8_t *in, size_t inlen);

/* HKDF-BLAKE2s (Extract + Expand using HMAC-BLAKE2s) */
void sable_hmac_blake2s(uint8_t out[32],
                        const uint8_t *key, size_t keylen,
                        const uint8_t *msg, size_t msglen);
void sable_hkdf_extract(uint8_t prk[32],
                        const uint8_t *salt, size_t saltlen,
                        const uint8_t *ikm, size_t ikmlen);
void sable_hkdf_expand(uint8_t *out, size_t outlen,
                       const uint8_t prk[32],
                       const uint8_t *info, size_t infolen);

/* ChaCha20 (RFC 8439) */
void sable_chacha20_xor(uint8_t *out, const uint8_t *in, size_t len,
                        const uint8_t key[32], const uint8_t nonce[12],
                        uint32_t counter);

/* AEAD ChaCha20-Poly1305 (RFC 8439), supports in-place (out == in) */
void sable_aead_encrypt(uint8_t *ct, uint8_t tag[16],
                        const uint8_t *pt, size_t pt_len,
                        const uint8_t *aad, size_t aad_len,
                        const uint8_t key[32], const uint8_t nonce[12]);

/* Returns 0 on valid tag, -1 on authentication failure (does not corrupt pt on fail) */
int  sable_aead_decrypt(uint8_t *pt,
                        const uint8_t *ct, size_t ct_len,
                        const uint8_t tag[16],
                        const uint8_t *aad, size_t aad_len,
                        const uint8_t key[32], const uint8_t nonce[12]);

/* X25519 (RFC 7748) */
/* Returns 0 on success, -1 if output is all-zero (low-order point) */
int  sable_x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t u_coord[32]);
void sable_x25519_pubkey(uint8_t pub[32], const uint8_t priv[32]);

#endif /* SABLE_CRYPTO_H */
