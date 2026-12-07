/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Live-Evolution Metal PSO 0-ULP Qualification & Stage X-2 Layer-Slice
 * Plan ABI (included by `kont_abi.h`).
 */

#ifndef KONT_ABI_EVAL_SLICE_H
#define KONT_ABI_EVAL_SLICE_H

/* ── Isolated Live-Evolution Metal PSO 0-ULP Qualification & Fail-Closed Latch ── */
void     kont_metal_eval_reset_worker(void);
int32_t  kont_metal_eval_is_healthy(void);
uint64_t kont_metal_eval_last_compile_us(void);
uint64_t kont_metal_eval_last_baseline_us(void);
uint64_t kont_metal_eval_last_candidate_us(void);
int32_t  kont_metal_verify_msl_compiles(const char *msl_source, const char *fn_name);
int32_t  kont_metal_eval_rmsnorm_candidate_0ulp(const char *msl_source,
                                                const char *fn_name,
                                                uint32_t dim,
                                                uint32_t batch_size);
int32_t  kont_metal_eval_residual_rmsnorm_candidate_0ulp(const char *msl_source,
                                                         const char *fn_name,
                                                         uint32_t dim,
                                                         uint32_t batch_size);
int32_t  kont_metal_eval_head_rmsnorm_candidate_0ulp(const char *msl_source,
                                                     const char *fn_name,
                                                     uint32_t head_dim,
                                                     uint32_t batch_size);
int32_t  kont_metal_eval_rmsnorm_fwht_candidate_0ulp(const char *msl_source,
                                                     const char *fn_name,
                                                     uint32_t dim,
                                                     uint32_t batch_size);
int32_t  kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp(const char *msl_source,
                                                              const char *fn_name,
                                                              uint32_t dim,
                                                              uint32_t batch_size);
int32_t  kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp(const char *msl_source,
                                                        const char *fn_name,
                                                        uint32_t dim,
                                                        uint32_t batch_size);
int32_t  kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp(const char *msl_source,
                                                          const char *fn_name,
                                                          uint32_t dim,
                                                          uint32_t batch_size);
int32_t  kont_metal_eval_fwht_candidate_0ulp(const char *msl_source,
                                             const char *fn_name,
                                             uint32_t dim,
                                             uint32_t batch_size);
int32_t  kont_metal_eval_q4_gemm_candidate_0ulp(const char *msl_source,
                                                const char *fn_name,
                                                uint32_t dim,
                                                uint32_t batch_size);
int32_t  kont_metal_eval_flash_gqa_candidate_0ulp(const char *msl_source,
                                                  const char *fn_name,
                                                  uint32_t n_heads,
                                                  uint32_t batch_size);
int32_t  kont_metal_eval_q2t_gemm_candidate_0ulp(const char *msl_source,
                                                 const char *fn_name,
                                                 uint32_t dim,
                                                 uint32_t batch_size);
int32_t  kont_metal_eval_q2t_swiglu_candidate_0ulp(const char *msl_source,
                                                   const char *fn_name,
                                                   uint32_t dim,
                                                   uint32_t batch_size);
int32_t  kont_metal_eval_ptq1_gemm_candidate_0ulp(const char *msl_source,
                                                  const char *fn_name,
                                                  uint32_t dim,
                                                  uint32_t batch_size);
int32_t  kont_metal_eval_ptq1_swiglu_candidate_0ulp(const char *msl_source,
                                                    const char *fn_name,
                                                    uint32_t dim,
                                                    uint32_t batch_size);
int32_t  kont_metal_eval_ptq1_multi_candidate_0ulp(const char *msl_source,
                                                   const char *fn_name,
                                                   uint32_t dim,
                                                   uint32_t batch_size);
int32_t  kont_metal_eval_candidate_0ulp(const char *op,
                                        const char *msl_source,
                                        const char *fn_name,
                                        uint32_t dim,
                                        uint32_t batch_size);
int32_t  kont_metal_promote_certified_pso(const char *op,
                                          const char *msl_source,
                                          const char *fn_name,
                                          uint32_t dim,
                                          uint32_t batch_size);
