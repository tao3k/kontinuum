/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 10: Persistent Cross-Wave Zero-Clone Prefix Session Cache
 * (`csrc/core/idwr_openjev_session.c`):
 *   - Incrementally appends `<STATE>` / tool-output tokens into a persistent
 *     KV + SSM sequence (`sess->seq`) without ever re-prefilling prior tokens.
 *   - Answers consecutive decision waves (`n_question >= 0`, `2 <= K <= 20`) via:
 *       * Path A (`KONT_IDWR_WAVE_SESSION_SPECTREE`, `q_lcop + opt_nodes <= 64`):
 *         1-weight-scan zero-mutation `SpecTree` directly on `sess->seq` (0 forks,
 *         0 KV allocs, 0 SSM clones, runs on `max_ssm_slots = 1`) + adaptive
 *         split-depth early-exit (`L=20 -> L=20..32` lossless continuation).
 *       * Path B (`KONT_IDWR_WAVE_OPTION_FOREST`, `q_lcop + opt_nodes > 64`):
 *         Unbounded O(1) COW `kont_seq_fork` + `OptionForest` (`ephemeral_ro_ssm = 1`,
 *         0 per-option SSM clones) + adaptive split-depth early-exit.
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"
#include "kont_backend.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double sess_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static int sess_ensure_blocks(kont_seq_t *seq, uint32_t tpb, uint32_t end_pos) {
    uint32_t need = (end_pos + tpb - 1u) / tpb;
    if (need == 0u) need = 1u;
    while (kont_seq_block_count(seq) < need) {
        if (kont_seq_append_new_block(seq) < 0) return 0;
    }
    return 1;
}

static uint32_t sess_count_gqa_slots(const kont_model_t *m) {
    if (!m) return 0u;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return m->n_layers;
    uint32_t n = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) ++n;
    }
    return n;
}

