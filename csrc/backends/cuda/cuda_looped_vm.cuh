/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Looped Recurrent Depth (`T=1..max_passes`) & Signed FWHT
 * Plan-VM Runtime Extension (`csrc/backends/cuda/cuda_looped_vm.cuh`).
 *
 * Mirrors Metal `metal_looped_depth.m` and CPU `hybrid_ssm_cpu.c`:
 *   - Zero base-weight duplication & zero new kernel registry entries (CUDA
 *     native kernel count strictly frozen at 93u per Stop-Loss #2).
 *   - Epoch-tracked O(1) folded-gate sync (`WorkspaceEntry`, `CrossPassMixer`,
 *     pass-gated core LoRA & Coda LoRA) for dynamic `T=1 -> T=3` escalation
 *     on a live engine + arena without rebuild.
 *   - Supports `KONT_PLAN_OP_LOOP_{ANCHOR_SAVE,WORKSPACE_ENTER,CROSS_PASS_MIX,CD_HIDDEN}`
 *     and Semantic 3-Stage Slicing (`lstage = 0/1/2/3`) + `KONT_SLICE_KEEP_GPU_X`.
 */

#ifndef KONT_CUDA_LOOPED_VM_CUH
#define KONT_CUDA_LOOPED_VM_CUH

#include "looped_depth.h"

typedef struct {
    uint32_t  in_dim;
    uint32_t  out_dim;
    uint32_t  rank;
    int32_t   present;
    uint16_t *d_lora_a_bf16;
    uint16_t *d_lora_b_bf16;
    float    *d_gate_scale[KONT_LOOP_MAX_PASSES];
} kont_cuda_lora_pair_t;

typedef struct {
    kont_cuda_lora_pair_t ssm_qkv, ssm_a, ssm_b, ssm_o;
    kont_cuda_lora_pair_t q, k, v, o;
    kont_cuda_lora_pair_t mlp_up, mlp_down;
} kont_cuda_layer_lora_t;

typedef struct {
    uint32_t  mixer_rank;
    float    *d_norm;
    float    *d_mix_a;
    float    *d_mix_b;
    float    *d_one_plus_dk[KONT_LOOP_MAX_PASSES];
    float    *d_g_eff[KONT_LOOP_MAX_PASSES];
} kont_cuda_cross_mixer_t;

typedef struct {
    uint32_t max_batch;
    uint32_t H;
    uint32_t max_rank;
    uint32_t lora_out_cap;

    /* WorkspaceEntry device copies */
    uint32_t  ws_rank;
    float    *d_ws_norm_s;
    float    *d_ws_norm_a;
    float    *d_ws_entry_a;
    float    *d_ws_entry_b;
    float    *d_ws_gs_eff[KONT_LOOP_MAX_PASSES];
    float    *d_ws_gm_eff[KONT_LOOP_MAX_PASSES];

    /* Per-core CrossPassMixers & LoRAs */
    uint32_t                 n_core;
    uint32_t                 coda_lora_layers;
    kont_cuda_cross_mixer_t *mixers;
    kont_cuda_layer_lora_t  *core_lora;
    kont_cuda_layer_lora_t  *coda_lora;

    /* Device scratch & Hadamard buffers */
    uint32_t  qdim_cap;
    uint32_t  ffn_cap;
    float    *d_anchor;
    float    *d_m_prev;
    float    *d_s_ref;
    float    *d_cat_2h;
    float    *d_ws_scales;
    float    *d_tmp_r;
    float    *d_delta_h;
    float    *d_lora_out;
    float    *d_x_rot;
    float    *d_x_rot_qdim;
    float    *d_x_rot_ffn;
    float    *d_q_full;
    float    *d_q_gate;
    float    *d_hadamard_signs;
    float    *d_hadamard_signs_qdim;
    float    *d_hadamard_signs_ffn;

    const struct kont_looped_adapter *synced_adapter;
    uint64_t                          synced_epoch;
    uint32_t                          synced_hadamard_block;
    const float                      *synced_hadamard_signs;
    const float                      *synced_hadamard_signs_qdim;
    const float                      *synced_hadamard_signs_ffn;
} kont_cuda_looped_ext_t;

static float *cu_lp_upload_f32(const float *src, size_t count) {
    if (!src || count == 0u) return NULL;
    float *dst = NULL;
    if (cudaMalloc((void **)&dst, count * sizeof(float)) != cudaSuccess || !dst) return NULL;
    if (cudaMemcpy(dst, src, count * sizeof(float), cudaMemcpyHostToDevice) != cudaSuccess) {
        cudaFree(dst);
        return NULL;
    }
    return dst;
}

static uint16_t *cu_lp_upload_u16(const uint16_t *src, size_t count) {
    if (!src || count == 0u) return NULL;
    uint16_t *dst = NULL;
    if (cudaMalloc((void **)&dst, count * sizeof(uint16_t)) != cudaSuccess || !dst) return NULL;
    if (cudaMemcpy(dst, src, count * sizeof(uint16_t), cudaMemcpyHostToDevice) != cudaSuccess) {
        cudaFree(dst);
        return NULL;
    }
    return dst;
}

static int cu_lp_sync_f32(const float *src, size_t count, float **slot) {
    if (!src || count == 0u || !slot) return 1;
    if (*slot != NULL) {
        return (cudaMemcpy(*slot, src, count * sizeof(float), cudaMemcpyHostToDevice) == cudaSuccess) ? 1 : 0;
    }
    *slot = cu_lp_upload_f32(src, count);
    return (*slot != NULL) ? 1 : 0;
}

static void cu_lp_free_lora_pair(kont_cuda_lora_pair_t *lp) {
    if (!lp) return;
    cudaFree(lp->d_lora_a_bf16);
    cudaFree(lp->d_lora_b_bf16);
    for (uint32_t s = 0u; s < KONT_LOOP_MAX_PASSES; ++s) cudaFree(lp->d_gate_scale[s]);
    memset(lp, 0, sizeof(*lp));
}

static void cu_lp_free_layer_lora(kont_cuda_layer_lora_t *ll) {
    if (!ll) return;
    cu_lp_free_lora_pair(&ll->ssm_qkv);
    cu_lp_free_lora_pair(&ll->ssm_a);
    cu_lp_free_lora_pair(&ll->ssm_b);
    cu_lp_free_lora_pair(&ll->ssm_o);
    cu_lp_free_lora_pair(&ll->q);
    cu_lp_free_lora_pair(&ll->k);
    cu_lp_free_lora_pair(&ll->v);
    cu_lp_free_lora_pair(&ll->o);
    cu_lp_free_lora_pair(&ll->mlp_up);
    cu_lp_free_lora_pair(&ll->mlp_down);
}

static int cu_lp_upload_lora_pair(const kont_lora_pair_t *src, uint32_t max_slots,
                                  kont_cuda_lora_pair_t *dst) {
    cu_lp_free_lora_pair(dst);
    if (!src || !src->present || src->rank == 0u || !src->lora_a_bf16 || !src->lora_b_bf16) return 1;
    dst->in_dim        = src->in_dim;
    dst->out_dim       = src->out_dim;
    dst->rank          = src->rank;
    dst->present       = 1;
    dst->d_lora_a_bf16 = cu_lp_upload_u16(src->lora_a_bf16, (size_t)src->rank * src->in_dim);
    dst->d_lora_b_bf16 = cu_lp_upload_u16(src->lora_b_bf16, (size_t)src->out_dim * src->rank);
    if (!dst->d_lora_a_bf16 || !dst->d_lora_b_bf16) return 0;
    for (uint32_t s = 0u; s < max_slots && s < KONT_LOOP_MAX_PASSES; ++s) {
        if (src->gate_scale[s] && !cu_lp_sync_f32(src->gate_scale[s], src->rank, &dst->d_gate_scale[s])) {
            return 0;
        }
    }
    return 1;
}

static int cu_lp_sync_lora_pair(const kont_lora_pair_t *src, uint32_t n_slots,
                                kont_cuda_lora_pair_t *dst) {
    if (!src || !src->present || !dst || !dst->present) return 1;
    for (uint32_t s = 0u; s < n_slots && s < KONT_LOOP_MAX_PASSES; ++s) {
        if (src->gate_scale[s] && !cu_lp_sync_f32(src->gate_scale[s], src->rank, &dst->d_gate_scale[s])) {
            return 0;
        }
    }
    return 1;
}

static int cu_lp_upload_layer_lora(const kont_loop_layer_lora_t *src, uint32_t max_slots,
                                   kont_cuda_layer_lora_t *dst) {
    return cu_lp_upload_lora_pair(&src->ssm_qkv,  max_slots, &dst->ssm_qkv) &&
           cu_lp_upload_lora_pair(&src->ssm_a,    max_slots, &dst->ssm_a) &&
           cu_lp_upload_lora_pair(&src->ssm_b,    max_slots, &dst->ssm_b) &&
           cu_lp_upload_lora_pair(&src->ssm_o,    max_slots, &dst->ssm_o) &&
           cu_lp_upload_lora_pair(&src->q,        max_slots, &dst->q) &&
           cu_lp_upload_lora_pair(&src->k,        max_slots, &dst->k) &&
           cu_lp_upload_lora_pair(&src->v,        max_slots, &dst->v) &&
           cu_lp_upload_lora_pair(&src->o,        max_slots, &dst->o) &&
           cu_lp_upload_lora_pair(&src->mlp_up,   max_slots, &dst->mlp_up) &&
           cu_lp_upload_lora_pair(&src->mlp_down, max_slots, &dst->mlp_down);
}

static int cu_lp_sync_layer_lora(const kont_loop_layer_lora_t *src, uint32_t n_slots,
                                 kont_cuda_layer_lora_t *dst) {
    return cu_lp_sync_lora_pair(&src->ssm_qkv,  n_slots, &dst->ssm_qkv) &&
           cu_lp_sync_lora_pair(&src->ssm_a,    n_slots, &dst->ssm_a) &&
           cu_lp_sync_lora_pair(&src->ssm_b,    n_slots, &dst->ssm_b) &&
           cu_lp_sync_lora_pair(&src->ssm_o,    n_slots, &dst->ssm_o) &&
           cu_lp_sync_lora_pair(&src->q,        n_slots, &dst->q) &&
           cu_lp_sync_lora_pair(&src->k,        n_slots, &dst->k) &&
           cu_lp_sync_lora_pair(&src->v,        n_slots, &dst->v) &&
           cu_lp_sync_lora_pair(&src->o,        n_slots, &dst->o) &&
           cu_lp_sync_lora_pair(&src->mlp_up,   n_slots, &dst->mlp_up) &&
           cu_lp_sync_lora_pair(&src->mlp_down, n_slots, &dst->mlp_down);
}

static void cuda_looped_free_adapter_weights(kont_cuda_looped_ext_t *ext) {
    if (!ext) return;
    cudaFree(ext->d_ws_norm_s);  ext->d_ws_norm_s  = NULL;
    cudaFree(ext->d_ws_norm_a);  ext->d_ws_norm_a  = NULL;
    cudaFree(ext->d_ws_entry_a); ext->d_ws_entry_a = NULL;
    cudaFree(ext->d_ws_entry_b); ext->d_ws_entry_b = NULL;
    for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
        cudaFree(ext->d_ws_gs_eff[p]); ext->d_ws_gs_eff[p] = NULL;
        cudaFree(ext->d_ws_gm_eff[p]); ext->d_ws_gm_eff[p] = NULL;
    }
    if (ext->mixers) {
        for (uint32_t j = 0u; j < ext->n_core; ++j) {
            cudaFree(ext->mixers[j].d_norm);
            cudaFree(ext->mixers[j].d_mix_a);
            cudaFree(ext->mixers[j].d_mix_b);
            for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
                cudaFree(ext->mixers[j].d_one_plus_dk[p]);
                cudaFree(ext->mixers[j].d_g_eff[p]);
            }
        }
        free(ext->mixers);
        ext->mixers = NULL;
    }
    if (ext->core_lora) {
        for (uint32_t j = 0u; j < ext->n_core; ++j) cu_lp_free_layer_lora(&ext->core_lora[j]);
        free(ext->core_lora);
        ext->core_lora = NULL;
    }
    if (ext->coda_lora) {
        for (uint32_t k = 0u; k < ext->coda_lora_layers; ++k) cu_lp_free_layer_lora(&ext->coda_lora[k]);
        free(ext->coda_lora);
        ext->coda_lora = NULL;
    }
    ext->ws_rank          = 0u;
    ext->n_core           = 0u;
    ext->coda_lora_layers = 0u;
    ext->synced_adapter   = NULL;
    ext->synced_epoch     = 0ULL;
}

