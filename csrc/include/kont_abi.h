/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Unified Audited C11 Engine ABI (ADR-0002 & ADR-0006).
 * Single backend-agnostic, format-agnostic, lock-free native interface:
 *   1. Host topology & RSS telemetry
 *   2. SMP-safe off-heap COW KV/MLA/SSM slab arena & sequence handles
 *   3. Lock-free C11 acquire/release SPSC command ring buffer
 *   4. Arbitrary-size (128k-256k) Vocab Bitset Masking
 *   5. Universal Model Lifecycle & Pluggable Format Loader (`kont_model_load`)
 *   6. RadixTree Prefix Cache + Continuum TTL + Autellix PLAS Scheduler
 *   7. Lock-Free Stateless Tokenizer Plugin ABI (`kont_tok_ops_t`)
 *   8. Unified Pluggable Compute Engine, 6-Tuple 0-ULP Registry & Plan Hot-Swap
 */

#ifndef KONT_ABI_H
#define KONT_ABI_H

#include "kont_backend.h"
#include "kont_tensor.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_TIER_HBM  = 0,
    KONT_TIER_DRAM = 1,
    KONT_TIER_RDMA = 2
} kont_tier_t;

typedef enum {
    KONT_STATE_PAGED_KV     = 0,
    KONT_STATE_MLA_LATENT   = 1,
    KONT_STATE_SSM_SNAPSHOT = 2
} kont_state_kind_t;

typedef enum {
    KONT_LAYER_ATTN_GQA     = 0,
    KONT_LAYER_DELTANET_SSM = 1
} kont_layer_kind_t;

/* Parametric FFN/MoE gated activation kinds */
#define KONT_ACT_SWIGLU        0u
#define KONT_ACT_GEGLU_TANH    1u

/* Per-layer attention geometry flags (SWA / heterogeneous global head_dim / K=V) */
#define KONT_ALAYER_SWA        (1u << 0)
#define KONT_ALAYER_GLOBAL     (1u << 1)
#define KONT_ALAYER_K_EQ_V     (1u << 2)

typedef struct kont_ring        kont_ring_t;
typedef struct kont_seq         kont_seq_t;
typedef struct kont_offload_seq kont_offload_seq_t;
typedef struct kont_disk_store  kont_disk_store_t;
typedef struct kont_decode_ctx  kont_decode_ctx_t;
typedef struct kont_bitset     kont_bitset_t;
typedef struct kont_radix      kont_radix_t;
typedef struct kont_plas       kont_plas_t;
typedef struct kont_tokenizer  kont_tokenizer_t;

/* =========================================================================
 * 1. Host Topology & Active Default Backend Telemetry
 * ========================================================================= */
int      kont_backend_kind(void);
uint32_t kont_os_thread_bucket(void);
uint32_t kont_hw_pcore_count(void);
uint32_t kont_hw_ecore_count(void);
uint32_t kont_hw_total_cores(void);
uint32_t kont_hw_ram_mb(void);
uint64_t kont_hw_available_ram_bytes(void);
uint32_t kont_hw_vm_pressure_level(void);
uint32_t kont_hw_cacheline_bytes(void);
uint32_t kont_hw_l2_cache_kb(void);
uint64_t kont_process_rss_kb(void);
uint64_t kont_process_peak_rss_kb(void);

/* =========================================================================
 * 2. Off-Heap Linear KV/MLA/SSM Slab Arena (SMP-Safe C11 Atomic Refcounts)
 * ========================================================================= */
kont_arena_t *kont_arena_create(uint32_t max_blocks, uint32_t bytes_per_block);
void          kont_arena_destroy(kont_arena_t *arena);
int32_t       kont_slab_alloc(kont_arena_t *arena);
int32_t       kont_slab_retain(kont_arena_t *arena, int32_t block_id);
int32_t       kont_slab_release(kont_arena_t *arena, int32_t block_id);
uint32_t      kont_slab_refcount(kont_arena_t *arena, int32_t block_id);
int32_t       kont_slab_set_tier(kont_arena_t *arena, int32_t block_id, int32_t tier);
int32_t       kont_slab_get_tier(kont_arena_t *arena, int32_t block_id);
int32_t       kont_slab_set_state_kind(kont_arena_t *arena, int32_t block_id, int32_t state_kind);
int32_t       kont_slab_get_state_kind(kont_arena_t *arena, int32_t block_id);
uint32_t      kont_arena_live_blocks(kont_arena_t *arena);
uint32_t      kont_arena_peak_live_blocks(kont_arena_t *arena);
uint64_t      kont_arena_cow_copy_blocks(kont_arena_t *arena);
uint64_t      kont_arena_cow_copy_bytes(kont_arena_t *arena);
void          kont_arena_reset_stats(kont_arena_t *arena);
uint64_t      kont_arena_bench_cow_ops(uint32_t ops);

