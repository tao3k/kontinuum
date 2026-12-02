/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Shading Language (MSL) 0-ULP Kernels for Orthogonal
 * Frontier Primitives (ADR-0019, ADR-0020 & ADR-0022; Quint #27--#28, #30;
 * Lean Theorems 90--99, 104--107):
 *   - Shared 8-dtype `DequantLoader` traits & `kont_read_wt_elem_8dt`
 *     (`F32`, `F16`, Split-SoA `Q4_0`, `BF16`, branchless `FP8_E4M3`, `Q8_0`,
 *     `Q4_K_M`, byte-safe `Q6_K`) sourced exclusively from `shaders_dequant_traits.h`.
 *   - Dense AMX `1sg_8x16` F32 fallback + parallel MLA RoPE / RMSNorm / Q8_0 KV scatter.
 *   - 256-thread Split-8 Simdgroup Flash-MLA (`r_kv <= 512` in 16 KB TG SRAM +
 *     unbounded dynamic device spill for `r_kv > 512`, DSA Top-K block selection,
 *     canonical `sg = 0..7` LogSumExp merge).
 *   - Zero-Sync GPU-Indirect Token-Grouped AMX Sparse MoE:
 *     parallel tie-broken Top-K router -> GPU grouping plan & native Metal
 *     `MTLDispatchThreadgroupsIndirectArguments` -> ONE C++14 template
 *     `kont_msl_moe_grouped_amx_8x16_body<Loader>` instantiated across all 8 dtypes
 *     (3,456 B TG SRAM, 0 barriers, up to 8x expert weight reuse, 0 tiles for
 *     inactive experts) -> canonical ascending rank `k = 0..K-1` reduction.
 */

#ifndef KONT_METAL_SHADERS_MLA_MOE_H
#define KONT_METAL_SHADERS_MLA_MOE_H

static NSString *const kKontinuumMslMlaMoePart = @R"(

struct MlaParams {
    ulong q4_off_uk;
    ulong q4_off_uv;
    uint B;
    uint H;
    uint n_heads;
    uint r_kv;
    uint d_nope;
    uint d_rope;
    uint d_v;
    uint latent_dim;
    uint n_layers;
    uint layer;
    uint tokens_per_block;
    uint max_blocks_per_seq;
    uint block_bytes;
    uint slot_bytes;
    uint kv_dtype;
    uint rope_neox;
    uint sparse_topk_blocks;
    uint dt_uk;
    uint dt_uv;
    uint amx_proj_flags;
    float rope_theta;
    float rms_eps;
};

struct MoeRouterParams {
    uint B;
    uint H;
    uint E;
    uint K;
    uint F_exp;
    uint F_sh;
    uint norm_topk;
    uint routing_kind;
};

struct MoeGroupedGemmParams {
    ulong q4_qs_off;
    uint  N_per_exp;
    uint  K_in;
    uint  N_tot;
    uint  K_topk;
    uint  mode;
    uint  _pad;
};

struct DenseGemmParams {
    ulong q4_qs_off;
    uint  B;
    uint  N;
    uint  K;
    uint  _pad;
};

struct MoETileDesc {
    uint expert_id;
    uint slot_start;
    uint m_tile;
    uint _pad;
};

struct MoeIndirectArgs {
    uint tg_x;
    uint tg_y;
    uint tg_z;
    uint _pad;
};

static inline float mla_read_latent_elem(const device uchar* sp, uint L, uint kv_dtype, uint idx) {
    if (kv_dtype == 6u) {
        const device char* qs = (const device char*)sp;
        const device half* sc = (const device half*)(sp + L);
        return float(qs[idx]) * float(sc[idx >> 5u]);
    } else if (kv_dtype == 1u) {
        return float(((const device half*)sp)[idx]);
    }
    return ((const device float*)sp)[idx];
}

/* =========================================================================
 * 1. Full-FP32 AMX Dense Templates for F32 & Q4_0 (0-ULP, Zero FP16 A-Truncation)
 * ========================================================================= */
