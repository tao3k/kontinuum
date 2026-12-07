/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Stateless Metal 3 Hardware Actuator (`metal_graph_actuator.m`).
 *
 * Architectural Boundary Contract (`runtime/emmu-kv/actuator-boundary.json`,
 * ADR-0151, Lean 4 ContinuationBatchFoldingSafety, Quint INV-1..16):
 *   - ZERO tree logic, ZERO batch orchestration loops, ZERO policy in C!
 *   - ALL EMMU-KV tree staging, DAG validation, greedy/stochastic verification,
 *     stratum slicing (8L/CB), fiber yielding, and SRFI-226 delimited continuations
 *     live strictly in Scheme (`runtime/decode/continuation-batch.ss`, `runtime/emmu-kv/`).
 *   - Exposes ONLY thin stateless GPU primitives:
 *       1. `kont_mtl_graph_load_msl_library` / `register_amx_pso` (PSO installation)
 *       2. `kont_mtl_graph_begin_wave` / `submit_op_range` / `poll_ticket` /
 *          `wait_ticket` / `release_tickets` / `end_wave` (async CB ticket ring)
 *       3. `kont_mtl_graph_compact_kv_plan` (1-CB KV compaction from Scheme POD plan)
 *       4. `kont_mtl_graph_set_pos` / `has_recurrent` / `recur_*` (recurrent actuators)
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
            for (uint32_t d = 0; d < P->n_dyn_psos && d < KONT_GPU_MAX_DYN_PSOS; ++d) P->dyn_psos[d] = nil;
            P->n_dyn_psos = 0u;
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
        g->wave_gdn_readonly = 0; /* explicit full snapshot clears readonly-GDN mode (used for B > 8) */
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        kont_mg_snapshot_recurrent(g, cb, 1);
        [cb commit];
        return 0;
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
        return 0;
    }
}

/* Fast <1.5ms 0-ULP recurrent-only replay for accepted prefix `n_acc` (Quint INV-14):
 * replays ONLY PLE + GDN recurrent ops from the cached pre-conv inputs — ZERO MoE/Linear/Attn! */
int32_t kont_mtl_graph_recur_replay(kont_mtl_graph_t *g, uint32_t n_acc) {
    if (!g || n_acc == 0u) return 0;
    if (g->n_recur == 0u) return 0;
    if (!g->recur_inputs_saved || n_acc > g->recur_wave_B) {
        for (uint32_t i = 0u; i < n_acc; ++i) {
            int32_t rc = kont_mg_run_single_cb(g, g->recur_wave_toks[i], 0, 0u);
            if (rc != 0) return rc;
        }
        return 0;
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
        g->wave_gdn_readonly = 0;
        return 0;
    }
}

/* Stateless Metal scratch & recurrent-buffer memory helpers (moved from deleted
 * `metal_graph_op_encode.m`; zero opcode dispatch policy!). */
void kont_mg_batch_release(kont_mtl_graph_t *g) {
    if (!g) return;
    kont_mtl_graph_release_tickets(g);
    g->toks_buf = nil; g->emmu_kv_plan_buf = nil; g->moe_buckets_buf = nil;
    g->moe_tmp_buf = nil; g->moe_tmp_cap = 0ULL;
    for (uint32_t i = 0; i < g->n_recur; ++i) g->recur_snaps[i] = nil;
    for (uint32_t i = 0; i < g->n_recur_gdn; ++i) { g->recur_gdn_qkv[i] = nil; g->recur_gdn_ba[i] = nil; }
    g->recur_ple_h4 = nil; g->recur_ple_k = nil; g->recur_ple_v = nil;
    g->n_recur = 0u; g->n_recur_gdn = 0u; g->recur_scanned = 0; g->recur_inputs_saved = 0;
}

