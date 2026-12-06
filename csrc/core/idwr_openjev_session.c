/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 11 (Rebased to ADR-0081 EMMU): EMMU Scope-Native IDWR Engine &
 * Dynamic Adaptive Payload Regulator (`csrc/core/idwr_openjev_session.c`, `< 600L`).
 *   - ZERO hardcoded payload ratios: derives live `gdn_state` vs `attn_kv` shares
 *     from `model->layer_kinds`, context length `L`, Plane-B `shadow_price`,
 *     `host_pressure`, and IDWR verification state (`kont_idwr_emmu_adapt_payload_plan`).
 *   - Enforces P-core fail-closed gates (Anti-Trap firewall + lock-free 64B Seqlock
 *     + SRFI-226 virtual capability) and executes waves via Pareto-optimal
 *     Register-Resident SRAM-Tiled `ForkStar` (`max_ssm_slots = 1`) or
 *     Chunk-16 AMX + Flash-GQA `OptionForest` (`max_ssm_slots >= 2`).
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"
#include "kont_backend.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* Implemented in `idwr_emmu_gdn_codec.c`. */
uint16_t kont_idwr_emmu_compute_weight_rho_milli(const kont_model_t *m, uint32_t chunk_len,
                                                 uint32_t *out_rho_milli_per_head);

static double scope_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static int scope_ensure_blocks(kont_seq_t *seq, uint32_t tpb, uint32_t end_pos) {
    uint32_t need = (end_pos + tpb - 1u) / tpb;
    if (need == 0u) need = 1u;
    while (kont_seq_block_count(seq) < need) {
        if (kont_seq_append_new_block(seq) < 0) return 0;
    }
    return 1;
}

static uint32_t scope_count_gqa_slots(const kont_model_t *m) {
    if (!m) return 0u;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return m->n_layers;
    uint32_t n = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) ++n;
    }
    return n;
}

static int scope_ensure_spec_tree_kv(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t n_nodes) {
    if (!bc || !m || n_nodes == 0u) return 0;
    uint32_t n_gqa = scope_count_gqa_slots(m);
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

static float scope_probe_temperature(float temp, uint32_t l_probe, uint32_t n_layers) {
    if (l_probe == 0u || l_probe >= n_layers) return temp;
    float r = (float)l_probe / (float)n_layers;
    float scale = r * r * r;
    if (scale < 0.15f) scale = 0.15f;
    return temp * scale;
}

static int scope_should_exit(const kont_idwr_result_t *res, uint32_t l_probe, uint32_t n_layers,
                             uint32_t tau_ee_milli, uint32_t tau_margin_milli) {
    if (l_probe == 0u || l_probe >= n_layers) return 1;
    kont_idwr_early_exit_plan_t ee;
    if (!kont_idwr_eval_early_exit(res, l_probe, n_layers, tau_ee_milli, tau_margin_milli, 8u, &ee)) {
        return 0;
    }
    return (ee.status == KONT_IDWR_EE_STATUS_EXIT_DONE) ? 1 : 0;
}

static int scope_score_head(kont_metal_openjev_head_t *mhead, const kont_openjev_head_t *cpu_head,
                            const float *qh, const float *oh, uint32_t K, float temp,
                            kont_idwr_result_t *out_res, double *head_us_acc) {
    if (mhead) {
        double hw = 0.0;
        if (!kont_metal_openjev_head_eval(mhead, qh, oh, K, temp, 1u, out_res, &hw)) return 0;
        *head_us_acc += hw;
        return 1;
    }
    double t0 = scope_now_us();
    int ok = kont_openjev_head_eval_f32(cpu_head, qh, oh, K, temp, out_res);
    *head_us_acc += (scope_now_us() - t0);
    return ok;
}

static int scope_run_slice_tree(kont_engine_t *eng, kont_batch_ctx_t *bc, uint32_t n_nodes,
                                uint32_t l_start, uint32_t l_end, int32_t det, double *bb_us_acc) {
    uint32_t flags = KONT_SLICE_EXIT_SAVE_X | ((l_start == 0u) ? KONT_SLICE_ENTRY_EMBED : KONT_SLICE_ENTRY_LOAD_X);
    kont_batch_set_layer_slice_plan(bc, l_start, l_end, flags);
    bc->spec_tree_active = 1;
    bc->spec_ssm_capture = 1;
    bc->spec_ssm_seq_mutated = 0u;
    double t0 = scope_now_us();
    int32_t ran = kont_engine_batch_exec(eng, bc, det, 0);
    *bb_us_acc += (scope_now_us() - t0);
    bc->spec_tree_active = 0;
    bc->spec_ssm_capture = 0;
    return (ran == (int32_t)n_nodes);
}

struct kont_idwr_emmu_scope {
    kont_engine_t             *eng;
    const kont_model_t        *model;
    kont_arena_t              *arena;
    kont_batch_ctx_t          *bc;
    kont_metal_openjev_head_t *mhead;
    const kont_openjev_head_t *cpu_head;
    kont_emmu_arena_t         *emmu;
    uint32_t                   emmu_slot;
    uint32_t                   weaver_domain_tag;
    kont_emmu_virt_cap_t       virt_cap;
    uint8_t                    h_spine[32];
    uint8_t                    h_dirty[32];
    uint8_t                    ghost_sig[16];
    uint32_t                   published;
    kont_seq_t                *seq;
    float                     *last_h;
    uint32_t                   len;
    int32_t                    det;
};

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
                                              uint8_t out_ghost_sig[16]) {
    if (!scope) return 0;
    if (out_model)     *out_model     = scope->model;
    if (out_arena)     *out_arena     = scope->arena;
    if (out_seq)       *out_seq       = scope->seq;
    if (out_emmu)      *out_emmu      = scope->emmu;
    if (out_slot)      *out_slot      = scope->emmu_slot;
    if (out_domain)    *out_domain    = scope->weaver_domain_tag;
    if (out_len)       *out_len       = scope->len;
    if (out_published) *out_published = scope->published;
    if (out_h_spine)   memcpy(out_h_spine, scope->h_spine, 32u);
    if (out_ghost_sig) memcpy(out_ghost_sig, scope->ghost_sig, 16u);
    return 1;
}

