/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Column-Parallel Bounded-SMEM Hybrid Gated DeltaNet Linear-Attention
 * SSM Kernels (`kont_cu_ssm_conv1d_silu_0ulp`, `kont_cu_ssm_deltanet_0ulp`;
 * `Kontinuum.Runtime.CheckpointMoeCudaSsm`).
 *
 * Architectural guarantees:
 *   1. Zero-race causal-chain execution with immutable block-boundary COW
 *      snapshots and optional per-step speculative ring capture (`ring_capture`).
 *   2. Coalesced 64-thread Conv1d channel tiling (`KONT_CU_SSM_CONV_TG = 64`) and
 *      column-parallel DeltaNet warps (`dn_tg = cu_ssm_deltanet_tg(d_v)` in
 *      `{32, 64, 128, 256}`, strictly independent of batch size `B` and chain
 *      count -> bit-exact `B=1 == B=4 == B=13` batch invariance).
 *   3. Constant static CTA shared memory:
 *        `s_q[128] + s_k[128] + s_red_q[8] + s_red_k[8] + s_scalars[4]`
 *        = `1,104 B <= 49,152 B` (48 KiB), independent of `d_k`, `d_v`, `d_c`,
 *        `B`, or `seq_len`. Dimensions `d_k > 128` automatically spill normalized
 *        vectors to `qn_work`/`kn_work` (zero hardcoded dimension caps).
 *   4. Identical fixed-width warp+block binary-tree reduction schedule under both
 *      `nvcc` and `KONT_CUDA_CI_HOST_HARNESS` (C++17).
 */

#ifndef KONT_CUDA_HYBRID_SSM_CUH
#define KONT_CUDA_HYBRID_SSM_CUH

#define KONT_CU_SSM_CONV_TG          64u
#define KONT_CU_SSM_QK_SMEM_CAP     128u
#define KONT_CU_SSM_MAX_WARPS         8u
#define KONT_CU_SSM_STATE_F32         0u
#define KONT_CU_SSM_STATE_F16         1u
#define KONT_CU_SSM_STATE_Q8          2u
#define KONT_CU_SSM_DELTANET_SMEM_BYTES \
    ((2u * KONT_CU_SSM_QK_SMEM_CAP + 2u * KONT_CU_SSM_MAX_WARPS + 4u) * 4u)

typedef struct kont_cu_ssm_params_t {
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
    uint32_t state_f16; /* 0 = FP32 Audit0ULP, 1 = FP16 FastCommodity (2x BW), 2 = Split-SoA Q8_0 FastCommodity (3.76x BW) */
    uint32_t n_k_heads = 0u;        /* 0 -> n_heads; < n_heads -> grouped GDN (Qwen3.5/3.8) */
    uint32_t q_scale_inv_sqrt = 0u; /* 1 -> q_scale = 1/sqrt(d_k) before L2 norm */
    uint32_t decoupled_pool = 0u;   /* 1 -> per-seq O(1) SSM pool slot via ssm_slots[row] */
} kont_cu_ssm_params_t;

__device__ __forceinline__ int32_t cu_ssm_ring_target_slot(
    uint32_t rc, uint32_t n_chains, uint32_t g, uint32_t idx,
    uint32_t c_start, uint32_t c_end, uint32_t row, const uint32_t *chain_offsets) {
    uint32_t mode = rc & 0xFFu;
    if (mode == 0u || (mode == 2u && (idx + 1u >= c_end))) return -1;
    uint32_t stride = rc >> 8u;
    if (stride <= 1u) return (int32_t)row;
    uint32_t step = idx - c_start;
    return ((step % stride) == 0u) ? (int32_t)(chain_offsets[n_chains + 1u + g] + (step / stride)) : -1;
}

