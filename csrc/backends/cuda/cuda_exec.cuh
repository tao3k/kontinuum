/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Full-Engine Execution Context & Dual-Slot Async Ticket Pipeline
 * (`ctx_create`, `ctx_destroy`, `plan_compile`, `submit_ticket`, `await_ticket`,
 * `inflight_slots`, `batch_logits_*`, `ticket_status`, ADR-0024).
 *
 * Supports all orthogonal capability axes (`GQA+QK-Norm | MLA | DSA Sparse-MLA |
 * Hybrid-SSM`) x `Dense SwiGLU | Sparse MoE Softmax & Sigmoid+Aux-Free Bias` across
 * all 9 weight dtypes (`F32`/`F16`/`Q4_0`/`BF16`/`FP8_E4M3`/`Q8_0`/`Q4_K_M`/`Q6_K`/`MXFP4`)
 * and `F32`/`F16`/`Q8_0` paged COW KV slabs with zero hardcoded stack limits.
 */

#ifndef KONT_CUDA_EXEC_CUH
#define KONT_CUDA_EXEC_CUH

#include "kont_model_spec.h"

#include <pthread.h>

#define KONT_CUDA_SLOTS 2u

/* =========================================================================
 * 1. CUDA Dual-Slot Context, Host/Device Launcher & Full Backend Vtable
 *    (Embed, RMSNorm, Matvec, SMEM Tiled GEMM live in `cuda_tiled_gemm.cuh`;
 *     GQA RoPE/Scatter, Bounded-SMEM Flash-GQA, Flash-MLA/DSA & SwiGLU live
 *     in `cuda_flash_attn.cuh` per ADR-0032.)
 * ========================================================================= */

typedef struct {
    const void *src_key;
    uint8_t    *packed_buf;
    uint64_t    scale_off;
} kont_cuda_fp8_pack_t;

typedef struct {
    kont_exec_ticket_t ticket;
    kont_exec_plan_t  *pinned_plan;
    kont_seq_t       **pinned_seqs;
    uint32_t           pinned_count;
    int32_t            batch_len;
    int32_t            compute_logits;
    int32_t            used_selective;
    uint32_t           sel_k;
    int32_t            in_flight;
    int32_t           *out_tokens;
    uint32_t          *sel_idx;
    uint32_t          *d_sel_idx;
    float             *slot_logits;
    cudaStream_t          stream;
    cudaEvent_t           start_event;
    cudaEvent_t           done_event;
    kont_cuda_wake_ctx_t  wake_ctx;
    kont_graph_cache_t    graph_cache;
} kont_cuda_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_model_spec_t   spec;
    kont_dag_desc_t     active_dag;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blks;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
    int32_t             wake_fd;
    cudaEvent_t         timeline_origin;
    double              tl_first_start_ms;
    double              tl_last_end_ms;
    int32_t             tl_has_window;
    kont_gpu_timeline_stats_t timeline;
    pthread_mutex_t     lock;
    kont_cuda_slot_t    slots[KONT_CUDA_SLOTS];
    float              *last_logits;
    uint32_t            last_logits_batch;
    kont_cuda_fp8_pack_t *fp8_packs;
    uint32_t            fp8_pack_len;
    uint32_t            fp8_pack_cap;
    /* Dynamically sized activation / MLA / DSA / Token-Grouped MoE device scratch buffers */
    float              *d_X;
    float              *d_XB;
    float              *d_XB2;
    float              *d_Q;
    float              *d_K;
    float              *d_V;
    float              *d_HB;
    float              *d_HB2;
    /* Split-8 Flash-Decoding & Lineage-Batched GQA scratch (0 B on MLA models) */
    float              *d_gqa_split_O;
    float              *d_gqa_split_MS;
    uint32_t           *d_lin_rows;
    uint32_t           *d_lin_sh_blks;
    uint32_t           *h_lin_rows;
    uint32_t           *h_lin_sh_blks;
    float              *d_mla_q;
    float              *d_mla_ckv;
    float              *d_mla_kpe;
    float              *d_mla_lat;
    float              *d_mla_qabs;
    float              *d_mla_olat;
    float              *d_mla_blk_scores;
    uint8_t            *d_mla_blk_sel;
    uint32_t           *d_moe_top_idx;
    float              *d_moe_top_w;
    float              *d_moe_probs;
    float              *d_moe_sel;
    uint8_t            *d_moe_used;
    uint32_t           *d_moe_counts;
    uint32_t           *d_moe_offsets;
    uint32_t           *d_moe_cursors;
    uint32_t           *d_moe_sorted_b;
    uint32_t           *d_moe_sorted_k;
    float              *d_moe_hb;
    float              *d_moe_out_bk;
    float              *d_sh_hb;
    float              *d_sh_out;
    /* Dynamically sized Hybrid Gated DeltaNet SSM device scratch (NULL for non-SSM) */
    float              *d_ssm_qkv;
    float              *d_ssm_qkv_act;
    float              *d_ssm_z;
    float              *d_ssm_a;
    float              *d_ssm_b;
    float              *d_ssm_o;
    float              *d_ssm_conv_work;
    float              *d_ssm_S_work;
    float              *d_ssm_qn_work;
    float              *d_ssm_kn_work;
    float              *d_ssm_ro_work;
    uint32_t           *d_ssm_chain_offsets;
    uint32_t           *d_ssm_chain_rows;
    uint32_t           *h_ssm_chain_offsets;
    uint32_t           *h_ssm_chain_rows;
    uint8_t            *d_ssm_spec_ring;
    size_t              d_ssm_spec_ring_cap;
    int32_t            *d_page_table;
    uint32_t           *d_positions;
    int32_t            *d_tokens;
} kont_cuda_ctx_t;

static uint64_t g_cuda_queue_inst = 1ULL;

static const uint8_t *cu_wt_ptr_and_meta(kont_cuda_ctx_t *cc, const kont_weight_tensor_t *wt,
                                         const float *f32_ptr, uint32_t rows, uint32_t cols,
                                         uint32_t *dt_out, uint64_t *q4_off_out) {
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = (uint32_t)wt->dtype;
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            for (uint32_t i = 0u; i < cc->fp8_pack_len; ++i) {
                if (cc->fp8_packs[i].src_key == wt->data) {
                    *q4_off_out = cc->fp8_packs[i].scale_off;
                    return cc->fp8_packs[i].packed_buf;
                }
            }
            uint32_t srows = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
            size_t sbytes = (size_t)srows * (size_t)wt->scale_cols * sizeof(float);
            size_t afp8   = (wt->byte_len + 15u) & ~(size_t)15u;
            uint8_t *buf  = NULL;
            if (cudaMalloc((void **)&buf, afp8 + 16u + sbytes) == cudaSuccess && buf) {
                cudaMemcpy(buf, wt->data, wt->byte_len, cudaMemcpyHostToDevice);
                uint32_t meta[4] = { wt->scale_block_r, wt->scale_block_c, wt->scale_cols, 0u };
                cudaMemcpy(buf + afp8, meta, sizeof(meta), cudaMemcpyHostToDevice);
                cudaMemcpy(buf + afp8 + 16u, wt->scale_inv, sbytes, cudaMemcpyHostToDevice);
                if (cc->fp8_pack_len == cc->fp8_pack_cap) {
                    uint32_t ncap = cc->fp8_pack_cap ? (cc->fp8_pack_cap * 2u) : 32u;
                    kont_cuda_fp8_pack_t *np = (kont_cuda_fp8_pack_t *)realloc(cc->fp8_packs, (size_t)ncap * sizeof(*np));
                    if (np) { cc->fp8_packs = np; cc->fp8_pack_cap = ncap; }
                }
                if (cc->fp8_pack_len < cc->fp8_pack_cap) {
                    cc->fp8_packs[cc->fp8_pack_len].src_key    = wt->data;
                    cc->fp8_packs[cc->fp8_pack_len].packed_buf = buf;
                    cc->fp8_packs[cc->fp8_pack_len].scale_off  = (uint64_t)afp8;
                    cc->fp8_pack_len++;
                    *q4_off_out = (uint64_t)afp8;
                    return buf;
                }
                cudaFree(buf);
            }
        }
        *q4_off_out = (wt->dtype == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, cols) : 0ULL;
        return (const uint8_t *)wt->data;
    }
    *dt_out = (uint32_t)KONT_DTYPE_F32;
    *q4_off_out = 0ULL;
    return (const uint8_t *)f32_ptr;
}

