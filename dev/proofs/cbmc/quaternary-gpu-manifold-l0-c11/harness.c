/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness for Live GPU Quaternary State
 * Manifold (`SGPT` Gramian / `DRed` Fault Gate, Cone-Isolated `SI-Plasticity`
 * `LoRA-WY` Epilogue, `Chunked-WY` 3-Tap Seam Refold, Hybrid-SSM `<think>`
 * Clean Turn Compaction, and Dual-Epoch `L0` Morphism TLB Admission).
 *
 * Supports 6 adversarial fault-injection mutants (`-DMUTANT_1` .. `-DMUTANT_6`)
 * proving 100% mutant detection with zero vacuous assertions.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);
extern uint32_t nondet_u32(void);
extern bool     nondet_bool(void);
extern void     __CPROVER_assume(bool);

/* ── 1. `mg_sgpt_gramian_outward_fault_gate` exact C11 model ────────────── */
static uint32_t c_sgpt_fault_gate_eval(
    const uint32_t *page_flags,
    const uint32_t *page_epochs,
    const bool     *exceeds_tau,
    uint32_t        num_blocks,
    uint32_t        gram_res,
    uint32_t        v_max,
    uint64_t        delta_tol,
    uint32_t        query_rect_epoch,
    uint32_t        fault_cap,
    uint32_t       *fault_page_ids,
    uint32_t        indir_args[3]) {
    uint64_t lhs = (uint64_t)gram_res * (uint64_t)v_max;
#ifdef MUTANT_1
    /* Adversarial Mutant 1: invert Gramian fast-path condition */
    if (lhs > delta_tol) {
#else
    if (lhs <= delta_tol) {
#endif
        indir_args[0] = 0u;
        indir_args[1] = 1u;
        indir_args[2] = 1u;
        return 0u;
    }
    uint32_t out_cnt = 0u;
    for (uint32_t b = 0u; b < num_blocks; ++b) {
        uint32_t flags    = page_flags[b];
        uint32_t is_zone0 = flags & 1u;
        uint32_t is_live  = (flags >> 1u) & 1u;
        uint32_t p_ep     = page_epochs[b];
#ifdef MUTANT_2
        /* Adversarial Mutant 2: drop DRed liveness check (admits zombies!) */
        if (p_ep == query_rect_epoch) {
#else
        if (is_live == 1u && p_ep == query_rect_epoch) {
#endif
            if ((is_zone0 == 1u || exceeds_tau[b]) && out_cnt < fault_cap) {
                fault_page_ids[out_cnt] = b;
                out_cnt += 1u;
            }
        }
    }
    indir_args[0] = out_cnt;
    indir_args[1] = 1u;
    indir_args[2] = 1u;
    return out_cnt;
}

/* ── 2. `mg_si_plasticity_lora_wy_epilogue` cone-isolated integer exact model */
static void c_si_plasticity_cone_apply(
    const int32_t *y_base,
    const int32_t *x_in,
    const int32_t *u_cone,
    const int32_t *v_cone,
    int32_t       *y_out,
    uint32_t       d_dim,
    uint32_t       r_rank,
    bool           cone_aborted) {
    int32_t proj[4] = {0, 0, 0, 0};
    if (!cone_aborted) {
        for (uint32_t k = 0u; k < r_rank; ++k) {
            int32_t acc = 0;
            for (uint32_t j = 0u; j < d_dim; ++j) {
                acc += v_cone[j * r_rank + k] * x_in[j];
            }
            proj[k] = acc;
        }
    }
    for (uint32_t i = 0u; i < d_dim; ++i) {
        int32_t yv = y_base[i];
#ifdef MUTANT_3
        /* Adversarial Mutant 3: leak aborted cone delta onto y_out */
        for (uint32_t k = 0u; k < r_rank; ++k) {
            yv += u_cone[i * r_rank + k] * (proj[k] + 1);
        }
#else
        if (!cone_aborted) {
            for (uint32_t k = 0u; k < r_rank; ++k) {
                yv += u_cone[i * r_rank + k] * proj[k];
            }
        }
#endif
        y_out[i] = yv;
    }
}

/* ── 3. `mg_quaternary_wy_seam_refold` exact index & 3-tap refold bounds ── */
static void c_quaternary_wy_seam_refold(
    const int32_t *s_base,
    const int32_t *r0,
    const int32_t *r1,
    const int32_t *r2,
    const int32_t *inject_b,
    const int32_t *first_tok,
    int32_t       *s_out,
    uint32_t       d_dim,
    int32_t        decay_num,
    int32_t        theta_num) {
    for (uint32_t i = 0u; i < d_dim; ++i) {
        int32_t tap_sum = r0[i] + r1[i] + r2[i] + first_tok[i];
#ifdef MUTANT_4
        /* Adversarial Mutant 4: omit 3-tap Conv1D seam restitch term */
        int32_t seam = 0;
#else
        int32_t seam = (tap_sum / 4) * theta_num;
#endif
        s_out[i] = decay_num * s_base[i] + inject_b[i] + seam;
    }
}

/* ── 4. Hybrid-SSM `<think>` Clean Turn Compaction Planner ──────────────── */
static uint64_t c_cot_turn_compaction_plan(
    bool     has_think_span,
    bool     slot_valid,
    uint64_t think_start,
    uint64_t unified_floor,
    uint64_t body_len) {
#ifdef MUTANT_5
    /* Adversarial Mutant 5: ignore unified_floor check (allows illegal rewind!) */
    if (has_think_span && slot_valid) {
#else
    if (has_think_span && slot_valid && think_start >= unified_floor) {
#endif
        return 1ull + 2ull * body_len;
    }
    return 0ull;
}

/* ── 5. Dual-Epoch Fenced `L0` Epistemic Morphism Short-Circuit Guard ───── */
static bool c_l0_morphism_admissible(
    bool     det_req,
    bool     no_stop_or_ban,
    bool     not_contam,
    uint64_t entry_dred,
    uint64_t live_dred,
    uint64_t entry_plast,
    uint64_t live_plast,
    uint64_t residual,
    uint64_t risk_mnats,
    uint64_t tau_cert) {
#ifdef MUTANT_6
    /* Adversarial Mutant 6: omit plasticity_epoch fence (stale L0 zombie hit!) */
    (void)entry_plast;
    (void)live_plast;
    return det_req && no_stop_or_ban && not_contam &&
           (entry_dred >= live_dred) &&
           (residual == 0ull) && (risk_mnats <= tau_cert);
#else
    return det_req && no_stop_or_ban && not_contam &&
           (entry_dred >= live_dred) &&
           (entry_plast >= live_plast) &&
           (residual == 0ull) && (risk_mnats <= tau_cert);
#endif
}

int main(void) {
    /* Verify 1: SGPT Gramian fast-path + DRed zero-zombie + Zone-0 + fault_cap */
    uint32_t flags[4]  = { 3u, 1u, 2u, 2u }; /* 0: zone0+live, 1: zone0+dead, 2: live, 3: live(stale) */
    uint32_t epochs[4] = { 7u, 7u, 7u, 6u };
    bool     tau_ok[4] = { false, true, true, true };
    uint32_t fault_ids[4] = { 99u, 99u, 99u, 99u };
    uint32_t indir[3] = { 99u, 99u, 99u };

    uint8_t  g8       = nondet_u8();
    uint8_t  v8       = nondet_u8();
    uint16_t d16      = nondet_u16();
    uint8_t  fcap8    = nondet_u8();
    __CPROVER_assume(fcap8 >= 1u && fcap8 <= 4u);
    uint32_t gram_res = (uint32_t)g8;
    uint32_t v_max    = (uint32_t)v8;
    uint64_t delta    = (uint64_t)d16;
    uint32_t fcap     = (uint32_t)fcap8;

    uint32_t cnt = c_sgpt_fault_gate_eval(
        flags, epochs, tau_ok, 4u, gram_res, v_max, delta, 7u, fcap, fault_ids, indir);
    assert(indir[0] == cnt && indir[1] == 1u && indir[2] == 1u);
    assert(cnt <= fcap);
    if ((uint64_t)gram_res * (uint64_t)v_max <= delta) {
        assert(cnt == 0u);
    } else {
        /* Page 0 (Zone-0, live, ep=7) MUST be admitted; Pages 1 (dead) & 3 (stale) NEVER admitted! */
        assert(cnt >= 1u && fault_ids[0] == 0u);
        for (uint32_t i = 0u; i < 4u; ++i) {
            if (i < cnt) {
                assert(fault_ids[i] != 1u);
                assert(fault_ids[i] != 3u);
            }
        }
    }

    /* Verify 2: Cone-isolated SI-Plasticity 0-ULP base preservation on abort */
    int32_t y_base[4] = { 10, -20, 30, -40 };
    int32_t x_in[4]   = { 1, 2, -1, 3 };
    int32_t u_c[8]    = { 2, 1, -1, 2, 1, -2, 3, 1 };
    int32_t v_c[8]    = { 1, -1, 2, 1, -1, 2, 1, 1 };
    int32_t y_abort[4];
    int32_t y_live[4];
    c_si_plasticity_cone_apply(y_base, x_in, u_c, v_c, y_abort, 4u, 2u, true);
    c_si_plasticity_cone_apply(y_base, x_in, u_c, v_c, y_live,  4u, 2u, false);
    for (uint32_t i = 0u; i < 4u; ++i) {
        assert(y_abort[i] == y_base[i]);
    }

    /* Verify 3: Chunked-WY 3-Tap Conv1D seam refold exactness */
    int32_t s_base[4] = { 4, 8, 12, 16 };
    int32_t r0[4] = { 4, 4, 4, 4 };
    int32_t r1[4] = { 4, 4, 4, 4 };
    int32_t r2[4] = { 4, 4, 4, 4 };
    int32_t inj[4] = { 1, 2, 3, 4 };
    int32_t ftk[4] = { 4, 4, 4, 4 };
    int32_t s_out[4];
    c_quaternary_wy_seam_refold(s_base, r0, r1, r2, inj, ftk, s_out, 4u, 1, 2);
    for (uint32_t i = 0u; i < 4u; ++i) {
        /* seam = ((4+4+4+4)/4)*2 = 8 */
        assert(s_out[i] == s_base[i] + inj[i] + 8);
    }

    /* Verify 4: Hybrid-SSM `<think>` compaction floor guard */
    uint16_t ts16 = nondet_u16();
    uint16_t fl16 = nondet_u16();
    uint16_t bl16 = nondet_u16();
    __CPROVER_assume(ts16 <= 4096u && fl16 <= 4096u && bl16 <= 1024u);
    uint64_t ts = (uint64_t)ts16, fl = (uint64_t)fl16, bl = (uint64_t)bl16;
    uint64_t plan = c_cot_turn_compaction_plan(true, true, ts, fl, bl);
    if (ts < fl) {
        assert(plan == 0ull);
    } else {
        assert((plan & 1ull) == 1ull);
        assert((plan >> 1ull) == bl);
    }

    /* Verify 5: Dual-epoch L0 Morphism TLB guard */
    uint8_t ed8 = nondet_u8(), ld8 = nondet_u8();
    uint8_t ep8 = nondet_u8(), lp8 = nondet_u8();
    uint8_t res8 = nondet_u8(), rk8 = nondet_u8();
    __CPROVER_assume(ed8 <= 16u && ld8 <= 16u && ep8 <= 16u && lp8 <= 16u);
    __CPROVER_assume(res8 <= 4u && rk8 <= 200u);
    uint64_t ed = ed8, ld = ld8, ep = ep8, lp = lp8, res = res8, rk = rk8;
    bool l0_ok = c_l0_morphism_admissible(true, true, true, ed, ld, ep, lp, res, rk, 105ull);
    if (ed < ld || ep < lp || res != 0ull || rk > 105ull) {
        assert(!l0_ok);
    } else {
        assert(l0_ok);
    }

    return 0;
}
