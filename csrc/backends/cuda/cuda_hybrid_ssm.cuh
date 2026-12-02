/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Hybrid Gated DeltaNet Linear-Attention SSM Kernels
 * (`kont_cu_ssm_conv1d_silu_0ulp`, `kont_cu_ssm_deltanet_0ulp`, ADR-0026;
 * Quint Spec #34; Lean 4 Theorems 120--123).
 *
 * Zero-race causal-chain execution with immutable block-boundary COW snapshots,
 * dynamic arbitrary-dimension scratch (zero hardcoded stack limits), and
 * in-wave speculative step-snapshot ring capture (`ring_capture != 0`).
 * Compiles identically under `nvcc` and `KONT_CUDA_CI_HOST_HARNESS` (C++17).
 */

#ifndef KONT_CUDA_HYBRID_SSM_CUH
#define KONT_CUDA_HYBRID_SSM_CUH

typedef struct {
    uint32_t n_chains;
    uint32_t n_heads;
    uint32_t d_k;
    uint32_t d_v;
    uint32_t d_c;
    uint32_t d_qkv;
    uint32_t tpb;
    uint32_t max_blks;
    uint32_t block_bytes;
    uint32_t layer_slab_offset;
    uint32_t ring_capture;
    uint64_t ring_row_stride_f32;
    float    rms_eps;
} kont_cu_ssm_params_t;

__device__ __forceinline__ float cu_ssm_silu(float x) {
    return x / __fadd_rn(1.0f, expf(-x));
}

__device__ __forceinline__ float cu_ssm_sigmoid(float x) {
    return 1.0f / __fadd_rn(1.0f, expf(-x));
}

/* Kernel 1: Causal-chain depthwise Conv1D + SiLU with block-boundary snapshot
 * persistence and optional per-step speculative ring capture.
 * Grid: dim3(d_qkv, n_chains, 1), Block: dim3(1, 1, 1). */
__global__ void kont_cu_ssm_conv1d_silu_0ulp(const float *__restrict__ qkv_in,
                                             const float *__restrict__ conv_w,
                                             float *__restrict__ qkv_act,
                                             uint8_t *__restrict__ slab_mem,
                                             float *__restrict__ spec_ring,
                                             float *__restrict__ conv_work,
                                             const int32_t *__restrict__ page_table,
                                             const uint32_t *__restrict__ positions,
                                             const uint32_t *__restrict__ chain_offsets,
                                             const uint32_t *__restrict__ chain_rows,
                                             kont_cu_ssm_params_t p) {
    uint32_t c = blockIdx.x;
    uint32_t g = blockIdx.y;
    if (c >= p.d_qkv || g >= p.n_chains) return;

    uint32_t c_start = chain_offsets[g];
    uint32_t c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    uint32_t hist_taps = (p.d_c > 1u) ? (p.d_c - 1u) : 0u;
    float *ring = conv_work + ((size_t)g * p.d_qkv + c) * hist_taps;
    const float *cw = conv_w + (size_t)c * p.d_c;
    uint32_t prev_pos = 0u;

    for (uint32_t idx = c_start; idx < c_end; ++idx) {
        uint32_t row = chain_rows[idx];
        uint32_t pos = positions[row];

        if (idx == c_start || pos != prev_pos + 1u) {
            if (idx > c_start && hist_taps > 0u) {
                uint32_t prev_row = chain_rows[idx - 1u];
                int32_t dst_bid = page_table[(size_t)prev_row * p.max_blks + (prev_pos / p.tpb)];
                float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) +
                             (size_t)c * hist_taps;
                for (uint32_t t = 0u; t < hist_taps; ++t) dst[t] = ring[t];
            }
            if (pos == 0u) {
                for (uint32_t t = 0u; t < hist_taps; ++t) ring[t] = 0.0f;
            } else if (hist_taps > 0u) {
                uint32_t src_blk = ((pos % p.tpb) == 0u) ? ((pos / p.tpb) - 1u) : (pos / p.tpb);
                int32_t src_bid  = page_table[(size_t)row * p.max_blks + src_blk];
                const float *src = (const float *)(slab_mem + (size_t)src_bid * p.block_bytes + p.layer_slab_offset) +
                                   (size_t)c * hist_taps;
                for (uint32_t t = 0u; t < hist_taps; ++t) ring[t] = src[t];
            }
        }

        float x = qkv_in[(size_t)row * p.d_qkv + c];
        float acc = 0.0f;
        for (uint32_t t = 0u; t < hist_taps; ++t) {
            acc = __fadd_rn(acc, __fmul_rn(ring[t], cw[t]));
        }
        acc = __fadd_rn(acc, __fmul_rn(x, cw[hist_taps]));
        for (uint32_t t = 0u; t + 1u < hist_taps; ++t) ring[t] = ring[t + 1u];
        if (hist_taps > 0u) ring[hist_taps - 1u] = x;

        qkv_act[(size_t)row * p.d_qkv + c] = cu_ssm_silu(acc);

        if (p.ring_capture && spec_ring && hist_taps > 0u) {
            float *rdst = spec_ring + (size_t)row * p.ring_row_stride_f32 + (size_t)c * hist_taps;
            for (uint32_t t = 0u; t < hist_taps; ++t) rdst[t] = ring[t];
        }

        if (hist_taps > 0u && (((pos % p.tpb) == (p.tpb - 1u)) || (idx + 1u == c_end))) {
            int32_t dst_bid = page_table[(size_t)row * p.max_blks + (pos / p.tpb)];
            float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) +
                         (size_t)c * hist_taps;
            for (uint32_t t = 0u; t < hist_taps; ++t) dst[t] = ring[t];
        }
        prev_pos = pos;
    }
}

