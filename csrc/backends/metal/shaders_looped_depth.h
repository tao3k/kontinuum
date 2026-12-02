/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Compute Shaders for Looped Recurrent Latent Depth
 * (`Looped-Qwen3.8-27B`) and Blockwise Signed FWHT Hadamard Rotation:
 *   - `kont_msl_looped_copy_f32`:             zero-sync GPU hidden-state snapshot
 *   - `kont_msl_looped_matvec_f32_0ulp`:      exact sequential F32 GEMM/GEMV (+ optional accumulate)
 *   - `kont_msl_looped_ws_prep_0ulp`:         WorkspaceEntry dual RMSNorm + ratio scale + [ns, na] concat
 *   - `kont_msl_looped_ws_combine_0ulp`:      WorkspaceEntry gated interpolation + low-rank delta
 *   - `kont_msl_looped_mixer_prep_0ulp`:      CrossPassMixer RMSNorm(m_prev)
 *   - `kont_msl_looped_mixer_combine_0ulp`:   CrossPassMixer x * (1 + dk) + g_eff * delta
 *   - `kont_msl_looped_cd_hidden_0ulp`:       LoopCD-Hidden contrastive exit + ratio-preserving RMS match
 *   - `kont_msl_looped_fwht_f32_0ulp`:        exact orthogonal blockwise signed FWHT (fwd / inv)
 *
 * Compiled with `fastMathEnabled = NO` so every reduction order matches the
 * portable C11 CPU engine and pure Scheme Reference Oracles cleanly.
 */

#ifndef KONT_METAL_SHADERS_LOOPED_DEPTH_H
#define KONT_METAL_SHADERS_LOOPED_DEPTH_H

#import <Foundation/Foundation.h>

static NSString *const kKontinuumMslLoopedDepthPart = @R"MSL(

struct LoopMatvecParams {
    uint B;
    uint N;
    uint K;
    uint add_mode; /* 0: overwrite dst, 1: dst += A @ W^T */
};

struct LoopWsParams {
    uint B;
    uint H;
    uint has_delta;
    uint _pad;
};

struct LoopCdParams {
    uint  B;
    uint  H;
    float omega;
    uint  rms_match;
};

struct LoopFwhtParams {
    uint B;
    uint width;
    uint block;
    uint inverse;
};

kernel void kont_msl_looped_copy_f32(
    device const float* src   [[buffer(0)]],
    device float*       dst   [[buffer(1)]],
    constant uint&      count [[buffer(2)]],
    uint                gid   [[thread_position_in_grid]])
{
    if (gid < count) dst[gid] = src[gid];
}

/* Exact sequential inner-product order matching CPU `lp_matvec_f32` (0-ULP). */
kernel void kont_msl_looped_matvec_f32_0ulp(
    device const float*        A   [[buffer(0)]],
    device const float*        W   [[buffer(1)]],
    device float*              C   [[buffer(2)]],
    constant LoopMatvecParams& p   [[buffer(3)]],
    uint2                      gid [[thread_position_in_grid]])
{
    uint n = gid.x;
    uint b = gid.y;
    if (n >= p.N || b >= p.B) return;
    device const float* arow = A + (ulong)b * (ulong)p.K;
    device const float* wrow = W + (ulong)n * (ulong)p.K;
    float acc = 0.0f;
    for (uint k = 0u; k < p.K; ++k) {
        acc += arow[k] * wrow[k];
    }
    ulong idx = (ulong)b * (ulong)p.N + (ulong)n;
    if (p.add_mode != 0u) {
        C[idx] += acc;
    } else {
        C[idx] = acc;
    }
}

/* WorkspaceEntry prep: 1 TG per batch row `b`. Computes exact sequential
 * `ns = rms_norm(s_prev, norm_s, 1e-5)`, `na = rms_norm(anchor, norm_a, 1e-5)`,
 * stores `[ns, na]` into `cat[b, 0..2H-1]`, and writes `scale[b] = rms(anchor)/rms(ns)`. */
