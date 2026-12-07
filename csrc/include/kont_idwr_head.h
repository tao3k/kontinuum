/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Native Zero-Copy `mmap` C11 + Apple AMX Runtime for Real `OpenJev-4B`
 * `decision_head.safetensors` (`csrc/include/kont_idwr_head.h`):
 *   - Directly `mmap`s `shenjunhao/OpenJev-4B`'s 30-tensor `decision_head.safetensors`
 *     (`hidden_size=2560, set_dim=512, set_layers=2, set_heads=8, ffn_dim=2048`)
 *   - Load-time Algebraic Bilinear Folding:
 *       M_compat = (W_o_compat^T * W_q_compat) / sqrt(512)
 *     deletes `K` per-option `[512 x 512]` compatibility GEMMs at 0-ULP exactness
 *   - Zero Python / PyTorch dependency at runtime; exact parity with `head.py`
 *     + `set_interactor.py`.
 */

#ifndef KONT_IDWR_HEAD_H
#define KONT_IDWR_HEAD_H

#include <stddef.h>
#include <stdint.h>
#include "kont_idwr.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_OPENJEV_INPUT_DIM  2560u
#define KONT_OPENJEV_SET_DIM    512u
#define KONT_OPENJEV_SET_LAYERS 2u
#define KONT_OPENJEV_SET_HEADS  8u
#define KONT_OPENJEV_HEAD_DIM   64u
#define KONT_OPENJEV_FFN_DIM    2048u

typedef struct kont_openjev_head kont_openjev_head_t;

/* Zero-copy `mmap` loader for real `decision_head.safetensors` + load-time
 * algebraic bilinear folding `M_compat = (W_o_compat^T * W_q_compat) / sqrt(512)`. */
kont_openjev_head_t *kont_openjev_head_open(const char *safetensors_path);
void                 kont_openjev_head_close(kont_openjev_head_t *head);

/* Exact FP32 evaluation using Apple AMX (`cblas_sgemm` when `KONT_ENABLE_ACCELERATE`)
 * + folded bilinear compatibility head. Writes compact 96 B `kont_idwr_result_t`.
 *   - `question_h`: `[2560]` float32 terminal hidden state of shared State+Question
 *   - `option_h`:   `[num_options * 2560]` float32 terminal hidden states of K options */
int32_t kont_openjev_head_eval_f32(const kont_openjev_head_t *head,
                                   const float *question_h,
                                   const float *option_h,
                                   uint32_t num_options,
                                   float temperature,
                                   kont_idwr_result_t *out_res);

/* Evaluate with simulated symmetric weight quantization on projections/blocks
 * (`quant_bits` in {16, 8, 4, 1}; 0 or 32 => exact FP32) to measure real-weight
 * Brier calibration delta (`REQ-IDWR-5`) on the actual `OpenJev-4B` checkpoint. */
int32_t kont_openjev_head_eval_quant_f32(const kont_openjev_head_t *head,
                                         const float *question_h,
                                         const float *option_h,
                                         uint32_t num_options,
                                         float temperature,
                                         uint32_t quant_bits,
                                         kont_idwr_result_t *out_res);

/* Inspect loaded head metadata: returns 1 on valid loaded head. */
int32_t kont_openjev_head_info(const kont_openjev_head_t *head,
                               uint32_t *out_input_dim,
                               uint32_t *out_set_dim,
                               uint32_t *out_set_layers,
                               uint32_t *out_set_heads,
                               uint64_t *out_file_bytes);

/* Zero-copy read-only weight table view for GPU backends (`metal_openjev_head.m`). */
typedef struct {
    const float *q_proj_w, *q_proj_b;
    const float *o_proj_w, *o_proj_b;
    const float *m_compat; /* Folded `(W_o_compat^T * W_q_compat) / sqrt(512)` */
    const float *attn_norm_w[KONT_OPENJEV_SET_LAYERS];
    const float *attn_norm_b[KONT_OPENJEV_SET_LAYERS];
    const float *in_proj_w[KONT_OPENJEV_SET_LAYERS];
    const float *in_proj_b[KONT_OPENJEV_SET_LAYERS];
    const float *out_proj_w[KONT_OPENJEV_SET_LAYERS];
    const float *out_proj_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn_norm_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn_norm_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn0_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn0_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn2_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn2_b[KONT_OPENJEV_SET_LAYERS];
} kont_openjev_head_view_t;

