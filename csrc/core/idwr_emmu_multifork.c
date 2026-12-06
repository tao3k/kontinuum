/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 12/13: EMMU Multi-Decision Batched `Multi-Fork` & Selective-Compaction
 * Adaptive Depth Cascade (`csrc/core/idwr_emmu_multifork.c`).
 *   - Evaluates M concurrent independent decision trees (1 <= M <= 8, <= 64 branches)
 *     over ONE shared EMMU Scope (`max_ssm_slots = 1`) in ONE backbone weight scan
 *     and ONE 8-simdgroup SRAM-tiled prefix KV read, enforcing full EMMU P-core gates.
 *   - Phase 13 Selective-Compaction Adaptive Depth Cascade (`decide_multi_adaptive`):
 *     runs Stage 1 `L = 0..early_exit_layer` on all M trees, resolves high-confidence
 *     trees immediately via `REQ-IDWR-6`, then dynamically compacts `bc->X` to ONLY
 *     the unresolved hard trees and resumes losslessly at `L = early_exit_layer..n_layers`
 *     (`KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X`) with 0-ULP exact parity!
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"
#include "kont_backend.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* Internal accessors exposed by `idwr_openjev_session.c`. */
int32_t kont_idwr_emmu_scope_inspect_internal(const kont_idwr_emmu_scope_t *scope,
                                              const kont_model_t **out_model,
                                              kont_arena_t **out_arena,
                                              kont_seq_t **out_seq,
                                              kont_emmu_arena_t **out_emmu,
                                              uint32_t *out_slot,
                                              uint32_t *out_domain,
                                              uint32_t *out_len,
                                              uint32_t *out_published,
                                              uint8_t out_h_spine[32],
                                              uint8_t out_ghost_sig[16]);
int32_t kont_idwr_emmu_scope_exec_handles_internal(kont_idwr_emmu_scope_t *scope,
                                                   struct kont_engine **out_eng,
                                                   struct kont_batch_ctx **out_bc,
                                                   kont_metal_openjev_head_t **out_mhead,
                                                   const kont_openjev_head_t **out_cpu_head,
                                                   const float **out_last_h,
                                                   kont_emmu_virt_cap_t **out_cap,
                                                   int32_t *out_det);

static double mf_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint32_t mf_count_gqa_slots(const kont_model_t *m) {
    if (!m) return 0u;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return m->n_layers;
    uint32_t n = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) ++n;
    }
    return n;
}

static int mf_ensure_spec_tree_kv(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t n_nodes) {
    if (!bc || !m || n_nodes == 0u) return 0;
    uint32_t n_gqa = mf_count_gqa_slots(m);
    if (n_gqa == 0u) return 1;
    size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kont_model_kv_dtype(m));
    size_t need = (size_t)n_gqa * (size_t)n_nodes * slot_b;
    if (need == 0u || (bc->spec_tree_kv_buf && bc->spec_tree_kv_cap_bytes >= need)) return 1;
    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps > 0) ? (size_t)ps : 16384u;
    size_t alloc_b = (need + page_sz - 1u) & ~(page_sz - 1u);
    void *p = NULL;
    if (posix_memalign(&p, page_sz, alloc_b) != 0 || !p) return 0;
    memset(p, 0, alloc_b);
    free(bc->spec_tree_kv_buf);
    bc->spec_tree_kv_buf = (uint8_t *)p;
    bc->spec_tree_kv_cap_bytes = alloc_b;
    return 1;
}

static float mf_probe_temp(float temp, uint32_t l_probe, uint32_t n_layers) {
    if (l_probe == 0u || l_probe >= n_layers) return temp;
    float r = (float)l_probe / (float)n_layers;
    float sc = r * r * r;
    if (sc < 0.15f) sc = 0.15f;
    return temp * sc;
}

static int mf_tree_resolved(const kont_idwr_result_t *res, uint32_t l_probe, uint32_t n_layers,
                            uint32_t tau_ee_milli, uint32_t tau_margin_milli) {
    if (l_probe == 0u || l_probe >= n_layers) return 1;
    kont_idwr_early_exit_plan_t ee;
    if (!kont_idwr_eval_early_exit(res, l_probe, n_layers, tau_ee_milli, tau_margin_milli, 8u, &ee)) return 0;
    return (ee.status == KONT_IDWR_EE_STATUS_EXIT_DONE) ? 1 : 0;
}

