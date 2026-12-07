/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Zero-Dependency Portable FIPS 180-4 SHA-256 Digest Helper for Tamper-Evident
 * Audit Log Hash Chaining (`REQ-IDWR-92`).
 */

#ifndef KONT_IDWR_SHA256_H
#define KONT_IDWR_SHA256_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline uint32_t kont_sha256_rotr(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static inline void kont_sha256_compress(uint32_t st[8], const uint8_t blk[64]) {
    static const uint32_t k[64] = {
        0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
        0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
        0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
        0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
        0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
        0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
        0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
        0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
    };
    uint32_t w[64];
    for (uint32_t i = 0u; i < 16u; ++i) {
        w[i] = ((uint32_t)blk[i * 4u] << 24) | ((uint32_t)blk[i * 4u + 1u] << 16) |
               ((uint32_t)blk[i * 4u + 2u] << 8) | (uint32_t)blk[i * 4u + 3u];
    }
    for (uint32_t i = 16u; i < 64u; ++i) {
        uint32_t s0 = kont_sha256_rotr(w[i - 15u], 7u) ^ kont_sha256_rotr(w[i - 15u], 18u) ^ (w[i - 15u] >> 3);
        uint32_t s1 = kont_sha256_rotr(w[i - 2u], 17u) ^ kont_sha256_rotr(w[i - 2u], 19u) ^ (w[i - 2u] >> 10);
        w[i] = w[i - 16u] + s0 + w[i - 7u] + s1;
    }
    uint32_t a = st[0], b = st[1], c = st[2], d = st[3];
    uint32_t e = st[4], f = st[5], g = st[6], h = st[7];
    for (uint32_t i = 0u; i < 64u; ++i) {
        uint32_t S1 = kont_sha256_rotr(e, 6u) ^ kont_sha256_rotr(e, 11u) ^ kont_sha256_rotr(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + k[i] + w[i];
        uint32_t S0 = kont_sha256_rotr(a, 2u) ^ kont_sha256_rotr(a, 13u) ^ kont_sha256_rotr(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    st[0] += a; st[1] += b; st[2] += c; st[3] += d;
    st[4] += e; st[5] += f; st[6] += g; st[7] += h;
}

static inline void kont_idwr_sha256_hex(const uint8_t *data, size_t len, uint8_t out_hex64[64]) {
    static const char hex[] = "0123456789abcdef";
    uint32_t st[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    uint8_t tail[128];
    size_t full = len & ~(size_t)63u;
    for (size_t off = 0u; off < full; off += 64u) kont_sha256_compress(st, data + off);
    size_t rem = len - full;
    memset(tail, 0, sizeof(tail));
    if (rem > 0u) memcpy(tail, data + full, rem);
    tail[rem] = 0x80u;
    size_t pad_len = (rem < 56u) ? 64u : 128u;
    uint64_t bit_len = (uint64_t)len * 8u;
    for (size_t i = 0u; i < 8u; ++i) tail[pad_len - 1u - i] = (uint8_t)(bit_len >> (i * 8u));
    kont_sha256_compress(st, tail);
    if (pad_len == 128u) kont_sha256_compress(st, tail + 64u);
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t v = st[i];
        out_hex64[i * 8u + 0u] = (uint8_t)hex[(v >> 28) & 0xfu];
        out_hex64[i * 8u + 1u] = (uint8_t)hex[(v >> 24) & 0xfu];
        out_hex64[i * 8u + 2u] = (uint8_t)hex[(v >> 20) & 0xfu];
        out_hex64[i * 8u + 3u] = (uint8_t)hex[(v >> 16) & 0xfu];
        out_hex64[i * 8u + 4u] = (uint8_t)hex[(v >> 12) & 0xfu];
        out_hex64[i * 8u + 5u] = (uint8_t)hex[(v >> 8)  & 0xfu];
        out_hex64[i * 8u + 6u] = (uint8_t)hex[(v >> 4)  & 0xfu];
        out_hex64[i * 8u + 7u] = (uint8_t)hex[v & 0xfu];
    }
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SHA256_H */
