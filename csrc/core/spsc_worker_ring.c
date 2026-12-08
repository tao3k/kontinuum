/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever M7 (`16 KiB`-Page Wait-Free `128 B`-Padded SPSC Worker Command Ring),
 * Lever M5b (Native `16 KiB` VM-Page Unified Buffer Allocator),
 * Lever M10 (Silicon-Aware Dynamic Sub-Wake & Per-Worker Independent `cmd_seq`),
 * & Lever M7b (Parallel Canonical FNV-64 Prefix Hash + Fused `H19 x H21` Wave)
 * (`csrc/core/spsc_worker_ring.c`).
 */

#include "kont_spsc_worker_ring.h"
#include "spsc_worker_ring_ops.h"
#include "kont_hotpath_kernels.h"
#include "kont_abi.h"
#include "kont_sampler.h"
#include "kont_silicon_concurrency.h"
#include "kont_single_host_barrier.h"

#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    _Alignas(KONT_SPSC_SLOT_BYTES) _Atomic uint64_t cmd_seq;
    _Atomic uint32_t sleeping;
    uint32_t         op_code;
    uint32_t         lo;
    uint32_t         hi;
    uint32_t         aux0;
    uint32_t         aux1;
    uint64_t         arg0;
    uint64_t         arg1;
    const void      *ptr0;
    const void      *ptr1;
    void            *out0;
    void            *out1;
    uint8_t          pad[KONT_SPSC_SLOT_BYTES - 80u];
} kont_spsc_cmd_slot_t;

typedef struct {
    _Alignas(KONT_SPSC_SLOT_BYTES) _Atomic uint64_t ack_seq;
    uint64_t         result0;
    uint8_t          pad[KONT_SPSC_SLOT_BYTES - 16u];
} kont_spsc_ack_slot_t;

_Static_assert(sizeof(kont_spsc_cmd_slot_t) == KONT_SPSC_SLOT_BYTES, "128B SPSC cmd slot");
_Static_assert(sizeof(kont_spsc_ack_slot_t) == KONT_SPSC_SLOT_BYTES, "128B SPSC ack slot");

typedef struct {
    kont_spsc_cmd_slot_t cmds[KONT_SPSC_MAX_WORKERS];
    kont_spsc_ack_slot_t acks[KONT_SPSC_MAX_WORKERS];
} kont_spsc_mailbox_page_t;

_Static_assert(sizeof(kont_spsc_mailbox_page_t) <= KONT_PLATFORM_VM_PAGE_BYTES ||
               KONT_PLATFORM_VM_PAGE_BYTES == 4096u,
               "M7 mailbox fits in one native VM page");

typedef struct {
    kont_spsc_pool_t *pool;
    uint32_t          wid;
} spsc_worker_arg_t;

struct kont_spsc_pool {
    kont_spsc_mailbox_page_t *page; /* 16 KiB aligned on Apple M-series */
    uint32_t                  n_workers;
    uint32_t                  lane_kind;
    uint32_t                  spin_iters;
    uint32_t                  p_cpus_per_l2;
    uint64_t                  worker_seq[KONT_SPSC_MAX_WORKERS];
    pthread_mutex_t           call_mu;
    pthread_mutex_t           wake_mu;
    pthread_cond_t            wake_cv;
    pthread_t                 threads[KONT_SPSC_MAX_WORKERS];
    spsc_worker_arg_t         args[KONT_SPSC_MAX_WORKERS];
    _Atomic uint64_t          stat_waves;
    _Atomic uint64_t          stat_zero_sys;
    _Atomic uint64_t          stat_cond_wakes;
    _Atomic uint64_t          stat_worker_acks;
    _Atomic uint64_t          stat_subwake_waves;
    _Atomic uint64_t          stat_saved_wakes;
};

