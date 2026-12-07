/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Thin Metal 3 Actuator for Unified EMMU-KV Speculative Tree Verification,
 * EMMU-KV Commit Compaction, Scheme-Synthesized AMX PSO Registration, and
 * Zero-Extra-RAM Self-Draft (`metal_graph_tree.m`).
 *
 * All tree DAG validation, ASCENT ancestor-mask cross-checks, greedy path
 * selection, race-free compaction plans, and Temporal-Causality expert masks
 * live in portable C11 EMMU-KV (`csrc/core/emmu_kv_tree.c`).
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_graph_internal.h"
#include <stdio.h>
#include <string.h>

static int32_t mgt_exec_emmu_kv_compact_1cb(kont_mtl_graph_t *g) {
    kont_emmu_kv_tree_plan_t *tm_dst = (kont_emmu_kv_tree_plan_t *)[g->emmu_kv_plan_buf contents];
    *tm_dst = g->emmu_kv.plan;

    id<MTLCommandBuffer> cb = [g->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:g->psos->kv_compact_tree];
    for (uint32_t i = 0u; i < g->n_ops; ++i) {
        const kont_mg_op_t *op = &g->ops[i];
        if (op->kind != KONT_MG_OP_QKV_PREP) continue;
        uint32_t kv_k_id = op->bufs[3], kv_v_id = op->bufs[4];
        if (kv_k_id >= g->n_bufs || kv_v_id >= g->n_bufs) continue;
        if (!g->bufs[kv_k_id] || !g->bufs[kv_v_id]) continue;
        uint32_t stride = op->u[1] * op->u[2];
        uint32_t kv_cap = op->u[4];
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
        NSString *fn = [NSString stringWithUTF8String:fn_name];
        id<MTLFunction> f = [lib newFunctionWithName:fn];
        if (!f) {
            fprintf(stderr, "[mtl-graph] Scheme AMX fn not found: %s\n", fn_name);
            return -4;
        }
        id<MTLComputePipelineState> pso = [g->psos->dev newComputePipelineStateWithFunction:f error:&err];
        if (!pso) {
            fprintf(stderr, "[mtl-graph] Scheme AMX PSO failed (%s): %s\n",
                    fn_name, err ? err.localizedDescription.UTF8String : "?");
            return -5;
        }
        g->psos->spec_psos[slot_kind][ggml_type] = pso;
        return 0;
    }
}

int32_t kont_mtl_graph_set_emmu_kv_causal_experts(kont_mtl_graph_t *g,
                                                  const uint64_t mask_u64_8[8],
                                                  uint32_t mask_active,
                                                  uint32_t expert_budget) {
    if (!g) return -1;
    kont_emmu_kv_tree_set_causal_experts(&g->emmu_kv, mask_u64_8, mask_active, expert_budget);
    return 0;
}

