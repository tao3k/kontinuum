/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Arbitrary-Size (128k-256k) Vocabulary Bitset Masking & Fail-Closed
 * Masked Argmax (`csrc/core/arena_bitset.c`).
 */

#include "kont_internal.h"
#include "kont_bitset_neon.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

kont_bitset_t *kont_bitset_create(uint32_t vocab_size) {
    if (vocab_size == 0) return NULL;
    kont_bitset_t *bs = (kont_bitset_t *)calloc(1, sizeof(kont_bitset_t));
    if (!bs) return NULL;
    bs->vocab_size = vocab_size;
    bs->n_words = 1u + ((vocab_size - 1u) / 64u);
    void *w = NULL;
    size_t bytes = (size_t)bs->n_words * sizeof(uint64_t);
    if (bytes < KONT_CACHELINE) bytes = KONT_CACHELINE;
    if (posix_memalign(&w, KONT_CACHELINE, bytes) != 0 || !w) {
        free(bs);
        return NULL;
    }
    memset(w, 0, bytes);
    bs->words = (uint64_t *)w;
    return bs;
}

void kont_bitset_destroy(kont_bitset_t *bs) {
    if (!bs) return;
    free(bs->words);
    free(bs);
}

void kont_bitset_clear_all(kont_bitset_t *bs) {
    if (!bs) return;
    memset(bs->words, 0, (size_t)bs->n_words * sizeof(uint64_t));
}

void kont_bitset_set_all(kont_bitset_t *bs) {
    if (!bs) return;
    memset(bs->words, 0xFF, (size_t)bs->n_words * sizeof(uint64_t));
    uint32_t rem = bs->vocab_size & 63u;
    if (rem != 0) {
        bs->words[bs->n_words - 1] = (1ULL << rem) - 1ULL;
    }
}

void kont_bitset_allow(kont_bitset_t *bs, uint32_t token_id) {
    if (!bs || token_id >= bs->vocab_size) return;
    bs->words[token_id >> 6] |= (1ULL << (token_id & 63u));
}

void kont_bitset_ban(kont_bitset_t *bs, uint32_t token_id) {
    if (!bs || token_id >= bs->vocab_size) return;
    bs->words[token_id >> 6] &= ~(1ULL << (token_id & 63u));
}

void kont_bitset_intersect(kont_bitset_t *dst, const kont_bitset_t *a, const kont_bitset_t *b) {
    if (!dst || !a || !b) return;
    uint32_t n = dst->n_words;
    if (a->n_words < n) n = a->n_words;
    if (b->n_words < n) n = b->n_words;
    kont_bitset_intersect_words(dst->words, a->words, b->words, n);
}

int32_t kont_bitset_intersect_nonempty(kont_bitset_t *dst, const kont_bitset_t *a,
                                       const kont_bitset_t *b) {
    if (!dst || !a || !b) return 0;
    uint32_t n = dst->n_words;
    if (a->n_words < n) n = a->n_words;
    if (b->n_words < n) n = b->n_words;
    return kont_bitset_intersect_nonempty_words(dst->words, a->words, b->words, n);
}

int32_t kont_bitset_has_any(const kont_bitset_t *bs) {
    if (!bs) return 0;
    return kont_bitset_has_any_words(bs->words, bs->n_words);
}

uint32_t kont_bitset_popcount(const kont_bitset_t *bs) {
    if (!bs) return 0;
    return kont_bitset_popcount_words(bs->words, bs->n_words);
}

int32_t kont_bitset_allows(const kont_bitset_t *bs, int32_t token_id) {
    if (!bs) return 1;
    if (token_id < 0 || (uint32_t)token_id >= bs->vocab_size) return 0;
    uint32_t w = (uint32_t)token_id >> 6u;
    if (w >= bs->n_words) return 0;
    return (int32_t)((bs->words[w] >> ((uint32_t)token_id & 63u)) & 1ULL);
}