static inline void cu_launch_linear_dag(cudaStream_t stream,
                                        const kont_dag_desc_t *dag,
                                        const float *A, const uint8_t *W, float *C,
                                        uint32_t B, uint32_t N, uint32_t K,
                                        uint32_t dt, uint64_t q4_off) {
    if (kont_dag_cuda_ptq1_alg_collapse(dag, dt, K)) {
        cu_launch_gemm_ptq1_alg_0ulp(stream, A, W, C, B, N, K);
    } else {
        cu_launch_matvec(stream, A, W, C, B, N, K, dt, q4_off);
    }
}

static void cuda_release_slot_locked(kont_cuda_slot_t *slot) {
    for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
        if (slot->pinned_seqs[j]) {
            (void)kont_seq_release_all(slot->pinned_seqs[j]);
            slot->pinned_seqs[j] = NULL;
        }
    }
    slot->pinned_count = 0u;
    if (slot->pinned_plan) {
        kont_exec_plan_release(slot->pinned_plan);
        slot->pinned_plan = NULL;
    }
    slot->in_flight = 0;
}

static void cuda_ctx_destroy(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) {
        if (cc->slots[s].in_flight) {
            if (cc->slots[s].done_event) (void)cudaEventSynchronize(cc->slots[s].done_event);
            cuda_release_slot_locked(&cc->slots[s]);
        }
        if (cc->slots[s].done_event)  (void)cudaEventDestroy(cc->slots[s].done_event);
        if (cc->slots[s].start_event) (void)cudaEventDestroy(cc->slots[s].start_event);
        kont_graph_cache_clear(&cc->slots[s].graph_cache);
        if (cc->slots[s].stream)      (void)cudaStreamDestroy(cc->slots[s].stream);
        free(cc->slots[s].pinned_seqs);
        free(cc->slots[s].out_tokens);
        free(cc->slots[s].sel_idx);
        cudaFree(cc->slots[s].d_sel_idx);
        free(cc->slots[s].slot_logits);
    }
    if (cc->timeline_origin) (void)cudaEventDestroy(cc->timeline_origin);
    pthread_mutex_unlock(&cc->lock);
    pthread_mutex_destroy(&cc->lock);
    for (uint32_t i = 0u; i < cc->fp8_pack_len; ++i) cudaFree(cc->fp8_packs[i].packed_buf);
    free(cc->fp8_packs);
    free(cc->last_logits);
    cudaFree(cc->d_X); cudaFree(cc->d_XB); cudaFree(cc->d_XB2);
    cudaFree(cc->d_Q); cudaFree(cc->d_K); cudaFree(cc->d_V);
    cudaFree(cc->d_HB); cudaFree(cc->d_HB2);
    cudaFree(cc->d_gqa_split_O); cudaFree(cc->d_gqa_split_MS);
    cudaFree(cc->d_lin_rows); cudaFree(cc->d_lin_sh_blks);
    free(cc->h_lin_rows); free(cc->h_lin_sh_blks);
    cudaFree(cc->d_mla_q); cudaFree(cc->d_mla_ckv); cudaFree(cc->d_mla_kpe);
    cudaFree(cc->d_mla_lat); cudaFree(cc->d_mla_qabs);
    cudaFree(cc->d_mla_olat); cudaFree(cc->d_mla_blk_scores); cudaFree(cc->d_mla_blk_sel);
    cudaFree(cc->d_moe_top_idx); cudaFree(cc->d_moe_top_w); cudaFree(cc->d_moe_probs);
    cudaFree(cc->d_moe_sel); cudaFree(cc->d_moe_used);
    cudaFree(cc->d_moe_counts); cudaFree(cc->d_moe_offsets); cudaFree(cc->d_moe_cursors);
    cudaFree(cc->d_moe_sorted_b); cudaFree(cc->d_moe_sorted_k);
    cudaFree(cc->d_moe_hb); cudaFree(cc->d_moe_out_bk); cudaFree(cc->d_sh_hb); cudaFree(cc->d_sh_out);
    cudaFree(cc->d_ssm_qkv); cudaFree(cc->d_ssm_qkv_act); cudaFree(cc->d_ssm_z);
    cudaFree(cc->d_ssm_a); cudaFree(cc->d_ssm_b); cudaFree(cc->d_ssm_o);
    cudaFree(cc->d_ssm_conv_work); cudaFree(cc->d_ssm_S_work);
    cudaFree(cc->d_ssm_qn_work); cudaFree(cc->d_ssm_kn_work); cudaFree(cc->d_ssm_ro_work);
    cudaFree(cc->d_ssm_chain_offsets); cudaFree(cc->d_ssm_chain_rows);
    cudaFree(cc->d_ssm_spec_ring);
    free(cc->h_ssm_chain_offsets); free(cc->h_ssm_chain_rows);
    cudaFree(cc->d_page_table); cudaFree(cc->d_positions); cudaFree(cc->d_tokens);
    free(cc);
}

