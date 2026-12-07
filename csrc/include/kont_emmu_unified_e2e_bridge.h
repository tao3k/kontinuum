/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract Header for ADR-0113:
 *   Unified End-to-End Whole-Layer Pipeline Fusion:
 *   0-ULP Merkle x 11-Lever Metal 3 MoE Ring x Causal Leaf-Tail Extraction x
 *   ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head x Surgical CEGAR Margin Gate
 *   (`csrc/include/kont_emmu_unified_e2e_bridge.h`, `policy_bits == 0`).
 *
 * Strictly zero policy bits in C, zero hardcoded model names or layer counts,
 * zero env-var reads, and shared verbatim with CBMC 6.11.0 harnesses.
 */
#ifndef KONT_EMMU_UNIFIED_E2E_BRIDGE_H
#define KONT_EMMU_UNIFIED_E2E_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>
#include "kont_simd_i8mm_lmhead.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_E2E_CAP_CAUSAL_LEAF_EXTRACT   (1u << 0)
#define KONT_E2E_CAP_SUBSPACE_Q6K_I8MM     (1u << 1)
#define KONT_E2E_CAP_CEGAR_CLEAN_FREEZE    (1u << 2)
#define KONT_E2E_CAP_ASYNC_HEAD_OVERLAP    (1u << 3)

#define KONT_E2E_MAX_REQS                  256u
#define KONT_E2E_MAX_LOGICAL               4096u
#define KONT_E2E_MAX_CANDS                 4096u
#define KONT_E2E_DIRTY_WORDS               8u   /* 256 bits */

/* 1. Exact Causal Leaf-Tail Admission & Cross-Tenant Isolation Gate:
 *    - Enforces `n_reqs in [1..256]`, `seq_len >= 1`, `n_reqs * seq_len <= 4096`,
 *      `tenant_domain > 0`, and EVERY `req_domains[r] == tenant_domain`. */
static inline int32_t kont_e2e_validate_leaf_tails(
    uint32_t n_reqs,
    uint32_t seq_len,
    uint32_t tenant_domain,
    const uint32_t *req_domains,
    uint32_t *out_b_logical)
{
    if (!req_domains || !out_b_logical) return 0;
    if (tenant_domain == 0u) return 0;
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS) return 0;
    if (seq_len == 0u || seq_len > KONT_E2E_MAX_LOGICAL) return 0;
    uint64_t bl64 = (uint64_t)n_reqs * (uint64_t)seq_len;
    if (bl64 == 0ULL || bl64 > (uint64_t)KONT_E2E_MAX_LOGICAL) return 0;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (req_domains[r] != tenant_domain) return 0;
    }
    *out_b_logical = (uint32_t)bl64;
    return 1;
}

/* Exact Causal Leaf-Tail Index Bijection: `tail(r) = (r + 1) * seq_len - 1`. */
static inline uint32_t kont_e2e_leaf_tail_index(uint32_t req_idx, uint32_t seq_len) {
    return (req_idx + 1u) * seq_len - 1u;
}

/* 2. Zero-Copy Causal Leaf-Tail Extractor (`B_logical -> n_reqs`, `seq_len`x exact cut):
 *    Extracts ONLY the final causal token hidden state per request (`0-ULP` memcpy). */
static inline int32_t kont_e2e_extract_causal_tails_f32(
    const float *y_logical,
    uint32_t n_reqs,
    uint32_t seq_len,
    uint32_t hidden_dim,
    uint32_t tenant_domain,
    const uint32_t *req_domains,
    float *out_tails)
{
    if (!y_logical || !out_tails || hidden_dim == 0u) return 0;
    uint32_t b_logical = 0u;
    if (!kont_e2e_validate_leaf_tails(n_reqs, seq_len, tenant_domain, req_domains, &b_logical)) {
        return 0;
    }
    const size_t row_bytes = (size_t)hidden_dim * sizeof(float);
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t tidx = kont_e2e_leaf_tail_index(r, seq_len);
        if (tidx >= b_logical) return 0;
        memcpy(out_tails + (size_t)r * (size_t)hidden_dim,
               y_logical + (size_t)tidx * (size_t)hidden_dim,
               row_bytes);
    }
    return 1;
}

