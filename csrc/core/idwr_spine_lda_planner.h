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
#include "kont_idwr_scheme_abi_gen.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"
#include "kont_lazy_expert_overclock.h"
#include "idwr_zc_embd_head_internal.h"

#include <math.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>

#define SLDA_MAX_LAYERS       64u
#define SLDA_MAX_WAVE         64u
#define SLDA_MAX_TOPK         16u
#define SLDA_MAX_SPINE        KONT_IDWR_PREPLAN_MAX_SPINE /* <= 4 persistent spine experts/layer (<= 12 strata) */
#define SLDA_MAX_COLD         KONT_IDWR_PREPLAN_MAX_COLD  /* <= 16 transient cold experts/layer (<= 48 strata) */
#define SLDA_BANK_STRATA      48u                         /* sequential bank dispatch shares strata 13..60 (< 64) */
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

/* Pure hardware struct header (`REQ-IDWR-105`): ZERO C planners, ZERO C scheduling loops!
 * All Wavefront planning, superblock grouping, early-exit, CEGAR, Lyapunov, and CBF
 * scheduling run 100% in AOT-compiled Scheme (`scheme-wavefront-runtime.ss`). */
#define slda_now_us idwr_now_us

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
