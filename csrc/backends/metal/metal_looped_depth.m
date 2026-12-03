/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Runtime Extension for Looped Recurrent Latent Depth
 * (`Looped-Qwen3.8-27B`) and Blockwise Signed FWHT Hadamard Rotation
 * (`csrc/backends/metal/metal_looped_depth.m`).
 *
 * Zero base-weight duplication: uploads only the compact recurrent overlay
 * (`WorkspaceEntry`, `CrossPassMixer`, pass-gated LoRA, Coda LoRA) and syncs
 * pre-folded pass vectors automatically whenever `ad->fold_epoch` advances.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "looped_depth.h"
#include "shaders_looped_depth.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct { uint32_t B, N, K, add_mode; } host_loop_matvec_params_t;
typedef struct { uint32_t B, N, K, add_mode, has_gate, _pad0, _pad1, _pad2; } host_loop_matvec_bf16_params_t;
typedef struct { uint32_t B, H, has_delta, _pad; } host_loop_ws_params_t;
typedef struct { uint32_t B, H; float omega; uint32_t rms_match; } host_loop_cd_params_t;
typedef struct { uint32_t B, width, block, inverse; } host_loop_fwht_params_t;
typedef struct { uint32_t B, n_heads, hd, _pad; } host_qwen35_split_qg_params_t;
typedef struct { uint32_t B, n_k, n_v, d_v; } host_qwen35_gdn_perm_params_t;
typedef struct { uint32_t B, H; float eps; uint32_t block; } host_qwen35_rms_fwht_params_t;
typedef struct { uint32_t B, n_k, n_v, d_v, block, write_grouped; } host_qwen35_gdn_perm_fwht_params_t;
typedef struct { uint32_t B, width, block, write_unrot; } host_qwen35_sig_gate_fwht_params_t;

typedef struct {
    uint32_t      in_dim;
    uint32_t      out_dim;
    uint32_t      rank;
    int32_t       present;
    id<MTLBuffer> lora_a_bf16;
    id<MTLBuffer> lora_b_bf16;
    float        *gate_scale[KONT_LOOP_MAX_PASSES]; /* Tiny [rank] folded diagonal scale * g[p, r] */
} kont_metal_lora_pair_t;

typedef struct {
    kont_metal_lora_pair_t ssm_qkv, ssm_a, ssm_b, ssm_o;
    kont_metal_lora_pair_t q, k, v, o;
    kont_metal_lora_pair_t mlp_up, mlp_down;
} kont_metal_layer_lora_t;

typedef struct {
    uint32_t      mixer_rank;
    id<MTLBuffer> norm;
    id<MTLBuffer> mix_a;
    id<MTLBuffer> mix_b;
    id<MTLBuffer> one_plus_dk[KONT_LOOP_MAX_PASSES];
    id<MTLBuffer> g_eff[KONT_LOOP_MAX_PASSES];
} kont_metal_cross_mixer_t;

typedef struct {
    id<MTLComputePipelineState> pso_copy;
    id<MTLComputePipelineState> pso_matvec;
    id<MTLComputePipelineState> pso_matvec_kpar;
    id<MTLComputePipelineState> pso_matvec_bf16;
    id<MTLComputePipelineState> pso_matvec_kpar_bf16_gated;
    id<MTLComputePipelineState> pso_ws_prep;
    id<MTLComputePipelineState> pso_ws_combine;
    id<MTLComputePipelineState> pso_mixer_prep;
    id<MTLComputePipelineState> pso_mixer_combine;
    id<MTLComputePipelineState> pso_cd_hidden;
    id<MTLComputePipelineState> pso_fwht;
    id<MTLComputePipelineState> pso_split_qg;
    id<MTLComputePipelineState> pso_sigmoid_gate;
    id<MTLComputePipelineState> pso_gdn_v_perm;
    id<MTLComputePipelineState> pso_rmsnorm_fwht;
    id<MTLComputePipelineState> pso_residual_rmsnorm_fwht;
    id<MTLComputePipelineState> pso_gdn_v_perm_fwht;
    id<MTLComputePipelineState> pso_sigmoid_gate_fwht;

    /* WorkspaceEntry */
    uint32_t                    ws_rank;
    id<MTLBuffer>               ws_norm_s;
    id<MTLBuffer>               ws_norm_a;
    id<MTLBuffer>               ws_entry_a;
    id<MTLBuffer>               ws_entry_b;
    id<MTLBuffer>               ws_gs_eff[KONT_LOOP_MAX_PASSES];
    id<MTLBuffer>               ws_gm_eff[KONT_LOOP_MAX_PASSES];

    /* Per-core CrossPassMixers & LoRAs */
    uint32_t                    n_core;
    uint32_t                    coda_lora_layers;
    kont_metal_cross_mixer_t   *mixers;
    kont_metal_layer_lora_t    *core_lora;
    kont_metal_layer_lora_t    *coda_lora;

    /* Scratch & Hadamard buffers */
    id<MTLBuffer>               buf_anchor;
    id<MTLBuffer>               buf_m_prev;
    id<MTLBuffer>               buf_s_ref;
    id<MTLBuffer>               buf_cat_2h;
    id<MTLBuffer>               buf_ws_scales;
    id<MTLBuffer>               buf_tmp_r;
    id<MTLBuffer>               buf_delta_h;
    id<MTLBuffer>               buf_x_rot;
    id<MTLBuffer>               buf_q_full;
    id<MTLBuffer>               buf_q_gate;
    id<MTLBuffer>               buf_x_rot_qdim;
    id<MTLBuffer>               buf_x_rot_ffn;
    id<MTLBuffer>               buf_hadamard_signs;
    id<MTLBuffer>               buf_hadamard_signs_qdim;
    id<MTLBuffer>               buf_hadamard_signs_ffn;
    uint32_t                    synced_hadamard_block;
    uint64_t                    synced_epoch;
    uint64_t                    zero_copy_bytes;
} kont_metal_looped_ext_t;

