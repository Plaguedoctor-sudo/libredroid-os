/* LibreMobile / SAP per-user & per-app encrypted vault storage.
 * Derives master key from caller-supplied user secret via RFC 9106 Argon2id
 * and registers 64-byte fscrypt v2 keys in the kernel keyring.
 * Fails closed if no user secret is supplied; no hardcoded seed exists. */
#define _GNU_SOURCE
#include "sap_storage.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fscrypt.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <unistd.h>

#define SAP_ENC_MAGIC "SAPENC02"
#define SAP_MAGIC_LEN 8
#define SAP_MASTER_KEY_LEN 64

static char g_base_root[SAP_STORAGE_MAX_PATH] = "/tmp/sap_vaults";
static uint8_t g_master_storage_seed[SAP_MASTER_KEY_LEN];
static bool g_storage_initialized = false;

static void secure_zero(void *ptr, size_t len) {
    if (!ptr || len == 0) return;
    volatile uint8_t *p = (volatile uint8_t *)ptr;
    while (len--) *p++ = 0;
}

static int csprng_bytes(uint8_t *out, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t n = getrandom(out + off, len - off, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            int fd = open("/dev/urandom", O_RDONLY);
            if (fd < 0) return -1;
            while (off < len) {
                n = read(fd, out + off, len - off);
                if (n <= 0) {
                    if (n < 0 && errno == EINTR) continue;
                    close(fd);
                    return -1;
                }
                off += (size_t)n;
            }
            close(fd);
            return 0;
        }
        off += (size_t)n;
    }
    return 0;
}

static int ct_memcmp(const uint8_t *a, const uint8_t *b, size_t len) {
    uint8_t diff = 0;
    for (size_t i = 0; i < len; i++) diff |= (uint8_t)(a[i] ^ b[i]);
    return diff != 0;
}

/* ---------- SHA-256 & HMAC-SHA256 ---------- */
typedef struct {
    uint32_t state[8];
    uint64_t count;
    uint8_t buffer[64];
} storage_sha256_ctx_t;

static inline uint32_t ror32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32 - n));
}

static const uint32_t K256[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};

static void sha256_init(storage_sha256_ctx_t *ctx) {
    ctx->state[0] = 0x6a09e667; ctx->state[1] = 0xbb67ae85;
    ctx->state[2] = 0x3c6ef372; ctx->state[3] = 0xa54ff53a;
    ctx->state[4] = 0x510e527f; ctx->state[5] = 0x9b05688c;
    ctx->state[6] = 0x1f83d9ab; ctx->state[7] = 0x5be0cd19;
    ctx->count = 0;
}

static void sha256_transform(storage_sha256_ctx_t *ctx, const uint8_t data[64]) {
    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    uint32_t e = ctx->state[4], f = ctx->state[5], g = ctx->state[6], h = ctx->state[7];
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)data[i * 4] << 24) | ((uint32_t)data[i * 4 + 1] << 16) |
               ((uint32_t)data[i * 4 + 2] << 8) | ((uint32_t)data[i * 4 + 3]);
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ror32(w[i - 15], 7) ^ ror32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = ror32(w[i - 2], 17) ^ ror32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = ror32(e, 6) ^ ror32(e, 11) ^ ror32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t temp1 = h + S1 + ch + K256[i] + w[i];
        uint32_t S0 = ror32(a, 2) ^ ror32(a, 13) ^ ror32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t temp2 = S0 + maj;
        h = g; g = f; f = e; e = d + temp1;
        d = c; c = b; b = a; a = temp1 + temp2;
    }
    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

static void sha256_update(storage_sha256_ctx_t *ctx, const uint8_t *data, size_t len) {
    size_t buffer_idx = (size_t)(ctx->count & 63);
    ctx->count += len;
    if (buffer_idx > 0) {
        size_t left = 64 - buffer_idx;
        if (len < left) { memcpy(&ctx->buffer[buffer_idx], data, len); return; }
        memcpy(&ctx->buffer[buffer_idx], data, left);
        sha256_transform(ctx, ctx->buffer);
        data += left; len -= left;
    }
    while (len >= 64) { sha256_transform(ctx, data); data += 64; len -= 64; }
    if (len > 0) memcpy(ctx->buffer, data, len);
}

static void sha256_final(storage_sha256_ctx_t *ctx, uint8_t digest[32]) {
    uint8_t pad[64];
    memset(pad, 0, sizeof(pad));
    pad[0] = 0x80;
    uint64_t total_bits = ctx->count * 8;
    size_t rem = (size_t)(ctx->count % 64);
    size_t pad_len = (rem < 56) ? (56 - rem) : (120 - rem);
    if (pad_len <= 64) sha256_update(ctx, pad, pad_len);
    else { sha256_update(ctx, pad, 64); pad[0] = 0x00; sha256_update(ctx, pad, pad_len - 64); }
    uint8_t len_bytes[8];
    for (int i = 0; i < 8; i++) len_bytes[i] = (uint8_t)(total_bits >> ((7 - i) * 8));
    sha256_update(ctx, len_bytes, 8);
    for (int i = 0; i < 8; i++) {
        digest[i * 4] = (uint8_t)(ctx->state[i] >> 24);
        digest[i * 4 + 1] = (uint8_t)(ctx->state[i] >> 16);
        digest[i * 4 + 2] = (uint8_t)(ctx->state[i] >> 8);
        digest[i * 4 + 3] = (uint8_t)(ctx->state[i]);
    }
}

