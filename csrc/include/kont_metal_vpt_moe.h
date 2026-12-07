/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Metal 3 Single-Pass Multi-Strata GPU VPT MoE Actuator Header (`REQ-EMMU-29`).
 *
 * Pure C11/ObjC-compatible interface:
 *   - ZERO Scheme/Gambit runtime headers or callbacks.
 *   - ZERO env-var overrides or hardcoded model names.
 *   - Dispatches heterogeneous MoE experts spanning ANY `N >= 1` open strata
 *     via Metal 3 64-bit hardware `gpuAddress` PTE lookup in one command buffer.
 */

#ifndef KONT_METAL_VPT_MOE_H
#define KONT_METAL_VPT_MOE_H

#include <stddef.h>
#include <stdint.h>
#include "kont_emmu_gpu_vpt.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_METAL_VPT_ACT_SILU  = 0u,
    KONT_METAL_VPT_ACT_GEGLU = 1u
} kont_metal_vpt_act_t;

typedef struct kont_metal_vpt_moe_ctx kont_metal_vpt_moe_ctx_t;

/* Bind an existing `kont_emmu_gpu_vpt_t` to Apple Silicon Metal 3 hardware:
 * wraps every VPT bank zero-copy via `newBufferWithBytesNoCopy:` and compiles
 * the Metal 3 (`MTLLanguageVersion3_0`) single-pass VPT Q4_0 MoE kernels. */
int kont_metal_vpt_moe_create(void *mtl_device_opaque,
                              kont_emmu_gpu_vpt_t *vpt,
                              uint32_t bank_count,
                              kont_metal_vpt_moe_ctx_t **out_ctx);

void kont_metal_vpt_moe_destroy(kont_metal_vpt_moe_ctx_t *ctx);

/* Execute a single-pass multi-strata Q4_0 routed MoE wave on Metal 3 GPU:
 *   - `X_in`: `[B, H]` FP32 input activations (MTLBuffer opaque)
 *   - `expert_ids`: `[B * K]` uint32 routed expert ids (MTLBuffer opaque)
 *   - `expert_weights`: `[B * K]` FP32 router weights (MTLBuffer opaque)
 *   - `Y_out`: `[B, H]` FP32 output activations (MTLBuffer opaque)
 * All `N` active strata are declared resident via ONE `useResources:` call;
 * every `(b, k)` resolves its weights from `vpt_active_bank[layer * E + e]`
 * regardless of which physical stratum hosts that expert. */
int kont_metal_vpt_moe_dispatch_q4_0(kont_metal_vpt_moe_ctx_t *ctx,
                                     void *mtl_command_queue_opaque,
                                     uint32_t layer_idx,
                                     uint32_t batch_tokens,
                                     uint32_t top_k,
                                     uint32_t hidden_dim,
                                     uint32_t ffn_dim,
                                     uint32_t act_kind,
                                     void *buf_x_opaque,
                                     void *buf_expert_ids_opaque,
                                     void *buf_expert_weights_opaque,
                                     void *buf_mid_opaque,
                                     void *buf_y_opaque,
                                     uint64_t gpu_dispatch_epoch,
                                     double *out_gpu_ms);

/* Apple Silicon Metal 3 hardware `simdgroup_matrix<float, 8, 8>` AMX +
 * threadgroup-shared `X_tile` + direct on-chip mixed-precision (`Q4_0` +
 * `Q2_0_EMMU`) single-pass VPT MoE dispatch (`REQ-EMMU-30..31`).
 *
 * Reads `pte.dtype_flags` per expert on-chip:
 *   - `KONT_GPU_VPT_DTYPE_Q4_0`    (0): native 18 B / 32-weight Q4_0 decode
 *   - `KONT_GPU_VPT_DTYPE_Q2_EMMU` (1): direct 10 B / 32-weight Lloyd-Max Q2
 *     decode with ZERO CPU re-expansion copy and 1.80x lower DRAM traffic! */
int kont_metal_vpt_moe_dispatch_mixed_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                          void *mtl_command_queue_opaque,
                                          uint32_t layer_idx,
                                          uint32_t batch_tokens,
                                          uint32_t top_k,
                                          uint32_t hidden_dim,
                                          uint32_t ffn_dim,
                                          uint32_t act_kind,
                                          void *buf_x_opaque,
                                          void *buf_expert_ids_opaque,
                                          void *buf_expert_weights_opaque,
                                          void *buf_mid_opaque,
                                          void *buf_y_opaque,
                                          uint64_t gpu_dispatch_epoch,
                                          double *out_gpu_ms);