kont_seq_t   *kont_seq_create(kont_arena_t *arena, uint32_t max_blocks);
kont_seq_t   *kont_seq_fork(kont_seq_t *parent);
kont_seq_t   *kont_seq_fork_prefix(kont_seq_t *parent, uint32_t keep_blocks);
kont_seq_t   *kont_seq_clone_eager(kont_seq_t *parent);
int32_t       kont_seq_append_new_block(kont_seq_t *seq);
int32_t       kont_seq_ensure_writable_block(kont_seq_t *seq, uint32_t blk_idx);
uint32_t      kont_seq_block_count(const kont_seq_t *seq);
int32_t       kont_seq_block_at(const kont_seq_t *seq, uint32_t idx);
uint32_t      kont_seq_shared_prefix_blocks(const kont_seq_t *seq);
uint32_t      kont_seq_prefix_seg_refcount(const kont_seq_t *seq);
uint64_t      kont_arena_prefix_seg_live(kont_arena_t *arena);
int32_t       kont_seq_release_all(kont_seq_t *seq);
int           kont_seq_adopt(kont_seq_t *dst_seq, kont_seq_t *committed);
kont_offload_seq_t *kont_seq_offload_to_dram(kont_seq_t *seq);
kont_seq_t   *kont_seq_reserve_for_restore(kont_arena_t *arena, const kont_offload_seq_t *off, uint32_t max_blocks);
int32_t       kont_seq_copy_dram_into_reserved(kont_seq_t *dst_seq, const kont_offload_seq_t *off);
kont_seq_t   *kont_seq_restore_from_dram(kont_arena_t *arena, const kont_offload_seq_t *off, uint32_t max_blocks);
void          kont_offload_seq_destroy(kont_offload_seq_t *off);
uint32_t      kont_offload_seq_block_count(const kont_offload_seq_t *off);
uint32_t      kont_arena_dram_live_blocks(kont_arena_t *arena);
uint64_t      kont_arena_offloaded_blocks(kont_arena_t *arena);
uint64_t      kont_arena_restored_blocks(kont_arena_t *arena);
void          kont_arena_set_dram_pool_config(kont_arena_t *arena, int32_t enabled, uint32_t cap_blocks);
uint32_t      kont_arena_trim_dram_pool(kont_arena_t *arena);
uint32_t      kont_arena_dram_pool_alloc_blocks(kont_arena_t *arena);
uint32_t      kont_arena_dram_pool_free_blocks(kont_arena_t *arena);
uint64_t      kont_arena_dram_pool_hits(kont_arena_t *arena);
uint64_t      kont_arena_dram_pool_misses(kont_arena_t *arena);
int32_t       kont_verify_dram_pool_reuse_0ulp(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles);
uint64_t      kont_bench_dram_pool_cycles(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles, int32_t pooled);
void          kont_arena_set_dram_cow_dedup(kont_arena_t *arena, int32_t enabled);
uint64_t      kont_arena_dram_dedup_offload_hits(kont_arena_t *arena);
uint64_t      kont_arena_dram_reconverge_restore_hits(kont_arena_t *arena);
uint32_t      kont_offload_seq_restore_new_hbm_blocks(kont_arena_t *arena, const kont_offload_seq_t *off);
int32_t       kont_verify_cow_dram_dedup_0ulp(uint32_t n_siblings, uint32_t shared_blocks,
                                              uint32_t priv_blocks, uint32_t block_bytes, uint32_t cycles);
uint64_t      kont_bench_cow_dram_dedup(uint32_t n_siblings, uint32_t shared_blocks,
                                        uint32_t priv_blocks, uint32_t block_bytes,
                                        uint32_t cycles, int32_t dedup_on);
/* ADR-0013 Stage 3A (Quint Spec #23 & Lean Thms 75--77): Sliced Pipelined HBM<->DRAM Primitives */
kont_offload_seq_t *kont_seq_offload_begin(kont_seq_t *seq);
int32_t       kont_seq_offload_copy_slice(kont_offload_seq_t *off, const kont_seq_t *seq,
                                          uint32_t start_blk, uint32_t count);
int32_t       kont_seq_offload_commit(kont_offload_seq_t *off, kont_seq_t *seq);
int32_t       kont_seq_copy_dram_slice(kont_seq_t *dst_seq, const kont_offload_seq_t *off,
                                       uint32_t start_blk, uint32_t count);
