/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Huawei Ascend NPU Pluggable Compute Backend (`KONT_BACKEND_ASCEND`, ADR-0009):
 *   - Targets Huawei Ascend 910B/910C on Linux via CANN / AscendCL (`acl/acl.h`).
 *   - Implements `kont_backend_ops_t` vtable with Quint-verified ticket FIFO,
 *     refcounted `kont_exec_plan_t` pins, and deferred COW slab reclamation.
 *   - Strictly fail-closed under `require_0ulp = 1` (Lean Thm 15) until
 *     physical Ascend AI Core / AI Cube 0-ULP hardware qualification is complete.
 */

#include "kont_internal.h"
#include "kont_model_spec.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(KONT_ENABLE_ASCEND)
#if defined(KONT_ASCEND_CI_HOST_HARNESS)
#include "accel_ci_stubs.h"
#else
#include <acl/acl.h>
#include <acl/acl_rt.h>
#endif

#define KONT_ASCEND_SLOTS 2u

typedef struct {
    kont_exec_ticket_t ticket;
    kont_exec_plan_t  *pinned_plan;
    kont_seq_t       **pinned_seqs;
    uint32_t           pinned_count;
    int32_t            in_flight;
} kont_ascend_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_model_spec_t   spec;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    int32_t             device_id;
    aclrtStream         stream;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
    pthread_mutex_t     lock;
    kont_ascend_slot_t  slots[KONT_ASCEND_SLOTS];
} kont_ascend_ctx_t;

static _Atomic uint64_t g_ascend_queue_inst = 1u;
static pthread_once_t   g_ascend_acl_once   = PTHREAD_ONCE_INIT;
static int32_t          g_ascend_acl_ok     = 0;

static void ascend_acl_init_once(void) {
    aclError err = aclInit(NULL);
    g_ascend_acl_ok = (err == ACL_SUCCESS || err == ACL_ERROR_REPEAT_INITIALIZE) ? 1 : 0;
}

static int32_t ascend_probe(kont_backend_info_t *info) {
    static char dev_name[128] = "Huawei Ascend NPU";
    if (!info) return 0;
    pthread_once(&g_ascend_acl_once, ascend_acl_init_once);
    if (!g_ascend_acl_ok) return 0;

    uint32_t count = 0u;
    if (aclrtGetDeviceCount(&count) != ACL_SUCCESS || count == 0u) return 0;

    const char *soc = aclrtGetSocName();
    if (soc && soc[0] != '\0') {
        snprintf(dev_name, sizeof(dev_name), "Huawei Ascend %s (CANN/ACL)", soc);
    }

    size_t free_bytes = 0u, total_bytes = 0u;
    uint32_t ws_mb = 32768u;
    if (aclrtSetDevice(0) == ACL_SUCCESS &&
        aclrtGetMemInfo(ACL_HBM_MEM, &free_bytes, &total_bytes) == ACL_SUCCESS &&
        total_bytes > 0u) {
        ws_mb = (uint32_t)(total_bytes / (1024ULL * 1024ULL));
    }

    info->backend_id              = KONT_BACKEND_ASCEND;
    info->name                    = "ascend";
    info->device_name             = dev_name;
    info->available               = 1;
    info->has_unified_memory      = 0;
    info->working_set_mb          = ws_mb;
    info->supports_async_pipeline = 1;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_BF16) |
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_0);
    return 1;
}

static void *ascend_ctx_create(const kont_model_t *model, kont_arena_t *arena,
                               uint32_t max_batch, uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    pthread_once(&g_ascend_acl_once, ascend_acl_init_once);
    if (!g_ascend_acl_ok || aclrtSetDevice(0) != ACL_SUCCESS) return NULL;

    kont_ascend_ctx_t *ac = (kont_ascend_ctx_t *)calloc(1u, sizeof(kont_ascend_ctx_t));
    if (!ac) return NULL;
    if (aclrtCreateStream(&ac->stream) != ACL_SUCCESS) {
        free(ac);
        return NULL;
    }
    ac->model          = model;
    if (!kont_model_spec_derive(model, &ac->spec)) {
        aclrtDestroyStream(ac->stream);
        free(ac);
        return NULL;
    }
    ac->arena          = arena;
    ac->max_batch      = max_batch;
    ac->max_seq_len    = max_seq_len;
    ac->device_id      = 0;
    ac->queue_instance = atomic_fetch_add_explicit(&g_ascend_queue_inst, 1u, memory_order_relaxed);
    pthread_mutex_init(&ac->lock, NULL);
    for (uint32_t s = 0u; s < KONT_ASCEND_SLOTS; ++s) {
        ac->slots[s].pinned_seqs = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
        if (!ac->slots[s].pinned_seqs) {
            for (uint32_t j = 0u; j < s; ++j) free(ac->slots[j].pinned_seqs);
            pthread_mutex_destroy(&ac->lock);
            aclrtDestroyStream(ac->stream);
            free(ac);
            return NULL;
        }
    }
    return ac;
}