/* Zero-sync single-command-buffer multi-layer pipelined Apple Silicon Metal 3
 * AMX VPT MoE dispatch (`REQ-EMMU-32..33`):
 *   - Encodes `layer_count` consecutive layers (`[layer_start, layer_start + layer_count)`)
 *     into ONE single Metal command buffer with ONE demand-driven union `useResources:`
 *     residency mask and ZERO inter-layer CPU-GPU synchronization barriers.
 *   - Supports heterogeneous per-tensor strata (`gate`, `up`, `down` in independent
 *     windowed `MTLBuffer`s) and all open on-chip dtypes (`Q4_0`, `Q2_0_EMMU`,
 *     `IQ4_XS`, `Q4_K`).
 *   - `buf_ids_all_layers`: `[layer_count * B * K]` uint32 expert IDs
 *   - `buf_wts_all_layers`: `[layer_count * B * K]` FP32 router weights
 *   - Ping-pongs activations between `buf_x_ping` and `buf_y_pong`. */
int kont_metal_vpt_moe_dispatch_multilayer_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                               void *mtl_command_queue_opaque,
                                               uint32_t layer_start,
                                               uint32_t layer_count,
                                               uint32_t batch_tokens,
                                               uint32_t top_k,
                                               uint32_t hidden_dim,
                                               uint32_t ffn_dim,
                                               uint32_t act_kind,
                                               void *buf_x_ping_opaque,
                                               void *buf_y_pong_opaque,
                                               void *buf_ids_all_layers_opaque,
                                               void *buf_wts_all_layers_opaque,
                                               void *buf_mid_opaque,
                                               uint64_t gpu_dispatch_epoch,
                                               double *out_gpu_ms);

/* GPU-resident lock-free multi-layer wave coalescer + hardware Metal indirect
 * dispatch (`REQ-EMMU-36..37`):
 *   - Performs ZERO host CPU reads of `buf_ids_all_layers_opaque`!
 *   - Launches ONE GPU coalescer grid (`layer_count` threadgroups) to build
 *     per-layer expert histograms, prefix sums, sorted `(tok, bk)` tables, and
 *     hardware `MTLDispatchThreadgroupsIndirectArguments`, followed by
 *     `dispatchThreadgroupsWithIndirectBuffer:` across all `layer_count` layers
 *     inside ONE single Metal command buffer.
 *   - `strata_mask`: demand-driven residency bitmask (`0ULL` = all active strata
 *     registered in `vpt`).
 *   - `hint_gu_dtype` / `hint_dn_dtype`: `255u` for open dynamic multi-strata
 *     mixed-dtype waves, or `0..3` for compile-time specialized fast-path. */
int kont_metal_vpt_moe_dispatch_multilayer_gpu_indirect(kont_metal_vpt_moe_ctx_t *ctx,
                                                        void *mtl_command_queue_opaque,
                                                        uint32_t layer_start,
                                                        uint32_t layer_count,
                                                        uint32_t batch_tokens,
                                                        uint32_t top_k,
                                                        uint32_t hidden_dim,
                                                        uint32_t ffn_dim,
                                                        uint32_t act_kind,
                                                        uint64_t strata_mask,
                                                        uint32_t hint_gu_dtype,
                                                        uint32_t hint_dn_dtype,
                                                        void *buf_x_ping_opaque,
                                                        void *buf_y_pong_opaque,
                                                        void *buf_ids_all_layers_opaque,
                                                        void *buf_wts_all_layers_opaque,
                                                        void *buf_mid_opaque,
                                                        uint64_t gpu_dispatch_epoch,
                                                        double *out_gpu_ms);

/* 5-bucket heterogeneous per-group GPU-resident indirect dispatch + zero-staging
 * streaming SIMD GEMV (`M1..4`) fast path (`REQ-EMMU-38`):
 *   - Routes every expert group dynamically on GPU by its ACTUAL token count
 *     `c`: `[1..4]` -> streaming SIMD GEMV (`0` weight SRAM, `0` K-barriers),
 *     `[5..8]` -> `M8` AMX, `[9..16]` -> `M16` AMX, `[17..32]` -> `M32` AMX,
 *     `[33..64]` -> 256-thread `M64` 2D-Mesh AMX.
 *   - Eliminates both `B=1` single-stream AMX under-utilization AND high-entropy
 *     sparse-scatter `M64` zero-padding cliffs in one hardware-indirect CB! */
int kont_metal_vpt_moe_dispatch_multilayer_bucketed_indirect(kont_metal_vpt_moe_ctx_t *ctx,
                                                             void *mtl_command_queue_opaque,
                                                             uint32_t layer_start,
                                                             uint32_t layer_count,
                                                             uint32_t batch_tokens,
                                                             uint32_t top_k,
                                                             uint32_t hidden_dim,
                                                             uint32_t ffn_dim,
                                                             uint32_t act_kind,
                                                             uint64_t strata_mask,
                                                             uint32_t hint_gu_dtype,
                                                             uint32_t hint_dn_dtype,
                                                             void *buf_x_ping_opaque,
                                                             void *buf_y_pong_opaque,
                                                             void *buf_ids_all_layers_opaque,
                                                             void *buf_wts_all_layers_opaque,
                                                             void *buf_mid_opaque,
                                                             uint64_t gpu_dispatch_epoch,
                                                             double *out_gpu_ms);

