/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-blind portable POSIX C11 primitives: 4-stream Hyper-Connections (HC),
 * zero-centered RMSNorm, Per-Layer Embedding (PLE) Zipf hot/cold strata, and
 * Query-Sparse Attention (QSA) 4-token compressed-key causal indexer.
 */

#if defined(__APPLE__)
#define _DARWIN_C_SOURCE 1
#elif defined(__unix__) || defined(__linux__)
#define _DEFAULT_SOURCE 1
#endif

#include "kont_hotpath_kernels.h"
#include "kont_internal.h"
#include "kont_qwen4_moe.h"
#include "kont_qwen4_qsa_neon.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#if defined(__APPLE__)
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#elif defined(__unix__) || defined(__linux__)
#include <sys/mman.h>
#include <unistd.h>
#endif

#define QWEN4_SM64_GAMMA  0x9E3779B97F4A7C15ULL
#define QWEN4_SM64_M1     0xBF58476D1CE4E5B9ULL
#define QWEN4_SM64_M2     0x94D049BB133111EBULL
#define QWEN4_SM64_PRIME1 10007ULL

/* Canonical SplitMix64 step (adds GAMMA, then MurmurHash3-style finalizer). */
static inline uint64_t qwen4_splitmix64(uint64_t x) {
    uint64_t z = x + QWEN4_SM64_GAMMA;
    z = (z ^ (z >> 30)) * QWEN4_SM64_M1;
    z = (z ^ (z >> 27)) * QWEN4_SM64_M2;
    return z ^ (z >> 31);
}

static int qwen4_is_prime_u64(uint64_t n) {
    if (n < 2ULL) return 0;
    if ((n & 1ULL) == 0ULL) return n == 2ULL;
    if ((n % 3ULL) == 0ULL) return n == 3ULL;
    for (uint64_t d = 5ULL; d <= n / d; d += 6ULL)
        if ((n % d) == 0ULL || (n % (d + 2ULL)) == 0ULL) return 0;
    return 1;
}

static inline uint64_t qwen4_euclid_mod_i64(int64_t m, uint64_t v) {
    int64_t iv = (int64_t)v, r = m % iv;
    return (uint64_t)(r < 0 ? r + iv : r);
}

static inline float qwen4_bf16_to_f32(uint16_t bits) {
    uint32_t u = ((uint32_t)bits) << 16; float f; memcpy(&f, &u, sizeof(f)); return f;
}
static inline float qwen4_sigmoid_f32(float x) { return 1.0f / (1.0f + expf(-x)); }
static inline float qwen4_silu_f32(float x)    { return x / (1.0f + expf(-x)); }
static inline float qwen4_dot_f32(const float *a, const float *b, size_t n) {
    return kont_qwen4_dot_f32_fast(a, b, n);
}

/* ---- 1. Exact SplitMix64 PLE Multipliers & N-Gram Hasher ---- */

int32_t kont_qwen4_ple_init_params(kont_qwen4_ple_params_t *p, uint64_t seed,
                                   uint32_t vocab_size, uint32_t ple_layer_idx) {
    if (!p || vocab_size == 0u) return 0;
    const uint64_t half_bound = (((1ULL << 63) - 1ULL) / (uint64_t)vocab_size) / 2ULL;
    if (half_bound == 0ULL) return 0;
    memset(p, 0, sizeof(*p));
    p->seed = seed; p->vocab_size = vocab_size; p->ple_layer_idx = ple_layer_idx;
    for (uint32_t i = 0u; i < KONT_QWEN4_PLE_NGRAM_SIZE; ++i) {
        const uint64_t x = seed + QWEN4_SM64_PRIME1 * (uint64_t)ple_layer_idx
                         + QWEN4_SM64_GAMMA * (uint64_t)(i + 1u);
        p->multipliers[i] = 2ULL * (qwen4_splitmix64(x) % half_bound) + 1ULL;
    }
    uint64_t cand = KONT_QWEN4_PLE_VOCAB_BASE | 1ULL, offset = 0ULL;
    for (uint32_t h = 0u; h < KONT_QWEN4_PLE_TOTAL_HEADS; ++h) {
        while (!qwen4_is_prime_u64(cand)) cand += 2ULL;
        p->head_vocab_sizes[h] = cand;
        p->head_offsets[h]     = offset;
        offset += cand;
        cand += 2ULL;
    }
    p->unpadded_rows = offset;
    p->total_rows = ((offset + KONT_QWEN4_PLE_DIVISIBLE_BY - 1ULL) /
                     KONT_QWEN4_PLE_DIVISIBLE_BY) * KONT_QWEN4_PLE_DIVISIBLE_BY;
    return 1;
}

int32_t kont_qwen4_ple_hash_token(const kont_qwen4_ple_params_t *p, int64_t x_t, int64_t x_tm1,
                                  int64_t x_tm2, int64_t eos_id,
                                  uint64_t out_row_idx[KONT_QWEN4_PLE_TOTAL_HEADS]) {
    if (!p || !out_row_idx) return 0;
    const int64_t s0 = (x_t < 0) ? eos_id : x_t;
    const int64_t s1 = (x_tm1 < 0) ? eos_id : x_tm1;
    const int64_t s2 = (s1 == eos_id || x_tm2 < 0) ? eos_id : x_tm2;
    const int64_t mix2 = (int64_t)((uint64_t)s0 * p->multipliers[0]) ^
                         (int64_t)((uint64_t)s1 * p->multipliers[1]);
    const int64_t mix3 = mix2 ^ (int64_t)((uint64_t)s2 * p->multipliers[2]);
    for (uint32_t h = 0u; h < KONT_QWEN4_PLE_TOTAL_HEADS; ++h) {
        if (p->head_vocab_sizes[h] == 0ULL) return 0;
        const int64_t m = (h < KONT_QWEN4_PLE_HEADS_PER_NGRAM) ? mix2 : mix3;
        out_row_idx[h] = qwen4_euclid_mod_i64(m, p->head_vocab_sizes[h]) + p->head_offsets[h];
    }
    return 1;
}

/* ---- 2. Stratified PLE Cold-Strata Cache (`kont_qwen4_ple_strata_t`) ---- */