int32_t       kont_verify_sliced_kv_tiering_0ulp(uint32_t n_siblings, uint32_t shared_blocks,
                                                 uint32_t priv_blocks, uint32_t block_bytes,
                                                 uint32_t slice_blocks);
/* ADR-0017 (Quint Spec #25 & Lean Thms 83--86): Tier-3 Content-Addressed Persistent Disk KV Store */
kont_disk_store_t *kont_disk_store_create(const char *root_dir,
                                          uint64_t max_bytes,
                                          uint32_t bytes_per_block,
                                          uint32_t tokens_per_block,
                                          uint32_t kv_dtype,
                                          uint32_t state_kind,
                                          int32_t do_fsync);
void          kont_disk_store_destroy(kont_disk_store_t *ds);
int32_t       kont_disk_store_put_seq_prefix(kont_disk_store_t *ds,
                                             const kont_seq_t *seq,
                                             const uint32_t *tokens,
                                             uint32_t n_tokens,
                                             const char *domain_key);
kont_seq_t   *kont_disk_store_load_prefix(kont_disk_store_t *ds,
                                          kont_arena_t *arena,
                                          uint32_t max_blocks,
                                          const uint32_t *tokens,
                                          uint32_t n_tokens,
                                          const char *domain_key,
                                          uint32_t *out_loaded_blocks);
void          kont_sha256_hash_bytes(const uint8_t *buf, size_t len, uint8_t out_32[32]);
int32_t       kont_disk_store_derive_chain_keys(const kont_disk_store_t *ds,
                                                const uint32_t *tokens,
                                                uint32_t n_tokens,
                                                const char *domain_key,
                                                uint8_t *out_keys_32,
                                                uint32_t max_blocks);
int32_t       kont_disk_store_put_block_keyed(kont_disk_store_t *ds,
                                              const kont_seq_t *seq,
                                              uint32_t blk_idx,
                                              const uint8_t key[32]);
int32_t       kont_disk_store_load_block_keyed(kont_disk_store_t *ds,
                                               kont_arena_t *arena,
                                               const uint8_t key[32]);
kont_seq_t   *kont_seq_assemble_from_blocks(kont_arena_t *arena,
                                            uint32_t max_blocks,
                                            const int32_t *bids,
                                            uint32_t n_blocks);
