/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_BUCKET_ARENA_OVERLAP_OR_QP_BREACH MUTANT_RAW_ISO_CROSS_FAMILY_OR_QUADRATIC_CODEC MUTANT_MULTIHOP_RISK_LAUNDERING_RESET MUTANT_REPLAY_OR_HONEST_TIE_SLASH_OR_UNSTAKED_SYBIL MUTANT_TIER0_LEMMA_WAKES_GPU_OR_UNVERIFIED_MOUNT MUTANT_UC_DROP_CORRUPTS_OR_SIGKILL_SLOT_CLOBBER
 *
 * Bit-Precise C11 Verification Harness for Cross-Architecture Extensible
 * Byzantine Epistemic Federation Over the `32 MiB` Universal Staging Ring:
 *   1. `32 MiB` 4-bucket staging layout (`1M ctrl + 256*4K B0 + 64*64K B1 +
 *      8*1M B2 + 2*8M B3 <= 32 MiB`), 512B alignment, `64B` wire header fit,
 *      and Apple TB5 `10-QP` UC budget ceiling with IP-escape deflection;
 *   2. `2M < M(M-1)` hub-codec scaling dominance (`M >= 4`) + open extensible
 *      envelope-sort algebra (`E_univ` canonical UTF-8/AST/ASCENT across
 *      arbitrary `(hidden_dim, vocab_digest)`, fail-closed rejection of
 *      cross-vocab raw token IDs & cross-family `E_iso` cut slabs, and
 *      fail-closed rejection of unregistered extension sorts);
 *   3. Multi-hop tropical risk-semiring conservation (`<= 105 mnats`),
 *      monotonic replay window (`seq > high_water_seq`), three-zone `Tier-C`
 *      cross-silicon adjudication (`0` honest tie slashing), and staked
 *      negative-EV Sybil deterrence;
 *   4. `Tier-0` Proof-Carrying Lemma Cartridge mount (`gpu_waves == 0`) gated
 *      by MAC + local `ASCENT` + `LeanPoo` `attestDigest` & `closePending`;
 *   5. Lossy `UC` IP-escape idempotent deflection & `Bucket-3` Ping-Pong
 *      `SIGKILL` hot-takeover (`next_slot = 1 - active_slot`, `< 16` tail).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

#define ARENA_TOTAL_BYTES        (32u * 1024u * 1024u)
#define ARENA_CTRL_BYTES         (1u  * 1024u * 1024u)
#define MAX_UC_QPS               10u
#define ENV_HDR_BYTES            64u
#define ENV_MAGIC                0x4544564Du /* 'EDVM' */
#define SORT_UNIVERSAL           1u
#define SORT_ISOMORPHIC          2u
#define KIND_UTF8_AST_LEMMA      1u
#define KIND_RAW_TOKEN_KV        2u
#define KIND_SIGMA4_CUT          3u
#define TAU_CERT_MNATS           105u
#define EPS_HW_MILLI             15u
#define TOP60_RISK               0x0FFFFFFFFFFFFFFFULL
#define FULL_OBL_MASK            0x0Fu
#define MAX_TAIL_RECOMPUTE_TOKS  15u

#define B0_BASE                  (1u  * 1024u * 1024u)
#define B0_SLOT_BYTES            4096u
#define B0_SLOTS                 256u
#define B1_BASE                  (2u  * 1024u * 1024u)
#define B1_SLOT_BYTES            65536u
#define B1_SLOTS                 64u
#define B2_BASE                  (6u  * 1024u * 1024u)
#define B2_SLOT_BYTES            1048576u
#define B2_SLOTS                 8u
#define B3_BASE                  (14u * 1024u * 1024u)
#define B3_SLOT_BYTES            8388608u
#define B3_SLOTS                 2u
#define ESCAPE_BASE              (30u * 1024u * 1024u)
#define ESCAPE_BYTES             (2u  * 1024u * 1024u)

_Static_assert(B0_BASE == ARENA_CTRL_BYTES, "B0 starts right after 1 MiB ctrl");
_Static_assert(B0_BASE + B0_SLOTS * B0_SLOT_BYTES == B1_BASE, "B0..B1 contiguous");
_Static_assert(B1_BASE + B1_SLOTS * B1_SLOT_BYTES == B2_BASE, "B1..B2 contiguous");
_Static_assert(B2_BASE + B2_SLOTS * B2_SLOT_BYTES == B3_BASE, "B2..B3 contiguous");
_Static_assert(B3_BASE + B3_SLOTS * B3_SLOT_BYTES == ESCAPE_BASE, "B3..escape contiguous");
_Static_assert(ESCAPE_BASE + ESCAPE_BYTES == ARENA_TOTAL_BYTES, "Exact 32 MiB partition");

