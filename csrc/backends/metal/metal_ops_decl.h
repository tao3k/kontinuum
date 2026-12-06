/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Apple Silicon Metal operator, lifecycle, and plugin declarations
 * (included by `metal_internal.h` after core runtime/context/slot structs).
 */

#ifndef KONT_METAL_OPS_DECL_H
#define KONT_METAL_OPS_DECL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

kont_metal_runtime_t       *kont_metal_rt_get(void);
id<MTLComputePipelineState> kont_metal_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name);
int                   kont_metal_upload_model_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void                  kont_metal_encode_embed(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              kont_metal_ctx_t *mc, id<MTLBuffer> buf_in_tokens,
                                              uint32_t B, uint32_t H, uint32_t V);
id<MTLBuffer>         kont_metal_pack_fp8_block_scaled(id<MTLDevice> dev,
                                                       const kont_weight_tensor_t *wt,
                                                       uint64_t *scale_off_out);
int                   kont_metal_encode_gemm_ext(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                 kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K);
int                   kont_metal_encode_gemm_ext_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                    id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                    kont_dtype_t w_dt, uint64_t scale_off,
                                                    uint32_t B, uint32_t N, uint32_t K);
void                  kont_metal_encode_head_rmsnorm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                                     uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps);
int                   kont_metal_encode_fused_gate_up_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                             id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                             id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                             kont_dtype_t w_dt, uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_fused_gate_up_swiglu_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                                id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                                id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                                kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                                kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                                uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_fused_qkv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                                  id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                                  id<MTLBuffer> bufV, kont_dtype_t w_dt,
                                                  uint32_t B, uint32_t H, uint32_t KV);
int                   kont_metal_encode_fused_qkv_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                                     id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                                     id<MTLBuffer> bufV,
                                                     kont_dtype_t q_dt, uint64_t q_scale_off,
                                                     kont_dtype_t k_dt, uint64_t k_scale_off,
                                                     kont_dtype_t v_dt, uint64_t v_scale_off,
                                                     uint32_t B, uint32_t H, uint32_t KV);
int                   kont_metal_encode_ext_fused_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                         id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                         kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                         kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                         uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_ext_fused_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                             id<MTLBuffer> bufA, uint32_t n_projs,
                                                             id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                             const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                             const uint32_t *Ns, uint32_t B, uint32_t K);
/* ADR-0038 FastCommodity (`deterministic_gemm == 0` ONLY; fail-closed 0 under `Audit0ULP`). */
int                   kont_metal_encode_ext_fast_gemv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                      kont_dtype_t w_dt, uint64_t scale_off,
                                                      uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int                   kont_metal_encode_ext_fast_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                        id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                        kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                        kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                        uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm);
int                   kont_metal_encode_ext_fast_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                            id<MTLBuffer> bufA, uint32_t n_projs,
                                                            id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                            const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                            const uint32_t *Ns, uint32_t B, uint32_t K,
                                                            int32_t deterministic_gemm);
int                   kont_metal_encode_ptq1_prefill_fast(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                          uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int                   kont_metal_encode_ptq1_prefill_dirA_f16(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                              id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                              uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int32_t               kont_metal_verify_frontier_fusion_0ulp(void);
int32_t               kont_metal_verify_moe_grouped_fused_0ulp(void);
int32_t               kont_metal_verify_0ulp_ext(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size);

/* Internal Metal backend plugin entry points wired by `metal_runtime.m` (`metal_ctx.m` & `metal_exec.m`). */
int                kont_metal_ensure_slot_mask_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                                        kont_metal_cmd_slot_t *slot, uint32_t B);
int                kont_metal_ensure_slot_logits_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                                          kont_metal_cmd_slot_t *slot, uint32_t B);
void              *kont_metal_plugin_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                                                uint32_t max_batch, uint32_t max_seq_len);
void               kont_metal_plugin_ctx_destroy(void *ctx);
int32_t            kont_metal_plugin_zero_copy_arena(const void *ctx);
kont_exec_ticket_t kont_metal_plugin_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                   int32_t deterministic_gemm, int32_t compute_logits);
int32_t            kont_metal_plugin_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc);
int32_t            kont_metal_plugin_inflight_slots(void *ctx);
uint64_t           kont_metal_plugin_logits_fnv64(const void *ctx, uint32_t batch_idx);
int32_t            kont_metal_plugin_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b);
int32_t            kont_metal_plugin_gpu_timeline_stats(const void *ctx, kont_gpu_timeline_stats_t *out);
void               kont_metal_plugin_gpu_timeline_reset(void *ctx);
void               kont_metal_plugin_set_wake_fd(void *ctx, int32_t wake_fd);
int32_t            kont_metal_plugin_ticket_status(void *ctx, kont_exec_ticket_t ticket);

