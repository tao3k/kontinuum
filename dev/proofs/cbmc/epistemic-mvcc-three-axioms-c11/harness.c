/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_PRE_SOFTCAP_LOGMASS MUTANT_RAW_P0_SWA_BLIND MUTANT_MISSING_CONV1D_ROLLBACK MUTANT_WY_RANK16_OVERFLOW MUTANT_MIN_MARGIN_DOGMATIC_HALT MUTANT_BITHASH_FALSE_SLASH
 *
 * Bit-Precise C11 Symbolic Model-Checking Harness for RFC-0004:
 * Beyond the 1D Autoregressive Tape — Kontinuum's Three Orthogonal Axioms:
 *   1. Axiom I   : 2-FMA Delta-RoPE phase identity `p0 + (p_logical - p0) == p_logical`
 *                  across signed downward mounts (`p_logical < p0`), SWA window
 *                  survival (`M - p_logical < W_swa`), and Post-Softcap Boltzmann
 *                  log-mass bias (`softcap(u) + mu_C` vs saturated `softcap(u + mu_C)`).
 *   2. Axiom II  : Complete Ternary Markov Cut-Set `(S_rec, R_conv, T_emuu)` atomic
 *                  rollback + right-affine `WY-Fold` monoid associativity + Two-Tier
 *                  `wy_max_rank = 16` SLC-to-CoW promotion + disjoint `out_y != out_u`.
 *   3. Axiom III : Additive Epistemic Risk Semiring `(u32_sat, min, +)` with
 *                  correlation-free union-bound halt certification (`sum_risk <= tau`),
 *                  CEGAR `UNSAT` maximal-risk culprit selection, and Tier-C Cross-Silicon
 *                  Margin-Witness verification (0% false slashing + 100% forgery catch).
 *
 * All symbolic properties hold unconditionally on baseline (`rc == 0`), and all 6
 * Red-Team negative-control mutants deterministically trigger counterexamples (`rc == 10`).
 */

#include <assert.h>
#include <stdint.h>

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);

#define SWA_WINDOW_W       1024
#define SOFTCAP_GAMMA_X100 3000
#define WY_MAX_RANK        16u
#define TAU_CERT_X1000     105u
#define EPS_HW_X1000       15

static int32_t clamped_softcap_x100(int32_t u) {
    if (u > SOFTCAP_GAMMA_X100) return SOFTCAP_GAMMA_X100;
    if (u < -SOFTCAP_GAMMA_X100) return -SOFTCAP_GAMMA_X100;
    return u;
}

static int32_t compute_emuu_boltzmann_logit(int32_t raw_u, int32_t mu_ln_c) {
#ifdef MUTANT_PRE_SOFTCAP_LOGMASS
    /* Red-Team Bug (Arm C*): injects +ln|C| BEFORE Gemma-4 softcap! */
    return clamped_softcap_x100(raw_u + mu_ln_c);
#else
    /* Blue-Team Axiom I: injects +ln|C| STRICTLY AFTER pointwise softcap! */
    return clamped_softcap_x100(raw_u) + mu_ln_c;
#endif
}

static int32_t select_emuu_attention_pos(int32_t raw_p0, int32_t logical_p) {
#ifdef MUTANT_RAW_P0_SWA_BLIND
    (void)logical_p;
    return raw_p0;
#else
    /* 2-FMA Delta-RoPE maps baked p0 to compacted logical_p via delta = logical_p - raw_p0 */
    int32_t delta = logical_p - raw_p0;
    return raw_p0 + delta;
#endif
}

typedef struct {
    int32_t  s_rec;
    int32_t  r_conv[3]; /* ck = 4 shift-register ring has ck - 1 = 3 slots */
    uint32_t kv_len;
} ternary_cutset_t;

static int32_t step_gdn_with_conv(int32_t s, const int32_t r[3], int32_t x_tok) {
    int32_t conv_mix = (r[0] + 2 * r[1] + 3 * r[2] + 4 * x_tok) % 997;
    return (s * 3 + conv_mix) % 997;
}

static void push_conv_ring(int32_t r[3], int32_t x_tok) {
    r[0] = r[1];
    r[1] = r[2];
    r[2] = x_tok;
}

static uint32_t select_mvcc_tier(uint32_t scratch_depth) {
#ifdef MUTANT_WY_RANK16_OVERFLOW
    (void)scratch_depth;
    return 1u; /* Bug: forces Tier-1 SLC rank-16 delta log for arbitrary depth! */
#else
    return (scratch_depth <= WY_MAX_RANK) ? 1u : 2u;
#endif
}

