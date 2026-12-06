/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Live Metal 3 VPT Mega-Wave Engine Bridge
 * (`csrc/core/substrate_vpt_megawave_bridge.c`, `ADR-0110`, `policy_bits == 0`):
 *
 * ZERO handwritten Metal shaders; ZERO Objective-C syntax; ZERO Scheme callbacks;
 * ZERO env-var reads; ZERO hardcoded model names or layer counts.
 *
 * Directly wires Gerbil-Scheme `Runtime.emmu +vpt-megawave-live` to the verified
 * Apple Silicon Metal 3 VPT Mega-Wave stack (`REQ-EMMU-62..67`):
 *   - `kont_metal_vpt_dispatch_megawave_slc_async` (7-bucket WS256/WS-Shuf + Serpentine SLC)
 *   - `kont_metal_vpt_online_exfold_slc_update` (0 B offline table GPU W_router self-learning)
 *   - `kont_metal_vpt_await_cb` (non-blocking 2-bank async CB overlap)
 *   - Exact 0-ULP Radix Merkle Compaction (`B_logical <= 4,096 -> B_unique`) +
 *     Monotone Spine-Join + Conservative Max-Surprisal Aggregation (`0` spine drops!).
 */
#include "kont_emmu_vpt_megawave_bridge.h"
#include "kont_simd_emmu_superwave_unify.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"
#include "kont_emmu_megawave_slc_schedule.h"
#include "kont_emmu_online_exfold_slc.h"
#include "kont_idwr_head.h"

