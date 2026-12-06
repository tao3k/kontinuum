/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Open-Strata Metal 3 GPU Expert Virtual Page Table (`REQ-EMMU-28..29`).
 *
 * Pure C11 Plane-3 Actuator Header:
 *   - ZERO Scheme/Gambit runtime headers or callbacks.
 *   - ZERO env-var overrides or hardcoded model names.
 *   - ZERO closed-cardinality stratum limits (open composable `cap_strata >= 1`).
 *   - Single-source inline safety predicates shared identically with CBMC harness.
 */

#ifndef KONT_EMMU_GPU_VPT_H
#define KONT_EMMU_GPU_VPT_H

#include <stddef.h>
#include <stdint.h>
#include "kont_residency_contract.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GPU_VPT_PTE_VALID_BIT        (1u << 24)
#define KONT_GPU_VPT_PER_TENSOR_STRATA_BIT (1u << 25)
#define KONT_GPU_VPT_MAX_STRATA           64u
#define KONT_GPU_VPT_MIN_BANKS            2u
#define KONT_GPU_VPT_MAX_BANKS            4u

/* Open per-tensor on-chip GPU quantization dtype codes (`REQ-EMMU-30`, `REQ-EMMU-32`):
 *   0 = Q4_0      ( 18 B /  32 weights: 2B fp16 scale + 16B nibbles)
 *   1 = Q2_0_EMMU ( 10 B /  32 weights: 2B fp16 L2-opt scale + 8B 2-bit symbols)
 *   2 = IQ4_XS    (136 B / 256 weights: GGML non-linear 4-bit super-block)
 *   3 = Q4_K      (144 B / 256 weights: GGML K-quant 4-bit super-block)
 *   4 = Q8_0      ( 34 B /  32 weights: GGML 8-bit shared-expert/dense block) */
#define KONT_GPU_VPT_DTYPE_Q4_0           0u
#define KONT_GPU_VPT_DTYPE_Q2_EMMU        1u
#define KONT_GPU_VPT_DTYPE_IQ4_XS         2u
#define KONT_GPU_VPT_DTYPE_Q4_K           3u
#define KONT_GPU_VPT_DTYPE_Q8_0           4u
#define KONT_GPU_VPT_PACK_DTYPES(g, u, d) \
    (((uint32_t)(g) & 0xFFu) | (((uint32_t)(u) & 0xFFu) << 8) | (((uint32_t)(d) & 0xFFu) << 16))
#define KONT_GPU_VPT_GATE_DTYPE(flags) ((uint32_t)(flags) & 0xFFu)
#define KONT_GPU_VPT_UP_DTYPE(flags)   (((uint32_t)(flags) >> 8) & 0xFFu)
#define KONT_GPU_VPT_DOWN_DTYPE(flags) (((uint32_t)(flags) >> 16) & 0xFFu)

/* Cache-line aligned 64-byte GPU Expert Virtual Page Table Entry.
 * Exact binary layout matches Metal 3 MSL `struct kont_gpu_expert_pte_t`. */
typedef struct __attribute__((aligned(64))) {
    uint64_t gate_gpu_va;
    uint64_t up_gpu_va;
    uint64_t down_gpu_va;
    uint32_t gate_bytes;
    uint32_t up_bytes;
    uint32_t down_bytes;
    uint32_t stratum_id;       /* gate stratum (and default for up/down unless PER_TENSOR_STRATA_BIT) */
    uint32_t dtype_flags;
    uint32_t generation;
    uint32_t up_stratum_id;    /* independent up stratum when PER_TENSOR_STRATA_BIT set */
    uint32_t down_stratum_id;  /* independent down stratum when PER_TENSOR_STRATA_BIT set */
    uint32_t _pad[2];
} kont_gpu_expert_pte_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_gpu_expert_pte_t) == 64u, "kont_gpu_expert_pte_t must be 64 bytes");
#endif

typedef struct {
    uint64_t base_gpu_va;
    uint64_t byte_len;
    uint64_t retire_epoch;
    void    *host_base_ptr;
    void    *metal_buf_opaque;
    uint32_t active;
    uint32_t refcount;
    uint32_t stratum_kind;
    uint32_t flags;
} kont_gpu_stratum_desc_t;