int32_t kont_idwr_emmu_scope_refresh_cap_internal(kont_idwr_emmu_scope_t *scope) {
    if (!scope || !scope->emmu) return 0;
    return kont_emmu_cap_suspend(scope->emmu, scope->emmu_slot, &scope->virt_cap);
}

int32_t kont_idwr_emmu_scope_exec_handles_internal(kont_idwr_emmu_scope_t *scope,
                                                   struct kont_engine **out_eng,
                                                   struct kont_batch_ctx **out_bc,
                                                   kont_metal_openjev_head_t **out_mhead,
                                                   const kont_openjev_head_t **out_cpu_head,
                                                   const float **out_last_h,
                                                   kont_emmu_virt_cap_t **out_cap,
                                                   int32_t *out_det) {
    if (!scope) return 0;
    if (out_eng)      *out_eng      = scope->eng;
    if (out_bc)       *out_bc       = scope->bc;
    if (out_mhead)    *out_mhead    = scope->mhead;
    if (out_cpu_head) *out_cpu_head = scope->cpu_head;
    if (out_last_h)   *out_last_h   = scope->last_h;
    if (out_cap)      *out_cap      = &scope->virt_cap;
    if (out_det)      *out_det      = scope->det;
    return 1;
}

kont_idwr_emmu_scope_t *kont_idwr_emmu_scope_open(struct kont_engine *eng,
                                                  const struct kont_model *model,
                                                  struct kont_arena *arena,
                                                  struct kont_batch_ctx *bc,
                                                  kont_metal_openjev_head_t *mhead,
                                                  const kont_openjev_head_t *cpu_head,
                                                  kont_emmu_arena_t *emmu,
                                                  uint32_t emmu_slot,
                                                  uint32_t weaver_domain_tag,
                                                  uint32_t max_blocks,
                                                  int32_t deterministic_gemm) {
    if (!eng || !model || !arena || !bc || !emmu || (!mhead && !cpu_head)) return NULL;
    if (weaver_domain_tag == 0u || emmu_slot >= emmu->capacity) return NULL;
    if (model->hidden_dim != KONT_OPENJEV_INPUT_DIM) return NULL;
    kont_idwr_emmu_scope_t *s = (kont_idwr_emmu_scope_t *)calloc(1u, sizeof(*s));
    if (!s) return NULL;
    s->seq = kont_seq_create(arena, (max_blocks > 0u) ? max_blocks : 128u);
    s->last_h = (float *)malloc((size_t)model->hidden_dim * sizeof(float));
    if (!s->seq || !s->last_h) {
        if (s->seq) kont_seq_release_all(s->seq);
        free(s->last_h);
        free(s);
        return NULL;
    }
    s->eng               = eng;
    s->model             = model;
    s->arena             = arena;
    s->bc                = bc;
    s->mhead             = mhead;
    s->cpu_head          = cpu_head;
    s->emmu              = emmu;
    s->emmu_slot         = emmu_slot;
    s->weaver_domain_tag = weaver_domain_tag;
    s->det               = deterministic_gemm;
    return s;
}

