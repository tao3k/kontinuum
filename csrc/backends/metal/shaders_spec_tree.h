/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIX-1B (ADR-0070): Metal Shading Language (MSL) Kernels for
 * Depth-Parallel Zero-Clone Parent-Indexed Hybrid-SSM + Ancestor-Masked GQA
 * Speculative Tree Execution (`csrc/backends/metal/shaders_spec_tree.h`).
 *
 * Formal Guarantees (`TreeSpecHybridSsmSafety.lean` Theorems 1--5):
 *   1. Read-only base `seq` (ZERO writes to `slab_layer_f32` or KV slabs ->
 *      ZERO 64 MiB SSM branch clones!).
 *   2. Depth-parallel race freedom: all nodes `b` at equal depth `d` run in
 *      parallel, reading from read-only `slab_layer_f32` (`parent < 0`) or
 *      `spec_ring[parent]` (`d - 1`) and writing strictly to disjoint
 *      `spec_ring[b]`.
 *   3. Exact 0-ULP canonical order parity vs CPU Tree & Serial `B=1` decode
 *      across `F32`, `F16`, and `Q8_0` KV dtypes and coupled/decoupled SSM.
 */

#ifndef KONTINUUM_SHADERS_SPEC_TREE_H
#define KONTINUUM_SHADERS_SPEC_TREE_H

static NSString *const kKontinuumMslSpecTreePart = @R"(
struct SpecTreeDepthParams {
    uint  n_depth_nodes;
    uint  base_pos;
    uint  depth_nodes[64];
    int   parents[64];
};

struct SpecTreeGqaParams {
    uint  B;
    uint  q_dim;
    uint  KV;
    uint  n_heads;
    uint  n_kv_heads;
    uint  head_dim;
    uint  tokens_per_block;
    uint  kv_stride_bytes;
    uint  slot_bytes;
    uint  max_blocks_per_seq;
    uint  has_bias;
    uint  rope_neox;
    float rope_theta;
    uint  rope_dim;
    uint  kv_dtype;     /* 0=F32, 1=F16, 4=Q8_0 */
    uint  base_pos;
    ulong ancestor_mask[64];
};

/* 1. Depth-Parallel Zero-Clone Conv1D + SiLU
 *    Grid: (ceil(D_qkv/64), n_depth_nodes, 1), TG: (64, 1, 1) */
kernel void kont_msl_ssm_conv1d_tree_depth_0ulp(
    device const float* qkv_in         [[buffer(0)]],
    device const float* conv_w         [[buffer(1)]],
    device float*       qkv_act        [[buffer(2)]],
    device const float* slab_layer_f32 [[buffer(3)]],
    device const int*   page_table     [[buffer(4)]],
    device float*       spec_ring      [[buffer(5)]],
    device const int*   ssm_slots      [[buffer(6)]],
    constant SsmLayerParams& p         [[buffer(7)]],
    constant SpecTreeDepthParams& tp   [[buffer(8)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]])
{
    uint c  = tgid.x * 64u + tid;
    uint ni = tgid.y;
    if (c >= p.D_qkv || ni >= tp.n_depth_nodes) return;

    uint b   = tp.depth_nodes[ni];
    int  par = tp.parents[b];
    uint hist_taps = (p.d_conv > 1u) ? (p.d_conv - 1u) : 0u;
    float ring[7];

    if (hist_taps > 0u) {
        if (par < 0) {
            if (tp.base_pos == 0u) {
                for (uint t = 0u; t < hist_taps; ++t) ring[t] = 0.0f;
            } else {
                int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b, tp.base_pos, p);
                device const float* src = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32)
                                        + ulong(c) * ulong(hist_taps);
                for (uint t = 0u; t < hist_taps; ++t) ring[t] = src[t];
            }
        } else {
            device const float* src = spec_ring + ulong(par) * ulong(p.ring_row_stride_f32)
                                    + ulong(c) * ulong(hist_taps);
            for (uint t = 0u; t < hist_taps; ++t) ring[t] = src[t];
        }
    }

    float x_cur = qkv_in[ulong(b) * ulong(p.D_qkv) + ulong(c)];
    ulong w_base = ulong(c) * ulong(p.d_conv);
    float acc = 0.0f;
    for (uint t = 0u; t < hist_taps; ++t) acc = fma(ring[t], conv_w[w_base + ulong(t)], acc);
    acc = fma(x_cur, conv_w[w_base + ulong(hist_taps)], acc);

    for (uint t = 0u; t + 1u < hist_taps; ++t) ring[t] = ring[t + 1u];
    if (hist_taps > 0u) ring[hist_taps - 1u] = x_cur;

    qkv_act[ulong(b) * ulong(p.D_qkv) + ulong(c)] = ssm_silu(acc);

    if (hist_taps > 0u) {
        device float* rdst = spec_ring + ulong(b) * ulong(p.ring_row_stride_f32)
                           + ulong(c) * ulong(hist_taps);
        for (uint t = 0u; t < hist_taps; ++t) rdst[t] = ring[t];
    }
}

