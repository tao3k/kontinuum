/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Live Metal 3 Adaptive Convergence-Skip, Zero-Spill Paired-AMX &
 * Autonomous Single-CB VPT Mega-Wave Engine (`ADR-0112`, `policy_bits == 0`):
 *
 * ZERO handwritten Metal shaders; ZERO Objective-C syntax; ZERO Scheme callbacks;
 * ZERO env-var reads; ZERO hardcoded model names or layer counts.
 */
#include "kont_emmu_ctx_governed_wave_bridge.h"
#include "kont_emmu_vpt_megawave_bridge.h"
#include "kont_simd_emmu_superwave_unify.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"
#include "kont_idwr_head.h"

#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    void     *buf_x;
    void     *buf_y;
    void     *buf_ids;
    void     *buf_wts;
    void     *buf_mid;
    float    *ptr_x;
    float    *ptr_y;
    uint32_t *ptr_ids;
    float    *ptr_wts;
} kont_czw_ring_bank_t;

typedef struct {
    uint32_t n_layers;
    uint32_t n_experts;
    uint32_t hidden_dim;
    uint32_t sparse_ffn_dim;
    uint32_t shared_ffn_dim;
    uint32_t max_batch;
    uint32_t top_k;
    uint32_t n_banks;
    uint32_t q2_active;
    uint32_t q2_n_hot;
    uint64_t vpt_epoch;

    size_t   q4k_gu_bytes;
    size_t   q4k_dn_bytes;
    size_t   q4k_exp_bytes;
    size_t   q4k_pool_base;
    size_t   q2_gu_bytes;
    size_t   q2_dn_bytes;
    size_t   q2_exp_bytes;

    void                        *mtl_dev;
    void                        *mtl_queue;
    kont_emmu_gpu_vpt_t         *vpt;
    kont_metal_vpt_moe_ctx_t    *moe_ctx;

    void                        *s0_buf;
    uint8_t                     *s0_ptr;
    uint64_t                     s0_va;
    uint64_t                     s0_bytes;
    void                        *s1_buf;
    uint8_t                     *s1_ptr;
    uint64_t                     s1_va;
    uint64_t                     s1_bytes;

    kont_metal_full_ffn_layer_desc_t layer_descs[KONT_TPR_MAX_LAYERS];
    kont_czw_ring_bank_t         banks[KONT_MEGAWAVE_RING_MAX_BANKS];

    uint32_t hot_masks[KONT_TPR_MAX_LAYERS * 16u];
    uint32_t gather_idx[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t scatter_map[KONT_VPT_MEGA_MAX_LOGICAL];
    uint64_t unique_hashes[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t unique_spine_bits[KONT_VPT_MEGA_SPINE_WORDS];
    float    unique_surprisal[KONT_VPT_MEGA_MAX_LOGICAL];
} kont_czw_engine_t;

static double kont_czw_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec * 1e-6;
}

static kont_residency_cmd_t kont_czw_vpt_cmd(uint32_t open_n, uint32_t sid) {
    kont_residency_cmd_t c;
    uint32_t cap = (open_n == 0u) ? 1u
                 : (open_n > KONT_RESIDENCY_MAX_OPEN_STRATA) ? KONT_RESIDENCY_MAX_OPEN_STRATA
                 : open_n;
    c.contract_version = KONT_RESIDENCY_CONTRACT_VER;
    c.plane_origin = KONT_PLANE_2_SCHEME_POLICY;
    c.open_strata_count = cap;
    c.target_stratum_id = (sid < cap) ? sid : (cap - 1u);
    c.zero_hotpath_callback = 1u;
    c.lookahead_depth = 1u;
    c.cooldown_epochs = 0u;
    return c;
}

static size_t kont_czw_align64(size_t x) {
    return (x + 63u) & ~(size_t)63u;
}

static void kont_czw_fill_q4k_mat(uint8_t *dst, uint32_t rows, uint32_t cols, uint32_t seed) {
    uint32_t nsb = cols >> 8u;
    uint32_t s = seed * 2654435761u + 1013904223u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t sb = 0u; sb < nsb; ++sb) {
            uint8_t *p = dst + ((size_t)r * (size_t)nsb + (size_t)sb) * 144u;
            p[0] = 0x00u; p[1] = 0x1Cu;
            p[2] = 0x00u; p[3] = 0x24u;
            p[4] = 4u; p[5] = 4u; p[6] = 4u; p[7] = 4u;
            p[8] = 8u; p[9] = 8u; p[10] = 8u; p[11] = 8u;
            p[12] = 0x84u; p[13] = 0x84u; p[14] = 0x84u; p[15] = 0x84u;
            for (uint32_t k = 0u; k < 128u; ++k) {
                s = s * 1664525u + 1013904223u;
                uint8_t lo = (uint8_t)(4u + ((s >> 24) & 7u));
                uint8_t hi = (uint8_t)(4u + ((s >> 20) & 7u));
                p[16u + k] = (uint8_t)(lo | (hi << 4));
            }
        }
    }
}

static void kont_czw_fill_q4_0_mat(uint8_t *dst, uint32_t rows, uint32_t cols, uint32_t seed) {
    uint32_t nb = cols >> 5u;
    uint32_t s = seed * 2654435761u + 1013904223u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            uint8_t *blk = dst + ((size_t)r * (size_t)nb + (size_t)b) * 18u;
            blk[0] = 0x00u; blk[1] = 0x24u;
            s = s * 1664525u + 1013904223u;
            uint8_t pat = (uint8_t)((((s >> 24) & 3u) + 6u) | (((((s >> 20) & 3u) + 7u)) << 4));
            memset(blk + 2u, pat, 16u);
        }
    }
}

