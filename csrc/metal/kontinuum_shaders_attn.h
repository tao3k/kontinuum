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
    uint  block_stride_floats;
    uint  max_blocks_per_seq;
    uint  has_bias;
    uint  rope_neox;
    float rope_theta;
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
    uint q_total_pairs = p.n_heads * half_hd;
    if (pair_idx < q_total_pairs) {
        uint h = pair_idx / half_hd;
        uint i = pair_idx % half_hd;
        uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
        uint d1 = (p.rope_neox != 0u) ? (i + half_hd) : (d0 + 1u);
        float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(p.head_dim));
        float angle = float(pos) * freq;
        float c = cos(angle);
        float s = sin(angle);
        uint qbase = b * p.H + h * p.head_dim;
        uint qbi   = h * p.head_dim;
        float v0 = Q[qbase + d0] + ((p.has_bias != 0u) ? bq[qbi + d0] : 0.0f);
        float v1 = Q[qbase + d1] + ((p.has_bias != 0u) ? bq[qbi + d1] : 0.0f);
        Q[qbase + d0] = v0 * c - v1 * s;
        Q[qbase + d1] = v0 * s + v1 * c;
    }

    uint kv_total_pairs = p.n_kv_heads * half_hd;
    if (pair_idx < kv_total_pairs) {
        uint kvh = pair_idx / half_hd;
        uint i   = pair_idx % half_hd;
        uint d0  = (p.rope_neox != 0u) ? i : (i << 1u);
        uint d1  = (p.rope_neox != 0u) ? (i + half_hd) : (d0 + 1u);
        float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(p.head_dim));
        float angle = float(pos) * freq;
        float c = cos(angle);
        float s = sin(angle);
        uint kbase = b * p.KV + kvh * p.head_dim;
        uint kbi   = kvh * p.head_dim;
        float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
        float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
        float rk0 = k0 * c - k1 * s;
        float rk1 = k0 * s + k1 * c;
        K[kbase + d0] = rk0;
        K[kbase + d1] = rk1;

        uint blk_idx  = pos / p.tokens_per_block;
        uint blk_slot = pos % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];

        ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
        ulong per_slot  = 2ul * ulong(p.KV);
        ulong base = ulong(bid) * ulong(p.block_stride_floats)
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

    threadgroup float sg_sum[2][4];
    uint sg_id   = tid >> 5u;
    uint lane_id = tid & 31u;
    float q_val = (tid < p.head_dim) ? Q[q_base + tid] : 0.0f;
    float out_acc = 0.0f;
    float running_max = -FLT_MAX;
    float running_sum = 0.0f;

    for (uint t = 0u; t <= pos; ++t) {
        uint blk_idx  = t / p.tokens_per_block;
        uint blk_slot = t % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong kv_base = ulong(bid) * ulong(p.block_stride_floats)
                      + ulong(p.layer) * per_layer
                      + ulong(blk_slot) * per_slot;
        ulong k_off = kv_base + ulong(kvh) * ulong(p.head_dim);
        ulong v_off = kv_base + ulong(p.KV) + ulong(kvh) * ulong(p.head_dim);

        float prod = (tid < p.head_dim) ? (q_val * slab_mem[k_off + ulong(tid)]) : 0.0f;
        prod += simd_shuffle_down(prod, 16);
        prod += simd_shuffle_down(prod, 8);
        prod += simd_shuffle_down(prod, 4);
        prod += simd_shuffle_down(prod, 2);
        prod += simd_shuffle_down(prod, 1);

        uint buf_sel = t & 1u;
        if (lane_id == 0u) {
            sg_sum[buf_sel][sg_id] = prod;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        float dot = (sg_sum[buf_sel][0] + sg_sum[buf_sel][1])
                  + (sg_sum[buf_sel][2] + sg_sum[buf_sel][3]);
        float score = dot * inv_sqrt_hd;
        float new_max = (score > running_max) ? score : running_max;
        float scale_old = (running_sum == 0.0f) ? 0.0f : exp(running_max - new_max);
        float weight_t  = exp(score - new_max);
        running_sum = running_sum * scale_old + weight_t;
        running_max = new_max;

        if (tid < p.head_dim) {
            out_acc = out_acc * scale_old + weight_t * slab_mem[v_off + ulong(tid)];
        }
    }

    if (tid < p.head_dim) {
        OUT[b * p.H + h * p.head_dim + tid] = out_acc / running_sum;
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
)";

#endif /* KONTINUUM_SHADERS_ATTN_H */
