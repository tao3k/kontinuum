/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared Unqualified-Backend Fail-Closed Defaults & Declarative Kernel
 * Capability Table Macros (`kont_backend_defaults.h`, ADR-0055 Stage V).
 *
 * Eliminates duplicated stub lifecycle/ticket/logits boilerplate across
 * non-qualified accelerator backends (ROCm, Vulkan, future targets) and
 * repetitive 6-tuple kernel registration entries (CPU, ROCm, Vulkan), while
 * explicitly separating:
 *   1. Device discoverability (`probe` callback returning `available`)
 *   2. Operator 0-ULP execution qualification (`qualified_0ulp` bit = 0 or 1)
 */

#ifndef KONT_BACKEND_DEFAULTS_H
#define KONT_BACKEND_DEFAULTS_H

#include "kont_internal.h"
#include <stddef.h>

#define KONT_KERNEL_CAP_ENTRY(BACKEND_ID, OP, W_DT, A_DT, KV_DT, QUAL0, NAME_STR, PRIO) \
    { { (BACKEND_ID), (OP), (W_DT), (A_DT), (KV_DT), (uint32_t)(QUAL0) },                \
      (NAME_STR), (uint32_t)(QUAL0), 1u, 0u, (uint32_t)(PRIO), NULL }

#define KONT_REGISTER_KERNEL_TABLE(ENTRIES)                                       \
    do {                                                                          \
        for (size_t _ki = 0u; _ki < sizeof(ENTRIES) / sizeof((ENTRIES)[0]); ++_ki) { \
            kont_registry_register_kernel(&(ENTRIES)[_ki]);                       \
        }                                                                         \
    } while (0)

/* Emits fail-closed default backend vtable for an accelerator whose device may
 * be probed (`PROBE_FN`) but whose 0-ULP execution kernels are not yet silicon-
 * qualified (Lean Theorem 15). */
#define KONT_DEFINE_UNQUALIFIED_BACKEND_OPS(PREFIX, BACKEND_ID, NAME_STR, PROBE_FN)              \
    static void *PREFIX##_ctx_create(const kont_model_t *m, kont_arena_t *a,                     \
                                     uint32_t mb, uint32_t ms) {                                 \
        (void)m; (void)a; (void)mb; (void)ms;                                                    \
        return NULL;                                                                             \
    }                                                                                            \
    static void PREFIX##_ctx_destroy(void *ctx) { (void)ctx; }                                   \
    static int32_t PREFIX##_zero_copy_arena(const void *ctx) { (void)ctx; return 0; }            \
    static kont_exec_ticket_t PREFIX##_submit_ticket(void *ctx, kont_exec_plan_t *p,             \
                                                     kont_batch_ctx_t *bc,                       \
                                                     int32_t det, int32_t logits) {              \
        (void)ctx; (void)p; (void)bc; (void)det; (void)logits;                                   \
        kont_exec_ticket_t invalid = { (int32_t)(BACKEND_ID), -1, 0ULL, 0ULL, 0ULL };            \
        return invalid;                                                                          \
    }                                                                                            \
    static int32_t PREFIX##_await_ticket(void *ctx, kont_exec_ticket_t t, kont_batch_ctx_t *bc) {\
        (void)ctx; (void)t; (void)bc; return 0;                                                  \
    }                                                                                            \
    static int32_t PREFIX##_inflight_slots(void *ctx) { (void)ctx; return 0; }                   \
    static uint64_t PREFIX##_logits_fnv64(const void *ctx, uint32_t b) {                         \
        (void)ctx; (void)b; return 0ULL;                                                         \
    }                                                                                            \
    static int32_t PREFIX##_logits_equal(const void *ctx, uint32_t a, uint32_t b) {              \
        (void)ctx; (void)a; (void)b; return 0;                                                   \
    }                                                                                            \
    static const float *PREFIX##_logits_ptr(const void *ctx, uint32_t b) {                       \
        (void)ctx; (void)b; return NULL;                                                         \
    }                                                                                            \
    static int32_t PREFIX##_verify_0ulp(kont_op_kind_t op, kont_dtype_t dt,                      \
                                        uint32_t d, uint32_t b) {                                \
        (void)op; (void)dt; (void)d; (void)b; return 0;                                          \
    }                                                                                            \
    static uint64_t PREFIX##_bench_bitset_152k(uint32_t b, uint32_t it) {                        \
        return kont_bitset_bench_152k(b * it);                                                   \
    }                                                                                            \
    static const kont_backend_ops_t g_##PREFIX##_backend_ops = {                                 \
        .backend_id          = (BACKEND_ID),                                                     \
        .name                = (NAME_STR),                                                       \
        .probe               = (PROBE_FN),                                                       \
        .ctx_create          = PREFIX##_ctx_create,                                              \
        .ctx_destroy         = PREFIX##_ctx_destroy,                                             \
        .ctx_zero_copy_arena = PREFIX##_zero_copy_arena,                                         \
        .plan_compile        = NULL,                                                             \
        .plan_destroy        = NULL,                                                             \
        .submit_ticket       = PREFIX##_submit_ticket,                                           \
        .await_ticket        = PREFIX##_await_ticket,                                            \
        .inflight_slots      = PREFIX##_inflight_slots,                                          \
        .batch_logits_fnv64  = PREFIX##_logits_fnv64,                                            \
        .batch_logits_equal  = PREFIX##_logits_equal,                                            \
        .batch_logits_ptr    = PREFIX##_logits_ptr,                                              \
        .verify_0ulp         = PREFIX##_verify_0ulp,                                             \
        .bench_bitset_152k   = PREFIX##_bench_bitset_152k,                                       \
        .gpu_timeline_stats  = NULL,                                                             \
        .gpu_timeline_reset  = NULL,                                                             \
        .set_wake_fd         = NULL,                                                             \
        .ticket_status       = NULL                                                              \
    }

#endif /* KONT_BACKEND_DEFAULTS_H */