static void cuda_looped_ext_destroy(void *vext) {
    kont_cuda_looped_ext_t *ext = (kont_cuda_looped_ext_t *)vext;
    if (!ext) return;
    cuda_looped_free_adapter_weights(ext);
    cudaFree(ext->d_anchor);
    cudaFree(ext->d_m_prev);
    cudaFree(ext->d_s_ref);
    cudaFree(ext->d_cat_2h);
    cudaFree(ext->d_ws_scales);
    cudaFree(ext->d_tmp_r);
    cudaFree(ext->d_delta_h);
    cudaFree(ext->d_lora_out);
    cudaFree(ext->d_x_rot);
    cudaFree(ext->d_x_rot_qdim);
    cudaFree(ext->d_x_rot_ffn);
    cudaFree(ext->d_q_full);
    cudaFree(ext->d_q_gate);
    cudaFree(ext->d_hadamard_signs);
    cudaFree(ext->d_hadamard_signs_qdim);
    cudaFree(ext->d_hadamard_signs_ffn);
    free(ext);
}

static int cuda_looped_ensure_scratch(kont_cuda_looped_ext_t *ext, const kont_model_t *m, uint32_t max_batch) {
    const uint32_t H = m->hidden_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t qdim = kont_model_q_dim(m);
    const uint32_t D_k = kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim;
    const uint32_t D_v = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t qrot_dim = (qdim > D_v) ? qdim : ((D_v > H) ? D_v : H);
    uint32_t want_out = H;
    if (F > want_out) want_out = F;
    if (KV > want_out) want_out = KV;
    if (D_qkv > want_out) want_out = D_qkv;
    if (D_v > want_out) want_out = D_v;
    if (qdim > want_out) want_out = qdim;
    if (m->has_attn_q_gate && 2u * qdim > want_out) want_out = 2u * qdim;

    uint32_t want_rank = 64u;
    if (m->loop_adapter) {
        if (m->loop_adapter->entry_rank > want_rank) want_rank = m->loop_adapter->entry_rank;
        if (m->loop_adapter->mixer_rank > want_rank) want_rank = m->loop_adapter->mixer_rank;
        if (m->loop_adapter->lora_rank  > want_rank) want_rank = m->loop_adapter->lora_rank;
    }

    if (!ext->d_anchor) {
        ext->max_batch = max_batch;
        ext->H = H;
        if (cudaMalloc((void **)&ext->d_anchor,    (size_t)max_batch * H * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_m_prev,    (size_t)max_batch * H * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_s_ref,     (size_t)max_batch * H * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_cat_2h,    (size_t)max_batch * 2u * H * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_ws_scales, (size_t)max_batch * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_delta_h,   (size_t)max_batch * H * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_x_rot,     (size_t)max_batch * H * sizeof(float)) != cudaSuccess) {
            return 0;
        }
    }
    if (qrot_dim > ext->qdim_cap) {
        cudaFree(ext->d_x_rot_qdim); ext->d_x_rot_qdim = NULL;
        cudaFree(ext->d_q_full);     ext->d_q_full     = NULL;
        cudaFree(ext->d_q_gate);     ext->d_q_gate     = NULL;
        if (cudaMalloc((void **)&ext->d_x_rot_qdim, (size_t)max_batch * qrot_dim * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_q_full,     (size_t)max_batch * 2u * qrot_dim * sizeof(float)) != cudaSuccess ||
            cudaMalloc((void **)&ext->d_q_gate,     (size_t)max_batch * qrot_dim * sizeof(float)) != cudaSuccess) {
            return 0;
        }
        ext->qdim_cap = qrot_dim;
    }
    if (F > ext->ffn_cap) {
        cudaFree(ext->d_x_rot_ffn); ext->d_x_rot_ffn = NULL;
        if (cudaMalloc((void **)&ext->d_x_rot_ffn, (size_t)max_batch * F * sizeof(float)) != cudaSuccess) return 0;
        ext->ffn_cap = F;
    }
    if (want_rank > ext->max_rank) {
        cudaFree(ext->d_tmp_r);
        ext->d_tmp_r = NULL;
        if (cudaMalloc((void **)&ext->d_tmp_r, (size_t)max_batch * want_rank * sizeof(float)) != cudaSuccess) return 0;
        ext->max_rank = want_rank;
    }
    if (want_out > ext->lora_out_cap) {
        cudaFree(ext->d_lora_out);
        ext->d_lora_out = NULL;
        if (cudaMalloc((void **)&ext->d_lora_out, (size_t)max_batch * want_out * sizeof(float)) != cudaSuccess) return 0;
        ext->lora_out_cap = want_out;
    }
    return 1;
}