/* Open N-slot async ring-buffered command queue & fused on-GPU Router-TopK-Softmax
 * autonomous MoE pipeline (`REQ-EMMU-41`):
 *   - Eliminates inter-wave `[cb waitUntilCompleted]` bubbles across `N in {2,4,8,16}`
 *     isolated async slots governed by `kont_emmu_async_ring.h`.
 *   - `kont_metal_vpt_moe_submit_routed_async` executes Router-TopK-Softmax +
 *     5-Bucket Coalescer + Heterogeneous SW8-BLK32/AMX MoE + Canonical Reduce
 *     entirely on GPU inside ONE non-blocking command buffer. */
typedef struct kont_metal_vpt_moe_async_ring kont_metal_vpt_moe_async_ring_t;

int kont_metal_vpt_moe_async_create(kont_metal_vpt_moe_ctx_t *ctx,
                                    uint32_t ring_depth,
                                    kont_metal_vpt_moe_async_ring_t **out_ring);

void kont_metal_vpt_moe_async_destroy(kont_metal_vpt_moe_async_ring_t *ring);

int kont_metal_vpt_moe_submit_bucketed_async(kont_metal_vpt_moe_async_ring_t *ring,
                                             void *mtl_command_queue_opaque,
                                             uint32_t layer_start,
                                             uint32_t layer_count,
                                             uint32_t batch_tokens,
                                             uint32_t top_k,
                                             uint32_t hidden_dim,
                                             uint32_t ffn_dim,
                                             uint32_t act_kind,
                                             uint64_t strata_mask,
                                             uint32_t hint_gu_dtype,
                                             uint32_t hint_dn_dtype,
                                             void *buf_x_ping_opaque,
                                             void *buf_y_pong_opaque,
                                             void *buf_ids_all_layers_opaque,
                                             void *buf_wts_all_layers_opaque,
                                             void *buf_mid_opaque,
                                             uint64_t gpu_dispatch_epoch,
                                             uint64_t *out_ticket_seq);

int kont_metal_vpt_moe_submit_routed_async(kont_metal_vpt_moe_async_ring_t *ring,
                                           void *mtl_command_queue_opaque,
                                           uint32_t layer_start,
                                           uint32_t layer_count,
                                           uint32_t batch_tokens,
                                           uint32_t top_k,
                                           uint32_t hidden_dim,
                                           uint32_t ffn_dim,
                                           uint32_t act_kind,
                                           uint64_t strata_mask,
                                           uint32_t hint_gu_dtype,
                                           uint32_t hint_dn_dtype,
                                           void *buf_w_router_all_opaque,
                                           void *buf_x_ping_opaque,
                                           void *buf_y_pong_opaque,
                                           void *buf_ids_all_layers_opaque,
                                           void *buf_wts_all_layers_opaque,
                                           void *buf_mid_opaque,
                                           uint64_t gpu_dispatch_epoch,
                                           uint64_t *out_ticket_seq);

int kont_metal_vpt_moe_wait_ticket(kont_metal_vpt_moe_async_ring_t *ring,
                                   uint64_t ticket_seq,
                                   double *out_gpu_ms);

/* Single-CB Multi-Layer Fused Full-FFN Block (`REQ-EMMU-42`):
 *   64-byte cacheline-aligned per-layer zero-copy 64-bit GPU-VA descriptor
 *   covering RMSNorm + real Router-TopK-Softmax + optional Q8_0/Q4_0 Shared
 *   Expert (with optional Sigmoid Gate) + 5-Bucket Sparse MoE + Fused Residual. */
typedef struct __attribute__((aligned(64))) {
    uint64_t norm_gpu_va;
    uint64_t router_gpu_va;
    uint64_t sh_gate_inp_gpu_va;
    uint64_t sh_gate_gpu_va;
    uint64_t sh_up_gpu_va;
    uint64_t sh_down_gpu_va;
    uint32_t shared_ffn_dim;
    uint32_t shared_dtype;
    float    rms_eps;
    uint32_t flags;
} kont_metal_full_ffn_layer_desc_t;

int kont_metal_vpt_moe_dispatch_full_ffn_multilayer(kont_metal_vpt_moe_ctx_t *ctx,
                                                    void *mtl_command_queue_opaque,
                                                    uint32_t layer_start,
                                                    uint32_t layer_count,
                                                    uint32_t batch_tokens,
                                                    uint32_t top_k,
                                                    uint32_t hidden_dim,
                                                    uint32_t sparse_ffn_dim,
                                                    uint32_t shared_ffn_dim,
                                                    uint32_t shared_dtype_code,
                                                    uint32_t act_kind,
                                                    uint32_t add_residual,
                                                    uint64_t strata_mask,
                                                    uint32_t hint_gu_dtype,
                                                    uint32_t hint_dn_dtype,
                                                    const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                    void *buf_x_ping_opaque,
                                                    void *buf_y_pong_opaque,
                                                    void *buf_ids_all_layers_opaque,
                                                    void *buf_wts_all_layers_opaque,
                                                    void *buf_mid_opaque,
                                                    uint64_t gpu_dispatch_epoch,
                                                    double *out_gpu_ms);

