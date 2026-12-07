/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Agnostic Metal 3 Batched Multi-Token Verification, Expert-Coalesced MoE,
 * Exact Recurrent-State Rollback & Zero-Extra-RAM Self-Draft (`metal_graph_batch.m`).
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_graph_internal.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static id<MTLComputePipelineState> mgb_spec_pso(kont_mg_psos_t *P, uint32_t kind, uint32_t tt) {
    static NSString *const kNames[7] = {
        @"mg_qmm_amx", @"mg_glu_amx", @"mg_lmhead_amx", @"mg_moe_dn_c1", @"mg_moe_dn_amx",
        @"mg_qmm_amx", @"mg_lmhead_amx"
    };
    if (kind >= 7u || tt >= 32u) return nil;
    if (P->spec_psos[kind][tt]) return P->spec_psos[kind][tt];
    if (!P->batch_lib) {
        fprintf(stderr, "[mtl-graph] batch MSL library not staged by Scheme yet (kind=%u tt=%u)\n", kind, tt);
        return nil;
    }
    @autoreleasepool {
        MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
        [fc setConstantValue:&tt type:MTLDataTypeUInt atIndex:0];
        if (kind == 0u || kind == 2u || kind == 5u || kind == 6u) {
            bool b64 = (kind == 5u || kind == 6u);
            [fc setConstantValue:&b64 type:MTLDataTypeBool atIndex:1];
        }
        NSError *err = nil;
        id<MTLFunction> fn = [P->batch_lib newFunctionWithName:kNames[kind] constantValues:fc error:&err];
        if (!fn) {
            fprintf(stderr, "[mtl-graph] spec fn %s kind=%u tt=%u failed: %s\n",
                    kNames[kind].UTF8String, kind, tt, err ? err.localizedDescription.UTF8String : "?");
            return nil;
        }
        id<MTLComputePipelineState> pso = [P->dev newComputePipelineStateWithFunction:fn error:&err];
        if (!pso) {
            fprintf(stderr, "[mtl-graph] spec pso %s kind=%u tt=%u failed: %s\n",
                    kNames[kind].UTF8String, kind, tt, err ? err.localizedDescription.UTF8String : "?");
            return nil;
        }
        P->spec_psos[kind][tt] = pso;
        return pso;
    }
}

static inline id<MTLComputePipelineState> mgb_gemv_b1_pso(kont_mg_psos_t *P, uint32_t tt) {
    switch (tt) {
    case 2u:  return P->gemv_q4_0;
    case 8u:  return P->gemv_q8_0;
    case 12u: return P->gemv_q4_k;
    case 13u: return P->gemv_q5_k;
    case 14u: return P->gemv_q6_k;
    case 30u: return P->gemv_bf16;
    case 1u:  return P->gemv_f16;
    default:  return P->gemv_f32;
    }
}

static inline id<MTLBuffer> mgb_buf(kont_mtl_graph_t *g, uint32_t id) {
    return (id < g->n_bufs && g->bufs[id]) ? g->bufs[id] : g->dummy_buf;
}

static inline void mgb_bind_w(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g, int32_t wid, NSUInteger slot) {
    if (wid >= 0 && (uint32_t)wid < g->n_weights) {
        const kont_mg_wref_t *w = &g->weights[wid];
        [enc setBuffer:g->store->chunks[w->chunk] offset:(NSUInteger)w->off atIndex:slot];
    } else {
        [enc setBuffer:g->dummy_buf offset:0 atIndex:slot];
    }
}

void kont_mg_batch_release(kont_mtl_graph_t *g) {
    if (!g) return;
    g->toks_buf = nil;
    g->emmu_kv_plan_buf = nil;
    g->moe_buckets_buf = nil;
    g->moe_tmp_buf = nil;
    g->moe_tmp_cap = 0ULL;
    for (uint32_t i = 0; i < g->n_recur; ++i) g->recur_snaps[i] = nil;
    for (uint32_t i = 0; i < g->n_recur_gdn; ++i) { g->recur_gdn_qkv[i] = nil; g->recur_gdn_ba[i] = nil; }
    g->recur_ple_h4 = nil; g->recur_ple_k = nil; g->recur_ple_v = nil;
    g->n_recur = 0u; g->n_recur_gdn = 0u;
    g->recur_scanned = 0; g->recur_inputs_saved = 0;
}