int32_t kont_openjev_head_view(const kont_openjev_head_t *head,
                               kont_openjev_head_view_t *out_view);

/* Apple Silicon Metal GPU FP16 (`18.9 MB`) single-CB runtime for real `decision_head.safetensors`. */
typedef struct kont_metal_openjev_head kont_metal_openjev_head_t;
kont_metal_openjev_head_t *kont_metal_openjev_head_open(const char *safetensors_path);
void                       kont_metal_openjev_head_close(kont_metal_openjev_head_t *mhead);
int32_t                    kont_metal_openjev_head_eval(kont_metal_openjev_head_t *mhead,
                                                        const float *question_h,
                                                        const float *option_h,
                                                        uint32_t num_options,
                                                        float temperature,
                                                        uint32_t n_bench_waves,
                                                        kont_idwr_result_t *out_res,
                                                        double *out_hw_gpu_us);

/* Extract final RMSNorm-normalized hidden vector `RMSNorm(bc->X[row_idx], m->rms_final, eps)`
 * directly from a `KONT_SLICE_EXIT_SAVE_X` batch execution (0 lm_head GEMM overhead). */
struct kont_model;
struct kont_batch_ctx;
struct kont_engine;
struct kont_arena;
int32_t kont_idwr_extract_normed_hidden(const struct kont_model *model,
                                        const struct kont_batch_ctx *bc,
                                        uint32_t row_idx,
                                        float *out_h);

/* Phase 8: Unified Zero-Clone SpecTree + Adaptive Zero-Recompute Split-Depth
 * (`L=0..16 -> L=16..32`) Single-Backbone OpenJev-4B Decision Wave Engine. */
#define KONT_IDWR_WAVE_UNIFIED_1WAVE_TREE   1u /* Prefix + K options in ONE SpecTree (<= 64 nodes, 1x weights, 0 clones) */
#define KONT_IDWR_WAVE_SHARED_PREFIX_TREE   2u /* Long prefix prefill + K options in ONE zero-clone SpecTree (<= 64 opts) */
#define KONT_IDWR_WAVE_LARGE_OPT_BATCH      3u /* Phase 9: Unbounded Zero-Clone OptionForest (K<=20, any len, 0 SSM clones, Chunk-16 AMX) */
#define KONT_IDWR_WAVE_OPTION_FOREST        3u /* Alias for unbounded zero-clone OptionForest */
#define KONT_IDWR_WAVE_SESSION_SPECTREE     4u /* Phase 10: 1-Weight-Scan Zero-Mutation SpecTree on Persistent Prefix Session */
#define KONT_IDWR_WAVE_FORK_STAR            5u /* Phase 11: Unbounded Register-Resident 1-Weight-Scan ForkStar (K<=20, any len, 1 SSM slot) */
#define KONT_IDWR_WAVE_MULTI_FORK           6u /* Phase 12: Batched M-tree Multi-Fork (1..8 concurrent decisions in 1 weight scan) */
#define KONT_IDWR_MAX_MULTI_TREES           8u
#define KONT_IDWR_MAX_MULTI_BRANCHES        64u

typedef struct {
    uint32_t path_kind;        /* KONT_IDWR_WAVE_* */
    uint32_t layers_ran;       /* 16 (early exit) or 32 (full / lossless continuation) */
    uint32_t early_exited;     /* 1 if stopped at early_exit_layer with 0 wasted recompute */
    uint32_t escalated_clean;  /* 1 if resumed losslessly at [early_exit_layer..n_layers) */
    uint32_t ssm_clones_saved; /* Number of SSM slot clones avoided via zero-clone SpecTree */
    uint32_t lcop_tokens_saved;/* Option tokens eliminated by automatic LCOP trie factorization */
    uint64_t ssm_bytes_saved;  /* Bytes of SSM memcpy avoided */
    double   backbone_us;      /* Total backbone wall-clock microseconds */
    double   head_gpu_us;      /* Metal FP16 decision_head hardware GPU microseconds */
    double   total_us;         /* End-to-end decision wave microseconds */
} kont_idwr_wave_stats_t;

