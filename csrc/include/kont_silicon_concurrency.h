/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Single-Host Extreme Concurrency (M1/M2/M3a) & H22 Cluster
 * Closeout Pure Helpers (`csrc/include/kont_silicon_concurrency.h`).
 *
 * Pure POSIX C11 (zero Metal/Accelerate/OpenSSL link deps). On macOS, the
 * companion `silicon_concurrency.c` probes exact `sysctlbyname` P/E-core L2
 * cluster topology (`M2 Pro`: 2x4 P-cores w/ 16 MiB L2 + 1x4 E-cores w/ 4 MiB
 * L2, 128 B cachelines, 16 KiB VM pages) and applies Mach thread QoS classes.
 *
 * Grounded in `SingleHostSiliconConcurrencyAndCascadeSafety.lean` (10/10)
 * and CBMC `silicon-concurrency-and-cascade-c11/harness.c` (8/8 mutants).
 */

#ifndef KONT_SILICON_CONCURRENCY_H
#define KONT_SILICON_CONCURRENCY_H

#include "platform/platform.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Native cacheline & VM page size inherited from `csrc/include/platform/`. */
#define KONT_SILICON_CACHELINE_BYTES  KONT_PLATFORM_CACHELINE_BYTES
#define KONT_SILICON_VM_PAGE_BYTES    KONT_PLATFORM_VM_PAGE_BYTES
#define KONT_SILICON_MAX_WAVE_DRAFT   63u
#define KONT_SILICON_MIN_PROBE_TOKENS 512u
#define KONT_SILICON_MIN_STEAL_DEPTH  2u

/* H22 Unified 4-Stage Cascade stage IDs. */
#define KONT_CASCADE_LOCAL_EXEC       0u
#define KONT_CASCADE_SINGLE_FLIGHT    1u /* H17 opcode 14 (64 B) */
#define KONT_CASCADE_MEMO_GRAFT       2u /* H19 opcode 15 (32..284 B) */
#define KONT_CASCADE_PREFIX_ROUTE     3u /* H14b + H20a opcode 12 (48..96 B) */
#define KONT_CASCADE_BRANCH_STEAL     4u /* H15 opcode 13 (96 B) */

typedef struct {
    uint32_t total_cores;
    uint32_t p_cores;
    uint32_t e_cores;
    uint32_t p_cpus_per_l2;
    uint32_t e_cpus_per_l2;
    uint32_t cacheline_bytes;
    uint32_t page_bytes;
    uint32_t reserved;
    uint64_t p_l2_bytes;
    uint64_t e_l2_bytes;
    uint64_t p_l1d_bytes;
    uint64_t e_l1d_bytes;
    uint64_t unified_mem_bytes;
} kont_silicon_topo_t;

/* --- M1: Seqlock & 128B Alignment Pure Predicates --- */

static inline int32_t kont_seqlock_snapshot_valid(uint64_t s0, uint64_t s1) {
#ifdef MUTANT_SEQLOCK_ALLOW_ODD
    return (s0 == s1) ? 1 : 0;
#elif defined(MUTANT_SEQLOCK_IGNORE_MISMATCH)
    (void)s1;
    return ((s0 & 1ULL) == 0ULL) ? 1 : 0;
#else
    return (((s0 & 1ULL) == 0ULL) && (s0 == s1)) ? 1 : 0;
#endif
}

static inline uint64_t kont_silicon_align_up(uint64_t n, uint64_t align_pow2) {
    return kont_platform_align_up(n, align_pow2);
}

/* --- M3a: Asymmetric P/E-Core & L2-Cluster Worker Budgeter --- */

static inline uint32_t kont_silicon_choose_lane_workers(const kont_silicon_topo_t *t,
                                                        uint32_t lane_kind,
                                                        uint32_t want_tasks,
                                                        uint64_t working_bytes) {
    uint32_t tasks = (want_tasks == 0u) ? 1u : want_tasks;
    uint32_t p_cap = (t && t->p_cores > 0u) ? t->p_cores : 1u;
    uint32_t e_cores = t ? t->e_cores : 0u;
    uint32_t l2_cap = (t && t->p_cpus_per_l2 > 0u && t->p_cpus_per_l2 < p_cap)
                          ? t->p_cpus_per_l2
                          : p_cap;
    uint64_t p_l2 = t ? t->p_l2_bytes : 0ULL;

    if (lane_kind == KONT_LANE_HOT_P_CORE) {
#ifdef MUTANT_LANE_HOT_SPILL_ECORE
        uint32_t cap = p_cap + e_cores;
#elif defined(MUTANT_LANE_IGNORE_L2_CLUSTER)
        (void)working_bytes; (void)p_l2; (void)l2_cap;
        uint32_t cap = p_cap;
#else
        uint32_t cap = (working_bytes > 0ULL && working_bytes <= p_l2 &&
                        (uint64_t)tasks <= (uint64_t)l2_cap * 2ULL)
                           ? l2_cap
                           : p_cap;
#endif
        return (tasks < cap) ? tasks : cap;
    }
    if (lane_kind == KONT_LANE_BG_E_CORE) {
#ifdef MUTANT_LANE_BG_STEAL_PCORE
        uint32_t e_cap = p_cap + e_cores;
#else
        uint32_t e_cap = (e_cores > 0u) ? e_cores : 1u;
#endif
        return (tasks < e_cap) ? tasks : e_cap;
    }
    /* KONT_LANE_ALL_ASYNC: zero-barrier embarrassingly parallel batch work. */
    uint32_t all_cap = p_cap + e_cores;
    return (tasks < all_cap) ? tasks : all_cap;
}

