#include "sable_crypto.h"

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

#if defined(__linux__) && (!defined(__ANDROID__) || __ANDROID_API__ >= 28)
#include <sys/random.h>
#endif

/* ------------------------------------------------------------------------- */
/* Constant-time utilities & CSPRNG                                          */
/* ------------------------------------------------------------------------- */

void sable_secure_zero(void *ptr, size_t len) {
    volatile uint8_t *p = (volatile uint8_t *)ptr;
    while (len--) {
        *p++ = 0;
    }
}

int sable_ct_memcmp(const void *a, const void *b, size_t len) {
    const uint8_t *pa = (const uint8_t *)a;
    const uint8_t *pb = (const uint8_t *)b;
    uint8_t diff = 0;
    for (size_t i = 0; i < len; i++) {
        diff |= (uint8_t)(pa[i] ^ pb[i]);
    }
    return diff != 0;
}

int sable_ct_is_zero(const uint8_t *buf, size_t len) {
    uint8_t acc = 0;
    for (size_t i = 0; i < len; i++) {
        acc |= buf[i];
    }
    return acc == 0;
}

int sable_random_bytes(uint8_t *out, size_t len) {
    size_t off = 0;
#if defined(__linux__) && (!defined(__ANDROID__) || __ANDROID_API__ >= 28)
    while (off < len) {
        ssize_t n = getrandom(out + off, len - off, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            break; /* Fallback to /dev/urandom */
        }
        off += (size_t)n;
    }
    if (off == len) return 0;
#endif
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return -1;
    while (off < len) {
        ssize_t n = read(fd, out + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return -1;
        }
        if (n == 0) {
            close(fd);
            return -1;
        }
        off += (size_t)n;
    }
    close(fd);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* BLAKE2s (RFC 7693) — 32-bit native, ideal for mips_24kc                   */
/* ------------------------------------------------------------------------- */

static inline uint32_t rotr32(uint32_t x, unsigned n) {
    return (x >> n) | (x << (32u - n));
}

static inline uint32_t rotl32(uint32_t x, unsigned n) {
    return (x << n) | (x >> (32u - n));
}

static const uint32_t blake2s_iv[8] = {
    0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
    0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u
};

static const uint8_t blake2s_sigma[10][16] = {
    { 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    { 14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3 },
    { 11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4 },
    {  7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8 },
    {  9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13 },
    {  2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9 },
    { 12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11 },
    { 13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10 },
    {  6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5 },
    { 10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0 }
};

#define B2S_G(a, b, c, d, x, y) do { \
    (a) = (a) + (b) + (x);           \
    (d) = rotr32((d) ^ (a), 16);     \
    (c) = (c) + (d);                 \
    (b) = rotr32((b) ^ (c), 12);     \
    (a) = (a) + (b) + (y);           \
    (d) = rotr32((d) ^ (a), 8);      \
    (c) = (c) + (d);                 \
    (b) = rotr32((b) ^ (c), 7);      \
} while (0)

static void blake2s_compress(sable_blake2s_ctx *ctx, const uint8_t block[64], int last) {
    uint32_t m[16];
    uint32_t v[16];

    for (int i = 0; i < 16; i++) {
        m[i] = sable_load32_le(block + i * 4);
    }
    for (int i = 0; i < 8; i++) {
        v[i] = ctx->h[i];
        v[i + 8] = blake2s_iv[i];
    }
    v[12] ^= ctx->t[0];
    v[13] ^= ctx->t[1];
    if (last) {
        v[14] = ~v[14];
    }

    for (int r = 0; r < 10; r++) {
        const uint8_t *s = blake2s_sigma[r];
        B2S_G(v[0], v[4], v[8],  v[12], m[s[0]],  m[s[1]]);
        B2S_G(v[1], v[5], v[9],  v[13], m[s[2]],  m[s[3]]);
        B2S_G(v[2], v[6], v[10], v[14], m[s[4]],  m[s[5]]);
        B2S_G(v[3], v[7], v[11], v[15], m[s[6]],  m[s[7]]);
        B2S_G(v[0], v[5], v[10], v[15], m[s[8]],  m[s[9]]);
        B2S_G(v[1], v[6], v[11], v[12], m[s[10]], m[s[11]]);
        B2S_G(v[2], v[7], v[8],  v[13], m[s[12]], m[s[13]]);
        B2S_G(v[3], v[4], v[9],  v[14], m[s[14]], m[s[15]]);
    }

    for (int i = 0; i < 8; i++) {
        ctx->h[i] ^= v[i] ^ v[i + 8];
    }
}

static void blake2s_inc_counter(sable_blake2s_ctx *ctx, uint32_t inc) {
    ctx->t[0] += inc;
    if (ctx->t[0] < inc) {
        ctx->t[1]++;
    }
}

void sable_blake2s_init(sable_blake2s_ctx *ctx, size_t outlen,
                        const uint8_t *key, size_t keylen) {
    if (outlen == 0 || outlen > 32) outlen = 32;
    if (keylen > 32) keylen = 32;
    memset(ctx, 0, sizeof(*ctx));
    memcpy(ctx->h, blake2s_iv, sizeof(blake2s_iv));
    ctx->h[0] ^= 0x01010000u ^ ((uint32_t)keylen << 8) ^ (uint32_t)outlen;
    ctx->outlen = outlen;
    if (keylen > 0 && key != NULL) {
        memcpy(ctx->buf, key, keylen);
        ctx->buflen = 64;
    }
}

void sable_blake2s_update(sable_blake2s_ctx *ctx, const uint8_t *in, size_t inlen) {
    while (inlen > 0) {
        if (ctx->buflen == 64) {
            blake2s_inc_counter(ctx, 64);
            blake2s_compress(ctx, ctx->buf, 0);
            ctx->buflen = 0;
        }
        size_t take = 64 - ctx->buflen;
        if (take > inlen) take = inlen;
        memcpy(ctx->buf + ctx->buflen, in, take);
        ctx->buflen += take;
        in += take;
        inlen -= take;
    }
}

void sable_blake2s_final(sable_blake2s_ctx *ctx, uint8_t *out) {
    blake2s_inc_counter(ctx, (uint32_t)ctx->buflen);
    if (ctx->buflen < 64) {
        memset(ctx->buf + ctx->buflen, 0, 64 - ctx->buflen);
    }
    blake2s_compress(ctx, ctx->buf, 1);

    uint8_t full[32];
    for (int i = 0; i < 8; i++) {
        sable_store32_le(full + i * 4, ctx->h[i]);
    }
    memcpy(out, full, ctx->outlen);
    sable_secure_zero(full, sizeof(full));
    sable_secure_zero(ctx, sizeof(*ctx));
}

void sable_blake2s(uint8_t *out, size_t outlen,
                   const uint8_t *key, size_t keylen,
                   const uint8_t *in, size_t inlen) {
    sable_blake2s_ctx ctx;
    sable_blake2s_init(&ctx, outlen, key, keylen);
    if (inlen > 0 && in != NULL) {
        sable_blake2s_update(&ctx, in, inlen);
    }
    sable_blake2s_final(&ctx, out);
}

/* ------------------------------------------------------------------------- */
/* HMAC-BLAKE2s & HKDF-BLAKE2s                                               */
/* ------------------------------------------------------------------------- */

void sable_hmac_blake2s(uint8_t out[32],
                        const uint8_t *key, size_t keylen,
                        const uint8_t *msg, size_t msglen) {
    uint8_t kblock[64];
    uint8_t ipad[64];
    uint8_t opad[64];
    uint8_t inner[32];

    memset(kblock, 0, sizeof(kblock));
    if (keylen > 64) {
        sable_blake2s(kblock, 32, NULL, 0, key, keylen);
    } else if (keylen > 0 && key != NULL) {
        memcpy(kblock, key, keylen);
    }

    for (int i = 0; i < 64; i++) {
        ipad[i] = kblock[i] ^ 0x36u;
        opad[i] = kblock[i] ^ 0x5cu;
    }

    sable_blake2s_ctx ctx;
    sable_blake2s_init(&ctx, 32, NULL, 0);
    sable_blake2s_update(&ctx, ipad, 64);
    if (msglen > 0 && msg != NULL) {
        sable_blake2s_update(&ctx, msg, msglen);
    }
    sable_blake2s_final(&ctx, inner);

    sable_blake2s_init(&ctx, 32, NULL, 0);
    sable_blake2s_update(&ctx, opad, 64);
    sable_blake2s_update(&ctx, inner, 32);
    sable_blake2s_final(&ctx, out);

    sable_secure_zero(kblock, sizeof(kblock));
    sable_secure_zero(ipad, sizeof(ipad));
    sable_secure_zero(opad, sizeof(opad));
    sable_secure_zero(inner, sizeof(inner));
}

void sable_hkdf_extract(uint8_t prk[32],
                        const uint8_t *salt, size_t saltlen,
                        const uint8_t *ikm, size_t ikmlen) {
    uint8_t zero_salt[32];
    if (salt == NULL || saltlen == 0) {
        memset(zero_salt, 0, sizeof(zero_salt));
        salt = zero_salt;
        saltlen = sizeof(zero_salt);
    }
    sable_hmac_blake2s(prk, salt, saltlen, ikm, ikmlen);
}

void sable_hkdf_expand(uint8_t *out, size_t outlen,
                       const uint8_t prk[32],
                       const uint8_t *info, size_t infolen) {
    uint8_t t[32];
    size_t tlen = 0;
    size_t pos = 0;
    uint8_t counter = 1;

    while (pos < outlen) {
        uint8_t ipad[64], opad[64], inner[32];
        for (int i = 0; i < 32; i++) {
            ipad[i] = prk[i] ^ 0x36u;
            opad[i] = prk[i] ^ 0x5cu;
        }
        for (int i = 32; i < 64; i++) {
            ipad[i] = 0x36u;
            opad[i] = 0x5cu;
        }

        sable_blake2s_ctx ctx;
        sable_blake2s_init(&ctx, 32, NULL, 0);
        sable_blake2s_update(&ctx, ipad, 64);
        if (tlen > 0) sable_blake2s_update(&ctx, t, tlen);
        if (infolen > 0 && info != NULL) sable_blake2s_update(&ctx, info, infolen);
        sable_blake2s_update(&ctx, &counter, 1);
        sable_blake2s_final(&ctx, inner);

        sable_blake2s_init(&ctx, 32, NULL, 0);
        sable_blake2s_update(&ctx, opad, 64);
        sable_blake2s_update(&ctx, inner, 32);
        sable_blake2s_final(&ctx, t);
        tlen = 32;

        size_t take = outlen - pos;
        if (take > 32) take = 32;
        memcpy(out + pos, t, take);
        pos += take;
        counter++;

        sable_secure_zero(ipad, sizeof(ipad));
        sable_secure_zero(opad, sizeof(opad));
        sable_secure_zero(inner, sizeof(inner));
    }
    sable_secure_zero(t, sizeof(t));
}

/* ------------------------------------------------------------------------- */
/* ChaCha20 (RFC 8439)                                                       */
/* ------------------------------------------------------------------------- */

#define CHACHA_QR(a, b, c, d) do { \
    (a) += (b); (d) = rotl32((d) ^ (a), 16); \
    (c) += (d); (b) = rotl32((b) ^ (c), 12); \
    (a) += (b); (d) = rotl32((d) ^ (a), 8);  \
    (c) += (d); (b) = rotl32((b) ^ (c), 7);  \
} while (0)