typedef struct {
    uint32_t magic;              /*  0..3  */
    uint16_t abi_version;        /*  4..5  */
    uint8_t  envelope_sort;      /*  6     : open extensible sort tag */
    uint8_t  bucket_id;          /*  7     */
    uint32_t payload_kind;       /*  8..11 */
    uint32_t payload_bytes;      /* 12..15 */
    uint64_t weight_merkle_lo;   /* 16..23 */
    uint32_t layout_digest_u32;  /* 24..27 */
    uint32_t vocab_digest_u32;   /* 28..31 */
    uint64_t seq_generation;     /* 32..39 */
    uint32_t risk_lcb_mnats;     /* 40..43 */
    uint8_t  has_tier0_ascent;   /* 44     */
    uint8_t  mac_valid;          /* 45     */
    uint16_t flags;              /* 46..47 */
    uint64_t keyed_mac_tag_lo;   /* 48..55 */
    uint64_t lineage_cone_mask;  /* 56..63 */
} fed_envelope_hdr_t;

_Static_assert(sizeof(fed_envelope_hdr_t) == ENV_HDR_BYTES,
               "Epistemic federation wire header must be exactly 64B");

typedef enum {
    VERDICT_DROP_REJECT      = 0,
    VERDICT_MOUNT_TIER0_0GPU = 1,
    VERDICT_TIE_REANCHOR_1W  = 2,
    VERDICT_SLASH_BYZANTINE  = 3
} fed_verdict_t;

typedef struct {
    fed_verdict_t verdict;
    uint8_t       mounted;
    uint8_t       gpu_waves;
    uint32_t      slashed_bond;
    uint64_t      effective_risk;
} fed_rx_result_t;

static uint32_t bucket_slot_bytes(uint8_t b) {
    switch (b) {
        case 0u: return B0_SLOT_BYTES;
        case 1u: return B1_SLOT_BYTES;
        case 2u: return B2_SLOT_BYTES;
        case 3u: return B3_SLOT_BYTES;
        default: return 0u;
    }
}

static uint32_t bucket_slot_count(uint8_t b) {
    switch (b) {
        case 0u: return B0_SLOTS;
        case 1u: return B1_SLOTS;
        case 2u: return B2_SLOTS;
        case 3u: return B3_SLOTS;
        default: return 0u;
    }
}

static uint32_t bucket_base_offset(uint8_t b) {
    switch (b) {
        case 0u: return B0_BASE;
        case 1u: return B1_BASE;
        case 2u: return B2_BASE;
        case 3u: return B3_BASE;
        default: return ARENA_TOTAL_BYTES;
    }
}

static uint8_t arena_slot_valid(uint8_t bucket_id, uint32_t slot_idx,
                                uint32_t payload_bytes, uint32_t peer_slot,
                                uint8_t is_ip_escape, uint32_t *out_offset) {
#ifdef MUTANT_BUCKET_ARENA_OVERLAP_OR_QP_BREACH
    (void)peer_slot;
    (void)is_ip_escape;
    *out_offset = bucket_base_offset(bucket_id) + slot_idx * bucket_slot_bytes(bucket_id);
    return 1u;
#else
    if (bucket_id > 3u) return 0u;
    uint32_t cap = bucket_slot_bytes(bucket_id);
    uint32_t cnt = bucket_slot_count(bucket_id);
    if (slot_idx >= cnt) return 0u;
    if (payload_bytes > cap - ENV_HDR_BYTES) return 0u;
    if (!is_ip_escape && peer_slot >= MAX_UC_QPS) return 0u;
    uint32_t off = bucket_base_offset(bucket_id) + slot_idx * cap;
    if (off < ARENA_CTRL_BYTES || off + cap > ESCAPE_BASE) return 0u;
    if ((off & 511u) != 0u) return 0u;
    *out_offset = off;
    return 1u;
#endif
}

static uint64_t compose_tropical_risk60(uint32_t imported, uint32_t local_step,
                                        uint32_t cross_silicon_pen) {
#ifdef MUTANT_MULTIHOP_RISK_LAUNDERING_RESET
    (void)imported;
    return (uint64_t)local_step + (uint64_t)cross_silicon_pen;
#else
    uint64_t s = (uint64_t)imported + (uint64_t)local_step + (uint64_t)cross_silicon_pen;
    return (s > TOP60_RISK) ? TOP60_RISK : s;
#endif
}

