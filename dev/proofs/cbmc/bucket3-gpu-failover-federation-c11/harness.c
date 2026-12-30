/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_OVERWRITE_ACTIVE_PINGPONG_SLOT MUTANT_ACCEPT_TORN_HIGHER_GEN_SLOT MUTANT_RESURRECT_STALE_TOMBSTONE_EPOCH MUTANT_ALLOW_TAIL_REPLAY_GE_16 MUTANT_TRUST_SPOOFED_LOW_RISK_HEADER MUTANT_SLASH_HONEST_FP16_TIE_BAND
 *
 * Bit-Precise C11 Verification Harness for Live GPU `Σ_c^(4)` Split-Merkle
 * `Bucket-3` (`2 x 8 MiB`) Ping-Pong `SIGKILL` Takeover and `Bucket-1` (`64 KiB`)
 * Cross-Architecture Heterogeneous Lemma Federation (`Tier-C` Byzantine Re-Anchor).
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);

#define KGS4_MAGIC              0x3453474Bu /* 'KGS4' */
#define BUCKET1_MAX_PAYLOAD     65472u
#define BUCKET3_MAX_PAYLOAD     8388544u
#define TAU_CERT_MNATS          105u
#define TAIL_REPLAY_LIMIT       16u
#define EPS_HW_MILLI            15u
#define MARGIN_BIAS             1000000u

typedef struct {
    uint32_t magic;              /*  0..3  */
    uint16_t slab_idx;           /*  4..5  */
    uint16_t total_slabs;        /*  6..7  */
    uint32_t payload_bytes;      /*  8..11 */
    uint32_t layout_digest_u32;  /* 12..15 */
    uint64_t weight_merkle_lo;   /* 16..23 */
    uint32_t cut_pos;            /* 24..27 */
    uint32_t dred_epoch;         /* 28..31 */
    uint32_t plasticity_epoch;   /* 32..35 */
    uint32_t next_in_tok;        /* 36..39 */
    uint64_t merkle_spine_lo;    /* 40..47 */
    uint64_t slab_fnv64;         /* 48..55 */
    uint64_t commit_gen;         /* 56..63 */
} kgs4_cutset_slab_hdr_t;

_Static_assert(sizeof(kgs4_cutset_slab_hdr_t) == 64u,
               "GPU Σ_c^(4) Split-Merkle cut-set slab header must occupy exactly one 64B cache line");

static uint8_t inactive_pingpong_slot(uint8_t active_slot) {
#ifdef MUTANT_OVERWRITE_ACTIVE_PINGPONG_SLOT
    return (uint8_t)(active_slot & 1u);
#else
    return (uint8_t)((active_slot & 1u) == 0u ? 1u : 0u);
#endif
}

static uint8_t select_takeover_slot(uint8_t slot0_ok, uint32_t gen0,
                                    uint8_t slot1_ok, uint32_t gen1) {
#ifdef MUTANT_ACCEPT_TORN_HIGHER_GEN_SLOT
    if (gen1 >= gen0 && gen1 > 0u) return 2u;
    if (slot0_ok && gen0 > 0u) return 1u;
    return 0u;
#else
    uint8_t v0 = (slot0_ok != 0u && gen0 > 0u) ? 1u : 0u;
    uint8_t v1 = (slot1_ok != 0u && gen1 > 0u) ? 1u : 0u;
    if (v0 && v1) return (gen1 >= gen0) ? 2u : 1u;
    if (v1) return 2u;
    if (v0) return 1u;
    return 0u;
#endif
}

static uint32_t compute_effective_dred_epoch(uint32_t snap_ep, uint32_t tomb_ep) {
#ifdef MUTANT_RESURRECT_STALE_TOMBSTONE_EPOCH
    (void)tomb_ep;
    return snap_ep;
#else
    return (snap_ep >= tomb_ep) ? snap_ep : tomb_ep;
#endif
}

static uint8_t failover_replay_admitted(uint8_t cut_complete, uint8_t weight_ok, uint8_t layout_ok,
                                        uint32_t cut_pos, uint32_t target_pos) {
    if (!cut_complete || !weight_ok || !layout_ok || target_pos < cut_pos) return 0u;
    uint32_t tail = target_pos - cut_pos;
#ifdef MUTANT_ALLOW_TAIL_REPLAY_GE_16
    return (tail <= 32u) ? 1u : 0u;
#else
    return (tail < TAIL_REPLAY_LIMIT) ? 1u : 0u;
#endif
}

