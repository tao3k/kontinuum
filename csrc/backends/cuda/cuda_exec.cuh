/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Full-Engine Execution Context & Dual-Slot Async Ticket Pipeline
 * (`ctx_create`, `ctx_destroy`, `plan_compile`, `submit_ticket`, `await_ticket`,
 * `inflight_slots`, `batch_logits_*`, `ticket_status`, ADR-0024).
 *
 * Supports all orthogonal capability axes (`GQA+QK-Norm | MLA | DSA Sparse-MLA`
 * x `Dense SwiGLU | Sparse MoE Softmax & Sigmoid+Aux-Free Bias`) across all 8
 * weight dtypes (`F32`/`F16`/`Q4_0`/`BF16`/`FP8_E4M3`/`Q8_0`/`Q4_K_M`/`Q6_K`)
 * and `F32`/`F16`/`Q8_0` paged COW KV slabs with zero hardcoded stack limits.
 */

#ifndef KONT_CUDA_EXEC_CUH
#define KONT_CUDA_EXEC_CUH

#include <pthread.h>

#define KONT_CUDA_SLOTS 2u

/* =========================================================================
 * 1. Complete 0-ULP CUDA Layer & Logits Device Kernels (8-Dtype)
 * ========================================================================= */

__global__ void kont_cu_embed_8dt_0ulp(const uint8_t *__restrict__ W_emb,
                                       const int32_t *__restrict__ tokens,
                                       float *__restrict__ X_out,
                                       uint32_t B, uint32_t H, uint32_t w_dt, uint64_t q4_off) {
    uint32_t b = blockIdx.x;
    if (b >= B) return;
    int32_t tok = tokens[b];
    if (tok < 0) tok = 0;
    float *dst = X_out + (size_t)b * H;
    for (uint32_t i = 0u; i < H; ++i) {
        dst[i] = cu_read_wt_elem_8dt(W_emb, (uint32_t)tok, i, H, w_dt, q4_off);
    }
}

__global__ void kont_cu_rmsnorm_row_0ulp(const float *__restrict__ X, const float *__restrict__ W,
                                         float *__restrict__ Y, uint32_t B, uint32_t H, float eps) {
    uint32_t b = blockIdx.x;
    if (b >= B) return;
    const float *xr = X + (size_t)b * H;
    float *yr = Y + (size_t)b * H;
    float ss = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) ss = __fadd_rn(ss, __fmul_rn(xr[i], xr[i]));
    float inv = 1.0f / sqrtf(ss / (float)H + eps);
    for (uint32_t i = 0u; i < H; ++i) yr[i] = __fmul_rn(__fmul_rn(xr[i], inv), W[i]);
}

__global__ void kont_cu_head_rmsnorm_row_0ulp(float *__restrict__ X, const float *__restrict__ W,
                                              uint32_t B, uint32_t n_heads, uint32_t hd, float eps) {
    uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
    float *v = X + ((size_t)b * n_heads + h) * hd;
    float ss = 0.0f;
    for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
    float inv = 1.0f / sqrtf(ss / (float)hd + eps);
    for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), W[d]);
}

__global__ void kont_cu_matvec_8dt_0ulp(const float *__restrict__ A, const uint8_t *__restrict__ W,
                                        float *__restrict__ C, uint32_t B, uint32_t N, uint32_t K,
                                        uint32_t w_dt, uint64_t q4_off) {
    uint32_t n = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (n >= N || b >= B) return;
    float v = cu_mla_dot_wt_row_0ulp(A + (size_t)b * K, W, n, K, w_dt, q4_off, lane);
    if (lane == 0u) C[(size_t)b * N + n] = v;
}

__global__ void kont_cu_mla_q_rope_0ulp(const float *__restrict__ XB, const uint8_t *__restrict__ W_q,
                                        const uint32_t *__restrict__ pos_buf, float *__restrict__ Q_out,
                                        uint32_t B, uint32_t H, uint32_t n_heads,
                                        uint32_t d_nope, uint32_t d_rope, uint32_t rope_neox,
                                        float rope_theta, uint32_t dt_q, uint64_t q4_off_q) {
    uint32_t h = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (h >= n_heads || b >= B) return;
    uint32_t q_hd = d_nope + d_rope;
    const float *x = XB + (size_t)b * H;
    float *qh = Q_out + ((size_t)b * n_heads + h) * q_hd;
    for (uint32_t i = 0u; i < q_hd; ++i) {
        float v = cu_mla_dot_wt_row_0ulp(x, W_q, h * q_hd + i, H, dt_q, q4_off_q, lane);
        if (lane == 0u) qh[i] = v;
    }
    __syncwarp();
    if (lane == 0u) {
        uint32_t pos = pos_buf[b];
        uint32_t half_d = d_rope >> 1u;
        for (uint32_t j = 0u; j < half_d; ++j) {
            float freq = 1.0f / powf(rope_theta, (2.0f * (float)j) / (float)d_rope);
            float ang  = (float)pos * freq;
            float cs = cosf(ang), sn = sinf(ang);
            uint32_t i0 = d_nope + (rope_neox ? j : (2u * j));
            uint32_t i1 = d_nope + (rope_neox ? (j + half_d) : (2u * j + 1u));
            float x0 = qh[i0], x1 = qh[i1];
            qh[i0] = x0 * cs - x1 * sn;
            qh[i1] = x0 * sn + x1 * cs;
        }
    }
}