static uint64_t spsc_exec_cmd(const kont_spsc_cmd_slot_t *c) {
    switch (c->op_code) {
    case KONT_SPSC_OP_NOOP:
        return 1ULL;
    case KONT_SPSC_OP_HASH_U32: {
        const uint32_t *in = (const uint32_t *)c->ptr0;
        uint64_t *out = (uint64_t *)c->out0;
        uint32_t stride = c->aux0;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            const uint32_t *row = in + (size_t)i * (size_t)stride;
            uint64_t h = 0x9E3779B97F4A7C15ULL ^ (uint64_t)i;
            for (uint32_t j = 0u; j < stride; ++j) {
                h = kont_smt_mix64(h ^ (uint64_t)row[j]);
            }
            out[i] = h;
        }
        return (uint64_t)(c->hi - c->lo);
    }
    case KONT_SPSC_OP_MEMO_GRAFT_SLICE: {
        kont_smt_index_t *idx = (kont_smt_index_t *)(uintptr_t)c->arg1;
        const uint32_t *tails = (const uint32_t *)c->ptr0;
        uint32_t *out_toks = (uint32_t *)c->out0;
        uint32_t *out_lens = (uint32_t *)c->out1;
        uint32_t cnt = c->hi - c->lo;
        if (cnt == 0u) return 0ULL;
        uint32_t cap_w = kont_m9_clamp_batch_w(c->aux1);
        return (uint64_t)kont_smt_graft_batch(
            idx, c->arg0, c->aux0,
            tails + (size_t)c->lo * 4u, cnt, cap_w,
            out_toks + (size_t)c->lo * (size_t)cap_w,
            out_lens + c->lo);
    }
    case KONT_SPSC_OP_PREFIX_HASH_FNV64: {
        const spsc_prefix_hash_desc_t *d = (const spsc_prefix_hash_desc_t *)c->ptr0;
        uint64_t done = 0ULL;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            uint32_t nb_cap = kont_m7b_clamped_prefix_blocks(d->req_lens[i], d->tpb, d->blk_stride);
            int32_t nb = 0;
            if (nb_cap > 0u && d->tpb > 0u) {
                const int32_t *toks = d->all_toks + (size_t)d->req_offsets[i];
                uint64_t *out_h = d->out_hashes + (size_t)i * (size_t)d->blk_stride, h = 0xcbf29ce484222325ULL ^ d->req_salts[i];
                for (uint32_t b = 0u; b < nb_cap; ++b) {
                    h = (h ^ (uint64_t)b) * 0x100000001b3ULL;
                    for (uint32_t j = 0u; j < d->tpb; ++j)
                        h = (h ^ (uint64_t)(uint32_t)toks[(size_t)b * (size_t)d->tpb + (size_t)j]) * 0x100000001b3ULL;
                    out_h[b] = h;
                }
                nb = (int32_t)nb_cap;
            }
            d->out_counts[i] = nb;
            ++done;
        }
        return done;
    }
    case KONT_SPSC_OP_H21_COMPACT_SLICE: {
        const spsc_h21_desc_t *d = (const spsc_h21_desc_t *)c->ptr0;
        uint32_t cap_w = d->cap_w;
        uint64_t total_toks = 0ULL;
        uint32_t memo_toks[16u * KONT_M9_MAX_DRAFT];
        uint32_t memo_lens[16u];
        uint32_t pos = c->lo;
        while (pos < c->hi) {
            uint32_t chunk = c->hi - pos;
            if (chunk > 16u) chunk = 16u;
            (void)kont_smt_graft_batch(
                d->idx, d->model_digest, d->quant_mode,
                d->tails_4b + (size_t)pos * 4u, chunk, cap_w,
                memo_toks, memo_lens);
            for (uint32_t j = 0u; j < chunk; ++j) {
                uint32_t i = pos + j;
                uint32_t flen = d->forced_lens ? d->forced_lens[i] : 0u;
                const uint32_t *ftoks = (d->forced_toks && d->forced_stride > 0u)
                    ? (d->forced_toks + (size_t)i * (size_t)d->forced_stride) : NULL;
                if (flen > d->forced_stride) flen = d->forced_stride;
                kont_h21_compact_plan_t wres = kont_h21_compact_draft(
                    ftoks, flen,
                    memo_toks + (size_t)j * (size_t)cap_w, memo_lens[j],
                    cap_w,
                    d->out_toks + (size_t)i * (size_t)cap_w);
                d->out_lens[i] = wres.wave_len;
                d->out_forced_masks[i] = wres.forced_mask;
                total_toks += (uint64_t)wres.wave_len;
            }
            pos += chunk;
        }
        return total_toks;
    }
    case KONT_SPSC_OP_SAMPLE_LOGITS_BATCH: {
        const spsc_sample_desc_t *d = (const spsc_sample_desc_t *)c->ptr0;
        uint64_t done = 0ULL;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            kont_sampler_cfg_t cfg;
            memset(&cfg, 0, sizeof(cfg));
            cfg.temperature = d->temps ? d->temps[i] : 0.0;
            cfg.top_p = d->top_ps ? d->top_ps[i] : 1.0;
            cfg.min_p = d->min_ps ? d->min_ps[i] : 0.0;
            cfg.top_k = d->top_ks ? d->top_ks[i] : 0;
            cfg.repetition_penalty = 1.0;
            cfg.seed = d->seeds ? d->seeds[i] : 0ULL;
            cfg.step = d->steps ? d->steps[i] : 0u;
            d->out_toks[i] = kont_sample_logits_ex(
                d->all_logits + (size_t)i * (size_t)d->vocab_size,
                d->vocab_size, NULL, NULL, 0u, &cfg,
                NULL, NULL, NULL, NULL);
            ++done;
        }
        return done;
    }
    case KONT_SPSC_OP_SAMPLE_PENALIZED_BATCH: {
        const spsc_sample_pen_desc_t *d = (const spsc_sample_pen_desc_t *)c->ptr0;
        uint64_t done = 0ULL;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            const double *pf = d->params_f64 ? (d->params_f64 + (size_t)i * 6u) : NULL;
            const uint32_t *sp = d->spans_u32 ? (d->spans_u32 + (size_t)i * 4u) : NULL;
            uint32_t h_off = sp ? sp[0] : 0u;
            uint32_t h_len = sp ? sp[1] : 0u;
            uint32_t b_off = sp ? sp[2] : 0u;
            uint32_t b_len = sp ? sp[3] : 0u;
            kont_sampler_cfg_t cfg;
            memset(&cfg, 0, sizeof(cfg));
            cfg.temperature        = pf ? pf[0] : 0.0;
            cfg.top_p              = pf ? pf[1] : 1.0;
            cfg.min_p              = pf ? pf[2] : 0.0;
            cfg.repetition_penalty = pf ? pf[3] : 1.0;
            cfg.presence_penalty   = pf ? pf[4] : 0.0;
            cfg.frequency_penalty  = pf ? pf[5] : 0.0;
            cfg.top_k              = d->top_ks ? d->top_ks[i] : 0;
            cfg.seed               = d->seeds ? d->seeds[i] : 0ULL;
            cfg.step               = d->steps ? d->steps[i] : 0u;
            cfg.bias_ids           = (b_len > 0u && d->bias_ids) ? (d->bias_ids + b_off) : NULL;
            cfg.bias_vals          = (b_len > 0u && d->bias_vals) ? (d->bias_vals + b_off) : NULL;
            cfg.bias_len           = (cfg.bias_ids && cfg.bias_vals) ? b_len : 0u;
            d->out_toks[i] = kont_sample_logits_ex(
                d->all_logits + (size_t)i * (size_t)d->vocab_size,
                d->vocab_size, NULL,
                (h_len > 0u && d->hist_ids) ? (d->hist_ids + h_off) : NULL,
                (h_len > 0u && d->hist_ids) ? h_len : 0u,
                &cfg, NULL, NULL, NULL, NULL);
            ++done;
        }
        return done;
    }
    case KONT_SPSC_OP_DFA_COMPILE_STATES: {
        const spsc_dfa_states_desc_t *d = (const spsc_dfa_states_desc_t *)c->ptr0;
        uint64_t done = 0ULL;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            int32_t st = d->states[i];
            uint32_t pop = 0u;
            if (kont_m15_dfa_state_valid(st, d->num_states)) {
                kont_bitset_t *bs = kont_dfa_get_state_mask(d->dfa, d->tok, d->vocab_size, st);
                if (bs) pop = kont_bitset_popcount(bs);
            }
            if (d->out_pop) d->out_pop[i] = pop;
            ++done;
        }
        return done;
    }
    case KONT_SPSC_OP_BPE_ENCODE_BATCH: {
        const spsc_bpe_batch_desc_t *d = (const spsc_bpe_batch_desc_t *)c->ptr0;
        uint64_t done = 0ULL;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            uint64_t off = (uint64_t)d->src_offs[i];
            uint64_t len = (uint64_t)d->src_lens[i];
            int32_t cnt = 0;
            if (len > 0ULL && d->utf8_buf &&
                kont_m16_bpe_batch_span_valid(off, len, d->buf_len)) {
                cnt = kont_tok_encode_into(
                    d->tok, (const char *)(d->utf8_buf + off), (size_t)len,
                    d->out_ids + (size_t)i * (size_t)d->tok_stride,
                    (int32_t)d->tok_stride);
                if (cnt < 0) cnt = 0;
            }
            d->out_lens[i] = cnt;
            ++done;
        }
        return done;
    }
    default:
        return 0ULL;
    }
}

