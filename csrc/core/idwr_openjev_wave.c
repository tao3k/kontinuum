/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 8: Unified Zero-Clone SpecTree + Adaptive Zero-Recompute Split-Depth
 * Single-Backbone `OpenJev-4B` Decision Wave Engine (`csrc/core/idwr_openjev_wave.c`).
 *
 * Architectural Levers:
 *   1. Path 1 (`UNIFIED_1WAVE_TREE`): When `n_prefix + sum(opt_lens) <= 64`,
 *      packs `<STATE><QUESTION>` AND all `K` `<OPTION>` branches into ONE single
 *      zero-clone `SpecTree` wave (`1x` weight read total, `0` SSM clones,
 *      `0 B` persistent KV/SSM mutation, `0` `lm_head` GEMM).
 *   2. Path 2 (`SHARED_PREFIX_TREE`): When `n_prefix` is long (e.g. 200..4096t)
 *      and `sum(opt_lens) <= 64`, prefills prefix ONCE into `seq_pref` and runs
 *      all `K` options in ONE zero-clone `SpecTree` wave reading `seq_pref`
 *      strictly read-only (`0` SSM slot clones, `0 B` SSM memcpy).
 *   3. Path 3 (`LARGE_OPT_BATCH`): Arbitrary-length fallback over decoupled SSM.
 *   4. Adaptive Zero-Recompute Split-Depth (`L=0..early -> L=early..total`):
 *      Evaluates `decision_head` (`0.30 ms` Metal FP16) at `early_exit_layer`
 *      (calibrated `L=16/32` on real `OpenJev-4B`); exits immediately when
 *      `kont_idwr_eval_early_exit` returns `EXIT_DONE`, or resumes losslessly at
 *      `[early_exit_layer..n_layers)` via `KONT_SLICE_ENTRY_LOAD_X` (`0` recompute).
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"
#include "kont_backend.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double wave_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint32_t wave_count_gqa_slots(const kont_model_t *m) {
    if (!m) return 0u;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return m->n_layers;
    uint32_t n = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) ++n;
    }
    return n;
}