int kont_mg_ensure_batch_scratch(kont_mtl_graph_t *g, uint64_t need_moe_tmp) {
    id<MTLDevice> dev = g->store->dev;
    if (!g->toks_buf && !(g->toks_buf = [dev newBufferWithLength:KONT_MG_MAX_BATCH * sizeof(uint32_t) options:MTLResourceStorageModeShared])) return 0;
    if (!g->emmu_kv_plan_buf) {
        g->emmu_kv_plan_buf = [dev newBufferWithLength:sizeof(kont_emmu_kv_tree_plan_t) options:MTLResourceStorageModeShared];
        if (!g->emmu_kv_plan_buf) return 0;
        memset([g->emmu_kv_plan_buf contents], 0, sizeof(kont_emmu_kv_tree_plan_t));
    }
    if (!g->moe_buckets_buf && !(g->moe_buckets_buf = [dev newBufferWithLength:16384u options:MTLResourceStorageModeShared])) return 0;
    if (need_moe_tmp > g->moe_tmp_cap) {
        uint64_t sz = (need_moe_tmp < (4ULL << 20)) ? (4ULL << 20) : need_moe_tmp;
        g->moe_tmp_buf = [dev newBufferWithLength:(NSUInteger)sz options:MTLResourceStorageModePrivate];
        if (!g->moe_tmp_buf) return 0;
        g->moe_tmp_cap = sz;
    }
    return 1;
}

void kont_mg_scan_recurrent_bufs(kont_mtl_graph_t *g) {
    if (g->recur_scanned) return;
    g->recur_scanned = 1;
    uint8_t seen[KONT_MG_MAX_BUFS];
    memset(seen, 0, sizeof(seen));
    for (uint32_t i = 0; i < g->n_ops; ++i) {
        const kont_mg_op_t *op = &g->ops[i];
        uint32_t bid = KONT_MG_NONE_BUF;
        if (op->kind == KONT_MG_OP_GDN_RECURRENCE) bid = op->bufs[2];
        else if (op->kind == KONT_MG_OP_GDN_CONV_SILU) bid = op->bufs[1];
        else if (op->kind == KONT_MG_OP_PLE_GATE_CONV) bid = op->bufs[3];
        if (bid < g->n_bufs && !seen[bid] && g->n_recur < 256u && g->bufs[bid]) {
            seen[bid] = 1u;
            MTLResourceOptions opts = (g->buf_storage[bid] == 2u) ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
            id<MTLBuffer> snap = [g->store->dev newBufferWithLength:g->bufs[bid].length options:opts];
            if (snap) {
                g->recur_ids[g->n_recur] = bid;
                g->recur_is_gdn_s[g->n_recur] = (op->kind == KONT_MG_OP_GDN_RECURRENCE) ? 1u : 0u;
                g->recur_snaps[g->n_recur++] = snap;
            }
        }
        if (op->kind == KONT_MG_OP_GDN_RECURRENCE && g->n_recur_gdn < 64u) {
            g->recur_gdn_qkv[g->n_recur_gdn] = [g->store->dev newBufferWithLength:mgt_buf(g, op->bufs[0]).length options:MTLResourceStorageModePrivate];
            g->recur_gdn_ba[g->n_recur_gdn]  = [g->store->dev newBufferWithLength:mgt_buf(g, op->bufs[1]).length options:MTLResourceStorageModePrivate];
            g->n_recur_gdn++;
        } else if (op->kind == KONT_MG_OP_PLE_GATE_CONV && !g->recur_ple_h4) {
            g->recur_ple_h4 = [g->store->dev newBufferWithLength:mgt_buf(g, op->bufs[0]).length options:MTLResourceStorageModePrivate];
            g->recur_ple_k  = [g->store->dev newBufferWithLength:mgt_buf(g, op->bufs[1]).length options:MTLResourceStorageModePrivate];
            g->recur_ple_v  = [g->store->dev newBufferWithLength:mgt_buf(g, op->bufs[2]).length options:MTLResourceStorageModePrivate];
        }
    }
}

void kont_mg_snapshot_recurrent(kont_mtl_graph_t *g, id<MTLCommandBuffer> cb, int to_snap) {
    if (g->n_recur == 0u) return;
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    for (uint32_t i = 0; i < g->n_recur; ++i) {
        if (g->wave_gdn_readonly && g->recur_is_gdn_s[i]) continue;
        id<MTLBuffer> live = g->bufs[g->recur_ids[i]], snap = g->recur_snaps[i];
        if (live && snap) {
            if (to_snap) [blit copyFromBuffer:live sourceOffset:0 toBuffer:snap destinationOffset:0 size:live.length];
            else         [blit copyFromBuffer:snap sourceOffset:0 toBuffer:live destinationOffset:0 size:live.length];
        }
    }
    [blit endEncoding];
}

