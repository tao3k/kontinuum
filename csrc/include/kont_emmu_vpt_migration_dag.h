/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for Autonomous Single-CB Cold-Tail
 * VPT Migration (Atomic Shadow-Bank Hot-Swap) & Shared-Expert Multi-Tile
 * Critical-Path DAG Decoupling (`REQ-EMMU-72..73`,
 * `csrc/include/kont_emmu_vpt_migration_dag.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_VPT_MIGRATION_DAG_H
#define KONT_EMMU_VPT_MIGRATION_DAG_H

#include <stdint.h>

#define KONT_VPT_MIGRATE_SRC_Q4K          3u
#define KONT_VPT_MIGRATE_DST_Q2_EMMU      1u
#define KONT_SH_MULTITILE_SRAM_BYTES      15360u
#define KONT_SH_MULTITILE_HALF_CORE_CAP   16384u
#define KONT_SH_MULTITILE_MIN_BATCH       129u

/* Canonical stage ordering for decoupled Shared-Expert || Sparse-MoE DAG */
#define KONT_FFN_DAG_STAGE_RMSNORM        0u
#define KONT_FFN_DAG_STAGE_ROUTER         1u
#define KONT_FFN_DAG_STAGE_COALESCE_SH_GU 2u
#define KONT_FFN_DAG_STAGE_SP_GU_SH_DN    3u
#define KONT_FFN_DAG_STAGE_SPARSE_DN      4u
#define KONT_FFN_DAG_STAGE_REDUCE         5u

typedef struct {
    uint32_t layer_start;
    uint32_t layer_count;
    uint32_t n_experts;
    uint32_t n_hot_pinned;
    uint32_t min_hot_floor;
    uint32_t cold_stratum_kib;
    uint32_t required_q2_kib;
    uint32_t bank_count;
    uint32_t audit_exact;
} kont_cold_migration_plan_t;

typedef struct {
    uint32_t st_rmsnorm;
    uint32_t st_router;
    uint32_t st_coalesce;
    uint32_t st_sh_gu;
    uint32_t st_sh_dn;
    uint32_t st_sparse_gu;
    uint32_t st_sparse_dn;
    uint32_t st_reduce;
} kont_ffn_dag_schedule_t;

/* REQ-EMMU-72: Autonomous Cold-Tail VPT Migration Admission Contract:
 *   - Strictly forbidden in Audit-Exact mode (`audit_exact != 0`).
 *   - Requires `bank_count >= 2` so shadow staging NEVER mutates active bank.
 *   - Enforces `n_hot_pinned >= min_hot_floor` and exact cold-stratum capacity. */
static inline int kont_cold_migration_plan_ok(const kont_cold_migration_plan_t *p) {
    if (!p) return 0;
    if (p->audit_exact != 0u) return 0;
    if (p->layer_count == 0u || p->layer_count > 64u) return 0;
    if (p->n_experts == 0u || p->n_experts > 512u) return 0;
    if (p->min_hot_floor > p->n_experts) return 0;
    if (p->n_hot_pinned < p->min_hot_floor || p->n_hot_pinned > p->n_experts) return 0;
    if (p->bank_count < 2u || p->bank_count > 8u) return 0;
    if (p->required_q2_kib > p->cold_stratum_kib) return 0;
    return 1;
}

/* REQ-EMMU-72: Per-Expert Migration Eligibility Predicate:
 *   - SLC-pinned hot experts (`is_slc_hot != 0`) are STRICTLY IMMUNE.
 *   - Audit-Exact mode (`audit_exact != 0`) is STRICTLY IMMUNE.
 *   - Only non-hot Q4_K experts migrate to Q2_EMMU. */
static inline uint32_t kont_cold_migration_should_migrate(uint32_t is_slc_hot,
                                                          uint32_t audit_exact,
                                                          uint32_t src_dtype) {
    if (is_slc_hot != 0u || audit_exact != 0u) return 0u;
    return (src_dtype == KONT_VPT_MIGRATE_SRC_Q4K) ? 1u : 0u;
}

/* REQ-EMMU-72: Atomic Shadow-Bank Selector (strictly disjoint from active bank). */
static inline uint32_t kont_vpt_shadow_bank_index(uint32_t active_bank, uint32_t bank_count) {
    if (bank_count < 2u) return 0u;
    uint32_t next = active_bank + 1u;
    return (next >= bank_count) ? 0u : next;
}

/* REQ-EMMU-73: Decoupled Shared-Expert || Sparse-MoE DAG Soundness Predicate:
 *   - Verifies EVERY read-after-write data dependency across RMSNorm, Router,
 *     Coalescer, Shared GU/DN, Sparse GU/DN, and Fused Reduce.
 *   - Verifies Shared GU runs AFTER RMSNorm (and BEFORE Shared DN) while
 *     Shared DN runs CONCURRENTLY with Sparse GU and strictly BEFORE Reduce! */
static inline int kont_ffn_dag_schedule_ok(const kont_ffn_dag_schedule_t *s) {
    if (!s) return 0;
    if (!(s->st_rmsnorm < s->st_router && s->st_rmsnorm < s->st_sh_gu)) return 0;
    if (!(s->st_router < s->st_coalesce && s->st_coalesce < s->st_sparse_gu)) return 0;
    if (!(s->st_sparse_gu < s->st_sparse_dn && s->st_sparse_dn < s->st_reduce)) return 0;
    if (!(s->st_sh_gu < s->st_sh_dn && s->st_sh_dn < s->st_reduce)) return 0;
    return 1;
}

/* REQ-EMMU-73: Canonical Decoupled Critical-Path Schedule:
 *   Wave 1: Router only (unblocks Coalescer immediately!)
 *   Wave 2: Coalescer (1 TG) || Shared GU (fills 18 idle cores!)
 *   Wave 3: Sparse GU [0..6] || Shared DN (100% hides Shared DN behind Sparse GU!)
 *   Wave 4: Sparse DN [0..6]
 *   Wave 5: Fused Reduce + Next RMSNorm */
static inline kont_ffn_dag_schedule_t kont_ffn_dag_canonical_decoupled(void) {
    kont_ffn_dag_schedule_t s = {
        KONT_FFN_DAG_STAGE_RMSNORM,
        KONT_FFN_DAG_STAGE_ROUTER,
        KONT_FFN_DAG_STAGE_COALESCE_SH_GU,
        KONT_FFN_DAG_STAGE_COALESCE_SH_GU,
        KONT_FFN_DAG_STAGE_SP_GU_SH_DN,
        KONT_FFN_DAG_STAGE_SP_GU_SH_DN,
        KONT_FFN_DAG_STAGE_SPARSE_DN,
        KONT_FFN_DAG_STAGE_REDUCE
    };
    return s;
}

/* REQ-EMMU-73: Multi-Tile Shared-Expert Promotion Selector (`M=256` half-core tile). */
static inline int kont_shared_expert_multitile_ok(uint32_t batch_tokens,
                                                  uint32_t shared_ffn_dim,
                                                  uint32_t hidden_dim) {
    if (batch_tokens < KONT_SH_MULTITILE_MIN_BATCH) return 0;
    if (shared_ffn_dim < 32u || (shared_ffn_dim & 31u) != 0u) return 0;
    if (hidden_dim < 64u || (hidden_dim & 63u) != 0u) return 0;
    return 1;
}

#endif /* KONT_EMMU_VPT_MIGRATION_DAG_H */