/* Kernel 2: Per-head L2-normalized Gated DeltaNet recurrence + Gated RMSNorm
 * with block-boundary snapshot persistence and optional step-ring capture.
 * Grid: dim3(n_heads, n_chains, 1), Block: dim3(1, 1, 1). */
__global__ void kont_cu_ssm_deltanet_0ulp(const float *__restrict__ qkv_act,
                                          const float *__restrict__ z_all,
                                          const float *__restrict__ a_all,
                                          const float *__restrict__ b_all,
                                          const float *__restrict__ a_bias,
                                          const float *__restrict__ norm_w,
                                          float *__restrict__ o_all,
                                          uint8_t *__restrict__ slab_mem,
                                          float *__restrict__ spec_ring,
                                          float *__restrict__ S_work,
                                          float *__restrict__ qn_work,
                                          float *__restrict__ kn_work,
                                          float *__restrict__ ro_work,
                                          const int32_t *__restrict__ page_table,
                                          const uint32_t *__restrict__ positions,
                                          const uint32_t *__restrict__ chain_offsets,
                                          const uint32_t *__restrict__ chain_rows,
                                          kont_cu_ssm_params_t p) {
    uint32_t h = blockIdx.x;
    uint32_t g = blockIdx.y;
    if (h >= p.n_heads || g >= p.n_chains) return;

    uint32_t c_start = chain_offsets[g];
    uint32_t c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    const uint32_t D_k = p.n_heads * p.d_k;
    const uint32_t D_v = p.n_heads * p.d_v;
    const size_t conv_elems = (p.d_c > 1u) ? (size_t)(p.d_c - 1u) * p.d_qkv : 0u;
    const size_t head_elems = (size_t)p.d_k * p.d_v;
    const size_t head_off   = conv_elems + (size_t)h * head_elems;
    const size_t slot_id    = (size_t)g * p.n_heads + h;

    float *Sh  = S_work  + slot_id * head_elems;
    float *qhn = qn_work + slot_id * p.d_k;
    float *khn = kn_work + slot_id * p.d_k;
    float *raw = ro_work + slot_id * p.d_v;
    uint32_t prev_pos = 0u;

    for (uint32_t idx = c_start; idx < c_end; ++idx) {
        uint32_t row = chain_rows[idx];
        uint32_t pos = positions[row];

        if (idx == c_start || pos != prev_pos + 1u) {
            if (idx > c_start) {
                uint32_t prev_row = chain_rows[idx - 1u];
                int32_t dst_bid = page_table[(size_t)prev_row * p.max_blks + (prev_pos / p.tpb)];
                float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) + head_off;
                for (size_t e = 0u; e < head_elems; ++e) dst[e] = Sh[e];
            }
            if (pos == 0u) {
                for (size_t e = 0u; e < head_elems; ++e) Sh[e] = 0.0f;
            } else {
                uint32_t src_blk = ((pos % p.tpb) == 0u) ? ((pos / p.tpb) - 1u) : (pos / p.tpb);
                int32_t src_bid  = page_table[(size_t)row * p.max_blks + src_blk];
                const float *src = (const float *)(slab_mem + (size_t)src_bid * p.block_bytes + p.layer_slab_offset) + head_off;
                for (size_t e = 0u; e < head_elems; ++e) Sh[e] = src[e];
            }
        }

        const float *q_src = qkv_act + (size_t)row * p.d_qkv + (size_t)h * p.d_k;
        const float *k_src = qkv_act + (size_t)row * p.d_qkv + (size_t)D_k + (size_t)h * p.d_k;
        const float *v_src = qkv_act + (size_t)row * p.d_qkv + (size_t)(2u * D_k) + (size_t)h * p.d_v;

        float q_ss = 0.0f, k_ss = 0.0f;
        for (uint32_t i = 0u; i < p.d_k; ++i) {
            q_ss = __fadd_rn(q_ss, __fmul_rn(q_src[i], q_src[i]));
            k_ss = __fadd_rn(k_ss, __fmul_rn(k_src[i], k_src[i]));
        }
        float inv_q = 1.0f / sqrtf(__fadd_rn(q_ss, p.rms_eps));
        float inv_k = 1.0f / sqrtf(__fadd_rn(k_ss, p.rms_eps));
        for (uint32_t i = 0u; i < p.d_k; ++i) {
            qhn[i] = __fmul_rn(q_src[i], inv_q);
            khn[i] = __fmul_rn(k_src[i], inv_k);
        }

        float alpha = cu_ssm_sigmoid(__fadd_rn(a_all[(size_t)row * p.n_heads + h], a_bias ? a_bias[h] : 0.0f));
        float beta  = cu_ssm_sigmoid(b_all[(size_t)row * p.n_heads + h]);

        for (uint32_t j = 0u; j < p.d_v; ++j) {
            float pred = 0.0f;
            for (uint32_t i = 0u; i < p.d_k; ++i) {
                float s_dec = __fmul_rn(alpha, Sh[(size_t)i * p.d_v + j]);
                Sh[(size_t)i * p.d_v + j] = s_dec;
                pred = __fadd_rn(pred, __fmul_rn(s_dec, khn[i]));
            }
            float delta = __fmul_rn(beta, __fadd_rn(v_src[j], -pred));
            float ro = 0.0f;
            for (uint32_t i = 0u; i < p.d_k; ++i) {
                float s_new = __fadd_rn(Sh[(size_t)i * p.d_v + j], __fmul_rn(khn[i], delta));
                Sh[(size_t)i * p.d_v + j] = s_new;
                ro = __fadd_rn(ro, __fmul_rn(s_new, qhn[i]));
            }
            raw[j] = ro;
        }

        float o_ss = 0.0f;
        for (uint32_t j = 0u; j < p.d_v; ++j) o_ss = __fadd_rn(o_ss, __fmul_rn(raw[j], raw[j]));
        float inv_rms = 1.0f / sqrtf(__fadd_rn(o_ss / (float)p.d_v, p.rms_eps));
        const float *zh = z_all + (size_t)row * D_v + (size_t)h * p.d_v;
        float *oh       = o_all + (size_t)row * D_v + (size_t)h * p.d_v;
        for (uint32_t j = 0u; j < p.d_v; ++j) {
            oh[j] = __fmul_rn(__fmul_rn(__fmul_rn(raw[j], inv_rms), norm_w[j]), cu_ssm_silu(zh[j]));
        }

        if (p.ring_capture && spec_ring) {
            float *rdst = spec_ring + (size_t)row * p.ring_row_stride_f32 + head_off;
            for (size_t e = 0u; e < head_elems; ++e) rdst[e] = Sh[e];
        }

        if (((pos % p.tpb) == (p.tpb - 1u)) || (idx + 1u == c_end)) {
            int32_t dst_bid = page_table[(size_t)row * p.max_blks + (pos / p.tpb)];
            float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) + head_off;
            for (size_t e = 0u; e < head_elems; ++e) dst[e] = Sh[e];
        }
        prev_pos = pos;
    }
}