struct kont_qwen4_ple_strata {
    uint64_t    n_rows, row_bytes, hot_cap_bytes, mmap_bytes;
    uint32_t    head_dim, hot_cap_slots, hot_count, hot_alloc, ht_cap;
    uint16_t   *hot_bf16;
    uint64_t   *ht_keys;
    uint32_t   *ht_vals;
    const void *mmap_base;
    int         mmap_fd;
    uint64_t    hot_hits, cold_reads, cold_prefetches, prefetch_skipped_hot, hot_cap_rejects;
    uint64_t    prefetch_skipped_dup, prefetch_throttled;
};

static int64_t ple_strata_find_hot(const kont_qwen4_ple_strata_t *s, uint64_t row_idx) {
    if (s->ht_cap == 0u || s->hot_count == 0u) return -1;
    const uint32_t mask = s->ht_cap - 1u;
    uint32_t pos = (uint32_t)(qwen4_splitmix64(row_idx) & (uint64_t)mask);
    for (uint32_t probe = 0u; probe < s->ht_cap; ++probe) {
        if (s->ht_keys[pos] == row_idx)    return (int64_t)s->ht_vals[pos];
        if (s->ht_keys[pos] == UINT64_MAX) return -1;
        pos = (pos + 1u) & mask;
    }
    return -1;
}

static int ple_strata_ensure_cap(kont_qwen4_ple_strata_t *s, uint32_t needed) {
    if (needed <= s->hot_alloc && (uint64_t)needed * 2ULL <= (uint64_t)s->ht_cap) return 1;
    uint32_t na = (s->hot_alloc == 0u) ? 64u : (s->hot_alloc * 2u);
    if (na < needed) na = needed;
    if (na > s->hot_cap_slots) na = s->hot_cap_slots;
    uint32_t nh = (s->ht_cap == 0u) ? 16u : s->ht_cap;
    while ((uint64_t)nh < (uint64_t)na * 2ULL) { if (nh > (UINT32_MAX >> 1)) return 0; nh <<= 1; }
    if (na > s->hot_alloc) {
        uint16_t *nb = (uint16_t *)realloc(s->hot_bf16, (size_t)na * (size_t)s->head_dim * sizeof(uint16_t));
        if (!nb) return 0;
        s->hot_bf16 = nb; s->hot_alloc = na;
    }
    if (nh > s->ht_cap) {
        uint64_t *nk = (uint64_t *)malloc((size_t)nh * sizeof(uint64_t));
        uint32_t *nv = (uint32_t *)malloc((size_t)nh * sizeof(uint32_t));
        if (!nk || !nv) { free(nk); free(nv); return 0; }
        for (uint32_t i = 0u; i < nh; ++i) nk[i] = UINT64_MAX;
        for (uint32_t i = 0u; i < s->ht_cap; ++i) {
            if (s->ht_keys[i] == UINT64_MAX) continue;
            uint32_t pos = (uint32_t)(qwen4_splitmix64(s->ht_keys[i]) & (uint64_t)(nh - 1u));
            while (nk[pos] != UINT64_MAX) pos = (pos + 1u) & (nh - 1u);
            nk[pos] = s->ht_keys[i]; nv[pos] = s->ht_vals[i];
        }
        free(s->ht_keys); free(s->ht_vals);
        s->ht_keys = nk; s->ht_vals = nv; s->ht_cap = nh;
    }
    return 1;
}

static void ple_advise_madvise(const void *base, uint64_t off, uint64_t len) {
#if defined(__unix__) || defined(__APPLE__)
    if (!base || len == 0ULL) return;
    const long psz_l = sysconf(_SC_PAGESIZE);
    if (psz_l < 4096L) return;
    const uintptr_t psz = (uintptr_t)psz_l, raw = (uintptr_t)((const uint8_t *)base + off);
    const uintptr_t lo = raw & ~(psz - 1u), hi = (raw + (uintptr_t)len + psz - 1u) & ~(psz - 1u);
    if (hi > lo) (void)madvise((void *)lo, (size_t)(hi - lo), MADV_WILLNEED);
#else
    (void)base; (void)off; (void)len;
#endif
}

kont_qwen4_ple_strata_t *kont_qwen4_ple_strata_create(uint64_t n_rows, uint32_t head_dim,
                                                      uint64_t hot_cap_bytes, const void *mmap_base,
                                                      uint64_t mmap_bytes, int mmap_fd) {
    if (n_rows == 0ULL || head_dim == 0u) return NULL;
    const uint64_t rb = (uint64_t)head_dim * sizeof(uint16_t);
    if (n_rows > UINT64_MAX / rb) return NULL;
    kont_qwen4_ple_strata_t *s = (kont_qwen4_ple_strata_t *)calloc(1u, sizeof(*s));
    if (!s) return NULL;
    const uint64_t slots = hot_cap_bytes / rb;
    s->n_rows = n_rows; s->head_dim = head_dim; s->row_bytes = rb;
    s->hot_cap_bytes = hot_cap_bytes;
    s->hot_cap_slots = (slots > (uint64_t)(UINT32_MAX - 1u)) ? (UINT32_MAX - 1u) : (uint32_t)slots;
    s->mmap_base = mmap_base; s->mmap_bytes = mmap_bytes; s->mmap_fd = mmap_fd;
    return s;
}

void kont_qwen4_ple_strata_destroy(kont_qwen4_ple_strata_t *s) {
    if (!s) return;
    free(s->hot_bf16); free(s->ht_keys); free(s->ht_vals); free(s);
}

int32_t kont_qwen4_ple_strata_pin_hot_row(kont_qwen4_ple_strata_t *s,
                                          uint64_t row_idx, const uint16_t *bf16_row) {
    if (!s || !bf16_row || row_idx >= s->n_rows || row_idx == UINT64_MAX) return 0;
    const int64_t ex = ple_strata_find_hot(s, row_idx);
    if (ex >= 0) {
        memcpy(s->hot_bf16 + (size_t)ex * (size_t)s->head_dim, bf16_row, (size_t)s->row_bytes);
        return 1;
    }
    if (s->hot_count >= s->hot_cap_slots ||
        ((uint64_t)s->hot_count + 1ULL) * s->row_bytes > s->hot_cap_bytes) {
        s->hot_cap_rejects++;
        return 0;
    }
    if (!ple_strata_ensure_cap(s, s->hot_count + 1u)) return 0;
    const uint32_t slot = s->hot_count++, mask = s->ht_cap - 1u;
    memcpy(s->hot_bf16 + (size_t)slot * (size_t)s->head_dim, bf16_row, (size_t)s->row_bytes);
    uint32_t pos = (uint32_t)(qwen4_splitmix64(row_idx) & (uint64_t)mask);
    while (s->ht_keys[pos] != UINT64_MAX) pos = (pos + 1u) & mask;
    s->ht_keys[pos] = row_idx; s->ht_vals[pos] = slot;
    return 1;
}