kont_idwr_emmu_scope_t *kont_idwr_emmu_scope_fork(const kont_idwr_emmu_scope_t *parent,
                                                  uint32_t child_emmu_slot) {
    if (!parent || !parent->published || !parent->seq || !parent->emmu) return NULL;
    if (child_emmu_slot >= parent->emmu->capacity || child_emmu_slot == parent->emmu_slot) return NULL;
    kont_idwr_emmu_scope_t *c = (kont_idwr_emmu_scope_t *)calloc(1u, sizeof(*c));
    if (!c) return NULL;
    c->seq = kont_seq_fork(parent->seq);
    c->last_h = (float *)malloc((size_t)parent->model->hidden_dim * sizeof(float));
    if (!c->seq || !c->last_h) {
        if (c->seq) kont_seq_release_all(c->seq);
        free(c->last_h);
        free(c);
        return NULL;
    }
    memcpy(c->last_h, parent->last_h, (size_t)parent->model->hidden_dim * sizeof(float));
    c->eng               = parent->eng;
    c->model             = parent->model;
    c->arena             = parent->arena;
    c->bc                = parent->bc;
    c->mhead             = parent->mhead;
    c->cpu_head          = parent->cpu_head;
    c->emmu              = parent->emmu;
    c->emmu_slot         = child_emmu_slot;
    c->weaver_domain_tag = parent->weaver_domain_tag;
    c->len               = parent->len;
    c->det               = parent->det;
    return c;
}

void kont_idwr_emmu_scope_close(kont_idwr_emmu_scope_t *scope) {
    if (!scope) return;
    if (scope->seq) kont_seq_release_all(scope->seq);
    free(scope->last_h);
    free(scope);
}

uint32_t kont_idwr_emmu_scope_len(const kont_idwr_emmu_scope_t *scope) {
    return scope ? scope->len : 0u;
}

int32_t kont_idwr_emmu_scope_h_spine(const kont_idwr_emmu_scope_t *scope, uint8_t out_h_spine[32]) {
    if (!scope || !out_h_spine || !scope->published) return 0;
    memcpy(out_h_spine, scope->h_spine, 32u);
    return 1;
}

/* Dynamically regulate EMMU payload budget, thermodynamic phase & physical wave path
 * from real model layer topology, live length L, Plane-B shadow_price, host_pressure & verification. */
