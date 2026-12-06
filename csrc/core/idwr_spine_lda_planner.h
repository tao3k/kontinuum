/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Spine + Analytic L2-LDA Cost-Aware Wavefront Planner
 * (`csrc/core/idwr_spine_lda_planner.h`, `REQ-IDWR-60`).
 *
 * Pure data structures + Cost-Aware Reuse-First Wavefront Budgeter (`EcoSpec` /
 * `S2-MoE`) + Calibration-Free Closed-Form Analytic L2-LDA (`EMNLP 2026 LDA`
 * leapfrog: `alpha = ||w_full||_2 / ||w_kept||_2` in O(k_max) scalar FLOPs). */

#ifndef KONT_IDWR_SPINE_LDA_PLANNER_H
#define KONT_IDWR_SPINE_LDA_PLANNER_H

#include "kont_idwr_head.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"
#include "kont_lazy_expert_overclock.h"

#include <math.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>

#define SLDA_MAX_LAYERS       64u
#define SLDA_MAX_WAVE         64u
#define SLDA_MAX_TOPK         16u
#define SLDA_MAX_SPINE        4u   /* <= 4 persistent spine experts/layer (<= 12 strata) */
#define SLDA_MAX_COLD         6u   /* <= 6 transient cold experts/layer (<= 18 strata) */
#define SLDA_BANK_STRATA      18u
#define SLDA_SUPER_LAYERS     8u   /* up to 8 Spine-only layers in 1 Metal CommandBuffer */
#define SLDA_SUPER_STRATA     48u  /* strata 1..48 available for superblock fusion */
#define SLDA_MAX_STRATA       64u

#define SLDA_ALIGN_NONE       0u
#define SLDA_ALIGN_L1_NAIVE   1u
#define SLDA_ALIGN_L2_LDA     2u

typedef struct {
    void    *map_ptr;
    size_t   map_len;
    void    *mtl_buf;
    uint64_t gpu_va;
    uint32_t active;
} slda_stratum_t;

typedef struct {
    uint32_t              eid;
    uint32_t              n_strata; /* 2 if gate+up contiguous, else 3 */
    slda_stratum_t        st[3];
    uint32_t              g_idx, u_idx, d_idx;
    uint64_t              g_delta, u_delta, d_delta;
    uint32_t              gate_bytes, up_bytes, down_bytes, total_bytes;
    uint32_t              dtype_flags;
    uint32_t              c4_rank;      /* 0 = AnchorFloor (immutable), >= 1 = dynamic Spine */
    uint64_t              admit_epoch;  /* ADR-0074 hysteresis admission wave epoch */
    uint64_t              last_used_epoch; /* GPU fence epoch for Tri-Domain QSBR */
    uint32_t              active;
} slda_spine_exp_t;

typedef struct {
    uint32_t              pending;
    uint32_t              done;
    uint32_t              ok;
    uint32_t              unmap_only;
    uint32_t              layer_idx;
    uint32_t              drop_old_pages;
    uint32_t              n_cold;
    uint32_t              cold_eids[SLDA_MAX_COLD];
    uint32_t              mapped_cnt;
    uint64_t              total_bytes;
    slda_stratum_t        host_strata[SLDA_BANK_STRATA];
    kont_gpu_expert_pte_t ptes[SLDA_MAX_COLD];
} slda_cold_bank_t;

struct kont_idwr_spine_lda_wavefront {
    kont_idwr_sparse_pager_t *pager;
    int                       fd;
    size_t                    file_bytes;
    size_t                    page_size;
    uint32_t                  total_layers;
    uint32_t                  n_experts;
    uint32_t                  hidden_dim;
    uint32_t                  ffn_dim;
    uint32_t                  act_kind;
    uint32_t                  wave_tokens;
    uint32_t                  max_top_k;
    uint32_t                  max_spine_per_layer;

    void                     *mtl_dev;
    void                     *mtl_queue;
    kont_emmu_gpu_vpt_t      *vpt;
    kont_metal_vpt_moe_ctx_t *moe_ctx;
    uint64_t                  gpu_epoch;

    void                     *sentinel_ptr;
    void                     *sentinel_mtl;
    uint64_t                  sentinel_va;

    void                     *buf_x;
    float                    *ptr_x;
    void                     *buf_y;
    float                    *ptr_y;
    void                     *buf_ids;
    uint32_t                 *ptr_ids;
    void                     *buf_wts;
    float                    *ptr_wts;
    void                     *buf_mid;

    /* Tier-0 Persistent Zero-Copy Hot-Spine: `[total_layers][SLDA_MAX_SPINE]` */
    uint32_t                  spine_cnt[SLDA_MAX_LAYERS];
    slda_spine_exp_t          spine[SLDA_MAX_LAYERS][SLDA_MAX_SPINE];
    uint64_t                  wave_epoch;
    uint64_t                  hysteresis_skips;
    uint64_t                  migrations_done;
    uint64_t                  qsbr_guards_passed;

