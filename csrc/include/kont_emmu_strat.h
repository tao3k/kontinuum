/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Stratified CoW GDN & NEON Ghost Scan
 * (`csrc/include/kont_emmu_strat.h`, REQ-EMMU-6 & REQ-EMMU-7):
 *   1. Head-Stratified CoW GDN State Checkpoint Codec (3x-6.5x memory savings
 *      on Qwen4-35B-A3B & 27B hybrid backbones; lossless FP16 on slow heads).
 *   2. ARM64 NEON 128-bit Ghost-Resonance Scanner over Plane A (`veorq_u8 +
 *      vcntq_u8 + vaddvq_u8`, 0 Plane B touches, strict Weaver domain + 2-bit
 *      Seqlock/DRed filter guard).
 */

#ifndef KONTINUUM_EMMU_STRAT_H
#define KONTINUUM_EMMU_STRAT_H

#include "kont_emmu.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_HEAD_COW_PARENT  = 0u, /* 0 B: immutable parent Scope-Header head reused */
    KONT_EMMU_HEAD_FAST_ELIDED = 1u, /* 0 B: self-healing rho<=0.01 & chunk_len>=256 */
    KONT_EMMU_HEAD_FAST_Q4     = 2u, /* 9,216 B / 128x128 head (Q4_0 block-32) */
    KONT_EMMU_HEAD_MID_Q8      = 3u, /* 17,408 B / 128x128 head (Q8_0 block-32) */
    KONT_EMMU_HEAD_SLOW_FP16   = 4u, /* 32,768 B / 128x128 head (full FP16 lossless) */

    KONT_EMMU_STRAT_SLOW_TAU_MILLI  = 50u,
    KONT_EMMU_STRAT_FAST_ELIDE_MILLI = 10u,
    KONT_EMMU_STRAT_COW_DELTA_MILLI = 5u,
    KONT_EMMU_STRAT_ELIDE_MIN_CHUNK = 256u,
    KONT_EMMU_GHOST_MAX_HAMMING     = 32u
};

typedef struct {
    uint32_t tier;
    uint32_t compressed_bytes;
    uint32_t bits_per_elem;
} kont_emmu_head_plan_t;

typedef struct {
    uint32_t n_heads;
    uint32_t n_cow_parent;
    uint32_t n_fast_elided;
    uint32_t n_fast_q4;
    uint32_t n_mid_q8;
    uint32_t n_slow_fp16;
    uint64_t raw_fp16_bytes;
    uint64_t compressed_bytes;
} kont_emmu_strat_summary_t;

typedef struct {
    uint32_t found;
    uint32_t best_slot;
    uint32_t best_hamming;
    uint32_t best_epoch_gen;
    uint32_t scanned_slots;
} kont_emmu_ghost_hit_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline uint32_t kont_emmu_tier_bytes_128x128(uint32_t tier) {
    switch (tier) {
    case KONT_EMMU_HEAD_COW_PARENT:  return 0u;
    case KONT_EMMU_HEAD_FAST_ELIDED: return 0u;
    case KONT_EMMU_HEAD_FAST_Q4:     return 9216u;  /* 512 blocks * 18 B */
    case KONT_EMMU_HEAD_MID_Q8:      return 17408u; /* 512 blocks * 34 B */
    case KONT_EMMU_HEAD_SLOW_FP16:   return 32768u; /* 16384 elems * 2 B */
    default:                         return 32768u;
    }
}

static inline uint32_t kont_emmu_tier_bits(uint32_t tier) {
    switch (tier) {
    case KONT_EMMU_HEAD_COW_PARENT:  return 16u;
    case KONT_EMMU_HEAD_FAST_ELIDED: return 0u;
    case KONT_EMMU_HEAD_FAST_Q4:     return 4u;
    case KONT_EMMU_HEAD_MID_Q8:      return 8u;
    case KONT_EMMU_HEAD_SLOW_FP16:   return 16u;
    default:                         return 16u;
    }
}