/* Phase E1: Lineage-Driven Shared-Prefix Batched Attention (`metal_lineage_gqa.m`). */
int32_t kont_metal_build_lineage_plan(const kont_batch_ctx_t *bc, uint32_t tpb, uint32_t head_dim,
                                      uint32_t *out_lineage_rows, uint32_t *out_row_shared_blks,
                                      kont_lineage_plan_t *plan);
void    kont_metal_encode_lineage_gqa_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                         const host_rope_params_t *rp, const kont_lineage_plan_t *plan,
                                         NSUInteger slab_offset);
void    kont_metal_encode_lineage_gqa(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                      kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                      const host_rope_params_t *rp, const kont_lineage_plan_t *plan);

/* Phase J2: Selective Final-Token Logits & Sparse LM-Head Helpers (`metal_quant_dispatch.m`). */
int      kont_metal_prepare_sparse_lm_head(kont_metal_ctx_t *mc, const kont_batch_ctx_t *bc,
                                           kont_metal_cmd_slot_t *slot, uint32_t B, uint32_t V);
uint32_t kont_metal_prepare_selective_rows(const kont_batch_ctx_t *bc, kont_metal_cmd_slot_t *slot, uint32_t B);
void     kont_metal_populate_selective_masks(kont_metal_ctx_t *mc, const kont_batch_ctx_t *bc,
                                             kont_metal_cmd_slot_t *slot, uint32_t K);
void     kont_metal_encode_gather_rows(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst, id<MTLBuffer> idx_buf,
                                       uint32_t K, uint32_t H);
void     kont_metal_unpack_selective_results(kont_metal_ctx_t *mc, kont_metal_cmd_slot_t *slot,
                                             int32_t slot_id, kont_batch_ctx_t *bc, int32_t ran);

/* ADR-0018: Orthogonal MLA / DSA Sparse-MLA & 0-ULP Sparse MoE (`metal_mla_moe.m`). */
int      kont_metal_mla_moe_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_mla_moe_destroy(void *ext_ptr);
void     kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         uint32_t layer_idx, uint32_t B);
void     kont_metal_encode_moe_ffn_layer_fused_rms(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                   id<MTLComputeCommandEncoder> enc,
                                                   uint32_t layer_idx, uint32_t B,
                                                   id<MTLBuffer> next_rms_w, uint64_t next_rms_off);
int      kont_metal_encode_mla_moe_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                          kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                          kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                          uint32_t B, int32_t deterministic_gemm, int32_t compute_logits);
void     kont_metal_encode_dense_amx_8dt_ex(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                            id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                            kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K);
void     kont_metal_encode_dense_amx_8dt(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                         kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K);

/* ADR-0025: Hybrid Gated DeltaNet SSM + GQA + Sparse MoE (`metal_hybrid_ssm.m`). */
void     kont_metal_mla_moe_wave_retire(kont_metal_ctx_t *mc, uint64_t retired_epoch,
                                        uint32_t ls, uint32_t le);
int      kont_metal_hybrid_ssm_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_hybrid_ssm_destroy(void *ext_ptr);
int      kont_metal_encode_hybrid_ssm_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                             kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                             kont_metal_cmd_slot_t *slot,
                                             uint32_t slot_id, id<MTLComputeCommandEncoder> enc,
                                             uint32_t B, int32_t deterministic_gemm, int32_t compute_logits);

