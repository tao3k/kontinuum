/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Audited C11 + Apple Accelerate + Metal GPU Native Substrate (ADR-0002).
 * Direct Gambit-C <-> C11/BLAS/GPU ABI with zero Rust/Tokio sidecar:
 *   1. Cache-line-aligned, 12-core SMP-safe off-heap linear KV/MLA/SSM slab arena
 *      with C11 atomic refcounts and O(1) COW sequence fork/release
 *   2. Lock-free C11 acquire/release SPSC Host<->GPU command ring buffer
 *   3. 0-ULP batch-invariant deterministic FP32/FP16 RMSNorm & fixed-tile GEMM verifiers
 *   4. Arbitrary-size (128k–256k) Vocab Bitset Masking (XGrammar-aligned)
 *   5. Continuous Batching Multi-Layer Transformer Engine (`cblas_sgemm` AMX/BLAS
 *      + Apple Silicon Metal Unified Memory GPU) directly over off-heap COW KV slabs
 *      + C11 POSIX `mmap` HuggingFace `safetensors` v1 (F32/F16/BF16, Qwen2.5/Llama)
 *   6. Fast-Path C11 RadixTree Prefix Cache + Continuum Tool-Aware TTL Pinning
 *      + Autellix PLAS (Program-Level Attained Service) Scheduler
 *   7. Native C11 HuggingFace `tokenizer.json` Byte-Level BPE Tokenizer
 */

#ifndef KONTINUUM_SUBSTRATE_H
#define KONTINUUM_SUBSTRATE_H

#include <stdint.h>
#include <stddef.h>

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
    KONT_BACKEND_CPU_C11    = 0,
    KONT_BACKEND_ACCELERATE = 1,
    KONT_BACKEND_METAL      = 2,
    KONT_BACKEND_CUDA_VMM   = 3
} kont_backend_kind_t;

typedef struct kont_arena      kont_arena_t;
typedef struct kont_ring       kont_ring_t;
typedef struct kont_seq        kont_seq_t;
typedef struct kont_model      kont_model_t;
typedef struct kont_decode_ctx kont_decode_ctx_t;
typedef struct kont_bitset     kont_bitset_t;
typedef struct kont_batch_ctx  kont_batch_ctx_t;
typedef struct kont_radix      kont_radix_t;
typedef struct kont_plas       kont_plas_t;
typedef struct kont_metal_ctx  kont_metal_ctx_t;
typedef struct kont_tokenizer  kont_tokenizer_t;
typedef struct kont_offload_seq kont_offload_seq_t;

/* Query active compiled backend kind. */
int kont_backend_kind(void);
/* Zero-allocation OS thread hash bucket (0..63) for SMP worker utilization telemetry. */
uint32_t kont_os_thread_bucket(void);
/* Host hardware topology probes (P-cores, E-cores, total cores, RAM, cacheline, L2 cache)
 * and live/peak process resident memory telemetry (in KiB). */
uint32_t kont_hw_pcore_count(void);
uint32_t kont_hw_ecore_count(void);
uint32_t kont_hw_total_cores(void);
uint32_t kont_hw_ram_mb(void);
uint32_t kont_hw_cacheline_bytes(void);
uint32_t kont_hw_l2_cache_kb(void);
uint64_t kont_process_rss_kb(void);
uint64_t kont_process_peak_rss_kb(void);

/* =========================================================================
 * 1. Off-Heap Linear KV/MLA/SSM Slab Arena (SMP-Safe C11 Atomic Refcounts)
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

/* COW Sequence Handle: tracks physical slab IDs for a continuation branch. */
kont_seq_t   *kont_seq_create(kont_arena_t *arena, uint32_t max_blocks);
kont_seq_t   *kont_seq_fork(kont_seq_t *parent);
/* Eager non-COW deep clone (allocates fresh slabs and memcpy's full KV payload) for baseline comparison. */
kont_seq_t   *kont_seq_clone_eager(kont_seq_t *parent);
int32_t       kont_seq_append_new_block(kont_seq_t *seq);
/* Ensure block `blk_idx` exists and has exclusive write ownership (`refcount == 1`),
 * splitting a shared partial block via single-slab COW memcpy when `refcount > 1`. */
