/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H8b: Standalone Pure C11 FIPS 180-4 SHA-256, RFC 2104 HMAC-SHA256,
 * RFC 5869 HKDF-SHA256 Session-Key Derivation & OS CSPRNG
 * (`csrc/core/offheap_session_kdf.c`).
 *
 * Zero `-lcrypto` link dependency (`verify-portable-c11` stays pure POSIX C11).
 * Uses length-prefixed HKDF `info` framing so `(client_did, server_did)` pairs
 * are strictly injective (no concatenation ambiguity, Lean 4 Thm 1).
 */

#include "kont_offheap_session.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void kont_secure_zero(void *p, size_t n) {
    volatile uint8_t *vp = (volatile uint8_t *)p;
    for (size_t i = 0u; i < n; ++i) {
        vp[i] = 0u;
    }
}

/* --- OS CSPRNG (zero OpenSSL dependency, fail-closed on short read) --- */

int32_t kont_oh_random_bytes(uint8_t *out, size_t len) {
    if (len == 0u) {
        return 1;
    }
    if (!out) {
        return 0;
    }
#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__OpenBSD__) || defined(__NetBSD__)
    arc4random_buf(out, len);
    return 1;
#else
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) {
        return 0;
    }
    size_t got = 0u;
    while (got < len) {
        ssize_t n = read(fd, out + got, len - got);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            close(fd);
            kont_secure_zero(out, len);
            return 0;
        }
        if (n == 0) {
            close(fd);
            kont_secure_zero(out, len);
            return 0;
        }
        got += (size_t)n;
    }
    close(fd);
    return 1;
#endif
}

/* --- FIPS 180-4 SHA-256 --- */