/* 6-Bucket WS128-2Bar Concurrent Sparse MoE (`REQ-EMMU-44`, `B = 1..256`):
 *   Routes `[65..128]` into Bucket 5 (`WS128-2Bar`: 15.36 KiB half-core SRAM,
 *   2 barriers/K32, `maxTTPG = 1024`) inside ONE `MTLDispatchTypeConcurrent` CB. */
int kont_metal_vpt_moe_dispatch_ws128_concurrent(kont_metal_vpt_moe_ctx_t *ctx,
                                                 void *mtl_command_queue_opaque,
                                                 uint32_t layer_start,
                                                 uint32_t layer_count,
                                                 uint32_t batch_tokens,
                                                 uint32_t top_k,
                                                 uint32_t hidden_dim,
                                                 uint32_t ffn_dim,
                                                 uint32_t act_kind,
                                                 uint64_t strata_mask,
                                                 uint32_t hint_gu_dtype,
                                                 uint32_t hint_dn_dtype,
                                                 void *buf_x_ping_opaque,
                                                 void *buf_y_pong_opaque,
                                                 void *buf_ids_all_layers_opaque,
                                                 void *buf_wts_all_layers_opaque,
                                                 void *buf_mid_opaque,
                                                 uint64_t gpu_dispatch_epoch,
                                                 double *out_gpu_ms);

/* Concurrent Full-FFN + 6-Bucket WS128-2Bar + Mass-Preserving Dynamic Top-K (`REQ-EMMU-44..45`):
 *   Overlaps Router || Shared Expert and all 6 Sparse Buckets concurrently via
 *   `MTLDispatchTypeConcurrent`, governed fail-closed by `kont_emmu_dynamic_topk.h`. */
int kont_metal_vpt_moe_dispatch_full_ffn_concurrent_dynk(kont_metal_vpt_moe_ctx_t *ctx,
                                                         void *mtl_command_queue_opaque,
                                                         uint32_t layer_start,
                                                         uint32_t layer_count,
                                                         uint32_t batch_tokens,
                                                         uint32_t top_k,
                                                         uint32_t k_min,
                                                         uint32_t mass_threshold_bps,
                                                         uint32_t hidden_dim,
                                                         uint32_t sparse_ffn_dim,
                                                         uint32_t shared_ffn_dim,
                                                         uint32_t shared_dtype_code,
                                                         uint32_t act_kind,
                                                         uint32_t add_residual,
                                                         uint64_t strata_mask,
                                                         uint32_t hint_gu_dtype,
                                                         uint32_t hint_dn_dtype,
                                                         const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                         void *buf_x_ping_opaque,
                                                         void *buf_y_pong_opaque,
                                                         void *buf_ids_all_layers_opaque,
                                                         void *buf_wts_all_layers_opaque,
                                                         void *buf_mid_opaque,
                                                         uint64_t gpu_dispatch_epoch,
                                                         double *out_gpu_ms);

/* GPU Super32 Block-Sparse Flash-Attention Descriptor (`REQ-EMMU-46`):
 *   Plane-A `[K_min, K_max]` outward-rounded FP16 interval bounds + Weaver
 *   domain + 2-bit Seqlock metadata -> Plane-B exact KV Flash-Attention. */
typedef struct {
    uint32_t batch_tokens;
    uint32_t n_q_heads;
    uint32_t n_kv_heads;
    uint32_t n_blocks;
    uint32_t head_dim;
    uint32_t wave_domain;
    uint32_t sink_blocks;
    uint32_t local_blocks;
    float    attn_scale;
    float    score_threshold;
    uint32_t causal_base_pos;
    uint32_t flags; /* bit0: causal, bit1: relative_margin, bit2: add_residual */
    void    *buf_q_opaque;
    void    *buf_k_min_opaque;
    void    *buf_k_max_opaque;
    void    *buf_meta_opaque;
    void    *buf_k_cache_opaque;
    void    *buf_v_cache_opaque;
    void    *buf_o_opaque;
} kont_metal_super32_attn_desc_t;

int kont_metal_vpt_dispatch_super32_attn(kont_metal_vpt_moe_ctx_t *ctx,
                                         void *mtl_command_queue_opaque,
                                         const kont_metal_super32_attn_desc_t *desc,
                                         double *out_gpu_ms);

/* Unified Single-CB Full-Transformer-Layer Dispatcher (`REQ-EMMU-46..47`):
 *   Executes GPU Super32 Sparse Flash-Attention (on `attn_layer_mask` layers) +
 *   FP16-direct RMSNorm + Concurrent (Router || WS128-2Bar Shared Expert) +
 *   Concurrent 6-Bucket WS128-2Bar Sparse MoE + Dynamic Top-K + Fused Residual
 *   across ALL `layer_count` layers in ONE single concurrent CB with ZERO host sync! */
