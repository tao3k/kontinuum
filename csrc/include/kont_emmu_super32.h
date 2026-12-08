/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Columnar Super32
 * Exact Interval Upper-Bound Attention Pruner & Canonical 6-Field 3-Repo Frame
 * (`csrc/include/kont_emmu_super32.h`, REQ-EMMU-10 & REQ-EMMU-11):
 *   1. Columnar Super32 [K_min, K_max] slab with directed outward FP16 rounding
 *      guaranteeing zero false negatives: max_{k in B} <q, k> <= U(q, B).
 *   2. ARM64 NEON block pruner (0 Plane-B touches, unconditional sink & local
 *      window retention, Weaver tenant + 2-bit Seqlock/DRed filter guard).
 *   3. Canonical 6-field cross-repo frame contract shared across Kontinuum,
 *      Marlin Agent Core, and Weaver (`h_spine, h_dirty, role, def_use_spans,
 *      verified_work_us, weaver_domain_tag`).
 */

#ifndef KONTINUUM_EMMU_SUPER32_H
#define KONTINUUM_EMMU_SUPER32_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_FRAME_MAX_SPANS = 64u,
    KONT_EMMU_FRAME_MAX_ROLE  = 3u
};

/* Dedicated columnar slab for Super32 outward-rounded FP16 [K_min, K_max] boxes.
 * Strictly isolated from Plane A (64 B) and Plane B (64 B). */
typedef struct {
    uint32_t  capacity_blocks;
    uint32_t  head_dim;        /* e.g. 128 or 256 (multiple of 8) */
    uint16_t *k_min_fp16;      /* [capacity_blocks * head_dim], rounded toward -inf */
    uint16_t *k_max_fp16;      /* [capacity_blocks * head_dim], rounded toward +inf */
    uint32_t *block_domain;    /* Weaver domain tag per block */
    uint32_t *block_seq_ver;   /* 2-bit Seqlock/DRed filter (even & alive == 0) */
} kont_emmu_super32_slab_t;

typedef struct {
    uint32_t n_blocks_scanned;
    uint32_t n_eligible;
    uint32_t n_kept;
    uint32_t n_pruned;
    uint32_t n_sink_or_local_kept;
} kont_emmu_super32_prune_stats_t;

/* Canonical 6-field 3-repo interop frame (`REQ-EMMU-11`). */
typedef struct {
    uint32_t start_byte;
    uint32_t end_byte;
} kont_emmu_def_use_span_t;

typedef struct {
    uint8_t                  h_spine[32];
    uint8_t                  h_dirty[32];
    uint32_t                 role;              /* 0..3 (SPINE, SCOPE_HDR, SIBLING_BODY, FACT) */
    uint32_t                 weaver_domain_tag; /* > 0 */
    uint64_t                 verified_work_us;
    uint32_t                 n_spans;           /* <= KONT_EMMU_FRAME_MAX_SPANS */
    uint32_t                 flags;
    kont_emmu_def_use_span_t def_use_spans[KONT_EMMU_FRAME_MAX_SPANS];
} kont_emmu_frame_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline int kont_emmu_super32_block_eligible(uint32_t block_domain,
                                                   uint32_t req_domain,
                                                   uint32_t seq_ver) {
#ifdef MUTANT_S32_CROSS_TENANT
    (void)block_domain;
    return (req_domain != 0u && (seq_ver & 3u) == 0u) ? 1 : 0;
#elif defined(MUTANT_S32_DIRTY_DRED)
    (void)seq_ver;
    return (req_domain != 0u && block_domain == req_domain) ? 1 : 0;
#else
    return (req_domain != 0u && block_domain == req_domain && (seq_ver & 3u) == 0u) ? 1 : 0;
#endif
}

static inline int kont_emmu_super32_block_prunable(uint32_t block_idx,
                                                   uint32_t n_blocks,
                                                   uint32_t n_sink_blocks,
                                                   uint32_t n_local_blocks,
                                                   int32_t upper_milli,
                                                   int32_t thresh_milli) {
#ifdef MUTANT_S32_PRUNE_SINK
    (void)n_sink_blocks;
    return (block_idx + n_local_blocks < n_blocks && upper_milli < thresh_milli) ? 1 : 0;
#elif defined(MUTANT_S32_PRUNE_LOCAL)
    (void)n_local_blocks;
    return (block_idx >= n_sink_blocks && block_idx < n_blocks && upper_milli < thresh_milli) ? 1 : 0;
#elif defined(MUTANT_S32_PRUNE_HOT)
    (void)upper_milli; (void)thresh_milli;
    return (block_idx >= n_sink_blocks && block_idx + n_local_blocks < n_blocks) ? 1 : 0;
#else
    return (block_idx >= n_sink_blocks &&
            block_idx + n_local_blocks < n_blocks &&
            upper_milli < thresh_milli) ? 1 : 0;
#endif
}

static inline int kont_emmu_frame_validate(const kont_emmu_frame_t *f) {
    if (!f) return 0;
#ifndef MUTANT_FRAME_ZERO_TENANT
    if (f->weaver_domain_tag == 0u) return 0;
#endif
#ifndef MUTANT_FRAME_INVALID_ROLE
    if (f->role > KONT_EMMU_FRAME_MAX_ROLE) return 0;
#endif
    if (f->n_spans > KONT_EMMU_FRAME_MAX_SPANS) return 0;
#ifndef MUTANT_FRAME_UNORDERED_SPAN
    for (uint32_t i = 0u; i < f->n_spans; ++i) {
        if (f->def_use_spans[i].end_byte <= f->def_use_spans[i].start_byte) return 0;
        if (i > 0u && f->def_use_spans[i].start_byte < f->def_use_spans[i - 1u].end_byte) return 0;
    }
#endif
    return 1;
}

/* --- Runtime Columnar Super32 Slab & ARM64 NEON Attention Pruner --- */

kont_emmu_super32_slab_t *kont_emmu_super32_create(uint32_t capacity_blocks, uint32_t head_dim);
void kont_emmu_super32_free(kont_emmu_super32_slab_t *slab);

/* Builds outward-rounded FP16 [K_min, K_max] box for `n_tokens` key vectors (`[n_tokens, head_dim]`). */
int32_t kont_emmu_super32_build_block_neon(kont_emmu_super32_slab_t *slab,
                                           uint32_t block_idx,
                                           const float *keys_f32,
                                           uint32_t n_tokens,
                                           uint32_t weaver_domain_tag,
                                           uint32_t seq_ver);

/* ARM64 NEON vs Scalar exact interval upper-bound pruner over `[0, n_blocks)`.
 * Writes surviving block indices into `out_kept_indices` (cap `n_blocks`). */
int32_t kont_emmu_super32_prune_neon(const kont_emmu_super32_slab_t *slab,
                                     const float *query_f32,
                                     uint32_t n_blocks,
                                     uint32_t req_weaver_domain,
                                     uint32_t n_sink_blocks,
                                     uint32_t n_local_blocks,
                                     float threshold,
                                     uint32_t *out_kept_indices,
                                     kont_emmu_super32_prune_stats_t *out_stats);

int32_t kont_emmu_super32_prune_scalar(const kont_emmu_super32_slab_t *slab,
                                       const float *query_f32,
                                       uint32_t n_blocks,
                                       uint32_t req_weaver_domain,
                                       uint32_t n_sink_blocks,
                                       uint32_t n_local_blocks,
                                       float threshold,
                                       uint32_t *out_kept_indices,
                                       kont_emmu_super32_prune_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_SUPER32_H */