static inline int cuda_looped_needs_ext(const kont_model_t *m) {
    return (m && (m->loop_adapter != NULL || m->has_attn_q_gate != 0u ||
                  m->hadamard_gdn_v_grouped != 0u ||
                  (m->hadamard_block > 0u &&
                   (m->hadamard_signs != NULL || m->hadamard_signs_qdim != NULL ||
                    m->hadamard_signs_ffn != NULL)))) ? 1 : 0;
}

static int cuda_looped_sync_state(kont_cuda_ctx_t *cc, const kont_model_t *m) {
    const struct kont_looped_adapter *ad = m->loop_adapter;
    const int need_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL);
    const int need_fwht_q = (m->hadamard_block > 0u && m->hadamard_signs_qdim != NULL);
    const int need_fwht_f = (m->hadamard_block > 0u && m->hadamard_signs_ffn != NULL);
    if (!cuda_looped_needs_ext(m)) return 1;

    kont_cuda_looped_ext_t *ext = (kont_cuda_looped_ext_t *)cc->looped_ext;
    if (!ext) {
        ext = (kont_cuda_looped_ext_t *)calloc(1u, sizeof(*ext));
        if (!ext) return 0;
        cc->looped_ext = ext;
    }
    if (!cuda_looped_ensure_scratch(ext, m, cc->max_batch)) return 0;

    if (need_fwht && (ext->synced_hadamard_block != m->hadamard_block ||
                      ext->synced_hadamard_signs != m->hadamard_signs || !ext->d_hadamard_signs)) {
        if (!cu_lp_sync_f32(m->hadamard_signs, m->hidden_dim, &ext->d_hadamard_signs)) return 0;
        ext->synced_hadamard_block = m->hadamard_block;
        ext->synced_hadamard_signs = m->hadamard_signs;
    }
    if (need_fwht_q && (ext->synced_hadamard_signs_qdim != m->hadamard_signs_qdim || !ext->d_hadamard_signs_qdim)) {
        const uint32_t qdim = kont_model_q_dim(m);
        const uint32_t D_v  = m->ssm_n_heads * m->ssm_head_v_dim;
        const uint32_t qn   = (qdim > D_v) ? qdim : D_v;
        if (qn > 0u && !cu_lp_sync_f32(m->hadamard_signs_qdim, qn, &ext->d_hadamard_signs_qdim)) return 0;
        ext->synced_hadamard_signs_qdim = m->hadamard_signs_qdim;
    }
    if (need_fwht_f && (ext->synced_hadamard_signs_ffn != m->hadamard_signs_ffn || !ext->d_hadamard_signs_ffn)) {
        if (m->ffn_dim > 0u && !cu_lp_sync_f32(m->hadamard_signs_ffn, m->ffn_dim, &ext->d_hadamard_signs_ffn)) return 0;
        ext->synced_hadamard_signs_ffn = m->hadamard_signs_ffn;
    }

    if (!ad) return 1;
    const uint64_t cur_epoch = __atomic_load_n((const uint64_t *)&ad->fold_epoch, __ATOMIC_ACQUIRE);
    const uint32_t H = m->hidden_dim;
    const uint32_t n_extra = (ad->max_passes > 1u) ? (ad->max_passes - 1u) : 1u;

    if (ext->synced_adapter != ad) {
        cuda_looped_free_adapter_weights(ext);
        ext->ws_rank          = ad->ws.entry_rank;
        ext->n_core           = ad->n_core;
        ext->coda_lora_layers = ad->coda_lora_layers;
        ext->d_ws_norm_s      = cu_lp_upload_f32(ad->ws.norm_s, H);
        ext->d_ws_norm_a      = cu_lp_upload_f32(ad->ws.norm_a, H);
        if (!ext->d_ws_norm_s || !ext->d_ws_norm_a) return 0;
        if (ad->ws.entry_rank > 0u && ad->ws.entry_a && ad->ws.entry_b) {
            ext->d_ws_entry_a = cu_lp_upload_f32(ad->ws.entry_a, (size_t)ad->ws.entry_rank * 2u * H);
            ext->d_ws_entry_b = cu_lp_upload_f32(ad->ws.entry_b, (size_t)H * ad->ws.entry_rank);
            if (!ext->d_ws_entry_a || !ext->d_ws_entry_b) return 0;
        }
        for (uint32_t p = 0u; p < n_extra && p < KONT_LOOP_MAX_PASSES; ++p) {
            if (ad->ws.gs_eff[p] && !cu_lp_sync_f32(ad->ws.gs_eff[p], H, &ext->d_ws_gs_eff[p])) return 0;
            if (ad->ws.gm_eff[p] && !cu_lp_sync_f32(ad->ws.gm_eff[p], H, &ext->d_ws_gm_eff[p])) return 0;
        }
        ext->mixers    = (kont_cuda_cross_mixer_t *)calloc(ad->n_core, sizeof(*ext->mixers));
        ext->core_lora = (kont_cuda_layer_lora_t *)calloc(ad->n_core, sizeof(*ext->core_lora));
        ext->coda_lora = ad->coda_lora_layers
            ? (kont_cuda_layer_lora_t *)calloc(ad->coda_lora_layers, sizeof(*ext->coda_lora)) : NULL;
        if (!ext->mixers || !ext->core_lora || (ad->coda_lora_layers && !ext->coda_lora)) return 0;

        for (uint32_t j = 0u; j < ad->n_core; ++j) {
            const kont_cross_pass_mixer_t *smx = &ad->mixers[j];
            kont_cuda_cross_mixer_t       *dmx = &ext->mixers[j];
            dmx->mixer_rank = smx->mixer_rank;
            dmx->d_norm     = cu_lp_upload_f32(smx->norm, H);
            if (!dmx->d_norm) return 0;
            if (smx->mixer_rank > 0u && smx->mix_a && smx->mix_b) {
                dmx->d_mix_a = cu_lp_upload_f32(smx->mix_a, (size_t)smx->mixer_rank * H);
                dmx->d_mix_b = cu_lp_upload_f32(smx->mix_b, (size_t)H * smx->mixer_rank);
                if (!dmx->d_mix_a || !dmx->d_mix_b) return 0;
            }
            for (uint32_t p = 0u; p < n_extra && p < KONT_LOOP_MAX_PASSES; ++p) {
                if (smx->one_plus_dk[p] && !cu_lp_sync_f32(smx->one_plus_dk[p], H, &dmx->d_one_plus_dk[p])) return 0;
                if (smx->g_eff[p]       && !cu_lp_sync_f32(smx->g_eff[p],       H, &dmx->d_g_eff[p])) return 0;
            }
            if (!cu_lp_upload_layer_lora(&ad->core_lora[j], n_extra, &ext->core_lora[j])) return 0;
        }
        for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) {
            if (!cu_lp_upload_layer_lora(&ad->coda_lora[k], 1u, &ext->coda_lora[k])) return 0;
        }
        ext->synced_adapter = ad;
        ext->synced_epoch   = cur_epoch;
        return 1;
    }

    if (ext->synced_epoch != cur_epoch) {
        const uint32_t cur_extra = (ad->active_passes > 1u) ? (ad->active_passes - 1u) : 1u;
        for (uint32_t p = 0u; p < cur_extra && p < KONT_LOOP_MAX_PASSES; ++p) {
            if (ad->ws.gs_eff[p] && !cu_lp_sync_f32(ad->ws.gs_eff[p], H, &ext->d_ws_gs_eff[p])) return 0;
            if (ad->ws.gm_eff[p] && !cu_lp_sync_f32(ad->ws.gm_eff[p], H, &ext->d_ws_gm_eff[p])) return 0;
        }
        for (uint32_t j = 0u; j < ad->n_core; ++j) {
            const kont_cross_pass_mixer_t *smx = &ad->mixers[j];
            kont_cuda_cross_mixer_t       *dmx = &ext->mixers[j];
            for (uint32_t p = 0u; p < cur_extra && p < KONT_LOOP_MAX_PASSES; ++p) {
                if (smx->one_plus_dk[p] && !cu_lp_sync_f32(smx->one_plus_dk[p], H, &dmx->d_one_plus_dk[p])) return 0;
                if (smx->g_eff[p]       && !cu_lp_sync_f32(smx->g_eff[p],       H, &dmx->d_g_eff[p])) return 0;
            }
            if (!cu_lp_sync_layer_lora(&ad->core_lora[j], cur_extra, &ext->core_lora[j])) return 0;
        }
        for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) {
            if (!cu_lp_sync_layer_lora(&ad->coda_lora[k], 1u, &ext->coda_lora[k])) return 0;
        }
        ext->synced_epoch = cur_epoch;
    }
    return 1;
}