static void chacha20_block(uint8_t out[64], const uint32_t state[16]) {
    uint32_t x[16];
    memcpy(x, state, sizeof(x));

    for (int i = 0; i < 10; i++) {
        CHACHA_QR(x[0], x[4], x[8],  x[12]);
        CHACHA_QR(x[1], x[5], x[9],  x[13]);
        CHACHA_QR(x[2], x[6], x[10], x[14]);
        CHACHA_QR(x[3], x[7], x[11], x[15]);
        CHACHA_QR(x[0], x[5], x[10], x[15]);
        CHACHA_QR(x[1], x[6], x[11], x[12]);
        CHACHA_QR(x[2], x[7], x[8],  x[13]);
        CHACHA_QR(x[3], x[4], x[9],  x[14]);
    }

    for (int i = 0; i < 16; i++) {
        sable_store32_le(out + i * 4, x[i] + state[i]);
    }
}

void sable_chacha20_xor(uint8_t *out, const uint8_t *in, size_t len,
                        const uint8_t key[32], const uint8_t nonce[12],
                        uint32_t counter) {
    uint32_t state[16];
    uint8_t block[64];

    state[0]  = 0x61707865u;
    state[1]  = 0x3320646eu;
    state[2]  = 0x79622d32u;
    state[3]  = 0x6b206574u;
    for (int i = 0; i < 8; i++) {
        state[4 + i] = sable_load32_le(key + i * 4);
    }
    state[12] = counter;
    state[13] = sable_load32_le(nonce);
    state[14] = sable_load32_le(nonce + 4);
    state[15] = sable_load32_le(nonce + 8);

    while (len > 0) {
        chacha20_block(block, state);
        state[12]++;
        size_t take = len < 64 ? len : 64;
        for (size_t i = 0; i < take; i++) {
            out[i] = in[i] ^ block[i];
        }
        out += take;
        in += take;
        len -= take;
    }

    sable_secure_zero(state, sizeof(state));
    sable_secure_zero(block, sizeof(block));
}