#include <stdlib.h>
#include <string.h>
#include <math.h>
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
    void     *inflight_cb;
    uint32_t  last_b_unique;
    uint32_t  last_layer_count;
    uint32_t  scatter_map[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t  gather_idx[KONT_VPT_MEGA_MAX_LOGICAL];
    uint64_t  unique_hashes[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t  unique_spine_bits[KONT_VPT_MEGA_SPINE_WORDS];
    float     unique_surprisal[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t  unique_prot_cnt;
    uint32_t  bypass_tau_bps;
} kont_vpt_mega_bank_t;

typedef struct {
    kont_vpt_mega_ring_fsm_t     fsm;
    void                        *mtl_dev;
    void                        *mtl_queue;
    kont_emmu_gpu_vpt_t         *vpt;
    kont_metal_vpt_moe_ctx_t    *moe_ctx;
    void                        *stratum_buf;
    uint8_t                     *stratum_ptr;
    uint64_t                     stratum_va;
    uint64_t                     stratum_bytes;
    kont_metal_full_ffn_layer_desc_t layer_descs[KONT_VPT_MEGA_MAX_LAYERS];
    kont_vpt_mega_bank_t         banks[KONT_VPT_MEGA_SLOTS];
} kont_vpt_megawave_engine_t;

static kont_residency_cmd_t kont_mega_vpt_cmd(uint32_t open_n, uint32_t sid) {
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

static size_t kont_align64(size_t x) {
    return (x + 63u) & ~(size_t)63u;
}

/* Fill a Q4_0 matrix `[rows x cols]` (`18 B / 32 weights`) with small bounded
 * deterministic FP16 scale (`0x2800` ~ 0.03125) and balanced nibbles so Metal 3
 * AMX activations stay finite and well-conditioned across 16..40 layers. */
static void kont_fill_q4_0_mat(uint8_t *dst, uint32_t rows, uint32_t cols, uint32_t seed) {
    uint32_t nb = (cols >> 5u);
    uint32_t s = seed * 2654435761u + 1013904223u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            uint8_t *blk = dst + ((size_t)r * (size_t)nb + (size_t)b) * 18u;
            /* IEEE-754 FP16 0x2400 = 0.015625 (keeps 16..40L residual outputs finite) */
            blk[0] = 0x00u;
            blk[1] = 0x24u;
            s = s * 1664525u + 1013904223u;
            uint8_t pat = (uint8_t)((((s >> 24) & 3u) + 6u) | (((((s >> 20) & 3u) + 7u)) << 4));
            memset(blk + 2u, pat, 16u);
        }
    }
}

uint32_t kont_substrate_vpt_megawave_caps(void) {
    uint32_t caps = KONT_VPT_MEGA_CAP_MERKLE_4096 | KONT_VPT_MEGA_CAP_SPINE_JOIN;
#if defined(__APPLE__)
    caps |= KONT_VPT_MEGA_CAP_METAL3_LIVE | KONT_VPT_MEGA_CAP_ONLINE_EXFOLD;
#endif
    return caps;
}

void kont_substrate_vpt_megawave_close(void *handle) {
    if (!handle) return;
    kont_vpt_megawave_engine_t *eng = (kont_vpt_megawave_engine_t *)handle;
    for (uint32_t s = 0u; s < KONT_VPT_MEGA_SLOTS; ++s) {
        if (eng->banks[s].inflight_cb) {
            double ms = 0.0;
            (void)kont_metal_vpt_await_cb(eng->banks[s].inflight_cb, &ms);
            eng->banks[s].inflight_cb = NULL;
        }
        if (eng->banks[s].buf_x)   kont_metal_release_obj(eng->banks[s].buf_x);
        if (eng->banks[s].buf_y)   kont_metal_release_obj(eng->banks[s].buf_y);
        if (eng->banks[s].buf_ids) kont_metal_release_obj(eng->banks[s].buf_ids);
        if (eng->banks[s].buf_wts) kont_metal_release_obj(eng->banks[s].buf_wts);
        if (eng->banks[s].buf_mid) kont_metal_release_obj(eng->banks[s].buf_mid);
    }
    if (eng->moe_ctx)     kont_metal_vpt_moe_destroy(eng->moe_ctx);
    if (eng->vpt)         kont_emmu_gpu_vpt_destroy(eng->vpt);
    if (eng->stratum_buf) kont_metal_release_obj(eng->stratum_buf);
    if (eng->mtl_queue)   kont_metal_release_obj(eng->mtl_queue);
    if (eng->mtl_dev)     kont_metal_release_obj(eng->mtl_dev);
    free(eng);
}

uint64_t kont_substrate_vpt_megawave_weight_bytes(void *handle) {
    if (!handle) return 0ULL;
    const kont_vpt_megawave_engine_t *eng = (const kont_vpt_megawave_engine_t *)handle;
    return eng->stratum_bytes;
}

uint32_t kont_substrate_vpt_megawave_hidden_dim(void *handle) {
    if (!handle) return 0u;
    const kont_vpt_megawave_engine_t *eng = (const kont_vpt_megawave_engine_t *)handle;
    return eng->fsm.hidden_dim;
}

uint32_t kont_substrate_vpt_megawave_slot_b_logical(void *handle, uint32_t slot) {
    if (!handle || slot >= KONT_VPT_MEGA_SLOTS) return 0u;
    const kont_vpt_megawave_engine_t *eng = (const kont_vpt_megawave_engine_t *)handle;
    return eng->fsm.slots[slot].b_logical;
}

void *kont_substrate_vpt_megawave_open(uint32_t n_layers,
                                       uint32_t n_experts,
                                       uint32_t hidden_dim,
                                       uint32_t sparse_ffn_dim,
                                       uint32_t shared_ffn_dim,
                                       uint32_t max_batch,
                                       uint32_t top_k,
                                       uint32_t ram_budget_mib,
                                       uint32_t min_headroom_mib) {
    if (ram_budget_mib == 0u || min_headroom_mib == 0u) return NULL;
    kont_vpt_megawave_engine_t *eng =
        (kont_vpt_megawave_engine_t *)calloc(1u, sizeof(kont_vpt_megawave_engine_t));
    if (!eng) return NULL;
    if (!kont_vpt_mega_fsm_init(&eng->fsm, n_layers, n_experts, hidden_dim,
                                sparse_ffn_dim, shared_ffn_dim, max_batch, top_k)) {
        free(eng);
        return NULL;
    }

    /* Compute compact live-RAM-safe stratum layout:
     *   - Per-layer distinct norm_w, router_w (Zipf hot centroids), sh_gate_inp_w
     *   - Shared Q4_0 sparse expert pool (n_experts x {gate,up,down}) + shared expert pool
     * Keeps total Metal UMA footprint strictly <= ram_budget_mib! */
    const size_t q4_gu_bytes = kont_align64((size_t)sparse_ffn_dim * (size_t)(hidden_dim >> 5u) * 18u);
    const size_t q4_dn_bytes = kont_align64((size_t)hidden_dim * (size_t)(sparse_ffn_dim >> 5u) * 18u);
    const size_t exp_bytes   = q4_gu_bytes * 2u + q4_dn_bytes;
    const size_t norm_bytes  = kont_align64((size_t)hidden_dim * sizeof(float));
    const size_t rtr_bytes   = kont_align64((size_t)n_experts * (size_t)hidden_dim * sizeof(float));
    const size_t sh_gu_bytes = (shared_ffn_dim > 0u)
        ? kont_align64((size_t)shared_ffn_dim * (size_t)(hidden_dim >> 5u) * 18u) : 0u;
    const size_t sh_dn_bytes = (shared_ffn_dim > 0u)
        ? kont_align64((size_t)hidden_dim * (size_t)(shared_ffn_dim >> 5u) * 18u) : 0u;

    const size_t per_layer_meta = norm_bytes + rtr_bytes + norm_bytes;
    const size_t total_stratum  = (size_t)n_layers * per_layer_meta
                                + (size_t)n_experts * exp_bytes
                                + (sh_gu_bytes * 2u + sh_dn_bytes)
                                + 4096u;

    const size_t act_b = (size_t)max_batch * (size_t)hidden_dim * sizeof(float);
    const size_t ids_b = (size_t)n_layers * (size_t)max_batch * (size_t)top_k * sizeof(uint32_t);
    const size_t wts_b = (size_t)n_layers * (size_t)max_batch * (size_t)top_k * sizeof(float);
    const size_t mid_b = (size_t)max_batch * (size_t)top_k * (size_t)sparse_ffn_dim * sizeof(uint16_t);
    const uint64_t total_est_bytes =
        (uint64_t)total_stratum + 2ULL * (uint64_t)(2u * act_b + ids_b + wts_b + mid_b);

    if (total_est_bytes > (uint64_t)ram_budget_mib * 1048576ULL) {
        free(eng);
        return NULL;
    }
    if (!kont_substrate_tdp_live_ram_admit(total_est_bytes,
                                           (uint64_t)min_headroom_mib * 1048576ULL)) {
        free(eng);
        return NULL;
    }

    eng->mtl_dev = kont_metal_default_device();
    eng->mtl_queue = kont_metal_new_command_queue(eng->mtl_dev);
    if (!eng->mtl_dev || !eng->mtl_queue) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }

    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps > 0) ? (size_t)ps : 16384u;
    size_t aligned_stratum = ((total_stratum + page_sz - 1u) / page_sz) * page_sz;
    void *sptr = NULL;
    eng->stratum_buf = kont_metal_new_shared_buffer(eng->mtl_dev, aligned_stratum, &sptr);
    if (!eng->stratum_buf || !sptr) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }
    eng->stratum_ptr = (uint8_t *)sptr;
    eng->stratum_va = kont_metal_nocopy_gpu_addr(eng->stratum_buf);
    eng->stratum_bytes = (uint64_t)aligned_stratum;
    memset(eng->stratum_ptr, 0, aligned_stratum);

    /* Populate per-layer RMSNorm, Zipf-clustered W_router (enabling Online GPU
     * ExFold cosine self-learning onto Top-12 SLC hot centroids), and shared weights. */
    size_t off = 0u;
    const size_t sh_base = (size_t)n_layers * per_layer_meta + (size_t)n_experts * exp_bytes;
    if (shared_ffn_dim > 0u) {
        kont_fill_q4_0_mat(eng->stratum_ptr + sh_base, shared_ffn_dim, hidden_dim, 11u);
        kont_fill_q4_0_mat(eng->stratum_ptr + sh_base + sh_gu_bytes, shared_ffn_dim, hidden_dim, 29u);
        kont_fill_q4_0_mat(eng->stratum_ptr + sh_base + 2u * sh_gu_bytes, hidden_dim, shared_ffn_dim, 47u);
    }

    for (uint32_t l = 0u; l < n_layers; ++l) {
        float *nw = (float *)(eng->stratum_ptr + off);
        for (uint32_t j = 0u; j < hidden_dim; ++j) nw[j] = 1.0f;
        uint64_t norm_va = eng->stratum_va + (uint64_t)off;
        off += norm_bytes;

        float *rw = (float *)(eng->stratum_ptr + off);
        uint32_t hot_k = (n_experts < 12u) ? n_experts : 12u;
        for (uint32_t e = 0u; e < n_experts; ++e) {
            float *row = rw + (size_t)e * (size_t)hidden_dim;
            uint32_t c = (e < hot_k) ? e : (e % hot_k);
            /* Hot experts have stronger Zipf bias; cold experts align at cos ~ 0.94 with centroid c */
            float bias = (e < hot_k) ? (0.45f - 0.02f * (float)e) : 0.08f;
            float pert = (e < hot_k) ? 0.0f : 0.04f;
            for (uint32_t j = 0u; j < hidden_dim; ++j) {
                uint32_t grp = (j + l * 7u) % hot_k;
                float base_v = (grp == c) ? bias : 0.01f;
                float jitter = pert * (((((e * 31u + j * 17u + l * 13u) & 7u) < 4u) ? 1.0f : -1.0f));
                row[j] = base_v + jitter;
            }
        }
        uint64_t rtr_va = eng->stratum_va + (uint64_t)off;
        off += rtr_bytes;

        float *gw = (float *)(eng->stratum_ptr + off);
        for (uint32_t j = 0u; j < hidden_dim; ++j) gw[j] = 0.02f;
        uint64_t g_va = eng->stratum_va + (uint64_t)off;
        off += norm_bytes;

        eng->layer_descs[l].norm_gpu_va        = norm_va;
        eng->layer_descs[l].router_gpu_va      = rtr_va;
        eng->layer_descs[l].sh_gate_inp_gpu_va = (shared_ffn_dim > 0u) ? g_va : 0ULL;
        eng->layer_descs[l].sh_gate_gpu_va     = (shared_ffn_dim > 0u) ? (eng->stratum_va + (uint64_t)sh_base) : 0ULL;
        eng->layer_descs[l].sh_up_gpu_va       = (shared_ffn_dim > 0u) ? (eng->stratum_va + (uint64_t)(sh_base + sh_gu_bytes)) : 0ULL;
        eng->layer_descs[l].sh_down_gpu_va     = (shared_ffn_dim > 0u) ? (eng->stratum_va + (uint64_t)(sh_base + 2u * sh_gu_bytes)) : 0ULL;
        eng->layer_descs[l].shared_ffn_dim     = shared_ffn_dim;
        eng->layer_descs[l].shared_dtype       = KONT_GPU_VPT_DTYPE_Q4_0;
        eng->layer_descs[l].rms_eps            = 1e-5f;
        eng->layer_descs[l].flags              = 0u;
    }

    const size_t exp_pool_base = off;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        size_t eo = exp_pool_base + (size_t)e * exp_bytes;
        kont_fill_q4_0_mat(eng->stratum_ptr + eo, sparse_ffn_dim, hidden_dim, 100u + e * 3u);
        kont_fill_q4_0_mat(eng->stratum_ptr + eo + q4_gu_bytes, sparse_ffn_dim, hidden_dim, 101u + e * 3u);
        kont_fill_q4_0_mat(eng->stratum_ptr + eo + 2u * q4_gu_bytes, hidden_dim, sparse_ffn_dim, 102u + e * 3u);
    }

    kont_residency_cmd_t c0 = kont_mega_vpt_cmd(2u, 0u);
    if (kont_emmu_gpu_vpt_create(&c0, n_layers, n_experts, 2u, 2u,
                                 (uint64_t)page_sz, &eng->vpt) != 0) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }
    kont_residency_cmd_t cr = kont_mega_vpt_cmd(2u, 0u);
    if (kont_emmu_gpu_vpt_register_stratum(eng->vpt, &cr, 0u, eng->stratum_va,
                                           (uint64_t)aligned_stratum, eng->stratum_ptr,
                                           eng->stratum_buf, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }
    for (uint32_t l = 0u; l < n_layers; ++l) {
        for (uint32_t e = 0u; e < n_experts; ++e) {
            /* Layer-permuted physical expert mapping inside VPT stratum */
            uint32_t pe = (e + l * 7u) % n_experts;
            size_t eo = exp_pool_base + (size_t)pe * exp_bytes;
            kont_gpu_expert_pte_t pte;
            memset(&pte, 0, sizeof(pte));
            pte.gate_gpu_va = eng->stratum_va + (uint64_t)eo;
            pte.up_gpu_va   = eng->stratum_va + (uint64_t)(eo + q4_gu_bytes);
            pte.down_gpu_va = eng->stratum_va + (uint64_t)(eo + 2u * q4_gu_bytes);
            pte.gate_bytes  = (uint32_t)q4_gu_bytes;
            pte.up_bytes    = (uint32_t)q4_gu_bytes;
            pte.down_bytes  = (uint32_t)q4_dn_bytes;
            pte.stratum_id  = 0u;
            pte.dtype_flags = KONT_GPU_VPT_PTE_VALID_BIT |
                              KONT_GPU_VPT_PACK_DTYPES(KONT_GPU_VPT_DTYPE_Q4_0,
                                                       KONT_GPU_VPT_DTYPE_Q4_0,
                                                       KONT_GPU_VPT_DTYPE_Q4_0);
            pte.generation  = 1u;
            if (kont_emmu_gpu_vpt_stage_pte(eng->vpt, &cr, l, e, &pte, 0ULL) != 0) {
                kont_substrate_vpt_megawave_close(eng);
                return NULL;
            }
        }
    }
    uint32_t active_bank = 0u;
    if (kont_emmu_gpu_vpt_publish_bank(eng->vpt, &cr, 0ULL, &active_bank) != 0) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }
    if (kont_metal_vpt_moe_create(eng->mtl_dev, eng->vpt, 2u, &eng->moe_ctx) != 0) {
        kont_substrate_vpt_megawave_close(eng);
        return NULL;
    }

    for (uint32_t s = 0u; s < KONT_VPT_MEGA_SLOTS; ++s) {
        void *px = NULL, *py = NULL, *pi = NULL, *pw = NULL, *pm = NULL;
        eng->banks[s].buf_x   = kont_metal_new_shared_buffer(eng->mtl_dev, act_b, &px);
        eng->banks[s].buf_y   = kont_metal_new_shared_buffer(eng->mtl_dev, act_b, &py);
        eng->banks[s].buf_ids = kont_metal_new_shared_buffer(eng->mtl_dev, ids_b, &pi);
        eng->banks[s].buf_wts = kont_metal_new_shared_buffer(eng->mtl_dev, wts_b, &pw);
        eng->banks[s].buf_mid = kont_metal_new_shared_buffer(eng->mtl_dev, mid_b, &pm);
        if (!eng->banks[s].buf_x || !eng->banks[s].buf_y || !eng->banks[s].buf_ids ||
            !eng->banks[s].buf_wts || !eng->banks[s].buf_mid) {
            kont_substrate_vpt_megawave_close(eng);
            return NULL;
        }
        eng->banks[s].ptr_x = (float *)px;
        eng->banks[s].ptr_y = (float *)py;
        eng->banks[s].ptr_ids = (uint32_t *)pi;
        eng->banks[s].ptr_wts = (float *)pw;
    }
    return eng;
}

