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

/* Exact sequential inner-product order matching CPU `lp_matvec_f32` (used for small K < 256). */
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

/* Fixed-width 128-thread K-parallel coalesced 0-ULP matvec for tall-K low-rank
 * adapters (`lora_a`, `entry_a`, `mix_a`: N=16..128, K=5120..17408).
 * Reduction tree depends ONLY on static K -> literal memcmp == 0 across all B! */
kernel void kont_msl_looped_matvec_kpar_f32_0ulp(
    device const float*        A    [[buffer(0)]],
    device const float*        W    [[buffer(1)]],
    device float*              C    [[buffer(2)]],
    constant LoopMatvecParams& p    [[buffer(3)]],
    uint2                      tgid [[threadgroup_position_in_grid]],
    uint                       tid  [[thread_index_in_threadgroup]],
    uint                       sg   [[simdgroup_index_in_threadgroup]],
    uint                       lane [[thread_index_in_simdgroup]])
{
    uint n = tgid.x;
    uint b = tgid.y;
    if (n >= p.N || b >= p.B) return;
    device const float* arow = A + (ulong)b * (ulong)p.K;
    device const float* wrow = W + (ulong)n * (ulong)p.K;
    float acc = 0.0f;
    if ((p.K & 3u) == 0u) {
        uint k4 = p.K >> 2u;
        device const float4* a4 = (device const float4*)arow;
        device const float4* w4 = (device const float4*)wrow;
        for (uint k = tid; k < k4; k += 128u) {
            float4 pr = a4[k] * w4[k];
            acc = acc + ((pr.x + pr.y) + (pr.z + pr.w));
        }
    } else {
        for (uint k = tid; k < p.K; k += 128u) {
            acc = acc + arow[k] * wrow[k];
        }
    }
    acc = acc + simd_shuffle_xor(acc, 16u);
    acc = acc + simd_shuffle_xor(acc,  8u);
    acc = acc + simd_shuffle_xor(acc,  4u);
    acc = acc + simd_shuffle_xor(acc,  2u);
    acc = acc + simd_shuffle_xor(acc,  1u);
    threadgroup float sh[4];
    if (lane == 0u) sh[sg] = acc;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float total = (sh[0] + sh[1]) + (sh[2] + sh[3]);
        ulong idx = (ulong)b * (ulong)p.N + (ulong)n;
        if (p.add_mode != 0u) C[idx] += total;
        else                  C[idx]  = total;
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

/* Exact blockwise signed FWHT (`block` power of 2, <= 1024). 1 TG per (block_idx, row b).
 * Wave B4: register-resident SIMD-shuffle butterfly for h = 1..16 (zero barriers) +
 * division-free bitmask indexing for h >= 32 (bit-exact 0-ULP!). */
kernel void kont_msl_looped_fwht_f32_0ulp(
    device const float*      src    [[buffer(0)]],
    device const float*      signs  [[buffer(1)]],
    device float*            dst    [[buffer(2)]],
    constant LoopFwhtParams& p      [[buffer(3)]],
    uint2                    tgp    [[threadgroup_position_in_grid]],
    uint2                    tid2   [[thread_position_in_threadgroup]],
    uint2                    tgd2   [[threads_per_threadgroup]],
    uint                     lane   [[thread_index_in_simdgroup]])
{
    uint blk_idx = tgp.x;
    uint b       = tgp.y;
    uint tid     = tid2.x;
    uint tg_size = tgd2.x;
    uint n_blks  = p.width / p.block;
    if (blk_idx >= n_blks || b >= p.B) return;

    threadgroup float buf[1024];
    uint base_col = blk_idx * p.block;
    ulong row_off = (ulong)b * (ulong)p.width + (ulong)base_col;

    uint h_start = 1u;
    if (p.block >= 32u && (tg_size & 31u) == 0u) {
        /* 32-element SIMD butterfly in registers: exact identical add/sub order for h=1..16! */
        for (uint i = tid; i < p.block; i += tg_size) {
            float v = src[row_off + i];
            if (p.inverse == 0u) v *= signs[base_col + i];
            #pragma unroll
            for (uint s = 1u; s <= 16u; s <<= 1u) {
                float o = simd_shuffle_xor(v, s);
                v = ((lane & s) == 0u) ? (v + o) : (o - v);
            }
            buf[i] = v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        h_start = 32u;
    } else {
        for (uint i = tid; i < p.block; i += tg_size) {
            float v = src[row_off + i];
            if (p.inverse == 0u) v *= signs[base_col + i];
            buf[i] = v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    uint half_blk = p.block >> 1u;
    for (uint h = h_start; h < p.block; h <<= 1u) {
        uint mask = h - 1u;
        for (uint pair = tid; pair < half_blk; pair += tg_size) {
            uint pos = pair & mask;
            uint i0  = ((pair & ~mask) << 1u) | pos;
            uint i1  = i0 + h;
            float u = buf[i0];
            float v = buf[i1];
            buf[i0] = u + v;
            buf[i1] = u - v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_sqrt = 1.0f / sqrt((float)p.block);
    for (uint i = tid; i < p.block; i += tg_size) {
        float v = buf[i] * inv_sqrt;
        if (p.inverse != 0u) v *= signs[base_col + i];
        dst[row_off + i] = v;
    }
}

struct Qwen35SplitQgParams { uint B; uint n_heads; uint hd; uint _pad; };
struct Qwen35GdnPermParams { uint B; uint n_k; uint n_v; uint d_v; };
struct Qwen35RmsFwhtParams { uint B; uint H; float eps; uint block; };
struct Qwen35GdnPermFwhtParams { uint B; uint n_k; uint n_v; uint d_v; uint block; uint write_grouped; };

kernel void kont_msl_qwen35_split_qg(
    device const float*         q_full   [[buffer(0)]],
    device float*               q_out    [[buffer(1)]],
    device float*               gate_out [[buffer(2)]],
    constant Qwen35SplitQgParams& p      [[buffer(3)]],
    uint2                       gid      [[thread_position_in_grid]])
{
    uint d  = gid.x;
    uint bh = gid.y;
    if (d >= p.hd || bh >= p.B * p.n_heads) return;
    ulong s = (ulong)bh * (ulong)(2u * p.hd) + (ulong)d;
    ulong o = (ulong)bh * (ulong)p.hd + (ulong)d;
    q_out[o]    = q_full[s];
    gate_out[o] = q_full[s + (ulong)p.hd];
}

kernel void kont_msl_qwen35_apply_sigmoid_gate(
    device float*       x_inout [[buffer(0)]],
    device const float* gate    [[buffer(1)]],
    constant uint&      count   [[buffer(2)]],
    uint                gid     [[thread_position_in_grid]])
{
    if (gid < count) {
        x_inout[gid] = x_inout[gid] * (1.0f / (1.0f + exp(-gate[gid])));
    }
}

kernel void kont_msl_qwen35_gdn_v_perm(
    device const float*         src_tiled   [[buffer(0)]],
    device float*               dst_grouped [[buffer(1)]],
    constant Qwen35GdnPermParams& p         [[buffer(2)]],
    uint2                       gid         [[thread_position_in_grid]])
{
    uint d  = gid.x;
    uint bh = gid.y;
    if (d >= p.d_v || bh >= p.B * p.n_v) return;
    uint b     = bh / p.n_v;
    uint dst_h = bh % p.n_v;
    uint src_h = dst_h;
    if (p.n_k > 0u && p.n_k < p.n_v && (p.n_v % p.n_k) == 0u) {
        uint rep = p.n_v / p.n_k;
        uint k   = dst_h / rep;
        uint r   = dst_h % rep;
        src_h    = r * p.n_k + k;
    }
    ulong dv_tot = (ulong)p.n_v * (ulong)p.d_v;
    dst_grouped[(ulong)b * dv_tot + (ulong)dst_h * (ulong)p.d_v + (ulong)d] =
        src_tiled[(ulong)b * dv_tot + (ulong)src_h * (ulong)p.d_v + (ulong)d];
}

/* 0-ULP Fused RMSNorm + Blockwise Signed FWHT (writes both unrotated Y and rotated Y_rot in one pass).
 * Uses register-resident SIMD-shuffle butterfly for stages h=1..16 (4x fewer TG barriers, bit-exact 0-ULP!). */
static inline float kont_fwht_simd32_0ulp(float val, uint lane, uint blk) {
    #pragma unroll
    for (uint h = 1u; h <= 16u; h <<= 1u) {
        if (h < blk) {
            float partner = simd_shuffle_xor(val, h);
            val = ((lane & h) == 0u) ? (val + partner) : (partner - val);
        }
    }
    return val;
}

static inline void kont_qwen35_rmsnorm_fwht_finish(
    device const float* X,
    device const float* weight,
    device const float* signs,
    device float*       Y,
    device float*       Y_rot,
    ulong               base,
    uint                H,
    uint                blk,
    float               inv_rms,
    uint                tid,
    threadgroup float   (&fbuf)[1024])
{
    float inv_sqrt = 1.0f / sqrt(float(blk));
    uint half_blk = blk >> 1u;
    uint lane = tid & 31u;
    if (blk <= 256u) {
        uint n_par = 256u / blk;
        uint sub   = tid / blk;
        uint lt    = tid % blk;
        for (uint b0 = 0u; b0 < H; b0 += n_par * blk) {
            uint col0 = b0 + sub * blk;
            bool valid = (col0 < H);
            float val = 0.0f;
            if (valid) {
                uint col = col0 + lt;
                float y = X[base + col] * inv_rms * weight[col];
                Y[base + col] = y;
                val = y * signs[col];
            }
            if (blk >= 32u) {
                val = kont_fwht_simd32_0ulp(val, lane, blk);
                if (blk == 32u) {
                    if (valid) Y_rot[base + col0 + lt] = val * inv_sqrt;
                    continue;
                }
                if (valid) fbuf[sub * blk + lt] = val;
                threadgroup_barrier(mem_flags::mem_threadgroup);
                for (uint h = 32u; h < blk; h <<= 1u) {
                    if (valid && lt < half_blk) {
                        uint group = lt / h;
                        uint pos   = lt % h;
                        uint i0    = sub * blk + group * (h << 1u) + pos;
                        uint i1    = i0 + h;
                        float u = fbuf[i0];
                        float v = fbuf[i1];
                        fbuf[i0] = u + v;
                        fbuf[i1] = u - v;
                    }
                    threadgroup_barrier(mem_flags::mem_threadgroup);
                }
                if (valid) Y_rot[base + col0 + lt] = fbuf[sub * blk + lt] * inv_sqrt;
                threadgroup_barrier(mem_flags::mem_threadgroup);
            } else {
                if (valid) fbuf[sub * blk + lt] = val;
                threadgroup_barrier(mem_flags::mem_threadgroup);
                for (uint h = 1u; h < blk; h <<= 1u) {
                    if (valid && lt < half_blk) {
                        uint group = lt / h;
                        uint pos   = lt % h;
                        uint i0    = sub * blk + group * (h << 1u) + pos;
                        uint i1    = i0 + h;
                        float u = fbuf[i0];
                        float v = fbuf[i1];
                        fbuf[i0] = u + v;
                        fbuf[i1] = u - v;
                    }
                    threadgroup_barrier(mem_flags::mem_threadgroup);
                }
                if (valid) Y_rot[base + col0 + lt] = fbuf[sub * blk + lt] * inv_sqrt;
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    } else {
        for (uint b0 = 0u; b0 < H; b0 += blk) {
            for (uint i = tid; i < blk; i += 256u) {
                uint col = b0 + i;
                float y = X[base + col] * inv_rms * weight[col];
                Y[base + col] = y;
                fbuf[i] = kont_fwht_simd32_0ulp(y * signs[col], lane, blk);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            for (uint h = 32u; h < blk; h <<= 1u) {
                for (uint pair = tid; pair < half_blk; pair += 256u) {
                    uint group = pair / h;
                    uint pos   = pair % h;
                    uint i0    = group * (h << 1u) + pos;
                    uint i1    = i0 + h;
                    float u = fbuf[i0];
                    float v = fbuf[i1];
                    fbuf[i0] = u + v;
                    fbuf[i1] = u - v;
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
            for (uint i = tid; i < blk; i += 256u) {
                Y_rot[base + b0 + i] = fbuf[i] * inv_sqrt;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
}

kernel void kont_msl_qwen35_rmsnorm_fwht_f32_0ulp(
    device const float*          X      [[buffer(0)]],
    device const float*          weight [[buffer(1)]],
    device const float*          signs  [[buffer(2)]],
    device float*                Y      [[buffer(3)]],
    device float*                Y_rot  [[buffer(4)]],
    constant Qwen35RmsFwhtParams& p     [[buffer(5)]],
    uint b                              [[threadgroup_position_in_grid]],
    uint tid                            [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    threadgroup float fbuf[1024];
    ulong base = ulong(b) * ulong(p.H);
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        float v = X[base + i];
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = sdata[tid] + sdata[tid + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    kont_qwen35_rmsnorm_fwht_finish(X, weight, signs, Y, Y_rot, base, p.H, p.block, inv_rms, tid, fbuf);
}

kernel void kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp(
    device float*                X      [[buffer(0)]],
    device const float*          Add    [[buffer(1)]],
    device const float*          weight [[buffer(2)]],
    device const float*          signs  [[buffer(3)]],
    device float*                Y      [[buffer(4)]],
    device float*                Y_rot  [[buffer(5)]],
    constant Qwen35RmsFwhtParams& p     [[buffer(6)]],
    uint b                              [[threadgroup_position_in_grid]],
    uint tid                            [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    threadgroup float fbuf[1024];
    ulong base = ulong(b) * ulong(p.H);
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        float v = X[base + i] + Add[base + i];
        X[base + i] = v;
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_device);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = sdata[tid] + sdata[tid + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    kont_qwen35_rmsnorm_fwht_finish(X, weight, signs, Y, Y_rot, base, p.H, p.block, inv_rms, tid, fbuf);
}

/* 0-ULP Fused GDN v-head tiled->grouped permute + blockwise signed FWHT (disjoint buffers). */
kernel void kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp(
    device const float*              src_tiled   [[buffer(0)]],
    device const float*              signs       [[buffer(1)]],
    device float*                    dst_grouped [[buffer(2)]],
    device float*                    dst_rot     [[buffer(3)]],
    constant Qwen35GdnPermFwhtParams& p          [[buffer(4)]],
    uint2                            tgp         [[threadgroup_position_in_grid]],
    uint2                            tid2        [[thread_position_in_threadgroup]],
    uint2                            tgd2        [[threads_per_threadgroup]])
{
    uint blk_idx = tgp.x;
    uint b       = tgp.y;
    uint tid     = tid2.x;
    uint tg_size = tgd2.x;
    uint width   = p.n_v * p.d_v;
    uint n_blks  = width / p.block;
    if (blk_idx >= n_blks || b >= p.B) return;

    threadgroup float buf[1024];
    uint  base_col = blk_idx * p.block;
    ulong row_base = ulong(b) * ulong(width);
    ulong row_off  = row_base + ulong(base_col);
    bool  do_perm  = (p.n_k > 0u && p.n_k < p.n_v && (p.n_v % p.n_k) == 0u);
    uint  rep      = do_perm ? (p.n_v / p.n_k) : 1u;

    uint lane = tid & 31u;
    for (uint i = tid; i < p.block; i += tg_size) {
        uint col   = base_col + i;
        uint dst_h = col / p.d_v;
        uint d     = col % p.d_v;
        uint src_h = do_perm ? ((dst_h % rep) * p.n_k + (dst_h / rep)) : dst_h;
        float v    = src_tiled[row_base + ulong(src_h) * ulong(p.d_v) + ulong(d)];
        if (p.write_grouped != 0u) dst_grouped[row_off + i] = v;
        float s = v * signs[col];
        buf[i] = (p.block >= 32u) ? kont_fwht_simd32_0ulp(s, lane, p.block) : s;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint half_blk = p.block >> 1u;
    uint h_start = (p.block >= 32u) ? 32u : 1u;
    for (uint h = h_start; h < p.block; h <<= 1u) {
        for (uint pair = tid; pair < half_blk; pair += tg_size) {
            uint group = pair / h;
            uint pos   = pair % h;
            uint i0    = group * (h << 1u) + pos;
            uint i1    = i0 + h;
            float u = buf[i0];
            float v = buf[i1];
            buf[i0] = u + v;
            buf[i1] = u - v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_sqrt = 1.0f / sqrt(float(p.block));
    for (uint i = tid; i < p.block; i += tg_size) {
        dst_rot[row_off + i] = buf[i] * inv_sqrt;
    }
}

)MSL";

#endif /* KONT_METAL_SHADERS_LOOPED_DEPTH_H */