int32_t       kont_seq_ensure_writable_block(kont_seq_t *seq, uint32_t blk_idx);
uint32_t      kont_seq_block_count(const kont_seq_t *seq);
int32_t       kont_seq_block_at(const kont_seq_t *seq, uint32_t idx);
int32_t       kont_seq_release_all(kont_seq_t *seq);

/* Two-Tier KV Slab Offload & Transparent Restore (HBM Metal Arena <-> Host DRAM).
 * `kont_seq_offload_to_dram` copies all slabs into host DRAM and releases every
 * HBM refcount (`seq` is consumed); `kont_seq_restore_from_dram` allocates fresh
 * HBM slabs and copies exact FP16 KV bytes back with 0-ULP parity. */
kont_offload_seq_t *kont_seq_offload_to_dram(kont_seq_t *seq);
kont_seq_t         *kont_seq_restore_from_dram(kont_arena_t *arena,
                                               const kont_offload_seq_t *off,
                                               uint32_t max_blocks);
void                kont_offload_seq_destroy(kont_offload_seq_t *off);
uint32_t            kont_offload_seq_block_count(const kont_offload_seq_t *off);
uint32_t            kont_arena_dram_live_blocks(kont_arena_t *arena);
uint64_t            kont_arena_offloaded_blocks(kont_arena_t *arena);
uint64_t            kont_arena_restored_blocks(kont_arena_t *arena);

/* =========================================================================
 * 2. Lock-Free C11 Atomic SPSC Host<->GPU Command RingBuffer (32B slots)
 * ========================================================================= */
kont_ring_t  *kont_ring_create(uint32_t capacity_pow2);
void          kont_ring_destroy(kont_ring_t *ring);
int32_t       kont_ring_enqueue(kont_ring_t *ring, uint64_t opcode, uint64_t cont_id, uint64_t block_id);
int64_t       kont_ring_dequeue_checksum(kont_ring_t *ring);
uint64_t      kont_ring_fence_epoch(kont_ring_t *ring);
uint64_t      kont_ring_current_epoch(kont_ring_t *ring);
uint64_t      kont_ring_bench_c(uint32_t ops);

/* =========================================================================
 * 3. 0-ULP Batch-Invariant Deterministic RMSNorm & Fixed-Tile GEMM Verifiers
 * ========================================================================= */
int32_t       kont_verify_batch_invariance_f32(uint32_t hidden_dim, uint32_t batch_size);
int32_t       kont_verify_batch_gemm_invariance_f32(uint32_t dim, uint32_t batch_size);

/* =========================================================================
 * 4. Arbitrary-Size (128k–256k) Vocab Bitset Masking (XGrammar-Aligned)
 * ========================================================================= */
kont_bitset_t *kont_bitset_create(uint32_t vocab_size);
void           kont_bitset_destroy(kont_bitset_t *bs);
void           kont_bitset_clear_all(kont_bitset_t *bs);
void           kont_bitset_set_all(kont_bitset_t *bs);
void           kont_bitset_allow(kont_bitset_t *bs, uint32_t token_id);
void           kont_bitset_ban(kont_bitset_t *bs, uint32_t token_id);
void           kont_bitset_intersect(kont_bitset_t *dst, const kont_bitset_t *a, const kont_bitset_t *b);
uint32_t       kont_bitset_popcount(const kont_bitset_t *bs);
uint64_t       kont_bitset_bench_152k(uint32_t iters);

/* =========================================================================
 * 5. Multi-Layer Transformer Decode Engine (Single-Step & Continuous Batching
 *    GEMM via Apple Accelerate AMX `cblas_sgemm` + C11 POSIX `mmap` safetensors)
 * ========================================================================= */
kont_model_t *kont_model_create(uint32_t n_layers,
                                uint32_t hidden_dim,
                                uint32_t n_heads,
                                uint32_t n_kv_heads,
                                uint32_t ffn_dim,
                                uint32_t vocab_size,
                                uint32_t tokens_per_block,
                                uint64_t seed);
void          kont_model_destroy(kont_model_t *model);
uint32_t      kont_model_kv_block_bytes(const kont_model_t *model);
uint32_t      kont_model_tokens_per_block(const kont_model_t *model);
uint32_t      kont_model_n_layers(const kont_model_t *model);
uint32_t      kont_model_hidden_dim(const kont_model_t *model);
uint32_t      kont_model_vocab_size(const kont_model_t *model);
uint32_t      kont_model_weight_dtype(const kont_model_t *model);

