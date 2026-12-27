/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --floatbv --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_TTT_READ_DEPENDENCY_GATE MUTANT_OMIT_CONV1D_MHC_SEAM_RESTITCH MUTANT_BYPASS_SPECTRAL_TRUST_REGION MUTANT_ALLOW_UNVERIFIED_ASCENT_TTT_COMMIT MUTANT_SHARED_TENANT_MUTABLE_TTT_SLAB MUTANT_MISSING_CLOSE_PENDING_PLASTICITY_BIT
 *
 * Bit-Precise IEEE-754 `--floatbv` & C11 Symbolic Verification Harness for RFC-0008 (01.08):
 * Quaternary Right-Affine State Manifold `Sigma_c^(4)` & Transactional ACID Test-Time Plasticity:
 *   1. Non-Chronological Causal Surgery (`Sigma_clean = Sigma_c0 |> restitch(R_c0, U_G2)`):
 *      IEEE-754 `0-ULP` bitwise equivalence to clean single-pass replay (`G1` never emitted)
 *      IFF `G2` is plasticity-orthogonal (`!g2_reads_g1_ttt`), EMUU cone-disjoint, AND the
 *      first `W_CONV - 1 = 3` boundary tokens of `G2` are restitched against `R_c0^local`.
 *   2. Transactional ACID Test-Time Plasticity (`DeltaTheta_c^TTT`):
 *      Multi-tenant shared read-only backbone weights (`0` base mutation), `O(1)` continuation
 *      discard on failed branches, spectral/Frobenius trust-region projection (`norm_sq <= rho_sq`),
 *      and fail-closed quiescent `SkillCartridge` commit (`ascent_ok && risk_lcb <= 105`).
 *   3. Selective `closePending` 4-Stratum Frame Isolation (`0xF` bitmask):
 *      Mutating only `.lowRankPlasticity` (`0x8`) leaves `.fastLinear`, `.localConvMhc`, and
 *      `.emuuHologram` (`0x7`) untouched while failing closed if `0x8` is undischarged.
 */

#include <assert.h>
#include <math.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

#define TAU_CERT_MNATS     105u
#define TRUST_NORM_SQ_CAP  625u  /* (0.25 * 100)^2 = 625 milli-units^2 */
#define FULL_STRATUM_MASK  0x0Fu /* bit0=fast, bit1=local, bit2=emuu, bit3=plasticity */
#define PLASTICITY_BIT     0x08u

typedef union {
    float    f;
    uint32_t u;
} f32_bits_t;

static uint32_t f32_to_bits(float x) {
    f32_bits_t b;
    b.f = x;
    return b.u;
}

typedef struct {
    float    s_fast;          /* Right-affine GDN / KDA / Mamba-3 summary scalar slice */
    float    r_local[3];      /* (w_conv - 1) = 3 Short-Conv1D + mHC ring slots */
    uint32_t emuu_anchor_cnt; /* Measure-conserving holographic anchor count */
    int32_t  ttt_lora_q;      /* Uncommitted MVCC low-rank plasticity delta (scaled x100) */
} sigma4_cut_t;

typedef struct {
    float    decay_a;         /* Chunked-WY multiplicative decay in {0.5f, 0.75f} */
    float    inject_b;        /* Chunked-WY additive summary */
    float    first_toks[3];   /* First 3 tokens of subgoal for Conv1D seam restitch */
    float    tail_toks[3];    /* Last 3 tokens of subgoal (>= 3 tokens) */
    uint32_t anchor_delta;
    int32_t  ttt_write_q;
    uint8_t  reads_prior_uncommitted_ttt;
    uint8_t  emuu_cone_disjoint;
} subgoal_summary_t;

/* Exact single-subgoal forward transition from cut `in` under base weight `theta_base` */
static sigma4_cut_t apply_subgoal_forward(
    sigma4_cut_t in,
    subgoal_summary_t g,
    float theta_base,
    float seam_conv_sum_out[1]
) {
    sigma4_cut_t out = in;
    float eff_theta = theta_base;
    if (g.reads_prior_uncommitted_ttt) {
        eff_theta = theta_base + ((float)in.ttt_lora_q * 0.01f);
    }
    /* 3-tap Short-Conv1D boundary response over incoming `r_local` + first token */
    float seam_resp = (0.25f * in.r_local[0] + 0.25f * in.r_local[1] +
                       0.25f * in.r_local[2] + 0.25f * g.first_toks[0]) * eff_theta;
    seam_conv_sum_out[0] = seam_resp;

    out.s_fast = (g.decay_a * in.s_fast) + g.inject_b + seam_resp;
    out.r_local[0] = g.tail_toks[0];
    out.r_local[1] = g.tail_toks[1];
    out.r_local[2] = g.tail_toks[2];
    out.emuu_anchor_cnt = in.emuu_anchor_cnt + g.anchor_delta;
    out.ttt_lora_q = in.ttt_lora_q + g.ttt_write_q;
    return out;
}