__device__ __forceinline__ void cu_store_kv_q8_split(int8_t *qs, __half *sc,
                                                     const float *src, uint32_t dim) {
    uint32_t ng = dim >> 5u;
    for (uint32_t g = 0u; g < ng; ++g) {
        float amax = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            float a = fabsf(src[g * 32u + i]);
            if (a > amax) amax = a;
        }
        float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
        __half dh = __float2half(sc_f32);
        sc[g] = dh;
        float df = __half2float(dh);
        float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            int q = (int)lrintf(src[g * 32u + i] * inv);
            if (q > 127) q = 127;
            if (q < -127) q = -127;
            qs[g * 32u + i] = (int8_t)q;
        }
    }
}

__device__ __forceinline__ float cu_read_gqa_kv_elem(const uint8_t *sp, uint32_t KV,
                                                     uint32_t kv_dt, uint32_t is_v, uint32_t idx) {
    if (kv_dt == 6u) {
        uint32_t ng = KV >> 5u;
        const int8_t *qs = (const int8_t *)(sp + (size_t)is_v * KV);
        const __half *sc = (const __half *)(sp + 2u * (size_t)KV + (size_t)is_v * ng * sizeof(__half));
        return (float)qs[idx] * __half2float(sc[idx >> 5u]);
    }
    if (kv_dt == 1u) {
        const __half *hp = (const __half *)sp + (size_t)is_v * KV;
        return __half2float(hp[idx]);
    }
    const float *fp = (const float *)sp + (size_t)is_v * KV;
    return fp[idx];
}

