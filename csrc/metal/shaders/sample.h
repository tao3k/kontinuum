/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernel — Part 4: Batch-Invariant 0-ULP
 * Masked Log-Softmax + Counter-Based Seeded Temperature / Top-K / Top-P
 * GPU Sampler (`kont_msl_bitset_sample`).
 *
 * Key properties:
 *  - Greedy path (`temperature <= 0.0f`): bit-exact identical token selection
 *    to `kont_msl_bitset_argmax` plus exact masked FP32 `log P(tok | prefix)`.
 *  - Stochastic path (`temperature > 0.0f`): uses stateless SplitMix64 PRNG
 *    keyed solely by `(seed, pos)` (zero dependence on batch index `b` or
 *    batch size `B`), exact integer-atomic 256-bin Top-K/Top-P logit cutoff
 *    (associative & commutative integer sums), and contiguous-chunk inverse-CDF
 *    categorical sampling — strictly 0-ULP batch-invariant across any `B`!
 *  - Always outputs the exact unscaled masked model log-probability
 *    `(logit[tok] - max_logit) - log(sum_v exp(logit[v] - max_logit))`.
 */

#ifndef KONTINUUM_SHADERS_SAMPLE_H
#define KONTINUUM_SHADERS_SAMPLE_H

static NSString *const kKontinuumMslSampleSource = @R"(
#include <metal_stdlib>
using namespace metal;

struct SampleRowParams {
    float temperature;
    float top_p;
    uint  top_k;
    uint  pos;
    ulong seed;
};

struct SampleBatchParams {
    uint B;
    uint V;
    uint n_words;
};

inline bool kont_token_allowed(uint v, uint masked, device const uint64_t* mw) {
    if (masked == 0u) return true;
    uint64_t w = mw[v >> 6u];
    return ((w >> (v & 63u)) & 1ULL) != 0ULL;
}

inline float kont_splitmix64_u01(ulong seed, uint pos) {
    ulong z = seed ^ (ulong(pos) * 0x9E3779B97F4A7C15ULL) ^ 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 30u)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27u)) * 0x94D049BB133111EBULL;
    z = z ^ (z >> 31u);
    return float((z >> 40u) & 0xFFFFFFULL) * (1.0f / 16777216.0f);
}