/* Standard HuggingFace safetensors v1 writer & zero-copy POSIX mmap loaders.
 * `kont_model_load_hf_dir` reads `<dir>/config.json` + `<dir>/model.safetensors`
 * into packed FP16 2D weights + FP32 norms/QKV biases with NeoX RoPE (Qwen2.5/Llama). */
int32_t       kont_model_save_safetensors(const kont_model_t *model, const char *path);
kont_model_t *kont_model_load_safetensors(const char *path,
                                          uint32_t n_layers,
                                          uint32_t hidden_dim,
                                          uint32_t n_heads,
                                          uint32_t n_kv_heads,
                                          uint32_t ffn_dim,
                                          uint32_t vocab_size,
                                          uint32_t tokens_per_block);
kont_model_t *kont_model_load_hf_dir(const char *model_dir, uint32_t tokens_per_block);
/* Multi-shard HuggingFace safetensors v1 -> 16B-aligned Q4_0 (4.5 bits/weight, group_size=32)
 * with parallel pthread quantization and optional binary cache `<model_dir>/kontinuum_q4_0.bin`. */
kont_model_t *kont_model_load_hf_dir_q4(const char *model_dir, uint32_t tokens_per_block);
int32_t       kont_verify_safetensors_roundtrip(const char *path);

kont_decode_ctx_t *kont_decode_ctx_create(const kont_model_t *model, uint32_t max_seq_len);
void               kont_decode_ctx_destroy(kont_decode_ctx_t *ctx);

int32_t       kont_model_decode_step(const kont_model_t *model,
                                     kont_decode_ctx_t *ctx,
                                     kont_seq_t *seq,
                                     uint32_t pos,
                                     int32_t token_id,
                                     uint64_t allowed_mask_lo);

/* Continuous Batching Micro-Batch Coalescer Context (`cblas_sgemm` across batch B). */
kont_batch_ctx_t *kont_batch_ctx_create(const kont_model_t *model,
                                        uint32_t max_batch,
                                        uint32_t max_seq_len);
void              kont_batch_ctx_destroy(kont_batch_ctx_t *bctx);
void              kont_batch_reset(kont_batch_ctx_t *bctx);
int32_t           kont_batch_push(kont_batch_ctx_t *bctx,
                                  kont_seq_t *seq,
                                  uint32_t pos,
                                  int32_t token_id,
                                  const kont_bitset_t *mask);
int32_t           kont_batch_push_sampled(kont_batch_ctx_t *bctx,
                                          kont_seq_t *seq,
                                          uint32_t pos,
                                          int32_t token_id,
                                          const kont_bitset_t *mask,
                                          float temperature,
                                          float top_p,
                                          uint32_t top_k,
                                          uint64_t seed);
int32_t           kont_batch_exec(const kont_model_t *model,
                                  kont_batch_ctx_t *bctx,
                                  int32_t deterministic_gemm);
int32_t           kont_batch_result_token(const kont_batch_ctx_t *bctx, uint32_t idx);
float             kont_batch_result_logprob(const kont_batch_ctx_t *bctx, uint32_t idx);
uint32_t          kont_batch_size(const kont_batch_ctx_t *bctx);

int32_t       kont_verify_cow_tree_decode(uint32_t n_layers,
                                          uint32_t hidden_dim,
                                          uint32_t vocab_size);
int32_t       kont_verify_partial_block_cow_isolation(void);

/* =========================================================================
 * 6. Fast-Path C11 RadixTree Prefix Cache + Continuum Tool-Aware TTL Pinning
 *    & Autellix PLAS (Program-Level Attained Service) Scheduler
 * ========================================================================= */
kont_radix_t *kont_radix_create(kont_arena_t *arena, uint32_t capacity);
void          kont_radix_destroy(kont_radix_t *radix);
int32_t       kont_radix_insert(kont_radix_t *radix, uint64_t prefix_hash, int32_t block_id, uint64_t now_ms);
int32_t       kont_radix_lookup(kont_radix_t *radix, uint64_t prefix_hash, uint64_t now_ms);
int32_t       kont_radix_pin_ttl(kont_radix_t *radix, uint64_t prefix_hash, uint64_t now_ms, uint64_t ttl_ms);
int32_t       kont_radix_release(kont_radix_t *radix, uint64_t prefix_hash);
uint32_t      kont_radix_evict_lru(kont_radix_t *radix, uint64_t now_ms, uint32_t max_evict);
uint32_t      kont_radix_live_entries(const kont_radix_t *radix);