int kont_metal_vpt_dispatch_unified_transformer_cb(kont_metal_vpt_moe_ctx_t *ctx,
                                                   void *mtl_command_queue_opaque,
                                                   uint32_t layer_start,
                                                   uint32_t layer_count,
                                                   uint64_t attn_layer_mask,
                                                   const kont_metal_super32_attn_desc_t *attn_desc,
                                                   uint32_t batch_tokens,
                                                   uint32_t top_k,
                                                   uint32_t k_min,
                                                   uint32_t mass_threshold_bps,
                                                   uint32_t hidden_dim,
                                                   uint32_t sparse_ffn_dim,
                                                   uint32_t shared_ffn_dim,
                                                   uint32_t shared_dtype_code,
                                                   uint32_t act_kind,
                                                   uint32_t add_residual,
                                                   uint64_t strata_mask,
                                                   uint32_t hint_gu_dtype,
                                                   uint32_t hint_dn_dtype,
                                                   const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                   void *buf_x_ping_opaque,
                                                   void *buf_y_pong_opaque,
                                                   void *buf_ids_all_layers_opaque,
                                                   void *buf_wts_all_layers_opaque,
                                                   void *buf_mid_opaque,
                                                   uint64_t gpu_dispatch_epoch,
                                                   double *out_gpu_ms);

/* GPU Chunked-WY Gated DeltaNet Descriptor (`ADR-0094`, `REQ-EMMU-48`):
 *   Single-pass FP32 AMX eval + optional prefix commit (`commit_len == 0` -> RO). */
typedef struct {
    uint32_t n_heads;
    uint32_t chunk_tokens;
    uint32_t commit_len;
    uint32_t d_k;
    uint32_t d_v;
    uint32_t flags; /* bit0: read_only_eval, bit1: add_residual */
    void    *buf_state_opaque;
    void    *buf_q_opaque;
    void    *buf_k_opaque;
    void    *buf_v_opaque;
    void    *buf_alpha_opaque;
    void    *buf_beta_opaque;
    void    *buf_o_opaque;
} kont_metal_gdn_wy_desc_t;

int kont_metal_vpt_dispatch_gdn_wy(kont_metal_vpt_moe_ctx_t *ctx,
                                   void *mtl_command_queue_opaque,
                                   const kont_metal_gdn_wy_desc_t *desc,
                                   double *out_gpu_ms);

/* Hybrid Single-CB Full-Transformer Dispatcher (`REQ-EMMU-48..49`):
 *   Disjoint per-layer Super32 Attention + GPU Chunked-WY GDN + Parallel Coalescer +
 *   Half-Core WS64-2Bar (`10,240 B` SRAM) + Concurrent `Shared || Sparse` Overlap! */
int kont_metal_vpt_dispatch_hybrid_transformer_cb(kont_metal_vpt_moe_ctx_t *ctx,
                                                  void *mtl_command_queue_opaque,
                                                  uint32_t layer_start,
                                                  uint32_t layer_count,
                                                  uint64_t attn_layer_mask,
                                                  const kont_metal_super32_attn_desc_t *attn_desc,
                                                  uint64_t gdn_layer_mask,
                                                  const kont_metal_gdn_wy_desc_t *gdn_desc,
                                                  uint32_t batch_tokens,
                                                  uint32_t top_k,
                                                  uint32_t k_min,
                                                  uint32_t mass_threshold_bps,
                                                  uint32_t hidden_dim,
                                                  uint32_t sparse_ffn_dim,
                                                  uint32_t shared_ffn_dim,
                                                  uint32_t shared_dtype_code,
                                                  uint32_t act_kind,
                                                  uint32_t add_residual,
                                                  uint64_t strata_mask,
                                                  uint32_t hint_gu_dtype,
                                                  uint32_t hint_dn_dtype,
                                                  const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                  void *buf_x_ping_opaque,
                                                  void *buf_y_pong_opaque,
                                                  void *buf_ids_all_layers_opaque,
                                                  void *buf_wts_all_layers_opaque,
                                                  void *buf_mid_opaque,
                                                  uint64_t gpu_dispatch_epoch,
                                                  double *out_gpu_ms);

/* OOPP-1/3 Pyramidal Prefill & GPU ExFold Descriptor (`ADR-0097`, `REQ-EMMU-52`):
 *   - `layer_tokens[l]`: monotonic per-layer active token counts (`>= 25%` floor,
 *     never drops on non-prunable GDN boundaries).
 *   - `protected_spine_bits[16]`: 512-bit Protected Spine `N` immunity bitset.
 *   - `exfold_table_all_layers`: optional `[layer_count * n_experts]` 8-byte entries
 *     (`tau_fold_bps == 0` -> strict zero-fold Audit0ULP mode). */
typedef struct {
    uint32_t sink_tokens;
    uint32_t local_tail_tokens;
    uint32_t spine_pinned_count;
    uint32_t tau_fold_bps;
    uint32_t max_fold_fanin;
    uint64_t pyramidal_prunable_mask;
    uint32_t protected_spine_bits[16];
    uint32_t layer_tokens[64];
    const void *exfold_table_all_layers;
} kont_metal_oopp_pyramid_desc_t;