static void sha256_hash(const uint8_t *data, size_t len, uint8_t digest[32]) {
    storage_sha256_ctx_t ctx;
    sha256_init(&ctx);
    sha256_update(&ctx, data, len);
    sha256_final(&ctx, digest);
}

static void hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *data, size_t data_len, uint8_t out[32]) {
    uint8_t k[64];
    memset(k, 0, 64);
    if (key_len > 64) sha256_hash(key, key_len, k);
    else memcpy(k, key, key_len);

    uint8_t o_key_pad[64], i_key_pad[64];
    for (int i = 0; i < 64; i++) { o_key_pad[i] = k[i] ^ 0x5c; i_key_pad[i] = k[i] ^ 0x36; }

    uint8_t inner_hash[32];
    storage_sha256_ctx_t ctx_inner;
    sha256_init(&ctx_inner);
    sha256_update(&ctx_inner, i_key_pad, 64);
    sha256_update(&ctx_inner, data, data_len);
    sha256_final(&ctx_inner, inner_hash);

    storage_sha256_ctx_t ctx_outer;
    sha256_init(&ctx_outer);
    sha256_update(&ctx_outer, o_key_pad, 64);
    sha256_update(&ctx_outer, inner_hash, 32);
    sha256_final(&ctx_outer, out);
    secure_zero(k, sizeof(k));
    secure_zero(i_key_pad, sizeof(i_key_pad));
    secure_zero(o_key_pad, sizeof(o_key_pad));
}

/* ---------- Pure-C BLAKE2b (RFC 7693) & Argon2id (RFC 9106) ---------- */
static inline uint64_t ror64(uint64_t x, uint32_t n) { return (x >> n) | (x << (64 - n)); }
static inline uint64_t load64_le(const uint8_t *p) {
    return ((uint64_t)p[0]) | ((uint64_t)p[1] << 8) | ((uint64_t)p[2] << 16) | ((uint64_t)p[3] << 24) |
           ((uint64_t)p[4] << 32) | ((uint64_t)p[5] << 40) | ((uint64_t)p[6] << 48) | ((uint64_t)p[7] << 56);
}
static inline void store64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)(v >> (8 * i));
}
static inline void store32_le(uint8_t *p, uint32_t v) {
    for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i));
}

static const uint64_t blake2b_IV[8] = {
    0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL, 0xa54ff53a5f1d36f1ULL,
    0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL, 0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL
};
static const uint8_t blake2b_sigma[12][16] = {
    { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15 },
    {14,10, 4, 8, 9,15,13, 6, 1,12, 0, 2,11, 7, 5, 3 },
    {11, 8,12, 0, 5, 2,15,13,10,14, 3, 6, 7, 1, 9, 4 },
    { 7, 9, 3, 1,13,12,11,14, 2, 6, 5,10, 4, 0,15, 8 },
    { 9, 0, 5, 7, 2, 4,10,15,14, 1,11,12, 6, 8, 3,13 },
    { 2,12, 6,10, 0,11, 8, 3, 4,13, 7, 5,15,14, 1, 9 },
    {12, 5, 1,15,14,13, 4,10, 0, 7, 6, 3, 9, 2, 8,11 },
    {13,11, 7,14,12, 1, 3, 9, 5, 0,15, 4, 8, 6, 2,10 },
    { 6,15,14, 9,11, 3, 0, 8,12, 2,13, 7, 1, 4,10, 5 },
    {10, 2, 8, 4, 7, 6, 1, 5,15,11, 9,14, 3,12,13, 0 },
    { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15 },
    {14,10, 4, 8, 9,15,13, 6, 1,12, 0, 2,11, 7, 5, 3 }
};

typedef struct {
    uint64_t h[8];
    uint64_t t[2];
    uint8_t buf[128];
    size_t buflen;
    size_t outlen;
} blake2b_ctx_t;