uint64_t      kont_disk_store_used_bytes(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_max_bytes(const kont_disk_store_t *ds);
uint32_t      kont_disk_store_entry_count(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_put_blocks(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_hit_blocks(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_miss_lookups(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_dedup_skips(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_evictions(const kont_disk_store_t *ds);
uint64_t      kont_disk_store_corrupt_rejects(const kont_disk_store_t *ds);
int32_t       kont_verify_tier3_disk_kv_0ulp(const char *backend_name);

/* Crash-Safe POSIX Atomic Monotonic Coordinator Epoch Ledger (`write`+`fsync`+`rename`). */
int64_t       kont_epoch_ledger_read(const char *path);
int64_t       kont_epoch_ledger_persist(const char *path, uint64_t new_epoch);

/* =========================================================================
 * 3. Lock-Free C11 Atomic SPSC Host<->Device Command RingBuffer (32B slots)
 * ========================================================================= */
kont_ring_t  *kont_ring_create(uint32_t capacity_pow2);
void          kont_ring_destroy(kont_ring_t *ring);
int32_t       kont_ring_enqueue(kont_ring_t *ring, uint64_t opcode, uint64_t cont_id, uint64_t block_id);
int64_t       kont_ring_dequeue_checksum(kont_ring_t *ring);
uint64_t      kont_ring_fence_epoch(kont_ring_t *ring);
uint64_t      kont_ring_current_epoch(kont_ring_t *ring);
uint64_t      kont_ring_bench_c(uint32_t ops);

/* =========================================================================
 * 4. 0-ULP Reference Verifiers & Arbitrary-Size Vocab Bitset Masking
 * ========================================================================= */
int32_t       kont_verify_batch_invariance_f32(uint32_t hidden_dim, uint32_t batch_size);
int32_t       kont_verify_batch_gemm_invariance_f32(uint32_t dim, uint32_t batch_size);

kont_bitset_t *kont_bitset_create(uint32_t vocab_size);
void           kont_bitset_destroy(kont_bitset_t *bs);
void           kont_bitset_clear_all(kont_bitset_t *bs);
void           kont_bitset_set_all(kont_bitset_t *bs);
void           kont_bitset_allow(kont_bitset_t *bs, uint32_t token_id);
void           kont_bitset_ban(kont_bitset_t *bs, uint32_t token_id);
void           kont_bitset_intersect(kont_bitset_t *dst, const kont_bitset_t *a, const kont_bitset_t *b);
int32_t        kont_bitset_intersect_nonempty(kont_bitset_t *dst, const kont_bitset_t *a, const kont_bitset_t *b);
int32_t        kont_bitset_has_any(const kont_bitset_t *bs);
uint32_t       kont_bitset_popcount(const kont_bitset_t *bs);
int32_t        kont_bitset_allows(const kont_bitset_t *bs, int32_t token_id);
int32_t        kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size);
uint64_t       kont_bitset_bench_152k(uint32_t iters);

/* =========================================================================
 * 5. Universal Model Lifecycle, Pluggable Format Loader & Batch Staging
 * ========================================================================= */
kont_model_t *kont_model_create(uint32_t n_layers, uint32_t hidden_dim,
                                uint32_t n_heads, uint32_t n_kv_heads,
                                uint32_t ffn_dim, uint32_t vocab_size,
                                uint32_t tokens_per_block, uint64_t seed);
kont_model_t *kont_model_load(const char *path, const char *format_name,
                              const char *dtype_name, uint32_t tokens_per_block);
void          kont_model_destroy(kont_model_t *model);
typedef enum {
    KONT_MOE_ROUTE_SOFTMAX      = 0,
    KONT_MOE_ROUTE_SIGMOID_BIAS = 1
} kont_moe_routing_t;

uint32_t      kont_model_kv_block_bytes(const kont_model_t *model);
uint32_t      kont_kv_slot_bytes(uint32_t kv_dim, uint32_t kv_dtype);
uint32_t      kont_mla_slot_bytes(uint32_t latent_dim, uint32_t kv_dtype);
uint32_t      kont_model_kv_dtype(const kont_model_t *model);
int32_t       kont_model_set_kv_dtype(kont_model_t *model, int32_t kv_dtype);
kont_model_t *kont_model_create_mla_moe(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t kv_lora_rank,
                                        uint32_t qk_nope_dim, uint32_t qk_rope_dim,
                                        uint32_t n_routed_experts, uint32_t n_experts_per_tok,
                                        uint32_t moe_ffn_dim, uint32_t shared_ffn_dim,
                                        uint32_t vocab_size, uint32_t tokens_per_block,
                                        uint64_t seed);
kont_model_t *kont_model_create_gqa_moe(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t n_kv_heads,
                                        uint32_t has_qk_norm, uint32_t n_routed_experts,
                                        uint32_t n_experts_per_tok, uint32_t moe_ffn_dim,
                                        uint32_t shared_ffn_dim, uint32_t vocab_size,
                                        uint32_t tokens_per_block, uint64_t seed);
int32_t       kont_model_set_mla_sparse_topk_blocks(kont_model_t *model, uint32_t topk_blocks);
int32_t       kont_model_set_moe_routing_kind(kont_model_t *model, uint32_t routing_kind);
uint32_t      kont_model_mla_latent_dim(const kont_model_t *model);
uint32_t      kont_model_mla_sparse_topk_blocks(const kont_model_t *model);
uint32_t      kont_model_n_routed_experts(const kont_model_t *model);
uint32_t      kont_model_n_experts_per_tok(const kont_model_t *model);
uint32_t      kont_model_moe_routing_kind(const kont_model_t *model);
int32_t       kont_verify_mla_moe_0ulp(const char *backend_name);
int32_t       kont_verify_mla_moe_gguf_0ulp(const char *backend_name);
int32_t       kont_model_save_safetensors_dir(const kont_model_t *model, const char *out_dir, int32_t target_dtype);
int32_t       kont_verify_mla_moe_safetensors_0ulp(const char *backend_name);
int32_t       kont_model_save_safetensors_fp8_block_dir(const kont_model_t *model, const char *out_dir,
                                                        uint32_t block_r, uint32_t block_c);
int32_t       kont_verify_fp8_block_scale_0ulp(const char *backend_name);
double        kont_bench_mla_moe_ms(const char *backend_name, int32_t is_mla,
                                    int32_t target_dtype, uint32_t n_steps);
int32_t       kont_emit_mla_moe_e2e_fixture(const char *kind, const char *out_dir, int32_t target_dtype);
/* ADR-0025 (Quint Spec #33 & Lean Thms 116--119): Hybrid Gated DeltaNet SSM + GQA + Sparse MoE */
kont_model_t *kont_model_create_hybrid_ssm(uint32_t n_layers, uint32_t hidden_dim,
                                           uint32_t n_heads, uint32_t n_kv_heads,
                                           uint32_t has_qk_norm,
                                           uint32_t ssm_n_heads, uint32_t ssm_head_k_dim,
                                           uint32_t ssm_head_v_dim, uint32_t ssm_conv_kernel,
                                           const char *layer_schedule,
                                           uint32_t n_routed_experts, uint32_t n_experts_per_tok,
                                           uint32_t moe_ffn_dim, uint32_t shared_ffn_dim,
                                           uint32_t vocab_size, uint32_t tokens_per_block,
                                           uint64_t seed);
uint32_t      kont_model_ssm_n_heads(const kont_model_t *model);
uint32_t      kont_model_ssm_head_k_dim(const kont_model_t *model);
uint32_t      kont_model_ssm_head_v_dim(const kont_model_t *model);
uint32_t      kont_model_ssm_conv_kernel(const kont_model_t *model);
uint32_t      kont_model_ssm_n_layers(const kont_model_t *model);
uint32_t      kont_model_logical_cache_slots(const kont_model_t *model);
uint32_t      kont_model_loop_passes(const kont_model_t *model);
uint32_t      kont_model_loop_max_passes(const kont_model_t *model);
uint32_t      kont_model_loop_core_start(const kont_model_t *model);
uint32_t      kont_model_loop_core_end(const kont_model_t *model);
int32_t       kont_model_attach_synthetic_looped_adapter(kont_model_t *model,
                                                         uint32_t core_start, uint32_t core_end,
                                                         uint32_t max_passes, uint32_t active_passes,
                                                         uint32_t entry_rank, uint32_t mixer_rank,
                                                         uint32_t lora_rank, float lora_alpha,
                                                         uint32_t coda_lora_layers,
                                                         float loop_cd_omega,
                                                         int32_t zero_init, uint64_t seed);
int32_t       kont_model_load_looped_adapter(kont_model_t *model, const char *safetensors_path,
                                             uint32_t core_start, uint32_t core_end,
                                             uint32_t max_passes, uint32_t active_passes,
                                             float lora_alpha, uint32_t coda_lora_layers,
                                             float loop_cd_omega);
int32_t       kont_model_set_loop_passes(kont_model_t *model, uint32_t active_passes);
int32_t       kont_model_set_loop_cd(kont_model_t *model, float omega, uint32_t ref_first, uint32_t rms_match);
int32_t       kont_model_set_hadamard(kont_model_t *model, uint32_t block_size, const float *signs);
int32_t       kont_fwht_f32(const float *x, const float *signs, float *out,
                            uint32_t B, uint32_t width, uint32_t block, int32_t inverse);
int32_t       kont_ptq1_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                             float *out_dequant, uint32_t n_elems);
int32_t       kont_mxfp4_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                              float *out_dequant, uint32_t n_blocks);
int32_t       kont_q8_0_kv_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                                float *out_dequant, uint32_t n_blocks);
int32_t       kont_fp8_e4m3_pack_dequant_f32(const float *src, uint8_t *out_packed,
                                             float *out_dequant, uint32_t n_elems);
int32_t       kont_fp8_e4m3_dequant_u8_f32(const uint8_t *src_u8, float *out_dequant,
                                           uint32_t n_elems);
int32_t       kont_fp8_2d_block_matvec_f32(const uint8_t *w_fp8, const float *scale_inv,
                                           const float *x, float *out_y,
                                           uint32_t rows, uint32_t cols,
                                           uint32_t br, uint32_t bc);
int32_t       kont_prefix_block_hashes_s32(const int32_t *toks, uint32_t n_toks,
                                           uint32_t tpb, uint64_t scope_salt,
                                           uint64_t *out_hashes);
int32_t       kont_core_ops_eval_f32(uint32_t op_kind, const float *a, const float *b,
                                     float *out, uint32_t n, uint32_t rope_dim,
                                     uint32_t pos, float param);
int32_t       kont_looped_cd_hidden_eval_f32(const float *s_final, const float *s_ref,
                                             float *out, uint32_t B, uint32_t H,
                                             float omega, uint32_t rms_match);
double        kont_bench_ptq1_gemm_gbs(const char *backend_name, int32_t dtype_int,
                                       uint32_t dim, uint32_t batch_size, uint32_t iters);
int32_t       kont_verify_looped_ptq1_0ulp(const char *backend_name);
uint32_t      kont_model_layer_kind(const kont_model_t *model, uint32_t layer_idx);
uint32_t      kont_model_ssm_snapshot_bytes(const kont_model_t *model);
int32_t       kont_model_set_weight_mem_mode(kont_model_t *model, uint32_t mode);
uint32_t      kont_model_weight_mem_mode(const kont_model_t *model);
uint64_t      kont_model_mmap_bytes(const kont_model_t *model);
int32_t       kont_model_set_ssm_pool_config(kont_model_t *model, uint32_t state_mode, uint32_t decoupled);
uint32_t      kont_model_ssm_pool_slot_bytes(const kont_model_t *model);
uint32_t      kont_model_ssm_state_mode(const kont_model_t *model);
uint32_t      kont_model_ssm_decoupled(const kont_model_t *model);
int32_t       kont_arena_attach_ssm_pool(kont_arena_t *arena, uint32_t max_ssm_slots, uint32_t ssm_slot_bytes);
uint32_t      kont_arena_ssm_live_slots(const kont_arena_t *arena);
uint32_t      kont_arena_ssm_capacity(const kont_arena_t *arena);
uint64_t      kont_arena_ssm_inplace_borrows(void);
int32_t       kont_seq_ssm_is_sole_owner(const kont_seq_t *seq);
int32_t       kont_seq_take_sole_ssm_slot(kont_seq_t *child, kont_seq_t *parent);
int32_t       kont_seq_restore_ssm_slot(kont_seq_t *dst, kont_seq_t *src);
void          kont_engine_reclaim_idle_gpu_mem(kont_engine_t *eng);
uint64_t      kont_engine_q2t_mmap_bytes(const kont_engine_t *eng);
uint64_t      kont_engine_mmap_resident_kb(const kont_engine_t *eng);
uint64_t      kont_engine_mmap_extent_kb(const kont_engine_t *eng);
uint64_t      kont_engine_mmap_resident_bounded_kb(const kont_engine_t *eng, uint64_t other_kb,
                                                   uint64_t reclaim_kb, uint64_t soft_kb,
                                                   uint64_t hard_kb, uint64_t crit_kb);
uint32_t      kont_mincore_last_chunks_probed(void);
uint32_t      kont_mincore_last_chunks_total(void);
uint64_t      kont_engine_advise_cold_weights(kont_engine_t *eng, int32_t level);
uint64_t      kont_engine_looped_zero_copy_bytes(const kont_engine_t *eng);
uint64_t      kont_batch_looped_prelude_skips(const kont_batch_ctx_t *bc);
/* Wave B2: Zero-Extra-RAM T=1->T=3 Self-Speculation, SRFI-226 Dynamic Depth & Optional MTP Head */
uint32_t      kont_model_has_mtp_head(const kont_model_t *model);
int32_t       kont_model_attach_synthetic_mtp_head(kont_model_t *model, uint64_t seed);
int32_t       kont_engine_row_confidence_f32(const kont_engine_t *eng, uint32_t batch_idx,
                                             int32_t *out_top1_id, float *out_top1_prob,
                                             float *out_margin, float *out_entropy);
int32_t       kont_engine_looped_self_spec_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok,
                                                uint32_t draft_passes, uint32_t draft_w,
                                                float draft_min_margin,
                                                const int32_t *prefill_drafts,
                                                uint32_t prefill_draft_len,
                                                const kont_bitset_t *mask,
                                                int32_t deterministic_gemm,
                                                int32_t *out_accepted_tokens,
                                                uint32_t *out_drafted_count);
int32_t       kont_engine_dynamic_depth_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                             kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok,
                                             uint32_t target_passes, uint32_t window_w,
                                             float margin_thresh, float prob_thresh,
                                             const kont_bitset_t *mask,
                                             int32_t deterministic_gemm,
                                             int32_t *out_tokens,
                                             uint32_t *out_used_passes,
                                             uint32_t *out_escalated,
                                             float *out_min_margin);
