/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX CPU Pluggable Compute Backend (`KONT_BACKEND_CPU`):
 *   - Unified `kont_backend_ops_t` vtable with Quint-verified ticket FIFO,
 *     refcounted `kont_exec_plan_t` pins, and deferred COW slab reclamation
 *   - 6-tuple deterministic kernel registry registration
 *   - Portable C11 + SIMD math/attention/forward kernels live in `cpu_kernels.c`
 */

#include "cpu_internal.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 3. `kont_backend_ops_t` Plugin Implementation (`KONT_BACKEND_CPU`)
 * ========================================================================= */

#define KONT_CPU_SLOTS 2u

typedef struct {
    kont_exec_ticket_t ticket;
    kont_exec_plan_t  *pinned_plan;
    kont_seq_t       **pinned_seqs;
    uint32_t           pinned_count;
    int32_t            batch_len;
    int32_t            compute_logits;
    int32_t            in_flight;
    int32_t           *out_tokens;
} kont_cpu_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
    pthread_mutex_t     lock;
    kont_cpu_slot_t     slots[KONT_CPU_SLOTS];
    float              *last_logits;
    uint32_t            last_logits_batch;
} kont_cpu_ctx_t;

static _Atomic uint64_t g_cpu_queue_inst = 1u;

static int32_t cpu_probe(kont_backend_info_t *info) {
    if (!info) return 0;
    info->backend_id              = KONT_BACKEND_CPU;
    info->name                    = "cpu";
    info->device_name             = kont_cpu_simd_device_name();
    info->available               = 1;
    info->has_unified_memory      = 1;
    info->working_set_mb          = kont_hw_ram_mb();
    info->supports_async_pipeline = 0;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F32) | (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_Q4_0) |
                                    (1u << KONT_DTYPE_BF16) | (1u << KONT_DTYPE_FP8_E4M3) |
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_K_M) | (1u << KONT_DTYPE_Q6_K) |
                                    (1u << KONT_DTYPE_MXFP4) | (1u << KONT_DTYPE_PTQ1_0);
    return 1;
}

static void *cpu_ctx_create(const kont_model_t *model, kont_arena_t *arena,
                            uint32_t max_batch, uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)calloc(1, sizeof(kont_cpu_ctx_t));
    if (!cc) return NULL;
    cc->model          = model;
    cc->arena          = arena;
    cc->max_batch      = max_batch;
    cc->max_seq_len    = max_seq_len;
    cc->queue_instance = atomic_fetch_add_explicit(&g_cpu_queue_inst, 1u, memory_order_relaxed);
    pthread_mutex_init(&cc->lock, NULL);
    cc->last_logits = kont_alloc_aligned_f32((size_t)max_batch * model->vocab_size);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        cc->slots[s].pinned_seqs = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
        cc->slots[s].out_tokens  = (int32_t *)calloc(max_batch, sizeof(int32_t));
        if (!cc->slots[s].pinned_seqs || !cc->slots[s].out_tokens) {
            pthread_mutex_destroy(&cc->lock);
            free(cc->last_logits);
            for (uint32_t j = 0u; j <= s; ++j) { free(cc->slots[j].pinned_seqs); free(cc->slots[j].out_tokens); }
            free(cc);
            return NULL;
        }
    }
    if (!cc->last_logits) {
        pthread_mutex_destroy(&cc->lock);
        for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) { free(cc->slots[s].pinned_seqs); free(cc->slots[s].out_tokens); }
        free(cc);
        return NULL;
    }
    return cc;
}

static void cpu_release_slot_locked(kont_cpu_slot_t *slot) {
    for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
        if (slot->pinned_seqs[j]) {
            kont_seq_release_all(slot->pinned_seqs[j]);
            slot->pinned_seqs[j] = NULL;
        }
    }
    slot->pinned_count = 0u;
    if (slot->pinned_plan) {
        kont_exec_plan_release(slot->pinned_plan);
        slot->pinned_plan = NULL;
    }
    slot->in_flight = 0;
}