int kont_metal_vpt_dispatch_oopp_epistemic_cb(kont_metal_vpt_moe_ctx_t *ctx,
                                              void *mtl_command_queue_opaque,
                                              uint32_t layer_start,
                                              uint32_t layer_count,
                                              uint64_t attn_layer_mask,
                                              const kont_metal_super32_attn_desc_t *attn_desc,
                                              uint64_t retrieval_head_mask,
                                              float theta_ulp,
                                              uint32_t epistemic_flags,
                                              uint64_t gdn_layer_mask,
                                              const kont_metal_gdn_wy_desc_t *gdn_desc,
                                              const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                              uint32_t batch_tokens,
                                              uint32_t top_k,
                                              uint32_t k_min,
                                              uint32_t mass_threshold_bps,
                                              uint32_t hidden_dim,
                                              uint32_t sparse_ffn_dim,
                                              uint32_t shared_ffn_dim,
                                              uint32_t shared_dtype_code,
                                              uint32_t act_kind,
                                              uint32_t add_residual,
                                              uint64_t strata_mask,
                                              uint32_t hint_gu_dtype,
                                              uint32_t hint_dn_dtype,
                                              const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                              void *buf_x_ping_opaque,
                                              void *buf_y_pong_opaque,
                                              void *buf_ids_all_layers_opaque,
                                              void *buf_wts_all_layers_opaque,
                                              void *buf_mid_opaque,
                                              uint64_t gpu_dispatch_epoch,
                                              double *out_gpu_ms);

/* ATTN-1 Conservative FWHT 1-Bit Sign-Sketch d=256 Descriptor (`REQ-EMMU-55`, `ADR-0097`) */
typedef struct {
    uint32_t batch_tokens;
    uint32_t n_q_heads;
    uint32_t n_kv_heads;
    uint32_t n_blocks;
    uint32_t wave_domain;
    uint32_t sink_blocks;
    uint32_t local_blocks;
    uint32_t flags;
    float    attn_scale;
    float    beta_sigma;
    float    theta_ulp;
    void    *buf_q_opaque;
    void    *buf_q_bits_opaque;
    void    *buf_k_bits_opaque;
    void    *buf_k_norms_opaque;
    void    *buf_meta_opaque;
    void    *buf_k_cache_opaque;
    void    *buf_v_cache_opaque;
    void    *buf_o_opaque;
} kont_metal_fwht_1bit_attn_desc_t;

int kont_metal_vpt_dispatch_fwht_1bit_attn(kont_metal_vpt_moe_ctx_t *ctx,
                                           void *mtl_command_queue_opaque,
                                           const kont_metal_fwht_1bit_attn_desc_t *desc,
                                           uint32_t *out_skipped_blocks,
                                           double *out_gpu_ms);

/* EXEC-5 Grammar-Pruned Sparse LM-Head Projection (`REQ-EMMU-55`, `|V_valid| <= 2,048`) */
int kont_metal_vpt_dispatch_sparse_lm_head(kont_metal_vpt_moe_ctx_t *ctx,
                                           void *mtl_command_queue_opaque,
                                           uint32_t batch_tokens,
                                           uint32_t hidden_dim,
                                           uint32_t vocab_size,
                                           uint32_t n_valid,
                                           uint32_t dtype_code,
                                           void *buf_x_opaque,
                                           void *buf_w_vocab_opaque,
                                           void *buf_valid_ids_opaque,
                                           void *buf_logits_out_opaque,
                                           double *out_gpu_ms);

/* Non-Blocking Async B<=1024 Super-Wave OOPP Metal 3 Dispatcher & Await (`REQ-EMMU-58..59`) */
int kont_metal_vpt_dispatch_oopp_superwave_async(kont_metal_vpt_moe_ctx_t *ctx,
                                                 void *mtl_command_queue_opaque,
                                                 uint32_t layer_start,
                                                 uint32_t layer_count,
                                                 const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                                 uint32_t batch_tokens,
                                                 uint32_t top_k,
                                                 uint32_t k_min,
                                                 uint32_t mass_threshold_bps,
                                                 uint32_t hidden_dim,
                                                 uint32_t sparse_ffn_dim,
                                                 uint32_t shared_ffn_dim,
                                                 uint32_t shared_dtype_code,
                                                 uint32_t act_kind,
                                                 uint32_t add_residual,
                                                 uint64_t strata_mask,
                                                 uint32_t hint_gu_dtype,
                                                 uint32_t hint_dn_dtype,
                                                 const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                 void *buf_x_ping_opaque,
                                                 void *buf_y_pong_opaque,
                                                 void *buf_ids_all_layers_opaque,
                                                 void *buf_wts_all_layers_opaque,
                                                 void *buf_mid_opaque,
                                                 uint64_t gpu_dispatch_epoch,
                                                 void **out_mtl_cb_opaque);

int kont_metal_vpt_await_cb(void *mtl_cb_opaque, double *out_gpu_ms);