    /* Tier-1 E-Core Double-Buffered Async Cold Stage */
    pthread_t                 thr;
    pthread_mutex_t           mu;
    pthread_cond_t            req_cv;
    pthread_cond_t            done_cv;
    int                       stop;
    int                       started;
    slda_cold_bank_t          banks[2];
};

static inline int slda_find_spine(const kont_idwr_spine_lda_wavefront_t *ew,
                                  uint32_t L, uint32_t eid) {
    uint32_t sc = ew->spine_cnt[L];
    for (uint32_t i = 0u; i < sc; ++i) {
        if (ew->spine[L][i].active && ew->spine[L][i].eid == eid) return (int)i;
    }
    return -1;
}

/* Cost-Aware Reuse-First Wavefront Planner + Calibration-Free Analytic L2-LDA:
 *   - Spine hits have marginal I/O cost = 0 (always admitted free).
 *   - Non-spine candidates are ranked by wavefront-aggregate router mass `M(e)`; ONLY the
 *     top `<= max_cold_per_layer` cold experts are admitted (surviving adversarial scatter!).
 *   - Surviving per-token weights are aligned via `align_mode`:
 *       0 = NONE, 1 = L1_NAIVE (`w / sum_kept`),
 *       2 = L2_LDA (`w * sqrt(sum_full_sq / sum_kept_sq)` — exact variance preservation!). */
