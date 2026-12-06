/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-Backbone IDWR (Inline Decision-Wave Router) Pure C11 Reference Kernel
 * & Thermodynamic Silicon-Aware Wave Router (`csrc/core/idwr_router.c`).
 *
 * Implements `REQ-IDWR-1..5`:
 *   1. `kont_idwr_set_interact_decide_f32`: unpositioned bidirectional
 *      option-set self-attention + residual + shared scalar decision head +
 *      exact stable Softmax & normalized entropy concentration (`confidence`).
 *      Strict permutation equivariance across any sigma in S_K, `0 B`
 *      persistent KV, exact `96 B <= 128 B` result writeback.
 *   2. `kont_idwr_route_wave`: fuses semantic log-probabilities with live
 *      physical page-fault cost and Weaver burn budget, enforces `opt_0`
 *      Null-Option Collapse escape, dual-threshold hysteresis + SRFI-226
 *      clause lock, and emits/replays exact `8 B` `Audit0ULP` witness frames.
 */

#include "kont_idwr.h"
#include "kont_internal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define KONT_IDWR_STACK_MAX_DIM 256u

static float idwr_dot_f32(const float *a, const float *b, uint32_t n) {
    double acc = 0.0;
    for (uint32_t i = 0u; i < n; ++i) {
        acc += (double)a[i] * (double)b[i];
    }
    return (float)acc;
}

/* Linear projection y[d] = sum_j W[d * dim + j] * x[j] (row-major [dim, dim]). */
static void idwr_matvec_f32(const float *w, const float *x, float *y, uint32_t dim) {
    for (uint32_t r = 0u; r < dim; ++r) {
        y[r] = idwr_dot_f32(w + (size_t)r * (size_t)dim, x, dim);
    }
}

