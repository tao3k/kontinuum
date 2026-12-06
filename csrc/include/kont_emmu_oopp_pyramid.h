/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral OOPP Pyramidal Compaction, Loss-Gated ExFold,
 * Anchor-First / Head-Role Epistemic Attention & B<=512 Fused Coalescer Contract
 * (`REQ-EMMU-52..53`, `ADR-0097`, `csrc/include/kont_emmu_oopp_pyramid.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 */

#ifndef KONT_EMMU_OOPP_PYRAMID_H
#define KONT_EMMU_OOPP_PYRAMID_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_OOPP_MAX_LAYERS              64u
#define KONT_OOPP_MAX_BATCH               512u
#define KONT_OOPP_MIN_RETENTION_BPS       2500u
#define KONT_OOPP_MAX_RETENTION_BPS       10000u
#define KONT_OOPP_EXFOLD_MAX_EXPERTS      512u
#define KONT_OOPP_FUSED_B512_THREADS      256u

/* Compact 8-byte GPU L1-resident ExFold entry per expert (`OOPP-3`):
 * maps cold expert `s` -> hot resident target `target_expert` with FP16 scale
 * and calibrated `loss_bps` (0..10000). */
typedef struct {
    uint16_t target_expert;
    uint16_t loss_bps;
    uint16_t scale_fp16;
    uint16_t flags; /* bit 0 = is_hot_resident, bit 1 = has_fold_target */
} kont_oopp_exfold_entry_t;

/* OOPP-1 AST-Protected Pyramidal Layer Schedule Contract (`REQ-EMMU-52`):
 *   - Enforces monotonic non-increasing token budget across depth:
 *       batch_init == layer_tokens[0] >= layer_tokens[1] >= ... >= pinned_floor
 *   - Enforces ADR-0097 >= 25% minimum retention floor (`>= 2500 bps`).
 *   - Enforces GDN/non-prunable layer safety: whenever bit `l` of
 *     `pyramidal_prunable_mask` is 0, `layer_tokens[l] == layer_tokens[l - 1]`
 *     (no token drop right at a non-prunable recurrent layer boundary!). */
static inline int kont_oopp_pyramid_plan_ok(uint32_t layer_count,
                                            uint32_t batch_init,
                                            uint32_t sink_tokens,
                                            uint32_t local_tail_tokens,
                                            uint32_t spine_pinned_count,
                                            uint64_t pyramidal_prunable_mask,
                                            const uint32_t *layer_tokens) {
    if (!layer_tokens) return 0;
    if (layer_count == 0u || layer_count > KONT_OOPP_MAX_LAYERS) return 0;
    if (batch_init == 0u || batch_init > KONT_OOPP_MAX_BATCH) return 0;
    if (sink_tokens > batch_init || local_tail_tokens > batch_init) return 0;
    if (sink_tokens + local_tail_tokens > batch_init) return 0;
    if (spine_pinned_count > batch_init) return 0;
    uint32_t floor_pinned = sink_tokens + local_tail_tokens;
    if (spine_pinned_count > floor_pinned) floor_pinned = spine_pinned_count;
    if (layer_tokens[0] != batch_init) return 0;
    for (uint32_t l = 0u; l < layer_count; ++l) {
        uint32_t cur = layer_tokens[l];
        if (cur == 0u || cur > batch_init) return 0;
        if (cur < floor_pinned) return 0;
        if ((uint64_t)cur * 10000ULL < (uint64_t)batch_init * (uint64_t)KONT_OOPP_MIN_RETENTION_BPS) {
            return 0;
        }
        if (l > 0u) {
            uint32_t prev = layer_tokens[l - 1u];
            if (cur > prev) return 0;
            if (cur < prev && (((pyramidal_prunable_mask >> l) & 1ULL) == 0ULL)) {
                return 0;
            }
        }
    }
    return 1;
}

/* OOPP-1 Ascending Provenance & Sink/Tail Immunity Check (`REQ-EMMU-52`):
 * verifies compacted active token indices preserve causal order and pin all
 * sink & local-tail tokens unconditionally. */
static inline int kont_oopp_compact_indices_ok(uint32_t prev_n,
                                               uint32_t next_n,
                                               uint32_t sink_tokens,
                                               uint32_t local_tail_tokens,
                                               const uint32_t *kept_idx) {
    if (!kept_idx) return 0;
    if (prev_n == 0u || next_n == 0u || next_n > prev_n) return 0;
    if (sink_tokens + local_tail_tokens > next_n) return 0;
    for (uint32_t i = 0u; i < sink_tokens; ++i) {
        if (kept_idx[i] != i) return 0;
    }
    for (uint32_t j = 0u; j < local_tail_tokens; ++j) {
        if (kept_idx[next_n - local_tail_tokens + j] != (prev_n - local_tail_tokens + j)) return 0;
    }
    for (uint32_t k = 0u; k < next_n; ++k) {
        if (kept_idx[k] >= prev_n) return 0;
        if (k > 0u && kept_idx[k] <= kept_idx[k - 1u]) return 0;
    }
    return 1;
}

/* OOPP-3 GPU Loss-Gated ExFold Admission Predicate (`REQ-EMMU-52`, ADR-0097):
 *   - Protected Spine `N` tokens are NEVER folded (`is_protected != 0 => 0`).
 *   - `tau_fold_bps == 0` degenerates strictly to zero-fold Audit0ULP mode.
 *   - Source must be cold, target must be hot resident, `loss < tau_fold_bps`,
 *     and `target_fanin < max_fold_fanin` (prevents FP16 amplitude explosion). */
static inline int kont_oopp_exfold_admit(uint32_t is_protected,
                                         uint32_t src_is_hot,
                                         uint32_t dst_is_hot,
                                         uint32_t loss_bps,
                                         uint32_t tau_fold_bps,
                                         uint32_t target_fanin,
                                         uint32_t max_fold_fanin) {
    if (is_protected != 0u) return 0;
    if (tau_fold_bps == 0u) return 0;
    if (src_is_hot != 0u) return 0;
    if (dst_is_hot == 0u) return 0;
    if (loss_bps >= tau_fold_bps) return 0;
    if (max_fold_fanin == 0u || target_fanin >= max_fold_fanin) return 0;
    return 1;
}

/* ATTN-1 / ATTN-3 / ATTN-4 Epistemic Attention Plan Contract (`REQ-EMMU-53`):
 *   - `head_role_mask`: bit `qh == 1` => Retrieval Head (full Super32 pool),
 *     bit `qh == 0` => Local Induction Head (constant O(sink + local) ring!).
 *   - Valid `n_q_heads <= 64`, `retrieval_mask` has no bits >= `n_q_heads`,
 *     and `sink_blocks + local_blocks <= n_blocks` (or `n_blocks` clamps cleanly).
 *   - `anchor_first != 0` ensures sink + local anchors execute BEFORE bulk scan
 *     to raise `m_running` monotonically on beat 1. */
static inline int kont_epistemic_attn_head_role_ok(uint32_t n_q_heads,
                                                   uint32_t n_kv_heads,
                                                   uint32_t n_blocks,
                                                   uint32_t sink_blocks,
                                                   uint32_t local_blocks,
                                                   uint64_t retrieval_head_mask,
                                                   uint32_t anchor_first,
                                                   uint32_t emit_epistemic_mass) {
    if (n_q_heads == 0u || n_q_heads > 64u) return 0;
    if (n_kv_heads == 0u || n_kv_heads > n_q_heads || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (n_blocks == 0u || n_blocks > 2048u) return 0;
    if (sink_blocks > n_blocks || local_blocks > n_blocks) return 0;
    if (n_q_heads < 64u && (retrieval_head_mask >> n_q_heads) != 0ULL) return 0;
    if (anchor_first > 1u || emit_epistemic_mass > 1u) return 0;
    return 1;
}

/* Extended B <= 512 Single-TG Fused DynK-ExFold-Coalescer (`REQ-EMMU-53`):
 * 256 threads handle up to 512 tokens (2 tokens/thread) in ONE TG with 0
 * intermediate GPU pipeline barriers across all B in [1..512]! */
static inline int kont_gpu_fused_dynk_coalesce_b512_ok(uint32_t batch_tokens,
                                                       uint32_t n_experts,
                                                       uint32_t top_k,
                                                       uint32_t k_min,
                                                       uint32_t thresh_bps,
                                                       uint32_t tg_threads) {
    if (batch_tokens == 0u || batch_tokens > KONT_OOPP_MAX_BATCH) return 0;
    if (n_experts == 0u || n_experts > KONT_OOPP_EXFOLD_MAX_EXPERTS) return 0;
    if (top_k == 0u || top_k > 16u) return 0;
    if (k_min == 0u || k_min > top_k) return 0;
    if (thresh_bps < 5000u || thresh_bps > 10000u) return 0;
    if (tg_threads != KONT_OOPP_FUSED_B512_THREADS) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_OOPP_PYRAMID_H */