__device__ __forceinline__ uint16_t cu_ssm_f32_to_f16_bits(float x) {
    uint32_t bits = 0u;
    memcpy(&bits, &x, sizeof(bits));
    uint32_t sign = (bits >> 16u) & 0x8000u;
    uint32_t exp  = (bits >> 23u) & 0xFFu;
    uint32_t mant = bits & 0x7FFFFFu;
    if (exp == 0xFFu) {
        return (uint16_t)(sign | 0x7C00u | (mant ? 0x0200u : 0u));
    }
    int32_t e = (int32_t)exp - 127 + 15;
    if (e >= 31) return (uint16_t)(sign | 0x7C00u);
    if (e <= 0) {
        if (e < -10) return (uint16_t)sign;
        uint32_t m = (mant | 0x800000u) >> (uint32_t)(14 - e);
        return (uint16_t)(sign | m);
    }
    uint32_t round_bit = (mant >> 12u) & 1u;
    uint32_t sticky = ((mant & 0xFFFu) != 0u) ? 1u : 0u;
    uint32_t m10 = mant >> 13u;
    if (round_bit && (sticky || (m10 & 1u))) {
        m10++;
        if (m10 == 0x400u) {
            m10 = 0u;
            e++;
            if (e >= 31) return (uint16_t)(sign | 0x7C00u);
        }
    }
    return (uint16_t)(sign | ((uint32_t)e << 10u) | m10);
}

__device__ __forceinline__ float cu_ssm_f16_bits_to_f32(uint16_t h) {
    return cu_f16_le_to_f32((uint8_t)(h & 0xFFu), (uint8_t)(h >> 8u));
}

/* Split-SoA Q8_0 GDN state block helpers (32 int8 qs + 1 fp16 scale = 34 B / 32 floats = 17/64 of FP32). */
__device__ __forceinline__ size_t cu_ssm_q8_head_bytes(size_t head_elems) {
    return (head_elems >> 5u) * 34u;
}

__device__ __forceinline__ void cu_ssm_store_state_q8_block(const float *Sh, uint8_t *head_dst,
                                                            size_t n_q8_blks, size_t blk) {
    const float *src = Sh + blk * 32u;
    float amax = 0.0f;
    for (uint32_t k = 0u; k < 32u; ++k) {
        float a = fabsf(src[k]);
        if (a > amax) amax = a;
    }
    uint16_t d16 = cu_ssm_f32_to_f16_bits(amax / 127.0f);
    float d = cu_ssm_f16_bits_to_f32(d16);
    float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
    int8_t *qs = (int8_t *)(head_dst + blk * 32u);
    uint16_t *sc = (uint16_t *)(head_dst + n_q8_blks * 32u);
    sc[blk] = d16;
    for (uint32_t k = 0u; k < 32u; ++k) {
        float scaled = __fmul_rn(src[k], inv_d);
        int32_t q = (int32_t)(scaled >= 0.0f ? (scaled + 0.5f) : (scaled - 0.5f));
        if (q < -127) q = -127;
        if (q > 127)  q = 127;
        qs[k] = (int8_t)q;
    }
}

__device__ __forceinline__ void cu_ssm_load_state_q8_block(const uint8_t *head_src, float *Sh,
                                                           size_t n_q8_blks, size_t blk) {
    const int8_t *qs = (const int8_t *)(head_src + blk * 32u);
    const uint16_t *sc = (const uint16_t *)(head_src + n_q8_blks * 32u);
    float d = cu_ssm_f16_bits_to_f32(sc[blk]);
    float *dst = Sh + blk * 32u;
    for (uint32_t k = 0u; k < 32u; ++k) {
        dst[k] = __fmul_rn((float)qs[k], d);
    }
}

static inline uint32_t cu_ssm_deltanet_tg(uint32_t d_v) {
    return (d_v <= 32u) ? 32u : ((d_v <= 64u) ? 64u : ((d_v <= 128u) ? 128u : 256u));
}

__device__ __forceinline__ float cu_ssm_silu(float x) {
    return x / __fadd_rn(1.0f, expf(-x));
}

__device__ __forceinline__ float cu_ssm_sigmoid(float x) {
    return 1.0f / __fadd_rn(1.0f, expf(-x));
}

__device__ __forceinline__ float cu_ssm_softplus(float x) {
    return (x > 20.0f) ? x : log1pf(expf(x));
}

__device__ __forceinline__ int32_t cu_ssm_slab_bid(const int32_t *page_table,
                                                   const int32_t *ssm_slots,
                                                   uint32_t row, uint32_t blk,
                                                   uint32_t max_blks, uint32_t decoupled_pool) {
    return (decoupled_pool && ssm_slots) ? ssm_slots[row]
                                         : page_table[(size_t)row * max_blks + blk];
}