int32_t kont_idwr_set_interact_decide_f32(const float *opt_h,
                                          const float *wq,
                                          const float *wk,
                                          const float *wv,
                                          const float *head_w,
                                          float head_b,
                                          uint32_t num_options,
                                          uint32_t dim,
                                          kont_idwr_result_t *out_res) {
    if (opt_h == NULL || wq == NULL || wk == NULL || wv == NULL ||
        head_w == NULL || out_res == NULL || dim == 0u) {
        return 0;
    }
    if (!kont_idwr_primitive_admitted(num_options, 0u, (uint32_t)sizeof(kont_idwr_result_t))) {
        return 0;
    }
    memset(out_res, 0, sizeof(*out_res));

    /* Transient scratchpad freed before return (`0 B` persistent KV, REQ-IDWR-1). */
    size_t kd = (size_t)num_options * (size_t)dim;
    float stack_q[KONT_IDWR_MAX_OPTIONS * KONT_IDWR_STACK_MAX_DIM];
    float stack_k[KONT_IDWR_MAX_OPTIONS * KONT_IDWR_STACK_MAX_DIM];
    float stack_v[KONT_IDWR_MAX_OPTIONS * KONT_IDWR_STACK_MAX_DIM];
    float stack_ctx[KONT_IDWR_STACK_MAX_DIM];
    float *q_buf = stack_q;
    float *k_buf = stack_k;
    float *v_buf = stack_v;
    float *ctx_buf = stack_ctx;
    int heap_alloc = 0;

    if (dim > KONT_IDWR_STACK_MAX_DIM) {
        q_buf   = (float *)malloc(kd * sizeof(float));
        k_buf   = (float *)malloc(kd * sizeof(float));
        v_buf   = (float *)malloc(kd * sizeof(float));
        ctx_buf = (float *)malloc((size_t)dim * sizeof(float));
        if (q_buf == NULL || k_buf == NULL || v_buf == NULL || ctx_buf == NULL) {
            free(q_buf); free(k_buf); free(v_buf); free(ctx_buf);
            return 0;
        }
        heap_alloc = 1;
    }

    /* 1. Project each option independently (zero positional embedding -> S_K equivariant). */
    for (uint32_t i = 0u; i < num_options; ++i) {
        const float *hi = opt_h + (size_t)i * (size_t)dim;
        idwr_matvec_f32(wq, hi, q_buf + (size_t)i * (size_t)dim, dim);
        idwr_matvec_f32(wk, hi, k_buf + (size_t)i * (size_t)dim, dim);
        idwr_matvec_f32(wv, hi, v_buf + (size_t)i * (size_t)dim, dim);
    }

    /* 2. Unpositioned bidirectional option-set attention + residual + shared scalar head.
     *    Because attention weights sum over all j in [0..K-1] symmetrically, any
     *    permutation of input rows yields the exact same permuted logits (up to FP64
     *    associative rounding; accumulate in double for permutation stability). */
    double inv_sqrt_d = 1.0 / sqrt((double)dim);
    double logits[KONT_IDWR_MAX_OPTIONS];
    double max_logit = -1e300;

    for (uint32_t i = 0u; i < num_options; ++i) {
        const float *qi = q_buf + (size_t)i * (size_t)dim;
        double scores[KONT_IDWR_MAX_OPTIONS];
        double smax = -1e300;
        for (uint32_t j = 0u; j < num_options; ++j) {
            const float *kj = k_buf + (size_t)j * (size_t)dim;
            double dot = 0.0;
            for (uint32_t d = 0u; d < dim; ++d) {
                dot += (double)qi[d] * (double)kj[d];
            }
            scores[j] = dot * inv_sqrt_d;
            if (scores[j] > smax) {
                smax = scores[j];
            }
        }
        double denom = 0.0;
        double attn[KONT_IDWR_MAX_OPTIONS];
        for (uint32_t j = 0u; j < num_options; ++j) {
            attn[j] = exp(scores[j] - smax);
            denom += attn[j];
        }
        double inv_denom = (denom > 0.0) ? (1.0 / denom) : (1.0 / (double)num_options);
        for (uint32_t j = 0u; j < num_options; ++j) {
            attn[j] *= inv_denom;
        }

        /* Weighted sum of V_j + residual opt_h[i] -> shared scalar head projection. */
        const float *hi = opt_h + (size_t)i * (size_t)dim;
        for (uint32_t d = 0u; d < dim; ++d) {
            double s = (double)hi[d];
            for (uint32_t j = 0u; j < num_options; ++j) {
                s += attn[j] * (double)v_buf[(size_t)j * (size_t)dim + (size_t)d];
            }
            ctx_buf[d] = (float)s;
        }
        double z = (double)head_b;
        for (uint32_t d = 0u; d < dim; ++d) {
            z += (double)head_w[d] * (double)ctx_buf[d];
        }
        logits[i] = z;
        if (z > max_logit) {
            max_logit = z;
        }
    }

    /* 3. Stable Softmax + normalized entropy concentration `confidence in [0, 1]`. */
    double sum_exp = 0.0;
    double p64[KONT_IDWR_MAX_OPTIONS];
    for (uint32_t i = 0u; i < num_options; ++i) {
        p64[i] = exp(logits[i] - max_logit);
        sum_exp += p64[i];
    }
    double inv_sum = (sum_exp > 0.0) ? (1.0 / sum_exp) : (1.0 / (double)num_options);
    double entropy = 0.0;
    uint32_t best = 0u;
    double best_p = -1.0;

    for (uint32_t i = 0u; i < num_options; ++i) {
        double p = p64[i] * inv_sum;
        out_res->probs[i] = (float)p;
        if (p > 1e-12) {
            entropy -= p * log(p);
        }
        if (p > best_p) {
            best_p = p;
            best = i;
        }
    }

    double max_ent = log((double)num_options);
    double conf = (max_ent > 0.0) ? (1.0 - entropy / max_ent) : 1.0;
    if (conf < 0.0) conf = 0.0;
    if (conf > 1.0) conf = 1.0;

    out_res->confidence  = (float)conf;
    out_res->chosen_slot = best;
    out_res->num_options = num_options;
    out_res->flags       = KONT_IDWR_FLAG_AUDIT_0ULP;

    if (heap_alloc) {
        free(q_buf); free(k_buf); free(v_buf); free(ctx_buf);
    }
    return 1;
}