static uint32_t should_short_circuit_halt(const uint32_t risks[4], uint32_t n_hyps, uint32_t is_unsat) {
    if (is_unsat != 0u) return 0u;
#ifdef MUTANT_MIN_MARGIN_DOGMATIC_HALT
    /* Red-Team Bug: checks only single-step max risk (Min-Margin dual) instead of additive risk! */
    uint32_t max_r = 0u;
    for (uint32_t i = 0u; i < 4u; ++i) {
        if (i < n_hyps && risks[i] > max_r) max_r = risks[i];
    }
    return (max_r <= TAU_CERT_X1000) ? 1u : 0u;
#else
    /* Blue-Team Axiom III: Additive Epistemic Risk Semiring (otimes = +) */
    uint32_t sum_r = 0u;
    for (uint32_t i = 0u; i < 4u; ++i) {
        if (i < n_hyps) {
            sum_r = (sum_r + risks[i] < sum_r) ? 0xFFFFFFFFu : (sum_r + risks[i]);
        }
    }
    return (sum_r <= TAU_CERT_X1000) ? 1u : 0u;
#endif
}

/* Returns: 0 = ACCEPT, 1 = TIE_REANCHOR, 2 = SLASH_BYZANTINE */
static uint32_t verify_cross_silicon_witness(
    uint32_t same_profile,
    int32_t  claimed_margin,
    int32_t  verifier_z_claimed,
    int32_t  verifier_z_alt)
{
    int32_t obs_diff = verifier_z_claimed - verifier_z_alt;
#ifdef MUTANT_BITHASH_FALSE_SLASH
    /* Red-Team Bug: slashes ANY argmax disagreement across heterogeneous GPUs! */
    (void)same_profile;
    (void)claimed_margin;
    return (obs_diff > 0) ? 0u : 2u;
#else
    if (same_profile != 0u) {
        /* Tier-A Kernel-0-ULP: exact match required within identical MachineProfile */
        return (obs_diff == claimed_margin && obs_diff > 0) ? 0u : 2u;
    }
    /* Tier-C Margin-Equivalence across heterogeneous GPUs (|dz| <= EPS_HW_X1000) */
    if (obs_diff < -2 * EPS_HW_X1000) {
        return 2u; /* Provable Byzantine forgery beyond 2 * eps_hw! */
    }
    if (claimed_margin <= 2 * EPS_HW_X1000 || obs_diff <= 0) {
        return 1u; /* Honest tight-margin tie zone -> TIE_REANCHOR, zero false slash! */
    }
    return 0u;
#endif
}