/* -------------------------------------------------------------------------
 * Stateless Blind Dispatch-Tape Metal Sidecar (ADR-0158, policy_bits == 0)
 * ------------------------------------------------------------------------- */
#include <sys/resource.h>

uint32_t kont_mtl_graph_op_kind(const kont_mtl_graph_t *g, uint32_t op_idx) {
    if (!g || op_idx >= g->n_ops) return 0xFFFFFFFFu;
    return g->ops[op_idx].kind;
}

int32_t kont_mtl_graph_read_op(const kont_mtl_graph_t *g,
                               uint32_t op_idx,
                               uint32_t out[KONT_GPU_OP_META_U32S]) {
    if (!g || !out || op_idx >= g->n_ops) return -1;
    const kont_mg_op_t *op = &g->ops[op_idx];
    memset(out, 0, KONT_GPU_OP_META_U32S * sizeof(uint32_t));
    out[0] = op->kind;
    for (uint32_t i = 0u; i < 8u; ++i) {
        out[1u + i]  = op->bufs[i];
        out[9u + i]  = (uint32_t)op->weights[i];
        out[17u + i] = (op->weights[i] >= 0 && (uint32_t)op->weights[i] < g->n_weights)
                     ? g->weights[op->weights[i]].ggml_type : 0u;
        out[25u + i] = op->u[i];
    }
    for (uint32_t i = 0u; i < 4u; ++i) {
        uint32_t bits = 0u;
        memcpy(&bits, &op->f[i], sizeof(bits));
        out[33u + i] = bits;
    }
    for (uint32_t i = 0u; i < 3u; ++i) {
        uint32_t bid = op->bufs[i];
        out[37u + i] = (bid < g->n_bufs) ? (uint32_t)g->buf_stride[bid] : 0u;
    }
    return 0;
}

int32_t kont_mtl_graph_wave_state(const kont_mtl_graph_t *g, uint32_t out[4]) {
    if (!g || !out) return -1;
    out[0] = (uint32_t)(g->wave_save_recur_in ? 1u : 0u);
    out[1] = (uint32_t)(g->wave_gdn_readonly ? 1u : 0u);
    out[2] = g->n_recur_gdn;
    out[3] = g->recur_ple_h4 ? 1u : 0u;
    return 0;
}

int32_t kont_mtl_graph_resolve_pso(kont_mtl_graph_t *g,
                                   uint32_t lib_slot,
                                   const char *fn_name,
                                   int32_t spec_kind,
                                   int32_t has_tt,
                                   uint32_t tt,
                                   int32_t has_b64,
                                   uint32_t b64) {
    if (!g || !g->psos || !fn_name || g->psos->n_dyn_psos >= KONT_GPU_MAX_DYN_PSOS) return -1;
    @autoreleasepool {
        kont_mg_psos_t *P = g->psos;
        id<MTLComputePipelineState> pso = nil;
        if (spec_kind >= 0 && spec_kind < 7 && tt < 32u && P->spec_psos[spec_kind][tt]) {
            pso = P->spec_psos[spec_kind][tt];
        } else {
            id<MTLLibrary> lib = (lib_slot == 0u) ? P->lib : P->batch_lib;
            if (!lib) return -2;
            NSError *err = nil;
            NSString *ns = [NSString stringWithUTF8String:fn_name];
            if (!ns) return -3;
            id<MTLFunction> fn = nil;
            if (has_tt || has_b64) {
                MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
                if (has_tt) { [fc setConstantValue:&tt type:MTLDataTypeUInt atIndex:0]; }
                if (has_b64) { bool vb = (b64 != 0u); [fc setConstantValue:&vb type:MTLDataTypeBool atIndex:1]; }
                fn = [lib newFunctionWithName:ns constantValues:fc error:&err];
            } else {
                fn = [lib newFunctionWithName:ns];
            }
            if (!fn) {
                fprintf(stderr, "[mtl-sidecar] resolve_pso fn=%s lib=%u tt=%u failed: %s\n",
                        fn_name, lib_slot, tt, err ? err.localizedDescription.UTF8String : "not found");
                return -4;
            }
            pso = [P->dev newComputePipelineStateWithFunction:fn error:&err];
            if (!pso) return -5;
            if (spec_kind >= 0 && spec_kind < 7 && tt < 32u) P->spec_psos[spec_kind][tt] = pso;
        }
        uint32_t id = P->n_dyn_psos++;
        P->dyn_psos[id] = pso;
        return (int32_t)id;
    }
}