static id<MTLBuffer> lp_upload_f32(id<MTLDevice> dev, const float *src, size_t count,
                                   uint64_t *zc_bytes_acc) {
    if (!dev || !src || count == 0u) return nil;
    size_t nbytes = count * sizeof(float);
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    if (nbytes >= psz && ((((uintptr_t)src) & (psz - 1u)) == 0u)) {
        size_t aligned_len = (nbytes + psz - 1u) & ~(psz - 1u);
        id<MTLBuffer> zc = [dev newBufferWithBytesNoCopy:(void *)src
                                                  length:aligned_len
                                                 options:MTLResourceStorageModeShared
                                             deallocator:nil];
        if (zc) {
            if (zc_bytes_acc) *zc_bytes_acc += (uint64_t)aligned_len;
            return zc;
        }
    }
    return [dev newBufferWithBytes:src length:nbytes
                           options:MTLResourceStorageModeShared];
}

static int lp_sync_vec_f32(id<MTLDevice> dev, const float *src, size_t count,
                           id<MTLBuffer> __strong *slot, uint64_t *zc_bytes_acc) {
    if (!src || count == 0u || !slot) return 1;
    if (*slot != nil) {
        if ((*slot).contents == (const void *)src) return 1; /* Zero-copy shared unified pages: 0 B memcpy */
        memcpy((*slot).contents, src, count * sizeof(float));
        return 1;
    }
    *slot = lp_upload_f32(dev, src, count, zc_bytes_acc);
    return (*slot != nil) ? 1 : 0;
}

static id<MTLBuffer> lp_upload_bf16(id<MTLDevice> dev, const uint16_t *src, size_t count,
                                    uint64_t *zc_bytes_acc) {
    if (!dev || !src || count == 0u) return nil;
    size_t nbytes = count * sizeof(uint16_t);
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    if (nbytes >= psz && ((((uintptr_t)src) & (psz - 1u)) == 0u)) {
        size_t aligned_len = (nbytes + psz - 1u) & ~(psz - 1u);
        id<MTLBuffer> zc = [dev newBufferWithBytesNoCopy:(void *)src
                                                  length:aligned_len
                                                 options:MTLResourceStorageModeShared
                                             deallocator:nil];
        if (zc) {
            if (zc_bytes_acc) *zc_bytes_acc += (uint64_t)aligned_len;
            return zc;
        }
    }
    return [dev newBufferWithBytes:src length:nbytes
                           options:MTLResourceStorageModeShared];
}

static void lp_free_lora_pair(kont_metal_lora_pair_t *lp) {
    lp->in_dim      = 0u;
    lp->out_dim     = 0u;
    lp->rank        = 0u;
    lp->present     = 0;
    lp->lora_a_bf16 = nil;
    lp->lora_b_bf16 = nil;
    for (uint32_t s = 0u; s < KONT_LOOP_MAX_PASSES; ++s) {
        free(lp->gate_scale[s]);
        lp->gate_scale[s] = NULL;
    }
}

static int lp_upload_lora_pair(id<MTLDevice> dev, const kont_lora_pair_t *src,
                               uint32_t max_slots, kont_metal_lora_pair_t *dst,
                               uint64_t *zc_bytes_acc) {
    lp_free_lora_pair(dst);
    if (!src || !src->present || src->rank == 0u || !src->lora_a_bf16 || !src->lora_b_bf16) return 1;
    if (src->rank > 1024u) return 0; /* Metal setBytes limit (4096 B) */
    dst->in_dim      = src->in_dim;
    dst->out_dim     = src->out_dim;
    dst->rank        = src->rank;
    dst->present     = 1;
    dst->lora_a_bf16 = lp_upload_bf16(dev, src->lora_a_bf16, (size_t)src->rank * src->in_dim, zc_bytes_acc);
    dst->lora_b_bf16 = lp_upload_bf16(dev, src->lora_b_bf16, (size_t)src->out_dim * src->rank, zc_bytes_acc);
    if (!dst->lora_a_bf16 || !dst->lora_b_bf16) return 0;
    for (uint32_t s = 0u; s < max_slots && s < KONT_LOOP_MAX_PASSES; ++s) {
        if (src->gate_scale[s]) {
            dst->gate_scale[s] = (float *)calloc(src->rank, sizeof(float));
            if (!dst->gate_scale[s]) return 0;
            memcpy(dst->gate_scale[s], src->gate_scale[s], (size_t)src->rank * sizeof(float));
        }
    }
    return 1;
}

static void lp_sync_lora_pair(id<MTLDevice> dev, const kont_lora_pair_t *src, uint32_t n_slots,
                              kont_metal_lora_pair_t *dst, uint64_t *zc_bytes_acc) {
    (void)dev;
    (void)zc_bytes_acc;
    if (!src || !src->present || !dst || !dst->present) return;
    for (uint32_t s = 0u; s < n_slots && s < KONT_LOOP_MAX_PASSES; ++s) {
        if (src->gate_scale[s]) {
            if (!dst->gate_scale[s]) dst->gate_scale[s] = (float *)calloc(src->rank, sizeof(float));
            if (dst->gate_scale[s]) {
                memcpy(dst->gate_scale[s], src->gate_scale[s], (size_t)src->rank * sizeof(float));
            }
        }
    }
}

static int lp_upload_layer_lora(id<MTLDevice> dev, const kont_loop_layer_lora_t *src,
                                uint32_t max_slots, kont_metal_layer_lora_t *dst,
                                uint64_t *zc_bytes_acc) {
    return lp_upload_lora_pair(dev, &src->ssm_qkv,  max_slots, &dst->ssm_qkv,  zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->ssm_a,    max_slots, &dst->ssm_a,    zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->ssm_b,    max_slots, &dst->ssm_b,    zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->ssm_o,    max_slots, &dst->ssm_o,    zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->q,        max_slots, &dst->q,        zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->k,        max_slots, &dst->k,        zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->v,        max_slots, &dst->v,        zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->o,        max_slots, &dst->o,        zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->mlp_up,   max_slots, &dst->mlp_up,   zc_bytes_acc) &&
           lp_upload_lora_pair(dev, &src->mlp_down, max_slots, &dst->mlp_down, zc_bytes_acc);
}