/* 2. Depth-Parallel Zero-Clone Column-Parallel Gated DeltaNet + Gated RMSNorm
 *    Grid: (ssm_n_heads, n_depth_nodes, 1), TG: (256, 1, 1) */
kernel void kont_msl_ssm_deltanet_tree_depth_0ulp(
    device const float* qkv_act        [[buffer(0)]],
    device const float* z_all          [[buffer(1)]],
    device const float* a_all          [[buffer(2)]],
    device const float* b_all          [[buffer(3)]],
    device const float* a_bias         [[buffer(4)]],
    device const float* norm_w         [[buffer(5)]],
    device float*       o_all          [[buffer(6)]],
    device const float* slab_layer_f32 [[buffer(7)]],
    device const int*   page_table     [[buffer(8)]],
    device float*       spec_ring      [[buffer(9)]],
    device const float* a_scale        [[buffer(10)]],
    device const int*   ssm_slots      [[buffer(11)]],
    constant SsmLayerParams& p         [[buffer(12)]],
    constant SpecTreeDepthParams& tp   [[buffer(13)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]],
    uint2 tg_dim                       [[threads_per_threadgroup]],
    uint  simd_lane                    [[thread_index_in_simdgroup]],
    uint  simd_id                      [[simdgroup_index_in_threadgroup]])
{
    uint h  = tgid.x;
    uint ni = tgid.y;
    if (h >= p.n_heads || ni >= tp.n_depth_nodes) return;

    const uint tg_size = tg_dim.x;
    const uint b   = tp.depth_nodes[ni];
    const int  par = tp.parents[b];
    const uint d_k = p.d_k;
    const uint d_v = p.d_v;

    threadgroup float s_q[128];
    threadgroup float s_k[128];
    threadgroup float s_ro[256];
    threadgroup float s_red_q[8];
    threadgroup float s_red_k[8];
    threadgroup float s_scalars[4];

    const ulong head_s_off = ulong(p.conv_elems) + ulong(h) * ulong(d_k) * ulong(d_v);
    uint k_h = (p.n_k_heads > 0u) ? (h % p.n_k_heads) : h;
    device const float* q_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(k_h) * ulong(d_k);
    device const float* k_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(p.D_k) + ulong(k_h) * ulong(d_k);
    device const float* v_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(2u * p.D_k) + ulong(h) * ulong(d_v);

    float lq = 0.0f, lk = 0.0f;
    for (uint i = tid; i < d_k; i += tg_size) {
        float qv = q_src[i], kv = k_src[i];
        lq += qv * qv; lk += kv * kv;
    }
    lq = simd_sum(lq); lk = simd_sum(lk);
    if (simd_lane == 0u) { s_red_q[simd_id] = lq; s_red_k[simd_id] = lk; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        uint n_sg = tg_size >> 5u;
        float q_ss = 0.0f, k_ss = 0.0f;
        for (uint s = 0u; s < n_sg; ++s) { q_ss += s_red_q[s]; k_ss += s_red_k[s]; }
        float q_sc = (p.q_scale_inv_sqrt != 0u) ? (1.0f / sqrt(float(d_k))) : 1.0f;
        float a_in = a_all[ulong(b) * ulong(p.n_heads) + ulong(h)] + a_bias[h];
        s_scalars[0] = q_sc / sqrt(q_ss + p.rms_eps);
        s_scalars[1] = 1.0f / sqrt(k_ss + p.rms_eps);
        s_scalars[2] = (p.has_a_scale != 0u) ? exp(a_scale[h] * ssm_softplus(a_in)) : ssm_sigmoid(a_in);
        s_scalars[3] = ssm_sigmoid(b_all[ulong(b) * ulong(p.n_heads) + ulong(h)]);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float inv_q = s_scalars[0], inv_k = s_scalars[1], alpha = s_scalars[2], beta = s_scalars[3];
    for (uint i = tid; i < d_k; i += tg_size) { s_q[i] = q_src[i] * inv_q; s_k[i] = k_src[i] * inv_k; }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    device float* rdst_h = spec_ring + ulong(b) * ulong(p.ring_row_stride_f32) + head_s_off;
    device const float* src_h = nullptr;
    device const uchar* src_d128_reg = nullptr;
    if (par < 0 && tp.base_pos > 0u) {
        int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b, tp.base_pos, p);
        if (d_k == 128u && d_v == 128u && p.state_mode != 0u) {
            src_d128_reg = (device const uchar*)(slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32) + ulong(p.conv_elems));
        } else {
            src_h = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32) + head_s_off;
        }
    } else if (par >= 0) {
        src_h = spec_ring + ulong(par) * ulong(p.ring_row_stride_f32) + head_s_off;
    }

    for (uint j = tid; j < d_v; j += tg_size) {
        float col_s[128];
        if (src_d128_reg != nullptr) {
            ssm_d128_load_state(src_d128_reg, h, p.n_heads, 0u, j, p.state_mode, &col_s[0]);
            ssm_d128_load_state(src_d128_reg, h, p.n_heads, 1u, j, p.state_mode, &col_s[64]);
        } else if (src_h != nullptr) {
            for (uint i = 0u; i < d_k; ++i) col_s[i] = src_h[ulong(i) * ulong(d_v) + ulong(j)];
        } else {
            for (uint i = 0u; i < d_k; ++i) col_s[i] = 0.0f;
        }
        float pred = 0.0f;
        for (uint i = 0u; i < d_k; ++i) {
            float sd = alpha * col_s[i];
            col_s[i] = sd;
            pred = fma(sd, s_k[i], pred);
        }
        float delta = beta * (v_src[j] - pred);
        float ro = 0.0f;
        for (uint i = 0u; i < d_k; ++i) {
            float sn = fma(s_k[i], delta, col_s[i]);
            rdst_h[ulong(i) * ulong(d_v) + ulong(j)] = sn;
            ro = fma(sn, s_q[i], ro);
        }
        s_ro[j] = ro;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    float lo = 0.0f;
    for (uint j = tid; j < d_v; j += tg_size) { float rv = s_ro[j]; lo += rv * rv; }
    lo = simd_sum(lo);
    if (simd_lane == 0u) s_red_q[simd_id] = lo;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        uint n_sg = tg_size >> 5u;
        float o_ss = 0.0f;
        for (uint s = 0u; s < n_sg; ++s) o_ss += s_red_q[s];
        s_scalars[0] = 1.0f / sqrt(o_ss / float(d_v) + p.rms_eps);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float inv_rms = s_scalars[0];
    device const float* zh = z_all + ulong(b) * ulong(p.D_v) + ulong(h) * ulong(d_v);
    device float*       oh = o_all + ulong(b) * ulong(p.D_v) + ulong(h) * ulong(d_v);
    for (uint j = tid; j < d_v; j += tg_size) {
        oh[j] = s_ro[j] * inv_rms * norm_w[j] * ssm_silu(zh[j]);
    }
}

