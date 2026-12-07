/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Stateless Metal 3 Hardware Actuator (`metal_graph_tree.m`).
 *
 * Architectural Boundary Contract (`runtime/emmu-kv/actuator-boundary.json`,
 * Lean 4 Theorem 16, Quint INV-15):
 *   - ALL EMMU-KV tree staging, DAG validation, `:gerbil-ascent` ancestor masks,
 *     greedy path selection, compaction index planning, causal expert mask packing,
 *     self-draft loops, and rollback policies live EXCLUSIVELY in Scheme
 *     (`runtime/emmu-kv/tree.ss` + `runtime/decode/engine.ss`).
 *   - This file exposes ONLY pure stateless GPU primitives:
 *       1. `kont_mtl_graph_register_amx_pso` (Scheme AMX PSO installation)
 *       2. `kont_mtl_graph_forward_plan`     (1-CB op stream consuming 1120B POD plan)
 *       3. `kont_mtl_graph_compact_kv_plan`  (1-CB KV compaction from 1120B POD plan)
 *       4. `kont_mtl_graph_set_pos` / `has_recurrent` / `recur_snapshot` /
 *          `recur_restore` / `recur_replay`  (<1.5ms 0-ULP recurrent-only replay!)
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_graph_internal.h"
#include <stdio.h>
#include <string.h>

static inline id<MTLBuffer> mgt_buf(kont_mtl_graph_t *g, uint32_t id) {
    return (id < g->n_bufs && g->bufs[id]) ? g->bufs[id] : g->dummy_buf;
}

static inline void mgt_bind_w(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g, int32_t wid, NSUInteger slot) {
    if (wid >= 0 && (uint32_t)wid < g->n_weights) {
        const kont_mg_wref_t *w = &g->weights[wid];
        [enc setBuffer:g->store->chunks[w->chunk] offset:(NSUInteger)w->off atIndex:slot];
    } else {
        [enc setBuffer:g->dummy_buf offset:0 atIndex:slot];
    }
}