/* ------------------------------------------------------------------------- */
/* Poly1305 (RFC 8439, 32-bit radix-2^26 constant-time, donna-32 style)      */
/* ------------------------------------------------------------------------- */

typedef struct {
    uint32_t r[5];
    uint32_t h[5];
    uint32_t pad[4];
    uint8_t  buf[16];
    size_t   leftover;
} poly1305_ctx;

static void poly1305_init(poly1305_ctx *st, const uint8_t key[32]) {
    uint32_t t0 = sable_load32_le(key + 0);
    uint32_t t1 = sable_load32_le(key + 4);
    uint32_t t2 = sable_load32_le(key + 8);
    uint32_t t3 = sable_load32_le(key + 12);

    st->r[0] = ( t0                        ) & 0x03ffffffu;
    st->r[1] = ((t0 >> 26) | (t1 <<  6))     & 0x03ffff03u;
    st->r[2] = ((t1 >> 20) | (t2 << 12))     & 0x03ffc0ffu;
    st->r[3] = ((t2 >> 14) | (t3 << 18))     & 0x03f03fffu;
    st->r[4] = ( t3 >>  8                  ) & 0x000fffffu;

    st->h[0] = st->h[1] = st->h[2] = st->h[3] = st->h[4] = 0;

    st->pad[0] = sable_load32_le(key + 16);
    st->pad[1] = sable_load32_le(key + 20);
    st->pad[2] = sable_load32_le(key + 24);
    st->pad[3] = sable_load32_le(key + 28);
    st->leftover = 0;
}

