/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 FIPS 180-4 SHA-256 with Direct 64-Byte Block Fast-Path
 * (`csrc/core/kont_sha256.h`):
 *   Zero external crypto dependencies. Processes aligned/unaligned 64-byte
 *   blocks directly without byte-by-byte staging while remaining bit-exact
 *   with FIPS 180-4 across arbitrary input lengths and chunk splits.
 */

#ifndef KONT_SHA256_H
#define KONT_SHA256_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t  data[64];
    size_t   datalen;
} kont_sha256_ctx_t;

static const uint32_t KONT_SHA256_K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static inline uint32_t kont_sha_rotr(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static inline void kont_sha256_transform(kont_sha256_ctx_t *ctx, const uint8_t data[64]) {
    uint32_t m[64];
    for (uint32_t i = 0u, j = 0u; i < 16u; ++i, j += 4u) {
        m[i] = ((uint32_t)data[j] << 24) |
               ((uint32_t)data[j + 1u] << 16) |
               ((uint32_t)data[j + 2u] << 8) |
               ((uint32_t)data[j + 3u]);
    }
    for (uint32_t i = 16u; i < 64u; ++i) {
        uint32_t s0 = kont_sha_rotr(m[i - 15u], 7u) ^ kont_sha_rotr(m[i - 15u], 18u) ^ (m[i - 15u] >> 3);
        uint32_t s1 = kont_sha_rotr(m[i - 2u], 17u) ^ kont_sha_rotr(m[i - 2u], 19u) ^ (m[i - 2u] >> 10);
        m[i] = m[i - 16u] + s0 + m[i - 7u] + s1;
    }
    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    uint32_t e = ctx->state[4], f = ctx->state[5], g = ctx->state[6], h = ctx->state[7];
    for (uint32_t i = 0u; i < 64u; ++i) {
        uint32_t S1 = kont_sha_rotr(e, 6u) ^ kont_sha_rotr(e, 11u) ^ kont_sha_rotr(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + KONT_SHA256_K[i] + m[i];
        uint32_t S0 = kont_sha_rotr(a, 2u) ^ kont_sha_rotr(a, 13u) ^ kont_sha_rotr(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

static inline void kont_sha256_init(kont_sha256_ctx_t *ctx) {
    ctx->datalen = 0u;
    ctx->bitlen = 0u;
    ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
    ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
    ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
    ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
}

static inline void kont_sha256_update(kont_sha256_ctx_t *ctx, const uint8_t *data, size_t len) {
    if (!ctx || !data || len == 0u) return;
    if (ctx->datalen > 0u) {
        size_t need = 64u - ctx->datalen;
        if (len < need) {
            memcpy(ctx->data + ctx->datalen, data, len);
            ctx->datalen += len;
            return;
        }
        memcpy(ctx->data + ctx->datalen, data, need);
        kont_sha256_transform(ctx, ctx->data);
        ctx->bitlen += 512ULL;
        ctx->datalen = 0u;
        data += need;
        len -= need;
    }
    while (len >= 64u) {
        kont_sha256_transform(ctx, data);
        ctx->bitlen += 512ULL;
        data += 64u;
        len -= 64u;
    }
    if (len > 0u) {
        memcpy(ctx->data, data, len);
        ctx->datalen = len;
    }
}

static inline void kont_sha256_update_le32(kont_sha256_ctx_t *ctx, uint32_t v) {
    uint8_t b[4];
    b[0] = (uint8_t)(v & 0xffu);
    b[1] = (uint8_t)((v >> 8) & 0xffu);
    b[2] = (uint8_t)((v >> 16) & 0xffu);
    b[3] = (uint8_t)((v >> 24) & 0xffu);
    kont_sha256_update(ctx, b, 4u);
}

static inline void kont_sha256_final(kont_sha256_ctx_t *ctx, uint8_t hash[32]) {
    size_t i = ctx->datalen;
    if (ctx->datalen < 56u) {
        ctx->data[i++] = 0x80u;
        while (i < 56u) ctx->data[i++] = 0x00u;
    } else {
        ctx->data[i++] = 0x80u;
        while (i < 64u) ctx->data[i++] = 0x00u;
        kont_sha256_transform(ctx, ctx->data);
        memset(ctx->data, 0, 56u);
    }
    ctx->bitlen += (uint64_t)ctx->datalen * 8ULL;
    for (int k = 7; k >= 0; --k) {
        ctx->data[56 + (7 - k)] = (uint8_t)((ctx->bitlen >> (k * 8)) & 0xffu);
    }
    kont_sha256_transform(ctx, ctx->data);
    for (uint32_t w = 0u; w < 8u; ++w) {
        hash[w * 4u + 0u] = (uint8_t)((ctx->state[w] >> 24) & 0xffu);
        hash[w * 4u + 1u] = (uint8_t)((ctx->state[w] >> 16) & 0xffu);
        hash[w * 4u + 2u] = (uint8_t)((ctx->state[w] >> 8) & 0xffu);
        hash[w * 4u + 3u] = (uint8_t)(ctx->state[w] & 0xffu);
    }
}

static inline void kont_sha256_bytes(const uint8_t *buf, size_t len, uint8_t out[32]) {
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, buf, len);
    kont_sha256_final(&ctx, out);
}

static inline int kont_consttime_eq32(const uint8_t a[32], const uint8_t b[32]) {
    uint8_t diff = 0u;
    for (uint32_t i = 0u; i < 32u; ++i) diff |= (uint8_t)(a[i] ^ b[i]);
    return diff == 0u;
}

#endif /* KONT_SHA256_H */
