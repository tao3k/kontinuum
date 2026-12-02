/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 2: RoPE/KV-Scatter, Paged COW
 * GQA Attention, Residual Add, SwiGLU, and 152k Vocab Bitset Argmax.
 */

#ifndef KONTINUUM_SHADERS_ATTN_H
#define KONTINUUM_SHADERS_ATTN_H

static NSString *const kKontinuumMslAttnPart = @R"(
struct RopeScatterParams {
    uint  B;
    uint  H;
    uint  KV;
    uint  n_heads;
    uint  n_kv_heads;
    uint  head_dim;
    uint  layer;
    uint  tokens_per_block;
    uint  block_stride_elems;
    uint  max_blocks_per_seq;
    uint  has_bias;
    uint  rope_neox;
    float rope_theta;
    uint  rope_dim;
};

kernel void kont_msl_rope_kv_scatter(
    device float*       Q          [[buffer(0)]],
    device float*       K          [[buffer(1)]],
    device const float* V          [[buffer(2)]],
    device float*       slab_mem   [[buffer(3)]],
    device const int*   page_table [[buffer(4)]],
    device const uint*  positions  [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    device const float* bq         [[buffer(7)]],
    device const float* bk         [[buffer(8)]],
    device const float* bv         [[buffer(9)]],
    uint2 gid                      [[thread_position_in_grid]])
{
    uint pair_idx = gid.x;
    uint b        = gid.y;
    if (b >= p.B) return;

    uint pos = positions[b];
    uint half_hd = p.head_dim >> 1u;
    uint rdim    = (p.rope_dim > 0u && p.rope_dim < p.head_dim) ? p.rope_dim : p.head_dim;
    uint half_rd = rdim >> 1u;
    uint q_total_pairs = p.n_heads * half_hd;
    if (pair_idx < q_total_pairs) {
        uint h = pair_idx / half_hd;
        uint i = pair_idx % half_hd;
        uint qbase = b * p.H + h * p.head_dim;
        uint qbi   = h * p.head_dim;
        if (i < half_rd) {
            uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            uint d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float v0 = Q[qbase + d0] + ((p.has_bias != 0u) ? bq[qbi + d0] : 0.0f);
            float v1 = Q[qbase + d1] + ((p.has_bias != 0u) ? bq[qbi + d1] : 0.0f);
            Q[qbase + d0] = v0 * c - v1 * s;
            Q[qbase + d1] = v0 * s + v1 * c;
        } else if (p.has_bias != 0u) {
            uint d0 = rdim + ((i - half_rd) << 1u);
            Q[qbase + d0]      += bq[qbi + d0];
            Q[qbase + d0 + 1u] += bq[qbi + d0 + 1u];
        }
    }

    uint kv_total_pairs = p.n_kv_heads * half_hd;
    if (pair_idx < kv_total_pairs) {
        uint kvh = pair_idx / half_hd;
        uint i   = pair_idx % half_hd;
        uint kbase = b * p.KV + kvh * p.head_dim;
        uint kbi   = kvh * p.head_dim;
        uint d0, d1;
        float rk0, rk1;
        if (i < half_rd) {
            d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
            rk0 = k0 * c - k1 * s;
            rk1 = k0 * s + k1 * c;
        } else {
            d0 = rdim + ((i - half_rd) << 1u);
            d1 = d0 + 1u;
            rk0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            rk1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
        }
        K[kbase + d0] = rk0;
        K[kbase + d1] = rk1;

        uint blk_idx  = pos / p.tokens_per_block;
        uint blk_slot = pos % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];

        ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
        ulong per_slot  = 2ul * ulong(p.KV);
        ulong base = ulong(bid) * ulong(p.block_stride_elems)
                   + ulong(p.layer) * per_layer
                   + ulong(blk_slot) * per_slot;
        ulong k_dst = base + ulong(kvh) * ulong(p.head_dim);
        ulong v_dst = base + ulong(p.KV) + ulong(kvh) * ulong(p.head_dim);

        slab_mem[k_dst + ulong(d0)] = rk0;
        slab_mem[k_dst + ulong(d1)] = rk1;
        slab_mem[v_dst + ulong(d0)] = V[kbase + d0] + ((p.has_bias != 0u) ? bv[kbi + d0] : 0.0f);
        slab_mem[v_dst + ulong(d1)] = V[kbase + d1] + ((p.has_bias != 0u) ? bv[kbi + d1] : 0.0f);
    }
}