static void *spsc_worker_main(void *arg) {
    spsc_worker_arg_t *wa = (spsc_worker_arg_t *)arg;
    kont_spsc_pool_t *p = wa->pool;
    uint32_t wid = wa->wid;
    (void)kont_silicon_apply_lane_qos(p->lane_kind);

    kont_spsc_cmd_slot_t *cmd = &p->page->cmds[wid];
    kont_spsc_ack_slot_t *ack = &p->page->acks[wid];
    uint64_t local_ack = 0ULL;
    uint32_t spin_cap = p->spin_iters;

    for (;;) {
        uint64_t target = local_ack + 1ULL;
        uint64_t cur = atomic_load_explicit(&cmd->cmd_seq, memory_order_acquire);
        uint32_t sp = 0u;
        while (!kont_spsc_worker_has_cmd(cur, local_ack) &&
               kont_m4_should_continue_spin(sp, spin_cap)) {
            kont_platform_cpu_pause();
            ++sp;
            cur = atomic_load_explicit(&cmd->cmd_seq, memory_order_acquire);
        }
        if (!kont_spsc_worker_has_cmd(cur, local_ack)) {
            pthread_mutex_lock(&p->wake_mu);
            atomic_store_explicit(&cmd->sleeping, 1u, memory_order_seq_cst);
            while (atomic_load_explicit(&cmd->cmd_seq, memory_order_seq_cst) != target) {
                pthread_cond_wait(&p->wake_cv, &p->wake_mu);
            }
            atomic_store_explicit(&cmd->sleeping, 0u, memory_order_relaxed);
            pthread_mutex_unlock(&p->wake_mu);
        }
        if (cmd->op_code == KONT_SPSC_OP_SHUTDOWN) {
            local_ack = target;
            atomic_store_explicit(&ack->ack_seq, local_ack, memory_order_release);
            break;
        }
        ack->result0 = spsc_exec_cmd(cmd);
        local_ack = target;
        atomic_store_explicit(&ack->ack_seq, local_ack, memory_order_release);
    }
    return NULL;
}

