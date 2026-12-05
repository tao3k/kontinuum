/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Domain-Split C11 ABI Header (`kont_abi_kv_lineage.h`, ADR-0071 Step 0):
 *   6. Fast-Path C11 RadixTree Prefix Cache + Continuum TTL & Autellix PLAS
 *   7. Pluggable Lock-Free Stateless Tokenizer ABI (`kont_tok_ops_t`)
 *  10. Graph-Guided 0-ULP Speculative COW Verify & Co-Execution Wave ABI
 *  11. O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool & Verifiers
 */

#ifndef KONT_ABI_KV_LINEAGE_H
#define KONT_ABI_KV_LINEAGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 6. Fast-Path C11 RadixTree Prefix Cache + Continuum TTL & Autellix PLAS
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
int32_t       kont_plas_step_arrays(uint32_t n_progs,
                                    int32_t *active,
                                    const uint32_t *prog_id,
                                    uint32_t *attained,
                                    uint32_t *remaining,
                                    const uint64_t *arrival,
                                    uint32_t token_budget,
                                    int32_t use_plas,
                                    uint32_t *out_picked,
                                    uint32_t out_cap);
uint64_t      kont_dtype_matrix_bytes_u64(int32_t dtype_int, uint32_t rows, uint32_t cols);
int32_t       kont_dtype_quant_mxfp4_rows_f32(const float *src_f32, uint8_t *dst_u8,
                                              uint32_t row_lo, uint32_t row_hi, uint32_t cols);
int32_t       kont_dtype_dequant_rows_f32(int32_t dtype_int, const uint8_t *src_u8, float *dst_f32,
                                          uint32_t row_lo, uint32_t row_hi, uint32_t cols);
uint32_t      kont_plas_last_picked_count(const kont_plas_t *sched);
uint32_t      kont_plas_last_picked_at(const kont_plas_t *sched, uint32_t idx);
uint32_t      kont_plas_bench_vs_fifo_x100(uint32_t n_monoliths, uint32_t n_short_agents, uint32_t budget);

/* =========================================================================
 * 7. Pluggable Lock-Free Stateless Tokenizer ABI (`kont_tok_ops_t`)
 * ========================================================================= */
typedef struct kont_tok_ops {
    const char *name;
    int32_t   (*encode_into)(const kont_tokenizer_t *tok, const char *text, size_t text_len,
                             int32_t *out_ids, int32_t max_ids);
    const char *(*decode_piece)(const kont_tokenizer_t *tok, int32_t token_id);
    uint32_t  (*vocab_size)(const kont_tokenizer_t *tok);
    int32_t   (*eos_id)(const kont_tokenizer_t *tok);
    uint32_t  (*filter_ban_substr)(const kont_tokenizer_t *tok, kont_bitset_t *bs, const char *substr);
    uint32_t  (*filter_allow_ascii_sql)(const kont_tokenizer_t *tok, kont_bitset_t *bs);
    void      (*destroy)(kont_tokenizer_t *tok);
} kont_tok_ops_t;

kont_tokenizer_t *kont_tok_load(const char *tokenizer_path);
kont_tokenizer_t *kont_tok_create_synthetic_bpe(void);
uint32_t          kont_bpe_decode_utf8_cp_packed(const uint8_t *buf, uint32_t len);
int32_t           kont_st_hdr_bounds_valid(uint64_t file_size, uint64_t hdr_len, uint64_t max_hdr);
int32_t           kont_st_shard_filename_safe(const char *fname);
int64_t           kont_gguf_align_up_checked(uint64_t pos, uint64_t alignment, uint64_t file_size);
uint64_t          kont_format_fnv64_span(const uint8_t *buf, uint64_t buf_len,
                                         uint64_t off, uint64_t len);
void              kont_tok_destroy(kont_tokenizer_t *tok);
uint32_t          kont_tok_vocab_size(const kont_tokenizer_t *tok);
int32_t           kont_tok_eos_id(const kont_tokenizer_t *tok);
int32_t           kont_tok_encode_into(const kont_tokenizer_t *tok, const char *text, size_t text_len,
                                       int32_t *out_ids, int32_t max_ids);
