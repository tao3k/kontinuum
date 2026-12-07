/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Agnostic Metal Platform Graph Runtime Interface (`kont_mtl_graph.h`).
 *
 * Architectural boundary:
 *   - The C/ObjC Metal platform layer knows ZERO model names, ZERO tensor
 *     naming conventions, ZERO layer schedules, and ZERO chat templates.
 *   - Gerbil Scheme Top-Level Model Modules (`models/<arch>/module.ss`) inspect
 *     GGUF metadata through `kont_mtl_store_*`, allocate typed activation and
 *     recurrent/KV state buffers, bind zero-copy GGUF tensors by name, and emit
 *     a flat sequence of generic primitive ops ONCE at model-load time.
 *   - Per-token execution (`kont_mtl_graph_step`) replays the compiled op stream
 *     in a SINGLE Metal command buffer with ZERO per-op Scheme FFI overhead.
 */
#ifndef KONT_MTL_GRAPH_H
#define KONT_MTL_GRAPH_H

#include <stddef.h>
#include <stdint.h>
#include "kont_gpu_dispatch.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_mtl_store kont_mtl_store_t;
typedef struct kont_mtl_graph kont_mtl_graph_t;

/* Model-blind composable Metal primitive opcodes. */
typedef enum {
    KONT_MG_OP_EMBED             = 0,
    KONT_MG_OP_RMSNORM           = 1,
    KONT_MG_OP_RMSNORM_ADD       = 2,
    KONT_MG_OP_MERGE_NORM_SCALE  = 3,
    KONT_MG_OP_LINEAR            = 4,
    KONT_MG_OP_GLU_LINEAR        = 5,
    KONT_MG_OP_QKV_PREP          = 6,
    KONT_MG_OP_GQA_ATTN          = 7,
    KONT_MG_OP_ROUTER_TOPK       = 8,
    KONT_MG_OP_MOE_GU            = 9,
    KONT_MG_OP_MOE_DOWN_ACC      = 10,
    KONT_MG_OP_SHEXP_DOWN_ADD    = 11,
    KONT_MG_OP_HC_GROUP_RMSNORM  = 12,
    KONT_MG_OP_HC_DOWN_INJECT    = 13,
    KONT_MG_OP_HC_UP_MIX         = 14,
    KONT_MG_OP_HC_POST_INJECT    = 15,
    KONT_MG_OP_PLE_GATE_CONV     = 16,
    KONT_MG_OP_GDN_CONV_SILU     = 17,
    KONT_MG_OP_GDN_L2NORM_QK     = 18,
    KONT_MG_OP_GDN_RECURRENCE    = 19,
    KONT_MG_OP_LM_HEAD_ARGMAX    = 20,
    KONT_MG_OP_RESIDUAL_ADD      = 21,
    KONT_MG_OP_BROADCAST_CONCAT  = 22,
    KONT_MG_OP_COUNT             = 23
} kont_mg_op_kind_t;

/* -------------------------------------------------------------------------
 * 1. Zero-Copy Multi-Shard GGUF Store & Metadata Discovery API
 * ------------------------------------------------------------------------- */
kont_mtl_store_t *kont_mtl_store_open(const char *primary_gguf_path);
void              kont_mtl_store_close(kont_mtl_store_t *store);

/* Query GGUF metadata values (returns string length or -1 if absent). */
int32_t  kont_mtl_store_meta_str(const kont_mtl_store_t *store, const char *key,
                                 char *out_buf, uint32_t out_cap);
uint32_t kont_mtl_store_meta_u32(const kont_mtl_store_t *store, const char *key,
                                 uint32_t default_val);
float    kont_mtl_store_meta_f32(const kont_mtl_store_t *store, const char *key,
                                 float default_val);
int32_t  kont_mtl_store_meta_u64_array(const kont_mtl_store_t *store, const char *key,
                                       uint64_t *out_vals, uint32_t max_vals);

/* Query GGUF tensor presence & shape/dtype:
 *   out_info_5 = [ggml_type, ne0, ne1, ne2, n_elems]. Returns 1 if found, 0 else. */
int32_t  kont_mtl_store_has_tensor(const kont_mtl_store_t *store, const char *name);
int32_t  kont_mtl_store_tensor_info(const kont_mtl_store_t *store, const char *name,
                                    uint64_t out_info_5[5]);

/* -------------------------------------------------------------------------
 * 2. Compiled Graph Builder API (invoked ONCE by Scheme at model load)
 * ------------------------------------------------------------------------- */
kont_mtl_graph_t *kont_mtl_graph_create(kont_mtl_store_t *store, uint32_t max_seq_len);
void              kont_mtl_graph_close(kont_mtl_graph_t *g);
void              kont_mtl_graph_reset(kont_mtl_graph_t *g);

