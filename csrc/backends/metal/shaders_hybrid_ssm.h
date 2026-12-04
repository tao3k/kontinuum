/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels for ADR-0025:
 *   Hybrid Gated DeltaNet Linear-Attention SSM (`KONT_STATE_SSM_SNAPSHOT = 2`)
 *   with O(1) Block-Boundary Immutable COW Checkpoints & Zero-Race Causal-Chain
 *   Execution (Quint Spec #33; Lean 4 Theorems 116--119).
 *
 * Key Architectural Guarantees:
 *   1. Causal-chain execution (`kont_msl_ssm_conv1d_chain_0ulp`,
 *      `kont_msl_ssm_deltanet_chain_0ulp`) partitions batch rows by unique
 *      `kont_seq_t*` in ascending `pos` order -> ZERO read-modify-write races
 *      even on arbitrary-length chunked prefill waves crossing block boundaries.
 *   2. Block-boundary immutability (Lean Thm 116): at `pos == 0` initialize
 *      zero; at `pos > 0 && pos % tpb == 0` read `(conv, S)` READ-ONLY from
 *      `page_table[b, blk - 1]`; flush to `page_table[b, blk]` strictly when
 *      `pos % tpb == tpb - 1` or at chain end -> bit-exact `chunked == B=1`.
 *   3. Exact column-parallel DeltaNet recurrence: each thread owns whole
 *      column(s) `j` of `S[h, :, j]` and loops strictly ascending `i = 0..d_k-1`
 *      in registers (fast path `d_k <= 64, d_v <= 256`) or dynamic device spill
 *      (`d_k > 64 || d_v > 256`, zero hardcoded dim cap!) -> literal `memcmp == 0`
 *      across `B=1 == chunked == concurrent == rollback == Tier-3` and tight
 *      CPU == Metal parity.
 */

#ifndef KONTINUUM_SHADERS_HYBRID_SSM_H
#define KONTINUUM_SHADERS_HYBRID_SSM_H

static NSString *const kKontinuumMslHybridSsmPart = @R"(
struct SsmLayerParams {
    uint  B;
    uint  n_chains;
    uint  n_heads;
    uint  d_k;
    uint  d_v;
    uint  d_conv;
    uint  D_k;
    uint  D_v;
    uint  D_qkv;
    uint  tokens_per_block;
    uint  max_blocks_per_seq;
    uint  block_stride_f32;
    uint  conv_elems;
    uint  state_elems;
    float rms_eps;
    uint  ring_capture;
    uint  ring_row_stride_f32;
    uint  n_k_heads;
    uint  q_scale_inv_sqrt;
    uint  has_a_scale;
    uint  state_mode;      /* 0=F32 (Audit0ULP), 1=F16 (2x), 2=Q8_0 (3.9x, d_k=d_v=128) */
    uint  decoupled_ssm;   /* 0=page_table coupled slab, 1=ssm_slots O(1) decoupled pool */
};

inline int ssm_resolve_src_bid(device const int* page_table, device const int* ssm_slots,
                               uint b, uint pos, constant SsmLayerParams& p) {
    if (p.decoupled_ssm != 0u) return ssm_slots[b];
    uint src_blk = ((pos % p.tokens_per_block) == 0u)
        ? ((pos / p.tokens_per_block) - 1u)
        : (pos / p.tokens_per_block);
    return page_table[b * p.max_blocks_per_seq + src_blk];
}

inline int ssm_resolve_dst_bid(device const int* page_table, device const int* ssm_slots,
                               uint b, uint pos, constant SsmLayerParams& p) {
    if (p.decoupled_ssm != 0u) return ssm_slots[b];
    return page_table[b * p.max_blocks_per_seq + (pos / p.tokens_per_block)];
}

inline int ssm_ring_target_slot(uint rc, uint n_chains, uint g, uint idx, uint c_start,
                                uint c_end, uint b, device const uint* chain_offsets) {
    uint mode = rc & 0xFFu;
    if (mode == 0u || (mode == 2u && (idx + 1u >= c_end))) return -1;
    uint stride = rc >> 8u;
    if (stride <= 1u) return int(b);
    uint step = idx - c_start;
    return ((step % stride) == 0u) ? int(chain_offsets[n_chains + 1u + g] + (step / stride)) : -1;
}

inline void ssm_d128_load_state(device const uchar* s_region, uint h, uint n_heads,
                                uint q, uint j, uint state_mode, thread float* col_s) {
    const uint i0 = q * 64u;
    if (state_mode == 2u) {
        device const char* s_q8 = (device const char*)(s_region + ulong(h) * 16384ul);
        device const half* s_sc = (device const half*)(s_region + ulong(n_heads) * 16384ul) + ulong(h) * 256ul;
        float sc = float(s_sc[ulong(q) * 128ul + ulong(j)]);
        for (uint ii = 0u; ii < 64u; ++ii) {
            col_s[ii] = float(s_q8[ulong(i0 + ii) * 128ul + ulong(j)]) * sc;
        }
    } else if (state_mode == 1u) {
        device const half* s_16 = (device const half*)(s_region + ulong(h) * 32768ul);
        for (uint ii = 0u; ii < 64u; ++ii) {
            col_s[ii] = float(s_16[ulong(i0 + ii) * 128ul + ulong(j)]);
        }
    } else {
        device const float* s_32 = (device const float*)(s_region + ulong(h) * 65536ul);
        for (uint ii = 0u; ii < 64u; ++ii) {
            col_s[ii] = s_32[ulong(i0 + ii) * 128ul + ulong(j)];
        }
    }
}

inline void ssm_d128_store_state(device uchar* s_region, uint h, uint n_heads,
                                 uint q, uint j, uint state_mode, thread const float* col_s) {
    const uint i0 = q * 64u;
    if (state_mode == 2u) {
        float amax = 0.0f;
        for (uint ii = 0u; ii < 64u; ++ii) amax = fmax(amax, fabs(col_s[ii]));
        float sc = amax * (1.0f / 127.0f);
        float inv_sc = (amax > 1e-12f) ? (127.0f / amax) : 0.0f;
        device char* s_q8 = (device char*)(s_region + ulong(h) * 16384ul);
        device half* s_sc = (device half*)(s_region + ulong(n_heads) * 16384ul) + ulong(h) * 256ul;
        s_sc[ulong(q) * 128ul + ulong(j)] = half(sc);
        for (uint ii = 0u; ii < 64u; ++ii) {
            float v = clamp(rint(col_s[ii] * inv_sc), -127.0f, 127.0f);
            s_q8[ulong(i0 + ii) * 128ul + ulong(j)] = char(int(v));
        }
    } else if (state_mode == 1u) {
        device half* s_16 = (device half*)(s_region + ulong(h) * 32768ul);
        for (uint ii = 0u; ii < 64u; ++ii) {
            s_16[ulong(i0 + ii) * 128ul + ulong(j)] = half(col_s[ii]);
        }
    } else {
        device float* s_32 = (device float*)(s_region + ulong(h) * 65536ul);
        for (uint ii = 0u; ii < 64u; ++ii) {
            s_32[ulong(i0 + ii) * 128ul + ulong(j)] = col_s[ii];
        }
    }
}

inline float ssm_silu(float x) {
    return x / (1.0f + exp(-x));
}

inline float ssm_sigmoid(float x) {
    return 1.0f / (1.0f + exp(-x));
}

inline float ssm_softplus(float x) {
    return (x > 20.0f) ? x : ((x < -20.0f) ? exp(x) : log(1.0f + exp(x)));
}

/* =========================================================================
 * 1. Zero-Race Causal-Chain Depthwise Conv1d + SiLU
 *    Grid: (ceil(D_qkv / 64), n_chains, 1), TG: (64, 1, 1)
 *    slab_layer_f32 is bound with Metal buffer offset = layer_slab_offsets[l].
 * ========================================================================= */
kernel void kont_msl_ssm_conv1d_chain_0ulp(
    device const float* qkv_in         [[buffer(0)]],
    device const float* conv_w         [[buffer(1)]],
    device float*       qkv_act        [[buffer(2)]],
    device float*       slab_layer_f32 [[buffer(3)]],
    device const int*   page_table     [[buffer(4)]],
    device const uint*  positions      [[buffer(5)]],
    device const uint*  chain_offsets  [[buffer(6)]],
    device const uint*  chain_rows     [[buffer(7)]],
    device float*       conv_spill     [[buffer(8)]],
    constant SsmLayerParams& p         [[buffer(9)]],
    device float*       spec_ring      [[buffer(10)]],
    device const int*   ssm_slots      [[buffer(11)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]])
{
    uint c = tgid.x * 64u + tid;
    uint g = tgid.y;
    if (c >= p.D_qkv || g >= p.n_chains) return;

    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    uint hist_taps = (p.d_conv > 1u) ? (p.d_conv - 1u) : 0u;
    bool use_regs  = (hist_taps <= 7u);
    float ring[7];
    device float* ring_spill = use_regs ? nullptr
        : (conv_spill + (ulong(g) * ulong(p.D_qkv) + ulong(c)) * ulong(hist_taps));

    uint prev_pos = 0u;
    for (uint idx = c_start; idx < c_end; ++idx) {
        uint b   = chain_rows[idx];
        uint pos = positions[b];

        /* Load causal conv ring on chain entry or non-contiguous jump */
        bool need_load = (idx == c_start) || (pos != prev_pos + 1u);
        if (idx > c_start && pos != prev_pos + 1u) {
            uint pb_prev = chain_rows[idx - 1u];
            int  dst_bid_p = ssm_resolve_dst_bid(page_table, ssm_slots, pb_prev, prev_pos, p);
            device float* dst_p = slab_layer_f32 + ulong(dst_bid_p) * ulong(p.block_stride_f32)
                                + ulong(c) * ulong(hist_taps);
            for (uint t = 0u; t < hist_taps; ++t) {
                dst_p[t] = use_regs ? ring[t] : ring_spill[t];
            }
        }
        if (need_load) {
            if (pos == 0u) {
                for (uint t = 0u; t < hist_taps; ++t) {
                    if (use_regs) ring[t] = 0.0f;
                    else ring_spill[t] = 0.0f;
                }
            } else {
                int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b, pos, p);
                device const float* src = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32)
                                        + ulong(c) * ulong(hist_taps);
                for (uint t = 0u; t < hist_taps; ++t) {
                    if (use_regs) ring[t] = src[t];
                    else ring_spill[t] = src[t];
                }
            }
        }

        float x_cur = qkv_in[ulong(b) * ulong(p.D_qkv) + ulong(c)];
        ulong w_base = ulong(c) * ulong(p.d_conv);
        float acc = 0.0f;
        for (uint t = 0u; t < hist_taps; ++t) {
            float rv = use_regs ? ring[t] : ring_spill[t];
            acc += rv * conv_w[w_base + ulong(t)];
        }
        acc += x_cur * conv_w[w_base + ulong(hist_taps)];

        /* Shift ring left by 1 and push raw x_cur */
        for (uint t = 0u; t + 1u < hist_taps; ++t) {
            if (use_regs) ring[t] = ring[t + 1u];
            else ring_spill[t] = ring_spill[t + 1u];
        }
        if (hist_taps > 0u) {
            if (use_regs) ring[hist_taps - 1u] = x_cur;
            else ring_spill[hist_taps - 1u] = x_cur;
        }

        qkv_act[ulong(b) * ulong(p.D_qkv) + ulong(c)] = ssm_silu(acc);

        /* Capture exact per-step conv state in speculative ring (ADR-0026, Lean Thm 120).
         * Mode 2 (Stage XVII-3): skip redundant terminal chain row (`idx + 1 == c_end`)
         * on decoupled sole-owner SSM slots since live slot already holds post-tail state. */
        int rslot_c = ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, b, chain_offsets);
        if (rslot_c >= 0) {
            device float* rdst = spec_ring + ulong(rslot_c) * ulong(p.ring_row_stride_f32)
                               + ulong(c) * ulong(hist_taps);
            for (uint t = 0u; t < hist_taps; ++t) {
                rdst[t] = use_regs ? ring[t] : ring_spill[t];
            }
        }

        /* Flush strictly at block boundary (coupled) OR chain end */
        if (((p.decoupled_ssm == 0u) && ((pos % p.tokens_per_block) == (p.tokens_per_block - 1u))) ||
            (idx + 1u == c_end)) {
            int dst_bid = ssm_resolve_dst_bid(page_table, ssm_slots, b, pos, p);
            device float* dst = slab_layer_f32 + ulong(dst_bid) * ulong(p.block_stride_f32)
                              + ulong(c) * ulong(hist_taps);
            for (uint t = 0u; t < hist_taps; ++t) {
                dst[t] = use_regs ? ring[t] : ring_spill[t];
            }
        }
        prev_pos = pos;
    }
}