static void cpu_ctx_destroy(void *ctx) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        if (cc->slots[s].in_flight) cpu_release_slot_locked(&cc->slots[s]);
        free(cc->slots[s].pinned_seqs);
        free(cc->slots[s].out_tokens);
    }
    pthread_mutex_unlock(&cc->lock);
    pthread_mutex_destroy(&cc->lock);
    free(cc->last_logits);
    free(cc);
}

static int32_t cpu_zero_copy_arena(const void *ctx) { return ctx ? 1 : 0; }

static kont_exec_ticket_t cpu_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                            int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_CPU, -1, 0ULL, 0ULL, 0ULL };
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc || !plan || !bc || bc->cur_batch == 0u || bc->cur_batch > cc->max_batch) return invalid;

    pthread_mutex_lock(&cc->lock);
    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        if (!cc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) { pthread_mutex_unlock(&cc->lock); return invalid; }

    kont_cpu_slot_t *slot = &cc->slots[slot_id];
    slot->pinned_count = 0u;
    for (uint32_t b = 0u; b < bc->cur_batch; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int seen = 0;
        for (uint32_t k = 0u; k < b; ++k) if (bc->seqs[k] == seq) { seen = 1; break; }
        if (!seen) {
            kont_seq_t *pin = kont_seq_fork(seq);
            if (!pin) {
                cpu_release_slot_locked(slot);
                pthread_mutex_unlock(&cc->lock);
                return invalid;
            }
            slot->pinned_seqs[slot->pinned_count++] = pin;
        }
    }

    bc->active_dag = plan->dag;
    bc->active_plan_bytecode = plan->plan_bytecode;
    int32_t ran = kont_cpu_batch_exec_ex(cc->model, bc, deterministic_gemm, compute_logits);
    bc->active_plan_bytecode = NULL;
    if (ran <= 0) {
        cpu_release_slot_locked(slot);
        pthread_mutex_unlock(&cc->lock);
        return invalid;
    }
    memcpy(slot->out_tokens, bc->out_tokens, (size_t)ran * sizeof(int32_t));
    if (compute_logits) {
        memcpy(cc->last_logits, bc->logits, (size_t)ran * cc->model->vocab_size * sizeof(float));
        cc->last_logits_batch = (uint32_t)ran;
    }

    kont_exec_plan_retain(plan);
    slot->pinned_plan    = plan;
    slot->batch_len      = ran;
    slot->compute_logits = compute_logits;
    slot->in_flight      = 1;
    cc->submitted_epoch++;
    slot->ticket.backend_id     = (int32_t)KONT_BACKEND_CPU;
    slot->ticket.slot_id        = slot_id;
    slot->ticket.queue_instance = cc->queue_instance;
    slot->ticket.submit_epoch   = cc->submitted_epoch;
    slot->ticket.plan_id        = plan->plan_id;
    kont_exec_ticket_t out = slot->ticket;
    pthread_mutex_unlock(&cc->lock);
    return out;
}

static int32_t cpu_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CPU ||
        ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CPU_SLOTS) return 0;

    pthread_mutex_lock(&cc->lock);
    kont_cpu_slot_t *slot = &cc->slots[ticket.slot_id];
    if (!slot->in_flight || ticket.submit_epoch != slot->ticket.submit_epoch ||
        ticket.submit_epoch != cc->retired_epoch + 1u) {
        pthread_mutex_unlock(&cc->lock);
        return 0;
    }
    int32_t ran = slot->batch_len;
    if (bc && ran > 0) {
        if (slot->compute_logits) memcpy(bc->out_tokens, slot->out_tokens, (size_t)ran * sizeof(int32_t));
        else memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
    cc->retired_epoch = ticket.submit_epoch;
    cpu_release_slot_locked(slot);
    pthread_mutex_unlock(&cc->lock);
    return ran;
}

static int32_t cpu_inflight_slots(void *ctx) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc) return 0;
    int32_t n = 0;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) if (cc->slots[s].in_flight) ++n;
    pthread_mutex_unlock(&cc->lock);
    return n;
}

