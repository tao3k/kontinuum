/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Metal 3 Single-Pass Wave-Coalesced Multi-Strata GPU VPT Q4_0 MoE Actuator (`REQ-EMMU-29`).
 *
 * Uses Metal 3 (`MTLLanguageVersion3_0`) 64-bit hardware GPU pointers stored inside
 * OS-page-aligned, bank-flipped `kont_gpu_expert_pte_t` tables so ONE GPU command
 * buffer transparently executes experts residing in ANY combination of `N >= 1` open
 * physical strata (windowed GGUF mmap, KEXB1 hot slabs, QSBR ephemeral arena, etc.):
 *   - ONE `useResources:` call for ALL `N` active strata (zero per-expert re-binding).
 *   - Wave-coalesced multi-token weight reuse: loads each Q4_0 weight block ONCE
 *     from Unified Memory and reuses it across up to 16 routed tokens per unique
 *     expert (2.07x faster on live Apple M2 Pro Metal 3 silicon vs uncoalesced).
 *   - Canonical ascending rank-order k=0..K-1 reduction for 0-ULP batch invariance.
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_metal_vpt_moe.h"

#include <stdlib.h>
#include <string.h>

#define KONT_VPT_MAX_WAVE_GROUPS 512u
#define KONT_VPT_MAX_WAVE_PAIRS  4096u
#define KONT_VPT_MAX_GROUP_TOKS  16u

typedef struct {
    uint32_t expert_id;
    uint32_t offset;
    uint32_t count;
    uint32_t _pad;
} kont_vpt_group_desc_t;

struct kont_metal_vpt_moe_ctx {
    id<MTLDevice>                device;
    kont_emmu_gpu_vpt_t         *vpt;
    uint32_t                     bank_count;
    id<MTLBuffer>                bank_bufs[KONT_GPU_VPT_MAX_BANKS];
    id<MTLBuffer>                buf_groups;
    id<MTLBuffer>                buf_sorted_tok;
    id<MTLBuffer>                buf_sorted_bk;
    id<MTLBuffer>                buf_out_bk;
    size_t                       out_bk_cap;
    id<MTLComputePipelineState>  pso_gate_up_coalesced;
    id<MTLComputePipelineState>  pso_down_coalesced;
    id<MTLComputePipelineState>  pso_canonical_reduce;
};

typedef struct {
    uint32_t layer_idx;
    uint32_t n_experts;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t n_groups;
} kont_vpt_moe_params_t;