static void lp_sync_layer_lora(id<MTLDevice> dev, const kont_loop_layer_lora_t *src, uint32_t n_slots,
                               kont_metal_layer_lora_t *dst, uint64_t *zc_bytes_acc) {
    lp_sync_lora_pair(dev, &src->ssm_qkv,  n_slots, &dst->ssm_qkv,  zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->ssm_a,    n_slots, &dst->ssm_a,    zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->ssm_b,    n_slots, &dst->ssm_b,    zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->ssm_o,    n_slots, &dst->ssm_o,    zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->q,        n_slots, &dst->q,        zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->k,        n_slots, &dst->k,        zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->v,        n_slots, &dst->v,        zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->o,        n_slots, &dst->o,        zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->mlp_up,   n_slots, &dst->mlp_up,   zc_bytes_acc);
    lp_sync_lora_pair(dev, &src->mlp_down, n_slots, &dst->mlp_down, zc_bytes_acc);
}

static void lp_free_layer_lora(kont_metal_layer_lora_t *ll) {
    lp_free_lora_pair(&ll->ssm_qkv);  lp_free_lora_pair(&ll->ssm_a);
    lp_free_lora_pair(&ll->ssm_b);    lp_free_lora_pair(&ll->ssm_o);
    lp_free_lora_pair(&ll->q);        lp_free_lora_pair(&ll->k);
    lp_free_lora_pair(&ll->v);        lp_free_lora_pair(&ll->o);
    lp_free_lora_pair(&ll->mlp_up);   lp_free_lora_pair(&ll->mlp_down);
}

void kont_metal_looped_destroy(void *ext_ptr) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)ext_ptr;
    if (!ext) return;
    ext->pso_copy = nil; ext->pso_matvec = nil; ext->pso_matvec_kpar = nil;
    ext->pso_matvec_bf16 = nil; ext->pso_matvec_kpar_bf16_gated = nil;
    ext->pso_ws_prep = nil; ext->pso_ws_combine = nil;
    ext->pso_mixer_prep = nil; ext->pso_mixer_combine = nil;
    ext->pso_cd_hidden = nil; ext->pso_fwht = nil;
    ext->pso_split_qg = nil; ext->pso_sigmoid_gate = nil; ext->pso_gdn_v_perm = nil;
    ext->pso_rmsnorm_fwht = nil; ext->pso_residual_rmsnorm_fwht = nil; ext->pso_gdn_v_perm_fwht = nil;
    ext->pso_sigmoid_gate_fwht = nil;
    ext->ws_norm_s = nil; ext->ws_norm_a = nil;
    ext->ws_entry_a = nil; ext->ws_entry_b = nil;
    for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
        ext->ws_gs_eff[p] = nil;
        ext->ws_gm_eff[p] = nil;
    }
    if (ext->mixers) {
        for (uint32_t j = 0u; j < ext->n_core; ++j) {
            ext->mixers[j].norm = nil;
            ext->mixers[j].mix_a = nil;
            ext->mixers[j].mix_b = nil;
            for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
                ext->mixers[j].one_plus_dk[p] = nil;
                ext->mixers[j].g_eff[p] = nil;
            }
        }
        free(ext->mixers);
    }
    if (ext->core_lora) {
        for (uint32_t j = 0u; j < ext->n_core; ++j) lp_free_layer_lora(&ext->core_lora[j]);
        free(ext->core_lora);
    }
    if (ext->coda_lora) {
        for (uint32_t k = 0u; k < ext->coda_lora_layers; ++k) lp_free_layer_lora(&ext->coda_lora[k]);
        free(ext->coda_lora);
    }
    ext->buf_anchor = nil; ext->buf_m_prev = nil; ext->buf_s_ref = nil;
    ext->buf_cat_2h = nil; ext->buf_ws_scales = nil; ext->buf_tmp_r = nil;
    ext->buf_delta_h = nil; ext->buf_x_rot = nil;
    ext->buf_q_full = nil; ext->buf_q_gate = nil;
    ext->buf_x_rot_qdim = nil; ext->buf_x_rot_ffn = nil;
    ext->buf_hadamard_signs = nil; ext->buf_hadamard_signs_qdim = nil; ext->buf_hadamard_signs_ffn = nil;
    free(ext);
}