static void cuda_looped_encode_workspace_entry(kont_cuda_ctx_t *cc, kont_cuda_looped_ext_t *ext,
                                               cudaStream_t stream, uint32_t p_idx,
                                               uint32_t B, uint32_t H) {
    const uint32_t has_delta = (ext->ws_rank > 0u && ext->d_ws_entry_a && ext->d_ws_entry_b) ? 1u : 0u;
    cu_launch_looped_ws_prep_0ulp(stream, ext->d_anchor, ext->d_m_prev,
                                  ext->d_ws_norm_s, ext->d_ws_norm_a,
                                  ext->d_cat_2h, ext->d_ws_scales, B, H);
    if (has_delta) {
        cu_launch_matvec(stream, ext->d_cat_2h, (const uint8_t *)ext->d_ws_entry_a,
                         ext->d_tmp_r, B, ext->ws_rank, 2u * H, (uint32_t)KONT_DTYPE_F32, 0ULL);
        cu_launch_matvec(stream, ext->d_tmp_r, (const uint8_t *)ext->d_ws_entry_b,
                         ext->d_delta_h, B, H, ext->ws_rank, (uint32_t)KONT_DTYPE_F32, 0ULL);
    }
    cu_launch_looped_ws_combine_0ulp(stream, ext->d_anchor, ext->d_cat_2h, ext->d_ws_scales,
                                     ext->d_delta_h, ext->d_ws_gs_eff[p_idx], ext->d_ws_gm_eff[p_idx],
                                     cc->d_X, B, H, has_delta);
}

