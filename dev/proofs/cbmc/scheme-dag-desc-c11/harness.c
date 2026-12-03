/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Scheme-Lowered Compute DAG Descriptor Validator & Hot-Loop Predicates (`dag_desc.c`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_AUDIT_DOWNGRADE MUTANT_SKIP_BOUNDS_CHECK MUTANT_FORGE_ZERO_DIGEST MUTANT_BYPASS_4SG_FLAG
 */

#include <assert.h>
#include <stdint.h>

#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint32_t nondet_uint32(void);
extern uint16_t nondet_uint16(void);
extern uint64_t nondet_uint64(void);

int main(void) {
    /* 1. Default DAG descriptor validates for both Audit0ULP and FastCommodity modes. */
    kont_dag_desc_t def_audit, def_fast;
    kont_dag_desc_init_default(&def_audit, 1u);
    kont_dag_desc_init_default(&def_fast, 0u);
    assert(kont_dag_desc_validate(&def_audit, 1u) == 1);
    assert(kont_dag_desc_validate(&def_fast, 0u) == 1);
    assert(def_audit.dag_digest_fnv64 != 0ULL);
    assert(def_audit.dag_digest_fnv64 != def_fast.dag_digest_fnv64);

    /* 2. Custody non-downgrade: FastCommodity DAG & Audit0ULP+FastB1 MUST fail closed. */
    assert(kont_dag_desc_validate(&def_fast, 1u) == 0);
    kont_dag_desc_t audit_plus_fast = def_audit;
    audit_plus_fast.flags |= KONT_DAG_METAL_FAST_B1_DECODE;
    audit_plus_fast.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&audit_plus_fast);
    assert(kont_dag_desc_validate(&audit_plus_fast, 1u) == 0);
    assert(kont_dag_metal_fast_b1_allowed(&def_audit, 1) == 0);
    assert(kont_dag_metal_fast_b1_allowed(&def_fast, 0) == 1);

    /* 3. Forged zero or mismatched digest MUST fail closed. */
    kont_dag_desc_t forged = def_audit;
    forged.dag_digest_fnv64 = 0ULL;
    assert(kont_dag_desc_validate(&forged, 1u) == 0);
    forged.dag_digest_fnv64 = def_audit.dag_digest_fnv64 ^ 1ULL;
    assert(kont_dag_desc_validate(&forged, 1u) == 0);

    /* 4. Unknown flag bits & out-of-bounds thresholds MUST fail closed even with valid digest. */
    kont_dag_desc_t bad_flags = def_audit;
    bad_flags.flags |= (1u << 28);
    bad_flags.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&bad_flags);
    assert(kont_dag_desc_validate(&bad_flags, 1u) == 0);

    /* Bit 26 (KONT_DAG_CUDA_GDN_STATE_Q8) is strictly FastCommodity-only: MUST fail closed under Audit0ULP. */
    kont_dag_desc_t audit_plus_cu_gdn8 = def_audit;
    audit_plus_cu_gdn8.flags |= KONT_DAG_CUDA_GDN_STATE_Q8;
    audit_plus_cu_gdn8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&audit_plus_cu_gdn8);
    assert(kont_dag_desc_validate(&audit_plus_cu_gdn8, 1u) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&def_audit, 1) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&def_audit, 0) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&def_fast, 1) == 0);
    kont_dag_desc_t fast_with_gdn8 = def_fast;
    fast_with_gdn8.flags |= KONT_DAG_CUDA_GDN_STATE_Q8;
    fast_with_gdn8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&fast_with_gdn8);
    assert(kont_dag_desc_validate(&fast_with_gdn8, 0u) == 1);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&fast_with_gdn8, 0) == 1);

    /* Bit 21 (KONT_DAG_CUDA_GDN_STATE_F16) is strictly FastCommodity-only: MUST fail closed under Audit0ULP. */
    kont_dag_desc_t audit_plus_cu_gdn16 = def_audit;
    audit_plus_cu_gdn16.flags |= KONT_DAG_CUDA_GDN_STATE_F16;
    audit_plus_cu_gdn16.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&audit_plus_cu_gdn16);
    assert(kont_dag_desc_validate(&audit_plus_cu_gdn16, 1u) == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&def_audit, 1) == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&def_audit, 0) == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&def_fast, 1) == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&def_fast, 0) == 1);

    kont_dag_desc_t oob = def_audit;
    oob.cuda_graph_max_batch = (uint16_t)(KONT_DAG_MAX_CUDA_GRAPH_BATCH + 1u);
    oob.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&oob);
    assert(kont_dag_desc_validate(&oob, 1u) == 0);

    kont_dag_desc_t zero_b = def_audit;
    zero_b.metal_moe_4sg_min_batch = 0u;
    zero_b.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&zero_b);
    assert(kont_dag_desc_validate(&zero_b, 1u) == 0);

    /* 5. Symbolic Scheme-owned DAG descriptor validation on last-stage threshold. */
    kont_dag_desc_t sym = def_audit;
    sym.flags |= KONT_DAG_SCHEME_OWNED;
    uint16_t cg_max = nondet_uint16();
    sym.cuda_graph_max_batch = cg_max;
    sym.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&sym);
    int32_t v = kont_dag_desc_validate(&sym, 1u);
    if (cg_max <= KONT_DAG_MAX_CUDA_GRAPH_BATCH) {
        assert(v == 1);
    } else {
        assert(v == 0);
    }

    /* 6. Symbolic bit-accurate proof of O(1) hot-loop DAG predicates across arbitrary inputs. */
    kont_dag_desc_t no4sg = def_audit;
    no4sg.flags = (def_audit.flags | KONT_DAG_SCHEME_OWNED) & ~KONT_DAG_METAL_MOE_4SG;
    no4sg.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&no4sg);
    assert(kont_dag_desc_validate(&no4sg, 1u) == 1);

    uint32_t B_any = nondet_uint32();
    uint32_t N_any = nondet_uint32();
    uint64_t ops_any = nondet_uint64();