static int mf_score_head(kont_metal_openjev_head_t *mhead, const kont_openjev_head_t *cpu_head,
                         const float *qh, const float *oh, uint32_t K, float temp,
                         kont_idwr_result_t *out_res, double *io_gpu_us) {
    if (mhead) {
        double gpu_us = 0.0;
        if (!kont_metal_openjev_head_eval(mhead, qh, oh, K, temp, 1u, out_res, &gpu_us)) return 0;
        if (io_gpu_us) *io_gpu_us += gpu_us;
        return 1;
    }
    double t0 = mf_now_us();
    int ok = kont_openjev_head_eval_f32(cpu_head, qh, oh, K, temp, out_res);
    if (io_gpu_us) *io_gpu_us += (mf_now_us() - t0);
    return ok;
}

static int mf_exec_slice(kont_engine_t *eng, kont_batch_ctx_t *bc, uint32_t total_nodes,
                         uint32_t ls, uint32_t le, uint32_t flags, int32_t det, double *io_bb_us) {
    bc->cur_batch = total_nodes;
    bc->spec_tree_active = 1;
    bc->fork_star_active = 1u;
    bc->spec_ssm_capture = kont_ssm_pack_capture(2, 0u);
    kont_batch_set_layer_slice_plan(bc, ls, le, flags);
    double t0 = mf_now_us();
    int ok = (kont_engine_batch_exec(eng, bc, det, 0) == (int32_t)total_nodes);
    if (io_bb_us) *io_bb_us += (mf_now_us() - t0);
    bc->spec_tree_active = 0;
    bc->spec_ssm_capture = 0;
    bc->fork_star_active = 0u;
    return ok;
}