static fed_rx_result_t ingress_firewall_admit(
    fed_envelope_hdr_t hdr,
    uint64_t local_merkle,
    uint32_t local_layout,
    uint32_t local_vocab,
    uint64_t high_water_seq,
    uint32_t local_step_risk,
    uint32_t cross_silicon_pen,
    uint32_t total_w,
    uint32_t catch_w,
    uint32_t reward,
    uint32_t stake_bond,
    uint8_t  ascent_ok,
    uint8_t  leanpoo_digest_ok,
    uint32_t leanpoo_cert_mask,
    uint32_t observed_diff_milli,
    uint32_t margin_milli
) {
    fed_rx_result_t r = { VERDICT_DROP_REJECT, 0u, 0u, 0u, 0u };

    if (hdr.magic != ENV_MAGIC || !hdr.mac_valid || hdr.bucket_id > 3u) {
        return r;
    }
    if (hdr.payload_bytes > bucket_slot_bytes(hdr.bucket_id) - ENV_HDR_BYTES) {
        return r;
    }

    /* Monotonic replay fence */
#ifndef MUTANT_REPLAY_OR_HONEST_TIE_SLASH_OR_UNSTAKED_SYBIL
    if (hdr.seq_generation <= high_water_seq) {
        return r;
    }
#endif

    /* Multi-hop tropical risk conservation */
    uint64_t eff_risk = compose_tropical_risk60(
        hdr.risk_lcb_mnats, local_step_risk, cross_silicon_pen);
    r.effective_risk = eff_risk;
    if (eff_risk > TAU_CERT_MNATS) {
        return r;
    }

    /* Staked negative-EV Sybil deterrence */
    if (catch_w > total_w) return r;
    uint64_t sybil_gain  = (uint64_t)(total_w - catch_w) * (uint64_t)reward;
    uint64_t sybil_slash = (uint64_t)catch_w * (uint64_t)stake_bond;
    if (sybil_gain >= sybil_slash) {
        return r;
    }

    if (hdr.envelope_sort == SORT_UNIVERSAL) {
#ifndef MUTANT_RAW_ISO_CROSS_FAMILY_OR_QUADRATIC_CODEC
        if (hdr.payload_kind == KIND_RAW_TOKEN_KV &&
            hdr.vocab_digest_u32 != local_vocab) {
            return r;
        }
        if (hdr.payload_kind != KIND_UTF8_AST_LEMMA &&
            hdr.payload_kind != KIND_RAW_TOKEN_KV) {
            return r;
        }
        if (hdr.vocab_digest_u32 != local_vocab && hdr.bucket_id == 0u &&
            hdr.payload_kind == KIND_RAW_TOKEN_KV) {
            return r;
        }
#endif
        if (hdr.has_tier0_ascent) {
#ifdef MUTANT_TIER0_LEMMA_WAKES_GPU_OR_UNVERIFIED_MOUNT
            r.verdict   = VERDICT_MOUNT_TIER0_0GPU;
            r.mounted   = 1u;
            r.gpu_waves = 1u;
            return r;
#else
            if (ascent_ok && leanpoo_digest_ok && leanpoo_cert_mask == FULL_OBL_MASK) {
                r.verdict   = VERDICT_MOUNT_TIER0_0GPU;
                r.mounted   = 1u;
                r.gpu_waves = 0u;
                return r;
            }
            r.verdict      = VERDICT_SLASH_BYZANTINE;
            r.slashed_bond = stake_bond;
            return r;
#endif
        }
        /* Three-zone Tier-C cross-silicon adjudication */
        if (observed_diff_milli > 2u * EPS_HW_MILLI) {
            r.verdict      = VERDICT_SLASH_BYZANTINE;
            r.slashed_bond = stake_bond;
            return r;
        }
        if (margin_milli > 2u * EPS_HW_MILLI) {
            r.verdict   = VERDICT_MOUNT_TIER0_0GPU;
            r.mounted   = 1u;
            r.gpu_waves = 0u;
            return r;
        }
#ifdef MUTANT_REPLAY_OR_HONEST_TIE_SLASH_OR_UNSTAKED_SYBIL
        r.verdict      = VERDICT_SLASH_BYZANTINE;
        r.slashed_bond = stake_bond;
        return r;
#else
        r.verdict      = VERDICT_TIE_REANCHOR_1W;
        r.mounted      = 0u;
        r.gpu_waves    = 1u;
        r.slashed_bond = 0u;
        return r;
#endif
    }

    if (hdr.envelope_sort == SORT_ISOMORPHIC) {
#ifndef MUTANT_RAW_ISO_CROSS_FAMILY_OR_QUADRATIC_CODEC
        if (hdr.payload_kind != KIND_SIGMA4_CUT ||
            hdr.weight_merkle_lo != local_merkle ||
            hdr.layout_digest_u32 != local_layout) {
            return r;
        }
#endif
        if (!leanpoo_digest_ok || leanpoo_cert_mask != FULL_OBL_MASK) {
            return r;
        }
        r.verdict   = VERDICT_MOUNT_TIER0_0GPU;
        r.mounted   = 1u;
        r.gpu_waves = 0u;
        return r;
    }

    return r;
}