int32_t kont_mtl_graph_load_msl_library(kont_mtl_graph_t *g,
                                        uint32_t lib_slot,
                                        const char *msl_src) {
    if (!g || !g->psos || !msl_src || lib_slot > 1u) return -1;
    @autoreleasepool {
        kont_mg_psos_t *P = g->psos;
        id<MTLDevice> dev = P->dev;
        NSString *src = [NSString stringWithUTF8String:msl_src];
        if (!src) return -2;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[mtl-graph] Scheme MSL library slot=%u compile failed: %s\n",
                    lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
            return -3;
        }
        #define MKPSO_L(field, fn) do { \
            P->field = kont_mtl_make_pso(dev, lib, "mtl-graph", fn); \
            if (!P->field) return -4; \
        } while (0)
        if (lib_slot == 0u) {
            P->lib = lib;
            MKPSO_L(embed_gather,      "mg_embed_gather");
            MKPSO_L(gemv_q4_0,         "mg_gemv_q4_0");
            MKPSO_L(gemv_q8_0,         "mg_gemv_q8_0");
            MKPSO_L(gemv_q4_k,         "mg_gemv_q4_k");
            MKPSO_L(gemv_q5_k,         "mg_gemv_q5_k");
            MKPSO_L(gemv_q6_k,         "mg_gemv_q6_k");
            MKPSO_L(gemv_bf16,         "mg_gemv_bf16");
            MKPSO_L(gemv_f16,          "mg_gemv_f16");
            MKPSO_L(gemv_f32,          "mg_gemv_f32");
            MKPSO_L(glu_q4_0,          "mg_glu_q4_0");
            MKPSO_L(glu_q8_0,          "mg_glu_q8_0");
            MKPSO_L(glu_q4_k,          "mg_glu_q4_k");
            MKPSO_L(glu_q5_k,          "mg_glu_q5_k");
            MKPSO_L(rmsnorm,           "mg_rmsnorm");
            MKPSO_L(rmsnorm_add,       "mg_rmsnorm_add");
            MKPSO_L(merge_norm_scale,  "mg_merge_norm_scale");
            MKPSO_L(residual_add,      "mg_residual_add");
            MKPSO_L(broadcast_concat,  "mg_broadcast_concat");
            MKPSO_L(qkv_prep,          "mg_qkv_prep");
            MKPSO_L(gqa_attn,          "mg_gqa_attn");
            MKPSO_L(router_topk,       "mg_router_topk");
            MKPSO_L(moe_gu_fused_q4_0, "mg_moe_gu_fused_q4_0");
            MKPSO_L(moe_gu_split_iq4xs,"mg_moe_gu_split_iq4xs");
            MKPSO_L(moe_gu_split_q5_k, "mg_moe_gu_split_q5_k");
            MKPSO_L(moe_down_q4_0,     "mg_moe_down_q4_0");
            MKPSO_L(moe_down_q4_k,     "mg_moe_down_q4_k");
            MKPSO_L(moe_down_q5_k,     "mg_moe_down_q5_k");
            MKPSO_L(shexp_down_q8_0,   "mg_shexp_down_add_q8_0");
            MKPSO_L(shexp_down_q5_k,   "mg_shexp_down_add_q5_k");
            MKPSO_L(hc_norm,           "mg_hc_group_rmsnorm");
            MKPSO_L(hc_down_q8_0,      "mg_hc_down_inject_q8_0");
            MKPSO_L(hc_down_q5_k,      "mg_hc_down_inject_q5_k");
            MKPSO_L(hc_up_mix,         "mg_hc_up_mix");
            MKPSO_L(hc_post,           "mg_hc_post_inject");
            MKPSO_L(ple_gate_conv,     "mg_ple_gate_and_conv");
            MKPSO_L(gdn_conv,          "mg_gdn_conv1d_silu");
            MKPSO_L(gdn_l2norm,        "mg_gdn_l2norm_qk");
            MKPSO_L(gdn_recur,         "mg_gdn_recurrence");
            MKPSO_L(lmhead_project,    "mg_lmhead_project");
            MKPSO_L(argmax_reduce,     "mg_argmax_reduce");
            P->base_psos_ready = 1;
        } else {
            P->batch_lib = lib;
            MKPSO_L(embed_gather_b,       "mg_embed_gather_b");
            MKPSO_L(rmsnorm_b,            "mg_rmsnorm_b");
            MKPSO_L(rmsnorm_add_b,        "mg_rmsnorm_add_b");
            MKPSO_L(merge_norm_scale_b,   "mg_merge_norm_scale_b");
            MKPSO_L(qkv_prep_b,           "mg_qkv_prep_b");
            MKPSO_L(gqa_attn_b,           "mg_gqa_attn_b");
            MKPSO_L(kv_compact_tree,      "mg_kv_compact_tree");
            MKPSO_L(router_norm_b,        "mg_router_norm_b");
            MKPSO_L(router_proj_b,        "mg_router_proj_b");
            MKPSO_L(router_sel_b,         "mg_router_sel_b");
            MKPSO_L(moe_coalesce_buckets, "mg_moe_coalesce_buckets");
            MKPSO_L(moe_gu_c1_q4_0,       "mg_moe_gu_c1_q4_0");
            MKPSO_L(moe_gu_amx_q4_0,      "mg_moe_gu_amx_q4_0");
            MKPSO_L(moe_gu_c1_iq4xs,      "mg_moe_gu_c1_iq4xs");
            MKPSO_L(moe_gu_amx_iq4xs,     "mg_moe_gu_amx_iq4xs");
            MKPSO_L(moe_down_reduce,      "mg_moe_down_reduce");
            MKPSO_L(shexp_down_add_b_q8_0,"mg_shexp_down_add_b_q8_0");
            MKPSO_L(argmax_reduce_b,      "mg_argmax_reduce_b");
            MKPSO_L(hc_norm_b,            "mg_hc_group_rmsnorm_b");
            MKPSO_L(hc_down_b_q8_0,       "mg_hc_down_inject_b_q8_0");
            MKPSO_L(hc_up_mix_b,          "mg_hc_up_mix_b");
            MKPSO_L(hc_post_b,            "mg_hc_post_inject_b");
            MKPSO_L(qmm_sb,               "mg_qmm_sb");
            MKPSO_L(glu_sb,               "mg_glu_sb");
            MKPSO_L(hc_down_sb_q8_0,      "mg_hc_down_sb_q8_0");
            MKPSO_L(hc_up_mix_sb,         "mg_hc_up_mix_sb");
            MKPSO_L(lmhead_sb,            "mg_lmhead_sb");
            MKPSO_L(ple_gate_conv_b,      "mg_ple_gate_and_conv_b");
            MKPSO_L(gdn_conv_b,           "mg_gdn_conv1d_silu_b");
            MKPSO_L(gdn_l2norm_b,         "mg_gdn_l2norm_qk_b");
            MKPSO_L(gdn_recur_b,          "mg_gdn_recurrence_b");
            for (uint32_t k = 0; k < 7u; ++k) {
                for (uint32_t t = 0; t < 32u; ++t) P->spec_psos[k][t] = nil;
            }
            P->batch_psos_ready = 1;
        }
        #undef MKPSO_L
        return 0;
    }
}