/* Semantic Epistemic Shared-Only Bypass (`K_eff = 0`) & Wave-Local Hot-Set
 * ExFold-2 Cold-Tail Consolidation Descriptor (`REQ-EMMU-62..63`). */
typedef struct {
    uint32_t     bypass_tau_bps;
    uint32_t     k_min_protected;
    uint32_t     cold_tail_max;
    uint32_t     min_hot_tokens;
    const float *token_epistemic_scores;
    uint32_t     score_count;
} kont_metal_epistemic_bypass_desc_t;

int kont_metal_vpt_dispatch_epistemic_superwave_async(kont_metal_vpt_moe_ctx_t *ctx,
                                                      void *mtl_command_queue_opaque,
                                                      uint32_t layer_start,
                                                      uint32_t layer_count,
                                                      const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                                      const kont_metal_epistemic_bypass_desc_t *bypass_desc,
                                                      uint32_t batch_tokens,
                                                      uint32_t top_k,
                                                      uint32_t k_min,
                                                      uint32_t mass_threshold_bps,
                                                      uint32_t hidden_dim,
                                                      uint32_t sparse_ffn_dim,
                                                      uint32_t shared_ffn_dim,
                                                      uint32_t shared_dtype_code,
                                                      uint32_t act_kind,
                                                      uint32_t add_residual,
                                                      uint64_t strata_mask,
                                                      uint32_t hint_gu_dtype,
                                                      uint32_t hint_dn_dtype,
                                                      const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                                      void *buf_x_ping_opaque,
                                                      void *buf_y_pong_opaque,
                                                      void *buf_ids_all_layers_opaque,
                                                      void *buf_wts_all_layers_opaque,
                                                      void *buf_mid_opaque,
                                                      uint64_t gpu_dispatch_epoch,
                                                      void **out_mtl_cb_opaque);

/* Online Adaptive GPU ExFold Router-Centroid Self-Learning & Cross-Wave
 * Hot-Expert SLC Residency Pinning (`REQ-EMMU-64..65`, zero offline tables). */
typedef struct {
    uint32_t max_slc_pinned;
    uint64_t expert_bytes;
    uint64_t slc_budget_bytes;
    uint64_t slc_total_bytes;
    uint32_t min_cos_bps;
    uint32_t decay_bps;
    uint32_t min_ema_promote_q8;
    uint32_t refresh_centroid;
} kont_metal_online_exfold_slc_cfg_t;

int kont_metal_vpt_online_exfold_slc_update(kont_metal_vpt_moe_ctx_t *ctx,
                                            void *mtl_command_queue_opaque,
                                            uint32_t layer_start,
                                            uint32_t layer_count,
                                            uint32_t hidden_dim,
                                            uint32_t pairs_per_layer,
                                            const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                            void *buf_ids_all_layers_opaque,
                                            const kont_metal_online_exfold_slc_cfg_t *cfg,
                                            double *out_gpu_ms);

/* Layer-Stationary Weight-Amortized Mega-Wave Execution, Adaptive Multi-Tile
 * Weight-Pinned Bucket Promotion & Serpentine Cross-Wave SLC Hot-Boundary
 * Scheduling (`REQ-EMMU-66..67`, semantic parameterized descriptor). */
typedef struct {
    uint32_t        waves_fused;
    uint32_t        base_wave_tokens;
    uint32_t        group_cap;
    uint32_t        enable_serpentine_slc;
    uint32_t        enable_ws_shuf;
    uint32_t        max_workspace_mib;
    uint32_t        min_live_headroom_mib;
    const uint32_t *ext_spine_bits;
    uint32_t        ext_spine_bit_count;
    uint32_t        ring_banks;
    uint32_t        enable_decoupled_shared_dag;
    uint32_t        enable_parallel_coalesce_zerospill;
    uint32_t        enable_compact_act_pipe;
    uint32_t        conv_skip_tau_bps;
    uint32_t        conv_max_skip_streak;
    uint32_t        graded_k_ceil_bps;
    uint32_t        graded_k_floor;
    uint32_t        dn_block_energy_mass_bps;
    uint32_t        dn_min_active_blocks;
    uint32_t        enable_active_shared_compaction;
    uint32_t        enable_spine_pure_partition;
    uint32_t        sh_gate_skip_tau_bps;
    uint32_t        warmup_mass_bps;
    uint32_t        warmup_k_floor;
    uint32_t        enable_compact_bucket_blk_sparse;
    uint32_t        enable_conv_novelty_pyramid;
} kont_metal_megawave_dispatch_cfg_t;

