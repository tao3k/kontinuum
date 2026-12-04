/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal MSL Shaders: Sparse MoE Router Top-K, Zero-Sync Indirect
 * Group Plan Builder, Grouped AMX 8x16 10-Dtype GEMM & Canonical Reduction
 * (`csrc/backends/metal/shaders_moe_router.h`).
 *
 * Extracted from `shaders_mla_moe.h` to keep every Metal shader header compact
 * and well below the 1,000-line structural ceiling.
 */

#ifndef KONT_METAL_SHADERS_MOE_ROUTER_H
#define KONT_METAL_SHADERS_MOE_ROUTER_H

static NSString *const kKontinuumMslMoeRouterPart = @R"(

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

#endif /* KONT_METAL_SHADERS_MOE_ROUTER_H */