static void poly1305_blocks(poly1305_ctx *st, const uint8_t *m, size_t bytes, int is_final) {
    uint32_t hibit = is_final ? 0u : (1u << 24);
    uint32_t r0 = st->r[0], r1 = st->r[1], r2 = st->r[2], r3 = st->r[3], r4 = st->r[4];
    uint32_t s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
    uint32_t h0 = st->h[0], h1 = st->h[1], h2 = st->h[2], h3 = st->h[3], h4 = st->h[4];

    while (bytes >= 16) {
        uint32_t t0 = sable_load32_le(m + 0);
        uint32_t t1 = sable_load32_le(m + 4);
        uint32_t t2 = sable_load32_le(m + 8);
        uint32_t t3 = sable_load32_le(m + 12);

        h0 += ( t0                        ) & 0x03ffffffu;
        h1 += ((t0 >> 26) | (t1 <<  6))     & 0x03ffffffu;
        h2 += ((t1 >> 20) | (t2 << 12))     & 0x03ffffffu;
        h3 += ((t2 >> 14) | (t3 << 18))     & 0x03ffffffu;
        h4 += ( t3 >>  8                  ) | hibit;

        uint64_t d0 = (uint64_t)h0 * r0 + (uint64_t)h1 * s4 + (uint64_t)h2 * s3 + (uint64_t)h3 * s2 + (uint64_t)h4 * s1;
        uint64_t d1 = (uint64_t)h0 * r1 + (uint64_t)h1 * r0 + (uint64_t)h2 * s4 + (uint64_t)h3 * s3 + (uint64_t)h4 * s2;
        uint64_t d2 = (uint64_t)h0 * r2 + (uint64_t)h1 * r1 + (uint64_t)h2 * r0 + (uint64_t)h3 * s4 + (uint64_t)h4 * s3;
        uint64_t d3 = (uint64_t)h0 * r3 + (uint64_t)h1 * r2 + (uint64_t)h2 * r1 + (uint64_t)h3 * r0 + (uint64_t)h4 * s4;
        uint64_t d4 = (uint64_t)h0 * r4 + (uint64_t)h1 * r3 + (uint64_t)h2 * r2 + (uint64_t)h3 * r1 + (uint64_t)h4 * r0;

        uint32_t c;
        c  = (uint32_t)(d0 >> 26); h0 = (uint32_t)d0 & 0x03ffffffu;
        d1 += c; c = (uint32_t)(d1 >> 26); h1 = (uint32_t)d1 & 0x03ffffffu;
        d2 += c; c = (uint32_t)(d2 >> 26); h2 = (uint32_t)d2 & 0x03ffffffu;
        d3 += c; c = (uint32_t)(d3 >> 26); h3 = (uint32_t)d3 & 0x03ffffffu;
        d4 += c; c = (uint32_t)(d4 >> 26); h4 = (uint32_t)d4 & 0x03ffffffu;
        h0 += c * 5; c = h0 >> 26; h0 &= 0x03ffffffu;
        h1 += c;

        m += 16;
        bytes -= 16;
    }

    st->h[0] = h0; st->h[1] = h1; st->h[2] = h2; st->h[3] = h3; st->h[4] = h4;
}