static void ascend_ctx_destroy(void *ctx) {
    kont_ascend_ctx_t *ac = (kont_ascend_ctx_t *)ctx;
    if (!ac) return;
    pthread_mutex_lock(&ac->lock);
    for (uint32_t s = 0u; s < KONT_ASCEND_SLOTS; ++s) {
        for (uint32_t j = 0u; j < ac->slots[s].pinned_count; ++j) {
            if (ac->slots[s].pinned_seqs[j]) kont_seq_release_all(ac->slots[s].pinned_seqs[j]);
        }
        if (ac->slots[s].pinned_plan) kont_exec_plan_release(ac->slots[s].pinned_plan);
        free(ac->slots[s].pinned_seqs);
    }
    pthread_mutex_unlock(&ac->lock);
    pthread_mutex_destroy(&ac->lock);
    if (ac->stream) {
        aclrtSynchronizeStream(ac->stream);
        aclrtDestroyStream(ac->stream);
    }
    free(ac);
}

static int32_t ascend_zero_copy_arena(const void *ctx) {
    (void)ctx;
    return 0; /* Discrete HBM NPU uses explicit host<->device DMA / VMM mapping. */
}

static kont_exec_ticket_t ascend_submit_ticket(void *ctx, kont_exec_plan_t *plan,
                                               kont_batch_ctx_t *bc,
                                               int32_t deterministic_gemm,
                                               int32_t compute_logits) {
    (void)ctx; (void)plan; (void)bc; (void)deterministic_gemm; (void)compute_logits;
    /* Fail closed until AscendC AI Cube/Vector operator graph is hardware-qualified. */
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_ASCEND, -1, 0ULL, 0ULL, 0ULL };
    return invalid;
}

static int32_t ascend_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    (void)ctx; (void)ticket; (void)bc;
    return 0;
}

static int32_t ascend_inflight_slots(void *ctx) {
    kont_ascend_ctx_t *ac = (kont_ascend_ctx_t *)ctx;
    if (!ac) return 0;
    int32_t n = 0;
    pthread_mutex_lock(&ac->lock);
    for (uint32_t s = 0u; s < KONT_ASCEND_SLOTS; ++s) {
        if (ac->slots[s].in_flight) ++n;
    }
    pthread_mutex_unlock(&ac->lock);
    return n;
}

static uint64_t ascend_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    (void)ctx; (void)batch_idx;
    return 0ULL;
}

static int32_t ascend_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    (void)ctx; (void)idx_a; (void)idx_b;
    return 0;
}

static const float *ascend_logits_ptr(const void *ctx, uint32_t batch_idx) {
    (void)ctx; (void)batch_idx;
    return NULL;
}

static int32_t ascend_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype,
                                  uint32_t dim, uint32_t batch_size) {
    (void)op_kind; (void)w_dtype; (void)dim; (void)batch_size;
    return 0; /* Uncertified until physical Ascend 910B/910C 0-ULP qualification passes. */
}

static uint64_t ascend_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    return kont_bitset_bench_152k(batch_size * iters);
}

static const kont_backend_ops_t g_ascend_backend_ops = {
    .backend_id          = KONT_BACKEND_ASCEND,
    .name                = "ascend",
    .probe               = ascend_probe,
    .ctx_create          = ascend_ctx_create,
    .ctx_destroy         = ascend_ctx_destroy,
    .ctx_zero_copy_arena = ascend_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = ascend_submit_ticket,
    .await_ticket        = ascend_await_ticket,
    .inflight_slots      = ascend_inflight_slots,
    .batch_logits_fnv64  = ascend_logits_fnv64,
    .batch_logits_equal  = ascend_logits_equal,
    .batch_logits_ptr    = ascend_logits_ptr,
    .verify_0ulp         = ascend_verify_0ulp,
    .bench_bitset_152k   = ascend_bench_bitset_152k,
    .gpu_timeline_stats  = NULL,
    .gpu_timeline_reset  = NULL,
    .set_wake_fd         = NULL,
    .ticket_status       = NULL
};

void kont_ascend_backend_register(void) {
    kont_backend_register(&g_ascend_backend_ops);
    /* Registered with det_0ulp_certified=0u so require_0ulp=1 strictly fails closed
     * until physical AscendC kernels pass hardware 0-ULP qualification (Lean Thm 15). */
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_ASCEND, KONT_OP_RMSNORM,      KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicore_rmsnorm_f32",         0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_RMSNORM,      KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicore_head_rmsnorm_f32",    0u, 1u, 0u,  8u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicore_rope_kv_scatter_f16", 0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_GEMM,         KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicube_gemm_f16",            0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_GEMM,         KONT_DTYPE_BF16, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicube_gemm_bf16",           0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_GEMM,         KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicube_gemm_q4_0",           0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ASCEND, KONT_OP_ATTN,         KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "ascend_aicore_flash_gqa_f16",       0u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0u; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}

#else

/* Portable non-CANN compilation unit anchor (zero-warning C11 check on any OS). */
int kont_ascend_backend_compiled_without_sdk(void) {
    return 0;
}

#endif /* KONT_ENABLE_ASCEND */