int32_t kont_idwr_route_wave(const kont_idwr_result_t *res,
                             const float *fault_costs,
                             const float *burn_costs,
                             const uint8_t *action_profiles,
                             float lambda_fault,
                             float lambda_burn,
                             uint32_t tau_escape_milli,
                             uint32_t tau_up_milli,
                             uint32_t tau_down_milli,
                             uint32_t clause_open,
                             uint32_t cur_profile,
                             uint32_t range_offset,
                             uint32_t audit_0ulp,
                             uint32_t replay_mode,
                             uint64_t recorded_witness_u64,
                             uint32_t *out_chosen_action,
                             uint32_t *out_next_profile,
                             uint64_t *out_witness_u64) {
    if (res == NULL || action_profiles == NULL ||
        out_chosen_action == NULL || out_next_profile == NULL || out_witness_u64 == NULL) {
        return 0;
    }
    uint32_t k = res->num_options;
    if (!kont_idwr_primitive_admitted(k, 0u, (uint32_t)sizeof(kont_idwr_result_t))) {
        return 0;
    }
    if (tau_up_milli <= tau_down_milli) {
        return 0;
    }

    /* 1. Compute thermodynamic silicon-aware utility argmax across [0..K-1]. */
    uint32_t best_a = 0u;
    double best_u = -1e300;
    for (uint32_t i = 0u; i < k; ++i) {
        double p = (double)res->probs[i];
        double lp = log(p + 1e-7);
        double fc = (fault_costs != NULL) ? (double)fault_costs[i] : 0.0;
        double bc = (burn_costs  != NULL) ? (double)burn_costs[i]  : 0.0;
        double u = lp - (double)lambda_fault * fc - (double)lambda_burn * bc;
        if (u > best_u) {
            best_u = u;
            best_a = i;
        }
    }

    double cf = (double)res->confidence;
    if (cf < 0.0) cf = 0.0;
    if (cf > 1.0) cf = 1.0;
    uint32_t conf_milli = (uint32_t)(cf * 1000.0 + 0.5);
    uint8_t  conf_u8    = (uint8_t)(cf * 255.0 + 0.5);

    /* 2. Null-Option Collapse guard (REQ-IDWR-2) + Hysteresis & Clause Lock (REQ-IDWR-3). */
    uint32_t live_profile = cur_profile;
    uint8_t  trig         = KONT_IDWR_TRIG_NONE;
    uint8_t  wflags       = (audit_0ulp != 0u) ? (uint8_t)KONT_IDWR_FLAG_AUDIT_0ULP : 0u;

    if (kont_idwr_must_escape(1u, best_a, conf_milli, tau_escape_milli)) {
        live_profile = KONT_IDWR_PROFILE_BASE_35B;
        trig = (best_a == 0u) ? KONT_IDWR_TRIG_OPT0_ESCAPE : KONT_IDWR_TRIG_LOW_CONFIDENCE;
        wflags |= (uint8_t)KONT_IDWR_FLAG_ESCAPED_ABDUCTIVE;
    } else {
        uint32_t want = (uint32_t)action_profiles[best_a];
        if (kont_idwr_hysteresis_admitted(tau_up_milli, tau_down_milli,
                                          conf_milli, clause_open, cur_profile, want)) {
            live_profile = want;
            if (want != cur_profile) {
                trig = KONT_IDWR_TRIG_UTILITY_SHIFT;
            }
        } else {
            live_profile = cur_profile;
            trig = KONT_IDWR_TRIG_HYSTERESIS_HOLD;
            if (clause_open != 0u) {
                wflags |= (uint8_t)KONT_IDWR_FLAG_CLAUSE_LOCKED;
            }
        }
    }

    /* 3. `Audit0ULP` deterministic replay override (REQ-IDWR-4). */
    kont_idwr_witness_frame_t rec = kont_idwr_witness_unpack_u64(recorded_witness_u64);
    uint32_t eff_profile = kont_idwr_select_effective_profile(
        audit_0ulp, replay_mode, live_profile, (uint32_t)rec.profile_slot);
    if (audit_0ulp != 0u && replay_mode != 0u) {
        wflags |= (uint8_t)KONT_IDWR_FLAG_REPLAY_WITNESS;
    }

    kont_idwr_witness_frame_t wf;
    wf.range_offset  = range_offset;
    wf.profile_slot  = (uint8_t)(eff_profile & 0xFFu);
    wf.confidence_u8 = conf_u8;
    wf.trigger_tag   = trig;
    wf.flags         = wflags;

    *out_chosen_action = best_a;
    *out_next_profile  = eff_profile;
    *out_witness_u64   = kont_idwr_witness_pack_u64(wf);
    return 1;
}