static void poly1305_update(poly1305_ctx *st, const uint8_t *m, size_t bytes) {
    if (st->leftover) {
        size_t want = 16 - st->leftover;
        if (want > bytes) want = bytes;
        memcpy(st->buf + st->leftover, m, want);
        bytes -= want;
        m += want;
        st->leftover += want;
        if (st->leftover < 16) return;
        poly1305_blocks(st, st->buf, 16, 0);
        st->leftover = 0;
    }
    if (bytes >= 16) {
        size_t want = bytes & ~(size_t)15;
        poly1305_blocks(st, m, want, 0);
        m += want;
        bytes -= want;
    }
    if (bytes) {
        memcpy(st->buf, m, bytes);
        st->leftover = bytes;
    }
}

static void poly1305_final(poly1305_ctx *st, uint8_t mac[16]) {
    if (st->leftover) {
        st->buf[st->leftover] = 1;
        for (size_t i = st->leftover + 1; i < 16; i++) {
            st->buf[i] = 0;
        }
        poly1305_blocks(st, st->buf, 16, 1);
    }

    uint32_t h0 = st->h[0], h1 = st->h[1], h2 = st->h[2], h3 = st->h[3], h4 = st->h[4];
    uint32_t c;
    c = h1 >> 26; h1 &= 0x03ffffffu;
    h2 += c; c = h2 >> 26; h2 &= 0x03ffffffu;
    h3 += c; c = h3 >> 26; h3 &= 0x03ffffffu;
    h4 += c; c = h4 >> 26; h4 &= 0x03ffffffu;
    h0 += c * 5; c = h0 >> 26; h0 &= 0x03ffffffu;
    h1 += c;

    /* Compute h + -p = h + 5 - 2^130 */
    uint32_t g0 = h0 + 5; c = g0 >> 26; g0 &= 0x03ffffffu;
    uint32_t g1 = h1 + c; c = g1 >> 26; g1 &= 0x03ffffffu;
    uint32_t g2 = h2 + c; c = g2 >> 26; g2 &= 0x03ffffffu;
    uint32_t g3 = h3 + c; c = g3 >> 26; g3 &= 0x03ffffffu;
    uint32_t g4 = h4 + c - (1u << 26);

    uint32_t mask = (g4 >> 31) - 1u; /* 0xffffffff if h >= p, 0 otherwise */
    g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask;
    mask = ~mask;
    h0 = (h0 & mask) | g0;
    h1 = (h1 & mask) | g1;
    h2 = (h2 & mask) | g2;
    h3 = (h3 & mask) | g3;
    h4 = (h4 & mask) | g4;

    /* Combine 26-bit limbs into 32-bit words */
    h0 = (h0      ) | (h1 << 26);
    h1 = (h1 >>  6) | (h2 << 20);
    h2 = (h2 >> 12) | (h3 << 14);
    h3 = (h3 >> 18) | (h4 <<  8);

    uint64_t f;
    f = (uint64_t)h0 + st->pad[0];                h0 = (uint32_t)f;
    f = (uint64_t)h1 + st->pad[1] + (f >> 32);    h1 = (uint32_t)f;
    f = (uint64_t)h2 + st->pad[2] + (f >> 32);    h2 = (uint32_t)f;
    f = (uint64_t)h3 + st->pad[3] + (f >> 32);    h3 = (uint32_t)f;

    sable_store32_le(mac +  0, h0);
    sable_store32_le(mac +  4, h1);
    sable_store32_le(mac +  8, h2);
    sable_store32_le(mac + 12, h3);

    sable_secure_zero(st, sizeof(*st));
}