kernel void kont_msl_rope_kv_scatter_f16(
    device float*       Q          [[buffer(0)]],
    device float*       K          [[buffer(1)]],
    device const float* V          [[buffer(2)]],
    device half*        slab_mem   [[buffer(3)]],
    device const int*   page_table [[buffer(4)]],
    device const uint*  positions  [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    device const float* bq         [[buffer(7)]],
    device const float* bk         [[buffer(8)]],
    device const float* bv         [[buffer(9)]],
    uint2 gid                      [[thread_position_in_grid]])
{
    uint pair_idx = gid.x;
    uint b        = gid.y;
    if (b >= p.B) return;

    uint pos = positions[b];
    uint half_hd = p.head_dim >> 1u;
    uint rdim    = (p.rope_dim > 0u && p.rope_dim < p.head_dim) ? p.rope_dim : p.head_dim;
    uint half_rd = rdim >> 1u;
    uint q_total_pairs = p.n_heads * half_hd;
    if (pair_idx < q_total_pairs) {
        uint h = pair_idx / half_hd;
        uint i = pair_idx % half_hd;
        uint qbase = b * p.H + h * p.head_dim;
        uint qbi   = h * p.head_dim;
        if (i < half_rd) {
            uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            uint d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float v0 = Q[qbase + d0] + ((p.has_bias != 0u) ? bq[qbi + d0] : 0.0f);
            float v1 = Q[qbase + d1] + ((p.has_bias != 0u) ? bq[qbi + d1] : 0.0f);
            Q[qbase + d0] = v0 * c - v1 * s;
            Q[qbase + d1] = v0 * s + v1 * c;
        } else if (p.has_bias != 0u) {
            uint d0 = rdim + ((i - half_rd) << 1u);
            Q[qbase + d0]      += bq[qbi + d0];
            Q[qbase + d0 + 1u] += bq[qbi + d0 + 1u];
        }
    }

    uint kv_total_pairs = p.n_kv_heads * half_hd;
    if (pair_idx < kv_total_pairs) {
        uint kvh = pair_idx / half_hd;
        uint i   = pair_idx % half_hd;
        uint kbase = b * p.KV + kvh * p.head_dim;
        uint kbi   = kvh * p.head_dim;
        uint d0, d1;
        float rk0, rk1;
        if (i < half_rd) {
            d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
            rk0 = k0 * c - k1 * s;
            rk1 = k0 * s + k1 * c;
        } else {
            d0 = rdim + ((i - half_rd) << 1u);
            d1 = d0 + 1u;
            rk0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            rk1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
        }
        K[kbase + d0] = rk0;
        K[kbase + d1] = rk1;

        uint blk_idx  = pos / p.tokens_per_block;
        uint blk_slot = pos % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];

        ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
        ulong per_slot  = 2ul * ulong(p.KV);
        ulong base = ulong(bid) * ulong(p.block_stride_elems)
                   + ulong(p.layer) * per_layer
                   + ulong(blk_slot) * per_slot;
        ulong k_dst = base + ulong(kvh) * ulong(p.head_dim);
        ulong v_dst = base + ulong(p.KV) + ulong(kvh) * ulong(p.head_dim);

        float vv0 = V[kbase + d0] + ((p.has_bias != 0u) ? bv[kbi + d0] : 0.0f);
        float vv1 = V[kbase + d1] + ((p.has_bias != 0u) ? bv[kbi + d1] : 0.0f);
        slab_mem[k_dst + ulong(d0)] = half(clamp(rk0, -65504.0f, 65504.0f));
        slab_mem[k_dst + ulong(d1)] = half(clamp(rk1, -65504.0f, 65504.0f));
        slab_mem[v_dst + ulong(d0)] = half(clamp(vv0, -65504.0f, 65504.0f));
        slab_mem[v_dst + ulong(d1)] = half(clamp(vv1, -65504.0f, 65504.0f));
    }
}

