/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structures shared between `metal_graph_store.m` and `metal_graph_exec.m`.
 * Strictly model-blind: zero hardcoded architecture names or tensor layouts.
 */
#ifndef KONT_METAL_GRAPH_INTERNAL_H
#define KONT_METAL_GRAPH_INTERNAL_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_mtl_graph.h"
#include "kont_emmu_kv_tree.h"
#include "metal_gguf_zc_cursor.h"

#define KONT_MG_MAX_SHARDS    8u
#define KONT_MG_MAX_CHUNKS    64u
#define KONT_MG_MAX_BUFS      1024u
#define KONT_MG_MAX_WEIGHTS   4096u
#define KONT_MG_MAX_OPS       8192u
#define KONT_MG_NONE_BUF      0xFFFFFFFFu
#define KONT_MG_NONE_WEIGHT   (-1)
#define KONT_MG_MAX_PLE_PRIMES 32u
#define KONT_MG_MAX_BATCH     64u
#define KONT_MG_MAX_TICKETS   16u
#define KONT_MG_BATCH_SCRATCH_CAP (512ULL * 1024ULL)

typedef enum {
    KONT_MG_META_U32     = 1,
    KONT_MG_META_F32     = 2,
    KONT_MG_META_STR     = 3,
    KONT_MG_META_U64_ARR = 4
} kont_mg_meta_kind_t;

typedef struct {
    char               *key;
    kont_mg_meta_kind_t kind;
    uint32_t            u32_val;
    float               f32_val;
    char               *str_val;
    uint64_t           *u64_arr;
    uint32_t            u64_len;
} kont_mg_meta_kv_t;

typedef struct {
    char     *name;
    uint32_t  shard;
    uint32_t  chunk;
    uint64_t  rel_off;
    uint64_t  abs_off;
    uint32_t  ggml_type;
    uint64_t  dims[4];
    uint32_t  n_dims;
    uint64_t  n_elems;
    uint64_t  n_bytes;
} kont_mg_tentry_t;

typedef struct {
    int            fd;
    void          *mmap_base;
    size_t         mmap_len;
    uint32_t       chunk_base;
    uint32_t       n_chunks;
} kont_mg_shard_t;

struct kont_mtl_store {
    id<MTLDevice>         dev;
    kont_mg_shard_t       shards[KONT_MG_MAX_SHARDS];
    uint32_t              n_shards;

    id<MTLBuffer> __strong chunks[KONT_MG_MAX_CHUNKS];
    uint64_t              chunk_starts[KONT_MG_MAX_CHUNKS];
    uint64_t              chunk_lens[KONT_MG_MAX_CHUNKS];
    uint32_t              n_chunks;

    kont_mg_meta_kv_t    *metas;
    uint32_t              n_metas;
    uint32_t              cap_metas;

    kont_mg_tentry_t     *tensors;
    uint32_t              n_tensors;
    uint32_t              cap_tensors;

    /* Open-addressing hash index over `tensors` by tensor name. */
    uint32_t             *ht_idx;
    uint32_t              ht_mask;
};

typedef struct {
    int            active;
    const uint8_t *base;
    uint32_t       ggml_type;
    uint32_t       target_buf_id;
    uint32_t       n_heads;
    uint32_t       head_dim;
    uint64_t       vocab_rows;
    uint64_t       row_bytes;
    int32_t        eos_id;
    int64_t        x_tm1;
    int64_t        x_tm2;
    uint64_t       multipliers[3];
    uint64_t       head_vocab_sizes[KONT_MG_MAX_PLE_PRIMES];
    uint64_t       head_offsets[KONT_MG_MAX_PLE_PRIMES];
} kont_mg_ple_host_t;

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint32_t ggml_type;
    uint64_t n_elems;
    uint64_t dims[4];
} kont_mg_wref_t;

typedef struct {
    uint32_t kind;
    uint32_t bufs[8];
    int32_t  weights[8];
    uint32_t u[8];
    float    f[4];
} kont_mg_op_t;

