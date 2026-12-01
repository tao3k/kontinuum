/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Backend VTable Adapter (`csrc/backends/metal/`).
 * Bridges the hardware-agnostic `kont_backend_ops_t` interface to Kontinuum's
 * Metal unified-memory execution kernels in `csrc/metal/` with zero overhead
 * on macOS and clean compile-out on Linux / non-Apple platforms.
 */

#include "kontinuum_device.h"

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

static void *metal_v_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t msl) {
    return (void *)kont_metal_ctx_create(m, a, mb, msl);
}

static void metal_v_destroy(void *impl) {
    kont_metal_ctx_destroy((kont_metal_ctx_t *)impl);
}

static int32_t metal_v_zero_copy(const void *impl) {
    return kont_metal_ctx_zero_copy_arena((const kont_metal_ctx_t *)impl);
}

static kont_exec_ticket_t metal_v_submit(void *impl, kont_batch_ctx_t *bc, int32_t det, int32_t logits) {
    return kont_metal_batch_submit_ticket((kont_metal_ctx_t *)impl, bc, det, logits);
}

static kont_ticket_status_t metal_v_status(void *impl, kont_exec_ticket_t tk) {
    return kont_metal_ticket_status((kont_metal_ctx_t *)impl, tk);
}

static int32_t metal_v_await(void *impl, kont_exec_ticket_t tk, kont_batch_ctx_t *bc) {
    return kont_metal_batch_await_ticket((kont_metal_ctx_t *)impl, tk, bc);
}

static int32_t metal_v_inflight(void *impl) {
    return kont_metal_ctx_inflight_slots((kont_metal_ctx_t *)impl);
}

static uint64_t metal_v_prefill_us(void *impl) {
    return kont_metal_ctx_gpu_prefill_us((kont_metal_ctx_t *)impl);
}

static uint64_t metal_v_decode_us(void *impl) {
    return kont_metal_ctx_gpu_decode_us((kont_metal_ctx_t *)impl);
}

static void metal_v_set_wake_fd(void *impl, int32_t fd) {
    kont_metal_ctx_set_wake_fd((kont_metal_ctx_t *)impl, fd);
}

static const kont_backend_ops_t k_metal_ops = {
    .id              = KONT_DEV_METAL,
    .name            = "metal",
    .available       = kont_metal_available,
    .device_name     = kont_metal_device_name,
    .ctx_create      = metal_v_create,
    .ctx_destroy     = metal_v_destroy,
    .zero_copy_arena = metal_v_zero_copy,
    .submit_ticket   = metal_v_submit,
    .ticket_status   = metal_v_status,
    .await_ticket    = metal_v_await,
    .inflight_slots  = metal_v_inflight,
    .prefill_us      = metal_v_prefill_us,
    .decode_us       = metal_v_decode_us,
    .set_wake_fd     = metal_v_set_wake_fd
};

#else

static int32_t metal_unavail(void) { return 0; }
static const char *metal_unavail_name(void) { return "metal (unavailable on this OS)"; }

static const kont_backend_ops_t k_metal_ops = {
    .id              = KONT_DEV_METAL,
    .name            = "metal",
    .available       = metal_unavail,
    .device_name     = metal_unavail_name,
    .ctx_create      = NULL,
    .ctx_destroy     = NULL,
    .zero_copy_arena = NULL,
    .submit_ticket   = NULL,
    .ticket_status   = NULL,
    .await_ticket    = NULL,
    .inflight_slots  = NULL,
    .prefill_us      = NULL,
    .decode_us       = NULL,
    .set_wake_fd     = NULL
};

#endif

const kont_backend_ops_t *kont_backend_metal_ops(void) {
    return &k_metal_ops;
}