/* Split-SoA Q8_0 RoPE + KV scatter: 1 simdgroup (32 lanes) per (head h, batch b).
 * Q is rotated in-place per pair by one lane; K and V are read-only inputs whose
 * 32-element groups are reduced via deterministic butterfly max and quantized
 * symmetrically to [-127, 127] with FP16 scales into `slab_bytes`. */
kernel void kont_msl_rope_kv_scatter_q8_0(
    device float*       Q          [[buffer(0)]],
    device const float* K          [[buffer(1)]],
    device const float* V          [[buffer(2)]],
    device uchar*       slab_bytes [[buffer(3)]],
    device const int*   page_table [[buffer(4)]],
    device const uint*  positions  [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    device const float* bq         [[buffer(7)]],
    device const float* bk         [[buffer(8)]],
    device const float* bv         [[buffer(9)]],
    uint2 tgid                     [[threadgroup_position_in_grid]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint pos = positions[b];
    uint half_hd = p.head_dim >> 1u;
    uint rdim    = (p.rope_dim > 0u && p.rope_dim < p.head_dim) ? p.rope_dim : p.head_dim;
    uint half_rd = rdim >> 1u;
    uint qbase = b * p.H + h * p.head_dim;
    uint qbi   = h * p.head_dim;
    for (uint i = lane; i < half_hd; i += 32u) {
        if (i < half_rd) {
            uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            uint d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float v0 = Q[qbase + d0] + ((p.has_bias != 0u) ? bq[qbi + d0] : 0.0f);
            float v1 = Q[qbase + d1] + ((p.has_bias != 0u) ? bq[qbi + d1] : 0.0f);
            Q[qbase + d0] = v0 * c - v1 * s;
            Q[qbase + d1] = v0 * s + v1 * c;
        } else if (p.has_bias != 0u) {
            uint d0 = rdim + ((i - half_rd) << 1u);
            Q[qbase + d0]      += bq[qbi + d0];
            Q[qbase + d0 + 1u] += bq[qbi + d0 + 1u];
        }
    }

    if (h >= p.n_kv_heads) return;
    uint kvh = h;
    uint kbase = b * p.KV + kvh * p.head_dim;
    uint kbi   = kvh * p.head_dim;
    uint blk_idx  = pos / p.tokens_per_block;
    uint blk_slot = pos % p.tokens_per_block;
    int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];

    uint kv_groups = p.KV >> 5u;
    ulong slot_bytes = ulong(2u * p.KV + 4u * kv_groups);
    ulong per_layer  = ulong(p.tokens_per_block) * slot_bytes;
    ulong slot_off   = ulong(bid) * ulong(p.block_stride_elems)
                     + ulong(p.layer) * per_layer
                     + ulong(blk_slot) * slot_bytes;
    uint hd_groups = p.head_dim >> 5u;
    uint head_g0   = (kvh * p.head_dim) >> 5u;

    for (uint g = 0u; g < hd_groups; ++g) {
        uint d = (g << 5u) + lane;
        float rk;
        if (d < rdim) {
            uint i_pair, d0, d1;
            bool is_hi;
            if (p.rope_neox != 0u) {
                is_hi  = (d >= half_rd);
                i_pair = is_hi ? (d - half_rd) : d;
                d0     = i_pair;
                d1     = i_pair + half_rd;
            } else {
                is_hi  = ((d & 1u) != 0u);
                i_pair = d >> 1u;
                d0     = i_pair << 1u;
                d1     = d0 + 1u;
            }
            float freq  = 1.0f / pow(p.rope_theta, float(i_pair << 1u) / float(rdim));
            float angle = float(pos) * freq;
            float c = cos(angle), s = sin(angle);
            float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
            rk = is_hi ? (k0 * s + k1 * c) : (k0 * c - k1 * s);
        } else {
            rk = K[kbase + d] + ((p.has_bias != 0u) ? bk[kbi + d] : 0.0f);
        }
        float vv = V[kbase + d] + ((p.has_bias != 0u) ? bv[kbi + d] : 0.0f);

        float amax_k = fabs(rk);
        amax_k = max(amax_k, simd_shuffle_xor(amax_k, 16u));
        amax_k = max(amax_k, simd_shuffle_xor(amax_k, 8u));
        amax_k = max(amax_k, simd_shuffle_xor(amax_k, 4u));
        amax_k = max(amax_k, simd_shuffle_xor(amax_k, 2u));
        amax_k = max(amax_k, simd_shuffle_xor(amax_k, 1u));
        half sc_kh = half(clamp((amax_k > 0.0f) ? (amax_k / 127.0f) : 0.0f, 0.0f, 65504.0f));
        float dk = float(sc_kh);
        float inv_dk = (dk > 0.0f) ? (1.0f / dk) : 0.0f;
        char kq = char(clamp(rint(rk * inv_dk), -127.0f, 127.0f));

        float amax_v = fabs(vv);
        amax_v = max(amax_v, simd_shuffle_xor(amax_v, 16u));
        amax_v = max(amax_v, simd_shuffle_xor(amax_v, 8u));
        amax_v = max(amax_v, simd_shuffle_xor(amax_v, 4u));
        amax_v = max(amax_v, simd_shuffle_xor(amax_v, 2u));
        amax_v = max(amax_v, simd_shuffle_xor(amax_v, 1u));
        half sc_vh = half(clamp((amax_v > 0.0f) ? (amax_v / 127.0f) : 0.0f, 0.0f, 65504.0f));
        float dv = float(sc_vh);
        float inv_dv = (dv > 0.0f) ? (1.0f / dv) : 0.0f;
        char vq = char(clamp(rint(vv * inv_dv), -127.0f, 127.0f));

        ulong elem_off = ulong(kvh * p.head_dim + d);
        ((device char*)(slab_bytes + slot_off))[elem_off] = kq;
        ((device char*)(slab_bytes + slot_off + ulong(p.KV)))[elem_off] = vq;
        if (lane == 0u) {
            uint g_idx = head_g0 + g;
            *(device half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(g_idx) * 2ul) = sc_kh;
            *(device half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(kv_groups + g_idx) * 2ul) = sc_vh;
        }
    }
}

kernel void kont_msl_paged_cow_gqa(
    device const float* Q          [[buffer(0)]],
    device const float* slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       OUT        [[buffer(4)]],
    constant RopeScatterParams& p  [[buffer(5)]],
    uint2 tgid                     [[threadgroup_position_in_grid]],
    uint tid                       [[thread_index_in_threadgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint pos = positions[b];
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint kvh = h / kv_mul;
    float inv_sqrt_hd = 1.0f / sqrt(float(p.head_dim));
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);
    uint q_base = b * p.H + h * p.head_dim;

    uint sg   = tid >> 5u;
    uint lane = tid & 31u;
    uint d0   = lane << 2u;
    uint d1   = 128u + d0;
    bool active_d0 = (d0 < p.head_dim);
    bool active_d1 = (d1 < p.head_dim);
    float4 qv0 = active_d0 ? *(device const float4*)(Q + q_base + d0) : float4(0.0f);
    float4 qv1 = active_d1 ? *(device const float4*)(Q + q_base + d1) : float4(0.0f);

    float4 out_v0 = float4(0.0f), out_v1 = float4(0.0f);
    float  rmax  = -FLT_MAX;
    float  rsum  = 0.0f;

    for (uint t = sg; t <= pos; t += 8u) {
        uint blk_idx  = t / p.tokens_per_block;
        uint blk_slot = t % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong kv_base = ulong(bid) * ulong(p.block_stride_elems)
                      + ulong(p.layer) * per_layer
                      + ulong(blk_slot) * per_slot;
        ulong k_off = kv_base + ulong(kvh) * ulong(p.head_dim);
        ulong v_off = kv_base + ulong(p.KV) + ulong(kvh) * ulong(p.head_dim);

        float4 kv0 = active_d0 ? *(device const float4*)(slab_mem + k_off + ulong(d0)) : float4(0.0f);
        float4 pr0 = qv0 * kv0;
        float dot = (pr0.x + pr0.y) + (pr0.z + pr0.w);
        if (active_d1) {
            float4 kv1 = *(device const float4*)(slab_mem + k_off + ulong(d1));
            float4 pr1 = qv1 * kv1;
            dot = dot + ((pr1.x + pr1.y) + (pr1.z + pr1.w));
        }
        dot = dot + simd_shuffle_down(dot, 16);
        dot = dot + simd_shuffle_down(dot, 8);
        dot = dot + simd_shuffle_down(dot, 4);
        dot = dot + simd_shuffle_down(dot, 2);
        dot = dot + simd_shuffle_down(dot, 1);
        dot = simd_broadcast(dot, 0);

        float score = dot * inv_sqrt_hd;
        float new_max = (score > rmax) ? score : rmax;
        float scale_old = (rsum == 0.0f) ? 0.0f : exp(rmax - new_max);
        float weight_t  = exp(score - new_max);
        rsum = rsum * scale_old + weight_t;
        rmax = new_max;

        if (active_d0) {
            float4 vv0 = *(device const float4*)(slab_mem + v_off + ulong(d0));
            out_v0 = out_v0 * scale_old + weight_t * vv0;
        }
        if (active_d1) {
            float4 vv1 = *(device const float4*)(slab_mem + v_off + ulong(d1));
            out_v1 = out_v1 * scale_old + weight_t * vv1;
        }
    }

    threadgroup float  tg_max[8];
    threadgroup float  tg_sum[8];
    threadgroup float4 tg_out0[8][32];
    threadgroup float4 tg_out1[8][32];
    if (lane == 0u) {
        tg_max[sg] = rmax;
        tg_sum[sg] = rsum;
    }
    tg_out0[sg][lane] = out_v0;
    if (active_d1) tg_out1[sg][lane] = out_v1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (sg == 0u && active_d0) {
        float g_max = -FLT_MAX;
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f && tg_max[s] > g_max) g_max = tg_max[s];
        }
        float  g_sum  = 0.0f;
        float4 g_out0 = float4(0.0f), g_out1 = float4(0.0f);
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f) {
                float sc = exp(tg_max[s] - g_max);
                g_sum  = g_sum  + tg_sum[s] * sc;
                g_out0 = g_out0 + tg_out0[s][lane] * sc;
                if (active_d1) g_out1 = g_out1 + tg_out1[s][lane] * sc;
            }
        }
        *(device float4*)(OUT + b * p.H + h * p.head_dim + d0) = g_out0 / g_sum;
        if (active_d1) *(device float4*)(OUT + b * p.H + h * p.head_dim + d1) = g_out1 / g_sum;
    }
}