int32_t kont_idwr_emmu_scope_decide_multi_adaptive(kont_idwr_emmu_scope_t *scope,
                                                   uint32_t req_weaver_domain,
                                                   uint32_t n_trees,
                                                   const int32_t *q_tokens_flat,
                                                   const uint32_t *q_lens,
                                                   const int32_t *opt_tokens_flat,
                                                   const uint32_t *opt_lens_flat,
                                                   const uint32_t *opt_counts,
                                                   uint32_t early_exit_layer,
                                                   uint32_t tau_ee_milli,
                                                   uint32_t tau_margin_milli,
                                                   float temperature,
                                                   kont_idwr_result_t *out_results,
                                                   kont_idwr_wave_stats_t *out_stats) {
    if (!scope || n_trees == 0u || n_trees > KONT_IDWR_MAX_MULTI_TREES) return 0;
    if (!q_lens || !opt_tokens_flat || !opt_lens_flat || !opt_counts || !out_results) return 0;

    const kont_model_t *m = NULL;
    kont_arena_t *arena = NULL;
    kont_seq_t *seq = NULL;
    kont_emmu_arena_t *emmu = NULL;
    uint32_t emmu_slot = 0u, dom = 0u, scope_len = 0u, published = 0u;
    uint8_t h_spine[32], ghost_sig[16];
    if (!kont_idwr_emmu_scope_inspect_internal(scope, &m, &arena, &seq, &emmu,
                                               &emmu_slot, &dom, &scope_len, &published,
                                               h_spine, ghost_sig)) return 0;
    if (!published || scope_len == 0u) return 0;

    struct kont_engine *eng = NULL;
    struct kont_batch_ctx *bc = NULL;
    kont_metal_openjev_head_t *mhead = NULL;
    const kont_openjev_head_t *cpu_head = NULL;
    const float *last_h = NULL;
    kont_emmu_virt_cap_t *virt_cap = NULL;
    int32_t det = 0;
    if (!kont_idwr_emmu_scope_exec_handles_internal(scope, &eng, &bc, &mhead, &cpu_head,
                                                    &last_h, &virt_cap, &det)) return 0;

    /* P-core fail-closed EMMU security gates (Anti-Trap + Seqlock + Tenant + SRFI-226 Cap). */
    if (kont_emmu_firewall_is_quarantined(emmu)) return 0;
    kont_emmu_read_snap_t snap;
    if (!kont_emmu_pcore_read_slot(emmu, emmu_slot, req_weaver_domain, 16u, &snap)) return 0;
    if (memcmp(snap.read_slot.h_spine, h_spine, 32u) != 0) return 0;
    uint32_t cur_phase = 0u;
    if (!kont_emmu_cap_resume(emmu, virt_cap, &cur_phase)) return 0;
    if (cur_phase == KONT_EMMU_PHASE_FREE || cur_phase == KONT_EMMU_PHASE_SYMBOLIC) return 0;

    /* Per-tree LCOP factorization and bounds validation. */
    uint32_t q_base[KONT_IDWR_MAX_MULTI_TREES];
    uint32_t opt_idx_base[KONT_IDWR_MAX_MULTI_TREES];
    uint32_t opt_tok_off[KONT_IDWR_MAX_MULTI_BRANCHES];
    uint32_t lcop[KONT_IDWR_MAX_MULTI_TREES];
    uint32_t q_lcop_len[KONT_IDWR_MAX_MULTI_TREES];
    uint32_t total_q_toks = 0u, total_opt_cnt = 0u, total_opt_toks = 0u;
    uint32_t total_trunk_len = 0u, total_branch_len = 0u, lcop_saved = 0u;

    for (uint32_t t = 0u; t < n_trees; ++t) {
        uint32_t K = opt_counts[t];
        if (K < KONT_IDWR_MIN_OPTIONS || K > KONT_IDWR_MAX_OPTIONS) return 0;
        if (total_opt_cnt + K > KONT_IDWR_MAX_MULTI_BRANCHES) return 0;
        if (q_lens[t] > 0u && !q_tokens_flat) return 0;
        q_base[t] = total_q_toks;
        total_q_toks += q_lens[t];
        opt_idx_base[t] = total_opt_cnt;
        uint32_t min_len = UINT32_MAX;
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t ol = opt_lens_flat[total_opt_cnt + k];
            if (ol == 0u) return 0;
            opt_tok_off[total_opt_cnt + k] = total_opt_toks;
            if (ol < min_len) min_len = ol;
            total_opt_toks += ol;
        }
        uint32_t lp = 0u;
        if (min_len > 1u) {
            while (lp + 1u < min_len) {
                int32_t ref_tok = opt_tokens_flat[opt_tok_off[total_opt_cnt] + lp];
                int all_eq = 1;
                for (uint32_t k = 1u; k < K; ++k) {
                    if (opt_tokens_flat[opt_tok_off[total_opt_cnt + k] + lp] != ref_tok) {
                        all_eq = 0; break;
                    }
                }
                if (!all_eq) break;
                ++lp;
            }
        }
        lcop[t] = lp;
        lcop_saved += lp * (K - 1u);
        q_lcop_len[t] = q_lens[t] + lp;
        total_trunk_len += q_lcop_len[t];
        for (uint32_t k = 0u; k < K; ++k) {
            total_branch_len += (opt_lens_flat[total_opt_cnt + k] - lp);
        }
        total_opt_cnt += K;
    }

    const uint32_t total_nodes = total_trunk_len + total_branch_len;
    const uint32_t n_layers = m->n_layers;
    const uint32_t first_le = (early_exit_layer > 0u && early_exit_layer < n_layers)
                              ? early_exit_layer : n_layers;
    const int can_multi_fork = (kont_engine_backend_id(eng) == (int32_t)KONT_BACKEND_METAL &&
                                m->ssm_decoupled_pool != 0u &&
                                total_nodes <= bc->max_batch);

    /* Fallback to sequential EMMU Scope decides on CPU backend or oversized batch. */
    if (!can_multi_fork) {
        kont_idwr_wave_stats_t acc;
        memset(&acc, 0, sizeof(acc));
        double t0 = mf_now_us();
        for (uint32_t t = 0u; t < n_trees; ++t) {
            uint32_t ob = opt_idx_base[t];
            kont_idwr_wave_stats_t sub;
            if (!kont_idwr_emmu_scope_decide(scope, req_weaver_domain,
                                             q_tokens_flat ? (q_tokens_flat + q_base[t]) : NULL,
                                             q_lens[t],
                                             opt_tokens_flat + opt_tok_off[ob],
                                             opt_lens_flat + ob,
                                             opt_counts[t], early_exit_layer, tau_ee_milli, tau_margin_milli,
                                             temperature, &out_results[t], &sub)) return 0;
            acc.backbone_us += sub.backbone_us;
            acc.head_gpu_us += sub.head_gpu_us;
            acc.lcop_tokens_saved += sub.lcop_tokens_saved;
            acc.ssm_clones_saved += sub.ssm_clones_saved;
            acc.ssm_bytes_saved += sub.ssm_bytes_saved;
            acc.layers_ran = sub.layers_ran;
            acc.path_kind = sub.path_kind;
        }
        acc.total_us = mf_now_us() - t0;
        if (out_stats) *out_stats = acc;
        return 1;
    }

    kont_idwr_wave_stats_t st;
    memset(&st, 0, sizeof(st));
    st.lcop_tokens_saved = lcop_saved;
    double t_all0 = mf_now_us();

    uint32_t ring_rows = (m->ssm_n_layers > 0u && n_trees > m->ssm_n_layers)
                         ? ((n_trees + m->ssm_n_layers - 1u) / m->ssm_n_layers) : 1u;
    if (!mf_ensure_spec_tree_kv(bc, m, total_nodes)) return 0;
    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
        !kont_batch_ensure_spec_ssm_ring(bc, m, ring_rows)) return 0;

    kont_batch_reset(bc);
    uint32_t orig_trunk_off[KONT_IDWR_MAX_MULTI_TREES + 1u];
    uint32_t orig_branch_off[KONT_IDWR_MAX_MULTI_BRANCHES + 1u];
    uint32_t q_term_node[KONT_IDWR_MAX_MULTI_TREES];
    uint32_t opt_term_node[KONT_IDWR_MAX_MULTI_BRANCHES];
    uint32_t idx = 0u, max_depth = 0u;

    /* Pack all M trunks contiguously at rows [0 .. total_trunk_len). */
    orig_trunk_off[0] = 0u;
    bc->fork_star_trunk_off[0] = 0u;
    for (uint32_t t = 0u; t < n_trees; ++t) {
        uint32_t ob = opt_idx_base[t];
        q_term_node[t] = UINT32_MAX;
        for (uint32_t i = 0u; i < q_lcop_len[t]; ++i) {
            int32_t tok = (i < q_lens[t])
                          ? q_tokens_flat[q_base[t] + i]
                          : opt_tokens_flat[opt_tok_off[ob] + (i - q_lens[t])];
            bc->seqs[idx] = seq;
            bc->positions[idx] = scope_len + i;
            bc->in_tokens[idx] = tok;
            bc->masks[idx] = NULL;
            bc->want_logits[idx] = 0u;
            if (i + 1u == q_lens[t]) q_term_node[t] = idx;
            if (i > max_depth) max_depth = i;
            ++idx;
        }
        orig_trunk_off[t + 1u] = idx;
        bc->fork_star_trunk_off[t + 1u] = idx;
    }

    /* Pack all K_tot branches contiguously at rows [total_trunk_len .. total_nodes). */
    uint32_t b_idx = 0u;
    orig_branch_off[0] = idx;
    bc->fork_star_branch_off[0] = idx;
    for (uint32_t t = 0u; t < n_trees; ++t) {
        uint32_t ob = opt_idx_base[t], K = opt_counts[t], lp = lcop[t];
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t slen = opt_lens_flat[ob + k] - lp;
            for (uint32_t j = 0u; j < slen; ++j) {
                uint32_t dep = q_lcop_len[t] + j;
                bc->seqs[idx] = seq;
                bc->positions[idx] = scope_len + dep;
                bc->in_tokens[idx] = opt_tokens_flat[opt_tok_off[ob + k] + lp + j];
                bc->masks[idx] = NULL;
                bc->want_logits[idx] = 0u;
                if (dep > max_depth) max_depth = dep;
                if (j + 1u == slen) opt_term_node[b_idx] = idx;
                ++idx;
            }
            bc->fork_star_branch_tree[b_idx] = t;
            ++b_idx;
            orig_branch_off[b_idx] = idx;
            bc->fork_star_branch_off[b_idx] = idx;
        }
    }

    bc->spec_tree_base_pos = scope_len;
    bc->spec_tree_max_depth = max_depth;
    bc->fork_star_n_trees = n_trees;
    bc->fork_star_trunk_len = total_trunk_len;
    bc->fork_star_n_branches = total_opt_cnt;

    /* Stage 1: L = 0 .. first_le across all M trees. */
    int ok = mf_exec_slice(eng, bc, total_nodes, 0u, first_le,
                           KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X, det, &st.backbone_us);

    const uint32_t H = m->hidden_dim;
    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)KONT_IDWR_MAX_OPTIONS * (size_t)H * sizeof(float));
    if (!qh || !oh) ok = 0;

    float t_eval = (first_le < n_layers) ? mf_probe_temp(temperature, first_le, n_layers) : temperature;
    for (uint32_t t = 0u; ok && t < n_trees; ++t) {
        uint32_t ob = opt_idx_base[t], K = opt_counts[t];
        if (q_term_node[t] != UINT32_MAX) ok = kont_idwr_extract_normed_hidden(m, bc, q_term_node[t], qh);
        else memcpy(qh, last_h, (size_t)H * sizeof(float));
        for (uint32_t k = 0u; ok && k < K; ++k) {
            ok = kont_idwr_extract_normed_hidden(m, bc, opt_term_node[ob + k], oh + (size_t)k * H);
        }
        if (ok) ok = mf_score_head(mhead, cpu_head, qh, oh, K, t_eval, &out_results[t], &st.head_gpu_us);
    }

    /* Stage 2 (Phase 13 Selective Compaction): resume ONLY unresolved hard trees at [first_le..n_layers). */
    if (ok && first_le < n_layers) {
        uint32_t esc_trees[KONT_IDWR_MAX_MULTI_TREES];
        uint32_t n_esc = 0u;
        for (uint32_t t = 0u; t < n_trees; ++t) {
            if (!mf_tree_resolved(&out_results[t], first_le, n_layers, tau_ee_milli, tau_margin_milli)) {
                esc_trees[n_esc++] = t;
            }
        }
        if (n_esc == 0u) {
            st.layers_ran = first_le;
            st.early_exited = 1u;
        } else {
            /* Compute compacted row count & allocate temporary compact X buffer. */
            uint32_t cmp_nodes = 0u;
            for (uint32_t e = 0u; e < n_esc; ++e) {
                uint32_t t = esc_trees[e], ob = opt_idx_base[t], K = opt_counts[t];
                cmp_nodes += (orig_trunk_off[t + 1u] - orig_trunk_off[t]);
                for (uint32_t k = 0u; k < K; ++k) {
                    cmp_nodes += (orig_branch_off[ob + k + 1u] - orig_branch_off[ob + k]);
                }
            }
            float *cmp_X = (float *)malloc((size_t)cmp_nodes * (size_t)H * sizeof(float));
            if (!cmp_X) {
                ok = 0;
            } else {
                uint32_t eq_term[KONT_IDWR_MAX_MULTI_TREES];
                uint32_t eo_term[KONT_IDWR_MAX_MULTI_BRANCHES];
                uint32_t c_idx = 0u, c_max_dep = 0u;
                bc->fork_star_trunk_off[0] = 0u;
                for (uint32_t e = 0u; e < n_esc; ++e) {
                    uint32_t t = esc_trees[e];
                    uint32_t ts = orig_trunk_off[t], te = orig_trunk_off[t + 1u];
                    eq_term[e] = UINT32_MAX;
                    for (uint32_t r = ts; r < te; ++r) {
                        uint32_t i = r - ts;
                        memcpy(cmp_X + (size_t)c_idx * H, bc->X + (size_t)r * H, (size_t)H * sizeof(float));
                        bc->seqs[c_idx] = seq;
                        bc->positions[c_idx] = scope_len + i;
                        bc->in_tokens[c_idx] = 0;
                        bc->masks[c_idx] = NULL;
                        bc->want_logits[c_idx] = 0u;
                        if (r == q_term_node[t]) eq_term[e] = c_idx;
                        if (i > c_max_dep) c_max_dep = i;
                        ++c_idx;
                    }
                    bc->fork_star_trunk_off[e + 1u] = c_idx;
                }
                const uint32_t cmp_trunk_len = c_idx;
                uint32_t cb_idx = 0u;
                bc->fork_star_branch_off[0] = c_idx;
                for (uint32_t e = 0u; e < n_esc; ++e) {
                    uint32_t t = esc_trees[e], ob = opt_idx_base[t], K = opt_counts[t];
                    for (uint32_t k = 0u; k < K; ++k) {
                        uint32_t bs = orig_branch_off[ob + k], be = orig_branch_off[ob + k + 1u];
                        for (uint32_t r = bs; r < be; ++r) {
                            uint32_t dep = q_lcop_len[t] + (r - bs);
                            memcpy(cmp_X + (size_t)c_idx * H, bc->X + (size_t)r * H, (size_t)H * sizeof(float));
                            bc->seqs[c_idx] = seq;
                            bc->positions[c_idx] = scope_len + dep;
                            bc->in_tokens[c_idx] = 0;
                            bc->masks[c_idx] = NULL;
                            bc->want_logits[c_idx] = 0u;
                            if (dep > c_max_dep) c_max_dep = dep;
                            if (r == opt_term_node[ob + k]) eo_term[cb_idx] = c_idx;
                            ++c_idx;
                        }
                        bc->fork_star_branch_tree[cb_idx] = e;
                        ++cb_idx;
                        bc->fork_star_branch_off[cb_idx] = c_idx;
                    }
                }
                memcpy(bc->X, cmp_X, (size_t)cmp_nodes * (size_t)H * sizeof(float));
                free(cmp_X);

                bc->spec_tree_base_pos = scope_len;
                bc->spec_tree_max_depth = c_max_dep;
                bc->fork_star_n_trees = n_esc;
                bc->fork_star_trunk_len = cmp_trunk_len;
                bc->fork_star_n_branches = cb_idx;

                ok = mf_exec_slice(eng, bc, cmp_nodes, first_le, n_layers,
                                   KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X, det, &st.backbone_us);
                uint32_t eo_pos = 0u;
                for (uint32_t e = 0u; ok && e < n_esc; ++e) {
                    uint32_t t = esc_trees[e], K = opt_counts[t];
                    if (eq_term[e] != UINT32_MAX) ok = kont_idwr_extract_normed_hidden(m, bc, eq_term[e], qh);
                    else memcpy(qh, last_h, (size_t)H * sizeof(float));
                    for (uint32_t k = 0u; ok && k < K; ++k) {
                        ok = kont_idwr_extract_normed_hidden(m, bc, eo_term[eo_pos + k], oh + (size_t)k * H);
                    }
                    eo_pos += K;
                    if (ok) ok = mf_score_head(mhead, cpu_head, qh, oh, K, temperature, &out_results[t], &st.head_gpu_us);
                }
                st.layers_ran = n_layers;
                st.escalated_clean = n_esc; /* Records exact number of hard trees escalated to full L=32 */
                st.early_exited = (n_esc < n_trees) ? (n_trees - n_esc) : 0u;
            }
        }
    } else if (ok) {
        st.layers_ran = n_layers;
    }

    bc->fork_star_n_trees = 0u;
    free(qh);
    free(oh);

    st.path_kind = KONT_IDWR_WAVE_MULTI_FORK;
    st.ssm_clones_saved = total_opt_cnt + n_trees;
    st.ssm_bytes_saved = (uint64_t)st.ssm_clones_saved * (uint64_t)m->ssm_pool_slot_bytes;
    st.total_us = mf_now_us() - t_all0;

    if (ok) {
        kont_idwr_emmu_payload_plan_t adapt;
        (void)kont_idwr_emmu_adapt_payload_plan(scope, total_nodes, 0u, 0u, 0u, &adapt);
        uint32_t work_us = (uint32_t)(st.total_us > 1.0 ? st.total_us : 1.0);
        uint32_t state_b = (uint32_t)(adapt.gdn_active_bytes + adapt.attn_kv_bytes);
        (void)kont_emmu_ecore_pricing_sweep(emmu, emmu_slot,
                                            scope_len * 8u, work_us, state_b ? state_b : 1u, 1.0f, 0.25f);
    }
    if (out_stats) *out_stats = st;
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_decide_multi(kont_idwr_emmu_scope_t *scope,
                                          uint32_t req_weaver_domain,
                                          uint32_t n_trees,
                                          const int32_t *q_tokens_flat,
                                          const uint32_t *q_lens,
                                          const int32_t *opt_tokens_flat,
                                          const uint32_t *opt_lens_flat,
                                          const uint32_t *opt_counts,
                                          float temperature,
                                          kont_idwr_result_t *out_results,
                                          kont_idwr_wave_stats_t *out_stats) {
    return kont_idwr_emmu_scope_decide_multi_adaptive(scope, req_weaver_domain, n_trees,
                                                      q_tokens_flat, q_lens,
                                                      opt_tokens_flat, opt_lens_flat, opt_counts,
                                                      0u, 0u, 0u, temperature,
                                                      out_results, out_stats);
}
