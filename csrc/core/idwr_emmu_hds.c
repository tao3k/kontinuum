/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 14 (`EMMU-HDS`): Hierarchical `O(log K)` Epistemic Decision Tree Router
 * & Zero-Decode $S_K$-Equivariant Multi-Step Tree Search with CoW Scope Fork &
 * Stratified Cartridge Backtracking (`csrc/core/idwr_emmu_hds.c`, `< 350L`).
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double hds_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static int hds_pack_children(const kont_idwr_hier_node_t *nodes, uint32_t num_nodes,
                             uint32_t parent_idx,
                             const int32_t *opt0_toks, uint32_t n_opt0,
                             int32_t **io_buf, size_t *io_cap, size_t *io_pos,
                             uint32_t *out_lens, uint32_t *out_k) {
    if (parent_idx >= num_nodes) return 0;
    const kont_idwr_hier_node_t *pn = &nodes[parent_idx];
    if (pn->is_leaf || pn->num_children == 0u || pn->num_children > (KONT_IDWR_MAX_OPTIONS - 1u)) return 0;
    if (pn->first_child + pn->num_children > num_nodes) return 0;

    size_t need = (size_t)n_opt0;
    for (uint32_t i = 0u; i < pn->num_children; ++i) {
        const kont_idwr_hier_node_t *ch = &nodes[pn->first_child + i];
        if (!ch->label_tokens || ch->label_len == 0u) return 0;
        need += (size_t)ch->label_len;
    }
    if (*io_pos + need > *io_cap) {
        size_t ncap = (*io_cap == 0u) ? 4096u : (*io_cap * 2u);
        while (ncap < *io_pos + need) ncap *= 2u;
        int32_t *nb = (int32_t *)realloc(*io_buf, ncap * sizeof(int32_t));
        if (!nb) return 0;
        *io_buf = nb;
        *io_cap = ncap;
    }
    memcpy(*io_buf + *io_pos, opt0_toks, (size_t)n_opt0 * sizeof(int32_t));
    *io_pos += n_opt0;
    out_lens[0] = n_opt0;
    for (uint32_t i = 0u; i < pn->num_children; ++i) {
        const kont_idwr_hier_node_t *ch = &nodes[pn->first_child + i];
        memcpy(*io_buf + *io_pos, ch->label_tokens, (size_t)ch->label_len * sizeof(int32_t));
        *io_pos += ch->label_len;
        out_lens[1u + i] = ch->label_len;
    }
    *out_k = 1u + pn->num_children;
    return 1;
}

typedef struct {
    uint32_t node_idx;
    double   prior;
} hds_beam_entry_t;

