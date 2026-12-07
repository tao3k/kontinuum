/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Agnostic Metal 3 Single-Command-Buffer Graph Executor (`metal_graph_exec.m`):
 *   - Compiles & caches the unified generic MSL primitive library ONCE per device
 *   - Builds flat op streams driven purely by Gerbil Scheme Top-Level Model Modules
 *   - Replays the entire model in ONE Metal command buffer per token with zero
 *     per-op Scheme FFI overhead and zero per-model C/ObjC branches.
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_graph_internal.h"

static kont_mg_psos_t g_mg_psos;

/* Pure stateless PSO container: ALL Metal shaders (base B=1, batched B=1..64,
 * MoE, HC, PLE, GDN, and 2D-grid AMX) are synthesized and staged from Scheme
 * (`kernel/tile-pipeline/graph-*.ss`) via `kont_mtl_graph_load_msl_library`. */
static kont_mg_psos_t *mg_get_psos(id<MTLDevice> dev) {
    if (g_mg_psos.dev != dev) {
        g_mg_psos.dev = dev;
        g_mg_psos.lib = nil;
        g_mg_psos.batch_lib = nil;
        g_mg_psos.base_psos_ready = 0;
        g_mg_psos.batch_psos_ready = 0;
        for (uint32_t k = 0; k < 7u; ++k) {
            for (uint32_t t = 0; t < 32u; ++t) g_mg_psos.spec_psos[k][t] = nil;
        }
    }
    return &g_mg_psos;
}

kont_mtl_graph_t *kont_mtl_graph_create(kont_mtl_store_t *store, uint32_t max_seq_len) {
    if (!store || !store->dev) return NULL;
    @autoreleasepool {
        kont_mg_psos_t *psos = mg_get_psos(store->dev);
        if (!psos) return NULL;
        kont_mtl_graph_t *g = (kont_mtl_graph_t *)calloc(1u, sizeof(*g));
        if (!g) return NULL;
        g->store = store;
        g->psos = psos;
        g->queue = [store->dev newCommandQueue];
        g->dummy_buf = [store->dev newBufferWithLength:256u options:MTLResourceStorageModeShared];
        g->max_seq = (max_seq_len > 0u) ? max_seq_len : 2048u;
        g->logits_buf_id = KONT_MG_NONE_BUF;
        g->out_tok_buf_id = KONT_MG_NONE_BUF;
        g->out_val_buf_id = KONT_MG_NONE_BUF;
        if (!g->queue || !g->dummy_buf) { kont_mtl_graph_close(g); return NULL; }
        return g;
    }
}

void kont_mtl_graph_close(kont_mtl_graph_t *g) {
    if (!g) return;
    @autoreleasepool {
        kont_mg_batch_release(g);
        for (uint32_t i = 0; i < g->n_bufs; ++i) g->bufs[i] = nil;
        g->dummy_buf = nil;
        g->queue = nil;
        free(g->ops);
        free(g);
    }
}