static void *cuda_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                             uint32_t max_batch, uint32_t max_seq_len) {
    if (!m || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)calloc(1u, sizeof(*cc));
    if (!cc) return NULL;
    cc->model          = m;
    if (!kont_model_spec_derive(m, &cc->spec)) {
        free(cc);
        return NULL;
    }
    kont_dag_desc_init_default(&cc->active_dag, 1u);
    cc->arena          = arena;
    cc->max_batch      = max_batch;
    cc->max_seq_len    = max_seq_len;
    cc->max_blks       = (max_seq_len + cc->spec.tokens_per_block - 1u) / cc->spec.tokens_per_block;
    if (cc->max_blks == 0u) cc->max_blks = 1u;
    cc->queue_instance = __sync_fetch_and_add(&g_cuda_queue_inst, 1ULL);
    cc->wake_fd        = -1;
    pthread_mutex_init(&cc->lock, NULL);

    const uint32_t B = max_batch, H = cc->spec.hidden_dim, KV = m->kv_dim, F = cc->spec.ffn_dim;
    const int is_mla = (cc->spec.attn_kind == KONT_ATTN_MLA_LATENT ||
                        cc->spec.attn_kind == KONT_ATTN_MLA_SPARSE_DSA);
    const int is_ssm = (cc->spec.attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM);
    const uint32_t E = cc->spec.n_routed_experts, K = cc->spec.n_experts_per_tok;

    cc->last_logits = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
    int ok = (cc->last_logits != NULL);
    for (uint32_t s = 0u; ok && s < KONT_CUDA_SLOTS; ++s) {
        cc->slots[s].pinned_seqs        = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
        cc->slots[s].out_tokens         = (int32_t *)calloc(B, sizeof(int32_t));
        cc->slots[s].sel_idx            = (uint32_t *)calloc(B, sizeof(uint32_t));
        cc->slots[s].slot_logits        = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
        cc->slots[s].wake_ctx.wake_fd_ptr = &cc->wake_fd;
        cc->slots[s].wake_ctx.slot_tag    = (uint8_t)s;
        kont_graph_cache_init(&cc->slots[s].graph_cache, kont_cuda_graph_handle_destroy);
        if (!cc->slots[s].pinned_seqs || !cc->slots[s].out_tokens || !cc->slots[s].sel_idx ||
            !cc->slots[s].slot_logits ||
            cudaMalloc((void **)&cc->slots[s].d_sel_idx, (size_t)B * sizeof(uint32_t)) != cudaSuccess ||
            cudaStreamCreate(&cc->slots[s].stream) != cudaSuccess ||
            cudaEventCreateWithFlags(&cc->slots[s].start_event, 0u) != cudaSuccess ||
            cudaEventCreateWithFlags(&cc->slots[s].done_event, 0u) != cudaSuccess) ok = 0;
    }
    if (ok && (cudaEventCreateWithFlags(&cc->timeline_origin, 0u) != cudaSuccess ||
               cudaEventRecord(cc->timeline_origin, cc->slots[0].stream) != cudaSuccess)) ok = 0;

    ok = ok && (cudaMalloc((void **)&cc->d_X,   (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_XB,  (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_XB2, (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_Q,   (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_K,   (size_t)B * (KV ? KV : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_V,   (size_t)B * (KV ? KV : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_HB,  (size_t)B * (F ? F : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_HB2, (size_t)B * (F ? F : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_page_table, (size_t)B * cc->max_blks * sizeof(int32_t)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_positions,  (size_t)B * sizeof(uint32_t)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_tokens,     (size_t)B * sizeof(int32_t)) == cudaSuccess);

    if (ok && !is_mla) {
        cc->h_lin_rows    = (uint32_t *)calloc(512u, sizeof(uint32_t));
        cc->h_lin_sh_blks = (uint32_t *)calloc(64u, sizeof(uint32_t));
        ok = (cc->h_lin_rows != NULL && cc->h_lin_sh_blks != NULL) &&
             (cudaMalloc((void **)&cc->d_gqa_split_O,  (size_t)B * KONT_CU_GQA_SPLITS * H * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_MS, (size_t)B * m->n_heads * KONT_CU_GQA_SPLITS * 2u * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_lin_rows,     512u * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_lin_sh_blks,  64u * sizeof(uint32_t)) == cudaSuccess);
    }
    if (ok && is_mla) {
        uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
        ok = (cudaMalloc((void **)&cc->d_mla_q,          (size_t)B * m->n_heads * q_hd * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_ckv,        (size_t)B * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_kpe,        (size_t)B * m->mla_qk_rope_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_lat,        (size_t)B * m->mla_latent_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_qabs,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_olat,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_scores, (size_t)B * m->n_heads * cc->max_blks * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_sel,    (size_t)B * m->n_heads * cc->max_blks * sizeof(uint8_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_O,    (size_t)B * m->n_heads * KONT_CU_MLA_SPLITS * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_MS,   (size_t)B * m->n_heads * KONT_CU_MLA_SPLITS * 2u * sizeof(float)) == cudaSuccess);
    }
    if (ok && is_ssm) {
        const uint32_t n_h   = m->ssm_n_heads;
        const uint32_t d_k   = m->ssm_head_k_dim;
        const uint32_t d_v   = m->ssm_head_v_dim;
        const uint32_t D_k   = n_h * d_k;
        const uint32_t D_v   = n_h * d_v;
        const uint32_t D_qkv = 2u * D_k + D_v;
        const uint32_t htaps = (m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 1u;
        cc->h_ssm_chain_offsets = (uint32_t *)calloc((size_t)B + 1u, sizeof(uint32_t));
        cc->h_ssm_chain_rows    = (uint32_t *)calloc((size_t)B, sizeof(uint32_t));
        ok = (cc->h_ssm_chain_offsets != NULL && cc->h_ssm_chain_rows != NULL) &&
             (cudaMalloc((void **)&cc->d_ssm_qkv,           (size_t)B * D_qkv * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_qkv_act,       (size_t)B * D_qkv * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_z,             (size_t)B * D_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_a,             (size_t)B * n_h * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_b,             (size_t)B * n_h * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_o,             (size_t)B * D_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_conv_work,     (size_t)B * D_qkv * htaps * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_S_work,        (size_t)B * n_h * d_k * d_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_qn_work,       (size_t)B * n_h * d_k * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_kn_work,       (size_t)B * n_h * d_k * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_ro_work,       (size_t)B * n_h * d_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_chain_offsets, ((size_t)B + 1u) * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_chain_rows,    (size_t)B * sizeof(uint32_t)) == cudaSuccess);
    }
    if (ok && E > 0u) {
        ok = (cudaMalloc((void **)&cc->d_moe_top_idx,  (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_top_w,    (size_t)B * K * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_probs,    (size_t)B * E * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sel,      (size_t)B * E * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_used,     (size_t)B * E * sizeof(uint8_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_counts,   (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_offsets,  (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_cursors,  (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sorted_b, (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sorted_k, (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_hb,       (size_t)B * K * m->moe_ffn_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_out_bk,   (size_t)B * K * H * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_sh_hb,        (m->shared_ffn_dim > 0u ? (size_t)B * m->shared_ffn_dim * sizeof(float) : 16u)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_sh_out,       (m->shared_ffn_dim > 0u ? (size_t)B * H * sizeof(float) : 16u)) == cudaSuccess);
    }
    if (!ok) { cuda_ctx_destroy(cc); return NULL; }
    return cc;
}

static int32_t cuda_zero_copy_arena(const void *ctx) { return ctx ? 1 : 0; }
static void   *cuda_plan_compile(void *ctx, kont_exec_regime_t, uint8_t) { return ctx ? (void *)1 : NULL; }
static void    cuda_plan_destroy(void *) {}

static int32_t cuda_exec_forward_0ulp(kont_cuda_ctx_t *cc, kont_cuda_slot_t *slot,
                                      kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                      int32_t deterministic_gemm, int32_t compute_logits) {
    const kont_model_t *m = cc->model;
    const kont_model_spec_t *mspec = &cc->spec;
    const uint32_t B = bc->cur_batch, H = mspec->hidden_dim, KV = m->kv_dim, F = mspec->ffn_dim;
    const int is_mla = (mspec->attn_kind == KONT_ATTN_MLA_LATENT ||
                        mspec->attn_kind == KONT_ATTN_MLA_SPARSE_DSA);
    const int is_ssm = (mspec->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM);
    const uint32_t kv_dt = (uint32_t)mspec->kv_dtype;
    const uint32_t slot_b = is_mla ? kont_mla_slot_bytes(mspec->mla_latent_dim, kv_dt)
                                   : kont_kv_slot_bytes(KV, kv_dt);
    cudaStream_t stream = slot->stream;
    (void)cudaEventRecord(slot->start_event, stream);

    /* Pass 1: COW-isolate every target block before populating page tables. */
    for (uint32_t b = 0u; b < B; ++b) {
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (blk_idx >= cc->max_blks) return 0;
        if (kont_seq_ensure_writable_block(bc->seqs[b], blk_idx) < 0) return 0;
    }
    for (uint32_t b = 0u; b < B; ++b) {
        uint32_t pos = bc->positions[b];
        uint32_t blk_idx = pos / m->tokens_per_block;
        cc->d_positions[b] = pos;
        cc->d_tokens[b]    = bc->in_tokens[b];
        for (uint32_t k = 0u; k <= blk_idx; ++k) {
            cc->d_page_table[(size_t)b * cc->max_blks + k] = bc->seqs[b]->block_ids[k];
        }
    }

    uint32_t lin_tg_rows = 0u, lin_n_groups = 0u;
    uint64_t lin_slabs_saved = 0ULL;
    int use_lineage_gqa = 0;
    if (!is_mla && m->tokens_per_block == 16u && cc->d_lin_rows && cc->d_lin_sh_blks &&
        kont_dag_cuda_lineage_gqa(&cc->active_dag, B)) {
        use_lineage_gqa = kont_lineage_build_plan_flat(
            cc->d_page_table, cc->d_positions, B, cc->max_blks, 16u,
            cc->h_lin_rows, cc->h_lin_sh_blks, &lin_tg_rows, &lin_n_groups, &lin_slabs_saved);
        if (use_lineage_gqa && lin_n_groups > 0u) {
            (void)cudaMemcpy(cc->d_lin_rows, cc->h_lin_rows,
                             (size_t)lin_n_groups * lin_tg_rows * sizeof(uint32_t), cudaMemcpyHostToDevice);
            (void)cudaMemcpy(cc->d_lin_sh_blks, cc->h_lin_sh_blks,
                             (size_t)lin_n_groups * sizeof(uint32_t), cudaMemcpyHostToDevice);
        } else {
            use_lineage_gqa = 0;
        }
    }

    /* ADR-0037 Bucketed CUDA Graph Capture & Replay:
     * Invalidate stale plans fail-closed; on bucket hit replay entire layer graph
     * with ONE `cudaGraphLaunch` call (zero per-layer CPU launch overhead!). */
    const uint64_t active_plan_id = plan ? plan->plan_id : 0ULL;
    const uint64_t active_digest  = ((uint64_t)(uintptr_t)m) ^
                                    ((uint64_t)m->n_layers << 16u) ^
                                    ((uint64_t)m->vocab_size << 32u) ^
                                    cc->active_dag.dag_digest_fnv64;
    (void)kont_graph_cache_invalidate_stale(&slot->graph_cache, active_plan_id, active_digest);
    const int can_graph = (compute_logits != 2) && !use_lineage_gqa &&
                          kont_cuda_graph_capture_eligible_dag(B, is_ssm, &cc->active_dag);
    kont_graph_capture_key_t gkey = kont_cuda_make_graph_key(
        active_plan_id, active_digest, B, compute_logits, deterministic_gemm, kv_dt, (uint32_t)mspec->state_kind);
    kont_cuda_graph_handle_t *ghit = can_graph
        ? (kont_cuda_graph_handle_t *)kont_graph_cache_lookup(&slot->graph_cache, &gkey)
        : NULL;
    int capturing_now = 0;
    if (ghit && ghit->exec) {
        (void)cudaGraphLaunch(ghit->exec, stream);
#if !defined(KONT_CUDA_CI_HOST_HARNESS)
        (void)cudaEventRecord(slot->done_event, stream);
        if (__atomic_load_n(&cc->wake_fd, __ATOMIC_ACQUIRE) >= 0) {
            (void)cudaLaunchHostFunc(stream, cuda_wake_host_cb, &slot->wake_ctx);
        }
        return (int32_t)B;
#endif
    } else if (can_graph) {
        /* Pre-warm any lazy 2D FP8 packs BEFORE `cudaStreamBeginCapture` (no cudaMalloc in capture). */
        uint32_t dt_tmp = 0u; uint64_t off_tmp = 0ULL;
        (void)cu_wt_ptr_and_meta(cc, &m->wt_tok_embed, m->tok_embed, m->vocab_size, H, &dt_tmp, &off_tmp);
        if (compute_logits) (void)cu_wt_ptr_and_meta(cc, &m->wt_lm_head, m->lm_head, m->vocab_size, H, &dt_tmp, &off_tmp);
        for (uint32_t l = 0u; l < mspec->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            if (is_mla) {
                uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_q,   lw->mla_w_q,   m->n_heads * q_hd, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_dkv, lw->mla_w_dkv, m->mla_kv_lora_rank, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_kr,  lw->mla_w_kr,  m->mla_qk_rope_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_uk,  lw->mla_w_uk,  m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_uv,  lw->mla_w_uv,  m->n_heads * m->mla_v_head_dim,  m->mla_kv_lora_rank, &dt_tmp, &off_tmp);
            } else {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_q, lw->wq, H,  H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_k, lw->wk, KV, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_v, lw->wv, KV, H, &dt_tmp, &off_tmp);
            }
            (void)cu_wt_ptr_and_meta(cc, &lw->wt_o, lw->wo, H, H, &dt_tmp, &off_tmp);
            if (mspec->n_routed_experts > 0u) {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_router, lw->moe_router, m->n_routed_experts, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_gate,   lw->moe_w_gate, m->n_routed_experts * m->moe_ffn_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_up,     lw->moe_w_up,   m->n_routed_experts * m->moe_ffn_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_down,   lw->moe_w_down, m->n_routed_experts * H, m->moe_ffn_dim, &dt_tmp, &off_tmp);
                if (m->shared_ffn_dim > 0u) {
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_gate, lw->moe_sh_gate, m->shared_ffn_dim, H, &dt_tmp, &off_tmp);
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_up,   lw->moe_sh_up,   m->shared_ffn_dim, H, &dt_tmp, &off_tmp);
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_down, lw->moe_sh_down, H, m->shared_ffn_dim, &dt_tmp, &off_tmp);
                }
            } else {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_gate, lw->w_gate, F, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_up,   lw->w_up,   F, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_down, lw->w_down, H, F, &dt_tmp, &off_tmp);
            }
        }
        if (cudaStreamBeginCapture(stream, cudaStreamCaptureModeThreadLocal) == cudaSuccess) {
            capturing_now = 1;
        }
    }

    uint32_t n_ssm_chains = 0u;
    size_t ssm_layer_b = 0u, ssm_ring_row_stride_f32 = 0u;
    int ssm_ring_on = 0;
    if (is_ssm) {
        n_ssm_chains = kont_hybrid_build_causal_chains(bc, cc->h_ssm_chain_offsets, cc->h_ssm_chain_rows);
        cudaMemcpy(cc->d_ssm_chain_offsets, cc->h_ssm_chain_offsets,
                   ((size_t)n_ssm_chains + 1u) * sizeof(uint32_t), cudaMemcpyHostToDevice);
        cudaMemcpy(cc->d_ssm_chain_rows, cc->h_ssm_chain_rows,
                   (size_t)B * sizeof(uint32_t), cudaMemcpyHostToDevice);
        ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
        if (bc->spec_ssm_capture && bc->spec_ssm_ring && m->ssm_n_layers > 0u && ssm_layer_b > 0u) {
            size_t need_ring = (size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b;
            if (need_ring <= bc->spec_ssm_ring_cap_bytes) {
                if (cc->d_ssm_spec_ring_cap < need_ring) {
                    cudaFree(cc->d_ssm_spec_ring);
                    cc->d_ssm_spec_ring = NULL;
                    cc->d_ssm_spec_ring_cap = 0u;
                    if (cudaMalloc((void **)&cc->d_ssm_spec_ring, need_ring) != cudaSuccess) return 0;
                    cc->d_ssm_spec_ring_cap = need_ring;
                }
                ssm_ring_row_stride_f32 = ((size_t)m->ssm_n_layers * ssm_layer_b) / sizeof(float);
                ssm_ring_on = 1;
            }
        }
    }

    uint32_t max_pos = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (bc->positions[b] > max_pos) max_pos = bc->positions[b];
    }
    const int use_splitk_gqa = (!is_mla && cc->d_gqa_split_O && cc->d_gqa_split_MS &&
                                kont_dag_cuda_splitk_gqa(&cc->active_dag, max_pos)) ? 1 : 0;

    uint32_t dt_emb = 0u; uint64_t off_emb = 0ULL;
    const uint8_t *w_emb = cu_wt_ptr_and_meta(cc, &m->wt_tok_embed, m->tok_embed, m->vocab_size, H, &dt_emb, &off_emb);
    cu_launch_embed_8dt_0ulp(stream, w_emb, cc->d_tokens, cc->d_X, B, H, dt_emb, off_emb);

    /* Hoist Layer-0 pre-attention RMSNorm once; subsequent layer transitions fuse
     * post-FFN residual reduction + next rms_att / rms_final in a single 256-thread pass. */
    if (mspec->n_layers > 0u) {
        cu_launch_rmsnorm_0ulp(stream, cc->d_X, m->layers[0].rms_att, cc->d_XB, B, H, m->rms_eps);
    }

    uint32_t ssm_layer_slot = 0u;
    for (uint32_t l = 0u; l < mspec->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const float *next_rms = (l + 1u < mspec->n_layers)
            ? m->layers[l + 1u].rms_att
            : (compute_logits ? m->rms_final : NULL);
        int attn_ran = 0;
        for (uint32_t oi = 0u; oi < mspec->layer_op_count; ++oi) {
            kont_graph_op_kind_t op = mspec->layer_ops[oi];
            if (op == KONT_GRAPH_OP_RMSNORM_ATT) {
                /* Already computed by Layer-0 hoist or fused into previous layer's post-FFN kernel. */
            } else if (!attn_ran && (op == KONT_GRAPH_OP_SSM_DELTANET ||
                                     op == KONT_GRAPH_OP_MLA_LATENT_PROJ ||
                                     op == KONT_GRAPH_OP_QKV_PROJ)) {
                attn_ran = 1;
                if (is_ssm_layer) {
            const uint32_t n_h = m->ssm_n_heads, d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
            const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
            uint32_t dt_qkv, dt_z, dt_a, dt_b; uint64_t off_qkv, off_z, off_a, off_b;
            const uint8_t *w_qkv = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_qkv, lw->ssm_w_qkv, D_qkv, H, &dt_qkv, &off_qkv);
            const uint8_t *w_z   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_z,   lw->ssm_w_z,   D_v,   H, &dt_z,   &off_z);
            const uint8_t *w_a   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_a,   lw->ssm_w_a,   n_h,   H, &dt_a,   &off_a);
            const uint8_t *w_b   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_b,   lw->ssm_w_b,   n_h,   H, &dt_b,   &off_b);
            const uint8_t *ssm_Ws[4] = { w_qkv, w_z, w_a, w_b };
            float         *ssm_Cs[4] = { cc->d_ssm_qkv, cc->d_ssm_z, cc->d_ssm_a, cc->d_ssm_b };
            const uint32_t ssm_Ns[4] = { D_qkv, D_v, n_h, n_h };
            const uint32_t ssm_ds[4] = { dt_qkv, dt_z, dt_a, dt_b };
            const uint64_t ssm_os[4] = { off_qkv, off_z, off_a, off_b };
            cu_launch_multi_proj_9dt(stream, cc->d_XB, 4u, ssm_Ws, ssm_Cs, ssm_Ns, ssm_ds, ssm_os, B, H);
            float *ring_layer = ssm_ring_on
                ? (float *)(cc->d_ssm_spec_ring + (size_t)ssm_layer_slot * ssm_layer_b) : NULL;
            const uint32_t ssm_state_mode =
                (kont_dag_cuda_gdn_state_q8_allowed(&cc->active_dag, deterministic_gemm) && (((size_t)d_k * d_v) & 31u) == 0u)
                    ? KONT_CU_SSM_STATE_Q8
                    : (kont_dag_cuda_gdn_state_f16_allowed(&cc->active_dag, deterministic_gemm)
                           ? KONT_CU_SSM_STATE_F16 : KONT_CU_SSM_STATE_F32);
            kont_cu_ssm_params_t sp = {
                n_ssm_chains, n_h, d_k, d_v, m->ssm_conv_kernel, D_qkv,
                m->tokens_per_block, cc->max_blks, cc->arena->bytes_per_block,
                (uint32_t)m->layer_slab_offsets[l], (uint32_t)ssm_ring_on,
                (uint64_t)ssm_ring_row_stride_f32, m->rms_eps, ssm_state_mode
            };
            cu_launch_ssm_layer_0ulp(stream, cc->d_ssm_qkv, lw->ssm_conv_w, cc->d_ssm_qkv_act,
                                     cc->d_ssm_z, cc->d_ssm_a, cc->d_ssm_b,
                                     lw->ssm_a_bias, lw->ssm_norm_w, cc->d_ssm_o,
                                     cc->arena->slab_mem, ring_layer,
                                     cc->d_ssm_conv_work, cc->d_ssm_S_work,
                                     cc->d_ssm_qn_work, cc->d_ssm_kn_work, cc->d_ssm_ro_work,
                                     cc->d_page_table, cc->d_positions,
                                     cc->d_ssm_chain_offsets, cc->d_ssm_chain_rows, sp);
            ssm_layer_slot++;
        } else if (is_mla) {
            uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
            uint32_t dt_q, dt_dkv, dt_kr, dt_uk, dt_uv;
            uint64_t off_q, off_dkv, off_kr, off_uk, off_uv;
            const uint8_t *w_q   = cu_wt_ptr_and_meta(cc, &lw->wt_mla_q,   lw->mla_w_q,   m->n_heads * q_hd, H, &dt_q, &off_q);
            const uint8_t *w_dkv = cu_wt_ptr_and_meta(cc, &lw->wt_mla_dkv, lw->mla_w_dkv, m->mla_kv_lora_rank, H, &dt_dkv, &off_dkv);
            const uint8_t *w_kr  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_kr,  lw->mla_w_kr,  m->mla_qk_rope_dim, H, &dt_kr, &off_kr);
            const uint8_t *w_uk  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_uk,  lw->mla_w_uk,  m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, &dt_uk, &off_uk);
            const uint8_t *w_uv  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_uv,  lw->mla_w_uv,  m->n_heads * m->mla_v_head_dim,  m->mla_kv_lora_rank, &dt_uv, &off_uv);
            kont_cu_mla_params_t mp = {
                off_dkv, off_kr, off_uk, off_uv,
                B, H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
                m->mla_v_head_dim, m->mla_latent_dim, l, m->tokens_per_block, cc->max_blks,
                cc->arena->bytes_per_block, slot_b, kv_dt, m->rope_neox, m->mla_sparse_topk_blocks,
                dt_dkv, dt_kr, dt_uk, dt_uv, m->rope_theta, m->rms_eps
            };
            const uint8_t *mla_Ws[3] = { w_q, w_dkv, w_kr };
            float         *mla_Cs[3] = { cc->d_mla_q, cc->d_mla_ckv, cc->d_mla_kpe };
            const uint32_t mla_Ns[3] = { m->n_heads * q_hd, m->mla_kv_lora_rank, m->mla_qk_rope_dim };
            const uint32_t mla_ds[3] = { dt_q, dt_dkv, dt_kr };
            const uint64_t mla_os[3] = { off_q, off_dkv, off_kr };
            cu_launch_multi_proj_9dt(stream, cc->d_XB, 3u, mla_Ws, mla_Cs, mla_Ns, mla_ds, mla_os, B, H);
            cu_launch_mla_q_rope_inplace_0ulp(stream, cc->d_mla_q, cc->d_positions, B, m->n_heads,
                                              m->mla_qk_nope_dim, m->mla_qk_rope_dim, m->rope_neox, m->rope_theta);
            cu_launch_mla_norm_rope_scatter_0ulp(stream, cc->d_mla_ckv, lw->mla_kv_norm, cc->d_mla_kpe,
                                                 cc->d_positions, cc->d_page_table, cc->arena->slab_mem,
                                                 cc->d_mla_lat, mp);
            if (cc->d_gqa_split_O && cc->d_gqa_split_MS &&
                kont_dag_cuda_splitk_mla(&cc->active_dag, max_pos, m->mla_sparse_topk_blocks)) {
                cu_launch_flash_mla_split8_0ulp(stream, cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                                cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                                cc->d_gqa_split_O, cc->d_gqa_split_MS, mp);
            } else {
                cu_launch_flash_mla_dsa_0ulp(stream, cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                             cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                             cc->d_mla_blk_scores, cc->d_mla_blk_sel, mp);
            }
        } else {
            uint8_t *gqa_slab = is_ssm ? (cc->arena->slab_mem + m->layer_slab_offsets[l]) : cc->arena->slab_mem;
            uint32_t gqa_layer = is_ssm ? 0u : l;
            uint32_t dt_q, dt_k, dt_v; uint64_t off_q, off_k, off_v;
            const uint8_t *wq = cu_wt_ptr_and_meta(cc, &lw->wt_q, lw->wq, H,  H, &dt_q, &off_q);
            const uint8_t *wk = cu_wt_ptr_and_meta(cc, &lw->wt_k, lw->wk, KV, H, &dt_k, &off_k);
            const uint8_t *wv = cu_wt_ptr_and_meta(cc, &lw->wt_v, lw->wv, KV, H, &dt_v, &off_v);
            const uint8_t *qkv_Ws[3] = { wq, wk, wv };
            float         *qkv_Cs[3] = { cc->d_Q, cc->d_K, cc->d_V };
            const uint32_t qkv_Ns[3] = { H, KV, KV };
            const uint32_t qkv_ds[3] = { dt_q, dt_k, dt_v };
            const uint64_t qkv_os[3] = { off_q, off_k, off_v };
            cu_launch_multi_proj_9dt(stream, cc->d_XB, 3u, qkv_Ws, qkv_Cs, qkv_Ns, qkv_ds, qkv_os, B, H);
            cu_launch_gqa_rope_scatter_0ulp(stream, cc->d_Q, cc->d_K, cc->d_V, gqa_slab,
                                            cc->d_page_table, cc->d_positions,
                                            lw->bq, lw->bk, lw->bv, lw->q_norm, lw->k_norm,
                                            B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                            gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b,
                                            cc->max_blks, kv_dt, m->has_qkv_bias, m->has_qk_norm,
                                            m->rope_neox, m->rope_theta, m->rms_eps);
            if (use_lineage_gqa) {
                cu_launch_flash_gqa_lineage_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                                 cc->d_lin_rows, cc->d_lin_sh_blks, cc->d_XB,
                                                 B, lin_tg_rows, lin_n_groups, H, KV,
                                                 m->n_heads, m->n_kv_heads, m->head_dim,
                                                 gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block,
                                                 slot_b, cc->max_blks, kv_dt);
            } else if (use_splitk_gqa) {
                cu_launch_flash_gqa_split8_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                                cc->d_gqa_split_O, cc->d_gqa_split_MS, cc->d_XB,
                                                B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                                gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
            } else {
                cu_launch_flash_gqa_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                         cc->d_XB, B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                         gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
            }
                }
            } else if (op == KONT_GRAPH_OP_O_PROJ) {
                uint32_t o_k = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : H;
                const float *o_in = is_ssm_layer ? cc->d_ssm_o : cc->d_XB;
                uint32_t dt_o; uint64_t off_o;
                const uint8_t *wo = cu_wt_ptr_and_meta(cc, &lw->wt_o, lw->wo, H, o_k, &dt_o, &off_o);
                cu_launch_linear_dag(stream, &cc->active_dag, o_in, wo, cc->d_XB2, B, H, o_k, dt_o, off_o);
            } else if (op == KONT_GRAPH_OP_RESIDUAL_RMS_FFN) {
                cu_launch_residual_add_rmsnorm_0ulp(stream, cc->d_X, cc->d_XB2, lw->rms_ffn,
                                                    cc->d_XB, B, H, m->rms_eps);
            } else if (op == KONT_GRAPH_OP_SPARSE_MOE_FFN) {
                uint32_t dt_r, dt_g, dt_u, dt_d, dt_sg = 0u, dt_su = 0u, dt_sd = 0u;
                uint64_t off_r, off_g, off_u, off_d, off_sg = 0ULL, off_su = 0ULL, off_sd = 0ULL;
                const uint8_t *wr = cu_wt_ptr_and_meta(cc, &lw->wt_moe_router, lw->moe_router, m->n_routed_experts, H, &dt_r, &off_r);
                const uint8_t *wg = cu_wt_ptr_and_meta(cc, &lw->wt_moe_gate, lw->moe_w_gate, m->n_routed_experts * m->moe_ffn_dim, H, &dt_g, &off_g);
                const uint8_t *wu = cu_wt_ptr_and_meta(cc, &lw->wt_moe_up,   lw->moe_w_up,   m->n_routed_experts * m->moe_ffn_dim, H, &dt_u, &off_u);
                const uint8_t *wd = cu_wt_ptr_and_meta(cc, &lw->wt_moe_down, lw->moe_w_down, m->n_routed_experts * H, m->moe_ffn_dim, &dt_d, &off_d);
                const uint8_t *wsg = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_gate, lw->moe_sh_gate, m->shared_ffn_dim, H, &dt_sg, &off_sg) : NULL;
                const uint8_t *wsu = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_up,   lw->moe_sh_up,   m->shared_ffn_dim, H, &dt_su, &off_su) : NULL;
                const uint8_t *wsd = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_down, lw->moe_sh_down, H, m->shared_ffn_dim, &dt_sd, &off_sd) : NULL;
                kont_cu_moe_params_t moep = {
                    off_r, off_g, off_u, off_d, off_sg, off_su, off_sd,
                    B, H, m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
                    m->moe_norm_topk_prob, m->moe_routing_kind, dt_r, dt_g, dt_u, dt_d, dt_sg, dt_su, dt_sd
                };
                cu_launch_matvec(stream, cc->d_XB, wr, cc->d_moe_probs, B, m->n_routed_experts, H, dt_r, off_r);
                cu_launch_moe_router_select_topk_0ulp(stream, cc->d_moe_probs, lw->moe_router_bias,
                                                      cc->d_moe_top_idx, cc->d_moe_top_w,
                                                      cc->d_moe_sel, cc->d_moe_used, moep);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
                blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_build_group_plan(cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
                                             cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                             B, m->n_routed_experts, m->n_experts_per_tok);
#else
                kont_cu_moe_build_group_plan<<<dim3(1u, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
                    cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
                    cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                    B, m->n_routed_experts, m->n_experts_per_tok);
#endif
                cu_launch_moe_grouped_fused_9dt(stream, cc->d_XB, wg, wu, wd,
                                                cc->d_moe_counts, cc->d_moe_offsets,
                                                cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                                cc->d_moe_hb, cc->d_moe_out_bk, moep);
                if (m->shared_ffn_dim > 0u && wsg && wsu && wsd) {
                    cu_launch_fused_gate_up_swiglu_9dt(stream, cc->d_XB, wsg, wsu, cc->d_sh_hb,
                                                       B, m->shared_ffn_dim, H, dt_sg, off_sg, dt_su, off_su);
                    cu_launch_matvec(stream, cc->d_sh_hb, wsd, cc->d_sh_out, B, H, m->shared_ffn_dim, dt_sd, off_sd);
                }
                const int fuse_cross_rms = (next_rms != NULL &&
                                            (cc->active_dag.flags & KONT_DAG_CUDA_CROSS_LAYER_RMS) != 0u);
                cu_launch_moe_canonical_reduce_rmsnorm_0ulp(stream, cc->d_moe_out_bk, cc->d_moe_top_w,
                                                            (m->shared_ffn_dim > 0u && wsd) ? cc->d_sh_out : NULL,
                                                            cc->d_X,
                                                            fuse_cross_rms ? next_rms : NULL,
                                                            fuse_cross_rms ? cc->d_XB : NULL,
                                                            B, H, m->n_experts_per_tok, m->shared_ffn_dim, m->rms_eps);
                if (next_rms && !fuse_cross_rms) {
                    cu_launch_rmsnorm_0ulp(stream, cc->d_X, next_rms, cc->d_XB, B, H, m->rms_eps);
                }
            } else if (op == KONT_GRAPH_OP_DENSE_SWIGLU_FFN) {
                uint32_t dt_g, dt_u, dt_d; uint64_t off_g, off_u, off_d;
                const uint8_t *wg = cu_wt_ptr_and_meta(cc, &lw->wt_gate, lw->w_gate, F, H, &dt_g, &off_g);
                const uint8_t *wu = cu_wt_ptr_and_meta(cc, &lw->wt_up,   lw->w_up,   F, H, &dt_u, &off_u);
                const uint8_t *wd = cu_wt_ptr_and_meta(cc, &lw->wt_down, lw->w_down, H, F, &dt_d, &off_d);
                cu_launch_fused_gate_up_swiglu_9dt(stream, cc->d_XB, wg, wu, cc->d_HB,
                                                   B, F, H, dt_g, off_g, dt_u, off_u);
                cu_launch_linear_dag(stream, &cc->active_dag, cc->d_HB, wd, cc->d_XB2, B, H, F, dt_d, off_d);
                if (next_rms) {
                    cu_launch_residual_add_rmsnorm_0ulp(stream, cc->d_X, cc->d_XB2, next_rms, cc->d_XB, B, H, m->rms_eps);
                } else {
                    cu_launch_residual_add_0ulp(stream, cc->d_X, cc->d_XB2, B * H);
                }
            }
        }
    }

    if (ssm_ring_on && cc->d_ssm_spec_ring && bc->spec_ssm_ring) {
        size_t copy_b = (size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b;
        cudaMemcpy(bc->spec_ssm_ring, cc->d_ssm_spec_ring, copy_b, cudaMemcpyDeviceToHost);
    }

    slot->used_selective = 0;
    slot->sel_k = 0u;
    if (compute_logits) {
        if (mspec->n_layers == 0u) {
            cu_launch_rmsnorm_0ulp(stream, cc->d_X, m->rms_final, cc->d_XB, B, H, m->rms_eps);
        }
        uint32_t dt_lm; uint64_t off_lm;
        const uint8_t *w_lm = cu_wt_ptr_and_meta(cc, &m->wt_lm_head, m->lm_head, m->vocab_size, H, &dt_lm, &off_lm);
        if (kont_dag_cuda_selective_logits(&cc->active_dag, compute_logits) && bc->want_logits) {
            uint32_t sel_k = 0u;
            for (uint32_t b = 0u; b < B; ++b) {
                if (bc->want_logits[b]) slot->sel_idx[sel_k++] = b;
            }
            slot->used_selective = 1;
            slot->sel_k = sel_k;
            if (sel_k > 0u) {
                cudaMemcpy(slot->d_sel_idx, slot->sel_idx, (size_t)sel_k * sizeof(uint32_t), cudaMemcpyHostToDevice);
                cu_launch_gather_rows_f32(stream, cc->d_XB, cc->d_XB2, slot->d_sel_idx, sel_k, H);
                cu_launch_linear_dag(stream, &cc->active_dag, cc->d_XB2, w_lm, slot->slot_logits, sel_k, m->vocab_size, H, dt_lm, off_lm);
            }
        } else {
            cu_launch_linear_dag(stream, &cc->active_dag, cc->d_XB, w_lm, slot->slot_logits, B, m->vocab_size, H, dt_lm, off_lm);
        }
    }
    if (capturing_now) {
        cudaGraph_t cap_graph = NULL;
        if (cudaStreamEndCapture(stream, &cap_graph) == cudaSuccess && cap_graph) {
            cudaGraphExec_t cap_exec = NULL;
            if (cudaGraphInstantiate(&cap_exec, cap_graph, 0ULL) == cudaSuccess && cap_exec) {
                kont_cuda_graph_handle_t *gh = (kont_cuda_graph_handle_t *)calloc(1u, sizeof(*gh));
                if (gh) {
                    gh->exec = cap_exec;
                    if (kont_graph_cache_insert(&slot->graph_cache, &gkey, gh)) {
                        (void)cudaGraphLaunch(cap_exec, stream);
                    }
                } else {
                    (void)cudaGraphExecDestroy(cap_exec);
                }
            }
            (void)cudaGraphDestroy(cap_graph);
        }
    }
    (void)cudaEventRecord(slot->done_event, stream);
    if (__atomic_load_n(&cc->wake_fd, __ATOMIC_ACQUIRE) >= 0) {
        (void)cudaLaunchHostFunc(stream, cuda_wake_host_cb, &slot->wake_ctx);
    }
    return (int32_t)B;
}