#if !defined(KONT_CUDA_CI_HOST_HARNESS)
__device__ __forceinline__ float cu_ssm_warp_reduce_sum(float v) {
    v = __fadd_rn(v, __shfl_down_sync(0xffffffffu, v, 16u));
    v = __fadd_rn(v, __shfl_down_sync(0xffffffffu, v, 8u));
    v = __fadd_rn(v, __shfl_down_sync(0xffffffffu, v, 4u));
    v = __fadd_rn(v, __shfl_down_sync(0xffffffffu, v, 2u));
    v = __fadd_rn(v, __shfl_down_sync(0xffffffffu, v, 1u));
    return v;
}
#else
static inline float cu_ssm_host_tree_reduce_sum(const float *vals, uint32_t tg_size) {
    const uint32_t n_warps = tg_size >> 5u;
    float warp_sums[KONT_CU_SSM_MAX_WARPS];
    for (uint32_t w = 0u; w < n_warps; ++w) {
        float lane_v[32];
        for (uint32_t l = 0u; l < 32u; ++l) lane_v[l] = vals[w * 32u + l];
        for (uint32_t off = 16u; off > 0u; off >>= 1u) {
            for (uint32_t l = 0u; l < off; ++l) {
                lane_v[l] = __fadd_rn(lane_v[l], lane_v[l + off]);
            }
        }
        warp_sums[w] = lane_v[0];
    }
    float total = 0.0f;
    for (uint32_t w = 0u; w < n_warps; ++w) total = __fadd_rn(total, warp_sums[w]);
    return total;
}
#endif

/* Kernel 1: Coalesced 64-thread causal-chain depthwise Conv1D + SiLU with
 * block-boundary snapshot persistence and optional speculative ring capture.
 * Grid: dim3(ceil(d_qkv / 64), n_chains, 1), Block: dim3(64, 1, 1). */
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
                                             kont_cu_ssm_params_t p,
                                             const int32_t *__restrict__ ssm_slots) {
    uint32_t c = blockIdx.x * KONT_CU_SSM_CONV_TG + threadIdx.x;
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
                int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, prev_row, prev_pos / p.tpb, p.max_blks, p.decoupled_pool);
                float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) +
                             (size_t)c * hist_taps;
                for (uint32_t t = 0u; t < hist_taps; ++t) dst[t] = ring[t];
            }
            if (pos == 0u) {
                for (uint32_t t = 0u; t < hist_taps; ++t) ring[t] = 0.0f;
            } else if (hist_taps > 0u) {
                uint32_t src_blk = ((pos % p.tpb) == 0u) ? ((pos / p.tpb) - 1u) : (pos / p.tpb);
                int32_t src_bid  = cu_ssm_slab_bid(page_table, ssm_slots, row, src_blk, p.max_blks, p.decoupled_pool);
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
            int32_t rslot = cu_ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, row, chain_offsets);
            if (rslot >= 0) {
                float *rdst = spec_ring + (size_t)rslot * p.ring_row_stride_f32 + (size_t)c * hist_taps;
                for (uint32_t t = 0u; t < hist_taps; ++t) rdst[t] = ring[t];
            }
        }

        if (hist_taps > 0u && (((pos % p.tpb) == (p.tpb - 1u)) || (idx + 1u == c_end))) {
            int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, row, pos / p.tpb, p.max_blks, p.decoupled_pool);
            float *dst = (float *)(slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset) +
                         (size_t)c * hist_taps;
            for (uint32_t t = 0u; t < hist_taps; ++t) dst[t] = ring[t];
        }
        prev_pos = pos;
    }
}