int kont_metal_looped_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    if (!dev || !mc || !m) return 0;
    if (!m->loop_adapter && !(m->hadamard_block > 0u && m->hadamard_signs) &&
        !m->has_attn_q_gate && !m->hadamard_gdn_v_grouped) return 1;

    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)calloc(1u, sizeof(*ext));
    if (!ext) return 0;

    NSError *err = nil;
    NSString *src = [@[
        @"#include <metal_stdlib>\nusing namespace metal;\n",
        kKontinuumMslLoopedDepthPart
    ] componentsJoinedByString:@""];
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
    if (!lib) {
        fprintf(stderr, "kontinuum_metal(looped_depth): MSL compile error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
        kont_metal_looped_destroy(ext);
        return 0;
    }

    ext->pso_copy                  = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_copy_f32");
    ext->pso_matvec                = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_matvec_f32_0ulp");
    ext->pso_matvec_kpar           = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_matvec_kpar_f32_0ulp");
    ext->pso_matvec_bf16           = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_matvec_bf16_0ulp");
    ext->pso_matvec_kpar_bf16_gated = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_matvec_kpar_bf16_gated_0ulp");
    ext->pso_ws_prep               = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_ws_prep_0ulp");
    ext->pso_ws_combine            = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_ws_combine_0ulp");
    ext->pso_mixer_prep            = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_mixer_prep_0ulp");
    ext->pso_mixer_combine         = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_mixer_combine_0ulp");
    ext->pso_cd_hidden             = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_cd_hidden_0ulp");
    ext->pso_fwht                  = kont_metal_compile_pso(dev, lib, @"kont_msl_looped_fwht_f32_0ulp");
    ext->pso_split_qg              = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_split_qg");
    ext->pso_sigmoid_gate          = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_apply_sigmoid_gate");
    ext->pso_gdn_v_perm            = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_gdn_v_perm");
    ext->pso_rmsnorm_fwht          = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_rmsnorm_fwht_f32_0ulp");
    ext->pso_residual_rmsnorm_fwht = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp");
    ext->pso_gdn_v_perm_fwht       = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp");
    ext->pso_sigmoid_gate_fwht     = kont_metal_compile_pso(dev, lib, @"kont_msl_qwen35_sigmoid_gate_fwht_f32_0ulp");
    if (!ext->pso_copy || !ext->pso_matvec || !ext->pso_matvec_kpar ||
        !ext->pso_matvec_bf16 || !ext->pso_matvec_kpar_bf16_gated ||
        !ext->pso_ws_prep || !ext->pso_ws_combine ||
        !ext->pso_mixer_prep || !ext->pso_mixer_combine || !ext->pso_cd_hidden || !ext->pso_fwht ||
        !ext->pso_split_qg || !ext->pso_sigmoid_gate || !ext->pso_gdn_v_perm ||
        !ext->pso_rmsnorm_fwht || !ext->pso_residual_rmsnorm_fwht || !ext->pso_gdn_v_perm_fwht ||
        !ext->pso_sigmoid_gate_fwht) {
        kont_metal_looped_destroy(ext);
        return 0;
    }

    const uint32_t H = m->hidden_dim;
    const uint32_t q_dim = kont_model_q_dim(m);
    const uint32_t dv_tot = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t max_qd = (q_dim > dv_tot) ? q_dim : dv_tot;
    const uint32_t B_cap = (mc->max_batch + 63u) & ~63u;
    if (m->hadamard_block > 0u && m->hadamard_signs) {
        ext->buf_x_rot          = [dev newBufferWithLength:(size_t)B_cap * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_hadamard_signs = lp_upload_f32(dev, m->hadamard_signs, H, &ext->zero_copy_bytes);
        ext->synced_hadamard_block = m->hadamard_block;
        if (!ext->buf_x_rot || !ext->buf_hadamard_signs) { kont_metal_looped_destroy(ext); return 0; }
        if (m->hadamard_signs_qdim) {
            ext->buf_hadamard_signs_qdim = lp_upload_f32(dev, m->hadamard_signs_qdim, max_qd, &ext->zero_copy_bytes);
            if (!ext->buf_hadamard_signs_qdim) { kont_metal_looped_destroy(ext); return 0; }
        }
        if (m->hadamard_signs_ffn) {
            ext->buf_hadamard_signs_ffn = lp_upload_f32(dev, m->hadamard_signs_ffn, m->ffn_dim, &ext->zero_copy_bytes);
            ext->buf_x_rot_ffn = [dev newBufferWithLength:(size_t)B_cap * m->ffn_dim * sizeof(float) options:MTLResourceStorageModeShared];
            if (!ext->buf_hadamard_signs_ffn || !ext->buf_x_rot_ffn) { kont_metal_looped_destroy(ext); return 0; }
        }
    }
    if (m->hadamard_signs_qdim || m->hadamard_gdn_v_grouped) {
        ext->buf_x_rot_qdim = [dev newBufferWithLength:(size_t)B_cap * max_qd * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_x_rot_qdim) { kont_metal_looped_destroy(ext); return 0; }
    }
    if (m->has_attn_q_gate) {
        ext->buf_q_full = [dev newBufferWithLength:(size_t)B_cap * 2u * q_dim * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_q_gate = [dev newBufferWithLength:(size_t)B_cap * q_dim * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_q_full || !ext->buf_q_gate) { kont_metal_looped_destroy(ext); return 0; }
    }

    const struct kont_looped_adapter *ad = m->loop_adapter;
    if (ad) {
        const uint32_t max_extra = (ad->max_passes > 1u) ? (ad->max_passes - 1u) : 1u;
        uint32_t max_R = 16u;
        if (ad->entry_rank > max_R) max_R = ad->entry_rank;
        if (ad->mixer_rank > max_R) max_R = ad->mixer_rank;
        if (ad->lora_rank  > max_R) max_R = ad->lora_rank;

        ext->n_core           = ad->n_core;
        ext->coda_lora_layers = ad->coda_lora_layers;
        ext->ws_rank          = ad->ws.entry_rank;
        ext->ws_norm_s        = lp_upload_f32(dev, ad->ws.norm_s, H, &ext->zero_copy_bytes);
        ext->ws_norm_a        = lp_upload_f32(dev, ad->ws.norm_a, H, &ext->zero_copy_bytes);
        if (ad->ws.entry_rank > 0u && ad->ws.entry_a && ad->ws.entry_b) {
            ext->ws_entry_a = lp_upload_f32(dev, ad->ws.entry_a, (size_t)ad->ws.entry_rank * 2u * H, &ext->zero_copy_bytes);
            ext->ws_entry_b = lp_upload_f32(dev, ad->ws.entry_b, (size_t)H * ad->ws.entry_rank, &ext->zero_copy_bytes);
        }
        ext->mixers    = (kont_metal_cross_mixer_t *)calloc(ad->n_core, sizeof(kont_metal_cross_mixer_t));
        ext->core_lora = (kont_metal_layer_lora_t *)calloc(ad->n_core, sizeof(kont_metal_layer_lora_t));
        if (ad->coda_lora_layers > 0u) {
            ext->coda_lora = (kont_metal_layer_lora_t *)calloc(ad->coda_lora_layers, sizeof(kont_metal_layer_lora_t));
        }
        if (!ext->ws_norm_s || !ext->ws_norm_a || !ext->mixers || !ext->core_lora ||
            (ad->coda_lora_layers > 0u && !ext->coda_lora)) {
            kont_metal_looped_destroy(ext);
            return 0;
        }
        for (uint32_t j = 0u; j < ad->n_core; ++j) {
            const kont_cross_pass_mixer_t *sm = &ad->mixers[j];
            kont_metal_cross_mixer_t *dm = &ext->mixers[j];
            dm->mixer_rank = sm->mixer_rank;
            dm->norm  = lp_upload_f32(dev, sm->norm, H, &ext->zero_copy_bytes);
            if (sm->mixer_rank > 0u && sm->mix_a && sm->mix_b) {
                dm->mix_a = lp_upload_f32(dev, sm->mix_a, (size_t)sm->mixer_rank * H, &ext->zero_copy_bytes);
                dm->mix_b = lp_upload_f32(dev, sm->mix_b, (size_t)H * sm->mixer_rank, &ext->zero_copy_bytes);
            }
            if (!dm->norm || !lp_upload_layer_lora(dev, &ad->core_lora[j], max_extra, &ext->core_lora[j], &ext->zero_copy_bytes)) {
                kont_metal_looped_destroy(ext);
                return 0;
            }
        }
        for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) {
            if (!lp_upload_layer_lora(dev, &ad->coda_lora[k], 1u, &ext->coda_lora[k], &ext->zero_copy_bytes)) {
                kont_metal_looped_destroy(ext);
                return 0;
            }
        }
        ext->buf_anchor    = [dev newBufferWithLength:(size_t)B_cap * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_m_prev    = [dev newBufferWithLength:(size_t)B_cap * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_s_ref     = [dev newBufferWithLength:(size_t)B_cap * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_cat_2h    = [dev newBufferWithLength:(size_t)B_cap * 2u * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_ws_scales = [dev newBufferWithLength:(size_t)B_cap * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_tmp_r     = [dev newBufferWithLength:(size_t)B_cap * max_R * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_delta_h   = [dev newBufferWithLength:(size_t)B_cap * H * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_anchor || !ext->buf_m_prev || !ext->buf_s_ref || !ext->buf_cat_2h ||
            !ext->buf_ws_scales || !ext->buf_tmp_r || !ext->buf_delta_h) {
            kont_metal_looped_destroy(ext);
            return 0;
        }
    }

    mc->looped_ext = ext;
    kont_metal_looped_sync_epoch(mc, m);
    return 1;
}

uint64_t kont_metal_looped_zero_copy_bytes(const void *bctx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc || !mc->looped_ext) return 0ULL;
    const kont_metal_looped_ext_t *ext = (const kont_metal_looped_ext_t *)mc->looped_ext;
    return ext->zero_copy_bytes;
}

void kont_metal_looped_sync_epoch(kont_metal_ctx_t *mc, const kont_model_t *m) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !m || !m->loop_adapter) return;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    id<MTLDevice> dev = (rt && rt->ready) ? rt->device : nil;
    const struct kont_looped_adapter *ad = m->loop_adapter;
    uint64_t cur = atomic_load_explicit(&ad->fold_epoch, memory_order_acquire);
    if (ext->synced_epoch == cur) return;
    const uint32_t H = m->hidden_dim;
    const uint32_t n_extra = (ad->active_passes > 1u) ? (ad->active_passes - 1u) : 0u;
    for (uint32_t p = 0u; p < n_extra; ++p) {
        (void)lp_sync_vec_f32(dev, ad->ws.gs_eff[p], H, &ext->ws_gs_eff[p], &ext->zero_copy_bytes);
        (void)lp_sync_vec_f32(dev, ad->ws.gm_eff[p], H, &ext->ws_gm_eff[p], &ext->zero_copy_bytes);
    }
    for (uint32_t j = 0u; j < ad->n_core; ++j) {
        for (uint32_t p = 0u; p < n_extra; ++p) {
            (void)lp_sync_vec_f32(dev, ad->mixers[j].one_plus_dk[p], H, &ext->mixers[j].one_plus_dk[p], &ext->zero_copy_bytes);
            (void)lp_sync_vec_f32(dev, ad->mixers[j].g_eff[p],       H, &ext->mixers[j].g_eff[p],       &ext->zero_copy_bytes);
        }
        lp_sync_layer_lora(dev, &ad->core_lora[j], n_extra, &ext->core_lora[j], &ext->zero_copy_bytes);
    }
    for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) {
        lp_sync_layer_lora(dev, &ad->coda_lora[k], 1u, &ext->coda_lora[k], &ext->zero_copy_bytes);
    }
    ext->synced_epoch = cur;
}

static void encode_matvec_0ulp(kont_metal_looped_ext_t *ext, id<MTLComputeCommandEncoder> enc,
                               id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                               uint32_t B, uint32_t N, uint32_t K, uint32_t add_mode) {
    host_loop_matvec_params_t mp = { B, N, K, add_mode };
    if (K >= 256u && ext->pso_matvec_kpar) {
        [enc setComputePipelineState:ext->pso_matvec_kpar];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&mp length:sizeof(mp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    [enc setComputePipelineState:ext->pso_matvec];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&mp length:sizeof(mp) atIndex:3];
    uint32_t tg_x = (N < 64u) ? N : 64u;
    if (tg_x == 0u) tg_x = 1u;
    [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tg_x, 1, 1)];
}

static void encode_matvec_bf16_0ulp(kont_metal_looped_ext_t *ext, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufA, id<MTLBuffer> bufW_bf16, id<MTLBuffer> bufC,
                                    const float *gate_scale, uint32_t B, uint32_t N, uint32_t K,
                                    uint32_t add_mode) {
    float dummy_gate = 1.0f;
    const void *gs_ptr = gate_scale ? (const void *)gate_scale : (const void *)&dummy_gate;
    NSUInteger  gs_len = gate_scale ? ((NSUInteger)N * sizeof(float)) : sizeof(float);
    host_loop_matvec_bf16_params_t mp = { B, N, K, add_mode, gate_scale ? 1u : 0u, 0u, 0u, 0u };
    if (K >= 256u && ext->pso_matvec_kpar_bf16_gated) {
        [enc setComputePipelineState:ext->pso_matvec_kpar_bf16_gated];
        [enc setBuffer:bufA      offset:0 atIndex:0];
        [enc setBuffer:bufW_bf16 offset:0 atIndex:1];
        [enc setBuffer:bufC      offset:0 atIndex:2];
        [enc setBytes:&mp    length:sizeof(mp) atIndex:3];
        [enc setBytes:gs_ptr length:gs_len     atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    [enc setComputePipelineState:ext->pso_matvec_bf16];
    [enc setBuffer:bufA      offset:0 atIndex:0];
    [enc setBuffer:bufW_bf16 offset:0 atIndex:1];
    [enc setBuffer:bufC      offset:0 atIndex:2];
    [enc setBytes:&mp    length:sizeof(mp) atIndex:3];
    [enc setBytes:gs_ptr length:gs_len     atIndex:4];
    uint32_t tg_x = (N < 64u) ? N : 64u;
    if (tg_x == 0u) tg_x = 1u;
    [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tg_x, 1, 1)];
}

void kont_metal_looped_encode_copy(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t count) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || count == 0u) return;
    [enc setComputePipelineState:ext->pso_copy];
    [enc setBuffer:src offset:0 atIndex:0];
    [enc setBuffer:dst offset:0 atIndex:1];
    [enc setBytes:&count length:sizeof(count) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_looped_encode_fwht_kind(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        int which_signs, id<MTLBuffer> src, id<MTLBuffer> dst,
                                        uint32_t B, uint32_t width, uint32_t block, uint32_t inverse) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || block == 0u || block > 1024u) return;
    id<MTLBuffer> signs = (which_signs == 1) ? ext->buf_hadamard_signs_qdim
                        : ((which_signs == 2) ? ext->buf_hadamard_signs_ffn : ext->buf_hadamard_signs);
    if (!signs) return;
    host_loop_fwht_params_t fp = { B, width, block, inverse };
    [enc setComputePipelineState:kont_metal_active_pso_fwht(kont_metal_rt_get(), ext->pso_fwht)];
    [enc setBuffer:src   offset:0 atIndex:0];
    [enc setBuffer:signs offset:0 atIndex:1];
    [enc setBuffer:dst   offset:0 atIndex:2];
    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
}

void kont_metal_looped_encode_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src, id<MTLBuffer> dst,
                                   uint32_t B, uint32_t width, uint32_t block, uint32_t inverse) {
    kont_metal_looped_encode_fwht_kind(mc, enc, 0, src, dst, B, width, block, inverse);
}

void kont_metal_looped_encode_split_qg(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> q_full, id<MTLBuffer> q_out, id<MTLBuffer> gate_out,
                                       uint32_t B, uint32_t n_heads, uint32_t hd) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_split_qg) return;
    host_qwen35_split_qg_params_t sp = { B, n_heads, hd, 0u };
    [enc setComputePipelineState:ext->pso_split_qg];
    [enc setBuffer:q_full   offset:0 atIndex:0];
    [enc setBuffer:q_out    offset:0 atIndex:1];
    [enc setBuffer:gate_out offset:0 atIndex:2];
    [enc setBytes:&sp length:sizeof(sp) atIndex:3];
    uint32_t grid_x = ((hd & 3u) == 0u) ? (hd >> 2u) : hd;
    uint32_t tgx = (grid_x < 64u) ? grid_x : 64u;
    if (tgx == 0u) tgx = 1u;
    [enc dispatchThreads:MTLSizeMake(grid_x, (size_t)B * n_heads, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

void kont_metal_looped_encode_sigmoid_gate(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> x_inout, id<MTLBuffer> gate, uint32_t count) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_sigmoid_gate || count == 0u) return;
    [enc setComputePipelineState:ext->pso_sigmoid_gate];
    [enc setBuffer:x_inout offset:0 atIndex:0];
    [enc setBuffer:gate    offset:0 atIndex:1];
    [enc setBytes:&count length:sizeof(count) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_looped_encode_gdn_v_perm(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                         uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_gdn_v_perm) return;
    host_qwen35_gdn_perm_params_t gp = { B, n_k, n_v, d_v };
    [enc setComputePipelineState:ext->pso_gdn_v_perm];
    [enc setBuffer:src_tiled   offset:0 atIndex:0];
    [enc setBuffer:dst_grouped offset:0 atIndex:1];
    [enc setBytes:&gp length:sizeof(gp) atIndex:2];
    uint32_t tgx = (d_v < 64u) ? d_v : 64u;
    [enc dispatchThreads:MTLSizeMake(d_v, (size_t)B * n_v, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

int kont_metal_looped_encode_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                              id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                              uint32_t B, uint32_t H, float eps, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_rmsnorm_fwht || !ext->buf_hadamard_signs ||
        !bufX || !bufW || !bufY || !bufYRot || bufY == bufYRot ||
        B == 0u || block == 0u || block > 1024u || (block & (block - 1u)) != 0u || (H % block) != 0u) return 0;
    host_qwen35_rms_fwht_params_t rp = { B, H, eps, block };
    [enc setComputePipelineState:kont_metal_active_pso_rmsnorm_fwht(kont_metal_rt_get(), ext->pso_rmsnorm_fwht)];
    [enc setBuffer:bufX                    offset:0 atIndex:0];
    [enc setBuffer:bufW                    offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:ext->buf_hadamard_signs offset:0 atIndex:2];
    [enc setBuffer:bufY                    offset:0 atIndex:3];
    [enc setBuffer:bufYRot                 offset:0 atIndex:4];
    [enc setBytes:&rp length:sizeof(rp) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                          id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                          id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                          uint32_t B, uint32_t H, float eps, uint32_t block) {
    return kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, bufX, bufW, 0ULL, bufY, bufYRot, B, H, eps, block);
}

int kont_metal_looped_encode_residual_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                       id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                       id<MTLBuffer> bufW, uint64_t w_off,
                                                       id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                       uint32_t B, uint32_t H, float eps, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_residual_rmsnorm_fwht || !ext->buf_hadamard_signs ||
        !bufX || !bufAdd || !bufW || !bufY || !bufYRot || bufY == bufYRot ||
        B == 0u || block == 0u || block > 1024u || (block & (block - 1u)) != 0u || (H % block) != 0u) return 0;
    host_qwen35_rms_fwht_params_t rp = { B, H, eps, block };
    [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm_fwht(kont_metal_rt_get(), ext->pso_residual_rmsnorm_fwht)];
    [enc setBuffer:bufX                    offset:0 atIndex:0];
    [enc setBuffer:bufAdd                  offset:0 atIndex:1];
    [enc setBuffer:bufW                    offset:(NSUInteger)w_off atIndex:2];
    [enc setBuffer:ext->buf_hadamard_signs offset:0 atIndex:3];
    [enc setBuffer:bufY                    offset:0 atIndex:4];
    [enc setBuffer:bufYRot                 offset:0 atIndex:5];
    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_residual_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                   id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                   id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                                   id<MTLBuffer> bufYRot, uint32_t B, uint32_t H,
                                                   float eps, uint32_t block) {
    return kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, bufX, bufAdd, bufW, 0ULL, bufY, bufYRot, B, H, eps, block);
}