int32_t kont_idwr_openjev_eval_wave(struct kont_engine *eng,
                                    const struct kont_model *model,
                                    struct kont_arena *arena,
                                    struct kont_batch_ctx *bc,
                                    kont_metal_openjev_head_t *mhead,
                                    const kont_openjev_head_t *cpu_head,
                                    const int32_t *prefix_tokens,
                                    uint32_t n_prefix,
                                    const int32_t *opt_tokens_flat,
                                    const uint32_t *opt_lens,
                                    uint32_t num_options,
                                    uint32_t early_exit_layer,
                                    uint32_t tau_ee_milli,
                                    uint32_t tau_margin_milli,
                                    float temperature,
                                    int32_t deterministic_gemm,
                                    kont_idwr_result_t *out_res,
                                    kont_idwr_wave_stats_t *out_stats);

/* REQ-IDWR-110: Legacy C EMMU Scope / Session / Wave / HDS / PackStore orchestration
 * (`idwr_emmu_*.c`, `idwr_openjev_session.c`, `idwr_openjev_wave.c`, 2,846L C) has been
 * completely excised and replaced by pure Scheme on our Tier-0 runtime foundation. */

/* Phase 22: Zero-Copy Sparse-MoE `mmap` On-Demand Expert & Cold-PLE Pager (`REQ-IDWR-19`). */
typedef struct kont_idwr_sparse_pager kont_idwr_sparse_pager_t;

uint64_t kont_idwr_process_phys_footprint_kb(void);
void kont_idwr_sparse_pager_close(kont_idwr_sparse_pager_t *p);
int32_t kont_idwr_sparse_pager_get_stats(const kont_idwr_sparse_pager_t *p, uint64_t out10[10]);
int32_t kont_idwr_sparse_pager_copy_expert_nocache(const kont_idwr_sparse_pager_t *p,
                                                   uint32_t layer_idx,
                                                   uint32_t expert_id,
                                                   uint8_t *dst_buf,
                                                   size_t dst_cap,
                                                   size_t *out_bytes);

/* Phase 24: Data-driven GGUF `(gate, up, down)` tensor layout for Metal 3 AMX VPT dispatch. */
typedef struct {
    uint32_t gate_off;
    uint32_t gate_bytes;
    uint32_t up_off;
    uint32_t up_bytes;
    uint32_t down_off;
    uint32_t down_bytes;
    uint32_t total_bytes;
    uint32_t gate_vpt_dtype;
    uint32_t up_vpt_dtype;
    uint32_t down_vpt_dtype;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;        /* 0 = SiLU (split gate/up), 1 = GEGLU (fused gate_up) */
    uint32_t n_experts_layer;
} kont_idwr_expert_tensor_layout_t;

int32_t kont_idwr_sparse_pager_copy_expert_tensors_nocache(const kont_idwr_sparse_pager_t *p,
                                                           uint32_t layer_idx,
                                                           uint32_t expert_id,
                                                           uint8_t *dst_buf,
                                                           size_t dst_cap,
                                                           kont_idwr_expert_tensor_layout_t *out_layout);

/* Zero-Copy Direct-File Expert Metadata Locator (`0 B` read/copied). */
typedef struct {
    uint64_t gate_file_off;
    uint64_t up_file_off;
    uint64_t down_file_off;
    uint32_t gate_bytes;
    uint32_t up_bytes;
    uint32_t down_bytes;
    uint32_t gate_vpt_dtype;
    uint32_t up_vpt_dtype;
    uint32_t down_vpt_dtype;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t n_experts_layer;
    uint32_t total_bytes;
} kont_idwr_expert_file_loc_t;

int32_t kont_idwr_sparse_pager_locate_expert_tensors(const kont_idwr_sparse_pager_t *p,
                                                     uint32_t layer_idx,
                                                     uint32_t expert_id,
                                                     kont_idwr_expert_file_loc_t *out_loc);

int32_t kont_idwr_sparse_pager_file_info(const kont_idwr_sparse_pager_t *p,
                                         int *out_fd,
                                         size_t *out_file_bytes,
                                         size_t *out_page_size);