static void blake2b_compress(blake2b_ctx_t *S, const uint8_t block[128], int is_last) {
    uint64_t v[16], m[16];
    for (int i = 0; i < 8; i++) { v[i] = S->h[i]; v[i + 8] = blake2b_IV[i]; }
    v[12] ^= S->t[0];
    v[13] ^= S->t[1];
    if (is_last) v[14] = ~v[14];
    for (int i = 0; i < 16; i++) m[i] = load64_le(block + i * 8);

#define B2B_G(r, i, a, b, c, d) do { \
    a = a + b + m[blake2b_sigma[r][2 * i + 0]]; d = ror64(d ^ a, 32); \
    c = c + d; b = ror64(b ^ c, 24); \
    a = a + b + m[blake2b_sigma[r][2 * i + 1]]; d = ror64(d ^ a, 16); \
    c = c + d; b = ror64(b ^ c, 63); \
} while (0)
    for (int r = 0; r < 12; r++) {
        B2B_G(r, 0, v[0], v[4], v[8],  v[12]); B2B_G(r, 1, v[1], v[5], v[9],  v[13]);
        B2B_G(r, 2, v[2], v[6], v[10], v[14]); B2B_G(r, 3, v[3], v[7], v[11], v[15]);
        B2B_G(r, 4, v[0], v[5], v[10], v[15]); B2B_G(r, 5, v[1], v[6], v[11], v[12]);
        B2B_G(r, 6, v[2], v[7], v[8],  v[13]); B2B_G(r, 7, v[3], v[4], v[9],  v[14]);
    }
#undef B2B_G
    for (int i = 0; i < 8; i++) S->h[i] ^= v[i] ^ v[i + 8];
}

static void blake2b_init(blake2b_ctx_t *S, size_t outlen) {
    memset(S, 0, sizeof(*S));
    for (int i = 0; i < 8; i++) S->h[i] = blake2b_IV[i];
    S->h[0] ^= 0x01010000ULL ^ (uint64_t)outlen;
    S->outlen = outlen;
}

static void blake2b_update(blake2b_ctx_t *S, const uint8_t *in, size_t inlen) {
    if (inlen == 0) return;
    if (S->buflen + inlen <= 128) {
        memcpy(S->buf + S->buflen, in, inlen);
        S->buflen += inlen;
        return;
    }
    if (S->buflen > 0) {
        size_t fill = 128 - S->buflen;
        memcpy(S->buf + S->buflen, in, fill);
        S->t[0] += 128;
        if (S->t[0] < 128) S->t[1]++;
        blake2b_compress(S, S->buf, 0);
        S->buflen = 0;
        in += fill;
        inlen -= fill;
    }
    while (inlen > 128) {
        S->t[0] += 128;
        if (S->t[0] < 128) S->t[1]++;
        blake2b_compress(S, in, 0);
        in += 128;
        inlen -= 128;
    }
    memcpy(S->buf, in, inlen);
    S->buflen = inlen;
}

static void blake2b_final(blake2b_ctx_t *S, uint8_t *out) {
    S->t[0] += S->buflen;
    if (S->t[0] < S->buflen) S->t[1]++;
    memset(S->buf + S->buflen, 0, 128 - S->buflen);
    blake2b_compress(S, S->buf, 1);
    uint8_t full[64];
    for (int i = 0; i < 8; i++) store64_le(full + i * 8, S->h[i]);
    memcpy(out, full, S->outlen);
    secure_zero(full, sizeof(full));
}

static void argon2_blake2b_long(uint8_t *out, uint32_t outlen, const uint8_t *in, size_t inlen) {
    uint8_t len_le[4];
    store32_le(len_le, outlen);
    if (outlen <= 64) {
        blake2b_ctx_t ctx;
        blake2b_init(&ctx, outlen);
        blake2b_update(&ctx, len_le, 4);
        blake2b_update(&ctx, in, inlen);
        blake2b_final(&ctx, out);
        return;
    }
    uint8_t out_buf[64];
    blake2b_ctx_t ctx;
    blake2b_init(&ctx, 64);
    blake2b_update(&ctx, len_le, 4);
    blake2b_update(&ctx, in, inlen);
    blake2b_final(&ctx, out_buf);
    memcpy(out, out_buf, 32);
    uint32_t pos = 32;
    while (outlen - pos > 64) {
        blake2b_init(&ctx, 64);
        blake2b_update(&ctx, out_buf, 64);
        blake2b_final(&ctx, out_buf);
        memcpy(out + pos, out_buf, 32);
        pos += 32;
    }
    blake2b_init(&ctx, outlen - pos);
    blake2b_update(&ctx, out_buf, 64);
    blake2b_final(&ctx, out + pos);
    secure_zero(out_buf, sizeof(out_buf));
}

typedef struct { uint64_t v[128]; } argon2_block_t;

static inline uint64_t fBlaMka(uint64_t x, uint64_t y) {
    uint64_t xy = (uint64_t)(uint32_t)x * (uint64_t)(uint32_t)y;
    return x + y + 2ULL * xy;
}

#define ARGON2_G(a, b, c, d) do { \
    a = fBlaMka(a, b); d = ror64(d ^ a, 32); \
    c = fBlaMka(c, d); b = ror64(b ^ c, 24); \
    a = fBlaMka(a, b); d = ror64(d ^ a, 16); \
    c = fBlaMka(c, d); b = ror64(b ^ c, 63); \
} while (0)

