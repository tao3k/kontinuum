/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Unified Backend-Agnostic Plan Bytecode VM (`kont_plan_vm_exec` in
 *   `csrc/core/plan_bytecode.c`):
 *     - Fail-closed `Audit0ULP` runtime dispatch custody (zero non-0ULP ops
 *       ever reach the backend callback when `require_0ulp == 1`).
 *     - Fail-closed opcode bounds enforcement (`op->opcode < KONT_PLAN_OP_COUNT`).
 *     - Exact layer/op accounting, fused-op counting, and `KONT_PLAN_VM_LAYER_DONE`
 *       early-exit semantics across both unrolled programs and fallback op tables.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_VM_SKIP_AUDIT_CUSTODY MUTANT_VM_SKIP_OPCODE_BOUNDS
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_plan_bytecode.h"
#include "plan_bytecode.c"

extern uint8_t  nondet_uint8(void);
extern uint16_t nondet_uint16(void);

typedef struct {
    uint32_t seen_ops;
    uint32_t non_0ulp_seen;
    uint32_t oob_op_seen;
    uint8_t  stop_layer1_op0;
} cbmc_vm_ctx_t;

static int32_t cbmc_vm_cb(void *vctx, uint32_t layer_idx,
                          const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    cbmc_vm_ctx_t *c = (cbmc_vm_ctx_t *)vctx;
    (void)gop;
    c->seen_ops++;
    if (op) {
        if ((op->flags & (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u) c->non_0ulp_seen++;
        if (op->opcode >= (uint16_t)KONT_PLAN_OP_COUNT) c->oob_op_seen++;
    }
    if (c->stop_layer1_op0 && is_last_layer && layer_idx == 1u) {
        return KONT_PLAN_VM_LAYER_DONE;
    }
    return KONT_PLAN_VM_CONT;
}

int main(void) {
    kont_plan_op_t ops[4] = {
        { KONT_PLAN_OP_RMSNORM_ATT,       KONT_SCRATCH_X,  KONT_SCRATCH_NONE, KONT_SCRATCH_XB,  KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, 0u, 0u, 0u },
        { KONT_PLAN_OP_RESIDUAL_RMS_NEXT, KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_XB,  (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_FUSED_NEXT_RMS), 0u, 1u, 0u },
        { KONT_PLAN_OP_SSM_DELTANET,      KONT_SCRATCH_XB, KONT_SCRATCH_KV_CACHE, KONT_SCRATCH_SSM_O, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, 1u, 0u, 0u },
        { KONT_PLAN_OP_RESIDUAL_ADD,      KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_X,   (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_ALLOW_INPLACE), 1u, 0u, 0u }
    };
    kont_plan_program_t prog = {
        KONT_PLAN_MAGIC, KONT_PLAN_VERSION, 4u, 2u, 2u, 1u,
        1u, 1u, 1u, 0u, 0u, 1u, 1ULL, ops
    };

    /* 1. Valid 2-layer unrolled run + fused op telemetry. */
    cbmc_vm_ctx_t ctx = { 0u, 0u, 0u, 0u };
    kont_plan_vm_stats_t st;
    assert(kont_plan_vm_exec(&prog, NULL, 0u, 2u, 1u, cbmc_vm_cb, &ctx, &st) == 1);
    assert(ctx.seen_ops == 4u && st.ops_dispatched == 4ULL && st.fused_ops_dispatched == 1ULL && st.layers_executed == 2u);
    assert(ctx.non_0ulp_seen == 0u && ctx.oob_op_seen == 0u);

    /* 2. Early LAYER_DONE on last layer skips remaining ops of layer 1 cleanly. */
    cbmc_vm_ctx_t ctx_early = { 0u, 0u, 0u, 1u };
    assert(kont_plan_vm_exec(&prog, NULL, 0u, 2u, 1u, cbmc_vm_cb, &ctx_early, &st) == 1);
    assert(ctx_early.seen_ops == 3u && st.ops_dispatched == 3ULL);

    /* 3. Symbolic Audit0ULP custody inside VM (catches MUTANT_VM_SKIP_AUDIT_CUSTODY). */
    uint8_t sym_flags = nondet_uint8() & (uint8_t)KONT_PLAN_OP_FLAG_KNOWN_MASK;
    ops[2].flags = sym_flags;
    cbmc_vm_ctx_t ctx_aud = { 0u, 0u, 0u, 0u };
    int32_t rc_aud = kont_plan_vm_exec(&prog, NULL, 0u, 2u, 1u, cbmc_vm_cb, &ctx_aud, &st);
    assert(ctx_aud.non_0ulp_seen == 0u);
    if ((sym_flags & KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u) {
        assert(rc_aud == 0);
    } else {
        assert(rc_aud == 1);
    }
    ops[2].flags = KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;

    /* 4. Symbolic opcode bounds inside VM (catches MUTANT_VM_SKIP_OPCODE_BOUNDS). */
    uint16_t sym_op = nondet_uint16();
    __CPROVER_assume(sym_op < 64u);
    ops[3].opcode = sym_op;
    cbmc_vm_ctx_t ctx_op = { 0u, 0u, 0u, 0u };
    int32_t rc_op = kont_plan_vm_exec(&prog, NULL, 0u, 2u, 1u, cbmc_vm_cb, &ctx_op, &st);
    assert(ctx_op.oob_op_seen == 0u);
    if (sym_op >= (uint16_t)KONT_PLAN_OP_COUNT) {
        assert(rc_op == 0);
    } else {
        assert(rc_op == 1);
    }
    ops[3].opcode = KONT_PLAN_OP_RESIDUAL_ADD;

    /* 5. Fallback ops path when `prog == NULL`. */
    const int32_t fb[2] = { (int32_t)KONT_PLAN_OP_RMSNORM_ATT, (int32_t)KONT_PLAN_OP_RESIDUAL_ADD };
    cbmc_vm_ctx_t ctx_fb = { 0u, 0u, 0u, 0u };
    assert(kont_plan_vm_exec(NULL, fb, 2u, 2u, 1u, cbmc_vm_cb, &ctx_fb, &st) == 1);
    assert(ctx_fb.seen_ops == 4u && st.layers_executed == 2u);

    return 0;
}