static inline id<MTLBuffer> mgt_resolve_handle(kont_mtl_graph_t *g, uint32_t h, NSUInteger *base_off) {
    uint32_t tag = h & KONT_GPU_BUF_TAG_MASK;
    uint32_t idx = h & KONT_GPU_BUF_IDX_MASK;
    *base_off = 0u;
    switch (tag) {
    case KONT_GPU_BUF_SCRATCH: return (idx < g->n_bufs && g->bufs[idx]) ? g->bufs[idx] : g->dummy_buf;
    case KONT_GPU_BUF_WEIGHT:
        if (idx < g->n_weights) {
            const kont_mg_wref_t *w = &g->weights[idx];
            *base_off = (NSUInteger)w->off;
            return g->store->chunks[w->chunk];
        }
        return g->dummy_buf;
    case KONT_GPU_BUF_SPECIAL:
        if (idx == KONT_GPU_SPEC_TOKS && g->toks_buf) return g->toks_buf;
        if (idx == KONT_GPU_SPEC_PLAN && g->emmu_kv_plan_buf) return g->emmu_kv_plan_buf;
        if (idx == KONT_GPU_SPEC_BUCKETS && g->moe_buckets_buf) return g->moe_buckets_buf;
        if (idx == KONT_GPU_SPEC_MOE_TMP && g->moe_tmp_buf) return g->moe_tmp_buf;
        return g->dummy_buf;
    case KONT_GPU_BUF_REC_QKV: return (idx < g->n_recur_gdn && g->recur_gdn_qkv[idx]) ? g->recur_gdn_qkv[idx] : g->dummy_buf;
    case KONT_GPU_BUF_REC_BA:  return (idx < g->n_recur_gdn && g->recur_gdn_ba[idx])  ? g->recur_gdn_ba[idx]  : g->dummy_buf;
    case KONT_GPU_BUF_REC_PLE:
        if (idx == 0u && g->recur_ple_h4) return g->recur_ple_h4;
        if (idx == 1u && g->recur_ple_k)  return g->recur_ple_k;
        if (idx == 2u && g->recur_ple_v)  return g->recur_ple_v;
        return g->dummy_buf;
    default: return g->dummy_buf;
    }
}

int32_t kont_mtl_graph_write_buf(kont_mtl_graph_t *g, uint32_t buf_id, uint64_t off, const void *src, uint64_t nb) {
    if (!g || !src || buf_id >= g->n_bufs || !g->bufs[buf_id]) return -1;
    if (off + nb > (uint64_t)g->bufs[buf_id].length) return -2;
    void *dst = [g->bufs[buf_id] contents];
    if (!dst) return -3;
    memcpy((uint8_t *)dst + off, src, (size_t)nb);
    return 0;
}

int32_t kont_mtl_graph_read_buf(kont_mtl_graph_t *g, uint32_t buf_id, uint64_t off, void *dst, uint64_t nb) {
    if (!g || !dst || buf_id >= g->n_bufs || !g->bufs[buf_id]) return -1;
    if (off + nb > (uint64_t)g->bufs[buf_id].length) return -2;
    const void *src = [g->bufs[buf_id] contents];
    if (!src) return -3;
    memcpy(dst, (const uint8_t *)src + off, (size_t)nb);
    return 0;
}