static void cuda_looped_encode_cross_mixer(kont_cuda_ctx_t *cc, kont_cuda_looped_ext_t *ext,
                                           cudaStream_t stream, uint32_t core_j, uint32_t p_idx,
                                           uint32_t B, uint32_t H) {
    if (core_j >= ext->n_core) return;
    kont_cuda_cross_mixer_t *mx = &ext->mixers[core_j];
    const uint32_t has_delta = (mx->mixer_rank > 0u && mx->d_mix_a && mx->d_mix_b) ? 1u : 0u;
    if (has_delta) {
        cu_launch_rmsnorm_0ulp(stream, ext->d_m_prev, mx->d_norm, ext->d_cat_2h, B, H, 1e-5f);
        cu_launch_matvec(stream, ext->d_cat_2h, (const uint8_t *)mx->d_mix_a,
                         ext->d_tmp_r, B, mx->mixer_rank, H, (uint32_t)KONT_DTYPE_F32, 0ULL);
        cu_launch_matvec(stream, ext->d_tmp_r, (const uint8_t *)mx->d_mix_b,
                         ext->d_delta_h, B, H, mx->mixer_rank, (uint32_t)KONT_DTYPE_F32, 0ULL);
    }
    cu_launch_looped_mixer_combine_0ulp(stream, cc->d_X, ext->d_delta_h,
                                        mx->d_one_plus_dk[p_idx], mx->d_g_eff[p_idx],
                                        B, H, has_delta);
}