static inline void cu_launch_ssm_layer_0ulp(cudaStream_t stream,
                                            const float *d_qkv, const float *conv_w,
                                            float *d_qkv_act, const float *d_z,
                                            const float *d_a, const float *d_b,
                                            const float *a_bias, const float *norm_w,
                                            float *d_o, uint8_t *slab_mem, float *d_spec_ring,
                                            float *d_conv_work, float *d_S_work,
                                            float *d_qn_work, float *d_kn_work, float *d_ro_work,
                                            const int32_t *d_page_table, const uint32_t *d_positions,
                                            const uint32_t *d_chain_offsets, const uint32_t *d_chain_rows,
                                            kont_cu_ssm_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t g = 0u; g < p.n_chains; ++g) {
        for (uint32_t c = 0u; c < p.d_qkv; ++c) {
            blockIdx = dim3(c, g, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_ssm_conv1d_silu_0ulp(d_qkv, conv_w, d_qkv_act, slab_mem, d_spec_ring,
                                         d_conv_work, d_page_table, d_positions,
                                         d_chain_offsets, d_chain_rows, p);
        }
        for (uint32_t h = 0u; h < p.n_heads; ++h) {
            blockIdx = dim3(h, g, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_ssm_deltanet_0ulp(d_qkv_act, d_z, d_a, d_b, a_bias, norm_w, d_o,
                                      slab_mem, d_spec_ring, d_S_work, d_qn_work, d_kn_work,
                                      d_ro_work, d_page_table, d_positions,
                                      d_chain_offsets, d_chain_rows, p);
        }
    }
#else
    kont_cu_ssm_conv1d_silu_0ulp<<<dim3(p.d_qkv, p.n_chains, 1u), dim3(1u, 1u, 1u), 0, stream>>>(
        d_qkv, conv_w, d_qkv_act, slab_mem, d_spec_ring, d_conv_work,
        d_page_table, d_positions, d_chain_offsets, d_chain_rows, p);
    kont_cu_ssm_deltanet_0ulp<<<dim3(p.n_heads, p.n_chains, 1u), dim3(1u, 1u, 1u), 0, stream>>>(
        d_qkv_act, d_z, d_a, d_b, a_bias, norm_w, d_o, slab_mem, d_spec_ring,
        d_S_work, d_qn_work, d_kn_work, d_ro_work, d_page_table, d_positions,
        d_chain_offsets, d_chain_rows, p);
#endif
}

#endif /* KONT_CUDA_HYBRID_SSM_CUH */
