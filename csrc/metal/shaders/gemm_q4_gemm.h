/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) — 0-ULP Q4_0 GEMV/GEMM & Static-Shape Split-K Reduction.
 */

#ifndef KONTINUUM_METAL_SHADERS_GEMM_Q4_GEMM_H
#define KONTINUUM_METAL_SHADERS_GEMM_Q4_GEMM_H

static NSString *const kKontinuumMslQ4GemmPart = @R"(
/* Cross-kernel 0-ULP Q4_0 simdgroup_matrix family (half8x8 x half8x8 -> float8x8)
 * with Static-Shape Split-K (p.splits determined solely by static layer (N, K),
 * never by B):
 *  - All MMA tiles (8x32, 8sg_8x64, 8x64, 16x64, 32x64, 64x64) execute the exact
 *    same step-8 hardware MMA sequence per (b, n, split) followed by deterministic
 *    binary-tree `kont_msl_splitk_reduce`, guaranteeing bit-exact 0-ULP output
 *    across B=1..256, arbitrary batch-row permutations, and chunked prefill waves.
 *  - `gemv_q4_0ulp` (32 thr, 0 B TG, 8-lane 128B cache-line coalesced, ~161 GB/s)
 *    for decode-only LM-head (`compute_logits == 1`, bit-exact across B=1..max_batch).
 *  - `gate_up_swiglu_q4_0ulp_{8sg_8x64,32x64}`: fused w_gate + w_up + SwiGLU sharing
 *    sA and eliminating buf_HB2 DRAM traffic while preserving exact 0-ULP parity. */