int32_t       kont_verify_looped_self_spec_0ulp(const char *backend_name);
int32_t       kont_verify_hybrid_ssm_0ulp(const char *backend_name);
int32_t       kont_verify_hybrid_ssm_gguf_0ulp(const char *backend_name);
int32_t       kont_emit_hybrid_ssm_e2e_fixture(const char *out_dir, int32_t target_dtype);
/* ADR-0026 (Quint Spec #34 & Lean Thms 120--123): Speculative SSM Step-Ring, Safetensors & CUDA Parity */
int32_t       kont_verify_hybrid_ssm_spec_0ulp(const char *backend_name);
int32_t       kont_model_save_hybrid_ssm_safetensors_dir(const kont_model_t *model,
                                                         const char *out_dir,
                                                         int32_t target_dtype,
                                                         int32_t split_qkv,
                                                         int32_t per_expert_moe);
int32_t       kont_verify_hybrid_ssm_safetensors_0ulp(const char *backend_name);
/* ADR-0031 (Quint Spec #39 & Lean Thms 132--135): Hybrid SSM Parametric 2D Block-Scaled FP8 */
int32_t       kont_model_save_hybrid_ssm_fp8_block_dir(const kont_model_t *model,
                                                       const char *out_dir,
                                                       uint32_t block_r, uint32_t block_c,
                                                       int32_t split_qkv, int32_t per_expert_moe);