__global__ void kont_cu_gqa_rope_scatter_0ulp(float *__restrict__ Q, float *__restrict__ K,
                                              float *__restrict__ V, uint8_t *__restrict__ slab,
                                              const int32_t *__restrict__ page_table,
                                              const uint32_t *__restrict__ positions,
                                              const float *__restrict__ bq, const float *__restrict__ bk,
                                              const float *__restrict__ bv,
                                              const float *__restrict__ q_norm, const float *__restrict__ k_norm,
                                              uint32_t B, uint32_t H, uint32_t KV,
                                              uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                              uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                              uint32_t slot_bytes, uint32_t max_blks,
                                              uint32_t kv_dt, uint32_t has_bias, uint32_t has_qk_norm,
                                              uint32_t rope_neox, float rope_theta, float rms_eps) {
    uint32_t b = blockIdx.x;
    if (b >= B) return;
    uint32_t pos = positions[b];
    uint32_t half_d = hd >> 1u;
    float *qb = Q + (size_t)b * H;
    float *kb = K + (size_t)b * KV;
    float *vb = V + (size_t)b * KV;
    if (has_bias && bq && bk && bv) {
        for (uint32_t i = 0u; i < H;  ++i) qb[i] = __fadd_rn(qb[i], bq[i]);
        for (uint32_t i = 0u; i < KV; ++i) { kb[i] = __fadd_rn(kb[i], bk[i]); vb[i] = __fadd_rn(vb[i], bv[i]); }
    }
    if (has_qk_norm && q_norm && k_norm) {
        for (uint32_t h = 0u; h < n_heads; ++h) {
            float *v = qb + (size_t)h * hd;
            float ss = 0.0f;
            for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
            float inv = 1.0f / sqrtf(ss / (float)hd + rms_eps);
            for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), q_norm[d]);
        }
        for (uint32_t kh = 0u; kh < n_kv_heads; ++kh) {
            float *v = kb + (size_t)kh * hd;
            float ss = 0.0f;
            for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
            float inv = 1.0f / sqrtf(ss / (float)hd + rms_eps);
            for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), k_norm[d]);
        }
    }
    for (uint32_t h = 0u; h < n_heads; ++h) {
        float *qh = qb + (size_t)h * hd;
        for (uint32_t j = 0u; j < half_d; ++j) {
            float ang = (float)pos / powf(rope_theta, (float)(j << 1u) / (float)hd);
            float cs = cosf(ang), sn = sinf(ang);
            uint32_t d0 = rope_neox ? j : (2u * j);
            uint32_t d1 = rope_neox ? (j + half_d) : (d0 + 1u);
            float x0 = qh[d0], x1 = qh[d1];
            qh[d0] = x0 * cs - x1 * sn; qh[d1] = x0 * sn + x1 * cs;
        }
    }
    for (uint32_t kh = 0u; kh < n_kv_heads; ++kh) {
        float *kvec = kb + (size_t)kh * hd;
        for (uint32_t j = 0u; j < half_d; ++j) {
            float ang = (float)pos / powf(rope_theta, (float)(j << 1u) / (float)hd);
            float cs = cosf(ang), sn = sinf(ang);
            uint32_t d0 = rope_neox ? j : (2u * j);
            uint32_t d1 = rope_neox ? (j + half_d) : (d0 + 1u);
            float x0 = kvec[d0], x1 = kvec[d1];
            kvec[d0] = x0 * cs - x1 * sn; kvec[d1] = x0 * sn + x1 * cs;
        }
    }
    int32_t bid = page_table[(size_t)b * max_blks + (pos / tpb)];
    uint32_t sl = pos % tpb;
    size_t layer_stride = (size_t)tpb * slot_bytes;
    uint8_t *sp = slab + (size_t)bid * block_bytes + (size_t)layer * layer_stride + (size_t)sl * slot_bytes;
    if (kv_dt == 6u) {
        uint32_t ng = KV >> 5u;
        cu_store_kv_q8_split((int8_t *)sp, (__half *)(sp + 2u * (size_t)KV), kb, KV);
        cu_store_kv_q8_split((int8_t *)(sp + KV), (__half *)(sp + 2u * (size_t)KV + (size_t)ng * sizeof(__half)), vb, KV);
    } else if (kv_dt == 1u) {
        __half *khp = (__half *)sp;
        __half *vhp = (__half *)sp + KV;
        for (uint32_t i = 0u; i < KV; ++i) { khp[i] = __float2half(kb[i]); vhp[i] = __float2half(vb[i]); }
    } else {
        float *kfp = (float *)sp;
        float *vfp = (float *)sp + KV;
        for (uint32_t i = 0u; i < KV; ++i) { kfp[i] = kb[i]; vfp[i] = vb[i]; }
    }
}

__global__ void kont_cu_gqa_attn_0ulp(const float *__restrict__ Q, const uint8_t *__restrict__ slab,
                                      const int32_t *__restrict__ page_table,
                                      const uint32_t *__restrict__ positions,
                                      float *__restrict__ out_buf,
                                      uint32_t B, uint32_t H, uint32_t KV,
                                      uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                      uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                      uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
    uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
    uint32_t kvh = h / (n_heads / n_kv_heads);
    uint32_t pos = positions[b];
    const float *qh = Q + (size_t)b * H + (size_t)h * hd;
    float *oh = out_buf + (size_t)b * H + (size_t)h * hd;
    for (uint32_t d = 0u; d < hd; ++d) oh[d] = 0.0f;
    float inv_sq = 1.0f / sqrtf((float)hd);
    size_t layer_stride = (size_t)tpb * slot_bytes;
    const int32_t *pt = page_table + (size_t)b * max_blks;

    float m_max = -FLT_MAX, l_sum = 0.0f;
    for (uint32_t t = 0u; t <= pos; ++t) {
        int32_t bid = pt[t / tpb];
        uint32_t sl = t % tpb;
        const uint8_t *sp = slab + (size_t)bid * block_bytes + (size_t)layer * layer_stride + (size_t)sl * slot_bytes;
        float sc = 0.0f;
        for (uint32_t d = 0u; d < hd; ++d) {
            float kv = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d);
            sc = __fadd_rn(sc, __fmul_rn(qh[d], kv));
        }
        sc = __fmul_rn(sc, inv_sq);
        float new_m = (t == 0u) ? sc : fmaxf(m_max, sc);
        float alpha = (t == 0u) ? 0.0f : expf(m_max - new_m);
        float beta  = expf(sc - new_m);
        l_sum = __fadd_rn(__fmul_rn(l_sum, alpha), beta);
        for (uint32_t d = 0u; d < hd; ++d) {
            float vv = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d);
            oh[d] = __fadd_rn(__fmul_rn(oh[d], alpha), __fmul_rn(beta, vv));
        }
        m_max = new_m;
    }
    float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
    for (uint32_t d = 0u; d < hd; ++d) oh[d] = __fmul_rn(oh[d], inv_l);
}