int32_t kont_idwr_eval_early_exit(const kont_idwr_result_t *probe_res,
                                  uint32_t probe_layer,
                                  uint32_t total_layers,
                                  uint32_t tau_ee_milli,
                                  uint32_t tau_margin_milli,
                                  uint32_t brier_delta_milli,
                                  kont_idwr_early_exit_plan_t *out_plan) {
    if (probe_res == NULL || out_plan == NULL) return 0;
    uint32_t k = probe_res->num_options;
    if (!kont_idwr_primitive_admitted(k, 0u, (uint32_t)sizeof(kont_idwr_result_t))) return 0;
    if (probe_layer == 0u || probe_layer >= total_layers) return 0;

    /* Compute top1 - top2 probability margin (invariant under option permutation). */
    double top1 = -1.0, top2 = -1.0;
    for (uint32_t i = 0u; i < k; ++i) {
        double p = (double)probe_res->probs[i];
        if (p > top1) { top2 = top1; top1 = p; }
        else if (p > top2) { top2 = p; }
    }
    if (top2 < 0.0) top2 = 0.0;
    double margin = top1 - top2;
    if (margin < 0.0) margin = 0.0;
    if (margin > 1.0) margin = 1.0;
    uint32_t margin_milli = (uint32_t)(margin * 1000.0 + 0.5);

    double cf = (double)probe_res->confidence;
    if (cf < 0.0) cf = 0.0;
    if (cf > 1.0) cf = 1.0;
    uint32_t conf_milli = (uint32_t)(cf * 1000.0 + 0.5);

    out_plan->probe_layer  = probe_layer;
    out_plan->margin_milli = margin_milli;
    if (kont_idwr_early_exit_admitted(probe_layer, total_layers, probe_res->chosen_slot,
                                      conf_milli, tau_ee_milli, margin_milli,
                                      tau_margin_milli, brier_delta_milli)) {
        out_plan->status         = KONT_IDWR_EE_STATUS_EXIT_DONE;
        out_plan->next_ls        = probe_layer;
        out_plan->next_le        = probe_layer;
        out_plan->layers_skipped = total_layers - probe_layer;
    } else {
        out_plan->status = (probe_res->chosen_slot == 0u)
            ? KONT_IDWR_EE_STATUS_ESCAPE_FULL
            : KONT_IDWR_EE_STATUS_CONTINUE_SLICE;
        out_plan->next_ls        = kont_idwr_continuation_start_layer(probe_layer, total_layers);
        out_plan->next_le        = total_layers;
        out_plan->layers_skipped = 0u;
    }
    return 1;
}

int32_t kont_idwr_plan_prefetch(const kont_idwr_result_t *res,
                                uint32_t stage0_short_circuit,
                                uint32_t slab_already_warm,
                                uint32_t risk_score_milli,
                                uint32_t tau_risk_milli,
                                uint32_t tau_escape_milli,
                                uint32_t target_profile,
                                uint32_t requested_mb,
                                kont_idwr_prefetch_plan_t *out_plan) {
    if (res == NULL || out_plan == NULL) return 0;
    uint32_t k = res->num_options;
    if (!kont_idwr_primitive_admitted(k, 0u, (uint32_t)sizeof(kont_idwr_result_t))) return 0;

    double cf = (double)res->confidence;
    if (cf < 0.0) cf = 0.0;
    if (cf > 1.0) cf = 1.0;
    uint32_t conf_milli = (uint32_t)(cf * 1000.0 + 0.5);

    uint32_t clamped_mb = requested_mb;
    if (clamped_mb > KONT_IDWR_MAX_PREFETCH_MB) clamped_mb = KONT_IDWR_MAX_PREFETCH_MB;

    memset(out_plan, 0, sizeof(*out_plan));
    if (kont_idwr_prefetch_admitted(stage0_short_circuit, slab_already_warm,
                                    risk_score_milli, tau_risk_milli,
                                    res->chosen_slot, conf_milli,
                                    tau_escape_milli, clamped_mb)) {
        out_plan->issue_prefetch = 1u;
        out_plan->target_profile = target_profile;
        out_plan->prefetch_mb    = clamped_mb;
        if (res->chosen_slot == 0u) out_plan->reason_tag = 2u;
        else if (risk_score_milli >= tau_risk_milli) out_plan->reason_tag = 1u;
        else out_plan->reason_tag = 3u;
    }
    return 1;
}