int kont_metal_looped_encode_gdn_v_perm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                             id<MTLBuffer> dst_rot, uint32_t B, uint32_t n_k,
                                             uint32_t n_v, uint32_t d_v, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    uint32_t width = n_v * d_v;
    if (!ext || !ext->pso_gdn_v_perm_fwht || !ext->buf_hadamard_signs_qdim ||
        !src_tiled || !dst_rot || src_tiled == dst_rot ||
        (dst_grouped && (src_tiled == dst_grouped || dst_grouped == dst_rot)) ||
        B == 0u || width == 0u || block == 0u || block > 1024u ||
        (block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    host_qwen35_gdn_perm_fwht_params_t gp = { B, n_k, n_v, d_v, block, (dst_grouped != nil) ? 1u : 0u };
    [enc setComputePipelineState:kont_metal_active_pso_gdn_v_perm_fwht(kont_metal_rt_get(), ext->pso_gdn_v_perm_fwht)];
    [enc setBuffer:src_tiled                         offset:0 atIndex:0];
    [enc setBuffer:ext->buf_hadamard_signs_qdim      offset:0 atIndex:1];
    [enc setBuffer:(dst_grouped ? dst_grouped : dst_rot) offset:0 atIndex:2];
    [enc setBuffer:dst_rot                           offset:0 atIndex:3];
    [enc setBytes:&gp length:sizeof(gp) atIndex:4];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_sigmoid_gate_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> x_inout, id<MTLBuffer> gate,
                                               id<MTLBuffer> dst_rot, uint32_t B, uint32_t width,
                                               uint32_t block, uint32_t write_unrot) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_sigmoid_gate_fwht || !ext->buf_hadamard_signs_qdim ||
        !x_inout || !gate || !dst_rot || x_inout == dst_rot ||
        B == 0u || width == 0u || block == 0u || block > 1024u ||
        (block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    host_qwen35_sig_gate_fwht_params_t sp = { B, width, block, write_unrot ? 1u : 0u };
    [enc setComputePipelineState:kont_metal_active_pso_sigmoid_gate_fwht(kont_metal_rt_get(), ext->pso_sigmoid_gate_fwht)];
    [enc setBuffer:x_inout                      offset:0 atIndex:0];
    [enc setBuffer:gate                         offset:0 atIndex:1];
    [enc setBuffer:ext->buf_hadamard_signs_qdim offset:0 atIndex:2];
    [enc setBuffer:dst_rot                      offset:0 atIndex:3];
    [enc setBytes:&sp length:sizeof(sp) atIndex:4];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
    return 1;
}

id<MTLBuffer> kont_metal_looped_buf(kont_metal_ctx_t *mc, int which) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return nil;
    if (which == 0) return ext->buf_anchor;
    if (which == 1) return ext->buf_m_prev;
    if (which == 2) return ext->buf_s_ref;
    if (which == 3) return ext->buf_x_rot;
    if (which == 4) return ext->buf_q_full;
    if (which == 5) return ext->buf_q_gate;
    if (which == 6) return ext->buf_x_rot_qdim;
    if (which == 7) return ext->buf_x_rot_ffn;
    return nil;
}