static int wave_ensure_spec_tree_kv(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t n_nodes) {
    if (!bc || !m || n_nodes == 0u) return 0;
    uint32_t n_gqa = wave_count_gqa_slots(m);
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

static int wave_ensure_blocks(kont_seq_t *seq, uint32_t tpb, uint32_t end_pos) {
    uint32_t need = (end_pos + tpb - 1u) / tpb;
    if (need == 0u) need = 1u;
    while (kont_seq_block_count(seq) < need) {
        if (kont_seq_append_new_block(seq) < 0) return 0;
    }
    return 1;
}

static int wave_score_head(kont_metal_openjev_head_t *mhead,
                           const kont_openjev_head_t *cpu_head,
                           const float *qh, const float *oh,
                           uint32_t K, float temp,
                           kont_idwr_result_t *out_res,
                           double *acc_head_us) {
    if (mhead) {
        double hw = 0.0;
        if (!kont_metal_openjev_head_eval(mhead, qh, oh, K, temp, 1u, out_res, &hw)) return 0;
        if (acc_head_us) *acc_head_us += hw;
        return 1;
    }
    if (cpu_head) {
        double t0 = wave_now_us();
        int32_t ok = kont_openjev_head_eval_f32(cpu_head, qh, oh, K, temp, out_res);
        if (acc_head_us) *acc_head_us += (wave_now_us() - t0);
        return ok;
    }
    return 0;
}

static float wave_probe_temperature(float base_temp, uint32_t probe_l, uint32_t total_l) {
    if (probe_l == 0u || probe_l >= total_l) return base_temp;
    /* Real OpenJev-4B depth logit norm scales ~ (L / L_total)^3 (L=20: 0.24x, L=24: 0.42x).
     * Depth-calibrated probe temperature restores calibrated softmax sharpness at early exit
     * while preserving exact `base_temp` at full depth `L = total_l` (0 extra weights). */
    float r = (float)probe_l / (float)total_l;
    float scale = r * r * r;
    if (scale < 0.15f) scale = 0.15f;
    return base_temp * scale;
}

static int wave_should_exit(const kont_idwr_result_t *res,
                            uint32_t early_l, uint32_t total_l,
                            uint32_t tau_ee_milli, uint32_t tau_margin_milli) {
    if (early_l == 0u || early_l >= total_l) return 1;
    kont_idwr_early_exit_plan_t ee;
    if (!kont_idwr_eval_early_exit(res, early_l, total_l, tau_ee_milli, tau_margin_milli, 8u, &ee)) {
        return 0;
    }
    return (ee.status == KONT_IDWR_EE_STATUS_EXIT_DONE) ? 1 : 0;
}

static int wave_run_slice_tree(kont_engine_t *eng, kont_batch_ctx_t *bc,
                               uint32_t n_nodes, uint32_t ls, uint32_t le,
                               int32_t det, double *acc_bb_us) {
    uint32_t flags = ((ls == 0u) ? KONT_SLICE_ENTRY_EMBED : KONT_SLICE_ENTRY_LOAD_X) |
                     KONT_SLICE_EXIT_SAVE_X;
    kont_batch_set_layer_slice_plan(bc, ls, le, flags);
    bc->spec_tree_active = 1;
    bc->spec_ssm_capture = 1;
    bc->spec_ssm_seq_mutated = 0u;
    double t0 = wave_now_us();
    int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
    if (acc_bb_us) *acc_bb_us += (wave_now_us() - t0);
    bc->spec_tree_active = 0;
    bc->spec_ssm_capture = 0;
    return (ran == (int32_t)n_nodes) ? 1 : 0;
}

/* Path 1: Unified 1-Wave Zero-Clone SpecTree (`n_pref + opt_nodes <= 64`).
 * `q_node_idx` is the exact question terminal row (before any LCOP shared option prefix). */
static int eval_path1_unified_tree(kont_engine_t *eng, const kont_model_t *m, kont_arena_t *arena,
                                   kont_batch_ctx_t *bc, kont_metal_openjev_head_t *mhead,
                                   const kont_openjev_head_t *cpu_head,
                                   const int32_t *pref_toks, uint32_t n_pref, uint32_t q_node_idx,
                                   const int32_t *opt_flat, const uint32_t *opt_lens, uint32_t K,
                                   uint32_t total_nodes, uint32_t l_probe, uint32_t tau_ee,
                                   uint32_t tau_margin, float temp, int32_t det,
                                   kont_idwr_result_t *out_res, kont_idwr_wave_stats_t *st) {
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    if (H != KONT_OPENJEV_INPUT_DIM) return 0;

    const int use_fork_star = (kont_engine_backend_id(eng) == (int32_t)KONT_BACKEND_METAL);
    if (!kont_batch_ensure_spec_ssm_ring(bc, m, use_fork_star ? 1u : total_nodes) ||
        !wave_ensure_spec_tree_kv(bc, m, total_nodes)) return 0;

    kont_seq_t *seq = kont_seq_create(arena, 8u);
    if (!seq) return 0;
    if (!wave_ensure_blocks(seq, m->tokens_per_block, use_fork_star ? 1u : total_nodes) ||
        (m->ssm_decoupled_pool && kont_seq_ensure_writable_ssm_slot(seq) < 0)) {
        kont_seq_release_all(seq);
        return 0;
    }

    uint32_t term_nodes[KONT_IDWR_MAX_OPTIONS];
    kont_batch_reset(bc);
    uint32_t idx = 0u;
    uint32_t max_depth = 0u;
    for (uint32_t i = 0u; i < n_pref; ++i) {
        bc->seqs[idx] = seq;
        bc->positions[idx] = i;
        bc->in_tokens[idx] = pref_toks[i];
        bc->masks[idx] = NULL;
        bc->want_logits[idx] = 0u;
        if (!use_fork_star) {
            bc->spec_tree_parent[idx] = (i == 0u) ? -1 : (int32_t)(i - 1u);
            bc->spec_tree_depth[idx] = i;
            bc->spec_tree_ancestor_mask[idx] = (i == 0u) ? 1ULL : (bc->spec_tree_ancestor_mask[i - 1u] | (1ULL << i));
        }
        if (i > max_depth) max_depth = i;
        ++idx;
    }
    const uint32_t trunk_tail = n_pref - 1u;
    uint32_t flat_off = 0u;
    bc->fork_star_branch_off[0] = n_pref;
    for (uint32_t k = 0u; k < K; ++k) {
        for (uint32_t j = 0u; j < opt_lens[k]; ++j) {
            int32_t par = (j == 0u) ? (int32_t)trunk_tail : (int32_t)(idx - 1u);
            uint32_t dep = n_pref + j;
            bc->seqs[idx] = seq;
            bc->positions[idx] = dep;
            bc->in_tokens[idx] = opt_flat[flat_off++];
            bc->masks[idx] = NULL;
            bc->want_logits[idx] = 0u;
            if (!use_fork_star) {
                bc->spec_tree_parent[idx] = par;
                bc->spec_tree_depth[idx] = dep;
                bc->spec_tree_ancestor_mask[idx] = bc->spec_tree_ancestor_mask[(uint32_t)par] | (1ULL << idx);
            }
            if (dep > max_depth) max_depth = dep;
            if (j + 1u == opt_lens[k]) term_nodes[k] = idx;
            ++idx;
        }
        bc->fork_star_branch_off[k + 1u] = idx;
    }
    bc->cur_batch = total_nodes;
    bc->spec_tree_base_pos = 0u;
    bc->spec_tree_max_depth = max_depth;
    bc->fork_star_active = use_fork_star ? 1u : 0u;
    bc->fork_star_trunk_len = n_pref;
    bc->fork_star_n_branches = K;

    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)K * (size_t)H * sizeof(float));
    int ok = (qh != NULL && oh != NULL);
    uint32_t first_le = (l_probe > 0u && l_probe < n_layers) ? l_probe : n_layers;

    if (ok) ok = wave_run_slice_tree(eng, bc, total_nodes, 0u, first_le, det, &st->backbone_us);
    if (ok) ok = kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
    for (uint32_t k = 0u; ok && k < K; ++k) {
        ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
    }
    if (ok) {
        float t_eval = (first_le < n_layers) ? wave_probe_temperature(temp, first_le, n_layers) : temp;
        ok = wave_score_head(mhead, cpu_head, qh, oh, K, t_eval, out_res, &st->head_gpu_us);
    }

    if (ok && first_le < n_layers) {
        if (wave_should_exit(out_res, first_le, n_layers, tau_ee, tau_margin)) {
            st->layers_ran = first_le;
            st->early_exited = 1u;
        } else {
            /* Lossless zero-recompute continuation at [first_le..n_layers)! */
            ok = wave_run_slice_tree(eng, bc, total_nodes, first_le, n_layers, det, &st->backbone_us);
            if (ok) ok = kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
            for (uint32_t k = 0u; ok && k < K; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
            }
            if (ok) ok = wave_score_head(mhead, cpu_head, qh, oh, K, temp, out_res, &st->head_gpu_us);
            st->layers_ran = n_layers;
            st->escalated_clean = 1u;
        }
    } else if (ok) {
        st->layers_ran = n_layers;
    }

    bc->fork_star_active = 0u;
    st->path_kind = use_fork_star ? KONT_IDWR_WAVE_FORK_STAR : KONT_IDWR_WAVE_UNIFIED_1WAVE_TREE;
    st->ssm_clones_saved = K;
    st->ssm_bytes_saved = (uint64_t)K * (uint64_t)(m->ssm_decoupled_pool ? m->ssm_pool_slot_bytes : (size_t)kont_model_kv_block_bytes(m));
    free(qh);
    free(oh);
    kont_seq_release_all(seq);
    return ok;
}