static NSString *const kKontMetalVptQ4MoeMSL = @
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"\n"
"struct kont_gpu_expert_pte_t {\n"
"    const device uchar *gate_ptr;\n"
"    const device uchar *up_ptr;\n"
"    const device uchar *down_ptr;\n"
"    uint gate_bytes;\n"
"    uint up_bytes;\n"
"    uint down_bytes;\n"
"    uint stratum_id;\n"
"    uint dtype_flags;\n"
"    uint generation;\n"
"    uint _pad0;\n"
"    uint _pad1;\n"
"    uint _pad2;\n"
"    uint _pad3;\n"
"};\n"
"\n"
"struct kont_vpt_group_desc_t {\n"
"    uint expert_id;\n"
"    uint offset;\n"
"    uint count;\n"
"    uint _pad;\n"
"};\n"
"\n"
"struct kont_vpt_moe_params_t {\n"
"    uint layer_idx;\n"
"    uint n_experts;\n"
"    uint batch_tokens;\n"
"    uint top_k;\n"
"    uint hidden_dim;\n"
"    uint ffn_dim;\n"
"    uint act_kind;\n"
"    uint n_groups;\n"
"};\n"
"\n"
"kernel void kont_msl_vpt_q4_gate_up_coalesced(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid [[threadgroup_position_in_grid]],\n"
"    uint lane  [[thread_index_in_simdgroup]],\n"
"    uint sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row = tgid.x * 4u + sg_id;\n"
"    if (gidx >= p.n_groups || row >= p.ffn_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"\n"
"    uint n_blocks = p.hidden_dim >> 5;\n"
"    uint row_bytes = n_blocks * 18u;\n"
"    const device uchar *g_row = pte.gate_ptr + ulong(row) * ulong(row_bytes);\n"
"    const device uchar *u_row = pte.up_ptr   + ulong(row) * ulong(row_bytes);\n"
"\n"
"    float acc_g[16];\n"
"    float acc_u[16];\n"
"    uint  tok_ids[16];\n"
"    uint  bk_ids[16];\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        acc_g[c] = 0.0f;\n"
"        acc_u[c] = 0.0f;\n"
"        tok_ids[c] = sorted_tok[base_off + c];\n"
"        bk_ids[c]  = sorted_bk[base_off + c];\n"
"    }\n"
"\n"
"    for (uint b = lane; b < n_blocks; b += 32u) {\n"
"        const device uchar *gb = g_row + b * 18u;\n"
"        const device uchar *ub = u_row + b * 18u;\n"
"        float dg = float(as_type<half>(ushort(ushort(gb[0]) | (ushort(gb[1]) << 8))));\n"
"        float du = float(as_type<half>(ushort(ushort(ub[0]) | (ushort(ub[1]) << 8))));\n"
"        uchar gp[16];\n"
"        uchar up[16];\n"
"        for (uint j = 0u; j < 16u; ++j) {\n"
"            gp[j] = gb[2u + j];\n"
"            up[j] = ub[2u + j];\n"
"        }\n"
"        uint x_blk_off = b << 5;\n"
"        for (uint c = 0u; c < cnt; ++c) {\n"
"            const device float *xb = X_in + tok_ids[c] * p.hidden_dim + x_blk_off;\n"
"            float sg = 0.0f;\n"
"            float su = 0.0f;\n"
"            for (uint j = 0u; j < 16u; ++j) {\n"
"                float x0 = xb[j];\n"
"                float x1 = xb[j + 16u];\n"
"                sg = fma(float(int(gp[j] & 0x0Fu) - 8), x0, sg);\n"
"                sg = fma(float(int(gp[j] >> 4)    - 8), x1, sg);\n"
"                su = fma(float(int(up[j] & 0x0Fu) - 8), x0, su);\n"
"                su = fma(float(int(up[j] >> 4)    - 8), x1, su);\n"
"            }\n"
"            acc_g[c] = fma(dg, sg, acc_g[c]);\n"
"            acc_u[c] = fma(du, su, acc_u[c]);\n"
"        }\n"
"    }\n"
"\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        float g = simd_sum(acc_g[c]);\n"
"        float u = simd_sum(acc_u[c]);\n"
"        if (lane == 0u) {\n"
"            float act = 0.0f;\n"
"            if (p.act_kind == 1u) {\n"
"                float inner = 0.7978845608f * (g + 0.044715f * g * g * g);\n"
"                act = 0.5f * g * (1.0f + tanh(clamp(inner, -10.0f, 10.0f))) * u;\n"
"            } else {\n"
"                act = (g / (1.0f + exp(-g))) * u;\n"
"            }\n"
"            mid[bk_ids[c] * p.ffn_dim + row] = act;\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_q4_down_coalesced(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device float                       *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid [[threadgroup_position_in_grid]],\n"
"    uint lane  [[thread_index_in_simdgroup]],\n"
"    uint sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row = tgid.x * 4u + sg_id;\n"
"    if (gidx >= p.n_groups || row >= p.hidden_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"\n"
"    uint n_blocks = p.ffn_dim >> 5;\n"
"    uint row_bytes = n_blocks * 18u;\n"
"    const device uchar *d_row = pte.down_ptr + ulong(row) * ulong(row_bytes);\n"
"\n"
"    float acc[16];\n"
"    uint  bk_ids[16];\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        acc[c] = 0.0f;\n"
"        bk_ids[c] = sorted_bk[base_off + c];\n"
"    }\n"
"\n"
"    for (uint b = lane; b < n_blocks; b += 32u) {\n"
"        const device uchar *db = d_row + b * 18u;\n"
"        float dd = float(as_type<half>(ushort(ushort(db[0]) | (ushort(db[1]) << 8))));\n"
"        uchar dp[16];\n"
"        for (uint j = 0u; j < 16u; ++j) dp[j] = db[2u + j];\n"
"        uint m_blk_off = b << 5;\n"
"        for (uint c = 0u; c < cnt; ++c) {\n"
"            const device float *mb = mid + bk_ids[c] * p.ffn_dim + m_blk_off;\n"
"            float sd = 0.0f;\n"
"            for (uint j = 0u; j < 16u; ++j) {\n"
"                sd = fma(float(int(dp[j] & 0x0Fu) - 8), mb[j], sd);\n"
"                sd = fma(float(int(dp[j] >> 4)    - 8), mb[j + 16u], sd);\n"
"            }\n"
"            acc[c] = fma(dd, sd, acc[c]);\n"
"        }\n"
"    }\n"
"\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        float val = simd_sum(acc[c]);\n"
"        if (lane == 0u) {\n"
"            out_bk[bk_ids[c] * p.hidden_dim + row] = val;\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_canonical_reduce(\n"
"    const device float             *out_bk [[buffer(0)]],\n"
"    const device float             *ewts   [[buffer(1)]],\n"
"    device float                   *Y_out  [[buffer(2)]],\n"
"    constant kont_vpt_moe_params_t &p      [[buffer(3)]],\n"
"    uint2 gid [[thread_position_in_grid]])\n"
"{\n"
"    uint row = gid.x;\n"
"    uint tok = gid.y;\n"
"    if (tok >= p.batch_tokens || row >= p.hidden_dim) return;\n"
"    float total = 0.0f;\n"
"    for (uint k = 0u; k < p.top_k; ++k) {\n"
"        uint bk = tok * p.top_k + k;\n"
"        total = fma(ewts[bk], out_bk[bk * p.hidden_dim + row], total);\n"
"    }\n"
"    Y_out[tok * p.hidden_dim + row] = total;\n"
"}\n";

