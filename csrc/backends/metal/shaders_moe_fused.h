/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Fused 0-ULP Sparse MoE Shaders:
 *   1. `kont_msl_moe_grouped_gate_up_swiglu_amx_8x16_<dt>` (all 9 weight dtypes):
 *      Single-pass GPU-indirect grouped AMX Gate + Up + SwiGLU sharing `sA[8][36]`
 *      once per K-tile and reusing `sW[16][36]` sequentially (`3,456 B` TG SRAM —
 *      zero extra shared memory). Eliminates the second indirect GEMM dispatch,
 *      the separate `pso_swiglu` pass, 50% of `buf_XB` gather loads, and 100% of
 *      `buf_moe_hb_up` DRAM writes/reads while preserving bit-exact `memcmp == 0`
 *      identity with unfused `moe_grouped(gate) + moe_grouped(up) + pso_swiglu`.
 *   2. `kont_msl_moe_canonical_reduce_rmsnorm_0ulp`:
 *      Cross-layer fused canonical rank-order MoE residual reduction + next-layer
 *      RMSNorm matching `kont_msl_rmsnorm_0ulp`'s 256-thread fixed binary tree.
 */

#ifndef KONT_METAL_SHADERS_MOE_FUSED_H
#define KONT_METAL_SHADERS_MOE_FUSED_H

static NSString *const kKontinuumMslMoeFusedPart = @R"(
struct MoeGroupedFusedGuParams {
    ulong q4_qs_off_gate;
    ulong q4_qs_off_up;
    uint  N_per_exp;
    uint  K_in;
    uint  N_total;
    uint  K_topk;
    uint  _pad0;
    uint  _pad1;
};

template <typename Loader>
inline void kont_msl_moe_grouped_gate_up_swiglu_amx_8x16_body(
    device const float*                A          ,
    device const uchar*                W_gate     ,
    device const uchar*                W_up       ,
    device float*                      C_hb       ,
    device const uint*                 sorted_b   ,
    device const MoETileDesc*          tile_descs ,
    constant MoeGroupedFusedGuParams&  p          ,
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
        src_rows[r] = sorted_b[td.slot_start + r];
    }

    simdgroup_float8x8 g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint rw = lane >> 1u;
    uint hw = lane & 1u;
    uint ng = exp_row0 + n0 + rw;

    for (uint k_base = 0u; k_base < p.K_in; k_base += 32u) {
        bool vk = (k_base + lane < p.K_in);
        for (uint r = 0u; r < nr; ++r) {
            sA[r][lane] = vk ? A[ulong(src_rows[r]) * ulong(p.K_in) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W_gate, p.q4_qs_off_gate, ng, exp_row_lim, k_base, p.K_in, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g0, a_m, w0, g0);
            simdgroup_multiply_accumulate(g1, a_m, w1, g1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
        Loader::load_16(W_up, p.q4_qs_off_up, ng, exp_row_lim, k_base, p.K_in, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u0, a_m, w0, u0);
            simdgroup_multiply_accumulate(u1, a_m, w1, u1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    /* Epilogue reuses sW[16][36] (576 floats) for both Gate (128 floats) and Up (128 floats). */
    threadgroup float* sOutG = &sW[0][0];
    threadgroup float* sOutU = &sW[4][0];
    simdgroup_store(g0, sOutG + 0u, 16);
    simdgroup_store(g1, sOutG + 8u, 16);
    simdgroup_store(u0, sOutU + 0u, 16);
    simdgroup_store(u1, sOutU + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = lane; idx < nr * 16u; idx += 32u) {
        uint r = idx >> 4u;
        uint c = idx & 15u;
        if (n0 + c < p.N_per_exp) {
            float gv = sOutG[idx];
            float uv = sOutU[idx];
            ulong dst_row = ulong(td.slot_start + r);
            C_hb[dst_row * ulong(p.N_per_exp) + ulong(n0 + c)] = (gv / (1.0f + exp(-gv))) * uv;
        }
    }
}

#define KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(NAME, LOADER) \
kernel void kont_msl_moe_grouped_gate_up_swiglu_amx_8x16_##NAME( \
    device const float*                A          [[buffer(0)]], \
    device const uchar*                W_gate     [[buffer(1)]], \
    device const uchar*                W_up       [[buffer(2)]], \
    device float*                      C_hb       [[buffer(3)]], \
    device const uint*                 sorted_b   [[buffer(4)]], \
    device const MoETileDesc*          tile_descs [[buffer(5)]], \
    constant MoeGroupedFusedGuParams&  p          [[buffer(6)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sW[16][36]; \
    kont_msl_moe_grouped_gate_up_swiglu_amx_8x16_body<LOADER>( \
        A, W_gate, W_up, C_hb, sorted_b, tile_descs, p, tgid, lane, sA, sW); \
}

KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL(mxfp4,    KontMxfp4Loader)
#undef KONT_DEFINE_MOE_GROUPED_FUSED_GU_KERNEL

struct MoeReduceRmsParams {
    uint  B;
    uint  H;
    uint  K;
    uint  F_sh;
    float rms_eps;
};

kernel void kont_msl_moe_canonical_reduce_rmsnorm_0ulp(
    device const float*          moe_out_bk [[buffer(0)]],
    device const float*          top_w      [[buffer(1)]],
    device const float*          sh_out     [[buffer(2)]],
    device float*                X_inout    [[buffer(3)]],
    device const float*          rms_w      [[buffer(4)]],
    device float*                XB_out     [[buffer(5)]],
    constant MoeReduceRmsParams& p          [[buffer(6)]],
    uint b   [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    const ulong base = ulong(b) * ulong(p.H);
    const bool cache_regs = (p.H <= 4096u);
    float v_reg[16];
    float partial = 0.0f;
    uint reg_i = 0u;
    for (uint h = tid; h < p.H; h += 256u) {
        float y = 0.0f;
        for (uint k = 0u; k < p.K; ++k) {
            ulong bk = ulong(b) * ulong(p.K) + ulong(k);
            y += top_w[bk] * moe_out_bk[bk * ulong(p.H) + ulong(h)];
        }
        if (p.F_sh > 0u) {
            y += sh_out[base + ulong(h)];
        }
        float v = X_inout[base + ulong(h)] + y;
        X_inout[base + ulong(h)] = v;
        if (cache_regs) v_reg[reg_i++] = v;
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            sdata[tid] = sdata[tid] + sdata[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.rms_eps);
    reg_i = 0u;
    for (uint h = tid; h < p.H; h += 256u) {
        float v = cache_regs ? v_reg[reg_i++] : X_inout[base + ulong(h)];
        XB_out[base + ulong(h)] = v * inv_rms * rms_w[h];
    }
}
)";

#endif /* KONT_METAL_SHADERS_MOE_FUSED_H */
