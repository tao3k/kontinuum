/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness: Looped Recurrent Latent Depth
 * Pass Bounds, Disjoint Arena Slot Mapping, LoopCD Exit Identity & T=3 -> T=1
 * Runtime Downgrade Gate-Reset Conservation (`csrc/core/looped_depth.c`).
 *
 * Negative Mutants (every single mutant MUST be caught by CBMC):
 *   1. -DMUTANT_ALLOW_ZERO_OR_OOB_PASSES (accepts T == 0 or T > max_passes)
 *   2. -DMUTANT_STALE_EXTRA_PASS_GATE    (leaves extra-pass/coda gates active after T -> 1)
 *   3. -DMUTANT_CORRUPT_OMEGA_ZERO_BLEND (LoopCD omega == 0 perturbs s_final)
 *   4. -DMUTANT_NONZERO_STEP0_GATE       (pass 0 applies nonzero workspace/mixer gate)
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ALLOW_ZERO_OR_OOB_PASSES MUTANT_STALE_EXTRA_PASS_GATE MUTANT_CORRUPT_OMEGA_ZERO_BLEND MUTANT_NONZERO_STEP0_GATE
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

#define MAX_PASSES_CAP 4u
#define MAX_LAYERS_CAP 8u

typedef struct {
    uint32_t n_layers;
    uint32_t core_start;
    uint32_t core_end;
    uint32_t n_core;
    uint32_t max_passes;
    uint32_t active_passes;
    uint64_t fold_epoch;
    uint8_t  pass_gate_active[MAX_PASSES_CAP];
    uint8_t  coda_lora_active;
} looped_ctrl_t;

static uint32_t looped_total_slots(const looped_ctrl_t *c) {
    return c->n_layers + (c->max_passes - 1u) * c->n_core;
}

static uint32_t looped_logical_slot(const looped_ctrl_t *c, uint32_t pass_idx, uint32_t core_j) {
    if (pass_idx == 0u) return c->core_start + core_j;
    return c->n_layers + (pass_idx - 1u) * c->n_core + core_j;
}

static int32_t looped_set_passes(looped_ctrl_t *c, uint32_t new_T) {
#ifndef MUTANT_ALLOW_ZERO_OR_OOB_PASSES
    if (new_T < 1u || new_T > c->max_passes) return 0;
#endif
    c->active_passes = new_T;
    c->fold_epoch++;
    /* Pass 0 is ALWAYS frozen base trunk (`gate_active[0] == 0`). */
#ifdef MUTANT_NONZERO_STEP0_GATE
    c->pass_gate_active[0] = 1u;
#else
    c->pass_gate_active[0] = 0u;
#endif
    for (uint32_t p = 1u; p < MAX_PASSES_CAP; ++p) {
#ifdef MUTANT_STALE_EXTRA_PASS_GATE
        if (p < new_T) c->pass_gate_active[p] = 1u;
        /* BUG: forgets to clear previously active passes when downgrading T! */
#else
        c->pass_gate_active[p] = (p < new_T) ? 1u : 0u;
#endif
    }
#ifdef MUTANT_STALE_EXTRA_PASS_GATE
    if (new_T > 1u) c->coda_lora_active = 1u;
#else
    c->coda_lora_active = (new_T > 1u) ? 1u : 0u;
#endif
    return 1;
}

/* Exact fixed-point integer model of LoopCD-Hidden contrastive exit:
 * `out = s_final + omega * (s_final - s_ref)`. */
static int32_t looped_cd_exit(int32_t s_final, int32_t s_ref, int32_t omega) {
#ifdef MUTANT_CORRUPT_OMEGA_ZERO_BLEND
    return s_final + (omega + 1) * (s_final - s_ref);
#else
    return s_final + omega * (s_final - s_ref);
#endif
}

int main(void) {
    looped_ctrl_t ctrl;
    uint32_t n_layers   = nondet_uint32();
    uint32_t core_start = nondet_uint32();
    uint32_t core_end   = nondet_uint32();
    uint32_t max_passes = nondet_uint32();

    __CPROVER_assume(n_layers >= 3u && n_layers <= MAX_LAYERS_CAP);
    __CPROVER_assume(core_start >= 1u && core_start < n_layers - 1u);
    __CPROVER_assume(core_end > core_start && core_end <= n_layers - 1u);
    __CPROVER_assume(max_passes >= 2u && max_passes <= MAX_PASSES_CAP);

    ctrl.n_layers         = n_layers;
    ctrl.core_start       = core_start;
    ctrl.core_end         = core_end;
    ctrl.n_core           = core_end - core_start;
    ctrl.max_passes       = max_passes;
    ctrl.active_passes    = 1u;
    ctrl.fold_epoch       = 0ULL;
    ctrl.coda_lora_active = 0u;
    for (uint32_t p = 0u; p < MAX_PASSES_CAP; ++p) ctrl.pass_gate_active[p] = 0u;

    /* 1. Out-of-bounds pass counts (0 or > max_passes) MUST fail closed. */
    assert(looped_set_passes(&ctrl, 0u) == 0);
    assert(looped_set_passes(&ctrl, max_passes + 1u) == 0);

    /* 2. Upgrade to arbitrary valid T_hi in [2, max_passes]. */
    uint32_t t_hi = nondet_uint32();
    __CPROVER_assume(t_hi >= 2u && t_hi <= max_passes);
    uint64_t ep0 = ctrl.fold_epoch;
    assert(looped_set_passes(&ctrl, t_hi) == 1);
    assert(ctrl.fold_epoch == ep0 + 1ULL);
    assert(ctrl.pass_gate_active[0] == 0u);
    assert(ctrl.coda_lora_active == 1u);

    /* 3. Pairwise disjointness & bounds of logical KV/SSM arena slots across all (pass, layer). */
    uint32_t tot = looped_total_slots(&ctrl);
    uint32_t p1 = nondet_uint32(), p2 = nondet_uint32();
    uint32_t j1 = nondet_uint32(), j2 = nondet_uint32();
    __CPROVER_assume(p1 < t_hi && p2 < t_hi);
    __CPROVER_assume(j1 < ctrl.n_core && j2 < ctrl.n_core);
    uint32_t s1 = looped_logical_slot(&ctrl, p1, j1);
    uint32_t s2 = looped_logical_slot(&ctrl, p2, j2);
    assert(s1 < tot && s2 < tot);
    if (p1 != p2 || j1 != j2) {
        assert(s1 != s2);
    }
    /* Non-core prelude/coda layers never collide with extra-pass slots. */
    if (p1 > 0u) {
        assert(s1 >= ctrl.n_layers);
    }

    /* 4. Runtime downgrade T_hi -> T = 1 MUST clear every extra-pass gate & coda LoRA. */
    uint64_t ep1 = ctrl.fold_epoch;
    assert(looped_set_passes(&ctrl, 1u) == 1);
    assert(ctrl.fold_epoch == ep1 + 1ULL);
    assert(ctrl.coda_lora_active == 0u);
    for (uint32_t p = 0u; p < MAX_PASSES_CAP; ++p) {
        assert(ctrl.pass_gate_active[p] == 0u);
    }

    /* 5. LoopCD-Hidden contrastive exit identity when omega == 0. */
    int32_t sf = nondet_int32();
    int32_t sr = nondet_int32();
    __CPROVER_assume(sf >= -1000 && sf <= 1000);
    __CPROVER_assume(sr >= -1000 && sr <= 1000);
    __CPROVER_assume(sf != sr);
    assert(looped_cd_exit(sf, sr, 0) == sf);

    return 0;
}
