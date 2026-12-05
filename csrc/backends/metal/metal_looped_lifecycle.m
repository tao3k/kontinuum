/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Looped Recurrent Depth Lifecycle:
 * zero-copy BF16/FP16 overlay binding, PSO compilation, epoch sync & teardown.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_looped_internal.h"
#include "shaders_looped_depth.gen.h"

uint64_t kont_metal_looped_depth_shader_digest(void) {
    return kKontinuumAstDigestLoopedDepth;
}

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>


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


#endif /* KONT_ENABLE_METAL && __APPLE__ */