/* Kernel 2: Column-parallel warp-reduced Gated DeltaNet recurrence + Gated RMSNorm
 * with constant bounded static SMEM (1,104 B <= 48 KiB) and automatic d_k > 128 spill.
 * Grid: dim3(n_heads, n_chains, 1), Block: dim3(cu_ssm_deltanet_tg(d_v), 1, 1). */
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
                                          kont_cu_ssm_params_t p,
                                          const int32_t *__restrict__ ssm_slots,
                                          const float *__restrict__ a_scale) {
    uint32_t h = blockIdx.x;
    uint32_t g = blockIdx.y;
    if (h >= p.n_heads || g >= p.n_chains) return;

    uint32_t c_start = chain_offsets[g];
    uint32_t c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    const uint32_t n_k = (p.n_k_heads > 0u) ? p.n_k_heads : p.n_heads;
    const uint32_t k_h = h % n_k;
    const uint32_t D_k = n_k * p.d_k;
    const uint32_t D_v = p.n_heads * p.d_v;
    const float q_scale = p.q_scale_inv_sqrt ? (1.0f / sqrtf((float)p.d_k)) : 1.0f;
    const size_t conv_elems = (p.d_c > 1u) ? (size_t)(p.d_c - 1u) * p.d_qkv : 0u;
    const size_t head_elems = (size_t)p.d_k * p.d_v;
    const size_t head_off   = conv_elems + (size_t)h * head_elems;
    const size_t head_byte_off_f16 = conv_elems * sizeof(float) + (size_t)h * head_elems * sizeof(uint16_t);
    const size_t n_q8_blks  = head_elems >> 5u;
    const int use_q8_state  = (p.state_f16 == KONT_CU_SSM_STATE_Q8 && (head_elems & 31u) == 0u && n_q8_blks > 0u) ? 1 : 0;
    const size_t head_byte_off_q8  = conv_elems * sizeof(float) + (size_t)h * cu_ssm_q8_head_bytes(head_elems);
    const size_t slot_id    = (size_t)g * p.n_heads + h;

    float *Sh  = S_work  + slot_id * head_elems;
    float *raw = ro_work + slot_id * p.d_v;
    const bool use_smem_qk = (p.d_k <= KONT_CU_SSM_QK_SMEM_CAP);
    uint32_t prev_pos = 0u;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t tg_size = cu_ssm_deltanet_tg(p.d_v);
    float s_q[KONT_CU_SSM_QK_SMEM_CAP];
    float s_k[KONT_CU_SSM_QK_SMEM_CAP];
    float *qhn = use_smem_qk ? s_q : (qn_work + slot_id * p.d_k);
    float *khn = use_smem_qk ? s_k : (kn_work + slot_id * p.d_k);

    for (uint32_t idx = c_start; idx < c_end; ++idx) {
        uint32_t row = chain_rows[idx];
        uint32_t pos = positions[row];

        if (idx == c_start || pos != prev_pos + 1u) {
            if (idx > c_start) {
                uint32_t prev_row = chain_rows[idx - 1u];
                int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, prev_row, prev_pos / p.tpb, p.max_blks, p.decoupled_pool);
                uint8_t *dst_base = slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset;
                if (use_q8_state) {
                    uint8_t *dst_q8 = dst_base + head_byte_off_q8;
                    for (size_t blk = 0u; blk < n_q8_blks; ++blk) cu_ssm_store_state_q8_block(Sh, dst_q8, n_q8_blks, blk);
                } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                    uint16_t *dst16 = (uint16_t *)(dst_base + head_byte_off_f16);
                    for (size_t e = 0u; e < head_elems; ++e) dst16[e] = cu_ssm_f32_to_f16_bits(Sh[e]);
                } else {
                    float *dst = (float *)dst_base + head_off;
                    for (size_t e = 0u; e < head_elems; ++e) dst[e] = Sh[e];
                }
            }
            if (pos == 0u) {
                for (size_t e = 0u; e < head_elems; ++e) Sh[e] = 0.0f;
            } else {
                uint32_t src_blk = ((pos % p.tpb) == 0u) ? ((pos / p.tpb) - 1u) : (pos / p.tpb);
                int32_t src_bid  = cu_ssm_slab_bid(page_table, ssm_slots, row, src_blk, p.max_blks, p.decoupled_pool);
                const uint8_t *src_base = slab_mem + (size_t)src_bid * p.block_bytes + p.layer_slab_offset;
                if (use_q8_state) {
                    const uint8_t *src_q8 = src_base + head_byte_off_q8;
                    for (size_t blk = 0u; blk < n_q8_blks; ++blk) cu_ssm_load_state_q8_block(src_q8, Sh, n_q8_blks, blk);
                } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                    const uint16_t *src16 = (const uint16_t *)(src_base + head_byte_off_f16);
                    for (size_t e = 0u; e < head_elems; ++e) Sh[e] = cu_ssm_f16_bits_to_f32(src16[e]);
                } else {
                    const float *src = (const float *)src_base + head_off;
                    for (size_t e = 0u; e < head_elems; ++e) Sh[e] = src[e];
                }
            }
        }

        const float *q_src = qkv_act + (size_t)row * p.d_qkv + (size_t)k_h * p.d_k;
        const float *k_src = qkv_act + (size_t)row * p.d_qkv + (size_t)D_k + (size_t)k_h * p.d_k;
        const float *v_src = qkv_act + (size_t)row * p.d_qkv + (size_t)(2u * D_k) + (size_t)h * p.d_v;

        float lq_arr[256], lk_arr[256];
        for (uint32_t tid = 0u; tid < tg_size; ++tid) {
            float lq = 0.0f, lk = 0.0f;
            for (uint32_t i = tid; i < p.d_k; i += tg_size) {
                lq = __fadd_rn(lq, __fmul_rn(q_src[i], q_src[i]));
                lk = __fadd_rn(lk, __fmul_rn(k_src[i], k_src[i]));
            }
            lq_arr[tid] = lq;
            lk_arr[tid] = lk;
        }
        float q_ss  = cu_ssm_host_tree_reduce_sum(lq_arr, tg_size);
        float k_ss  = cu_ssm_host_tree_reduce_sum(lk_arr, tg_size);
        float inv_q = q_scale / sqrtf(__fadd_rn(q_ss, p.rms_eps));
        float inv_k = 1.0f / sqrtf(__fadd_rn(k_ss, p.rms_eps));
        for (uint32_t i = 0u; i < p.d_k; ++i) {
            qhn[i] = __fmul_rn(q_src[i], inv_q);
            khn[i] = __fmul_rn(k_src[i], inv_k);
        }

        float a_in  = __fadd_rn(a_all[(size_t)row * p.n_heads + h], a_bias ? a_bias[h] : 0.0f);
        float alpha = a_scale ? expf(__fmul_rn(a_scale[h], cu_ssm_softplus(a_in))) : cu_ssm_sigmoid(a_in);
        float beta  = cu_ssm_sigmoid(b_all[(size_t)row * p.n_heads + h]);

        float lo_arr[256];
        for (uint32_t tid = 0u; tid < tg_size; ++tid) {
            float lo = 0.0f;
            for (uint32_t j = tid; j < p.d_v; j += tg_size) {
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
                lo = __fadd_rn(lo, __fmul_rn(ro, ro));
            }
            lo_arr[tid] = lo;
        }

        float o_ss    = cu_ssm_host_tree_reduce_sum(lo_arr, tg_size);
        float inv_rms = 1.0f / sqrtf(__fadd_rn(o_ss / (float)p.d_v, p.rms_eps));
        const float *zh = z_all + (size_t)row * D_v + (size_t)h * p.d_v;
        float *oh       = o_all + (size_t)row * D_v + (size_t)h * p.d_v;
        for (uint32_t j = 0u; j < p.d_v; ++j) {
            oh[j] = __fmul_rn(__fmul_rn(__fmul_rn(raw[j], inv_rms), norm_w[j]), cu_ssm_silu(zh[j]));
        }

        if (p.ring_capture && spec_ring) {
            int32_t rslot = cu_ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, row, chain_offsets);
            if (rslot >= 0) {
                float *rdst = spec_ring + (size_t)rslot * p.ring_row_stride_f32 + head_off;
                for (size_t e = 0u; e < head_elems; ++e) rdst[e] = Sh[e];
            }
        }
        if (((pos % p.tpb) == (p.tpb - 1u)) || (idx + 1u == c_end)) {
            int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, row, pos / p.tpb, p.max_blks, p.decoupled_pool);
            uint8_t *dst_base = slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset;
            if (use_q8_state) {
                uint8_t *dst_q8 = dst_base + head_byte_off_q8;
                for (size_t blk = 0u; blk < n_q8_blks; ++blk) cu_ssm_store_state_q8_block(Sh, dst_q8, n_q8_blks, blk);
            } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                uint16_t *dst16 = (uint16_t *)(dst_base + head_byte_off_f16);
                for (size_t e = 0u; e < head_elems; ++e) dst16[e] = cu_ssm_f32_to_f16_bits(Sh[e]);
            } else {
                float *dst = (float *)dst_base + head_off;
                for (size_t e = 0u; e < head_elems; ++e) dst[e] = Sh[e];
            }
        }
        prev_pos = pos;
    }