/* --- M2 (H21): Proof-Carrying `Byte-DFA x H19` Single-Wave Draft Compaction --- */

typedef struct {
    uint32_t wave_len;       /* total compacted tokens <= 63 */
    uint32_t forced_count;   /* contiguous |legal|==1 Byte-DFA prefix included */
    uint32_t memo_count;     /* H19 grafted continuation tokens appended */
    uint64_t forced_mask;    /* bit i == 1 iff position i is DFA singleton-forced */
} kont_h21_compact_plan_t;

static inline kont_h21_compact_plan_t kont_h21_compact_draft(const uint32_t *forced_toks,
                                                             uint32_t n_forced,
                                                             const uint32_t *memo_toks,
                                                             uint32_t n_memo,
                                                             uint32_t max_w,
                                                             uint32_t *out_wave) {
    kont_h21_compact_plan_t plan = {0u, 0u, 0u, 0ULL};
    uint32_t cap = max_w;
#ifndef MUTANT_H21_ALLOW_OVER_63
    if (cap > KONT_SILICON_MAX_WAVE_DRAFT) {
        cap = KONT_SILICON_MAX_WAVE_DRAFT;
    }
#endif
    uint32_t take_f = (forced_toks && n_forced > 0u)
                          ? ((n_forced < cap) ? n_forced : cap)
                          : 0u;
    uint32_t rem = cap - take_f;
    uint32_t take_m = (memo_toks && n_memo > 0u && rem > 0u)
                          ? ((n_memo < rem) ? n_memo : rem)
                          : 0u;
    for (uint32_t i = 0u; i < take_f; ++i) {
        if (out_wave) out_wave[i] = forced_toks[i];
        if (i < 63u) plan.forced_mask |= (1ULL << i);
    }
    for (uint32_t j = 0u; j < take_m; ++j) {
        if (out_wave) out_wave[take_f + j] = memo_toks[j];
    }
    plan.forced_count = take_f;
    plan.memo_count = take_m;
    plan.wave_len = take_f + take_m;
    return plan;
}

/* Exact greedy verification over compacted wave: forced tokens (bit i == 1)
 * can still be double-checked against target oracle (`Audit0ULP` fail-closed). */
static inline uint32_t kont_h21_verify_compacted(const uint32_t *wave,
                                                 const uint32_t *target,
                                                 uint32_t wave_len) {
    if (!wave || !target) return 0u;
    for (uint32_t i = 0u; i < wave_len; ++i) {
        if (wave[i] != target[i]) {
#ifdef MUTANT_H21_VERIFY_SKIP_MISMATCH
            return (i < wave_len) ? (i + 1u) : i;
#else
            return i;
#endif
        }
    }
    return wave_len;
}

/* --- H22: Unified 4-Stage Actor Request Cascade Selector --- */

static inline uint32_t kont_h22_select_cascade_stage(int32_t sf_eligible,
                                                     int32_t sf_hit,
                                                     uint32_t memo_avail,
                                                     uint32_t prompt_tokens,
                                                     uint32_t peer_match_blocks,
                                                     uint32_t victim_queue_depth) {
#ifdef MUTANT_H22_INVERT_ORDER
    if (memo_avail > 0u) return KONT_CASCADE_MEMO_GRAFT;
    if (sf_eligible && sf_hit) return KONT_CASCADE_SINGLE_FLIGHT;
#else
    if (sf_eligible && sf_hit) return KONT_CASCADE_SINGLE_FLIGHT;
    if (memo_avail > 0u) return KONT_CASCADE_MEMO_GRAFT;
#endif
    if (prompt_tokens >= KONT_SILICON_MIN_PROBE_TOKENS && peer_match_blocks > 0u) {
        return KONT_CASCADE_PREFIX_ROUTE;
    }
    if (victim_queue_depth >= KONT_SILICON_MIN_STEAL_DEPTH) {
        return KONT_CASCADE_BRANCH_STEAL;
    }
    return KONT_CASCADE_LOCAL_EXEC;
}

/* --- Runtime Probing & Mach QoS API (`csrc/core/silicon_concurrency.c`) --- */

int32_t kont_silicon_probe_topology(kont_silicon_topo_t *out);
int32_t kont_silicon_probe_u64(uint64_t out12[12]);
/* Returns 1 if OS thread QoS/priority hint was applied cleanly, 0 on no-op/unsupported. */
int32_t kont_silicon_apply_lane_qos(uint32_t lane_kind);
/* Query current thread's macOS QoS class numeric ID (0 on non-Apple POSIX). */
uint32_t kont_silicon_current_qos_class(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SILICON_CONCURRENCY_H */