/* Returns: 0 = reject-drop, 1 = mount-zero-gpu, 2 = tie-reanchor-one-wave, 3 = slash-byzantine */
static uint8_t verify_bucket1_tier_c(uint8_t mac_ok, uint32_t payload_bytes,
                                     uint32_t claimed_risk, uint8_t is_universal,
                                     uint8_t encoding_kind, uint8_t same_vocab,
                                     uint8_t has_tier0_ascent, uint8_t ascent_ok,
                                     uint32_t biased_margin, uint32_t eps_hw) {
    if (!mac_ok || payload_bytes > BUCKET1_MAX_PAYLOAD || claimed_risk > TAU_CERT_MNATS) return 0u;
    if (is_universal) {
        if (!(encoding_kind == 0u || (encoding_kind == 1u && same_vocab))) return 0u;
    } else {
        return 0u;
    }
    if (has_tier0_ascent) return ascent_ok ? 1u : 3u;
#ifdef MUTANT_TRUST_SPOOFED_LOW_RISK_HEADER
    (void)biased_margin; (void)eps_hw;
    return 1u;
#else
    uint32_t two_eps = 2u * eps_hw;
    if (biased_margin > MARGIN_BIAS + two_eps) return 1u;
#ifdef MUTANT_SLASH_HONEST_FP16_TIE_BAND
    return 3u;
#else
    if (biased_margin + two_eps >= MARGIN_BIAS) return 2u;
    return 3u;
#endif
#endif
}

int main(void) {
    /* 1. Ping-Pong inactive slot disjointness */
    uint8_t active = (uint8_t)(nondet_u8() & 1u);
    uint8_t staged = inactive_pingpong_slot(active);
    assert(staged != active);
    assert(staged <= 1u);

    /* 2. Zero-tear SIGKILL takeover selection across static bounded generations */
    uint8_t  s0_ok = (uint8_t)(nondet_u8() & 1u);
    uint8_t  s1_ok = (uint8_t)(nondet_u8() & 1u);
    uint32_t g0    = (uint32_t)nondet_u8();
    uint32_t g1    = (uint32_t)nondet_u8();
    uint8_t  pick  = select_takeover_slot(s0_ok, g0, s1_ok, g1);
    if (pick == 1u) {
        assert(s0_ok == 1u && g0 > 0u);
    } else if (pick == 2u) {
        assert(s1_ok == 1u && g1 > 0u);
    } else {
        assert(!(s0_ok == 1u && g0 > 0u));
        assert(!(s1_ok == 1u && g1 > 0u));
    }
    /* Explicit torn-slot-1 fallback witness */
    assert(select_takeover_slot(1u, 5u, 0u, 6u) == 1u);

    /* 3. Monotonic tombstone epoch join & < 16 tail replay bound */
    uint32_t snap_ep = (uint32_t)nondet_u16();
    uint32_t tomb_ep = (uint32_t)nondet_u16();
    uint32_t eff_ep  = compute_effective_dred_epoch(snap_ep, tomb_ep);
    assert(eff_ep >= snap_ep);
    assert(eff_ep >= tomb_ep);

    uint32_t cut_pos    = (uint32_t)nondet_u8();
    uint32_t delta      = (uint32_t)(nondet_u8() & 31u);
    uint32_t target_pos = cut_pos + delta;
    uint8_t  rep_ok     = failover_replay_admitted(1u, 1u, 1u, cut_pos, target_pos);
    if (delta >= TAIL_REPLAY_LIMIT) {
        assert(rep_ok == 0u);
    } else {
        assert(rep_ok == 1u);
    }

    /* 4. Static-bound Split-Merkle slab accounting */
    uint8_t total_slabs = (uint8_t)((nondet_u8() & 3u) + 1u);
    uint32_t seen_mask = 0u;
    for (uint8_t i = 0u; i < 4u; ++i) {
        if (i < total_slabs) {
            seen_mask |= (1u << i);
        }
    }
    uint32_t expect_mask = (1u << total_slabs) - 1u;
    assert(seen_mask == expect_mask);

    /* 5. Bucket-1 Two-Sort Firewall + Tier-C Byzantine Margin Re-Anchor */
    /* 5a. Cross-vocab raw token bleed rejected */
    assert(verify_bucket1_tier_c(1u, 512u, 10u, 1u, 1u, 0u, 0u, 0u, MARGIN_BIAS + 500u, EPS_HW_MILLI) == 0u);
    /* 5b. Spoofed low-risk header with negative receiver margin is 100% slashed */
    uint32_t neg_drop = (uint32_t)(nondet_u16() % 5000u) + 2u * EPS_HW_MILLI + 1u;
    uint8_t  v_forge  = verify_bucket1_tier_c(1u, 512u, 8u, 1u, 0u, 0u, 0u, 0u,
                                              MARGIN_BIAS - neg_drop, EPS_HW_MILLI);
    assert(v_forge == 3u);
    /* 5c. Honest cross-arch FP16 reduction variance inside [-2*eps_hw, +2*eps_hw] is NEVER slashed */
    uint32_t tie_off = (uint32_t)(nondet_u8() % (4u * EPS_HW_MILLI + 1u));
    uint32_t tie_bm  = (MARGIN_BIAS - 2u * EPS_HW_MILLI) + tie_off;
    uint8_t  v_tie   = verify_bucket1_tier_c(1u, 512u, 12u, 1u, 0u, 0u, 0u, 0u,
                                             tie_bm, EPS_HW_MILLI);
    assert(v_tie == 2u);
    /* 5d. Clear positive margin mounts zero-GPU */
    assert(verify_bucket1_tier_c(1u, 512u, 12u, 1u, 0u, 0u, 0u, 0u,
                                 MARGIN_BIAS + 2u * EPS_HW_MILLI + 1u, EPS_HW_MILLI) == 1u);

    return 0;
}