typedef struct {
    id<MTLDevice>               dev;
    id<MTLLibrary>              lib;
    id<MTLLibrary>              batch_lib;
    int                         base_psos_ready;
    int                         batch_psos_ready;
    /* Single-token B=1 NR=4 PSOs (loaded from Scheme kernel/tile-pipeline/) */
    id<MTLComputePipelineState> embed_gather;
    id<MTLComputePipelineState> gemv_q4_0, gemv_q8_0, gemv_q4_k, gemv_q5_k, gemv_q6_k, gemv_bf16, gemv_f16, gemv_f32;
    id<MTLComputePipelineState> glu_q4_0, glu_q8_0, glu_q4_k, glu_q5_k;
    id<MTLComputePipelineState> rmsnorm, rmsnorm_add, merge_norm_scale, residual_add, broadcast_concat;
    id<MTLComputePipelineState> qkv_prep, gqa_attn;
    id<MTLComputePipelineState> router_topk, moe_gu_fused_q4_0, moe_gu_split_iq4xs, moe_gu_split_q5_k;
    id<MTLComputePipelineState> moe_down_q4_0, moe_down_q4_k, moe_down_q5_k, shexp_down_q8_0, shexp_down_q5_k;
    id<MTLComputePipelineState> hc_norm, hc_down_q8_0, hc_down_q5_k, hc_up_mix, hc_post;
    id<MTLComputePipelineState> ple_gate_conv, gdn_conv, gdn_l2norm, gdn_recur;
    id<MTLComputePipelineState> lmhead_project, argmax_reduce;
    /* Batched B=1..64 QMM + Expert-Coalesced MoE + Causal Tree PSOs */
    id<MTLComputePipelineState> embed_gather_b, rmsnorm_b, rmsnorm_add_b, merge_norm_scale_b;
    id<MTLComputePipelineState> qkv_prep_b, gqa_attn_b, kv_compact_tree;
    id<MTLComputePipelineState> router_norm_b, router_proj_b, router_sel_b, moe_coalesce_buckets;
    id<MTLComputePipelineState> moe_gu_c1_q4_0, moe_gu_amx_q4_0;
    id<MTLComputePipelineState> moe_gu_c1_iq4xs, moe_gu_amx_iq4xs;
    id<MTLComputePipelineState> moe_down_reduce, shexp_down_add_b_q8_0;
    id<MTLComputePipelineState> argmax_reduce_b;
    id<MTLComputePipelineState> hc_norm_b, hc_down_b_q8_0, hc_up_mix_b, hc_post_b;
    id<MTLComputePipelineState> qmm_sb, glu_sb, hc_down_sb_q8_0, hc_up_mix_sb, lmhead_sb;
    id<MTLComputePipelineState> ple_gate_conv_b, gdn_conv_b, gdn_l2norm_b, gdn_recur_b;
    /* Lazy-cached function_constant(0)=kMgTT, (1)=kMgB64 PSOs [kind 0..6][ggml_type 0..31]:
     *   0=qmm_amx(B<=32), 1=glu_amx, 2=lmhead_amx(B<=32), 3=moe_dn_c1, 4=moe_dn_amx,
     *   5=qmm_amx(B<=64), 6=lmhead_amx(B<=64) */
    id<MTLComputePipelineState> __strong spec_psos[7][32];
} kont_mg_psos_t;

typedef struct {
    uint32_t n_q, n_kv, head_dim, rot_dim, pos, kv_slot, flags;
    float    rope_base, eps;
} kont_mg_qkv_prep_u_t;

typedef struct {
    uint32_t n_q, n_kv, head_dim, t_start, t_end, kv_cap, gated_q;
    float    scale;
} kont_mg_attn_u_t;

typedef struct {
    uint32_t H, E, K, flags;
    float    eps;
} kont_mg_router_u_t;

struct kont_mtl_graph {
    kont_mtl_store_t       *store;
    kont_mg_psos_t         *psos;
    id<MTLCommandQueue>     queue;
    id<MTLBuffer>           dummy_buf;

    id<MTLBuffer> __strong  bufs[KONT_MG_MAX_BUFS];
    uint8_t                 buf_storage[KONT_MG_MAX_BUFS];
    uint64_t                buf_stride[KONT_MG_MAX_BUFS];
    uint32_t                n_bufs;

