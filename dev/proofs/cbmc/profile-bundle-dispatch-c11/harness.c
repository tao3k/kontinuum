/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Model-Blind Kernel Dispatch Policy Table Validator & Selector +
 *   Overflow-Free SSM Speculative Ring Budget Guard (`csrc/core/profile_dispatch.c`).
 *
 *   Directly `#include`s production `profile_dispatch.c` and mirrors Lean 4 Theorems 2, 4, 6
 *   (`dev/proofs/lean/ProfileDrivenModelKernelFramework.lean`):
 *     - Fail-closed `Audit0ULP` custody (`enforce_0ulp => selected rule is 0-ULP certified`).
 *     - Strict hardware SRAM ceiling (`selected rule sram_bytes <= max_sram_bytes`).
 *     - Forged FNV-64 dispatch table digest tamper rejection.
 *     - Overflow-free SSM ring budget (`rows * ssm_slot_bytes <= ring_budget_mib * 1 MiB`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_NON_0ULP_RULE MUTANT_SKIP_SRAM_CAP_CHECK MUTANT_ACCEPT_FORGED_DISPATCH_DIGEST MUTANT_SKIP_SSM_RING_BUDGET_GUARD
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_profile_dispatch.h"
#include "profile_dispatch.c"

extern uint32_t nondet_uint32(void);
extern uint8_t  nondet_uint8(void);

int main(void) {
    /* 1. Build a 4-rule dispatch table with FastCommodity, oversized SRAM, and Audit0ULP rules. */
    kont_kernel_dispatch_table_t tbl;
    memset(&tbl, 0, sizeof(tbl));
    tbl.magic          = KONT_KDT_MAGIC;
    tbl.version        = KONT_KDT_VERSION;
    tbl.rule_count     = 4u;
    tbl.max_sram_bytes = 32768u;
    tbl.generation     = 1u;
    tbl.require_0ulp   = 0u;

    /* Rule 0: FastCommodity BM=8 SwiGLU (NOT 0-ULP certified). */
    tbl.rules[0] = (kont_kernel_dispatch_rule_t){
        KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_ANY, 0u, 0u,
        5u, 8u, 1u, 1048576u, 2048u, KONT_KSLOT_M_Q2T_SWIGLU_BM8
    };
    /* Rule 1: Oversized 49152 B SRAM rule (exceeds Apple8 32768 B ceiling!). */
    tbl.rules[1] = (kont_kernel_dispatch_rule_t){
        KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_ANY, 1u, 0u,
        5u, 16u, 1u, 1048576u, 49152u, KONT_KSLOT_CU_Q2T_SWIGLU_0ULP
    };
    /* Rule 2: Certified 0-ULP BM=8 SwiGLU fitting in 2048 B SRAM. */
    tbl.rules[2] = (kont_kernel_dispatch_rule_t){
        KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_ANY, 1u, 0u,
        5u, 65536u, 1u, 1048576u, 2048u, KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8
    };
    /* Rule 3: Certified 0-ULP BM=4 fallback. */
    tbl.rules[3] = (kont_kernel_dispatch_rule_t){
        KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_ANY, 1u, 0u,
        1u, 65536u, 1u, 1048576u, 2048u, KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B4
    };
    tbl.digest_fnv64 = kont_kernel_dispatch_digest_fnv64(&tbl);
    assert(tbl.digest_fnv64 != 0ULL);
    assert(kont_kernel_dispatch_validate(&tbl, 0u) == 1);

    /* 2. Under Audit0ULP (require_0ulp=1), Rule 0 (Fast) & Rule 1 (SRAM>32KiB) MUST be skipped -> Rule 2! */
    uint32_t B = nondet_uint32();
    uint32_t N = nondet_uint32();
    __CPROVER_assume(B >= 5u && B <= 8u);
    __CPROVER_assume(N >= 1u && N <= 248320u);
    uint32_t sel_audit = kont_kernel_dispatch_select(
        &tbl, KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_FAST, B, N, 1u,
        KONT_KSLOT_GENESIS_0ULP);
    assert(sel_audit == KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8);

    /* 3. Under FastCommodity (require_0ulp=0), B=12 skips Rule 0 (max_b=8) AND skips Rule 1 (SRAM>32KiB) -> Rule 2! */
    uint32_t sel_sram = kont_kernel_dispatch_select(
        &tbl, KONT_KOP_FUSED_SWIGLU, KONT_KDTYPE_Q2T, KONT_KREGIME_FAST, 12u, N, 0u,
        KONT_KSLOT_GENESIS_0ULP);
    assert(sel_sram == KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8);

    /* 4. Forged digest tamper MUST be rejected fail-closed. */
    kont_kernel_dispatch_table_t bad = tbl;
    bad.digest_fnv64 ^= 1ULL;
    assert(kont_kernel_dispatch_validate(&bad, 0u) == 0);

    /* 5. Overflow-free SSM ring budget guard (Lean Thm 4): rows * slot_bytes <= budget_mib * 1MiB!
     * Use concrete 27B/compact slot geometries + symbolic budget so 64-bit SAT finishes in < 1s. */
    uint32_t bud_mib = nondet_uint32();
    uint8_t  slot_sel = nondet_uint8();
    __CPROVER_assume(bud_mib >= 64u && bud_mib <= 2048u);
    __CPROVER_assume(slot_sel < 3u);
    uint32_t slot_b = (slot_sel == 0u) ? 44826624u    /* Exact 27B 42.75 MiB Q8_0 GDN slot */
                    : (slot_sel == 1u) ? 16777216u    /* 16 MiB mid-scale GDN slot */
                                       : 67108864u;   /* 64 MiB large GDN slot */
    uint32_t rows = kont_ssm_ring_max_rows_checked(bud_mib, slot_b);
    assert((uint64_t)rows * (uint64_t)slot_b <= (uint64_t)bud_mib * 1048576ULL);
    assert(kont_ssm_ring_max_rows_checked(512u, 44826624u) == 11u);
    assert(kont_ssm_ring_max_rows_checked(0u, 44826624u) == 0u);
    assert(kont_ssm_ring_max_rows_checked(512u, 0u) == 0u);

    return 0;
}
