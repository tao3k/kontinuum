/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal 3 MSL Fused On-GPU Router-TopK-Softmax Kernel (`REQ-EMMU-41`,
 * `csrc/backends/metal/metal_vpt_msl_router.h`).
 *
 * Executes linear routing projection (`logits[e] = dot(X[b], W_router[e])`),
 * deterministic ascending-ID tie-breaking Top-K selection (`K <= 16`), and
 * numerically-stable max-shifted Softmax directly into GPU `expert_ids` and
 * `expert_weights` ahead of `kont_msl_vpt_gpu_coalesce_bucketed` in ONE CB.
 */

#ifndef KONT_METAL_VPT_MSL_ROUTER_H
#define KONT_METAL_VPT_MSL_ROUTER_H

static NSString *const kKontMetalVptMslRouter = @
"struct kont_vpt_router_params_t {\n"
"    uint batch_tokens;\n"
"    uint n_experts;\n"
"    uint top_k;\n"
"    uint hidden_dim;\n"
"};\n"
"\n"
"/* Grid: `(batch_tokens, 1, 1)` threadgroups of `256` threads (8 simdgroups).\n"
" * Each simdgroup cooperatively computes logits for `e = sg_id, sg_id+8, ...`\n"
" * using vectorized `float4` loads, then thread 0 runs exact deterministic Top-K\n"
" * + max-shifted Softmax (<= 512 experts, <= 16 top_k). */\n"
"kernel void kont_msl_vpt_router_topk_softmax(\n"
"    const device float               *x_in      [[buffer(0)]],\n"
"    const device float               *w_router  [[buffer(1)]],\n"
"    device uint                      *out_ids   [[buffer(2)]],\n"
"    device float                     *out_wts   [[buffer(3)]],\n"
"    constant kont_vpt_router_params_t &rp       [[buffer(4)]],\n"
"    uint tgid  [[threadgroup_position_in_grid]],\n"
"    uint tid   [[thread_index_in_threadgroup]],\n"
"    uint sg_id [[simdgroup_index_in_threadgroup]],\n"
"    uint lane  [[thread_index_in_simdgroup]])\n"
"{\n"
"    uint b = tgid;\n"
"    if (b >= rp.batch_tokens) return;\n"
"    threadgroup float tg_logits[512];\n"
"    uint h4 = rp.hidden_dim >> 2u;\n"
"    const device float4 *xb = (const device float4 *)(x_in + ulong(b) * ulong(rp.hidden_dim));\n"
"    for (uint e = sg_id; e < rp.n_experts; e += 8u) {\n"
"        const device float4 *we = (const device float4 *)(w_router + ulong(e) * ulong(rp.hidden_dim));\n"
"        float acc = 0.0f;\n"
"        for (uint j = lane; j < h4; j += 32u) {\n"
"            acc += dot(xb[j], we[j]);\n"
"        }\n"
"        acc = simd_sum(acc);\n"
"        if (lane == 0u) tg_logits[e] = acc;\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    if (tid == 0u) {\n"
"        uint  top_id[16];\n"
"        float top_val[16];\n"
"        uint K = (rp.top_k > 16u) ? 16u : rp.top_k;\n"
"        for (uint k = 0u; k < K; ++k) { top_id[k] = 0u; top_val[k] = -3.4028234e38f; }\n"
"        for (uint e = 0u; e < rp.n_experts; ++e) {\n"
"            float v = tg_logits[e];\n"
"            if (v > top_val[K - 1u]) {\n"
"                uint pos = K - 1u;\n"
"                while (pos > 0u && v > top_val[pos - 1u]) {\n"
"                    top_val[pos] = top_val[pos - 1u];\n"
"                    top_id[pos]  = top_id[pos - 1u];\n"
"                    pos -= 1u;\n"
"                }\n"
"                top_val[pos] = v;\n"
"                top_id[pos]  = e;\n"
"            }\n"
"        }\n"
"        float max_v = top_val[0];\n"
"        float sum_e = 0.0f;\n"
"        float exps[16];\n"
"        for (uint k = 0u; k < K; ++k) {\n"
"            exps[k] = exp(top_val[k] - max_v);\n"
"            sum_e += exps[k];\n"
"        }\n"
"        float inv_s = (sum_e > 0.0f) ? (1.0f / sum_e) : (1.0f / float(K));\n"
"        ulong base_out = ulong(b) * ulong(K);\n"
"        for (uint k = 0u; k < K; ++k) {\n"
"            out_ids[base_out + k] = top_id[k];\n"
"            out_wts[base_out + k] = exps[k] * inv_s;\n"
"        }\n"
"    }\n"
"}\n";

#endif /* KONT_METAL_VPT_MSL_ROUTER_H */