int32_t kont_substrate_vpt_megawave_submit_async(void *handle,
                                                 const float *x_logical,
                                                 const uint32_t *tokens,
                                                 const uint32_t *req_domains,
                                                 const uint64_t *req_policy_seals,
                                                 const uint32_t *logical_spine_bits,
                                                 uint32_t logical_spine_words,
                                                 const float *logical_surprisal,
                                                 const uint32_t *cfg_u32_13,
                                                 uint64_t epoch,
                                                 uint32_t *out_stats_u32_4) {
    if (!handle || !x_logical || !cfg_u32_13 || !out_stats_u32_4) return 0;
    kont_vpt_megawave_engine_t *eng = (kont_vpt_megawave_engine_t *)handle;
    const uint32_t slot           = cfg_u32_13[0];
    const uint32_t n_reqs         = cfg_u32_13[1];
    const uint32_t seq_len        = cfg_u32_13[2];
    const uint32_t layer_start    = cfg_u32_13[3];
    const uint32_t layer_count    = cfg_u32_13[4];
    const uint32_t waves_fused    = (cfg_u32_13[5] > 0u) ? cfg_u32_13[5] : 1u;
    const uint32_t group_cap      = (cfg_u32_13[6] == 256u) ? 256u : 128u;
    const uint32_t bypass_tau_bps = cfg_u32_13[7];
    const uint32_t tau_fold_bps   = cfg_u32_13[8];
    const uint32_t cold_tail_max  = cfg_u32_13[9];
    const uint32_t min_hot_tokens = cfg_u32_13[10];
    const uint32_t flags          = cfg_u32_13[11];
    const uint32_t tenant_domain  = cfg_u32_13[12];
    const int enable_merkle       = (flags & 1u) ? 1 : 0;
    const uint32_t enable_serp    = (flags & 2u) ? 1u : 0u;
    const uint32_t enable_shuf    = (flags & 4u) ? 1u : 0u;

    if (slot >= KONT_VPT_MEGA_SLOTS) return 0;
    if (n_reqs == 0u || seq_len == 0u) return 0;
    uint64_t bl64 = (uint64_t)n_reqs * (uint64_t)seq_len;
    if (bl64 == 0ULL || bl64 > (uint64_t)eng->fsm.max_batch) return 0;
    const uint32_t b_logical = (uint32_t)bl64;

    kont_vpt_mega_bank_t *bk = &eng->banks[slot];
    uint32_t b_unique = b_logical;
    uint32_t saved_toks = 0u;

    if (enable_merkle) {
        if (!tokens || !req_domains || !req_policy_seals) return 0;
        if (!kont_vpt_megawave_merkle_compact(tokens, req_domains, req_policy_seals,
                                              n_reqs, seq_len,
                                              bk->gather_idx, bk->scatter_map, bk->unique_hashes,
                                              &b_unique, &saved_toks)) {
            return 0;
        }
    } else {
        for (uint32_t i = 0u; i < b_logical; ++i) {
            bk->gather_idx[i] = i;
            bk->scatter_map[i] = i;
        }
    }

    uint32_t u_prot_cnt = 0u;
    if (!kont_vpt_megawave_epistemic_join(bk->scatter_map, b_logical, b_unique,
                                          logical_spine_bits, logical_spine_words,
                                          logical_surprisal,
                                          bk->unique_spine_bits, KONT_VPT_MEGA_SPINE_WORDS,
                                          bk->unique_surprisal, &u_prot_cnt)) {
        return 0;
    }

    /* Fail-closed linear 2-bank FSM admission before mutating bank buffers */
    if (!kont_vpt_mega_fsm_begin_submit(&eng->fsm, slot, b_logical, b_unique,
                                        layer_start, layer_count, tenant_domain, epoch)) {
        return 0;
    }

    /* 0-ULP Gather from logical activations to Metal UMA bank[slot].ptr_x */
    const uint32_t hd = eng->fsm.hidden_dim;
    if (!kont_emmu_superwave_gather_f32(x_logical, bk->gather_idx, b_logical, b_unique,
                                        hd, bk->ptr_x)) {
        (void)kont_vpt_mega_fsm_end_await(&eng->fsm, slot, tenant_domain, NULL, NULL, NULL);
        return 0;
    }

    kont_metal_oopp_pyramid_desc_t oopp;
    memset(&oopp, 0, sizeof(oopp));
    oopp.tau_fold_bps = tau_fold_bps;
    oopp.max_fold_fanin = 4u;
    oopp.spine_pinned_count = u_prot_cnt;
    uint32_t copy_w = ((b_unique + 31u) >> 5u);
    if (copy_w > 16u) copy_w = 16u;
    for (uint32_t w = 0u; w < copy_w; ++w) oopp.protected_spine_bits[w] = bk->unique_spine_bits[w];
    for (uint32_t l = 0u; l < layer_count; ++l) oopp.layer_tokens[l] = b_unique;

    kont_metal_epistemic_bypass_desc_t bypass;
    memset(&bypass, 0, sizeof(bypass));
    bypass.bypass_tau_bps = bypass_tau_bps;
    bypass.k_min_protected = (eng->fsm.top_k >= 2u) ? 2u : 1u;
    bypass.cold_tail_max = cold_tail_max;
    bypass.min_hot_tokens = min_hot_tokens;
    bypass.token_epistemic_scores = bk->unique_surprisal;
    bypass.score_count = b_unique;

    uint32_t eff_wf = waves_fused;
    if (eff_wf > 1u && (b_unique % eff_wf) != 0u) eff_wf = 1u;
    kont_metal_megawave_dispatch_cfg_t mwcfg;
    memset(&mwcfg, 0, sizeof(mwcfg));
    mwcfg.waves_fused = eff_wf;
    mwcfg.base_wave_tokens = b_unique / eff_wf;
    mwcfg.group_cap = group_cap;
    mwcfg.enable_serpentine_slc = enable_serp;
    mwcfg.enable_ws_shuf = enable_shuf;
    mwcfg.max_workspace_mib = 512u;
    mwcfg.min_live_headroom_mib = 2048u;
    mwcfg.ext_spine_bits = bk->unique_spine_bits;
    mwcfg.ext_spine_bit_count = b_unique;

    void *cb_opaque = NULL;
    int rc = kont_metal_vpt_dispatch_megawave_slc_async(
        eng->moe_ctx, eng->mtl_queue, layer_start, layer_count,
        &oopp, &bypass, &mwcfg,
        b_unique, eng->fsm.top_k, eng->fsm.top_k, 10000u,
        eng->fsm.hidden_dim, eng->fsm.sparse_ffn_dim, eng->fsm.shared_ffn_dim,
        KONT_GPU_VPT_DTYPE_Q4_0, KONT_METAL_VPT_ACT_SILU, 1u,
        0ULL, KONT_GPU_VPT_DTYPE_Q4_0, KONT_GPU_VPT_DTYPE_Q4_0,
        eng->layer_descs + layer_start,
        bk->buf_x, bk->buf_y, bk->buf_ids, bk->buf_wts, bk->buf_mid,
        epoch, &cb_opaque);
    if (rc != 0 || !cb_opaque) {
        (void)kont_vpt_mega_fsm_end_await(&eng->fsm, slot, tenant_domain, NULL, NULL, NULL);
        return 0;
    }

    bk->inflight_cb = cb_opaque;
    bk->last_b_unique = b_unique;
    bk->last_layer_count = layer_count;
    bk->unique_prot_cnt = u_prot_cnt;
    bk->bypass_tau_bps = bypass_tau_bps;

    out_stats_u32_4[0] = b_logical;
    out_stats_u32_4[1] = b_unique;
    out_stats_u32_4[2] = saved_toks;
    out_stats_u32_4[3] = u_prot_cnt;
    return 1;
}