int32_t kont_idwr_build_option_tree(const uint32_t *opt_lens,
                                    uint32_t num_options,
                                    kont_idwr_option_tree_t *out_tree) {
    if (opt_lens == NULL || out_tree == NULL) return 0;
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;

    uint32_t total = 0u;
    for (uint32_t k = 0u; k < num_options; ++k) {
        if (opt_lens[k] == 0u || opt_lens[k] > KONT_IDWR_MAX_TREE_NODES) return 0;
        total += opt_lens[k];
        if (total > KONT_IDWR_MAX_TREE_NODES) return 0;
    }

    memset(out_tree, 0, sizeof(*out_tree));
    out_tree->num_options           = num_options;
    out_tree->total_nodes           = total;
    out_tree->weight_reads_per_wave = 1u;
    out_tree->extra_prefix_kv_bytes = 0u;

    uint32_t cursor = 0u;
    uint32_t max_d  = 0u;
    uint64_t seen_union = 0ULL;
    uint32_t overlap = 0u;

    for (uint32_t k = 0u; k < num_options; ++k) {
        uint64_t branch_mask = 0ULL;
        for (uint32_t t = 0u; t < opt_lens[k]; ++t) {
            uint32_t idx = cursor++;
            uint64_t bit = (1ULL << idx);
            branch_mask |= bit;
            out_tree->parents[idx]       = (t == 0u) ? -1 : (int32_t)(idx - 1u);
            out_tree->depth[idx]         = t;
            out_tree->ancestor_mask[idx] = branch_mask;
            if (t > max_d) max_d = t;
            if (t + 1u == opt_lens[k]) out_tree->terminal_nodes[k] = idx;
        }
        if ((seen_union & branch_mask) != 0ULL) overlap++;
        seen_union |= branch_mask;
    }
    out_tree->max_depth = max_d;
    return kont_idwr_option_tree_admitted(num_options, total, 0u, 1u, overlap);
}

int32_t kont_idwr_eval_parasitic_halt_f32(const float *live_hidden,
                                          const float *probe_w,
                                          float probe_b,
                                          uint32_t dim,
                                          uint32_t tap_layer,
                                          uint32_t total_layers,
                                          uint32_t tau_halt_milli,
                                          uint32_t brier_delta_milli,
                                          uint32_t *out_halt_fire,
                                          uint32_t *out_halt_prob_milli) {
    if (live_hidden == NULL || probe_w == NULL ||
        out_halt_fire == NULL || out_halt_prob_milli == NULL || dim == 0u) {
        return 0;
    }
    uint32_t probe_bytes = (dim + 1u) * (uint32_t)sizeof(float);
    if (probe_bytes > KONT_IDWR_MAX_PARASITIC_PROBE_B) return 0;

    double z = (double)probe_b;
    for (uint32_t d = 0u; d < dim; ++d) {
        z += (double)live_hidden[d] * (double)probe_w[d];
    }
    double p = 1.0 / (1.0 + exp(-z));
    if (p < 0.0) p = 0.0;
    if (p > 1.0) p = 1.0;
    uint32_t pm = (uint32_t)(p * 1000.0 + 0.5);

    *out_halt_prob_milli = pm;
    *out_halt_fire = (uint32_t)kont_idwr_parasitic_probe_admitted(
        tap_layer, total_layers, probe_bytes, 0u, pm, tau_halt_milli, brier_delta_milli);
    return 1;
}

