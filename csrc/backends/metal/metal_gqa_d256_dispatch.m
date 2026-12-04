/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Host Objective-C PSO compilation and compute-encoder dispatch for d=256
 * Flash-GQA, 0-ULP Lineage-GQA, and FastCommodity SUPER32 Cascade.
 * Extracted from legacy `shaders_{flash,lineage}_gqa_d256.h` so every Metal
 * shader source is 100% single-source generated (`*.gen.h`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "metal_gqa_d256_dispatch.h"
#include "kont_profile_dispatch.h"
#include "shaders_flash_gqa_d256.gen.h"
#include "shaders_lineage_gqa_d256.gen.h"

#include <dispatch/dispatch.h>
#include <string.h>

uint64_t kont_metal_gqa_d256_shader_digest(const char *family_name) {
    if (!family_name) return 0ULL;
    if (strcmp(family_name, "flash_gqa_d256") == 0)   return kKontinuumAstDigestFlashGqaD256;
    if (strcmp(family_name, "lineage_gqa_d256") == 0) return kKontinuumAstDigestLineageGqaD256;
    return 0ULL;
}

const kont_d256_flash_psos_t *kont_get_d256_flash_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_d256_flash_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslFlashGqaD256Part options:opts error:&err];
            if (!lib) return;
            static NSString *const r1n[3]  = { @"kont_msl_flash_gqa_f32_s8_1row_d256", @"kont_msl_flash_gqa_f16_s8_1row_d256", @"kont_msl_flash_gqa_q8_s8_1row_d256" };
            static NSString *const c4n[3]  = { @"kont_msl_flash_gqa_f32_s8_cow4_d256", @"kont_msl_flash_gqa_f16_s8_cow4_d256", @"kont_msl_flash_gqa_q8_s8_cow4_d256" };
            static NSString *const fa2n[3] = { @"kont_msl_flash_gqa_f32_fa2_d256",     @"kont_msl_flash_gqa_f16_fa2_d256",     @"kont_msl_flash_gqa_q8_fa2_d256" };
            for (int k = 0; k < 3; ++k) {
                psos.r1[k]   = kont_metal_compile_pso(dev, lib, r1n[k]);
                psos.cow4[k] = kont_metal_compile_pso(dev, lib, c4n[k]);
                psos.fa2[k]  = kont_metal_compile_pso(dev, lib, fa2n[k]);
            }
            psos.merge = kont_metal_compile_pso(dev, lib, @"kont_msl_flash_gqa_s8_merge_d256");
        }
    });
    return &psos;
}

const kont_d256_lineage_psos_t *kont_get_d256_lineage_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_d256_lineage_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            NSString *src = [kKontinuumMslFlashGqaD256Part stringByAppendingString:kKontinuumMslLineageGqaD256Part];
            id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
            if (!lib) return;
            static NSString *const ln[3] = {
                @"kont_msl_flash_gqa_lineage_f32_cow4_d256",
                @"kont_msl_flash_gqa_lineage_f16_cow4_d256",
                @"kont_msl_flash_gqa_lineage_q8_cow4_d256"
            };
            static NSString *const sn[3] = {
                @"kont_msl_flash_gqa_cascade_super32_f32_d256",
                @"kont_msl_flash_gqa_cascade_super32_f16_d256",
                @"kont_msl_flash_gqa_cascade_super32_q8_d256"
            };
            static NSString *const pn[3] = {
                @"kont_msl_flash_gqa_cascade_priv_f32_d256",
                @"kont_msl_flash_gqa_cascade_priv_f16_d256",
                @"kont_msl_flash_gqa_cascade_priv_q8_d256"
            };
            for (int k = 0; k < 3; ++k) {
                psos.lin4[k]    = kont_metal_compile_pso(dev, lib, ln[k]);
                psos.super32[k] = kont_metal_compile_pso(dev, lib, sn[k]);
                psos.priv[k]    = kont_metal_compile_pso(dev, lib, pn[k]);
            }
            psos.merge = kont_metal_compile_pso(dev, lib, @"kont_msl_flash_gqa_s8_merge_d256");
        }
    });
    return &psos;
}