int32_t kont_substrate_vpt_megawave_await(void *handle,
                                          uint32_t slot,
                                          uint32_t expected_domain,
                                          float *y_logical_out,
                                          double *out_metrics_f64_2,
                                          uint32_t *out_counts_u32_5) {
    if (!handle || !y_logical_out || !out_metrics_f64_2 || !out_counts_u32_5) return 0;
    kont_vpt_megawave_engine_t *eng = (kont_vpt_megawave_engine_t *)handle;
    uint32_t b_logical = 0u, b_unique = 0u, layer_count = 0u;
    if (!kont_vpt_mega_fsm_end_await(&eng->fsm, slot, expected_domain,
                                     &b_logical, &b_unique, &layer_count)) {
        return 0;
    }
    kont_vpt_mega_bank_t *bk = &eng->banks[slot];
    double gpu_ms = 0.0;
    int rc = kont_metal_vpt_await_cb(bk->inflight_cb, &gpu_ms);
    bk->inflight_cb = NULL;
    if (rc != 0) return 0;

    /* Final ping-pong output buffer: odd layer_count -> ptr_y, even -> ptr_x */
    const float *final_uniq = ((layer_count & 1u) != 0u) ? bk->ptr_y : bk->ptr_x;
    const uint32_t hd = eng->fsm.hidden_dim;
    if (!kont_emmu_superwave_scatter_f32(final_uniq, bk->scatter_map, b_logical, b_unique,
                                         hd, y_logical_out)) {
        return 0;
    }

    /* Audit Protected Spine Immunity (`prot_bypasses == 0`) & NaN hygiene */
    uint32_t prot_bypasses = 0u, unprot_bypasses = 0u, nan_cnt = 0u;
    const uint32_t k = eng->fsm.top_k;
    for (uint32_t u = 0u; u < b_unique; ++u) {
        uint32_t is_prot = (bk->unique_spine_bits[u >> 5u] >> (u & 31u)) & 1u;
        uint32_t id0 = bk->ptr_ids[(size_t)u * (size_t)k];
        if (id0 == 0xFFFFFFFFu) {
            if (is_prot) prot_bypasses++;
            else unprot_bypasses++;
        }
    }
    const size_t total_f = (size_t)b_unique * (size_t)hd;
    for (size_t i = 0u; i < total_f; ++i) {
        if (!isfinite(final_uniq[i])) nan_cnt++;
    }

    out_metrics_f64_2[0] = gpu_ms;
    out_metrics_f64_2[1] = (gpu_ms > 1e-6) ? ((double)b_logical * 1000.0 / gpu_ms) : 0.0;
    out_counts_u32_5[0] = b_logical;
    out_counts_u32_5[1] = b_unique;
    out_counts_u32_5[2] = prot_bypasses;
    out_counts_u32_5[3] = unprot_bypasses;
    out_counts_u32_5[4] = nan_cnt;
    return 1;
}