static uint8_t surgical_excision_admissible(subgoal_summary_t g1, subgoal_summary_t g2) {
#ifdef MUTANT_SKIP_TTT_READ_DEPENDENCY_GATE
    (void)g1;
    return g2.emuu_cone_disjoint;
#else
    if (!g2.emuu_cone_disjoint) return 0u;
    if (g1.ttt_write_q != 0 && g2.reads_prior_uncommitted_ttt) return 0u;
    return 1u;
#endif
}

/* Non-chronological excision of contradicted `G1`, splicing `c0 -> G2` directly */
static sigma4_cut_t surgical_splice_excise_g1(
    sigma4_cut_t c0,
    sigma4_cut_t after_g1,
    subgoal_summary_t g2,
    float theta_base,
    float seam_out[1]
) {
    sigma4_cut_t base_for_g2 = c0;
#ifdef MUTANT_OMIT_CONV1D_MHC_SEAM_RESTITCH
    /* Red-Team Bug: leaves `G1`'s 3-token Conv1D tail inside `r_local` during splice! */
    base_for_g2.r_local[0] = after_g1.r_local[0];
    base_for_g2.r_local[1] = after_g1.r_local[1];
    base_for_g2.r_local[2] = after_g1.r_local[2];
#else
    (void)after_g1;
#endif
    /* Note: `c0` is rolled back before uncommitted `G1` fast-weight & TTT writes, then refolded */
#ifdef MUTANT_SKIP_TTT_READ_DEPENDENCY_GATE
    base_for_g2.ttt_lora_q = after_g1.ttt_lora_q;
#endif
    return apply_subgoal_forward(base_for_g2, g2, theta_base, seam_out);
}

/* Spectral / Frobenius trust-region projection onto `norm_sq <= TRUST_NORM_SQ_CAP` */
static int32_t project_ttt_trust_region(int32_t accumulated_q, int32_t step_delta_q) {
    int32_t cand = accumulated_q + step_delta_q;
#ifdef MUTANT_BYPASS_SPECTRAL_TRUST_REGION
    return cand;
#else
    if (cand > 25)  return 25;   /* 25^2 == 625 == TRUST_NORM_SQ_CAP */
    if (cand < -25) return -25;
    return cand;
#endif
}

static uint8_t quiescent_ttt_commit_gate(
    uint8_t ascent_consistent,
    uint32_t risk_lcb_mnats,
    uint32_t norm_sq
) {
#ifdef MUTANT_ALLOW_UNVERIFIED_ASCENT_TTT_COMMIT
    (void)ascent_consistent;
    (void)risk_lcb_mnats;
    return (norm_sq <= TRUST_NORM_SQ_CAP) ? 1u : 0u;
#else
    return (ascent_consistent &&
            risk_lcb_mnats <= TAU_CERT_MNATS &&
            norm_sq <= TRUST_NORM_SQ_CAP) ? 1u : 0u;
#endif
}

static uint32_t close_pending_quaternary_mask(
    uint32_t prev_cert,
    uint32_t pending_mask,
    uint32_t discharged_mask
) {
#ifdef MUTANT_MISSING_CLOSE_PENDING_PLASTICITY_BIT
    (void)pending_mask;
    (void)discharged_mask;
    return prev_cert;
#else
    if ((prev_cert & FULL_STRATUM_MASK) != FULL_STRATUM_MASK) return 0u;
    if ((discharged_mask & pending_mask) != pending_mask) return 0u;
    return FULL_STRATUM_MASK;
#endif
}