int32_t kont_mtl_graph_register_amx_pso(kont_mtl_graph_t *g,
                                        uint32_t slot_kind,
                                        uint32_t ggml_type,
                                        const char *msl_src,
                                        const char *fn_name) {
    if (!g || !g->psos || !msl_src || !fn_name || slot_kind >= 7u || ggml_type >= 32u) return -1;
    @autoreleasepool {
        NSError *err = nil;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        NSString *src = [NSString stringWithUTF8String:msl_src];
        if (!src) return -2;
        id<MTLLibrary> lib = [g->psos->dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[mtl-graph] Scheme AMX MSL compile failed (%s): %s\n",
                    fn_name, err ? err.localizedDescription.UTF8String : "?");
            return -3;
        }
        id<MTLFunction> f = [lib newFunctionWithName:[NSString stringWithUTF8String:fn_name]];
        if (!f) return -4;
        id<MTLComputePipelineState> pso = [g->psos->dev newComputePipelineStateWithFunction:f error:&err];
        if (!pso) return -5;
        g->psos->spec_psos[slot_kind][ggml_type] = pso;
        return 0;
    }
}

int32_t kont_mtl_graph_forward_plan(kont_mtl_graph_t *g,
                                    const int32_t *tokens,
                                    uint32_t n_tokens,
                                    int32_t run_lmhead,
                                    uint32_t active_topk_and_budget,
                                    const void *plan_bytes_opt,
                                    uint32_t plan_len,
                                    int32_t *out_next_tokens,
                                    uint32_t out_u32_4[4]) {
    if (!g || !tokens || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    const kont_emmu_kv_tree_plan_t *plan = NULL;
    if (plan_bytes_opt) {
        if (plan_len < sizeof(kont_emmu_kv_tree_plan_t)) return -2;
        plan = (const kont_emmu_kv_tree_plan_t *)plan_bytes_opt;
    }
    return kont_mg_forward_batch_ex(g, tokens, n_tokens, run_lmhead, active_topk_and_budget,
                                    plan, out_next_tokens, out_u32_4);
}

int32_t kont_mtl_graph_compact_kv_plan(kont_mtl_graph_t *g,
                                       const void *plan_bytes,
                                       uint32_t plan_len) {
    if (!g || !plan_bytes || plan_len < sizeof(kont_emmu_kv_tree_plan_t)) return -1;
    if (!g->psos || !g->psos->kv_compact_tree) return -6;
    if (!kont_mg_ensure_batch_scratch(g, 0ULL)) return -2;
    @autoreleasepool {
        memcpy([g->emmu_kv_plan_buf contents], plan_bytes, sizeof(kont_emmu_kv_tree_plan_t));
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:g->psos->kv_compact_tree];
        for (uint32_t i = 0u; i < g->n_ops; ++i) {
            const kont_mg_op_t *op = &g->ops[i];
            if (op->kind != KONT_MG_OP_QKV_PREP) continue;
            uint32_t kv_k_id = op->bufs[3], kv_v_id = op->bufs[4];
            if (kv_k_id >= g->n_bufs || kv_v_id >= g->n_bufs) continue;
            if (!g->bufs[kv_k_id] || !g->bufs[kv_v_id]) continue;
            uint32_t stride = op->u[1] * op->u[2], kv_cap = op->u[4];
            [enc setBuffer:g->bufs[kv_k_id] offset:0 atIndex:0];
            [enc setBuffer:g->bufs[kv_v_id] offset:0 atIndex:1];
            [enc setBuffer:g->emmu_kv_plan_buf offset:0 atIndex:2];
            [enc setBytes:&stride length:4 atIndex:3];
            [enc setBytes:&kv_cap length:4 atIndex:4];
            [enc dispatchThreads:MTLSizeMake(stride, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -5;
    }
}

void kont_mtl_graph_set_pos(kont_mtl_graph_t *g, uint32_t new_pos) {
    if (g && new_pos < g->max_seq) g->pos = new_pos;
}

int32_t kont_mtl_graph_has_recurrent(kont_mtl_graph_t *g) {
    if (!g) return 0;
    kont_mg_scan_recurrent_bufs(g);
    return (g->n_recur > 0u) ? 1 : 0;
}

int32_t kont_mtl_graph_recur_snapshot(kont_mtl_graph_t *g) {
    if (!g) return -1;
    kont_mg_scan_recurrent_bufs(g);
    g->saved_ple_x1 = g->ple.x_tm1;
    g->saved_ple_x2 = g->ple.x_tm2;
    g->recur_snap_pos0 = g->pos;
    if (g->n_recur == 0u) return 0;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        kont_mg_snapshot_recurrent(g, cb, 1);
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -2;
    }
}

int32_t kont_mtl_graph_recur_restore(kont_mtl_graph_t *g) {
    if (!g) return -1;
    g->ple.x_tm1 = g->saved_ple_x1;
    g->ple.x_tm2 = g->saved_ple_x2;
    if (g->n_recur == 0u) return 0;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        kont_mg_snapshot_recurrent(g, cb, 0);
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -2;
    }
}

/* Fast <1.5ms 0-ULP recurrent-only replay for accepted prefix `n_acc` (Quint INV-14):
 * replays ONLY PLE + GDN recurrent ops from the cached pre-conv inputs — ZERO MoE/Linear/Attn! */
int32_t kont_mtl_graph_recur_replay(kont_mtl_graph_t *g, uint32_t n_acc) {
    if (!g || n_acc == 0u) return 0;
    if (g->n_recur == 0u) return 0;
    if (!g->recur_inputs_saved || n_acc > g->recur_wave_B) {
        /* Fallback if inputs were not captured (e.g. KONT_MG_PROFILE=1 mode). */
        uint32_t r4[4] = {0};
        return kont_mg_forward_batch_ex(g, g->recur_wave_toks, n_acc, 0, 0u, NULL, NULL, r4);
    }
    @autoreleasepool {
        kont_mg_psos_t *P = g->psos;
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        uint32_t gdn_idx = 0u, pos0 = g->recur_snap_pos0;
        for (uint32_t i = 0u; i < g->n_ops; ++i) {
            const kont_mg_op_t *op = &g->ops[i];
            if (op->kind == KONT_MG_OP_PLE_GATE_CONV && g->recur_ple_h4) {
                uint32_t H = op->u[0], ns = op->u[1], dil = op->u[2]; float eps = op->f[0];
                [enc setComputePipelineState:P->ple_gate_conv_b];
                [enc setBuffer:g->recur_ple_h4 offset:0 atIndex:0];
                [enc setBuffer:g->recur_ple_k  offset:0 atIndex:1];
                [enc setBuffer:g->recur_ple_v  offset:0 atIndex:2];
                mgt_bind_w(enc, g, op->weights[0], 3); mgt_bind_w(enc, g, op->weights[1], 4);
                mgt_bind_w(enc, g, op->weights[2], 5); mgt_bind_w(enc, g, op->weights[3], 6);
                [enc setBuffer:mgt_buf(g, op->bufs[3]) offset:0 atIndex:7];
                [enc setBytes:&H length:4 atIndex:8]; [enc setBytes:&pos0 length:4 atIndex:9];
                [enc setBytes:&ns length:4 atIndex:10]; [enc setBytes:&dil length:4 atIndex:11];
                [enc setBytes:&n_acc length:4 atIndex:12]; [enc setBytes:&eps length:4 atIndex:13];
                [enc dispatchThreadgroups:MTLSizeMake(ns, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (op->kind == KONT_MG_OP_GDN_CONV_SILU && gdn_idx < g->n_recur_gdn && g->recur_gdn_qkv[gdn_idx]) {
                uint32_t n_ch = op->u[0];
                uint32_t stride_f = (uint32_t)(g->buf_stride[op->bufs[0]] / sizeof(float));
                [enc setComputePipelineState:P->gdn_conv_b];
                [enc setBuffer:g->recur_gdn_qkv[gdn_idx] offset:0 atIndex:0];
                [enc setBuffer:mgt_buf(g, op->bufs[1])   offset:0 atIndex:1];
                mgt_bind_w(enc, g, op->weights[0], 2);
                [enc setBytes:&n_ch length:4 atIndex:3]; [enc setBytes:&stride_f length:4 atIndex:4];
                [enc setBytes:&n_acc length:4 atIndex:5];
                [enc dispatchThreads:MTLSizeMake(n_ch, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (op->kind == KONT_MG_OP_GDN_L2NORM_QK && gdn_idx < g->n_recur_gdn && g->recur_gdn_qkv[gdn_idx]) {
                uint32_t nk = op->u[0], dk = op->u[1]; float eps = op->f[0];
                uint32_t stride_f = (uint32_t)(g->buf_stride[op->bufs[0]] / sizeof(float));
                [enc setComputePipelineState:P->gdn_l2norm_b];
                [enc setBuffer:g->recur_gdn_qkv[gdn_idx] offset:0 atIndex:0];
                [enc setBytes:&nk length:4 atIndex:1]; [enc setBytes:&dk length:4 atIndex:2];
                [enc setBytes:&stride_f length:4 atIndex:3]; [enc setBytes:&eps length:4 atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(2u * nk, n_acc, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (op->kind == KONT_MG_OP_GDN_RECURRENCE && gdn_idx < g->n_recur_gdn && g->recur_gdn_qkv[gdn_idx]) {
                uint32_t nk = op->u[0], nv = op->u[1], dk = op->u[2], gate_act = op->u[3]; float eps = op->f[0];
                [enc setComputePipelineState:P->gdn_recur_b];
                [enc setBuffer:g->recur_gdn_qkv[gdn_idx] offset:0 atIndex:0];
                [enc setBuffer:g->recur_gdn_ba[gdn_idx]  offset:0 atIndex:1];
                mgt_bind_w(enc, g, op->weights[0], 2); mgt_bind_w(enc, g, op->weights[1], 3);
                mgt_bind_w(enc, g, op->weights[2], 4);
                [enc setBuffer:mgt_buf(g, op->bufs[2]) offset:0 atIndex:5];
                [enc setBuffer:mgt_buf(g, op->bufs[3]) offset:0 atIndex:6];
                [enc setBytes:&nk length:4 atIndex:7]; [enc setBytes:&nv length:4 atIndex:8];
                [enc setBytes:&dk length:4 atIndex:9]; [enc setBytes:&n_acc length:4 atIndex:10];
                [enc setBytes:&gate_act length:4 atIndex:11]; [enc setBytes:&eps length:4 atIndex:12];
                NSUInteger tg_gdn = (dk == 128u && P->gdn_recur_b.maxTotalThreadsPerThreadgroup >= 512u) ? 512u : 128u;
                [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(tg_gdn, 1, 1)];
                gdn_idx++;
            }
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -3;
        /* Advance host PLE 2-token history for exact accepted prefix `0..n_acc-1`. */
        for (uint32_t b = 0u; b < n_acc; ++b) {
            g->ple.x_tm2 = g->ple.x_tm1;
            g->ple.x_tm1 = (int64_t)g->recur_wave_toks[b];
        }
        return 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