typedef struct {
    uint64_t total_pte_updates;
    uint64_t total_bank_flips;
    uint64_t total_stratum_registrations;
    uint64_t total_stratum_retirements;
    uint64_t rejected_bounds_errors;
    uint64_t rejected_qsbr_busy;
    uint32_t active_bank;
    uint32_t active_strata_count;
    uint32_t n_layers;
    uint32_t n_experts;
} kont_gpu_vpt_stats_t;

typedef struct kont_emmu_gpu_vpt kont_emmu_gpu_vpt_t;

/* -------------------------------------------------------------------------
 * Single-Source Formal Safety Predicates (Production C11 == CBMC Harness)
 * ------------------------------------------------------------------------- */

/* Verify `[slice_va, slice_va + slice_bytes)` lies strictly inside an active
 * stratum span `[base_va, base_va + byte_len)` with zero 64-bit overflow. */
static inline int kont_gpu_vpt_span_contains(uint64_t base_va,
                                             uint64_t byte_len,
                                             uint32_t active,
                                             uint64_t slice_va,
                                             uint32_t slice_bytes) {
    if (active == 0u || byte_len == 0u || slice_bytes == 0u) return 0;
    if (base_va > UINT64_MAX - byte_len) return 0;
    if (slice_va < base_va) return 0;
    uint64_t sb = (uint64_t)slice_bytes;
    if (slice_va > UINT64_MAX - sb) return 0;
    uint64_t stratum_end = base_va + byte_len;
    uint64_t slice_end = slice_va + sb;
    return (slice_end <= stratum_end) ? 1 : 0;
}

/* Resolve independent `(gate, up, down)` stratum IDs for a PTE (backward-compatible
 * with single-stratum PTEs when `KONT_GPU_VPT_PER_TENSOR_STRATA_BIT` is unset). */
static inline void kont_gpu_vpt_pte_strata(const kont_gpu_expert_pte_t *pte,
                                           uint32_t *out_g,
                                           uint32_t *out_u,
                                           uint32_t *out_d) {
    uint32_t g = pte->stratum_id;
    if ((pte->dtype_flags & KONT_GPU_VPT_PER_TENSOR_STRATA_BIT) != 0u) {
        *out_g = g;
        *out_u = pte->up_stratum_id;
        *out_d = pte->down_stratum_id;
    } else {
        *out_g = g;
        *out_u = g;
        *out_d = g;
    }
}

/* Verify all three tensors `(gate, up, down)` of a candidate PTE reside inside
 * their respective active open strata. */
static inline int kont_gpu_vpt_pte_valid(const kont_gpu_expert_pte_t *pte,
                                         const kont_gpu_stratum_desc_t *strata,
                                         uint32_t cap_strata) {
    if (!pte || !strata || cap_strata == 0u) return 0;
    uint32_t g_sid = 0u, u_sid = 0u, d_sid = 0u;
    kont_gpu_vpt_pte_strata(pte, &g_sid, &u_sid, &d_sid);
    if (g_sid >= cap_strata || u_sid >= cap_strata || d_sid >= cap_strata) return 0;
    const kont_gpu_stratum_desc_t *sg = &strata[g_sid];
    const kont_gpu_stratum_desc_t *su = &strata[u_sid];
    const kont_gpu_stratum_desc_t *sd = &strata[d_sid];
    if (!kont_gpu_vpt_span_contains(sg->base_gpu_va, sg->byte_len, sg->active,
                                    pte->gate_gpu_va, pte->gate_bytes)) return 0;
    if (!kont_gpu_vpt_span_contains(su->base_gpu_va, su->byte_len, su->active,
                                    pte->up_gpu_va, pte->up_bytes)) return 0;
    if (!kont_gpu_vpt_span_contains(sd->base_gpu_va, sd->byte_len, sd->active,
                                    pte->down_gpu_va, pte->down_bytes)) return 0;
    return 1;
}

/* Verify staging bank mutation does NOT touch the active bank and respects
 * the GPU QSBR completion epoch for the target staging bank. */