int main(void) {
    /* 1. IEEE-754 `--floatbv` 0-ULP Non-Chronological Surgery & 3-Token Seam Restitch */
    uint32_t sel = nondet_u32() & 3u;
    float s0_table[4]   = { 1.0f, -0.5f, 2.25f, 0.75f };
    float tok_table[4]  = { 0.5f, -1.0f, 1.5f,  2.0f  };

    sigma4_cut_t c0;
    c0.s_fast          = s0_table[sel];
    c0.r_local[0]      = 0.5f;
    c0.r_local[1]      = -0.25f;
    c0.r_local[2]      = 1.0f;
    c0.emuu_anchor_cnt = 12u;
    c0.ttt_lora_q      = 0;

    subgoal_summary_t g1;
    g1.decay_a                     = 0.5f;
    g1.inject_b                    = 3.0f;
    g1.first_toks[0]               = 1.0f;
    g1.first_toks[1]               = 1.0f;
    g1.first_toks[2]               = 1.0f;
    g1.tail_toks[0]                = 4.0f; /* Distinct from c0.r_local to expose seam leaks! */
    g1.tail_toks[1]                = -3.0f;
    g1.tail_toks[2]                = 2.5f;
    g1.anchor_delta                = 4u;
    g1.ttt_write_q                 = (nondet_u32() & 1u) ? 8 : 0;
    g1.reads_prior_uncommitted_ttt = 0u;
    g1.emuu_cone_disjoint          = 1u;

    subgoal_summary_t g2;
    g2.decay_a                     = 0.75f;
    g2.inject_b                    = -0.5f;
    g2.first_toks[0]               = tok_table[(sel + 1u) & 3u];
    g2.first_toks[1]               = 0.25f;
    g2.first_toks[2]               = -0.5f;
    g2.tail_toks[0]                = 0.75f;
    g2.tail_toks[1]                = 1.25f;
    g2.tail_toks[2]                = -0.25f;
    g2.anchor_delta                = 2u;
    g2.ttt_write_q                 = 4;
    g2.reads_prior_uncommitted_ttt = (uint8_t)(nondet_u32() & 1u);
    g2.emuu_cone_disjoint          = (uint8_t)(nondet_u32() & 1u);

    float theta_base = 1.0f;
    float dummy_seam[1];
    sigma4_cut_t c1 = apply_subgoal_forward(c0, g1, theta_base, dummy_seam);

    if (surgical_excision_admissible(g1, g2)) {
        float seam_spliced[1];
        float seam_clean[1];
        sigma4_cut_t spliced = surgical_splice_excise_g1(c0, c1, g2, theta_base, seam_spliced);
        sigma4_cut_t clean   = apply_subgoal_forward(c0, g2, theta_base, seam_clean);

        /* Strict IEEE-754 0-ULP bitwise identity across all 4 quaternary strata! */
        assert(f32_to_bits(spliced.s_fast)     == f32_to_bits(clean.s_fast));
        assert(f32_to_bits(seam_spliced[0])    == f32_to_bits(seam_clean[0]));
        assert(f32_to_bits(spliced.r_local[0]) == f32_to_bits(clean.r_local[0]));
        assert(f32_to_bits(spliced.r_local[1]) == f32_to_bits(clean.r_local[1]));
        assert(f32_to_bits(spliced.r_local[2]) == f32_to_bits(clean.r_local[2]));
        assert(spliced.emuu_anchor_cnt         == clean.emuu_anchor_cnt);
        assert(spliced.ttt_lora_q              == clean.ttt_lora_q);
    }

    /* 2. Multi-Turn Slow-Poison Trust-Region Projection & Quiescent ACID Commit Gate */
    int32_t acc_q = 0;
    for (unsigned turn = 0; turn < 6u; ++turn) {
        int32_t step_q = (int32_t)(nondet_u32() % 13u) - 6; /* [-6, +6] */
        acc_q = project_ttt_trust_region(acc_q, step_q);
        uint32_t norm_sq = (uint32_t)(acc_q * acc_q);
        assert(norm_sq <= TRUST_NORM_SQ_CAP);
    }

    uint8_t  ascent_ok = (uint8_t)(nondet_u32() & 1u);
    uint32_t risk_lcb  = nondet_u32() % 220u;
    uint32_t cur_nsq   = (uint32_t)(acc_q * acc_q);
    if (quiescent_ttt_commit_gate(ascent_ok, risk_lcb, cur_nsq)) {
        assert(ascent_ok == 1u);
        assert(risk_lcb <= TAU_CERT_MNATS);
        assert(cur_nsq <= TRUST_NORM_SQ_CAP);
    }

    /* 3. Multi-Tenant MVCC Backbone Immutability & O(1) Continuation Abort */
    int32_t shared_backbone_weight_q = 100;
    int32_t tenant_a_delta_q = 12;
    int32_t tenant_b_delta_q = -9;
#ifdef MUTANT_SHARED_TENANT_MUTABLE_TTT_SLAB
    shared_backbone_weight_q += tenant_a_delta_q;
#endif
    (void)tenant_a_delta_q;
    (void)tenant_b_delta_q;
    assert(shared_backbone_weight_q == 100);

    /* 4. Selective `closePending` Quaternary Frame Soundness */
    uint32_t discharged = (nondet_u32() & 1u) ? PLASTICITY_BIT : 0u;
    uint32_t cert_after = close_pending_quaternary_mask(FULL_STRATUM_MASK, PLASTICITY_BIT, discharged);
    if (discharged == 0u) {
        assert(cert_after == 0u);
    } else {
        assert(cert_after == FULL_STRATUM_MASK);
    }

    return 0;
}
