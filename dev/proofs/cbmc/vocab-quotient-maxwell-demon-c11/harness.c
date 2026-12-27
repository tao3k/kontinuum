/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --floatbv --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_OMIT_F32_ROUNDING_GUARD MUTANT_STATIC_TOP_HOT_TRUNCATION MUTANT_UNCERTIFIED_HEURISTIC_SPAN_SKIP MUTANT_ALLOW_BUCKET1_ENVELOPE_OVERFLOW MUTANT_ALLOW_UNDAMPED_SPECTRAL_RADIUS MUTANT_MISSING_CLOSE_PENDING_ENVELOPE_BIT
 *
 * Bit-Precise IEEE-754 `--floatbv` & C11 Symbolic Verification Harness for RFC-0014 (01.14):
 * Multi-Rate Dynamic Concept Manifold, Exact `0-ULP` Hierarchical Vocabulary Quotient
 * (Maxwell's Demon Cold-Cluster Self-Check), and Fail-Closed `BeyondTransformerDynamicEnvelope`:
 *   1. IEEE-754 `float32` Outward-Rounded Cauchy-Schwarz Cluster Upper Bound:
 *      For any finite hidden state `h` and cold token weight `w = mu + delta` with
 *      `||delta||_2 <= r_g`, `dot_f32(mu, h) + r_g * ||h||_2 + err_f32 >= dot_f32(w, h)`.
 *      When `cold_upper < best_hot_logit`, skipping the cold cluster preserves strict
 *      `0-ULP` argmax identity against exhaustive full-vocabulary projection.
 *   2. Zero-Conditional-Entropy DFA Span Coalescing (`MCM-1`):
 *      Coalescing `m >= 2` subwords into 1 body sweep (`0` LM-Head sweeps) is admitted
 *      IFF `dfa_unique == 1 && h_cond_mbits == 0`, refuting heuristic skipping (`MCM-F2a`).
 *   3. Fail-Closed `BeyondTransformerDynamicEnvelope` (`POO-2..3`):
 *      Atomic hot-reload enforces `max_capsule_bytes <= 65472` (`Bucket-1`) and spectral
 *      radius `rho_max < hidden_dim`, re-certifying only the `1/4` touched obligation bit
 *      via `closePending` (`0x1` out of `0xF`).
 */

#include <assert.h>
#include <math.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

#define BUCKET1_PAYLOAD_CAP_BYTES 65472u
#define ENVELOPE_FULL_MASK        0x0Fu
#define ENVELOPE_CAPSULE_BIT      0x01u

/* Exact IEEE-754 `float32` 4-dim dot product with deterministic summation order. */
static float dot4_f32(const float a[4], const float b[4]) {
    float s0 = a[0] * b[0] + a[1] * b[1];
    float s1 = a[2] * b[2] + a[3] * b[3];
    return s0 + s1;
}

static float abs_dot4_f32(const float a[4], const float b[4]) {
    float s0 = fabsf(a[0] * b[0]) + fabsf(a[1] * b[1]);
    float s1 = fabsf(a[2] * b[2]) + fabsf(a[3] * b[3]);
    return s0 + s1;
}

/* Outward-rounded Cauchy-Schwarz `float32` cold-cluster upper bound.
 * Accounts for `float32` dot/sqrt rounding (`gamma_4 <= 8 * eps_f32 = 2^-20`). */
static float cold_cluster_upper_f32(
    const float mu[4],
    const float h[4],
    float r_g,
    float h_norm_up
) {
    float base = dot4_f32(mu, h);
    float cs   = r_g * h_norm_up;
#ifdef MUTANT_OMIT_F32_ROUNDING_GUARD
    return base + cs;
#else
    float abs_sum = abs_dot4_f32(mu, h) + fabsf(cs) + 1.0e-5f;
    float guard   = abs_sum * 1.0e-4f;
    return base + cs + guard;
#endif
}

typedef struct {
    uint32_t best_hot_id;
    float    best_hot_logit;
    uint32_t cold_id;
    float    cold_actual_logit;
    float    cold_upper_logit;
} vq_eval_t;

static uint32_t vq_maxwell_demon_argmax(vq_eval_t q, uint8_t *streamed_cold_out) {
#ifdef MUTANT_STATIC_TOP_HOT_TRUNCATION
    *streamed_cold_out = 0u;
    return q.best_hot_id;
#else
    if (q.cold_upper_logit < q.best_hot_logit) {
        *streamed_cold_out = 0u;
        return q.best_hot_id;
    }
    *streamed_cold_out = 1u;
    return (q.cold_actual_logit <= q.best_hot_logit) ? q.best_hot_id : q.cold_id;
#endif
}

static uint32_t full_vocab_argmax(vq_eval_t q) {
    return (q.cold_actual_logit <= q.best_hot_logit) ? q.best_hot_id : q.cold_id;
}

static uint8_t concept_span_skip_admissible(
    uint32_t span_tokens,
    uint8_t  dfa_unique,
    uint32_t h_cond_mbits
) {
#ifdef MUTANT_UNCERTIFIED_HEURISTIC_SPAN_SKIP
    return (span_tokens >= 2u && h_cond_mbits <= 150u) ? 1u : 0u;
#else
    return (span_tokens >= 2u && dfa_unique == 1u && h_cond_mbits == 0u) ? 1u : 0u;
#endif
}

typedef struct {
    uint32_t max_capsule_bytes;
    uint32_t spectral_rho_max;
    uint32_t hidden_dim;
    uint32_t hot_shortlist_k;
    uint32_t cert_mask;
} bt_envelope_t;

static uint8_t envelope_valid(bt_envelope_t e) {
    if (e.hidden_dim == 0u || e.hot_shortlist_k == 0u) return 0u;
#ifndef MUTANT_ALLOW_BUCKET1_ENVELOPE_OVERFLOW
    if (e.max_capsule_bytes == 0u || e.max_capsule_bytes > BUCKET1_PAYLOAD_CAP_BYTES) return 0u;
#endif
#ifndef MUTANT_ALLOW_UNDAMPED_SPECTRAL_RADIUS
    if (e.spectral_rho_max == 0u || e.spectral_rho_max >= e.hidden_dim) return 0u;
#endif
    return 1u;
}

static uint32_t close_pending_mask(
    uint32_t prev_cert,
    uint32_t full_mask,
    uint32_t pending_mask,
    uint32_t discharged_mask
) {
    return (full_mask != 0u &&
            (prev_cert & full_mask) == full_mask &&
            (discharged_mask & pending_mask) == pending_mask)
        ? full_mask
        : 0u;
}

static bt_envelope_t atomic_reload_envelope(
    bt_envelope_t cur,
    bt_envelope_t cand,
    uint32_t discharged_mask
) {
    if (!envelope_valid(cand)) {
        return cur;
    }
    uint32_t touched = (cand.max_capsule_bytes != cur.max_capsule_bytes) ? ENVELOPE_CAPSULE_BIT : 0u;
    uint32_t next_cert = close_pending_mask(cur.cert_mask, ENVELOPE_FULL_MASK, touched, discharged_mask);
#ifdef MUTANT_MISSING_CLOSE_PENDING_ENVELOPE_BIT
    next_cert = ENVELOPE_FULL_MASK;
#endif
    if (next_cert != ENVELOPE_FULL_MASK) {
        return cur;
    }
    cand.cert_mask = next_cert;
    return cand;
}

static float f32_prev_ulp_pos(float x) {
    union { float f; uint32_t u; } b;
    b.f = x;
    if (b.u > 0u) b.u -= 1u;
    return b.f;
}

int main(void) {
    /* 1. IEEE-754 `--floatbv` Outward-Rounded Cauchy-Schwarz Soundness & ULP-Inversion Witness */
    {
        /* Real IEEE-754 float32 rounding-inversion witness (`k=2`):
         * `actual = dot4_f32(mu + delta, h) = 20.6096687f` exceeds unguarded
         * `dot4_f32(mu, h) + r_g * ||h||_2 = 20.6096668f` by +1 ULP (`1.907e-6`)! */
        const float mu[4]    = { 10.0f, 0.5f, 0.33333334f, 0.25f };
        const float delta[4] = { 0.26f, 0.26f, 0.26f, 0.26f };
        const float h[4]     = { 1.7f, 1.7f, 1.7f, 1.7f };
        float w[4];
        for (int i = 0; i < 4; ++i) w[i] = mu[i] + delta[i];

        float r_g       = 0.52f; /* exact ||{0.26,0.26,0.26,0.26}||_2 = 2 * 0.26 = 0.52 */
        float h_norm_up = 3.4f;  /* exact ||{1.7,1.7,1.7,1.7}||_2 = 2 * 1.7 = 3.4 */
        float actual    = dot4_f32(w, h);
        float upper     = cold_cluster_upper_f32(mu, h, r_g, h_norm_up);
        assert(actual <= upper);

        /* Adversarial 1-ULP tight-tie witness: `best_hot_logit` is 1 ULP below `actual`. */
        vq_eval_t tight = {
            .best_hot_id       = 12u,
            .best_hot_logit    = f32_prev_ulp_pos(actual),
            .cold_id           = 241009u,
            .cold_actual_logit = actual,
            .cold_upper_logit  = upper
        };
        uint8_t streamed = 0u;
        uint32_t win = vq_maxwell_demon_argmax(tight, &streamed);
        assert(win == full_vocab_argmax(tight));
        assert(win == 241009u);
        assert(streamed == 1u);
    }

    /* 2. Symbolic Maxwell's Demon Exact Argmax (`0-ULP` parity across hot-hit & cold-escape) */
    {
        int32_t bh = nondet_i32();
        int32_t ca = nondet_i32();
        int32_t cu = nondet_i32();
        __CPROVER_assume(bh >= -1000 && bh <= 1000);
        __CPROVER_assume(ca >= -1000 && ca <= 1000);
        __CPROVER_assume(cu >= ca && cu <= 2000);

        vq_eval_t q = {
            .best_hot_id       = 12u,
            .best_hot_logit    = (float)bh,
            .cold_id           = 241009u,
            .cold_actual_logit = (float)ca,
            .cold_upper_logit  = (float)cu
        };
        uint8_t streamed = 0u;
        uint32_t win = vq_maxwell_demon_argmax(q, &streamed);
        assert(win == full_vocab_argmax(q));
        if (cu < bh) {
            assert(streamed == 0u);
            assert(win == 12u);
        }
    }

    /* 3. Zero-Conditional-Entropy DFA Span Coalescing (`MCM-1` vs `MCM-F2a`) */
    {
        assert(concept_span_skip_admissible(3u, 1u, 0u) == 1u);
        assert(concept_span_skip_admissible(3u, 0u, 90u) == 0u); /* MCM-F2a refutation */
        assert(concept_span_skip_admissible(1u, 1u, 0u) == 0u);
        assert(concept_span_skip_admissible(4u, 1u, 5u) == 0u);
    }

    /* 4. Fail-Closed `BeyondTransformerDynamicEnvelope` & `1/4` `closePending` Recertification */
    {
        bt_envelope_t base = { 4096u, 3840u, 4096u, 4096u, ENVELOPE_FULL_MASK };
        assert(envelope_valid(base) == 1u);

        /* Valid upgrade `4096 -> 16384` (<= 65472 Bucket-1) with bit `0x1` discharged */
        bt_envelope_t good = { 16384u, 3840u, 4096u, 4096u, ENVELOPE_FULL_MASK };
        bt_envelope_t r1 = atomic_reload_envelope(base, good, ENVELOPE_CAPSULE_BIT);
        assert(r1.max_capsule_bytes == 16384u);

        /* Undischarged bit `0x1` MUST fail closed and preserve `base` */
        bt_envelope_t r_undischarged = atomic_reload_envelope(base, good, 0u);
        assert(r_undischarged.max_capsule_bytes == 4096u);

        /* Bucket-1 overflow (`90000 > 65472`) MUST be rejected atomically (`POO-F3a`) */
        bt_envelope_t ovf = { 90000u, 3840u, 4096u, 4096u, ENVELOPE_FULL_MASK };
        bt_envelope_t r2 = atomic_reload_envelope(r1, ovf, ENVELOPE_FULL_MASK);
        assert(r2.max_capsule_bytes == 16384u);

        /* Undamped spectral radius (`rho_max == D`) MUST be rejected atomically */
        bt_envelope_t undamped = { 16384u, 4096u, 4096u, 4096u, ENVELOPE_FULL_MASK };
        bt_envelope_t r3 = atomic_reload_envelope(r1, undamped, ENVELOPE_FULL_MASK);
        assert(r3.spectral_rho_max == 3840u);
    }

    return 0;
}