#define BLAKE2_ROUND_NOMSG(v0,v1,v2,v3,v4,v5,v6,v7,v8,v9,v10,v11,v12,v13,v14,v15) do { \
    ARGON2_G(v0, v4, v8,  v12); ARGON2_G(v1, v5, v9,  v13); \
    ARGON2_G(v2, v6, v10, v14); ARGON2_G(v3, v7, v11, v15); \
    ARGON2_G(v0, v5, v10, v15); ARGON2_G(v1, v6, v11, v12); \
    ARGON2_G(v2, v7, v8,  v13); ARGON2_G(v3, v4, v9,  v14); \
} while (0)

static void argon2_fill_block(const argon2_block_t *prev, const argon2_block_t *ref,
                              argon2_block_t *next, int with_xor) {
    argon2_block_t blockR, block_tmp;
    for (int i = 0; i < 128; i++) blockR.v[i] = ref->v[i] ^ prev->v[i];
    block_tmp = blockR;
    if (with_xor) {
        for (int i = 0; i < 128; i++) block_tmp.v[i] ^= next->v[i];
    }
    for (int i = 0; i < 8; i++) {
        uint64_t *r = &blockR.v[16 * i];
        BLAKE2_ROUND_NOMSG(r[0],r[1],r[2],r[3],r[4],r[5],r[6],r[7],
                           r[8],r[9],r[10],r[11],r[12],r[13],r[14],r[15]);
    }
    for (int i = 0; i < 8; i++) {
        BLAKE2_ROUND_NOMSG(
            blockR.v[2*i],      blockR.v[2*i + 1],  blockR.v[2*i + 16], blockR.v[2*i + 17],
            blockR.v[2*i + 32], blockR.v[2*i + 33], blockR.v[2*i + 48], blockR.v[2*i + 49],
            blockR.v[2*i + 64], blockR.v[2*i + 65], blockR.v[2*i + 80], blockR.v[2*i + 81],
            blockR.v[2*i + 96], blockR.v[2*i + 97], blockR.v[2*i +112], blockR.v[2*i +113]);
    }
    for (int i = 0; i < 128; i++) next->v[i] = block_tmp.v[i] ^ blockR.v[i];
}

static uint32_t argon2_index_alpha(uint32_t pass, uint32_t slice, uint32_t index,
                                   uint32_t pseudo_rand, int same_lane,
                                   uint32_t lane_len, uint32_t seg_len) {
    uint32_t ref_area;
    if (pass == 0) {
        if (slice == 0) ref_area = index - 1;
        else ref_area = same_lane ? (slice * seg_len + index - 1) : (slice * seg_len - (index == 0 ? 1 : 0));
    } else {
        ref_area = same_lane ? (lane_len - seg_len + index - 1) : (lane_len - seg_len - (index == 0 ? 1 : 0));
    }
    uint64_t rel = pseudo_rand;
    rel = (rel * rel) >> 32;
    rel = ref_area - 1 - ((ref_area * rel) >> 32);
    uint32_t start = 0;
    if (pass != 0) start = (slice == 3) ? 0 : (slice + 1) * seg_len;
    return (uint32_t)((start + rel) % lane_len);
}