int kont_mg_ensure_batch_scratch(kont_mtl_graph_t *g, uint64_t need_moe_tmp) {
    if (!g->toks_buf) {
        g->toks_buf = [g->store->dev newBufferWithLength:KONT_MG_MAX_BATCH * sizeof(uint32_t)
                                                options:MTLResourceStorageModeShared];
        if (!g->toks_buf) return 0;
    }
    if (!g->emmu_kv_plan_buf) {
        g->emmu_kv_plan_buf = [g->store->dev newBufferWithLength:sizeof(kont_emmu_kv_tree_plan_t)
                                                        options:MTLResourceStorageModeShared];
        if (!g->emmu_kv_plan_buf) return 0;
        memset([g->emmu_kv_plan_buf contents], 0, sizeof(kont_emmu_kv_tree_plan_t));
    }
    if (!g->moe_buckets_buf) {
        /* sizeof(MgMoeBuckets) <= 16 KB */
        g->moe_buckets_buf = [g->store->dev newBufferWithLength:16384u
                                                       options:MTLResourceStorageModeShared];
        if (!g->moe_buckets_buf) return 0;
    }
    if (need_moe_tmp > g->moe_tmp_cap) {
        uint64_t sz = (need_moe_tmp < (4ULL * 1024ULL * 1024ULL)) ? (4ULL * 1024ULL * 1024ULL) : need_moe_tmp;
        g->moe_tmp_buf = [g->store->dev newBufferWithLength:(NSUInteger)sz
                                                   options:MTLResourceStorageModePrivate];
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
            MTLResourceOptions opts = (g->buf_storage[bid] == 2u)
                                    ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
            id<MTLBuffer> snap = [g->store->dev newBufferWithLength:g->bufs[bid].length options:opts];
            if (snap) {
                g->recur_ids[g->n_recur] = bid;
                g->recur_snaps[g->n_recur] = snap;
                g->n_recur++;
            }
        }
        /* Pre-allocate per-layer Private input buffers for <1.5ms recurrent-only replay (Quint INV-14). */
        if (op->kind == KONT_MG_OP_GDN_RECURRENCE && g->n_recur_gdn < 64u) {
            id<MTLBuffer> bq = mgb_buf(g, op->bufs[0]), bb = mgb_buf(g, op->bufs[1]);
            g->recur_gdn_qkv[g->n_recur_gdn] = [g->store->dev newBufferWithLength:bq.length options:MTLResourceStorageModePrivate];
            g->recur_gdn_ba[g->n_recur_gdn]  = [g->store->dev newBufferWithLength:bb.length options:MTLResourceStorageModePrivate];
            g->n_recur_gdn++;
        } else if (op->kind == KONT_MG_OP_PLE_GATE_CONV && !g->recur_ple_h4) {
            g->recur_ple_h4 = [g->store->dev newBufferWithLength:mgb_buf(g, op->bufs[0]).length options:MTLResourceStorageModePrivate];
            g->recur_ple_k  = [g->store->dev newBufferWithLength:mgb_buf(g, op->bufs[1]).length options:MTLResourceStorageModePrivate];
            g->recur_ple_v  = [g->store->dev newBufferWithLength:mgb_buf(g, op->bufs[2]).length options:MTLResourceStorageModePrivate];
        }
    }
}

void kont_mg_snapshot_recurrent(kont_mtl_graph_t *g, id<MTLCommandBuffer> cb, int to_snap) {
    if (g->n_recur == 0u) return;
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    for (uint32_t i = 0; i < g->n_recur; ++i) {
        id<MTLBuffer> live = g->bufs[g->recur_ids[i]];
        id<MTLBuffer> snap = g->recur_snaps[i];
        if (live && snap) {
            if (to_snap) [blit copyFromBuffer:live sourceOffset:0 toBuffer:snap destinationOffset:0 size:live.length];
            else         [blit copyFromBuffer:snap sourceOffset:0 toBuffer:live destinationOffset:0 size:live.length];
        }
    }
    [blit endEncoding];
}