/* 3. Tree-Mode Bias + Partial RoPE + Wire-Exact KV Slot Encode into `tree_kv_buf`
 *    Grid: (B, 1, 1), TG: (64, 1, 1) — ZERO writes to `seq`'s paged KV arena! */
kernel void kont_msl_gqa_rope_tree_kv_0ulp(
    device float*       Q           [[buffer(0)]],
    device float*       K           [[buffer(1)]],
    device float*       V           [[buffer(2)]],
    device uchar*       tree_kv_buf [[buffer(3)]],
    device const uint*  positions   [[buffer(4)]],
    device const float* bq          [[buffer(5)]],
    device const float* bk          [[buffer(6)]],
    device const float* bv          [[buffer(7)]],
    constant SpecTreeGqaParams& p   [[buffer(8)]],
    uint2 tgid                      [[threadgroup_position_in_grid]],
    uint  tid                       [[thread_index_in_threadgroup]],
    uint2 tg_dim                    [[threads_per_threadgroup]])
{
    uint b = tgid.x;
    if (b >= p.B) return;
    uint pos = positions[b];
    uint half_hd = p.head_dim >> 1u;
    uint rdim    = (p.rope_dim > 0u && p.rope_dim < p.head_dim) ? p.rope_dim : p.head_dim;
    uint half_rd = rdim >> 1u;

    for (uint pair_idx = tid; pair_idx < p.n_heads * half_hd; pair_idx += tg_dim.x) {
        uint h = pair_idx / half_hd, i = pair_idx % half_hd;
        uint qbase = b * p.q_dim + h * p.head_dim, qbi = h * p.head_dim;
        if (i < half_rd) {
            uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            uint d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float angle = float(pos) / pow(p.rope_theta, float(i << 1u) / float(rdim));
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
    for (uint pair_idx = tid; pair_idx < p.n_kv_heads * half_hd; pair_idx += tg_dim.x) {
        uint kvh = pair_idx / half_hd, i = pair_idx % half_hd;
        uint kbase = b * p.KV + kvh * p.head_dim, kbi = kvh * p.head_dim;
        if (i < half_rd) {
            uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
            uint d1 = (p.rope_neox != 0u) ? (i + half_rd) : (d0 + 1u);
            float angle = float(pos) / pow(p.rope_theta, float(i << 1u) / float(rdim));
            float c = cos(angle), s = sin(angle);
            float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
            float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
            K[kbase + d0] = k0 * c - k1 * s;
            K[kbase + d1] = k0 * s + k1 * c;
        } else if (p.has_bias != 0u) {
            uint d0 = rdim + ((i - half_rd) << 1u);
            K[kbase + d0]      += bk[kbi + d0];
            K[kbase + d0 + 1u] += bk[kbi + d0 + 1u];
        }
    }
    if (p.has_bias != 0u) {
        for (uint i = tid; i < p.KV; i += tg_dim.x) V[b * p.KV + i] += bv[i];
    }
    threadgroup_barrier(mem_flags::mem_device);

    device uchar* sp = tree_kv_buf + ulong(b) * ulong(p.slot_bytes);
    device const float* kb = K + ulong(b) * ulong(p.KV);
    device const float* vb = V + ulong(b) * ulong(p.KV);
    if (p.kv_dtype == 4u) {
        uint ng = p.KV >> 5u;
        device char* k_qs = (device char*)sp;
        device char* v_qs = (device char*)(sp + ulong(p.KV));
        device half* k_sc = (device half*)(sp + 2ul * ulong(p.KV));
        device half* v_sc = (device half*)(sp + 2ul * ulong(p.KV) + 2ul * ulong(ng));
        for (uint g = tid; g < ng; g += tg_dim.x) {
            float amk = 0.0f, amv = 0.0f;
            for (uint i = 0u; i < 32u; ++i) {
                amk = fmax(amk, fabs(kb[g * 32u + i]));
                amv = fmax(amv, fabs(vb[g * 32u + i]));
            }
            half hk = half(amk / 127.0f), hv = half(amv / 127.0f);
            k_sc[g] = hk; v_sc[g] = hv;
            float ik = (float(hk) > 0.0f) ? (1.0f / float(hk)) : 0.0f;
            float iv = (float(hv) > 0.0f) ? (1.0f / float(hv)) : 0.0f;
            for (uint i = 0u; i < 32u; ++i) {
                k_qs[g * 32u + i] = char(int(clamp(rint(kb[g * 32u + i] * ik), -127.0f, 127.0f)));
                v_qs[g * 32u + i] = char(int(clamp(rint(vb[g * 32u + i] * iv), -127.0f, 127.0f)));
            }
        }
    } else if (p.kv_dtype == 1u) {
        device half* kd = (device half*)sp;
        device half* vd = kd + p.KV;
        for (uint i = tid; i < p.KV; i += tg_dim.x) { kd[i] = half(kb[i]); vd[i] = half(vb[i]); }
    } else {
        device float* kd = (device float*)sp;
        device float* vd = kd + p.KV;
        for (uint i = tid; i < p.KV; i += tg_dim.x) { kd[i] = kb[i]; vd[i] = vb[i]; }
    }
}

inline float msl_tree_kv_dot(device const uchar* sp, device const float* qh,
                             uint kvh, uint hd, uint KV, uint kv_dt) {
    float acc = 0.0f;
    if (kv_dt == 4u) {
        device const char* k_qs = (device const char*)sp + ulong(kvh) * ulong(hd);
        device const half* k_sc = (device const half*)(sp + 2ul * ulong(KV)) + ulong(kvh * (hd >> 5u));
        for (uint g = 0u; g < (hd >> 5u); ++g) {
            float sc = float(k_sc[g]);
            for (uint i = 0u; i < 32u; ++i) acc = fma(qh[g * 32u + i], float(k_qs[g * 32u + i]) * sc, acc);
        }
    } else if (kv_dt == 1u) {
        device const half* kh = (device const half*)sp + ulong(kvh) * ulong(hd);
        for (uint i = 0u; i < hd; ++i) acc = fma(qh[i], float(kh[i]), acc);
    } else {
        device const float* kh = (device const float*)sp + ulong(kvh) * ulong(hd);
        for (uint i = 0u; i < hd; ++i) acc = fma(qh[i], kh[i], acc);
    }
    return acc;
}

inline float msl_tree_kv_v_elem(device const uchar* sp, uint kvh, uint d, uint hd, uint KV, uint kv_dt) {
    if (kv_dt == 4u) {
        uint ng = KV >> 5u;
        device const char* v_qs = (device const char*)(sp + ulong(KV)) + ulong(kvh) * ulong(hd);
        device const half* v_sc = (device const half*)(sp + 2ul * ulong(KV) + 2ul * ulong(ng)) + ulong(kvh * (hd >> 5u));
        return float(v_qs[d]) * float(v_sc[d >> 5u]);
    } else if (kv_dt == 1u) {
        device const half* vh = (device const half*)sp + ulong(KV) + ulong(kvh) * ulong(hd);
        return float(vh[d]);
    }
    device const float* vh = (device const float*)sp + ulong(KV) + ulong(kvh) * ulong(hd);
    return vh[d];
}

/* 4. Ancestor-Masked GQA Tree Attention (Read-Only Prefix KV + Causal Tree Ancestors)
 *    Grid: (n_heads, B, 1), TG: (min(256, head_dim), 1, 1) */
kernel void kont_msl_gqa_tree_attend_0ulp(
    device const float* Q           [[buffer(0)]],
    device const uchar* kv_slab     [[buffer(1)]],
    device const uchar* tree_kv_buf [[buffer(2)]],
    device const int*   page_table  [[buffer(3)]],
    device float*       O           [[buffer(4)]],
    constant SpecTreeGqaParams& p   [[buffer(5)]],
    uint2 tgid                      [[threadgroup_position_in_grid]],
    uint  tid                       [[thread_index_in_threadgroup]],
    uint2 tg_dim                    [[threads_per_threadgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (h >= p.n_heads || b >= p.B) return;

    const uint hd = p.head_dim;
    const uint kvh = h / (p.n_heads / p.n_kv_heads);
    const float inv_sq = 1.0f / sqrt(float(hd));
    device const float* qh = Q + ulong(b) * ulong(p.q_dim) + ulong(h) * ulong(hd);
    device float* oh = O + ulong(b) * ulong(p.q_dim) + ulong(h) * ulong(hd);
    const ulong amask = p.ancestor_mask[b];

    /* Online numerically-exact two-pass softmax over read-only prefix + causal ancestors */
    float max_s = -FLT_MAX;
    for (uint t = 0u; t < p.base_pos; ++t) {
        int bid = page_table[b * p.max_blocks_per_seq + (t / p.tokens_per_block)];
        device const uchar* sp = kv_slab + ulong(bid) * ulong(p.kv_stride_bytes) + ulong(t % p.tokens_per_block) * ulong(p.slot_bytes);
        max_s = fmax(max_s, msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq);
    }
    for (uint j = 0u; j <= b; ++j) {
        if (((amask >> j) & 1ul) == 0ul) continue;
        device const uchar* sp = tree_kv_buf + ulong(j) * ulong(p.slot_bytes);
        max_s = fmax(max_s, msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq);
    }

    float sum_e = 0.0f;
    for (uint t = 0u; t < p.base_pos; ++t) {
        int bid = page_table[b * p.max_blocks_per_seq + (t / p.tokens_per_block)];
        device const uchar* sp = kv_slab + ulong(bid) * ulong(p.kv_stride_bytes) + ulong(t % p.tokens_per_block) * ulong(p.slot_bytes);
        sum_e += exp(msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq - max_s);
    }
    for (uint j = 0u; j <= b; ++j) {
        if (((amask >> j) & 1ul) == 0ul) continue;
        device const uchar* sp = tree_kv_buf + ulong(j) * ulong(p.slot_bytes);
        sum_e += exp(msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq - max_s);
    }
    float inv_sum = 1.0f / sum_e;

    for (uint d = tid; d < hd; d += tg_dim.x) {
        float acc = 0.0f;
        for (uint t = 0u; t < p.base_pos; ++t) {
            int bid = page_table[b * p.max_blocks_per_seq + (t / p.tokens_per_block)];
            device const uchar* sp = kv_slab + ulong(bid) * ulong(p.kv_stride_bytes) + ulong(t % p.tokens_per_block) * ulong(p.slot_bytes);
            float w = exp(msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq - max_s) * inv_sum;
            acc = fma(w, msl_tree_kv_v_elem(sp, kvh, d, hd, p.KV, p.kv_dtype), acc);
        }
        for (uint j = 0u; j <= b; ++j) {
            if (((amask >> j) & 1ul) == 0ul) continue;
            device const uchar* sp = tree_kv_buf + ulong(j) * ulong(p.slot_bytes);
            float w = exp(msl_tree_kv_dot(sp, qh, kvh, hd, p.KV, p.kv_dtype) * inv_sq - max_s) * inv_sum;
            acc = fma(w, msl_tree_kv_v_elem(sp, kvh, d, hd, p.KV, p.kv_dtype), acc);
        }
        oh[d] = acc;
    }
}
)";

#endif /* KONTINUUM_SHADERS_SPEC_TREE_H */