int sap_storage_argon2id(const uint8_t *pwd, size_t pwd_len,
                         const uint8_t *salt, size_t salt_len,
                         uint32_t t_cost, uint32_t m_kib, uint32_t lanes,
                         uint8_t *out, size_t out_len) {
    if (!pwd || !salt || !out || out_len < 4 || t_cost < 1 || lanes < 1 || m_kib < 8 * lanes)
        return SAP_STORAGE_ERR_INVALID_PARAM;

    uint32_t mem_blocks = m_kib;
    if (mem_blocks < 8 * lanes) mem_blocks = 8 * lanes;
    uint32_t seg_len = mem_blocks / (lanes * 4);
    uint32_t lane_len = seg_len * 4;
    mem_blocks = lane_len * lanes;

    argon2_block_t *mem = calloc(mem_blocks, sizeof(argon2_block_t));
    if (!mem) return SAP_STORAGE_ERR_IO;

    uint8_t h0[64], le[4];
    blake2b_ctx_t ctx;
    blake2b_init(&ctx, 64);
    store32_le(le, lanes);       blake2b_update(&ctx, le, 4);
    store32_le(le, (uint32_t)out_len); blake2b_update(&ctx, le, 4);
    store32_le(le, m_kib);       blake2b_update(&ctx, le, 4);
    store32_le(le, t_cost);      blake2b_update(&ctx, le, 4);
    store32_le(le, 0x13);        blake2b_update(&ctx, le, 4); /* Argon2 v1.3 */
    store32_le(le, 2);           blake2b_update(&ctx, le, 4); /* Argon2id = 2 */
    store32_le(le, (uint32_t)pwd_len); blake2b_update(&ctx, le, 4);
    blake2b_update(&ctx, pwd, pwd_len);
    store32_le(le, (uint32_t)salt_len); blake2b_update(&ctx, le, 4);
    blake2b_update(&ctx, salt, salt_len);
    store32_le(le, 0); blake2b_update(&ctx, le, 4); /* secret len */
    store32_le(le, 0); blake2b_update(&ctx, le, 4); /* ad len */
    blake2b_final(&ctx, h0);

    uint8_t seed_in[72];
    memcpy(seed_in, h0, 64);
    for (uint32_t l = 0; l < lanes; l++) {
        store32_le(seed_in + 68, l);
        uint8_t blk_bytes[1024];
        store32_le(seed_in + 64, 0);
        argon2_blake2b_long(blk_bytes, 1024, seed_in, 72);
        for (int i = 0; i < 128; i++) mem[l * lane_len].v[i] = load64_le(blk_bytes + i * 8);
        store32_le(seed_in + 64, 1);
        argon2_blake2b_long(blk_bytes, 1024, seed_in, 72);
        for (int i = 0; i < 128; i++) mem[l * lane_len + 1].v[i] = load64_le(blk_bytes + i * 8);
        secure_zero(blk_bytes, sizeof(blk_bytes));
    }

    argon2_block_t zero_blk, addr_blk, input_blk;
    memset(&zero_blk, 0, sizeof(zero_blk));

    for (uint32_t pass = 0; pass < t_cost; pass++) {
        for (uint32_t slice = 0; slice < 4; slice++) {
            int data_independent = (pass == 0 && slice < 2);
            for (uint32_t lane = 0; lane < lanes; lane++) {
                uint32_t start_idx = (pass == 0 && slice == 0) ? 2 : 0;
                uint32_t addr_cnt = 0;
                if (data_independent) {
                    memset(&input_blk, 0, sizeof(input_blk));
                    input_blk.v[0] = pass; input_blk.v[1] = lane; input_blk.v[2] = slice;
                    input_blk.v[3] = mem_blocks; input_blk.v[4] = t_cost; input_blk.v[5] = 2;
                }
                for (uint32_t idx = start_idx; idx < seg_len; idx++) {
                    uint32_t cur_off = lane * lane_len + slice * seg_len + idx;
                    uint32_t prev_off = (slice == 0 && idx == 0) ? (lane * lane_len + lane_len - 1) : (cur_off - 1);
                    uint64_t prand;
                    if (data_independent) {
                        if (addr_cnt % 128 == 0) {
                            input_blk.v[6]++;
                            argon2_block_t tmp;
                            argon2_fill_block(&zero_blk, &input_blk, &tmp, 0);
                            argon2_fill_block(&zero_blk, &tmp, &addr_blk, 0);
                        }
                        prand = addr_blk.v[addr_cnt % 128];
                        addr_cnt++;
                    } else {
                        prand = mem[prev_off].v[0];
                    }
                    uint32_t ref_lane = (pass == 0 && slice == 0) ? lane : (uint32_t)((prand >> 32) % lanes);
                    uint32_t ref_idx = argon2_index_alpha(pass, slice, idx, (uint32_t)prand,
                                                          ref_lane == lane, lane_len, seg_len);
                    uint32_t ref_off = ref_lane * lane_len + ref_idx;
                    argon2_fill_block(&mem[prev_off], &mem[ref_off], &mem[cur_off], pass != 0);
                }
            }
        }
    }

    argon2_block_t final_blk = mem[lane_len - 1];
    for (uint32_t l = 1; l < lanes; l++) {
        for (int i = 0; i < 128; i++) final_blk.v[i] ^= mem[l * lane_len + lane_len - 1].v[i];
    }
    uint8_t final_bytes[1024];
    for (int i = 0; i < 128; i++) store64_le(final_bytes + i * 8, final_blk.v[i]);
    argon2_blake2b_long(out, (uint32_t)out_len, final_bytes, 1024);

    secure_zero(h0, sizeof(h0));
    secure_zero(seed_in, sizeof(seed_in));
    secure_zero(final_bytes, sizeof(final_bytes));
    secure_zero(&final_blk, sizeof(final_blk));
    secure_zero(mem, (size_t)mem_blocks * sizeof(argon2_block_t));
    free(mem);
    return SAP_STORAGE_OK;
}

static int load_or_create_salt(const char *root, uint8_t salt[16]) {
    char path[SAP_STORAGE_MAX_PATH];
    snprintf(path, sizeof(path), "%.460s/.vault_salt", root);
    int fd = open(path, O_RDONLY);
    if (fd >= 0) {
        ssize_t n = read(fd, salt, 16);
        close(fd);
        if (n == 16) return 0;
    }
    if (csprng_bytes(salt, 16) != 0) return -1;
    fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return -1;
    ssize_t w = write(fd, salt, 16);
    close(fd);
    return (w == 16) ? 0 : -1;
}