/* Exact head classifier matching Lean 4 `EmmuGdnCompressionSafety.classifyHead`. */
static inline uint32_t kont_emmu_classify_gdn_head(uint32_t rho_milli,
                                                   uint32_t delta_milli,
                                                   uint32_t chunk_len,
                                                   uint32_t parent_immutable) {
#ifdef MUTANT_STRAT_COW_MUTABLE_PARENT
    if (delta_milli <= KONT_EMMU_STRAT_COW_DELTA_MILLI) return KONT_EMMU_HEAD_COW_PARENT;
#else
    if (parent_immutable != 0u && delta_milli <= KONT_EMMU_STRAT_COW_DELTA_MILLI) {
        return KONT_EMMU_HEAD_COW_PARENT;
    }
#endif
#ifdef MUTANT_STRAT_SLOW_HEAD_Q4
    if (rho_milli >= KONT_EMMU_STRAT_SLOW_TAU_MILLI) return KONT_EMMU_HEAD_FAST_Q4;
#elif defined(MUTANT_STRAT_ELIDE_SLOW_HEAD)
    if (rho_milli >= KONT_EMMU_STRAT_SLOW_TAU_MILLI) return KONT_EMMU_HEAD_FAST_ELIDED;
#else
    if (rho_milli >= KONT_EMMU_STRAT_SLOW_TAU_MILLI) {
        return KONT_EMMU_HEAD_SLOW_FP16;
    }
#endif
#ifdef MUTANT_STRAT_ELIDE_SHORT_CHUNK
    if (rho_milli <= KONT_EMMU_STRAT_FAST_ELIDE_MILLI) return KONT_EMMU_HEAD_FAST_ELIDED;
#else
    if (rho_milli <= KONT_EMMU_STRAT_FAST_ELIDE_MILLI && chunk_len >= KONT_EMMU_STRAT_ELIDE_MIN_CHUNK) {
        return KONT_EMMU_HEAD_FAST_ELIDED;
    }
#endif
    if (rho_milli <= KONT_EMMU_STRAT_FAST_ELIDE_MILLI) {
        return KONT_EMMU_HEAD_FAST_Q4;
    }
    return KONT_EMMU_HEAD_MID_Q8;
}

static inline int kont_emmu_ghost_hit_admitted(uint32_t slot_domain, uint32_t req_domain,
                                               uint32_t seq_ver, uint32_t hamming,
                                               uint32_t max_hamming) {
#ifdef MUTANT_STRAT_GHOST_CROSS_TENANT
    (void)slot_domain; (void)req_domain;
    return ((seq_ver & 3u) == 0u && max_hamming <= KONT_EMMU_GHOST_MAX_HAMMING &&
            hamming <= max_hamming) ? 1 : 0;
#elif defined(MUTANT_STRAT_GHOST_DIRTY_DRED)
    (void)seq_ver;
    return (req_domain != 0u && slot_domain == req_domain &&
            max_hamming <= KONT_EMMU_GHOST_MAX_HAMMING && hamming <= max_hamming) ? 1 : 0;
#elif defined(MUTANT_STRAT_GHOST_UNBOUNDED_HAMMING)
    (void)max_hamming;
    return (req_domain != 0u && slot_domain == req_domain && (seq_ver & 3u) == 0u) ? 1 : 0;
#else
    return (req_domain != 0u && slot_domain == req_domain &&
            (seq_ver & 3u) == 0u &&
            max_hamming <= KONT_EMMU_GHOST_MAX_HAMMING &&
            hamming <= max_hamming) ? 1 : 0;
#endif
}

/* --- Runtime Stratified GDN Codec & ARM64 NEON Ghost-Resonance Scanner --- */

int32_t kont_emmu_plan_gdn_strat(const uint32_t *rho_milli_arr,
                                 const uint32_t *delta_milli_arr,
                                 uint32_t n_heads, uint32_t chunk_len,
                                 uint32_t parent_immutable,
                                 uint8_t *out_tiers,
                                 kont_emmu_strat_summary_t *out_summary);

/* Real numerical head-matrix pack/unpack (128x128 = 16384 floats per head):
 *   SLOW_FP16 -> exact IEEE-754 half-precision (`__fp16` / round-to-nearest)
 *   MID_Q8    -> block-32 symmetric int8 + fp32/fp16 scale
 *   FAST_Q4   -> block-32 symmetric 4-bit nibbles + scale
 *   COW_PARENT / FAST_ELIDED -> 0 bytes written! */
size_t kont_emmu_gdn_pack_head_f32(const float *head_f32, uint32_t n_elems,
                                   uint32_t tier, uint8_t *out_buf, size_t out_cap);
int32_t kont_emmu_gdn_unpack_head_f32(const uint8_t *in_buf, size_t in_len,
                                      uint32_t tier, const float *parent_head_f32,
                                      float *out_f32, uint32_t n_elems);

/* 128-bit Ghost-Resonance Scanner over Plane A (0 Plane B touches!).
 * Uses ARM64 NEON (`veorq_u8 + vcntq_u8 + vaddvq_u8`) on Apple Silicon. */
int32_t kont_emmu_ghost_scan_top1_neon(const kont_emmu_arena_t *a,
                                       const uint8_t query_sig[16],
                                       uint32_t req_weaver_domain,
                                       uint32_t max_hamming,
                                       kont_emmu_ghost_hit_t *out_hit);
int32_t kont_emmu_ghost_scan_top1_scalar(const kont_emmu_arena_t *a,
                                         const uint8_t query_sig[16],
                                         uint32_t req_weaver_domain,
                                         uint32_t max_hamming,
                                         kont_emmu_ghost_hit_t *out_hit);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_STRAT_H */