kont_plas_t  *kont_plas_create(uint32_t max_programs);
void          kont_plas_destroy(kont_plas_t *sched);
int32_t       kont_plas_submit(kont_plas_t *sched, uint32_t prog_id, uint32_t remaining_tokens, uint64_t arrival_step);
int32_t       kont_plas_step(kont_plas_t *sched, uint32_t token_budget, int32_t use_plas);
uint32_t      kont_plas_last_picked_count(const kont_plas_t *sched);
uint32_t      kont_plas_last_picked_at(const kont_plas_t *sched, uint32_t idx);
/* Returns 100x fixed-point speedup ratio of PLAS vs FIFO p95 short-agent latency (e.g. 420 => 4.20x). */
uint32_t      kont_plas_bench_vs_fifo_x100(uint32_t n_monoliths, uint32_t n_short_agents, uint32_t budget);

/* =========================================================================
 * 7. Apple Silicon Metal Unified-Memory GPU Backend (ADR-0002 & ADR-0003)
 * ========================================================================= */
int32_t           kont_metal_available(void);
const char       *kont_metal_device_name(void);
int32_t           kont_metal_has_unified_memory(void);
uint32_t          kont_metal_working_set_mb(void);
int32_t           kont_metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size);
int32_t           kont_metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size);
int32_t           kont_metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size);
int32_t           kont_metal_verify_0ulp_flash_gqa_s32(uint32_t n_heads, uint32_t batch_size);
int32_t           kont_metal_verify_0ulp_flash_gqa_d128_s32(uint32_t n_heads, uint32_t batch_size);
int32_t           kont_metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size);
uint64_t          kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters);
kont_metal_ctx_t *kont_metal_ctx_create(const kont_model_t *model,
                                        kont_arena_t *arena,
                                        uint32_t max_batch,
                                        uint32_t max_seq_len);
void              kont_metal_ctx_destroy(kont_metal_ctx_t *mctx);
int32_t           kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mctx);
int32_t           kont_metal_batch_exec(kont_metal_ctx_t *mctx,
                                        kont_batch_ctx_t *bctx,
                                        int32_t deterministic_gemm);
/* Extended execution with `compute_logits` flag (0 skips lm_head+argmax on prompt prefill tokens). */
int32_t           kont_metal_batch_exec_ex(kont_metal_ctx_t *mctx,
                                           kont_batch_ctx_t *bctx,
                                           int32_t deterministic_gemm,
                                           int32_t compute_logits);
/* Value ticket for one physical submission. A failed submit has slot_id == -1.
 * A stale, foreign, duplicate, or out-of-order await returns 0 without retiring
 * any command. Destroy a context only after all callers have returned. */
typedef struct kont_metal_ticket {
    uint64_t queue_instance;
    int32_t  slot_id;
    uint64_t submit_epoch;
} kont_metal_ticket_t;
/* Non-consuming observation of the exact command. UNKNOWN includes retired
 * and foreign tickets. A terminal status still requires ordered retirement. */
typedef enum {
    KONT_TICKET_UNKNOWN, KONT_TICKET_PENDING, KONT_TICKET_COMPLETE, KONT_TICKET_FAILED
} kont_ticket_status_t;
kont_ticket_status_t kont_metal_ticket_status(kont_metal_ctx_t *mctx, kont_metal_ticket_t ticket);
kont_metal_ticket_t kont_metal_batch_submit_ticket(kont_metal_ctx_t *mctx, kont_batch_ctx_t *bctx,
                                                  int32_t deterministic_gemm, int32_t compute_logits);
int32_t           kont_metal_batch_await_ticket(kont_metal_ctx_t *mctx, kont_metal_ticket_t ticket,
                                               kont_batch_ctx_t *bctx);