int sap_storage_init_with_secret(const char *base_vault_root, const uint8_t *user_secret, size_t secret_len) {
    if (!user_secret || secret_len == 0) return SAP_STORAGE_ERR_INVALID_PARAM;
    if (base_vault_root && strlen(base_vault_root) > 0) {
        strncpy(g_base_root, base_vault_root, sizeof(g_base_root) - 1);
        g_base_root[sizeof(g_base_root) - 1] = '\0';
    }
    mkdir(g_base_root, 0700);

    uint8_t salt[16];
    if (load_or_create_salt(g_base_root, salt) != 0) return SAP_STORAGE_ERR_IO;

    uint32_t m_kib = 16384;
    const char *env_m = getenv("SAP_ARGON2_MEM_KIB");
    if (env_m && atoi(env_m) >= 64) m_kib = (uint32_t)atoi(env_m);

    int rc = sap_storage_argon2id(user_secret, secret_len, salt, sizeof(salt),
                                  3, m_kib, 1, g_master_storage_seed, SAP_MASTER_KEY_LEN);
    secure_zero(salt, sizeof(salt));
    if (rc != SAP_STORAGE_OK) return rc;

    g_storage_initialized = true;
    return SAP_STORAGE_OK;
}

int sap_storage_init(const char *base_vault_root) {
    if (base_vault_root && strlen(base_vault_root) > 0) {
        strncpy(g_base_root, base_vault_root, sizeof(g_base_root) - 1);
        g_base_root[sizeof(g_base_root) - 1] = '\0';
    }
    const char *env_secret = getenv("SAP_STORAGE_USER_SECRET");
    if (!env_secret || !*env_secret) env_secret = getenv("LRD_USER_SECRET");
    if (env_secret && *env_secret) {
        return sap_storage_init_with_secret(g_base_root, (const uint8_t *)env_secret, strlen(env_secret));
    }

    char keyfile[SAP_STORAGE_MAX_PATH];
    snprintf(keyfile, sizeof(keyfile), "%.460s/.vault_user_key", g_base_root);
    int fd = open(keyfile, O_RDONLY);
    if (fd >= 0) {
        uint8_t keybuf[64];
        ssize_t n = read(fd, keybuf, sizeof(keybuf));
        close(fd);
        if (n >= 16) {
            int rc = sap_storage_init_with_secret(g_base_root, keybuf, (size_t)n);
            secure_zero(keybuf, sizeof(keybuf));
            return rc;
        }
        secure_zero(keybuf, sizeof(keybuf));
    }
    /* Fail closed: never fall back to a hardcoded seed. */
    g_storage_initialized = false;
    return SAP_STORAGE_ERR_POLICY_FAILED;
}

static void derive_app_keys(const char *app_id, uint8_t out_enc_key[32],
                            uint8_t out_mac_key[32], uint8_t out_fscrypt_raw[64],
                            uint8_t out_id[16]) {
    uint8_t msg[128];
    size_t app_len = strlen(app_id);
    if (app_len > 64) app_len = 64;

    memcpy(msg, "enc:", 4); memcpy(msg + 4, app_id, app_len);
    hmac_sha256(g_master_storage_seed, 32, msg, 4 + app_len, out_enc_key);

    memcpy(msg, "mac:", 4); memcpy(msg + 4, app_id, app_len);
    hmac_sha256(g_master_storage_seed + 32, 32, msg, 4 + app_len, out_mac_key);

    memcpy(msg, "fs1:", 4); memcpy(msg + 4, app_id, app_len);
    hmac_sha256(g_master_storage_seed, 32, msg, 4 + app_len, out_fscrypt_raw);

    memcpy(msg, "fs2:", 4); memcpy(msg + 4, app_id, app_len);
    hmac_sha256(g_master_storage_seed + 32, 32, msg, 4 + app_len, out_fscrypt_raw + 32);

    uint8_t id_buf[32];
    hmac_sha256(out_fscrypt_raw, 64, (const uint8_t *)"fscrypt_v2_id", 13, id_buf);
    memcpy(out_id, id_buf, 16);
    secure_zero(id_buf, sizeof(id_buf));
}