int32_t kont_idwr_emmu_adapt_payload_plan(const kont_idwr_emmu_scope_t *scope,
                                          uint32_t wave_tokens,
                                          uint32_t host_pressure,
                                          uint32_t verified_milestone,
                                          uint32_t idwr_halt_confirmed,
                                          kont_idwr_emmu_payload_plan_t *out_plan) {
    if (!scope || !scope->model || !out_plan) return 0;
    const kont_model_t *m = scope->model;
    kont_idwr_emmu_payload_plan_t pl;
    memset(&pl, 0, sizeof(pl));

    pl.n_attn_layers = scope_count_gqa_slots(m);
    pl.n_gdn_layers  = (m->n_layers >= pl.n_attn_layers) ? (m->n_layers - pl.n_attn_layers) : 0u;
    pl.gdn_active_bytes = (pl.n_gdn_layers > 0u)
        ? (uint64_t)(m->ssm_decoupled_pool ? m->ssm_pool_slot_bytes
                                           : (size_t)pl.n_gdn_layers * (size_t)kont_model_ssm_snapshot_bytes(m))
        : 0ULL;
    uint32_t n_blocks = (scope->len > 0u)
        ? ((scope->len + m->tokens_per_block - 1u) / m->tokens_per_block) : 0u;
    pl.attn_kv_bytes = (pl.n_attn_layers > 0u && n_blocks > 0u)
        ? ((uint64_t)n_blocks * (uint64_t)kont_model_kv_block_bytes(m))
        : 0ULL;

    uint64_t tot_b = pl.gdn_active_bytes + pl.attn_kv_bytes;
    if (tot_b > 0ULL) {
        pl.gdn_share_milli  = (uint32_t)((pl.gdn_active_bytes * 1000ULL) / tot_b);
        pl.attn_share_milli = 1000u - pl.gdn_share_milli;
    }

    float sprice = (scope->emmu && scope->emmu_slot < scope->emmu->capacity)
                 ? scope->emmu->plane_b[scope->emmu_slot].shadow_price : 0.0f;
    if (verified_milestone != 0u && idwr_halt_confirmed != 0u) {
        /* Verified & completed milestone -> Phase 4 Symbolic Escape (0 B tensor residency). */
        pl.target_phase    = KONT_EMMU_PHASE_SYMBOLIC;
        pl.strat_park_now  = (pl.n_gdn_layers > 0u) ? 1u : 0u;
        pl.symbolic_escape = 1u;
    } else if (host_pressure >= 2u || (host_pressure == 1u && sprice < 0.05f && pl.gdn_share_milli >= 400u)) {
        /* Memory pressure or cold GDN-dominant scope -> Crystalline stratified cartridge parking. */
        pl.target_phase   = KONT_EMMU_PHASE_CRYSTALLINE;
        pl.strat_park_now = (pl.n_gdn_layers > 0u) ? 1u : 0u;
    } else {
        /* Active high-value scope -> Liquid resident in Unified Memory. */
        pl.target_phase = KONT_EMMU_PHASE_LIQUID;
    }

    uint32_t ssm_cap = m->ssm_decoupled_pool ? kont_arena_ssm_capacity(scope->arena) : 0u;
    uint32_t ssm_live = (m->ssm_decoupled_pool && scope->arena->ssm_pool)
                        ? kont_arena_live_blocks(scope->arena->ssm_pool) : 0u;
    uint32_t ssm_free = (ssm_cap > ssm_live) ? (ssm_cap - ssm_live) : 0u;
    int is_metal = (kont_engine_backend_id(scope->eng) == (int32_t)KONT_BACKEND_METAL);
    if (is_metal && (wave_tokens <= 512u || (m->ssm_decoupled_pool && ssm_free < 1u) || host_pressure >= 2u)) {
        pl.recommended_path = KONT_IDWR_WAVE_FORK_STAR;
    } else {
        pl.recommended_path = KONT_IDWR_WAVE_OPTION_FOREST;
    }

    *out_plan = pl;
    return 1;
}

int32_t kont_idwr_emmu_scope_publish(kont_idwr_emmu_scope_t *scope,
                                     const uint8_t *spine_sig,
                                     size_t spine_sig_len,
                                     const int32_t *tokens,
                                     uint32_t n_tokens,
                                     const uint8_t ghost_sig[16],
                                     uint8_t segment_role) {
    if (!scope || !spine_sig || spine_sig_len == 0u || !tokens || n_tokens == 0u || !ghost_sig) return 0;
    const kont_model_t *m = scope->model;
    kont_batch_ctx_t *bc = scope->bc;
    if (!scope_ensure_blocks(scope->seq, m->tokens_per_block, scope->len + n_tokens)) return 0;

    uint32_t off = 0u;
    while (off < n_tokens) {
        uint32_t chunk = n_tokens - off;
        if (chunk > bc->max_batch) chunk = bc->max_batch;
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < chunk; ++i) {
            if (kont_batch_push_ex(bc, scope->seq, scope->len + i, tokens[off + i], NULL, 0) < 0) return 0;
        }
        kont_batch_set_layer_slice_plan(bc, 0u, m->n_layers,
                                        KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
        if (kont_engine_batch_exec(scope->eng, bc, scope->det, 0) != (int32_t)chunk) return 0;
        scope->len += chunk;
        off += chunk;
        if (off == n_tokens) {
            if (!kont_idwr_extract_normed_hidden(m, bc, chunk - 1u, scope->last_h)) return 0;
        }
    }

    if (!kont_emmu_compute_split_merkle(scope->weaver_domain_tag,
                                        spine_sig, spine_sig_len,
                                        (const uint8_t *)tokens, (size_t)n_tokens * sizeof(int32_t),
                                        NULL, 0u,
                                        scope->h_spine, scope->h_dirty)) {
        return 0;
    }
    memcpy(scope->ghost_sig, ghost_sig, 16u);
    uint16_t max_rho_q16 = kont_idwr_emmu_compute_weight_rho_milli(m, scope->len, NULL);
    uint16_t tok_aligned = (uint16_t)(((scope->len + 63u) / 64u) * 64u);
    uint32_t ssm_sid = (scope->seq->ssm_slot_id >= 0) ? (uint32_t)scope->seq->ssm_slot_id : 0u;
    uint32_t gen = kont_emmu_ecore_publish(scope->emmu, scope->emmu_slot,
                                           scope->h_spine, scope->ghost_sig,
                                           scope->weaver_domain_tag, tok_aligned,
                                           max_rho_q16, segment_role,
                                           ssm_sid, ssm_sid);
    if (gen == 0u) return 0;
    if (!kont_emmu_cap_suspend(scope->emmu, scope->emmu_slot, &scope->virt_cap)) return 0;
    scope->published = 1u;
    return 1;
}

