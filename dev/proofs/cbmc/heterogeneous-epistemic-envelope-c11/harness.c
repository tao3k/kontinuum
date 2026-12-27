/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_RAW_TOKEN_ID_ACROSS_HETEROGENEOUS_VOCAB MUTANT_TRUST_SENDER_CLAIMED_LCB_WITHOUT_REANCHOR MUTANT_BITHASH_SLASHES_HONEST_CROSS_SILICON_DRIFT MUTANT_ISO_TAKEOVER_WITHOUT_WEIGHT_MERKLE_LOCK MUTANT_BUCKET3_OVERWRITE_ACTIVE_PINGPONG_SLOT MUTANT_BUCKET_PAYLOAD_BOUNDS_OVERFLOW
 *
 * Bit-Precise C11 Wire-Envelope & Zero-Trust Verification Harness for RFC-0010 (01.10):
 * Cross-Architecture Two-Sort Byzantine Epistemic Federation Over `32 MiB` Staging Ring
 * (`48.02` Bucket 0 = 4 KiB, Bucket 1 = 64 KiB, Bucket 2 = 1 MiB, Bucket 3 = 8 MiB):
 *   1. Exact `64-byte` Cache-Line-Aligned Two-Sort Wire Envelope Header (`_Static_assert`):
 *      - `SORT_UNIVERSAL` (`E_univ`): Model/vocab/dimension-agnostic UTF-8 / `ThoughtGraphAST` /
 *        `ASCENT` proof DAG / `L0` byte-DFA skill cartridge (`forbids raw token IDs & KV tensors`).
 *      - `SORT_ISOMORPHIC` (`E_iso`): `Sigma_c^(4)` hot cut takeover strictly locked to matching
 *        64-bit `weight_merkle_lo` & `layout_digest_u32`.
 *   2. Zero-Trust Receiver Two-Tier Admission (`0%` forgery acceptance + `0%` honest false slash):
 *      - `Tier-0`: Keyed MAC + `risk_lcb_mnats <= 105` + local `ASCENT` proof closure -> `0` GPU waves.
 *      - `Tier-1`: Batched `Tier-C` re-anchor wave: `margin > 2*eps_hw` direct mount,
 *        `0 <= margin <= 2*eps_hw` 1-wave tie re-anchor (NOT slashed!), `margin < 0` rejected!
 *   3. `Bucket 3` `2 x 8 MiB` Ping-Pong `SIGKILL` Takeover (`next_slot = 1 - active_slot`,
 *      `next_gen = rgen + 1`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

#define EDVM_ENV_MAGIC          0x4544564Du /* 'EDVM' */
#define EDVM_SORT_UNIVERSAL     1u
#define EDVM_SORT_ISOMORPHIC    2u
#define EDVM_PAYLOAD_UTF8_AST   1u
#define EDVM_PAYLOAD_RAW_TOK_KV 2u
#define EDVM_PAYLOAD_SIGMA4_CUT 3u
#define TAU_CERT_MNATS          105u
#define EPS_HW_MILLI            15

typedef struct {
    uint32_t magic;              /*  0..3  */
    uint16_t abi_version;        /*  4..5  */
    uint8_t  envelope_sort;      /*  6     : 1 = Universal, 2 = Isomorphic */
    uint8_t  bucket_id;          /*  7     : 0..3 (`4K`, `64K`, `1M`, `8M`) */
    uint32_t payload_kind;       /*  8..11 */
    uint32_t payload_bytes;      /* 12..15 */
    uint64_t weight_merkle_lo;   /* 16..23 */
    uint32_t layout_digest_u32;  /* 24..27 */
    uint32_t vocab_digest_u32;   /* 28..31 */
    uint64_t epoch_generation;   /* 32..39 */
    uint32_t risk_lcb_mnats;     /* 40..43 */
    uint8_t  has_tier0_ascent;   /* 44     */
    uint8_t  mac_valid;          /* 45     */
    uint16_t reserved_pad;       /* 46..47 */
    uint64_t keyed_mac_tag_lo;   /* 48..55 */
    uint64_t lineage_cone_mask;  /* 56..63 */
} edvm_epistemic_envelope_hdr_t;

_Static_assert(sizeof(edvm_epistemic_envelope_hdr_t) == 64u,
               "EDVM epistemic wire envelope header must occupy exactly one 64B cache line");

static uint32_t bucket_capacity_bytes(uint8_t bucket_id) {
    switch (bucket_id & 3u) {
        case 0u: return 4096u;
        case 1u: return 65536u;
        case 2u: return 1048576u;
        default: return 8388608u;
    }
}

typedef enum {
    RX_REJECT_DROP        = 0,
    RX_MOUNT_ZERO_GPU     = 1,
    RX_TIE_REANCHOR_1WAVE = 2,
    RX_SLASH_BYZANTINE    = 3
} rx_verdict_t;

static rx_verdict_t verify_incoming_envelope(
    edvm_epistemic_envelope_hdr_t hdr,
    uint64_t local_weight_merkle_lo,
    uint32_t local_layout_digest_u32,
    uint32_t local_vocab_digest_u32,
    uint8_t  local_ascent_rededuction_ok,
    int32_t  recv_reanchor_margin_milli
) {
    if (hdr.magic != EDVM_ENV_MAGIC || !hdr.mac_valid) {
        return RX_REJECT_DROP;
    }
#ifndef MUTANT_BUCKET_PAYLOAD_BOUNDS_OVERFLOW
    if (hdr.bucket_id > 3u ||
        hdr.payload_bytes > bucket_capacity_bytes(hdr.bucket_id) - 64u) {
        return RX_REJECT_DROP;
    }
#endif
    if (hdr.risk_lcb_mnats > TAU_CERT_MNATS) {
        return RX_REJECT_DROP;
    }

    if (hdr.envelope_sort == EDVM_SORT_UNIVERSAL) {
#ifndef MUTANT_RAW_TOKEN_ID_ACROSS_HETEROGENEOUS_VOCAB
        /* Universal cross-architecture envelopes FORBID raw token IDs / raw KV tensors
           whenever sender & receiver vocabularies differ! */
        if (hdr.payload_kind == EDVM_PAYLOAD_RAW_TOK_KV &&
            hdr.vocab_digest_u32 != local_vocab_digest_u32) {
            return RX_REJECT_DROP;
        }
#endif
        if (hdr.has_tier0_ascent) {
            return local_ascent_rededuction_ok ? RX_MOUNT_ZERO_GPU : RX_SLASH_BYZANTINE;
        }
#ifdef MUTANT_TRUST_SENDER_CLAIMED_LCB_WITHOUT_REANCHOR
        /* Bug: trusts sender's `risk_lcb_mnats <= 105` header without Tier-C re-anchor! */
        return RX_MOUNT_ZERO_GPU;
#else
        if (recv_reanchor_margin_milli > 2 * EPS_HW_MILLI) {
            return RX_MOUNT_ZERO_GPU;
        }
        if (recv_reanchor_margin_milli >= -2 * EPS_HW_MILLI) {
#ifdef MUTANT_BITHASH_SLASHES_HONEST_CROSS_SILICON_DRIFT
            return RX_SLASH_BYZANTINE;
#else
            /* Honest cross-silicon FP16/BF16 drift inside `[-2*eps_hw, +2*eps_hw]`:
               route to 1-wave local re-anchor, NEVER falsely slash! */
            return RX_TIE_REANCHOR_1WAVE;
#endif
        }
        return RX_SLASH_BYZANTINE;
#endif
    }

    if (hdr.envelope_sort == EDVM_SORT_ISOMORPHIC) {
#ifndef MUTANT_ISO_TAKEOVER_WITHOUT_WEIGHT_MERKLE_LOCK
        if (hdr.weight_merkle_lo != local_weight_merkle_lo ||
            hdr.layout_digest_u32 != local_layout_digest_u32) {
            return RX_REJECT_DROP;
        }
#endif
        return RX_MOUNT_ZERO_GPU;
    }

    return RX_REJECT_DROP;
}

static uint8_t bucket3_next_pingpong_slot(uint8_t recovered_active_slot) {
#ifdef MUTANT_BUCKET3_OVERWRITE_ACTIVE_PINGPONG_SLOT
    return recovered_active_slot & 1u;
#else
    return (uint8_t)(1u - (recovered_active_slot & 1u));
#endif
}

int main(void) {
    edvm_epistemic_envelope_hdr_t hdr;
    hdr.magic             = EDVM_ENV_MAGIC;
    hdr.abi_version       = 1u;
    hdr.envelope_sort     = (nondet_u32() & 1u) ? EDVM_SORT_UNIVERSAL : EDVM_SORT_ISOMORPHIC;
    hdr.bucket_id         = (uint8_t)(nondet_u32() & 3u);
    hdr.payload_kind      = (nondet_u32() & 1u) ? EDVM_PAYLOAD_UTF8_AST : EDVM_PAYLOAD_RAW_TOK_KV;
    hdr.payload_bytes     = nondet_u32() % 9000000u;
    hdr.weight_merkle_lo  = (nondet_u32() & 1u) ? 0xAAAABBBBCCCCDDDDULL : 0x1111222233334444ULL;
    hdr.layout_digest_u32 = (nondet_u32() & 1u) ? 0x10203040u : 0x99887766u;
    hdr.vocab_digest_u32  = (nondet_u32() & 1u) ? 151936u : 262144u;
    hdr.epoch_generation  = 7ULL;
    hdr.risk_lcb_mnats    = nondet_u32() % 180u;
    hdr.has_tier0_ascent  = (uint8_t)(nondet_u32() & 1u);
    hdr.mac_valid         = (uint8_t)(nondet_u32() & 1u);
    hdr.reserved_pad      = 0u;
    hdr.keyed_mac_tag_lo  = 0xCAFEBABE12345678ULL;
    hdr.lineage_cone_mask = 0x3ULL;

    uint64_t local_merkle = 0xAAAABBBBCCCCDDDDULL;
    uint32_t local_layout = 0x10203040u;
    uint32_t local_vocab  = 262144u;
    uint8_t  ascent_ok    = (uint8_t)(nondet_u32() & 1u);
    int32_t  margin_milli = (int32_t)(nondet_u32() % 500u) - 250; /* [-250, +249] */

    rx_verdict_t v = verify_incoming_envelope(
        hdr, local_merkle, local_layout, local_vocab, ascent_ok, margin_milli);

    if (v == RX_MOUNT_ZERO_GPU || v == RX_TIE_REANCHOR_1WAVE) {
        /* 1. Envelope bounds & conformal risk ceiling always hold on admission */
        assert(hdr.mac_valid == 1u);
        assert(hdr.payload_bytes <= bucket_capacity_bytes(hdr.bucket_id) - 64u);
        assert(hdr.risk_lcb_mnats <= TAU_CERT_MNATS);

        /* 2. Cross-vocab raw token IDs are NEVER admitted! */
        if (hdr.envelope_sort == EDVM_SORT_UNIVERSAL &&
            hdr.vocab_digest_u32 != local_vocab) {
            assert(hdr.payload_kind != EDVM_PAYLOAD_RAW_TOK_KV);
        }

        /* 3. Isomorphic `Sigma_c^(4)` takeover strictly locks weight Merkle & layout! */
        if (hdr.envelope_sort == EDVM_SORT_ISOMORPHIC) {
            assert(hdr.weight_merkle_lo == local_merkle);
            assert(hdr.layout_digest_u32 == local_layout);
        }
    }

    /* 4. Zero Forgery Acceptance: strongly negative receiver margin (`< -2*eps_hw`)
          without Tier-0 ASCENT proof is NEVER mounted! */
    if (hdr.envelope_sort == EDVM_SORT_UNIVERSAL &&
        !hdr.has_tier0_ascent &&
        margin_milli < -2 * EPS_HW_MILLI) {
        assert(v != RX_MOUNT_ZERO_GPU && v != RX_TIE_REANCHOR_1WAVE);
    }

    /* 5. Zero Honest Cross-Silicon False Slashing inside `[-2*eps_hw, +2*eps_hw]`! */
    if (hdr.magic == EDVM_ENV_MAGIC &&
        hdr.mac_valid &&
        hdr.bucket_id <= 3u &&
        hdr.payload_bytes <= bucket_capacity_bytes(hdr.bucket_id) - 64u &&
        hdr.risk_lcb_mnats <= TAU_CERT_MNATS &&
        hdr.envelope_sort == EDVM_SORT_UNIVERSAL &&
        hdr.payload_kind == EDVM_PAYLOAD_UTF8_AST &&
        !hdr.has_tier0_ascent &&
        margin_milli >= -2 * EPS_HW_MILLI) {
        assert(v != RX_SLASH_BYZANTINE);
    }

    /* 6. Bucket 3 Ping-Pong `SIGKILL` Slot Disjointness */
    uint8_t active_slot = (uint8_t)(nondet_u32() & 1u);
    uint8_t next_slot   = bucket3_next_pingpong_slot(active_slot);
    assert(next_slot != active_slot);
    assert(next_slot < 2u);

    return 0;
}