int sap_storage_provision_vault(const char *app_id, uint32_t quota_bytes, sap_app_vault_t *out_vault) {
    if (!app_id || !*app_id || !out_vault) return SAP_STORAGE_ERR_INVALID_PARAM;
    if (!g_storage_initialized) {
        int init_rc = sap_storage_init(NULL);
        if (init_rc != SAP_STORAGE_OK) return init_rc;
    }

    memset(out_vault, 0, sizeof(sap_app_vault_t));
    strncpy(out_vault->app_id, app_id, sizeof(out_vault->app_id) - 1);
    out_vault->quota_bytes = quota_bytes;
    snprintf(out_vault->vault_path, sizeof(out_vault->vault_path), "%.400s/%.64s", g_base_root, app_id);
    if (mkdir(out_vault->vault_path, 0700) != 0 && errno != EEXIST) return SAP_STORAGE_ERR_IO;

    uint8_t enc_key[32], mac_key[32], fscrypt_raw[64];
    derive_app_keys(app_id, enc_key, mac_key, fscrypt_raw, out_vault->master_key_identifier);

    const char *req_env = getenv("SAP_REQUIRE_KERNEL_FSCRYPT");
    bool require_fscrypt = (req_env && strcmp(req_env, "1") == 0);

    int dir_fd = open(out_vault->vault_path, O_RDONLY | O_DIRECTORY);
    if (dir_fd >= 0) {
        size_t arg_sz = sizeof(struct fscrypt_add_key_arg) + 64;
        struct fscrypt_add_key_arg *add_arg = calloc(1, arg_sz);
        if (add_arg) {
            add_arg->key_spec.type = FSCRYPT_KEY_SPEC_TYPE_IDENTIFIER;
            add_arg->raw_size = 64;
            memcpy(add_arg->raw, fscrypt_raw, 64);

            if (ioctl(dir_fd, FS_IOC_ADD_ENCRYPTION_KEY, add_arg) == 0) {
                memcpy(out_vault->master_key_identifier, add_arg->key_spec.u.identifier, FSCRYPT_KEY_IDENTIFIER_SIZE);
                struct fscrypt_policy_v2 policy;
                memset(&policy, 0, sizeof(policy));
                policy.version = FSCRYPT_POLICY_V2;
                policy.contents_encryption_mode = FSCRYPT_MODE_AES_256_XTS;
                policy.filenames_encryption_mode = FSCRYPT_MODE_AES_256_CTS;
                policy.flags = FSCRYPT_POLICY_FLAGS_PAD_32;
                memcpy(policy.master_key_identifier, add_arg->key_spec.u.identifier, FSCRYPT_KEY_IDENTIFIER_SIZE);

                if (ioctl(dir_fd, FS_IOC_SET_ENCRYPTION_POLICY, &policy) == 0) {
                    out_vault->fscrypt_kernel_enforced = true;
                }
            }
            secure_zero(add_arg, arg_sz);
            free(add_arg);
        }
        close(dir_fd);
    }

    secure_zero(enc_key, sizeof(enc_key));
    secure_zero(mac_key, sizeof(mac_key));
    secure_zero(fscrypt_raw, sizeof(fscrypt_raw));

    if (require_fscrypt && !out_vault->fscrypt_kernel_enforced) {
        return SAP_STORAGE_ERR_POLICY_FAILED;
    }
    return SAP_STORAGE_OK;
}

int sap_storage_write_encrypted(const char *app_id, const char *filename, const uint8_t *data, size_t len) {
    if (!app_id || !filename || !data) return SAP_STORAGE_ERR_INVALID_PARAM;
    if (!g_storage_initialized) {
        int init_rc = sap_storage_init(NULL);
        if (init_rc != SAP_STORAGE_OK) return init_rc;
    }

    char filepath[SAP_STORAGE_MAX_PATH];
    snprintf(filepath, sizeof(filepath), "%.300s/%.64s/%.64s", g_base_root, app_id, filename);

    uint8_t enc_key[32], mac_key[32], fscrypt_raw[64], key_id[16];
    derive_app_keys(app_id, enc_key, mac_key, fscrypt_raw, key_id);

    uint8_t iv[16];
    if (csprng_bytes(iv, sizeof(iv)) != 0) {
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_IO;
    }

    uint8_t *ciphertext = malloc(len ? len : 1);
    if (!ciphertext) {
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_IO;
    }

    uint8_t block[32];
    uint32_t counter = 0;
    for (size_t i = 0; i < len; i++) {
        if ((i % 32) == 0) {
            uint8_t ctr_buf[52];
            memcpy(ctr_buf, enc_key, 32);
            memcpy(ctr_buf + 32, iv, 16);
            memcpy(ctr_buf + 48, &counter, 4);
            sha256_hash(ctr_buf, 52, block);
            counter++;
        }
        ciphertext[i] = data[i] ^ block[i % 32];
    }

    uint8_t *mac_buf = malloc(len + 20);
    if (!mac_buf) {
        free(ciphertext);
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_IO;
    }
    memcpy(mac_buf, ciphertext, len);
    memcpy(mac_buf + len, iv, 16);
    uint32_t len32 = (uint32_t)len;
    memcpy(mac_buf + len + 16, &len32, 4);

    uint8_t tag[32];
    hmac_sha256(mac_key, 32, mac_buf, len + 20, tag);
    free(mac_buf);

    int fd = open(filepath, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        free(ciphertext);
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_IO;
    }

    bool write_ok = true;
    if (write(fd, SAP_ENC_MAGIC, SAP_MAGIC_LEN) != SAP_MAGIC_LEN) write_ok = false;
    if (write(fd, iv, 16) != 16) write_ok = false;
    if (write(fd, &len32, 4) != 4) write_ok = false;
    if (len > 0 && write(fd, ciphertext, len) != (ssize_t)len) write_ok = false;
    if (write(fd, tag, 32) != 32) write_ok = false;

    close(fd);
    free(ciphertext);
    secure_zero(enc_key, sizeof(enc_key));
    secure_zero(mac_key, sizeof(mac_key));
    secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
    return write_ok ? SAP_STORAGE_OK : SAP_STORAGE_ERR_IO;
}

