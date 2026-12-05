/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Host Objective-C PSO cache and dispatch declarations for d=256 Flash-GQA,
 * Lineage-GQA, and SUPER32 Cascade (`metal_gqa_d256_dispatch.m`).
 * Shader sources are 100% single-source generated (`shaders_{flash,lineage}_gqa_d256.gen.h`).
 */

#ifndef KONTINUUM_METAL_GQA_D256_DISPATCH_H
#define KONTINUUM_METAL_GQA_D256_DISPATCH_H

#if defined(__OBJC__) && defined(KONT_METAL_INTERNAL_H)

typedef struct { uint32_t row_start, row_cnt, q_offset, sh_blks; } kont_d256_cascade_tile_t;

typedef struct {
    id<MTLComputePipelineState> r1[3], cow4[3], fa2[3], merge;
} kont_d256_flash_psos_t;

typedef struct {
    id<MTLComputePipelineState> lin4[3], super32[3], priv[3], merge;
} kont_d256_lineage_psos_t;

const kont_d256_flash_psos_t   *kont_get_d256_flash_psos(id<MTLDevice> dev);
const kont_d256_lineage_psos_t *kont_get_d256_lineage_psos(id<MTLDevice> dev);

int kont_metal_try_encode_flash_gqa_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                         const host_rope_params_t *rp, NSUInteger layer_off,
                                         int use_f16_kv, int use_q8_kv);

int kont_metal_try_encode_lineage_or_cascade_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  kont_metal_cmd_slot_t *slot,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  const host_rope_params_t *rp, NSUInteger layer_off,
                                                  int use_f16_kv, int use_q8_kv, int already_counted);

uint64_t kont_metal_gqa_d256_shader_digest(const char *family_name);

#endif /* __OBJC__ && KONT_METAL_INTERNAL_H */
#endif /* KONTINUUM_METAL_GQA_D256_DISPATCH_H */