static void ple_advise_row(const kont_qwen4_ple_strata_t *s, uint64_t off, uint64_t len) {
#if defined(__APPLE__)
    if (s->mmap_fd >= 0) {
        struct radvisory ra = { (off_t)off, (len > (uint64_t)0x7FFFFFFFu) ? 0x7FFFFFFF : (int)len };
        (void)fcntl(s->mmap_fd, F_RDADVISE, &ra);
    } else ple_advise_madvise(s->mmap_base, off, len);
#else
    ple_advise_madvise(s->mmap_base, off, len);
#endif
}

uint32_t kont_qwen4_ple_strata_prefetch_capped(kont_qwen4_ple_strata_t *s,
                                               const uint64_t *row_idx, uint32_t n,
                                               uint32_t max_cold) {
    if (!s || !row_idx || n == 0u) return 0u;
    const uint32_t cap = (max_cold > KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP)
                         ? KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP : max_cold;
    uint64_t seen[KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP];
    uint32_t n_seen = 0u, issued = 0u;
    for (uint32_t i = 0u; i < n; ++i) {
        const uint64_t r = row_idx[i];
        if (r >= s->n_rows) continue;
        if (ple_strata_find_hot(s, r) >= 0) { s->prefetch_skipped_hot++; continue; }
        int dup = 0;
        for (uint32_t j = 0u; j < n_seen; ++j) {
            if (seen[j] == r) { dup = 1; break; }
        }
        if (dup) { s->prefetch_skipped_dup++; continue; }
        if (issued >= cap) { s->prefetch_throttled++; continue; }
        const uint64_t off = r * s->row_bytes, len = s->row_bytes;
        if (off > s->mmap_bytes || len > s->mmap_bytes - off) continue;
        ple_advise_row(s, off, len);
        seen[n_seen++] = r;
        s->cold_prefetches++;
        issued++;
    }
    return issued;
}

uint32_t kont_qwen4_ple_strata_prefetch(kont_qwen4_ple_strata_t *s,
                                        const uint64_t *row_idx, uint32_t n) {
    return kont_qwen4_ple_strata_prefetch_capped(s, row_idx, n, KONT_QWEN4_PLE_DEFAULT_PREFETCH_Q_CAP);
}

uint32_t kont_qwen4_ple_strata_prefetch_wave(kont_qwen4_ple_strata_t *s,
                                             const uint64_t *row_idx, uint32_t n,
                                             uint32_t prefetch_q_cap, int32_t *out_throttled) {
    if (out_throttled) *out_throttled = 0;
    if (!s || !row_idx || n == 0u) return 0u;
    uint32_t hcap = 16u;
    while ((uint64_t)hcap < (uint64_t)n * 2ULL) {
        if (hcap > (UINT32_MAX >> 1)) return 0u;
        hcap <<= 1;
    }
    uint64_t stack_seen[256];
    uint64_t *seen = (hcap <= 256u) ? stack_seen : (uint64_t *)malloc((size_t)hcap * sizeof(uint64_t));
    if (!seen) return 0u;
    for (uint32_t i = 0u; i < hcap; ++i) seen[i] = UINT64_MAX;
    const uint32_t mask = hcap - 1u;
    uint32_t issued = 0u;
    for (uint32_t i = 0u; i < n; ++i) {
        const uint64_t r = row_idx[i];
        if (r >= s->n_rows || r == UINT64_MAX) continue;
        uint32_t pos = (uint32_t)(qwen4_splitmix64(r) & (uint64_t)mask);
        int dup = 0;
        while (seen[pos] != UINT64_MAX) {
            if (seen[pos] == r) { dup = 1; break; }
            pos = (pos + 1u) & mask;
        }
        if (dup) continue;
        seen[pos] = r;
        if (ple_strata_find_hot(s, r) >= 0) { s->prefetch_skipped_hot++; continue; }
        const uint64_t off = r * s->row_bytes, len = s->row_bytes;
        if (off > s->mmap_bytes || len > s->mmap_bytes - off) continue;
        if (issued >= prefetch_q_cap) {
            if (out_throttled) *out_throttled = 1;
            break;
        }
        ple_advise_row(s, off, len);
        s->cold_prefetches++;
        issued++;
    }
    if (seen != stack_seen) free(seen);
    return issued;
}

typedef struct { uint64_t hi, lo; } q4_u128_t;
static inline q4_u128_t q4_u128_add64(q4_u128_t a, uint64_t b) {
    const uint64_t lo = a.lo + b;
    return (q4_u128_t){ a.hi + ((lo < a.lo) ? 1ULL : 0ULL), lo };
}
static inline q4_u128_t q4_u128_mul_u32(q4_u128_t a, uint32_t b) {
    const uint64_t lo0 = (a.lo & 0xFFFFFFFFULL) * (uint64_t)b;
    const uint64_t lo1 = (a.lo >> 32) * (uint64_t)b + (lo0 >> 32);
    return (q4_u128_t){ a.hi * (uint64_t)b + (lo1 >> 32), (lo1 << 32) | (lo0 & 0xFFFFFFFFULL) };
}

int32_t kont_qwen4_moe_spec_admissible(uint32_t U, uint32_t A, uint32_t k,
                                       uint64_t bS, uint64_t bE, uint64_t bDraft) {
    if (A == 0u) return 0;
    const q4_u128_t lhs = q4_u128_add64(q4_u128_add64(q4_u128_mul_u32((q4_u128_t){ 0ULL, bE }, U), bS), bDraft);
    const q4_u128_t rhs = q4_u128_mul_u32(q4_u128_add64(q4_u128_mul_u32((q4_u128_t){ 0ULL, bE }, k), bS), A);
    return (lhs.hi < rhs.hi || (lhs.hi == rhs.hi && lhs.lo < rhs.lo)) ? 1 : 0;
}