template <typename Loader>
inline void kont_msl_mla_dense_amx_1sg_8x16_body(
    device const float*       A,
    device const uchar*       W,
    device float*             C,
    constant DenseGemmParams& p,
    uint2 tgid, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sW)[16][36])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    if (b0 >= p.B || n0 >= p.N) return;
    uint nr = min(8u, p.B - b0);
    for (uint r = nr; r < 8u; ++r) sA[r][lane] = 0.0f;

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint rw = lane >> 1u;
    uint hw = lane & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        bool vk = (k_base + lane < p.K);
        for (uint r = 0u; r < nr; ++r) {
            sA[r][lane] = vk ? A[ulong(b0 + r) * ulong(p.K) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W, p.q4_qs_off, ng, p.N, k_base, p.K, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);
    for (uint idx = lane; idx < nr * 16u; idx += 32u) {
        uint r = idx >> 4u;
        uint c = idx & 15u;
        if (n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
    }
}

template <typename Loader>
inline void kont_msl_mla_dense_amx_32x64_body(
    device const float*       A,
    device const uchar*       W,
    device float*             C,
    constant DenseGemmParams& p,
    uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[32][36],
    threadgroup float (&sW)[64][36])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u) * 32u;
    uint ra = tid >> 2u;
    uint ca = (tid & 3u) << 3u;
    uint bg = b0 + ra;
    bool va = (bg < p.B);
    if (!va) {
        *(threadgroup float4*)(&sA[ra][ca + 0u]) = float4(0.0f);
        *(threadgroup float4*)(&sA[ra][ca + 4u]) = float4(0.0f);
    }
    uint rw = tid >> 1u;
    uint hw = tid & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (va) {
            if ((p.K & 3u) == 0u && k_base + ca + 7u < p.K) {
                *(threadgroup float4*)(&sA[ra][ca + 0u]) = *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca + 0u));
                *(threadgroup float4*)(&sA[ra][ca + 4u]) = *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca + 4u));
            } else {
                for (uint j = 0u; j < 8u; ++j)
                    sA[ra][ca + j] = (k_base + ca + j < p.K) ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca + j)] : 0.0f;
            }
        }
        Loader::load_16(W, p.q4_qs_off, ng, p.N, k_base, p.K, hw, &sW[rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c00, sOut + (sg_m + 0u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c01, sOut + (sg_m + 0u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c02, sOut + (sg_m + 0u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c03, sOut + (sg_m + 0u) * 64u + sg_n + 24u, 64);
    simdgroup_store(c10, sOut + (sg_m + 8u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c11, sOut + (sg_m + 8u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c12, sOut + (sg_m + 8u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c13, sOut + (sg_m + 8u) * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 3u) << 4u;
        for (uint j = 0u; j < 16u; ++j)
            if (n0 + co + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co + j)] = sOut[ra * 64u + co + j];
    }
}

kernel void kont_msl_mla_dense_f32_1sg_8x16(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant DenseGemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup float sA[8][36]; threadgroup float sW[16][36];
    kont_msl_mla_dense_amx_1sg_8x16_body<KontF32Loader>(A, W, C, p, tgid, lane, sA, sW);
}

kernel void kont_msl_mla_dense_f32_32x64(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant DenseGemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sg [[simdgroup_index_in_threadgroup]]) {
    threadgroup float sA[32][36]; threadgroup float sW[64][36];
    kont_msl_mla_dense_amx_32x64_body<KontF32Loader>(A, W, C, p, tgid, tid, sg, sA, sW);
}

kernel void kont_msl_mla_dense_q4_f32_1sg_8x16(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant DenseGemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup float sA[8][36]; threadgroup float sW[16][36];
    kont_msl_mla_dense_amx_1sg_8x16_body<KontQ40Loader>(A, W, C, p, tgid, lane, sA, sW);
}

kernel void kont_msl_mla_dense_q4_f32_32x64(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant DenseGemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sg [[simdgroup_index_in_threadgroup]]) {
    threadgroup float sA[32][36]; threadgroup float sW[64][36];
    kont_msl_mla_dense_amx_32x64_body<KontQ40Loader>(A, W, C, p, tgid, tid, sg, sA, sW);
}

/* =========================================================================
 * 2. Parallel MLA Decoupled Q-RoPE & Compressed Latent RMSNorm/RoPE/Scatter
 * ========================================================================= */
kernel void kont_msl_mla_q_rope_inplace_0ulp(
    device float*       Q_buf   [[buffer(0)]],
    device const uint*  pos_buf [[buffer(1)]],
    constant MlaParams& p       [[buffer(2)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (h >= p.n_heads || b >= p.B) return;
    uint q_hd = p.d_nope + p.d_rope;
    device float* qh = Q_buf + (ulong(b) * ulong(p.n_heads) + ulong(h)) * ulong(q_hd);
    uint pos = pos_buf[b];
    uint half_d = p.d_rope >> 1u;
    for (uint j = lane; j < half_d; j += 32u) {
        float freq = 1.0f / pow(p.rope_theta, (2.0f * float(j)) / float(p.d_rope));
        float ang  = float(pos) * freq;
        float cs = cos(ang), sn = sin(ang);
        uint i0 = p.d_nope + (p.rope_neox ? j : (2u * j));
        uint i1 = p.d_nope + (p.rope_neox ? (j + half_d) : (2u * j + 1u));
        float x0 = qh[i0], x1 = qh[i1];
        qh[i0] = x0 * cs - x1 * sn;
        qh[i1] = x0 * sn + x1 * cs;
    }
}

kernel void kont_msl_mla_norm_rope_scatter_0ulp(
    device const float* ckv_buf    [[buffer(0)]],
    device const float* kv_norm    [[buffer(1)]],
    device const float* kpe_buf    [[buffer(2)]],
    device const uint*  pos_buf    [[buffer(3)]],
    device const int*   page_table [[buffer(4)]],
    device uchar*       slab_bytes [[buffer(5)]],
    device float*       lat_buf    [[buffer(6)]],
    constant MlaParams& p          [[buffer(7)]],
    uint tgid [[threadgroup_position_in_grid]],
    uint tid  [[thread_index_in_threadgroup]],
    uint sg   [[simdgroup_index_in_threadgroup]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint b = tgid;
    if (b >= p.B) return;
    device const float* ckv = ckv_buf + ulong(b) * ulong(p.r_kv);
    device const float* kpe = kpe_buf + ulong(b) * ulong(p.d_rope);
    device float*       lat = lat_buf + ulong(b) * ulong(p.latent_dim);

    threadgroup float s_ss[8];
    float ssq = 0.0f;
    for (uint r = tid; r < p.r_kv; r += 256u) {
        float v = ckv[r];
        ssq += v * v;
    }
    float sg_ss = kont_simd_reduce_sum_0ulp(ssq);
    if (lane == 0u) s_ss[sg] = sg_ss;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    float total = 0.0f;
    for (uint s = 0u; s < 8u; ++s) total += s_ss[s];
    float inv = 1.0f / sqrt(total / float(p.r_kv) + p.rms_eps);
    for (uint r = tid; r < p.r_kv; r += 256u) {
        lat[r] = (ckv[r] * inv) * kv_norm[r];
    }

    uint pos = pos_buf[b];
    uint half_d = p.d_rope >> 1u;
    for (uint j = tid; j < half_d; j += 256u) {
        float freq = 1.0f / pow(p.rope_theta, (2.0f * float(j)) / float(p.d_rope));
        float ang  = float(pos) * freq;
        float cs = cos(ang), sn = sin(ang);
        uint k0 = p.rope_neox ? j : (2u * j);
        uint k1 = p.rope_neox ? (j + half_d) : (2u * j + 1u);
        float x0 = kpe[k0], x1 = kpe[k1];
        lat[p.r_kv + k0] = x0 * cs - x1 * sn;
        lat[p.r_kv + k1] = x0 * sn + x1 * cs;
    }
    threadgroup_barrier(mem_flags::mem_device);

    int bid = page_table[ulong(b) * ulong(p.max_blocks_per_seq) + ulong(pos / p.tokens_per_block)];
    uint sl = pos % p.tokens_per_block;
    ulong layer_stride = ulong(p.tokens_per_block) * ulong(p.slot_bytes);
    device uchar* sp = slab_bytes + ulong(bid) * ulong(p.block_bytes)
                     + ulong(p.layer) * layer_stride + ulong(sl) * ulong(p.slot_bytes);

    if (p.kv_dtype == 6u) {
        device char* qs = (device char*)sp;
        device half* sc = (device half*)(sp + p.latent_dim);
        uint ng = p.latent_dim >> 5u;
        for (uint g = sg; g < ng; g += 8u) {
            float v = lat[g * 32u + lane];
            float amax = fabs(v);
            amax = fmax(amax, simd_shuffle_down(amax, 16));
            amax = fmax(amax, simd_shuffle_down(amax, 8));
            amax = fmax(amax, simd_shuffle_down(amax, 4));
            amax = fmax(amax, simd_shuffle_down(amax, 2));
            amax = fmax(amax, simd_shuffle_down(amax, 1));
            amax = simd_broadcast(amax, 0);
            half dh = half(amax / 127.0f);
            if (lane == 0u) sc[g] = dh;
            float df = float(dh);
            float inv_d = (df > 0.0f) ? (1.0f / df) : 0.0f;
            int q = clamp(int(rint(v * inv_d)), -127, 127);
            qs[g * 32u + lane] = char(q);
        }
    } else if (p.kv_dtype == 1u) {
        device half* hp = (device half*)sp;
        for (uint i = tid; i < p.latent_dim; i += 256u) hp[i] = half(lat[i]);
    } else {
        device float* fp = (device float*)sp;
        for (uint i = tid; i < p.latent_dim; i += 256u) fp[i] = lat[i];
    }
}

/* =========================================================================
 * 3. 256-Thread Split-8 Simdgroup Flash-MLA (Lean Theorem 107)
 *    - 8 simdgroups per (head, b), stride-8 over active context tokens
 *    - 16 KB on-chip TG SRAM when r_kv <= 512; dynamic device spill for r_kv > 512
 *    - Canonical sg = 0..7 LogSumExp merge + 8-dtype W_uk / W_uv (no silent zero)
 * ========================================================================= */
kernel void kont_msl_mla_absorbed_attn_split8_0ulp(
    device const float* Q_buf          [[buffer(0)]],
    device const uchar* W_uk           [[buffer(1)]],
    device const uchar* W_uv           [[buffer(2)]],
    device const uint*  pos_buf        [[buffer(3)]],
    device const int*   page_table     [[buffer(4)]],
    device const uchar* slab_bytes     [[buffer(5)]],
    device float*       out_buf        [[buffer(6)]],
    device float*       qabs_buf       [[buffer(7)]],
    device float*       olat_buf       [[buffer(8)]],
    device float*       blk_scores_buf [[buffer(9)]],
    device uchar*       blk_sel_buf    [[buffer(10)]],
    device float*       sg_olat_spill  [[buffer(11)]],
    constant MlaParams& p              [[buffer(12)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (h >= p.n_heads || b >= p.B) return;

    uint  q_hd   = p.d_nope + p.d_rope;
    ulong hb_idx = ulong(b) * ulong(p.n_heads) + ulong(h);
    device const float* q_nope = Q_buf + hb_idx * ulong(q_hd);
    device const float* q_pe   = q_nope + p.d_nope;
    device float*       q_abs  = qabs_buf + hb_idx * ulong(p.r_kv);
    device float*       o_lat  = olat_buf + hb_idx * ulong(p.r_kv);

    /* Step A: Parallel W_uk^T absorption into q_nope across all 256 threads
     *         (skipped when precomputed by batched 9-dtype AMX W_uk kernel). */
    if ((p.amx_proj_flags & 1u) == 0u) {
        for (uint r = tid; r < p.r_kv; r += 256u) {
            float acc = 0.0f;
            for (uint d = 0u; d < p.d_nope; ++d) {
                acc += kont_read_wt_elem_8dt(W_uk, p.q4_off_uk, h * p.d_nope + d, r, p.r_kv, p.dt_uk) * q_nope[d];
            }
            q_abs[r] = acc;
        }
    }

    uint  pos      = pos_buf[b];
    uint  n_blocks = (pos / p.tokens_per_block) + 1u;
    bool  sparse   = (p.sparse_topk_blocks >= 2u && n_blocks > p.sparse_topk_blocks);
    float inv_sq   = 1.0f / sqrt(float(q_hd));
    ulong layer_stride = ulong(p.tokens_per_block) * ulong(p.slot_bytes);
    device const int* pt_row = page_table + ulong(b) * ulong(p.max_blocks_per_seq);
    device float* blk_scores = blk_scores_buf + hb_idx * ulong(p.max_blocks_per_seq);
    device uchar* blk_sel    = blk_sel_buf    + hb_idx * ulong(p.max_blocks_per_seq);

    if (sparse) {
        for (uint blk = tid; blk < n_blocks; blk += 256u) blk_sel[blk] = 0u;
    }
    threadgroup_barrier(mem_flags::mem_device);

    /* Step B: Parallel DSA Top-K block scoring (sink 0 + active tail pinned) */
    if (sparse) {
        for (uint blk = 1u + sg; blk + 1u < n_blocks; blk += 8u) {
            int bid = pt_row[blk];
            device const uchar* sp = slab_bytes + ulong(bid) * ulong(p.block_bytes)
                                   + ulong(p.layer) * layer_stride;
            float part = 0.0f;
            for (uint r = lane; r < p.r_kv; r += 32u)
                part += q_abs[r] * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r);
            for (uint d = lane; d < p.d_rope; d += 32u)
                part += q_pe[d] * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d);
            float sc = kont_simd_reduce_sum_0ulp(part);
            if (lane == 0u) blk_scores[blk] = sc * inv_sq;
        }
        threadgroup_barrier(mem_flags::mem_device);
        if (tid == 0u) {
            blk_sel[0u] = 1u;
            blk_sel[n_blocks - 1u] = 1u;
            for (uint pick = 0u; pick < p.sparse_topk_blocks - 2u; ++pick) {
                uint best_b = 1u;
                float best_s = -3.402823466e+38f;
                bool found = false;
                for (uint blk = 1u; blk + 1u < n_blocks; ++blk) {
                    if (blk_sel[blk]) continue;
                    float sc = blk_scores[blk];
                    if (!found || sc > best_s || (sc == best_s && blk < best_b)) {
                        best_s = sc; best_b = blk; found = true;
                    }
                }
                if (found) blk_sel[best_b] = 1u;
            }
        }
        threadgroup_barrier(mem_flags::mem_device);
    }

    /* Step C: Split-8 stride-8 online softmax (16 KB SRAM if r_kv <= 512, else dynamic spill) */
    threadgroup float s_olat[8u * 512u];
    threadgroup float s_m[8];
    threadgroup float s_l[8];
    bool use_sram = (p.r_kv <= 512u);
    threadgroup float* my_sram  = &s_olat[sg * p.r_kv];
    device float*      my_spill = sg_olat_spill + (hb_idx * 8ul + ulong(sg)) * ulong(p.r_kv);

    if (use_sram) {
        for (uint r = lane; r < p.r_kv; r += 32u) my_sram[r] = 0.0f;
    } else {
        for (uint r = lane; r < p.r_kv; r += 32u) my_spill[r] = 0.0f;
    }

    float my_m = -3.402823466e+38f;
    float my_l = 0.0f;
    bool  my_first = true;
    uint  tok_idx  = 0u;

    for (uint blk = 0u; blk < n_blocks; ++blk) {
        if (sparse && !blk_sel[blk]) continue;
        int bid = pt_row[blk];
        uint sl_end = (blk + 1u == n_blocks) ? ((pos % p.tokens_per_block) + 1u) : p.tokens_per_block;
        ulong blk_base = ulong(bid) * ulong(p.block_bytes) + ulong(p.layer) * layer_stride;
        for (uint sl = 0u; sl < sl_end; ++sl) {
            if ((tok_idx & 7u) == sg) {
                device const uchar* sp = slab_bytes + blk_base + ulong(sl) * ulong(p.slot_bytes);
                float part = 0.0f;
                for (uint r = lane; r < p.r_kv; r += 32u)
                    part += q_abs[r] * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r);
                for (uint d = lane; d < p.d_rope; d += 32u)
                    part += q_pe[d] * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d);
                float sc = simd_broadcast(kont_simd_reduce_sum_0ulp(part), 0) * inv_sq;
                float new_m = my_first ? sc : fmax(my_m, sc);
                float alpha = my_first ? 0.0f : exp(my_m - new_m);
                float beta  = exp(sc - new_m);
                my_l = my_l * alpha + beta;
                if (use_sram) {
                    for (uint r = lane; r < p.r_kv; r += 32u) {
                        my_sram[r] = my_sram[r] * alpha + beta * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r);
                    }
                } else {
                    for (uint r = lane; r < p.r_kv; r += 32u) {
                        my_spill[r] = my_spill[r] * alpha + beta * mla_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r);
                    }
                }
                my_m = new_m;
                my_first = false;
            }
            tok_idx++;
        }
    }

    if (lane == 0u) {
        s_m[sg] = my_first ? -3.402823466e+38f : my_m;
        s_l[sg] = my_l;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);

    /* Step D: Canonical ascending sg = 0..7 LogSumExp merge */
    float g_m = -3.402823466e+38f;
    bool  any_m = false;
    for (uint s = 0u; s < 8u; ++s) {
        if (s_l[s] > 0.0f) {
            g_m = any_m ? fmax(g_m, s_m[s]) : s_m[s];
            any_m = true;
        }
    }
    float w_sg[8];
    float g_l = 0.0f;
    for (uint s = 0u; s < 8u; ++s) {
        if (s_l[s] > 0.0f) {
            w_sg[s] = exp(s_m[s] - g_m);
            g_l += s_l[s] * w_sg[s];
        } else {
            w_sg[s] = 0.0f;
        }
    }
    float inv_gl = (g_l > 0.0f) ? (1.0f / g_l) : 0.0f;
    if (use_sram) {
        for (uint r = tid; r < p.r_kv; r += 256u) {
            float acc = 0.0f;
            for (uint s = 0u; s < 8u; ++s) {
                if (s_l[s] > 0.0f) acc += w_sg[s] * s_olat[s * p.r_kv + r];
            }
            o_lat[r] = acc * inv_gl;
        }
    } else {
        device float* hb_spill = sg_olat_spill + (hb_idx * 8ul) * ulong(p.r_kv);
        for (uint r = tid; r < p.r_kv; r += 256u) {
            float acc = 0.0f;
            for (uint s = 0u; s < 8u; ++s) {
                if (s_l[s] > 0.0f) acc += w_sg[s] * hb_spill[ulong(s) * ulong(p.r_kv) + r];
            }
            o_lat[r] = acc * inv_gl;
        }
    }
    threadgroup_barrier(mem_flags::mem_device);

    /* Step E: Simdgroup-parallel W_uv projection across all 9 weight dtypes
     *         (skipped when followed by batched 9-dtype AMX W_uv kernel). */
    if ((p.amx_proj_flags & 2u) == 0u) {
        device float* oh = out_buf + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.d_v);
        for (uint d = sg; d < p.d_v; d += 8u) {
            uint row = h * p.d_v + d;
            float part = 0.0f;
            for (uint r = lane; r < p.r_kv; r += 32u) {
                part += kont_read_wt_elem_8dt(W_uv, p.q4_off_uv, row, r, p.r_kv, p.dt_uv) * o_lat[r];
            }
            float val = kont_simd_reduce_sum_0ulp(part);
            if (lane == 0u) oh[d] = val;
        }
    }
}

/* =========================================================================
 * 4. Parallel Router Activation & Canonical Tie-Broken Top-K (Arbitrary E)
 * ========================================================================= */
kernel void kont_msl_moe_router_select_topk_0ulp(
    device float*             probs_buf [[buffer(0)]], /* In: AMX router logits; Out: probs */
    device const float*       W_bias    [[buffer(1)]],
    device uint*              top_idx   [[buffer(2)]],
    device float*             top_w     [[buffer(3)]],
    device float*             sel_buf   [[buffer(4)]],
    device uchar*             used_buf  [[buffer(5)]],
    constant MoeRouterParams& p         [[buffer(6)]],
    uint tgid [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint b = tgid;
    if (b >= p.B) return;
    device float* probs = probs_buf + ulong(b) * ulong(p.E);
    device float* sels  = sel_buf   + ulong(b) * ulong(p.E);
    device uchar* used  = used_buf  + ulong(b) * ulong(p.E);

    if (p.routing_kind == 1u) {
        for (uint e = lane; e < p.E; e += 32u) {
            float pr = 1.0f / (1.0f + exp(-probs[e]));
            probs[e] = pr;
            sels[e]  = pr + W_bias[e];
            used[e]  = 0u;
        }
    } else {
        float lmax = -3.402823466e+38f;
        for (uint e = lane; e < p.E; e += 32u) {
            lmax = fmax(lmax, probs[e]);
            used[e] = 0u;
        }
        for (uint off = 16u; off > 0u; off >>= 1u) lmax = fmax(lmax, simd_shuffle_down(lmax, off));
        float gmax = simd_broadcast(lmax, 0);
        float lsum = 0.0f;
        for (uint e = lane; e < p.E; e += 32u) {
            float ex = exp(probs[e] - gmax);
            probs[e] = ex;
            lsum += ex;
        }
        float inv_r = 1.0f / simd_broadcast(kont_simd_reduce_sum_0ulp(lsum), 0);
        for (uint e = lane; e < p.E; e += 32u) {
            float pr = probs[e] * inv_r;
            probs[e] = pr;
            sels[e]  = pr;
        }
    }
    simdgroup_barrier(mem_flags::mem_device);

    float top_sum = 0.0f;
    for (uint k = 0u; k < p.K; ++k) {
        bool  l_found  = false;
        float l_best_s = -3.402823466e+38f;
        uint  l_best_e = 0xFFFFFFFFu;
        for (uint e = lane; e < p.E; e += 32u) {
            if (used[e]) continue;
            float sc = sels[e];
            if (!l_found || sc > l_best_s || (sc == l_best_s && e < l_best_e)) {
                l_best_s = sc; l_best_e = e; l_found = true;
            }
        }
        for (uint off = 16u; off > 0u; off >>= 1u) {
            float o_s = simd_shuffle_down(l_best_s, off);
            uint  o_e = simd_shuffle_down(l_best_e, off);
            uint  o_f = simd_shuffle_down(uint(l_found), off);
            if (o_f != 0u && (!l_found || o_s > l_best_s || (o_s == l_best_s && o_e < l_best_e))) {
                l_best_s = o_s; l_best_e = o_e; l_found = true;
            }
        }
        uint best_e = simd_broadcast(l_best_e, 0);
        if (lane == 0u) {
            used[best_e] = 1u;
            float w = probs[best_e];
            top_idx[ulong(b) * ulong(p.K) + k] = best_e;
            top_w[ulong(b) * ulong(p.K) + k]   = w;
            top_sum += w;
        }
        simdgroup_barrier(mem_flags::mem_device);
    }
    if (lane == 0u && p.norm_topk && top_sum > 0.0f) {
        float inv_t = 1.0f / top_sum;
        for (uint k = 0u; k < p.K; ++k) top_w[ulong(b) * ulong(p.K) + k] *= inv_t;
    }
}

/* =========================================================================
 * 5. Zero-Sync GPU Expert Grouping Plan & Native Metal Indirect Dispatch Args
 *    (Lean Theorem 104: 0 tiles for inactive experts, n_tiles <= B * K)
 * ========================================================================= */
kernel void kont_msl_moe_build_group_plan(
    device const uint*        top_idx    [[buffer(0)]],
    device uint*              counts     [[buffer(1)]],
    device uint*              cursors    [[buffer(2)]],
    device uint*              sorted_b   [[buffer(3)]],
    device uint*              sorted_k   [[buffer(4)]],
    device MoETileDesc*       tile_descs [[buffer(5)]],
    device MoeIndirectArgs*   ind_args   [[buffer(6)]],
    constant MoeRouterParams& p          [[buffer(7)]],
    uint tid [[thread_index_in_threadgroup]])
{
    for (uint e = tid; e < p.E; e += 256u) counts[e] = 0u;
    threadgroup_barrier(mem_flags::mem_device);

    if (tid == 0u) {
        uint total_slots = p.B * p.K;
        for (uint s = 0u; s < total_slots; ++s) {
            counts[top_idx[s]]++;
        }
        uint offset  = 0u;
        uint n_tiles = 0u;
        for (uint e = 0u; e < p.E; ++e) {
            uint c = counts[e];
            cursors[e] = offset;
            if (c > 0u) {
                uint nt = (c + 7u) >> 3u;
                for (uint t = 0u; t < nt; ++t) {
                    tile_descs[n_tiles].expert_id  = e;
                    tile_descs[n_tiles].slot_start = offset + t * 8u;
                    tile_descs[n_tiles].m_tile     = min(8u, c - t * 8u);
                    tile_descs[n_tiles]._pad       = 0u;
                    n_tiles++;
                }
            }
            offset += c;
        }
        for (uint s = 0u; s < total_slots; ++s) {
            uint e   = top_idx[s];
            uint dst = cursors[e]++;
            sorted_b[dst] = s / p.K;
            sorted_k[dst] = s % p.K;
        }
        ind_args[0].tg_x = (p.F_exp + 15u) >> 4u;
        ind_args[0].tg_y = n_tiles;
        ind_args[0].tg_z = 1u;
        ind_args[0]._pad = 0u;

        ind_args[1].tg_x = (p.H + 15u) >> 4u;
        ind_args[1].tg_y = n_tiles;
        ind_args[1].tg_z = 1u;
        ind_args[1]._pad = 0u;

        /* ADR-0035: parallel-load zero-spill 1sg_8x8 fused Gate+Up+SwiGLU indirect grid */
        ind_args[2].tg_x = (p.F_exp + 7u) >> 3u;
        ind_args[2].tg_y = n_tiles;
        ind_args[2].tg_z = 1u;
        ind_args[2]._pad = 0u;

        /* 4-simdgroup 8x64 indirect grid dimensions (N_per_exp tiled by 64). */
        ind_args[3].tg_x = (p.F_exp + 63u) >> 6u;
        ind_args[3].tg_y = n_tiles;
        ind_args[3].tg_z = 1u;
        ind_args[3]._pad = 0u;

        ind_args[4].tg_x = (p.H + 63u) >> 6u;
        ind_args[4].tg_y = n_tiles;
        ind_args[4].tg_z = 1u;
        ind_args[4]._pad = 0u;
    }
}

/* =========================================================================
 * 6. ONE C++14 Grouped AMX 1sg_8x16 Template for ALL 8 Weight Dtypes
 *    - 3,456 B TG SRAM, 0 threadgroup_barriers, up to 8x expert weight reuse
 *    - Identical step-8 simdgroup_float8x8 tree at B=1 and B=64 -> 0-ULP!
 * ========================================================================= */
template <typename Loader>
inline void kont_msl_moe_grouped_amx_8x16_body(
    device const float*           A          ,
    device const uchar*           W          ,
    device float*                 C          ,
    device const uint*            sorted_b   ,
    device const uint*            sorted_k   ,
    device const MoETileDesc*     tile_descs ,
    constant MoeGroupedGemmParams& p         ,
    uint2 tgid, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sW)[16][36])
{
    MoETileDesc td = tile_descs[tgid.y];
    uint n0 = tgid.x * 16u;
    if (n0 >= p.N_per_exp || td.m_tile == 0u) return;

    uint nr = td.m_tile;
    uint exp_row0 = td.expert_id * p.N_per_exp;
    uint exp_row_lim = exp_row0 + p.N_per_exp;
    for (uint r = nr; r < 8u; ++r) sA[r][lane] = 0.0f;

    uint src_rows[8];
    for (uint r = 0u; r < nr; ++r) {
        uint s = td.slot_start + r;
        src_rows[r] = (p.mode == 0u) ? sorted_b[s] : s;
    }

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint rw = lane >> 1u;
    uint hw = lane & 1u;
    uint ng = exp_row0 + n0 + rw;

    for (uint k_base = 0u; k_base < p.K_in; k_base += 32u) {
        bool vk = (k_base + lane < p.K_in);
        for (uint r = 0u; r < nr; ++r) {
            sA[r][lane] = vk ? A[ulong(src_rows[r]) * ulong(p.K_in) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W, p.q4_qs_off, ng, exp_row_lim, k_base, p.K_in, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = lane; idx < nr * 16u; idx += 32u) {
        uint r = idx >> 4u;
        uint c = idx & 15u;
        if (n0 + c < p.N_per_exp) {
            uint s = td.slot_start + r;
            ulong dst_row = (p.mode == 0u)
                ? ulong(s)
                : (ulong(sorted_b[s]) * ulong(p.K_topk) + ulong(sorted_k[s]));
            C[dst_row * ulong(p.N_per_exp) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

#define KONT_DEFINE_MOE_GROUPED_KERNEL(NAME, LOADER) \
kernel void kont_msl_moe_grouped_amx_8x16_##NAME( \
    device const float*           A          [[buffer(0)]], \
    device const uchar*           W          [[buffer(1)]], \
    device float*                 C          [[buffer(2)]], \
    device const uint*            sorted_b   [[buffer(3)]], \
    device const uint*            sorted_k   [[buffer(4)]], \
    device const MoETileDesc*     tile_descs [[buffer(5)]], \
    constant MoeGroupedGemmParams& p         [[buffer(6)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sW[16][36]; \
    kont_msl_moe_grouped_amx_8x16_body<LOADER>(A, W, C, sorted_b, sorted_k, tile_descs, p, tgid, lane, sA, sW); \
}

KONT_DEFINE_MOE_GROUPED_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MOE_GROUPED_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MOE_GROUPED_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MOE_GROUPED_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MOE_GROUPED_KERNEL

/* =========================================================================
 * 7. Canonical Ascending Rank-Order Reduction + Shared Expert Residual (0-ULP)
 *    Lean Theorem 105: sums k = 0..K-1 from isolated moe_out_bk -> B=1 == B=64
 * ========================================================================= */
kernel void kont_msl_moe_canonical_reduce_0ulp(
    device const float*       moe_out_bk [[buffer(0)]],
    device const float*       top_w      [[buffer(1)]],
    device const float*       sh_out     [[buffer(2)]],
    device float*             X_inout    [[buffer(3)]],
    constant MoeRouterParams& p          [[buffer(4)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint h = gid.x;
    uint b = gid.y;
    if (h >= p.H || b >= p.B) return;
    float y = 0.0f;
    for (uint k = 0u; k < p.K; ++k) {
        ulong bk = ulong(b) * ulong(p.K) + ulong(k);
        y += top_w[bk] * moe_out_bk[bk * ulong(p.H) + ulong(h)];
    }
    if (p.F_sh > 0u) {
        y += sh_out[ulong(b) * ulong(p.H) + ulong(h)];
    }
    X_inout[ulong(b) * ulong(p.H) + ulong(h)] += y;
}

)";

#endif /* KONT_METAL_SHADERS_MLA_MOE_H */