static int scope_decide_fork_star(kont_idwr_emmu_scope_t *scope,
                                  const int32_t *question_tokens, uint32_t n_question,
                                  const int32_t *opt_tokens_flat, const uint32_t *opt_offs,
                                  const uint32_t *opt_lens, uint32_t K, uint32_t lcop,
                                  uint32_t total_nodes, int use_fork_star, uint32_t first_le,
                                  uint32_t tau_ee, uint32_t tau_margin, float temp,
                                  kont_idwr_result_t *out_res, kont_idwr_wave_stats_t *st) {
    const kont_model_t *m = scope->model;
    kont_batch_ctx_t *bc = scope->bc;
    const uint32_t H = m->hidden_dim;
    const uint32_t n_layers = m->n_layers;
    const uint32_t q_lcop_len = n_question + lcop;

    if (!kont_batch_ensure_spec_ssm_ring(bc, m, use_fork_star ? 1u : total_nodes) ||
        !scope_ensure_spec_tree_kv(bc, m, total_nodes)) return 0;

    kont_batch_reset(bc);
    uint32_t term_nodes[KONT_IDWR_MAX_OPTIONS];
    uint32_t idx = 0u, max_depth = 0u;
    for (uint32_t i = 0u; i < q_lcop_len; ++i) {
        int32_t tok = (i < n_question) ? question_tokens[i] : opt_tokens_flat[opt_offs[0] + (i - n_question)];
        bc->seqs[idx] = scope->seq;
        bc->positions[idx] = scope->len + i;
        bc->in_tokens[idx] = tok;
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
    const int32_t trunk_tail = (q_lcop_len > 0u) ? (int32_t)(q_lcop_len - 1u) : -1;
    bc->fork_star_branch_off[0] = q_lcop_len;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t slen = opt_lens[k] - lcop;
        for (uint32_t j = 0u; j < slen; ++j) {
            int32_t par = (j == 0u) ? trunk_tail : (int32_t)(idx - 1u);
            uint32_t dep = q_lcop_len + j;
            bc->seqs[idx] = scope->seq;
            bc->positions[idx] = scope->len + dep;
            bc->in_tokens[idx] = opt_tokens_flat[opt_offs[k] + lcop + j];
            bc->masks[idx] = NULL;
            bc->want_logits[idx] = 0u;
            if (!use_fork_star) {
                bc->spec_tree_parent[idx] = par;
                bc->spec_tree_depth[idx] = dep;
                bc->spec_tree_ancestor_mask[idx] = (par < 0) ? (1ULL << idx) : (bc->spec_tree_ancestor_mask[(uint32_t)par] | (1ULL << idx));
            }
            if (dep > max_depth) max_depth = dep;
            if (j + 1u == slen) term_nodes[k] = idx;
            ++idx;
        }
        bc->fork_star_branch_off[k + 1u] = idx;
    }
    bc->cur_batch = total_nodes;
    bc->spec_tree_base_pos = scope->len;
    bc->spec_tree_max_depth = max_depth;
    bc->fork_star_active = use_fork_star ? 1u : 0u;
    bc->fork_star_n_trees = 1u;
    bc->fork_star_trunk_len = q_lcop_len;
    bc->fork_star_n_branches = K;

    float *qh = (float *)malloc((size_t)H * sizeof(float));
    float *oh = (float *)malloc((size_t)K * (size_t)H * sizeof(float));
    int ok = (qh != NULL && oh != NULL);

    if (ok) ok = scope_run_slice_tree(scope->eng, bc, total_nodes, 0u, first_le, scope->det, &st->backbone_us);
    if (ok) {
        if (n_question > 0u) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
        else memcpy(qh, scope->last_h, (size_t)H * sizeof(float));
    }
    for (uint32_t k = 0u; ok && k < K; ++k) {
        ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
    }
    if (ok) {
        float t_eval = (first_le < n_layers) ? scope_probe_temperature(temp, first_le, n_layers) : temp;
        ok = scope_score_head(scope->mhead, scope->cpu_head, qh, oh, K, t_eval, out_res, &st->head_gpu_us);
    }
    if (ok && first_le < n_layers) {
        if (scope_should_exit(out_res, first_le, n_layers, tau_ee, tau_margin)) {
            st->layers_ran = first_le;
            st->early_exited = 1u;
        } else {
            ok = scope_run_slice_tree(scope->eng, bc, total_nodes, first_le, n_layers, scope->det, &st->backbone_us);
            if (ok) {
                if (n_question > 0u) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
                else memcpy(qh, scope->last_h, (size_t)H * sizeof(float));
            }
            for (uint32_t k = 0u; ok && k < K; ++k) {
                ok = kont_idwr_extract_normed_hidden(m, bc, term_nodes[k], oh + (size_t)k * H);
            }
            if (ok) ok = scope_score_head(scope->mhead, scope->cpu_head, qh, oh, K, temp, out_res, &st->head_gpu_us);
            st->layers_ran = n_layers;
            st->escalated_clean = 1u;
        }
    } else if (ok) {
        st->layers_ran = n_layers;
    }

    bc->fork_star_active = 0u;
    bc->fork_star_n_trees = 0u;
    free(qh);
    free(oh);
    st->path_kind = use_fork_star ? KONT_IDWR_WAVE_FORK_STAR : KONT_IDWR_WAVE_SESSION_SPECTREE;
    st->ssm_clones_saved = K + ((q_lcop_len > 0u) ? 1u : 0u);
    st->ssm_bytes_saved = (uint64_t)st->ssm_clones_saved *
        (uint64_t)(m->ssm_decoupled_pool ? m->ssm_pool_slot_bytes : (size_t)kont_model_kv_block_bytes(m));
    return ok;
}