kernel void kont_msl_bitset_sample(
    device const float*            logits       [[buffer(0)]],
    device const uint64_t*         mask_words   [[buffer(1)]],
    device const uint*             has_mask     [[buffer(2)]],
    device const SampleRowParams*  rows         [[buffer(3)]],
    device int*                    out_tokens   [[buffer(4)]],
    device float*                  out_logprobs [[buffer(5)]],
    constant SampleBatchParams&    p            [[buffer(6)]],
    uint b                                      [[threadgroup_position_in_grid]],
    uint tid                                    [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;

    threadgroup float       s_val[256];
    threadgroup int         s_idx[256];
    threadgroup atomic_uint s_cnt[256];
    threadgroup atomic_uint s_mass[256];
    threadgroup float       s_tau;

    device const float* row = logits + b * p.V;
    uint masked = has_mask[b];
    device const uint64_t* mw = mask_words + b * p.n_words;
    SampleRowParams sp = rows[b];

    // Pass 1: Exact masked max & deterministic lowest-id argmax.
    float best_v = -FLT_MAX;
    int   best_i = 0;
    bool  found  = false;
    for (uint v = tid; v < p.V; v += 256u) {
        if (kont_token_allowed(v, masked, mw)) {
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

    int   g_argmax = s_idx[0];
    float g_max    = s_val[0];
    if (g_argmax == 0x7fffffff) {
        if (tid == 0u) {
            out_tokens[b]   = 0;
            out_logprobs[b] = 0.0f;
        }
        return;
    }

    // Pass 2: Exact masked log-partition function `logZ_raw` (fixed-stride tree reduction).
    float local_z = 0.0f;
    for (uint v = tid; v < p.V; v += 256u) {
        if (kont_token_allowed(v, masked, mw)) {
            local_z += exp(row[v] - g_max);
        }
    }
    s_val[tid] = local_z;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            s_val[tid] = s_val[tid] + s_val[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    float logZ_raw = log(max(s_val[0], 1e-38f));

    // Greedy fast path: exact 0-ULP argmax + exact masked logprob.
    if (sp.temperature <= 0.0f) {
        if (tid == 0u) {
            out_tokens[b]   = g_argmax;
            out_logprobs[b] = -logZ_raw;
        }
        return;
    }

    // Pass 3 (Stochastic): Deterministic integer-atomic 256-bin histogram for Top-K / Top-P.
    float temp  = max(sp.temperature, 1e-4f);
    float inv_T = 1.0f / temp;
    bool use_filter = (sp.top_k > 0u) || (sp.top_p > 0.0f && sp.top_p < 1.0f);

    if (use_filter) {
        atomic_store_explicit(&s_cnt[tid],  0u, memory_order_relaxed);
        atomic_store_explicit(&s_mass[tid], 0u, memory_order_relaxed);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint v = tid; v < p.V; v += 256u) {
            if (kont_token_allowed(v, masked, mw)) {
                float d = (g_max - row[v]) * inv_T;
                if (d < 16.0f) {
                    uint bin = min(255u, uint(floor(d * 16.0f)));
                    atomic_fetch_add_explicit(&s_cnt[bin], 1u, memory_order_relaxed);
                    uint wq = uint(floor(exp(-d) * 8192.0f + 0.5f));
                    if (wq > 0u) {
                        atomic_fetch_add_explicit(&s_mass[bin], wq, memory_order_relaxed);
                    }
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (tid == 0u) {
            uint total_mass = 0u;
            for (uint bi = 0u; bi < 256u; ++bi) {
                total_mass += atomic_load_explicit(&s_mass[bi], memory_order_relaxed);
            }
            uint cutoff_bin = 255u;
            if (sp.top_k > 0u) {
                uint cum_k = 0u;
                for (uint bi = 0u; bi < 256u; ++bi) {
                    cum_k += atomic_load_explicit(&s_cnt[bi], memory_order_relaxed);
                    if (cum_k >= sp.top_k) {
                        if (bi < cutoff_bin) cutoff_bin = bi;
                        break;
                    }
                }
            }
            if (sp.top_p > 0.0f && sp.top_p < 1.0f && total_mass > 0u) {
                uint target_mass = max(1u, uint(ceil(sp.top_p * float(total_mass))));
                uint cum_m = 0u;
                for (uint bi = 0u; bi < 256u; ++bi) {
                    cum_m += atomic_load_explicit(&s_mass[bi], memory_order_relaxed);
                    if (cum_m >= target_mass) {
                        if (bi < cutoff_bin) cutoff_bin = bi;
                        break;
                    }
                }
            }
            // Always retain g_max (`cutoff_bin + 1` ensures `g_argmax` stays >= tau).
            s_tau = g_max - (float(cutoff_bin + 1u) * (1.0f / 16.0f)) * temp;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    } else if (tid == 0u) {
        s_tau = -FLT_MAX;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float tau = s_tau;

    // Pass 4: Exact contiguous-chunk inverse-CDF sampling keyed only by `(seed, pos)`.
    uint chunk_sz = (p.V + 255u) / 256u;
    uint lo = tid * chunk_sz;
    uint hi = min(p.V, lo + chunk_sz);
    float chunk_sum = 0.0f;
    for (uint v = lo; v < hi; ++v) {
        if (kont_token_allowed(v, masked, mw)) {
            float val = row[v];
            if (val >= tau) {
                chunk_sum += exp((val - g_max) * inv_T);
            }
        }
    }
    s_val[tid] = chunk_sum;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (tid == 0u) {
        float acc = 0.0f;
        for (uint c = 0u; c < 256u; ++c) {
            acc += s_val[c];
            s_val[c] = acc;
        }
        float z_filt = acc;
        int picked = g_argmax;
        if (z_filt > 0.0f) {
            float u = kont_splitmix64_u01(sp.seed, sp.pos);
            float target = u * z_filt;
            uint win_c = 255u;
            for (uint c = 0u; c < 256u; ++c) {
                if (s_val[c] > target) {
                    win_c = c;
                    break;
                }
            }
            float base = (win_c > 0u) ? s_val[win_c - 1u] : 0.0f;
            uint c_lo = win_c * chunk_sz;
            uint c_hi = min(p.V, c_lo + chunk_sz);
            float run = base;
            for (uint v = c_lo; v < c_hi; ++v) {
                if (kont_token_allowed(v, masked, mw)) {
                    float val = row[v];
                    if (val >= tau) {
                        picked = int(v);
                        run += exp((val - g_max) * inv_T);
                        if (run >= target) break;
                    }
                }
            }
        }
        out_tokens[b]   = picked;
        out_logprobs[b] = (row[picked] - g_max) - logZ_raw;
    }
}
)";

#endif /* KONTINUUM_SHADERS_SAMPLE_H */
