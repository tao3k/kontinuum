/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Model-Blind Kernel Dispatch Policy Table Validator, Selector &
 * Lock-Free Ping-Pong Active Registry (`csrc/core/profile_dispatch.c`).
 *
 * Zero OS/Metal/CUDA dependencies so both production engines and CBMC
 * (`dev/proofs/cbmc/profile-bundle-dispatch-c11/harness.c`) verify the exact
 * same implementation.
 */

#include "kont_profile_dispatch.h"

#include <stdatomic.h>
#include <string.h>

static inline uint64_t kdt_fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

uint64_t kont_kernel_dispatch_digest_fnv64(const kont_kernel_dispatch_table_t *tbl) {
    if (!tbl || tbl->rule_count == 0u || tbl->rule_count > KONT_KDT_MAX_RULES) {
        return 0ULL;
    }
    uint64_t h = 14695981039346656037ULL;
    h = kdt_fnv64_mix_u32(h, tbl->magic);
    h = kdt_fnv64_mix_u32(h, tbl->version);
    h = kdt_fnv64_mix_u32(h, tbl->rule_count);
    h = kdt_fnv64_mix_u32(h, tbl->max_sram_bytes);
    h = kdt_fnv64_mix_u32(h, (uint32_t)tbl->require_0ulp);
    for (uint32_t i = 0u; i < tbl->rule_count; ++i) {
        const kont_kernel_dispatch_rule_t *r = &tbl->rules[i];
        uint32_t w0 = (uint32_t)r->op_kind | ((uint32_t)r->weight_dtype << 16u);
        uint32_t w1 = (uint32_t)r->regime  | ((uint32_t)(r->audit_0ulp_ok ? 1u : 0u) << 8u);
        h = kdt_fnv64_mix_u32(h, w0);
        h = kdt_fnv64_mix_u32(h, w1);
        h = kdt_fnv64_mix_u32(h, r->min_b);
        h = kdt_fnv64_mix_u32(h, r->max_b);
        h = kdt_fnv64_mix_u32(h, r->min_n);
        h = kdt_fnv64_mix_u32(h, r->max_n);
        h = kdt_fnv64_mix_u32(h, r->sram_bytes);
        h = kdt_fnv64_mix_u32(h, r->kernel_slot_id);
    }
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_kernel_dispatch_validate(const kont_kernel_dispatch_table_t *tbl,
                                      uint8_t require_0ulp) {
    if (!tbl) return 0;
    if (tbl->magic != KONT_KDT_MAGIC || tbl->version != KONT_KDT_VERSION) return 0;
    if (tbl->rule_count == 0u || tbl->rule_count > KONT_KDT_MAX_RULES) return 0;
    if (tbl->max_sram_bytes == 0u) return 0;
    if (require_0ulp && !tbl->require_0ulp) return 0;

    for (uint32_t i = 0u; i < tbl->rule_count; ++i) {
        const kont_kernel_dispatch_rule_t *r = &tbl->rules[i];
        if (r->op_kind > (uint16_t)KONT_KOP_FUSED_SWIGLU) return 0;
        if (r->weight_dtype > (uint16_t)KONT_KDTYPE_MXFP4) return 0;
        if (r->regime > (uint8_t)KONT_KREGIME_AUDIT) return 0;
        if (r->min_b == 0u || r->min_b > r->max_b) return 0;
        if (r->min_n == 0u || r->min_n > r->max_n) return 0;
        if (r->sram_bytes == 0u) return 0;
    }

#ifndef MUTANT_ACCEPT_FORGED_DISPATCH_DIGEST
    if (tbl->digest_fnv64 == 0ULL) return 0;
    if (tbl->digest_fnv64 != kont_kernel_dispatch_digest_fnv64(tbl)) return 0;
#endif
    return 1;
}

uint32_t kont_kernel_dispatch_select(const kont_kernel_dispatch_table_t *tbl,
                                     uint16_t op_kind,
                                     uint16_t weight_dtype,
                                     uint8_t  regime,
                                     uint32_t B,
                                     uint32_t N,
                                     uint8_t  require_0ulp,
                                     uint32_t fallback_slot_id) {
    if (!tbl || tbl->rule_count == 0u || tbl->rule_count > KONT_KDT_MAX_RULES) {
        return fallback_slot_id;
    }
    const uint8_t enforce_0ulp = (require_0ulp || tbl->require_0ulp) ? 1u : 0u;
    for (uint32_t i = 0u; i < tbl->rule_count; ++i) {
        const kont_kernel_dispatch_rule_t *r = &tbl->rules[i];
        if (r->op_kind != (uint16_t)KONT_KOP_ANY && r->op_kind != op_kind) continue;
        if (r->weight_dtype != (uint16_t)KONT_KDTYPE_ANY && r->weight_dtype != weight_dtype) continue;
        if (r->regime != (uint8_t)KONT_KREGIME_ANY && r->regime != regime) continue;
        if (B < r->min_b || B > r->max_b) continue;
        if (N < r->min_n || N > r->max_n) continue;
#ifndef MUTANT_SKIP_SRAM_CAP_CHECK
        if (r->sram_bytes == 0u || r->sram_bytes > tbl->max_sram_bytes) continue;
#endif
#ifndef MUTANT_ALLOW_NON_0ULP_RULE
        if (enforce_0ulp && !r->audit_0ulp_ok) continue;
#endif
        return r->kernel_slot_id;
    }
    return fallback_slot_id;
}

uint32_t kont_ssm_ring_max_rows_checked(uint32_t ring_budget_mib, uint32_t ssm_slot_bytes) {
    if (ring_budget_mib == 0u || ssm_slot_bytes == 0u) return 0u;
#ifdef MUTANT_SKIP_SSM_RING_BUDGET_GUARD
    return ring_budget_mib; /* Buggy mutant: ignores ssm_slot_bytes -> budget overflow! */
#else
    uint64_t budget_bytes = (uint64_t)ring_budget_mib * 1048576ULL;
    uint64_t rows = budget_bytes / (uint64_t)ssm_slot_bytes;
    if (rows > 0xFFFFFFFFULL) rows = 0xFFFFFFFFULL;
    return (uint32_t)rows;
#endif
}

/* Lock-free double-buffered active table (zero dynamic allocation / zero UAF on hot path). */
static kont_kernel_dispatch_table_t s_kdt_slots[2];
static _Atomic int                  s_kdt_active_idx = -1;
static _Atomic int                  s_kdt_write_lock = 0;

int32_t kont_kernel_dispatch_install_u32(const uint32_t *words,
                                         uint32_t rule_count,
                                         uint32_t max_sram_bytes,
                                         uint8_t  require_0ulp,
                                         uint32_t generation,
                                         uint64_t expected_digest) {
    if (!words || rule_count == 0u || rule_count > KONT_KDT_MAX_RULES || max_sram_bytes == 0u) {
        return 0;
    }
    kont_kernel_dispatch_table_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    tmp.magic          = KONT_KDT_MAGIC;
    tmp.version        = KONT_KDT_VERSION;
    tmp.rule_count     = rule_count;
    tmp.max_sram_bytes = max_sram_bytes;
    tmp.generation     = generation;
    tmp.require_0ulp   = require_0ulp ? 1u : 0u;
    for (uint32_t i = 0u; i < rule_count; ++i) {
        const uint32_t *w = words + (size_t)i * KONT_KDT_WORDS_PER_RULE;
        kont_kernel_dispatch_rule_t *r = &tmp.rules[i];
        r->op_kind        = (uint16_t)(w[0] & 0xFFFFu);
        r->weight_dtype   = (uint16_t)((w[0] >> 16u) & 0xFFFFu);
        r->regime         = (uint8_t)(w[1] & 0xFFu);
        r->audit_0ulp_ok  = (uint8_t)(((w[1] >> 8u) & 0xFFu) ? 1u : 0u);
        r->min_b          = w[2];
        r->max_b          = w[3];
        r->min_n          = w[4];
        r->max_n          = w[5];
        r->sram_bytes     = w[6];
        r->kernel_slot_id = w[7];
    }
    tmp.digest_fnv64 = expected_digest;
    if (!kont_kernel_dispatch_validate(&tmp, require_0ulp)) {
        return 0;
    }

    int expected = 0;
    while (!atomic_compare_exchange_weak_explicit(&s_kdt_write_lock, &expected, 1,
                                                  memory_order_acquire, memory_order_relaxed)) {
        expected = 0;
    }
    int cur = atomic_load_explicit(&s_kdt_active_idx, memory_order_relaxed);
    int nxt = (cur == 0) ? 1 : 0;
    s_kdt_slots[nxt] = tmp;
    atomic_store_explicit(&s_kdt_active_idx, nxt, memory_order_release);
    atomic_store_explicit(&s_kdt_write_lock, 0, memory_order_release);
    return 1;
}

uint32_t kont_kernel_dispatch_active_select(uint16_t op_kind,
                                            uint16_t weight_dtype,
                                            uint8_t  regime,
                                            uint32_t B,
                                            uint32_t N,
                                            uint8_t  require_0ulp,
                                            uint32_t fallback_slot_id) {
    int idx = atomic_load_explicit(&s_kdt_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1) return fallback_slot_id;
    return kont_kernel_dispatch_select(&s_kdt_slots[idx], op_kind, weight_dtype,
                                       regime, B, N, require_0ulp, fallback_slot_id);
}

uint64_t kont_kernel_dispatch_active_digest(void) {
    int idx = atomic_load_explicit(&s_kdt_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1) return 0ULL;
    return s_kdt_slots[idx].digest_fnv64;
}

uint32_t kont_kernel_dispatch_active_generation(void) {
    int idx = atomic_load_explicit(&s_kdt_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1) return 0u;
    return s_kdt_slots[idx].generation;
}

uint32_t kont_kernel_dispatch_active_rule_count(void) {
    int idx = atomic_load_explicit(&s_kdt_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1) return 0u;
    return s_kdt_slots[idx].rule_count;
}

void kont_kernel_dispatch_reset(void) {
    int expected = 0;
    while (!atomic_compare_exchange_weak_explicit(&s_kdt_write_lock, &expected, 1,
                                                  memory_order_acquire, memory_order_relaxed)) {
        expected = 0;
    }
    atomic_store_explicit(&s_kdt_active_idx, -1, memory_order_release);
    atomic_store_explicit(&s_kdt_write_lock, 0, memory_order_release);
}