uint32_t kont_idwr_eval_brier_delta_milli(const float *ref_probs,
                                          const float *quant_probs,
                                          const uint32_t *labels,
                                          uint32_t n_samples,
                                          uint32_t num_options) {
    if (ref_probs == NULL || quant_probs == NULL || labels == NULL ||
        n_samples == 0u || num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) {
        return 1000u; /* Fail-closed maximal Brier penalty */
    }
    double b_ref = 0.0;
    double b_q   = 0.0;
    for (uint32_t s = 0u; s < n_samples; ++s) {
        uint32_t y = labels[s];
        const float *rp = ref_probs   + (size_t)s * (size_t)num_options;
        const float *qp = quant_probs + (size_t)s * (size_t)num_options;
        for (uint32_t k = 0u; k < num_options; ++k) {
            double target = (k == y) ? 1.0 : 0.0;
            double dr = (double)rp[k] - target;
            double dq = (double)qp[k] - target;
            b_ref += dr * dr;
            b_q   += dq * dq;
        }
    }
    double denom = (double)n_samples * (double)num_options;
    double delta = fabs((b_q - b_ref) / denom);
    if (delta > 1.0) delta = 1.0;
    return (uint32_t)(delta * 1000.0 + 0.5);
}

uint32_t kont_idwr_eval_top1_agree_milli(const float *ref_probs,
                                         const float *quant_probs,
                                         uint32_t n_samples,
                                         uint32_t num_options) {
    if (!ref_probs || !quant_probs || n_samples == 0u ||
        num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) {
        return 0u;
    }
    uint32_t agree = 0u;
    for (uint32_t s = 0u; s < n_samples; ++s) {
        const float *rp = ref_probs   + (size_t)s * num_options;
        const float *qp = quant_probs + (size_t)s * num_options;
        uint32_t br = 0u, bq = 0u;
        for (uint32_t k = 1u; k < num_options; ++k) {
            if (rp[k] > rp[br]) br = k;
            if (qp[k] > qp[bq]) bq = k;
        }
        if (br == bq) agree++;
    }
    return (uint32_t)(((double)agree * 1000.0) / (double)n_samples + 0.5);
}

int32_t kont_idwr_govern_5lane(uint32_t host_pressure,
                               uint32_t risk_score_milli,
                               uint32_t mmap_fault_milli,
                               uint32_t option_tree_nodes,
                               uint32_t stage0_short_circuit,
                               uint32_t slab_already_warm,
                               uint32_t amx_lane_cap,
                               uint32_t lookahead_mb_cap,
                               kont_idwr_5lane_gov_t *out_gov) {
    if (out_gov == NULL) return 0;
    memset(out_gov, 0, sizeof(*out_gov));

    uint32_t st_cap = option_tree_nodes;
    if (st_cap < KONT_IDWR_MIN_OPTIONS)    st_cap = KONT_IDWR_MIN_OPTIONS;
    if (st_cap > KONT_IDWR_MAX_TREE_NODES) st_cap = KONT_IDWR_MAX_TREE_NODES;

    if (host_pressure >= 2u) {
        /* Fail-closed critical host pressure collapse (REQ-IDWR-9 + Phase 38/39). */
        out_gov->amx_prefill_chunk = KONT_IDWR_AMX_CHUNK_MIN;
        out_gov->spec_tree_cap     = (st_cap > 16u) ? 16u : st_cap;
        out_gov->prefetch_mb       = 0u;
        out_gov->collapsed         = 1u;
        out_gov->target_profile    = KONT_IDWR_PROFILE_SPEC_3B;
        return kont_idwr_5lane_gov_admitted(host_pressure, out_gov->amx_prefill_chunk,
                                            out_gov->spec_tree_cap, out_gov->prefetch_mb);
    }

    uint32_t chunk = amx_lane_cap;
    if (chunk < KONT_IDWR_AMX_CHUNK_MIN) chunk = KONT_IDWR_AMX_CHUNK_MIN;
    if (chunk > KONT_IDWR_AMX_CHUNK_MAX) chunk = KONT_IDWR_AMX_CHUNK_MAX;
    /* Dampen AMX chunk under elevated mmap fault pressure to avoid swap thrashing. */
    if (mmap_fault_milli >= 600u && chunk > 64u) chunk = 64u;
    else if (mmap_fault_milli >= 300u && chunk > 128u) chunk = 128u;

    uint32_t pf_mb = 0u;
    if (stage0_short_circuit == 0u && slab_already_warm == 0u && risk_score_milli >= 600u) {
        pf_mb = lookahead_mb_cap;
        if (pf_mb > KONT_IDWR_MAX_PREFETCH_MB) pf_mb = KONT_IDWR_MAX_PREFETCH_MB;
    }

    out_gov->amx_prefill_chunk = chunk;
    out_gov->spec_tree_cap     = st_cap;
    out_gov->prefetch_mb       = pf_mb;
    out_gov->collapsed         = 0u;
    out_gov->target_profile    = (risk_score_milli >= 750u)
        ? KONT_IDWR_PROFILE_BASE_35B
        : KONT_IDWR_PROFILE_OPENJEV_4B;
    return kont_idwr_5lane_gov_admitted(host_pressure, out_gov->amx_prefill_chunk,
                                        out_gov->spec_tree_cap, out_gov->prefetch_mb);
}