/* Allocate a typed GPU buffer.
 *   storage_kind: 0 = shared scratch, 1 = shared persistent state (zeroed on reset),
 *                 2 = private KV/state buffer (zeroed on reset via blit).
 * Returns non-negative buf_id, or -1 on error. */
int32_t kont_mtl_graph_alloc_buf(kont_mtl_graph_t *g, uint64_t n_bytes, uint32_t storage_kind);

/* Bind a named GGUF tensor into the graph's zero-copy weight table.
 * Returns non-negative weight_id, or -1 if not found. */
int32_t kont_mtl_graph_bind_weight(kont_mtl_graph_t *g, const char *tensor_name);

/* Bind an optional host-side cold zero-copy N-gram PLE lookup table from a GGUF tensor
 * (automatically scans primary + sibling shards). Populates `target_buf_id` before each
 * command buffer submit. Returns 1 on success, 0 if tensor absent. */
int32_t kont_mtl_graph_bind_ple_table(kont_mtl_graph_t *g,
                                      const char *tensor_name,
                                      uint32_t target_buf_id,
                                      uint32_t n_heads,
                                      uint32_t head_dim,
                                      int32_t eos_id,
                                      const uint64_t *primes,
                                      uint32_t n_primes);

/* Append one model-blind primitive op into the compiled execution stream.
 *   bufs[8]:    buffer IDs (0xFFFFFFFFu = unused)
 *   weights[8]: weight IDs (-1 = unused)
 *   u[8]:       uint32 parameters
 *   f[4]:       float32 parameters
 * Returns 0 on success, negative on error. */
int32_t kont_mtl_graph_append_op(kont_mtl_graph_t *g,
                                 uint32_t op_kind,
                                 const uint32_t bufs[8],
                                 const int32_t  weights[8],
                                 const uint32_t u[8],
                                 const float    f[4]);

/* Register the LM-head output buffers and vocabulary size for sampling/NaN check. */
void kont_mtl_graph_set_output(kont_mtl_graph_t *g,
                               uint32_t logits_buf_id,
                               uint32_t out_tok_buf_id,
                               uint32_t out_val_buf_id,
                               uint32_t vocab_size);

uint32_t kont_mtl_graph_vocab_size(const kont_mtl_graph_t *g);
uint32_t kont_mtl_graph_pos(const kont_mtl_graph_t *g);
uint32_t kont_mtl_graph_max_seq(const kont_mtl_graph_t *g);
uint32_t kont_mtl_graph_op_count(const kont_mtl_graph_t *g);

/* -------------------------------------------------------------------------
 * 3. Hot-Path Single-CB Execution API (1 FFI call per token)
 * ------------------------------------------------------------------------- */
int32_t kont_mtl_graph_prefill(kont_mtl_graph_t *g, const int32_t *tokens, uint32_t n_tokens);

/* Execute one full decode step in a single Metal command buffer.
 * Writes `out_u32_4 = [next_token, nan_inf_flag, step_us, new_pos]`.
 * Returns 0 on success, negative on error. */
int32_t kont_mtl_graph_step(kont_mtl_graph_t *g,
                            int32_t token_id,
                            float temperature,
                            uint64_t rng_seed,
                            uint32_t out_u32_4[4]);

/* Pure stateless hardware actuator primitives driven strictly by Scheme
 * (`runtime/decode/continuation-batch.ss` + `runtime/emmu-kv/`).
 * ZERO monolithic batch loops, ZERO tree staging, ZERO self-drafting in C (ADR-0151)! */

/* Execute ONE single-CB KV compaction kernel consuming Scheme-packed 1120-byte POD plan. */
int32_t kont_mtl_graph_compact_kv_plan(kont_mtl_graph_t *g,
                                       const void *plan_bytes,
                                       uint32_t plan_len);

/* Stateless KV position pointer & recurrent-state (GDN/PLE) hardware primitives. */
void    kont_mtl_graph_set_pos(kont_mtl_graph_t *g, uint32_t new_pos);
int32_t kont_mtl_graph_has_recurrent(kont_mtl_graph_t *g);
int32_t kont_mtl_graph_recur_snapshot(kont_mtl_graph_t *g);
int32_t kont_mtl_graph_recur_restore(kont_mtl_graph_t *g);
int32_t kont_mtl_graph_recur_replay(kont_mtl_graph_t *g, uint32_t n_acc);