int32_t           kont_tok_encode(const kont_tokenizer_t *tok, const char *text,
                                  int32_t *out_ids, int32_t max_ids);
const char       *kont_tok_decode_piece(const kont_tokenizer_t *tok, int32_t token_id);
uint32_t          kont_tok_filter_bitset_ban_substr(const kont_tokenizer_t *tok,
                                                    kont_bitset_t *bs, const char *substr);
uint32_t          kont_tok_filter_bitset_allow_ascii_sql(const kont_tokenizer_t *tok,
                                                         kont_bitset_t *bs);

/* =========================================================================
 * 10. ADR-0006 Step C & ADR-0008: Graph-Guided 0-ULP Speculative COW Verify
 *     & Fused P3 Kernel Equivalence Oracles (Lean Thms 18, 26, 27)
 * ========================================================================= */

int32_t kont_spec_propose_ngram(const int32_t *history, uint32_t hist_len,
                                uint32_t max_w, uint32_t min_ngram,
                                int32_t *out_drafts);
int32_t kont_spec_propose_tree_branches(const int32_t *history, uint32_t hist_len,
                                        uint32_t max_w, uint32_t min_ngram,
                                        uint32_t max_branches,
                                        int32_t *out_branch_tokens,
                                        uint32_t *out_branch_lens);
int32_t kont_engine_spec_verify_step(kont_engine_t *eng,
                                     kont_batch_ctx_t *bc,
                                     kont_seq_t *seq,
                                     uint32_t cur_pos,
                                     int32_t cur_tok,
                                     const int32_t *drafts,
                                     uint32_t draft_len,
                                     const kont_bitset_t *mask,
                                     int32_t deterministic_gemm,
                                     int32_t *out_accepted_tokens);
int32_t kont_engine_spec_tree_verify_step(kont_engine_t *eng,
                                          kont_batch_ctx_t *bc,
                                          kont_seq_t *seq,
                                          uint32_t cur_pos,
                                          int32_t cur_tok,
                                          const int32_t *branch_tokens,
                                          const uint32_t *branch_lens,
                                          uint32_t num_branches,
                                          uint32_t branch_stride,
                                          const kont_bitset_t *mask,
                                          int32_t deterministic_gemm,
                                          int32_t collect_logits_hash,
                                          int32_t *out_accepted_tokens,
                                          int32_t *out_winning_branch,
                                          uint64_t *out_logits_fnv64);
typedef struct kont_spec_wave kont_spec_wave_t;
struct kont_dfa;

/* Optional per-request co-execution parameters for unified speculative waves
 * (ADR-0013 Stage 2, Quint Spec #22, Lean Thms 72--74). */
typedef struct {
    struct kont_dfa        *dfa;                /* NULL if unconstrained */
    const kont_tokenizer_t *tok;                /* required when dfa != NULL */
    int32_t                 dfa_state;          /* root Byte-DFA state s_0 */
    int32_t                 eos_id;             /* tokenizer EOS token id (-1 if none) */
    int32_t                 use_host_sampler;   /* 1 => kont_engine_sample_batch_row */
    double                  temperature;
    double                  top_p;
    double                  min_p;
    int32_t                 top_k;
    double                  repetition_penalty;
    double                  presence_penalty;
    double                  frequency_penalty;
    uint64_t                seed;
    uint32_t                base_step;          /* r.decode_step before this wave */
    int32_t                 want_logprobs;      /* 1 => collect chosen + top_n logprobs */
    int32_t                 top_n;              /* 0..20 */
    const int32_t          *hist_ids;           /* newest-first recent gen_ids (<= 512) */
    uint32_t                hist_len;
    const int32_t          *bias_ids;           /* sparse logit_bias token IDs (<= 64) */
    const double           *bias_vals;          /* sparse logit_bias values [-100, 100] */
    uint32_t                bias_len;
} kont_spec_coexec_t;