int32_t kont_idwr_bind_spec_tree_batch_ctx(void *batch_ctx_ptr,
                                           const kont_idwr_option_tree_t *tree,
                                           uint32_t base_pos) {
    if (batch_ctx_ptr == NULL || tree == NULL) return 0;
    if (!kont_idwr_option_tree_admitted(tree->num_options, tree->total_nodes,
                                        tree->extra_prefix_kv_bytes,
                                        tree->weight_reads_per_wave, 0u)) {
        return 0;
    }
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)batch_ctx_ptr;
    bc->spec_tree_active    = 1;
    bc->spec_tree_base_pos  = base_pos;
    bc->spec_tree_max_depth = tree->max_depth;
    for (uint32_t i = 0u; i < tree->total_nodes && i < KONT_IDWR_MAX_TREE_NODES; ++i) {
        bc->spec_tree_parent[i]        = tree->parents[i];
        bc->spec_tree_depth[i]         = tree->depth[i];
        bc->spec_tree_ancestor_mask[i] = tree->ancestor_mask[i];
    }
    return 1;
}

void kont_idwr_unbind_spec_tree_batch_ctx(void *batch_ctx_ptr) {
    if (batch_ctx_ptr == NULL) return;
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)batch_ctx_ptr;
    bc->spec_tree_active    = 0;
    bc->spec_tree_max_depth = 0u;
}

int32_t kont_idwr_apply_slice_to_batch_ctx(void *batch_ctx_ptr,
                                           uint32_t layer_start,
                                           uint32_t layer_end,
                                           uint32_t exit_logits) {
    if (batch_ctx_ptr == NULL || layer_start >= layer_end) return 0;
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)batch_ctx_ptr;
    bc->layer_slice_start = layer_start;
    bc->layer_slice_end   = layer_end;
    bc->layer_slice_flags = ((layer_start == 0u) ? KONT_SLICE_ENTRY_EMBED : KONT_SLICE_ENTRY_LOAD_X) |
                            KONT_SLICE_KEEP_GPU_X |
                            (exit_logits ? KONT_SLICE_EXIT_LOGITS : 0u);
    return 1;
}

int32_t kont_idwr_fold_wv_head_f32(const float *wv,
                                   const float *head_w,
                                   uint32_t dim,
                                   float *out_wv_eff) {
    if (wv == NULL || head_w == NULL || out_wv_eff == NULL || dim == 0u) return 0;
    for (uint32_t d = 0u; d < dim; ++d) {
        double acc = 0.0;
        for (uint32_t o = 0u; o < dim; ++o) {
            acc += (double)wv[(size_t)o * dim + d] * (double)head_w[o];
        }
        out_wv_eff[d] = (float)acc;
    }
    return 1;
}