int32_t kont_mtl_graph_begin_wave(kont_mtl_graph_t *g,
                                  const int32_t *tokens,
                                  uint32_t n_tokens,
                                  int32_t save_recur_in,
                                  const void *plan_bytes_opt,
                                  uint32_t plan_len) {
    if (!g || !tokens || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    if (!g->psos || !g->psos->batch_psos_ready) return -9;
    if (g->pos + n_tokens >= g->max_seq) return -2;
    if (plan_bytes_opt && plan_len < (uint32_t)sizeof(kont_emmu_kv_tree_plan_t)) return -2;
    @autoreleasepool {
        g->wave_t0_ms = kont_mtl_now_ms();
        uint64_t need_moe_tmp = (uint64_t)n_tokens * 8ULL * 8192ULL * sizeof(float);
        if (!kont_mg_ensure_batch_scratch(g, need_moe_tmp)) return -4;

        kont_emmu_kv_tree_plan_t *tm_dst = (kont_emmu_kv_tree_plan_t *)[g->emmu_kv_plan_buf contents];
        if (plan_bytes_opt) {
            memcpy(tm_dst, plan_bytes_opt, sizeof(*tm_dst));
        } else {
            memset(tm_dst, 0, sizeof(*tm_dst));
            tm_dst->is_tree = 0u;
            tm_dst->spine_pos0 = g->pos;
            tm_dst->n_nodes = n_tokens;
        }

        uint32_t *tptr = (uint32_t *)[g->toks_buf contents];
        for (uint32_t b = 0u; b < n_tokens; ++b) {
            int32_t tk = tokens[b];
            tptr[b] = (tk >= 0 && (g->vocab_size == 0u || (uint32_t)tk < g->vocab_size)) ? (uint32_t)tk : 0u;
            g->recur_wave_toks[b] = tk;
        }
        g->recur_wave_B = n_tokens;
        g->wave_save_recur_in = (save_recur_in != 0 && g->n_recur > 0u && n_tokens > 1u) ? 1 : 0;
        g->wave_gdn_readonly  = (save_recur_in == 2 && g->n_recur > 0u && n_tokens > 1u && n_tokens <= 8u) ? 1 : 0;
        if (g->wave_save_recur_in) g->recur_inputs_saved = 0;
        if (g->wave_gdn_readonly) {
            g->saved_ple_x1 = g->ple.x_tm1;
            g->saved_ple_x2 = g->ple.x_tm2;
            g->recur_snap_pos0 = g->pos;
        }

        g->wave_last_E = 256u;
        g->wave_last_k = 8u;
        g->wave_last_tw = KONT_MG_NONE_BUF;
        g->wave_gdn_idx = 0u;

        int64_t x1 = g->ple.x_tm1, x2 = g->ple.x_tm2;
        if (g->ple.active && g->ple.target_buf_id < g->n_bufs) {
            float *ple_dst = (float *)[g->bufs[g->ple.target_buf_id] contents];
            uint32_t ple_elems = (uint32_t)(g->buf_stride[g->ple.target_buf_id] / sizeof(float));
            kont_mg_ple_host_t tmp_ple = g->ple;
            for (uint32_t b = 0u; b < n_tokens; ++b) {
                kont_mg_ple_gather_host(&tmp_ple, tokens[b], ple_dst + (size_t)b * ple_elems);
                tmp_ple.x_tm2 = tmp_ple.x_tm1;
                tmp_ple.x_tm1 = (int64_t)tokens[b];
            }
            x1 = tmp_ple.x_tm1;
            x2 = tmp_ple.x_tm2;
        }
        g->wave_ple_x1 = x1;
        g->wave_ple_x2 = x2;
        return 0;
    }
}

/* Pure blind dispatch-tape replay loop (`policy_bits == 0`):
 * zero opcodes, zero kernel names, zero tile/batch selection branches! */
int32_t kont_mtl_graph_submit_tape(kont_mtl_graph_t *g,
                                   const void *tape_bytes,
                                   uint32_t n_dispatches,
                                   int32_t mark_recur_saved) {
    if (!g || !g->psos || (!tape_bytes && n_dispatches > 0u)) return -1;
    int32_t slot = -1;
    for (uint32_t k = 0u; k < KONT_MG_MAX_TICKETS; ++k) {
        uint32_t cand = (g->ticket_next + k) % KONT_MG_MAX_TICKETS;
        if (!g->ticket_active[cand]) {
            slot = (int32_t)cand;
            g->ticket_next = (cand + 1u) % KONT_MG_MAX_TICKETS;
            break;
        }
    }
    if (slot < 0) return -6;
    @autoreleasepool {
        const kont_gpu_dispatch_t *ds = (const kont_gpu_dispatch_t *)tape_bytes;
        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        if (!cb) return -7;
        id<MTLComputeCommandEncoder> enc = nil;
        for (uint32_t i = 0u; i < n_dispatches; ++i) {
            const kont_gpu_dispatch_t *d = &ds[i];
            if (d->kind == KONT_GPU_DISP_SNAP_REC) {
                if (enc) { [enc endEncoding]; enc = nil; }
                kont_mg_snapshot_recurrent(g, cb, 1);
                continue;
            }
            if (d->kind == KONT_GPU_DISP_BLIT_COPY) {
                if (enc) { [enc endEncoding]; enc = nil; }
                NSUInteger so = 0u, doff = 0u;
                id<MTLBuffer> sb = mgt_resolve_handle(g, d->buf_ids[0], &so);
                id<MTLBuffer> db = mgt_resolve_handle(g, d->buf_ids[1], &doff);
                so += (NSUInteger)d->buf_off[0];
                doff += (NSUInteger)d->buf_off[1];
                NSUInteger sz = (NSUInteger)d->grid[0];
                if (sz > 0u && so + sz <= sb.length && doff + sz <= db.length) {
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    [bl copyFromBuffer:sb sourceOffset:so toBuffer:db destinationOffset:doff size:sz];
                    [bl endEncoding];
                }
                continue;
            }
            if (d->pso_id >= g->psos->n_dyn_psos || !g->psos->dyn_psos[d->pso_id]) {
                if (enc) [enc endEncoding];
                return -8;
            }
            if (!enc) enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:g->psos->dyn_psos[d->pso_id]];
            uint32_t nb = (d->n_bufs <= KONT_GPU_DISP_MAX_BUFS) ? d->n_bufs : KONT_GPU_DISP_MAX_BUFS;
            for (uint32_t j = 0u; j < nb; ++j) {
                NSUInteger bo = 0u;
                id<MTLBuffer> buf = mgt_resolve_handle(g, d->buf_ids[j], &bo);
                [enc setBuffer:buf offset:bo + (NSUInteger)d->buf_off[j] atIndex:(NSUInteger)d->buf_slot[j]];
            }
            uint32_t ni = (d->n_imms <= KONT_GPU_DISP_MAX_IMMS) ? d->n_imms : KONT_GPU_DISP_MAX_IMMS;
            for (uint32_t j = 0u; j < ni; ++j) {
                uint32_t io = d->imm_off[j], il = d->imm_len[j];
                if (io + il <= KONT_GPU_DISP_IMM_BYTES && il > 0u) {
                    [enc setBytes:d->imm_data + io length:(NSUInteger)il atIndex:(NSUInteger)d->imm_slot[j]];
                }
            }
            MTLSize blk = MTLSizeMake(d->block[0], d->block[1], d->block[2]);
            if (d->kind == KONT_GPU_DISP_THREADS) {
                [enc dispatchThreads:MTLSizeMake(d->grid[0], d->grid[1], d->grid[2]) threadsPerThreadgroup:blk];
            } else if (d->kind == KONT_GPU_DISP_INDIRECT) {
                NSUInteger io = 0u;
                id<MTLBuffer> ib = mgt_resolve_handle(g, d->indir_buf, &io);
                [enc dispatchThreadgroupsWithIndirectBuffer:ib indirectBufferOffset:io + (NSUInteger)d->indir_off threadsPerThreadgroup:blk];
            } else {
                [enc dispatchThreadgroups:MTLSizeMake(d->grid[0], d->grid[1], d->grid[2]) threadsPerThreadgroup:blk];
            }
        }
        if (enc) [enc endEncoding];
        [cb commit];
        g->ticket_cbs[slot] = cb;
        g->ticket_active[slot] = 1u;
        if (mark_recur_saved) g->recur_inputs_saved = 1;
        return slot;
    }
}