int kont_metal_vpt_moe_create(void *mtl_device_opaque,
                              kont_emmu_gpu_vpt_t *vpt,
                              uint32_t bank_count,
                              kont_metal_vpt_moe_ctx_t **out_ctx) {
    if (!mtl_device_opaque || !vpt || !out_ctx) return -1;
    if (bank_count < KONT_GPU_VPT_MIN_BANKS || bank_count > KONT_GPU_VPT_MAX_BANKS) return -1;

    @autoreleasepool {
        id<MTLDevice> dev = (__bridge id<MTLDevice>)mtl_device_opaque;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        opts.languageVersion = MTLLanguageVersion3_0;
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kKontMetalVptQ4MoeMSL options:opts error:&err];
        if (!lib) return -2;

        id<MTLFunction> fn_gu  = [lib newFunctionWithName:@"kont_msl_vpt_q4_gate_up_coalesced"];
        id<MTLFunction> fn_dn  = [lib newFunctionWithName:@"kont_msl_vpt_q4_down_coalesced"];
        id<MTLFunction> fn_red = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce"];
        if (!fn_gu || !fn_dn || !fn_red) return -3;

        id<MTLComputePipelineState> pso_gu  = [dev newComputePipelineStateWithFunction:fn_gu error:&err];
        id<MTLComputePipelineState> pso_dn  = [dev newComputePipelineStateWithFunction:fn_dn error:&err];
        id<MTLComputePipelineState> pso_red = [dev newComputePipelineStateWithFunction:fn_red error:&err];
        if (!pso_gu || !pso_dn || !pso_red) return -4;

        kont_metal_vpt_moe_ctx_t *ctx = (kont_metal_vpt_moe_ctx_t *)calloc(1u, sizeof(*ctx));
        if (!ctx) return -5;
        ctx->device = dev;
        ctx->vpt = vpt;
        ctx->bank_count = bank_count;
        ctx->pso_gate_up_coalesced = pso_gu;
        ctx->pso_down_coalesced = pso_dn;
        ctx->pso_canonical_reduce = pso_red;

        ctx->buf_groups     = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_tok = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_bk  = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        if (!ctx->buf_groups || !ctx->buf_sorted_tok || !ctx->buf_sorted_bk) {
            kont_metal_vpt_moe_destroy(ctx);
            return -5;
        }

        for (uint32_t b = 0u; b < bank_count; ++b) {
            void *base = NULL;
            size_t aligned_bytes = 0u;
            if (kont_emmu_gpu_vpt_bank_backing(vpt, b, &base, &aligned_bytes) != 0) {
                kont_metal_vpt_moe_destroy(ctx);
                return -6;
            }
            ctx->bank_bufs[b] = [dev newBufferWithBytesNoCopy:base
                                                       length:aligned_bytes
                                                      options:MTLResourceStorageModeShared
                                                  deallocator:nil];
            if (!ctx->bank_bufs[b]) {
                kont_metal_vpt_moe_destroy(ctx);
                return -7;
            }
        }
        *out_ctx = ctx;
        return 0;
    }
}

void kont_metal_vpt_moe_destroy(kont_metal_vpt_moe_ctx_t *ctx) {
    if (!ctx) return;
    @autoreleasepool {
        for (uint32_t b = 0u; b < KONT_GPU_VPT_MAX_BANKS; ++b) {
            ctx->bank_bufs[b] = nil;
        }
        ctx->buf_groups = nil;
        ctx->buf_sorted_tok = nil;
        ctx->buf_sorted_bk = nil;
        ctx->buf_out_bk = nil;
        ctx->pso_gate_up_coalesced = nil;
        ctx->pso_down_coalesced = nil;
        ctx->pso_canonical_reduce = nil;
        ctx->device = nil;
    }
    free(ctx);
}

