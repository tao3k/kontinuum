/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Compiled Flat Active Speculation Policy ABI (`csrc/include/kont_spec_policy.h`):
 *   POO-lowered C11 execution plane for Scheme POO `SpeculationConfig.` /
 *   `SpeculationProfileContract` (`profiles/inference-profiles/spec-profile.ss`).
 *
 *   C11 runtime code (`lineage_pool.c`, `spec_frontier.c`, `spec_frontier_wave.c`)
 *   holds ONLY static buffer-safety ceilings from `kont_spec_limits_gen.h` and
 *   reads every behavioral parameter (`max_w`, `max_ngram`, `min_ngram`,
 *   `hash_probes`, `own_scans`, adaptive SSM stride `low/high/thresh`, and ring
 *   slot ceiling) lock-free from this double-buffered FNV-64-signed policy.
 */

#ifndef KONT_SPEC_POLICY_H
#define KONT_SPEC_POLICY_H

#include "kont_spec_limits_gen.h"

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SPOLICY_MAGIC       0x4B53504Cu /* "KSPL" */
#define KONT_SPOLICY_VERSION     1u
#define KONT_SPOLICY_WIRE_WORDS  10u

/* Fixed 48-byte wire-exact Speculation Policy lowered from Scheme POO Profile. */
typedef struct {
    uint32_t max_w;
    uint32_t max_ngram;
    uint32_t min_ngram;
    uint32_t hash_probes;
    uint32_t own_scans;
    uint32_t ssm_stride_low;
    uint32_t ssm_stride_high;
    uint32_t ssm_stride_thresh;
    uint32_t ssm_ring_max_rows;
    uint32_t generation;
    uint64_t digest_fnv64;
} kont_spec_policy_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_spec_policy_t) == 48u,
               "kont_spec_policy_t must remain a fixed 48-byte ABI struct");
#endif

/* Canonical non-zero FNV-64 digest matching Scheme `spec-profile.ss` bit-for-bit. */
uint64_t kont_spec_policy_digest_fnv64(const kont_spec_policy_t *pol);

/* Fail-closed contract validator (enforces KONT_SPEC_ALLOC_* bounds & Lean Thm 9). */
int32_t  kont_spec_policy_validate(const kont_spec_policy_t *pol);

/* Atomic double-buffered install from flat Scheme u32 wire words + expected FNV-64.
 * Returns 1 on success, 0 fail-closed (active policy untouched). */
int32_t  kont_spec_policy_install_u32(const uint32_t *words,
                                      uint32_t word_count,
                                      uint64_t expected_digest);

/* Lock-free acquire read of active policy (returns valid default before install). */
void     kont_spec_policy_active(kont_spec_policy_t *out);
uint64_t kont_spec_policy_active_digest(void);
uint32_t kont_spec_policy_active_generation(void);
void     kont_spec_policy_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SPEC_POLICY_H */