int32_t kont_mtl_graph_poll_ticket(kont_mtl_graph_t *g, int32_t ticket) {
    if (!g || ticket < 0 || (uint32_t)ticket >= KONT_MG_MAX_TICKETS) return -1;
    if (!g->ticket_active[ticket] || !g->ticket_cbs[ticket]) return -1;
    MTLCommandBufferStatus st = g->ticket_cbs[ticket].status;
    if (st == MTLCommandBufferStatusCompleted) return 1;
    if (st == MTLCommandBufferStatusError) return -3;
    return 0;
}

int32_t kont_mtl_graph_wait_ticket(kont_mtl_graph_t *g, int32_t ticket) {
    if (!g || ticket < 0 || (uint32_t)ticket >= KONT_MG_MAX_TICKETS) return -1;
    if (!g->ticket_active[ticket] || !g->ticket_cbs[ticket]) return -1;
    id<MTLCommandBuffer> cb = g->ticket_cbs[ticket];
    if (cb.status < MTLCommandBufferStatusCompleted) {
        [cb waitUntilCompleted];
    }
    MTLCommandBufferStatus st = cb.status;
    g->ticket_cbs[ticket] = nil;
    g->ticket_active[ticket] = 0u;
    return (st == MTLCommandBufferStatusCompleted) ? 0 : -3;
}