kernel void kont_msl_paged_cow_gqa_f16(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       OUT        [[buffer(4)]],
    constant RopeScatterParams& p  [[buffer(5)]],
    uint2 tgid                     [[threadgroup_position_in_grid]],
    uint tid                       [[thread_index_in_threadgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint pos = positions[b];
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint kvh = h / kv_mul;
    float inv_sqrt_hd = 1.0f / sqrt(float(p.head_dim));
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);
    uint q_base = b * p.H + h * p.head_dim;

    uint sg   = tid >> 5u;
    uint lane = tid & 31u;
    uint d0   = lane << 2u;
    uint d1   = 128u + d0;
    bool active_d0 = (d0 < p.head_dim);
    bool active_d1 = (d1 < p.head_dim);
    float4 qv0 = active_d0 ? *(device const float4*)(Q + q_base + d0) : float4(0.0f);
    float4 qv1 = active_d1 ? *(device const float4*)(Q + q_base + d1) : float4(0.0f);

    float4 out_v0 = float4(0.0f), out_v1 = float4(0.0f);
    float  rmax  = -FLT_MAX;
    float  rsum  = 0.0f;

    for (uint t = sg; t <= pos; t += 8u) {
        uint blk_idx  = t / p.tokens_per_block;
        uint blk_slot = t % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong kv_base = ulong(bid) * ulong(p.block_stride_elems)
                      + ulong(p.layer) * per_layer
                      + ulong(blk_slot) * per_slot;
        ulong k_off = kv_base + ulong(kvh) * ulong(p.head_dim);
        ulong v_off = kv_base + ulong(p.KV) + ulong(kvh) * ulong(p.head_dim);

        float4 kv0 = active_d0 ? float4(*(device const half4*)(slab_mem + k_off + ulong(d0))) : float4(0.0f);
        float4 pr0 = qv0 * kv0;
        float dot = (pr0.x + pr0.y) + (pr0.z + pr0.w);
        if (active_d1) {
            float4 kv1 = float4(*(device const half4*)(slab_mem + k_off + ulong(d1)));
            float4 pr1 = qv1 * kv1;
            dot = dot + ((pr1.x + pr1.y) + (pr1.z + pr1.w));
        }
        dot = dot + simd_shuffle_down(dot, 16);
        dot = dot + simd_shuffle_down(dot, 8);
        dot = dot + simd_shuffle_down(dot, 4);
        dot = dot + simd_shuffle_down(dot, 2);
        dot = dot + simd_shuffle_down(dot, 1);
        dot = simd_broadcast(dot, 0);

        float score = dot * inv_sqrt_hd;
        float new_max = (score > rmax) ? score : rmax;
        float scale_old = (rsum == 0.0f) ? 0.0f : exp(rmax - new_max);
        float weight_t  = exp(score - new_max);
        rsum = rsum * scale_old + weight_t;
        rmax = new_max;

        if (active_d0) {
            float4 vv0 = float4(*(device const half4*)(slab_mem + v_off + ulong(d0)));
            out_v0 = out_v0 * scale_old + weight_t * vv0;
        }
        if (active_d1) {
            float4 vv1 = float4(*(device const half4*)(slab_mem + v_off + ulong(d1)));
            out_v1 = out_v1 * scale_old + weight_t * vv1;
        }
    }

    threadgroup float  tg_max[8];
    threadgroup float  tg_sum[8];
    threadgroup float4 tg_out0[8][32];
    threadgroup float4 tg_out1[8][32];
    if (lane == 0u) {
        tg_max[sg] = rmax;
        tg_sum[sg] = rsum;
    }
    tg_out0[sg][lane] = out_v0;
    if (active_d1) tg_out1[sg][lane] = out_v1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (sg == 0u && active_d0) {
        float g_max = -FLT_MAX;
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f && tg_max[s] > g_max) g_max = tg_max[s];
        }
        float  g_sum  = 0.0f;
        float4 g_out0 = float4(0.0f), g_out1 = float4(0.0f);
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f) {
                float sc = exp(tg_max[s] - g_max);
                g_sum  = g_sum  + tg_sum[s] * sc;
                g_out0 = g_out0 + tg_out0[s][lane] * sc;
                if (active_d1) g_out1 = g_out1 + tg_out1[s][lane] * sc;
            }
        }
        *(device float4*)(OUT + b * p.H + h * p.head_dim + d0) = g_out0 / g_sum;
        if (active_d1) *(device float4*)(OUT + b * p.H + h * p.head_dim + d1) = g_out1 / g_sum;
    }
}