int32_t kont_engine_spec_batch_verify_step(kont_engine_t *eng,
                                           kont_batch_ctx_t *bc,
                                           kont_seq_t **seqs,
                                           const uint32_t *cur_positions,
                                           const int32_t *cur_tokens,
                                           const int32_t *draft_tokens,
                                           const uint32_t *draft_lens,
                                           uint32_t num_reqs,
                                           uint32_t draft_stride,
                                           const kont_bitset_t **masks,
                                           int32_t deterministic_gemm,
                                           int32_t collect_logits_hash,
                                           int32_t *out_accepted_tokens,
                                           uint32_t *out_accepted_counts,
                                           uint64_t *out_logits_fnv64);
kont_spec_wave_t *kont_spec_wave_create(uint32_t max_reqs, uint32_t max_w);
void              kont_spec_wave_destroy(kont_spec_wave_t *wave);
void              kont_spec_wave_reset(kont_spec_wave_t *wave);
int32_t           kont_spec_wave_push(kont_spec_wave_t *wave,
                                      kont_seq_t *seq,
                                      uint32_t cur_pos,
                                      int32_t cur_tok,
                                      const int32_t *drafts,
                                      uint32_t draft_len,
                                      const kont_bitset_t *mask);
int32_t           kont_spec_wave_push_coexec(kont_spec_wave_t *wave,
                                             kont_seq_t *seq,
                                             uint32_t cur_pos,
                                             int32_t cur_tok,
                                             const int32_t *drafts,
                                             uint32_t draft_len,
                                             const kont_bitset_t *mask,
                                             const kont_spec_coexec_t *coexec);
int32_t           kont_spec_wave_exec(kont_spec_wave_t *wave,
                                      kont_engine_t *eng,
                                      kont_batch_ctx_t *bc,
                                      int32_t deterministic_gemm,
                                      int32_t collect_logits_hash,
                                      int32_t *out_accepted_tokens,
                                      uint32_t *out_accepted_counts,
                                      uint64_t *out_logits_fnv64);
int32_t           kont_spec_wave_exec_ex(kont_spec_wave_t *wave,
                                         kont_engine_t *eng,
                                         kont_batch_ctx_t *bc,
                                         int32_t deterministic_gemm,
                                         int32_t collect_logits_hash,
                                         int32_t *out_accepted_tokens,
                                         uint32_t *out_accepted_counts,
                                         uint32_t *out_eff_draft_lens,
                                         uint64_t *out_logits_fnv64,
                                         double *out_chosen_logprobs,
                                         int32_t *out_top_counts,
                                         int32_t *out_top_ids,
                                         double *out_top_logprobs);
int32_t kont_verify_coalesced_spec_batch_parity(const char *backend_name, int32_t dtype_int);
int32_t kont_verify_spec_coexec_dfa_sampling_0ulp(const char *backend_name, int32_t dtype_int);
int32_t kont_verify_speculative_cow_parity(const char *backend_name, int32_t dtype_int);
int32_t kont_verify_speculative_tree_cow_parity(const char *backend_name, int32_t dtype_int);
int32_t kont_verify_fused_swiglu_0ulp(int32_t dtype_int, uint32_t hidden_dim,
                                      uint32_t ffn_dim, uint32_t batch_size);
int32_t kont_verify_fused_qkv_0ulp(int32_t dtype_int, uint32_t hidden_dim,
                                   uint32_t kv_dim, uint32_t batch_size);
int32_t kont_verify_q4_lm_head_vec4_0ulp(uint32_t vocab_size, uint32_t hidden_dim,
                                         uint32_t batch_size);
int32_t kont_verify_ext_quant_tiled_0ulp(void);

/* =========================================================================
 * 11. Phase H2: O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool
 *     (Quint Spec #12 `lineage_trajectory_speculator.qnt` & Lean Thms 43-44)
 * ========================================================================= */

typedef struct kont_lineage_pool kont_lineage_pool_t;

kont_lineage_pool_t *kont_lineage_pool_create(uint32_t max_lineages, uint32_t ring_cap);
void                 kont_lineage_pool_destroy(kont_lineage_pool_t *pool);
void                 kont_lineage_pool_clear_all(kont_lineage_pool_t *pool);
void                 kont_lineage_pool_evict(kont_lineage_pool_t *pool, uint64_t lineage_key);
int32_t              kont_lineage_pool_append(kont_lineage_pool_t *pool,
                                              uint64_t lineage_key,
                                              const int32_t *tokens,
                                              uint32_t n_tokens,
                                              int32_t insert_sep);