/* Path 2: Shared-Prefix Prefill + Zero-Clone Option SpecTree (`sum(opt_lens) <= 64`). */
static int eval_path2_shared_prefix_tree(kont_engine_t *eng, const kont_model_t *m, kont_arena_t *arena,
                                         kont_batch_ctx_t *bc, kont_metal_openjev_head_t *mhead,
                                         const kont_openjev_head_t *cpu_head,
                                         const int32_t *pref_toks, uint32_t n_pref, uint32_t q_node_idx,
                                         const int32_t *opt_flat, const uint32_t *opt_lens, uint32_t K,
                                         uint32_t opt_nodes, uint32_t l_probe, uint32_t tau_ee,
                                         uint32_t tau_margin, float temp, int32_t det,
                                         kont_idwr_result_t *out_res, kont_idwr_wave_stats_t *st) {
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    if (H != KONT_OPENJEV_INPUT_DIM) return 0;

    if (!kont_batch_ensure_spec_ssm_ring(bc, m, opt_nodes) ||
        !wave_ensure_spec_tree_kv(bc, m, opt_nodes)) return 0;

    kont_seq_t *seq_p = kont_seq_create(arena, (n_pref + opt_nodes + m->tokens_per_block) / m->tokens_per_block + 4u);
    if (!seq_p) return 0;
    if (!wave_ensure_blocks(seq_p, m->tokens_per_block, n_pref + opt_nodes)) {
        kont_seq_release_all(seq_p);
        return 0;
    }

    uint32_t first_le = (l_probe > 0u && l_probe < n_layers) ? l_probe : n_layers;
    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)K * (size_t)H * sizeof(float));
    float *pref_x_saved = (first_le < n_layers) ? (float *)malloc((size_t)n_pref * (size_t)H * sizeof(float)) : NULL;
    float *opt_x_saved  = (first_le < n_layers) ? (float *)malloc((size_t)opt_nodes * (size_t)H * sizeof(float)) : NULL;
    int ok = (qh && oh && (first_le == n_layers || (pref_x_saved && opt_x_saved)));

    /* 1. Prefill shared prefix ONCE on [0..first_le) */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < n_pref; ++i) {
            if (kont_batch_push_ex(bc, seq_p, i, pref_toks[i], NULL, 0) < 0) { ok = 0; break; }
        }
    }
    if (ok) {
        kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        double t0 = wave_now_us();
        int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
        st->backbone_us += (wave_now_us() - t0);
        ok = (ran == (int32_t)n_pref);
    }
    if (ok) {
        ok = kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
        if (ok && pref_x_saved) memcpy(pref_x_saved, bc->X, (size_t)n_pref * (size_t)H * sizeof(float));
    }

    /* 2. Run ALL K options in ONE zero-clone SpecTree rooted at cur_pos = n_pref! */
    uint32_t term_nodes[KONT_IDWR_MAX_OPTIONS];
    uint32_t max_depth = 0u;
    if (ok) {
        kont_batch_reset(bc);
        uint32_t idx = 0u, flat_off = 0u;
        for (uint32_t k = 0u; k < K; ++k) {
            for (uint32_t j = 0u; j < opt_lens[k]; ++j) {
                int32_t par = (j == 0u) ? -1 : (int32_t)(idx - 1u);
                bc->seqs[idx] = seq_p;
                bc->positions[idx] = n_pref + j;
                bc->in_tokens[idx] = opt_flat[flat_off++];
                bc->masks[idx] = NULL;
                bc->want_logits[idx] = 0u;
                bc->spec_tree_parent[idx] = par;
                bc->spec_tree_depth[idx] = j;
                bc->spec_tree_ancestor_mask[idx] = (j == 0u) ? (1ULL << idx) : (bc->spec_tree_ancestor_mask[(uint32_t)par] | (1ULL << idx));
                if (j > max_depth) max_depth = j;
                if (j + 1u == opt_lens[k]) term_nodes[k] = idx;
                ++idx;
            }
        }
        bc->cur_batch = opt_nodes;
        bc->spec_tree_base_pos = n_pref;
        bc->spec_tree_max_depth = max_depth;
        ok = wave_run_slice_tree(eng, bc, opt_nodes, 0u, first_le, det, &st->backbone_us);
    }
    for (uint32_t k = 0u; ok && k < K; ++k) {
        ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
    }
    if (ok && opt_x_saved) memcpy(opt_x_saved, bc->X, (size_t)opt_nodes * (size_t)H * sizeof(float));
    if (ok) {
        float t_eval = (first_le < n_layers) ? wave_probe_temperature(temp, first_le, n_layers) : temp;
        ok = wave_score_head(mhead, cpu_head, qh, oh, K, t_eval, out_res, &st->head_gpu_us);
    }

    /* 3. Adaptive lossless continuation [first_le..n_layers) if needed (0 recompute!) */
    if (ok && first_le < n_layers) {
        if (wave_should_exit(out_res, first_le, n_layers, tau_ee, tau_margin)) {
            st->layers_ran = first_le;
            st->early_exited = 1u;
        } else {
            /* Resume prefix [first_le..n_layers) from pref_x_saved */
            kont_batch_reset(bc);
            for (uint32_t i = 0u; i < n_pref; ++i) {
                if (kont_batch_push_ex(bc, seq_p, i, pref_toks[i], NULL, 0) < 0) { ok = 0; break; }
            }
            if (ok) {
                memcpy(bc->X, pref_x_saved, (size_t)n_pref * (size_t)H * sizeof(float));
                kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
                double t0 = wave_now_us();
                int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
                st->backbone_us += (wave_now_us() - t0);
                ok = (ran == (int32_t)n_pref) && kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
            }
            /* Resume zero-clone option SpecTree [first_le..n_layers) from opt_x_saved */
            if (ok) {
                kont_batch_reset(bc);
                uint32_t idx = 0u, flat_off = 0u;
                for (uint32_t k = 0u; k < K; ++k) {
                    for (uint32_t j = 0u; j < opt_lens[k]; ++j) {
                        int32_t par = (j == 0u) ? -1 : (int32_t)(idx - 1u);
                        bc->seqs[idx] = seq_p;
                        bc->positions[idx] = n_pref + j;
                        bc->in_tokens[idx] = opt_flat[flat_off++];
                        bc->masks[idx] = NULL;
                        bc->want_logits[idx] = 0u;
                        bc->spec_tree_parent[idx] = par;
                        bc->spec_tree_depth[idx] = j;
                        bc->spec_tree_ancestor_mask[idx] = (j == 0u) ? (1ULL << idx) : (bc->spec_tree_ancestor_mask[(uint32_t)par] | (1ULL << idx));
                        ++idx;
                    }
                }
                bc->cur_batch = opt_nodes;
                bc->spec_tree_base_pos = n_pref;
                bc->spec_tree_max_depth = max_depth;
                memcpy(bc->X, opt_x_saved, (size_t)opt_nodes * (size_t)H * sizeof(float));
                ok = wave_run_slice_tree(eng, bc, opt_nodes, first_le, n_layers, det, &st->backbone_us);
            }
            for (uint32_t k = 0u; ok && k < K; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
            }
            if (ok) ok = wave_score_head(mhead, cpu_head, qh, oh, K, temp, out_res, &st->head_gpu_us);
            st->layers_ran = n_layers;
            st->escalated_clean = 1u;
        }
    } else if (ok) {
        st->layers_ran = n_layers;
    }

    st->path_kind = KONT_IDWR_WAVE_SHARED_PREFIX_TREE;
    st->ssm_clones_saved = K;
    st->ssm_bytes_saved = (uint64_t)K * (uint64_t)(m->ssm_decoupled_pool ? m->ssm_pool_slot_bytes : (size_t)kont_model_kv_block_bytes(m));
    free(qh);
    free(oh);
    free(pref_x_saved);
    free(opt_x_saved);
    kont_seq_release_all(seq_p);
    return ok;
}