kernel void kont_msl_gemv_q4_0ulp(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint r_local = lane >> 3u;
    uint q8 = lane & 7u;
    uint n = tgid.x * 4u + r_local;
    uint b = tgid.y;
    if (b >= p.B) return;
    bool valid_n = (n < p.N);

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4 + (valid_n ? ulong(n) * nb : 0ul);
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes) + (valid_n ? ulong(n) * nb : 0ul);
    device const float* a_row = A + ulong(b) * ulong(p.K);
    float acc = 0.0f;

    if (valid_n) {
        for (ulong blk = ulong(q8); blk < nb; blk += 8ul) {
            uint4 w = qw[blk];
            float d = float(sc[blk]);
            device const float4* ap = (device const float4*)(a_row + (blk << 5u));
            float4 s = float4(0.0f);
            uint u;
            u = w.x;
            s = fma(ap[0], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[1], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.y;
            s = fma(ap[2], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[3], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.z;
            s = fma(ap[4], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[5], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.w;
            s = fma(ap[6], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[7], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            acc = acc + ((s.x + s.y) + (s.z + s.w)) * d;
        }
    }

    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);
    if (valid_n && q8 == 0u) {
        C[ulong(b) * ulong(p.N) + ulong(n)] = acc;
    }
}

/* Multi-peer batched (B > 1) decode-only LM-head Q4_0 GEMV (Phase 8 low-register
 * bit-trick edition, MaxThr 384 -> 576, 1.20x faster at B=4): shares each 128B
 * coalesced Q4_0 weight cache-line load across up to 4 concurrent decode rows
 * with bit-exact 0-ULP parity vs B=1 `gemv_q4_0ulp`. */
kernel void kont_msl_gemv_q4_0ulp_b4(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint r_local = lane >> 3u;
    uint q8 = lane & 7u;
    uint n = tgid.x * 4u + r_local;
    uint b0 = tgid.y * 4u;
    if (b0 >= p.B) return;
    bool valid_n = (n < p.N);
    uint rem = min(4u, p.B - b0);

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4 + (valid_n ? ulong(n) * nb : 0ul);
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes) + (valid_n ? ulong(n) * nb : 0ul);

    float acc[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    if (valid_n) {
        for (ulong blk = ulong(q8); blk < nb; blk += 8ul) {
            uint4 w = qw[blk];
            float d = float(sc[blk]);
            ulong off = blk << 5u;
            float4 v0 = q4_u4_to_f4_m8(w.x), v1 = q4_u4_to_f4_m8(w.x >> 16u);
            float4 v2 = q4_u4_to_f4_m8(w.y), v3 = q4_u4_to_f4_m8(w.y >> 16u);
            float4 v4 = q4_u4_to_f4_m8(w.z), v5 = q4_u4_to_f4_m8(w.z >> 16u);
            float4 v6 = q4_u4_to_f4_m8(w.w), v7 = q4_u4_to_f4_m8(w.w >> 16u);
            for (uint r = 0u; r < rem; ++r) {
                device const float4* ap = (device const float4*)(A + ulong(b0 + r) * ulong(p.K) + off);
                float4 s = float4(0.0f);
                s = fma(ap[0], v0, s); s = fma(ap[1], v1, s);
                s = fma(ap[2], v2, s); s = fma(ap[3], v3, s);
                s = fma(ap[4], v4, s); s = fma(ap[5], v5, s);
                s = fma(ap[6], v6, s); s = fma(ap[7], v7, s);
                acc[r] = acc[r] + ((s.x + s.y) + (s.z + s.w)) * d;
            }
        }
    }

    for (uint r = 0u; r < rem; ++r) {
        float a = acc[r];
        a = a + simd_shuffle_down(a, 4);
        a = a + simd_shuffle_down(a, 2);
        a = a + simd_shuffle_down(a, 1);
        if (valid_n && q8 == 0u) {
            C[ulong(b0 + r) * ulong(p.N) + ulong(n)] = a;
        }
    }
}

kernel void kont_msl_splitk_reduce(
    device const float* partials [[buffer(0)]],
    device float*       C        [[buffer(1)]],
    constant Q4GemmParams& p     [[buffer(2)]],
    uint gid                     [[thread_position_in_grid]])
{
    ulong tot = ulong(p.B) * ulong(p.N);
    if (ulong(gid) >= tot) return;
    if (p.splits == 8u) {
        float s0 = (partials[0ul * tot + gid] + partials[1ul * tot + gid]) +
                   (partials[2ul * tot + gid] + partials[3ul * tot + gid]);
        float s1 = (partials[4ul * tot + gid] + partials[5ul * tot + gid]) +
                   (partials[6ul * tot + gid] + partials[7ul * tot + gid]);
        C[gid] = s0 + s1;
    } else if (p.splits == 4u) {
        float s0 = partials[gid] + partials[tot + gid];
        float s1 = partials[2ul * tot + gid] + partials[3ul * tot + gid];
        C[gid] = s0 + s1;
    } else if (p.splits == 2u) {
        C[gid] = partials[gid] + partials[tot + gid];
    } else {
        float acc = 0.0f;
        for (uint s = 0u; s < p.splits; ++s) {
            acc = acc + partials[ulong(s) * tot + gid];
        }
        C[gid] = acc;
    }
}

kernel void kont_msl_gemm_q4_0ulp_8sg_8x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][36];
    threadgroup half sW[64][36];
    if (tid < 32u) {
        for (uint r = valid_b; r < 8u; ++r) sA[r][tid] = half(0.0h);
    }

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    device const uint* q1 = (device const uint*)W_q4;
    device const half* sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint rw = tid >> 2u;
    uint wi = tid & 3u;
    uint ng = n0 + rw;
    bool vw = (ng < p.N);

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong kb = blk << 5u;
        if (valid_b == 1u) {
            if (tid < 8u) {
                uint c = tid << 2u;
                *(threadgroup half4*)(&sA[0][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0) * ulong(p.K) + kb + ulong(c)));
            }
        } else if (tid < 64u) {
            uint r = tid >> 3u;
            uint c = (tid & 7u) << 2u;
            if (r < valid_b) {
                *(threadgroup half4*)(&sA[r][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + r) * ulong(p.K) + kb + ulong(c)));
            }
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[rw][wi << 3u]);
        if (vw) {
            ulong idx = ulong(ng) * nb + blk;
            q4_unpack_h4(q1[idx * 4ul + ulong(wi)], sc[idx], dst);
        } else {
            dst[0] = half4(0.0h);
            dst[1] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w_m, &sW[sg_n][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut + sg_n, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_b == 1u) {
        if (tid < 64u && n0 + tid < p.N) {
            C[s_base + ulong(b0) * ulong(p.N) + ulong(n0 + tid)] = sOut[tid];
        }
    } else {
        uint ro = tid >> 5u;
        uint co = (tid & 31u) << 1u;
        if (ro < valid_b) {
            if (n0 + co      < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)]      = sOut[ro * 64u + co];
            if (n0 + co + 1u < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[ro * 64u + co + 1u];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_8x32(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[8][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint2* q2 = (device const uint2*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < k_end)) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w_m, &sW[sg_n][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 1u;
    if (b0 + ro < p.B) {
        if (n0 + co < p.N)      C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)]      = sOut[ro * 32u + co];
        if (n0 + co + 1u < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[ro * 32u + co + 1u];
    }
}

kernel void kont_msl_gemm_q4_0ulp_8x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[8][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 16u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < k_end)) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + sg_n + 0u, 64);
    simdgroup_store(c1, sOut + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = sOut[r_a * 64u + ca0 + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_16x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[16][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 3u;
    uint ca0 = (tid & 7u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1, w2, w3;
            simdgroup_load(a_m, &sA[sg_m][ks], 72);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
            simdgroup_multiply_accumulate(c2, a_m, w2, c2);
            simdgroup_multiply_accumulate(c3, a_m, w3, c3);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + sg_m * 64u + sg_n +  0u, 64);
    simdgroup_store(c1, sOut + sg_m * 64u + sg_n +  8u, 64);
    simdgroup_store(c2, sOut + sg_m * 64u + sg_n + 16u, 64);
    simdgroup_store(c3, sOut + sg_m * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j       < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + j)]       = sOut[r_a * 64u + ca0 + j];
            if (ng0 + 32u + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + 32u + j)] = sOut[r_a * 64u + ca0 + 32u + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_32x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[32][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) =
                (k_base + ulong(ca0 + 16u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) =
                (k_base + ulong(ca0 + 48u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 48u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 72);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 72);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 72, ulong2(0, 0), true);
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

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c00, sOut + (sg_m + 0u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c01, sOut + (sg_m + 0u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c02, sOut + (sg_m + 0u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c03, sOut + (sg_m + 0u) * 64u + sg_n + 24u, 64);
    simdgroup_store(c10, sOut + (sg_m + 8u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c11, sOut + (sg_m + 8u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c12, sOut + (sg_m + 8u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c13, sOut + (sg_m + 8u) * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        for (uint p4 = 0u; p4 < 4u; ++p4) {
            uint col = ca0 + p4 * 16u;
            uint ng_out = n0 + col;
            for (uint j = 0u; j < 4u; ++j) {
                if (ng_out + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng_out + j)] = sOut[r_a * 64u + col + j];
            }
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_64x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    /* K=32 (1 Q4_0 block) tile keeps TG memory at 9.2 KB (<10 KB -> 3 TGs/core). */
    threadgroup half sA[64][36];
    threadgroup half sW[64][36];

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    device const uint* q1 = (device const uint*)W_q4;
    device const half* sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint wi  = tid & 3u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong k_base = blk << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u));
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][wi << 3u]);
        if (valid_w) {
            ulong idx = ulong(ng) * nb + blk;
            uint w = q1[idx * 4ul + ulong(wi)];
            half d = sc[idx];
            q4_unpack_h4(w, d, dst);
        } else {
            dst[0] = half4(0.0h);
            dst[1] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1, w2, w3;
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

    threadgroup float* outL = (threadgroup float*)(&sA[0][0]);
    threadgroup float* outR = (threadgroup float*)(&sW[0][0]);
    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 3u;
    uint co = (tid & 7u) << 2u;
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m >= row_lo && sg_m < row_lo + 32u) {
            uint lm = sg_m - row_lo;
            threadgroup float* dst_out = (sg_n == 0u) ? outL : outR;
            simdgroup_store(c00, dst_out + (lm + 0u) * 32u +  0u, 32);
            simdgroup_store(c01, dst_out + (lm + 0u) * 32u +  8u, 32);
            simdgroup_store(c02, dst_out + (lm + 0u) * 32u + 16u, 32);
            simdgroup_store(c03, dst_out + (lm + 0u) * 32u + 24u, 32);
            simdgroup_store(c10, dst_out + (lm + 8u) * 32u +  0u, 32);
            simdgroup_store(c11, dst_out + (lm + 8u) * 32u +  8u, 32);
            simdgroup_store(c12, dst_out + (lm + 8u) * 32u + 16u, 32);
            simdgroup_store(c13, dst_out + (lm + 8u) * 32u + 24u, 32);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            uint c0 = n0 + co;
            for (uint j = 0u; j < 4u; ++j) {
                if (c0 + j       < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + j)]       = outL[ro * 32u + co + j];
                if (c0 + 32u + j < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + 32u + j)] = outR[ro * 32u + co + j];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}
)";

#endif /* KONTINUUM_METAL_SHADERS_GEMM_Q4_GEMM_H */