int32_t              kont_lineage_pool_propose_ex(kont_lineage_pool_t *pool,
                                                  uint64_t lineage_key,
                                                  const int32_t *history,
                                                  uint32_t hist_len,
                                                  uint32_t max_w,
                                                  uint32_t min_ngram,
                                                  int32_t *out_drafts,
                                                  uint32_t *out_match_len,
                                                  int32_t *out_from_pool);
int32_t              kont_lineage_pool_propose_ngram(kont_lineage_pool_t *pool,
                                                     uint64_t lineage_key,
                                                     const int32_t *history,
                                                     uint32_t hist_len,
                                                     uint32_t max_w,
                                                     uint32_t min_ngram,
                                                     int32_t *out_drafts,
                                                     int32_t *out_from_pool);
int32_t              kont_lineage_pool_propose_tree(kont_lineage_pool_t *pool,
                                                    uint64_t lineage_key,
                                                    const int32_t *history,
                                                    uint32_t hist_len,
                                                    uint32_t max_w,
                                                    uint32_t min_ngram,
                                                    uint32_t max_branches,
                                                    int32_t *out_branch_tokens,
                                                    uint32_t *out_branch_lens,
                                                    int32_t *out_from_pool);
uint64_t             kont_lineage_pool_hits(const kont_lineage_pool_t *pool);
uint64_t             kont_lineage_pool_appends(const kont_lineage_pool_t *pool);
uint32_t             kont_lineage_pool_active_lineages(const kont_lineage_pool_t *pool);
int32_t              kont_verify_lineage_pool_isolation_and_0ulp(const char *backend_name);

/* Portable multi-arch CPU SIMD Q4_0 microkernel & pthread pool introspection/verifier. */
const char          *kont_cpu_simd_isa_name(void);
uint32_t             kont_cpu_pool_thread_count(void);
int32_t              kont_verify_cpu_simd_q4_parity(uint32_t dim, uint32_t batch_size);

/* ADR-0013 Stage 4A: Multi-Architecture (Qwen3 QK-RMSNorm & Llama-3) 0-ULP Oracle & E2E Fixture Emitter. */
int32_t              kont_verify_multiarch_qwen3_llama3_0ulp(const char *backend_name);
int32_t              kont_emit_multiarch_e2e_fixture(const char *arch_name,
                                                     const char *out_path,
                                                     int32_t format_gguf);

/* Fail-closed container bounds validators & cross-backend COW lineage cluster planner. */
int32_t              kont_container_check_st_header(uint64_t hdr_len, uint64_t file_size);
int32_t              kont_container_check_st_shard_name(const char *fname);
int32_t              kont_container_check_gguf_align(uint64_t pos, uint64_t alignment,
                                                     uint64_t file_size, uint64_t *out_off);
int32_t              kont_container_check_fp8_block_size(const char *cfg_json,
                                                         uint32_t *br_out,
                                                         uint32_t *bc_out);
int32_t              kont_container_check_mxfp4_pair(uint64_t b0, uint64_t b1, uint64_t b_size,
                                                     uint64_t s0, uint64_t s1, uint64_t s_size,
                                                     uint32_t rows, uint32_t cols);
int32_t              kont_lineage_build_plan_flat(const int32_t *page_table,
                                                  const uint32_t *positions,
                                                  uint32_t B,
                                                  uint32_t max_blks,
                                                  uint32_t tpb,
                                                  uint32_t *out_lineage_rows,
                                                  uint32_t *out_tg_shared_blks,
                                                  uint32_t *out_tg_rows,
                                                  uint32_t *out_n_groups,
                                                  uint64_t *out_slabs_saved);

uint32_t      kont_batch_last_layer_op_count(const kont_batch_ctx_t *bc);
uint64_t      kont_batch_spec_op_dispatches(const kont_batch_ctx_t *bc);
uint64_t      kont_batch_last_spec_topology_digest(const kont_batch_ctx_t *bc);

#ifdef __cplusplus
}
#endif

#endif /* KONT_ABI_KV_LINEAGE_H */
