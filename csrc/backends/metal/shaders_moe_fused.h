/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Fused 0-ULP Sparse MoE Shaders (ADR-0035 + Runtime MoE Fusion):
 *   1. `kont_msl_moe_grouped_fused_swiglu_8x8_<dt>` (all 9 production weight dtypes):
 *      Zero-spill branchless lockstep parallel-load GPU-indirect grouped AMX
 *      Gate + Up + SwiGLU. Lanes 0..15 load `W_gate` into `sWg[8][36]` WHILE
 *      lanes 16..31 simultaneously load `W_up` into `sWu[8][36]` (`3,456 B` TG
 *      SRAM — zero extra shared memory, only 2 accumulators `acc_g`/`acc_u`,
 *      zero warp divergence, 2 barriers/K-tile, literal `memcmp == 0` 0-ULP).
 *   2. `kont_msl_moe_canonical_reduce_rmsnorm_0ulp`:
 *      Cross-layer fused canonical rank-order MoE residual reduction + next-layer
 *      RMSNorm matching `kont_msl_rmsnorm_0ulp`'s 256-thread fixed binary tree.
 */

#ifndef KONT_METAL_SHADERS_MOE_FUSED_H
#define KONT_METAL_SHADERS_MOE_FUSED_H

static NSString *const kKontinuumMslMoeFusedPart = @R"(

struct MoeGroupedFusedSwigluParams {
    ulong q4_qs_off_gate;
    ulong q4_qs_off_up;
    uint  N_per_exp;
    uint  K_in;
    uint  N_tot;
    uint  K_topk;
    uint  _pad0;
    uint  _pad1;
};