#else
    __shared__ float s_q[KONT_CU_SSM_QK_SMEM_CAP];
    __shared__ float s_k[KONT_CU_SSM_QK_SMEM_CAP];
    __shared__ float s_red_q[KONT_CU_SSM_MAX_WARPS];
    __shared__ float s_red_k[KONT_CU_SSM_MAX_WARPS];
    __shared__ float s_scalars[4];

    const uint32_t tid     = threadIdx.x;
    const uint32_t tg_size = blockDim.x;
    const uint32_t lane    = tid & 31u;
    const uint32_t warp_id = tid >> 5u;
    const uint32_t n_warps = tg_size >> 5u;
    float *qhn = use_smem_qk ? s_q : (qn_work + slot_id * p.d_k);
    float *khn = use_smem_qk ? s_k : (kn_work + slot_id * p.d_k);

    for (uint32_t idx = c_start; idx < c_end; ++idx) {
        uint32_t row = chain_rows[idx];
        uint32_t pos = positions[row];

        if (idx == c_start || pos != prev_pos + 1u) {
            if (idx > c_start) {
                uint32_t prev_row = chain_rows[idx - 1u];
                int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, prev_row, prev_pos / p.tpb, p.max_blks, p.decoupled_pool);
                uint8_t *dst_base = slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset;
                if (use_q8_state) {
                    uint8_t *dst_q8 = dst_base + head_byte_off_q8;
                    for (size_t blk = tid; blk < n_q8_blks; blk += tg_size) cu_ssm_store_state_q8_block(Sh, dst_q8, n_q8_blks, blk);
                } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                    uint16_t *dst16 = (uint16_t *)(dst_base + head_byte_off_f16);
                    for (uint32_t i = 0u; i < p.d_k; ++i) {
                        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                            size_t off = (size_t)i * p.d_v + j;
                            dst16[off] = cu_ssm_f32_to_f16_bits(Sh[off]);
                        }
                    }
                } else {
                    float *dst = (float *)dst_base + head_off;
                    for (uint32_t i = 0u; i < p.d_k; ++i) {
                        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                            size_t off = (size_t)i * p.d_v + j;
                            dst[off] = Sh[off];
                        }
                    }
                }
            }
            if (pos == 0u) {
                for (uint32_t i = 0u; i < p.d_k; ++i) {
                    for (uint32_t j = tid; j < p.d_v; j += tg_size) Sh[(size_t)i * p.d_v + j] = 0.0f;
                }
            } else {
                uint32_t src_blk = ((pos % p.tpb) == 0u) ? ((pos / p.tpb) - 1u) : (pos / p.tpb);
                int32_t src_bid  = cu_ssm_slab_bid(page_table, ssm_slots, row, src_blk, p.max_blks, p.decoupled_pool);
                const uint8_t *src_base = slab_mem + (size_t)src_bid * p.block_bytes + p.layer_slab_offset;
                if (use_q8_state) {
                    const uint8_t *src_q8 = src_base + head_byte_off_q8;
                    for (size_t blk = tid; blk < n_q8_blks; blk += tg_size) cu_ssm_load_state_q8_block(src_q8, Sh, n_q8_blks, blk);
                } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                    const uint16_t *src16 = (const uint16_t *)(src_base + head_byte_off_f16);
                    for (uint32_t i = 0u; i < p.d_k; ++i) {
                        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                            size_t off = (size_t)i * p.d_v + j;
                            Sh[off] = cu_ssm_f16_bits_to_f32(src16[off]);
                        }
                    }
                } else {
                    const float *src = (const float *)src_base + head_off;
                    for (uint32_t i = 0u; i < p.d_k; ++i) {
                        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                            size_t off = (size_t)i * p.d_v + j;
                            Sh[off] = src[off];
                        }
                    }
                }
            }
            __syncthreads();
        }

        const float *q_src = qkv_act + (size_t)row * p.d_qkv + (size_t)k_h * p.d_k;
        const float *k_src = qkv_act + (size_t)row * p.d_qkv + (size_t)D_k + (size_t)k_h * p.d_k;
        const float *v_src = qkv_act + (size_t)row * p.d_qkv + (size_t)(2u * D_k) + (size_t)h * p.d_v;

        float lq = 0.0f, lk = 0.0f;
        for (uint32_t i = tid; i < p.d_k; i += tg_size) {
            lq = __fadd_rn(lq, __fmul_rn(q_src[i], q_src[i]));
            lk = __fadd_rn(lk, __fmul_rn(k_src[i], k_src[i]));
        }
        lq = cu_ssm_warp_reduce_sum(lq);
        lk = cu_ssm_warp_reduce_sum(lk);
        if (lane == 0u) { s_red_q[warp_id] = lq; s_red_k[warp_id] = lk; }
        __syncthreads();
        if (tid == 0u) {
            float q_ss = 0.0f, k_ss = 0.0f;
            for (uint32_t w = 0u; w < n_warps; ++w) {
                q_ss = __fadd_rn(q_ss, s_red_q[w]);
                k_ss = __fadd_rn(k_ss, s_red_k[w]);
            }
            float a_in = __fadd_rn(a_all[(size_t)row * p.n_heads + h], a_bias ? a_bias[h] : 0.0f);
            s_scalars[0] = q_scale / sqrtf(__fadd_rn(q_ss, p.rms_eps));
            s_scalars[1] = 1.0f / sqrtf(__fadd_rn(k_ss, p.rms_eps));
            s_scalars[2] = a_scale ? expf(__fmul_rn(a_scale[h], cu_ssm_softplus(a_in))) : cu_ssm_sigmoid(a_in);
            s_scalars[3] = cu_ssm_sigmoid(b_all[(size_t)row * p.n_heads + h]);
        }
        __syncthreads();
        const float inv_q = s_scalars[0], inv_k = s_scalars[1];
        const float alpha = s_scalars[2], beta  = s_scalars[3];
        for (uint32_t i = tid; i < p.d_k; i += tg_size) {
            qhn[i] = __fmul_rn(q_src[i], inv_q);
            khn[i] = __fmul_rn(k_src[i], inv_k);
        }
        __syncthreads();

        float lo = 0.0f;
        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
            float pred = 0.0f;
            for (uint32_t i = 0u; i < p.d_k; ++i) {
                size_t off = (size_t)i * p.d_v + j;
                float s_dec = __fmul_rn(alpha, Sh[off]);
                Sh[off] = s_dec;
                pred = __fadd_rn(pred, __fmul_rn(s_dec, khn[i]));
            }
            float delta = __fmul_rn(beta, __fadd_rn(v_src[j], -pred));
            float ro = 0.0f;
            for (uint32_t i = 0u; i < p.d_k; ++i) {
                size_t off = (size_t)i * p.d_v + j;
                float s_new = __fadd_rn(Sh[off], __fmul_rn(khn[i], delta));
                Sh[off] = s_new;
                ro = __fadd_rn(ro, __fmul_rn(s_new, qhn[i]));
            }
            raw[j] = ro;
            lo = __fadd_rn(lo, __fmul_rn(ro, ro));
        }

        lo = cu_ssm_warp_reduce_sum(lo);
        if (lane == 0u) s_red_q[warp_id] = lo;
        __syncthreads();
        if (tid == 0u) {
            float o_ss = 0.0f;
            for (uint32_t w = 0u; w < n_warps; ++w) o_ss = __fadd_rn(o_ss, s_red_q[w]);
            s_scalars[0] = 1.0f / sqrtf(__fadd_rn(o_ss / (float)p.d_v, p.rms_eps));
        }
        __syncthreads();
        const float inv_rms = s_scalars[0];
        const float *zh = z_all + (size_t)row * D_v + (size_t)h * p.d_v;
        float *oh       = o_all + (size_t)row * D_v + (size_t)h * p.d_v;
        for (uint32_t j = tid; j < p.d_v; j += tg_size) {
            oh[j] = __fmul_rn(__fmul_rn(__fmul_rn(raw[j], inv_rms), norm_w[j]), cu_ssm_silu(zh[j]));
        }

        if (p.ring_capture && spec_ring) {
            int32_t rslot = cu_ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, row, chain_offsets);
            if (rslot >= 0) {
                float *rdst = spec_ring + (size_t)rslot * p.ring_row_stride_f32 + head_off;
                for (uint32_t i = 0u; i < p.d_k; ++i) {
                    for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                        size_t off = (size_t)i * p.d_v + j;
                        rdst[off] = Sh[off];
                    }
                }
            }
        }
        if (((pos % p.tpb) == (p.tpb - 1u)) || (idx + 1u == c_end)) {
            int32_t dst_bid = cu_ssm_slab_bid(page_table, ssm_slots, row, pos / p.tpb, p.max_blks, p.decoupled_pool);
            uint8_t *dst_base = slab_mem + (size_t)dst_bid * p.block_bytes + p.layer_slab_offset;
            if (use_q8_state) {
                uint8_t *dst_q8 = dst_base + head_byte_off_q8;
                for (size_t blk = tid; blk < n_q8_blks; blk += tg_size) cu_ssm_store_state_q8_block(Sh, dst_q8, n_q8_blks, blk);
            } else if (p.state_f16 == KONT_CU_SSM_STATE_F16) {
                uint16_t *dst16 = (uint16_t *)(dst_base + head_byte_off_f16);
                for (uint32_t i = 0u; i < p.d_k; ++i) {
                    for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                        size_t off = (size_t)i * p.d_v + j;
                        dst16[off] = cu_ssm_f32_to_f16_bits(Sh[off]);
                    }
                }
            } else {
                float *dst = (float *)dst_base + head_off;
                for (uint32_t i = 0u; i < p.d_k; ++i) {
                    for (uint32_t j = tid; j < p.d_v; j += tg_size) {
                        size_t off = (size_t)i * p.d_v + j;
                        dst[off] = Sh[off];
                    }
                }
            }
        }
        __syncthreads();
        prev_pos = pos;
    }