static void cuda_looped_encode_lora_add(kont_cuda_looped_ext_t *ext, cudaStream_t stream,
                                        const kont_cuda_lora_pair_t *lp, int32_t p_idx,
                                        const float *d_in, float *d_out, uint32_t B) {
    if (!ext || !lp || !lp->present || lp->rank == 0u || !lp->d_lora_a_bf16 || !lp->d_lora_b_bf16) return;
    const uint32_t slot = (p_idx >= 0) ? (uint32_t)p_idx : 0u;
    if (slot >= KONT_LOOP_MAX_PASSES || !lp->d_gate_scale[slot]) return;
    cu_launch_matvec(stream, d_in, (const uint8_t *)lp->d_lora_a_bf16,
                     ext->d_tmp_r, B, lp->rank, lp->in_dim, (uint32_t)KONT_DTYPE_BF16, 0ULL);
    cu_launch_scale_rows_0ulp(stream, ext->d_tmp_r, lp->d_gate_scale[slot], B, lp->rank);
    cu_launch_matvec(stream, ext->d_tmp_r, (const uint8_t *)lp->d_lora_b_bf16,
                     ext->d_lora_out, B, lp->out_dim, lp->rank, (uint32_t)KONT_DTYPE_BF16, 0ULL);
    cu_launch_residual_add_0ulp(stream, d_out, ext->d_lora_out, B * lp->out_dim);
}

#endif /* KONT_CUDA_LOOPED_VM_CUH */