int32_t kont_idwr_emmu_scope_decide_hier(kont_idwr_emmu_scope_t *scope,
                                         uint32_t req_weaver_domain,
                                         const int32_t *question_tokens,
                                         uint32_t n_question,
                                         const int32_t *opt0_escape_tokens,
                                         uint32_t n_opt0_escape,
                                         const kont_idwr_hier_node_t *nodes,
                                         uint32_t num_nodes,
                                         uint32_t root_idx,
                                         uint32_t tau_escape_internal_milli,
                                         uint32_t tau_beam_milli,
                                         uint32_t early_exit_layer,
                                         uint32_t tau_ee_milli,
                                         uint32_t tau_margin_milli,
                                         float temperature,
                                         kont_idwr_hier_result_t *out_res) {
    if (!scope || !opt0_escape_tokens || n_opt0_escape == 0u || !nodes || num_nodes == 0u || !out_res) return 0;
    if (root_idx >= num_nodes || nodes[root_idx].is_leaf) return 0;
    if (n_question > 0u && !question_tokens) return 0;

    const float tau_esc  = (tau_escape_internal_milli > 0u && tau_escape_internal_milli <= 1000u)
                           ? ((float)tau_escape_internal_milli * 0.001f) : 0.85f;
    const float tau_beam = (tau_beam_milli > 0u && tau_beam_milli <= 1000u)
                           ? ((float)tau_beam_milli * 0.001f) : 0.70f;

    kont_idwr_hier_result_t hr;
    memset(&hr, 0, sizeof(hr));
    hr.chosen_leaf_id = KONT_IDWR_HIER_ESCAPED_ID;
    double t_all0 = hds_now_us();

    hds_beam_entry_t beam[2];
    beam[0].node_idx = root_idx;
    beam[0].prior    = 1.0;
    uint32_t beam_w  = 1u;

    int32_t *opt_buf = NULL;
    size_t   opt_cap = 0u;
    int32_t *q_dup   = (n_question > 0u) ? (int32_t *)malloc((size_t)n_question * 2u * sizeof(int32_t)) : NULL;
    if (n_question > 0u && !q_dup) return 0;
    if (q_dup) {
        memcpy(q_dup, question_tokens, (size_t)n_question * sizeof(int32_t));
        memcpy(q_dup + n_question, question_tokens, (size_t)n_question * sizeof(int32_t));
    }

    int ok = 1;
    for (uint32_t depth = 0u; depth < 16u && ok; ++depth) {
        /* Pack children for all active beam nodes (1 or 2). */
        size_t opt_pos = 0u;
        uint32_t opt_lens[64];
        uint32_t opt_counts[2] = {0u, 0u};
        uint32_t lens_off = 0u;
        for (uint32_t b = 0u; b < beam_w; ++b) {
            uint32_t k_b = 0u;
            if (!hds_pack_children(nodes, num_nodes, beam[b].node_idx,
                                   opt0_escape_tokens, n_opt0_escape,
                                   &opt_buf, &opt_cap, &opt_pos,
                                   opt_lens + lens_off, &k_b)) { ok = 0; break; }
            opt_counts[b] = k_b;
            lens_off += k_b;
        }
        if (!ok) break;

        kont_idwr_result_t res[2];
        kont_idwr_wave_stats_t st;
        memset(&st, 0, sizeof(st));
        if (beam_w == 1u) {
            ok = kont_idwr_emmu_scope_decide(scope, req_weaver_domain,
                                             question_tokens, n_question,
                                             opt_buf, opt_lens, opt_counts[0],
                                             early_exit_layer, tau_ee_milli, tau_margin_milli,
                                             temperature, &res[0], &st);
        } else {
            uint32_t q_lens[2] = { n_question, n_question };
            ok = kont_idwr_emmu_scope_decide_multi_adaptive(scope, req_weaver_domain, 2u,
                                                            q_dup, q_lens,
                                                            opt_buf, opt_lens, opt_counts,
                                                            early_exit_layer, tau_ee_milli, tau_margin_milli,
                                                            temperature, res, &st);
        }
        if (!ok) break;

        hr.depth_traversed++;
        hr.nodes_expanded += beam_w;
        hr.backbone_us    += st.backbone_us;
        hr.head_gpu_us    += st.head_gpu_us;
        if (st.early_exited > 0u) hr.early_exits++;

        /* Compute joint posteriors across all children of active beam nodes. */
        double esc_mass = 0.0;
        uint32_t top1_node = UINT32_MAX, top2_node = UINT32_MAX;
        double top1_p = -1.0, top2_p = -1.0;
        int all_children_leaves = 1;

        for (uint32_t b = 0u; b < beam_w; ++b) {
            const kont_idwr_hier_node_t *pn = &nodes[beam[b].node_idx];
            esc_mass += beam[b].prior * (double)res[b].probs[0];
            for (uint32_t i = 0u; i < pn->num_children; ++i) {
                uint32_t cidx = pn->first_child + i;
                if (!nodes[cidx].is_leaf) all_children_leaves = 0;
                double pj = beam[b].prior * (double)res[b].probs[1u + i];
                if (pj > top1_p) {
                    top2_p = top1_p; top2_node = top1_node;
                    top1_p = pj;     top1_node = cidx;
                } else if (pj > top2_p) {
                    top2_p = pj;     top2_node = cidx;
                }
            }
        }

        if (all_children_leaves) {
            if (esc_mass > top1_p || top1_node == UINT32_MAX) {
                hr.chosen_leaf_id = KONT_IDWR_HIER_ESCAPED_ID;
                hr.escaped        = 1u;
                hr.joint_prob     = (float)esc_mass;
            } else {
                hr.chosen_leaf_id = nodes[top1_node].leaf_id;
                hr.escaped        = 0u;
                hr.joint_prob     = (float)top1_p;
            }
            break;
        }

        /* Internal level: high-confidence opt_0 short-circuits cleanly! */
        if (esc_mass >= (double)tau_esc && esc_mass > top1_p) {
            hr.chosen_leaf_id = KONT_IDWR_HIER_ESCAPED_ID;
            hr.escaped        = 1u;
            hr.joint_prob     = (float)esc_mass;
            break;
        }
        if (top1_node == UINT32_MAX) { ok = 0; break; }

        /* If top1 is already a leaf (ragged tree) and confident, return it directly. */
        if (nodes[top1_node].is_leaf && top1_p >= (double)tau_beam) {
            hr.chosen_leaf_id = nodes[top1_node].leaf_id;
            hr.escaped        = 0u;
            hr.joint_prob     = (float)top1_p;
            break;
        }

        /* Adaptive Beam-1 vs Beam-2 Multi-Fork expansion for next level! */
        if (top1_p >= (double)tau_beam || top2_node == UINT32_MAX || nodes[top2_node].is_leaf) {
            beam[0].node_idx = top1_node;
            beam[0].prior    = 1.0;
            beam_w = 1u;
        } else {
            double norm = top1_p + top2_p;
            if (norm < 1e-9) norm = 1.0;
            beam[0].node_idx = top1_node;
            beam[0].prior    = top1_p / norm;
            beam[1].node_idx = top2_node;
            beam[1].prior    = top2_p / norm;
            beam_w = 2u;
            hr.beam2_triggers++;
        }
    }

    free(opt_buf);
    free(q_dup);
    hr.total_us = hds_now_us() - t_all0;
    *out_res = hr;
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_search_step_fork(kont_idwr_emmu_scope_t *parent_scope,
                                        uint32_t req_weaver_domain,
                                        uint32_t child_emmu_slot,
                                        const int32_t *question_tokens,
                                        uint32_t n_question,
                                        const int32_t *cand_tokens_flat,
                                        const uint32_t *cand_lens,
                                        uint32_t num_candidates,
                                        const uint8_t child_ghost_sig[16],
                                        const char *opt_park_parent_cart_path,
                                        float temperature,
                                        kont_idwr_result_t *out_decision,
                                        kont_idwr_emmu_scope_t **out_winner_scope,
                                        kont_idwr_wave_stats_t *out_stats) {
    if (!parent_scope || !cand_tokens_flat || !cand_lens || !child_ghost_sig ||
        !out_decision || !out_winner_scope) return 0;
    if (num_candidates < KONT_IDWR_MIN_OPTIONS || num_candidates > KONT_IDWR_MAX_OPTIONS) return 0;
    *out_winner_scope = NULL;

    double t0 = hds_now_us();
    kont_idwr_wave_stats_t st;
    memset(&st, 0, sizeof(st));

    /* 1. Zero-Decode S_K-Equivariant Set-Interaction selection over K candidates (0 SSM clones!). */
    if (!kont_idwr_emmu_scope_decide(parent_scope, req_weaver_domain,
                                     question_tokens, n_question,
                                     cand_tokens_flat, cand_lens, num_candidates,
                                     0u, 0u, 0u, temperature, out_decision, &st)) return 0;

    /* 2. CoW-fork parent EMMU Scope and publish ONLY the winning candidate delta (4x-6x vs cold). */
    kont_idwr_emmu_scope_t *child = kont_idwr_emmu_scope_fork(parent_scope, child_emmu_slot);
    if (!child) return 0;

    uint32_t win = out_decision->chosen_slot;
    uint32_t off = 0u;
    for (uint32_t k = 0u; k < win; ++k) off += cand_lens[k];
    uint32_t delta_len = n_question + cand_lens[win];
    int32_t *delta_toks = (int32_t *)malloc((size_t)delta_len * sizeof(int32_t));
    if (!delta_toks) { kont_idwr_emmu_scope_close(child); return 0; }
    if (n_question > 0u) memcpy(delta_toks, question_tokens, (size_t)n_question * sizeof(int32_t));
    memcpy(delta_toks + n_question, cand_tokens_flat + off, (size_t)cand_lens[win] * sizeof(int32_t));

    uint8_t sig_buf[40];
    uint8_t parent_h[32];
    if (!kont_idwr_emmu_scope_h_spine(parent_scope, parent_h)) {
        free(delta_toks); kont_idwr_emmu_scope_close(child); return 0;
    }
    memcpy(sig_buf, parent_h, 32u);
    memcpy(sig_buf + 32u, &win, 4u);
    memcpy(sig_buf + 36u, &delta_len, 4u);

    int ok = kont_idwr_emmu_scope_publish(child, sig_buf, sizeof(sig_buf),
                                          delta_toks, delta_len, child_ghost_sig, 2u);
    free(delta_toks);
    if (!ok) { kont_idwr_emmu_scope_close(child); return 0; }

    /* 3. Optional Tier-3 Stratified Cartridge park of parent for ~60 ms instant backtracking! */
    if (opt_park_parent_cart_path && opt_park_parent_cart_path[0] != '\0') {
        kont_emmu_cart_stats_t cstats;
        if (!kont_idwr_emmu_scope_park_cartridge(parent_scope, opt_park_parent_cart_path,
                                                 16u, NULL, NULL, 1u, 1u, NULL, &cstats)) {
            kont_idwr_emmu_scope_close(child);
            return 0;
        }
    }

    *out_winner_scope = child;
    st.total_us = hds_now_us() - t0;
    if (out_stats) *out_stats = st;
    return 1;
}

/* =========================================================================
 * Phase 15: Tenant-Isolated & DRed-Safe `EMMU-MemTree` (`O(log M)` Recall)
 * ========================================================================= */
static uint32_t memtree_filter_rec(const kont_idwr_hier_node_t *src,
                                   const kont_idwr_memtree_guard_t *guards,
                                   uint32_t num_src, uint32_t idx, uint32_t req_dom,
                                   kont_idwr_hier_node_t *dst, uint32_t *dst_cnt,
                                   uint32_t *pruned_leaves) {
    if (idx >= num_src) return UINT32_MAX;
    const kont_idwr_hier_node_t *sn = &src[idx];
    const kont_idwr_memtree_guard_t *gd = &guards[idx];
    if (sn->is_leaf) {
        if (!kont_idwr_memtree_leaf_admitted(req_dom, gd->weaver_domain_tag, gd->dred_alive, 1u)) {
            if (pruned_leaves) (*pruned_leaves)++;
            return UINT32_MAX;
        }
        uint32_t di = (*dst_cnt)++;
        dst[di] = *sn;
        return di;
    }
    if (gd->dred_alive == 0u || (gd->weaver_domain_tag != 0u && gd->weaver_domain_tag != req_dom)) {
        if (pruned_leaves) (*pruned_leaves) += sn->num_children;
        return UINT32_MAX;
    }
    /* First collect surviving children into temporary array so they sit contiguously in dst[]. */
    uint32_t kept_src[KONT_IDWR_MAX_OPTIONS];
    uint32_t n_kept = 0u;
    for (uint32_t i = 0u; i < sn->num_children && (sn->first_child + i) < num_src; ++i) {
        uint32_t cidx = sn->first_child + i;
        const kont_idwr_hier_node_t *cn = &src[cidx];
        const kont_idwr_memtree_guard_t *cg = &guards[cidx];
        if (cn->is_leaf) {
            if (!kont_idwr_memtree_leaf_admitted(req_dom, cg->weaver_domain_tag, cg->dred_alive, 1u)) {
                if (pruned_leaves) (*pruned_leaves)++;
                continue;
            }
        } else if (cg->dred_alive == 0u || (cg->weaver_domain_tag != 0u && cg->weaver_domain_tag != req_dom)) {
            if (pruned_leaves) (*pruned_leaves) += cn->num_children;
            continue;
        }
        if (n_kept < (KONT_IDWR_MAX_OPTIONS - 1u)) kept_src[n_kept++] = cidx;
    }
    if (n_kept == 0u) return UINT32_MAX;

    uint32_t my_idx = (*dst_cnt)++;
    dst[my_idx] = *sn;
    uint32_t child_base = *dst_cnt;
    *dst_cnt += n_kept;
    uint32_t valid_children = 0u;
    for (uint32_t i = 0u; i < n_kept; ++i) {
        uint32_t cidx = kept_src[i];
        const kont_idwr_hier_node_t *cn = &src[cidx];
        if (cn->is_leaf) {
            dst[child_base + valid_children] = *cn;
            valid_children++;
        } else {
            uint32_t sub = memtree_filter_rec(src, guards, num_src, cidx, req_dom, dst, dst_cnt, pruned_leaves);
            if (sub != UINT32_MAX) {
                dst[child_base + valid_children] = dst[sub];
                valid_children++;
            }
        }
    }
    if (valid_children == 0u) return UINT32_MAX;
    dst[my_idx].first_child  = child_base;
    dst[my_idx].num_children = valid_children;
    return my_idx;
}

int32_t kont_idwr_emmu_memtree_recall(kont_idwr_emmu_scope_t *query_scope,
                                      uint32_t req_weaver_domain,
                                      const int32_t *question_tokens,
                                      uint32_t n_question,
                                      const int32_t *opt0_absent_tokens,
                                      uint32_t n_opt0_absent,
                                      const kont_idwr_hier_node_t *nodes,
                                      const kont_idwr_memtree_guard_t *guards,
                                      uint32_t num_nodes,
                                      uint32_t root_idx,
                                      uint32_t tau_escape_internal_milli,
                                      uint32_t tau_beam_milli,
                                      float temperature,
                                      kont_idwr_hier_result_t *out_res,
                                      uint32_t *out_pruned_leaves) {
    if (!query_scope || !nodes || !guards || num_nodes == 0u || root_idx >= num_nodes || !out_res) return 0;
    if (req_weaver_domain == 0u) return 0;
    uint32_t pruned = 0u;
    kont_idwr_hier_node_t *filtered = (kont_idwr_hier_node_t *)calloc((size_t)num_nodes * 2u + 4u, sizeof(*filtered));
    if (!filtered) return 0;
    uint32_t dst_cnt = 0u;
    uint32_t f_root = memtree_filter_rec(nodes, guards, num_nodes, root_idx, req_weaver_domain,
                                         filtered, &dst_cnt, &pruned);
    if (out_pruned_leaves) *out_pruned_leaves = pruned;
    if (f_root == UINT32_MAX) {
        /* All leaves pruned by tenant isolation or DRed retraction -> clean fail-closed MEMORY_ABSENT! */
        memset(out_res, 0, sizeof(*out_res));
        out_res->chosen_leaf_id = KONT_IDWR_HIER_ESCAPED_ID;
        out_res->escaped = 1u;
        out_res->joint_prob = 1.0f;
        free(filtered);
        return 1;
    }
    int32_t ok = kont_idwr_emmu_scope_decide_hier(query_scope, req_weaver_domain,
                                                  question_tokens, n_question,
                                                  opt0_absent_tokens, n_opt0_absent,
                                                  filtered, dst_cnt, f_root,
                                                  tau_escape_internal_milli, tau_beam_milli,
                                                  0u, 0u, 0u, temperature, out_res);
    free(filtered);
    return ok;
}

/* =========================================================================
 * Phase 15: Verifier-Guided O(1)-VRAM Tier-3 Backtracking Search Loop
 * ========================================================================= */
int32_t kont_idwr_emmu_search_verify_loop(kont_idwr_emmu_scope_t *parent_scope,
                                          uint32_t req_weaver_domain,
                                          uint32_t child_emmu_slot,
                                          const int32_t *question_tokens,
                                          uint32_t n_question,
                                          const int32_t *cand_tokens_flat,
                                          const uint32_t *cand_lens,
                                          uint32_t num_candidates,
                                          const uint8_t child_ghost_sig[16],
                                          const char *park_cart_path,
                                          uint32_t max_backtracks,
                                          float temperature,
                                          kont_idwr_verifier_cb_t verifier_cb,
                                          void *verifier_ctx,
                                          kont_idwr_emmu_scope_t **out_verified_scope,
                                          kont_idwr_search_episode_stats_t *out_stats) {
    if (!parent_scope || !cand_tokens_flat || !cand_lens || !child_ghost_sig ||
        !park_cart_path || !park_cart_path[0] || !verifier_cb || !out_verified_scope) return 0;
    if (num_candidates < KONT_IDWR_MIN_OPTIONS || num_candidates > KONT_IDWR_MAX_OPTIONS) return 0;
    *out_verified_scope = NULL;

    double t_all0 = hds_now_us();
    kont_idwr_search_episode_stats_t est;
    memset(&est, 0, sizeof(est));
    est.winning_cand_idx = UINT32_MAX;
    est.peak_live_ssm = 2u;

    /* 1. Single Zero-Decode S_K-Equivariant ForkStar wave ranks ALL K candidates cleanly (0 clones!). */
    kont_idwr_result_t rank_res;
    if (!kont_idwr_emmu_scope_decide(parent_scope, req_weaver_domain,
                                     question_tokens, n_question,
                                     cand_tokens_flat, cand_lens, num_candidates,
                                     0u, 0u, 0u, temperature, &rank_res, NULL)) return 0;

    /* Sort candidate indices descending by S_K posterior probability. */
    uint32_t order[KONT_IDWR_MAX_OPTIONS];
    for (uint32_t i = 0u; i < num_candidates; ++i) order[i] = i;
    for (uint32_t i = 0u; i < num_candidates; ++i) {
        for (uint32_t j = i + 1u; j < num_candidates; ++j) {
            if (rank_res.probs[order[j]] > rank_res.probs[order[i]]) {
                uint32_t tmp = order[i]; order[i] = order[j]; order[j] = tmp;
            }
        }
    }

    uint32_t cand_offs[KONT_IDWR_MAX_OPTIONS];
    uint32_t off = 0u;
    for (uint32_t k = 0u; k < num_candidates; ++k) { cand_offs[k] = off; off += cand_lens[k]; }

    uint8_t parent_h[32];
    if (!kont_idwr_emmu_scope_h_spine(parent_scope, parent_h)) return 0;

    uint32_t max_tries = 1u + max_backtracks;
    if (max_tries > num_candidates) max_tries = num_candidates;
    int parent_parked = 0;
    int cart_sealed = 0;
    int loop_ok = 1;

    for (uint32_t a = 0u; a < max_tries; ++a) {
        uint32_t ci = order[a];
        if (parent_parked) {
            double tr0 = hds_now_us();
            kont_emmu_cart_stats_t rcs;
            if (!kont_idwr_emmu_scope_recall_cartridge(parent_scope, req_weaver_domain,
                                                       park_cart_path, NULL, NULL, &rcs)) {
                loop_ok = 0; break;
            }
            est.recall_us_total += (hds_now_us() - tr0);
            est.backtracks++;
            parent_parked = 0;
        }
        kont_idwr_emmu_scope_t *child = kont_idwr_emmu_scope_fork(parent_scope, child_emmu_slot);
        if (!child) { loop_ok = 0; break; }

        uint32_t dlen = n_question + cand_lens[ci];
        int32_t *dtoks = (int32_t *)malloc((size_t)dlen * sizeof(int32_t));
        if (!dtoks) { kont_idwr_emmu_scope_close(child); loop_ok = 0; break; }
        if (n_question > 0u) memcpy(dtoks, question_tokens, (size_t)n_question * sizeof(int32_t));
        memcpy(dtoks + n_question, cand_tokens_flat + cand_offs[ci], (size_t)cand_lens[ci] * sizeof(int32_t));

        uint8_t sig_buf[40];
        memcpy(sig_buf, parent_h, 32u);
        memcpy(sig_buf + 32u, &ci, 4u);
        memcpy(sig_buf + 36u, &dlen, 4u);
        int pub_ok = kont_idwr_emmu_scope_publish(child, sig_buf, sizeof(sig_buf),
                                                  dtoks, dlen, child_ghost_sig, 2u);
        free(dtoks);
        if (!pub_ok) { kont_idwr_emmu_scope_close(child); loop_ok = 0; break; }

        est.attempts++;
        if (verifier_cb(child, ci, verifier_ctx) == 1) {
            est.verified_ok = 1u;
            est.winning_cand_idx = ci;
            *out_verified_scope = child;
            break;
        }
        kont_idwr_emmu_scope_close(child);

        /* Lazy on-failure Tier-3 park: zero NVMe overhead on attempt-0 success,
         * write-once immutable cartridge on first backtrack, < 1 us symbolic repark thereafter! */
        if (a + 1u < max_tries) {
            int pk_ok = 0;
            if (!cart_sealed) {
                kont_emmu_cart_stats_t pcs;
                pk_ok = kont_idwr_emmu_scope_park_cartridge(parent_scope, park_cart_path,
                                                            16u, NULL, NULL, 1u, 1u, NULL, &pcs);
                if (pk_ok) cart_sealed = 1;
            } else {
                pk_ok = kont_idwr_emmu_scope_repark_symbolic(parent_scope, 1u);
            }
            if (!pk_ok) {
                loop_ok = 0; break;
            }
            parent_parked = 1;
        }
    }

    if (cart_sealed) (void)remove(park_cart_path);
    est.total_us = hds_now_us() - t_all0;
    if (out_stats) *out_stats = est;
    return loop_ok ? 1 : 0;
}