int32_t kont_mtl_graph_verify_batch(kont_mtl_graph_t *g,
                                    const int32_t *tokens,
                                    uint32_t n_tokens,
                                    float temperature,
                                    uint64_t rng_seed,
                                    int32_t *out_accepted,
                                    uint32_t out_u32_4[4]) {
    if (!g || !tokens || !out_accepted || !out_u32_4 || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    if (n_tokens == 1u || temperature > 1e-4f) {
        uint32_t s4[4] = {0};
        int32_t rc = kont_mtl_graph_step(g, tokens[0], temperature, rng_seed, s4);
        if (rc != 0) return rc;
        out_accepted[0] = (int32_t)s4[0];
        out_u32_4[0] = 1u; out_u32_4[1] = s4[1]; out_u32_4[2] = s4[2]; out_u32_4[3] = s4[3];
        return 0;
    }
    int32_t par[KONT_MG_MAX_BATCH];
    par[0] = -1;
    for (uint32_t i = 1u; i < n_tokens; ++i) par[i] = (int32_t)(i - 1u);
    return kont_mtl_graph_verify_tree_emmu_kv(g, tokens, par, NULL, n_tokens, 0u,
                                              temperature, rng_seed, out_accepted, out_u32_4);
}

int32_t kont_mtl_graph_verify_tree(kont_mtl_graph_t *g,
                                   const int32_t *tokens,
                                   const int32_t *parent_idx,
                                   uint32_t n_nodes,
                                   uint32_t active_topk_and_budget,
                                   float temperature,
                                   uint64_t rng_seed,
                                   int32_t *out_accepted,
                                   uint32_t out_u32_4[4]) {
    return kont_mtl_graph_verify_tree_emmu_kv(g, tokens, parent_idx, NULL, n_nodes,
                                              active_topk_and_budget, temperature, rng_seed,
                                              out_accepted, out_u32_4);
}

int32_t kont_mtl_graph_verify_tree_emmu_kv(kont_mtl_graph_t *g,
                                           const int32_t *tokens,
                                           const int32_t *parent_idx,
                                           const uint64_t *ascent_masks_opt,
                                           uint32_t n_nodes,
                                           uint32_t active_topk_and_budget,
                                           float temperature,
                                           uint64_t rng_seed,
                                           int32_t *out_accepted,
                                           uint32_t out_u32_4[4]) {
    if (!g || !tokens || !parent_idx || !out_accepted || !out_u32_4 ||
        n_nodes == 0u || n_nodes > KONT_MG_MAX_BATCH) return -1;
    if (n_nodes == 1u || temperature > 1e-4f) {
        uint32_t s4[4] = {0};
        int32_t rc = kont_mtl_graph_step(g, tokens[0], temperature, rng_seed, s4);
        if (rc != 0) return rc;
        out_accepted[0] = (int32_t)s4[0];
        out_u32_4[0] = 1u; out_u32_4[1] = s4[1]; out_u32_4[2] = s4[2]; out_u32_4[3] = s4[3];
        return 0;
    }
    @autoreleasepool {
        double t0 = kont_mtl_now_ms();
        kont_mg_scan_recurrent_bufs(g);
        uint32_t saved_pos = g->pos;
        int64_t saved_x1 = g->ple.x_tm1, saved_x2 = g->ple.x_tm2;

        /* 1. Stage tree in EMMU-KV (DAG check, ASCENT mask cross-check, GDN chain projection). */
        int32_t rc = kont_emmu_kv_tree_stage(&g->emmu_kv, saved_pos, tokens, parent_idx,
                                             n_nodes, ascent_masks_opt, (g->n_recur > 0u) ? 1 : 0);
        if (rc != 0) return rc;

        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> scb = [g->queue commandBuffer];
            kont_mg_snapshot_recurrent(g, scb, 1);
            [scb commit];
            [scb waitUntilCompleted];
        }

        /* 2. Execute ONE batched Metal forward pass consuming EMMU-KV's `plan`. */
        int32_t pred[KONT_MG_MAX_BATCH];
        uint32_t st4[4] = {0};
        rc = kont_mg_forward_batch_ex(g, g->emmu_kv.eff_tokens, g->emmu_kv.eff_n, 1,
                                      active_topk_and_budget, &g->emmu_kv.plan, pred, st4);
        if (rc != 0) return rc;

        /* 3. Commit verified greedy path & compaction plan inside EMMU-KV. */
        int32_t needs_compact = 0;
        int32_t n_acc_i = kont_emmu_kv_tree_commit_path(&g->emmu_kv, pred, out_accepted, &needs_compact);
        if (n_acc_i < 1) return -6;
        uint32_t n_acc = (uint32_t)n_acc_i;

        if (needs_compact) {
            rc = mgt_exec_emmu_kv_compact_1cb(g);
            if (rc != 0) return rc;
        }
        g->pos = g->emmu_kv.spine_len;

        /* 4. Exact recurrent-state replay on partial acceptance (GDN/PLE models). */
        if (g->n_recur > 0u && n_acc < g->emmu_kv.eff_n) {
            id<MTLCommandBuffer> rcb = [g->queue commandBuffer];
            kont_mg_snapshot_recurrent(g, rcb, 0);
            [rcb commit];
            [rcb waitUntilCompleted];
            g->pos = saved_pos;
            g->ple.x_tm1 = saved_x1;
            g->ple.x_tm2 = saved_x2;
            uint32_t r4[4] = {0};
            if (n_acc == 1u) {
                rc = kont_mg_run_single_cb(g, g->emmu_kv.eff_tokens[0], 0, 0u);
            } else {
                rc = kont_mg_forward_batch_ex(g, g->emmu_kv.eff_tokens, n_acc, 0,
                                              active_topk_and_budget, NULL, NULL, r4);
            }
            if (rc != 0) return rc;
        }

        double dt_ms = kont_mtl_now_ms() - t0;
        out_u32_4[0] = n_acc;
        out_u32_4[1] = st4[0];
        out_u32_4[2] = (uint32_t)(dt_ms > 0.0 ? (dt_ms * 1000.0) : 1.0);
        out_u32_4[3] = g->pos;
        return 0;
    }
}

int32_t kont_mtl_graph_self_draft(kont_mtl_graph_t *g,
                                  int32_t start_token,
                                  uint32_t n_draft,
                                  uint32_t draft_topk,
                                  int32_t eos_id,
                                  int32_t *out_draft) {
    if (!g || !out_draft || n_draft == 0u) return 0;
    if (n_draft > 16u) n_draft = 16u;
    if (g->pos + n_draft + 1u >= g->max_seq) return 0;
    @autoreleasepool {
        kont_mg_scan_recurrent_bufs(g);
        uint32_t saved_pos = g->pos;
        int64_t saved_x1 = g->ple.x_tm1, saved_x2 = g->ple.x_tm2;
        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> scb = [g->queue commandBuffer];
            kont_mg_snapshot_recurrent(g, scb, 1);
            [scb commit];
            [scb waitUntilCompleted];
        }
        uint32_t drafted = 0u;
        int32_t cur = start_token;
        for (uint32_t i = 0; i < n_draft; ++i) {
            int32_t nxt = 0;
            uint32_t st4[4] = {0};
            if (kont_mtl_graph_forward_batch(g, &cur, 1u, 1, draft_topk ? draft_topk : 2u, &nxt, st4) != 0) break;
            if (st4[0] != 0u) break;
            out_draft[drafted++] = nxt;
            cur = nxt;
            if (eos_id >= 0 && nxt == eos_id) break;
        }
        g->pos = saved_pos;
        g->ple.x_tm1 = saved_x1;
        g->ple.x_tm2 = saved_x2;
        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> rcb = [g->queue commandBuffer];
            kont_mg_snapshot_recurrent(g, rcb, 0);
            [rcb commit];
            [rcb waitUntilCompleted];
        }
        return (int32_t)drafted;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
