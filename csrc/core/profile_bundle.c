/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Unified Atomic Profile Bundle Validator, Ticket-Pinned Double-Buffer
 * Registry & O(1) Rollback (`csrc/core/profile_bundle.c`).
 *
 * Zero OS/Metal/CUDA dependencies so both production engines and CBMC
 * (`dev/proofs/cbmc/profile-bundle-atomic-c11/harness.c`) verify the exact
 * same implementation.
 */

#include "kont_profile_bundle.h"

#include <stdatomic.h>
#include <string.h>

static inline uint64_t pb_fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

static inline uint64_t pb_fnv64_mix_u64(uint64_t h, uint64_t v) {
    h = pb_fnv64_mix_u32(h, (uint32_t)(v & 0xFFFFFFFFULL));
    h = pb_fnv64_mix_u32(h, (uint32_t)(v >> 32u));
    return h;
}

uint64_t kont_runtime_policy_digest_fnv64(const kont_runtime_policy_t *pol) {
    if (!pol) return 0ULL;
    uint64_t h = 14695981039346656037ULL;
    h = pb_fnv64_mix_u32(h, KONT_RPOLICY_MAGIC);
    h = pb_fnv64_mix_u32(h, KONT_RPOLICY_VERSION);
    h = pb_fnv64_mix_u32(h, pol->ssm_ring_max_rows);
    h = pb_fnv64_mix_u32(h, pol->spine_slot_cap);
    h = pb_fnv64_mix_u32(h, pol->kv_dtype);
    h = pb_fnv64_mix_u32(h, pol->ssm_dtype);
    h = pb_fnv64_mix_u32(h, pol->spec_window);
    h = pb_fnv64_mix_u32(h, pol->prefill_chunk_tokens);
    h = pb_fnv64_mix_u32(h, pol->max_unified_mb);
    h = pb_fnv64_mix_u32(h, pol->soft_pct);
    h = pb_fnv64_mix_u32(h, pol->hard_pct);
    h = pb_fnv64_mix_u32(h, pol->crit_pct);
    h = pb_fnv64_mix_u32(h, pol->rolling_cold_layers);
    h = pb_fnv64_mix_u32(h, pol->policy_flags);
    h = pb_fnv64_mix_u32(h, pol->pool_workers);
    h = pb_fnv64_mix_u32(h, pol->kv_slice_slabs);
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_runtime_policy_validate(const kont_runtime_policy_t *pol, uint8_t require_0ulp) {
    if (!pol) return 0;
    if (pol->spec_window > 16u) return 0;
    if (pol->prefill_chunk_tokens < 32u || pol->prefill_chunk_tokens > 16384u) return 0;
    if (pol->soft_pct < 50u || pol->soft_pct >= pol->hard_pct ||
        pol->hard_pct >= pol->crit_pct || pol->crit_pct > 100u) {
        return 0;
    }
    if (pol->pool_workers < 1u || pol->pool_workers > 64u) return 0;
    if ((pol->policy_flags & KONT_RPOLICY_FLAG_REQUIRE_POO) == 0u) return 0;
#ifndef MUTANT_BUNDLE_ALLOW_0ULP_DOWNGRADE
    if (require_0ulp && (pol->policy_flags & KONT_RPOLICY_FLAG_REQUIRE_0ULP) == 0u) return 0;
#endif
#ifndef MUTANT_BUNDLE_ACCEPT_FORGED_DIGEST
    if (pol->digest_fnv64 == 0ULL) return 0;
    if (pol->digest_fnv64 != kont_runtime_policy_digest_fnv64(pol)) return 0;
#endif
    return 1;
}

uint64_t kont_profile_bundle_digest_fnv64(uint64_t wbt_digest,
                                          uint64_t plan_digest,
                                          uint64_t kdt_digest,
                                          uint64_t policy_digest,
                                          uint8_t  require_0ulp) {
    uint64_t h = 14695981039346656037ULL;
    h = pb_fnv64_mix_u32(h, KONT_PBUNDLE_MAGIC);
    h = pb_fnv64_mix_u32(h, KONT_PBUNDLE_VERSION);
    h = pb_fnv64_mix_u64(h, wbt_digest);
    h = pb_fnv64_mix_u64(h, plan_digest);
    h = pb_fnv64_mix_u64(h, kdt_digest);
    h = pb_fnv64_mix_u64(h, policy_digest);
    h = pb_fnv64_mix_u32(h, (uint32_t)(require_0ulp ? 1u : 0u));
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_profile_bundle_validate(const kont_profile_bundle_t *b, uint8_t floor_0ulp) {
    if (!b) return 0;
    if (b->magic != KONT_PBUNDLE_MAGIC || b->version != KONT_PBUNDLE_VERSION) return 0;
    if (b->generation == 0u) return 0;
#ifndef MUTANT_BUNDLE_ALLOW_0ULP_DOWNGRADE
    if (floor_0ulp && !b->require_0ulp) return 0;
#endif
    if (!kont_runtime_policy_validate(&b->policy, b->require_0ulp)) return 0;
    if (b->has_kdt) {
        if (!kont_kernel_dispatch_validate(&b->kdt_snapshot, b->require_0ulp)) return 0;
        if (b->kdt_digest_fnv64 != b->kdt_snapshot.digest_fnv64) return 0;
    }
    if (b->policy_digest_fnv64 != b->policy.digest_fnv64) return 0;
#ifndef MUTANT_BUNDLE_ACCEPT_FORGED_DIGEST
    if (b->bundle_digest_fnv64 == 0ULL) return 0;
    uint64_t calc = kont_profile_bundle_digest_fnv64(
        b->wbt_digest_fnv64, b->plan_digest_fnv64,
        b->kdt_digest_fnv64, b->policy_digest_fnv64, b->require_0ulp);
    if (b->bundle_digest_fnv64 != calc) return 0;
#endif
    return 1;
}

/* Lock-free double-buffered active bundle slots with ticket pinning & O(1) rollback. */
static kont_profile_bundle_t s_pb_slots[2];
static uint8_t               s_pb_valid[2]   = { 0u, 0u };
static _Atomic uint32_t      s_pb_tickets[2] = { 0u, 0u };
static _Atomic int           s_pb_active_idx = -1;
static _Atomic int           s_pb_write_lock = 0;
static _Atomic uint32_t      s_pb_rollbacks  = 0u;

static inline void pb_lock_acquire(void) {
    int expected = 0;
    while (!atomic_compare_exchange_weak_explicit(&s_pb_write_lock, &expected, 1,
                                                  memory_order_acquire, memory_order_relaxed)) {
        expected = 0;
    }
}

static inline void pb_lock_release(void) {
    atomic_store_explicit(&s_pb_write_lock, 0, memory_order_release);
}

static int32_t pb_reinstall_kdt_from_snapshot(const kont_kernel_dispatch_table_t *kdt) {
    uint32_t words[KONT_KDT_MAX_RULES * KONT_KDT_WORDS_PER_RULE];
    if (!kdt || kdt->rule_count == 0u || kdt->rule_count > KONT_KDT_MAX_RULES) return 0;
    for (uint32_t i = 0u; i < kdt->rule_count; ++i) {
        const kont_kernel_dispatch_rule_t *r = &kdt->rules[i];
        uint32_t *w = words + (size_t)i * KONT_KDT_WORDS_PER_RULE;
        w[0] = (uint32_t)r->op_kind | ((uint32_t)r->weight_dtype << 16u);
        w[1] = (uint32_t)r->regime  | ((uint32_t)(r->audit_0ulp_ok ? 1u : 0u) << 8u);
        w[2] = r->min_b;
        w[3] = r->max_b;
        w[4] = r->min_n;
        w[5] = r->max_n;
        w[6] = r->sram_bytes;
        w[7] = r->kernel_slot_id;
    }
    return kont_kernel_dispatch_install_u32(
        words, kdt->rule_count, kdt->max_sram_bytes,
        kdt->require_0ulp, kdt->generation, kdt->digest_fnv64);
}

int32_t kont_profile_bundle_install_atomic_u32(const uint32_t *kdt_words,
                                               uint32_t kdt_rule_count,
                                               uint32_t max_sram_bytes,
                                               const uint32_t *policy_words,
                                               uint32_t policy_word_count,
                                               uint8_t  require_0ulp,
                                               uint32_t generation,
                                               uint64_t wbt_digest,
                                               uint64_t plan_digest,
                                               uint64_t expected_kdt_digest,
                                               uint64_t expected_policy_digest,
                                               uint64_t expected_bundle_digest) {
    if (!kdt_words || kdt_rule_count == 0u || kdt_rule_count > KONT_KDT_MAX_RULES ||
        max_sram_bytes == 0u || !policy_words || policy_word_count != KONT_RPOLICY_WIRE_WORDS) {
        return 0;
    }

    kont_profile_bundle_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    tmp.magic               = KONT_PBUNDLE_MAGIC;
    tmp.version             = KONT_PBUNDLE_VERSION;
    tmp.generation          = generation;
    tmp.require_0ulp        = require_0ulp ? 1u : 0u;
    tmp.has_kdt             = 1u;
    tmp.wbt_digest_fnv64    = wbt_digest;
    tmp.plan_digest_fnv64   = plan_digest;
    tmp.kdt_digest_fnv64    = expected_kdt_digest;
    tmp.policy_digest_fnv64 = expected_policy_digest;
    tmp.bundle_digest_fnv64 = expected_bundle_digest;

    tmp.policy.ssm_ring_max_rows    = policy_words[0];
    tmp.policy.spine_slot_cap       = policy_words[1];
    tmp.policy.kv_dtype             = policy_words[2];
    tmp.policy.ssm_dtype            = policy_words[3];
    tmp.policy.spec_window          = policy_words[4];
    tmp.policy.prefill_chunk_tokens = policy_words[5];
    tmp.policy.max_unified_mb       = policy_words[6];
    tmp.policy.soft_pct             = policy_words[7];
    tmp.policy.hard_pct             = policy_words[8];
    tmp.policy.crit_pct             = policy_words[9];
    tmp.policy.rolling_cold_layers  = policy_words[10];
    tmp.policy.policy_flags         = policy_words[11];
    tmp.policy.pool_workers         = policy_words[12];
    tmp.policy.kv_slice_slabs       = policy_words[13];
    tmp.policy.digest_fnv64         = expected_policy_digest;

    tmp.kdt_snapshot.magic          = KONT_KDT_MAGIC;
    tmp.kdt_snapshot.version        = KONT_KDT_VERSION;
    tmp.kdt_snapshot.rule_count     = kdt_rule_count;
    tmp.kdt_snapshot.max_sram_bytes = max_sram_bytes;
    tmp.kdt_snapshot.generation     = generation;
    tmp.kdt_snapshot.require_0ulp   = tmp.require_0ulp;
    tmp.kdt_snapshot.digest_fnv64   = expected_kdt_digest;
    for (uint32_t i = 0u; i < kdt_rule_count; ++i) {
        const uint32_t *w = kdt_words + (size_t)i * KONT_KDT_WORDS_PER_RULE;
        kont_kernel_dispatch_rule_t *r = &tmp.kdt_snapshot.rules[i];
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

    pb_lock_acquire();
    int cur = atomic_load_explicit(&s_pb_active_idx, memory_order_relaxed);
    uint8_t floor_0ulp = (cur >= 0 && cur <= 1 && s_pb_valid[cur]) ? s_pb_slots[cur].require_0ulp : 0u;
    if (!kont_profile_bundle_validate(&tmp, floor_0ulp)) {
        pb_lock_release();
        return 0;
    }
    int nxt = (cur == 0) ? 1 : 0;
    /* Refuse overwriting the inactive slot if a straggler wave still pins a ticket on it. */
    if (atomic_load_explicit(&s_pb_tickets[nxt], memory_order_acquire) != 0u) {
        pb_lock_release();
        return 0;
    }
    if (!kont_kernel_dispatch_install_u32(kdt_words, kdt_rule_count, max_sram_bytes,
                                          tmp.require_0ulp, generation, expected_kdt_digest)) {
        pb_lock_release();
        return 0;
    }
    s_pb_slots[nxt] = tmp;
    s_pb_valid[nxt] = 1u;
    atomic_store_explicit(&s_pb_active_idx, nxt, memory_order_release);
    pb_lock_release();
    return 1;
}

int32_t kont_profile_bundle_rollback(void) {
    pb_lock_acquire();
    int cur = atomic_load_explicit(&s_pb_active_idx, memory_order_relaxed);
    if (cur < 0 || cur > 1) {
        pb_lock_release();
        return 0;
    }
    int prev = (cur == 0) ? 1 : 0;
    if (!s_pb_valid[prev]) {
        pb_lock_release();
        return 0;
    }
    uint8_t floor_0ulp = s_pb_slots[cur].require_0ulp;
    if (!kont_profile_bundle_validate(&s_pb_slots[prev], floor_0ulp)) {
        pb_lock_release();
        return 0;
    }
    if (s_pb_slots[prev].has_kdt && !pb_reinstall_kdt_from_snapshot(&s_pb_slots[prev].kdt_snapshot)) {
        pb_lock_release();
        return 0;
    }
    atomic_store_explicit(&s_pb_active_idx, prev, memory_order_release);
    atomic_fetch_add_explicit(&s_pb_rollbacks, 1u, memory_order_release);
    pb_lock_release();
    return 1;
}

int32_t kont_profile_bundle_acquire_ticket(void) {
    int idx = atomic_load_explicit(&s_pb_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1) return -1;
    atomic_fetch_add_explicit(&s_pb_tickets[idx], 1u, memory_order_acq_rel);
    return idx;
}

void kont_profile_bundle_release_ticket(int32_t slot_idx) {
    if (slot_idx < 0 || slot_idx > 1) return;
    uint32_t prev = atomic_load_explicit(&s_pb_tickets[slot_idx], memory_order_acquire);
    while (prev > 0u) {
        if (atomic_compare_exchange_weak_explicit(
                &s_pb_tickets[slot_idx], &prev, prev - 1u,
                memory_order_acq_rel, memory_order_acquire)) {
            return;
        }
    }
}

uint32_t kont_profile_bundle_slot_tickets(int32_t slot_idx) {
    if (slot_idx < 0 || slot_idx > 1) return 0u;
    return atomic_load_explicit(&s_pb_tickets[slot_idx], memory_order_acquire);
}

uint64_t kont_profile_bundle_active_digest(void) {
    int idx = atomic_load_explicit(&s_pb_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1 || !s_pb_valid[idx]) return 0ULL;
    return s_pb_slots[idx].bundle_digest_fnv64;
}

uint64_t kont_profile_bundle_active_policy_digest(void) {
    int idx = atomic_load_explicit(&s_pb_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1 || !s_pb_valid[idx]) return 0ULL;
    return s_pb_slots[idx].policy_digest_fnv64;
}

uint32_t kont_profile_bundle_active_generation(void) {
    int idx = atomic_load_explicit(&s_pb_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1 || !s_pb_valid[idx]) return 0u;
    return s_pb_slots[idx].generation;
}

uint32_t kont_profile_bundle_rollback_count(void) {
    return atomic_load_explicit(&s_pb_rollbacks, memory_order_acquire);
}

int32_t kont_profile_bundle_active_policy_copy(kont_runtime_policy_t *out) {
    if (!out) return 0;
    int idx = atomic_load_explicit(&s_pb_active_idx, memory_order_acquire);
    if (idx < 0 || idx > 1 || !s_pb_valid[idx]) return 0;
    *out = s_pb_slots[idx].policy;
    return 1;
}

void kont_profile_bundle_reset(void) {
    pb_lock_acquire();
    atomic_store_explicit(&s_pb_active_idx, -1, memory_order_release);
    s_pb_valid[0] = 0u;
    s_pb_valid[1] = 0u;
    atomic_store_explicit(&s_pb_tickets[0], 0u, memory_order_release);
    atomic_store_explicit(&s_pb_tickets[1], 0u, memory_order_release);
    atomic_store_explicit(&s_pb_rollbacks, 0u, memory_order_release);
    pb_lock_release();
}