static void aead_compute_tag(uint8_t tag[16],
                             const uint8_t *aad, size_t aad_len,
                             const uint8_t *ct, size_t ct_len,
                             const uint8_t key[32], const uint8_t nonce[12]) {
    static const uint8_t zeros[16] = {0};
    uint8_t otk[64];
    memset(otk, 0, sizeof(otk));
    sable_chacha20_xor(otk, otk, 64, key, nonce, 0);

    poly1305_ctx pctx;
    poly1305_init(&pctx, otk);
    if (aad_len > 0) {
        poly1305_update(&pctx, aad, aad_len);
        if (aad_len & 15) poly1305_update(&pctx, zeros, 16 - (aad_len & 15));
    }
    if (ct_len > 0) {
        poly1305_update(&pctx, ct, ct_len);
        if (ct_len & 15) poly1305_update(&pctx, zeros, 16 - (ct_len & 15));
    }
    uint8_t lens[16];
    sable_store64_le(lens, (uint64_t)aad_len);
    sable_store64_le(lens + 8, (uint64_t)ct_len);
    poly1305_update(&pctx, lens, 16);
    poly1305_final(&pctx, tag);

    sable_secure_zero(otk, sizeof(otk));
}

void sable_aead_encrypt(uint8_t *ct, uint8_t tag[16],
                        const uint8_t *pt, size_t pt_len,
                        const uint8_t *aad, size_t aad_len,
                        const uint8_t key[32], const uint8_t nonce[12]) {
    if (pt_len > 0) {
        sable_chacha20_xor(ct, pt, pt_len, key, nonce, 1);
    }
    aead_compute_tag(tag, aad, aad_len, ct, pt_len, key, nonce);
}

int sable_aead_decrypt(uint8_t *pt,
                       const uint8_t *ct, size_t ct_len,
                       const uint8_t tag[16],
                       const uint8_t *aad, size_t aad_len,
                       const uint8_t key[32], const uint8_t nonce[12]) {
    uint8_t calc[16];
    aead_compute_tag(calc, aad, aad_len, ct, ct_len, key, nonce);
    int bad = sable_ct_memcmp(calc, tag, 16);
    sable_secure_zero(calc, sizeof(calc));
    if (bad) return -1;
    if (ct_len > 0) {
        sable_chacha20_xor(pt, ct, ct_len, key, nonce, 1);
    }
    return 0;
}

/* ------------------------------------------------------------------------- */
/* X25519 (RFC 7748, TweetNaCl-style 16x16-bit constant-time GF(2^255-19))   */
/* ------------------------------------------------------------------------- */

typedef int64_t gf[16];

static const gf gf_121665 = { 0xdb41, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };

static void gf_car(gf o) {
    for (int i = 0; i < 16; i++) {
        o[i] += (1LL << 16);
        int64_t c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c * 65536LL;
    }
}