static uint64_t spsc_dispatch_locked(kont_spsc_pool_t *p, uint32_t op_code,
                                     uint32_t count, uint32_t active_w,
                                     uint32_t aux0, uint32_t aux1,
                                     uint64_t arg0, uint64_t arg1,
                                     const void *ptr0, const void *ptr1,
                                     void *out0, void *out1) {
    uint32_t nw = p->n_workers;
    uint32_t aw = (op_code == KONT_SPSC_OP_SHUTDOWN || active_w == 0u || active_w > nw)
        ? nw : active_w;
    uint32_t any_sleeping = 0u;

    /* Populate & release SPSC command slots ONLY for active helpers 1..aw-1!
     * Idle workers `aw..nw-1` experience ZERO cacheline touches & keep prev_seq. */
    for (uint32_t k = 1u; k < aw; ++k) {
        kont_spsc_cmd_slot_t *c = &p->page->cmds[k];
        uint32_t lo = 0u, hi = 0u;
        kont_spsc_slice_bounds(count, aw, k, &lo, &hi);
        uint64_t seq_k = kont_m10_worker_next_seq(p->worker_seq[k], k, aw);
        p->worker_seq[k] = seq_k;
        c->op_code = op_code;
        c->lo = lo;
        c->hi = hi;
        c->aux0 = aux0;
        c->aux1 = aux1;
        c->arg0 = arg0;
        c->arg1 = arg1;
        c->ptr0 = ptr0;
        c->ptr1 = ptr1;
        c->out0 = out0;
        c->out1 = out1;
        atomic_store_explicit(&c->cmd_seq, seq_k, memory_order_seq_cst);
    }
    for (uint32_t k = 1u; k < aw; ++k) {
        if (atomic_load_explicit(&p->page->cmds[k].sleeping, memory_order_seq_cst) != 0u) {
            any_sleeping = 1u;
            break;
        }
    }
    if (aw > 1u) {
        if (kont_m4_should_signal_cond(any_sleeping)) {
            pthread_mutex_lock(&p->wake_mu);
            pthread_cond_broadcast(&p->wake_cv);
            pthread_mutex_unlock(&p->wake_mu);
            atomic_fetch_add_explicit(&p->stat_cond_wakes, 1ULL, memory_order_relaxed);
        } else {
            atomic_fetch_add_explicit(&p->stat_zero_sys, 1ULL, memory_order_relaxed);
        }
    }

    /* Execute worker 0 slice inline on caller thread (zero wasted core!). */
    uint64_t total_res = 0ULL;
    if (op_code != KONT_SPSC_OP_SHUTDOWN) {
        kont_spsc_cmd_slot_t *c0 = &p->page->cmds[0];
        uint32_t lo0 = 0u, hi0 = 0u;
        kont_spsc_slice_bounds(count, aw, 0u, &lo0, &hi0);
        c0->op_code = op_code;
        c0->lo = lo0;
        c0->hi = hi0;
        c0->aux0 = aux0;
        c0->aux1 = aux1;
        c0->arg0 = arg0;
        c0->arg1 = arg1;
        c0->ptr0 = ptr0;
        c0->ptr1 = ptr1;
        c0->out0 = out0;
        c0->out1 = out1;
        total_res = spsc_exec_cmd(c0);
    }

    /* Wait-free per-worker SPSC ack join ONLY for active helpers 1..aw-1 (0 mutex!). */
    for (uint32_t k = 1u; k < aw; ++k) {
        kont_spsc_ack_slot_t *a = &p->page->acks[k];
        uint64_t want_k = p->worker_seq[k];
        uint32_t sp = 0u;
        while (atomic_load_explicit(&a->ack_seq, memory_order_acquire) < want_k) {
            if (sp < KONT_M4_MAX_SPIN_CAP) {
                kont_platform_cpu_pause();
                ++sp;
            } else {
                sched_yield();
            }
        }
        total_res += a->result0;
    }
    if (op_code != KONT_SPSC_OP_SHUTDOWN) {
        atomic_fetch_add_explicit(&p->stat_waves, 1ULL, memory_order_relaxed);
        atomic_fetch_add_explicit(&p->stat_worker_acks, (uint64_t)(aw - 1u), memory_order_relaxed);
        if (aw < nw) {
            atomic_fetch_add_explicit(&p->stat_subwake_waves, 1ULL, memory_order_relaxed);
            atomic_fetch_add_explicit(&p->stat_saved_wakes, (uint64_t)(nw - aw), memory_order_relaxed);
        }
    }
    return total_res;
}