int kont_metal_vpt_dispatch_megawave_slc_async(kont_metal_vpt_moe_ctx_t *ctx,
                                               void *mtl_command_queue_opaque,
                                               uint32_t layer_start,
                                               uint32_t layer_count,
                                               const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                               const kont_metal_epistemic_bypass_desc_t *bypass_desc,
                                               const kont_metal_megawave_dispatch_cfg_t *megawave_cfg,
                                               uint32_t batch_tokens,
                                               uint32_t top_k,
                                               uint32_t k_min,
                                               uint32_t mass_threshold_bps,
                                               uint32_t hidden_dim,
                                               uint32_t sparse_ffn_dim,
                                               uint32_t shared_ffn_dim,
                                               uint32_t shared_dtype_code,
                                               uint32_t act_kind,
                                               uint32_t add_residual,
                                               uint64_t strata_mask,
                                               uint32_t hint_gu_dtype,
                                               uint32_t hint_dn_dtype,
                                               const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                               void *buf_x_ping_opaque,
                                               void *buf_y_pong_opaque,
                                               void *buf_ids_all_layers_opaque,
                                               void *buf_wts_all_layers_opaque,
                                               void *buf_mid_opaque,
                                               uint64_t gpu_dispatch_epoch,
                                               void **out_mtl_cb_opaque);

/* On-GPU Live Cold-Tail Q4_K -> Q2_EMMU Requantizer (`REQ-EMMU-70`):
 * Converts `[n_rows, n_cols]` (`n_cols % 256 == 0`) from Q4_K (144 B/256w) into
 * compact symmetric 2-bit Q2_EMMU (10 B/32w) directly on GPU with 0 offline tools. */
int kont_metal_vpt_requant_q4k_to_q2_emmu(kont_metal_vpt_moe_ctx_t *ctx,
                                          void *mtl_command_queue_opaque,
                                          void *src_q4k_buf_opaque,
                                          size_t src_byte_offset,
                                          void *dst_q2_buf_opaque,
                                          size_t dst_byte_offset,
                                          uint32_t n_rows,
                                          uint32_t n_cols,
                                          double *out_gpu_ms);

/* Open N-Bank Disjoint Overlapped Pyramidal Mega-Wave Ring Executor (`REQ-EMMU-71`):
 * Overlaps `n_waves` consecutive Mega-Waves across `n_banks in [2..4]` disjoint
 * scratch & wave buffer banks (`dispatch(w)` before `await(w - n_banks + 1)`). */
typedef struct {
    void *buf_x_ping_opaque;
    void *buf_y_pong_opaque;
    void *buf_ids_all_layers_opaque;
    void *buf_wts_all_layers_opaque;
    void *buf_mid_opaque;
} kont_metal_megawave_ring_bank_t;

int kont_metal_vpt_execute_megawave_ring(kont_metal_vpt_moe_ctx_t *ctx,
                                         void *mtl_command_queue_opaque,
                                         uint32_t layer_start,
                                         uint32_t layer_count,
                                         const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                         const kont_metal_epistemic_bypass_desc_t *bypass_desc,
                                         const kont_metal_megawave_dispatch_cfg_t *megawave_cfg,
                                         uint32_t n_waves,
                                         uint32_t n_banks,
                                         const kont_metal_megawave_ring_bank_t *ring_banks,
                                         uint32_t batch_tokens,
                                         uint32_t top_k,
                                         uint32_t k_min,
                                         uint32_t mass_threshold_bps,
                                         uint32_t hidden_dim,
                                         uint32_t sparse_ffn_dim,
                                         uint32_t shared_ffn_dim,
                                         uint32_t shared_dtype_code,
                                         uint32_t act_kind,
                                         uint32_t add_residual,
                                         uint64_t strata_mask,
                                         uint32_t hint_gu_dtype,
                                         uint32_t hint_dn_dtype,
                                         const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                         uint64_t base_dispatch_epoch,
                                         double *out_total_gpu_ms);

/* Autonomous Single-CB On-GPU Cold-Tail VPT Migration & Atomic Shadow-Bank
 * Hot-Swap (`REQ-EMMU-72`):
 *   - Reads live `ctx->buf_slc_hot_mask` (or optional `hot_mask_override`),
 *     batch-requantizes all cold Q4_K experts to Q2_EMMU in ONE GPU CB into
 *     `cold_stratum_buf_opaque`, stages updated PTEs into the disjoint shadow
 *     VPT bank, and atomically publishes & syncs the new active bank. */
typedef struct {
    uint32_t        layer_start;
    uint32_t        layer_count;
    uint32_t        hidden_dim;
    uint32_t        ffn_dim;
    uint32_t        min_hot_floor;
    uint32_t        audit_exact;
    uint32_t        cold_stratum_id;
    uint64_t        cold_stratum_bytes;
    const uint32_t *hot_mask_override;
    uint64_t        gpu_safe_epoch;
} kont_metal_cold_migration_cfg_t;

int kont_metal_vpt_migrate_cold_tail_online(kont_metal_vpt_moe_ctx_t *ctx,
                                            void *mtl_command_queue_opaque,
                                            const kont_residency_cmd_t *cmd,
                                            void *src_q4k_stratum_buf_opaque,
                                            uint64_t src_q4k_base_gpu_va,
                                            void *dst_q2_stratum_buf_opaque,
                                            const kont_metal_cold_migration_cfg_t *cfg,
                                            uint32_t *out_migrated_experts,
                                            double *out_gpu_ms);

#ifdef __cplusplus
}
#endif

#endif /* KONT_METAL_VPT_MOE_H */