uint64_t kont_metal_pso_generation(void);
void     kont_metal_rollback_psos(void);
/* ADR-0157 / REQ-IDWR-108 Domain #3 (`metal-objc-gpu`): 5 generic, domain-blind
 * native Objective-C Metal capability primitives (ZERO per-component FFI, ZERO
 * operator semantics in C; 100% of c-ast, batching, fusion & CEGAR live in Scheme). */
int32_t  kont_mtl_cap_compile_pso(const char *msl_source, const char *fn_name);
int32_t  kont_mtl_cap_buf_alloc(uint64_t byte_len);
int32_t  kont_mtl_cap_buf_xfer(int32_t buf_id, uint64_t byte_off,
                               uint8_t *host_ptr, uint64_t byte_len,
                               int32_t is_write);
uint64_t kont_mtl_cap_cb_dispatch_batch(const uint32_t *ops_u32,
                                        uint32_t n_ops, uint32_t iters);
int32_t  kont_mtl_cap_release(int32_t kind, int32_t handle_id);
/* ADR-0071 Pillar III: Exact FNV-64 AST source digest of single-source build-time
 * generated Metal shader headers (`ptq1_s18_roofline`, `ptq1_x3_fast`). */
uint64_t kont_metal_generated_shader_digest(const char *family_name);

/* Stage X-2 (ADR-0059 §6 / ADR-0062): Pure Declarative Layer-Slice Plan & OS Prefetch/Evict ABI. */
#define KONT_SLICE_ENTRY_EMBED   (1u << 0) /* Run tok_embed into persistent buf_X */
#define KONT_SLICE_ENTRY_LOAD_X  (1u << 1) /* Restore fiber bc->X into persistent buf_X */
#define KONT_SLICE_EXIT_SAVE_X   (1u << 2) /* Persist buf_X back to fiber bc->X on await */
#define KONT_SLICE_EXIT_LOGITS   (1u << 3) /* Emit final RMSNorm + lm_head + argmax */
#define KONT_SLICE_KEEP_GPU_X    (1u << 4) /* Keep buf_X GPU-resident across uninterrupted slices */
#ifdef __cplusplus
extern "C" {
#endif
void     kont_batch_set_layer_slice_plan(kont_batch_ctx_t *bc, uint32_t layer_start,
                                         uint32_t layer_end, uint32_t slice_flags);
void     kont_batch_set_layer_slice(kont_batch_ctx_t *bc, uint32_t layer_start, uint32_t layer_end);
uint64_t kont_engine_prefetch_layer_range(kont_engine_t *eng, uint32_t layer_start, uint32_t layer_end);
uint64_t kont_engine_evict_layer_range(kont_engine_t *eng, uint32_t layer_start, uint32_t layer_end);
uint64_t kont_model_cold_tail_bytes(const kont_model_t *model, uint32_t tail_layers);
uint32_t kont_model_min_cold_tail_layers(const kont_model_t *model, uint64_t deficit_bytes,
                                         uint32_t max_tail_layers);
int32_t  kont_verify_layer_slice_0ulp(uint32_t n_layers, uint32_t split_k, uint32_t hybrid_ssm);
int32_t  kont_verify_layer_slice_backend_0ulp(const char *backend_name, uint32_t n_layers,
                                              uint32_t split_k, uint32_t model_kind);
/* Stage XX: Coalesced multi-actor cold T=1 -> RESUME_CORE1 (-41.7% layers) + Coda move-borrow. */
int32_t  kont_engine_looped_self_spec_batch_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                 uint32_t n_reqs, kont_seq_t *const *seqs,
                                                 const uint32_t *cur_pos, const int32_t *cur_tok,
                                                 const int32_t *max_w, uint32_t draft_passes,
                                                 int32_t eos_id, int32_t deterministic_gemm,
                                                 uint32_t out_stride, int32_t *out_tokens,
                                                 uint32_t *out_counts, uint32_t *out_drafted);
int32_t  kont_engine_looped_self_spec_batch_from_bc(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                    const int32_t *max_w, uint32_t draft_passes,
                                                    int32_t eos_id, int32_t deterministic_gemm,
                                                    uint32_t out_stride, int32_t *out_tokens,
                                                    uint32_t *out_counts, uint32_t *out_drafted);
int32_t  kont_verify_looped_self_spec_batch_0ulp(const char *backend_name);
#ifdef __cplusplus
}
#endif


#endif /* KONT_ABI_EVAL_SLICE_H */