__global__ void kont_cu_swiglu_row_0ulp(float *__restrict__ HB, const float *__restrict__ HB2, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) {
        float g = HB[i];
        HB[i] = __fmul_rn(g / (1.0f + expf(-g)), HB2[i]);
    }
}

__global__ void kont_cu_residual_add_row_0ulp(float *__restrict__ X, const float *__restrict__ Y, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) X[i] = __fadd_rn(X[i], Y[i]);
}

/* =========================================================================
 * 2. CUDA Dual-Slot Context, Host/Device Launcher & Full Backend Vtable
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
    int32_t            in_flight;
    int32_t           *out_tokens;
    float             *slot_logits;
    cudaStream_t       stream;
    cudaEvent_t        done_event;
} kont_cuda_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blks;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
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
    float              *d_mla_q;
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
        if (cc->slots[s].done_event) (void)cudaEventDestroy(cc->slots[s].done_event);
        if (cc->slots[s].stream)     (void)cudaStreamDestroy(cc->slots[s].stream);
        free(cc->slots[s].pinned_seqs);
        free(cc->slots[s].out_tokens);
        free(cc->slots[s].slot_logits);
    }
    pthread_mutex_unlock(&cc->lock);
    pthread_mutex_destroy(&cc->lock);
    for (uint32_t i = 0u; i < cc->fp8_pack_len; ++i) cudaFree(cc->fp8_packs[i].packed_buf);
    free(cc->fp8_packs);
    free(cc->last_logits);
    cudaFree(cc->d_X); cudaFree(cc->d_XB); cudaFree(cc->d_XB2);
    cudaFree(cc->d_Q); cudaFree(cc->d_K); cudaFree(cc->d_V);
    cudaFree(cc->d_HB); cudaFree(cc->d_HB2);
    cudaFree(cc->d_mla_q); cudaFree(cc->d_mla_lat); cudaFree(cc->d_mla_qabs);
    cudaFree(cc->d_mla_olat); cudaFree(cc->d_mla_blk_scores); cudaFree(cc->d_mla_blk_sel);
    cudaFree(cc->d_moe_top_idx); cudaFree(cc->d_moe_top_w); cudaFree(cc->d_moe_probs);
    cudaFree(cc->d_moe_sel); cudaFree(cc->d_moe_used);
    cudaFree(cc->d_moe_counts); cudaFree(cc->d_moe_offsets); cudaFree(cc->d_moe_cursors);
    cudaFree(cc->d_moe_sorted_b); cudaFree(cc->d_moe_sorted_k);
    cudaFree(cc->d_moe_hb); cudaFree(cc->d_moe_out_bk); cudaFree(cc->d_sh_hb);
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
    cc->arena          = arena;
    cc->max_batch      = max_batch;
    cc->max_seq_len    = max_seq_len;
    cc->max_blks       = (max_seq_len + m->tokens_per_block - 1u) / m->tokens_per_block;
    if (cc->max_blks == 0u) cc->max_blks = 1u;
    cc->queue_instance = __sync_fetch_and_add(&g_cuda_queue_inst, 1ULL);
    pthread_mutex_init(&cc->lock, NULL);

    const uint32_t B = max_batch, H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const uint32_t E = m->n_routed_experts, K = m->n_experts_per_tok;

    cc->last_logits = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
    int ok = (cc->last_logits != NULL);
    for (uint32_t s = 0u; ok && s < KONT_CUDA_SLOTS; ++s) {
        cc->slots[s].pinned_seqs = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
        cc->slots[s].out_tokens  = (int32_t *)calloc(B, sizeof(int32_t));
        cc->slots[s].slot_logits = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
        if (!cc->slots[s].pinned_seqs || !cc->slots[s].out_tokens || !cc->slots[s].slot_logits ||
            cudaStreamCreate(&cc->slots[s].stream) != cudaSuccess ||
            cudaEventCreateWithFlags(&cc->slots[s].done_event, cudaEventDisableTiming) != cudaSuccess) ok = 0;
    }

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

    if (ok && is_mla) {
        uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
        ok = (cudaMalloc((void **)&cc->d_mla_q,          (size_t)B * m->n_heads * q_hd * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_lat,        (size_t)B * m->mla_latent_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_qabs,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_olat,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_scores, (size_t)B * m->n_heads * cc->max_blks * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_sel,    (size_t)B * m->n_heads * cc->max_blks * sizeof(uint8_t)) == cudaSuccess);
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
             (cudaMalloc((void **)&cc->d_sh_hb,        (m->shared_ffn_dim > 0u ? (size_t)B * m->shared_ffn_dim * sizeof(float) : 16u)) == cudaSuccess);
    }
    if (!ok) { cuda_ctx_destroy(cc); return NULL; }
    return cc;
}

static int32_t cuda_zero_copy_arena(const void *ctx) { return ctx ? 1 : 0; }
static void   *cuda_plan_compile(void *ctx, kont_exec_regime_t, uint8_t) { return ctx ? (void *)1 : NULL; }
static void    cuda_plan_destroy(void *) {}

static void cu_launch_matvec(cudaStream_t stream, const float *A, const uint8_t *W, float *C,
                             uint32_t B, uint32_t N, uint32_t K, uint32_t dt, uint64_t q4_off) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t n = 0u; n < N; ++n) {
            blockIdx = dim3(n, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_matvec_8dt_0ulp(A, W, C, B, N, K, dt, q4_off);
        }
    }
#else
    kont_cu_matvec_8dt_0ulp<<<dim3(N, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(A, W, C, B, N, K, dt, q4_off);
#endif
}

static int32_t cuda_exec_forward_0ulp(kont_cuda_ctx_t *cc, kont_cuda_slot_t *slot,
                                      kont_batch_ctx_t *bc, int32_t compute_logits) {
    const kont_model_t *m = cc->model;
    const uint32_t B = bc->cur_batch, H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint32_t slot_b = is_mla ? kont_mla_slot_bytes(m->mla_latent_dim, kv_dt)
                                   : kont_kv_slot_bytes(KV, kv_dt);
    cudaStream_t stream = slot->stream;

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

    uint32_t dt_emb = 0u; uint64_t off_emb = 0ULL;
    const uint8_t *w_emb = cu_wt_ptr_and_meta(cc, &m->wt_tok_embed, m->tok_embed, m->vocab_size, H, &dt_emb, &off_emb);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_embed_8dt_0ulp(w_emb, cc->d_tokens, cc->d_X, B, H, dt_emb, off_emb);
    }
#else
    kont_cu_embed_8dt_0ulp<<<dim3(B, 1u, 1u), dim3(1u, 1u, 1u), 0, stream>>>(w_emb, cc->d_tokens, cc->d_X, B, H, dt_emb, off_emb);
#endif

    uint32_t ssm_layer_slot = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
        for (uint32_t b = 0u; b < B; ++b) {
            blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_rmsnorm_row_0ulp(cc->d_X, lw->rms_att, cc->d_XB, B, H, m->rms_eps);
        }
#else
        kont_cu_rmsnorm_row_0ulp<<<dim3(B, 1u, 1u), dim3(1u, 1u, 1u), 0, stream>>>(cc->d_X, lw->rms_att, cc->d_XB, B, H, m->rms_eps);
#endif
        if (is_ssm_layer) {
            const uint32_t n_h = m->ssm_n_heads, d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
            const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
            uint32_t dt_qkv, dt_z, dt_a, dt_b; uint64_t off_qkv, off_z, off_a, off_b;
            const uint8_t *w_qkv = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_qkv, lw->ssm_w_qkv, D_qkv, H, &dt_qkv, &off_qkv);
            const uint8_t *w_z   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_z,   lw->ssm_w_z,   D_v,   H, &dt_z,   &off_z);
            const uint8_t *w_a   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_a,   lw->ssm_w_a,   n_h,   H, &dt_a,   &off_a);
            const uint8_t *w_b   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_b,   lw->ssm_w_b,   n_h,   H, &dt_b,   &off_b);
            cu_launch_matvec(stream, cc->d_XB, w_qkv, cc->d_ssm_qkv, B, D_qkv, H, dt_qkv, off_qkv);
            cu_launch_matvec(stream, cc->d_XB, w_z,   cc->d_ssm_z,   B, D_v,   H, dt_z,   off_z);
            cu_launch_matvec(stream, cc->d_XB, w_a,   cc->d_ssm_a,   B, n_h,   H, dt_a,   off_a);
            cu_launch_matvec(stream, cc->d_XB, w_b,   cc->d_ssm_b,   B, n_h,   H, dt_b,   off_b);
            float *ring_layer = ssm_ring_on
                ? (float *)(cc->d_ssm_spec_ring + (size_t)ssm_layer_slot * ssm_layer_b) : NULL;
            kont_cu_ssm_params_t sp = {
                n_ssm_chains, n_h, d_k, d_v, m->ssm_conv_kernel, D_qkv,
                m->tokens_per_block, cc->max_blks, cc->arena->bytes_per_block,
                (uint32_t)m->layer_slab_offsets[l], (uint32_t)ssm_ring_on,
                (uint64_t)ssm_ring_row_stride_f32, m->rms_eps
            };
            cu_launch_ssm_layer_0ulp(cc->d_ssm_qkv, lw->ssm_conv_w, cc->d_ssm_qkv_act,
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
#if defined(KONT_CUDA_CI_HOST_HARNESS)
            for (uint32_t b = 0u; b < B; ++b) {
                for (uint32_t h = 0u; h < m->n_heads; ++h) {
                    blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
                    kont_cu_mla_q_rope_0ulp(cc->d_XB, w_q, cc->d_positions, cc->d_mla_q, B, H, m->n_heads,
                                            m->mla_qk_nope_dim, m->mla_qk_rope_dim, m->rope_neox, m->rope_theta, dt_q, off_q);
                }
                blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_mla_compress_scatter_0ulp(cc->d_XB, w_dkv, lw->mla_kv_norm, w_kr, cc->d_positions,
                                                  cc->d_page_table, cc->arena->slab_mem, cc->d_mla_lat, mp);
                for (uint32_t h = 0u; h < m->n_heads; ++h) {
                    blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
                    kont_cu_mla_absorbed_dsa_attn_0ulp(cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                                       cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                                       cc->d_mla_blk_scores, cc->d_mla_blk_sel, mp);
                }
            }
#else
            kont_cu_mla_q_rope_0ulp<<<dim3(m->n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_XB, w_q, cc->d_positions, cc->d_mla_q, B, H, m->n_heads,
                m->mla_qk_nope_dim, m->mla_qk_rope_dim, m->rope_neox, m->rope_theta, dt_q, off_q);
            kont_cu_mla_compress_scatter_0ulp<<<dim3(B, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_XB, w_dkv, lw->mla_kv_norm, w_kr, cc->d_positions,
                cc->d_page_table, cc->arena->slab_mem, cc->d_mla_lat, mp);
            kont_cu_mla_absorbed_dsa_attn_0ulp<<<dim3(m->n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                cc->d_mla_blk_scores, cc->d_mla_blk_sel, mp);
#endif
        } else {
            uint8_t *gqa_slab = is_ssm ? (cc->arena->slab_mem + m->layer_slab_offsets[l]) : cc->arena->slab_mem;
            uint32_t gqa_layer = is_ssm ? 0u : l;
            uint32_t dt_q, dt_k, dt_v; uint64_t off_q, off_k, off_v;
            const uint8_t *wq = cu_wt_ptr_and_meta(cc, &lw->wt_q, lw->wq, H,  H, &dt_q, &off_q);
            const uint8_t *wk = cu_wt_ptr_and_meta(cc, &lw->wt_k, lw->wk, KV, H, &dt_k, &off_k);
            const uint8_t *wv = cu_wt_ptr_and_meta(cc, &lw->wt_v, lw->wv, KV, H, &dt_v, &off_v);
            cu_launch_matvec(stream, cc->d_XB, wq, cc->d_Q, B, H,  H, dt_q, off_q);
            cu_launch_matvec(stream, cc->d_XB, wk, cc->d_K, B, KV, H, dt_k, off_k);
            cu_launch_matvec(stream, cc->d_XB, wv, cc->d_V, B, KV, H, dt_v, off_v);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
            for (uint32_t b = 0u; b < B; ++b) {
                blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_gqa_rope_scatter_0ulp(cc->d_Q, cc->d_K, cc->d_V, gqa_slab,
                                              cc->d_page_table, cc->d_positions, lw->bq, lw->bk, lw->bv,
                                              lw->q_norm, lw->k_norm,
                                              B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                              gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b,
                                              cc->max_blks, kv_dt, m->has_qkv_bias, m->has_qk_norm,
                                              m->rope_neox, m->rope_theta, m->rms_eps);
                for (uint32_t h = 0u; h < m->n_heads; ++h) {
                    blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
                    kont_cu_gqa_attn_0ulp(cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                          cc->d_XB, B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                          gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
                }
            }
#else
            kont_cu_gqa_rope_scatter_0ulp<<<dim3(B, 1u, 1u), dim3(1u, 1u, 1u), 0, stream>>>(
                cc->d_Q, cc->d_K, cc->d_V, gqa_slab, cc->d_page_table, cc->d_positions,
                lw->bq, lw->bk, lw->bv, lw->q_norm, lw->k_norm, B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks,
                kv_dt, m->has_qkv_bias, m->has_qk_norm, m->rope_neox, m->rope_theta, m->rms_eps);
            kont_cu_gqa_attn_0ulp<<<dim3(m->n_heads, B, 1u), dim3(1u, 1u, 1u), 0, stream>>>(
                cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions, cc->d_XB,
                B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
#endif
        }

        uint32_t o_k = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : H;
        const float *o_in = is_ssm_layer ? cc->d_ssm_o : cc->d_XB;
        uint32_t dt_o; uint64_t off_o;
        const uint8_t *wo = cu_wt_ptr_and_meta(cc, &lw->wt_o, lw->wo, H, o_k, &dt_o, &off_o);
        cu_launch_matvec(stream, o_in, wo, cc->d_XB2, B, H, o_k, dt_o, off_o);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
        kont_cu_residual_add_row_0ulp(cc->d_X, cc->d_XB2, B * H);
        for (uint32_t b = 0u; b < B; ++b) {
            blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_rmsnorm_row_0ulp(cc->d_X, lw->rms_ffn, cc->d_XB, B, H, m->rms_eps);
        }
#else
        kont_cu_residual_add_row_0ulp<<<1u, 1u, 0, stream>>>(cc->d_X, cc->d_XB2, B * H);
        kont_cu_rmsnorm_row_0ulp<<<dim3(B, 1u, 1u), dim3(1u, 1u, 1u), 0, stream>>>(cc->d_X, lw->rms_ffn, cc->d_XB, B, H, m->rms_eps);
#endif

        if (m->n_routed_experts > 0u) {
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
#if defined(KONT_CUDA_CI_HOST_HARNESS)
            for (uint32_t b = 0u; b < B; ++b) {
                blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_router_topk_0ulp(cc->d_XB, wr, lw->moe_router_bias, cc->d_moe_top_idx, cc->d_moe_top_w,
                                             cc->d_moe_probs, cc->d_moe_sel, cc->d_moe_used, moep);
            }
            blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_moe_build_group_plan(cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
                                         cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                         B, m->n_routed_experts, m->n_experts_per_tok);
            for (uint32_t e = 0u; e < m->n_routed_experts; ++e) {
                blockIdx = dim3(e, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_grouped_expert_exec_0ulp(cc->d_XB, wg, wu, wd, cc->d_moe_counts, cc->d_moe_offsets,
                                                     cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                                     cc->d_moe_hb, cc->d_moe_out_bk, moep);
            }
            for (uint32_t b = 0u; b < B; ++b) {
                blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_canonical_reduce_0ulp(cc->d_XB, cc->d_moe_out_bk, cc->d_moe_top_w,
                                                  wsg, wsu, wsd, cc->d_sh_hb, cc->d_X, moep);
            }
#else
            kont_cu_moe_router_topk_0ulp<<<dim3(B, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_XB, wr, lw->moe_router_bias, cc->d_moe_top_idx, cc->d_moe_top_w,
                cc->d_moe_probs, cc->d_moe_sel, cc->d_moe_used, moep);
            kont_cu_moe_build_group_plan<<<1u, 1u, 0, stream>>>(
                cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
                cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                B, m->n_routed_experts, m->n_experts_per_tok);
            kont_cu_moe_grouped_expert_exec_0ulp<<<dim3(m->n_routed_experts, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_XB, wg, wu, wd, cc->d_moe_counts, cc->d_moe_offsets,
                cc->d_moe_sorted_b, cc->d_moe_sorted_k, cc->d_moe_hb, cc->d_moe_out_bk, moep);
            kont_cu_moe_canonical_reduce_0ulp<<<dim3(B, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
                cc->d_XB, cc->d_moe_out_bk, cc->d_moe_top_w, wsg, wsu, wsd, cc->d_sh_hb, cc->d_X, moep);
#endif
        } else {
            uint32_t dt_g, dt_u, dt_d; uint64_t off_g, off_u, off_d;
            const uint8_t *wg = cu_wt_ptr_and_meta(cc, &lw->wt_gate, lw->w_gate, F, H, &dt_g, &off_g);
            const uint8_t *wu = cu_wt_ptr_and_meta(cc, &lw->wt_up,   lw->w_up,   F, H, &dt_u, &off_u);
            const uint8_t *wd = cu_wt_ptr_and_meta(cc, &lw->wt_down, lw->w_down, H, F, &dt_d, &off_d);
            cu_launch_matvec(stream, cc->d_XB, wg, cc->d_HB,  B, F, H, dt_g, off_g);
            cu_launch_matvec(stream, cc->d_XB, wu, cc->d_HB2, B, F, H, dt_u, off_u);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
            kont_cu_swiglu_row_0ulp(cc->d_HB, cc->d_HB2, B * F);
#else
            kont_cu_swiglu_row_0ulp<<<1u, 1u, 0, stream>>>(cc->d_HB, cc->d_HB2, B * F);
#endif
            cu_launch_matvec(stream, cc->d_HB, wd, cc->d_XB2, B, H, F, dt_d, off_d);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
            kont_cu_residual_add_row_0ulp(cc->d_X, cc->d_XB2, B * H);
#else
            kont_cu_residual_add_row_0ulp<<<1u, 1u, 0, stream>>>(cc->d_X, cc->d_XB2, B * H);
#endif
        }
    }

    if (ssm_ring_on && cc->d_ssm_spec_ring && bc->spec_ssm_ring) {
        size_t copy_b = (size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b;
        cudaMemcpy(bc->spec_ssm_ring, cc->d_ssm_spec_ring, copy_b, cudaMemcpyDeviceToHost);
    }

    if (compute_logits) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
        for (uint32_t b = 0u; b < B; ++b) {
            blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_rmsnorm_row_0ulp(cc->d_X, m->rms_final, cc->d_XB, B, H, m->rms_eps);
        }
#else
        kont_cu_rmsnorm_row_0ulp<<<dim3(B, 1u, 1u), dim3(1u, 1u, 1u), 0, stream>>>(cc->d_X, m->rms_final, cc->d_XB, B, H, m->rms_eps);
#endif
        uint32_t dt_lm; uint64_t off_lm;
        const uint8_t *w_lm = cu_wt_ptr_and_meta(cc, &m->wt_lm_head, m->lm_head, m->vocab_size, H, &dt_lm, &off_lm);
        cu_launch_matvec(stream, cc->d_XB, w_lm, slot->slot_logits, B, m->vocab_size, H, dt_lm, off_lm);
    }
    (void)cudaEventRecord(slot->done_event, stream);
    return (int32_t)B;
}

static kont_exec_ticket_t cuda_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                             int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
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

    int32_t ran = cuda_exec_forward_0ulp(cc, slot, bc, compute_logits);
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
    int32_t ran = slot->batch_len;
    if (slot->compute_logits && cc->last_logits && slot->slot_logits && ran > 0) {
        const uint32_t V = cc->model->vocab_size;
        memcpy(cc->last_logits, slot->slot_logits, (size_t)ran * V * sizeof(float));
        cc->last_logits_batch = (uint32_t)ran;
        for (int32_t b = 0; b < ran; ++b) {
            const float *lg = slot->slot_logits + (size_t)b * V;
            const kont_bitset_t *mask = (bc && (uint32_t)b < bc->max_batch) ? bc->masks[b] : NULL;
            int32_t best = 0; float best_v = -FLT_MAX;
            for (uint32_t v = 0u; v < V; ++v) {
                if (mask && (v >= mask->vocab_size || (((mask->words[v >> 6] >> (v & 63u)) & 1ull) == 0ull))) continue;
                if (lg[v] > best_v) { best_v = lg[v]; best = (int32_t)v; }
            }
            slot->out_tokens[b] = best;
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
    return (memcmp(cc->last_logits + (size_t)idx_a * V,
                   cc->last_logits + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

static const float *cuda_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    if (!cc || !cc->model || !cc->last_logits || batch_idx >= cc->last_logits_batch) return NULL;
    return cc->last_logits + (size_t)batch_idx * cc->model->vocab_size;
}

static int32_t cuda_ticket_status(void *ctx, kont_exec_ticket_t ticket) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CUDA ||
        ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CUDA_SLOTS) return -1;
    pthread_mutex_lock(&cc->lock);
    kont_cuda_slot_t *slot = &cc->slots[ticket.slot_id];
    int32_t st = -1;
    if (slot->in_flight && slot->ticket.submit_epoch == ticket.submit_epoch) {
        st = (cudaEventQuery(slot->done_event) == cudaSuccess) ? 1 : 0;
    }
    pthread_mutex_unlock(&cc->lock);
    return st;
}

#endif /* KONT_CUDA_EXEC_CUH */