void kont_mtl_graph_reset(kont_mtl_graph_t *g) {
    if (!g) return;
    g->pos = 0u;
    g->recur_inputs_saved = 0;
    g->ple.x_tm1 = g->ple.eos_id;
    g->ple.x_tm2 = g->ple.eos_id;
    @autoreleasepool {
        int need_blit = 0;
        for (uint32_t i = 0; i < g->n_bufs; ++i) {
            if (g->buf_storage[i] == 1u && g->bufs[i]) {
                memset([g->bufs[i] contents], 0, g->bufs[i].length);
            } else if (g->buf_storage[i] == 2u && g->bufs[i]) {
                need_blit = 1;
            }
        }
        if (need_blit) {
            id<MTLCommandBuffer> cb = [g->queue commandBuffer];
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            for (uint32_t i = 0; i < g->n_bufs; ++i) {
                if (g->buf_storage[i] == 2u && g->bufs[i]) {
                    [blit fillBuffer:g->bufs[i] range:NSMakeRange(0, g->bufs[i].length) value:0];
                }
            }
            [blit endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }
    }
}

int32_t kont_mtl_graph_alloc_buf(kont_mtl_graph_t *g, uint64_t n_bytes, uint32_t storage_kind) {
    if (!g || n_bytes == 0ULL || g->n_bufs >= KONT_MG_MAX_BUFS) return -1;
    @autoreleasepool {
        MTLResourceOptions opts = (storage_kind == 2u) ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
        uint64_t alloc_bytes = (storage_kind == 0u && n_bytes <= KONT_MG_BATCH_SCRATCH_CAP)
                             ? (n_bytes * (uint64_t)KONT_MG_MAX_BATCH) : n_bytes;
        id<MTLBuffer> b = [g->store->dev newBufferWithLength:(NSUInteger)alloc_bytes options:opts];
        if (!b) return -1;
        if (storage_kind == 1u) memset([b contents], 0, b.length);
        uint32_t id = g->n_bufs++;
        g->bufs[id] = b;
        g->buf_storage[id] = (uint8_t)storage_kind;
        g->buf_stride[id] = n_bytes;
        return (int32_t)id;
    }
}

int32_t kont_mtl_graph_bind_weight(kont_mtl_graph_t *g, const char *tensor_name) {
    if (!g || !tensor_name || g->n_weights >= KONT_MG_MAX_WEIGHTS) return -1;
    kont_mg_wref_t wr;
    if (!kont_mg_store_ensure_gpu_tensor(g->store, tensor_name, &wr)) return -1;
    uint32_t id = g->n_weights++;
    g->weights[id] = wr;
    return (int32_t)id;
}

int32_t kont_mtl_graph_bind_ple_table(kont_mtl_graph_t *g,
                                      const char *tensor_name,
                                      uint32_t target_buf_id,
                                      uint32_t n_heads,
                                      uint32_t head_dim,
                                      int32_t eos_id,
                                      const uint64_t *params,
                                      uint32_t n_params) {
    if (!g || !tensor_name || target_buf_id >= g->n_bufs || n_heads == 0u ||
        n_heads > KONT_MG_MAX_PLE_PRIMES || !params || n_params < 3u + n_heads) {
        return 0;
    }
    const kont_mg_tentry_t *te = kont_mg_store_find_tensor(g->store, tensor_name);
    if (!te || te->shard >= g->store->n_shards) return 0;
    kont_mg_ple_host_t *ple = &g->ple;
    memset(ple, 0, sizeof(*ple));
    ple->active = 1;
    ple->base = (const uint8_t *)g->store->shards[te->shard].mmap_base + te->abs_off;
    ple->ggml_type = te->ggml_type;
    ple->target_buf_id = target_buf_id;
    ple->n_heads = n_heads;
    ple->head_dim = head_dim;
    ple->vocab_rows = te->dims[1];
    ple->row_bytes = kont_mtl_tensor_bytes(te->ggml_type, head_dim);
    ple->eos_id = eos_id;
    ple->x_tm1 = eos_id;
    ple->x_tm2 = eos_id;
    for (uint32_t i = 0; i < 3u; ++i) ple->multipliers[i] = params[i];
    uint64_t off = 0ULL;
    for (uint32_t h = 0; h < n_heads; ++h) {
        ple->head_vocab_sizes[h] = params[3u + h];
        ple->head_offsets[h] = off;
        off += ple->head_vocab_sizes[h];
    }
    return 1;
}

int32_t kont_mtl_graph_append_op(kont_mtl_graph_t *g,
                                 uint32_t op_kind,
                                 const uint32_t bufs[8],
                                 const int32_t  weights[8],
                                 const uint32_t u[8],
                                 const float    f[4]) {
    if (!g || op_kind >= KONT_MG_OP_COUNT || g->n_ops >= KONT_MG_MAX_OPS) return -1;
    if (g->n_ops >= g->cap_ops) {
        uint32_t nc = g->cap_ops ? (g->cap_ops * 2u) : 512u;
        if (nc > KONT_MG_MAX_OPS) nc = KONT_MG_MAX_OPS;
        kont_mg_op_t *arr = (kont_mg_op_t *)realloc(g->ops, (size_t)nc * sizeof(*arr));
        if (!arr) return -2;
        g->ops = arr;
        g->cap_ops = nc;
    }
    kont_mg_op_t op;
    memset(&op, 0, sizeof(op));
    op.kind = op_kind;
    for (uint32_t i = 0; i < 8u; ++i) {
        op.bufs[i]    = bufs    ? bufs[i]    : KONT_MG_NONE_BUF;
        op.weights[i] = weights ? weights[i] : KONT_MG_NONE_WEIGHT;
        op.u[i]       = u       ? u[i]       : 0u;
    }
    for (uint32_t i = 0; i < 4u; ++i) op.f[i] = f ? f[i] : 0.0f;
    g->ops[g->n_ops++] = op;
    return 0;
}

void kont_mtl_graph_set_output(kont_mtl_graph_t *g,
                               uint32_t logits_buf_id,
                               uint32_t out_tok_buf_id,
                               uint32_t out_val_buf_id,
                               uint32_t vocab_size) {
    if (!g) return;
    g->logits_buf_id  = logits_buf_id;
    g->out_tok_buf_id = out_tok_buf_id;
    g->out_val_buf_id = out_val_buf_id;
    g->vocab_size     = vocab_size;
}

uint32_t kont_mtl_graph_vocab_size(const kont_mtl_graph_t *g) { return g ? g->vocab_size : 0u; }
uint32_t kont_mtl_graph_pos(const kont_mtl_graph_t *g)        { return g ? g->pos : 0u; }
uint32_t kont_mtl_graph_max_seq(const kont_mtl_graph_t *g)    { return g ? g->max_seq : 0u; }
uint32_t kont_mtl_graph_op_count(const kont_mtl_graph_t *g)   { return g ? g->n_ops : 0u; }

static inline id<MTLBuffer> mg_buf(kont_mtl_graph_t *g, uint32_t id) {
    return (id < g->n_bufs && g->bufs[id]) ? g->bufs[id] : g->dummy_buf;
}

static inline void mg_bind_w(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g, int32_t wid, NSUInteger slot) {
    if (wid >= 0 && (uint32_t)wid < g->n_weights) {
        const kont_mg_wref_t *w = &g->weights[wid];
        [enc setBuffer:g->store->chunks[w->chunk] offset:(NSUInteger)w->off atIndex:slot];
    } else {
        [enc setBuffer:g->dummy_buf offset:0 atIndex:slot];
    }
}

typedef struct {
    uint32_t n_q, n_kv, head_dim, rot_dim, pos, kv_slot, flags;
    float rope_base, eps;
} mg_qkv_prep_u_t;

typedef struct {
    uint32_t n_q, n_kv, head_dim, t_start, t_end, kv_cap, gated_q;
    float scale;
} mg_attn_u_t;

typedef struct {
    uint32_t H, E, K, flags;
    float eps;
} mg_router_u_t;

static void mg_encode_op(id<MTLComputeCommandEncoder> enc, kont_mtl_graph_t *g,
                         const kont_mg_op_t *op, uint32_t tok, uint32_t pos,
                         int run_lmhead, uint32_t write_logits) {
    kont_mg_psos_t *P = g->psos;
    switch (op->kind) {
    case KONT_MG_OP_EMBED: {
        uint32_t H = op->u[0], n_streams = op->u[1] ? op->u[1] : 1u;
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 0u;
        float sc = op->f[0];
        [enc setComputePipelineState:P->embed_gather];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBytes:&tok length:4 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&tt length:4 atIndex:4];
        [enc setBytes:&n_streams length:4 atIndex:5];
        [enc setBytes:&sc length:4 atIndex:6];
        [enc dispatchThreads:MTLSizeMake(H, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RMSNORM: {
        uint32_t n = op->u[0], has_w = (op->weights[0] >= 0) ? 1u : 0u;
        float eps = op->f[0];
        [enc setComputePipelineState:P->rmsnorm];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mg_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&n length:4 atIndex:3];
        [enc setBytes:&eps length:4 atIndex:4];
        [enc setBytes:&has_w length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RMSNORM_ADD: {
        uint32_t n = op->u[0]; float eps = op->f[0];
        [enc setComputePipelineState:P->rmsnorm_add];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mg_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&n length:4 atIndex:3];
        [enc setBytes:&eps length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_MERGE_NORM_SCALE: {
        uint32_t n = op->u[0], has_ls = (op->weights[1] >= 0) ? 1u : 0u;
        float eps = op->f[0];
        [enc setComputePipelineState:P->merge_norm_scale];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mg_bind_w(enc, g, op->weights[0], 2);
        mg_bind_w(enc, g, op->weights[1], 3);
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:4];
        [enc setBytes:&n length:4 atIndex:5];
        [enc setBytes:&eps length:4 atIndex:6];
        [enc setBytes:&has_ls length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_RESIDUAL_ADD: {
        uint32_t n = op->u[0]; float sc = op->f[0];
        [enc setComputePipelineState:P->residual_add];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBytes:&n length:4 atIndex:2];
        [enc setBytes:&sc length:4 atIndex:3];
        [enc dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_BROADCAST_CONCAT: {
        uint32_t H = op->u[0], ns = op->u[1] ? op->u[1] : 1u, order = op->u[2];
        uint32_t total = ns * 2u * H;
        [enc setComputePipelineState:P->broadcast_concat];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&ns length:4 atIndex:4];
        [enc setBytes:&order length:4 atIndex:5];
        [enc dispatchThreads:MTLSizeMake(total, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_LINEAR: {
        uint32_t N = op->u[0], K = op->u[1], add_y = op->u[2], n_rows = op->u[3] ? op->u[3] : 1u;
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 0u;
        id<MTLComputePipelineState> pso = P->gemv_f32;
        uint32_t rows_per_tg = 4u;
        if      (tt == 2u)  { pso = P->gemv_q4_0; rows_per_tg = 16u; }
        else if (tt == 8u)  { pso = P->gemv_q8_0; rows_per_tg = 16u; }
        else if (tt == 12u) { pso = P->gemv_q4_k; rows_per_tg = 16u; }
        else if (tt == 13u) { pso = P->gemv_q5_k; rows_per_tg = 16u; }
        else if (tt == 14u) { pso = P->gemv_q6_k; rows_per_tg = 16u; }
        else if (tt == 30u) { pso = P->gemv_bf16; }
        else if (tt == 1u)  { pso = P->gemv_f16; }
        [enc setComputePipelineState:pso];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBytes:&N length:4 atIndex:3];
        [enc setBytes:&K length:4 atIndex:4];
        [enc setBytes:&add_y length:4 atIndex:5];
        for (uint32_t r = 0u; r < n_rows; ++r) {
            [enc setBuffer:mg_buf(g, op->bufs[0]) offset:(NSUInteger)((uint64_t)r * (uint64_t)K * 4ULL) atIndex:1];
            [enc setBuffer:mg_buf(g, op->bufs[1]) offset:(NSUInteger)((uint64_t)r * (uint64_t)N * 4ULL) atIndex:2];
            [enc dispatchThreadgroups:MTLSizeMake((N + rows_per_tg - 1u) / rows_per_tg, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        break;
    }
    case KONT_MG_OP_GLU_LINEAR: {
        uint32_t N = op->u[0], K = op->u[1], act_kind = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        id<MTLComputePipelineState> pso = (tt == 8u) ? P->glu_q8_0
            : ((tt == 12u) ? P->glu_q4_k : ((tt == 13u) ? P->glu_q5_k : P->glu_q4_0));
        [enc setComputePipelineState:pso];
        mg_bind_w(enc, g, op->weights[0], 0);
        mg_bind_w(enc, g, op->weights[1], 1);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4];
        [enc setBytes:&K length:4 atIndex:5];
        [enc setBytes:&act_kind length:4 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_QKV_PREP: {
        uint32_t kv_cap = op->u[4];
        mg_qkv_prep_u_t pp;
        pp.n_q       = op->u[0];
        pp.n_kv      = op->u[1];
        pp.head_dim  = op->u[2];
        pp.rot_dim   = op->u[3] ? op->u[3] : op->u[2];
        pp.pos       = pos;
        pp.kv_slot   = (kv_cap > 0u) ? (pos % kv_cap) : pos;
        pp.flags     = op->u[5];
        pp.rope_base = op->f[0];
        pp.eps       = op->f[1];
        [enc setComputePipelineState:P->qkv_prep];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:2];
        mg_bind_w(enc, g, op->weights[0], 3);
        mg_bind_w(enc, g, op->weights[1], 4);
        mg_bind_w(enc, g, op->weights[2], 5);
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:6];
        [enc setBuffer:mg_buf(g, op->bufs[4]) offset:0 atIndex:7];
        [enc setBytes:&pp length:sizeof(pp) atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake(pp.n_q + pp.n_kv, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GQA_ATTN: {
        uint32_t kv_cap = op->u[3];
        mg_attn_u_t ap;
        ap.n_q      = op->u[0];
        ap.n_kv     = op->u[1];
        ap.head_dim = op->u[2];
        ap.t_end    = pos + 1u;
        ap.t_start  = (kv_cap > 0u && ap.t_end > kv_cap) ? (ap.t_end - kv_cap) : 0u;
        ap.kv_cap   = kv_cap;
        ap.gated_q  = op->u[4];
        ap.scale    = op->f[0];
        [enc setComputePipelineState:P->gqa_attn];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:3];
        [enc setBytes:&ap length:sizeof(ap) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(ap.n_q, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_ROUTER_TOPK: {
        mg_router_u_t rp = { op->u[0], op->u[1], op->u[2], op->u[3], op->f[0] };
        if (P->batch_psos_ready && P->router_norm_b && P->router_proj_b && P->router_sel_b && g->moe_tmp_buf) {
            uint32_t B1 = 1u, eff_k = rp.K;
            NSUInteger log_off = ((NSUInteger)rp.H * sizeof(float) + 255u) & ~(NSUInteger)255u;
            [enc setComputePipelineState:P->router_norm_b];
            [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
            mg_bind_w(enc, g, op->weights[1], 1);
            [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:2];
            [enc setBytes:&rp length:sizeof(rp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc setComputePipelineState:P->router_proj_b];
            [enc setBuffer:g->moe_tmp_buf offset:0 atIndex:0];
            mg_bind_w(enc, g, op->weights[0], 1);
            mg_bind_w(enc, g, op->weights[3], 2);
            [enc setBuffer:g->moe_tmp_buf offset:log_off atIndex:3];
            [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:4];
            [enc setBytes:&rp length:sizeof(rp) atIndex:5];
            [enc setBytes:&B1 length:4 atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake((rp.E + 3u) / 4u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setComputePipelineState:P->router_sel_b];
            [enc setBuffer:g->moe_tmp_buf offset:log_off atIndex:0];
            mg_bind_w(enc, g, op->weights[2], 1);
            [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBytes:&rp length:sizeof(rp) atIndex:4];
            [enc setBytes:&eff_k length:4 atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            break;
        }
        uint32_t tgs = (rp.E > 128u) ? 256u : 128u;
        [enc setComputePipelineState:P->router_topk];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mg_bind_w(enc, g, op->weights[0], 1);
        mg_bind_w(enc, g, op->weights[1], 2);
        mg_bind_w(enc, g, op->weights[2], 3);
        mg_bind_w(enc, g, op->weights[3], 4);
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:5];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:6];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:7];
        [enc setBytes:&rp length:sizeof(rp) atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(tgs, 1, 1)];
        break;
    }
    case KONT_MG_OP_MOE_GU: {
        uint32_t H = op->u[0], ff_e = op->u[1], top_k = op->u[2], act_kind = op->u[3];
        int split = (op->weights[1] >= 0);
        if (!split) {
            [enc setComputePipelineState:P->moe_gu_fused_q4_0];
            mg_bind_w(enc, g, op->weights[0], 0);
            [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
            [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
            [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
            [enc setBytes:&H length:4 atIndex:4];
            [enc setBytes:&ff_e length:4 atIndex:5];
            [enc setBytes:&act_kind length:4 atIndex:6];
        } else {
            uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 23u;
            [enc setComputePipelineState:(tt == 13u) ? P->moe_gu_split_q5_k : P->moe_gu_split_iq4xs];
            mg_bind_w(enc, g, op->weights[0], 0);
            mg_bind_w(enc, g, op->weights[1], 1);
            [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:2];
            [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:3];
            [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:4];
            [enc setBytes:&H length:4 atIndex:5];
            [enc setBytes:&ff_e length:4 atIndex:6];
            [enc setBytes:&act_kind length:4 atIndex:7];
        }
        [enc dispatchThreadgroups:MTLSizeMake((ff_e + 15u) / 16u, top_k, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_MOE_DOWN_ACC: {
        uint32_t H = op->u[0], ff_e = op->u[1], top_k = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 2u;
        id<MTLComputePipelineState> pso = (tt == 12u) ? P->moe_down_q4_k
            : ((tt == 13u) ? P->moe_down_q5_k : P->moe_down_q4_0);
        [enc setComputePipelineState:pso];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:4];
        [enc setBytes:&H length:4 atIndex:5];
        [enc setBytes:&ff_e length:4 atIndex:6];
        [enc setBytes:&top_k length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake((H + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_SHEXP_DOWN_ADD: {
        uint32_t H = op->u[0], ff = op->u[1];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 8u;
        [enc setComputePipelineState:(tt == 13u) ? P->shexp_down_q5_k : P->shexp_down_q8_0];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&ff length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake((H + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_GROUP_RMSNORM: {
        uint32_t H = op->u[0], ns = op->u[1]; float eps = op->f[0];
        [enc setComputePipelineState:P->hc_norm];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        mg_bind_w(enc, g, op->weights[0], 1);
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&ns length:4 atIndex:4];
        [enc setBytes:&eps length:4 atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(ns, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_DOWN_INJECT: {
        uint32_t N = op->u[0], CH = op->u[1], LR = op->u[2]; float inv_c = op->f[0];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 8u;
        [enc setComputePipelineState:(tt == 13u) ? P->hc_down_q5_k : P->hc_down_q8_0];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&N length:4 atIndex:4];
        [enc setBytes:&CH length:4 atIndex:5];
        [enc setBytes:&LR length:4 atIndex:6];
        [enc setBytes:&inv_c length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_UP_MIX: {
        uint32_t H = op->u[0], LR = op->u[1], ns = op->u[2];
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        [enc setComputePipelineState:P->hc_up_mix];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBytes:&H length:4 atIndex:4];
        [enc setBytes:&LR length:4 atIndex:5];
        [enc setBytes:&ns length:4 atIndex:6];
        [enc setBytes:&tt length:4 atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake((H + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_HC_POST_INJECT: {
        uint32_t H = op->u[0], ns = op->u[1];
        [enc setComputePipelineState:P->hc_post];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:2];
        [enc setBytes:&H length:4 atIndex:3];
        [enc setBytes:&ns length:4 atIndex:4];
        [enc dispatchThreads:MTLSizeMake(H, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_PLE_GATE_CONV: {
        uint32_t H = op->u[0], ns = op->u[1], dil = op->u[2]; float eps = op->f[0];
        [enc setComputePipelineState:P->ple_gate_conv];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:2];
        mg_bind_w(enc, g, op->weights[0], 3);
        mg_bind_w(enc, g, op->weights[1], 4);
        mg_bind_w(enc, g, op->weights[2], 5);
        mg_bind_w(enc, g, op->weights[3], 6);
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:7];
        [enc setBytes:&H length:4 atIndex:8];
        [enc setBytes:&pos length:4 atIndex:9];
        [enc setBytes:&ns length:4 atIndex:10];
        [enc setBytes:&dil length:4 atIndex:11];
        [enc setBytes:&eps length:4 atIndex:12];
        [enc dispatchThreadgroups:MTLSizeMake(ns, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_CONV_SILU: {
        uint32_t n_ch = op->u[0];
        [enc setComputePipelineState:P->gdn_conv];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mg_bind_w(enc, g, op->weights[0], 2);
        [enc setBytes:&n_ch length:4 atIndex:3];
        [enc dispatchThreads:MTLSizeMake(n_ch, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_L2NORM_QK: {
        uint32_t nk = op->u[0], dk = op->u[1]; float eps = op->f[0];
        [enc setComputePipelineState:P->gdn_l2norm];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBytes:&nk length:4 atIndex:1];
        [enc setBytes:&dk length:4 atIndex:2];
        [enc setBytes:&eps length:4 atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(2u * nk, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_GDN_RECURRENCE: {
        uint32_t nk = op->u[0], nv = op->u[1], dk = op->u[2], gate_act = op->u[3];
        float eps = op->f[0];
        [enc setComputePipelineState:P->gdn_recur];
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:1];
        mg_bind_w(enc, g, op->weights[0], 2);
        mg_bind_w(enc, g, op->weights[1], 3);
        mg_bind_w(enc, g, op->weights[2], 4);
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:5];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:6];
        [enc setBytes:&nk length:4 atIndex:7];
        [enc setBytes:&nv length:4 atIndex:8];
        [enc setBytes:&dk length:4 atIndex:9];
        [enc setBytes:&gate_act length:4 atIndex:10];
        [enc setBytes:&eps length:4 atIndex:11];
        [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        break;
    }
    case KONT_MG_OP_LM_HEAD_ARGMAX: {
        if (!run_lmhead) break;
        uint32_t V = op->u[0], H = op->u[1], n_blks = (V + 15u) / 16u;
        uint32_t tt = (op->weights[0] >= 0) ? g->weights[op->weights[0]].ggml_type : 14u;
        float softcap = op->f[0];
        [enc setComputePipelineState:P->lmhead_project];
        mg_bind_w(enc, g, op->weights[0], 0);
        [enc setBuffer:mg_buf(g, op->bufs[0]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[1]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:3];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:4];
        [enc setBytes:&V length:4 atIndex:5];
        [enc setBytes:&H length:4 atIndex:6];
        [enc setBytes:&tt length:4 atIndex:7];
        [enc setBytes:&softcap length:4 atIndex:8];
        [enc setBytes:&write_logits length:4 atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(n_blks, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:P->argmax_reduce];
        [enc setBuffer:mg_buf(g, op->bufs[2]) offset:0 atIndex:0];
        [enc setBuffer:mg_buf(g, op->bufs[3]) offset:0 atIndex:1];
        [enc setBuffer:mg_buf(g, op->bufs[4]) offset:0 atIndex:2];
        [enc setBuffer:mg_buf(g, op->bufs[5]) offset:0 atIndex:3];
        [enc setBytes:&n_blks length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    default: break;
    }
}

int32_t kont_mg_run_single_cb(kont_mtl_graph_t *g, int32_t tok_id, int run_lmhead, uint32_t write_logits) {
    if (!g || !g->psos || !g->psos->base_psos_ready) return -9;
    uint32_t utok = (tok_id >= 0 && (g->vocab_size == 0u || (uint32_t)tok_id < g->vocab_size))
                  ? (uint32_t)tok_id : 0u;
    if (g->ple.active && g->ple.target_buf_id < g->n_bufs) {
        kont_mg_ple_gather_host(&g->ple, tok_id, (float *)[g->bufs[g->ple.target_buf_id] contents]);
    }
    if (g->psos->batch_psos_ready && !g->moe_tmp_buf) {
        (void)kont_mg_ensure_batch_scratch(g, 65536ULL);
    }
    id<MTLCommandBuffer> cb = [g->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    for (uint32_t i = 0; i < g->n_ops; ++i) {
        mg_encode_op(enc, g, &g->ops[i], utok, g->pos, run_lmhead, write_logits);
    }
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted) return -3;
    g->ple.x_tm2 = g->ple.x_tm1;
    g->ple.x_tm1 = (int64_t)tok_id;
    g->pos++;
    return 0;
}

int32_t kont_mtl_graph_prefill(kont_mtl_graph_t *g, const int32_t *tokens, uint32_t n_tokens) {
    if (!g || (!tokens && n_tokens > 0u)) return -1;
    if (g->pos + n_tokens >= g->max_seq) return -2;
    @autoreleasepool {
        uint32_t off = 0u;
        while (off < n_tokens) {
            uint32_t chunk = n_tokens - off;
            if (chunk > KONT_MG_MAX_BATCH) chunk = KONT_MG_MAX_BATCH;
            if (chunk == 1u) {
                int32_t rc = kont_mg_run_single_cb(g, tokens[off], 0, 0u);
                if (rc != 0) return rc;
            } else {
                uint32_t st4[4] = {0};
                int32_t rc = kont_mtl_graph_begin_wave(g, tokens + off, chunk, 0, NULL, 0u);
                if (rc != 0) return rc;
                int32_t tk = kont_mtl_graph_submit_op_range(g, 0u, g->n_ops, chunk, g->pos, 0, 0u);
                if (tk < 0) return tk;
                rc = kont_mtl_graph_wait_ticket(g, tk);
                if (rc != 0) return rc;
                rc = kont_mtl_graph_end_wave(g, chunk, 0, 1, NULL, st4);
                if (rc != 0) return rc;
            }
            off += chunk;
        }
        return 0;
    }
}

int32_t kont_mtl_graph_step(kont_mtl_graph_t *g,
                            int32_t token_id,
                            float temperature,
                            uint64_t rng_seed,
                            uint32_t out_u32_4[4]) {
    if (!g || !out_u32_4 || g->pos >= g->max_seq) return -1;
    uint32_t write_l = (temperature > 1e-4f) ? 1u : 0u;
    @autoreleasepool {
        double t0 = kont_mtl_now_ms();
        int32_t rc = kont_mg_run_single_cb(g, token_id, 1, write_l);
        double dt_ms = kont_mtl_now_ms() - t0;
        if (rc != 0) return rc;

        uint32_t top_tok = 0u;
        float top_val = 0.0f;
        if (g->out_tok_buf_id < g->n_bufs) top_tok = *(const uint32_t *)[g->bufs[g->out_tok_buf_id] contents];
        if (g->out_val_buf_id < g->n_bufs) top_val = *(const float *)[g->bufs[g->out_val_buf_id] contents];

        int nan_inf = (!isfinite(top_val)) ? 1 : 0;
        int32_t chosen = (int32_t)top_tok;
        if (write_l && !nan_inf && g->logits_buf_id < g->n_bufs && g->vocab_size > 0u) {
            const float *logits = (const float *)[g->bufs[g->logits_buf_id] contents];
            chosen = kont_mtl_sample_topk_temp(logits, g->vocab_size, 40u, temperature, rng_seed);
        }
        out_u32_4[0] = (uint32_t)(chosen >= 0 ? chosen : 0);
        out_u32_4[1] = (uint32_t)nan_inf;
        out_u32_4[2] = (uint32_t)(dt_ms > 0.0 ? (dt_ms * 1000.0) : 1.0);
        out_u32_4[3] = g->pos;
        return 0;
    }
}

int32_t kont_mtl_graph_copy_buf(kont_mtl_graph_t *src_g,
                                uint32_t src_buf_id,
                                uint64_t src_off,
                                kont_mtl_graph_t *dst_g,
                                uint32_t dst_buf_id,
                                uint64_t dst_off,
                                uint64_t n_bytes) {
    if (!src_g || !dst_g || src_buf_id >= src_g->n_bufs || dst_buf_id >= dst_g->n_bufs) return -1;
    if (src_g->buf_storage[src_buf_id] == 2u || dst_g->buf_storage[dst_buf_id] == 2u) return -2;
    id<MTLBuffer> sb = src_g->bufs[src_buf_id], db = dst_g->bufs[dst_buf_id];
    if (!sb || !db) return -3;
    if (src_off + n_bytes > (uint64_t)sb.length || dst_off + n_bytes > (uint64_t)db.length) return -4;
    if (n_bytes > 0ULL) {
        memmove((uint8_t *)[db contents] + dst_off, (const uint8_t *)[sb contents] + src_off, (size_t)n_bytes);
    }
    return 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