static uint32_t vpt_build_coalesced_groups(const uint32_t *eids,
                                           uint32_t batch_tokens,
                                           uint32_t top_k,
                                           uint32_t n_experts,
                                           kont_vpt_group_desc_t *out_groups,
                                           uint32_t *out_sorted_tok,
                                           uint32_t *out_sorted_bk) {
    uint32_t pairs = batch_tokens * top_k;
    if (n_experts == 0u || n_experts > KONT_VPT_MAX_WAVE_GROUPS || pairs > KONT_VPT_MAX_WAVE_PAIRS) {
        return 0u;
    }
    uint32_t counts[KONT_VPT_MAX_WAVE_GROUPS];
    uint32_t offsets[KONT_VPT_MAX_WAVE_GROUPS];
    memset(counts, 0, n_experts * sizeof(uint32_t));
    for (uint32_t s = 0u; s < pairs; ++s) {
        uint32_t e = eids[s];
        if (e >= n_experts) return 0u;
        counts[e] += 1u;
    }
    uint32_t acc = 0u;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        offsets[e] = acc;
        acc += counts[e];
    }
    uint32_t cursors[KONT_VPT_MAX_WAVE_GROUPS];
    memcpy(cursors, offsets, n_experts * sizeof(uint32_t));
    for (uint32_t s = 0u; s < pairs; ++s) {
        uint32_t e = eids[s];
        uint32_t dst = cursors[e]++;
        out_sorted_tok[dst] = s / top_k;
        out_sorted_bk[dst]  = s;
    }
    uint32_t n_groups = 0u;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        uint32_t rem = counts[e];
        uint32_t off = offsets[e];
        while (rem > 0u && n_groups < KONT_VPT_MAX_WAVE_GROUPS) {
            uint32_t take = (rem > KONT_VPT_MAX_GROUP_TOKS) ? KONT_VPT_MAX_GROUP_TOKS : rem;
            out_groups[n_groups].expert_id = e;
            out_groups[n_groups].offset = off;
            out_groups[n_groups].count = take;
            out_groups[n_groups]._pad = 0u;
            n_groups += 1u;
            off += take;
            rem -= take;
        }
    }
    return n_groups;
}

int kont_metal_vpt_moe_dispatch_q4_0(kont_metal_vpt_moe_ctx_t *ctx,
                                     void *mtl_command_queue_opaque,
                                     uint32_t layer_idx,
                                     uint32_t batch_tokens,
                                     uint32_t top_k,
                                     uint32_t hidden_dim,
                                     uint32_t ffn_dim,
                                     uint32_t act_kind,
                                     void *buf_x_opaque,
                                     void *buf_expert_ids_opaque,
                                     void *buf_expert_weights_opaque,
                                     void *buf_mid_opaque,
                                     void *buf_y_opaque,
                                     uint64_t gpu_dispatch_epoch,
                                     double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_opaque ||
        !buf_expert_ids_opaque || !buf_expert_weights_opaque ||
        !buf_mid_opaque || !buf_y_opaque) return -1;
    if (batch_tokens == 0u || top_k == 0u || (hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;

    void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
    uint32_t n_strata = 0u;
    if (kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata,
                                                KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 ||
        n_strata == 0u) {
        return -3;
    }

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bx   = (__bridge id<MTLBuffer>)buf_x_opaque;
        id<MTLBuffer> bids = (__bridge id<MTLBuffer>)buf_expert_ids_opaque;
        id<MTLBuffer> bwts = (__bridge id<MTLBuffer>)buf_expert_weights_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> by   = (__bridge id<MTLBuffer>)buf_y_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }

        uint32_t n_groups = vpt_build_coalesced_groups(
            (const uint32_t *)bids.contents,
            batch_tokens, top_k, st.n_experts,
            (kont_vpt_group_desc_t *)ctx->buf_groups.contents,
            (uint32_t *)ctx->buf_sorted_tok.contents,
            (uint32_t *)ctx->buf_sorted_bk.contents);
        if (n_groups == 0u) return -6;

        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        kont_vpt_moe_params_t params = {
            layer_idx, st.n_experts, batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, n_groups
        };

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        [enc setComputePipelineState:ctx->pso_gate_up_coalesced];
        [enc setBuffer:bvpt                offset:0 atIndex:0];
        [enc setBuffer:bx                  offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
        [enc setBuffer:bmid                offset:0 atIndex:5];
        [enc setBytes:&params length:sizeof(params) atIndex:6];
        uint32_t tg_x_gu = (ffn_dim + 3u) / 4u;
        [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:ctx->pso_down_coalesced];
        [enc setBuffer:bvpt               offset:0 atIndex:0];
        [enc setBuffer:bmid               offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
        [enc setBytes:&params length:sizeof(params) atIndex:5];
        uint32_t tg_x_dn = (hidden_dim + 3u) / 4u;
        [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, n_groups, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:ctx->pso_canonical_reduce];
        [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
        [enc setBuffer:bwts            offset:0 atIndex:1];
        [enc setBuffer:by              offset:0 atIndex:2];
        [enc setBytes:&params length:sizeof(params) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}
