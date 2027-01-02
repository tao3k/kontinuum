/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 20 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_INCLUDE_SELF_IN_SIBLING_BLOCK MUTANT_SKIP_INTRA_BLOCK_SIBLING_CHECK MUTANT_USE_MEAN_INSTEAD_OF_MIN_SEQ_MARGIN MUTANT_ACCEPT_EMPTY_CROSS_VOCAB_LEMMAS MUTANT_PROMOTE_TIE_BAND_TO_L0_TLB MUTANT_IGNORE_STALE_DRED_EPOCH_ON_PROMOTE
 *
 * Bit-Precise C11 Verification Harness for Exact 1-Threadgroup (`W = 16`)
 * Targeted LM-Head Shortlist Margin Probing, Cross-Vocabulary Multi-Token
 * Fail-Fast Sequence Verification, and Dual-Epoch Federated `L0` TLB Promotion.
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);

#define BLOCK_W        16u
#define MARGIN_BIAS    1000000u
#define EPS_HW_MILLI   15u
#define TAU_CERT_MNATS 105u
#define MAX_LEMMA_TOKS 64u

/* Pack 16 sibling shortlist slots for `target_tok == top1_tok` inside block `b* = target_tok / 16`.
 * Guarantees: EVERY packed slot lies in `[0, vocab_size)` AND NO slot equals `target_tok`! */
static uint32_t pack_intra_block_siblings(uint32_t target_tok, uint32_t vocab_size,
                                          uint32_t out_slots[BLOCK_W]) {
    uint32_t b_start = (target_tok / BLOCK_W) * BLOCK_W;
    uint32_t b_end   = b_start + BLOCK_W;
    if (b_end > vocab_size) b_end = vocab_size;
    uint32_t count = 0u;
    for (uint32_t tok = b_start; tok < b_end; ++tok) {
#ifdef MUTANT_INCLUDE_SELF_IN_SIBLING_BLOCK
        out_slots[count++] = tok;
#else
        if (tok != target_tok) {
            out_slots[count++] = tok;
        }
#endif
    }
    if (count == 0u) return 0u;
    uint32_t pad_tok = out_slots[0];
    for (uint32_t j = count; j < BLOCK_W; ++j) {
        out_slots[j] = pad_tok;
    }
    return count;
}

static int32_t compute_top1_margin_milli(int32_t top1_logit, int32_t inter_blk_max,
                                         int32_t intra_sib_max, uint8_t has_sib) {
#ifdef MUTANT_SKIP_INTRA_BLOCK_SIBLING_CHECK
    (void)intra_sib_max;
    (void)has_sib;
    return top1_logit - inter_blk_max;
#else
    int32_t runner = inter_blk_max;
    if (has_sib && intra_sib_max > runner) runner = intra_sib_max;
    return top1_logit - runner;
#endif
}

/* Fold 4 token margins with fail-fast Byzantine short-circuit (`0=reject, 1=mount, 2=tie, 3=slash`). */
static uint8_t verify_cross_vocab_seq(uint32_t n_toks, const uint32_t biased_m[4],
                                      uint32_t eps_hw, uint32_t *waves_run_out) {
#ifdef MUTANT_ACCEPT_EMPTY_CROSS_VOCAB_LEMMAS
    if (n_toks == 0u) { *waves_run_out = 0u; return 1u; }
#else
    if (n_toks == 0u || n_toks > MAX_LEMMA_TOKS) { *waves_run_out = 0u; return 0u; }
#endif
    uint32_t two_eps = 2u * eps_hw;
#ifdef MUTANT_USE_MEAN_INSTEAD_OF_MIN_SEQ_MARGIN
    uint32_t sum = 0u;
    for (uint32_t i = 0u; i < 4u; ++i) {
        if (i < n_toks) sum += biased_m[i];
    }
    *waves_run_out = n_toks;
    uint32_t eff = sum / n_toks;
#else
    uint32_t eff = biased_m[0];
    uint32_t run = 0u;
    for (uint32_t i = 0u; i < 4u; ++i) {
        if (i < n_toks) {
            run = i + 1u;
            if (i == 0u || biased_m[i] < eff) eff = biased_m[i];
            if (eff + two_eps < MARGIN_BIAS) {
                *waves_run_out = run;
                return 3u;
            }
        }
    }
    *waves_run_out = run;
#endif
    if (eff > MARGIN_BIAS + two_eps) return 1u;
    if (eff + two_eps >= MARGIN_BIAS) return 2u;
    return 3u;
}