/* Stateless blind GPU dispatch-tape actuator primitives (ADR-0151 + ADR-0158,
 * `policy_bits == 0`). Replaces deleted 641-line `metal_graph_op_encode.m`:
 * ALL kernel selection (gemv_b1/mv4/mv8/amx/shortlist), tile cutoffs, grid/block
 * geometry, and op encoding live strictly in pure Scheme (`graph-dispatch-encoder.ss`)! */
uint32_t kont_mtl_graph_op_kind(const kont_mtl_graph_t *g, uint32_t op_idx);
int32_t  kont_mtl_graph_read_op(const kont_mtl_graph_t *g,
                                uint32_t op_idx,
                                uint32_t out_u32_40[KONT_GPU_OP_META_U32S]);
int32_t  kont_mtl_graph_wave_state(const kont_mtl_graph_t *g, uint32_t out_u32_4[4]);
int32_t  kont_mtl_graph_resolve_pso(kont_mtl_graph_t *g,
                                    uint32_t lib_slot,
                                    const char *fn_name,
                                    int32_t spec_kind,
                                    int32_t has_tt,
                                    uint32_t tt,
                                    int32_t has_b64,
                                    uint32_t b64);
int32_t  kont_mtl_graph_begin_wave(kont_mtl_graph_t *g,
                                   const int32_t *tokens,
                                   uint32_t n_tokens,
                                   int32_t save_recur_in,
                                   const void *plan_bytes_opt,
                                   uint32_t plan_len);
int32_t  kont_mtl_graph_submit_tape(kont_mtl_graph_t *g,
                                    const void *tape_bytes,
                                    uint32_t n_dispatches,
                                    int32_t mark_recur_saved);
int32_t  kont_mtl_graph_write_buf(kont_mtl_graph_t *g,
                                  uint32_t buf_id,
                                  uint64_t offset,
                                  const void *src,
                                  uint64_t nbytes);
int32_t  kont_mtl_graph_read_buf(kont_mtl_graph_t *g,
                                 uint32_t buf_id,
                                 uint64_t offset,
                                 void *dst,
                                 uint64_t nbytes);
int32_t  kont_mtl_graph_poll_ticket(kont_mtl_graph_t *g, int32_t ticket);
int32_t  kont_mtl_graph_wait_ticket(kont_mtl_graph_t *g, int32_t ticket);
void     kont_mtl_graph_release_tickets(kont_mtl_graph_t *g);
int32_t  kont_mtl_graph_end_wave(kont_mtl_graph_t *g,
                                 uint32_t n_tokens,
                                 int32_t run_lmhead,
                                 int32_t advance_pos,
                                 int32_t *out_next_tokens,
                                 uint32_t out_u32_4[4]);
int64_t  kont_mtl_process_majflt(void);

/* Stateless unified-memory buffer copy between two graphs (0 model logic). */
int32_t kont_mtl_graph_copy_buf(kont_mtl_graph_t *src_g,
                                uint32_t src_buf_id,
                                uint64_t src_off,
                                kont_mtl_graph_t *dst_g,
                                uint32_t dst_buf_id,
                                uint64_t dst_off,
                                uint64_t n_bytes);

/* Load a Scheme-synthesized Metal shader library into `g->psos` (`lib_slot`:
 * 0 = base B=1 library, 1 = batched B=1..64 / MoE / HC / GDN / Tree library).
 * Zero hardcoded MSL strings live in `csrc/backends/metal/`. */
int32_t kont_mtl_graph_load_msl_library(kont_mtl_graph_t *g,
                                        uint32_t lib_slot,
                                        const char *msl_src);

/* Register a Scheme-synthesized AMX Metal kernel PSO (`kernel/tile-pipeline/graph-amx-algebra.ss`)
 * into `spec_psos[slot_kind][ggml_type]` (`slot_kind`: 0=qmm32, 2=lmhead32, 5=qmm16, 6=lmhead16). */
int32_t kont_mtl_graph_register_amx_pso(kont_mtl_graph_t *g,
                                        uint32_t slot_kind,
                                        uint32_t ggml_type,
                                        const char *msl_src,
                                        const char *fn_name);

/* -------------------------------------------------------------------------
 * 4. Shared Model-Agnostic UTF-8 Incremental Stream Sanitizer
 *    Buffers incomplete trailing multi-byte UTF-8 prefixes across BPE /
 *    SentencePiece byte-fallback tokens into caller-owned `pend[8]`.
 * ------------------------------------------------------------------------- */
uint32_t kont_utf8_stream_flush(uint8_t pend[8],
                                uint32_t *pend_len,
                                const uint8_t *raw,
                                uint32_t raw_len,
                                int32_t is_eos,
                                uint8_t *out_utf8,
                                uint32_t out_cap);

#ifdef __cplusplus
}
#endif

#endif /* KONT_MTL_GRAPH_H */
