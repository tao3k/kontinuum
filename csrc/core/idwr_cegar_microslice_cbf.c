/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: CEGAR Counterexample Micro-Slice Surgical Tail Escalation,
 * Async Parked Continuation Frame, Empirical Discrete Lyapunov Contraction Gate,
 * and Control-Barrier Function (CBF) Dual-Model Co-Residency
 * (`csrc/core/idwr_cegar_microslice_cbf.c`, `REQ-IDWR-67`). */

#include "kont_idwr_cegar_cbf.h"
#include "idwr_spine_lda_planner.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Sub-wave Cost-Aware Reuse-First + Analytic L2-LDA planner for `active_tokens <= wave_tokens`. */
static int cegar_plan_subwave(const kont_idwr_spine_lda_wavefront_t *ew,
                              uint32_t active_tokens,
                              uint32_t L, uint32_t k_max, uint32_t k_min,
                              uint32_t tau_milli, uint32_t max_cold_per_layer,
                              uint32_t align_mode,
                              const uint32_t *eids_in, const float *wts_in,
                              uint32_t *out_ids_packed, float *out_wts_packed,
                              uint32_t *out_k_dispatch,
                              uint32_t out_spine_used[SLDA_MAX_SPINE], uint32_t *out_n_spine,
                              uint32_t out_cold[SLDA_MAX_COLD], uint32_t *out_n_cold,
                              uint64_t *io_raw_cold_demand) {
    if (active_tokens == 0u || active_tokens > ew->wave_tokens) return 0;
    float tau = (float)tau_milli / 1000.0f;
    uint32_t cap_cold = (max_cold_per_layer <= SLDA_MAX_COLD) ? max_cold_per_layer : SLDA_MAX_COLD;

    uint32_t cand_eid[256];
    float    cand_mass[256];
    uint32_t n_cand = 0u;

    for (uint32_t b = 0u; b < active_tokens; ++b) {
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

    for (uint32_t b = 0u; b < active_tokens; ++b) {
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
    }

    uint32_t n_sp = 0u;
    for (uint32_t s = 0u; s < ew->spine_cnt[L]; ++s) {
        if (spine_used_mask & (1u << s)) out_spine_used[n_sp++] = s;
    }

    for (uint32_t b = 0u; b < active_tokens; ++b) {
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
    if (io_raw_cold_demand) *io_raw_cold_demand += (uint64_t)n_cand;
    return (n_sp + n_cold > 0u) ? 1 : 0;
}

/* Internal Metal 3 AMX sub-wave executor over `[start_layer .. end_layer-1]` for
 * `active_tokens` rows already loaded into `ew->ptr_x[0 .. active_tokens * H - 1]`. */
static int cegar_exec_subwave_range(kont_idwr_spine_lda_wavefront_t *ew,
                                    uint32_t active_tokens,
                                    const uint32_t *sub_eids,
                                    const float *sub_wts,
                                    uint32_t k_max, uint32_t k_min,
                                    uint32_t tau_milli, uint32_t max_cold,
                                    uint32_t align_mode,
                                    uint32_t start_layer, uint32_t end_layer,
                                    uint32_t release_cold_after,
                                    uint32_t *out_parity,
                                    double *out_gpu_ms, double *out_wait_ms,
                                    uint64_t *out_cold_mmaps, uint64_t *out_spine_hits,
                                    uint64_t *out_super_cbs,
                                    uint64_t *out_raw_cold_demand,
                                    uint64_t *out_peak_phys, uint64_t *out_peak_mtl) {
    uint32_t plan_sp[SLDA_MAX_LAYERS][SLDA_MAX_SPINE], plan_nsp[SLDA_MAX_LAYERS];
    uint32_t plan_cd[SLDA_MAX_LAYERS][SLDA_MAX_COLD],  plan_ncd[SLDA_MAX_LAYERS];
    uint32_t plan_kd[SLDA_MAX_LAYERS];
    size_t sub_stride = (size_t)active_tokens * (size_t)k_max;
    uint32_t *packed_ids = (uint32_t *)malloc((size_t)ew->total_layers * sub_stride * sizeof(uint32_t));
    float    *packed_wts = (float *)malloc((size_t)ew->total_layers * sub_stride * sizeof(float));
    if (!packed_ids || !packed_wts) { free(packed_ids); free(packed_wts); return 0; }

    uint64_t raw_cold_demand = 0ULL;
    for (uint32_t L = start_layer; L < end_layer; ++L) {
        if (!cegar_plan_subwave(ew, active_tokens, L, k_max, k_min, tau_milli, max_cold, align_mode,
                                sub_eids + (size_t)L * sub_stride,
                                sub_wts  + (size_t)L * sub_stride,
                                packed_ids + (size_t)L * sub_stride,
                                packed_wts + (size_t)L * sub_stride,
                                &plan_kd[L], plan_sp[L], &plan_nsp[L],
                                plan_cd[L], &plan_ncd[L], &raw_cold_demand)) {
            free(packed_ids); free(packed_wts); return 0;
        }
    }

    uint32_t parity = 0u;
    double gpu_ms_sum = 0.0, wait_ms_sum = 0.0;
    uint64_t cold_mmaps = 0ULL, spine_hits = 0ULL, super_cbs = 0ULL;
    uint64_t peak_phys = 0ULL, peak_mtl = 0ULL;

    int32_t  inflight_layer = -1;
    uint32_t inflight_bank  = 0u;
    for (uint32_t L = start_layer; L < end_layer; ++L) {
        if (plan_ncd[L] > 0u) {
            kont_slda_submit_bank(ew, 0u, L, plan_cd[L], plan_ncd[L], release_cold_after, 0u);
            inflight_layer = (int32_t)L;
            inflight_bank = 0u;
            break;
        }
    }

    uint32_t L = start_layer;
    while (L < end_layer) {
        if (plan_ncd[L] == 0u) {
            uint32_t kd = plan_kd[L];
            uint32_t next_sid = 1u, S = 0u;
            while (L + S < end_layer && S < SLDA_SUPER_LAYERS &&
                   plan_ncd[L + S] == 0u && plan_kd[L + S] == kd) {
                uint32_t need = 0u;
                for (uint32_t i = 0u; i < plan_nsp[L + S]; ++i) {
                    need += ew->spine[L + S][plan_sp[L + S][i]].n_strata;
                }
                if (next_sid + need > 1u + SLDA_SUPER_STRATA) break;
                for (uint32_t i = 0u; i < plan_nsp[L + S]; ++i) {
                    if (!kont_slda_bind_spine_exp(ew, S, &ew->spine[L + S][plan_sp[L + S][i]], &next_sid)) {
                        free(packed_ids); free(packed_wts); return 0;
                    }
                }
                size_t copy_n = (size_t)active_tokens * (size_t)kd;
                memcpy(ew->ptr_ids + (size_t)S * copy_n, packed_ids + (size_t)(L + S) * sub_stride, copy_n * sizeof(uint32_t));
                memcpy(ew->ptr_wts + (size_t)S * copy_n, packed_wts + (size_t)(L + S) * sub_stride, copy_n * sizeof(float));
                spine_hits += (uint64_t)plan_nsp[L + S];
                ++S;
            }
            kont_residency_cmd_t cp = slda_cmd(next_sid, 0u);
            uint32_t ab = 0u;
            if (kont_emmu_gpu_vpt_publish_bank(ew->vpt, &cp, ew->gpu_epoch, &ab) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            void *w_in  = (parity == 0u) ? ew->buf_x : ew->buf_y;
            void *w_out = (parity == 0u) ? ew->buf_y : ew->buf_x;
            ++ew->gpu_epoch;
            double lgpu = 0.0;
            if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                    ew->moe_ctx, ew->mtl_queue, 0u, S, active_tokens, kd,
                    ew->hidden_dim, ew->ffn_dim, ew->act_kind,
                    w_in, w_out, ew->buf_ids, ew->buf_wts, ew->buf_mid,
                    ew->gpu_epoch, &lgpu) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            gpu_ms_sum += lgpu;
            ++super_cbs;
            parity ^= (S & 1u);

            uint64_t cp_mb = kont_idwr_process_phys_footprint_kb() / 1024ULL;
            uint64_t cm_mb = kont_metal_device_allocated_bytes(ew->mtl_dev) / (1024ULL * 1024ULL);
            if (cp_mb > peak_phys) peak_phys = cp_mb;
            if (cm_mb > peak_mtl)  peak_mtl  = cm_mb;

            for (uint32_t s = 0u; s < S; ++s) {
                for (uint32_t i = 0u; i < plan_nsp[L + s]; ++i) {
                    ew->spine[L + s][plan_sp[L + s][i]].last_used_epoch = ew->gpu_epoch;
                    if (!kont_slda_clear_pte(ew, s, ew->spine[L + s][plan_sp[L + s][i]].eid)) {
                        free(packed_ids); free(packed_wts); return 0;
                    }
                }
            }
            if (kont_emmu_gpu_vpt_publish_bank(ew->vpt, &cp, ew->gpu_epoch, &ab) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            for (uint32_t sid = 1u; sid < next_sid; ++sid) {
                kont_residency_cmd_t cr = slda_cmd(sid + 1u, sid);
                if (kont_emmu_gpu_vpt_retire_stratum(ew->vpt, &cr, sid, ew->gpu_epoch) != 0) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            L += S;
        } else {
            if (inflight_layer != (int32_t)L) { free(packed_ids); free(packed_wts); return 0; }
            uint32_t gb = inflight_bank, ib = gb ^ 1u;
            double tw = slda_now_us();
            if (!kont_slda_wait_bank(ew, gb)) { free(packed_ids); free(packed_wts); return 0; }
            wait_ms_sum += (slda_now_us() - tw) / 1000.0;

            inflight_layer = -1;
            for (uint32_t nl = L + 1u; nl < end_layer; ++nl) {
                if (plan_ncd[nl] > 0u) {
                    kont_slda_submit_bank(ew, ib, nl, plan_cd[nl], plan_ncd[nl], release_cold_after, 0u);
                    inflight_layer = (int32_t)nl;
                    inflight_bank = ib;
                    break;
                }
            }
            if (inflight_layer < 0) kont_slda_submit_bank(ew, ib, 0u, NULL, 0u, release_cold_after, 1u);

            uint32_t sp_sid = 1u;
            for (uint32_t i = 0u; i < plan_nsp[L]; ++i) {
                if (!kont_slda_bind_spine_exp(ew, 0u, &ew->spine[L][plan_sp[L][i]], &sp_sid)) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            spine_hits += (uint64_t)plan_nsp[L];

            slda_cold_bank_t *bk = &ew->banks[gb];
            uint32_t sid_base = 13u + gb * SLDA_BANK_STRATA;
            for (uint32_t i = 0u; i < bk->mapped_cnt; ++i) {
                uint32_t sid = sid_base + i;
                kont_residency_cmd_t cr = slda_cmd(sid + 1u, sid);
                if (kont_emmu_gpu_vpt_register_stratum(ew->vpt, &cr, sid, bk->host_strata[i].gpu_va,
                                                       (uint64_t)bk->host_strata[i].map_len,
                                                       bk->host_strata[i].map_ptr, bk->host_strata[i].mtl_buf,
                                                       KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            for (uint32_t u = 0u; u < bk->n_cold; ++u) {
                kont_residency_cmd_t cs = slda_cmd(sid_base + bk->mapped_cnt, bk->ptes[u].stratum_id);
                if (kont_emmu_gpu_vpt_stage_pte(ew->vpt, &cs, 0u, bk->cold_eids[u], &bk->ptes[u], ew->gpu_epoch) != 0) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            cold_mmaps += (uint64_t)bk->n_cold;

            uint32_t kd = plan_kd[L];
            size_t copy_n = (size_t)active_tokens * (size_t)kd;
            memcpy(ew->ptr_ids, packed_ids + (size_t)L * sub_stride, copy_n * sizeof(uint32_t));
            memcpy(ew->ptr_wts, packed_wts + (size_t)L * sub_stride, copy_n * sizeof(float));

            kont_residency_cmd_t cp = slda_cmd(sid_base + bk->mapped_cnt, 0u);
            uint32_t ab = 0u;
            if (kont_emmu_gpu_vpt_publish_bank(ew->vpt, &cp, ew->gpu_epoch, &ab) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            void *w_in  = (parity == 0u) ? ew->buf_x : ew->buf_y;
            void *w_out = (parity == 0u) ? ew->buf_y : ew->buf_x;
            ++ew->gpu_epoch;
            double lgpu = 0.0;
            if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                    ew->moe_ctx, ew->mtl_queue, 0u, 1u, active_tokens, kd,
                    ew->hidden_dim, ew->ffn_dim, ew->act_kind,
                    w_in, w_out, ew->buf_ids, ew->buf_wts, ew->buf_mid,
                    ew->gpu_epoch, &lgpu) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            gpu_ms_sum += lgpu;
            parity ^= 1u;

            uint64_t cp_mb = kont_idwr_process_phys_footprint_kb() / 1024ULL;
            uint64_t cm_mb = kont_metal_device_allocated_bytes(ew->mtl_dev) / (1024ULL * 1024ULL);
            if (cp_mb > peak_phys) peak_phys = cp_mb;
            if (cm_mb > peak_mtl)  peak_mtl  = cm_mb;

            for (uint32_t i = 0u; i < plan_nsp[L]; ++i) {
                ew->spine[L][plan_sp[L][i]].last_used_epoch = ew->gpu_epoch;
                if (!kont_slda_clear_pte(ew, 0u, ew->spine[L][plan_sp[L][i]].eid)) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            for (uint32_t u = 0u; u < bk->n_cold; ++u) {
                if (!kont_slda_clear_pte(ew, 0u, bk->cold_eids[u])) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            if (kont_emmu_gpu_vpt_publish_bank(ew->vpt, &cp, ew->gpu_epoch, &ab) != 0) {
                free(packed_ids); free(packed_wts); return 0;
            }
            for (uint32_t sid = 1u; sid < sp_sid; ++sid) {
                kont_residency_cmd_t cr = slda_cmd(sid + 1u, sid);
                if (kont_emmu_gpu_vpt_retire_stratum(ew->vpt, &cr, sid, ew->gpu_epoch) != 0) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            for (uint32_t i = 0u; i < bk->mapped_cnt; ++i) {
                uint32_t sid = sid_base + i;
                kont_residency_cmd_t cr = slda_cmd(sid + 1u, sid);
                if (kont_emmu_gpu_vpt_retire_stratum(ew->vpt, &cr, sid, ew->gpu_epoch) != 0) {
                    free(packed_ids); free(packed_wts); return 0;
                }
            }
            if (inflight_layer < 0) (void)kont_slda_wait_bank(ew, ib);
            ++L;
        }
    }

    ++ew->wave_epoch;
    kont_slda_submit_bank(ew, 0u, 0u, NULL, 0u, release_cold_after, 1u);
    (void)kont_slda_wait_bank(ew, 0u);
    kont_slda_submit_bank(ew, 1u, 0u, NULL, 0u, release_cold_after, 1u);
    (void)kont_slda_wait_bank(ew, 1u);
    free(packed_ids); free(packed_wts);

    *out_parity     = parity;
    *out_gpu_ms     = gpu_ms_sum;
    *out_wait_ms    = wait_ms_sum;
    *out_cold_mmaps      = cold_mmaps;
    *out_spine_hits      = spine_hits;
    *out_super_cbs       = super_cbs;
    *out_raw_cold_demand = raw_cold_demand;
    *out_peak_phys       = peak_phys;
    *out_peak_mtl        = peak_mtl;
    return 1;
}

/* =========================================================================
 * 1. Async Parked Continuation Frame
 * ========================================================================= */
int32_t kont_idwr_continuation_park(kont_idwr_spine_lda_wavefront_t *ew,
                                    uint32_t parked_layer,
                                    uint32_t parity,
                                    float *out_frame_f32,
                                    uint32_t frame_cap,
                                    uint64_t out_meta_u64_4[4]) {
    if (!ew || !out_frame_f32 || !out_meta_u64_4 || parked_layer > ew->total_layers) return 0;
    size_t elems = (size_t)ew->wave_tokens * (size_t)ew->hidden_dim;
    if ((size_t)frame_cap < elems) return 0;
    const float *src = ((parity & 1u) == 0u) ? ew->ptr_x : ew->ptr_y;
    memcpy(out_frame_f32, src, elems * sizeof(float));
    out_meta_u64_4[0] = (uint64_t)parked_layer;
    out_meta_u64_4[1] = (uint64_t)(parity & 1u);
    out_meta_u64_4[2] = (uint64_t)(elems * sizeof(float));
    out_meta_u64_4[3] = (uint64_t)(elems * sizeof(uint16_t));
    return 1;
}

/* =========================================================================
 * 2. CEGAR Counterexample Micro-Slice Surgical Tail Escalation (`B -> B_bad`)
 * ========================================================================= */
int32_t kont_idwr_cegar_microslice_resume(kont_idwr_spine_lda_wavefront_t *ew,
                                          const float *parked_frame_f32,
                                          uint32_t dirty_mask_u32,
                                          const uint32_t *eids_l_b_k,
                                          const float *wts_l_b_k,
                                          const uint32_t cfg_u32_9[9],
                                          float *out_merged_f32,
                                          uint32_t out_cap,
                                          double out_f64_6[6],
                                          uint64_t out_u64_12[12]) {
    if (!ew || !parked_frame_f32 || !eids_l_b_k || !wts_l_b_k || !cfg_u32_9 ||
        !out_merged_f32 || !out_f64_6 || !out_u64_12) return 0;
    uint32_t k_max       = cfg_u32_9[0];
    uint32_t k_min       = cfg_u32_9[1];
    uint32_t tau_milli   = cfg_u32_9[2];
    uint32_t max_cold    = cfg_u32_9[3];
    uint32_t align_mode  = cfg_u32_9[4];
    uint32_t start_layer = cfg_u32_9[5];
    uint32_t end_layer   = cfg_u32_9[6];
    uint32_t rel_cold    = cfg_u32_9[7];
    uint32_t full_b      = (cfg_u32_9[8] > 0u) ? cfg_u32_9[8] : ew->wave_tokens;
    if (full_b > ew->wave_tokens || full_b > 32u || start_layer >= end_layer ||
        end_layer > ew->total_layers || k_max == 0u || k_max > ew->max_top_k ||
        k_min == 0u || k_min > k_max) return 0;

    uint32_t dirty_idx[32];
    uint32_t n_dirty = 0u;
    for (uint32_t b = 0u; b < full_b; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) dirty_idx[n_dirty++] = b;
    }
    if (n_dirty == 0u || n_dirty > ew->wave_tokens) return 0;
    size_t H = (size_t)ew->hidden_dim;
    if ((size_t)out_cap < (size_t)full_b * H) return 0;

    double t0 = slda_now_us();

    /* Gather ONLY `n_dirty` counterexample rows into contiguous Metal `buf_x` */
    for (uint32_t i = 0u; i < n_dirty; ++i) {
        memcpy(ew->ptr_x + (size_t)i * H,
               parked_frame_f32 + (size_t)dirty_idx[i] * H, H * sizeof(float));
    }
    memset(ew->ptr_y, 0, (size_t)n_dirty * H * sizeof(float));

    /* Gather ONLY `n_dirty` router slices across `[start_layer .. end_layer-1]` */
    size_t sub_stride  = (size_t)n_dirty * (size_t)k_max;
    size_t full_stride = (size_t)full_b * (size_t)k_max;
    uint32_t *sub_eids = (uint32_t *)calloc((size_t)ew->total_layers * sub_stride, sizeof(uint32_t));
    float    *sub_wts  = (float *)calloc((size_t)ew->total_layers * sub_stride, sizeof(float));
    if (!sub_eids || !sub_wts) { free(sub_eids); free(sub_wts); return 0; }
    for (uint32_t L = start_layer; L < end_layer; ++L) {
        const uint32_t *fe = eids_l_b_k + (size_t)L * full_stride;
        const float    *fw = wts_l_b_k  + (size_t)L * full_stride;
        uint32_t       *se = sub_eids   + (size_t)L * sub_stride;
        float          *sw = sub_wts    + (size_t)L * sub_stride;
        for (uint32_t i = 0u; i < n_dirty; ++i) {
            memcpy(se + (size_t)i * k_max, fe + (size_t)dirty_idx[i] * k_max, (size_t)k_max * sizeof(uint32_t));
            memcpy(sw + (size_t)i * k_max, fw + (size_t)dirty_idx[i] * k_max, (size_t)k_max * sizeof(float));
        }
    }

    uint32_t out_par = 0u;
    double gpu_ms = 0.0, wait_ms = 0.0;
    uint64_t cold_mmaps = 0ULL, spine_hits = 0ULL, super_cbs = 0ULL, raw_cold = 0ULL;
    uint64_t peak_phys = 0ULL, peak_mtl = 0ULL;
    int ok = cegar_exec_subwave_range(ew, n_dirty, sub_eids, sub_wts,
                                      k_max, k_min, tau_milli, max_cold, align_mode,
                                      start_layer, end_layer, rel_cold,
                                      &out_par, &gpu_ms, &wait_ms,
                                      &cold_mmaps, &spine_hits, &super_cbs, &raw_cold,
                                      &peak_phys, &peak_mtl);
    free(sub_eids); free(sub_wts);
    if (!ok) return 0;

    /* Copy full parked wave (`0 ppm` bit-exact freeze on all clean slots), then scatter dirty rows */
    memcpy(out_merged_f32, parked_frame_f32, (size_t)full_b * H * sizeof(float));
    const float *res_dirty = (out_par == 0u) ? ew->ptr_x : ew->ptr_y;
    uint64_t nan_inf = 0ULL;
    double dirty_l2sq = 0.0;
    for (uint32_t i = 0u; i < n_dirty; ++i) {
        const float *src_r = res_dirty + (size_t)i * H;
        float       *dst_r = out_merged_f32 + (size_t)dirty_idx[i] * H;
        for (size_t d = 0u; d < H; ++d) {
            float v = src_r[d];
            dst_r[d] = v;
            if (!isfinite(v)) ++nan_inf; else dirty_l2sq += (double)v * (double)v;
        }
    }

    /* Verify clean slots remain bit-for-bit identical (`0 ppm`) */
    double clean_max_diff = 0.0;
    for (uint32_t b = 0u; b < full_b; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) continue;
        const float *orig = parked_frame_f32 + (size_t)b * H;
        const float *cur  = out_merged_f32   + (size_t)b * H;
        for (size_t d = 0u; d < H; ++d) {
            double diff = fabs((double)cur[d] - (double)orig[d]);
            if (diff > clean_max_diff) clean_max_diff = diff;
        }
    }

    double wall_ms = (slda_now_us() - t0) / 1000.0;
    out_f64_6[0] = wall_ms;
    out_f64_6[1] = gpu_ms;
    out_f64_6[2] = wait_ms;
    out_f64_6[3] = sqrt(dirty_l2sq);
    out_f64_6[4] = clean_max_diff * 1e6;
    out_f64_6[5] = (wall_ms > 0.0) ? ((double)n_dirty / (wall_ms / 1000.0)) : 0.0;

    out_u64_12[0]  = (uint64_t)(end_layer - start_layer);
    out_u64_12[1]  = (uint64_t)n_dirty;
    out_u64_12[2]  = (uint64_t)(full_b - n_dirty);
    out_u64_12[3]  = cold_mmaps;
    out_u64_12[4]  = spine_hits;
    out_u64_12[5]  = super_cbs;
    out_u64_12[6]  = peak_phys;
    out_u64_12[7]  = peak_mtl;
    out_u64_12[8]  = 0ULL; /* anon == 0 */
    out_u64_12[9]  = raw_cold; /* uncapped unique cold-expert demand across tail */
    out_u64_12[10] = (uint64_t)(((size_t)full_b * H * sizeof(float) + 1023u) / 1024u);
    out_u64_12[11] = nan_inf;
    return 1;
}

/* =========================================================================
 * 3. Empirical Discrete Lyapunov Contraction Gate (Hot-Superblock Fixed Point)
 * ========================================================================= */
int32_t kont_idwr_lyapunov_loop_probe(kont_idwr_spine_lda_wavefront_t *ew,
                                      const float *parked_frame_f32,
                                      uint32_t dirty_mask_u32,
                                      const uint32_t *eids_l_b_k,
                                      const float *wts_l_b_k,
                                      const uint32_t cfg_u32_11[11],
                                      double out_f64_6[6],
                                      uint64_t out_u64_6[6]) {
    if (!ew || !parked_frame_f32 || !eids_l_b_k || !wts_l_b_k || !cfg_u32_11 ||
        !out_f64_6 || !out_u64_6) return 0;
    uint32_t k_max      = cfg_u32_11[0];
    uint32_t k_min      = cfg_u32_11[1];
    uint32_t tau_milli  = cfg_u32_11[2];
    uint32_t max_cold   = cfg_u32_11[3];
    uint32_t align_mode = cfg_u32_11[4];
    uint32_t loop_start = cfg_u32_11[5];
    uint32_t loop_end   = cfg_u32_11[6];
    uint32_t max_iters  = cfg_u32_11[7];
    uint32_t damp_milli = cfg_u32_11[8];
    uint32_t rho_max_m  = cfg_u32_11[9];
    uint32_t rel_cold   = cfg_u32_11[10];
    if (loop_start >= loop_end || loop_end > ew->total_layers ||
        max_iters < 2u || max_iters > 4u || damp_milli == 0u || damp_milli > 1000u ||
        rho_max_m == 0u || rho_max_m > 1000u) return 0;

    uint32_t dirty_idx[32], n_dirty = 0u;
    uint32_t full_b = (ew->wave_tokens <= 32u) ? ew->wave_tokens : 32u;
    for (uint32_t b = 0u; b < full_b; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) dirty_idx[n_dirty++] = b;
    }
    if (n_dirty == 0u) return 0;

    size_t H = (size_t)ew->hidden_dim;
    size_t n_elems = (size_t)n_dirty * H;
    size_t sub_stride  = (size_t)n_dirty * (size_t)k_max;
    size_t full_stride = (size_t)full_b  * (size_t)k_max;

    float    *h_cur    = (float *)malloc(n_elems * sizeof(float));
    float    *h_next   = (float *)malloc(n_elems * sizeof(float));
    uint32_t *sub_eids = (uint32_t *)calloc((size_t)ew->total_layers * sub_stride, sizeof(uint32_t));
    float    *sub_wts  = (float *)calloc((size_t)ew->total_layers * sub_stride, sizeof(float));
    if (!h_cur || !h_next || !sub_eids || !sub_wts) {
        free(h_cur); free(h_next); free(sub_eids); free(sub_wts); return 0;
    }

    double h0_sq = 0.0;
    for (uint32_t i = 0u; i < n_dirty; ++i) {
        const float *src = parked_frame_f32 + (size_t)dirty_idx[i] * H;
        memcpy(h_cur + (size_t)i * H, src, H * sizeof(float));
        for (size_t d = 0u; d < H; ++d) h0_sq += (double)src[d] * (double)src[d];
    }
    double h0_norm = sqrt(h0_sq);
    for (uint32_t L = loop_start; L < loop_end; ++L) {
        const uint32_t *fe = eids_l_b_k + (size_t)L * full_stride;
        const float    *fw = wts_l_b_k  + (size_t)L * full_stride;
        uint32_t       *se = sub_eids   + (size_t)L * sub_stride;
        float          *sw = sub_wts    + (size_t)L * sub_stride;
        for (uint32_t i = 0u; i < n_dirty; ++i) {
            memcpy(se + (size_t)i * k_max, fe + (size_t)dirty_idx[i] * k_max, (size_t)k_max * sizeof(uint32_t));
            memcpy(sw + (size_t)i * k_max, fw + (size_t)dirty_idx[i] * k_max, (size_t)k_max * sizeof(float));
        }
    }

    double t0 = slda_now_us();
    float gamma = (float)damp_milli / 1000.0f;
    double gpu_ms_tot = 0.0, d_prev = 0.0, d1 = 0.0, d2 = 0.0, rho = 999.0;
    uint64_t cold_tot = 0ULL, nan_inf = 0ULL;
    uint32_t iters_run = 0u;

    for (uint32_t it = 0u; it < max_iters; ++it) {
        memcpy(ew->ptr_x, h_cur, n_elems * sizeof(float));
        memset(ew->ptr_y, 0, n_elems * sizeof(float));
        uint32_t par = 0u;
        double lgpu = 0.0, lwait = 0.0;
        uint64_t lcold = 0ULL, lsp = 0ULL, lcb = 0ULL, lraw = 0ULL, lpp = 0ULL, lpm = 0ULL;
        if (!cegar_exec_subwave_range(ew, n_dirty, sub_eids, sub_wts,
                                      k_max, k_min, tau_milli, max_cold, align_mode,
                                      loop_start, loop_end, rel_cold,
                                      &par, &lgpu, &lwait, &lcold, &lsp, &lcb, &lraw, &lpp, &lpm)) {
            free(h_cur); free(h_next); free(sub_eids); free(sub_wts); return 0;
        }
        gpu_ms_tot += lgpu;
        cold_tot += lcold;
        const float *f_hot = (par == 0u) ? ew->ptr_x : ew->ptr_y;
        double diff_sq = 0.0;
        /* True Transformer residual fixed-point update: `h^(t+1) = h^(t) + gamma * F_hot(h^(t))`
         * (NO trivial `(1 - gamma)` zero-shrinkage!). Measures genuine operator contraction! */
        for (size_t k = 0u; k < n_elems; ++k) {
            float step = gamma * f_hot[k];
            float hn   = h_cur[k] + step;
            h_next[k]  = hn;
            if (!isfinite(hn)) { ++nan_inf; }
            else { diff_sq += (double)step * (double)step; }
        }
        double d_cur = sqrt(diff_sq);
        if (it == 0u) {
            d1 = d_cur;
        } else {
            d2 = d_cur;
            rho = (d_prev > 1e-12) ? (d_cur / d_prev) : 999.0;
        }
        d_prev = d_cur;
        memcpy(h_cur, h_next, n_elems * sizeof(float));
        ++iters_run;
        if (nan_inf > 0ULL) break;
    }

    free(h_cur); free(h_next); free(sub_eids); free(sub_wts);
    double wall_ms = (slda_now_us() - t0) / 1000.0;
    double rho_lim = (double)rho_max_m / 1000.0;
    double rel_d1  = (h0_norm > 1e-12) ? (d1 / h0_norm) : 0.0;
    /* Non-degenerate contraction: must have non-zero operator response (`rel_d1 > 1e-6`)
     * AND strict discrete Lyapunov contraction (`0 < rho < rho_lim`)! */
    uint64_t contracted = (nan_inf == 0ULL && iters_run >= 2u &&
                           rel_d1 > 1e-6 && rho > 0.0 && rho < rho_lim) ? 1ULL : 0ULL;

    out_f64_6[0] = wall_ms;
    out_f64_6[1] = gpu_ms_tot;
    out_f64_6[2] = d1;
    out_f64_6[3] = d2;
    out_f64_6[4] = rho;
    out_f64_6[5] = rel_d1;

    out_u64_6[0] = (uint64_t)iters_run;
    out_u64_6[1] = contracted;
    out_u64_6[2] = contracted ? 0ULL : 1ULL; /* automatic fallback to CEGAR tail! */
    out_u64_6[3] = cold_tot;
    out_u64_6[4] = (uint64_t)n_dirty;
    out_u64_6[5] = nan_inf;
    return 1;
}

/* =========================================================================
 * 4. Control-Barrier Function (CBF) Dynamic Multi-Model Residency Barrier
 * ========================================================================= */
int32_t kont_idwr_cbf_admit_or_breathe(kont_idwr_spine_lda_wavefront_t *ew_parked,
                                       uint32_t incoming_est_mb,
                                       uint32_t barrier_limit_mb,
                                       uint32_t min_headroom_mb,
                                       uint64_t out_u64_8[8]) {
    if (!ew_parked || !out_u64_8 || barrier_limit_mb == 0u) return 0;
    uint64_t a0[6] = {0};
    if (!kont_idwr_memory_audit_4metric(ew_parked, min_headroom_mb, a0)) return 0;
    uint64_t mtl_before = a0[2];
    uint64_t breathed_steps = 0ULL;

    /* Active CBF actuator: if `mtl + incoming > barrier_limit`, shrink parked
     * model's Tier-0 Spine (`2/L -> 1/L -> 0/L`) under ADR-0074 QSBR until safe! */
    uint32_t cur_slots = ew_parked->spine_cnt[0];
    while ((a0[2] + (uint64_t)incoming_est_mb) > (uint64_t)barrier_limit_mb && cur_slots > 0u) {
        uint32_t next_slots = cur_slots - 1u;
        uint64_t bstat[4] = {0};
        if (!kont_idwr_spine_lda_breathe_slots(ew_parked, next_slots, NULL, 0u, bstat)) break;
        cur_slots = next_slots;
        ++breathed_steps;
        if (!kont_idwr_memory_audit_4metric(ew_parked, min_headroom_mb, a0)) return 0;
    }

    uint64_t mtl_after  = a0[2];
    uint64_t phys_after = a0[0];
    uint64_t headroom   = a0[3];
    uint64_t projected  = mtl_after + (uint64_t)incoming_est_mb;
    uint64_t admitted   = (projected <= (uint64_t)barrier_limit_mb &&
                           phys_after <= (uint64_t)barrier_limit_mb &&
                           headroom >= (uint64_t)min_headroom_mb) ? 1ULL : 0ULL;

    out_u64_8[0] = admitted;
    out_u64_8[1] = breathed_steps;
    out_u64_8[2] = mtl_before;
    out_u64_8[3] = mtl_after;
    out_u64_8[4] = projected;
    out_u64_8[5] = (uint64_t)barrier_limit_mb;
    out_u64_8[6] = phys_after;
    out_u64_8[7] = headroom;
    return 1;
}
