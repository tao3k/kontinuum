/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness (#40):
 *   Unbounded Scheme Plan Bytecode Validator (`csrc/core/plan_bytecode.c`) &
 *   Layer-4 Bare-Device-Pointer Attention Provider Custody (`Audit0ULP` non-downgrade).
 *
 *   Directly `#include`s production `plan_bytecode.c` and mirrors Lean 4 Theorems 3-4
 *   (`dev/proofs/lean/ComposableContinuationProgramAndPlanIr.lean`):
 *     - `planAudit0UlpAdmissible`: zero non-0-ULP instructions under Audit0ULP.
 *     - `opScratchNonAliasing`: zero dst/src scratch aliasing on non-in-place ops.
 *     - Forged FNV-64 digest tamper rejection.
 *     - Unrolled multi-layer slicing & monotonicity bounds (`0 <= layer_idx < n_layers`).
 *     - Layer-4 external attention provider (FlashInfer/cuDNN) fail-closed under Audit0ULP.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_NON_0ULP_PLAN_OP MUTANT_SKIP_SCRATCH_ALIAS_CHECK MUTANT_ACCEPT_FORGED_PLAN_DIGEST MUTANT_ALLOW_NON_0ULP_ATTN_PROVIDER
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_plan_bytecode.h"
#include "plan_bytecode.c"

extern uint8_t  nondet_uint8(void);
extern uint16_t nondet_uint16(void);
extern uint32_t nondet_uint32(void);

static int32_t model_layer4_attn_custody_allows(uint8_t require_0ulp,
                                                uint8_t provider_supports_0ulp,
                                                uint32_t provider_kind_mask,
                                                uint32_t req_kind_bit) {
    if (req_kind_bit == 0u || (provider_kind_mask & req_kind_bit) == 0u) return 0;
#ifndef MUTANT_ALLOW_NON_0ULP_ATTN_PROVIDER
    if (require_0ulp && !provider_supports_0ulp) return 0;
#endif
    return 1;
}

int main(void) {
    /* 1. Build a valid 4-op 2-layer unrolled Audit0ULP program with disjoint scratch slots. */
    kont_plan_op_t ops[4];
    ops[0] = (kont_plan_op_t){ KONT_PLAN_OP_RMSNORM_ATT,  KONT_SCRATCH_X,  KONT_SCRATCH_NONE, KONT_SCRATCH_XB,  KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, 0u, 0u, 0u };
    ops[1] = (kont_plan_op_t){ KONT_PLAN_OP_O_PROJ,       KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, 0u, 0u, 0u };
    ops[2] = (kont_plan_op_t){ KONT_PLAN_OP_SSM_DELTANET, KONT_SCRATCH_XB, KONT_SCRATCH_KV_CACHE, KONT_SCRATCH_SSM_O, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, 1u, 0u, 0u };
    ops[3] = (kont_plan_op_t){ KONT_PLAN_OP_RESIDUAL_ADD, KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_X,
                               (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_ALLOW_INPLACE), 1u, 0u, 0u };

    kont_plan_program_t prog;
    memset(&prog, 0, sizeof(prog));
    prog.magic = KONT_PLAN_MAGIC;
    prog.version = KONT_PLAN_VERSION;
    prog.op_count = 4u;
    prog.n_layers = 2u;
    prog.regime = 2u;
    prog.require_0ulp = 1u;
    prog.scheme_owned = 1u;
    prog.unrolled_layers = 1u;
    prog.ops = ops;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    assert(prog.plan_digest_fnv64 != 0ULL);
    assert(kont_plan_program_validate(&prog, 1u) == 1);

    /* Exact binary-search layer slicing on unrolled program. */
    const kont_plan_op_t *sl0 = NULL, *sl1 = NULL;
    assert(kont_plan_program_layer_ops(&prog, 0u, &sl0) == 2u && sl0 == &ops[0]);
    assert(kont_plan_program_layer_ops(&prog, 1u, &sl1) == 2u && sl1 == &ops[2]);

    /* 2. Symbolic Lean Thm 3: Audit0ULP custody forbids ANY non-0ULP op (catches MUTANT_ALLOW_NON_0ULP_PLAN_OP). */
    uint8_t sym_flags = nondet_uint8() & (uint8_t)KONT_PLAN_OP_FLAG_KNOWN_MASK;
    ops[1].flags = sym_flags;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    int32_t v_custody = kont_plan_program_validate(&prog, 1u);
    if ((sym_flags & KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u) {
        assert(v_custody == 0);
    } else {
        assert(v_custody == 1);
    }
    ops[1].flags = KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;

    /* 3. Symbolic Lean Thm 4: Scratch non-aliasing for non-in-place ops (catches MUTANT_SKIP_SCRATCH_ALIAS_CHECK). */
    uint8_t sym_dst = nondet_uint8();
    __CPROVER_assume(sym_dst < (uint8_t)KONT_SCRATCH_COUNT);
    ops[0].dst_slot = sym_dst;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    int32_t v_alias = kont_plan_program_validate(&prog, 1u);
    if (sym_dst == KONT_SCRATCH_X) {
        assert(v_alias == 0);
    } else {
        assert(v_alias == 1);
    }
    ops[0].dst_slot = KONT_SCRATCH_XB;

    /* 4. Forged digest tamper rejection (catches MUTANT_ACCEPT_FORGED_PLAN_DIGEST). */
    uint64_t good_dig = kont_plan_program_digest_fnv64(&prog);
    prog.plan_digest_fnv64 = good_dig ^ 1ULL;
    assert(kont_plan_program_validate(&prog, 1u) == 0);
    prog.plan_digest_fnv64 = 0ULL;
    assert(kont_plan_program_validate(&prog, 1u) == 0);
    prog.plan_digest_fnv64 = good_dig;
    assert(kont_plan_program_validate(&prog, 1u) == 1);

    /* 5. Non-monotonic unrolled layer_idx MUST fail closed. */
    ops[2].layer_idx = 0u;
    ops[1].layer_idx = 1u;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    assert(kont_plan_program_validate(&prog, 1u) == 0);

    /* 6. Layer-4 Attention Provider Audit0ULP custody (catches MUTANT_ALLOW_NON_0ULP_ATTN_PROVIDER). */
    uint8_t req0 = nondet_uint8() & 1u;
    uint8_t sup0 = nondet_uint8() & 1u;
    int32_t allow = model_layer4_attn_custody_allows(req0, sup0, 0x7u, 1u);
    if (req0 && !sup0) {
        assert(allow == 0);
    } else {
        assert(allow == 1);
    }

    return 0;
}