int32_t       kont_verify_hybrid_ssm_fp8_block_0ulp(const char *backend_name);
int32_t       kont_emit_hybrid_ssm_fp8_block_e2e_fixture(const char *out_dir,
                                                         uint32_t block_r, uint32_t block_c,
                                                         int32_t split_qkv, int32_t per_expert_moe);
/* ADR-0031 (Quint Spec #39 & Lean Thms 140--143): Full-Stack 9-Dtype OCP Microscaling MXFP4 */
int32_t       kont_model_save_mxfp4_safetensors_dir(const kont_model_t *model, const char *dir_path);
int32_t       kont_model_save_mixed_frontier_safetensors_dir(const kont_model_t *model, const char *dir_path,
                                                             uint32_t fp8_br, uint32_t fp8_bc);
int32_t       kont_verify_mxfp4_e2e_0ulp(const char *backend_name);
int32_t       kont_verify_mixed_precision_frontier_0ulp(const char *backend_name);
int32_t       kont_bench_mixed_precision_frontier(const char *backend_name);
int32_t       kont_verify_cpu_simd_frontier_0ulp(void);
int32_t       kont_verify_frontier_metal_fusion_0ulp(void);
int32_t       kont_emit_mxfp4_e2e_fixture(const char *out_dir, int32_t emit_gguf);
double        kont_bench_hybrid_ssm_spec_ms(const char *backend_name,
                                            int32_t weight_dtype,
                                            uint32_t draft_w,
                                            uint32_t ctx_len,
                                            uint32_t decode_steps,
                                            int32_t *out_accepted_total,
                                            int32_t *out_parity_ok);