static int sess_ensure_spec_tree_kv(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t n_nodes) {
    if (!bc || !m || n_nodes == 0u) return 0;
    uint32_t n_gqa = sess_count_gqa_slots(m);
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

static float sess_probe_temperature(float temp, uint32_t l_probe, uint32_t n_layers) {
    if (l_probe == 0u || l_probe >= n_layers) return temp;
    float r = (float)l_probe / (float)n_layers;
    float scale = r * r * r;
    if (scale < 0.15f) scale = 0.15f;
    return temp * scale;
}

static int sess_should_exit(const kont_idwr_result_t *res, uint32_t l_probe, uint32_t n_layers,
                            uint32_t tau_ee_milli, uint32_t tau_margin_milli) {
    if (l_probe == 0u || l_probe >= n_layers) return 1;
    kont_idwr_early_exit_plan_t ee;
    if (!kont_idwr_eval_early_exit(res, l_probe, n_layers, tau_ee_milli, tau_margin_milli, 8u, &ee)) {
        return 0;
    }
    return (ee.status == KONT_IDWR_EE_STATUS_EXIT_DONE) ? 1 : 0;
}

static int sess_score_head(kont_metal_openjev_head_t *mhead, const kont_openjev_head_t *cpu_head,
                           const float *qh, const float *oh, uint32_t K, float temp,
                           kont_idwr_result_t *out_res, double *head_us_acc) {
    if (mhead) {
        double hw = 0.0;
        if (!kont_metal_openjev_head_eval(mhead, qh, oh, K, temp, 1u, out_res, &hw)) return 0;
        *head_us_acc += hw;
        return 1;
    }
    double t0 = sess_now_us();
    int ok = kont_openjev_head_eval_f32(cpu_head, qh, oh, K, temp, out_res);
    *head_us_acc += (sess_now_us() - t0);
    return ok;
}

static int sess_run_slice_tree(kont_engine_t *eng, kont_batch_ctx_t *bc, uint32_t n_nodes,
                               uint32_t l_start, uint32_t l_end, int32_t det, double *bb_us_acc) {
    uint32_t flags = KONT_SLICE_EXIT_SAVE_X | ((l_start == 0u) ? KONT_SLICE_ENTRY_EMBED : KONT_SLICE_ENTRY_LOAD_X);
    kont_batch_set_layer_slice_plan(bc, l_start, l_end, flags);
    bc->spec_tree_active = 1;
    bc->spec_ssm_capture = 1;
    bc->spec_ssm_seq_mutated = 0u;
    double t0 = sess_now_us();
    int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
    *bb_us_acc += (sess_now_us() - t0);
    bc->spec_tree_active = 0;
    bc->spec_ssm_capture = 0;
    return (ran == (int32_t)n_nodes);
}

struct kont_idwr_prefix_session {
    kont_engine_t             *eng;
    const kont_model_t        *model;
    kont_arena_t              *arena;
    kont_batch_ctx_t          *bc;
    kont_metal_openjev_head_t *mhead;
    const kont_openjev_head_t *cpu_head;
    kont_seq_t                *seq;
    float                     *last_h; /* Cached L=n_layers normed hidden state at `len - 1` */
    uint32_t                   len;
    int32_t                    det;
};

kont_idwr_prefix_session_t *kont_idwr_prefix_session_open(struct kont_engine *eng,
                                                          const struct kont_model *model,
                                                          struct kont_arena *arena,
                                                          struct kont_batch_ctx *bc,
                                                          kont_metal_openjev_head_t *mhead,
                                                          const kont_openjev_head_t *cpu_head,
                                                          uint32_t max_blocks,
                                                          int32_t deterministic_gemm) {
    if (!eng || !model || !arena || !bc || (!mhead && !cpu_head)) return NULL;
    if (model->hidden_dim != KONT_OPENJEV_INPUT_DIM) return NULL;
    kont_idwr_prefix_session_t *s = (kont_idwr_prefix_session_t *)calloc(1u, sizeof(*s));
    if (!s) return NULL;
    s->seq = kont_seq_create(arena, (max_blocks > 0u) ? max_blocks : 128u);
    s->last_h = (float *)malloc((size_t)model->hidden_dim * sizeof(float));
    if (!s->seq || !s->last_h) {
        if (s->seq) kont_seq_release_all(s->seq);
        free(s->last_h);
        free(s);
        return NULL;
    }
    s->eng      = eng;
    s->model    = model;
    s->arena    = arena;
    s->bc       = bc;
    s->mhead    = mhead;
    s->cpu_head = cpu_head;
    s->len      = 0u;
    s->det      = deterministic_gemm;
    return s;
}

void kont_idwr_prefix_session_close(kont_idwr_prefix_session_t *sess) {
    if (!sess) return;
    if (sess->seq) kont_seq_release_all(sess->seq);
    free(sess->last_h);
    free(sess);
}

uint32_t kont_idwr_prefix_session_len(const kont_idwr_prefix_session_t *sess) {
    return sess ? sess->len : 0u;
}

int32_t kont_idwr_prefix_session_append(kont_idwr_prefix_session_t *sess,
                                        const int32_t *tokens,
                                        uint32_t n_tokens) {
    if (!sess || !tokens || n_tokens == 0u) return 0;
    const kont_model_t *m = sess->model;
    kont_batch_ctx_t *bc = sess->bc;
    if (!sess_ensure_blocks(sess->seq, m->tokens_per_block, sess->len + n_tokens)) return 0;

    uint32_t off = 0u;
    while (off < n_tokens) {
        uint32_t chunk = n_tokens - off;
        if (chunk > bc->max_batch) chunk = bc->max_batch;
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < chunk; ++i) {
            if (kont_batch_push_ex(bc, sess->seq, sess->len + i, tokens[off + i], NULL, 0) < 0) return 0;
        }
        kont_batch_set_layer_slice_plan(bc, 0u, m->n_layers,
                                        KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        if (kont_engine_batch_exec(sess->eng, bc, sess->det, 0) != (int32_t)chunk) return 0;
        sess->len += chunk;
        off += chunk;
        if (off == n_tokens) {
            if (!kont_idwr_extract_normed_hidden(m, bc, chunk - 1u, sess->last_h)) return 0;
        }
    }
    return 1;
}

/* Path A: 1-Weight-Scan Zero-Mutation SpecTree directly on `sess->seq` (`total_nodes <= 64`). */
static int sess_decide_spectree(kont_idwr_prefix_session_t *sess,
                                const int32_t *question_tokens, uint32_t n_question,
                                const int32_t *opt_tokens_flat, const uint32_t *opt_offs,
                                const uint32_t *opt_lens, uint32_t K, uint32_t lcop,
                                uint32_t total_nodes, uint32_t first_le,
                                uint32_t tau_ee, uint32_t tau_margin, float temp,
                                kont_idwr_result_t *out_res, kont_idwr_wave_stats_t *st) {
    const kont_model_t *m = sess->model;
    kont_batch_ctx_t *bc = sess->bc;
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    const uint32_t q_lcop_len = n_question + lcop;

    if (!kont_batch_ensure_spec_ssm_ring(bc, m, total_nodes) ||
        !sess_ensure_spec_tree_kv(bc, m, total_nodes)) return 0;

    kont_batch_reset(bc);
    uint32_t term_nodes[KONT_IDWR_MAX_OPTIONS];
    uint32_t idx = 0u, max_depth = 0u;
    for (uint32_t i = 0u; i < q_lcop_len; ++i) {
        int32_t tok = (i < n_question) ? question_tokens[i] : opt_tokens_flat[opt_offs[0] + (i - n_question)];
        bc->seqs[idx] = sess->seq;
        bc->positions[idx] = sess->len + i;
        bc->in_tokens[idx] = tok;
        bc->masks[idx] = NULL;
        bc->want_logits[idx] = 0u;
        bc->spec_tree_parent[idx] = (i == 0u) ? -1 : (int32_t)(i - 1u);
        bc->spec_tree_depth[idx] = i;
        bc->spec_tree_ancestor_mask[idx] = (i == 0u) ? 1ULL : (bc->spec_tree_ancestor_mask[i - 1u] | (1ULL << i));
        if (i > max_depth) max_depth = i;
        ++idx;
    }
    const int32_t trunk_tail = (q_lcop_len > 0u) ? (int32_t)(q_lcop_len - 1u) : -1;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t slen = opt_lens[k] - lcop;
        for (uint32_t j = 0u; j < slen; ++j) {
            int32_t par = (j == 0u) ? trunk_tail : (int32_t)(idx - 1u);
            uint32_t dep = q_lcop_len + j;
            bc->seqs[idx] = sess->seq;
            bc->positions[idx] = sess->len + dep;
            bc->in_tokens[idx] = opt_tokens_flat[opt_offs[k] + lcop + j];
            bc->masks[idx] = NULL;
            bc->want_logits[idx] = 0u;
            bc->spec_tree_parent[idx] = par;
            bc->spec_tree_depth[idx] = dep;
            bc->spec_tree_ancestor_mask[idx] = (par < 0) ? (1ULL << idx) : (bc->spec_tree_ancestor_mask[(uint32_t)par] | (1ULL << idx));
            if (dep > max_depth) max_depth = dep;
            if (j + 1u == slen) term_nodes[k] = idx;
            ++idx;
        }
    }
    bc->cur_batch = total_nodes;
    bc->spec_tree_base_pos = sess->len;
    bc->spec_tree_max_depth = max_depth;

    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)K * (size_t)H * sizeof(float));
    int ok = (qh != NULL && oh != NULL);

    if (ok) ok = sess_run_slice_tree(sess->eng, bc, total_nodes, 0u, first_le, sess->det, &st->backbone_us);
    if (ok) {
        if (n_question > 0u) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
        else memcpy(qh, sess->last_h, (size_t)H * sizeof(float));
    }
    for (uint32_t k = 0u; ok && k < K; ++k) {
        ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
    }
    if (ok) {
        float t_eval = (first_le < n_layers) ? sess_probe_temperature(temp, first_le, n_layers) : temp;
        ok = sess_score_head(sess->mhead, sess->cpu_head, qh, oh, K, t_eval, out_res, &st->head_gpu_us);
    }
    if (ok && first_le < n_layers) {
        if (sess_should_exit(out_res, first_le, n_layers, tau_ee, tau_margin)) {
            st->layers_ran = first_le;
            st->early_exited = 1u;
        } else {
            ok = sess_run_slice_tree(sess->eng, bc, total_nodes, first_le, n_layers, sess->det, &st->backbone_us);
            if (ok) {
                if (n_question > 0u) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
                else memcpy(qh, sess->last_h, (size_t)H * sizeof(float));
            }
            for (uint32_t k = 0u; ok && k < K; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
            }
            if (ok) ok = sess_score_head(sess->mhead, sess->cpu_head, qh, oh, K, temp, out_res, &st->head_gpu_us);
            st->layers_ran = n_layers;
            st->escalated_clean = 1u;
        }
    } else if (ok) {
        st->layers_ran = n_layers;
    }

    free(qh);
    free(oh);
    st->path_kind = KONT_IDWR_WAVE_SESSION_SPECTREE;
    st->ssm_clones_saved = K + ((q_lcop_len > 0u) ? 1u : 0u);
    st->ssm_bytes_saved = (uint64_t)st->ssm_clones_saved *
        (uint64_t)(m->ssm_decoupled_pool ? m->ssm_pool_slot_bytes : (size_t)kont_model_kv_block_bytes(m));
    return ok;
}