#ifdef MUTANT_BYPASS_4SG_FLAG
    int res_4sg = (B_any >= (uint32_t)no4sg.metal_moe_4sg_min_batch) ? 1 : 0;
#else
    int res_4sg = kont_dag_metal_moe_4sg(&no4sg, N_any, B_any);
#endif
    assert(res_4sg == 0);
    assert(kont_dag_cpu_gqa_parallel(&no4sg, ops_any) ==
           ((ops_any >= (uint64_t)no4sg.cpu_gqa_min_ops) ? 1 : 0));
    assert(kont_dag_metal_moe_fused_rms(&no4sg, B_any) ==
           ((B_any >= (uint32_t)no4sg.metal_moe_rms_min_batch) ? 1 : 0));
    uint32_t pos_any = nondet_uint32();
    assert(kont_dag_cuda_splitk_gqa(&no4sg, pos_any) == ((pos_any >= 63u) ? 1 : 0));
    kont_dag_desc_t nosplit = no4sg;
    nosplit.flags &= ~KONT_DAG_CUDA_SPLITK_GQA;
    nosplit.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&nosplit);
    assert(kont_dag_desc_validate(&nosplit, 1u) == 1);
    assert(kont_dag_cuda_splitk_gqa(&nosplit, pos_any) == 0);

    uint32_t dt_any = nondet_uint32();
    uint32_t cols_any = nondet_uint32();
    assert(kont_dag_cuda_ptq1_alg_collapse(&no4sg, dt_any, cols_any) ==
           ((dt_any == 11u && cols_any >= 128u && (cols_any & 127u) == 0u) ? 1 : 0));
    kont_dag_desc_t noptq = no4sg;
    noptq.flags &= ~KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE;
    noptq.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&noptq);
    assert(kont_dag_desc_validate(&noptq, 1u) == 1);
    assert(kont_dag_cuda_ptq1_alg_collapse(&noptq, dt_any, cols_any) == 0);

    int32_t cl_any = (int32_t)(nondet_uint32() & 3u);
    assert(kont_dag_cuda_selective_logits(&no4sg, cl_any) == ((cl_any == 2) ? 1 : 0));
    uint32_t passes_any = nondet_uint32();
    uint32_t hblk_any   = nondet_uint32();
    assert(kont_dag_cuda_looped_depth(&no4sg, passes_any, hblk_any) ==
           ((passes_any > 1u || hblk_any > 0u) ? 1 : 0));
    kont_dag_desc_t nosel = no4sg;
    nosel.flags &= ~(KONT_DAG_CUDA_SELECTIVE_LOGITS | KONT_DAG_CUDA_LOOPED_DEPTH);
    nosel.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&nosel);
    assert(kont_dag_desc_validate(&nosel, 1u) == 1);
    assert(kont_dag_cuda_selective_logits(&nosel, cl_any) == 0);
    assert(kont_dag_cuda_looped_depth(&nosel, passes_any, hblk_any) == 0);

    assert(kont_dag_cuda_ptq1_q2t_allowed(&no4sg, dt_any, cols_any) ==
           ((dt_any == 11u && cols_any >= 128u && (cols_any & 127u) == 0u) ? 1 : 0));
    kont_dag_desc_t noq2t = no4sg;
    noq2t.flags &= ~KONT_DAG_CUDA_PTQ1_Q2T;
    noq2t.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&noq2t);
    assert(kont_dag_desc_validate(&noq2t, 1u) == 1);
    assert(kont_dag_cuda_ptq1_q2t_allowed(&noq2t, dt_any, cols_any) == 0);

    assert(kont_dag_cuda_lineage_gqa(&no4sg, B_any) ==
           ((B_any >= 2u && B_any <= 256u) ? 1 : 0));
    kont_dag_desc_t nolin = no4sg;
    nolin.flags &= ~KONT_DAG_CUDA_LINEAGE_GQA;
    nolin.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&nolin);
    assert(kont_dag_desc_validate(&nolin, 1u) == 1);
    assert(kont_dag_cuda_lineage_gqa(&nolin, B_any) == 0);

    uint32_t topk_any = nondet_uint32() & 7u;
    assert(kont_dag_cuda_splitk_mla(&no4sg, pos_any, topk_any) ==
           ((topk_any < 2u && pos_any >= 63u) ? 1 : 0));
    kont_dag_desc_t nomla = no4sg;
    nomla.flags &= ~KONT_DAG_CUDA_SPLITK_MLA;
    nomla.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&nomla);
    assert(kont_dag_desc_validate(&nomla, 1u) == 1);
    assert(kont_dag_cuda_splitk_mla(&nomla, pos_any, topk_any) == 0);

    assert(kont_dag_cuda_lineage_mla(&no4sg, B_any, topk_any) ==
           ((topk_any < 2u && B_any >= 2u && B_any <= 256u) ? 1 : 0));
    kont_dag_desc_t nolmla = no4sg;
    nolmla.flags &= ~KONT_DAG_CUDA_LINEAGE_MLA;
    nolmla.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&nolmla);
    assert(kont_dag_desc_validate(&nolmla, 1u) == 1);
    assert(kont_dag_cuda_lineage_mla(&nolmla, B_any, topk_any) == 0);

    return 0;
}
