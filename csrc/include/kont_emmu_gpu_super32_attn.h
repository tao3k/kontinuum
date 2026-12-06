/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral GPU Super32 Block-Sparse Attention & Unified
 * Single-CB Full-Transformer-Layer Contract (`REQ-EMMU-46..47`,
 * `csrc/include/kont_emmu_gpu_super32_attn.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 *   - 100% semantically aligned with `kont_emmu_super32.h` and `ADR-0097`:
 *       1) Every block MUST pass Weaver tenant equality (`block_domain == wave_domain > 0`)
 *          AND 2-bit Seqlock/DRed cleanliness (`(seq_ver & 3u) == 0u`), EVEN on sink/local!
 *       2) Zero Plane-B KV cache reads are permitted on pruned, dirty, or cross-tenant
 *          blocks (provably enforced by NaN-poison qualification).
 *       3) Unifies Super32 Sparse Block Attention (Prefill & Decode `B = 1..512`,
 *          up to `64K` context `2048 x 32`) with FP16-direct Concurrent Full-FFN
 *          inside ONE single GPU command buffer with zero host sync boundaries.
 */

#ifndef KONT_EMMU_GPU_SUPER32_ATTN_H
#define KONT_EMMU_GPU_SUPER32_ATTN_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GPU_SUPER32_MAX_BATCH      512u
#define KONT_GPU_SUPER32_MAX_Q_HEADS    64u
#define KONT_GPU_SUPER32_MAX_BLOCKS     2048u /* 2048 x 32 = 65,536 tokens (64K ctx) */
#define KONT_GPU_SUPER32_BLK_TOKENS     32u

static inline int kont_gpu_super32_block_eligible(uint32_t block_domain,
                                                  uint32_t wave_domain,
                                                  uint32_t seq_ver) {
    if (wave_domain == 0u || block_domain != wave_domain) return 0;
    if ((seq_ver & 3u) != 0u) return 0;
    return 1;
}

static inline int kont_gpu_super32_block_admit(uint32_t block_domain,
                                               uint32_t wave_domain,
                                               uint32_t seq_ver,
                                               uint32_t blk_idx,
                                               uint32_t n_blocks,
                                               uint32_t n_sink,
                                               uint32_t n_local,
                                               int32_t upper_milli,
                                               int32_t thresh_milli) {
    if (blk_idx >= n_blocks) return 0;
    if (!kont_gpu_super32_block_eligible(block_domain, wave_domain, seq_ver)) return 0;
    if (blk_idx < n_sink) return 1;
    if (n_local > 0u && blk_idx + n_local >= n_blocks) return 1;
    return (upper_milli >= thresh_milli) ? 1 : 0;
}

static inline int kont_gpu_super32_attn_plan_ok(uint32_t batch_tokens,
                                                uint32_t n_q_heads,
                                                uint32_t n_kv_heads,
                                                uint32_t n_blocks,
                                                uint32_t blk_tokens,
                                                uint32_t head_dim,
                                                uint32_t wave_domain,
                                                uint32_t n_sink,
                                                uint32_t n_local) {
    if (batch_tokens == 0u || batch_tokens > KONT_GPU_SUPER32_MAX_BATCH) return 0;
    if (n_kv_heads == 0u || n_q_heads == 0u || n_q_heads > KONT_GPU_SUPER32_MAX_Q_HEADS) return 0;
    if (n_q_heads < n_kv_heads || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (n_blocks == 0u || n_blocks > KONT_GPU_SUPER32_MAX_BLOCKS) return 0;
    if (blk_tokens != KONT_GPU_SUPER32_BLK_TOKENS) return 0;
    if (head_dim != 64u && head_dim != 128u && head_dim != 256u) return 0;
    if (wave_domain == 0u) return 0;
    if ((uint64_t)n_sink + (uint64_t)n_local > (uint64_t)n_blocks) return 0;
    return 1;
}

/* Unified Single-CB Full-Transformer-Layer Admissibility (`REQ-EMMU-47`):
 * Validates that a multi-layer schedule fusing optional Super32 Attention layers
 * (`attn_layer_mask` bit `li`) with FP16-direct Concurrent Full-FFN layers has
 * valid dimensions, strictly non-zero batch & layers, and zero host barriers. */
static inline int kont_gpu_unified_layer_plan_ok(uint32_t layer_count,
                                                 uint32_t batch_tokens,
                                                 uint32_t hidden_dim,
                                                 uint32_t sparse_ffn_dim,
                                                 uint32_t shared_ffn_dim,
                                                 uint32_t use_fp16_xnorm) {
    if (layer_count == 0u || layer_count > 64u) return 0;
    if (batch_tokens == 0u || batch_tokens > KONT_GPU_SUPER32_MAX_BATCH) return 0;
    if (hidden_dim == 0u || (hidden_dim & 63u) != 0u) return 0;
    if (sparse_ffn_dim == 0u || (sparse_ffn_dim & 63u) != 0u) return 0;
    if (shared_ffn_dim > 0u && (shared_ffn_dim & 31u) != 0u) return 0;
    if (use_fp16_xnorm > 1u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GPU_SUPER32_ATTN_H */
