/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified Atomic Profile Bundle & Runtime Policy ABI
 * (`csrc/include/kont_profile_bundle.h`):
 *   Combines the 4 lowered Scheme Profile tables (`kont_weight_binding_table_t`,
 *   `kont_plan_program_t`, `kont_kernel_dispatch_table_t`, `kont_runtime_policy_t`)
 *   into ONE immutable, FNV-64-signed, double-buffered, ticket-pinned C11 bundle
 *   with Band-5 monotonic `Audit0ULP` governance and O(1) rollback.
 *
 *   Zero OS/Metal/CUDA dependencies so both production engines and CBMC
 *   (`dev/proofs/cbmc/profile-bundle-atomic-c11/harness.c`) verify the exact
 *   same implementation.
 */

#ifndef KONT_PROFILE_BUNDLE_H
#define KONT_PROFILE_BUNDLE_H

#include "kont_profile_dispatch.h"

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_PBUNDLE_MAGIC        0x4B50424Eu /* "KPBN" */
#define KONT_PBUNDLE_VERSION      1u
#define KONT_RPOLICY_MAGIC        0x4B52504Cu /* "KRPL" */
#define KONT_RPOLICY_VERSION      1u
#define KONT_RPOLICY_WIRE_WORDS   14u

/* Bit flags for `kont_runtime_policy_t.policy_flags`. */
#define KONT_RPOLICY_FLAG_TIER3_ENABLED   (1u << 0)
#define KONT_RPOLICY_FLAG_PREEMPT_ON_HARD (1u << 1)
#define KONT_RPOLICY_FLAG_REQUIRE_POO     (1u << 2)
#define KONT_RPOLICY_FLAG_REQUIRE_0ULP    (1u << 3)
#define KONT_RPOLICY_FLAG_REQUIRE_FORMAL  (1u << 4)

/* Fixed 64-byte wire-exact Runtime Policy lowered from Scheme Serving /
 * Concurrency / MemoryEnvelope configs (eliminates C heuristic defaults). */
typedef struct {
    uint32_t ssm_ring_max_rows;
    uint32_t spine_slot_cap;
    uint32_t kv_dtype;
    uint32_t ssm_dtype;
    uint32_t spec_window;
    uint32_t prefill_chunk_tokens;
    uint32_t max_unified_mb;
    uint32_t soft_pct;
    uint32_t hard_pct;
    uint32_t crit_pct;
    uint32_t rolling_cold_layers;
    uint32_t policy_flags;
    uint32_t pool_workers;
    uint32_t kv_slice_slabs;
    uint64_t digest_fnv64;
} kont_runtime_policy_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_runtime_policy_t) == 64u,
               "kont_runtime_policy_t must remain a fixed 64-byte ABI struct");
#endif

typedef struct {
    uint32_t                     magic;
    uint32_t                     version;
    uint32_t                     generation;
    uint8_t                      require_0ulp;
    uint8_t                      has_kdt;
    uint8_t                      _pad[2];
    uint64_t                     wbt_digest_fnv64;
    uint64_t                     plan_digest_fnv64;
    uint64_t                     kdt_digest_fnv64;
    uint64_t                     policy_digest_fnv64;
    uint64_t                     bundle_digest_fnv64;
    kont_runtime_policy_t        policy;
    kont_kernel_dispatch_table_t kdt_snapshot;
} kont_profile_bundle_t;

/* Canonical non-zero FNV-64 digests matching Scheme `runtime-core.ss` bit-for-bit. */
uint64_t kont_runtime_policy_digest_fnv64(const kont_runtime_policy_t *pol);
int32_t  kont_runtime_policy_validate(const kont_runtime_policy_t *pol, uint8_t require_0ulp);

uint64_t kont_profile_bundle_digest_fnv64(uint64_t wbt_digest,
                                          uint64_t plan_digest,
                                          uint64_t kdt_digest,
                                          uint64_t policy_digest,
                                          uint8_t  require_0ulp);
int32_t  kont_profile_bundle_validate(const kont_profile_bundle_t *b, uint8_t floor_0ulp);

/* Atomic unified bundle install (KDT + RuntimePolicy + WBT/Plan digests).
 * Enforces Band-5 monotonic `require_0ulp` (active=1 -> new=0 rejected fail-closed),
 * verifies all digests, and preserves the prior slot for O(1) rollback.
 * Returns 1 on success, 0 fail-closed (active bundle untouched). */
int32_t  kont_profile_bundle_install_atomic_u32(const uint32_t *kdt_words,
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
                                                uint64_t expected_bundle_digest);

/* O(1) atomic rollback to the immediately prior valid bundle generation
 * (also restores the active KDT snapshot). Fails closed if no prior generation
 * exists, target slot has active tickets, or rollback would weaken Band-5 `require_0ulp`. */
int32_t  kont_profile_bundle_rollback(void);

/* Refcounted ticket pinning so active inference waves never observe UAF/tearing. */
int32_t  kont_profile_bundle_acquire_ticket(void);
void     kont_profile_bundle_release_ticket(int32_t slot_idx);
uint32_t kont_profile_bundle_slot_tickets(int32_t slot_idx);

/* Lock-free active bundle inspection & teardown. */
uint64_t kont_profile_bundle_active_digest(void);
uint64_t kont_profile_bundle_active_policy_digest(void);
uint32_t kont_profile_bundle_active_generation(void);
uint32_t kont_profile_bundle_rollback_count(void);
int32_t  kont_profile_bundle_active_policy_copy(kont_runtime_policy_t *out);
void     kont_profile_bundle_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_PROFILE_BUNDLE_H */