static kont_exec_ticket_t cuda_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                             int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_CUDA, -1, 0ULL, 0ULL, 0ULL };
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || !plan || !bc || bc->cur_batch == 0u || bc->cur_batch > cc->max_batch) return invalid;

    pthread_mutex_lock(&cc->lock);
    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) {
        if (!cc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) { pthread_mutex_unlock(&cc->lock); return invalid; }

    kont_cuda_slot_t *slot = &cc->slots[slot_id];
    slot->pinned_count = 0u;
    for (uint32_t b = 0u; b < bc->cur_batch; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int seen = 0;
        for (uint32_t k = 0u; k < b; ++k) if (bc->seqs[k] == seq) { seen = 1; break; }
        if (!seen) {
            kont_seq_t *pin = kont_seq_fork(seq);
            if (!pin) {
                cuda_release_slot_locked(slot);
                pthread_mutex_unlock(&cc->lock);
                return invalid;
            }
            slot->pinned_seqs[slot->pinned_count++] = pin;
        }
    }

    cc->active_dag = plan->dag;
    int32_t ran = cuda_exec_forward_0ulp(cc, slot, plan, bc, deterministic_gemm, compute_logits);
    if (ran <= 0) {
        cuda_release_slot_locked(slot);
        pthread_mutex_unlock(&cc->lock);
        return invalid;
    }
    kont_exec_plan_retain(plan);
    slot->pinned_plan    = plan;
    slot->batch_len      = ran;
    slot->compute_logits = compute_logits;
    slot->in_flight      = 1;
    cc->submitted_epoch++;
    slot->ticket.backend_id     = (int32_t)KONT_BACKEND_CUDA;
    slot->ticket.slot_id        = slot_id;
    slot->ticket.queue_instance = cc->queue_instance;
    slot->ticket.submit_epoch   = cc->submitted_epoch;
    slot->ticket.plan_id        = plan->plan_id;
    kont_exec_ticket_t out = slot->ticket;
    pthread_mutex_unlock(&cc->lock);
    return out;
}