template <typename Loader>
inline void kont_msl_moe_grouped_fused_swiglu_8x8_body(
    device const float*                   A          ,
    device const uchar*                   W_gate     ,
    device const uchar*                   W_up       ,
    device float*                         C_hb       ,
    device const uint*                    sorted_b   ,
    device const MoETileDesc*             tile_descs ,
    constant MoeGroupedFusedSwigluParams& p          ,
    uint2 tgid, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sWg)[8][36],
    threadgroup float (&sWu)[8][36])
{
    MoETileDesc td = tile_descs[tgid.y];
    uint n0 = tgid.x * 8u;
    if (n0 >= p.N_per_exp || td.m_tile == 0u) return;

    uint nr          = td.m_tile;
    uint exp_row0    = td.expert_id * p.N_per_exp;
    uint exp_row_lim = exp_row0 + p.N_per_exp;
    for (uint r = nr; r < 8u; ++r) sA[r][lane] = 0.0f;

    uint src_rows[8];
    for (uint r = 0u; r < nr; ++r) {
        src_rows[r] = sorted_b[td.slot_start + r];
    }

    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    bool is_up = (lane >= 16u);
    uint t16   = lane & 15u;
    uint rw    = t16 >> 1u;
    uint hw    = t16 & 1u;
    uint ng    = exp_row0 + n0 + rw;
    device const uchar* W_sel   = is_up ? W_up : W_gate;
    ulong               off_sel = is_up ? p.q4_qs_off_up : p.q4_qs_off_gate;
    threadgroup float*  dst_sel = is_up ? &sWu[rw][hw << 4u] : &sWg[rw][hw << 4u];

    for (uint k_base = 0u; k_base < p.K_in; k_base += 32u) {
        bool vk = (k_base + lane < p.K_in);
        for (uint r = 0u; r < nr; ++r) {
            sA[r][lane] = vk ? A[ulong(src_rows[r]) * ulong(p.K_in) + ulong(k_base + lane)] : 0.0f;
        }
        /* Branchless lockstep parallel Gate (lanes 0..15) + Up (lanes 16..31) load -> 1 barrier! */
        Loader::load_16(W_sel, off_sel, ng, exp_row_lim, k_base, p.K_in, hw, dst_sel);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, wg_m, wu_m;
            simdgroup_load(a_m,  &sA[0][ks],  36);
            simdgroup_load(wg_m, &sWg[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(wu_m, &sWu[0][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_g, a_m, wg_m, acc_g);
            simdgroup_multiply_accumulate(acc_u, a_m, wu_m, acc_u);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sWg[0][0];
    threadgroup float* sUp   = &sWu[0][0];
    simdgroup_store(acc_g, sGate, 8);
    simdgroup_store(acc_u, sUp,   8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = lane; idx < nr * 8u; idx += 32u) {
        uint r = idx >> 3u;
        uint c = idx & 7u;
        if (n0 + c < p.N_per_exp) {
            uint s = td.slot_start + r;
            float g = sGate[idx];
            float u = sUp  [idx];
            C_hb[ulong(s) * ulong(p.N_per_exp) + ulong(n0 + c)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

#define KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(NAME, LOADER) \
kernel void kont_msl_moe_grouped_fused_swiglu_8x8_##NAME( \
    device const float*                   A          [[buffer(0)]], \
    device const uchar*                   W_gate     [[buffer(1)]], \
    device const uchar*                   W_up       [[buffer(2)]], \
    device float*                         C_hb       [[buffer(3)]], \
    device const uint*                    sorted_b   [[buffer(4)]], \
    device const MoETileDesc*             tile_descs [[buffer(5)]], \
    constant MoeGroupedFusedSwigluParams& p          [[buffer(6)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sWg[8][36]; \
    threadgroup float sWu[8][36]; \
    kont_msl_moe_grouped_fused_swiglu_8x8_body<LOADER>(A, W_gate, W_up, C_hb, sorted_b, tile_descs, p, tgid, lane, sA, sWg, sWu); \
}

KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MOE_GROUPED_FUSED_KERNEL

/* =========================================================================
 * 4-Simdgroup (128-thread, 8x64) Grouped AMX Sparse MoE Templates
 * (`Kontinuum.Runtime.PortableStateMoeParallel`):
 *   - 4 simdgroups cooperatively load shared `sA[8][36]` (1,152 B) once per
 *     32-element K-tile, cutting activation reads and TG launches by 4x.
 *   - Per-simdgroup `sW[4][16][36]` (9,216 B) -> 10,368 B <= 32,768 B TG SRAM.
 *   - Exact step-8 `simdgroup_float8x8` K-loop preserves literal `memcmp == 0`
 *     identity against `8x16` across all 9 weight dtypes and partial-N tails.
 * ========================================================================= */
template <typename Loader>
inline void kont_msl_moe_grouped_gate_up_swiglu_amx_8x64_body(
    device const float*                A          ,
    device const uchar*                W_gate     ,
    device const uchar*                W_up       ,
    device float*                      C_hb       ,
    device const uint*                 sorted_b   ,
    device const MoETileDesc*          tile_descs ,
    constant MoeGroupedFusedSwigluParams&  p          ,
    uint2 tgid, uint sg, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sW)[4][16][36])
{
    MoETileDesc td = tile_descs[tgid.y];
    uint n_tg0 = tgid.x * 64u;
    if (n_tg0 >= p.N_per_exp || td.m_tile == 0u) return;

    uint nr = td.m_tile;
    uint n0 = n_tg0 + sg * 16u;
    uint exp_row0 = td.expert_id * p.N_per_exp;
    uint exp_row_lim = exp_row0 + p.N_per_exp;
    for (uint r = nr + sg; r < 8u; r += 4u) sA[r][lane] = 0.0f;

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
        for (uint r = sg; r < nr; r += 4u) {
            sA[r][lane] = vk ? A[ulong(src_rows[r]) * ulong(p.K_in) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W_gate, p.q4_qs_off_gate, ng, exp_row_lim, k_base, p.K_in, hw, &sW[sg][rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[sg][0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[sg][8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g0, a_m, w0, g0);
            simdgroup_multiply_accumulate(g1, a_m, w1, g1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
        Loader::load_16(W_up, p.q4_qs_off_up, ng, exp_row_lim, k_base, p.K_in, hw, &sW[sg][rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[sg][0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[sg][8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u0, a_m, w0, u0);
            simdgroup_multiply_accumulate(u1, a_m, w1, u1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOutG = &sW[sg][0][0];
    threadgroup float* sOutU = &sW[sg][4][0];
    simdgroup_store(g0, sOutG + 0u, 16);
    simdgroup_store(g1, sOutG + 8u, 16);
    simdgroup_store(u0, sOutU + 0u, 16);
    simdgroup_store(u1, sOutU + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    if (n0 < p.N_per_exp) {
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
}

#define KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(NAME, LOADER) \
kernel void kont_msl_moe_grouped_gate_up_swiglu_amx_8x64_##NAME( \
    device const float*                A          [[buffer(0)]], \
    device const uchar*                W_gate     [[buffer(1)]], \
    device const uchar*                W_up       [[buffer(2)]], \
    device float*                      C_hb       [[buffer(3)]], \
    device const uint*                 sorted_b   [[buffer(4)]], \
    device const MoETileDesc*          tile_descs [[buffer(5)]], \
    constant MoeGroupedFusedSwigluParams&  p          [[buffer(6)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  sg   [[simdgroup_index_in_threadgroup]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sW[4][16][36]; \
    kont_msl_moe_grouped_gate_up_swiglu_amx_8x64_body<LOADER>( \
        A, W_gate, W_up, C_hb, sorted_b, tile_descs, p, tgid, sg, lane, sA, sW); \
}

KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MOE_GROUPED_FUSED_GU_4SG_KERNEL

template <typename Loader>
inline void kont_msl_moe_grouped_amx_8x64_body(
    device const float*           A          ,
    device const uchar*           W          ,
    device float*                 C          ,
    device const uint*            sorted_b   ,
    device const uint*            sorted_k   ,
    device const MoETileDesc*     tile_descs ,
    constant MoeGroupedGemmParams& p         ,
    uint2 tgid, uint sg, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sW)[4][16][36])
{
    MoETileDesc td = tile_descs[tgid.y];
    uint n_tg0 = tgid.x * 64u;
    if (n_tg0 >= p.N_per_exp || td.m_tile == 0u) return;

    uint nr = td.m_tile;
    uint n0 = n_tg0 + sg * 16u;
    uint exp_row0 = td.expert_id * p.N_per_exp;
    uint exp_row_lim = exp_row0 + p.N_per_exp;
    for (uint r = nr + sg; r < 8u; r += 4u) sA[r][lane] = 0.0f;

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
        for (uint r = sg; r < nr; r += 4u) {
            sA[r][lane] = vk ? A[ulong(src_rows[r]) * ulong(p.K_in) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W, p.q4_qs_off, ng, exp_row_lim, k_base, p.K_in, hw, &sW[sg][rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[sg][0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[sg][8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[sg][0][0];
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    if (n0 < p.N_per_exp) {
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
}

#define KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(NAME, LOADER) \
kernel void kont_msl_moe_grouped_amx_8x64_##NAME( \
    device const float*           A          [[buffer(0)]], \
    device const uchar*           W          [[buffer(1)]], \
    device float*                 C          [[buffer(2)]], \
    device const uint*            sorted_b   [[buffer(3)]], \
    device const uint*            sorted_k   [[buffer(4)]], \
    device const MoETileDesc*     tile_descs [[buffer(5)]], \
    constant MoeGroupedGemmParams& p         [[buffer(6)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  sg   [[simdgroup_index_in_threadgroup]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sW[4][16][36]; \
    kont_msl_moe_grouped_amx_8x64_body<LOADER>( \
        A, W, C, sorted_b, sorted_k, tile_descs, p, tgid, sg, lane, sA, sW); \
}

KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MOE_GROUPED_4SG_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MOE_GROUPED_4SG_KERNEL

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