static inline int kont_d256_is_contiguous_single_seq(const kont_metal_cmd_slot_t *slot, const host_rope_params_t *rp) {
    const uint32_t *pos = (const uint32_t *)slot->buf_positions.contents;
    const int32_t  *pt  = (const int32_t  *)slot->buf_page_table.contents;
    for (uint32_t b = 1u; b < rp->B; ++b) { if (pos[b] != pos[b - 1u] + 1u) return 0; }
    const uint32_t mb = rp->max_blocks_per_seq;
    const int32_t *pt_last = pt + (size_t)(rp->B - 1u) * mb;
    for (uint32_t b = 0u; b + 1u < rp->B; ++b) {
        uint32_t blk = pos[b] / rp->tokens_per_block;
        if (pt[(size_t)b * mb + blk] != pt_last[blk]) return 0;
    }
    uint32_t b0_blk = pos[0] / rp->tokens_per_block;
    for (uint32_t blk = 0u; blk <= b0_blk; ++blk) { if (pt[blk] != pt_last[blk]) return 0; }
    return 1;
}

int kont_metal_try_encode_flash_gqa_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                         const host_rope_params_t *rp, NSUInteger layer_off,
                                         int use_f16_kv, int use_q8_kv) {
    const uint32_t kv_mul = rp->n_heads / rp->n_kv_heads;
    if (rp->head_dim != 256u || kv_mul == 0u || kv_mul > 8u ||
        rp->tokens_per_block < 16u || (rp->tokens_per_block & 15u) != 0u ||
        !mc->buf_attn_split_O || !mc->buf_attn_split_MS ||
        mc->buf_attn_split_O.length < (size_t)rp->B * 8u * rp->H * sizeof(float)) return 0;
    const kont_d256_flash_psos_t *d256 = kont_get_d256_flash_psos(rt->device);
    const int km = use_q8_kv ? 2 : (use_f16_kv ? 1 : 0);
    const int req_0ulp = ((mc->active_dag.flags & KONT_DAG_REQUIRE_0ULP) != 0u);
    const uint32_t fa2_def = (!req_0ulp && rp->B >= 32u) ? (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256
                                                         : (uint32_t)KONT_KSLOT_M_FLASH_GQA_COW4_D256;
    if (!req_0ulp && d256->fa2[km] && kont_d256_is_contiguous_single_seq(slot, rp) &&
        kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FLASH_GQA, (uint16_t)KONT_KDTYPE_ANY,
            (uint8_t)KONT_KREGIME_FAST, rp->B, rp->head_dim, 0u, fa2_def) == (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256) {
        [enc setComputePipelineState:d256->fa2[km]];
        [enc setBuffer:mc->buf_Q            offset:0         atIndex:0];
        [enc setBuffer:mc->slab_buf         offset:layer_off atIndex:1];
        [enc setBuffer:slot->buf_page_table offset:0         atIndex:2];
        [enc setBuffer:slot->buf_positions  offset:0         atIndex:3];
        [enc setBuffer:mc->buf_XB           offset:0         atIndex:4];
        [enc setBytes:rp length:sizeof(*rp) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, (rp->B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        return 1;
    }
    const int is_1r = (rp->B <= 2u);
    id<MTLComputePipelineState> pso = is_1r ? d256->r1[km] : d256->cow4[km];
    if (!pso || !d256->merge) return 0;
    [enc setComputePipelineState:pso];
    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
    [enc setBytes:rp length:sizeof(*rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, is_1r ? rp->B : ((rp->B + 3u) / 4u), 8)
        threadsPerThreadgroup:MTLSizeMake(is_1r ? 64 : 256, 1, 1)];
    [enc setComputePipelineState:d256->merge];
    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
    [enc setBytes:rp length:sizeof(*rp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

static inline uint32_t kont_d256_pt_full_blks(const uint32_t *pos, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t f = (pos[b] + 1u) / tpb;
    return (f > mb) ? mb : f;
}

static inline uint32_t kont_d256_pt_lcp(const int32_t *pt, const uint32_t *pos,
                                        uint32_t a, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t fa = kont_d256_pt_full_blks(pos, a, mb, tpb);
    uint32_t fb = kont_d256_pt_full_blks(pos, b, mb, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *pa = pt + (size_t)a * mb;
    const int32_t *pb = pt + (size_t)b * mb;
    uint32_t k = 0u;
    while (k < lim && pa[k] >= 0 && pa[k] == pb[k]) ++k;
    return k;
}

static inline int kont_d256_pt_cmp(const int32_t *pt, const uint32_t *pos,
                                   uint32_t a, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t fa = kont_d256_pt_full_blks(pos, a, mb, tpb);
    uint32_t fb = kont_d256_pt_full_blks(pos, b, mb, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *pa = pt + (size_t)a * mb;
    const int32_t *pb = pt + (size_t)b * mb;
    for (uint32_t k = 0u; k < lim; ++k) {
        if (pa[k] != pb[k]) return (pa[k] < pb[k]) ? -1 : 1;
    }
    if (fa != fb) return (fa > fb) ? -1 : 1;
    return (a < b) ? -1 : (a > b ? 1 : 0);
}

int kont_metal_try_encode_lineage_or_cascade_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  kont_metal_cmd_slot_t *slot,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  const host_rope_params_t *rp, NSUInteger layer_off,
                                                  int use_f16_kv, int use_q8_kv, int already_counted) {
    const uint32_t B = rp->B, tpb = rp->tokens_per_block, mb = rp->max_blocks_per_seq;
    const uint32_t kv_mul = rp->n_heads / rp->n_kv_heads;
    if (rp->head_dim != 256u || B < 4u || B > KONT_LINEAGE_MAX_BATCH ||
        (mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) == 0u ||
        kv_mul == 0u || kv_mul > 8u || tpb < 16u || (tpb & 15u) != 0u ||
        !mc->buf_attn_split_O || !mc->buf_attn_split_MS ||
        mc->buf_attn_split_O.length < (size_t)B * 8u * rp->H * sizeof(float)) return 0;

    const int req_0ulp = ((mc->active_dag.flags & KONT_DAG_REQUIRE_0ULP) != 0u);
    if (!req_0ulp && kont_d256_is_contiguous_single_seq(slot, rp)) {
        const uint32_t fa2_def = (B >= 32u) ? (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256
                                            : (uint32_t)KONT_KSLOT_M_FLASH_GQA_COW4_D256;
        if (kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FLASH_GQA, (uint16_t)KONT_KDTYPE_ANY,
                                               (uint8_t)KONT_KREGIME_FAST, B, rp->head_dim, 0u, fa2_def)
            == (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256) return 0;
    }

    const kont_d256_lineage_psos_t *lp = kont_get_d256_lineage_psos(rt->device);
    const int km = use_q8_kv ? 2 : (use_f16_kv ? 1 : 0);
    if (!lp->lin4[km] || !lp->merge) return 0;

    const int32_t  *pt  = (const int32_t  *)slot->buf_page_table.contents;
    const uint32_t *pos = (const uint32_t *)slot->buf_positions.contents;
    const uint32_t min_sh_blks = (64u + tpb - 1u) / tpb;

    uint32_t sorted[KONT_LINEAGE_MAX_BATCH];
    for (uint32_t i = 0u; i < B; ++i) sorted[i] = i;
    for (uint32_t i = 1u; i < B; ++i) {
        uint32_t key = sorted[i], j = i;
        while (j > 0u && kont_d256_pt_cmp(pt, pos, key, sorted[j - 1u], mb, tpb) < 0) {
            sorted[j] = sorted[j - 1u];
            --j;
        }
        sorted[j] = key;
    }

    uint32_t cl_start[KONT_LINEAGE_MAX_BATCH], cl_len[KONT_LINEAGE_MAX_BATCH], cl_sh[KONT_LINEAGE_MAX_BATCH];
    uint32_t n_cl = 0u, max_cl = 0u, max_sh_tokens = 0u;
    for (uint32_t i = 0u; i < B; ) {
        uint32_t j = i + 1u;
        while (j < B && kont_d256_pt_lcp(pt, pos, sorted[i], sorted[j], mb, tpb) >= min_sh_blks) ++j;
        uint32_t len = j - i, sh = 0u;
        if (len >= 2u) {
            sh = kont_d256_pt_lcp(pt, pos, sorted[i], sorted[i + 1u], mb, tpb);
            for (uint32_t k = 2u; k < len && sh > 0u; ++k) {
                uint32_t l = kont_d256_pt_lcp(pt, pos, sorted[i], sorted[i + k], mb, tpb);
                if (l < sh) sh = l;
            }
        }
        cl_start[n_cl] = i; cl_len[n_cl] = len; cl_sh[n_cl] = sh;
        if (len > max_cl) max_cl = len;
        if (sh * tpb > max_sh_tokens) max_sh_tokens = sh * tpb;
        n_cl++;
        i = j;
    }
    if (max_sh_tokens < 64u || max_cl < 2u) return 0;

    const uint32_t lin_def = (!req_0ulp && max_cl >= 12u && max_sh_tokens >= 512u)
        ? (uint32_t)KONT_KSLOT_M_LINEAGE_SUPER32_D256 : (uint32_t)KONT_KSLOT_M_LINEAGE_LIN4_D256;
    const uint32_t lin_sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAGE_GQA, (uint16_t)KONT_KDTYPE_ANY,
        req_0ulp ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST,
        max_cl, max_sh_tokens, req_0ulp ? 1u : 0u, lin_def);
    if (!req_0ulp && lp->super32[km] && lp->priv[km] &&
        lin_sel == (uint32_t)KONT_KSLOT_M_LINEAGE_SUPER32_D256) {
        kont_d256_cascade_tile_t tiles[KONT_LINEAGE_MAX_BATCH];
        uint32_t row_sh[KONT_LINEAGE_MAX_BATCH];
        uint32_t n_tiles = 0u, max_priv_tiles = 0u;
        uint64_t saved_slabs = 0ULL;
        int super_ok = 1;
        for (uint32_t c = 0u; c < n_cl && super_ok; ++c) {
            uint32_t total_q = cl_len[c] * kv_mul;
            if (cl_len[c] >= 2u && cl_sh[c] >= min_sh_blks) saved_slabs += (uint64_t)(cl_len[c] - 1u) * cl_sh[c];
            for (uint32_t k = 0u; k < cl_len[c]; ++k) {
                uint32_t b = sorted[cl_start[c] + k];
                row_sh[b] = cl_sh[c];
                uint32_t st = cl_sh[c] * (tpb >> 4u);
                uint32_t mt = pos[b] >> 4u;
                uint32_t ptiles = (mt >= st) ? (mt - st + 1u) : 0u;
                if (ptiles > max_priv_tiles) max_priv_tiles = ptiles;
            }
            for (uint32_t q_off = 0u; q_off < total_q; q_off += 32u) {
                if (n_tiles >= KONT_LINEAGE_MAX_BATCH) { super_ok = 0; break; }
                tiles[n_tiles++] = (kont_d256_cascade_tile_t){ cl_start[c], cl_len[c], q_off, cl_sh[c] };
            }
        }
        if (super_ok && n_tiles > 0u && max_priv_tiles <= 32u) {
            if (!already_counted && saved_slabs > 0ULL) {
                uint32_t kv_dt = use_q8_kv ? (uint32_t)KONT_DTYPE_Q8_0 : (use_f16_kv ? (uint32_t)KONT_DTYPE_F16 : (uint32_t)KONT_DTYPE_F32);
                uint64_t per_layer_kv_b = (uint64_t)tpb * (uint64_t)kont_kv_slot_bytes(rp->KV, kv_dt);
                if (layer_off == 0u && rp->layer == 0u) mc->lineage_gqa_batches += 1ULL;
                mc->lineage_shared_slabs_saved += saved_slabs;
                mc->lineage_kv_bytes_saved += saved_slabs * per_layer_kv_b;
            }
            [enc setComputePipelineState:lp->super32[km]];
            [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
            [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
            [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
            [enc setBytes:sorted                 length:(size_t)B * sizeof(uint32_t) atIndex:3];
            [enc setBytes:tiles                  length:(size_t)n_tiles * sizeof(kont_d256_cascade_tile_t) atIndex:4];
            [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:5];
            [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:6];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, n_tiles, 7) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:lp->priv[km]];
            [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
            [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
            [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
            [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
            [enc setBytes:row_sh                 length:(size_t)B * sizeof(uint32_t) atIndex:4];
            [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:5];
            [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:6];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            [enc setComputePipelineState:lp->merge];
            [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
            [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            return 1;
        }
    }

    uint32_t lin_rows[KONT_LINEAGE_MAX_BATCH * 4u];
    uint32_t tg_sh[KONT_LINEAGE_MAX_BATCH];
    uint32_t n_tgs = 0u;
    uint64_t saved_slabs = 0ULL;
    for (uint32_t c = 0u; c < n_cl; ++c) {
        uint32_t p0 = cl_start[c], rem = cl_len[c];
        while (rem > 0u) {
            if (n_tgs >= KONT_LINEAGE_MAX_BATCH) return 0;
            uint32_t cnt = (rem < 4u) ? rem : 4u;
            for (uint32_t k = 0u; k < 4u; ++k) lin_rows[n_tgs * 4u + k] = (k < cnt) ? sorted[p0 + k] : 0xFFFFFFFFu;
            uint32_t sh = 0u;
            if (cnt >= 2u) {
                sh = kont_d256_pt_lcp(pt, pos, sorted[p0], sorted[p0 + 1u], mb, tpb);
                for (uint32_t k = 2u; k < cnt && sh > 0u; ++k) {
                    uint32_t l = kont_d256_pt_lcp(pt, pos, sorted[p0], sorted[p0 + k], mb, tpb);
                    if (l < sh) sh = l;
                }
            }
            tg_sh[n_tgs] = sh;
            if (cnt >= 2u && sh >= min_sh_blks) saved_slabs += (uint64_t)(cnt - 1u) * sh;
            n_tgs++;
            p0 += cnt;
            rem -= cnt;
        }
    }
    if (saved_slabs == 0ULL) return 0;
    if (!already_counted) {
        uint32_t kv_dt = use_q8_kv ? (uint32_t)KONT_DTYPE_Q8_0 : (use_f16_kv ? (uint32_t)KONT_DTYPE_F16 : (uint32_t)KONT_DTYPE_F32);
        uint64_t per_layer_kv_b = (uint64_t)tpb * (uint64_t)kont_kv_slot_bytes(rp->KV, kv_dt);
        if (layer_off == 0u && rp->layer == 0u) mc->lineage_gqa_batches += 1ULL;
        mc->lineage_shared_slabs_saved += saved_slabs;
        mc->lineage_kv_bytes_saved += saved_slabs * per_layer_kv_b;
    }
    [enc setComputePipelineState:lp->lin4[km]];
    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
    [enc setBytes:lin_rows               length:(size_t)n_tgs * 4u * sizeof(uint32_t) atIndex:4];
    [enc setBytes:tg_sh                  length:(size_t)n_tgs * sizeof(uint32_t) atIndex:5];
    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:6];
    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:7];
    [enc setBytes:rp                     length:sizeof(*rp) atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, n_tgs, 8) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    [enc setComputePipelineState:lp->merge];
    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
    [enc setBytes:rp                     length:sizeof(*rp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