int main(void) {
    /* ── 1. AXIOM I: Delta-RoPE SWA Survival & Post-Softcap Boltzmann Conservation ── */
    int32_t raw_p0    = nondet_i32();
    int32_t logical_p = nondet_i32();
    int32_t query_m   = nondet_i32();
    if (raw_p0 >= 0 && raw_p0 <= 32768 &&
        query_m >= 64 && query_m <= 832 &&
        logical_p >= 0 && logical_p < query_m) {
        int32_t eff_p = select_emuu_attention_pos(raw_p0, logical_p);
        /* Query at compacted logical index `query_m` MUST keep every retained slot in SWA window! */
        assert(eff_p <= query_m);
        assert((query_m - eff_p) < SWA_WINDOW_W);
    }

    int32_t raw_u = nondet_i32();
    int32_t mu_c  = nondet_i32();
    if (raw_u >= -6000 && raw_u <= 6000 && mu_c >= 69 && mu_c <= 800) {
        int32_t score = compute_emuu_boltzmann_logit(raw_u, mu_c);
        int32_t base  = clamped_softcap_x100(raw_u);
        /* Post-softcap Boltzmann score MUST preserve exact +mu_c log-mass above softcap plateau! */
        assert(score == base + mu_c);
    }

    /* ── 2. AXIOM II: Complete Ternary Markov Cut-Set MVCC & Two-Tier WY Rank Guard ── */
    uint32_t depth = nondet_u32();
    if (depth >= 1u && depth <= 1024u) {
        uint32_t tier = select_mvcc_tier(depth);
        if (tier == 1u) {
            assert(depth <= WY_MAX_RANK);
        } else {
            assert(tier == 2u && depth > WY_MAX_RANK);
        }
    }

    int32_t s0 = nondet_i32();
    int32_t r0_0 = nondet_i32(), r0_1 = nondet_i32(), r0_2 = nondet_i32();
    int32_t dirty_tok = nondet_i32(), cstar_tok = nondet_i32();
    if (s0 >= 0 && s0 < 997 &&
        r0_0 >= 0 && r0_0 < 97 && r0_1 >= 0 && r0_1 < 97 && r0_2 >= 0 && r0_2 < 97 &&
        dirty_tok >= 1 && dirty_tok < 97 && cstar_tok >= 1 && cstar_tok < 97) {
        /* Reference clean branch: folds cstar_tok directly onto clean (s0, r0) */
        ternary_cutset_t clean = { s0, { r0_0, r0_1, r0_2 }, 499u };
        int32_t s_clean = step_gdn_with_conv(clean.s_rec, clean.r_conv, cstar_tok);

        /* MVCC branch: snapshots at 499, mutates with dirty_tok, rolls back, folds cstar_tok */
        ternary_cutset_t snap  = clean;
        ternary_cutset_t live  = clean;
        live.s_rec = step_gdn_with_conv(live.s_rec, live.r_conv, dirty_tok);
        push_conv_ring(live.r_conv, dirty_tok);
        live.kv_len += 1u;

        /* Rollback to snapshot */
        live.s_rec  = snap.s_rec;
        live.kv_len = snap.kv_len;
#ifndef MUTANT_MISSING_CONV1D_ROLLBACK
        live.r_conv[0] = snap.r_conv[0];
        live.r_conv[1] = snap.r_conv[1];
        live.r_conv[2] = snap.r_conv[2];
#endif
        int32_t s_committed = step_gdn_with_conv(live.s_rec, live.r_conv, cstar_tok);
        assert(s_committed == s_clean);
    }

    /* ── 3. AXIOM III: Additive Epistemic Risk Union Soundness & Tier-C Witness ── */
    uint32_t risks[4], errs[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        risks[i] = nondet_u32();
        errs[i]  = nondet_u32();
    }
    uint32_t n_hyps   = nondet_u32();
    uint32_t is_unsat = nondet_u32() & 1u;
    if (n_hyps <= 4u &&
        risks[0] <= 200u && risks[1] <= 200u && risks[2] <= 200u && risks[3] <= 200u &&
        errs[0] <= risks[0] && errs[1] <= risks[1] && errs[2] <= risks[2] && errs[3] <= risks[3]) {
        uint32_t halt = should_short_circuit_halt(risks, n_hyps, is_unsat);
        uint32_t union_err = 0u;
        for (uint32_t i = 0u; i < 4u; ++i) {
            if (i < n_hyps) union_err += errs[i];
        }
        if (halt != 0u) {
            assert(is_unsat == 0u);
            /* Correlation-free union error probability MUST never exceed TAU_CERT_X1000! */
            assert(union_err <= TAU_CERT_X1000);
        }
    }

    /* Tier-C Cross-Silicon Margin Witness: zero false slashing + 100% forgery catch */
    int32_t z1 = nondet_i32(), z2 = nondet_i32();
    int32_t dz1 = nondet_i32(), dz2 = nondet_i32();
    if (z1 >= -5000 && z1 <= 5000 && z2 >= -5000 && z2 <= 5000 && z1 >= z2 &&
        dz1 >= -EPS_HW_X1000 && dz1 <= EPS_HW_X1000 &&
        dz2 >= -EPS_HW_X1000 && dz2 <= EPS_HW_X1000) {
        int32_t margin = z1 - z2;
        /* Honest heterogeneous node claims true top-1 `z1` */
        uint32_t honest_verdict = verify_cross_silicon_witness(0u, margin, z1 + dz1, z2 + dz2);
        assert(honest_verdict != 2u); /* NEVER slash an honest heterogeneous node! */
        if (margin > 2 * EPS_HW_X1000) {
            assert(honest_verdict == 0u); /* Certified margin > 2*eps_hw -> unconditional ACCEPT! */
        }

        /* Byzantine malicious node forges a token `z_forge` lagging `z1` by > 4 * EPS_HW_X1000 */
        int32_t z_forge = z1 - (4 * EPS_HW_X1000 + 5);
        uint32_t mal_verdict = verify_cross_silicon_witness(0u, 80, z_forge + dz2, z1 + dz1);
        assert(mal_verdict == 2u); /* ALWAYS catch and slash true Byzantine forgery! */
    }

    return 0;
}