static uint8_t sigkill_takeover_plan(uint8_t active_slot, uint64_t rgen,
                                     uint64_t lgen, uint32_t tail_toks,
                                     uint8_t *out_next_slot,
                                     uint64_t *out_next_gen) {
#ifdef MUTANT_UC_DROP_CORRUPTS_OR_SIGKILL_SLOT_CLOBBER
    *out_next_slot = active_slot & 1u;
    *out_next_gen  = rgen + 1u;
    return 1u;
#else
    if (tail_toks > MAX_TAIL_RECOMPUTE_TOKS) return 0u;
    uint64_t mx = (rgen > lgen) ? rgen : lgen;
    if (mx == UINT64_MAX) return 0u;
    *out_next_slot = (uint8_t)(1u - (active_slot & 1u));
    *out_next_gen  = mx + 1u;
    return 1u;
#endif
}

int main(void) {
    /* 1. Arena partition & TB5 10-QP ceiling */
    uint8_t  bid       = (uint8_t)(nondet_u32() % 5u);
    uint32_t sidx      = nondet_u32() % 300u;
    uint32_t pbytes    = nondet_u32() % 9000000u;
    uint32_t peer_slot = nondet_u32() % 16u;
    uint8_t  ip_esc    = (uint8_t)(nondet_u32() & 1u);
    uint32_t off       = 0u;
    if (arena_slot_valid(bid, sidx, pbytes, peer_slot, ip_esc, &off)) {
        assert(bid <= 3u);
        assert(sidx < bucket_slot_count(bid));
        assert(pbytes + ENV_HDR_BYTES <= bucket_slot_bytes(bid));
        assert(off >= ARENA_CTRL_BYTES);
        assert(off + bucket_slot_bytes(bid) <= ESCAPE_BASE);
        assert((off & 511u) == 0u);
        if (!ip_esc) {
            assert(peer_slot < MAX_UC_QPS);
        }
    }

    /* 2. Hub-codec scaling dominance across M >= 4 heterogeneous model families */
    uint32_t M = 4u + (nondet_u32() % 61u);
    assert(2u * M < M * (M - 1u));

    /* 3. Extensible Byzantine ingress firewall + multi-hop risk + Tier-0 0-GPU */
    fed_envelope_hdr_t hdr;
    hdr.magic             = ENV_MAGIC;
    hdr.abi_version       = 1u;
    uint32_t ssel         = nondet_u32() % 3u;
    hdr.envelope_sort     = (ssel == 0u) ? SORT_UNIVERSAL :
                            (ssel == 1u) ? SORT_ISOMORPHIC : 99u; /* unknown sort must fail closed */
    hdr.bucket_id         = (uint8_t)(nondet_u32() & 3u);
    uint32_t ksel         = nondet_u32() % 3u;
    hdr.payload_kind      = (ksel == 0u) ? KIND_UTF8_AST_LEMMA :
                            (ksel == 1u) ? KIND_RAW_TOKEN_KV : KIND_SIGMA4_CUT;
    hdr.payload_bytes     = nondet_u32() % 9000000u;
    hdr.weight_merkle_lo  = (nondet_u32() & 1u) ? 0xAAAABBBBCCCCDDDDULL : 0x1111222233334444ULL;
    hdr.layout_digest_u32 = (nondet_u32() & 1u) ? 0x10203040u : 0x99887766u;
    hdr.vocab_digest_u32  = (nondet_u32() & 1u) ? 151936u : 262144u;
    hdr.seq_generation    = 1u + (uint64_t)(nondet_u32() % 20u);
    hdr.risk_lcb_mnats    = nondet_u32() % 130u;
    hdr.has_tier0_ascent  = (uint8_t)(nondet_u32() & 1u);
    hdr.mac_valid         = (uint8_t)(nondet_u32() & 1u);
    hdr.flags             = 0u;
    hdr.keyed_mac_tag_lo  = 0xCAFEBABE12345678ULL;
    hdr.lineage_cone_mask = 0x3ULL;

    uint64_t local_merkle   = 0xAAAABBBBCCCCDDDDULL;
    uint32_t local_layout   = 0x10203040u;
    uint32_t local_vocab    = 262144u;
    uint64_t hw_seq         = 10ULL;
    uint32_t local_risk     = nondet_u32() % 80u;
    uint32_t xsil_pen       = nondet_u32() % 20u;
    uint32_t total_w        = 100u;
    uint32_t catch_w        = 90u;
    uint32_t reward         = 50u;
    uint32_t stake_bond     = (nondet_u32() & 1u) ? 200u : 0u;
    uint8_t  ascent_ok      = (uint8_t)(nondet_u32() & 1u);
    uint8_t  digest_ok      = (uint8_t)(nondet_u32() & 1u);
    uint32_t cert_mask      = (nondet_u32() & 1u) ? FULL_OBL_MASK : 0x07u;
    uint32_t obs_diff_milli = nondet_u32() % 60u;
    uint32_t margin_milli   = nondet_u32() % 60u;

    fed_rx_result_t rx = ingress_firewall_admit(
        hdr, local_merkle, local_layout, local_vocab, hw_seq,
        local_risk, xsil_pen, total_w, catch_w, reward, stake_bond,
        ascent_ok, digest_ok, cert_mask, obs_diff_milli, margin_milli);

    if (rx.mounted) {
        assert(hdr.mac_valid == 1u);
        assert(hdr.seq_generation > hw_seq);
        assert((uint64_t)hdr.risk_lcb_mnats + (uint64_t)local_risk + (uint64_t)xsil_pen <= TAU_CERT_MNATS);
        assert((uint64_t)(total_w - catch_w) * (uint64_t)reward < (uint64_t)catch_w * (uint64_t)stake_bond);
        assert(rx.gpu_waves == 0u);
        assert(hdr.envelope_sort == SORT_UNIVERSAL || hdr.envelope_sort == SORT_ISOMORPHIC);

        if (hdr.envelope_sort == SORT_UNIVERSAL) {
            if (hdr.vocab_digest_u32 != local_vocab) {
                assert(hdr.payload_kind != KIND_RAW_TOKEN_KV);
            }
            if (hdr.has_tier0_ascent) {
                assert(ascent_ok == 1u && digest_ok == 1u && cert_mask == FULL_OBL_MASK);
            }
        }
        if (hdr.envelope_sort == SORT_ISOMORPHIC) {
            assert(hdr.payload_kind == KIND_SIGMA4_CUT);
            assert(hdr.weight_merkle_lo == local_merkle);
            assert(hdr.layout_digest_u32 == local_layout);
            assert(digest_ok == 1u && cert_mask == FULL_OBL_MASK);
        }
    }

    /* Zero honest cross-silicon false slashing inside tie zone */
    if (hdr.mac_valid && hdr.bucket_id <= 3u &&
        hdr.payload_bytes <= bucket_slot_bytes(hdr.bucket_id) - ENV_HDR_BYTES &&
        hdr.seq_generation > hw_seq &&
        (uint64_t)hdr.risk_lcb_mnats + (uint64_t)local_risk + (uint64_t)xsil_pen <= TAU_CERT_MNATS &&
        stake_bond == 200u &&
        hdr.envelope_sort == SORT_UNIVERSAL &&
        hdr.payload_kind == KIND_UTF8_AST_LEMMA &&
        !hdr.has_tier0_ascent &&
        obs_diff_milli <= 2u * EPS_HW_MILLI) {
        assert(rx.verdict != VERDICT_SLASH_BYZANTINE);
        assert(rx.slashed_bond == 0u);
    }

    /* 4. Bucket-3 Ping-Pong SIGKILL hot-takeover (< 16 tail tokens) */
    uint8_t  aslot = (uint8_t)(nondet_u32() & 1u);
    uint64_t rgen  = 1u + (uint64_t)(nondet_u32() % 1000u);
    uint64_t lgen  = 1u + (uint64_t)(nondet_u32() % 1000u);
    uint32_t ttoks = nondet_u32() % 32u;
    uint8_t  nslot = 0u;
    uint64_t ngen  = 0u;
    if (sigkill_takeover_plan(aslot, rgen, lgen, ttoks, &nslot, &ngen)) {
        assert(nslot != aslot);
        assert(nslot < 2u);
        assert(ngen > rgen && ngen > lgen);
        assert(ttoks < 16u);
    }

    return 0;
}