kernel void kont_msl_paged_cow_gqa_q8_0(
    device const float* Q          [[buffer(0)]],
    device const uchar* slab_bytes [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       OUT        [[buffer(4)]],
    constant RopeScatterParams& p  [[buffer(5)]],
    uint2 tgid                     [[threadgroup_position_in_grid]],
    uint tid                       [[thread_index_in_threadgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint pos = positions[b];
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint kvh = h / kv_mul;
    float inv_sqrt_hd = 1.0f / sqrt(float(p.head_dim));
    uint kv_groups = p.KV >> 5u;
    ulong slot_bytes = ulong(2u * p.KV + 4u * kv_groups);
    ulong per_layer  = ulong(p.tokens_per_block) * slot_bytes;
    uint q_base = b * p.H + h * p.head_dim;

    uint sg   = tid >> 5u;
    uint lane = tid & 31u;
    uint d0   = lane << 2u;
    uint d1   = 128u + d0;
    bool active_d0 = (d0 < p.head_dim);
    bool active_d1 = (d1 < p.head_dim);
    uint elem0 = kvh * p.head_dim + d0, g_idx0 = elem0 >> 5u;
    uint elem1 = kvh * p.head_dim + d1, g_idx1 = elem1 >> 5u;
    float4 qv0 = active_d0 ? *(device const float4*)(Q + q_base + d0) : float4(0.0f);
    float4 qv1 = active_d1 ? *(device const float4*)(Q + q_base + d1) : float4(0.0f);

    float4 out_v0 = float4(0.0f), out_v1 = float4(0.0f);
    float  rmax  = -FLT_MAX;
    float  rsum  = 0.0f;

    for (uint t = sg; t <= pos; t += 8u) {
        uint blk_idx  = t / p.tokens_per_block;
        uint blk_slot = t % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong slot_off = ulong(bid) * ulong(p.block_stride_elems)
                       + ulong(p.layer) * per_layer
                       + ulong(blk_slot) * slot_bytes;

        float4 kv0 = float4(0.0f);
        if (active_d0) {
            float sk = float(*(device const half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(g_idx0) * 2ul));
            kv0 = float4(*(device const char4*)(slab_bytes + slot_off + ulong(elem0))) * sk;
        }
        float4 pr0 = qv0 * kv0;
        float dot = (pr0.x + pr0.y) + (pr0.z + pr0.w);
        if (active_d1) {
            float sk1 = float(*(device const half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(g_idx1) * 2ul));
            float4 kv1 = float4(*(device const char4*)(slab_bytes + slot_off + ulong(elem1))) * sk1;
            float4 pr1 = qv1 * kv1;
            dot = dot + ((pr1.x + pr1.y) + (pr1.z + pr1.w));
        }
        dot = dot + simd_shuffle_down(dot, 16);
        dot = dot + simd_shuffle_down(dot, 8);
        dot = dot + simd_shuffle_down(dot, 4);
        dot = dot + simd_shuffle_down(dot, 2);
        dot = dot + simd_shuffle_down(dot, 1);
        dot = simd_broadcast(dot, 0);

        float score = dot * inv_sqrt_hd;
        float new_max = (score > rmax) ? score : rmax;
        float scale_old = (rsum == 0.0f) ? 0.0f : exp(rmax - new_max);
        float weight_t  = exp(score - new_max);
        rsum = rsum * scale_old + weight_t;
        rmax = new_max;

        if (active_d0) {
            float sv0 = float(*(device const half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(kv_groups + g_idx0) * 2ul));
            float4 vv0 = float4(*(device const char4*)(slab_bytes + slot_off + ulong(p.KV) + ulong(elem0))) * sv0;
            out_v0 = out_v0 * scale_old + weight_t * vv0;
        }
        if (active_d1) {
            float sv1 = float(*(device const half*)(slab_bytes + slot_off + ulong(2u * p.KV) + ulong(kv_groups + g_idx1) * 2ul));
            float4 vv1 = float4(*(device const char4*)(slab_bytes + slot_off + ulong(p.KV) + ulong(elem1))) * sv1;
            out_v1 = out_v1 * scale_old + weight_t * vv1;
        }
    }

    threadgroup float  tg_max[8];
    threadgroup float  tg_sum[8];
    threadgroup float4 tg_out0[8][32];
    threadgroup float4 tg_out1[8][32];
    if (lane == 0u) {
        tg_max[sg] = rmax;
        tg_sum[sg] = rsum;
    }
    tg_out0[sg][lane] = out_v0;
    if (active_d1) tg_out1[sg][lane] = out_v1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (sg == 0u && active_d0) {
        float g_max = -FLT_MAX;
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f && tg_max[s] > g_max) g_max = tg_max[s];
        }
        float  g_sum  = 0.0f;
        float4 g_out0 = float4(0.0f), g_out1 = float4(0.0f);
        for (uint s = 0u; s < 8u; ++s) {
            if (tg_sum[s] > 0.0f) {
                float sc = exp(tg_max[s] - g_max);
                g_sum  = g_sum  + tg_sum[s] * sc;
                g_out0 = g_out0 + tg_out0[s][lane] * sc;
                if (active_d1) g_out1 = g_out1 + tg_out1[s][lane] * sc;
            }
        }
        *(device float4*)(OUT + b * p.H + h * p.head_dim + d0) = g_out0 / g_sum;
        if (active_d1) *(device float4*)(OUT + b * p.H + h * p.head_dim + d1) = g_out1 / g_sum;
    }
}

kernel void kont_msl_residual_add(
    device float*       X   [[buffer(0)]],
    device const float* DX  [[buffer(1)]],
    constant uint&      len [[buffer(2)]],
    uint gid                [[thread_position_in_grid]])
{
    if (gid < len) {
        X[gid] = X[gid] + DX[gid];
    }
}

kernel void kont_msl_swiglu(
    device float*       HB  [[buffer(0)]],
    device const float* HB2 [[buffer(1)]],
    constant uint&      len [[buffer(2)]],
    uint gid                [[thread_position_in_grid]])
{
    if (gid < len) {
        float g = HB[gid];
        HB[gid] = (g / (1.0f + exp(-g))) * HB2[gid];
    }
}

/* Fused ResidualAdd + 0-ULP RMSNorm (Lean Theorem 12): bit-exact with separate
 * residual_add + rmsnorm_0ulp while halving DRAM passes and eliminating 47 launches. */
kernel void kont_msl_residual_add_rmsnorm_0ulp(
    device float*       X      [[buffer(0)]],
    device const float* Add    [[buffer(1)]],
    device const float* weight [[buffer(2)]],
    device float*       Y      [[buffer(3)]],
    constant RmsParams& p      [[buffer(4)]],
    uint b                     [[threadgroup_position_in_grid]],
    uint tid                   [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    ulong base = ulong(b) * ulong(p.H);
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        float v = X[base + i] + Add[base + i];
        X[base + i] = v;
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = sdata[tid] + sdata[tid + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    for (uint i = tid; i < p.H; i += 256u) {
        Y[base + i] = X[base + i] * inv_rms * weight[i];
    }
}

struct ArgmaxParams {
    uint B;
    uint V;
    uint n_words;
};

kernel void kont_msl_bitset_argmax(
    device const float*    logits     [[buffer(0)]],
    device const uint64_t* mask_words [[buffer(1)]],
    device const uint*     has_mask   [[buffer(2)]],
    device int*            out_tokens [[buffer(3)]],
    constant ArgmaxParams& p          [[buffer(4)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float s_val[256];
    threadgroup int   s_idx[256];

    device const float* row = logits + b * p.V;
    uint masked = has_mask[b];
    device const uint64_t* mw = mask_words + b * p.n_words;

    float best_v = -FLT_MAX;
    int   best_i = 0;
    bool  found  = false;

    for (uint v = tid; v < p.V; v += 256u) {
        bool allowed = true;
        if (masked != 0u) {
            uint64_t w = mw[v >> 6u];
            allowed = ((w >> (v & 63u)) & 1ULL) != 0ULL;
        }
        if (allowed) {
            float val = row[v];
            if (!found || val > best_v || (val == best_v && int(v) < best_i)) {
                best_v = val;
                best_i = int(v);
                found  = true;
            }
        }
    }

    s_val[tid] = found ? best_v : -FLT_MAX;
    s_idx[tid] = found ? best_i : 0x7fffffff;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            float v0 = s_val[tid];
            int   i0 = s_idx[tid];
            float v1 = s_val[tid + stride];
            int   i1 = s_idx[tid + stride];
            bool pick1 = false;
            if (i0 == 0x7fffffff && i1 != 0x7fffffff) {
                pick1 = true;
            } else if (i1 != 0x7fffffff) {
                if (v1 > v0 || (v1 == v0 && i1 < i0)) pick1 = true;
            }
            if (pick1) {
                s_val[tid] = v1;
                s_idx[tid] = i1;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid == 0u) {
        out_tokens[b] = (s_idx[0] == 0x7fffffff) ? 0 : s_idx[0];
    }
}

struct GatherRowsParams { uint K; uint H; };

/* Phase J2 Selective Final-Token Logits Gather (Lean Thm 49): copies K selected
 * rows `src_idx[0..K-1]` from [B, H] into compact [K, H] with exact 0-ULP identity. */
kernel void kont_msl_gather_rows_f32(
    device const float* src     [[buffer(0)]],
    device float*       dst     [[buffer(1)]],
    device const uint*  src_idx [[buffer(2)]],
    constant GatherRowsParams& p [[buffer(3)]],
    uint2 gid [[thread_position_in_grid]]) {
    uint h = gid.x;
    uint k = gid.y;
    if (k >= p.K || h >= p.H) return;
    uint s = src_idx[k];
    dst[k * p.H + h] = src[s * p.H + h];
}
)";

#endif /* KONTINUUM_SHADERS_ATTN_H */
