/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-Free Double-Buffered Compiled Speculation Policy (`csrc/core/spec_policy.c`).
 * Zero OS/Metal/CUDA dependencies (strictly portable POSIX C11 + CBMC-ready).
 */

#include "kont_spec_policy.h"

#include <stdatomic.h>
#include <string.h>

static const uint64_t KONT_SP_FNV64_OFFSET = 14695981039346656037ULL;

static inline uint64_t sp_fnv64_mix_u32(uint64_t h, uint32_t v) {
    const uint64_t prime = 1099511628211ULL;
    h = (h ^ (uint64_t)(v & 0xFFu))         * prime;
    h = (h ^ (uint64_t)((v >> 8u) & 0xFFu)) * prime;
    h = (h ^ (uint64_t)((v >> 16u) & 0xFFu))* prime;
    h = (h ^ (uint64_t)((v >> 24u) & 0xFFu))* prime;
    return h;
}

uint64_t kont_spec_policy_digest_fnv64(const kont_spec_policy_t *p) {
    if (!p) return 0ULL;
    uint64_t h = KONT_SP_FNV64_OFFSET;
    h = sp_fnv64_mix_u32(h, KONT_SPOLICY_MAGIC);
    h = sp_fnv64_mix_u32(h, KONT_SPOLICY_VERSION);
    h = sp_fnv64_mix_u32(h, p->max_w);
    h = sp_fnv64_mix_u32(h, p->max_ngram);
    h = sp_fnv64_mix_u32(h, p->min_ngram);
    h = sp_fnv64_mix_u32(h, p->hash_probes);
    h = sp_fnv64_mix_u32(h, p->own_scans);
    h = sp_fnv64_mix_u32(h, p->ssm_stride_low);
    h = sp_fnv64_mix_u32(h, p->ssm_stride_high);
    h = sp_fnv64_mix_u32(h, p->ssm_stride_thresh);
    h = sp_fnv64_mix_u32(h, p->ssm_ring_max_rows);
    h = sp_fnv64_mix_u32(h, p->generation);
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_spec_policy_validate(const kont_spec_policy_t *p) {
    if (!p) return 0;
    if (p->max_w == 0u || p->max_w > KONT_SPEC_ALLOC_MAX_W) return 0;
    if (p->min_ngram < 2u || p->max_ngram < p->min_ngram ||
        p->max_ngram > KONT_SPEC_ALLOC_MAX_NGRAM) return 0;
    if (p->hash_probes == 0u || p->hash_probes > KONT_SPEC_ALLOC_HASH_PROBES) return 0;
    if (p->own_scans == 0u || p->own_scans > KONT_SPEC_ALLOC_OWN_SCANS) return 0;
    if (p->ssm_stride_low == 0u || p->ssm_stride_high < p->ssm_stride_low) return 0;
    if (p->ssm_stride_thresh == 0u) return 0;
    /* Lean Thm 9 (`adaptive_stride_s_ring_fits_512mb`): enforce SSM ring bound for all strides >= 1. */
    if (p->ssm_ring_max_rows > 0u) {
        const uint32_t chain_len = 1u + p->max_w;
        const uint32_t s = (chain_len > p->ssm_stride_thresh)
            ? p->ssm_stride_high : p->ssm_stride_low;
        const uint32_t ckpts = (p->max_w + s - 1u) / s;
        if (ckpts > p->ssm_ring_max_rows) return 0;
    }
    if (p->digest_fnv64 == 0ULL || p->digest_fnv64 != kont_spec_policy_digest_fnv64(p)) return 0;
    return 1;
}

static kont_spec_policy_t s_sp_slots[2];
static _Atomic int32_t    s_sp_active = -1;

static kont_spec_policy_t sp_make_default(void) {
    kont_spec_policy_t d;
    memset(&d, 0, sizeof(d));
    d.max_w             = KONT_SPEC_ALLOC_MAX_W;
    d.max_ngram         = KONT_SPEC_ALLOC_MAX_NGRAM;
    d.min_ngram         = 2u;
    d.hash_probes       = KONT_SPEC_ALLOC_HASH_PROBES;
    d.own_scans         = KONT_SPEC_ALLOC_OWN_SCANS;
    d.ssm_stride_low    = 4u;
    d.ssm_stride_high   = 8u;
    d.ssm_stride_thresh = 32u;
    d.ssm_ring_max_rows = 11u;
    d.generation        = 0u;
    d.digest_fnv64      = kont_spec_policy_digest_fnv64(&d);
    return d;
}

int32_t kont_spec_policy_install_u32(const uint32_t *words,
                                     uint32_t word_count,
                                     uint64_t expected_digest) {
    if (!words || word_count != KONT_SPOLICY_WIRE_WORDS) return 0;
    kont_spec_policy_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    tmp.max_w             = words[0];
    tmp.max_ngram         = words[1];
    tmp.min_ngram         = words[2];
    tmp.hash_probes       = words[3];
    tmp.own_scans         = words[4];
    tmp.ssm_stride_low    = words[5];
    tmp.ssm_stride_high   = words[6];
    tmp.ssm_stride_thresh = words[7];
    tmp.ssm_ring_max_rows = words[8];
    tmp.generation        = words[9];
    tmp.digest_fnv64      = kont_spec_policy_digest_fnv64(&tmp);
    if (expected_digest != 0ULL && tmp.digest_fnv64 != expected_digest) return 0;
    if (!kont_spec_policy_validate(&tmp)) return 0;

    int32_t cur = atomic_load_explicit(&s_sp_active, memory_order_acquire);
    int32_t nxt = (cur == 0) ? 1 : 0;
    s_sp_slots[nxt] = tmp;
    atomic_store_explicit(&s_sp_active, nxt, memory_order_release);
    return 1;
}

void kont_spec_policy_active(kont_spec_policy_t *out) {
    if (!out) return;
    int32_t idx = atomic_load_explicit(&s_sp_active, memory_order_acquire);
    if (idx == 0 || idx == 1) {
        *out = s_sp_slots[idx];
    } else {
        *out = sp_make_default();
    }
}

uint64_t kont_spec_policy_active_digest(void) {
    kont_spec_policy_t p;
    kont_spec_policy_active(&p);
    return p.digest_fnv64;
}

uint32_t kont_spec_policy_active_generation(void) {
    kont_spec_policy_t p;
    kont_spec_policy_active(&p);
    return p.generation;
}

void kont_spec_policy_reset(void) {
    atomic_store_explicit(&s_sp_active, -1, memory_order_release);
}