int32_t kont_substrate_vpt_megawave_refresh_online_exfold(void *handle,
                                                          uint32_t slot,
                                                          uint32_t layer_start,
                                                          uint32_t layer_count,
                                                          uint32_t max_slc_pinned,
                                                          uint64_t expert_bytes,
                                                          uint64_t slc_budget_bytes,
                                                          uint64_t slc_total_bytes,
                                                          uint32_t min_cos_bps,
                                                          double *out_gpu_ms) {
    if (!handle || slot >= KONT_VPT_MEGA_SLOTS) return 0;
    kont_vpt_megawave_engine_t *eng = (kont_vpt_megawave_engine_t *)handle;
    if (eng->fsm.slots[slot].state != KONT_VPT_MEGA_STATE_IDLE) return 0;
    kont_vpt_mega_bank_t *bk = &eng->banks[slot];
    if (bk->last_b_unique == 0u) return 0;

    kont_metal_online_exfold_slc_cfg_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.max_slc_pinned = max_slc_pinned;
    cfg.expert_bytes = expert_bytes;
    cfg.slc_budget_bytes = slc_budget_bytes;
    cfg.slc_total_bytes = slc_total_bytes;
    cfg.min_cos_bps = min_cos_bps;
    cfg.decay_bps = 8500u;
    cfg.min_ema_promote_q8 = 256u;
    cfg.refresh_centroid = 1u;

    double ms = 0.0;
    int rc = kont_metal_vpt_online_exfold_slc_update(
        eng->moe_ctx, eng->mtl_queue, layer_start, layer_count,
        eng->fsm.hidden_dim, bk->last_b_unique * eng->fsm.top_k,
        eng->layer_descs + layer_start, bk->buf_ids, &cfg, &ms);
    if (rc != 0) return 0;
    if (out_gpu_ms) *out_gpu_ms = ms;
    return 1;
}