/* Looped Recurrent Latent Depth + Blockwise Signed FWHT (`metal_looped_depth.m`). */
int      kont_metal_looped_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_looped_destroy(void *ext_ptr);
void     kont_metal_looped_sync_epoch(kont_metal_ctx_t *mc, const kont_model_t *m);
id<MTLBuffer> kont_metal_looped_buf(kont_metal_ctx_t *mc, int which);
void     kont_metal_looped_encode_copy(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t count);
void     kont_metal_looped_encode_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst,
                                       uint32_t B, uint32_t width, uint32_t block, uint32_t inverse);
void     kont_metal_looped_encode_fwht_kind(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                            int which_signs, id<MTLBuffer> src, id<MTLBuffer> dst,
                                            uint32_t B, uint32_t width, uint32_t block, uint32_t inverse);
void     kont_metal_looped_encode_split_qg(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> q_full, id<MTLBuffer> q_out, id<MTLBuffer> gate_out,
                                           uint32_t B, uint32_t n_heads, uint32_t hd);
void     kont_metal_looped_encode_sigmoid_gate(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> x_inout, id<MTLBuffer> gate, uint32_t count);
void     kont_metal_looped_encode_gdn_v_perm(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                             uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v);
int      kont_metal_looped_encode_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                               id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                               uint32_t B, uint32_t H, float eps, uint32_t block);
int      kont_metal_looped_encode_residual_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                        id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                                        id<MTLBuffer> bufYRot, uint32_t B, uint32_t H,
                                                        float eps, uint32_t block);
int      kont_metal_looped_encode_gdn_v_perm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                                  id<MTLBuffer> dst_rot, uint32_t B, uint32_t n_k,
                                                  uint32_t n_v, uint32_t d_v, uint32_t block);
void     kont_metal_looped_encode_workspace_entry(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                  uint32_t p_idx, uint32_t B, uint32_t H);
void     kont_metal_looped_encode_cross_mixer(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              uint32_t core_j, uint32_t p_idx, uint32_t B, uint32_t H);
void     kont_metal_looped_encode_cd_hidden(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                            uint32_t B, uint32_t H, float omega, uint32_t rms_match);
int      kont_metal_looped_encode_lora_add(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                           id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B);
int      kont_metal_looped_encode_lora_write(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                             id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B);
int      kont_metal_looped_has_mlp_up_lora(kont_metal_ctx_t *mc, int is_coda, uint32_t idx);

/* Split-SoA 2-bit Ternary (`Q2T`) bijective PTQ1_0 runtime (`metal_q2t.m` & `metal_q2t_mmap.m`). */
typedef void (*kont_ptq1_visit_fn)(void *user, id<MTLBuffer> orig, kont_dtype_t dt, uint32_t N, uint32_t K);
typedef void (*kont_ptq1_visit_off_fn)(void *user, id<MTLBuffer> orig, uint64_t orig_off,
                                       const kont_weight_tensor_t *wt, kont_dtype_t dt,
                                       uint32_t N, uint32_t K);
void          kont_metal_hybrid_ssm_for_each_ptq1(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_fn fn);
void          kont_metal_hybrid_ssm_for_each_ptq1_off(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_off_fn fn);
void          kont_metal_q2t_destroy(void *ext_ptr);
id<MTLBuffer> kont_metal_q2t_upload_direct(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols);
void          kont_metal_q2t_finish_upload(kont_metal_ctx_t *mc);
int           kont_metal_q2t_register_mmap_backing(kont_metal_ctx_t *mc, void *mmap_base,
                                                   size_t mmap_size, id<MTLBuffer> mmap_buf);
int           kont_metal_q2t_register_mmap_entry(kont_metal_ctx_t *mc, id<MTLBuffer> orig_buf, uint64_t orig_off,
                                                 id<MTLBuffer> q2t_buf, uint64_t q2t_off, uint32_t N, uint32_t K);