int32_t           kont_metal_ctx_inflight_slots(kont_metal_ctx_t *mctx);
/* Hardware Metal device timestamps accumulated from MTLCommandBuffer (GPUEndTime - GPUStartTime). */
uint64_t          kont_metal_ctx_gpu_prefill_us(kont_metal_ctx_t *mctx);
uint64_t          kont_metal_ctx_gpu_decode_us(kont_metal_ctx_t *mctx);
/* Register a non-blocking pipe write fd signaled after hardware fence release-store. */
void              kont_metal_ctx_set_wake_fd(kont_metal_ctx_t *mctx, int32_t fd);
/* Exact bit-level FNV-1a 64-bit hash over the FP32 logits row `batch_idx` after `compute_logits=1`. */
uint64_t          kont_metal_batch_logits_fnv64(const kont_metal_ctx_t *mctx, uint32_t batch_idx);
/* Exact bit-for-bit `memcmp == 0` check comparing two FP32 logits rows in the last Metal batch. */
int32_t           kont_metal_batch_logits_equal(const kont_metal_ctx_t *mctx, uint32_t idx_a, uint32_t idx_b);

/* Isolated Live-Evolution Metal Candidate PSO Hot-Compile & 0-ULP Differential Qualification.
 * Return codes for `kont_metal_eval_rmsnorm_candidate_0ulp`:
 *   1 = qualified 0-ULP exact match + weight buffer integrity verified
 *   0 = compiled & executed, weights intact, but output drifted from 0-ULP baseline
 *  -1 = MSL compile or entry-point lookup failed (production PSOs untouched)
 *  -2 = eval worker fail-closed latch is tripped (`kont_metal_eval_is_healthy() == 0`)
 *  -3 = candidate mutated read-only weight buffer (auto-trips fail-closed latch!)
 *  -4 = Metal command buffer execution fault (auto-trips fail-closed latch!) */
int32_t           kont_metal_eval_is_healthy(void);
void              kont_metal_eval_trip_fault(void);
void              kont_metal_eval_reset_worker(void);
uint64_t          kont_metal_eval_last_compile_us(void);
uint64_t          kont_metal_eval_last_baseline_us(void);
uint64_t          kont_metal_eval_last_candidate_us(void);
int32_t           kont_metal_eval_rmsnorm_candidate_0ulp(const char *msl_source,
                                                         const char *fn_name,
                                                         uint32_t dim,
                                                         uint32_t batch_size);
int32_t           kont_metal_eval_q4_gemm_candidate_0ulp(const char *msl_source,
                                                         const char *fn_name,
                                                         uint32_t dim,
                                                         uint32_t batch_size);
int32_t           kont_metal_eval_flash_gqa_candidate_0ulp(const char *msl_source,
                                                           const char *fn_name,
                                                           uint32_t n_heads,
                                                           uint32_t batch_size);

/* =========================================================================
 * 8. Native C11 HuggingFace `tokenizer.json` Byte-Level BPE Tokenizer
 * ========================================================================= */
kont_tokenizer_t *kont_tok_load(const char *tokenizer_json_path);
void              kont_tok_destroy(kont_tokenizer_t *tok);
uint32_t          kont_tok_vocab_size(const kont_tokenizer_t *tok);
int32_t           kont_tok_eos_id(const kont_tokenizer_t *tok);
int32_t           kont_tok_encode(const kont_tokenizer_t *tok,
                                  const char *text,
                                  int32_t *out_ids,
                                  int32_t max_ids);
int32_t           kont_tok_encode_buf_len(const kont_tokenizer_t *tok, const char *text);
int32_t           kont_tok_encode_buf_at(const kont_tokenizer_t *tok, int32_t idx);
const char       *kont_tok_decode_piece(const kont_tokenizer_t *tok, int32_t token_id);
/* Populate a 152k bitset by filtering all vocab tokens matching a substring / prefix constraint
 * (mode: 0 = ban any token containing `needle`, 1 = allow only tokens whose decoded text starts with
 * or is a prefix/substring of `needle` or matches ASCII SQL/JSON safe set). */
uint32_t          kont_tok_filter_bitset_ban_substr(const kont_tokenizer_t *tok,
                                                    kont_bitset_t *bs,
                                                    const char *substr);
uint32_t          kont_tok_filter_bitset_allow_ascii_sql(const kont_tokenizer_t *tok,
                                                         kont_bitset_t *bs);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_SUBSTRATE_H */