int32_t kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size) {
    if (!logits || vocab_size == 0u) return -1;
    if (!bs) {
#if defined(KONT_BITSET_HAS_NEON)
        return kont_neon_argmax_unmasked_f32(logits, vocab_size);
#else
        int32_t best_tok = -1;
        float best_val = 0.0f;
        for (uint32_t v = 0; v < vocab_size; ++v) {
            float lv = logits[v];
            if (!isfinite(lv)) continue;
            if (best_tok < 0 || lv > best_val) {
                best_val = lv;
                best_tok = (int32_t)v;
            }
        }
        return best_tok;
#endif
    }
    int32_t best_tok = -1;
    float best_val = 0.0f;
    uint32_t n_words = bs->n_words;
#if defined(KONT_BITSET_HAS_NEON)
    const float32x4_t vninf = vdupq_n_f32(-(float)INFINITY);
    float32x4_t bv0 = vninf, bv1 = vninf, bv2 = vninf, bv3 = vninf;
    uint32x4_t  bi0 = vdupq_n_u32(UINT32_MAX), bi1 = vdupq_n_u32(UINT32_MAX);
    uint32x4_t  bi2 = vdupq_n_u32(UINT32_MAX), bi3 = vdupq_n_u32(UINT32_MAX);
    int any_full_word = 0;
#endif
    for (uint32_t w = 0; w < n_words; ++w) {
        uint64_t mask = bs->words[w];
        uint32_t base = w << 6;
        if (mask == 0ULL) continue;
#if defined(KONT_BITSET_HAS_NEON)
        if (mask == UINT64_MAX && base + 64u <= vocab_size) {
            kont_neon_argmax_full_word64_acc(logits, base,
                                             &bv0, &bi0, &bv1, &bi1,
                                             &bv2, &bi2, &bv3, &bi3);
            any_full_word = 1;
            continue;
        }
#endif
        while (mask != 0ULL) {
            uint32_t tz = (uint32_t)__builtin_ctzll(mask);
            uint32_t idx = base + tz;
            if (idx < vocab_size) {
                float lv = logits[idx];
                if (isfinite(lv) && (best_tok < 0 || lv > best_val)) {
                    best_val = lv;
                    best_tok = (int32_t)idx;
                }
            }
            mask &= (mask - 1ULL);
        }
    }
#if defined(KONT_BITSET_HAS_NEON)
    if (any_full_word) {
        kont_neon_argmax_reduce16(bv0, bi0, bv1, bi1, bv2, bi2, bv3, bi3, &best_tok, &best_val);
    }
#endif
    return best_tok;
}

uint64_t kont_bitset_bench_152k(uint32_t iters) {
    const uint32_t V = 151936u;
    kont_bitset_t *ci_cache = kont_bitset_create(V);
    kont_bitset_t *cd_mask  = kont_bitset_create(V);
    kont_bitset_t *merged   = kont_bitset_create(V);
    float *logits = (float *)malloc((size_t)V * sizeof(float));
    if (!ci_cache || !cd_mask || !merged || !logits) {
        kont_bitset_destroy(ci_cache);
        kont_bitset_destroy(cd_mask);
        kont_bitset_destroy(merged);
        free(logits);
        return 0;
    }
    for (uint32_t i = 0; i < V; ++i) {
        logits[i] = sinf((float)(i + 1) * 0.013f);
        if ((i % 73u) == 0u) kont_bitset_allow(ci_cache, i);
        if ((i % 3u) != 0u)  kont_bitset_allow(cd_mask, i);
    }
    uint64_t acc = 0;
    for (uint32_t it = 0; it < iters; ++it) {
        kont_bitset_intersect(merged, ci_cache, cd_mask);
        int32_t tok = kont_bitset_apply_and_argmax_f32(merged, logits, V);
        acc += (uint64_t)(tok >= 0 ? tok : 0);
    }
    free(logits);
    kont_bitset_destroy(ci_cache);
    kont_bitset_destroy(cd_mask);
    kont_bitset_destroy(merged);
    return acc;
}
