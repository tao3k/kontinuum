/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Linux / macOS CPU Execution Backend (`csrc/backends/cpu/`).
 * Implements the full `kont_backend_ops_t` VTable over `kont_batch_exec`
 * so `kontinuum-serve` and tests run cleanly on any Linux or macOS host
 * without requiring Apple Metal, CUDA, or Ascend NPU drivers.
 */

#include "kontinuum_device.h"

#include <stdlib.h>
#include <time.h>

typedef struct {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint64_t            epoch;
    int32_t             last_ran;
    int32_t             pending;
    uint64_t            prefill_us;
    uint64_t            decode_us;
} kont_cpu_ctx_t;

static uint64_t cpu_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)ts.tv_nsec / 1000ULL;
}

static int32_t cpu_available(void) {
    return 1;
}

static const char *cpu_device_name(void) {
#if defined(__linux__)
    return "Linux Portable CPU (C11)";
#elif defined(__APPLE__)
    return "macOS Portable CPU (C11/Accelerate)";
#else
    return "Portable CPU (C11)";
#endif
}

static void *cpu_ctx_create(const kont_model_t *model,
                            kont_arena_t *arena,
                            uint32_t max_batch,
                            uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)calloc(1, sizeof(kont_cpu_ctx_t));
    if (!ctx) return NULL;
    ctx->model = model;
    ctx->arena = arena;
    ctx->max_batch = max_batch;
    ctx->max_seq_len = max_seq_len;
    return ctx;
}

static void cpu_ctx_destroy(void *impl) {
    free(impl);
}

static int32_t cpu_zero_copy_arena(const void *impl) {
    return impl ? 1 : 0;
}

static kont_exec_ticket_t cpu_submit_ticket(void *impl,
                                            kont_batch_ctx_t *bctx,
                                            int32_t deterministic_gemm,
                                            int32_t compute_logits) {
    kont_exec_ticket_t bad = { 0ULL, -1, 0ULL };
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || !bctx) return bad;
    uint64_t t0 = cpu_now_us();
    int32_t ran = kont_batch_exec(ctx->model, bctx, deterministic_gemm);
    uint64_t dt = cpu_now_us() - t0;
    if (compute_logits) ctx->decode_us += dt;
    else                ctx->prefill_us += dt;
    ctx->epoch++;
    ctx->last_ran = ran;
    ctx->pending = 1;
    kont_exec_ticket_t tk = { 1ULL, 0, ctx->epoch };
    return tk;
}

static kont_ticket_status_t cpu_ticket_status(void *impl, kont_exec_ticket_t ticket) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || !ctx->pending || ticket.submit_epoch != ctx->epoch) return KONT_TICKET_UNKNOWN;
    return KONT_TICKET_COMPLETE;
}

static int32_t cpu_await_ticket(void *impl, kont_exec_ticket_t ticket, kont_batch_ctx_t *bctx) {
    (void)bctx;
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || !ctx->pending || ticket.submit_epoch != ctx->epoch) return 0;
    ctx->pending = 0;
    return ctx->last_ran;
}

static int32_t cpu_inflight_slots(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    return (ctx && ctx->pending) ? 1 : 0;
}

static uint64_t cpu_prefill_us(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    return ctx ? ctx->prefill_us : 0ULL;
}

static uint64_t cpu_decode_us(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    return ctx ? ctx->decode_us : 0ULL;
}

static const kont_backend_ops_t k_cpu_ops = {
    .id              = KONT_DEV_CPU,
    .name            = "cpu",
    .available       = cpu_available,
    .device_name     = cpu_device_name,
    .ctx_create      = cpu_ctx_create,
    .ctx_destroy     = cpu_ctx_destroy,
    .zero_copy_arena = cpu_zero_copy_arena,
    .submit_ticket   = cpu_submit_ticket,
    .ticket_status   = cpu_ticket_status,
    .await_ticket    = cpu_await_ticket,
    .inflight_slots  = cpu_inflight_slots,
    .prefill_us      = cpu_prefill_us,
    .decode_us       = cpu_decode_us
};

const kont_backend_ops_t *kont_backend_cpu_ops(void) {
    return &k_cpu_ops;
}