int32_t kont_qwen4_ple_strata_gather_f32(kont_qwen4_ple_strata_t *s,
                                         const uint64_t row_idx[KONT_QWEN4_PLE_TOTAL_HEADS],
                                         float *out_f32) {
    if (!s || !row_idx || !out_f32) return 0;
    const uint32_t hd = s->head_dim;
    for (uint32_t h = 0u; h < KONT_QWEN4_PLE_TOTAL_HEADS; ++h) {
        const uint64_t r = row_idx[h];
        if (r >= s->n_rows) return 0;
        const uint8_t *src = NULL;
        const int64_t slot = ple_strata_find_hot(s, r);
        if (slot >= 0) {
            src = (const uint8_t *)(s->hot_bf16 + (size_t)slot * (size_t)hd);
            s->hot_hits++;
        } else {
            const uint64_t off = r * s->row_bytes;
            if (!s->mmap_base || off > s->mmap_bytes || s->row_bytes > s->mmap_bytes - off) return 0;
            src = (const uint8_t *)s->mmap_base + off;
            s->cold_reads++;
        }
        float *dst = out_f32 + (size_t)h * (size_t)hd;
        for (uint32_t d = 0u; d < hd; ++d) {
            uint16_t bits; memcpy(&bits, src + (size_t)d * sizeof(uint16_t), sizeof(bits));
            dst[d] = qwen4_bf16_to_f32(bits);
        }
    }
    return 1;
}

void kont_qwen4_ple_strata_get_stats(const kont_qwen4_ple_strata_t *s, kont_qwen4_ple_stats_t *st) {
    if (!s || !st) return;
    *st = (kont_qwen4_ple_stats_t){
        s->n_rows, s->head_dim, s->hot_count, s->hot_cap_slots,
        (uint64_t)s->hot_count * s->row_bytes, s->hot_cap_bytes,
        s->hot_hits, s->cold_reads, s->cold_prefetches,
        s->prefetch_skipped_hot, s->hot_cap_rejects,
        s->prefetch_skipped_dup, s->prefetch_throttled
    };
}

/* ---- 3. 4-Stream Hyper-Connections & Zero-Centered Group-RMSNorm ---- */

void kont_qwen4_rmsnorm_zero_centered_f32(const float *x, const float *w, float *out,
                                          uint32_t n_streams, uint32_t H, float eps) {
    if (!x || !out || n_streams == 0u || H == 0u) return;
    const float inv_h = 1.0f / (float)H;
    for (uint32_t s = 0u; s < n_streams; ++s) {
        const float *xs = x + (size_t)s * (size_t)H, *ws = w ? (w + (size_t)s * (size_t)H) : NULL;
        float *os = out + (size_t)s * (size_t)H;
        const float ir = 1.0f / sqrtf(qwen4_dot_f32(xs, xs, (size_t)H) * inv_h + eps);
        for (uint32_t i = 0u; i < H; ++i) os[i] = xs[i] * ir * (ws ? (1.0f + ws[i]) : 1.0f);
    }
}

int32_t kont_qwen4_hc_pre_mix_f32(const float *h_4H, const float *hc_norm_w,
                                  const float *w_down, const float *w_up, const float *w_inject,
                                  uint32_t H, uint32_t lowrank, float eps,
                                  float *out_x_H, float *out_alpha_4) {
    if (!h_4H || !hc_norm_w || !w_down || !w_up || !out_x_H || H == 0u || lowrank == 0u) return 0;
    const size_t CH = (size_t)KONT_QWEN4_HC_COUNT * (size_t)H, need = CH + (size_t)lowrank;
    float stack_buf[2048];
    float *heap_buf = (need > 2048u) ? (float *)malloc(need * sizeof(float)) : NULL;
    if (need > 2048u && !heap_buf) return 0;
    float *hh = heap_buf ? heap_buf : stack_buf, *act = hh + CH;

    kont_qwen4_rmsnorm_zero_centered_f32(h_4H, hc_norm_w, hh, KONT_QWEN4_HC_COUNT, H, eps);
    for (uint32_t r = 0u; r < lowrank; ++r)
        act[r] = qwen4_silu_f32(0.25f * qwen4_dot_f32(w_down + (size_t)r * CH, hh, CH));
    for (uint32_t i = 0u; i < H; ++i) out_x_H[i] = 0.0f;
    for (uint32_t c = 0u; c < KONT_QWEN4_HC_COUNT; ++c) {
        const size_t base = (size_t)c * (size_t)H;
        for (uint32_t i = 0u; i < H; ++i) {
            const float u = qwen4_dot_f32(w_up + (base + (size_t)i) * (size_t)lowrank, act, lowrank);
            out_x_H[i] += qwen4_sigmoid_f32(u) * hh[base + (size_t)i];
        }
    }
    for (uint32_t i = 0u; i < H; ++i) out_x_H[i] *= 0.25f;
    if (w_inject && out_alpha_4)
        for (uint32_t c = 0u; c < KONT_QWEN4_HC_COUNT; ++c)
            out_alpha_4[c] = 2.0f * qwen4_sigmoid_f32(0.25f * qwen4_dot_f32(w_inject + (size_t)c * CH, hh, CH));
    free(heap_buf);
    return 1;
}

void kont_qwen4_hc_post_inject_f32(float *h_4H, const float *y_H, const float *alpha_4, uint32_t H) {
    if (!h_4H || !y_H || !alpha_4 || H == 0u) return;
    kont_qwen4_hc_post_inject_fast(h_4H, y_H, alpha_4, H);
}

int32_t kont_qwen4_hc_final_collapse_f32(const float *h_4H, const float *hc_norm_w,
                                         const float *w_down, const float *w_up,
                                         uint32_t H, uint32_t lowrank, float eps, float *out_x_H) {
    return kont_qwen4_hc_pre_mix_f32(h_4H, hc_norm_w, w_down, w_up, NULL, H, lowrank, eps, out_x_H, NULL);
}

/* ---- 4. QSA 4-Token Compressed-Key Block-Average Top-K Causal Indexer ---- */

void kont_qwen4_qsa_compress_block_f32(const float *k_4xD, const float *k_ln_w, uint32_t D,
                                       uint32_t rotary_dim, uint32_t block_start_pos,
                                       float rope_theta, float eps, float *out_k_bar_D) {
    if (!k_4xD || !out_k_bar_D || D == 0u) return;
    const size_t Ds = (size_t)D;
    for (uint32_t d = 0u; d < D; ++d)
        out_k_bar_D[d] = 0.25f * (k_4xD[d] + k_4xD[Ds + d] + k_4xD[2u * Ds + d] + k_4xD[3u * Ds + d]);
    kont_qwen4_rmsnorm_zero_centered_f32(out_k_bar_D, k_ln_w, out_k_bar_D, 1u, D, eps);
    const uint32_t rdim = ((rotary_dim <= D) ? rotary_dim : D) & ~1u, half = rdim / 2u;
    if (half == 0u || rope_theta <= 0.0f) return;
    for (uint32_t p = 0u; p < half; ++p) {
        const float ang = (float)((double)block_start_pos /
                                  pow((double)rope_theta, (2.0 * (double)p) / (double)rdim));
        const float c = cosf(ang), s = sinf(ang), x0 = out_k_bar_D[p], x1 = out_k_bar_D[p + half];
        out_k_bar_D[p] = x0 * c - x1 * s;
        out_k_bar_D[p + half] = x0 * s + x1 * c;
    }
}