/* Path 3 (Phase 9): Unbounded Zero-Clone OptionForest (`K <= 20`, any option length).
 * Uses `kont_seq_fork(seq_p)` (O(1) COW shared prefix KV) + `bc->ephemeral_ro_ssm = 1`
 * (all K chains read `seq_p->ssm_slot_id` concurrently with 0 SSM clones, 0 conv1d_flush,
 * 0 SSM state writeback DRAM traffic, and full Chunk-16 AMX-on-GPU DeltaNet!). */
static int eval_path3_large_batch(kont_engine_t *eng, const kont_model_t *m, kont_arena_t *arena,
                                  kont_batch_ctx_t *bc, kont_metal_openjev_head_t *mhead,
                                  const kont_openjev_head_t *cpu_head,
                                  const int32_t *pref_toks, uint32_t n_pref, uint32_t q_node_idx,
                                  const int32_t *opt_flat, const uint32_t *opt_lens, uint32_t K,
                                  uint32_t opt_nodes, uint32_t l_probe, uint32_t tau_ee,
                                  uint32_t tau_margin, float temp, int32_t det,
                                  kont_idwr_result_t *out_res, kont_idwr_wave_stats_t *st) {
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    if (H != KONT_OPENJEV_INPUT_DIM) return 0;
    uint32_t first_le = (l_probe > 0u && l_probe < n_layers) ? l_probe : n_layers;

    kont_seq_t *seq_p = kont_seq_create(arena, 64u);
    kont_seq_t *opt_seqs[KONT_IDWR_MAX_OPTIONS];
    memset(opt_seqs, 0, sizeof(opt_seqs));
    if (!seq_p || !wave_ensure_blocks(seq_p, m->tokens_per_block, n_pref)) {
        if (seq_p) kont_seq_release_all(seq_p);
        return 0;
    }

    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)K * (size_t)H * sizeof(float));
    float *pref_x = (first_le < n_layers) ? (float *)malloc((size_t)n_pref * (size_t)H * sizeof(float)) : NULL;
    float *opt_x  = (first_le < n_layers) ? (float *)malloc((size_t)opt_nodes * (size_t)H * sizeof(float)) : NULL;
    int ok = (qh && oh && (first_le == n_layers || (pref_x && opt_x)));

    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < n_pref; ++i) {
            if (kont_batch_push_ex(bc, seq_p, i, pref_toks[i], NULL, 0) < 0) { ok = 0; break; }
        }
    }
    if (ok) {
        kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        double t0 = wave_now_us();
        int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
        st->backbone_us += (wave_now_us() - t0);
        ok = (ran == (int32_t)n_pref) && kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
        if (ok && pref_x) memcpy(pref_x, bc->X, (size_t)n_pref * (size_t)H * sizeof(float));
    }

    const int use_opt_forest = (m->ssm_decoupled_pool != 0u);
    uint32_t term_rows[KONT_IDWR_MAX_OPTIONS];
    if (ok) {
        kont_batch_reset(bc);
        uint32_t row = 0u, flat_off = 0u;
        for (uint32_t k = 0u; k < K && ok; ++k) {
            opt_seqs[k] = use_opt_forest ? kont_seq_fork(seq_p) : kont_seq_clone_eager(seq_p);
            if (!opt_seqs[k] || !wave_ensure_blocks(opt_seqs[k], m->tokens_per_block, n_pref + opt_lens[k])) {
                ok = 0; break;
            }
            for (uint32_t j = 0u; j < opt_lens[k]; ++j) {
                if (kont_batch_push_ex(bc, opt_seqs[k], n_pref + j, opt_flat[flat_off++], NULL, 0) < 0) { ok = 0; break; }
                ++row;
            }
            term_rows[k] = row - 1u;
        }
    }
    if (ok) {
        kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        bc->ephemeral_ro_ssm = use_opt_forest ? 1u : 0u;
        double t0 = wave_now_us();
        int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
        st->backbone_us += (wave_now_us() - t0);
        bc->ephemeral_ro_ssm = 0u;
        ok = (ran == (int32_t)opt_nodes);
    }
    for (uint32_t k = 0u; ok && k < K; ++k) {
        ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
    }
    if (ok && opt_x) memcpy(opt_x, bc->X, (size_t)opt_nodes * (size_t)H * sizeof(float));
    if (ok) {
        float t_eval = (first_le < n_layers) ? wave_probe_temperature(temp, first_le, n_layers) : temp;
        ok = wave_score_head(mhead, cpu_head, qh, oh, K, t_eval, out_res, &st->head_gpu_us);
    }

    if (ok && first_le < n_layers) {
        if (wave_should_exit(out_res, first_le, n_layers, tau_ee, tau_margin)) {
            st->layers_ran = first_le;
            st->early_exited = 1u;
        } else {
            /* Release forked option branches FIRST so `seq_p` regains sole ownership (`refcnt == 1`)
             * of its single SSM slot & prefix KV blocks before resuming [first_le..n_layers) in-place! */
            for (uint32_t k = 0u; k < K; ++k) {
                if (opt_seqs[k]) { kont_seq_release_all(opt_seqs[k]); opt_seqs[k] = NULL; }
            }
            kont_batch_reset(bc);
            for (uint32_t i = 0u; i < n_pref; ++i) kont_batch_push_ex(bc, seq_p, i, pref_toks[i], NULL, 0);
            memcpy(bc->X, pref_x, (size_t)n_pref * (size_t)H * sizeof(float));
            kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
            double t0 = wave_now_us();
            ok = (kont_engine_batch_exec(eng, bc, det, 0) == (int32_t)n_pref) &&
                 kont_idwr_extract_normed_hidden(m, bc, q_node_idx, qh);
            st->backbone_us += (wave_now_us() - t0);
            if (ok) {
                kont_batch_reset(bc);
                uint32_t flat_off = 0u;
                for (uint32_t k = 0u; k < K; ++k) {
                    /* Re-fork O(1) COW so option branches observe upper-layer prefix KV in partial tail block (0 SSM clone!). */
                    opt_seqs[k] = use_opt_forest ? kont_seq_fork(seq_p) : kont_seq_clone_eager(seq_p);
                    if (!opt_seqs[k] || !wave_ensure_blocks(opt_seqs[k], m->tokens_per_block, n_pref + opt_lens[k])) { ok = 0; break; }
                    for (uint32_t j = 0u; j < opt_lens[k]; ++j) {
                        kont_batch_push_ex(bc, opt_seqs[k], n_pref + j, opt_flat[flat_off++], NULL, 0);
                    }
                }
            }
            if (ok) {
                memcpy(bc->X, opt_x, (size_t)opt_nodes * (size_t)H * sizeof(float));
                kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
                bc->ephemeral_ro_ssm = use_opt_forest ? 1u : 0u;
                double t1 = wave_now_us();
                ok = (kont_engine_batch_exec(eng, bc, det, 0) == (int32_t)opt_nodes);
                st->backbone_us += (wave_now_us() - t1);
                bc->ephemeral_ro_ssm = 0u;
            }
            for (uint32_t k = 0u; ok && k < K; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
            }
            if (ok) ok = wave_score_head(mhead, cpu_head, qh, oh, K, temp, out_res, &st->head_gpu_us);
            st->layers_ran = n_layers;
            st->escalated_clean = 1u;
        }
    } else if (ok) {
        st->layers_ran = n_layers;
    }

    st->path_kind = KONT_IDWR_WAVE_OPTION_FOREST;
    if (use_opt_forest) {
        st->ssm_clones_saved = K;
        st->ssm_bytes_saved  = (uint64_t)K * (uint64_t)m->ssm_pool_slot_bytes;
    }
    free(qh);
    free(oh);
    free(pref_x);
    free(opt_x);
    for (uint32_t k = 0u; k < K; ++k) {
        if (opt_seqs[k]) kont_seq_release_all(opt_seqs[k]);
    }
    kont_seq_release_all(seq_p);
    return ok;
}