int32_t kont_idwr_emmu_scope_decide(kont_idwr_emmu_scope_t *scope,
                                    uint32_t req_weaver_domain,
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
    if (!scope || !scope->published || scope->len == 0u || !opt_tokens_flat || !opt_lens || !out_res) return 0;
    if (n_question > 0u && !question_tokens) return 0;
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;

    if (kont_emmu_firewall_is_quarantined(scope->emmu)) return 0;
    kont_emmu_read_snap_t snap;
    if (!kont_emmu_pcore_read_slot(scope->emmu, scope->emmu_slot, req_weaver_domain, 16u, &snap)) return 0;
    if (memcmp(snap.read_slot.h_spine, scope->h_spine, 32u) != 0) return 0;
    uint32_t cur_phase = 0u;
    if (!kont_emmu_cap_resume(scope->emmu, &scope->virt_cap, &cur_phase)) return 0;
    if (cur_phase == KONT_EMMU_PHASE_FREE || cur_phase == KONT_EMMU_PHASE_SYMBOLIC) return 0;

    const kont_model_t *m = scope->model;
    kont_batch_ctx_t *bc = scope->bc;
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
    uint32_t first_le = (n_question > 0u && early_exit_layer > 0u && early_exit_layer < n_layers)
                        ? early_exit_layer : n_layers;

    kont_idwr_wave_stats_t st;
    memset(&st, 0, sizeof(st));
    st.lcop_tokens_saved = lcop * (num_options - 1u);
    double t_all0 = scope_now_us();

    kont_idwr_emmu_payload_plan_t adapt;
    (void)kont_idwr_emmu_adapt_payload_plan(scope, total_nodes, 0u, 0u, 0u, &adapt);
    const uint32_t ssm_cap = use_opt_forest ? kont_arena_ssm_capacity(scope->arena) : 0u;
    const int can_fork_star = (kont_engine_backend_id(scope->eng) == (int32_t)KONT_BACKEND_METAL &&
                               (m->ssm_decoupled_pool != 0u || scope->len == 0u));
    const int prefer_fork_star = can_fork_star && (adapt.recommended_path == KONT_IDWR_WAVE_FORK_STAR);

    int ok = 1;
    if ((prefer_fork_star || (!can_fork_star && total_nodes <= 64u)) && total_nodes <= bc->max_batch) {
        ok = scope_decide_fork_star(scope, question_tokens, n_question, opt_tokens_flat, opt_offs,
                                    opt_lens, num_options, lcop, total_nodes, can_fork_star, first_le,
                                    tau_ee_milli, tau_margin_milli, temperature, out_res, &st);
    } else {
        if (n_question == 0u && use_opt_forest && ssm_cap < 2u && lcop > 0u) {
            lcop = 0u; opt_nodes = raw_opt_nodes; q_lcop_len = 0u; st.lcop_tokens_saved = 0u;
        }
        if (q_lcop_len > bc->max_batch || opt_nodes > bc->max_batch) return 0;

        float *qh = (float *)malloc((size_t)H * sizeof(float));
        float *oh = (float *)malloc((size_t)num_options * (size_t)H * sizeof(float));
        float *q_x_saved = (first_le < n_layers && q_lcop_len > 0u)
                           ? (float *)malloc((size_t)q_lcop_len * (size_t)H * sizeof(float)) : NULL;
        float *opt_x_saved = (first_le < n_layers)
                             ? (float *)malloc((size_t)opt_nodes * (size_t)H * sizeof(float)) : NULL;
        ok = (qh && oh && (first_le == n_layers || (opt_x_saved && (q_lcop_len == 0u || q_x_saved))));

        kont_seq_t *base_seq = scope->seq, *q_seq = NULL;
        uint32_t base_pos = scope->len;
        if (ok && q_lcop_len > 0u) {
            q_seq = kont_seq_fork(scope->seq);
            if (!q_seq || !scope_ensure_blocks(q_seq, m->tokens_per_block, scope->len + q_lcop_len)) ok = 0;
            if (ok) {
                kont_batch_reset(bc);
                for (uint32_t i = 0u; i < n_question; ++i)
                    if (kont_batch_push_ex(bc, q_seq, scope->len + i, question_tokens[i], NULL, 0) < 0) { ok = 0; break; }
                for (uint32_t i = 0u; ok && i < lcop; ++i)
                    if (kont_batch_push_ex(bc, q_seq, scope->len + n_question + i, opt_tokens_flat[opt_offs[0] + i], NULL, 0) < 0) { ok = 0; break; }
            }
            if (ok) {
                kont_batch_set_layer_slice_plan(bc, 0u, first_le, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
                double t0 = scope_now_us();
                ok = (kont_engine_batch_exec(scope->eng, bc, scope->det, 0) == (int32_t)q_lcop_len);
                st.backbone_us += (scope_now_us() - t0);
            }
            if (ok) {
                ok = (n_question > 0u) ? kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh)
                                       : (memcpy(qh, scope->last_h, (size_t)H * sizeof(float)), 1);
                if (ok && q_x_saved) memcpy(q_x_saved, bc->X, (size_t)q_lcop_len * (size_t)H * sizeof(float));
            }
            base_seq = q_seq;
            base_pos = scope->len + q_lcop_len;
        } else if (ok) {
            memcpy(qh, scope->last_h, (size_t)H * sizeof(float));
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
                if (!opt_seqs[k] || !scope_ensure_blocks(opt_seqs[k], m->tokens_per_block, base_pos + slen)) { ok = 0; break; }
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
            double t0 = scope_now_us();
            ok = (kont_engine_batch_exec(scope->eng, bc, scope->det, 0) == (int32_t)opt_nodes);
            st.backbone_us += (scope_now_us() - t0);
            bc->ephemeral_ro_ssm = 0u;
        }
        if (ok) {
            if (opt_x_saved) memcpy(opt_x_saved, bc->X, (size_t)opt_nodes * (size_t)H * sizeof(float));
            for (uint32_t k = 0u; ok && k < num_options; ++k)
                ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
        }
        if (ok) {
            float t_eval = (first_le < n_layers) ? scope_probe_temperature(temperature, first_le, n_layers) : temperature;
            ok = scope_score_head(scope->mhead, scope->cpu_head, qh, oh, num_options, t_eval, out_res, &st.head_gpu_us);
        }
        if (ok && first_le < n_layers) {
            if (scope_should_exit(out_res, first_le, n_layers, tau_ee_milli, tau_margin_milli)) {
                st.layers_ran = first_le; st.early_exited = 1u;
            } else {
                for (uint32_t k = 0u; k < num_options; ++k)
                    if (opt_seqs[k]) { kont_seq_release_all(opt_seqs[k]); opt_seqs[k] = NULL; }
                if (q_seq) {
                    kont_batch_reset(bc);
                    for (uint32_t i = 0u; i < n_question; ++i)
                        if (kont_batch_push_ex(bc, q_seq, scope->len + i, question_tokens[i], NULL, 0) < 0) { ok = 0; break; }
                    for (uint32_t i = 0u; ok && i < lcop; ++i)
                        if (kont_batch_push_ex(bc, q_seq, scope->len + n_question + i, opt_tokens_flat[opt_offs[0] + i], NULL, 0) < 0) { ok = 0; break; }
                    if (ok) {
                        memcpy(bc->X, q_x_saved, (size_t)q_lcop_len * (size_t)H * sizeof(float));
                        kont_batch_set_layer_slice_plan(bc, first_le, n_layers, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X);
                        double t0 = scope_now_us();
                        ok = (kont_engine_batch_exec(scope->eng, bc, scope->det, 0) == (int32_t)q_lcop_len);
                        st.backbone_us += (scope_now_us() - t0);
                    }
                    if (ok) ok = kont_idwr_extract_normed_hidden(m, bc, n_question - 1u, qh);
                }
                if (ok) {
                    kont_batch_reset(bc);
                    uint32_t row = 0u;
                    for (uint32_t k = 0u; k < num_options && ok; ++k) {
                        uint32_t slen = opt_lens[k] - lcop;
                        opt_seqs[k] = use_opt_forest ? kont_seq_fork(base_seq) : kont_seq_clone_eager(base_seq);
                        if (!opt_seqs[k] || !scope_ensure_blocks(opt_seqs[k], m->tokens_per_block, base_pos + slen)) { ok = 0; break; }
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
                    double t0 = scope_now_us();
                    ok = (kont_engine_batch_exec(scope->eng, bc, scope->det, 0) == (int32_t)opt_nodes);
                    st.backbone_us += (scope_now_us() - t0);
                    bc->ephemeral_ro_ssm = 0u;
                }
                for (uint32_t k = 0u; ok && k < num_options; ++k)
                    ok = kont_idwr_extract_normed_hidden(m, bc, term_rows[k], oh + (size_t)k * H);
                if (ok) ok = scope_score_head(scope->mhead, scope->cpu_head, qh, oh, num_options, temperature, out_res, &st.head_gpu_us);
                st.layers_ran = n_layers; st.escalated_clean = 1u;
            }
        } else if (ok) {
            st.layers_ran = n_layers;
        }

        for (uint32_t k = 0u; k < num_options; ++k) if (opt_seqs[k]) kont_seq_release_all(opt_seqs[k]);
        if (q_seq) kont_seq_release_all(q_seq);
        free(q_x_saved); free(opt_x_saved); free(qh); free(oh);
        st.path_kind        = KONT_IDWR_WAVE_OPTION_FOREST;
        st.ssm_clones_saved = use_opt_forest ? num_options : 0u;
        st.ssm_bytes_saved  = use_opt_forest ? ((uint64_t)num_options * (uint64_t)m->ssm_pool_slot_bytes) : 0ULL;
    }

    st.total_us = scope_now_us() - t_all0;
    if (ok) {
        uint32_t work_us = (uint32_t)(st.total_us > 1.0 ? st.total_us : 1.0);
        uint32_t state_b = (uint32_t)(adapt.gdn_active_bytes + adapt.attn_kv_bytes);
        (void)kont_emmu_ecore_pricing_sweep(scope->emmu, scope->emmu_slot,
                                            scope->len * 8u, work_us, state_b ? state_b : 1u, 1.0f, 0.25f);
    }
    if (out_stats) *out_stats = st;
    return ok ? 1 : 0;
}