/* Thin Metal bytesNoCopy hardware sidecar hooks (Phase 23+ -> REQ-IDWR-107).
 * The legacy thick C Ping-Pong LFU orchestrator (`idwr_expert_ring_lfu.c`, 402L)
 * has been physically deleted; LFU caching & Actor Ping-Pong scheduling now run
 * natively on the Scheme foundation (`server/actor-protocol/idwr-sparse-pager.ss`). */
void    *kont_metal_default_device(void);
void    *kont_metal_new_command_queue(void *mtl_dev);
void    *kont_metal_new_shared_buffer(void *mtl_dev, size_t len, void **out_ptr);
void     kont_metal_release_obj(void *obj);
void    *kont_metal_wrap_bytes_nocopy(void *page_aligned_ptr, size_t len);
uint64_t kont_metal_nocopy_gpu_addr(void *mtl_buf);
uint64_t kont_metal_nocopy_verify_fnv64(void *mtl_buf, size_t n_bytes);
void     kont_metal_release_nocopy(void *mtl_buf);
uint64_t kont_metal_device_allocated_bytes(void *mtl_dev);

/* Note (REQ-IDWR-108): Legacy per-component thick-C executors
 * `idwr_metal_moe_executor.c` (788L), `idwr_sliding_window_moe.c` (593L),
 * `idwr_cegar_microslice_cbf.c` (33L), and `idwr_depth_width_wavefront.c` (32L)
 * have been physically excised; `kont_idwr_darwin_vm_pressure_probe` lives in
 * `csrc/core/idwr_os_sidecar.c` and all orchestration runs in Scheme! */

/* Phase 29: Real Darwin Mach/sysctl Kernel Memory Pressure Sensor (`REQ-IDWR-26`).
 * out_u32_5: [0]=total_ram_mb, [1]=avail_ram_mb, [2]=kernel_pressure_level (1/2/4),
 *            [3]=proc_rss_mb, [4]=recommended_throttle_high (0/1). */
/* Zero-Copy Direct-File Metal 3 AMX MoE Executor (`csrc/core/idwr_zerocopy_file_moe.c`,
 * `REQ-IDWR-57`): executes full 30L/40L MoE models directly out of `PROT_READ | MAP_SHARED`
 * `MTLBuffer(bytesNoCopy)` slices over the `.gguf` file on NVMe with `0 B` `MAP_ANON` weight
 * slabs, `0 B` `pread` weight copies, and `0 B` CPU `memcpy`.
 *   mode = 0 (`ZC_MICRO_STREAM`): per-layer exact 16 KiB-aligned sub-file `bytesNoCopy` strata
 *            (`mtlAlloc < 64 MiB`, `phys_footprint < 64 MiB`).
 *   mode = 1 (`ZC_FULL_FILE_1CB`): 1 GiB + 16 MiB overlapping virtual file strata running
 *            ALL 30L/40L in ONE single Metal 3 AMX CommandBuffer. */
typedef struct kont_idwr_zerocopy_file_moe kont_idwr_zerocopy_file_moe_t;

kont_idwr_zerocopy_file_moe_t *kont_idwr_zerocopy_file_moe_open(kont_idwr_sparse_pager_t *pager,
                                                                uint32_t total_layers,
                                                                uint32_t batch_tokens,
                                                                uint32_t top_k,
                                                                uint32_t mode);
void kont_idwr_zerocopy_file_moe_close(kont_idwr_zerocopy_file_moe_t *zm);
int32_t kont_idwr_zerocopy_file_moe_run(kont_idwr_zerocopy_file_moe_t *zm,
                                        const uint32_t *layer_eids_flat,
                                        uint32_t top_k,
                                        uint32_t release_pages_after,
                                        double out_f64_6[6],
                                        uint64_t out_u64_12[12]);

/* Note (REQ-IDWR-106): `idwr_elastic_wavefront_moe.c` (628L) excised entirely;
 * `server/idwr-mesh/elastic-wavefront-moe.ss` runs 100% in AOT Scheme via
 * `scheme-wavefront-runtime.ss` over the razor-thin atomic HW primitives below. */