kont_spsc_pool_t *kont_spsc_pool_create(uint32_t n_workers, uint32_t lane_kind,
                                        uint32_t spin_iters) {
    if (n_workers == 0u || n_workers > KONT_SPSC_MAX_WORKERS) {
        return NULL;
    }
    kont_spsc_pool_t *p = (kont_spsc_pool_t *)calloc(1u, sizeof(*p));
    if (!p) return NULL;

    uint64_t pg_bytes = kont_m5b_aligned_page_bytes(sizeof(kont_spsc_mailbox_page_t),
                                                    KONT_PLATFORM_VM_PAGE_BYTES);
    void *raw = NULL;
    if (posix_memalign(&raw, KONT_PLATFORM_VM_PAGE_BYTES, (size_t)pg_bytes) != 0 || !raw) {
        free(p);
        return NULL;
    }
    memset(raw, 0, (size_t)pg_bytes);
    p->page = (kont_spsc_mailbox_page_t *)raw;
    p->n_workers = n_workers;
    p->lane_kind = lane_kind;
    p->spin_iters = (spin_iters == 0u) ? KONT_PLATFORM_BARRIER_SPIN_ITERS
                  : ((spin_iters > KONT_M4_MAX_SPIN_CAP) ? KONT_M4_MAX_SPIN_CAP : spin_iters);
    kont_silicon_topo_t topo;
    kont_silicon_probe_topology(&topo);
    p->p_cpus_per_l2 = (topo.p_cpus_per_l2 > 0u) ? topo.p_cpus_per_l2 : KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2;
    if (pthread_mutex_init(&p->call_mu, NULL) != 0 ||
        pthread_mutex_init(&p->wake_mu, NULL) != 0 ||
        pthread_cond_init(&p->wake_cv, NULL) != 0) {
        free(p->page);
        free(p);
        return NULL;
    }
    for (uint32_t k = 1u; k < n_workers; ++k) {
        p->args[k].pool = p;
        p->args[k].wid = k;
        if (pthread_create(&p->threads[k], NULL, spsc_worker_main, &p->args[k]) != 0) {
            p->n_workers = k;
            kont_spsc_pool_destroy(p);
            return NULL;
        }
    }
    return p;
}

void kont_spsc_pool_destroy(kont_spsc_pool_t *p) {
    if (!p) return;
    if (p->n_workers > 1u) {
        pthread_mutex_lock(&p->call_mu);
        (void)spsc_dispatch_locked(p, KONT_SPSC_OP_SHUTDOWN, 0u, p->n_workers,
                                   0u, 0u, 0ULL, 0ULL, NULL, NULL, NULL, NULL);
        pthread_mutex_unlock(&p->call_mu);
        for (uint32_t k = 1u; k < p->n_workers; ++k) {
            pthread_join(p->threads[k], NULL);
        }
    }
    pthread_cond_destroy(&p->wake_cv);
    pthread_mutex_destroy(&p->wake_mu);
    pthread_mutex_destroy(&p->call_mu);
    free(p->page);
    free(p);
}

uint64_t kont_spsc_pool_mailbox_addr(const kont_spsc_pool_t *p) {
    return p ? (uint64_t)(uintptr_t)p->page : 0ULL;
}

uint32_t kont_spsc_pool_n_workers(const kont_spsc_pool_t *p) {
    return p ? p->n_workers : 0u;
}