int32_t kont_idwr_fused_gather_decide_f32(const float *buf_x,
                                          uint32_t batch_rows,
                                          const uint32_t *terminal_nodes,
                                          const float *wqt,
                                          const float *wkt,
                                          const float *head_w,
                                          const float *wv_eff,
                                          float head_b,
                                          uint32_t num_options,
                                          uint32_t dim,
                                          uint32_t proj_dim,
                                          kont_idwr_result_t *out_res) {
    if (!buf_x || !terminal_nodes || !wqt || !wkt || !head_w || !wv_eff || !out_res) return 0;
    if (dim == 0u || proj_dim == 0u || proj_dim > 256u) return 0;
    uint32_t max_row = 0u;
    for (uint32_t i = 0u; i < num_options && i < KONT_IDWR_MAX_OPTIONS; ++i) {
        if (terminal_nodes[i] > max_row) max_row = terminal_nodes[i];
    }
    if (!kont_idwr_fused_gather_admitted(num_options, max_row, batch_rows, 0u, 0u, 6880u)) return 0;

    double q_mat[KONT_IDWR_MAX_OPTIONS * 256u];
    double k_mat[KONT_IDWR_MAX_OPTIONS * 256u];
    double s_vec[KONT_IDWR_MAX_OPTIONS];
    double u_vec[KONT_IDWR_MAX_OPTIONS];

    for (uint32_t i = 0u; i < num_options; ++i) {
        const float *hi = buf_x + (size_t)terminal_nodes[i] * dim;
        double sv = 0.0, uv = 0.0;
        for (uint32_t d = 0u; d < dim; ++d) {
            double x = (double)hi[d];
            sv += x * (double)head_w[d];
            uv += x * (double)wv_eff[d];
        }
        s_vec[i] = sv;
        u_vec[i] = uv;
        for (uint32_t r = 0u; r < proj_dim; ++r) {
            double qv = 0.0, kv = 0.0;
            for (uint32_t d = 0u; d < dim; ++d) {
                double x = (double)hi[d];
                qv += x * (double)wqt[(size_t)d * proj_dim + r];
                kv += x * (double)wkt[(size_t)d * proj_dim + r];
            }
            q_mat[i * proj_dim + r] = qv;
            k_mat[i * proj_dim + r] = kv;
        }
    }

    double inv_sqrt_r = 1.0 / sqrt((double)proj_dim);
    double logits[KONT_IDWR_MAX_OPTIONS];
    double max_l = -1e300;
    for (uint32_t i = 0u; i < num_options; ++i) {
        double sc[KONT_IDWR_MAX_OPTIONS];
        double smax = -1e300;
        for (uint32_t j = 0u; j < num_options; ++j) {
            double acc = 0.0;
            for (uint32_t r = 0u; r < proj_dim; ++r) {
                acc += q_mat[i * proj_dim + r] * k_mat[j * proj_dim + r];
            }
            sc[j] = acc * inv_sqrt_r;
            if (sc[j] > smax) smax = sc[j];
        }
        double denom = 0.0, wu = 0.0;
        for (uint32_t j = 0u; j < num_options; ++j) {
            double ex = exp(sc[j] - smax);
            denom += ex;
            wu += ex * u_vec[j];
        }
        double inv_d = (denom > 0.0) ? (1.0 / denom) : (1.0 / (double)num_options);
        logits[i] = (double)head_b + s_vec[i] + wu * inv_d;
        if (logits[i] > max_l) max_l = logits[i];
    }

    memset(out_res, 0, sizeof(*out_res));
    double sum_e = 0.0;
    double exps[KONT_IDWR_MAX_OPTIONS];
    for (uint32_t i = 0u; i < num_options; ++i) {
        exps[i] = exp(logits[i] - max_l);
        sum_e += exps[i];
    }
    double inv_s = (sum_e > 0.0) ? (1.0 / sum_e) : (1.0 / (double)num_options);
    double ent = 0.0, best_p = -1.0;
    uint32_t best_slot = 0u;
    for (uint32_t i = 0u; i < num_options; ++i) {
        double p = exps[i] * inv_s;
        out_res->probs[i] = (float)p;
        if (p > 1e-12) ent -= p * log(p);
        if (p > best_p) { best_p = p; best_slot = i; }
    }
    double max_ent = log((double)num_options);
    double conf = (max_ent > 0.0) ? (1.0 - ent / max_ent) : 1.0;
    if (conf < 0.0) conf = 0.0;
    if (conf > 1.0) conf = 1.0;
    out_res->confidence  = (float)conf;
    out_res->chosen_slot = best_slot;
    out_res->num_options = num_options;
    out_res->flags       = 1u;
    return 1;
}