static const uint32_t K_SHA256[64] = {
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

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

typedef struct {
    uint32_t h[8];
    uint8_t  buf[64];
    uint64_t total_len;
    size_t   buf_len;
} sha256_ctx_t;

static void sha256_compress(uint32_t h[8], const uint8_t blk[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; ++i) {
        w[i] = kont_oh_read_u32_be(blk + (size_t)i * 4u);
    }
    for (int i = 16; i < 64; ++i) {
        uint32_t s0 = rotr32(w[i - 15], 7u) ^ rotr32(w[i - 15], 18u) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17u) ^ rotr32(w[i - 2], 19u) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
    uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; ++i) {
        uint32_t S1 = rotr32(e, 6u) ^ rotr32(e, 11u) ^ rotr32(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = hh + S1 + ch + K_SHA256[i] + w[i];
        uint32_t S0 = rotr32(a, 2u) ^ rotr32(a, 13u) ^ rotr32(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        hh = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d;
    h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    kont_secure_zero(w, sizeof(w));
}

static void sha256_init(sha256_ctx_t *c) {
    c->h[0] = 0x6a09e667u; c->h[1] = 0xbb67ae85u;
    c->h[2] = 0x3c6ef372u; c->h[3] = 0xa54ff53au;
    c->h[4] = 0x510e527fu; c->h[5] = 0x9b05688cu;
    c->h[6] = 0x1f83d9abu; c->h[7] = 0x5be0cd19u;
    c->total_len = 0ULL;
    c->buf_len = 0u;
}

static void sha256_update(sha256_ctx_t *c, const uint8_t *data, size_t len) {
    if (!data || len == 0u) {
        return;
    }
    c->total_len += (uint64_t)len;
    if (c->buf_len > 0u) {
        size_t take = 64u - c->buf_len;
        if (take > len) take = len;
        memcpy(c->buf + c->buf_len, data, take);
        c->buf_len += take;
        data += take;
        len -= take;
        if (c->buf_len == 64u) {
            sha256_compress(c->h, c->buf);
            c->buf_len = 0u;
        }
    }
    while (len >= 64u) {
        sha256_compress(c->h, data);
        data += 64u;
        len -= 64u;
    }
    if (len > 0u) {
        memcpy(c->buf, data, len);
        c->buf_len = len;
    }
}

static void sha256_final(sha256_ctx_t *c, uint8_t out[32]) {
    uint64_t bits = c->total_len * 8ULL;
    c->buf[c->buf_len++] = 0x80u;
    if (c->buf_len > 56u) {
        memset(c->buf + c->buf_len, 0, 64u - c->buf_len);
        sha256_compress(c->h, c->buf);
        c->buf_len = 0u;
    }
    memset(c->buf + c->buf_len, 0, 56u - c->buf_len);
    kont_oh_write_u64_be(c->buf + 56u, bits);
    sha256_compress(c->h, c->buf);
    for (int i = 0; i < 8; ++i) {
        kont_oh_write_u32_be(out + (size_t)i * 4u, c->h[i]);
    }
    kont_secure_zero(c, sizeof(*c));
}

void kont_oh_sha256(const uint8_t *msg, size_t len, uint8_t out32[KONT_OH_SHA256_BYTES]) {
    sha256_ctx_t c;
    sha256_init(&c);
    sha256_update(&c, msg, len);
    sha256_final(&c, out32);
}

/* --- RFC 2104 HMAC-SHA256 --- */

void kont_oh_hmac_sha256(const uint8_t *key, size_t key_len,
                         const uint8_t *msg, size_t msg_len,
                         uint8_t out32[KONT_OH_SHA256_BYTES]) {
    uint8_t kblk[64], ipad[64], opad[64], inner[32];
    memset(kblk, 0, sizeof(kblk));
    if (key && key_len > 64u) {
        kont_oh_sha256(key, key_len, kblk);
    } else if (key && key_len > 0u) {
        memcpy(kblk, key, key_len);
    }
    for (size_t i = 0u; i < 64u; ++i) {
        ipad[i] = (uint8_t)(kblk[i] ^ 0x36u);
        opad[i] = (uint8_t)(kblk[i] ^ 0x5cu);
    }
    sha256_ctx_t c;
    sha256_init(&c);
    sha256_update(&c, ipad, 64u);
    sha256_update(&c, msg, msg_len);
    sha256_final(&c, inner);

    sha256_init(&c);
    sha256_update(&c, opad, 64u);
    sha256_update(&c, inner, 32u);
    sha256_final(&c, out32);

    kont_secure_zero(kblk, sizeof(kblk));
    kont_secure_zero(ipad, sizeof(ipad));
    kont_secure_zero(opad, sizeof(opad));
    kont_secure_zero(inner, sizeof(inner));
}

/* --- RFC 5869 HKDF-SHA256 (Extract + Expand) --- */

int32_t kont_oh_hkdf_sha256(const uint8_t *salt, size_t salt_len,
                            const uint8_t *ikm, size_t ikm_len,
                            const uint8_t *info, size_t info_len,
                            uint8_t *okm, size_t okm_len) {
    if (!okm || okm_len == 0u || okm_len > 255u * 32u) {
        return 0;
    }
    if ((ikm_len > 0u && !ikm) || (info_len > 0u && !info) || (salt_len > 0u && !salt)) {
        return 0;
    }
    static const uint8_t zero_salt[32] = {0};
    uint8_t prk[32];
    if (!salt || salt_len == 0u) {
        kont_oh_hmac_sha256(zero_salt, 32u, ikm, ikm_len, prk);
    } else {
        kont_oh_hmac_sha256(salt, salt_len, ikm, ikm_len, prk);
    }
    size_t n_blocks = (okm_len + 31u) / 32u;
    uint8_t t_prev[32];
    size_t t_prev_len = 0u;
    size_t pos = 0u;
    uint8_t *tmp = (uint8_t *)malloc(32u + info_len + 1u);
    if (!tmp) {
        kont_secure_zero(prk, sizeof(prk));
        return 0;
    }
    for (size_t i = 1u; i <= n_blocks; ++i) {
        size_t mlen = 0u;
        if (t_prev_len > 0u) {
            memcpy(tmp, t_prev, t_prev_len);
            mlen += t_prev_len;
        }
        if (info_len > 0u) {
            memcpy(tmp + mlen, info, info_len);
            mlen += info_len;
        }
        tmp[mlen++] = (uint8_t)i;
        kont_oh_hmac_sha256(prk, 32u, tmp, mlen, t_prev);
        t_prev_len = 32u;
        size_t take = okm_len - pos;
        if (take > 32u) take = 32u;
        memcpy(okm + pos, t_prev, take);
        pos += take;
    }
    kont_secure_zero(tmp, 32u + info_len + 1u);
    free(tmp);
    kont_secure_zero(t_prev, sizeof(t_prev));
    kont_secure_zero(prk, sizeof(prk));
    return 1;
}

int32_t kont_oh_derive_session_key(const uint8_t *shared_secret, size_t secret_len,
                                   uint64_t rekey_epoch,
                                   const char *client_did, const char *server_did,
                                   const uint8_t client_nonce[KONT_OH_HELLO_NONCE_BYTES],
                                   const uint8_t server_nonce[KONT_OH_HELLO_NONCE_BYTES],
                                   uint8_t out_key32[KONT_OH_KEY_BYTES]) {
    if (!shared_secret || secret_len < 16u || !client_did || !server_did ||
        !client_nonce || !server_nonce || !out_key32 || rekey_epoch == UINT64_MAX) {
        return 0;
    }
    static const char tag[] = "kontinuum-offheap-h8-v1";
    const size_t tag_len = sizeof(tag) - 1u;
    size_t clen = strlen(client_did);
    size_t slen = strlen(server_did);
    if (clen > 0xFFFFu || slen > 0xFFFFu) {
        return 0;
    }
    /* Salt = client_nonce(32) || server_nonce(32). */
    uint8_t salt[64];
    memcpy(salt, client_nonce, 32u);
    memcpy(salt + 32u, server_nonce, 32u);
    /* Info = tag | epoch_be64 | u16(clen) | client_did | u16(slen) | server_did. */
    size_t ilen = tag_len + 8u + 2u + clen + 2u + slen;
    uint8_t *info = (uint8_t *)malloc(ilen);
    if (!info) {
        kont_secure_zero(salt, sizeof(salt));
        return 0;
    }
    size_t p = 0u;
    memcpy(info + p, tag, tag_len); p += tag_len;
    kont_oh_write_u64_be(info + p, rekey_epoch); p += 8u;
    kont_oh_write_u16_be(info + p, (uint16_t)clen); p += 2u;
    if (clen > 0u) { memcpy(info + p, client_did, clen); p += clen; }
    kont_oh_write_u16_be(info + p, (uint16_t)slen); p += 2u;
    if (slen > 0u) { memcpy(info + p, server_did, slen); p += slen; }

    int32_t ok = kont_oh_hkdf_sha256(salt, sizeof(salt), shared_secret, secret_len,
                                     info, ilen, out_key32, KONT_OH_KEY_BYTES);
    kont_secure_zero(info, ilen);
    free(info);
    kont_secure_zero(salt, sizeof(salt));
    return ok;
}

/* RFC 5869 Appendix A.1 Test Case 1 (SHA-256, L=42). */
int32_t kont_oh_hkdf_selftest(void) {
    uint8_t ikm[22];
    memset(ikm, 0x0b, sizeof(ikm));
    static const uint8_t salt[13] = {
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c
    };
    static const uint8_t info[10] = {
        0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9
    };
    static const uint8_t want_okm[42] = {
        0x3c, 0xb2, 0x5f, 0x25, 0xfa, 0xac, 0xd5, 0x7a, 0x90, 0x43, 0x4f, 0x64,
        0xd0, 0x36, 0x2f, 0x2a, 0x2d, 0x2d, 0x0a, 0x90, 0xcf, 0x1a, 0x5a, 0x4c,
        0x5d, 0xb0, 0x2d, 0x56, 0xec, 0xc4, 0xc5, 0xbf, 0x34, 0x00, 0x72, 0x08,
        0xd5, 0xb8, 0x87, 0x18, 0x58, 0x65
    };
    uint8_t got[42];
    if (!kont_oh_hkdf_sha256(salt, sizeof(salt), ikm, sizeof(ikm),
                             info, sizeof(info), got, sizeof(got))) {
        return 0;
    }
    return (memcmp(got, want_okm, sizeof(want_okm)) == 0) ? 1 : 0;
}