/* Distribution-Consistent Persistent Hot-Spine + Cost-Aware Elastic Wavefront MoE
 * (`csrc/core/idwr_spine_lda_wavefront.c`, `REQ-IDWR-60`): Tier-0 zero-copy Hot-Spine +
 * 1-CB multi-layer superblock fusion + Tier-1 E-Core cold stage + Analytic L2-LDA. */
typedef struct kont_idwr_spine_lda_wavefront kont_idwr_spine_lda_wavefront_t;

kont_idwr_spine_lda_wavefront_t *kont_idwr_spine_lda_open(kont_idwr_sparse_pager_t *pager,
                                                          uint32_t total_layers,
                                                          uint32_t wave_tokens,
                                                          uint32_t max_top_k,
                                                          uint32_t max_spine_per_layer);
int32_t kont_idwr_spine_lda_pin_layer_spine(kont_idwr_spine_lda_wavefront_t *ew,
                                            uint32_t layer_idx,
                                            const uint32_t *spine_eids,
                                            uint32_t n_eids);
int32_t kont_idwr_spine_lda_migrate_slot(kont_idwr_spine_lda_wavefront_t *ew,
                                         uint32_t layer_idx,
                                         uint32_t slot_idx,
                                         uint32_t new_eid,
                                         uint32_t cooldown_epochs,
                                         uint32_t emergency_crit,
                                         uint64_t out_u64_4[4]);
void kont_idwr_spine_lda_close(kont_idwr_spine_lda_wavefront_t *ew);

int32_t kont_idwr_darwin_vm_pressure_probe(uint32_t min_desktop_headroom_mb, uint32_t out_u32_5[5]);

/* Elastic Spine Breathing + Zero-Copy Row `token_embd` & Tiled `output.weight` LM-Head +
 * 4-Metric Honest Darwin Memory Audit (`csrc/core/idwr_zerocopy_head_and_breath.c`, `REQ-IDWR-63`). */
int32_t kont_idwr_memory_audit_4metric(kont_idwr_spine_lda_wavefront_t *ew,
                                       uint32_t min_headroom_mb,
                                       uint64_t out_u64_6[6]);
int32_t kont_idwr_spine_lda_breathe_slots(kont_idwr_spine_lda_wavefront_t *ew,
                                          uint32_t target_slots_per_layer,
                                          const uint32_t *expand_eids_l_s,
                                          uint32_t expand_stride,
                                          uint64_t out_u64_4[4]);
typedef struct kont_idwr_zc_embd_head kont_idwr_zc_embd_head_t;
void    kont_idwr_zc_embd_head_close(kont_idwr_zc_embd_head_t *zh);
int32_t kont_idwr_zc_embd_lookup_wave(kont_idwr_zc_embd_head_t *zh,
                                      const uint32_t *token_ids,
                                      uint32_t n_tokens,
                                      float *out_f32,
                                      uint32_t out_cap_elems,
                                      double out_f64_3[3],
                                      uint64_t out_u64_6[6]);
int32_t kont_idwr_zc_lm_head_tile_argmax(kont_idwr_zc_embd_head_t *zh,
                                         const float *hidden_f32,
                                         uint32_t hidden_len,
                                         uint32_t tile_mb,
                                         uint32_t n_threads,
                                         double out_f64_4[4],
                                         uint64_t out_u64_8[8]);
int32_t kont_idwr_zc_lm_head_neon_wave(kont_idwr_zc_embd_head_t *zh,
                                       const float *hidden_wave_f32,
                                       uint32_t wave_tokens,
                                       uint32_t tile_mb,
                                       uint32_t n_threads,
                                       uint32_t *out_argmax_ids,
                                       float *out_best_logits,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]);
int32_t kont_idwr_zc_lm_head_shortlist_neon(kont_idwr_zc_embd_head_t *zh,
                                            const float *hidden_wave_f32,
                                            uint32_t wave_tokens,
                                            uint32_t shortlist_start_id,
                                            uint32_t shortlist_count,
                                            uint32_t n_threads,
                                            uint32_t *out_argmax_ids,
                                            float *out_best_logits,
                                            double out_f64_4[4],
                                            uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_HEAD_H */