static int kont_czw_publish_full_q4k(kont_czw_engine_t *eng) {
    kont_residency_cmd_t cr = kont_czw_vpt_cmd(4u, 0u);
    uint64_t safe_ep = eng->vpt_epoch;
    for (uint32_t l = 0u; l < eng->n_layers; ++l) {
        for (uint32_t e = 0u; e < eng->n_experts; ++e) {
            uint32_t pe = (e + l * 7u) % eng->n_experts;
            size_t eo = eng->q4k_pool_base + (size_t)pe * eng->q4k_exp_bytes;
            kont_gpu_expert_pte_t pte;
            memset(&pte, 0, sizeof(pte));
            pte.gate_gpu_va     = eng->s0_va + (uint64_t)eo;
            pte.up_gpu_va       = eng->s0_va + (uint64_t)(eo + eng->q4k_gu_bytes);
            pte.down_gpu_va     = eng->s0_va + (uint64_t)(eo + 2u * eng->q4k_gu_bytes);
            pte.gate_bytes      = (uint32_t)eng->q4k_gu_bytes;
            pte.up_bytes        = (uint32_t)eng->q4k_gu_bytes;
            pte.down_bytes      = (uint32_t)eng->q4k_dn_bytes;
            pte.stratum_id      = 0u;
            pte.up_stratum_id   = 0u;
            pte.down_stratum_id = 0u;
            pte.dtype_flags     = KONT_GPU_VPT_PTE_VALID_BIT |
                                  KONT_GPU_VPT_PER_TENSOR_STRATA_BIT |
                                  KONT_GPU_VPT_PACK_DTYPES(KONT_GPU_VPT_DTYPE_Q4_K,
                                                           KONT_GPU_VPT_DTYPE_Q4_K,
                                                           KONT_GPU_VPT_DTYPE_Q4_K);
            pte.generation      = (uint32_t)(safe_ep + 1ULL);
            if (kont_emmu_gpu_vpt_stage_pte(eng->vpt, &cr, l, e, &pte, safe_ep) != 0) return 0;
        }
    }
    uint32_t ab = 0u;
    if (kont_emmu_gpu_vpt_publish_bank(eng->vpt, &cr, safe_ep, &ab) != 0) return 0;
    eng->q2_active = 0u;
    eng->q2_n_hot  = eng->n_experts;
    return 1;
}

uint32_t kont_substrate_czw_caps(void) {
    uint32_t c = KONT_CZW_CAP_ADAPTIVE_CROSSOVER | KONT_CZW_CAP_CTX_CEIL_STAGE0;
#if defined(__APPLE__)
    c |= KONT_CZW_CAP_SINGLE_CB_MIGRATION |
         KONT_CZW_CAP_PAR_ZEROSPILL_AMX |
         KONT_CZW_CAP_CONV_SKIP_COMPACT;
#endif
    return c;
}

uint32_t kont_substrate_czw_hidden_dim(void *handle) {
    return handle ? ((const kont_czw_engine_t *)handle)->hidden_dim : 0u;
}