/* 3. Active-Subspace Q6_K Sparse LM-Head Admission Contract:
 *    - Fail-closed on empty subspace (`cand_count == 0 -> 0` rows loaded!).
 *    - Strictly validates ascending unique `cand_ids[i] < vocab_size`,
 *      `hidden_dim >= 256 && (hidden_dim % 256) == 0`, and `1 <= k_top <= min(64, cand_count)`. */
static inline int32_t kont_e2e_subspace_plan_ok(
    uint32_t vocab_size,
    const uint32_t *cand_ids,
    uint32_t cand_count,
    uint32_t hidden_dim,
    uint32_t k_top,
    uint32_t *out_bw_cut_milli)
{
    if (vocab_size == 0u || hidden_dim < 256u || (hidden_dim & 255u) != 0u) return 0;
    if (cand_count == 0u || cand_count > KONT_E2E_MAX_CANDS || cand_count > vocab_size) return 0;
    if (!kont_vocab_sparse_rows_valid(cand_ids, cand_count, vocab_size)) return 0;
    if (k_top == 0u || k_top > KONT_VOCAB_TOPK_MAX || k_top > cand_count) return 0;
    if (out_bw_cut_milli) {
        uint64_t m = ((uint64_t)vocab_size * 1000ULL) / (uint64_t)cand_count;
        *out_bw_cut_milli = (m > 0xFFFFFFFFULL) ? 0xFFFFFFFFu : (uint32_t)m;
    }
    return 1;
}

/* 4. Closed-Loop Surgical CEGAR Margin Gate (`B_bad << n_reqs`):
 *    - In Audit-Exact mode (`audit_exact != 0`): marks ALL `n_reqs` dirty
 *      (`dirty_count == n_reqs`, `clean_count == 0`).
 *    - In Nominal mode: marks `r` dirty iff `margin_milli < margin_tau_milli`
 *      or non-finite score; guarantees `dirty_count + clean_count == n_reqs`. */
static inline int32_t kont_e2e_cegar_margin_gate(
    const float *top1_scores,
    const float *top2_scores,
    uint32_t n_reqs,
    uint32_t margin_tau_milli,
    uint32_t audit_exact,
    uint32_t *out_dirty_mask_8,
    uint32_t *out_dirty_count,
    uint32_t *out_clean_count)
{
    if (!top1_scores || !top2_scores || !out_dirty_mask_8 || !out_dirty_count || !out_clean_count) {
        return 0;
    }
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS) return 0;
    for (uint32_t w = 0u; w < KONT_E2E_DIRTY_WORDS; ++w) out_dirty_mask_8[w] = 0u;

    uint32_t dirty = 0u, clean = 0u;
    const float tau = (float)margin_tau_milli * 0.001f;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        int is_dirty = 0;
        if (audit_exact != 0u) {
            is_dirty = 1;
        } else {
            float s1 = top1_scores[r];
            float s2 = top2_scores[r];
            float diff = s1 - s2;
            if (!isfinite(s1) || !isfinite(s2) || !isfinite(diff) || diff < tau) {
                is_dirty = 1;
            }
        }
        if (is_dirty) {
            out_dirty_mask_8[r >> 5u] |= (1u << (r & 31u));
            dirty++;
        } else {
            clean++;
        }
    }
    *out_dirty_count = dirty;
    *out_clean_count = clean;
    return 1;
}

/* 5. Zero-Recompute Clean-Slot Freeze Merge:
 *    Copies `verified_*` ONLY for dirty bits in `dirty_mask_8`, keeping all clean
 *    slots bit-exact identical to `fast_*` (`0` recomputation on clean slots!). */