int sap_storage_read_encrypted(const char *app_id, const char *filename, uint8_t *out_data, size_t max_len, size_t *out_len) {
    if (!app_id || !filename || !out_data || !out_len) return SAP_STORAGE_ERR_INVALID_PARAM;
    if (!g_storage_initialized) {
        int init_rc = sap_storage_init(NULL);
        if (init_rc != SAP_STORAGE_OK) return init_rc;
    }

    char filepath[SAP_STORAGE_MAX_PATH];
    snprintf(filepath, sizeof(filepath), "%.300s/%.64s/%.64s", g_base_root, app_id, filename);

    int fd = open(filepath, O_RDONLY);
    if (fd < 0) return SAP_STORAGE_ERR_IO;

    char magic[SAP_MAGIC_LEN];
    if (read(fd, magic, SAP_MAGIC_LEN) != SAP_MAGIC_LEN || memcmp(magic, SAP_ENC_MAGIC, SAP_MAGIC_LEN) != 0) {
        close(fd);
        return SAP_STORAGE_ERR_TAMPERED;
    }

    uint8_t iv[16];
    if (read(fd, iv, 16) != 16) { close(fd); return SAP_STORAGE_ERR_IO; }

    uint32_t len32 = 0;
    if (read(fd, &len32, 4) != 4 || len32 > max_len) { close(fd); return SAP_STORAGE_ERR_INVALID_PARAM; }

    uint8_t *ciphertext = malloc(len32 ? len32 : 1);
    if (!ciphertext) { close(fd); return SAP_STORAGE_ERR_IO; }

    if (len32 > 0 && read(fd, ciphertext, len32) != (ssize_t)len32) {
        free(ciphertext); close(fd); return SAP_STORAGE_ERR_IO;
    }

    uint8_t tag[32];
    if (read(fd, tag, 32) != 32) {
        free(ciphertext); close(fd); return SAP_STORAGE_ERR_TAMPERED;
    }
    close(fd);

    uint8_t enc_key[32], mac_key[32], fscrypt_raw[64], key_id[16];
    derive_app_keys(app_id, enc_key, mac_key, fscrypt_raw, key_id);

    uint8_t *mac_buf = malloc(len32 + 20);
    if (!mac_buf) {
        free(ciphertext);
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_IO;
    }
    memcpy(mac_buf, ciphertext, len32);
    memcpy(mac_buf + len32, iv, 16);
    memcpy(mac_buf + len32 + 16, &len32, 4);

    uint8_t computed_tag[32];
    hmac_sha256(mac_key, 32, mac_buf, len32 + 20, computed_tag);
    free(mac_buf);

    if (ct_memcmp(computed_tag, tag, 32) != 0) {
        free(ciphertext);
        secure_zero(enc_key, sizeof(enc_key));
        secure_zero(mac_key, sizeof(mac_key));
        secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
        return SAP_STORAGE_ERR_TAMPERED;
    }

    uint8_t block[32];
    uint32_t counter = 0;
    for (size_t i = 0; i < len32; i++) {
        if ((i % 32) == 0) {
            uint8_t ctr_buf[52];
            memcpy(ctr_buf, enc_key, 32);
            memcpy(ctr_buf + 32, iv, 16);
            memcpy(ctr_buf + 48, &counter, 4);
            sha256_hash(ctr_buf, 52, block);
            counter++;
        }
        out_data[i] = ciphertext[i] ^ block[i % 32];
    }

    *out_len = len32;
    free(ciphertext);
    secure_zero(enc_key, sizeof(enc_key));
    secure_zero(mac_key, sizeof(mac_key));
    secure_zero(fscrypt_raw, sizeof(fscrypt_raw));
    return SAP_STORAGE_OK;
}

int sap_storage_destroy_vault(const char *app_id) {
    if (!app_id) return SAP_STORAGE_ERR_INVALID_PARAM;
    char path[SAP_STORAGE_MAX_PATH];
    snprintf(path, sizeof(path), "%.300s/%.64s", g_base_root, app_id);
    DIR *dir = opendir(path);
    if (dir) {
        struct dirent *ent;
        while ((ent = readdir(dir)) != NULL) {
            if (ent->d_name[0] == '.') continue;
            char file_p[SAP_STORAGE_MAX_PATH];
            snprintf(file_p, sizeof(file_p), "%.300s/%.64s/%.64s", g_base_root, app_id, ent->d_name);
            unlink(file_p);
        }
        closedir(dir);
    }
    rmdir(path);
    return SAP_STORAGE_OK;
}