void *kont_substrate_czw_open(uint32_t n_layers,
                              uint32_t n_experts,
                              uint32_t hidden_dim,
                              uint32_t sparse_ffn_dim,
                              uint32_t shared_ffn_dim,
                              uint32_t max_batch,
                              uint32_t top_k,
                              uint32_t n_banks,
                              uint32_t ram_budget_mib,
                              uint32_t min_headroom_mib)
{
    if (n_layers == 0u || n_layers > KONT_TPR_MAX_LAYERS) return NULL;
    if (n_experts == 0u || n_experts > KONT_TPR_MAX_EXPERTS) return NULL;
    if (hidden_dim < 256u || (hidden_dim & 255u) != 0u) return NULL;
    if (sparse_ffn_dim < 256u || (sparse_ffn_dim & 255u) != 0u) return NULL;
    if (shared_ffn_dim > 0u && (shared_ffn_dim & 31u) != 0u) return NULL;
    if (max_batch == 0u || max_batch > KONT_VPT_MEGA_MAX_LOGICAL) return NULL;
    if (top_k == 0u || top_k > KONT_VPT_MEGA_MAX_TOPK || top_k > n_experts) return NULL;
    if (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS || n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) return NULL;
    if (ram_budget_mib == 0u || min_headroom_mib == 0u) return NULL;

    kont_czw_engine_t *eng = (kont_czw_engine_t *)calloc(1u, sizeof(kont_czw_engine_t));
    if (!eng) return NULL;
    eng->n_layers = n_layers; eng->n_experts = n_experts;
    eng->hidden_dim = hidden_dim; eng->sparse_ffn_dim = sparse_ffn_dim;
    eng->shared_ffn_dim = shared_ffn_dim; eng->max_batch = max_batch;
    eng->top_k = top_k; eng->n_banks = n_banks; eng->vpt_epoch = 1ULL;

    eng->q4k_gu_bytes  = kont_czw_align64((size_t)sparse_ffn_dim * (size_t)(hidden_dim >> 8u) * 144u);
    eng->q4k_dn_bytes  = kont_czw_align64((size_t)hidden_dim * (size_t)(sparse_ffn_dim >> 8u) * 144u);
    eng->q4k_exp_bytes = eng->q4k_gu_bytes * 2u + eng->q4k_dn_bytes;

    eng->q2_gu_bytes   = (size_t)sparse_ffn_dim * (size_t)(hidden_dim >> 5u) * 10u;
    eng->q2_dn_bytes   = (size_t)hidden_dim * (size_t)(sparse_ffn_dim >> 5u) * 10u;
    eng->q2_exp_bytes  = eng->q2_gu_bytes * 2u + eng->q2_dn_bytes;

    const size_t norm_b  = kont_czw_align64((size_t)hidden_dim * sizeof(float));
    const size_t rtr_b   = kont_czw_align64((size_t)n_experts * (size_t)hidden_dim * sizeof(float));
    const size_t sh_gu_b = (shared_ffn_dim > 0u)
        ? kont_czw_align64((size_t)shared_ffn_dim * (size_t)(hidden_dim >> 5u) * 18u) : 0u;
    const size_t sh_dn_b = (shared_ffn_dim > 0u)
        ? kont_czw_align64((size_t)hidden_dim * (size_t)(shared_ffn_dim >> 5u) * 18u) : 0u;

    eng->q4k_pool_base = (size_t)n_layers * (norm_b + rtr_b + norm_b);
    const size_t sh_base = eng->q4k_pool_base + (size_t)n_experts * eng->q4k_exp_bytes;
    const size_t raw_s0  = sh_base + (sh_gu_b * 2u + sh_dn_b) + 4096u;
    const size_t raw_s1  = (size_t)n_layers * (size_t)n_experts * eng->q2_exp_bytes + 4096u;

    const size_t act_b = (size_t)max_batch * (size_t)hidden_dim * sizeof(float);
    const size_t ids_b = (size_t)n_layers * (size_t)max_batch * (size_t)top_k * sizeof(uint32_t);
    const size_t wts_b = (size_t)n_layers * (size_t)max_batch * (size_t)top_k * sizeof(float);
    const size_t mid_b = (size_t)max_batch * (size_t)top_k * (size_t)sparse_ffn_dim * sizeof(uint16_t);
    const uint64_t total_est =
        (uint64_t)(raw_s0 + raw_s1) + (uint64_t)n_banks * (uint64_t)(2u * act_b + ids_b + wts_b + mid_b);

    if (total_est > (uint64_t)ram_budget_mib * 1048576ULL ||
        !kont_substrate_tdp_live_ram_admit(total_est, (uint64_t)min_headroom_mib * 1048576ULL)) {
        free(eng);
        return NULL;
    }

    eng->mtl_dev   = kont_metal_default_device();
    eng->mtl_queue = kont_metal_new_command_queue(eng->mtl_dev);
    if (!eng->mtl_dev || !eng->mtl_queue) { kont_substrate_czw_close(eng); return NULL; }

    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps > 0) ? (size_t)ps : 16384u;
    size_t a_s0 = ((raw_s0 + page_sz - 1u) / page_sz) * page_sz;
    size_t a_s1 = ((raw_s1 + page_sz - 1u) / page_sz) * page_sz;

    void *p0 = NULL, *p1 = NULL;
    eng->s0_buf = kont_metal_new_shared_buffer(eng->mtl_dev, a_s0, &p0);
    eng->s1_buf = kont_metal_new_shared_buffer(eng->mtl_dev, a_s1, &p1);
    if (!eng->s0_buf || !p0 || !eng->s1_buf || !p1) { kont_substrate_czw_close(eng); return NULL; }
    eng->s0_ptr = (uint8_t *)p0; eng->s0_va = kont_metal_nocopy_gpu_addr(eng->s0_buf); eng->s0_bytes = (uint64_t)a_s0;
    eng->s1_ptr = (uint8_t *)p1; eng->s1_va = kont_metal_nocopy_gpu_addr(eng->s1_buf); eng->s1_bytes = (uint64_t)a_s1;
    memset(eng->s0_ptr, 0, a_s0);
    memset(eng->s1_ptr, 0, a_s1);

    if (shared_ffn_dim > 0u) {
        kont_czw_fill_q4_0_mat(eng->s0_ptr + sh_base, shared_ffn_dim, hidden_dim, 11u);
        kont_czw_fill_q4_0_mat(eng->s0_ptr + sh_base + sh_gu_b, shared_ffn_dim, hidden_dim, 29u);
        kont_czw_fill_q4_0_mat(eng->s0_ptr + sh_base + 2u * sh_gu_b, hidden_dim, shared_ffn_dim, 47u);
    }

    size_t off = 0u;
    uint32_t hot_k = (n_experts < 12u) ? n_experts : 12u;
    for (uint32_t l = 0u; l < n_layers; ++l) {
        float *nw = (float *)(eng->s0_ptr + off);
        for (uint32_t j = 0u; j < hidden_dim; ++j) nw[j] = 1.0f;
        uint64_t norm_va = eng->s0_va + (uint64_t)off;
        off += norm_b;

        float *rw = (float *)(eng->s0_ptr + off);
        for (uint32_t e = 0u; e < n_experts; ++e) {
            float *row = rw + (size_t)e * (size_t)hidden_dim;
            uint32_t c = (e < hot_k) ? e : (e % hot_k);
            float bias = (e < hot_k) ? (0.45f - 0.02f * (float)e) : 0.08f;
            float pert = (e < hot_k) ? 0.0f : 0.04f;
            for (uint32_t j = 0u; j < hidden_dim; ++j) {
                uint32_t grp = (j + l * 7u) % hot_k;
                float base_v = (grp == c) ? bias : 0.01f;
                float jitter = pert * (((((e * 31u + j * 17u + l * 13u) & 7u) < 4u) ? 1.0f : -1.0f));
                row[j] = base_v + jitter;
            }
        }
        uint64_t rtr_va = eng->s0_va + (uint64_t)off;
        off += rtr_b;

        float *gw = (float *)(eng->s0_ptr + off);
        for (uint32_t j = 0u; j < hidden_dim; ++j) gw[j] = 0.02f;
        uint64_t g_va = eng->s0_va + (uint64_t)off;
        off += norm_b;

        eng->layer_descs[l].norm_gpu_va        = norm_va;
        eng->layer_descs[l].router_gpu_va      = rtr_va;
        eng->layer_descs[l].sh_gate_inp_gpu_va = (shared_ffn_dim > 0u) ? g_va : 0ULL;
        eng->layer_descs[l].sh_gate_gpu_va     = (shared_ffn_dim > 0u) ? (eng->s0_va + (uint64_t)sh_base) : 0ULL;
        eng->layer_descs[l].sh_up_gpu_va       = (shared_ffn_dim > 0u) ? (eng->s0_va + (uint64_t)(sh_base + sh_gu_b)) : 0ULL;
        eng->layer_descs[l].sh_down_gpu_va     = (shared_ffn_dim > 0u) ? (eng->s0_va + (uint64_t)(sh_base + 2u * sh_gu_b)) : 0ULL;
        eng->layer_descs[l].shared_ffn_dim     = shared_ffn_dim;
        eng->layer_descs[l].shared_dtype       = KONT_GPU_VPT_DTYPE_Q4_0;
        eng->layer_descs[l].rms_eps            = 1e-5f;
        eng->layer_descs[l].flags              = 0u;
    }

    for (uint32_t e = 0u; e < n_experts; ++e) {
        size_t eo = eng->q4k_pool_base + (size_t)e * eng->q4k_exp_bytes;
        kont_czw_fill_q4k_mat(eng->s0_ptr + eo, sparse_ffn_dim, hidden_dim, 200u + e * 3u);
        kont_czw_fill_q4k_mat(eng->s0_ptr + eo + eng->q4k_gu_bytes, sparse_ffn_dim, hidden_dim, 201u + e * 3u);
        kont_czw_fill_q4k_mat(eng->s0_ptr + eo + 2u * eng->q4k_gu_bytes, hidden_dim, sparse_ffn_dim, 202u + e * 3u);
    }

    kont_residency_cmd_t c0 = kont_czw_vpt_cmd(4u, 0u);
    kont_residency_cmd_t c1 = kont_czw_vpt_cmd(4u, 1u);
    if (kont_emmu_gpu_vpt_create(&c0, n_layers, n_experts, 4u, 2u, (uint64_t)page_sz, &eng->vpt) != 0 ||
        kont_emmu_gpu_vpt_register_stratum(eng->vpt, &c0, 0u, eng->s0_va, eng->s0_bytes,
                                           eng->s0_ptr, eng->s0_buf, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0 ||
        kont_emmu_gpu_vpt_register_stratum(eng->vpt, &c1, 1u, eng->s1_va, eng->s1_bytes,
                                           eng->s1_ptr, eng->s1_buf, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0 ||
        !kont_czw_publish_full_q4k(eng) ||
        kont_metal_vpt_moe_create(eng->mtl_dev, eng->vpt, 2u, &eng->moe_ctx) != 0) {
        kont_substrate_czw_close(eng);
        return NULL;
    }

    for (uint32_t b = 0u; b < n_banks; ++b) {
        void *px = NULL, *py = NULL, *pi = NULL, *pw = NULL, *pm = NULL;
        eng->banks[b].buf_x   = kont_metal_new_shared_buffer(eng->mtl_dev, act_b, &px);
        eng->banks[b].buf_y   = kont_metal_new_shared_buffer(eng->mtl_dev, act_b, &py);
        eng->banks[b].buf_ids = kont_metal_new_shared_buffer(eng->mtl_dev, ids_b, &pi);
        eng->banks[b].buf_wts = kont_metal_new_shared_buffer(eng->mtl_dev, wts_b, &pw);
        eng->banks[b].buf_mid = kont_metal_new_shared_buffer(eng->mtl_dev, mid_b, &pm);
        if (!eng->banks[b].buf_x || !eng->banks[b].buf_y || !eng->banks[b].buf_ids ||
            !eng->banks[b].buf_wts || !eng->banks[b].buf_mid) {
            kont_substrate_czw_close(eng);
            return NULL;
        }
        eng->banks[b].ptr_x   = (float *)px;
        eng->banks[b].ptr_y   = (float *)py;
        eng->banks[b].ptr_ids = (uint32_t *)pi;
        eng->banks[b].ptr_wts = (float *)pw;
    }
    return eng;
}

void kont_substrate_czw_close(void *handle) {
    if (!handle) return;
    kont_czw_engine_t *eng = (kont_czw_engine_t *)handle;
    for (uint32_t b = 0u; b < KONT_MEGAWAVE_RING_MAX_BANKS; ++b) {
        if (eng->banks[b].buf_mid) kont_metal_release_obj(eng->banks[b].buf_mid);
        if (eng->banks[b].buf_wts) kont_metal_release_obj(eng->banks[b].buf_wts);
        if (eng->banks[b].buf_ids) kont_metal_release_obj(eng->banks[b].buf_ids);
        if (eng->banks[b].buf_y)   kont_metal_release_obj(eng->banks[b].buf_y);
        if (eng->banks[b].buf_x)   kont_metal_release_obj(eng->banks[b].buf_x);
    }
    if (eng->moe_ctx)   kont_metal_vpt_moe_destroy(eng->moe_ctx);
    if (eng->vpt)       kont_emmu_gpu_vpt_destroy(eng->vpt);
    if (eng->s1_buf)    kont_metal_release_obj(eng->s1_buf);
    if (eng->s0_buf)    kont_metal_release_obj(eng->s0_buf);
    if (eng->mtl_queue) kont_metal_release_obj(eng->mtl_queue);
    if (eng->mtl_dev)   kont_metal_release_obj(eng->mtl_dev);
    free(eng);
}

int32_t kont_substrate_czw_migrate_cold_tail_online(void *handle,
                                                    uint32_t n_hot_experts,
                                                    uint32_t min_hot_floor,
                                                    uint32_t audit_exact,
                                                    double *out_f64_2,
                                                    uint64_t *out_u64_3)
{
    if (!handle || !out_f64_2 || !out_u64_3) return -1;
    kont_czw_engine_t *eng = (kont_czw_engine_t *)handle;
    if (audit_exact != 0u) return -2;
    if (n_hot_experts < min_hot_floor || n_hot_experts > eng->n_experts) return -1;

    if (eng->q2_active != 0u) {
        eng->vpt_epoch++;
        if (!kont_czw_publish_full_q4k(eng)) return -3;
    }

    memset(eng->hot_masks, 0, sizeof(eng->hot_masks));
    for (uint32_t l = 0u; l < eng->n_layers; ++l) {
        uint32_t *lm = eng->hot_masks + (size_t)l * 16u;
        for (uint32_t e = 0u; e < n_hot_experts; ++e) {
            lm[e >> 5u] |= (1u << (e & 31u));
        }
    }

    eng->vpt_epoch++;
    kont_residency_cmd_t cr = kont_czw_vpt_cmd(4u, 1u);
    kont_metal_cold_migration_cfg_t mcfg;
    memset(&mcfg, 0, sizeof(mcfg));
    mcfg.layer_start        = 0u;
    mcfg.layer_count        = eng->n_layers;
    mcfg.hidden_dim         = eng->hidden_dim;
    mcfg.ffn_dim            = eng->sparse_ffn_dim;
    mcfg.min_hot_floor      = min_hot_floor;
    mcfg.audit_exact        = 0u;
    mcfg.cold_stratum_id    = 1u;
    mcfg.cold_stratum_bytes = eng->s1_bytes;
    mcfg.hot_mask_override  = eng->hot_masks;
    mcfg.gpu_safe_epoch     = eng->vpt_epoch;

    uint32_t migrated = 0u;
    double gpu_ms = 0.0;
    int rc = kont_metal_vpt_migrate_cold_tail_online(
        eng->moe_ctx, eng->mtl_queue, &cr,
        eng->s0_buf, eng->s0_va, eng->s1_buf,
        &mcfg, &migrated, &gpu_ms);
    if (rc != 0) return -10 + rc;

    eng->q2_active = 1u;
    eng->q2_n_hot  = n_hot_experts;

    uint64_t full_q4k_b = (uint64_t)eng->n_layers * (uint64_t)eng->n_experts * (uint64_t)eng->q4k_exp_bytes;
    uint64_t hot_b      = (uint64_t)eng->n_layers * (uint64_t)n_hot_experts * (uint64_t)eng->q4k_exp_bytes;
    uint64_t cold_b     = (uint64_t)migrated * (uint64_t)eng->q2_exp_bytes;
    uint64_t tiered_b   = hot_b + cold_b;
    double savings_pct  = (full_q4k_b > 0ULL && tiered_b <= full_q4k_b)
                          ? (100.0 * (double)(full_q4k_b - tiered_b) / (double)full_q4k_b) : 0.0;

    out_f64_2[0] = gpu_ms;
    out_f64_2[1] = savings_pct;
    out_u64_3[0] = full_q4k_b;
    out_u64_3[1] = tiered_b;
    out_u64_3[2] = (uint64_t)migrated;
    return 0;
}

int32_t kont_substrate_czw_restore_full_q4k(void *handle) {
    if (!handle) return -1;
    kont_czw_engine_t *eng = (kont_czw_engine_t *)handle;
    eng->vpt_epoch++;
    return kont_czw_publish_full_q4k(eng) ? 0 : -2;
}

uint32_t kont_substrate_czw_is_q2_active(const void *handle) {
    if (!handle) return 0u;
    const kont_czw_engine_t *eng = (const kont_czw_engine_t *)handle;
    return eng->q2_active;
}

uint32_t kont_substrate_czw_expert_count(const void *handle) {
    if (!handle) return 0u;
    const kont_czw_engine_t *eng = (const kont_czw_engine_t *)handle;
    return eng->n_experts;
}

uint32_t kont_substrate_gss_caps(void) {
    return KONT_GSS_CAP_GRADED_K_ROUTING |
           KONT_GSS_CAP_BLK_SPARSE_DN |
           KONT_GSS_CAP_INT_EMA_GOVERNOR |
           KONT_GSS_CAP_CEGAR_MARGIN_ADAPT |
           KONT_GSS_CAP_AUDIT_CLOSURE_13L;
}

int32_t kont_substrate_czw_execute_ring_governed(void *handle,
                                            const float *x_logical,
                                            const uint32_t *tokens,
                                            const uint32_t *req_domains,
                                            const uint64_t *req_policy_seals,
                                            const uint32_t *logical_spine_bits,
                                            uint32_t logical_spine_words,
                                            const float *logical_surprisal,
                                            const uint32_t *cfg_u32_34,
                                            uint64_t base_epoch,
                                            float *y_final_out,
                                            double *out_f64_4,
                                            uint32_t *out_u32_15)
{
    if (!handle || !x_logical || !cfg_u32_34 || !y_final_out || !out_f64_4 || !out_u32_15) return -1;
    kont_czw_engine_t *eng = (kont_czw_engine_t *)handle;

    const uint32_t n_waves            = cfg_u32_34[0];
    const uint32_t n_banks            = cfg_u32_34[1];
    const uint32_t n_reqs             = cfg_u32_34[2];
    const uint32_t seq_len            = cfg_u32_34[3];
    const uint32_t layer_start        = cfg_u32_34[4];
    const uint32_t layer_count        = cfg_u32_34[5];
    const uint32_t shallow_layers     = cfg_u32_34[6];
    const uint32_t mid_end_layer      = cfg_u32_34[7];
    const uint32_t min_survival_bps   = cfg_u32_34[8];
    const uint32_t sink_tokens        = cfg_u32_34[9];
    const uint32_t tail_tokens        = cfg_u32_34[10];
    const uint32_t waves_fused        = (cfg_u32_34[11] > 0u) ? cfg_u32_34[11] : 1u;
    const uint32_t group_cap          = (cfg_u32_34[12] == 256u) ? 256u : 128u;
    const uint32_t bypass_tau_bps     = cfg_u32_34[13];
    const uint32_t tau_fold_bps       = cfg_u32_34[14];
    const uint32_t flags              = cfg_u32_34[15];
    const uint32_t tenant_domain      = cfg_u32_34[16];
    const uint32_t n_hot_experts      = cfg_u32_34[17];
    const uint32_t min_pyramid_b_uniq = cfg_u32_34[18];
    const uint32_t req_conv_tau_bps   = cfg_u32_34[19];
    const uint32_t req_conv_streak    = cfg_u32_34[20];
    const uint32_t l_ctx_tokens       = cfg_u32_34[21];
    const uint32_t req_graded_ceil    = cfg_u32_34[22];
    const uint32_t req_graded_floor   = cfg_u32_34[23];
    const uint32_t req_dn_mass_bps    = cfg_u32_34[24];
    const uint32_t req_dn_min_blocks  = cfg_u32_34[25];
    const uint32_t req_active_sh      = cfg_u32_34[26];
    const uint32_t req_spine_pure     = cfg_u32_34[27];
    const uint32_t req_k_min          = (cfg_u32_34[28] > 0u) ? cfg_u32_34[28] : eng->top_k;
    const uint32_t wave_surprisal_bps = cfg_u32_34[29];
    const uint32_t zp_ctx_tokens      = (cfg_u32_34[30] > 0u) ? cfg_u32_34[30] : 32768u;
    const uint32_t hc_ctx_tokens      = (cfg_u32_34[31] > zp_ctx_tokens) ? cfg_u32_34[31] : (zp_ctx_tokens + 98304u);
    const uint32_t min_rmass_bps      = (cfg_u32_34[32] >= 5000u && cfg_u32_34[32] <= 10000u) ? cfg_u32_34[32] : 10000u;
    const uint32_t min_dmass_bps      = (cfg_u32_34[33] >= 5000u && cfg_u32_34[33] <= 10000u) ? cfg_u32_34[33] : 5000u;

    const int      enable_merkle   = (flags & KONT_CZW_FLAG_MERKLE) ? 1 : 0;
    const uint32_t enable_serp     = (flags & KONT_CZW_FLAG_SERPENTINE) ? 1u : 0u;
    const uint32_t enable_shuf     = (flags & KONT_CZW_FLAG_WS_SHUF) ? 1u : 0u;
    const uint32_t audit_exact     = (flags & KONT_CZW_FLAG_AUDIT_EXACT) ? 1u : 0u;
    const int      do_exfold_upd   = (flags & KONT_CZW_FLAG_ONLINE_EXFOLD) ? 1 : 0;
    const uint32_t enable_adaptive = (flags & KONT_CZW_FLAG_ADAPTIVE_CROSSOVER) ? 1u : 0u;

    if (n_banks > eng->n_banks) return -1;
    if (layer_count == 0u || layer_start >= eng->n_layers || layer_count > (eng->n_layers - layer_start)) return -1;
    uint64_t bl64 = (uint64_t)n_reqs * (uint64_t)seq_len;
    if (bl64 == 0ULL || bl64 > (uint64_t)eng->max_batch) return -1;
    const uint32_t b_logical = (uint32_t)bl64;

    uint32_t pct = 0u;
    uint32_t plvl = kont_substrate_live_os_pressure_level(&pct);
    uint32_t avail_mib = (uint32_t)(kont_substrate_live_avail_ram_bytes() >> 20u);

    /* Step 1: 0-ULP Exact Radix Merkle Compaction + Monotone Spine-Join */
    uint32_t b_unique = b_logical, saved = 0u;
    if (enable_merkle) {
        if (!tokens || !req_domains || !req_policy_seals) return -2;
        if (!kont_vpt_megawave_merkle_compact(tokens, req_domains, req_policy_seals,
                                              n_reqs, seq_len,
                                              eng->gather_idx, eng->scatter_map, eng->unique_hashes,
                                              &b_unique, &saved)) {
            return -2;
        }
    } else {
        for (uint32_t i = 0u; i < b_logical; ++i) {
            eng->gather_idx[i] = i;
            eng->scatter_map[i] = i;
        }
    }

    uint32_t u_prot_cnt = 0u;
    if (!kont_vpt_megawave_epistemic_join(eng->scatter_map, b_logical, b_unique,
                                          logical_spine_bits, logical_spine_words,
                                          logical_surprisal,
                                          eng->unique_spine_bits, KONT_VPT_MEGA_SPINE_WORDS,
                                          eng->unique_surprisal, &u_prot_cnt)) {
        return -3;
    }

    /* Step 2: Compositional 16-Lever Context-Governed Plan (ADR-0116) */
    uint32_t uma3[3] = {0u, 0u, 0u};
    (void)kont_substrate_probe_uma_headroom(uma3);
    kont_ctx_ceiling_cfg_t ccfg = {
        zp_ctx_tokens, hc_ctx_tokens, 2500u, 8000u,
        KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB,
        (zp_ctx_tokens > 8192u) ? 8192u : zp_ctx_tokens,
        min_rmass_bps, min_dmass_bps
    };
    kont_ctx_ceiling_obs_t cobs = {
        l_ctx_tokens, wave_surprisal_bps,
        (avail_mib > 0u) ? avail_mib : uma3[0],
        (uma3[1] > 0u) ? uma3[1] : 32768u, plvl, audit_exact
    };
    kont_cgw_wave_plan_t plan_gov;
    memset(&plan_gov, 0, sizeof(plan_gov));
    if (!kont_cgw_plan_governed_wave(
            b_unique, layer_count, eng->hidden_dim, eng->sparse_ffn_dim, eng->top_k,
            (uint64_t)tenant_domain, n_waves, n_banks, group_cap, flags,
            req_conv_tau_bps, req_conv_streak, eng->q2_active,
            req_graded_ceil, req_graded_floor, req_dn_mass_bps, req_dn_min_blocks,
            req_active_sh, req_spine_pure, req_k_min, &ccfg, &cobs, &plan_gov)) {
        return -4;
    }
    if (plan_gov.admit_accel_wave == 0u) return -12;
    kont_gss_13lever_plan_t plan13 = plan_gov.graded_plan;
    kont_czw_exec_plan_t plan = plan13.base;

    if (audit_exact != 0u && eng->q2_active != 0u) {
        eng->vpt_epoch++;
        if (!kont_czw_publish_full_q4k(eng)) return -5;
    }

    /* Step 3: Adaptive Merkle-Pyramid Crossover Schedule */
    uint32_t l_toks[KONT_TPR_MAX_LAYERS];
    uint32_t eff_sink = (sink_tokens <= b_unique) ? sink_tokens : 0u;
    uint32_t eff_tail = (eff_sink + tail_tokens + u_prot_cnt <= b_unique) ? tail_tokens : 0u;
    if (eff_sink + eff_tail + u_prot_cnt > b_unique) { eff_sink = 0u; eff_tail = 0u; }
    uint32_t pyramid_active = 0u;
    if (!kont_czw_build_adaptive_schedule(
            b_unique, min_pyramid_b_uniq, enable_adaptive,
            layer_count, shallow_layers, mid_end_layer,
            (min_survival_bps < 2500u) ? 2500u : min_survival_bps,
            eff_sink, eff_tail, u_prot_cnt, audit_exact,
            l_toks, &pyramid_active)) {
        return -6;
    }
    plan.pyramid_active = pyramid_active;

    /* Step 4: Pack unique activations into all ring banks */
    const uint32_t hd = eng->hidden_dim;
    kont_metal_megawave_ring_bank_t rbanks[KONT_MEGAWAVE_RING_MAX_BANKS];
    for (uint32_t b = 0u; b < n_banks; ++b) {
        if (!kont_emmu_superwave_gather_f32(x_logical, eng->gather_idx, b_logical, b_unique,
                                            hd, eng->banks[b].ptr_x)) {
            return -7;
        }
        rbanks[b].buf_x_ping_opaque         = eng->banks[b].buf_x;
        rbanks[b].buf_y_pong_opaque         = eng->banks[b].buf_y;
        rbanks[b].buf_ids_all_layers_opaque = eng->banks[b].buf_ids;
        rbanks[b].buf_wts_all_layers_opaque = eng->banks[b].buf_wts;
        rbanks[b].buf_mid_opaque            = eng->banks[b].buf_mid;
    }

    kont_metal_oopp_pyramid_desc_t oopp;
    memset(&oopp, 0, sizeof(oopp));
    oopp.sink_tokens        = (audit_exact != 0u) ? 0u : eff_sink;
    oopp.local_tail_tokens  = (audit_exact != 0u) ? 0u : eff_tail;
    oopp.spine_pinned_count = u_prot_cnt;
    oopp.tau_fold_bps       = (audit_exact != 0u) ? 0u : tau_fold_bps;
    oopp.max_fold_fanin     = 4u;
    uint32_t copy_w = (b_unique + 31u) >> 5u;
    if (copy_w > 16u) copy_w = 16u;
    for (uint32_t w = 0u; w < copy_w; ++w) oopp.protected_spine_bits[w] = eng->unique_spine_bits[w];
    for (uint32_t l = 0u; l < layer_count; ++l) oopp.layer_tokens[l] = l_toks[l];

    kont_metal_epistemic_bypass_desc_t bypass;
    memset(&bypass, 0, sizeof(bypass));
    bypass.bypass_tau_bps         = (audit_exact != 0u) ? 0u : bypass_tau_bps;
    bypass.k_min_protected        = (eng->top_k >= 2u) ? 2u : 1u;
    bypass.cold_tail_max          = (audit_exact != 0u) ? 0u : 2u;
    bypass.min_hot_tokens         = (audit_exact != 0u) ? 0u : 6u;
    bypass.token_epistemic_scores = eng->unique_surprisal;
    bypass.score_count            = b_unique;

    uint32_t eff_wf = waves_fused;
    if (eff_wf > 1u && (b_unique % eff_wf) != 0u) eff_wf = 1u;
    kont_metal_megawave_dispatch_cfg_t mwcfg;
    memset(&mwcfg, 0, sizeof(mwcfg));
    mwcfg.waves_fused                        = eff_wf;
    mwcfg.base_wave_tokens                   = b_unique / eff_wf;
    mwcfg.group_cap                          = group_cap;
    mwcfg.enable_serpentine_slc              = enable_serp;
    mwcfg.enable_ws_shuf                     = enable_shuf;
    mwcfg.max_workspace_mib                  = 512u;
    mwcfg.min_live_headroom_mib              = 2048u;
    mwcfg.ext_spine_bits                     = eng->unique_spine_bits;
    mwcfg.ext_spine_bit_count                = b_unique;
    mwcfg.ring_banks                         = n_banks;
    mwcfg.enable_decoupled_shared_dag        = plan.use_decoupled_dag;
    mwcfg.enable_parallel_coalesce_zerospill = plan.use_par_zerospill;
    mwcfg.enable_compact_act_pipe            = plan.use_compact_act;
    mwcfg.conv_skip_tau_bps                  = plan.eff_conv_tau_bps;
    mwcfg.conv_max_skip_streak               = plan.eff_conv_max_streak;
    mwcfg.graded_k_ceil_bps                  = plan13.eff_graded_ceil_bps;
    mwcfg.graded_k_floor                     = plan13.eff_graded_floor;
    mwcfg.dn_block_energy_mass_bps           = plan_gov.use_blk_sparse_dn ? plan_gov.eff_dn_mass_bps : 0u;
    mwcfg.dn_min_active_blocks               = plan13.eff_dn_min_blocks;
    mwcfg.enable_active_shared_compaction    = plan_gov.use_active_shared;
    mwcfg.enable_spine_pure_partition        = plan_gov.use_spine_pure;

    uint32_t hint_dtype = (audit_exact != 0u || eng->q2_active == 0u) ? KONT_GPU_VPT_DTYPE_Q4_K : 255u;

    double t0 = kont_czw_now_ms();
    double total_gpu_ms = 0.0;
    int rc = kont_metal_vpt_execute_megawave_ring(
        eng->moe_ctx, eng->mtl_queue, layer_start, layer_count,
        &oopp, &bypass, &mwcfg, n_waves, n_banks, rbanks,
        b_unique, eng->top_k, plan_gov.eff_k_min, plan_gov.eff_router_mass_bps,
        eng->hidden_dim, eng->sparse_ffn_dim, eng->shared_ffn_dim,
        KONT_GPU_VPT_DTYPE_Q4_0, KONT_METAL_VPT_ACT_SILU, 1u,
        0ULL, hint_dtype, hint_dtype, eng->layer_descs + layer_start,
        base_epoch, &total_gpu_ms);
    double wall_ms = kont_czw_now_ms() - t0;
    if (rc != 0) return -20 + rc;
    eng->vpt_epoch = base_epoch + (uint64_t)n_waves;

    uint32_t last_slot = kont_megawave_ring_slot(base_epoch + (uint64_t)(n_waves - 1u), n_banks);
    if (do_exfold_upd && audit_exact == 0u) {
        kont_metal_online_exfold_slc_cfg_t ecfg;
        memset(&ecfg, 0, sizeof(ecfg));
        ecfg.max_slc_pinned     = (n_hot_experts > 0u) ? n_hot_experts : 12u;
        ecfg.expert_bytes       = (uint64_t)eng->q4k_exp_bytes;
        ecfg.slc_budget_bytes   = 18874368ULL;
        ecfg.slc_total_bytes    = 25165824ULL;
        ecfg.min_cos_bps        = 8000u;
        ecfg.decay_bps          = 8500u;
        ecfg.min_ema_promote_q8 = 256u;
        ecfg.refresh_centroid   = 1u;
        double ems = 0.0;
        (void)kont_metal_vpt_online_exfold_slc_update(
            eng->moe_ctx, eng->mtl_queue, layer_start, layer_count,
            eng->hidden_dim, b_unique * eng->top_k, eng->layer_descs + layer_start,
            eng->banks[last_slot].buf_ids, &ecfg, &ems);
    }

    const float *final_uniq = (layer_count & 1u) ? eng->banks[last_slot].ptr_y : eng->banks[last_slot].ptr_x;
    uint32_t b_final = l_toks[layer_count - 1u];
    uint32_t nan_cnt = 0u;
    for (uint32_t i = 0u; i < b_logical; ++i) {
        uint32_t u = eng->scatter_map[i];
        uint32_t src_u = (u < b_final) ? u : (b_final - 1u);
        const float *src_row = final_uniq + (size_t)src_u * (size_t)hd;
        float *dst_row = y_final_out + (size_t)i * (size_t)hd;
        for (uint32_t d = 0u; d < hd; ++d) {
            float v = src_row[d];
            if (!isfinite(v)) nan_cnt++;
            dst_row[d] = v;
        }
    }

    uint32_t prot_byp = 0u, unprot_byp = 0u;
    const float *wts_l0 = eng->banks[last_slot].ptr_wts;
    for (uint32_t u = 0u; u < b_unique; ++u) {
        float wsum = 0.0f;
        for (uint32_t k = 0u; k < eng->top_k; ++k) {
            wsum += wts_l0[(size_t)u * (size_t)eng->top_k + (size_t)k];
        }
        if (wsum < 1e-6f) {
            uint32_t is_p = (eng->unique_spine_bits[u >> 5u] >> (u & 31u)) & 1u;
            if (is_p) prot_byp++; else unprot_byp++;
        }
    }

    double eff_tps = (wall_ms > 1e-6) ? ((double)b_logical * (double)n_waves * 1000.0 / wall_ms) : 0.0;
    out_f64_4[0] = total_gpu_ms;
    out_f64_4[1] = wall_ms;
    out_f64_4[2] = eff_tps;
    out_f64_4[3] = (double)(plan.saved_act_write_bytes * (uint64_t)n_waves) / (1024.0 * 1024.0);

    out_u32_15[0]  = b_logical;
    out_u32_15[1]  = b_unique;
    out_u32_15[2]  = b_final;
    out_u32_15[3]  = prot_byp;
    out_u32_15[4]  = unprot_byp;
    out_u32_15[5]  = nan_cnt;
    out_u32_15[6]  = pyramid_active;
    out_u32_15[7]  = plan.stage0_tier;
    out_u32_15[8]  = plan.eff_conv_tau_bps;
    out_u32_15[9]  = plan13.eff_graded_ceil_bps;
    out_u32_15[10] = plan_gov.eff_dn_mass_bps;
    out_u32_15[11] = plan_gov.use_active_shared;
    out_u32_15[12] = plan_gov.use_spine_pure;
    out_u32_15[13] = plan_gov.eff_router_mass_bps;
    out_u32_15[14] = plan_gov.eff_k_min;
    return 0;
}