static inline int32_t kont_e2e_merge_clean_freeze(
    const uint32_t *fast_ids,
    const float *fast_scores,
    const uint32_t *verified_ids,
    const float *verified_scores,
    const uint32_t *dirty_mask_8,
    uint32_t n_reqs,
    uint32_t *out_ids,
    float *out_scores,
    uint32_t *out_upgraded_count)
{
    if (!fast_ids || !fast_scores || !verified_ids || !verified_scores ||
        !dirty_mask_8 || !out_ids || !out_scores || !out_upgraded_count) {
        return 0;
    }
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS) return 0;
    uint32_t up = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t is_d = (dirty_mask_8[r >> 5u] >> (r & 31u)) & 1u;
        if (is_d) {
            out_ids[r]    = verified_ids[r];
            out_scores[r] = verified_scores[r];
            up++;
        } else {
            out_ids[r]    = fast_ids[r];
            out_scores[r] = fast_scores[r];
        }
    }
    *out_upgraded_count = up;
    return 1;
}

/* 6. End-to-End Overlapped Amdahl Pipeline Roofline Bound (us):
 *    `T_e2e = max(stage0_us, gpu_moe_us, lmhead_us) + cegar_bad_us`. */
static inline uint64_t kont_e2e_amdahl_overlap_us(
    uint64_t stage0_us,
    uint64_t gpu_moe_us,
    uint64_t lmhead_us,
    uint64_t cegar_bad_us)
{
    uint64_t m = (stage0_us > gpu_moe_us) ? stage0_us : gpu_moe_us;
    if (lmhead_us > m) m = lmhead_us;
    return m + cegar_bad_us;
}

/* Exported C11 ABI (`csrc/core/substrate_unified_e2e_wave.c`) */
uint32_t kont_substrate_e2e_caps(void);

void *kont_substrate_e2e_head_open(uint32_t vocab_size,
                                   uint32_t hidden_dim,
                                   uint32_t max_reqs,
                                   uint32_t max_cands);

void kont_substrate_e2e_head_close(void *handle);

/* Run Causal Leaf-Tail Extraction + Fused RMSNorm->Q8_0 + Active-Subspace Q6_K
 * ARM64 I8MM SMMLA Sparse LM-Head + Canonical Top-K + CEGAR Margin Gate.
 * cfg_u32_7: [0]=n_reqs, [1]=seq_len, [2]=tenant_domain, [3]=cand_count,
 *            [4]=k_top, [5]=margin_tau_milli, [6]=audit_exact
 * out_f64_3: [0]=wall_ms, [1]=bw_cut_x, [2]=saved_dram_mib
 * out_u32_4: [0]=dirty_count, [1]=clean_count, [2]=nan_count, [3]=isa_mode */
int32_t kont_substrate_e2e_project_tails_sparse(
    void *handle,
    const float *y_logical,
    const uint32_t *req_domains,
    const uint32_t *cand_ids,
    const uint32_t *cfg_u32_7,
    float softcap,
    uint32_t *out_top1_ids,
    float *out_top1_scores,
    float *out_top2_scores,
    uint32_t *out_dirty_mask_8,
    double *out_f64_3,
    uint32_t *out_u32_4);

/* Full-vocab ARM64 I8MM SMMLA Streaming Q6_K LM-Head reference on `n_rows`
 * (either `n_reqs` leaf tails or full `B_logical` tokens) for honest Amdahl comparison.
 * out_f64_2: [0]=wall_ms, [1]=dram_read_mib */
int32_t kont_substrate_e2e_project_dense_ref(
    void *handle,
    const float *x_rows,
    uint32_t n_rows,
    uint32_t k_top,
    float softcap,
    uint32_t *out_top1_ids,
    float *out_top1_scores,
    double *out_f64_2);

int32_t kont_substrate_e2e_merge_cegar(
    const uint32_t *fast_ids,
    const float *fast_scores,
    const uint32_t *verified_ids,
    const float *verified_scores,
    const uint32_t *dirty_mask_8,
    uint32_t n_reqs,
    uint32_t *out_ids,
    float *out_scores,
    uint32_t *out_upgraded_count);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_UNIFIED_E2E_BRIDGE_H */