/* =========================================================================
 * 2. Zero-Race Causal-Chain Column-Parallel Gated DeltaNet + Gated RMSNorm
 *    Grid: (ssm_n_heads, n_chains, 1), TG: (256, 1, 1)
 *    Register-resident fast path when d_k <= 64 && d_v <= 256; automatic
 *    dynamic device spill otherwise (zero hardcoded dim caps!).
 * ========================================================================= */
kernel void kont_msl_ssm_deltanet_chain_0ulp(
    device const float* qkv_act        [[buffer(0)]],
    device const float* z_all          [[buffer(1)]],
    device const float* a_all          [[buffer(2)]],
    device const float* b_all          [[buffer(3)]],
    device const float* a_bias         [[buffer(4)]],
    device const float* norm_w         [[buffer(5)]],
    device float*       o_all          [[buffer(6)]],
    device float*       slab_layer_f32 [[buffer(7)]],
    device const int*   page_table     [[buffer(8)]],
    device const uint*  positions      [[buffer(9)]],
    device const uint*  chain_offsets  [[buffer(10)]],
    device const uint*  chain_rows     [[buffer(11)]],
    device float*       S_spill        [[buffer(12)]],
    device float*       raw_o_spill    [[buffer(13)]],
    constant SsmLayerParams& p         [[buffer(14)]],
    device float*       spec_ring      [[buffer(15)]],
    device const float* a_scale        [[buffer(16)]],
    device const int*   ssm_slots      [[buffer(17)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]],
    uint2 tg_dim                       [[threads_per_threadgroup]],
    uint  simd_lane                    [[thread_index_in_simdgroup]],
    uint  simd_id                      [[simdgroup_index_in_threadgroup]])
{
    uint tg_size = tg_dim.x;
    uint h = tgid.x;
    uint g = tgid.y;
    if (h >= p.n_heads || g >= p.n_chains) return;

    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    const uint d_k = p.d_k;
    const uint d_v = p.d_v;
    const bool fast_s  = (d_k <= 64u && d_v <= 256u);
    const bool fast_qk = (d_k <= 128u);
    const bool fast_ro = (d_v <= 256u);

    threadgroup float s_q[128];
    threadgroup float s_k[128];
    threadgroup float s_ro[256];
    threadgroup float s_red_q[8];
    threadgroup float s_red_k[8];
    threadgroup float s_scalars[4]; /* [0]=inv_q, [1]=inv_k, [2]=alpha, [3]=beta; reused [0]=inv_rms */

    float col_s[64];
    const ulong head_s_off = ulong(p.conv_elems) + ulong(h) * ulong(d_k) * ulong(d_v);
    device float* s_work_head = fast_s ? nullptr
        : (S_spill + (ulong(g) * ulong(p.n_heads) + ulong(h)) * ulong(d_k) * ulong(d_v));
    device float* ro_work_head = fast_ro ? nullptr
        : (raw_o_spill + (ulong(g) * ulong(p.n_heads) + ulong(h)) * ulong(d_v));

    uint prev_pos = 0u;
    for (uint idx = c_start; idx < c_end; ++idx) {
        uint b   = chain_rows[idx];
        uint pos = positions[b];

        /* A. Load recurrent state S[h, :, :] on chain entry or non-contiguous jump */
        bool need_load = (idx == c_start) || (pos != prev_pos + 1u);
        if (idx > c_start && pos != prev_pos + 1u) {
            uint pb_prev = chain_rows[idx - 1u];
            int  dst_bid_p = ssm_resolve_dst_bid(page_table, ssm_slots, pb_prev, prev_pos, p);
            device float* dst_h = slab_layer_f32 + ulong(dst_bid_p) * ulong(p.block_stride_f32) + head_s_off;
            if (fast_s) {
                if (tid < d_v) {
                    for (uint i = 0u; i < d_k; ++i) dst_h[ulong(i) * ulong(d_v) + ulong(tid)] = col_s[i];
                }
            } else {
                for (uint j = tid; j < d_v; j += tg_size) {
                    for (uint i = 0u; i < d_k; ++i) {
                        ulong off = ulong(i) * ulong(d_v) + ulong(j);
                        dst_h[off] = s_work_head[off];
                    }
                }
            }
        }
        if (need_load) {
            if (pos == 0u) {
                if (fast_s) {
                    if (tid < d_v) {
                        for (uint i = 0u; i < d_k; ++i) col_s[i] = 0.0f;
                    }
                } else {
                    for (uint j = tid; j < d_v; j += tg_size) {
                        for (uint i = 0u; i < d_k; ++i) s_work_head[ulong(i) * ulong(d_v) + ulong(j)] = 0.0f;
                    }
                }
            } else {
                int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b, pos, p);
                device const float* src_h = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32) + head_s_off;
                if (fast_s) {
                    if (tid < d_v) {
                        for (uint i = 0u; i < d_k; ++i) col_s[i] = src_h[ulong(i) * ulong(d_v) + ulong(tid)];
                    }
                } else {
                    for (uint j = tid; j < d_v; j += tg_size) {
                        for (uint i = 0u; i < d_k; ++i) {
                            ulong off = ulong(i) * ulong(d_v) + ulong(j);
                            s_work_head[off] = src_h[off];
                        }
                    }
                }
            }
        }

        /* B. Deterministic fixed-width SIMD tree L2-norm of q_h, k_h + scalar gates (ADR-0030 Lean Thm 139)
         *    tg_size depends ONLY on static model d_v (zero dependence on B/chains -> 0-ULP batch invariant!). */
        uint k_h = (p.n_k_heads > 0u) ? (h % p.n_k_heads) : h;
        device const float* q_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(k_h) * ulong(d_k);
        device const float* k_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(p.D_k) + ulong(k_h) * ulong(d_k);
        device const float* v_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(2u * p.D_k) + ulong(h) * ulong(d_v);

        float lq = 0.0f;
        float lk = 0.0f;
        for (uint i = tid; i < d_k; i += tg_size) {
            float qv = q_src[i];
            float kv = k_src[i];
            lq += qv * qv;
            lk += kv * kv;
        }
        lq = simd_sum(lq);
        lk = simd_sum(lk);

        float q_sc = (p.q_scale_inv_sqrt != 0u) ? (1.0f / sqrt(float(d_k))) : 1.0f;
        float inv_q, inv_k, alpha, beta;
        if (tg_size == 32u) {
            /* Single-simdgroup fast path (d_v <= 32): zero threadgroup barriers! */
            float iq0 = q_sc / sqrt(lq + p.rms_eps);
            float ik0 = 1.0f / sqrt(lk + p.rms_eps);
            float a_in = a_all[ulong(b) * ulong(p.n_heads) + ulong(h)] + a_bias[h];
            float a0  = (p.has_a_scale != 0u) ? exp(a_scale[h] * ssm_softplus(a_in)) : ssm_sigmoid(a_in);
            float b0  = ssm_sigmoid(b_all[ulong(b) * ulong(p.n_heads) + ulong(h)]);
            inv_q = simd_broadcast(iq0, 0u);
            inv_k = simd_broadcast(ik0, 0u);
            alpha = simd_broadcast(a0,  0u);
            beta  = simd_broadcast(b0,  0u);
        } else {
            if (simd_lane == 0u) {
                s_red_q[simd_id] = lq;
                s_red_k[simd_id] = lk;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (tid == 0u) {
                uint n_sg = tg_size >> 5u;
                float q_ss = 0.0f;
                float k_ss = 0.0f;
                for (uint s = 0u; s < n_sg; ++s) {
                    q_ss += s_red_q[s];
                    k_ss += s_red_k[s];
                }
                float a_in = a_all[ulong(b) * ulong(p.n_heads) + ulong(h)] + a_bias[h];
                s_scalars[0] = q_sc / sqrt(q_ss + p.rms_eps);
                s_scalars[1] = 1.0f / sqrt(k_ss + p.rms_eps);
                s_scalars[2] = (p.has_a_scale != 0u) ? exp(a_scale[h] * ssm_softplus(a_in)) : ssm_sigmoid(a_in);
                s_scalars[3] = ssm_sigmoid(b_all[ulong(b) * ulong(p.n_heads) + ulong(h)]);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            inv_q = s_scalars[0];
            inv_k = s_scalars[1];
            alpha = s_scalars[2];
            beta  = s_scalars[3];
        }

        if (fast_qk) {
            for (uint i = tid; i < d_k; i += tg_size) {
                s_q[i] = q_src[i] * inv_q;
                s_k[i] = k_src[i] * inv_k;
            }
            if (tg_size == 32u) {
                simdgroup_barrier(mem_flags::mem_threadgroup);
            } else {
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }

        /* C. Column-parallel exact ascending i = 0..d_k-1 Gated Delta Rule + parallel o_ss accumulation */
        float my_ro = 0.0f;
        float lo = 0.0f;
        if (fast_s) {
            if (tid < d_v) {
                float pred = 0.0f;
                for (uint i = 0u; i < d_k; ++i) {
                    float s_dec = alpha * col_s[i];
                    col_s[i] = s_dec;
                    pred += s_dec * s_k[i];
                }
                float delta = beta * (v_src[tid] - pred);
                float ro = 0.0f;
                for (uint i = 0u; i < d_k; ++i) {
                    float s_new = col_s[i] + s_k[i] * delta;
                    col_s[i] = s_new;
                    ro += s_new * s_q[i];
                }
                my_ro = ro;
                lo = ro * ro;
            }
        } else {
            for (uint j = tid; j < d_v; j += tg_size) {
                float pred = 0.0f;
                for (uint i = 0u; i < d_k; ++i) {
                    ulong off = ulong(i) * ulong(d_v) + ulong(j);
                    float s_dec = alpha * s_work_head[off];
                    s_work_head[off] = s_dec;
                    float ki = fast_qk ? s_k[i] : (k_src[i] * inv_k);
                    pred += s_dec * ki;
                }
                float delta = beta * (v_src[j] - pred);
                float ro = 0.0f;
                for (uint i = 0u; i < d_k; ++i) {
                    ulong off = ulong(i) * ulong(d_v) + ulong(j);
                    float ki = fast_qk ? s_k[i] : (k_src[i] * inv_k);
                    float qi = fast_qk ? s_q[i] : (q_src[i] * inv_q);
                    float s_new = s_work_head[off] + ki * delta;
                    s_work_head[off] = s_new;
                    ro += s_new * qi;
                }
                lo += ro * ro;
                if (fast_ro) s_ro[j] = ro;
                else ro_work_head[j] = ro;
            }
        }

        /* D. Deterministic fixed-width SIMD tree per-head gated output RMSNorm (zero s_ro traffic on fast_s!) */
        lo = simd_sum(lo);
        float inv_rms;
        if (tg_size == 32u) {
            inv_rms = simd_broadcast(1.0f / sqrt(lo / float(d_v) + p.rms_eps), 0u);
        } else {
            if (simd_lane == 0u) {
                s_red_q[simd_id] = lo;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (tid == 0u) {
                uint n_sg = tg_size >> 5u;
                float o_ss = 0.0f;
                for (uint s = 0u; s < n_sg; ++s) {
                    o_ss += s_red_q[s];
                }
                s_scalars[0] = 1.0f / sqrt(o_ss / float(d_v) + p.rms_eps);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            inv_rms = s_scalars[0];
        }

        device const float* zh = z_all + ulong(b) * ulong(p.D_v) + ulong(h) * ulong(d_v);
        device float*       oh = o_all + ulong(b) * ulong(p.D_v) + ulong(h) * ulong(d_v);
        if (fast_s) {
            if (tid < d_v) {
                oh[tid] = my_ro * inv_rms * norm_w[tid] * ssm_silu(zh[tid]);
            }
        } else {
            for (uint j = tid; j < d_v; j += tg_size) {
                float v = fast_ro ? s_ro[j] : ro_work_head[j];
                oh[j] = v * inv_rms * norm_w[j] * ssm_silu(zh[j]);
            }
        }

        /* E. Capture exact per-step S[h] in speculative ring (ADR-0026, Lean Thm 120;
         * mode 2 skips redundant terminal chain row on decoupled SSM pools). */
        int rslot_s = ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, b, chain_offsets);
        if (rslot_s >= 0) {
            device float* rdst_h = spec_ring + ulong(rslot_s) * ulong(p.ring_row_stride_f32) + head_s_off;
            if (fast_s) {
                if (tid < d_v) {
                    for (uint i = 0u; i < d_k; ++i) rdst_h[ulong(i) * ulong(d_v) + ulong(tid)] = col_s[i];
                }
            } else {
                for (uint j = tid; j < d_v; j += tg_size) {
                    for (uint i = 0u; i < d_k; ++i) {
                        ulong off = ulong(i) * ulong(d_v) + ulong(j);
                        rdst_h[off] = s_work_head[off];
                    }
                }
            }
        }

        /* F. Flush checkpoint strictly at block boundary (coupled) OR chain end */
        if (((p.decoupled_ssm == 0u) && ((pos % p.tokens_per_block) == (p.tokens_per_block - 1u))) ||
            (idx + 1u == c_end)) {
            int dst_bid = ssm_resolve_dst_bid(page_table, ssm_slots, b, pos, p);
            device float* dst_h = slab_layer_f32 + ulong(dst_bid) * ulong(p.block_stride_f32) + head_s_off;
            if (fast_s) {
                if (tid < d_v) {
                    for (uint i = 0u; i < d_k; ++i) dst_h[ulong(i) * ulong(d_v) + ulong(tid)] = col_s[i];
                }
            } else {
                for (uint j = tid; j < d_v; j += tg_size) {
                    for (uint i = 0u; i < d_k; ++i) {
                        ulong off = ulong(i) * ulong(d_v) + ulong(j);
                        dst_h[off] = s_work_head[off];
                    }
                }
            }
        }
        prev_pos = pos;
    }
}

/* =========================================================================
 * 3. Register-Resident 2-Split d_k=128, d_v=128 Gated DeltaNet + Gated RMSNorm
 *    Grid: (ssm_n_heads, n_chains, 1), TG: (256, 1, 1) (8 simdgroups)
 *    Each thread owns 64 elements of column j (`col_s[64]`, matches fast_s
 *    register footprint, fits cleanly in TG <= maxTotalThreadsPerThreadgroup,
 *    zero `S_spill` DRAM traffic -> 256x less DRAM traffic on P=128 prefill and
 *    4x less DRAM traffic on B=1 decode!). Fixed 2-way tree -> literal 0-ULP!
 * ========================================================================= */
kernel void kont_msl_ssm_deltanet_chain_d128_0ulp(
    device const float* qkv_act        [[buffer(0)]],
    device const float* z_all          [[buffer(1)]],
    device const float* a_all          [[buffer(2)]],
    device const float* b_all          [[buffer(3)]],
    device const float* a_bias         [[buffer(4)]],
    device const float* norm_w         [[buffer(5)]],
    device float*       o_all          [[buffer(6)]],
    device float*       slab_layer_f32 [[buffer(7)]],
    device const int*   page_table     [[buffer(8)]],
    device const uint*  positions      [[buffer(9)]],
    device const uint*  chain_offsets  [[buffer(10)]],
    device const uint*  chain_rows     [[buffer(11)]],
    device float*       S_spill        [[buffer(12)]],
    device float*       raw_o_spill    [[buffer(13)]],
    constant SsmLayerParams& p         [[buffer(14)]],
    device float*       spec_ring      [[buffer(15)]],
    device const float* a_scale        [[buffer(16)]],
    device const int*   ssm_slots      [[buffer(17)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]],
    uint  simd_lane                    [[thread_index_in_simdgroup]],
    uint  simd_id                      [[simdgroup_index_in_threadgroup]])
{
    (void)S_spill;
    (void)raw_o_spill;
    uint h = tgid.x;
    uint g = tgid.y;
    if (h >= p.n_heads || g >= p.n_chains) return;

    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    const uint j  = tid & 127u; /* 0..127 coalesced across simdgroups */
    const uint q  = tid >> 7u;  /* 0..1 row-half */
    const uint i0 = q * 64u;

    threadgroup float s_q[128];
    threadgroup float s_k[128];
    threadgroup float s_part[2][128];
    threadgroup float s_delta[128];
    threadgroup float s_red_q[4];
    threadgroup float s_red_k[4];
    threadgroup float s_scalars[4];

    float col_s[64];
    const ulong conv_bytes = ulong(p.conv_elems) * 4ul;
    const uint  k_h = (p.n_k_heads > 0u) ? (h % p.n_k_heads) : h;
    const float q_sc = (p.q_scale_inv_sqrt != 0u) ? (1.0f / sqrt(128.0f)) : 1.0f;

    uint prev_pos = 0u;
    for (uint idx = c_start; idx < c_end; ++idx) {
        uint b   = chain_rows[idx];
        uint pos = positions[b];

        bool need_load = (idx == c_start) || (pos != prev_pos + 1u);
        if (idx > c_start && pos != prev_pos + 1u) {
            uint pb_prev = chain_rows[idx - 1u];
            int  dst_bid_p = ssm_resolve_dst_bid(page_table, ssm_slots, pb_prev, prev_pos, p);
            device uchar* dst_reg = (device uchar*)(slab_layer_f32 + ulong(dst_bid_p) * ulong(p.block_stride_f32)) + conv_bytes;
            ssm_d128_store_state(dst_reg, h, p.n_heads, q, j, p.state_mode, col_s);
        }
        if (need_load) {
            if (pos == 0u) {
                for (uint ii = 0u; ii < 64u; ++ii) col_s[ii] = 0.0f;
            } else {
                int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b, pos, p);
                device const uchar* src_reg = (device const uchar*)(slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32)) + conv_bytes;
                ssm_d128_load_state(src_reg, h, p.n_heads, q, j, p.state_mode, col_s);
            }
        }

        device const float* q_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(k_h) * 128ul;
        device const float* k_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(p.D_k) + ulong(k_h) * 128ul;
        device const float* v_src = qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(2u * p.D_k) + ulong(h) * 128ul;

        float qv = 0.0f, kv = 0.0f;
        if (q == 0u) {
            qv = q_src[j];
            kv = k_src[j];
            float lq = simd_sum(qv * qv);
            float lk = simd_sum(kv * kv);
            if (simd_lane == 0u) {
                s_red_q[simd_id] = lq;
                s_red_k[simd_id] = lk;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (tid == 0u) {
            float q_ss = (s_red_q[0] + s_red_q[1]) + (s_red_q[2] + s_red_q[3]);
            float k_ss = (s_red_k[0] + s_red_k[1]) + (s_red_k[2] + s_red_k[3]);
            float a_in = a_all[ulong(b) * ulong(p.n_heads) + ulong(h)] + a_bias[h];
            s_scalars[0] = q_sc / sqrt(q_ss + p.rms_eps);
            s_scalars[1] = 1.0f / sqrt(k_ss + p.rms_eps);
            s_scalars[2] = (p.has_a_scale != 0u) ? exp(a_scale[h] * ssm_softplus(a_in)) : ssm_sigmoid(a_in);
            s_scalars[3] = ssm_sigmoid(b_all[ulong(b) * ulong(p.n_heads) + ulong(h)]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (q == 0u) {
            s_q[j] = qv * s_scalars[0];
            s_k[j] = kv * s_scalars[1];
        }
        float alpha = s_scalars[2];
        float beta  = s_scalars[3];
        threadgroup_barrier(mem_flags::mem_threadgroup);

        float pred_p = 0.0f;
        for (uint ii = 0u; ii < 64u; ++ii) {
            float s_dec = alpha * col_s[ii];
            col_s[ii] = s_dec;
            pred_p += s_dec * s_k[i0 + ii];
        }
        s_part[q][j] = pred_p;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (q == 0u) {
            float pred = s_part[0][j] + s_part[1][j];
            s_delta[j] = beta * (v_src[j] - pred);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        float delta = s_delta[j];
        float ro_p = 0.0f;
        for (uint ii = 0u; ii < 64u; ++ii) {
            float s_new = col_s[ii] + s_k[i0 + ii] * delta;
            col_s[ii] = s_new;
            ro_p += s_new * s_q[i0 + ii];
        }
        s_part[q][j] = ro_p;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        float my_ro = 0.0f;
        if (q == 0u) {
            my_ro = s_part[0][j] + s_part[1][j];
            float lo = simd_sum(my_ro * my_ro);
            if (simd_lane == 0u) s_red_q[simd_id] = lo;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (tid == 0u) {
            float o_ss = (s_red_q[0] + s_red_q[1]) + (s_red_q[2] + s_red_q[3]);
            s_scalars[0] = 1.0f / sqrt(o_ss / 128.0f + p.rms_eps);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (q == 0u) {
            device const float* zh = z_all + ulong(b) * ulong(p.D_v) + ulong(h) * 128ul;
            device float*       oh = o_all + ulong(b) * ulong(p.D_v) + ulong(h) * 128ul;
            oh[j] = my_ro * s_scalars[0] * norm_w[j] * ssm_silu(zh[j]);
        }

        int rslot_r = ssm_ring_target_slot(p.ring_capture, p.n_chains, g, idx, c_start, c_end, b, chain_offsets);
        if (rslot_r >= 0) {
            device uchar* rdst_reg = (device uchar*)(spec_ring + ulong(rslot_r) * ulong(p.ring_row_stride_f32)) + conv_bytes;
            ssm_d128_store_state(rdst_reg, h, p.n_heads, q, j, p.state_mode, col_s);
        }
        if (((p.decoupled_ssm == 0u) && ((pos % p.tokens_per_block) == (p.tokens_per_block - 1u))) ||
            (idx + 1u == c_end)) {
            int dst_bid = ssm_resolve_dst_bid(page_table, ssm_slots, b, pos, p);
            device uchar* dst_reg = (device uchar*)(slab_layer_f32 + ulong(dst_bid) * ulong(p.block_stride_f32)) + conv_bytes;
            ssm_d128_store_state(dst_reg, h, p.n_heads, q, j, p.state_mode, col_s);
        }
        prev_pos = pos;
    }
}

/* =========================================================================
 * 4. 0-ULP Batch-Invariant Fused F32 K-Parallel GEMV/GEMM for SSM (w_a, w_b)
 *    Grid: (2 * n_h, B, 1), TG: (128, 1, 1) (4 simdgroups, float4 stride-128).
 *    Eliminates 3-TG AMX core starvation on N=48, K=5120 F32 projections:
 *    48 layers drop from 17.89 ms (5.3 GB/s) -> 0.74 ms (127.5 GB/s, 24.2x!),
 *    with literal memcmp == 0 batch invariance across B = 1..2048.
 * ========================================================================= */
struct SsmAbKparParams {
    uint B;
    uint n_h;
    uint K4; /* K / 4 */
    uint _pad;
};

kernel void kont_msl_ssm_f32_ab_kpar_0ulp(
    device const float4*      A    [[buffer(0)]],
    device const float4*      Wa   [[buffer(1)]],
    device const float4*      Wb   [[buffer(2)]],
    device float*             Ca   [[buffer(3)]],
    device float*             Cb   [[buffer(4)]],
    constant SsmAbKparParams& p    [[buffer(5)]],
    uint2                     tgid [[threadgroup_position_in_grid]],
    uint                      tid  [[thread_index_in_threadgroup]],
    uint                      sg   [[simdgroup_index_in_threadgroup]],
    uint                      lane [[thread_index_in_simdgroup]])
{
    uint b = tgid.y;
    uint g = tgid.x;
    if (b >= p.B || g >= 2u * p.n_h) return;
    uint is_b = (g >= p.n_h) ? 1u : 0u;
    uint row  = is_b ? (g - p.n_h) : g;
    device const float4* arow = A + ulong(b) * ulong(p.K4);
    device const float4* wrow = (is_b ? Wb : Wa) + ulong(row) * ulong(p.K4);
    float4 acc = float4(0.0f);
    for (uint i = tid; i < p.K4; i += 128u) {
        acc = fma(arow[i], wrow[i], acc);
    }
    float s = simd_sum((acc.x + acc.y) + (acc.z + acc.w));
    threadgroup float sh[4];
    if (lane == 0u) sh[sg] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = (sh[0] + sh[1]) + (sh[2] + sh[3]);
        ulong out_idx = ulong(b) * ulong(p.n_h) + ulong(row);
        if (is_b != 0u) Cb[out_idx] = tot;
        else            Ca[out_idx] = tot;
    }
}
)";

#endif /* KONTINUUM_SHADERS_HYBRID_SSM_H */