static uint64_t cpu_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || batch_idx >= cc->last_logits_batch || !cc->last_logits) return 0ULL;
    const uint32_t V = cc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)cc->last_logits + (size_t)batch_idx * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0; i < V; ++i) { h ^= (uint64_t)words[i]; h *= 1099511628211ULL; }
    return h;
}

static int32_t cpu_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || idx_a >= cc->last_logits_batch || idx_b >= cc->last_logits_batch) return 0;
    const uint32_t V = cc->model->vocab_size;
    return (memcmp(cc->last_logits + (size_t)idx_a * V,
                   cc->last_logits + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

static const float *cpu_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || !cc->last_logits || batch_idx >= cc->last_logits_batch) return NULL;
    return cc->last_logits + (size_t)batch_idx * cc->model->vocab_size;
}

static int32_t cpu_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    if (op_kind == KONT_OP_RMSNORM) return kont_verify_batch_invariance_f32(dim, batch_size);
    if (op_kind == KONT_OP_GEMM && w_dtype == KONT_DTYPE_Q4_0) return kont_verify_cpu_simd_q4_parity(dim, batch_size);
    if (op_kind == KONT_OP_GEMM &&
        (w_dtype == KONT_DTYPE_F32 || w_dtype == KONT_DTYPE_F16 || w_dtype == KONT_DTYPE_BF16 ||
         w_dtype == KONT_DTYPE_FP8_E4M3 || w_dtype == KONT_DTYPE_Q8_0 ||
         w_dtype == KONT_DTYPE_Q4_K_M || w_dtype == KONT_DTYPE_Q6_K || w_dtype == KONT_DTYPE_MXFP4 ||
         w_dtype == KONT_DTYPE_PTQ1_0)) {
        return kont_cpu_verify_simd_quant_parity_ex(w_dtype, dim, batch_size);
    }
    return 0;
}

static uint64_t cpu_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    return kont_bitset_bench_152k(batch_size * iters);
}

static const kont_backend_ops_t g_cpu_backend_ops = {
    .backend_id          = KONT_BACKEND_CPU,
    .name                = "cpu",
    .probe               = cpu_probe,
    .ctx_create          = cpu_ctx_create,
    .ctx_destroy         = cpu_ctx_destroy,
    .ctx_zero_copy_arena = cpu_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = cpu_submit_ticket,
    .await_ticket        = cpu_await_ticket,
    .inflight_slots      = cpu_inflight_slots,
    .batch_logits_fnv64  = cpu_logits_fnv64,
    .batch_logits_equal  = cpu_logits_equal,
    .batch_logits_ptr    = cpu_logits_ptr,
    .verify_0ulp         = cpu_verify_0ulp,
    .bench_bitset_152k   = cpu_bench_bitset_152k,
    .gpu_timeline_stats  = NULL,
    .gpu_timeline_reset  = NULL,
    .set_wake_fd         = NULL,
    .ticket_status       = NULL
};

void kont_cpu_backend_register(void) {
    kont_backend_register(&g_cpu_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_CPU, KONT_OP_RMSNORM, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "cpu_pairwise_rmsnorm_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "cpu_pairwise_gemm_f32_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 0u }, "cpu_accelerate_sgemm_f32",   0u, 1u, 0u, 20u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_f16_0ulp",      1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_gemm_q4_0_0ulp",              1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_bf16_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_fp8_e4m3_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_q8_0_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_q4_k_m_0ulp",   1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "cpu_pairwise_gemm_q6_k_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "cpu_pairwise_gemm_mxfp4_0ulp",    1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_PTQ1_0,   KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "cpu_pairwise_gemm_ptq1_0_0ulp",   1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,      KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_f32_kvq8_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_f16_kvq8_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_gemm_q4_0_kvq8_0ulp",         1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_bf16_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_fp8_kvq8_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_q8_0_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_q4km_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_q6_k_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_mxfp4_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_PTQ1_0,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "cpu_pairwise_gemm_ptq1_0_kvq8_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,      KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "cpu_pairwise_gemm_f32_kvf16_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "cpu_pairwise_gemm_f16_kvf32_0ulp",1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "cpu_gemm_q4_0_kvf32_0ulp",        1u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}