typedef struct { float score; uint32_t idx; } qsa_cand_t;

static inline int qsa_cand_better(qsa_cand_t a, qsa_cand_t b) {
    const int an = isnan(a.score), bn = isnan(b.score);
    if (an || bn) return (!an && bn) || (an && bn && a.idx < b.idx);
    return (a.score > b.score) || (a.score == b.score && a.idx < b.idx);
}

static void qsa_heap_push(qsa_cand_t *h, uint32_t *hsz, uint32_t cap, qsa_cand_t cand) {
    if (*hsz < cap) {
        uint32_t pos = (*hsz)++;
        h[pos] = cand;
        while (pos > 0u) {
            const uint32_t par = (pos - 1u) / 2u;
            if (!qsa_cand_better(h[par], h[pos])) break;
            const qsa_cand_t t = h[par]; h[par] = h[pos]; h[pos] = t;
            pos = par;
        }
    } else if (qsa_cand_better(cand, h[0])) {
        h[0] = cand;
        for (uint32_t pos = 0u;;) {
            const uint32_t l = 2u * pos + 1u, r = l + 1u;
            uint32_t w = pos;
            if (l < *hsz && qsa_cand_better(h[w], h[l])) w = l;
            if (r < *hsz && qsa_cand_better(h[w], h[r])) w = r;
            if (w == pos) break;
            const qsa_cand_t t = h[pos]; h[pos] = h[w]; h[w] = t;
            pos = w;
        }
    }
}

static int qsa_cmp_u32_asc(const void *a, const void *b) {
    const uint32_t va = *(const uint32_t *)a, vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}

static void qsa_score_pool_task(void *arg, uint32_t worker_id,
                                uint32_t task_lo, uint32_t task_hi) {
    (void)worker_id;
    kont_qwen4_qsa_score_range((const kont_qwen4_qsa_par_ctx_t *)arg, task_lo, task_hi);
}

static inline uint32_t qsa_emit_blk(uint32_t g, uint32_t valid_len,
                                    uint32_t *out, uint32_t out_n, uint32_t max_out) {
    const uint32_t base = g * KONT_QWEN4_QSA_COMPRESS_RATIO;
    for (uint32_t j = 0u; j < KONT_QWEN4_QSA_COMPRESS_RATIO; ++j)
        if (base + j < valid_len && out_n < max_out) out[out_n++] = base + j;
    return out_n;
}

uint32_t kont_qwen4_qsa_index_select(const float *q_idx_HxD, const float *k_bars_GxD,
                                     uint32_t n_q_heads, uint32_t D, uint32_t n_complete_blocks,
                                     uint32_t valid_len, uint32_t s_sink, uint32_t s_local,
                                     uint32_t block_budget, uint32_t *out_tok_indices,
                                     uint32_t max_out) {
    if (!out_tok_indices || max_out == 0u || valid_len == 0u) return 0u;
    /* C9b Dense Bypass: emit [0..valid_len-1] directly without indexer scoring. */
    if ((uint64_t)valid_len <= (uint64_t)block_budget * (uint64_t)KONT_QWEN4_QSA_COMPRESS_RATIO) {
        const uint32_t lim = (valid_len < max_out) ? valid_len : max_out;
        for (uint32_t tok = 0u; tok < lim; ++tok) out_tok_indices[tok] = tok;
        return lim;
    }
    const uint32_t causal = valid_len / KONT_QWEN4_QSA_COMPRESS_RATIO;
    const uint32_t G = (n_complete_blocks < causal) ? n_complete_blocks : causal;
    /* C3 Thm 3 (`QsaSparseTreeAttentionSafety.lean`): reserve slots for the
     * uncompressed tail inside `max_out` AND cap full blocks at `<= 511` when
     * an incomplete tail exists, preventing eviction of the query token. */
    const uint32_t tail_len = valid_len - G * KONT_QWEN4_QSA_COMPRESS_RATIO;
    const uint32_t tail_reserve = (tail_len < max_out) ? tail_len : max_out;
    const uint32_t max_full_blocks = (max_out - tail_reserve) / KONT_QWEN4_QSA_COMPRESS_RATIO;
    const uint32_t tail_budget = (tail_len != 0u)
        ? ((block_budget > 0u) ? ((block_budget - 1u < 511u) ? (block_budget - 1u) : 511u) : 0u)
        : block_budget;
    const uint32_t eff_budget = (tail_budget < max_full_blocks) ? tail_budget : max_full_blocks;
    uint32_t out_n = 0u;
    if (G > 0u && eff_budget > 0u) {
        if (!q_idx_HxD || !k_bars_GxD || n_q_heads == 0u || D == 0u) return 0u;
        if (G <= eff_budget) {
            for (uint32_t g = 0u; g < G; ++g)
                out_n = qsa_emit_blk(g, valid_len, out_tok_indices, out_n, max_out);
        } else {
            uint32_t sink_end = (s_sink < eff_budget) ? s_sink : eff_budget;
            if (sink_end > G) sink_end = G;
            uint32_t local_cnt = (s_local < eff_budget - sink_end) ? s_local : (eff_budget - sink_end);
            if (local_cnt > G - sink_end) local_cnt = G - sink_end;
            const uint32_t local_start = G - local_cnt, topk_k = eff_budget - sink_end - local_cnt;
            for (uint32_t g = 0u; g < sink_end; ++g)
                out_n = qsa_emit_blk(g, valid_len, out_tok_indices, out_n, max_out);
            if (topk_k > 0u && local_start > sink_end) {
                qsa_cand_t stack_h[512];
                uint32_t   stack_s[512];
                qsa_cand_t *heap = (topk_k > 512u) ? (qsa_cand_t *)malloc((size_t)topk_k * sizeof(*heap)) : stack_h;
                uint32_t   *sel  = (topk_k > 512u) ? (uint32_t *)malloc((size_t)topk_k * sizeof(*sel))    : stack_s;
                if (!heap || !sel) { if (topk_k > 512u) { free(heap); free(sel); } return 0u; }
                const float inv_sd = 1.0f / sqrtf((float)D);
                const uint32_t n_mid = local_start - sink_end;
                const uint64_t work_ops = (uint64_t)n_mid * (uint64_t)n_q_heads * (uint64_t)D;
                uint32_t hsz = 0u;
                if (kont_par_qsa_should_parallel(n_mid, work_ops, 1048576ULL)) {
                    float stack_sc[4096];
                    float *scores = (n_mid > 4096u) ? (float *)malloc((size_t)n_mid * sizeof(float)) : stack_sc;
                    if (scores) {
                        kont_qwen4_qsa_par_ctx_t qctx = {
                            q_idx_HxD, k_bars_GxD, scores, sink_end, n_q_heads, D, inv_sd
                        };
                        kont_cpu_pool_parallel_for_tasks_ex(qsa_score_pool_task, &qctx,
                                                            n_mid, work_ops, 1048576ULL, 0u, 0);
                        for (uint32_t idx = 0u; idx < n_mid; ++idx) {
                            qsa_heap_push(heap, &hsz, topk_k, (qsa_cand_t){ scores[idx], sink_end + idx });
                        }
                        if (n_mid > 4096u) free(scores);
                    } else {
                        for (uint32_t g = sink_end; g < local_start; ++g) {
                            const float *kg = k_bars_GxD + (size_t)g * (size_t)D;
                            const float sc = kont_qwen4_qsa_score_block_fast(q_idx_HxD, kg, n_q_heads, D);
                            qsa_heap_push(heap, &hsz, topk_k, (qsa_cand_t){ sc * inv_sd, g });
                        }
                    }
                } else {
                    for (uint32_t g = sink_end; g < local_start; ++g) {
                        const float *kg = k_bars_GxD + (size_t)g * (size_t)D;
                        const float sc = kont_qwen4_qsa_score_block_fast(q_idx_HxD, kg, n_q_heads, D);
                        qsa_heap_push(heap, &hsz, topk_k, (qsa_cand_t){ sc * inv_sd, g });
                    }
                }
                for (uint32_t i = 0u; i < hsz; ++i) sel[i] = heap[i].idx;
                qsort(sel, (size_t)hsz, sizeof(uint32_t), qsa_cmp_u32_asc);
                for (uint32_t i = 0u; i < hsz; ++i)
                    out_n = qsa_emit_blk(sel[i], valid_len, out_tok_indices, out_n, max_out);
                if (topk_k > 512u) { free(heap); free(sel); }
            }
            for (uint32_t g = local_start; g < G; ++g)
                out_n = qsa_emit_blk(g, valid_len, out_tok_indices, out_n, max_out);
        }
    }
    for (uint32_t tok = G * KONT_QWEN4_QSA_COMPRESS_RATIO; tok < valid_len && out_n < max_out; ++tok)
        out_tok_indices[out_n++] = tok;
    return out_n;
}