void          kont_metal_q2t_mark_repacked(kont_metal_ctx_t *mc);
int           kont_metal_q2t_mmap_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
int32_t       kont_metal_q2t_mmap_verify_sidecar(void);
id<MTLBuffer> kont_metal_q2t_resolve_raw_ptq1(kont_metal_ctx_t *mc, id<MTLBuffer> bufW, uint32_t N, uint32_t K);
int           kont_metal_q2t_ensure_repacked(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc);
id<MTLBuffer> kont_metal_q2t_lookup_off(const kont_metal_ctx_t *mc, id<MTLBuffer> orig, uint64_t orig_off,
                                        uint32_t N, uint32_t K, uint64_t *q2t_off_out);
id<MTLBuffer> kont_metal_q2t_lookup(const kont_metal_ctx_t *mc, id<MTLBuffer> orig, uint32_t N, uint32_t K);
int           kont_metal_q2t_f32_to_f16_pad(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                            id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA, uint32_t B, uint32_t K,
                                            int32_t deterministic_gemm);
int           kont_metal_q2t_encode_gemm_f16a_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, int b_pad_f16,
                                                  id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                                  uint32_t B, uint32_t N, uint32_t K,
                                                  int32_t deterministic_gemm);
int           kont_metal_q2t_encode_gemm_f16a(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                              id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, int b_pad_f16,
                                              id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                              uint32_t B, uint32_t N, uint32_t K,
                                              int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                     id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA,
                                                     id<MTLBuffer> bufWg, uint64_t wg_off,
                                                     id<MTLBuffer> bufWu, uint64_t wu_off,
                                                     id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                     int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_swiglu(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                 id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufA, id<MTLBuffer> bufWg, id<MTLBuffer> bufWu,
                                                 id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                 int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_multi_b1_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                       id<MTLComputeCommandEncoder> enc,
                                                       id<MTLBuffer> bufA, uint32_t n_outs,
                                                       id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                       id<MTLBuffer> const *bufCs,
                                                       const kont_dtype_t *dts,
                                                       const uint32_t *Ns, uint32_t B, uint32_t K,
                                                       int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_multi_b1(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                   id<MTLComputeCommandEncoder> enc,
                                                   id<MTLBuffer> bufA, uint32_t n_outs,
                                                   id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                   const uint32_t *Ns, uint32_t B, uint32_t K);
int32_t       kont_metal_verify_q2t_0ulp(void);

/* Wave B1: Zero-Copy mmap Metal Weights & Decoupled O(1) SSM Pool (`metal_mmap_pool.m`). */
void          kont_metal_mmap_weights_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
id<MTLBuffer> kont_metal_wrap_mmap_or_copy(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const void *ptr, size_t nbytes, uint64_t *off_out);
int           kont_metal_is_zero_copy_mmap_buf(const kont_metal_ctx_t *mc,
                                               id<MTLBuffer> buf,
                                               const void *src_ptr);
int           kont_metal_ssm_pool_bind(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
int           kont_metal_ssm_pool_sync(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                       const int32_t *ssm_slots, uint32_t B);
int32_t       kont_metal_verify_mmap_and_decoupled_ssm_0ulp(void);

/* Offset-aware Metal encoder variants for zero-copy single-buffer mmap weight views. */
int           kont_metal_encode_gemm_ext_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                             id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                             uint32_t B, uint32_t N, uint32_t K);
void          kont_metal_encode_head_rmsnorm_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                                 uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps);
void          kont_metal_encode_dense_amx_8dt_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                  id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                                  uint32_t B, uint32_t N, uint32_t K);
int           kont_metal_encode_ext_fused_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA,
                                                     id<MTLBuffer> bufWGate, uint64_t gate_off,
                                                     id<MTLBuffer> bufWUp,   uint64_t up_off,
                                                     id<MTLBuffer> bufHB,
                                                     kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                     kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                     uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_encode_ext_fused_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, uint32_t n_projs,
                                                         id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                         id<MTLBuffer> const *bufCs,
                                                         const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                         const uint32_t *Ns, uint32_t B, uint32_t K);