static inline int slda_plan_layer(const kont_idwr_spine_lda_wavefront_t *ew,
                                  uint32_t L, uint32_t k_max, uint32_t k_min,
                                  uint32_t tau_milli, uint32_t max_cold_per_layer,
                                  uint32_t align_mode,
                                  const uint32_t *eids_in, const float *wts_in,
                                  uint32_t *out_ids_packed, float *out_wts_packed,
                                  uint32_t *out_k_dispatch,
                                  uint32_t out_spine_used[SLDA_MAX_SPINE], uint32_t *out_n_spine,
                                  uint32_t out_cold[SLDA_MAX_COLD], uint32_t *out_n_cold,
                                  uint64_t *io_pruned_slots) {
    float tau = (float)tau_milli / 1000.0f;
    uint32_t cap_cold = (max_cold_per_layer <= SLDA_MAX_COLD) ? max_cold_per_layer : SLDA_MAX_COLD;

    uint32_t cand_eid[256];
    float    cand_mass[256];
    uint32_t n_cand = 0u;

    for (uint32_t b = 0u; b < ew->wave_tokens; ++b) {
        const uint32_t *eb = eids_in + (size_t)b * (size_t)k_max;
        const float    *wb = wts_in  + (size_t)b * (size_t)k_max;
        float tot_w = 0.0f;
        for (uint32_t k = 0u; k < k_max; ++k) tot_w += (wb[k] > 0.0f) ? wb[k] : 0.0f;
        if (tot_w <= 1e-12f) tot_w = 1.0f;
        float cum = 0.0f;
        for (uint32_t k = 0u; k < k_max; ++k) {
            float nw = ((wb[k] > 0.0f) ? wb[k] : 0.0f) / tot_w;
            uint32_t eid = eb[k];
            if (slda_find_spine(ew, L, eid) < 0) {
                uint32_t pos = n_cand;
                for (uint32_t c = 0u; c < n_cand; ++c) {
                    if (cand_eid[c] == eid) { pos = c; break; }
                }
                if (pos < n_cand) {
                    cand_mass[pos] += nw;
                } else if (n_cand < 256u) {
                    cand_eid[n_cand] = eid;
                    cand_mass[n_cand] = nw;
                    ++n_cand;
                }
            }
            cum += nw;
            if ((k + 1u) >= k_min && cum >= tau) break;
        }
    }

    uint32_t n_cold = 0u;
    for (uint32_t pick = 0u; pick < cap_cold && pick < n_cand; ++pick) {
        uint32_t best = pick;
        for (uint32_t j = pick + 1u; j < n_cand; ++j) {
            if (cand_mass[j] > cand_mass[best]) best = j;
        }
        if (best != pick) {
            uint32_t te = cand_eid[pick]; cand_eid[pick] = cand_eid[best]; cand_eid[best] = te;
            float    tm = cand_mass[pick]; cand_mass[pick] = cand_mass[best]; cand_mass[best] = tm;
        }
        out_cold[n_cold++] = cand_eid[pick];
    }

    uint32_t tok_eids[SLDA_MAX_WAVE][SLDA_MAX_TOPK];
    float    tok_nwts[SLDA_MAX_WAVE][SLDA_MAX_TOPK];
    float    tok_full_l2sq[SLDA_MAX_WAVE];
    uint32_t tok_ke[SLDA_MAX_WAVE];
    uint32_t spine_used_mask = 0u;
    uint32_t k_disp = 1u;

    for (uint32_t b = 0u; b < ew->wave_tokens; ++b) {
        const uint32_t *eb = eids_in + (size_t)b * (size_t)k_max;
        const float    *wb = wts_in  + (size_t)b * (size_t)k_max;
        float tot_w = 0.0f;
        for (uint32_t k = 0u; k < k_max; ++k) tot_w += (wb[k] > 0.0f) ? wb[k] : 0.0f;
        if (tot_w <= 1e-12f) tot_w = 1.0f;
        float full_sq = 0.0f;
        for (uint32_t k = 0u; k < k_max; ++k) {
            float nw = ((wb[k] > 0.0f) ? wb[k] : 0.0f) / tot_w;
            full_sq += nw * nw;
        }
        tok_full_l2sq[b] = full_sq;

        float cum = 0.0f;
        uint32_t ke = 0u;
        for (uint32_t k = 0u; k < k_max; ++k) {
            uint32_t eid = eb[k];
            float nw = ((wb[k] > 0.0f) ? wb[k] : 0.0f) / tot_w;
            int sp_idx = slda_find_spine(ew, L, eid);
            int in_cold = 0;
            if (sp_idx < 0) {
                for (uint32_t c = 0u; c < n_cold; ++c) {
                    if (out_cold[c] == eid) { in_cold = 1; break; }
                }
            }
            if (sp_idx >= 0 || in_cold) {
                tok_eids[b][ke] = eid;
                tok_nwts[b][ke] = nw;
                if (sp_idx >= 0) spine_used_mask |= (1u << (uint32_t)sp_idx);
                ++ke;
                cum += nw;
                if (ke >= k_min && cum >= tau) break;
            }
        }
        if (ke == 0u) {
            if (ew->spine_cnt[L] > 0u) {
                tok_eids[b][0] = ew->spine[L][0].eid;
                tok_nwts[b][0] = 1.0f;
                spine_used_mask |= 1u;
                ke = 1u;
            } else if (n_cold > 0u) {
                tok_eids[b][0] = out_cold[0];
                tok_nwts[b][0] = 1.0f;
                ke = 1u;
            } else {
                return 0;
            }
        }
        tok_ke[b] = ke;
        if (ke > k_disp) k_disp = ke;
        if (io_pruned_slots) *io_pruned_slots += (uint64_t)(k_max - ke);
    }

    uint32_t n_sp = 0u;
    for (uint32_t s = 0u; s < ew->spine_cnt[L]; ++s) {
        if (spine_used_mask & (1u << s)) out_spine_used[n_sp++] = s;
    }

    for (uint32_t b = 0u; b < ew->wave_tokens; ++b) {
        uint32_t ke = tok_ke[b];
        float sum_kept = 0.0f, sq_kept = 0.0f;
        for (uint32_t k = 0u; k < ke; ++k) {
            sum_kept += tok_nwts[b][k];
            sq_kept  += tok_nwts[b][k] * tok_nwts[b][k];
        }
        float scale = 1.0f;
        if (align_mode == SLDA_ALIGN_L1_NAIVE) {
            scale = (sum_kept > 1e-12f) ? (1.0f / sum_kept) : 1.0f;
        } else if (align_mode == SLDA_ALIGN_L2_LDA) {
            scale = (sq_kept > 1e-12f && tok_full_l2sq[b] > 1e-12f)
                  ? sqrtf(tok_full_l2sq[b] / sq_kept) : 1.0f;
        }
        for (uint32_t k = 0u; k < k_disp; ++k) {
            size_t idx = (size_t)b * (size_t)k_disp + (size_t)k;
            if (k < ke) {
                out_ids_packed[idx] = tok_eids[b][k];
                out_wts_packed[idx] = tok_nwts[b][k] * scale;
            } else {
                out_ids_packed[idx] = tok_eids[b][0];
                out_wts_packed[idx] = 0.0f;
            }
        }
    }

    *out_k_dispatch = k_disp;
    *out_n_spine = n_sp;
    *out_n_cold = n_cold;
    return (n_sp + n_cold > 0u) ? 1 : 0;
}

static inline double slda_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static inline kont_residency_cmd_t slda_cmd(uint32_t open_n, uint32_t sid) {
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

void kont_slda_submit_bank(kont_idwr_spine_lda_wavefront_t *ew, uint32_t b,
                           uint32_t layer_idx, const uint32_t *ceids, uint32_t nc,
                           uint32_t drop_old, uint32_t unmap_only);
int  kont_slda_wait_bank(kont_idwr_spine_lda_wavefront_t *ew, uint32_t b);
int  kont_slda_bind_spine_exp(kont_idwr_spine_lda_wavefront_t *ew, uint32_t vpt_layer,
                              const slda_spine_exp_t *sp, uint32_t *io_next_sid);
int  kont_slda_clear_pte(kont_idwr_spine_lda_wavefront_t *ew, uint32_t vpt_layer, uint32_t eid);

#endif /* KONT_IDWR_SPINE_LDA_PLANNER_H */