int32_t kont_spsc_dispatch_noop_subwake(kont_spsc_pool_t *p, uint32_t active_w) {
    if (!p) return 0;
    uint32_t aw = (active_w == 0u || active_w > p->n_workers) ? p->n_workers : active_w;
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_NOOP, aw, aw,
                                      0u, 0u, 0ULL, 0ULL, NULL, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)aw) ? 1 : 0;
}

int32_t kont_spsc_dispatch_noop(kont_spsc_pool_t *p) {
    return kont_spsc_dispatch_noop_subwake(p, 0u);
}

int32_t kont_spsc_dispatch_hash_u32(kont_spsc_pool_t *p, const uint32_t *in_u32,
                                    uint32_t count, uint32_t block_u32, uint64_t *out_u64) {
    if (!p || !in_u32 || !out_u64 || count == 0u || block_u32 == 0u) return 0;
    uint32_t aw = kont_m10_select_active_workers(count, (block_u32 * 4u > 0u) ? (block_u32 * 4u) : 1u,
                                                 p->p_cpus_per_l2, p->n_workers);
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_HASH_U32, count, aw,
                                      block_u32, 0u, 0ULL, 0ULL, in_u32, NULL, out_u64, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)count) ? 1 : 0;
}

uint32_t kont_spsc_dispatch_memo_graft_batch_ex(kont_spsc_pool_t *p,
                                                kont_smt_index_t *idx,
                                                uint64_t model_digest, uint32_t quant_mode,
                                                const uint32_t *tails_4b, uint32_t batch_size,
                                                uint32_t max_w, uint32_t active_w,
                                                uint32_t *out_toks, uint32_t *out_lens) {
    if (!p || !idx || !tails_4b || !out_toks || !out_lens ||
        batch_size == 0u || batch_size > KONT_M9_MAX_BATCH || max_w == 0u) {
        return 0u;
    }
    uint32_t cap_w = kont_m9_clamp_batch_w(max_w);
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(batch_size, 35u, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_MEMO_GRAFT_SLICE, batch_size, aw,
                                      quant_mode, cap_w, model_digest, (uint64_t)(uintptr_t)idx,
                                      tails_4b, NULL, out_toks, out_lens);
    pthread_mutex_unlock(&p->call_mu);
    return (uint32_t)r;
}

uint32_t kont_spsc_dispatch_memo_graft_batch(kont_spsc_pool_t *p,
                                             kont_smt_index_t *idx,
                                             uint64_t model_digest, uint32_t quant_mode,
                                             const uint32_t *tails_4b, uint32_t batch_size,
                                             uint32_t max_w, uint32_t *out_toks,
                                             uint32_t *out_lens) {
    return kont_spsc_dispatch_memo_graft_batch_ex(p, idx, model_digest, quant_mode,
                                                  tails_4b, batch_size, max_w, 0u,
                                                  out_toks, out_lens);
}

int32_t kont_spsc_dispatch_prefix_hash_s32(kont_spsc_pool_t *p,
                                           const int32_t *all_toks,
                                           const uint32_t *req_offsets,
                                           const uint32_t *req_lens,
                                           const uint64_t *req_salts,
                                           uint32_t n_reqs, uint32_t tpb,
                                           uint32_t blk_stride, uint32_t active_w,
                                           uint64_t *out_hashes, int32_t *out_counts) {
    if (!p || !all_toks || !req_offsets || !req_lens || !req_salts ||
        !out_hashes || !out_counts || n_reqs == 0u || tpb == 0u || blk_stride == 0u) {
        return 0;
    }
    uint32_t aw = active_w;
    if (aw == 0u) {
        uint64_t total_toks = 0ULL;
        for (uint32_t i = 0u; i < n_reqs; ++i) {
            uint32_t nb = kont_m7b_clamped_prefix_blocks(req_lens[i], tpb, blk_stride);
            total_toks += (uint64_t)nb * (uint64_t)tpb;
        }
        uint32_t avg_ns = (uint32_t)((total_toks * 2ULL) / (uint64_t)n_reqs);
        if (avg_ns == 0u) avg_ns = 1u;
        aw = kont_m10_select_active_workers(n_reqs, avg_ns, p->p_cpus_per_l2, p->n_workers);
    } else if (aw > p->n_workers) {
        aw = p->n_workers;
    }
    spsc_prefix_hash_desc_t desc;
    desc.all_toks = all_toks;
    desc.req_offsets = req_offsets;
    desc.req_lens = req_lens;
    desc.req_salts = req_salts;
    desc.tpb = tpb;
    desc.blk_stride = blk_stride;
    desc.out_hashes = out_hashes;
    desc.out_counts = out_counts;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_PREFIX_HASH_FNV64, n_reqs, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)n_reqs) ? 1 : 0;
}

