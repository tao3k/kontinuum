/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 12-Mutant Red-Team Suite for Autonomous
 * Single-CB Cold-Tail VPT Migration & Shared-Expert Critical-Path DAG
 * Decoupling (`REQ-EMMU-72..73`, `kont_emmu_vpt_migration_dag.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_vpt_migration_dag.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Shared-Expert multi-tile half-core SRAM bound */
    uint32_t sram = KONT_SH_MULTITILE_SRAM_BYTES;
#ifdef MUTANT_SRAM_OVERFLOW
    sram = 16512u;
#endif
    assert(sram <= KONT_SH_MULTITILE_HALF_CORE_CAP);

    /* 2. Cold-tail migration admission gate: Audit-Exact, bank_count>=2, cold_stratum capacity */
    uint32_t nE    = 16u + (nondet_u32() & 255u);
    uint32_t nHot  = 8u + (nondet_u32() & 31u);
    __CPROVER_assume(nHot <= nE);
    uint32_t reqK  = nondet_u32() & 524287u;
    uint32_t capK  = nondet_u32() & 524287u;
    uint32_t bc    = 1u + (nondet_u32() & 7u);
    uint32_t audit = nondet_u32() & 1u;
    kont_cold_migration_plan_t mp = { 0u, 16u, nE, nHot, 8u, capK, reqK, bc, audit };
    int mok = kont_cold_migration_plan_ok(&mp);
#ifdef MUTANT_AUDIT_ALLOWS_MIGRATION
    if (audit != 0u) mok = 1;
#endif
#ifdef MUTANT_SINGLE_BANK_MIGRATION
    if (bc < 2u) mok = 1;
#endif
#ifdef MUTANT_COLD_STRATUM_OVERFLOW
    if (reqK > capK) mok = 1;
#endif
    if (audit != 0u) assert(mok == 0);
    if (bc < 2u)     assert(mok == 0);
    if (reqK > capK) assert(mok == 0);

    /* 3. Per-expert migration immunity (SLC-hot, Audit-Exact, non-Q4_K) */
    uint32_t m_hot = kont_cold_migration_should_migrate(1u, 0u, KONT_VPT_MIGRATE_SRC_Q4K);
    uint32_t m_aud = kont_cold_migration_should_migrate(0u, 1u, KONT_VPT_MIGRATE_SRC_Q4K);
    uint32_t m_q2  = kont_cold_migration_should_migrate(0u, 0u, KONT_VPT_MIGRATE_DST_Q2_EMMU);
    uint32_t m_ok  = kont_cold_migration_should_migrate(0u, 0u, KONT_VPT_MIGRATE_SRC_Q4K);
#ifdef MUTANT_HOT_EXPERT_MIGRATED
    m_hot = 1u;
#endif
#ifdef MUTANT_AUDIT_EXPERT_MIGRATED
    m_aud = 1u;
#endif
#ifdef MUTANT_Q2_REMIGRATED
    m_q2 = 1u;
#endif
#ifdef MUTANT_COLD_Q4K_BLOCKED
    m_ok = 0u;
#endif
    assert(m_hot == 0u && m_aud == 0u && m_q2 == 0u && m_ok == 1u);

    /* 4. Atomic shadow-bank disjointness (zero torn reads!) */
    uint32_t banks  = 2u + (nondet_u32() & 3u);
    uint32_t active = nondet_u32() & 7u;
    __CPROVER_assume(active < banks);
    uint32_t shadow = kont_vpt_shadow_bank_index(active, banks);
#ifdef MUTANT_SHADOW_EQUALS_ACTIVE
    shadow = active;
#endif
#ifdef MUTANT_SHADOW_OOB
    shadow = banks;
#endif
    assert(shadow < banks);
    assert(shadow != active);

    /* 5. Canonical Decoupled DAG Soundness & Critical-Path Properties */
    kont_ffn_dag_schedule_t dag = kont_ffn_dag_canonical_decoupled();
#ifdef MUTANT_DAG_SHDN_AFTER_REDUCE
    dag.st_sh_dn = dag.st_reduce;
#endif
#ifdef MUTANT_DAG_COALESCE_BEFORE_ROUTER
    dag.st_coalesce = dag.st_router;
#endif
    assert(kont_ffn_dag_schedule_ok(&dag) == 1);
    assert(dag.st_router < dag.st_sh_gu);
    assert(dag.st_sh_gu == dag.st_coalesce);
    assert(dag.st_sh_dn == dag.st_sparse_gu);

    /* 6. Shared-Expert multi-tile promotion bounds */
    uint32_t b_small = nondet_u32() & 127u;
    int sm_ok = kont_shared_expert_multitile_ok(b_small, 256u, 512u);
#ifdef MUTANT_SMALL_BATCH_MULTITILE
    sm_ok = 1;
#endif
    assert(sm_ok == 0);
    assert(kont_shared_expert_multitile_ok(256u, 256u, 512u) == 1);
    return 0;
}