static inline int kont_gpu_vpt_bank_mutable(uint32_t active_bank,
                                            uint32_t staging_bank,
                                            uint32_t bank_count,
                                            uint64_t staging_in_flight_epoch,
                                            uint64_t gpu_safe_epoch) {
    if (bank_count < KONT_GPU_VPT_MIN_BANKS || bank_count > KONT_GPU_VPT_MAX_BANKS) return 0;
    if (active_bank >= bank_count || staging_bank >= bank_count) return 0;
    if (staging_bank == active_bank) return 0;
    if (staging_in_flight_epoch > gpu_safe_epoch) return 0;
    return 1;
}

/* Verify a stratum can be safely retired: zero live references across ALL VPT
 * banks AND retire_epoch <= gpu_safe_epoch. */
static inline int kont_gpu_vpt_stratum_retirable(uint32_t total_bank_refs,
                                                 uint64_t retire_epoch,
                                                 uint64_t gpu_safe_epoch) {
    return (total_bank_refs == 0u && retire_epoch <= gpu_safe_epoch) ? 1 : 0;
}

/* Overflow-safe `(layer, expert)` flat PTE index. */
static inline int kont_gpu_vpt_index(uint32_t layer,
                                     uint32_t expert,
                                     uint32_t n_layers,
                                     uint32_t n_experts,
                                     uint64_t *out_idx) {
    if (!out_idx || layer >= n_layers || expert >= n_experts) return 0;
    *out_idx = (uint64_t)layer * (uint64_t)n_experts + (uint64_t)expert;
    return 1;
}

/* Open per-dtype weights-per-block (`32` for Q4_0/Q2_0_EMMU/Q8_0, `256` for IQ4_XS/Q4_K). */
static inline uint32_t kont_gpu_vpt_dtype_group_weights(uint32_t dtype_code) {
    if (dtype_code == KONT_GPU_VPT_DTYPE_Q4_0 ||
        dtype_code == KONT_GPU_VPT_DTYPE_Q2_EMMU ||
        dtype_code == KONT_GPU_VPT_DTYPE_Q8_0) return 32u;
    if (dtype_code == KONT_GPU_VPT_DTYPE_IQ4_XS || dtype_code == KONT_GPU_VPT_DTYPE_Q4_K) return 256u;
    return 0u;
}

/* Open per-dtype block byte length; 0 => unsupported/rejected. */
static inline uint32_t kont_gpu_vpt_dtype_block_bytes(uint32_t dtype_code) {
    if (dtype_code == KONT_GPU_VPT_DTYPE_Q4_0)    return 18u;
    if (dtype_code == KONT_GPU_VPT_DTYPE_Q2_EMMU) return 10u;
    if (dtype_code == KONT_GPU_VPT_DTYPE_IQ4_XS)  return 136u;
    if (dtype_code == KONT_GPU_VPT_DTYPE_Q4_K)    return 144u;
    if (dtype_code == KONT_GPU_VPT_DTYPE_Q8_0)    return 34u;
    return 0u;
}

/* Overflow-safe expected tensor byte length for `[rows, cols]` at `dtype_code`. */
static inline int kont_gpu_vpt_dtype_tensor_bytes(uint32_t rows,
                                                  uint32_t cols,
                                                  uint32_t dtype_code,
                                                  uint64_t *out_bytes) {
    if (!out_bytes || rows == 0u || cols == 0u) return 0;
    uint32_t grp = kont_gpu_vpt_dtype_group_weights(dtype_code);
    uint32_t blk = kont_gpu_vpt_dtype_block_bytes(dtype_code);
    if (grp == 0u || blk == 0u || (cols & (grp - 1u)) != 0u) return 0;
    uint32_t shift = (grp == 256u) ? 8u : 5u;
    uint64_t n_blocks = (uint64_t)rows * (uint64_t)(cols >> shift);
    uint64_t max_blocks = (blk == 144u) ? (UINT64_MAX / 144ULL)
                        : (blk == 136u) ? (UINT64_MAX / 136ULL)
                        : (blk == 34u)  ? (UINT64_MAX / 34ULL)
                        : (blk == 18u)  ? (UINT64_MAX / 18ULL)
                                        : (UINT64_MAX / 10ULL);
    if (n_blocks > max_blocks) return 0;
    *out_bytes = n_blocks * (uint64_t)blk;
    return 1;
}