kernel void kont_msl_looped_ws_prep_0ulp(
    device const float*    anchor  [[buffer(0)]],
    device const float*    s_prev  [[buffer(1)]],
    device const float*    norm_s  [[buffer(2)]],
    device const float*    norm_a  [[buffer(3)]],
    device float*          cat_2h  [[buffer(4)]],
    device float*          scales  [[buffer(5)]],
    constant LoopWsParams& p       [[buffer(6)]],
    uint                   b       [[threadgroup_position_in_grid]],
    uint                   tid     [[thread_position_in_threadgroup]],
    uint                   tg_size [[threads_per_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sh_inv[2];

    device const float* ab = anchor + (ulong)b * (ulong)p.H;
    device const float* sb = s_prev + (ulong)b * (ulong)p.H;
    device float*       ns = cat_2h + (ulong)b * (ulong)(2u * p.H);
    device float*       na = ns + p.H;

    if (tid == 0u) {
        float ss_s = 0.0f;
        float ss_a = 0.0f;
        for (uint i = 0u; i < p.H; ++i) {
            ss_s += sb[i] * sb[i];
            ss_a += ab[i] * ab[i];
        }
        sh_inv[0] = 1.0f / sqrt(ss_s / (float)p.H + 1e-5f);
        sh_inv[1] = 1.0f / sqrt(ss_a / (float)p.H + 1e-5f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    float inv_s = sh_inv[0];
    float inv_a = sh_inv[1];
    for (uint i = tid; i < p.H; i += tg_size) {
        ns[i] = (sb[i] * inv_s) * norm_s[i];
        na[i] = (ab[i] * inv_a) * norm_a[i];
    }
    threadgroup_barrier(mem_flags::mem_device);

    if (tid == 0u) {
        float ss_ns = 0.0f;
        float ss_ab = 0.0f;
        for (uint i = 0u; i < p.H; ++i) {
            ss_ns += ns[i] * ns[i];
            ss_ab += ab[i] * ab[i];
        }
        float ref_rms = sqrt(ss_ab / (float)p.H + 1e-6f);
        float src_rms = sqrt(ss_ns / (float)p.H + 1e-6f);
        scales[b] = ref_rms / src_rms;
    }
}

kernel void kont_msl_looped_ws_combine_0ulp(
    device const float*    anchor  [[buffer(0)]],
    device const float*    cat_2h  [[buffer(1)]],
    device const float*    scales  [[buffer(2)]],
    device const float*    delta   [[buffer(3)]],
    device const float*    gs_eff  [[buffer(4)]],
    device const float*    gm_eff  [[buffer(5)]],
    device float*          out_x   [[buffer(6)]],
    constant LoopWsParams& p       [[buffer(7)]],
    uint2                  gid     [[thread_position_in_grid]])
{
    uint i = gid.x;
    uint b = gid.y;
    if (i >= p.H || b >= p.B) return;
    ulong idx = (ulong)b * (ulong)p.H + (ulong)i;
    float a   = anchor[idx];
    float ns  = cat_2h[(ulong)b * (ulong)(2u * p.H) + (ulong)i];
    float sh  = ns * scales[b];
    float d   = (p.has_delta != 0u) ? (gm_eff[i] * delta[idx]) : 0.0f;
    out_x[idx] = a + gs_eff[i] * (sh - a) + d;
}

kernel void kont_msl_looped_mixer_prep_0ulp(
    device const float*    m_prev  [[buffer(0)]],
    device const float*    norm_w  [[buffer(1)]],
    device float*          u_out   [[buffer(2)]],
    constant LoopWsParams& p       [[buffer(3)]],
    uint                   b       [[threadgroup_position_in_grid]],
    uint                   tid     [[thread_position_in_threadgroup]],
    uint                   tg_size [[threads_per_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sh_inv[1];
    device const float* mb = m_prev + (ulong)b * (ulong)p.H;
    device float*       ub = u_out  + (ulong)b * (ulong)p.H;
    if (tid == 0u) {
        float ssq = 0.0f;
        for (uint i = 0u; i < p.H; ++i) ssq += mb[i] * mb[i];
        sh_inv[0] = 1.0f / sqrt(ssq / (float)p.H + 1e-5f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float inv = sh_inv[0];
    for (uint i = tid; i < p.H; i += tg_size) {
        ub[i] = (mb[i] * inv) * norm_w[i];
    }
}

kernel void kont_msl_looped_mixer_combine_0ulp(
    device float*          x_inout     [[buffer(0)]],
    device const float*    delta       [[buffer(1)]],
    device const float*    one_plus_dk [[buffer(2)]],
    device const float*    g_eff       [[buffer(3)]],
    constant LoopWsParams& p           [[buffer(4)]],
    uint2                  gid         [[thread_position_in_grid]])
{
    uint i = gid.x;
    uint b = gid.y;
    if (i >= p.H || b >= p.B) return;
    ulong idx = (ulong)b * (ulong)p.H + (ulong)i;
    float d   = (p.has_delta != 0u) ? (g_eff[i] * delta[idx]) : 0.0f;
    x_inout[idx] = x_inout[idx] * one_plus_dk[i] + d;
}

kernel void kont_msl_looped_cd_hidden_0ulp(
    device const float*    s_final [[buffer(0)]],
    device const float*    s_ref   [[buffer(1)]],
    device float*          out_x   [[buffer(2)]],
    constant LoopCdParams& p       [[buffer(3)]],
    uint                   b       [[threadgroup_position_in_grid]],
    uint                   tid     [[thread_position_in_threadgroup]],
    uint                   tg_size [[threads_per_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sh_sc[1];
    device const float* sf = s_final + (ulong)b * (ulong)p.H;
    device const float* sr = s_ref   + (ulong)b * (ulong)p.H;
    device float*       ob = out_x   + (ulong)b * (ulong)p.H;
    for (uint i = tid; i < p.H; i += tg_size) {
        ob[i] = sf[i] + p.omega * (sf[i] - sr[i]);
    }
    if (p.rms_match == 0u) return;
    threadgroup_barrier(mem_flags::mem_device);
    if (tid == 0u) {
        float ss_sf = 0.0f;
        float ss_ob = 0.0f;
        for (uint i = 0u; i < p.H; ++i) {
            ss_sf += sf[i] * sf[i];
            ss_ob += ob[i] * ob[i];
        }
        sh_sc[0] = sqrt(ss_sf / (float)p.H + 1e-6f) / sqrt(ss_ob / (float)p.H + 1e-6f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float sc = sh_sc[0];
    for (uint i = tid; i < p.H; i += tg_size) {
        ob[i] *= sc;
    }
}

/* Exact blockwise signed FWHT (`block` power of 2, <= 256). 1 TG per (block_idx, row b). */
kernel void kont_msl_looped_fwht_f32_0ulp(
    device const float*      src    [[buffer(0)]],
    device const float*      signs  [[buffer(1)]],
    device float*            dst    [[buffer(2)]],
    constant LoopFwhtParams& p      [[buffer(3)]],
    uint2                    tgp    [[threadgroup_position_in_grid]],
    uint2                    tid2   [[thread_position_in_threadgroup]])
{
    uint blk_idx = tgp.x;
    uint b       = tgp.y;
    uint tid     = tid2.x;
    uint n_blks  = p.width / p.block;
    if (blk_idx >= n_blks || b >= p.B) return;

    threadgroup float buf[256];
    uint base_col = blk_idx * p.block;
    ulong row_off = (ulong)b * (ulong)p.width + (ulong)base_col;

    if (tid < p.block) {
        float v = src[row_off + tid];
        if (p.inverse == 0u) v *= signs[base_col + tid];
        buf[tid] = v;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint h = 1u; h < p.block; h <<= 1u) {
        if (tid < (p.block >> 1u)) {
            uint group = tid / h;
            uint pos   = tid % h;
            uint i0    = group * (h << 1u) + pos;
            uint i1    = i0 + h;
            float u = buf[i0];
            float v = buf[i1];
            buf[i0] = u + v;
            buf[i1] = u - v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid < p.block) {
        float inv_sqrt = 1.0f / sqrt((float)p.block);
        float v = buf[tid] * inv_sqrt;
        if (p.inverse != 0u) v *= signs[base_col + tid];
        dst[row_off + tid] = v;
    }
}

)MSL";

#endif /* KONT_METAL_SHADERS_LOOPED_DEPTH_H */