uint32_t kont_spsc_dispatch_h21_compact_batch(kont_spsc_pool_t *p,
                                              kont_smt_index_t *idx,
                                              uint64_t model_digest, uint32_t quant_mode,
                                              const uint32_t *tails_4b,
                                              const uint32_t *forced_toks,
                                              const uint32_t *forced_lens,
                                              uint32_t forced_stride,
                                              uint32_t batch_size, uint32_t max_w,
                                              uint32_t active_w,
                                              uint32_t *out_toks, uint32_t *out_lens,
                                              uint64_t *out_forced_masks) {
    if (!p || !idx || !tails_4b || !out_toks || !out_lens || !out_forced_masks ||
        batch_size == 0u || batch_size > KONT_M9_MAX_BATCH || max_w == 0u) {
        return 0u;
    }
    uint32_t cap_w = kont_m9_clamp_batch_w(max_w);
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(batch_size, 55u, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);
    spsc_h21_desc_t desc;
    desc.idx = idx;
    desc.model_digest = model_digest;
    desc.quant_mode = quant_mode;
    desc.tails_4b = tails_4b;
    desc.forced_toks = forced_toks;
    desc.forced_lens = forced_lens;
    desc.forced_stride = forced_stride;
    desc.cap_w = cap_w;
    desc.out_toks = out_toks;
    desc.out_lens = out_lens;
    desc.out_forced_masks = out_forced_masks;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_H21_COMPACT_SLICE, batch_size, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (uint32_t)r;
}

int32_t kont_spsc_dispatch_sample_logits_f32(kont_spsc_pool_t *p,
                                             const float *all_logits,
                                             uint32_t n_reqs, uint32_t vocab_size,
                                             const double *temps, const double *top_ps,
                                             const double *min_ps, const int32_t *top_ks,
                                             const uint64_t *seeds, const uint32_t *steps,
                                             uint32_t active_w, int32_t *out_toks) {
    if (!p || !all_logits || !out_toks || n_reqs == 0u || vocab_size == 0u) {
        return 0;
    }
    uint32_t est_ns = (vocab_size >= 4u) ? (vocab_size / 4u) : 1u;
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(n_reqs, est_ns, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);
    spsc_sample_desc_t desc;
    desc.all_logits = all_logits;
    desc.vocab_size = vocab_size;
    desc.temps = temps;
    desc.top_ps = top_ps;
    desc.min_ps = min_ps;
    desc.top_ks = top_ks;
    desc.seeds = seeds;
    desc.steps = steps;
    desc.out_toks = out_toks;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_SAMPLE_LOGITS_BATCH, n_reqs, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)n_reqs) ? 1 : 0;
}

int32_t kont_spsc_dispatch_sample_penalized_f32(kont_spsc_pool_t *p,
                                                const float *all_logits,
                                                uint32_t n_reqs, uint32_t vocab_size,
                                                const double *params_f64,
                                                const int32_t *top_ks,
                                                const uint64_t *seeds,
                                                const uint32_t *steps,
                                                const int32_t *hist_ids,
                                                const int32_t *bias_ids,
                                                const double *bias_vals,
                                                const uint32_t *spans_u32,
                                                uint32_t active_w,
                                                int32_t *out_toks) {
    if (!p || !all_logits || !params_f64 || !out_toks || n_reqs == 0u || vocab_size == 0u) {
        return 0;
    }
    uint32_t est_ns = (vocab_size >= 4u) ? (vocab_size / 4u) : 1u;
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(n_reqs, est_ns, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);
    spsc_sample_pen_desc_t desc;
    desc.all_logits = all_logits;
    desc.vocab_size = vocab_size;
    desc.params_f64 = params_f64;
    desc.top_ks = top_ks;
    desc.seeds = seeds;
    desc.steps = steps;
    desc.hist_ids = hist_ids;
    desc.bias_ids = bias_ids;
    desc.bias_vals = bias_vals;
    desc.spans_u32 = spans_u32;
    desc.out_toks = out_toks;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_SAMPLE_PENALIZED_BATCH, n_reqs, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)n_reqs) ? 1 : 0;
}