/* Hybrid SSM column-tiled SIMD CPU, zero-churn scratch & Metal Lineage-GQA conformance/benchmark */
int32_t       kont_verify_hybrid_ssm_simd_lineage_0ulp(const char *backend_name);
double        kont_bench_hybrid_ssm_simd_lineage_ms(const char *backend_name,
                                                    int32_t mode,
                                                    uint32_t batch_size,
                                                    uint32_t shared_ctx,
                                                    uint32_t n_iters,
                                                    uint64_t *slabs_saved_out);
uint32_t      kont_model_tokens_per_block(const kont_model_t *model);
uint32_t      kont_model_n_layers(const kont_model_t *model);
uint32_t      kont_model_hidden_dim(const kont_model_t *model);
uint32_t      kont_model_head_dim(const kont_model_t *model);
uint32_t      kont_model_vocab_size(const kont_model_t *model);
uint32_t      kont_model_weight_dtype(const kont_model_t *model);
uint32_t      kont_model_state_kind(const kont_model_t *model);
/* ADR-0031 (Quint Spec #39 & Lean Thms 136--137): Canonical State-Aware Prefix-Boundary Contract */
uint32_t      kont_model_prefix_align_pos(const kont_model_t *model, uint32_t best_lcp, uint32_t plen);
uint32_t      kont_model_prefix_keep_blocks(const kont_model_t *model, uint32_t prefix_tokens);
uint32_t      kont_model_prefix_publish_tokens(const kont_model_t *model, uint32_t raw_tok_len);
const char   *kont_model_arch_name(const kont_model_t *model);
const char   *kont_model_name(const kont_model_t *model);
uint32_t      kont_model_has_qk_norm(const kont_model_t *model);
int32_t       kont_model_set_ffn_act_kind(kont_model_t *model, uint32_t act_kind);
uint32_t      kont_model_ffn_act_kind(const kont_model_t *model);
uint32_t      kont_model_sliding_window(const kont_model_t *model);
uint32_t      kont_model_global_head_dim(const kont_model_t *model);
uint32_t      kont_model_attention_k_eq_v(const kont_model_t *model);
int32_t       kont_model_configure_attn_geometry(kont_model_t *model,
                                                 uint32_t sliding_window,
                                                 uint32_t global_head_dim,
                                                 uint32_t attention_k_eq_v,
                                                 float global_rope_theta,
                                                 uint32_t global_rope_dim,
                                                 uint32_t global_period);