static void mgb_encode_op(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g,
                          const kont_mg_op_t *op, uint32_t B, uint32_t pos0,
                          int run_lmhead, uint32_t active_topk, uint32_t expert_budget,
                          uint32_t *last_router_E, uint32_t *last_eff_k, uint32_t *last_top_w_buf) {
    kont_mg_psos_t *P = g->psos;
    switch (op->kind) {
    case KONT_MG_OP_EMBED: {
        uint32_t H = op->u[0], ns = op->u[1] ? op->u[1] : 1u;
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 0u;
        float sc = op->f[0];
        [enc setComputePipelineState:P->embed_gather_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:g->toks_buf offset:0 atIndex:2];
        [enc setBytes:&B length:4 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&tt length:4 atIndex:5];
        [enc setBytes:&ns length:4 atIndex:6];
        [enc setBytes:&sc length:4 atIndex:7];
        [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RMSNORM: {
        uint32_t n = op->u[0], has_w = (op->weights[0] >= 0) ? 1u : 0u; float eps = op->f[0];
        [enc setComputePipelineState:P->rmsnorm_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mgb_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&n length:4 atIndex:3];
        [enc setBytes:&eps length:4 atIndex:4];
        [enc setBytes:&has_w length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RMSNORM_ADD: {
        uint32_t n = op->u[0]; float eps = op->f[0];
        [enc setComputePipelineState:P->rmsnorm_add_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mgb_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&n length:4 atIndex:3];
        [enc setBytes:&eps length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_MERGE_NORM_SCALE: {
        uint32_t n = op->u[0], has_ls = (op->weights[1] >= 0) ? 1u : 0u; float eps = op->f[0];
        [enc setComputePipelineState:P->merge_norm_scale_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mgb_bind_w(enc, g, op->weights[0], 2);
        mgb_bind_w(enc, g, op->weights[1], 3);
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:4];
        [enc setBytes:&n length:4 atIndex:5];
        [enc setBytes:&eps length:4 atIndex:6];
        [enc setBytes:&has_ls length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RESIDUAL_ADD: {
        uint32_t n_tot = op->u[0] * B; float sc = op->f[0];
        [enc setComputePipelineState:P->residual_add];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBytes:&n_tot length:4 atIndex:2];
        [enc setBytes:&sc length:4 atIndex:3];
        [enc dispatchThreads:MTLSizeMake(n_tot, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_LINEAR: {
        uint32_t N = op->u[0], K = op->u[1], add_y = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 0u;
        if (B == 1u) {
            [enc setComputePipelineState:mgb_gemv_b1_pso(P, tt)];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBytes:&N length:4 atIndex:3]; [enc setBytes:&K length:4 atIndex:4]; [enc setBytes:&add_y length:4 atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        if (B <= 4u && P->qmm_sb) {
            [enc setComputePipelineState:P->qmm_sb];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBytes:&N length:4 atIndex:3]; [enc setBytes:&K length:4 atIndex:4]; [enc setBytes:&B length:4 atIndex:5];
            [enc setBytes:&add_y length:4 atIndex:6]; [enc setBytes:&tt length:4 atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        /* Zero-spill 2D-grid Scheme AMX (Lean Thm 12): BM=16 (slot 5) for N<=8192 -> 2x-4x TGs/core! */
        uint32_t use_bm16 = (N <= 8192u) ? 1u : 0u;
        uint32_t tile_m   = use_bm16 ? 16u : 32u;
        [enc setComputePipelineState:mgb_spec_pso(P, use_bm16 ? 5u : 0u, tt)];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&N length:4 atIndex:3]; [enc setBytes:&K length:4 atIndex:4];
        [enc setBytes:&B length:4 atIndex:5]; [enc setBytes:&add_y length:4 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + tile_m - 1u) / tile_m, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_GLU_LINEAR: {
        uint32_t N = op->u[0], K = op->u[1], act_kind = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        if (B == 1u && (tt == 2u || tt == 8u || tt == 12u)) {
            [enc setComputePipelineState:(tt == 8u ? P->glu_q8_0 : (tt == 12u ? P->glu_q4_k : P->glu_q4_0))];
            mgb_bind_w(enc, g, op->weights[0], 0); mgb_bind_w(enc, g, op->weights[1], 1);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:2]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:3];
            [enc setBytes:&N length:4 atIndex:4]; [enc setBytes:&K length:4 atIndex:5]; [enc setBytes:&act_kind length:4 atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        if (B <= 4u && P->glu_sb) {
            [enc setComputePipelineState:P->glu_sb];
            mgb_bind_w(enc, g, op->weights[0], 0); mgb_bind_w(enc, g, op->weights[1], 1);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:2]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:3];
            [enc setBytes:&N length:4 atIndex:4]; [enc setBytes:&K length:4 atIndex:5]; [enc setBytes:&B length:4 atIndex:6];
            [enc setBytes:&act_kind length:4 atIndex:7]; [enc setBytes:&tt length:4 atIndex:8];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        [enc setComputePipelineState:mgb_spec_pso(P, 1u, tt)];
        mgb_bind_w(enc, g, op->weights[0], 0); mgb_bind_w(enc, g, op->weights[1], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4]; [enc setBytes:&K length:4 atIndex:5];
        [enc setBytes:&B length:4 atIndex:6]; [enc setBytes:&act_kind length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_QKV_PREP: {
        uint32_t kv_cap = op->u[4];
        kont_mg_qkv_prep_u_t pp = { op->u[0], op->u[1], op->u[2], op->u[3] ? op->u[3] : op->u[2],
                                    pos0, 0u, op->u[5], op->f[0], op->f[1] };
        [enc setComputePipelineState:P->qkv_prep_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
        mgb_bind_w(enc, g, op->weights[0], 3);
        mgb_bind_w(enc, g, op->weights[1], 4);
        mgb_bind_w(enc, g, op->weights[2], 5);
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:6];
        [enc setBuffer:mgb_buf(g, op->bufs[4]) offset:0 atIndex:7];
        [enc setBytes:&pp length:sizeof(pp) atIndex:8];
        [enc setBytes:&kv_cap length:4 atIndex:9];
        [enc setBuffer:g->emmu_kv_plan_buf offset:0 atIndex:10];
        [enc dispatchThreadgroups:MTLSizeMake(pp.n_q + pp.n_kv, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GQA_ATTN: {
        uint32_t kv_cap = op->u[3];
        kont_mg_attn_u_t ap = { op->u[0], op->u[1], op->u[2], 0u, pos0 + 1u, kv_cap, op->u[4], op->f[0] };
        [enc setComputePipelineState:P->gqa_attn_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:3];
        [enc setBytes:&ap length:sizeof(ap) atIndex:4];
        [enc setBuffer:g->emmu_kv_plan_buf offset:0 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(ap.n_q, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_ROUTER_TOPK: {
        kont_mg_router_u_t rp = { op->u[0], op->u[1], op->u[2], op->u[3], op->f[0] };
        uint32_t eff_k = (active_topk > 0u && active_topk < rp.K) ? active_topk : rp.K;
        *last_router_E = rp.E; *last_eff_k = eff_k; *last_top_w_buf = op->bufs[2];
        NSUInteger log_off = ((NSUInteger)B * rp.H * sizeof(float) + 255u) & ~(NSUInteger)255u;
        [enc setComputePipelineState:P->router_norm_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0]; mgb_bind_w(enc, g, op->weights[1], 1);
        [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:P->router_proj_b];
        [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:0]; mgb_bind_w(enc, g, op->weights[0], 1);
        mgb_bind_w(enc, g, op->weights[3], 2); [enc setBuffer:g->moe_tmp_buf offset:log_off atIndex:3];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:4];
        [enc setBytes:&rp length:sizeof(rp) atIndex:5]; [enc setBytes:&B length:4 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake((rp.E + 3u) / 4u, (B + 7u) / 8u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:P->router_sel_b];
        [enc setBuffer:g->moe_tmp_buf offset:log_off atIndex:0]; mgb_bind_w(enc, g, op->weights[2], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2]; [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&rp length:sizeof(rp) atIndex:4]; [enc setBytes:&eff_k length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        break;
    }
    case KONT_MG_OP_MOE_GU: {
        uint32_t H = op->u[0], ff_e = op->u[1], eff_k = *last_eff_k ? *last_eff_k : op->u[2];
        uint32_t act_kind = op->u[3], E = *last_router_E ? *last_router_E : 256u;
        /* Coalesce (b, k) pairs into unique experts + optional expert_budget + GPU indirect dispatch */
        [enc setComputePipelineState:P->moe_coalesce_buckets];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:0];
        [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:1];
        [enc setBytes:&B length:4 atIndex:2];
        [enc setBytes:&eff_k length:4 atIndex:3];
        [enc setBytes:&E length:4 atIndex:4];
        [enc setBytes:&ff_e length:4 atIndex:5];
        [enc setBytes:&H length:4 atIndex:6];
        [enc setBuffer:mgb_buf(g, *last_top_w_buf) offset:0 atIndex:7];
        [enc setBytes:&expert_budget length:4 atIndex:8];
        [enc setBuffer:g->emmu_kv_plan_buf offset:0 atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        int split = (op->weights[1] >= 0);
        id<MTLComputePipelineState> gu_psos[2] = {
            split ? P->moe_gu_c1_iq4xs  : P->moe_gu_c1_q4_0,
            split ? P->moe_gu_amx_iq4xs : P->moe_gu_amx_q4_0
        };
        const NSUInteger gu_offs[2] = { 0u, 24u };
        uint32_t max_q = (B == 1u) ? 1u : 2u;
        for (uint32_t q = 0u; q < max_q; ++q) {
            [enc setComputePipelineState:gu_psos[q]];
            if (!split) {
                mgb_bind_w(enc, g, op->weights[0], 0);
                [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
                [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:2];
                [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
                [enc setBytes:&H length:4 atIndex:4];
                [enc setBytes:&ff_e length:4 atIndex:5];
                [enc setBytes:&eff_k length:4 atIndex:6];
                [enc setBytes:&act_kind length:4 atIndex:7];
            } else {
                mgb_bind_w(enc, g, op->weights[0], 0);
                mgb_bind_w(enc, g, op->weights[1], 1);
                [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:2];
                [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:3];
                [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:4];
                [enc setBytes:&H length:4 atIndex:5];
                [enc setBytes:&ff_e length:4 atIndex:6];
                [enc setBytes:&eff_k length:4 atIndex:7];
                [enc setBytes:&act_kind length:4 atIndex:8];
            }
            [enc dispatchThreadgroupsWithIndirectBuffer:g->moe_buckets_buf indirectBufferOffset:gu_offs[q]
                                  threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        break;
    }
    case KONT_MG_OP_MOE_DOWN_ACC: {
        uint32_t H = op->u[0], ff_e = op->u[1], eff_k = *last_eff_k ? *last_eff_k : op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        const NSUInteger dn_offs[2] = { 12u, 36u };
        uint32_t max_q = (B == 1u) ? 1u : 2u;
        for (uint32_t q = 0u; q < max_q; ++q) {
            [enc setComputePipelineState:mgb_spec_pso(P, 3u + q, tt)];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
            [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:2];
            [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:3];
            [enc setBytes:&H length:4 atIndex:4];
            [enc setBytes:&ff_e length:4 atIndex:5];
            [enc setBytes:&eff_k length:4 atIndex:6];
            [enc dispatchThreadgroupsWithIndirectBuffer:g->moe_buckets_buf indirectBufferOffset:dn_offs[q]
                                  threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }

        [enc setComputePipelineState:P->moe_down_reduce];
        [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&eff_k length:4 atIndex:4];
        [enc setBytes:&B length:4 atIndex:5];
        [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_SHEXP_DOWN_ADD: {
        uint32_t H = op->u[0], ff = op->u[1];
        [enc setComputePipelineState:P->shexp_down_add_b_q8_0];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&ff length:4 atIndex:5];
        [enc setBytes:&B length:4 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake((H + 63u) / 64u, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_GROUP_RMSNORM: {
        uint32_t H = op->u[0], ns = op->u[1]; float eps = op->f[0];
        [enc setComputePipelineState:P->hc_norm_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mgb_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&ns length:4 atIndex:4];
        [enc setBytes:&eps length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(ns, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_DOWN_INJECT: {
        uint32_t N = op->u[0], CH = op->u[1], LR = op->u[2]; float inv_c = op->f[0];
        if (B <= 4u && P->hc_down_sb_q8_0) {
            [enc setComputePipelineState:P->hc_down_sb_q8_0];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBytes:&N length:4 atIndex:4]; [enc setBytes:&CH length:4 atIndex:5]; [enc setBytes:&LR length:4 atIndex:6];
            [enc setBytes:&B length:4 atIndex:7]; [enc setBytes:&inv_c length:4 atIndex:8];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        [enc setComputePipelineState:P->hc_down_b_q8_0];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4]; [enc setBytes:&CH length:4 atIndex:5]; [enc setBytes:&LR length:4 atIndex:6];
        [enc setBytes:&B length:4 atIndex:7]; [enc setBytes:&inv_c length:4 atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_UP_MIX: {
        uint32_t H = op->u[0], LR = op->u[1], ns = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        if (B <= 4u && P->hc_up_mix_sb) {
            [enc setComputePipelineState:P->hc_up_mix_sb];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBytes:&H length:4 atIndex:4]; [enc setBytes:&LR length:4 atIndex:5]; [enc setBytes:&ns length:4 atIndex:6];
            [enc setBytes:&B length:4 atIndex:7]; [enc setBytes:&tt length:4 atIndex:8];
            [enc dispatchThreadgroups:MTLSizeMake((H + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            break;
        }
        [enc setComputePipelineState:P->hc_up_mix_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4]; [enc setBytes:&LR length:4 atIndex:5]; [enc setBytes:&ns length:4 atIndex:6];
        [enc setBytes:&B length:4 atIndex:7]; [enc setBytes:&tt length:4 atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((H + 63u) / 64u, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_POST_INJECT: {
        uint32_t H = op->u[0], ns = op->u[1];
        [enc setComputePipelineState:P->hc_post_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&ns length:4 atIndex:4];
        [enc setBytes:&B length:4 atIndex:5];
        [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_PLE_GATE_CONV: {
        uint32_t H = op->u[0], ns = op->u[1], dil = op->u[2]; float eps = op->f[0];
        [enc setComputePipelineState:P->ple_gate_conv_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
        mgb_bind_w(enc, g, op->weights[0], 3);
        mgb_bind_w(enc, g, op->weights[1], 4);
        mgb_bind_w(enc, g, op->weights[2], 5);
        mgb_bind_w(enc, g, op->weights[3], 6);
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:7];
        [enc setBytes:&H length:4 atIndex:8];
        [enc setBytes:&pos0 length:4 atIndex:9];
        [enc setBytes:&ns length:4 atIndex:10];
        [enc setBytes:&dil length:4 atIndex:11];
        [enc setBytes:&B length:4 atIndex:12];
        [enc setBytes:&eps length:4 atIndex:13];
        [enc dispatchThreadgroups:MTLSizeMake(ns, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_CONV_SILU: {
        uint32_t n_ch = op->u[0];
        uint32_t stride_f = (uint32_t)(g->buf_stride[op->bufs[0]] / sizeof(float));
        [enc setComputePipelineState:P->gdn_conv_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mgb_bind_w(enc, g, op->weights[0], 2);
        [enc setBytes:&n_ch length:4 atIndex:3];
        [enc setBytes:&stride_f length:4 atIndex:4];
        [enc setBytes:&B length:4 atIndex:5];
        [enc dispatchThreads:MTLSizeMake(n_ch, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_L2NORM_QK: {
        uint32_t nk = op->u[0], dk = op->u[1]; float eps = op->f[0];
        uint32_t stride_f = (uint32_t)(g->buf_stride[op->bufs[0]] / sizeof(float));
        [enc setComputePipelineState:P->gdn_l2norm_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBytes:&nk length:4 atIndex:1];
        [enc setBytes:&dk length:4 atIndex:2];
        [enc setBytes:&stride_f length:4 atIndex:3];
        [enc setBytes:&eps length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(2u * nk, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_RECURRENCE: {
        uint32_t nk = op->u[0], nv = op->u[1], dk = op->u[2], gate_act = op->u[3]; float eps = op->f[0];
        [enc setComputePipelineState:P->gdn_recur_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mgb_bind_w(enc, g, op->weights[0], 2);
        mgb_bind_w(enc, g, op->weights[1], 3);
        mgb_bind_w(enc, g, op->weights[2], 4);
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:5];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:6];
        [enc setBytes:&nk length:4 atIndex:7];
        [enc setBytes:&nv length:4 atIndex:8];
        [enc setBytes:&dk length:4 atIndex:9];
        [enc setBytes:&B length:4 atIndex:10];
        [enc setBytes:&gate_act length:4 atIndex:11];
        [enc setBytes:&eps length:4 atIndex:12];
        NSUInteger tg_gdn = (dk == 128u && P->gdn_recur_b.maxTotalThreadsPerThreadgroup >= 512u) ? 512u : 128u;
        [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(tg_gdn, 1, 1)];
        break;
    }
    case KONT_MG_OP_LM_HEAD_ARGMAX: {
        if (!run_lmhead) break;
        uint32_t V = op->u[0], H = op->u[1];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        float softcap = op->f[0];
        if (B == 1u) {
            uint32_t n_blks = (V + 15u) / 16u, write_logits = 0u;
            [enc setComputePipelineState:P->lmhead_project];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
            [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:4];
            [enc setBytes:&V length:4 atIndex:5];
            [enc setBytes:&H length:4 atIndex:6];
            [enc setBytes:&tt length:4 atIndex:7];
            [enc setBytes:&softcap length:4 atIndex:8];
            [enc setBytes:&write_logits length:4 atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake(n_blks, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setComputePipelineState:P->argmax_reduce];
            [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:0];
            [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:1];
            [enc setBuffer:mgb_buf(g, op->bufs[4]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[5]) offset:0 atIndex:3];
            [enc setBytes:&n_blks length:4 atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            break;
        }
        uint32_t n_blks = (B <= 4u && P->lmhead_sb) ? ((V + 15u) / 16u) : ((V + 63u) / 64u);
        if (B <= 4u && P->lmhead_sb) {
            [enc setComputePipelineState:P->lmhead_sb];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:3];
            [enc setBytes:&V length:4 atIndex:4]; [enc setBytes:&H length:4 atIndex:5]; [enc setBytes:&B length:4 atIndex:6];
            [enc setBytes:&softcap length:4 atIndex:7]; [enc setBytes:&n_blks length:4 atIndex:8]; [enc setBytes:&tt length:4 atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake(n_blks, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:mgb_spec_pso(P, 2u, tt)];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1]; [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:3];
            [enc setBytes:&V length:4 atIndex:4]; [enc setBytes:&H length:4 atIndex:5]; [enc setBytes:&B length:4 atIndex:6];
            [enc setBytes:&softcap length:4 atIndex:7]; [enc setBytes:&n_blks length:4 atIndex:8];
            [enc dispatchThreadgroups:MTLSizeMake(n_blks, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }

        [enc setComputePipelineState:P->argmax_reduce_b];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:0]; [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[4]) offset:0 atIndex:2]; [enc setBuffer:mgb_buf(g, op->bufs[5]) offset:0 atIndex:3];
        [enc setBytes:&n_blks length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    default: break;
    }
}

int32_t kont_mg_forward_batch_ex(kont_mtl_graph_t *g,
                                 const int32_t *tokens,
                                 uint32_t n_tokens,
                                 int32_t run_lmhead,
                                 uint32_t active_topk_and_budget,
                                 const kont_emmu_kv_tree_plan_t *emmu_kv_plan,
                                 int32_t *out_next_tokens,
                                 uint32_t out_u32_4[4]) {
    if (!g || !tokens || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    if (!g->psos || !g->psos->batch_psos_ready) return -9;
    if (g->pos + n_tokens >= g->max_seq) return -2;
    @autoreleasepool {
        double t0 = kont_mtl_now_ms();
        uint32_t active_topk   = active_topk_and_budget & 0xFFu;
        uint32_t expert_budget = (active_topk_and_budget >> 8u) & 0xFFu;
        uint64_t need_moe_tmp  = (uint64_t)n_tokens * 8ULL * 8192ULL * sizeof(float);
        if (!kont_mg_ensure_batch_scratch(g, need_moe_tmp)) return -4;

        kont_emmu_kv_tree_plan_t *tm_dst = (kont_emmu_kv_tree_plan_t *)[g->emmu_kv_plan_buf contents];
        if (emmu_kv_plan) {
            *tm_dst = *emmu_kv_plan;
        } else {
            memset(tm_dst, 0, sizeof(*tm_dst));
            tm_dst->is_tree = 0u;
            tm_dst->spine_pos0 = g->pos;
            tm_dst->n_nodes = n_tokens;
        }

        uint32_t *tptr = (uint32_t *)[g->toks_buf contents];
        for (uint32_t b = 0; b < n_tokens; ++b) {
            int32_t tk = tokens[b];
            tptr[b] = (tk >= 0 && (g->vocab_size == 0u || (uint32_t)tk < g->vocab_size)) ? (uint32_t)tk : 0u;
            g->recur_wave_toks[b] = tk;
        }
        g->recur_wave_B = n_tokens;
        int save_recur_in = (g->n_recur > 0u && n_tokens > 1u && run_lmhead != 0);
        if (save_recur_in) g->recur_inputs_saved = 0;
        /* Gather host cold PLE rows for all B tokens sequentially */
        int64_t x1 = g->ple.x_tm1, x2 = g->ple.x_tm2;
        if (g->ple.active && g->ple.target_buf_id < g->n_bufs) {
            float *ple_dst = (float *)[g->bufs[g->ple.target_buf_id] contents];
            uint32_t ple_elems = (uint32_t)(g->buf_stride[g->ple.target_buf_id] / sizeof(float));
            kont_mg_ple_host_t tmp_ple = g->ple;
            for (uint32_t b = 0; b < n_tokens; ++b) {
                kont_mg_ple_gather_host(&tmp_ple, tokens[b], ple_dst + (size_t)b * ple_elems);
                tmp_ple.x_tm2 = tmp_ple.x_tm1;
                tmp_ple.x_tm1 = (int64_t)tokens[b];
            }
            x1 = tmp_ple.x_tm1;
            x2 = tmp_ple.x_tm2;
        }

        int do_prof = (getenv("KONT_MG_PROFILE") != NULL);
        double prof_ms[32];
        uint32_t prof_cnt[32];
        if (do_prof) { memset(prof_ms, 0, sizeof(prof_ms)); memset(prof_cnt, 0, sizeof(prof_cnt)); }

        if (!do_prof) {
            id<MTLCommandBuffer> cb = [g->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            uint32_t last_E = 256u, last_k = 8u, last_tw = KONT_MG_NONE_BUF, gdn_idx = 0u;
            for (uint32_t i = 0; i < g->n_ops; ++i) {
                const kont_mg_op_t *op = &g->ops[i];
                if (save_recur_in && op->kind == KONT_MG_OP_PLE_GATE_CONV && g->recur_ple_h4) {
                    [enc endEncoding];
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    id<MTLBuffer> b0 = mgb_buf(g, op->bufs[0]), b1 = mgb_buf(g, op->bufs[1]), b2 = mgb_buf(g, op->bufs[2]);
                    NSUInteger s0 = (NSUInteger)n_tokens * g->buf_stride[op->bufs[0]];
                    NSUInteger s1 = (NSUInteger)n_tokens * g->buf_stride[op->bufs[1]];
                    NSUInteger s2 = (NSUInteger)n_tokens * g->buf_stride[op->bufs[2]];
                    if (s0 > 0 && s0 <= b0.length) [bl copyFromBuffer:b0 sourceOffset:0 toBuffer:g->recur_ple_h4 destinationOffset:0 size:s0];
                    if (s1 > 0 && s1 <= b1.length) [bl copyFromBuffer:b1 sourceOffset:0 toBuffer:g->recur_ple_k  destinationOffset:0 size:s1];
                    if (s2 > 0 && s2 <= b2.length) [bl copyFromBuffer:b2 sourceOffset:0 toBuffer:g->recur_ple_v  destinationOffset:0 size:s2];
                    [bl endEncoding];
                    enc = [cb computeCommandEncoder];
                } else if (save_recur_in && op->kind == KONT_MG_OP_GDN_CONV_SILU && gdn_idx < g->n_recur_gdn && g->recur_gdn_qkv[gdn_idx]) {
                    /* Snapshot pre-conv qkv_gate & ba for <1.5ms 0-ULP recurrent-only replay! */
                    uint32_t ba_bid = (i + 2u < g->n_ops && g->ops[i + 2u].kind == KONT_MG_OP_GDN_RECURRENCE)
                                    ? g->ops[i + 2u].bufs[1] : KONT_MG_NONE_BUF;
                    [enc endEncoding];
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    id<MTLBuffer> bq = mgb_buf(g, op->bufs[0]);
                    NSUInteger sq = (NSUInteger)n_tokens * g->buf_stride[op->bufs[0]];
                    if (sq > 0 && sq <= bq.length) [bl copyFromBuffer:bq sourceOffset:0 toBuffer:g->recur_gdn_qkv[gdn_idx] destinationOffset:0 size:sq];
                    if (ba_bid < g->n_bufs && g->recur_gdn_ba[gdn_idx]) {
                        id<MTLBuffer> bb = mgb_buf(g, ba_bid);
                        NSUInteger sb = (NSUInteger)n_tokens * g->buf_stride[ba_bid];
                        if (sb > 0 && sb <= bb.length) [bl copyFromBuffer:bb sourceOffset:0 toBuffer:g->recur_gdn_ba[gdn_idx] destinationOffset:0 size:sb];
                    }
                    [bl endEncoding];
                    enc = [cb computeCommandEncoder];
                    gdn_idx++;
                }
                mgb_encode_op(enc, g, op, n_tokens, g->pos, run_lmhead,
                              active_topk, expert_budget, &last_E, &last_k, &last_tw);
            }
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted) return -3;
            if (save_recur_in) g->recur_inputs_saved = 1;
        } else {
            uint32_t last_E = 256u, last_k = 8u, last_tw = KONT_MG_NONE_BUF;
            for (uint32_t i = 0; i < g->n_ops; ++i) {
                id<MTLCommandBuffer> cb = [g->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                mgb_encode_op(enc, g, &g->ops[i], n_tokens, g->pos, run_lmhead,
                              active_topk, expert_budget, &last_E, &last_k, &last_tw);
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
                if (cb.status != MTLCommandBufferStatusCompleted) return -3;
                uint32_t k = g->ops[i].kind < 32u ? g->ops[i].kind : 31u;
                prof_ms[k] += (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
                prof_cnt[k]++;
            }
            double sum_ms = 0.0;
            for (uint32_t k = 0; k < 32u; ++k) sum_ms += prof_ms[k];
            fprintf(stderr, "[mg-profile B=%u topk=%u bud=%u total_gpu=%.2fms]", n_tokens, active_topk, expert_budget, sum_ms);
            for (uint32_t k = 0; k < 32u; ++k) {
                if (prof_cnt[k] > 0u && prof_ms[k] >= 0.05) {
                    fprintf(stderr, " op%u(x%u)=%.2fms", k, prof_cnt[k], prof_ms[k]);
                }
            }
            fprintf(stderr, "\n");
        }
        double dt_ms = kont_mtl_now_ms() - t0;

        g->ple.x_tm1 = x1;
        g->ple.x_tm2 = x2;
        g->pos += n_tokens;

        uint32_t nan_inf = 0u;
        if (run_lmhead && g->out_tok_buf_id < g->n_bufs && g->out_val_buf_id < g->n_bufs) {
            const uint32_t *ot = (const uint32_t *)[g->bufs[g->out_tok_buf_id] contents];
            const float    *ov = (const float    *)[g->bufs[g->out_val_buf_id] contents];
            for (uint32_t b = 0; b < n_tokens; ++b) {
                if (!isfinite(ov[b])) nan_inf = 1u;
                if (out_next_tokens) out_next_tokens[b] = (int32_t)ot[b];
            }
        }
        const uint32_t *bkt = (const uint32_t *)[g->moe_buckets_buf contents];
        uint32_t last_u = bkt ? bkt[12] : 0u;
        if (out_u32_4) {
            out_u32_4[0] = nan_inf;
            out_u32_4[1] = (uint32_t)(dt_ms > 0.0 ? (dt_ms * 1000.0) : 1.0);
            out_u32_4[2] = g->pos;
            out_u32_4[3] = last_u * 100u;
        }
        return 0;
    }
}

int32_t kont_mtl_graph_forward_batch(kont_mtl_graph_t *g,
                                     const int32_t *tokens,
                                     uint32_t n_tokens,
                                     int32_t run_lmhead,
                                     uint32_t active_topk,
                                     int32_t *out_next_tokens,
                                     uint32_t out_u32_4[4]) {
    return kont_mg_forward_batch_ex(g, tokens, n_tokens, run_lmhead, active_topk, NULL,
                                    out_next_tokens, out_u32_4);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