static uint8_t federated_l0_promotion_admitted(uint8_t verdict, uint8_t prompt_ne, uint8_t lemma_ne,
                                               uint32_t risk, uint32_t tau_cert,
                                               uint32_t cart_dred, uint32_t live_dred,
                                               uint32_t cart_plast, uint32_t live_plast) {
#ifdef MUTANT_PROMOTE_TIE_BAND_TO_L0_TLB
    if (verdict != 1u && verdict != 2u) return 0u;
#else
    if (verdict != 1u) return 0u;
#endif
    if (!prompt_ne || !lemma_ne || risk > tau_cert) return 0u;
#ifdef MUTANT_IGNORE_STALE_DRED_EPOCH_ON_PROMOTE
    (void)cart_dred; (void)live_dred;
#else
    if (cart_dred < live_dred) return 0u;
#endif
    if (cart_plast < live_plast) return 0u;
    return 1u;
}

int main(void) {
    /* 1. Intra-block sibling packing: strictly < V and NEVER contains target_tok */
    uint32_t vocab_size = 2u + (uint32_t)(nondet_u8() % 64u);
    uint32_t target_tok = (uint32_t)(nondet_u8() % vocab_size);
    uint32_t slots[BLOCK_W];
    uint32_t n_sib = pack_intra_block_siblings(target_tok, vocab_size, slots);
    if (n_sib > 0u) {
        assert(n_sib <= BLOCK_W - 1u);
        for (uint32_t j = 0u; j < BLOCK_W; ++j) {
            assert(slots[j] < vocab_size);
            assert(slots[j] != target_tok);
        }
    }

    /* 2. Exact Top-1 runner-up margin accounts for intra-block sibling */
    int32_t m_same_blk = compute_top1_margin_milli(10000, 9000, 9990, 1u);
    assert(m_same_blk == 10);

    /* 3. Cross-vocab sequence verification: empty rejected, trailing spoof slashed,
     *    early spoof short-circuits waves_run < n_toks, tie-band never slashed */
    uint32_t dummy[4] = { MARGIN_BIAS + 500u, MARGIN_BIAS + 500u, MARGIN_BIAS + 500u, MARGIN_BIAS + 500u };
    uint32_t wr = 0u;
    assert(verify_cross_vocab_seq(0u, dummy, EPS_HW_MILLI, &wr) == 0u);

    uint32_t trail_spoof[4] = { MARGIN_BIAS + 4000u, MARGIN_BIAS + 4000u, MARGIN_BIAS + 4000u, MARGIN_BIAS - 8000u };
    assert(verify_cross_vocab_seq(4u, trail_spoof, EPS_HW_MILLI, &wr) == 3u);

    uint32_t early_spoof[4] = { MARGIN_BIAS - 2000u, MARGIN_BIAS + 4000u, MARGIN_BIAS + 4000u, MARGIN_BIAS + 4000u };
    assert(verify_cross_vocab_seq(4u, early_spoof, EPS_HW_MILLI, &wr) == 3u);
    assert(wr == 1u); /* fail-fast saved 3 GPU waves! */

    uint32_t tie_off = (uint32_t)(nondet_u8() % (4u * EPS_HW_MILLI + 1u));
    uint32_t tie_seq[4] = { MARGIN_BIAS + 500u, (MARGIN_BIAS - 2u * EPS_HW_MILLI) + tie_off, MARGIN_BIAS + 600u, MARGIN_BIAS + 700u };
    assert(verify_cross_vocab_seq(4u, tie_seq, EPS_HW_MILLI, &wr) == 2u);

    /* 4. Dual-epoch federated L0 promotion firewall */
    assert(federated_l0_promotion_admitted(1u, 1u, 1u, 10u, TAU_CERT_MNATS, 5u, 5u, 2u, 2u) == 1u);
    assert(federated_l0_promotion_admitted(2u, 1u, 1u, 10u, TAU_CERT_MNATS, 5u, 5u, 2u, 2u) == 0u);
    assert(federated_l0_promotion_admitted(3u, 1u, 1u, 10u, TAU_CERT_MNATS, 5u, 5u, 2u, 2u) == 0u);
    assert(federated_l0_promotion_admitted(1u, 1u, 1u, 10u, TAU_CERT_MNATS, 4u, 5u, 2u, 2u) == 0u);
    assert(federated_l0_promotion_admitted(1u, 1u, 1u, 10u, TAU_CERT_MNATS, 5u, 5u, 1u, 2u) == 0u);

    return 0;
}