int32_t       kont_model_enable_sandwich_norms(kont_model_t *model, uint32_t seed_non_unit);
int32_t       kont_model_set_scalar_controls(kont_model_t *model, float embed_scale,
                                             float attn_logit_softcap, float final_logit_softcap);
float         kont_model_embed_scale(const kont_model_t *model);
float         kont_model_attn_logit_softcap(const kont_model_t *model);
float         kont_model_final_logit_softcap(const kont_model_t *model);

int32_t       kont_model_save_safetensors(const kont_model_t *model, const char *path);
kont_model_t *kont_model_load_safetensors(const char *path,
                                          uint32_t n_layers, uint32_t hidden_dim,
                                          uint32_t n_heads, uint32_t n_kv_heads,
                                          uint32_t ffn_dim, uint32_t vocab_size,
                                          uint32_t tokens_per_block);
int32_t       kont_verify_safetensors_roundtrip(const char *path);
int32_t       kont_model_save_gguf(const kont_model_t *model, const char *path, int32_t target_dtype);
int32_t       kont_verify_gguf_roundtrip(const char *path, int32_t target_dtype);
int32_t       kont_verify_qwen3_qk_norm_parity(const char *backend_name);
int32_t       kont_verify_kv_quant_0ulp(const char *backend_name);

kont_decode_ctx_t *kont_decode_ctx_create(const kont_model_t *model, uint32_t max_seq_len);
void               kont_decode_ctx_destroy(kont_decode_ctx_t *ctx);
int32_t            kont_model_decode_step(const kont_model_t *model,
                                          kont_decode_ctx_t *ctx,
                                          kont_seq_t *seq,
                                          uint32_t pos,
                                          int32_t token_id,
                                          uint64_t allowed_mask_lo);

kont_batch_ctx_t *kont_batch_ctx_create(const kont_model_t *model,
                                        uint32_t max_batch, uint32_t max_seq_len);
void              kont_batch_ctx_destroy(kont_batch_ctx_t *bctx);
void              kont_batch_reset(kont_batch_ctx_t *bctx);
int32_t           kont_batch_ensure_spec_ssm_ring(kont_batch_ctx_t *bctx, const kont_model_t *model, uint32_t rows);
void              kont_batch_set_spec_ssm_capture(kont_batch_ctx_t *bctx, int32_t enable);
uint64_t          kont_batch_advise_spec_ssm_ring_idle(kont_batch_ctx_t *bctx, const kont_model_t *model, uint32_t keep_rows);
int32_t           kont_hybrid_ssm_commit_spec_row(const kont_model_t *model, kont_seq_t *seq,
                                                  uint32_t blk_idx, const kont_batch_ctx_t *bctx,
                                                  uint32_t row_idx);
int32_t           kont_batch_push(kont_batch_ctx_t *bctx, kont_seq_t *seq,
                                  uint32_t pos, int32_t token_id,
                                  const kont_bitset_t *mask);
int32_t           kont_batch_push_ex(kont_batch_ctx_t *bctx, kont_seq_t *seq,
                                     uint32_t pos, int32_t token_id,
                                     const kont_bitset_t *mask, int32_t want_logits);
int32_t           kont_verify_selective_logits_0ulp(const char *backend_name);
int32_t           kont_verify_dual_slot_logits_overlap_0ulp(const char *backend_name);
int32_t           kont_verify_adaptive_chunk_0ulp_and_lazy_scratch(const char *backend_name);
int32_t           kont_verify_two_tier_offload_0ulp(const char *backend_name);
int32_t           kont_verify_async_prefetch_0ulp(const char *backend_name);
int32_t           kont_batch_exec(const kont_model_t *model,
                                  kont_batch_ctx_t *bctx,
                                  int32_t deterministic_gemm);
int32_t           kont_batch_result_token(const kont_batch_ctx_t *bctx, uint32_t idx);
uint32_t          kont_batch_size(const kont_batch_ctx_t *bctx);

int32_t           kont_verify_cow_tree_decode(uint32_t n_layers, uint32_t hidden_dim, uint32_t vocab_size);
int32_t           kont_verify_partial_block_cow_isolation(void);

#ifdef __cplusplus
}
#endif

#include "kont_abi_kv_lineage.h"
#include "kont_abi_eval_slice.h"
#include "kont_abi_spec_tree.h"

#endif /* KONT_ABI_H */