int           kont_metal_encode_ext_fast_gemv_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                  id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                                  uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int           kont_metal_encode_ext_fast_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                    id<MTLBuffer> bufA,
                                                    id<MTLBuffer> bufWGate, uint64_t gate_off,
                                                    id<MTLBuffer> bufWUp,   uint64_t up_off,
                                                    id<MTLBuffer> bufHB,
                                                    kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                    kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                    uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm);
int           kont_metal_encode_ext_fast_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, uint32_t n_projs,
                                                        id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                        id<MTLBuffer> const *bufCs,
                                                        const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                        const uint32_t *Ns, uint32_t B, uint32_t K,
                                                        int32_t deterministic_gemm);
int           kont_metal_encode_ptq1_prefill_fast_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                      id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                                      int32_t deterministic_gemm);
int           kont_metal_encode_ptq1_prefill_dirA_f16_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, uint64_t w_off,
                                                          id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                                          int32_t deterministic_gemm);
int           kont_metal_looped_encode_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                                        id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                        uint32_t B, uint32_t H, float eps, uint32_t block);
int           kont_metal_looped_encode_residual_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                                 id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                                 id<MTLBuffer> bufW, uint64_t w_off,
                                                                 id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                                 uint32_t B, uint32_t H, float eps, uint32_t block);
int           kont_metal_looped_encode_sigmoid_gate_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> x_inout, id<MTLBuffer> gate,
                                                         id<MTLBuffer> dst_rot, uint32_t B, uint32_t width,
                                                         uint32_t block, uint32_t write_unrot);

void          kont_metal_hybrid_ssm_detach_spec_ring(void *ext_ptr, void **ptr_out, size_t *cap_out);
int           kont_metal_q2t_mmap_range(const void *bctx, void **base_out, size_t *size_out);
uint64_t      kont_metal_mmap_resident_bytes(const void *bctx);
uint64_t      kont_metal_mmap_extent_bytes(const void *bctx);
uint64_t      kont_metal_mmap_resident_bytes_bounded(const void *bctx, uint64_t other_bytes,
                                                     uint64_t reclaim_bytes, uint64_t soft_bytes,
                                                     uint64_t hard_bytes, uint64_t crit_bytes);
uint64_t      kont_metal_advise_cold_weights(void *bctx, int32_t level);
uint64_t      kont_metal_looped_zero_copy_bytes(const void *bctx);

/* Stage XIII-A / XVII-2: Strict Audit0ULP & FastCommodity Raw PTQ1_0 encoders (`metal_q2t.m`). */
int           kont_metal_ptq1_x3_encode_strict_gemm_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, id<MTLBuffer> rawW, uint64_t w_off,
                                                        id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K);
int           kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                                 id<MTLBuffer> bufA,
                                                                 id<MTLBuffer> rg, uint64_t wg_off,
                                                                 id<MTLBuffer> ru, uint64_t wu_off,
                                                                 id<MTLBuffer> bufC, id<MTLBuffer> up_bias,
                                                                 uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_ptq1_x3_encode_gemm_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                 id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufA, int b_pad_f16,
                                                 id<MTLBuffer> bufW, uint64_t w_off,
                                                 id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                                 int32_t deterministic_gemm);
int           kont_metal_ptq1_x3_encode_multi3_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                   id<MTLComputeCommandEncoder> enc,
                                                   id<MTLBuffer> bufA, uint32_t n_outs,
                                                   id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                   id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                                   uint32_t B, uint32_t K, int32_t deterministic_gemm);
int           kont_metal_ptq1_x3_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                         id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA,
                                                         id<MTLBuffer> bufWg, uint64_t wg_off,
                                                         id<MTLBuffer> bufWu, uint64_t wu_off,
                                                         id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                         int32_t deterministic_gemm);
int           kont_metal_ptq1_x3_encode_fused_swiglu_upbias_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                                id<MTLComputeCommandEncoder> enc,
                                                                id<MTLBuffer> bufA,
                                                                id<MTLBuffer> bufWg, uint64_t wg_off,
                                                                id<MTLBuffer> bufWu, uint64_t wu_off,
                                                                id<MTLBuffer> bufC, id<MTLBuffer> bufUpBias,
                                                                uint32_t B, uint32_t F, uint32_t H,
                                                                int32_t deterministic_gemm);