void kont_mtl_graph_release_tickets(kont_mtl_graph_t *g) {
    if (!g) return;
    for (uint32_t k = 0u; k < KONT_MG_MAX_TICKETS; ++k) {
        if (g->ticket_active[k] && g->ticket_cbs[k]) {
            if (g->ticket_cbs[k].status < MTLCommandBufferStatusCompleted) {
                [g->ticket_cbs[k] waitUntilCompleted];
            }
            g->ticket_cbs[k] = nil;
            g->ticket_active[k] = 0u;
        }
    }
}

int32_t kont_mtl_graph_end_wave(kont_mtl_graph_t *g,
                                uint32_t n_tokens,
                                int32_t run_lmhead,
                                int32_t advance_pos,
                                int32_t *out_next_tokens,
                                uint32_t out_u32_4[4]) {
    if (!g || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    double dt_ms = kont_mtl_now_ms() - g->wave_t0_ms;
    if (advance_pos != 0) {
        g->ple.x_tm1 = g->wave_ple_x1;
        g->ple.x_tm2 = g->wave_ple_x2;
        g->pos += n_tokens;
    }
    uint32_t nan_inf = 0u;
    if (run_lmhead && g->out_tok_buf_id < g->n_bufs && g->out_val_buf_id < g->n_bufs) {
        const uint32_t *ot = (const uint32_t *)[g->bufs[g->out_tok_buf_id] contents];
        const float    *ov = (const float    *)[g->bufs[g->out_val_buf_id] contents];
        for (uint32_t b = 0u; b < n_tokens; ++b) {
            if (!isfinite(ov[b])) nan_inf = 1u;
            if (out_next_tokens) out_next_tokens[b] = (int32_t)ot[b];
        }
    }
    const uint32_t *bkt = g->moe_buckets_buf ? (const uint32_t *)[g->moe_buckets_buf contents] : NULL;
    uint32_t last_u = bkt ? bkt[12] : 0u;
    if (out_u32_4) {
        out_u32_4[0] = nan_inf;
        out_u32_4[1] = (uint32_t)(dt_ms > 0.0 ? (dt_ms * 1000.0) : 1.0);
        out_u32_4[2] = g->pos;
        out_u32_4[3] = last_u * 100u;
    }
    return 0;
}

int64_t kont_mtl_process_majflt(void) {
    struct rusage ru;
    memset(&ru, 0, sizeof(ru));
    if (getrusage(RUSAGE_SELF, &ru) != 0) return -1;
    return (int64_t)ru.ru_majflt;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