/* ---- 5. Built-In Portable 0-ULP Self-Verifier ---- */

static int verify_ple_0ulp(void) {
    static const uint64_t exp_m[3] = { 23703573157769ULL, 20109073645365ULL, 8052911324071ULL };
    static const uint64_t exp_v[16] = {
        10000019ULL, 10000079ULL, 10000103ULL, 10000121ULL, 10000139ULL, 10000141ULL, 10000169ULL, 10000189ULL,
        10000223ULL, 10000229ULL, 10000247ULL, 10000253ULL, 10000261ULL, 10000271ULL, 10000303ULL, 10000339ULL
    };
    kont_qwen4_ple_params_t p;
    if (!kont_qwen4_ple_init_params(&p, 1234ULL, 248320u, 0u) ||
        memcmp(p.multipliers, exp_m, sizeof(exp_m)) != 0 ||
        memcmp(p.head_vocab_sizes, exp_v, sizeof(exp_v)) != 0 ||
        p.unpadded_rows != 160003086ULL || p.total_rows != 160003584ULL) return 0;
    uint64_t off = 0ULL;
    for (uint32_t h = 0u; h < 16u; ++h) { if (p.head_offsets[h] != off) return 0; off += exp_v[h]; }
    if (p.head_offsets[15] != 150002747ULL) return 0;

    uint64_t r1[16], r2[16], ra[16], rb[16];
    if (!kont_qwen4_ple_hash_token(&p, 42, 248044, 99999, 248044, r1) ||
        !kont_qwen4_ple_hash_token(&p, 42, 248044, 248044, 248044, r2) ||
        memcmp(r1, r2, sizeof(r1)) != 0 ||
        !kont_qwen4_ple_hash_token(&p, 42, 17, 99999, 248044, ra) ||
        !kont_qwen4_ple_hash_token(&p, 42, 17, 12345, 248044, rb) ||
        memcmp(ra, rb, 8u * sizeof(uint64_t)) != 0) return 0;
    int tri_diff = 0;
    for (uint32_t h = 8u; h < 16u; ++h) {
        if (ra[h] != rb[h]) tri_diff = 1;
        if (ra[h] < p.head_offsets[h] || ra[h] >= p.head_offsets[h] + exp_v[h]) return 0;
    }
    if (!tri_diff || qwen4_euclid_mod_i64(-1LL, 10000019ULL) != 10000018ULL) return 0;

    uint16_t flat[64 * 16];
    for (uint32_t i = 0u; i < 1024u; ++i)
        flat[i] = (uint16_t)(0x3F80u + ((i * 37u) & 0x03FFu) - ((i & 1u) ? 0x8000u : 0u));
    kont_qwen4_ple_strata_t *s = kont_qwen4_ple_strata_create(64ULL, 16u, 128ULL, flat, sizeof(flat), -1);
    if (!s) return 0;
    const uint64_t pins[4] = { 3, 7, 19, 41 };
    const uint64_t qr[16]  = { 3, 0, 7, 5, 19, 12, 41, 22, 30, 31, 32, 33, 48, 50, 60, 63 };
    int ok = 1;
    for (uint32_t i = 0u; i < 4u; ++i) ok &= (kont_qwen4_ple_strata_pin_hot_row(s, pins[i], flat + pins[i] * 16u) == 1);
    ok &= (kont_qwen4_ple_strata_pin_hot_row(s, 7ULL, flat + 7u * 16u) == 1);
    ok &= (kont_qwen4_ple_strata_pin_hot_row(s, 50ULL, flat + 50u * 16u) == 0);
    const uint32_t pref = kont_qwen4_ple_strata_prefetch(s, qr, 16u);
    /* C1 wave prefetch: dedup, skip hot, enforce cap & throttle flag. */
    const uint64_t wave_rows[10] = { 3, 5, 5, 12, 7, 12, 22, 30, 31, 32 };
    int32_t thr1 = -1, thr2 = -1;
    const uint32_t w1 = kont_qwen4_ple_strata_prefetch_wave(s, wave_rows, 10u, 3u, &thr1);
    const uint32_t w2 = kont_qwen4_ple_strata_prefetch_wave(s, wave_rows, 10u, 8u, &thr2);
    ok &= (w1 == 3u && thr1 == 1 && w2 == 6u && thr2 == 0);
    /* C1 MoE speculative window admissibility (including 128-bit overflow safety). */
    ok &= (kont_qwen4_moe_spec_admissible(8u, 0u, 8u, 100ULL, 10ULL, 0ULL) == 0);
    ok &= (kont_qwen4_moe_spec_admissible(12u, 2u, 8u, 100ULL, 10ULL, 50ULL) == 1);
    ok &= (kont_qwen4_moe_spec_admissible(16u, 2u, 8u, 100ULL, 10ULL, 100ULL) == 0);
    ok &= (kont_qwen4_moe_spec_admissible(8u, 2u, 8u, 1ULL << 60, 1ULL << 60, 0ULL) == 1);
    ok &= (kont_qwen4_moe_spec_admissible(16u, 2u, 8u, 1ULL << 60, 1ULL << 60, 1ULL << 60) == 0);
    float got[256], ref[256];
    ok &= (kont_qwen4_ple_strata_gather_f32(s, qr, got) == 1);
    for (uint32_t h = 0u; h < 16u; ++h)
        for (uint32_t d = 0u; d < 16u; ++d) ref[h * 16u + d] = qwen4_bf16_to_f32(flat[qr[h] * 16u + d]);
    kont_qwen4_ple_stats_t st;
    kont_qwen4_ple_strata_get_stats(s, &st);
    /* C1 burst throttle + within-batch dedup regression (24 distinct cold + 2 dup): */
    const uint64_t burst[26] = {
        0, 1, 2, 4, 5, 6, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
        0, 5, /* 2 duplicates of already-issued cold rows */
        18, 20, 21, 22, 23, 24, 25, 26 /* 8 throttled above PREFETCH_Q_CAP=16 */
    };
    const uint32_t pref_burst = kont_qwen4_ple_strata_prefetch(s, burst, 26u);
    kont_qwen4_ple_stats_t st2;
    kont_qwen4_ple_strata_get_stats(s, &st2);
    kont_qwen4_ple_strata_destroy(s);
    return ok && pref == 12u && memcmp(got, ref, sizeof(got)) == 0 &&
           st.hot_count == 4u && st.hot_bytes == 128ULL && st.hot_bytes <= st.hot_cap_bytes &&
           st.hot_cap_rejects == 1ULL && st.prefetch_skipped_hot == 8ULL &&
           st.cold_prefetches == 21ULL && st.hot_hits == 4ULL && st.cold_reads == 12ULL &&
           pref_burst == KONT_QWEN4_PLE_DEFAULT_PREFETCH_Q_CAP &&
           st2.prefetch_skipped_dup == st.prefetch_skipped_dup + 2ULL &&
           st2.prefetch_throttled == st.prefetch_throttled + 8ULL;
}