/* Verify that a PTE's declared `(gate, up, down)` byte lengths cover the exact
 * on-chip dtype strides for `(hidden_dim, ffn_dim)` without truncation. */
static inline int kont_gpu_vpt_pte_dtype_covers(const kont_gpu_expert_pte_t *pte,
                                                uint32_t hidden_dim,
                                                uint32_t ffn_dim) {
    if (!pte) return 0;
    uint64_t need_g = 0ULL, need_u = 0ULL, need_d = 0ULL;
    if (!kont_gpu_vpt_dtype_tensor_bytes(ffn_dim, hidden_dim,
                                         KONT_GPU_VPT_GATE_DTYPE(pte->dtype_flags), &need_g)) return 0;
    if (!kont_gpu_vpt_dtype_tensor_bytes(ffn_dim, hidden_dim,
                                         KONT_GPU_VPT_UP_DTYPE(pte->dtype_flags), &need_u)) return 0;
    if (!kont_gpu_vpt_dtype_tensor_bytes(hidden_dim, ffn_dim,
                                         KONT_GPU_VPT_DOWN_DTYPE(pte->dtype_flags), &need_d)) return 0;
    if ((uint64_t)pte->gate_bytes < need_g) return 0;
    if ((uint64_t)pte->up_bytes   < need_u) return 0;
    if ((uint64_t)pte->down_bytes < need_d) return 0;
    return 1;
}

/* Platform-neutral GPU-resident lock-free wave coalescer & indirect dispatch
 * capacity contract (`REQ-EMMU-37`): proves that for ANY adversarial router
 * output `(B * K)` over `n_experts` experts split into chunks of `<= max_group_toks`,
 * the emitted group count `sum_e ceil(c_e / max_group_toks)` NEVER overflows
 * `max_groups`, and total routed pairs NEVER overflow `max_pairs`. */
static inline int kont_gpu_vpt_indirect_plan_ok(uint32_t n_experts,
                                                uint32_t batch_tokens,
                                                uint32_t top_k,
                                                uint32_t max_group_toks,
                                                uint32_t max_groups,
                                                uint32_t max_pairs,
                                                uint32_t *out_worst_groups) {
    if (n_experts == 0u || batch_tokens == 0u || top_k == 0u || max_group_toks == 0u) return 0;
    if (max_groups == 0u || max_pairs == 0u) return 0;
    if (n_experts > max_groups) return 0;
    /* Require power-of-2 group capacity (8/16/32/64) for branchless GPU shift division. */
    if ((max_group_toks & (max_group_toks - 1u)) != 0u) return 0;
    uint64_t pairs = (uint64_t)batch_tokens * (uint64_t)top_k;
    if (pairs == 0ULL || pairs > (uint64_t)max_pairs) return 0;
    uint64_t min_ep = ((uint64_t)n_experts < pairs) ? (uint64_t)n_experts : pairs;
    uint64_t extra = pairs / (uint64_t)max_group_toks;
    uint64_t worst = min_ep + extra;
    if (worst > (uint64_t)max_groups) return 0;
    if (out_worst_groups) *out_worst_groups = (uint32_t)worst;
    return 1;
}

/* Platform-neutral Full-FFN fused block admissibility contract (`REQ-EMMU-42`):
 * Validates RMSNorm + Fused Router-TopK-Softmax + Zero-Copy Shared Expert +
 * Sparse MoE + Residual Add dimensions and shared-expert dtype before encoding. */