static int32_t cuda_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CUDA ||
        ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CUDA_SLOTS) return 0;

    pthread_mutex_lock(&cc->lock);
    kont_cuda_slot_t *slot = &cc->slots[ticket.slot_id];
    if (!slot->in_flight || ticket.submit_epoch != slot->ticket.submit_epoch ||
        ticket.submit_epoch != cc->retired_epoch + 1u) {
        pthread_mutex_unlock(&cc->lock);
        return 0;
    }
    (void)cudaEventSynchronize(slot->done_event);
    float s_ms = 0.0f, e_ms = 0.0f;
    if (cc->timeline_origin && slot->start_event && slot->done_event &&
        cudaEventElapsedTime(&s_ms, cc->timeline_origin, slot->start_event) == cudaSuccess &&
        cudaEventElapsedTime(&e_ms, cc->timeline_origin, slot->done_event) == cudaSuccess) {
        cuda_timeline_record_interval(&cc->timeline, &cc->tl_first_start_ms,
                                      &cc->tl_last_end_ms, &cc->tl_has_window,
                                      (double)s_ms, (double)e_ms);
    }
    int32_t ran = slot->batch_len;
    if (slot->compute_logits && cc->last_logits && slot->slot_logits && ran > 0) {
        const uint32_t V = cc->model->vocab_size;
        cc->last_logits_batch = (uint32_t)ran;
        if (slot->used_selective) {
            for (int32_t b = 0; b < ran; ++b) slot->out_tokens[b] = -1;
            for (uint32_t k = 0u; k < slot->sel_k; ++k) {
                uint32_t orig_b = slot->sel_idx[k];
                if (orig_b >= (uint32_t)ran) continue;
                const float *lg = slot->slot_logits + (size_t)k * V;
                memcpy(cc->last_logits + (size_t)orig_b * V, lg, (size_t)V * sizeof(float));
                const kont_bitset_t *mask = (bc && orig_b < bc->max_batch) ? bc->masks[orig_b] : NULL;
                slot->out_tokens[orig_b] = kont_cu_masked_argmax_f32_row(lg, mask, V);
            }
        } else {
            memcpy(cc->last_logits, slot->slot_logits, (size_t)ran * V * sizeof(float));
            for (int32_t b = 0; b < ran; ++b) {
                const float *lg = slot->slot_logits + (size_t)b * V;
                const kont_bitset_t *mask = (bc && (uint32_t)b < bc->max_batch) ? bc->masks[b] : NULL;
                slot->out_tokens[b] = kont_cu_masked_argmax_f32_row(lg, mask, V);
            }
        }
    }
    if (bc && ran > 0) {
        if (slot->compute_logits) memcpy(bc->out_tokens, slot->out_tokens, (size_t)ran * sizeof(int32_t));
        else memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
    cc->retired_epoch = ticket.submit_epoch;
    cuda_release_slot_locked(slot);
    pthread_mutex_unlock(&cc->lock);
    return ran;
}