static int verify_hc_and_qsa_0ulp(void) {
    const uint32_t H = 8u, CH = 32u, LR = 4u;
    const float eps = 1e-6f;
    float h[32], nw[32], wd[128], wu[128], wi[128], y[8], x_got[8], a_got[4], x_col[8], h_out[32], hh[32], act[4];
    for (uint32_t i = 0u; i < CH; ++i) {
        h[i] = ((float)((int32_t)(i % 7u) - 3)) * 0.25f; nw[i] = ((float)((int32_t)(i % 5u) - 2)) * 0.1f;
    }
    for (uint32_t i = 0u; i < 128u; ++i) {
        wd[i] = ((float)((int32_t)((i * 3u) % 9u) - 4)) * 0.05f;
        wu[i] = ((float)((int32_t)((i * 5u) % 9u) - 4)) * 0.05f;
        wi[i] = ((float)((int32_t)(i % 7u) - 3)) * 0.03f;
    }
    for (uint32_t i = 0u; i < H; ++i) y[i] = 0.125f * (float)(i + 1u);
    memcpy(h_out, h, sizeof(h));
    if (!kont_qwen4_hc_pre_mix_f32(h, nw, wd, wu, wi, H, LR, eps, x_got, a_got) ||
        !kont_qwen4_hc_final_collapse_f32(h, nw, wd, wu, H, LR, eps, x_col) ||
        memcmp(x_got, x_col, sizeof(x_got)) != 0) return 0;
    kont_qwen4_hc_post_inject_f32(h_out, y, a_got, H);
    for (uint32_t c = 0u; c < 4u; ++c) {
        const float ir = 1.0f / sqrtf(qwen4_dot_f32(h + c * H, h + c * H, H) / (float)H + eps);
        for (uint32_t i = 0u; i < H; ++i) hh[c * H + i] = h[c * H + i] * ir * (1.0f + nw[c * H + i]);
    }
    for (uint32_t r = 0u; r < LR; ++r) act[r] = qwen4_silu_f32(0.25f * qwen4_dot_f32(wd + r * CH, hh, CH));
    for (uint32_t i = 0u; i < H; ++i) {
        float acc = 0.0f;
        for (uint32_t c = 0u; c < 4u; ++c)
            acc += qwen4_sigmoid_f32(qwen4_dot_f32(wu + (c * H + i) * LR, act, LR)) * hh[c * H + i];
        if (fabsf(x_got[i] - 0.25f * acc) > 1e-6f) return 0;
    }
    for (uint32_t c = 0u; c < 4u; ++c) {
        const float ar = 2.0f * qwen4_sigmoid_f32(0.25f * qwen4_dot_f32(wi + c * CH, hh, CH));
        if (fabsf(a_got[c] - ar) > 1e-6f) return 0;
        for (uint32_t i = 0u; i < H; ++i)
            if (fabsf(h_out[c * H + i] - (h[c * H + i] + ar * y[i])) > 1e-6f) return 0;
    }

    float k4[64], kw[16], kbar[16], kref[16];
    for (uint32_t t = 0u; t < 4u; ++t)
        for (uint32_t d = 0u; d < 16u; ++d) k4[t * 16u + d] = 0.1f * (float)(t + 1u) * (float)((int32_t)d - 7);
    for (uint32_t d = 0u; d < 16u; ++d) {
        kw[d] = 0.05f * (float)d;
        kref[d] = 0.25f * (k4[d] + k4[16u + d] + k4[32u + d] + k4[48u + d]);
    }
    kont_qwen4_qsa_compress_block_f32(k4, kw, 16u, 8u, 12u, 10000000.0f, eps, kbar);
    const float ir = 1.0f / sqrtf(qwen4_dot_f32(kref, kref, 16u) / 16.0f + eps);
    for (uint32_t d = 0u; d < 16u; ++d) kref[d] = kref[d] * ir * (1.0f + kw[d]);
    for (uint32_t p = 0u; p < 4u; ++p) {
        const float ang = (float)(12.0 / pow(10000000.0, (2.0 * (double)p) / 8.0));
        const float c = cosf(ang), s = sinf(ang), x0 = kref[p], x1 = kref[p + 4u];
        kref[p] = x0 * c - x1 * s; kref[p + 4u] = x0 * s + x1 * c;
    }
    for (uint32_t d = 0u; d < 16u; ++d) if (fabsf(kbar[d] - kref[d]) > 1e-6f) return 0;

    float q_idx[32], k_bars[96];
    memset(q_idx, 0, sizeof(q_idx)); memset(k_bars, 0, sizeof(k_bars));
    for (uint32_t hd = 0u; hd < 4u; ++hd) q_idx[hd * 8u + hd] = 1.0f;
    k_bars[4u * 8u + 0u] = 6.0f;   k_bars[4u * 8u + 1u] = 2.0f;  /* ReLU sum = 8 */
    k_bars[5u * 8u + 0u] = -10.0f; k_bars[5u * 8u + 1u] = 5.0f;  /* ReLU sum = 5 */
    k_bars[7u * 8u + 0u] = 4.0f;   k_bars[7u * 8u + 1u] = 5.0f;  /* ReLU sum = 9 */
    k_bars[3u * 8u + 2u] = 3.0f;                                 /* ReLU sum = 3 */

    uint32_t out1[64], out2[64];
    /* C3 Thm 3: valid_len=51 (>24, %4==3) reserves 1 tail slot -> eff_budget=5 -> 20+3=23 toks. */
    const uint32_t n1 = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 12u, 51u, 2u, 2u, 6u, out1, 64u);
    const uint32_t n2 = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 12u, 51u, 2u, 2u, 6u, out2, 64u);
    static const uint32_t exp_tail[23] = {
        0,1,2,3, 4,5,6,7, 28,29,30,31, 40,41,42,43, 44,45,46,47, 48,49,50
    };
    if (n1 != 23u || n2 != 23u || memcmp(out1, out2, sizeof(exp_tail)) != 0 ||
        memcmp(out1, exp_tail, sizeof(exp_tail)) != 0) return 0;
    /* Exact multiple-of-4 sparse case: valid_len=48 -> eff_budget=6 -> 24 toks (blocks 4 & 7). */
    const uint32_t n48 = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 12u, 48u, 2u, 2u, 6u, out1, 64u);
    static const uint32_t exp_48[24] = {
        0,1,2,3, 4,5,6,7, 16,17,18,19, 28,29,30,31, 40,41,42,43, 44,45,46,47
    };
    if (n48 != 24u || memcmp(out1, exp_48, sizeof(exp_48)) != 0) return 0;
    /* C9b Dense Bypass: valid_len=24 <= 6*4 bypasses scoring (even with NULL indexer ptrs). */
    const uint32_t nd = kont_qwen4_qsa_index_select(NULL, NULL, 0u, 0u, 0u, 24u, 2u, 2u, 6u, out1, 64u);
    if (nd != 24u) return 0;
    for (uint32_t i = 0u; i < nd; ++i) if (out1[i] != i) return 0;
    /* C3 Thm 3: valid_len=22, budget=4 -> eff_budget=3 -> 12+2=14 < 16. */
    const uint32_t nc = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 12u, 22u, 1u, 1u, 4u, out1, 64u);
    if (nc != 14u) return 0;
    for (uint32_t i = 0u; i < nc; ++i)
        if (out1[i] >= 22u || (i > 0u && out1[i] <= out1[i - 1u])) return 0;
    /* C3 tail-reservation regression: tight max_out=24 with block_budget=6 & tail=3
     * MUST reserve 3 tail slots (5 full blocks=20 + 3 tail=23), preserving query token! */
    const uint32_t nt1 = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 12u, 51u, 2u, 2u, 6u, out1, 24u);
    if (nt1 != 23u || out1[20] != 48u || out1[21] != 49u || out1[22] != 50u) return 0;
    const uint32_t nt2 = kont_qwen4_qsa_index_select(q_idx, k_bars, 4u, 8u, 6u, 27u, 1u, 1u, 6u, out1, 24u);
    if (nt2 != 23u || out1[20] != 24u || out1[21] != 25u || out1[22] != 26u) return 0;
    /* C3 x C8 straddling-block rewind & C9b dense-bypass crossover checks: */
    if (kont_qwen4_qsa_rewind_complete_blocks(5u) != 1u ||
        kont_qwen4_qsa_rewind_complete_blocks(4u) != 1u ||
        kont_qwen4_qsa_should_use_sparse(1024u, 2048u, 256u) != 0 ||
        kont_qwen4_qsa_should_use_sparse(2304u, 2048u, 256u) != 0 ||
        kont_qwen4_qsa_should_use_sparse(1048576u, 2048u, 256u) != 1) return 0;
    /* C3 Thm 3 511-block cap: valid_len=2051, budget=512 -> 511*4 + 3 = 2047 < 2048. */
    float kb_big[513], q1 = 1.0f;
    uint32_t out_big[2052];
    for (uint32_t g = 0u; g < 513u; ++g) kb_big[g] = (float)(g + 1u);
    const uint32_t nb = kont_qwen4_qsa_index_select(&q1, kb_big, 1u, 1u, 512u, 2051u, 2u, 2u, 512u, out_big, 2052u);
    if (nb != 2047u || out_big[nb - 1u] != 2050u) return 0;
    return 1;
}

int32_t kont_verify_qwen4_moe_primitives_0ulp(void) {
    return verify_ple_0ulp() && verify_hc_and_qsa_0ulp() ? 1 : 0;
}