static void gf_sel(gf p, gf q, int b) {
    int64_t c = ~(int64_t)(b - 1);
    for (int i = 0; i < 16; i++) {
        int64_t t = c & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

static void gf_pack(uint8_t o[32], const gf n) {
    gf m, t;
    for (int i = 0; i < 16; i++) t[i] = n[i];
    gf_car(t);
    gf_car(t);
    gf_car(t);
    for (int j = 0; j < 2; j++) {
        m[0] = t[0] - 0xffed;
        for (int i = 1; i < 15; i++) {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        int b = (int)((m[15] >> 16) & 1);
        m[14] &= 0xffff;
        gf_sel(t, m, 1 - b);
    }
    for (int i = 0; i < 16; i++) {
        o[2 * i]     = (uint8_t)(t[i] & 0xff);
        o[2 * i + 1] = (uint8_t)((t[i] >> 8) & 0xff);
    }
}

static void gf_unpack(gf o, const uint8_t n[32]) {
    for (int i = 0; i < 16; i++) {
        o[i] = (int64_t)n[2 * i] + ((int64_t)n[2 * i + 1] << 8);
    }
    o[15] &= 0x7fff; /* RFC 7748: mask most significant bit */
}

static void gf_add(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; i++) o[i] = a[i] + b[i];
}

static void gf_sub(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; i++) o[i] = a[i] - b[i];
}

static void gf_mul(gf o, const gf a, const gf b) {
    int64_t t[31];
    for (int i = 0; i < 31; i++) t[i] = 0;
    for (int i = 0; i < 16; i++) {
        for (int j = 0; j < 16; j++) {
            t[i + j] += a[i] * b[j];
        }
    }
    for (int i = 0; i < 15; i++) {
        t[i] += 38 * t[i + 16];
    }
    for (int i = 0; i < 16; i++) o[i] = t[i];
    gf_car(o);
    gf_car(o);
}

static void gf_sq(gf o, const gf a) {
    gf_mul(o, a, a);
}

static void gf_inv(gf o, const gf i) {
    gf c;
    for (int a = 0; a < 16; a++) c[a] = i[a];
    for (int a = 253; a >= 0; a--) {
        gf_sq(c, c);
        if (a != 2 && a != 4) gf_mul(c, c, i);
    }
    for (int a = 0; a < 16; a++) o[a] = c[a];
}

int sable_x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t u_coord[32]) {
    uint8_t z[32];
    memcpy(z, scalar, 32);
    z[0]  &= 248u;
    z[31] &= 127u;
    z[31] |= 64u;

    gf x, a, b, c, d, e, f;
    gf_unpack(x, u_coord);
    for (int i = 0; i < 16; i++) {
        b[i] = x[i];
        a[i] = c[i] = d[i] = 0;
    }
    a[0] = d[0] = 1;

    for (int i = 254; i >= 0; --i) {
        int r = (z[i >> 3] >> (i & 7)) & 1;
        gf_sel(a, b, r);
        gf_sel(c, d, r);
        gf_add(e, a, c);
        gf_sub(a, a, c);
        gf_add(c, b, d);
        gf_sub(b, b, d);
        gf_sq(d, e);
        gf_sq(f, a);
        gf_mul(a, c, a);
        gf_mul(c, b, e);
        gf_add(e, a, c);
        gf_sub(a, a, c);
        gf_sq(b, a);
        gf_sub(c, d, f);
        gf_mul(a, c, gf_121665);
        gf_add(a, a, d);
        gf_mul(c, c, a);
        gf_mul(a, d, f);
        gf_mul(d, b, x);
        gf_sq(b, e);
        gf_sel(a, b, r);
        gf_sel(c, d, r);
    }

    gf_inv(c, c);
    gf_mul(a, a, c);
    gf_pack(out, a);

    sable_secure_zero(z, sizeof(z));
    sable_secure_zero(a, sizeof(a));
    sable_secure_zero(b, sizeof(b));
    sable_secure_zero(c, sizeof(c));
    sable_secure_zero(d, sizeof(d));
    sable_secure_zero(e, sizeof(e));
    sable_secure_zero(f, sizeof(f));

    return sable_ct_is_zero(out, 32) ? -1 : 0;
}

void sable_x25519_pubkey(uint8_t pub[32], const uint8_t priv[32]) {
    static const uint8_t basepoint[32] = { 9 };
    (void)sable_x25519(pub, priv, basepoint);
}