static int32_t cuda_inflight_slots(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return 0;
    int32_t n = 0;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) if (cc->slots[s].in_flight) ++n;
    pthread_mutex_unlock(&cc->lock);
    return n;
}

static uint64_t cuda_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    if (!cc || !cc->model || batch_idx >= cc->last_logits_batch || !cc->last_logits) return 0ULL;
    const uint32_t V = cc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)cc->last_logits + (size_t)batch_idx * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0u; i < V; ++i) { h ^= (uint64_t)words[i]; h *= 1099511628211ULL; }
    return h;
}
static int32_t cuda_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    if (!cc || !cc->model || idx_a >= cc->last_logits_batch || idx_b >= cc->last_logits_batch) return 0;
    const uint32_t V = cc->model->vocab_size;
    return (memcmp(cc->last_logits + (size_t)idx_a * V, cc->last_logits + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}
static const float *cuda_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    return (!cc || !cc->model || !cc->last_logits || batch_idx >= cc->last_logits_batch) ? NULL : (cc->last_logits + (size_t)batch_idx * cc->model->vocab_size);
}
static int32_t cuda_gpu_timeline_stats(const void *ctx, kont_gpu_timeline_stats_t *out) {
    if (!ctx || !out) return 0;
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    pthread_mutex_lock(&cc->lock); *out = cc->timeline; pthread_mutex_unlock(&cc->lock);
    return 1;
}
static void cuda_gpu_timeline_reset(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    memset(&cc->timeline, 0, sizeof(cc->timeline));
    cc->tl_first_start_ms = 0.0; cc->tl_last_end_ms = 0.0; cc->tl_has_window = 0;
    if (cc->timeline_origin && cc->slots[0].stream) (void)cudaEventRecord(cc->timeline_origin, cc->slots[0].stream);
    pthread_mutex_unlock(&cc->lock);
}
static void cuda_set_wake_fd(void *ctx, int32_t wake_fd) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (cc) __atomic_store_n(&cc->wake_fd, wake_fd, __ATOMIC_RELEASE);
}
static int32_t cuda_ticket_status(void *ctx, kont_exec_ticket_t ticket) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CUDA || ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CUDA_SLOTS) return -1;
    pthread_mutex_lock(&cc->lock);
    kont_cuda_slot_t *slot = &cc->slots[ticket.slot_id];
    int32_t st = (slot->in_flight && slot->ticket.submit_epoch == ticket.submit_epoch)
               ? ((cudaEventQuery(slot->done_event) == cudaSuccess) ? 1 : 0) : -1;
    pthread_mutex_unlock(&cc->lock);
    return st;
}
#endif /* KONT_CUDA_EXEC_CUH */