int32_t kont_idwr_openjev_eval_wave(struct kont_engine *eng,
                                    const struct kont_model *model,
                                    struct kont_arena *arena,
                                    struct kont_batch_ctx *bc,
                                    kont_metal_openjev_head_t *mhead,
                                    const kont_openjev_head_t *cpu_head,
                                    const int32_t *prefix_tokens,
                                    uint32_t n_prefix,
                                    const int32_t *opt_tokens_flat,
                                    const uint32_t *opt_lens,
                                    uint32_t num_options,
                                    uint32_t early_exit_layer,
                                    uint32_t tau_ee_milli,
                                    uint32_t tau_margin_milli,
                                    float temperature,
                                    int32_t deterministic_gemm,
                                    kont_idwr_result_t *out_res,
                                    kont_idwr_wave_stats_t *out_stats) {
    if (!eng || !model || !arena || !bc || (!mhead && !cpu_head) ||
        !prefix_tokens || n_prefix == 0u || !opt_tokens_flat || !opt_lens || !out_res) return 0;
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;

    uint32_t opt_offs[KONT_IDWR_MAX_OPTIONS];
    uint32_t min_opt_len = UINT32_MAX;
    uint32_t raw_opt_nodes = 0u;
    for (uint32_t k = 0u; k < num_options; ++k) {
        if (opt_lens[k] == 0u) return 0;
        opt_offs[k] = raw_opt_nodes;
        if (opt_lens[k] < min_opt_len) min_opt_len = opt_lens[k];
        raw_opt_nodes += opt_lens[k];
    }

    /* Automatic Longest-Common-Option-Prefix (LCOP) Trie Factorization:
     * Hoists shared `<OPTION><NAME>` tokens ONCE into the shared prefix trunk while
     * keeping `q_node_idx = n_prefix - 1` strictly before the LCOP (0-ULP exact!). */
    uint32_t lcop = 0u;
    if (min_opt_len > 1u) {
        while (lcop + 1u < min_opt_len) {
            int32_t ref_tok = opt_tokens_flat[opt_offs[0] + lcop];
            int all_eq = 1;
            for (uint32_t k = 1u; k < num_options; ++k) {
                if (opt_tokens_flat[opt_offs[k] + lcop] != ref_tok) { all_eq = 0; break; }
            }
            if (!all_eq) break;
            ++lcop;
        }
    }

    const uint32_t eff_n_pref = n_prefix + lcop;
    const uint32_t q_node_idx = n_prefix - 1u;
    const uint32_t opt_nodes  = raw_opt_nodes - lcop * num_options;
    if (eff_n_pref > bc->max_batch || opt_nodes > bc->max_batch) return 0;

    int32_t  *eff_pref = (int32_t *)malloc((size_t)eff_n_pref * sizeof(int32_t));
    int32_t  *eff_opt  = (int32_t *)malloc((size_t)opt_nodes * sizeof(int32_t));
    uint32_t  eff_lens[KONT_IDWR_MAX_OPTIONS];
    if (!eff_pref || !eff_opt) { free(eff_pref); free(eff_opt); return 0; }
    memcpy(eff_pref, prefix_tokens, (size_t)n_prefix * sizeof(int32_t));
    if (lcop > 0u) memcpy(eff_pref + n_prefix, opt_tokens_flat + opt_offs[0], (size_t)lcop * sizeof(int32_t));
    uint32_t dst = 0u;
    for (uint32_t k = 0u; k < num_options; ++k) {
        eff_lens[k] = opt_lens[k] - lcop;
        memcpy(eff_opt + dst, opt_tokens_flat + opt_offs[k] + lcop, (size_t)eff_lens[k] * sizeof(int32_t));
        dst += eff_lens[k];
    }

    kont_idwr_wave_stats_t st;
    memset(&st, 0, sizeof(st));
    st.lcop_tokens_saved = lcop * (num_options - 1u);
    double t0 = wave_now_us();

    int ok = 0;
    /* Cold 1-pass ForkStar wins for short/medium prefixes (<=128t); for long cold prefixes (>128t),
     * Path 2/3 prefill uses Chunk-16 AMX + Flash-GQA on the trunk and ForkStar/OptionForest on options! */
    const int can_fork_star = (kont_engine_backend_id(eng) == (int32_t)KONT_BACKEND_METAL);
    if (((can_fork_star && eff_n_pref <= 128u) || eff_n_pref + opt_nodes <= KONT_IDWR_MAX_TREE_NODES) &&
        eff_n_pref + opt_nodes <= bc->max_batch) {
        ok = eval_path1_unified_tree(eng, model, arena, bc, mhead, cpu_head,
                                     eff_pref, eff_n_pref, q_node_idx, eff_opt, eff_lens, num_options,
                                     eff_n_pref + opt_nodes, early_exit_layer, tau_ee_milli,
                                     tau_margin_milli, temperature, deterministic_gemm, out_res, &st);
    } else if (opt_nodes <= KONT_IDWR_MAX_TREE_NODES) {
        ok = eval_path2_shared_prefix_tree(eng, model, arena, bc, mhead, cpu_head,
                                           eff_pref, eff_n_pref, q_node_idx, eff_opt, eff_lens, num_options,
                                           opt_nodes, early_exit_layer, tau_ee_milli,
                                           tau_margin_milli, temperature, deterministic_gemm, out_res, &st);
    } else {
        ok = eval_path3_large_batch(eng, model, arena, bc, mhead, cpu_head,
                                    eff_pref, eff_n_pref, q_node_idx, eff_opt, eff_lens, num_options,
                                    opt_nodes, early_exit_layer, tau_ee_milli,
                                    tau_margin_milli, temperature, deterministic_gemm, out_res, &st);
    }

    free(eff_pref);
    free(eff_opt);
    st.total_us = wave_now_us() - t0;
    if (out_stats) *out_stats = st;
    return ok ? 1 : 0;
}
