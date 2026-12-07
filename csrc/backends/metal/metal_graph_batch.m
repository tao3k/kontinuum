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
    g->moe_buckets_buf = nil;
    g->moe_tmp_buf = nil;
    g->moe_tmp_cap = 0ULL;
    for (uint32_t i = 0; i < g->n_recur; ++i) g->recur_snaps[i] = nil;
    g->n_recur = 0u;
    g->recur_scanned = 0;
}

static int mgb_ensure_scratch(kont_mtl_graph_t *g, uint64_t need_moe_tmp) {
    if (!g->toks_buf) {
        g->toks_buf = [g->store->dev newBufferWithLength:KONT_MG_MAX_BATCH * sizeof(uint32_t)
                                                options:MTLResourceStorageModeShared];
        if (!g->toks_buf) return 0;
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

static void mgb_scan_recurrent_bufs(kont_mtl_graph_t *g) {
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
    }
}

static void mgb_snapshot_recurrent(kont_mtl_graph_t *g, id<MTLCommandBuffer> cb, int to_snap) {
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
                          int run_lmhead, uint32_t active_topk, uint32_t *last_router_E, uint32_t *last_eff_k) {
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
        [enc setComputePipelineState:P->qmm_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&N length:4 atIndex:3];
        [enc setBytes:&K length:4 atIndex:4];
        [enc setBytes:&B length:4 atIndex:5];
        [enc setBytes:&tt length:4 atIndex:6];
        [enc setBytes:&add_y length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_GLU_LINEAR: {
        uint32_t N = op->u[0], K = op->u[1], act_kind = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        [enc setComputePipelineState:P->glu_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        mgb_bind_w(enc, g, op->weights[1], 1);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4];
        [enc setBytes:&K length:4 atIndex:5];
        [enc setBytes:&B length:4 atIndex:6];
        [enc setBytes:&tt length:4 atIndex:7];
        [enc setBytes:&act_kind length:4 atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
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
        [enc dispatchThreadgroups:MTLSizeMake(ap.n_q, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_ROUTER_TOPK: {
        kont_mg_router_u_t rp = { op->u[0], op->u[1], op->u[2], op->u[3], op->f[0] };
        uint32_t eff_k = (active_topk > 0u && active_topk < rp.K) ? active_topk : rp.K;
        *last_router_E = rp.E;
        *last_eff_k = eff_k;
        uint32_t tgs = (rp.E > 128u) ? 256u : 128u;
        [enc setComputePipelineState:P->router_topk_b];
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mgb_bind_w(enc, g, op->weights[0], 1);
        mgb_bind_w(enc, g, op->weights[1], 2);
        mgb_bind_w(enc, g, op->weights[2], 3);
        mgb_bind_w(enc, g, op->weights[3], 4);
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:5];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:6];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:7];
        [enc setBytes:&rp length:sizeof(rp) atIndex:8];
        [enc setBytes:&eff_k length:4 atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(tgs, 1, 1)];
        break;
    }
    case KONT_MG_OP_MOE_GU: {
        uint32_t H = op->u[0], ff_e = op->u[1], eff_k = *last_eff_k ? *last_eff_k : op->u[2];
        uint32_t act_kind = op->u[3], E = *last_router_E ? *last_router_E : 256u;
        /* Coalesce (b, k) pairs into unique experts + GPU indirect dispatch args */
        [enc setComputePipelineState:P->moe_coalesce_buckets];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:0];
        [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:1];
        [enc setBytes:&B length:4 atIndex:2];
        [enc setBytes:&eff_k length:4 atIndex:3];
        [enc setBytes:&E length:4 atIndex:4];
        [enc setBytes:&ff_e length:4 atIndex:5];
        [enc setBytes:&H length:4 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        int split = (op->weights[1] >= 0);
        if (!split) {
            [enc setComputePipelineState:P->moe_gu_bucket_q4_0];
            mgb_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
            [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:2];
            [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBytes:&H length:4 atIndex:4];
            [enc setBytes:&ff_e length:4 atIndex:5];
            [enc setBytes:&eff_k length:4 atIndex:6];
            [enc setBytes:&act_kind length:4 atIndex:7];
        } else {
            [enc setComputePipelineState:P->moe_gu_bucket_iq4xs];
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
        [enc dispatchThreadgroupsWithIndirectBuffer:g->moe_buckets_buf indirectBufferOffset:0
                              threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_MOE_DOWN_ACC: {
        uint32_t H = op->u[0], ff_e = op->u[1], eff_k = *last_eff_k ? *last_eff_k : op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        [enc setComputePipelineState:P->moe_down_bucket_amx];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:g->moe_buckets_buf offset:0 atIndex:2];
        [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&ff_e length:4 atIndex:5];
        [enc setBytes:&eff_k length:4 atIndex:6];
        [enc setBytes:&tt length:4 atIndex:7];
        [enc dispatchThreadgroupsWithIndirectBuffer:g->moe_buckets_buf indirectBufferOffset:12
                              threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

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
        [enc dispatchThreadgroups:MTLSizeMake((H + 31u) / 32u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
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
        [enc setComputePipelineState:P->hc_down_b_q8_0];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4];
        [enc setBytes:&CH length:4 atIndex:5];
        [enc setBytes:&LR length:4 atIndex:6];
        [enc setBytes:&B length:4 atIndex:7];
        [enc setBytes:&inv_c length:4 atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_UP_MIX: {
        uint32_t H = op->u[0], LR = op->u[1], ns = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        [enc setComputePipelineState:P->hc_up_mix_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&LR length:4 atIndex:5];
        [enc setBytes:&ns length:4 atIndex:6];
        [enc setBytes:&B length:4 atIndex:7];
        [enc setBytes:&tt length:4 atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((H + 31u) / 32u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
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
        [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_LM_HEAD_ARGMAX: {
        if (!run_lmhead) break;
        uint32_t V = op->u[0], H = op->u[1], n_blks = (V + 31u) / 32u;
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        float softcap = op->f[0];
        [enc setComputePipelineState:P->lmhead_project_b];
        mgb_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mgb_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:3];
        [enc setBytes:&V length:4 atIndex:4];
        [enc setBytes:&H length:4 atIndex:5];
        [enc setBytes:&B length:4 atIndex:6];
        [enc setBytes:&tt length:4 atIndex:7];
        [enc setBytes:&softcap length:4 atIndex:8];
        [enc setBytes:&n_blks length:4 atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(n_blks, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:P->argmax_reduce_b];
        [enc setBuffer:mgb_buf(g, op->bufs[2]) offset:0 atIndex:0];
        [enc setBuffer:mgb_buf(g, op->bufs[3]) offset:0 atIndex:1];
        [enc setBuffer:mgb_buf(g, op->bufs[4]) offset:0 atIndex:2];
        [enc setBuffer:mgb_buf(g, op->bufs[5]) offset:0 atIndex:3];
        [enc setBytes:&n_blks length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    default: break;
    }
}

int32_t kont_mtl_graph_forward_batch(kont_mtl_graph_t *g,
                                     const int32_t *tokens,
                                     uint32_t n_tokens,
                                     int32_t run_lmhead,
                                     uint32_t active_topk,
                                     int32_t *out_next_tokens,
                                     uint32_t out_u32_4[4]) {
    if (!g || !tokens || n_tokens == 0u || n_tokens > KONT_MG_MAX_BATCH) return -1;
    if (g->pos + n_tokens >= g->max_seq) return -2;
    @autoreleasepool {
        double t0 = kont_mtl_now_ms();
        uint64_t need_moe_tmp = (uint64_t)n_tokens * 8ULL * 4096ULL * sizeof(float);
        if (!mgb_ensure_scratch(g, need_moe_tmp)) return -4;

        uint32_t *tptr = (uint32_t *)[g->toks_buf contents];
        for (uint32_t b = 0; b < n_tokens; ++b) {
            int32_t tk = tokens[b];
            tptr[b] = (tk >= 0 && (g->vocab_size == 0u || (uint32_t)tk < g->vocab_size)) ? (uint32_t)tk : 0u;
        }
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

        id<MTLCommandBuffer> cb = [g->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        uint32_t last_E = 256u, last_k = 8u;
        for (uint32_t i = 0; i < g->n_ops; ++i) {
            mgb_encode_op(enc, g, &g->ops[i], n_tokens, g->pos, run_lmhead, active_topk, &last_E, &last_k);
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        double dt_ms = kont_mtl_now_ms() - t0;
        if (cb.status != MTLCommandBufferStatusCompleted) return -3;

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
        uint32_t last_u = bkt ? bkt[6] : 0u;
        if (out_u32_4) {
            out_u32_4[0] = nan_inf;
            out_u32_4[1] = (uint32_t)(dt_ms > 0.0 ? (dt_ms * 1000.0) : 1.0);
            out_u32_4[2] = g->pos;
            out_u32_4[3] = last_u * 100u;
        }
        return 0;
    }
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
        /* Single-token or stochastic temperature path: exact single step */
        uint32_t s4[4] = {0};
        int32_t rc = kont_mtl_graph_step(g, tokens[0], temperature, rng_seed, s4);
        if (rc != 0) return rc;
        out_accepted[0] = (int32_t)s4[0];
        out_u32_4[0] = 1u;
        out_u32_4[1] = s4[1];
        out_u32_4[2] = s4[2];
        out_u32_4[3] = s4[3];
        return 0;
    }
    @autoreleasepool {
        double t0 = kont_mtl_now_ms();
        mgb_scan_recurrent_bufs(g);
        uint32_t saved_pos = g->pos;
        int64_t saved_x1 = g->ple.x_tm1, saved_x2 = g->ple.x_tm2;
        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> scb = [g->queue commandBuffer];
            mgb_snapshot_recurrent(g, scb, 1);
            [scb commit];
            [scb waitUntilCompleted];
        }
        int32_t pred[KONT_MG_MAX_BATCH];
        uint32_t st4[4] = {0};
        int32_t rc = kont_mtl_graph_forward_batch(g, tokens, n_tokens, 1, 0u, pred, st4);
        if (rc != 0) return rc;

        /* Exact lossless greedy prefix match:
         * `tokens = [cur, d0, d1, ..., d_{k-1}]` (`n_tokens = 1 + k`)
         * `pred[0]` is target prediction after `cur`; if `pred[0] == d0`, accept `d0`, check `pred[1] == d1`, ...
         * Always emits `1 <= n_acc <= n_tokens` verified target tokens! */
        uint32_t n_acc = 0u;
        for (uint32_t i = 0; i < n_tokens; ++i) {
            out_accepted[n_acc++] = pred[i];
            if (i + 1u >= n_tokens || pred[i] != tokens[i + 1u]) break;
        }

        /* Rollback KV & recurrent state if partial acceptance (`n_acc < n_tokens`) */
        uint32_t committed_inputs = n_acc; /* inputs `[0 .. n_acc-1]` remain valid in KV/state! */
        if (committed_inputs < n_tokens) {
            g->pos = saved_pos + committed_inputs;
            if (g->n_recur > 0u) {
                id<MTLCommandBuffer> rcb = [g->queue commandBuffer];
                mgb_snapshot_recurrent(g, rcb, 0);
                [rcb commit];
                [rcb waitUntilCompleted];
                g->pos = saved_pos;
                g->ple.x_tm1 = saved_x1;
                g->ple.x_tm2 = saved_x2;
                /* Exact replay of only the accepted prefix (`run_lmhead = 0`) */
                uint32_t r4[4] = {0};
                if (committed_inputs == 1u) {
                    rc = kont_mg_run_single_cb(g, tokens[0], 0, 0u);
                } else {
                    rc = kont_mtl_graph_forward_batch(g, tokens, committed_inputs, 0, 0u, NULL, r4);
                }
                if (rc != 0) return rc;
            }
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
        mgb_scan_recurrent_bufs(g);
        uint32_t saved_pos = g->pos;
        int64_t saved_x1 = g->ple.x_tm1, saved_x2 = g->ple.x_tm2;
        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> scb = [g->queue commandBuffer];
            mgb_snapshot_recurrent(g, scb, 1);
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
        /* Restore exact target KV pos & recurrent state (0 side-effects!) */
        g->pos = saved_pos;
        g->ple.x_tm1 = saved_x1;
        g->ple.x_tm2 = saved_x2;
        if (g->n_recur > 0u) {
            id<MTLCommandBuffer> rcb = [g->queue commandBuffer];
            mgb_snapshot_recurrent(g, rcb, 0);
            [rcb commit];
            [rcb waitUntilCompleted];
        }
        return (int32_t)drafted;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