static inline int kont_gpu_vpt_full_ffn_plan_ok(uint32_t batch_tokens,
                                                uint32_t n_experts,
                                                uint32_t top_k,
                                                uint32_t hidden_dim,
                                                uint32_t sparse_ffn_dim,
                                                uint32_t shared_ffn_dim,
                                                uint32_t shared_dtype_code) {
    if (batch_tokens == 0u || n_experts == 0u || top_k == 0u || top_k > n_experts) return 0;
    if (n_experts > 512u || top_k > 16u) return 0;
    if (hidden_dim == 0u || (hidden_dim & 63u) != 0u) return 0;
    if (sparse_ffn_dim == 0u || (sparse_ffn_dim & 63u) != 0u) return 0;
    if (shared_ffn_dim > 0u) {
        if ((shared_ffn_dim & 31u) != 0u) return 0;
        if (kont_gpu_vpt_dtype_block_bytes(shared_dtype_code) == 0u) return 0;
    }
    return 1;
}

/* -------------------------------------------------------------------------
 * Plane-3 Actuator Lifecycle & Atomic Bank-Flip API
 * ------------------------------------------------------------------------- */

int kont_emmu_gpu_vpt_create(const kont_residency_cmd_t *cmd,
                             uint32_t n_layers,
                             uint32_t n_experts,
                             uint32_t cap_strata,
                             uint32_t bank_count,
                             uint64_t os_page_bytes,
                             kont_emmu_gpu_vpt_t **out_vpt);

void kont_emmu_gpu_vpt_destroy(kont_emmu_gpu_vpt_t *vpt);

int kont_emmu_gpu_vpt_register_stratum(kont_emmu_gpu_vpt_t *vpt,
                                       const kont_residency_cmd_t *cmd,
                                       uint32_t stratum_id,
                                       uint64_t base_gpu_va,
                                       uint64_t byte_len,
                                       void *host_base_ptr,
                                       void *metal_buf_opaque,
                                       uint32_t stratum_kind,
                                       uint32_t flags);

int kont_emmu_gpu_vpt_stage_pte(kont_emmu_gpu_vpt_t *vpt,
                                const kont_residency_cmd_t *cmd,
                                uint32_t layer,
                                uint32_t expert,
                                const kont_gpu_expert_pte_t *pte,
                                uint64_t gpu_safe_epoch);

int kont_emmu_gpu_vpt_publish_bank(kont_emmu_gpu_vpt_t *vpt,
                                   const kont_residency_cmd_t *cmd,
                                   uint64_t gpu_safe_epoch,
                                   uint32_t *out_active_bank);

int kont_emmu_gpu_vpt_mark_bank_in_flight(kont_emmu_gpu_vpt_t *vpt,
                                          uint32_t bank_idx,
                                          uint64_t gpu_dispatch_epoch);

int kont_emmu_gpu_vpt_retire_stratum(kont_emmu_gpu_vpt_t *vpt,
                                     const kont_residency_cmd_t *cmd,
                                     uint32_t stratum_id,
                                     uint64_t gpu_safe_epoch);

int kont_emmu_gpu_vpt_bank_backing(const kont_emmu_gpu_vpt_t *vpt,
                                   uint32_t bank_idx,
                                   void **out_base_ptr,
                                   size_t *out_aligned_bytes);

int kont_emmu_gpu_vpt_active_bank(const kont_emmu_gpu_vpt_t *vpt,
                                  uint32_t *out_bank_idx,
                                  const kont_gpu_expert_pte_t **out_ptes,
                                  size_t *out_aligned_bytes);

int kont_emmu_gpu_vpt_collect_active_strata(const kont_emmu_gpu_vpt_t *vpt,
                                            void **out_metal_bufs,
                                            uint32_t cap_out,
                                            uint32_t *out_count);

/* Demand-driven wave-scoped stratum residency filter: collects ONLY active
 * strata selected by `stratum_mask` so GPU encoders never declare unreferenced
 * multi-model strata against hardware working-set ceilings (`24.96 GiB`). */
int kont_emmu_gpu_vpt_collect_strata_for_mask(const kont_emmu_gpu_vpt_t *vpt,
                                              uint64_t stratum_mask,
                                              void **out_metal_bufs,
                                              uint32_t cap_out,
                                              uint32_t *out_count);

int kont_emmu_gpu_vpt_get_stats(const kont_emmu_gpu_vpt_t *vpt,
                                kont_gpu_vpt_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GPU_VPT_H */