int           kont_metal_ptq1_x3_encode_strict_swiglu_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA,
                                                          id<MTLBuffer> rg, uint64_t wg_off,
                                                          id<MTLBuffer> ru, uint64_t wu_off,
                                                          id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_ptq1_x3_encode_strict_multi_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, uint32_t n_outs,
                                                         id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                         id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                                         uint32_t B, uint32_t K);
int32_t       kont_metal_verify_ptq1_x3_amx_mx32(void);
uint64_t      kont_metal_ptq1_strict_shader_digest(void);
uint64_t      kont_metal_looped_depth_shader_digest(void);
uint64_t      kont_metal_hybrid_ssm_shader_digest(void);
uint64_t      kont_metal_hybrid_ssm_27b_shader_digest(void);
uint64_t      kont_metal_q2t_bm8_fast_shader_digest(void);
uint64_t      kont_metal_q2t_bm8_audit_shader_digest(void);
uint64_t      kont_metal_ptq1_b1_fast_shader_digest(void);
uint64_t      kont_metal_ptq1_fast_shader_digest(void);
uint64_t      kont_metal_ptq1_amx_shader_digest(void);
uint64_t      kont_metal_runtime_shader_digest(const char *family_name);
uint64_t      kont_metal_mla_moe_shader_digest(const char *family_name);
uint64_t      kont_metal_spec_tree_shader_digest(void);
uint64_t      kont_metal_gqa_d256_shader_digest(const char *family_name);

typedef struct {
    id<MTLComputePipelineState> pso_swiglu_bm8_fast;
    id<MTLComputePipelineState> pso_swiglu_0ulp_b8;
    int                         ready;
} kont_q2t_bm8_psos_t;

const kont_q2t_bm8_psos_t *kont_metal_q2t_bm8_psos(id<MTLDevice> dev);

/* Shared Metal compute encoder helpers (`metal_exec.m`, reused by `metal_hybrid_ssm.m`). */
void          kont_metal_encode_elemwise_buf2(id<MTLComputeCommandEncoder> enc,
                                              id<MTLComputePipelineState> pso,
                                              id<MTLBuffer> buf0, id<MTLBuffer> buf1, uint32_t len);
void          kont_metal_encode_scale_inplace_f32(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> buf, uint32_t len, float scale);
void          kont_metal_encode_softcap_inplace_f32(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                    id<MTLBuffer> buf, uint32_t len, float cap);
void          kont_metal_encode_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                            id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps);
void          kont_metal_encode_residual_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                     id<MTLBuffer> bufW, uint64_t w_off,
                                                     id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps);
void          kont_metal_encode_rope_scatter_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                const kont_metal_layer_t *ml, const host_rope_params_t *rp,
                                                NSUInteger layer_off, uint32_t q_dim,
                                                int use_f16_kv, int use_q8_kv);
void          kont_metal_encode_gqa_attention_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                 kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                 const host_rope_params_t *rp, NSUInteger layer_off,
                                                 int use_f16_kv, int use_q8_kv,
                                                 int use_lineage_gqa, const kont_lineage_plan_t *lin_plan);
int           kont_metal_encode_gqa_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                           const kont_model_spec_t *spec, const kont_plan_program_t *plan_bc,
                                           kont_batch_ctx_t *bc, kont_metal_cmd_slot_t *slot,
                                           id<MTLCommandBuffer> cb, id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                           uint32_t B, uint32_t block_stride_elems,
                                           int use_f16_kv, int use_q8_kv, int use_lineage_gqa,
                                           const kont_lineage_plan_t *lineage_plan,
                                           int32_t deterministic_gemm, int eff_logits,
                                           const kont_slice_plan_t *sp);
void          kont_metal_encode_final_logits(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                             kont_metal_cmd_slot_t *slot, id<MTLCommandBuffer> cb,
                                             id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                             uint32_t B, uint32_t sel_k, int eff_logits,
                                             int use_sparse_lm, int32_t deterministic_gemm);


#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_OPS_DECL_H */