int32_t kont_idwr_prefix_session_decide_ex(kont_idwr_prefix_session_t *sess,
                                           const int32_t *question_tokens,
                                           uint32_t n_question,
                                           const int32_t *opt_tokens_flat,
                                           const uint32_t *opt_lens,
                                           uint32_t num_options,
                                           uint32_t early_exit_layer,
                                           uint32_t tau_ee_milli,
                                           uint32_t tau_margin_milli,
                                           float temperature,
                                           kont_idwr_result_t *out_res,
                                           kont_idwr_wave_stats_t *out_stats) {
    if (!sess || sess->len == 0u || !opt_tokens_flat || !opt_lens || !out_res) return 0;
    if (n_question > 0u && !question_tokens) return 0;
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;

    const kont_model_t *m = sess->model;
    kont_batch_ctx_t *bc = sess->bc;
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    const int use_opt_forest = (m->ssm_decoupled_pool != 0u);

    uint32_t opt_offs[KONT_IDWR_MAX_OPTIONS];
    uint32_t min_opt_len = UINT32_MAX;
    uint32_t raw_opt_nodes = 0u;
    for (uint32_t k = 0u; k < num_options; ++k) {
        if (opt_lens[k] == 0u) return 0;
        opt_offs[k] = raw_opt_nodes;
        if (opt_lens[k] < min_opt_len) min_opt_len = opt_lens[k];
        raw_opt_nodes += opt_lens[k];
    }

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

    uint32_t opt_nodes = raw_opt_nodes - lcop * num_options;
    uint32_t q_lcop_len = n_question + lcop;
    uint32_t total_nodes = q_lcop_len + opt_nodes;

    /* Early-exit requires matching depth between qh and oh: enabled whenever n_question > 0. */
    uint32_t first_le = (n_question > 0u && early_exit_layer > 0u && early_exit_layer < n_layers)
                        ? early_exit_layer : n_layers;

    kont_idwr_wave_stats_t st;
    memset(&st, 0, sizeof(st));
    st.lcop_tokens_saved = lcop * (num_options - 1u);
    double t_all0 = sess_now_us();

    /* Path A: Single-Pass Zero-Mutation SpecTree directly on `sess->seq` (1x weight scan, 0 SSM clones)! */
    if (total_nodes <= 64u && total_nodes <= bc->max_batch) {
        int ok = sess_decide_spectree(sess, question_tokens, n_question, opt_tokens_flat, opt_offs,
                                      opt_lens, num_options, lcop, total_nodes, first_le,
                                      tau_ee_milli, tau_margin_milli, temperature, out_res, &st);
        st.total_us = sess_now_us() - t_all0;
        if (out_stats) *out_stats = st;
        return ok ? 1 : 0;
    }

    /* Path B: Unbounded Zero-Clone OptionForest (`total_nodes > 64`). On a 1-slot pool with
     * `n_question == 0`, skip LCOP so 0 extra SSM slots are needed. */
    if (n_question == 0u && use_opt_forest && kont_arena_ssm_capacity(sess->arena) < 2u && lcop > 0u) {
        lcop = 0u;
        opt_nodes = raw_opt_nodes;
        q_lcop_len = 0u;
        st.lcop_tokens_saved = 0u;
    }
    if (q_lcop_len > bc->max_batch || opt_nodes > bc->max_batch) return 0;

    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)num_options * (size_t)H * sizeof(float));
    float *q_x_saved = (first_le < n_layers && q_lcop_len > 0u)
                       ? (float *)malloc((size_t)q_lcop_len * (size_t)H * sizeof(float)) : NULL;
    float *opt_x_saved = (first_le < n_layers)
                         ? (float *)malloc((size_t)opt_nodes * (size_t)H * sizeof(float)) : NULL;
    int ok = (qh && oh && (first_le == n_layers || (opt_x_saved && (q_lcop_len == 0u || q_x_saved))));

    kont_seq_t *base_seq = sess->seq;
    kont_seq_t *q_seq = NULL;
    uint32_t base_pos = sess->len;

    if (ok && q_lcop_len > 0u) {
        q_seq = kont_seq_fork(sess->seq);
        if (!q_seq || !sess_ensure_blocks(q_seq, m->tokens_per_block, sess->len + q_lcop_len)) ok = 0;
        if (ok) {
            kont_batch_reset(bc);
            for (uint32_t i = 0u; i < n_question; ++i) {
                if (kont_batch_push_ex(bc, q_seq, sess->len + i, question_tokens[i], NULL, 0) < 0) { ok = 0; break; }
            }
            for (uint32_t i = 0u; ok && i < lcop; ++i) {
                if (kont_batch_push_ex(bc, q_seq, sess->len + n_question + i, opt_tokens_flat[opt_offs[0] + i], NULL, 0) < 0) { ok = 0; break; }
            }
        }
        if (ok) {
            kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
            double t0 = sess_now_us();
            int32_t ran = kont_engine_batch_exec(sess->eng, bc, sess->det, 0);
            st.backbone_us += (sess_now_us() - t0);
            ok = (ran == (int32_t)q_lcop_len);
        }
        if (ok) {
            if (n_question > 0u) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
            else memcpy(qh, sess->last_h, (size_t)H * sizeof(float));
            if (ok && q_x_saved) memcpy(q_x_saved, bc->X, (size_t)q_lcop_len * (size_t)H * sizeof(float));
        }
        base_seq = q_seq;
        base_pos = sess->len + q_lcop_len;
    } else if (ok) {
        memcpy(qh, sess->last_h, (size_t)H * sizeof(float));
    }

    kont_seq_t *opt_seqs[KONT_IDWR_MAX_OPTIONS];
    uint32_t term_rows[KONT_IDWR_MAX_OPTIONS];
    memset(opt_seqs, 0, sizeof(opt_seqs));
    if (ok) {
        kont_batch_reset(bc);
        uint32_t row = 0u;
        for (uint32_t k = 0u; k < num_options && ok; ++k) {
            uint32_t slen = opt_lens[k] - lcop;
            opt_seqs[k] = use_opt_forest ? kont_seq_fork(base_seq) : kont_seq_clone_eager(base_seq);
            if (!opt_seqs[k] || !sess_ensure_blocks(opt_seqs[k], m->tokens_per_block, base_pos + slen)) { ok = 0; break; }
            for (uint32_t j = 0u; j < slen; ++j) {
                if (kont_batch_push_ex(bc, opt_seqs[k], base_pos + j, opt_tokens_flat[opt_offs[k] + lcop + j], NULL, 0) < 0) { ok = 0; break; }
                ++row;
            }
            term_rows[k] = row - 1u;
        }
    }
    if (ok) {
        kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        bc->ephemeral_ro_ssm = use_opt_forest ? 1u : 0u;
        double t0 = sess_now_us();
        int32_t ran = kont_engine_batch_exec(sess->eng, bc, sess->det, 0);
        st.backbone_us += (sess_now_us() - t0);
        bc->ephemeral_ro_ssm = 0u;
        ok = (ran == (int32_t)opt_nodes);
    }
    if (ok) {
        if (opt_x_saved) memcpy(opt_x_saved, bc->X, (size_t)opt_nodes * (size_t)H * sizeof(float));
        for (uint32_t k = 0u; ok && k < num_options; ++k) {
            ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
        }
    }
    if (ok) {
        float t_eval = (first_le < n_layers) ? sess_probe_temperature(temperature, first_le, n_layers) : temperature;
        ok = sess_score_head(sess->mhead, sess->cpu_head, qh, oh, num_options, t_eval, out_res, &st.head_gpu_us);
    }

    if (ok && first_le < n_layers) {
        if (sess_should_exit(out_res, first_le, n_layers, tau_ee_milli, tau_margin_milli)) {
            st.layers_ran = first_le;
            st.early_exited = 1u;
        } else {
            /* Release opt_seqs BEFORE resuming q_seq so q_seq->ssm_slot_id returns to refcnt==1! */
            for (uint32_t k = 0u; k < num_options; ++k) {
                if (opt_seqs[k]) { kont_seq_release_all(opt_seqs[k]); opt_seqs[k] = NULL; }
            }
            if (q_seq) {
                kont_batch_reset(bc);
                for (uint32_t i = 0u; i < n_question; ++i) {
                    if (kont_batch_push_ex(bc, q_seq, sess->len + i, question_tokens[i], NULL, 0) < 0) { ok = 0; break; }
                }
                for (uint32_t i = 0u; ok && i < lcop; ++i) {
                    if (kont_batch_push_ex(bc, q_seq, sess->len + n_question + i, opt_tokens_flat[opt_offs[0] + i], NULL, 0) < 0) { ok = 0; break; }
                }
                if (ok) {
                    memcpy(bc->X, q_x_saved, (size_t)q_lcop_len * (size_t)H * sizeof(float));
                    kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
                    double t0 = sess_now_us();
                    int32_t ran = kont_engine_batch_exec(sess->eng, bc, sess->det, 0);
                    st.backbone_us += (sess_now_us() - t0);
                    ok = (ran == (int32_t)q_lcop_len);
                }
                if (ok) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
            }
            if (ok) {
                kont_batch_reset(bc);
                uint32_t row = 0u;
                for (uint32_t k = 0u; k < num_options && ok; ++k) {
                    uint32_t slen = opt_lens[k] - lcop;
                    opt_seqs[k] = use_opt_forest ? kont_seq_fork(base_seq) : kont_seq_clone_eager(base_seq);
                    if (!opt_seqs[k] || !sess_ensure_blocks(opt_seqs[k], m->tokens_per_block, base_pos + slen)) { ok = 0; break; }
                    for (uint32_t j = 0u; j < slen; ++j) {
                        if (kont_batch_push_ex(bc, opt_seqs[k], base_pos + j, opt_tokens_flat[opt_offs[k] + lcop + j], NULL, 0) < 0) { ok = 0; break; }
                        ++row;
                    }
                    term_rows[k] = row - 1u;
                }
            }
            if (ok) {
                memcpy(bc->X, opt_x_saved, (size_t)opt_nodes * (size_t)H * sizeof(float));
                kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
                bc->ephemeral_ro_ssm = use_opt_forest ? 1u : 0u;
                double t0 = sess_now_us();
                int32_t ran = kont_engine_batch_exec(sess->eng, bc, sess->det, 0);
                st.backbone_us += (sess_now_us() - t0);
                bc->ephemeral_ro_ssm = 0u;
                ok = (ran == (int32_t)opt_nodes);
            }
            for (uint32_t k = 0u; ok && k < num_options; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
            }
            if (ok) ok = sess_score_head(sess->mhead, sess->cpu_head, qh, oh, num_options, temperature, out_res, &st.head_gpu_us);
            st.layers_ran = n_layers;
            st.escalated_clean = 1u;
        }
    } else if (ok) {
        st.layers_ran = n_layers;
    }

    for (uint32_t k = 0u; k < num_options; ++k) {
        if (opt_seqs[k]) kont_seq_release_all(opt_seqs[k]);
    }
    if (q_seq) kont_seq_release_all(q_seq);
    free(q_x_saved);
    free(opt_x_saved);
    free(qh);
    free(oh);

    st.path_kind        = KONT_IDWR_WAVE_OPTION_FOREST;
    st.ssm_clones_saved = use_opt_forest ? num_options : 0u;
    st.ssm_bytes_saved  = use_opt_forest ? ((uint64_t)num_options * (uint64_t)m->ssm_pool_slot_bytes) : 0ULL;
    st.total_us         = sess_now_us() - t_all0;
    if (out_stats) *out_stats = st;
    return ok ? 1 : 0;
}

int32_t kont_idwr_prefix_session_decide(kont_idwr_prefix_session_t *sess,
                                        const int32_t *question_tokens,
                                        uint32_t n_question,
                                        const int32_t *opt_tokens_flat,
                                        const uint32_t *opt_lens,
                                        uint32_t num_options,
                                        float temperature,
                                        kont_idwr_result_t *out_res,
                                        kont_idwr_wave_stats_t *out_stats) {
    return kont_idwr_prefix_session_decide_ex(sess, question_tokens, n_question,
                                              opt_tokens_flat, opt_lens, num_options,
                                              0u, 0u, 0u, temperature, out_res, out_stats);
}