void kont_metal_looped_encode_workspace_entry(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              uint32_t p_idx, uint32_t B, uint32_t H) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return;
    uint32_t has_delta = (ext->ws_rank > 0u && ext->ws_entry_a && ext->ws_entry_b) ? 1u : 0u;
    host_loop_ws_params_t wp = { B, H, has_delta, 0u };
    [enc setComputePipelineState:ext->pso_ws_prep];
    [enc setBuffer:ext->buf_anchor    offset:0 atIndex:0];
    [enc setBuffer:ext->buf_m_prev    offset:0 atIndex:1];
    [enc setBuffer:ext->ws_norm_s     offset:0 atIndex:2];
    [enc setBuffer:ext->ws_norm_a     offset:0 atIndex:3];
    [enc setBuffer:ext->buf_cat_2h    offset:0 atIndex:4];
    [enc setBuffer:ext->buf_ws_scales offset:0 atIndex:5];
    [enc setBytes:&wp length:sizeof(wp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    if (has_delta) {
        encode_matvec_0ulp(ext, enc, ext->buf_cat_2h, ext->ws_entry_a, ext->buf_tmp_r,   B, ext->ws_rank, 2u * H, 0u);
        encode_matvec_0ulp(ext, enc, ext->buf_tmp_r,  ext->ws_entry_b, ext->buf_delta_h, B, H, ext->ws_rank, 0u);
    }
    [enc setComputePipelineState:ext->pso_ws_combine];
    [enc setBuffer:ext->buf_anchor       offset:0 atIndex:0];
    [enc setBuffer:ext->buf_cat_2h       offset:0 atIndex:1];
    [enc setBuffer:ext->buf_ws_scales    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_delta_h      offset:0 atIndex:3];
    [enc setBuffer:ext->ws_gs_eff[p_idx] offset:0 atIndex:4];
    [enc setBuffer:ext->ws_gm_eff[p_idx] offset:0 atIndex:5];
    [enc setBuffer:mc->buf_X             offset:0 atIndex:6];
    [enc setBytes:&wp length:sizeof(wp) atIndex:7];
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_looped_encode_cross_mixer(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                          uint32_t core_j, uint32_t p_idx, uint32_t B, uint32_t H) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || core_j >= ext->n_core) return;
    kont_metal_cross_mixer_t *mx = &ext->mixers[core_j];
    uint32_t has_delta = (mx->mixer_rank > 0u && mx->mix_a && mx->mix_b) ? 1u : 0u;
    host_loop_ws_params_t wp = { B, H, has_delta, 0u };
    if (has_delta) {
        [enc setComputePipelineState:ext->pso_mixer_prep];
        [enc setBuffer:ext->buf_m_prev offset:0 atIndex:0];
        [enc setBuffer:mx->norm        offset:0 atIndex:1];
        [enc setBuffer:ext->buf_cat_2h offset:0 atIndex:2];
        [enc setBytes:&wp length:sizeof(wp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        encode_matvec_0ulp(ext, enc, ext->buf_cat_2h, mx->mix_a, ext->buf_tmp_r,   B, mx->mixer_rank, H, 0u);
        encode_matvec_0ulp(ext, enc, ext->buf_tmp_r,  mx->mix_b, ext->buf_delta_h, B, H, mx->mixer_rank, 0u);
    }
    [enc setComputePipelineState:ext->pso_mixer_combine];
    [enc setBuffer:mc->buf_X                offset:0 atIndex:0];
    [enc setBuffer:ext->buf_delta_h         offset:0 atIndex:1];
    [enc setBuffer:mx->one_plus_dk[p_idx]   offset:0 atIndex:2];
    [enc setBuffer:mx->g_eff[p_idx]         offset:0 atIndex:3];
    [enc setBytes:&wp length:sizeof(wp) atIndex:4];
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_looped_encode_cd_hidden(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        uint32_t B, uint32_t H, float omega, uint32_t rms_match) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return;
    host_loop_cd_params_t cp = { B, H, omega, rms_match };
    [enc setComputePipelineState:ext->pso_cd_hidden];
    [enc setBuffer:ext->buf_m_prev offset:0 atIndex:0];
    [enc setBuffer:ext->buf_s_ref  offset:0 atIndex:1];
    [enc setBuffer:mc->buf_X       offset:0 atIndex:2];
    [enc setBytes:&cp length:sizeof(cp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

/* target_id: 0=ssm_qkv, 1=ssm_a, 2=ssm_b, 3=ssm_o, 4=q, 5=k, 6=v, 7=o, 8=mlp_up, 9=mlp_down */
static int looped_encode_lora_common(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                     int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                     id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B, uint32_t add_mode) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return 0;
    kont_metal_layer_lora_t *ll = NULL;
    if (is_coda) {
        if (idx < ext->coda_lora_layers && ext->coda_lora) ll = &ext->coda_lora[idx];
    } else {
        if (idx < ext->n_core && ext->core_lora) ll = &ext->core_lora[idx];
    }
    if (!ll) return 0;
    kont_metal_lora_pair_t *lp = NULL;
    switch (target_id) {
        case 0: lp = &ll->ssm_qkv;  break;
        case 1: lp = &ll->ssm_a;    break;
        case 2: lp = &ll->ssm_b;    break;
        case 3: lp = &ll->ssm_o;    break;
        case 4: lp = &ll->q;        break;
        case 5: lp = &ll->k;        break;
        case 6: lp = &ll->v;        break;
        case 7: lp = &ll->o;        break;
        case 8: lp = &ll->mlp_up;   break;
        case 9: lp = &ll->mlp_down; break;
        default: return 0;
    }
    uint32_t slot = (p_idx >= 0) ? (uint32_t)p_idx : 0u;
    if (!lp->present || lp->rank == 0u || lp->rank > 1024u ||
        !lp->lora_a_bf16 || !lp->lora_b_bf16 ||
        slot >= KONT_LOOP_MAX_PASSES || !lp->gate_scale[slot]) return 0;
    encode_matvec_bf16_0ulp(ext, enc, bufX, lp->lora_a_bf16, ext->buf_tmp_r,
                            lp->gate_scale[slot], B, lp->rank, lp->in_dim, 0u);
    encode_matvec_bf16_0ulp(ext, enc, ext->buf_tmp_r, lp->lora_b_bf16, bufY,
                            NULL, B, lp->out_dim, lp->rank, add_mode);
    return 1;
}

int kont_metal_looped_encode_lora_add(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                      int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                      id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B) {
    return looped_encode_lora_common(mc, enc, is_coda, idx, p_idx, target_id, bufX, bufY, B, 1u);
}

int kont_metal_looped_encode_lora_write(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                        id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B) {
    return looped_encode_lora_common(mc, enc, is_coda, idx, p_idx, target_id, bufX, bufY, B, 0u);
}

int kont_metal_looped_has_mlp_up_lora(kont_metal_ctx_t *mc, int is_coda, uint32_t idx) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return 0;
    if (is_coda) return (idx < ext->coda_lora_layers && ext->coda_lora && ext->coda_lora[idx].mlp_up.present) ? 1 : 0;
    return (idx < ext->n_core && ext->core_lora && ext->core_lora[idx].mlp_up.present) ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