    kont_mg_wref_t          weights[KONT_MG_MAX_WEIGHTS];
    uint32_t                n_weights;

    kont_mg_op_t           *ops;
    uint32_t                n_ops;
    uint32_t                cap_ops;

    kont_mg_ple_host_t      ple;

    /* Batched execution scratch, GPU POD plan transfer buffer & indirect MoE buckets */
    id<MTLBuffer>           toks_buf;
    id<MTLBuffer>           emmu_kv_plan_buf;
    id<MTLBuffer>           moe_buckets_buf;
    id<MTLBuffer>           moe_tmp_buf;
    uint64_t                moe_tmp_cap;

    /* Recurrent state snapshot & fast replay buffers (stateless GPU actuator for GDN/PLE) */
    uint32_t                recur_ids[256];
    uint8_t                 recur_is_gdn_s[256];
    id<MTLBuffer> __strong  recur_snaps[256];
    uint32_t                n_recur;
    int                     recur_scanned;
    int64_t                 saved_ple_x1;
    int64_t                 saved_ple_x2;
    uint32_t                recur_snap_pos0;
    uint32_t                recur_wave_B;
    int32_t                 recur_wave_toks[KONT_MG_MAX_BATCH];
    id<MTLBuffer> __strong  recur_gdn_qkv[64];
    id<MTLBuffer> __strong  recur_gdn_ba[64];
    uint32_t                n_recur_gdn;
    id<MTLBuffer>           recur_ple_h4;
    id<MTLBuffer>           recur_ple_k;
    id<MTLBuffer>           recur_ple_v;
    int                     recur_inputs_saved;

    /* Async non-blocking command-buffer ticket ring & Scheme-driven wave cursor (ADR-0151) */
    id<MTLCommandBuffer> __strong ticket_cbs[KONT_MG_MAX_TICKETS];
    uint32_t                ticket_active[KONT_MG_MAX_TICKETS];
    uint32_t                ticket_next;
    uint32_t                wave_last_E;
    uint32_t                wave_last_k;
    uint32_t                wave_last_tw;
    uint32_t                wave_gdn_idx;
    int                     wave_save_recur_in;
    int                     wave_gdn_readonly;
    double                  wave_t0_ms;
    int64_t                 wave_ple_x1;
    int64_t                 wave_ple_x2;

    uint32_t                logits_buf_id;
    uint32_t                out_tok_buf_id;
    uint32_t                out_val_buf_id;
    uint32_t                vocab_size;
    uint32_t                max_seq;
    uint32_t                pos;
};

/* Internal store & graph helpers shared across `metal_graph_{store,exec,op_encode,actuator}.m`. */
const kont_mg_tentry_t *kont_mg_store_find_tensor(const kont_mtl_store_t *store, const char *name);
int  kont_mg_store_ensure_gpu_tensor(kont_mtl_store_t *store, const char *name, kont_mg_wref_t *out);
void kont_mg_ple_gather_host(const kont_mg_ple_host_t *ple, int32_t tok, float *out_f32);
int32_t kont_mg_run_single_cb(kont_mtl_graph_t *g, int32_t tok_id, int run_lmhead, uint32_t write_logits);
void kont_mg_batch_release(kont_mtl_graph_t *g);
int  kont_mg_ensure_batch_scratch(kont_mtl_graph_t *g, uint64_t need_moe_tmp);
void kont_mg_scan_recurrent_bufs(kont_mtl_graph_t *g);
void kont_mg_snapshot_recurrent(kont_mtl_graph_t *g, id<MTLCommandBuffer> cb, int to_snap);
void kont_mg_encode_batch_op(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g,
                             const kont_mg_op_t *op, uint32_t B, uint32_t pos0,
                             int run_lmhead, uint32_t active_topk, uint32_t expert_budget,
                             uint32_t *last_router_E, uint32_t *last_eff_k, uint32_t *last_top_w_buf);

#endif /* KONT_METAL_GRAPH_INTERNAL_H */