int32_t kont_spsc_dispatch_dfa_compile_states(kont_spsc_pool_t *p,
                                              kont_dfa_t *dfa,
                                              const kont_tokenizer_t *tok,
                                              uint32_t vocab_size,
                                              const int32_t *states,
                                              uint32_t n_states,
                                              uint32_t active_w,
                                              uint32_t *out_pop) {
    if (!p || !dfa || !tok || !states || n_states == 0u || vocab_size == 0u) return 0;
    uint32_t num_states = kont_dfa_num_states(dfa);
    if (num_states == 0u) return 0;
    /* Warm immutable M15a CSR & specials once on caller before parallel fan-out. */
    if (kont_m15_dfa_state_valid(states[0], num_states)) {
        (void)kont_dfa_get_state_mask(dfa, tok, vocab_size, states[0]);
    }
    uint32_t est_ns = (vocab_size >= 16u) ? (vocab_size / 16u) : 1u;
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(n_states, est_ns, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);
    spsc_dfa_states_desc_t desc;
    desc.dfa = dfa;
    desc.tok = tok;
    desc.vocab_size = vocab_size;
    desc.num_states = num_states;
    desc.states = states;
    desc.out_pop = out_pop;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_DFA_COMPILE_STATES, n_states, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)n_states) ? 1 : 0;
}

int32_t kont_spsc_dispatch_bpe_encode_batch(kont_spsc_pool_t *p,
                                            const kont_tokenizer_t *tok,
                                            const uint8_t *utf8_buf,
                                            uint64_t buf_len,
                                            const uint32_t *src_offs,
                                            const uint32_t *src_lens,
                                            uint32_t n_reqs,
                                            uint32_t tok_stride,
                                            uint32_t active_w,
                                            int32_t *out_ids,
                                            int32_t *out_lens) {
    if (!p || !tok || !src_offs || !src_lens || !out_ids || !out_lens ||
        n_reqs == 0u || tok_stride == 0u) {
        return 0;
    }
    /* Warm M16a lock-free 256-byte cache once on caller before P-core fan-out. */
    int32_t warm_tok = 0;
    (void)kont_tok_encode_into(tok, " ", 1u, &warm_tok, 1);

    uint64_t total_bytes = 0ULL;
    for (uint32_t i = 0u; i < n_reqs; ++i) {
        if (kont_m16_bpe_batch_span_valid((uint64_t)src_offs[i], (uint64_t)src_lens[i], buf_len)) {
            total_bytes += (uint64_t)src_lens[i];
        }
    }
    uint64_t avg_b = total_bytes / (uint64_t)n_reqs;
    uint64_t est64 = (avg_b > 0ULL) ? (avg_b * 12ULL) : 1ULL;
    uint32_t est_ns = (est64 > 100000000ULL) ? 100000000u : (uint32_t)est64;
    uint32_t aw = (active_w == 0u)
        ? kont_m10_select_active_workers(n_reqs, est_ns, p->p_cpus_per_l2, p->n_workers)
        : ((active_w > p->n_workers) ? p->n_workers : active_w);

    spsc_bpe_batch_desc_t desc;
    desc.tok = tok;
    desc.utf8_buf = utf8_buf;
    desc.buf_len = buf_len;
    desc.src_offs = src_offs;
    desc.src_lens = src_lens;
    desc.tok_stride = tok_stride;
    desc.out_ids = out_ids;
    desc.out_lens = out_lens;

    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_BPE_ENCODE_BATCH, n_reqs, aw,
                                      0u, 0u, 0ULL, 0ULL, &desc, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)n_reqs) ? 1 : 0;
}

int32_t kont_spsc_pool_stats(const kont_spsc_pool_t *p, uint64_t out4[4]) {
    if (!p || !out4) return 0;
    out4[0] = atomic_load_explicit(&p->stat_waves, memory_order_acquire);
    out4[1] = atomic_load_explicit(&p->stat_zero_sys, memory_order_acquire);
    out4[2] = atomic_load_explicit(&p->stat_cond_wakes, memory_order_acquire);
    out4[3] = atomic_load_explicit(&p->stat_worker_acks, memory_order_acquire);
    return 1;
}

int32_t kont_spsc_pool_stats_ex(const kont_spsc_pool_t *p, uint64_t out6[6]) {
    if (!p || !out6) return 0;
    (void)kont_spsc_pool_stats(p, out6);
    out6[4] = atomic_load_explicit(&p->stat_subwake_waves, memory_order_acquire);
    out6[5] = atomic_load_explicit(&p->stat_saved_wakes, memory_order_acquire);
    return 1;
}

void *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes) {
    uint64_t sz = kont_m5b_aligned_page_bytes(want_bytes, KONT_PLATFORM_VM_PAGE_BYTES);
    if (sz == 0ULL) return NULL;
    void *ptr = NULL;
    if (posix_memalign(&ptr, KONT_PLATFORM_VM_PAGE_BYTES, (size_t)sz) != 0 || !ptr) {
        return NULL;
    }
    memset(ptr, 0, (size_t)sz);
    if (out_aligned_bytes) *out_aligned_bytes = sz;
    return ptr;
}

void kont_m5b_free_page_buf(void *ptr) {
    free(ptr);
}