#endif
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
                                            kont_cu_ssm_params_t p,
                                            const int32_t *d_ssm_slots = NULL,
                                            const float *a_scale = NULL) {
    const uint32_t conv_gx = (p.d_qkv + KONT_CU_SSM_CONV_TG - 1u) / KONT_CU_SSM_CONV_TG;
    const uint32_t dn_tg   = cu_ssm_deltanet_tg(p.d_v);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t g = 0u; g < p.n_chains; ++g) {
        blockDim = dim3(KONT_CU_SSM_CONV_TG, 1u, 1u);
        for (uint32_t bx = 0u; bx < conv_gx; ++bx) {
            for (uint32_t tx = 0u; tx < KONT_CU_SSM_CONV_TG; ++tx) {
                blockIdx = dim3(bx, g, 0u); threadIdx = dim3(tx, 0u, 0u);
                kont_cu_ssm_conv1d_silu_0ulp(d_qkv, conv_w, d_qkv_act, slab_mem, d_spec_ring,
                                             d_conv_work, d_page_table, d_positions,
                                             d_chain_offsets, d_chain_rows, p, d_ssm_slots);
            }
        }
        blockDim = dim3(dn_tg, 1u, 1u);
        for (uint32_t h = 0u; h < p.n_heads; ++h) {
            blockIdx = dim3(h, g, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_ssm_deltanet_0ulp(d_qkv_act, d_z, d_a, d_b, a_bias, norm_w, d_o,
                                      slab_mem, d_spec_ring, d_S_work, d_qn_work, d_kn_work,
                                      d_ro_work, d_page_table, d_positions,
                                      d_chain_offsets, d_chain_rows, p, d_ssm_slots, a_scale);
        }
    }
#else
    kont_cu_ssm_conv1d_silu_0ulp<<<dim3(conv_gx, p.n_chains, 1u), dim3(KONT_CU_SSM_CONV_TG, 1u, 1u), 0, stream>>>(
        d_qkv, conv_w, d_qkv_act, slab_mem, d_spec_ring, d_conv_work,
        d_page_table, d_positions, d_chain_offsets, d_chain_rows, p, d_ssm_slots);
    kont_cu_ssm_deltanet_0ulp<<<dim3(p.n_heads, p.n_chains, 1u), dim3(dn_tg, 1u, 1u), 0, stream>>>(
        d_qkv_act, d_z, d_a, d_b, a_bias, norm_w, d_o, slab_mem, d_spec_ring,
        d_S_work, d_qn_work, d_kn_work, d_ro_work, d_page_table, d_positions,
        d_chain_offsets, d_chain_rows, p, d_ssm_slots, a_scale);
#endif
}

#endif /* KONT_CUDA_HYBRID_SSM_CUH */
